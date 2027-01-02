/**
 * Pawse Connect v1 — Durable Object relay (`ConnectHub`).
 *
 * Security invariants (RFC Phase 0 + 3 mandatory patches):
 * 1. Self-certifying hubId:
 *      hubId = base64url_no_pad(SHA-256("pawse-hub-id-v1|" || pkHub)[0..16])
 *    `POST /connect/v1/hubs` requires Ed25519 proofSig over "CREATE|" + hubId + "|" + ts.
 * 2. Zero-knowledge payload relay:
 *    The Durable Object NEVER sees K_master, K_mac, or per-device K_e2ee_dev.
 *    It only stores public keys (pkHub, per-session pkDev) and verifies Ed25519 `sig`.
 * 3. Session-bound replay protection:
 *    `canonicalAad = "v1|" + sessionId + "|" + type + "|" + id + "|" + hubId + "|" + from + "|" + (to ?? "*") + "|" + epoch + "|" + seq + "|" + ts + "|" + enc`
 *    `signingInput = canonicalAad + "|" + (iv ?? "") + "|" + body`
 *    `seq` starts at 1 per WELCOME-issued `sessionId` and must strictly increase.
 * 4. Storage write minimization:
 *    PING/PONG and lightweight ticks (`STATE_TICK` or `STATE_SNAPSHOT` with
 *    `queueOmitted === true` / `tickOnly === true`) NEVER call `storage.put()`.
 */

export const CONNECT_PROTOCOL_VERSION = 1;
export const CONNECT_MAX_PEERS = 8;
export const CONNECT_HELLO_TIMEOUT_MS = 5_000;
export const CONNECT_OFFLINE_GRACE_MS = 15_000;
export const CONNECT_MAX_CLOCK_SKEW_MS = 30_000;
export const CONNECT_MAX_MESSAGE_BYTES = 256 * 1024;

const HUB_ID_RE = /^[A-Za-z0-9_-]{22}$/;
const DEVICE_ID_RE = /^[A-Za-z0-9_-]{4,64}$/;
const MAX_DEVICE_NAME = 80;
const MAX_PLATFORM = 32;
const MAX_APP_VERSION = 32;

const TEXT_ENCODER = new TextEncoder();

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

export function base64UrlDecode(input: string): Uint8Array | null {
  if (typeof input !== "string" || input.length === 0) return null;
  if (!/^[A-Za-z0-9_-]+$/.test(input)) return null;
  const remainder = input.length % 4;
  if (remainder === 1) return null;
  const padded =
    remainder === 0 ? input : input + "=".repeat(4 - remainder);
  const std = padded.replace(/-/g, "+").replace(/_/g, "/");
  try {
    const binary = atob(std);
    const out = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) {
      out[i] = binary.charCodeAt(i);
    }
    return out;
  } catch {
    return null;
  }
}

export function isValidHubId(raw: unknown): raw is string {
  return typeof raw === "string" && HUB_ID_RE.test(raw);
}

export function isValidDeviceId(raw: unknown): raw is string {
  return typeof raw === "string" && DEVICE_ID_RE.test(raw);
}

function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  const out = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}

/**
 * Computes self-certifying hubId:
 *   base64url_no_pad(SHA-256(UTF8("pawse-hub-id-v1|") || pkHubBytes)[0..16])
 */
export async function computeHubId(pkHubBytes: Uint8Array): Promise<string> {
  const prefix = TEXT_ENCODER.encode("pawse-hub-id-v1|");
  const digest = new Uint8Array(
    await crypto.subtle.digest("SHA-256", concatBytes(prefix, pkHubBytes)),
  );
  return base64UrlEncode(digest.subarray(0, 16));
}

export async function verifyEd25519(
  pubKeyBytes: Uint8Array,
  message: string | Uint8Array,
  signatureBytes: Uint8Array,
): Promise<boolean> {
  if (pubKeyBytes.length !== 32 || signatureBytes.length !== 64) return false;
  try {
    const key = await crypto.subtle.importKey(
      "raw",
      pubKeyBytes,
      { name: "Ed25519" },
      false,
      ["verify"],
    );
    const data =
      typeof message === "string" ? TEXT_ENCODER.encode(message) : message;
    return await crypto.subtle.verify("Ed25519", key, signatureBytes, data);
  } catch {
    return false;
  }
}

export interface ConnectEnvelopeHeader {
  sessionId: string;
  type: string;
  id: string;
  hubId: string;
  from: string;
  to?: string | null;
  epoch: number;
  seq: number;
  ts: number;
  enc: string;
}

export function buildCanonicalAad(h: ConnectEnvelopeHeader): string {
  const target = h.to && h.to.length > 0 ? h.to : "*";
  return (
    `v1|${h.sessionId}|${h.type}|${h.id}|${h.hubId}|${h.from}|${target}|` +
    `${h.epoch}|${h.seq}|${h.ts}|${h.enc}`
  );
}

export function buildSigningInput(
  h: ConnectEnvelopeHeader,
  iv: string | null | undefined,
  body: string,
): string {
  return `${buildCanonicalAad(h)}|${iv ?? ""}|${body}`;
}

export interface ConnectCapabilities {
  canPlayYtm: boolean;
  canPlayLocal: boolean;
  supportsE2ee: boolean;
  supportsVolumeControl: boolean;
  maxBitrateKbps: number;
}

export interface ConnectDeviceMeta {
  name: string;
  platform: string;
  appVersion: string;
  headless: boolean;
  capabilities: ConnectCapabilities;
}

interface HubMeta {
  hubId: string;
  pkHub: string;
  createdAtMs: number;
  revoked: boolean;
}

interface HubState {
  epoch: number;
  activeDeviceId: string | null;
  activeDeviceMeta: ConnectDeviceMeta | null;
  leaseExpiresAtMs: number | null;
  latestFullSnapshotEnvelope: Record<string, unknown> | null;
}

interface ConnectAttachment {
  authenticated: boolean;
  challengeNonce: string;
  challengeIssuedAtMs: number;
  sessionId: string;
  deviceId: string;
  pkDev: string;
  device: ConnectDeviceMeta | null;
  lastSeq: number;
  lastSeenMs: number;
  lastTickEnvelope: Record<string, unknown> | null;
}

function cleanStr(v: unknown, fallback: string, maxLen: number): string {
  if (typeof v !== "string") return fallback;
  // eslint-disable-next-line no-control-regex
  const trimmed = v.replace(/[\u0000-\u001f\u007f]/g, " ").trim();
  if (!trimmed) return fallback;
  return trimmed.length > maxLen ? trimmed.substring(0, maxLen) : trimmed;
}

function sanitizeCapabilities(raw: unknown): ConnectCapabilities {
  const obj = raw && typeof raw === "object" ? (raw as Record<string, unknown>) : {};
  const maxBitrateRaw =
    typeof obj.maxBitrateKbps === "number" && Number.isFinite(obj.maxBitrateKbps)
      ? Math.trunc(obj.maxBitrateKbps)
      : 256;
  return {
    canPlayYtm: obj.canPlayYtm !== false,
    canPlayLocal: obj.canPlayLocal === true,
    supportsE2ee: obj.supportsE2ee !== false,
    supportsVolumeControl: obj.supportsVolumeControl !== false,
    maxBitrateKbps: Math.min(1024, Math.max(32, maxBitrateRaw)),
  };
}

function sanitizeDeviceMeta(raw: unknown): ConnectDeviceMeta {
  const obj = raw && typeof raw === "object" ? (raw as Record<string, unknown>) : {};
  return {
    name: cleanStr(obj.name, "Pawse Device", MAX_DEVICE_NAME),
    platform: cleanStr(obj.platform, "unknown", MAX_PLATFORM).toLowerCase(),
    appVersion: cleanStr(obj.appVersion, "0.0.0", MAX_APP_VERSION),
    headless: obj.headless === true,
    capabilities: sanitizeCapabilities(obj.capabilities),
  };
}

function randomBase64Url(numBytes: number): string {
  const buf = new Uint8Array(numBytes);
  crypto.getRandomValues(buf);
  return base64UrlEncode(buf);
}

function randomHex(numBytes: number): string {
  const buf = new Uint8Array(numBytes);
  crypto.getRandomValues(buf);
  let out = "";
  for (const b of buf) {
    out += b.toString(16).padStart(2, "0");
  }
  return out;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });
}

function isFiniteInt(v: unknown): v is number {
  return typeof v === "number" && Number.isSafeInteger(v);
}

export interface ConnectHubOptions {
  nowFn?: () => number;
}

export class ConnectHub implements DurableObject {
  private readonly state: DurableObjectState;
  private hubMeta: HubMeta | null = null;
  private hubState: HubState = {
    epoch: 0,
    activeDeviceId: null,
    activeDeviceMeta: null,
    leaseExpiresAtMs: null,
    latestFullSnapshotEnvelope: null,
  };
  private latestTickEnvelope: Record<string, unknown> | null = null;
  private loaded: Promise<void>;
  private readonly nowFn: () => number;

  constructor(
    state: DurableObjectState,
    _env: unknown,
    options?: ConnectHubOptions,
  ) {
    this.state = state;
    this.nowFn = options?.nowFn ?? (() => Date.now());
    this.loaded = this.state.blockConcurrencyWhile(async () => {
      this.hubMeta = (await this.state.storage.get<HubMeta>("hubMeta")) ?? null;
      const saved = await this.state.storage.get<HubState>("hubState");
      if (saved) {
        this.hubState = saved;
      }
      // Recover transient tick from active device WS attachment after hibernation.
      for (const ws of this.state.getWebSockets()) {
        const att = this.attachmentOf(ws);
        if (
          att?.authenticated &&
          att.deviceId === this.hubState.activeDeviceId &&
          att.lastTickEnvelope
        ) {
          this.latestTickEnvelope = att.lastTickEnvelope;
          break;
        }
      }
    });
  }

  async fetch(request: Request): Promise<Response> {
    await this.loaded;
    await this.enforceTimeouts();

    const url = new URL(request.url);
    if (url.pathname === "/init" && request.method === "POST") {
      return this.handleInitHub(request);
    }

    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return jsonResponse({ error: "expected_websocket_upgrade" }, 426);
    }

    if (!this.hubMeta) {
      return jsonResponse({ error: "hub_not_found" }, 404);
    }
    if (this.hubMeta.revoked) {
      return jsonResponse({ error: "hub_revoked" }, 410);
    }

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];
    const now = this.nowFn();
    const nonce = randomBase64Url(32);

    this.state.acceptWebSocket(server);
    const initialAttachment: ConnectAttachment = {
      authenticated: false,
      challengeNonce: nonce,
      challengeIssuedAtMs: now,
      sessionId: "",
      deviceId: "",
      pkDev: "",
      device: null,
      lastSeq: 0,
      lastSeenMs: now,
      lastTickEnvelope: null,
    };
    server.serializeAttachment(initialAttachment);

    await this.scheduleNextAlarm();

    this.send(server, {
      v: CONNECT_PROTOCOL_VERSION,
      type: "CHALLENGE",
      hubId: this.hubMeta.hubId,
      nonce,
      serverMs: now,
    });

    return new Response(null, { status: 101, webSocket: client });
  }

  private async handleInitHub(request: Request): Promise<Response> {
    let raw: unknown;
    try {
      raw = await request.json();
    } catch {
      return jsonResponse({ error: "invalid_json" }, 400);
    }
    if (!raw || typeof raw !== "object") {
      return jsonResponse({ error: "invalid_payload" }, 400);
    }
    const body = raw as Record<string, unknown>;
    const hubId = body.hubId;
    const pkHub = body.pkHub;
    const ts = body.ts;
    const proofSig = body.proofSig;

    if (!isValidHubId(hubId) || typeof pkHub !== "string" || typeof proofSig !== "string") {
      return jsonResponse({ error: "invalid_hub_params" }, 400);
    }
    if (!isFiniteInt(ts)) {
      return jsonResponse({ error: "invalid_timestamp" }, 400);
    }

    const now = this.nowFn();
    if (Math.abs(now - ts) > CONNECT_MAX_CLOCK_SKEW_MS) {
      return jsonResponse({ error: "timestamp_out_of_range", serverMs: now }, 400);
    }

    const pkHubBytes = base64UrlDecode(pkHub);
    const sigBytes = base64UrlDecode(proofSig);
    if (!pkHubBytes || pkHubBytes.length !== 32 || !sigBytes || sigBytes.length !== 64) {
      return jsonResponse({ error: "invalid_key_or_signature_encoding" }, 400);
    }

    const expectedHubId = await computeHubId(pkHubBytes);
    if (expectedHubId !== hubId) {
      return jsonResponse({ error: "hub_id_mismatch" }, 400);
    }

    const validProof = await verifyEd25519(
      pkHubBytes,
      `CREATE|${hubId}|${ts}`,
      sigBytes,
    );
    if (!validProof) {
      return jsonResponse({ error: "invalid_proof_signature" }, 401);
    }

    if (this.hubMeta) {
      if (this.hubMeta.revoked) {
        return jsonResponse({ error: "hub_revoked" }, 410);
      }
      if (this.hubMeta.pkHub !== pkHub) {
        return jsonResponse({ error: "hub_conflict" }, 409);
      }
      return jsonResponse({ ok: true, hubId, created: false, serverMs: now }, 200);
    }

    this.hubMeta = {
      hubId,
      pkHub,
      createdAtMs: now,
      revoked: false,
    };
    this.hubState = {
      epoch: 0,
      activeDeviceId: null,
      activeDeviceMeta: null,
      leaseExpiresAtMs: null,
      latestFullSnapshotEnvelope: null,
    };
    this.latestTickEnvelope = null;

    await this.state.storage.put("hubMeta", this.hubMeta);
    await this.state.storage.put("hubState", this.hubState);

    return jsonResponse({ ok: true, hubId, created: true, serverMs: now }, 201);
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    await this.loaded;
    await this.enforceTimeouts();

    if (typeof message !== "string") {
      this.sendError(ws, "PAYLOAD_TOO_LARGE", "Binary frames are not supported", null, false);
      return;
    }
    if (TEXT_ENCODER.encode(message).length > CONNECT_MAX_MESSAGE_BYTES) {
      this.sendError(ws, "PAYLOAD_TOO_LARGE", "Frame exceeds 256 KB limit", null, false);
      return;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(message);
    } catch {
      this.sendError(ws, "PROTOCOL_UNSUPPORTED", "Malformed JSON frame", null, false);
      return;
    }
    if (!parsed || typeof parsed !== "object") {
      return;
    }
    const msg = parsed as Record<string, unknown>;
    const me = this.attachmentOf(ws);
    if (!me) return;

    if (msg.v !== CONNECT_PROTOCOL_VERSION) {
      this.sendError(
        ws,
        "PROTOCOL_UNSUPPORTED",
        "Unsupported Pawse Connect protocol version",
        typeof msg.id === "string" ? msg.id : null,
        false,
      );
      return;
    }

    // PING is allowed both before and after HELLO; ZERO storage writes.
    if (msg.type === "PING") {
      const recvMs = this.nowFn();
      const seq = isFiniteInt(msg.seq) ? msg.seq : 0;
      const t1 = isFiniteInt(msg.t1) ? msg.t1 : 0;
      this.send(ws, {
        v: CONNECT_PROTOCOL_VERSION,
        type: "PONG",
        seq,
        t1,
        t2: recvMs,
        t3: this.nowFn(),
      });
      return;
    }

    if (!me.authenticated) {
      if (msg.type !== "HELLO") {
        this.sendError(ws, "AUTH_FAILED", "Expected HELLO handshake first", null, false);
        this.closeSocket(ws, 4001, "expected_hello");
        return;
      }
      await this.handleHello(ws, me, msg);
      return;
    }

    await this.handleAuthenticatedEnvelope(ws, me, msg);
  }

  private async handleHello(
    ws: WebSocket,
    me: ConnectAttachment,
    msg: Record<string, unknown>,
  ): Promise<void> {
    const now = this.nowFn();
    const refId = typeof msg.id === "string" ? msg.id : null;

    if (!this.hubMeta || this.hubMeta.revoked) {
      this.sendError(ws, "HUB_NOT_FOUND", "Hub is unavailable or revoked", refId, false);
      this.closeSocket(ws, 4010, "hub_unavailable");
      return;
    }

    if (now - me.challengeIssuedAtMs > CONNECT_HELLO_TIMEOUT_MS) {
      this.sendError(ws, "AUTH_FAILED", "HELLO handshake timed out", refId, true);
      this.closeSocket(ws, 4001, "hello_timeout");
      return;
    }

    const hubId = msg.hubId;
    const from = msg.from;
    const nonce = msg.nonce;
    const ts = msg.ts;
    const pkDev = msg.pkDev;
    const deviceCert = msg.deviceCert;
    const certIssuedAtMs = msg.certIssuedAtMs;
    const hubProof = msg.hubProof;
    const sig = msg.sig;

    if (
      hubId !== this.hubMeta.hubId ||
      !isValidDeviceId(from) ||
      nonce !== me.challengeNonce ||
      !isFiniteInt(ts) ||
      !isFiniteInt(certIssuedAtMs) ||
      typeof pkDev !== "string" ||
      typeof deviceCert !== "string" ||
      typeof hubProof !== "string" ||
      typeof sig !== "string"
    ) {
      this.sendError(ws, "AUTH_FAILED", "Invalid HELLO fields", refId, false);
      this.closeSocket(ws, 4002, "invalid_hello");
      return;
    }

    if (Math.abs(now - ts) > CONNECT_MAX_CLOCK_SKEW_MS) {
      this.sendError(ws, "REPLAY_DETECTED", "HELLO timestamp outside ±30s window", refId, true);
      this.closeSocket(ws, 4002, "clock_skew");
      return;
    }

    const pkHubBytes = base64UrlDecode(this.hubMeta.pkHub);
    const pkDevBytes = base64UrlDecode(pkDev);
    const certBytes = base64UrlDecode(deviceCert);
    const hubProofBytes = base64UrlDecode(hubProof);
    const sigBytes = base64UrlDecode(sig);

    if (
      !pkHubBytes ||
      !pkDevBytes ||
      pkDevBytes.length !== 32 ||
      !certBytes ||
      certBytes.length !== 64 ||
      !hubProofBytes ||
      hubProofBytes.length !== 64 ||
      !sigBytes ||
      sigBytes.length !== 64
    ) {
      this.sendError(ws, "AUTH_FAILED", "Invalid key or signature encoding", refId, false);
      this.closeSocket(ws, 4002, "bad_encoding");
      return;
    }

    const certInput = `PAWSE-CERT-V1|${hubId}|${from}|${pkDev}|${certIssuedAtMs}`;
    const certOk = await verifyEd25519(pkHubBytes, certInput, certBytes);
    if (!certOk) {
      this.sendError(ws, "CERT_INVALID", "Device certificate verification failed", refId, false);
      this.closeSocket(ws, 4003, "invalid_cert");
      return;
    }

    const helloSignInput = `HELLO|${hubId}|${from}|${nonce}|${ts}`;
    const [hubProofOk, devSigOk] = await Promise.all([
      verifyEd25519(pkHubBytes, helloSignInput, hubProofBytes),
      verifyEd25519(pkDevBytes, helloSignInput, sigBytes),
    ]);
    if (!hubProofOk || !devSigOk) {
      this.sendError(ws, "AUTH_FAILED", "HELLO proof or device signature failed", refId, false);
      this.closeSocket(ws, 4003, "auth_failed");
      return;
    }

    // Replace existing stale connection for the same deviceId if present.
    const authenticatedSockets = this.authenticatedSockets();
    const existingSameDevice = authenticatedSockets.filter(
      (entry) => entry.att.deviceId === from && entry.ws !== ws,
    );
    const distinctOtherDevices = new Set(
      authenticatedSockets
        .filter((entry) => entry.att.deviceId !== from)
        .map((entry) => entry.att.deviceId),
    );
    if (distinctOtherDevices.size >= CONNECT_MAX_PEERS) {
      this.sendError(ws, "HUB_FULL", "Hub reached maximum of 8 online devices", refId, true);
      this.closeSocket(ws, 4008, "hub_full");
      return;
    }

    for (const stale of existingSameDevice) {
      this.closeSocket(stale.ws, 4009, "replaced_by_newer_session");
    }

    const deviceMeta = sanitizeDeviceMeta(msg.device);
    const sessionId = `ses_${randomHex(8)}`;
    const nextAtt: ConnectAttachment = {
      authenticated: true,
      challengeNonce: "",
      challengeIssuedAtMs: me.challengeIssuedAtMs,
      sessionId,
      deviceId: from,
      pkDev,
      device: deviceMeta,
      lastSeq: 0,
      lastSeenMs: now,
      lastTickEnvelope: null,
    };
    ws.serializeAttachment(nextAtt);

    let stateChanged = false;
    if (this.hubState.activeDeviceId === null) {
      this.hubState.activeDeviceId = from;
      this.hubState.activeDeviceMeta = deviceMeta;
      this.hubState.epoch = Math.max(1, this.hubState.epoch + 1);
      this.hubState.leaseExpiresAtMs = null;
      stateChanged = true;
    } else if (this.hubState.activeDeviceId === from) {
      this.hubState.activeDeviceMeta = deviceMeta;
      if (this.hubState.leaseExpiresAtMs !== null) {
        this.hubState.leaseExpiresAtMs = null;
        stateChanged = true;
      }
    }

    if (stateChanged) {
      await this.state.storage.put("hubState", this.hubState);
    }
    await this.scheduleNextAlarm();

    const peers = this.buildPeerList();
    this.send(ws, {
      v: CONNECT_PROTOCOL_VERSION,
      type: "WELCOME",
      hubId: this.hubMeta.hubId,
      sessionId,
      serverMs: now,
      epoch: this.hubState.epoch,
      activeDeviceId: this.hubState.activeDeviceId,
      leaseExpiresAtMs: this.hubState.leaseExpiresAtMs,
      peers,
      latestSnapshotEnvelope: this.currentSnapshotEnvelope(),
    });

    this.broadcastPresence();
  }

  private async handleAuthenticatedEnvelope(
    ws: WebSocket,
    me: ConnectAttachment,
    msg: Record<string, unknown>,
  ): Promise<void> {
    const now = this.nowFn();
    const refId = typeof msg.id === "string" ? msg.id : null;

    if (!this.hubMeta || this.hubMeta.revoked) {
      this.sendError(ws, "HUB_NOT_FOUND", "Hub is revoked", refId, false);
      this.closeSocket(ws, 4010, "hub_revoked");
      return;
    }

    const type = msg.type;
    const id = msg.id;
    const hubId = msg.hubId;
    const from = msg.from;
    const to = typeof msg.to === "string" ? msg.to : null;
    const sessionId = msg.sessionId;
    const epoch = msg.epoch;
    const seq = msg.seq;
    const ts = msg.ts;
    const enc = msg.enc;
    const iv = typeof msg.iv === "string" ? msg.iv : null;
    const body = msg.body;
    const sig = msg.sig;

    if (
      typeof type !== "string" ||
      typeof id !== "string" ||
      id.length === 0 ||
      hubId !== this.hubMeta.hubId ||
      from !== me.deviceId ||
      sessionId !== me.sessionId ||
      !isFiniteInt(epoch) ||
      !isFiniteInt(seq) ||
      !isFiniteInt(ts) ||
      (enc !== "aes-256-gcm" && enc !== "none") ||
      typeof body !== "string" ||
      body.length === 0 ||
      typeof sig !== "string"
    ) {
      this.sendError(ws, "PROTOCOL_UNSUPPORTED", "Invalid envelope fields", refId, false);
      return;
    }

    if (enc === "aes-256-gcm") {
      const ivBytes = iv ? base64UrlDecode(iv) : null;
      if (!ivBytes || ivBytes.length !== 12) {
        this.sendError(ws, "PROTOCOL_UNSUPPORTED", "Invalid 12-byte AES-GCM IV", refId, false);
        return;
      }
    }

    if (seq <= me.lastSeq) {
      this.sendError(ws, "REPLAY_DETECTED", "Sequence number already seen for session", refId, false);
      return;
    }

    if (Math.abs(now - ts) > CONNECT_MAX_CLOCK_SKEW_MS) {
      this.sendError(ws, "REPLAY_DETECTED", "Frame timestamp outside ±30s window", refId, true);
      return;
    }

    const pkDevBytes = base64UrlDecode(me.pkDev);
    const sigBytes = base64UrlDecode(sig);
    if (!pkDevBytes || !sigBytes) {
      this.sendError(ws, "INVALID_SIGNATURE", "Malformed signature encoding", refId, false);
      return;
    }

    const signingInput = buildSigningInput(
      { sessionId, type, id, hubId, from, to, epoch, seq, ts, enc },
      iv,
      body,
    );
    const sigOk = await verifyEd25519(pkDevBytes, signingInput, sigBytes);
    if (!sigOk) {
      this.sendError(ws, "INVALID_SIGNATURE", "Ed25519 frame signature invalid", refId, false);
      return;
    }

    me.lastSeq = seq;
    me.lastSeenMs = now;
    ws.serializeAttachment(me);

    switch (type) {
      case "STATE_SNAPSHOT":
      case "STATE_TICK": {
        if (
          this.hubState.activeDeviceId !== null &&
          this.hubState.activeDeviceId !== me.deviceId
        ) {
          this.sendError(
            ws,
            "EPOCH_CONFLICT",
            "Only the active device may publish playback snapshots",
            refId,
            true,
          );
          return;
        }
        if (epoch !== this.hubState.epoch) {
          this.sendError(
            ws,
            "EPOCH_CONFLICT",
            `Snapshot epoch ${epoch} does not match hub epoch ${this.hubState.epoch}`,
            refId,
            true,
          );
          return;
        }

        const isTick =
          type === "STATE_TICK" ||
          msg.queueOmitted === true ||
          msg.tickOnly === true;

        if (isTick) {
          // ZERO storage.put() on playhead ticks! Persist in RAM + WS attachment only.
          this.latestTickEnvelope = msg;
          me.lastTickEnvelope = msg;
          ws.serializeAttachment(me);
        } else {
          this.hubState.latestFullSnapshotEnvelope = msg;
          this.latestTickEnvelope = null;
          if (me.lastTickEnvelope !== null) {
            me.lastTickEnvelope = null;
            ws.serializeAttachment(me);
          }
          await this.state.storage.put("hubState", this.hubState);
        }
        this.broadcastToAuthenticated(msg, ws);
        return;
      }

      case "COMMAND": {
        if (epoch !== this.hubState.epoch) {
          this.sendError(
            ws,
            "EPOCH_CONFLICT",
            `Command epoch ${epoch} does not match hub epoch ${this.hubState.epoch}`,
            refId,
            true,
          );
          return;
        }
        const targetId = to ?? this.hubState.activeDeviceId;
        if (!targetId) {
          this.sendError(ws, "TARGET_OFFLINE", "No active target device online", refId, true);
          return;
        }
        const targetSocket = this.findSocketByDeviceId(targetId);
        if (!targetSocket) {
          this.sendError(ws, "TARGET_OFFLINE", `Target device ${targetId} is offline`, refId, true);
          return;
        }
        this.send(targetSocket, msg);
        return;
      }

      case "COMMAND_ACK":
      case "ERROR": {
        if (to) {
          const targetSocket = this.findSocketByDeviceId(to);
          if (targetSocket) {
            this.send(targetSocket, msg);
          }
        } else {
          this.broadcastToAuthenticated(msg, ws);
        }
        return;
      }

      case "TRANSFER_TO": {
        const targetId = to;
        if (!targetId || !isValidDeviceId(targetId)) {
          this.sendError(ws, "PROTOCOL_UNSUPPORTED", "TRANSFER_TO requires valid target device in `to`", refId, false);
          return;
        }
        const targetEntry = this.findEntryByDeviceId(targetId);
        if (!targetEntry) {
          this.sendError(ws, "TARGET_OFFLINE", `Target device ${targetId} is offline`, refId, true);
          return;
        }
        // Single-threaded atomic Compare-And-Swap on `epoch`.
        if (epoch !== this.hubState.epoch) {
          this.sendError(
            ws,
            "EPOCH_CONFLICT",
            `Transfer rejected: hub epoch advanced to ${this.hubState.epoch}`,
            refId,
            true,
          );
          return;
        }

        const previousActiveDeviceId = this.hubState.activeDeviceId;
        const carriedSnapshot = this.currentSnapshotEnvelope();
        this.hubState.epoch += 1;
        this.hubState.activeDeviceId = targetId;
        this.hubState.activeDeviceMeta = targetEntry.att.device;
        this.hubState.leaseExpiresAtMs = null;
        this.latestTickEnvelope = null;

        await this.state.storage.put("hubState", this.hubState);
        await this.scheduleNextAlarm();

        this.broadcastToAuthenticated({
          v: CONNECT_PROTOCOL_VERSION,
          type: "TRANSFER_GRANTED",
          hubId: this.hubMeta.hubId,
          transferId: id,
          previousActiveDeviceId,
          newActiveDeviceId: targetId,
          epoch: this.hubState.epoch,
          serverMs: now,
          carriedSnapshotEnvelope: carriedSnapshot,
          transferEnvelope: msg,
        });
        this.broadcastPresence();
        return;
      }

      case "PRESENCE": {
        // Allow device to update headless / name without hitting storage.put.
        if (msg.device && typeof msg.device === "object") {
          me.device = sanitizeDeviceMeta(msg.device);
          ws.serializeAttachment(me);
          if (this.hubState.activeDeviceId === me.deviceId) {
            this.hubState.activeDeviceMeta = me.device;
          }
          this.broadcastPresence();
        }
        return;
      }

      case "REVOKE_HUB": {
        const hubRevokeSig = msg.hubRevokeSig;
        const pkHubBytes = base64UrlDecode(this.hubMeta.pkHub);
        const revokeSigBytes =
          typeof hubRevokeSig === "string" ? base64UrlDecode(hubRevokeSig) : null;
        if (!pkHubBytes || !revokeSigBytes) {
          this.sendError(ws, "AUTH_FAILED", "Missing or invalid hubRevokeSig", refId, false);
          return;
        }
        const revokeOk = await verifyEd25519(
          pkHubBytes,
          `REVOKE|${hubId}|${id}|${ts}`,
          revokeSigBytes,
        );
        if (!revokeOk) {
          this.sendError(ws, "AUTH_FAILED", "Invalid hub revocation signature", refId, false);
          return;
        }

        this.hubMeta.revoked = true;
        this.hubState = {
          epoch: this.hubState.epoch + 1,
          activeDeviceId: null,
          activeDeviceMeta: null,
          leaseExpiresAtMs: null,
          latestFullSnapshotEnvelope: null,
        };
        this.latestTickEnvelope = null;

        await this.state.storage.put("hubMeta", this.hubMeta);
        await this.state.storage.delete("hubState");

        for (const entry of this.authenticatedSockets()) {
          this.sendError(entry.ws, "HUB_REVOKED", "Hub was revoked by owner", refId, false);
          this.closeSocket(entry.ws, 4010, "hub_revoked");
        }
        return;
      }

      default:
        this.sendError(ws, "PROTOCOL_UNSUPPORTED", `Unknown message type: ${type}`, refId, false);
    }
  }

  async alarm(): Promise<void> {
    await this.loaded;
    await this.enforceTimeouts();
    await this.scheduleNextAlarm();
  }

  async webSocketClose(ws: WebSocket, code: number, _reason: string, _wasClean: boolean): Promise<void> {
    await this.loaded;
    await this.handleSocketGone(ws);
    this.closeSocket(
      ws,
      code >= 1000 && code < 5000 && code !== 1005 && code !== 1006 ? code : 1000,
      "bye",
    );
  }

  async webSocketError(ws: WebSocket, _error: unknown): Promise<void> {
    await this.loaded;
    await this.handleSocketGone(ws);
    this.closeSocket(ws, 1011, "error");
  }

  private async handleSocketGone(ws: WebSocket): Promise<void> {
    const me = this.attachmentOf(ws);
    if (!me || !me.authenticated) return;

    const remainingSameDevice = this.authenticatedSockets(ws).some(
      (entry) => entry.att.deviceId === me.deviceId,
    );
    if (!remainingSameDevice && this.hubState.activeDeviceId === me.deviceId) {
      const now = this.nowFn();
      this.hubState.leaseExpiresAtMs = now + CONNECT_OFFLINE_GRACE_MS;
      await this.state.storage.put("hubState", this.hubState);
      await this.scheduleNextAlarm();
    }

    this.broadcastPresence(ws);
  }

  private async enforceTimeouts(): Promise<void> {
    const now = this.nowFn();
    // 1. Evict sockets that failed to complete HELLO within 5s.
    for (const ws of this.state.getWebSockets()) {
      const att = this.attachmentOf(ws);
      if (att && !att.authenticated && now - att.challengeIssuedAtMs > CONNECT_HELLO_TIMEOUT_MS) {
        this.sendError(ws, "AUTH_FAILED", "HELLO handshake timed out", null, true);
        this.closeSocket(ws, 4001, "hello_timeout");
      }
    }

    // 2. Expire 15s offline_grace lease for disconnected activeDevice.
    if (
      this.hubState.activeDeviceId !== null &&
      this.hubState.leaseExpiresAtMs !== null &&
      now >= this.hubState.leaseExpiresAtMs
    ) {
      const isBackOnline = this.findSocketByDeviceId(this.hubState.activeDeviceId) !== null;
      this.hubState.leaseExpiresAtMs = null;
      if (!isBackOnline) {
        this.hubState.activeDeviceId = null;
        this.hubState.activeDeviceMeta = null;
      }
      await this.state.storage.put("hubState", this.hubState);
      this.broadcastPresence();
    }
  }

  private async scheduleNextAlarm(): Promise<void> {
    let earliest: number | null = null;
    for (const ws of this.state.getWebSockets()) {
      const att = this.attachmentOf(ws);
      if (att && !att.authenticated) {
        const deadline = att.challengeIssuedAtMs + CONNECT_HELLO_TIMEOUT_MS;
        earliest = earliest === null ? deadline : Math.min(earliest, deadline);
      }
    }
    if (this.hubState.leaseExpiresAtMs !== null) {
      earliest =
        earliest === null
          ? this.hubState.leaseExpiresAtMs
          : Math.min(earliest, this.hubState.leaseExpiresAtMs);
    }
    if (earliest !== null) {
      try {
        await this.state.storage.setAlarm(earliest);
      } catch {
        /* ignore alarm errors in minimal test harnesses */
      }
    }
  }

  private currentSnapshotEnvelope(): Record<string, unknown> | null {
    return this.latestTickEnvelope ?? this.hubState.latestFullSnapshotEnvelope;
  }

  private buildPeerList(except?: WebSocket): Array<Record<string, unknown>> {
    const peers: Array<Record<string, unknown>> = [];
    const seenIds = new Set<string>();
    for (const { att } of this.authenticatedSockets(except)) {
      if (seenIds.has(att.deviceId)) continue;
      seenIds.add(att.deviceId);
      const isActive = this.hubState.activeDeviceId === att.deviceId;
      peers.push({
        deviceId: att.deviceId,
        name: att.device?.name ?? "Pawse Device",
        platform: att.device?.platform ?? "unknown",
        appVersion: att.device?.appVersion ?? "0.0.0",
        role: isActive ? "active" : "standby",
        online: true,
        headless: att.device?.headless === true,
        capabilities: att.device?.capabilities ?? sanitizeCapabilities({}),
        lastSeenMs: att.lastSeenMs,
      });
    }

    // Surface disconnected active device during its 15s offline_grace lease.
    if (
      this.hubState.activeDeviceId !== null &&
      this.hubState.leaseExpiresAtMs !== null &&
      !seenIds.has(this.hubState.activeDeviceId)
    ) {
      const meta = this.hubState.activeDeviceMeta;
      peers.push({
        deviceId: this.hubState.activeDeviceId,
        name: meta?.name ?? "Pawse Device",
        platform: meta?.platform ?? "unknown",
        appVersion: meta?.appVersion ?? "0.0.0",
        role: "offline_grace",
        online: false,
        headless: meta?.headless === true,
        capabilities: meta?.capabilities ?? sanitizeCapabilities({}),
        lastSeenMs: this.hubState.leaseExpiresAtMs - CONNECT_OFFLINE_GRACE_MS,
      });
    }

    return peers;
  }

  private broadcastPresence(except?: WebSocket): void {
    if (!this.hubMeta) return;
    const payload = {
      v: CONNECT_PROTOCOL_VERSION,
      type: "PRESENCE",
      hubId: this.hubMeta.hubId,
      epoch: this.hubState.epoch,
      activeDeviceId: this.hubState.activeDeviceId,
      leaseExpiresAtMs: this.hubState.leaseExpiresAtMs,
      serverMs: this.nowFn(),
      peers: this.buildPeerList(except),
    };
    this.broadcastToAuthenticated(payload, except);
  }

  private authenticatedSockets(
    except?: WebSocket,
  ): Array<{ ws: WebSocket; att: ConnectAttachment }> {
    const out: Array<{ ws: WebSocket; att: ConnectAttachment }> = [];
    for (const ws of this.state.getWebSockets()) {
      if (ws === except) continue;
      const att = this.attachmentOf(ws);
      if (att && att.authenticated) {
        out.push({ ws, att });
      }
    }
    return out;
  }

  private findEntryByDeviceId(
    deviceId: string,
  ): { ws: WebSocket; att: ConnectAttachment } | null {
    for (const entry of this.authenticatedSockets()) {
      if (entry.att.deviceId === deviceId) return entry;
    }
    return null;
  }

  private findSocketByDeviceId(deviceId: string): WebSocket | null {
    return this.findEntryByDeviceId(deviceId)?.ws ?? null;
  }

  private attachmentOf(ws: WebSocket): ConnectAttachment | null {
    try {
      return (ws.deserializeAttachment() as ConnectAttachment | null) ?? null;
    } catch {
      return null;
    }
  }

  private send(ws: WebSocket, payload: unknown): void {
    try {
      ws.send(JSON.stringify(payload));
    } catch {
      /* peer gone */
    }
  }

  private sendError(
    ws: WebSocket,
    code: string,
    message: string,
    refId: string | null,
    retryable: boolean,
  ): void {
    this.send(ws, {
      v: CONNECT_PROTOCOL_VERSION,
      type: "ERROR",
      id: `err_${randomHex(6)}`,
      refId,
      code,
      message,
      retryable,
      retryAfterMs: 0,
      currentEpoch: this.hubState.epoch,
      activeDeviceId: this.hubState.activeDeviceId,
    });
  }

  private broadcastToAuthenticated(payload: unknown, except?: WebSocket): void {
    const text = JSON.stringify(payload);
    for (const { ws } of this.authenticatedSockets(except)) {
      try {
        ws.send(text);
      } catch {
        /* peer gone */
      }
    }
  }

  private closeSocket(ws: WebSocket, code: number, reason: string): void {
    try {
      ws.close(code, reason);
    } catch {
      /* already closed */
    }
  }
}
