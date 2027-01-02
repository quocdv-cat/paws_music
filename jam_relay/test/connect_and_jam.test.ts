import assert from "node:assert/strict";
import { describe, it } from "node:test";
import worker, { ConnectHub, JamRoom } from "../src/index.ts";
import {
  CONNECT_HELLO_TIMEOUT_MS,
  CONNECT_MAX_PEERS,
  CONNECT_OFFLINE_GRACE_MS,
  base64UrlDecode,
  base64UrlEncode,
  buildCanonicalAad,
  buildSigningInput,
  computeHubId,
  verifyEd25519,
} from "../src/connect_hub.ts";

const enc = new TextEncoder();

// ---------------------------------------------------------------------------
// Minimal Cloudflare Workers Runtime Polyfills (in-process, zero network)
// ---------------------------------------------------------------------------

const NativeResponse = globalThis.Response;

class CfResponse extends NativeResponse {
  readonly cfStatus: number;
  readonly webSocket?: MockWebSocket;

  constructor(body?: BodyInit | null, init?: ResponseInit & { webSocket?: MockWebSocket }) {
    const requestedStatus = init?.status ?? 200;
    if (requestedStatus === 101) {
      super(null, { ...init, status: 200 });
      this.cfStatus = 101;
      this.webSocket = init?.webSocket;
    } else {
      super(body, init);
      this.cfStatus = requestedStatus;
      this.webSocket = init?.webSocket;
    }
  }

  override get status(): number {
    return this.cfStatus;
  }
}

(globalThis as unknown as Record<string, unknown>).Response = CfResponse;

class MockWebSocket {
  sent: Array<Record<string, unknown>> = [];
  closed = false;
  closeCode: number | null = null;
  closeReason: string | null = null;
  private attachment: unknown = null;
  peer!: MockWebSocket;

  send(data: string): void {
    if (this.closed) throw new Error("socket closed");
    this.peer.sent.push(JSON.parse(data) as Record<string, unknown>);
  }

  close(code = 1000, reason = ""): void {
    if (this.closed) return;
    this.closed = true;
    this.closeCode = code;
    this.closeReason = reason;
    this.peer.closed = true;
    this.peer.closeCode = code;
    this.peer.closeReason = reason;
  }

  serializeAttachment(value: unknown): void {
    this.attachment = structuredClone(value);
  }

  deserializeAttachment(): unknown {
    return this.attachment === null ? null : structuredClone(this.attachment);
  }

  takeAll(): Array<Record<string, unknown>> {
    const copy = [...this.sent];
    this.sent.length = 0;
    return copy;
  }
}

class MockWebSocketPair {
  0: MockWebSocket;
  1: MockWebSocket;
  constructor() {
    const a = new MockWebSocket();
    const b = new MockWebSocket();
    a.peer = b;
    b.peer = a;
    this[0] = a;
    this[1] = b;
  }
}

(globalThis as unknown as Record<string, unknown>).WebSocketPair = MockWebSocketPair;

class MockStorage {
  private readonly data = new Map<string, unknown>();
  putCount = 0;
  alarmAt: number | null = null;

  async get<T>(key: string): Promise<T | undefined> {
    const v = this.data.get(key);
    return v === undefined ? undefined : (structuredClone(v) as T);
  }

  async put(key: string, value: unknown): Promise<void> {
    this.putCount++;
    this.data.set(key, structuredClone(value));
  }

  async delete(key: string): Promise<boolean> {
    return this.data.delete(key);
  }

  async setAlarm(scheduledTime: number | Date): Promise<void> {
    this.alarmAt = typeof scheduledTime === "number" ? scheduledTime : scheduledTime.getTime();
  }
}

class MockDoState {
  readonly storage = new MockStorage();
  private readonly sockets: MockWebSocket[] = [];

  async blockConcurrencyWhile<T>(fn: () => Promise<T>): Promise<T> {
    return fn();
  }

  acceptWebSocket(ws: MockWebSocket): void {
    this.sockets.push(ws);
  }

  getWebSockets(): MockWebSocket[] {
    return this.sockets.filter((s) => !s.closed);
  }
}

// ---------------------------------------------------------------------------
// Crypto test helpers (WebCrypto Ed25519 + HKDF-SHA256 + AES-256-GCM + HMAC)
// ---------------------------------------------------------------------------

interface EdKeyPair {
  privateKey: CryptoKey;
  publicKey: CryptoKey;
  pubBytes: Uint8Array;
  pubB64: string;
}

async function genEd25519(): Promise<EdKeyPair> {
  const kp = (await crypto.subtle.generateKey(
    { name: "Ed25519" },
    true,
    ["sign", "verify"],
  )) as CryptoKeyPair;
  const pubBytes = new Uint8Array(await crypto.subtle.exportKey("raw", kp.publicKey));
  return {
    privateKey: kp.privateKey,
    publicKey: kp.publicKey,
    pubBytes,
    pubB64: base64UrlEncode(pubBytes),
  };
}

async function signEd(kp: EdKeyPair, msg: string): Promise<string> {
  const sig = new Uint8Array(
    await crypto.subtle.sign("Ed25519", kp.privateKey, enc.encode(msg)),
  );
  return base64UrlEncode(sig);
}

interface TestPeer {
  deviceId: string;
  kp: EdKeyPair;
  clientWs: MockWebSocket;
  serverWs: MockWebSocket;
  sessionId: string;
  seq: number;
}

async function createHubFixture() {
  let nowMs = 1_800_000_000_000;
  const state = new MockDoState();
  const hub = new ConnectHub(
    state as unknown as DurableObjectState,
    {},
    { nowFn: () => nowMs },
  );
  const hubKey = await genEd25519();
  const hubId = await computeHubId(hubKey.pubBytes);

  const initPayload = {
    hubId,
    pkHub: hubKey.pubB64,
    ts: nowMs,
    proofSig: await signEd(hubKey, `CREATE|${hubId}|${nowMs}`),
  };
  const initResp = await hub.fetch(
    new Request("https://connect-hub/init", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(initPayload),
    }),
  );
  assert.equal(initResp.status, 201);

  async function connectPeer(deviceId: string, name = deviceId): Promise<TestPeer> {
    const kp = await genEd25519();
    const resp = (await hub.fetch(
      new Request(`https://relay.test/connect/v1/hubs/${hubId}/ws`, {
        headers: { Upgrade: "websocket" },
      }),
    )) as unknown as CfResponse;
    assert.equal(resp.status, 101);
    const clientWs = resp.webSocket!;
    const serverWs = clientWs.peer;
    const [challenge] = clientWs.takeAll();
    assert.equal(challenge.type, "CHALLENGE");
    const nonce = challenge.nonce as string;

    const certIssuedAtMs = nowMs - 1_000;
    const deviceCert = await signEd(
      hubKey,
      `PAWSE-CERT-V1|${hubId}|${deviceId}|${kp.pubB64}|${certIssuedAtMs}`,
    );
    const helloInput = `HELLO|${hubId}|${deviceId}|${nonce}|${nowMs}`;
    const hello = {
      v: 1,
      type: "HELLO",
      id: `hello_${deviceId}`,
      hubId,
      from: deviceId,
      ts: nowMs,
      nonce,
      pkDev: kp.pubB64,
      deviceCert,
      certIssuedAtMs,
      hubProof: await signEd(hubKey, helloInput),
      sig: await signEd(kp, helloInput),
      device: {
        name,
        platform: "android",
        appVersion: "2.1.1",
        headless: false,
        capabilities: {
          canPlayYtm: true,
          canPlayLocal: true,
          supportsE2ee: true,
          supportsVolumeControl: true,
          maxBitrateKbps: 256,
        },
      },
    };
    await hub.webSocketMessage(serverWs as unknown as WebSocket, JSON.stringify(hello));
    const msgs = clientWs.takeAll();
    const welcome = msgs.find((m) => m.type === "WELCOME");
    assert.ok(welcome, "Expected WELCOME frame");
    return {
      deviceId,
      kp,
      clientWs,
      serverWs,
      sessionId: welcome.sessionId as string,
      seq: 0,
    };
  }

  async function buildSignedEnvelope(
    peer: TestPeer,
    opts: {
      type: string;
      id: string;
      epoch: number;
      to?: string | null;
      enc?: "aes-256-gcm" | "none";
      bodyObj: Record<string, unknown>;
      extra?: Record<string, unknown>;
      overrideSeq?: number;
      overrideTs?: number;
      overrideSessionId?: string;
    },
  ): Promise<Record<string, unknown>> {
    const seq = opts.overrideSeq ?? ++peer.seq;
    const ts = opts.overrideTs ?? nowMs;
    const sessionId = opts.overrideSessionId ?? peer.sessionId;
    const encMode = opts.enc ?? "aes-256-gcm";

    let iv: string | null = null;
    let bodyStr: string;
    const header = {
      sessionId,
      type: opts.type,
      id: opts.id,
      hubId,
      from: peer.deviceId,
      to: opts.to ?? null,
      epoch: opts.epoch,
      seq,
      ts,
      enc: encMode,
    };

    if (encMode === "aes-256-gcm") {
      const ivBytes = new Uint8Array(12);
      crypto.getRandomValues(ivBytes);
      iv = base64UrlEncode(ivBytes);
      const aesKey = await crypto.subtle.importKey(
        "raw",
        new Uint8Array(32).fill(7),
        { name: "AES-GCM" },
        false,
        ["encrypt"],
      );
      const aad = enc.encode(buildCanonicalAad(header));
      const ct = new Uint8Array(
        await crypto.subtle.encrypt(
          { name: "AES-GCM", iv: ivBytes, additionalData: aad },
          aesKey,
          enc.encode(JSON.stringify(opts.bodyObj)),
        ),
      );
      bodyStr = base64UrlEncode(ct);
    } else {
      bodyStr = base64UrlEncode(enc.encode(JSON.stringify(opts.bodyObj)));
    }

    const signingInput = buildSigningInput(header, iv, bodyStr);
    const sig = await signEd(peer.kp, signingInput);

    return {
      v: 1,
      type: opts.type,
      id: opts.id,
      hubId,
      from: peer.deviceId,
      ...(opts.to ? { to: opts.to } : {}),
      sessionId,
      epoch: opts.epoch,
      seq,
      ts,
      enc: encMode,
      ...(iv ? { iv } : {}),
      body: bodyStr,
      mac: base64UrlEncode(new Uint8Array(32).fill(1)),
      sig,
      ...(opts.extra ?? {}),
    };
  }

  return {
    hub,
    state,
    hubKey,
    hubId,
    getNow: () => nowMs,
    advance: (ms: number) => {
      nowMs += ms;
    },
    connectPeer,
    buildSignedEnvelope,
  };
}

// ---------------------------------------------------------------------------
// Test Suites
// ---------------------------------------------------------------------------

describe("Pawse Connect v1 — ConnectHub Durable Object", () => {
  it("enforces self-certifying hubId and Ed25519 proofSig on POST /connect/v1/hubs", async () => {
    const nowMs = 1_800_000_000_000;
    const state = new MockDoState();
    const hub = new ConnectHub(
      state as unknown as DurableObjectState,
      {},
      { nowFn: () => nowMs },
    );
    const hubKey = await genEd25519();
    const validHubId = await computeHubId(hubKey.pubBytes);
    assert.equal(validHubId.length, 22);

    // 1. Mismatched hubId -> 400
    const badHubId = "AAAAAAAAAAAAAAAAAAAAAA";
    const badIdResp = await hub.fetch(
      new Request("https://connect-hub/init", {
        method: "POST",
        body: JSON.stringify({
          hubId: badHubId,
          pkHub: hubKey.pubB64,
          ts: nowMs,
          proofSig: await signEd(hubKey, `CREATE|${badHubId}|${nowMs}`),
        }),
      }),
    );
    assert.equal(badIdResp.status, 400);

    // 2. Wrong signature -> 401
    const otherKey = await genEd25519();
    const badSigResp = await hub.fetch(
      new Request("https://connect-hub/init", {
        method: "POST",
        body: JSON.stringify({
          hubId: validHubId,
          pkHub: hubKey.pubB64,
          ts: nowMs,
          proofSig: await signEd(otherKey, `CREATE|${validHubId}|${nowMs}`),
        }),
      }),
    );
    assert.equal(badSigResp.status, 401);

    // 3. Valid create -> 201, then idempotent -> 200
    const goodPayload = JSON.stringify({
      hubId: validHubId,
      pkHub: hubKey.pubB64,
      ts: nowMs,
      proofSig: await signEd(hubKey, `CREATE|${validHubId}|${nowMs}`),
    });
    const createdResp = await hub.fetch(
      new Request("https://connect-hub/init", { method: "POST", body: goodPayload }),
    );
    assert.equal(createdResp.status, 201);
    const createdJson = (await createdResp.json()) as Record<string, unknown>;
    assert.equal(createdJson.created, true);

    const idemResp = await hub.fetch(
      new Request("https://connect-hub/init", { method: "POST", body: goodPayload }),
    );
    assert.equal(idemResp.status, 200);
    const idemJson = (await idemResp.json()) as Record<string, unknown>;
    assert.equal(idemJson.created, false);
  });

  it("handles CHALLENGE -> HELLO -> WELCOME, rejects invalid cert/timeout, and caps at 8 peers", async () => {
    const f = await createHubFixture();

    // Bad deviceCert rejected
    const rogueKey = await genEd25519();
    const devKey = await genEd25519();
    const badResp = (await f.hub.fetch(
      new Request(`https://relay.test/connect/v1/hubs/${f.hubId}/ws`, {
        headers: { Upgrade: "websocket" },
      }),
    )) as unknown as CfResponse;
    const badClient = badResp.webSocket!;
    const [ch] = badClient.takeAll();
    const now = f.getNow();
    await f.hub.webSocketMessage(
      badClient.peer as unknown as WebSocket,
      JSON.stringify({
        v: 1,
        type: "HELLO",
        id: "h1",
        hubId: f.hubId,
        from: "dev_rogue",
        ts: now,
        nonce: ch.nonce,
        pkDev: devKey.pubB64,
        deviceCert: await signEd(rogueKey, `PAWSE-CERT-V1|${f.hubId}|dev_rogue|${devKey.pubB64}|${now}`),
        certIssuedAtMs: now,
        hubProof: await signEd(f.hubKey, `HELLO|${f.hubId}|dev_rogue|${ch.nonce}|${now}`),
        sig: await signEd(devKey, `HELLO|${f.hubId}|dev_rogue|${ch.nonce}|${now}`),
      }),
    );
    const errMsgs = badClient.takeAll();
    assert.equal(errMsgs[0].code, "CERT_INVALID");
    assert.equal(badClient.closed, true);

    // Timeout > 5s rejected
    const slowResp = (await f.hub.fetch(
      new Request(`https://relay.test/connect/v1/hubs/${f.hubId}/ws`, {
        headers: { Upgrade: "websocket" },
      }),
    )) as unknown as CfResponse;
    const slowClient = slowResp.webSocket!;
    slowClient.takeAll();
    f.advance(CONNECT_HELLO_TIMEOUT_MS + 100);
    await f.hub.alarm();
    assert.equal(slowClient.closed, true);
    assert.equal(slowClient.closeCode, 4001);

    // Connect 8 peers successfully, 9th rejected with HUB_FULL
    for (let i = 1; i <= CONNECT_MAX_PEERS; i++) {
      await f.connectPeer(`dev_peer_${i}`);
    }
    const ninthResp = (await f.hub.fetch(
      new Request(`https://relay.test/connect/v1/hubs/${f.hubId}/ws`, {
        headers: { Upgrade: "websocket" },
      }),
    )) as unknown as CfResponse;
    const ninthClient = ninthResp.webSocket!;
    const [ch9] = ninthClient.takeAll();
    const k9 = await genEd25519();
    const t9 = f.getNow();
    await f.hub.webSocketMessage(
      ninthClient.peer as unknown as WebSocket,
      JSON.stringify({
        v: 1,
        type: "HELLO",
        id: "h9",
        hubId: f.hubId,
        from: "dev_peer_9",
        ts: t9,
        nonce: ch9.nonce,
        pkDev: k9.pubB64,
        deviceCert: await signEd(f.hubKey, `PAWSE-CERT-V1|${f.hubId}|dev_peer_9|${k9.pubB64}|${t9}`),
        certIssuedAtMs: t9,
        hubProof: await signEd(f.hubKey, `HELLO|${f.hubId}|dev_peer_9|${ch9.nonce}|${t9}`),
        sig: await signEd(k9, `HELLO|${f.hubId}|dev_peer_9|${ch9.nonce}|${t9}`),
      }),
    );
    assert.equal(ninthClient.takeAll()[0].code, "HUB_FULL");
    assert.equal(ninthClient.closed, true);
  });

  it("answers PING/PONG and relays opaque E2EE ticks with ZERO storage.put calls, blocking replays", async () => {
    const f = await createHubFixture();
    const android = await f.connectPeer("dev_android_1", "Pixel 6a");
    const desktop = await f.connectPeer("dev_desktop_1", "Windows PC");
    android.clientWs.takeAll();
    desktop.clientWs.takeAll();

    const putsBeforePing = f.state.storage.putCount;
    await f.hub.webSocketMessage(
      android.serverWs as unknown as WebSocket,
      JSON.stringify({ v: 1, type: "PING", seq: 1, t1: f.getNow() - 12 }),
    );
    const [pong] = android.clientWs.takeAll();
    assert.equal(pong.type, "PONG");
    assert.equal(pong.t2, f.getNow());
    assert.equal(pong.t3, f.getNow());
    assert.equal(f.state.storage.putCount, putsBeforePing, "PING must NEVER write DO storage");

    // Full STATE_SNAPSHOT writes once and forwards opaque ciphertext verbatim
    const fullSnap = await f.buildSignedEnvelope(android, {
      type: "STATE_SNAPSHOT",
      id: "snap_1",
      epoch: 1,
      bodyObj: { title: "Secret Song", positionMs: 12000, queue: [{ vid: "dQw4w9WgXcQ" }] },
    });
    await f.hub.webSocketMessage(android.serverWs as unknown as WebSocket, JSON.stringify(fullSnap));
    assert.equal(f.state.storage.putCount, putsBeforePing + 1);
    const [relayedSnap] = desktop.clientWs.takeAll();
    assert.equal(relayedSnap.type, "STATE_SNAPSHOT");
    assert.equal(relayedSnap.body, fullSnap.body);
    assert.equal(relayedSnap.iv, fullSnap.iv);

    // Lightweight STATE_TICK (queueOmitted: true) MUST NOT write storage!
    const putsBeforeTick = f.state.storage.putCount;
    const tickSnap = await f.buildSignedEnvelope(android, {
      type: "STATE_SNAPSHOT",
      id: "tick_1",
      epoch: 1,
      bodyObj: { positionMs: 17000, queueOmitted: true },
      extra: { queueOmitted: true },
    });
    await f.hub.webSocketMessage(android.serverWs as unknown as WebSocket, JSON.stringify(tickSnap));
    assert.equal(f.state.storage.putCount, putsBeforeTick, "STATE_TICK must NEVER write DO storage");
    const [relayedTick] = desktop.clientWs.takeAll();
    assert.equal(relayedTick.id, "tick_1");

    // Replay with same seq must be rejected with REPLAY_DETECTED
    await f.hub.webSocketMessage(android.serverWs as unknown as WebSocket, JSON.stringify(tickSnap));
    const [replayErr] = android.clientWs.takeAll();
    assert.equal(replayErr.type, "ERROR");
    assert.equal(replayErr.code, "REPLAY_DETECTED");

    // Tampered signature must be rejected with INVALID_SIGNATURE
    const badEnv = await f.buildSignedEnvelope(android, {
      type: "STATE_SNAPSHOT",
      id: "snap_bad",
      epoch: 1,
      bodyObj: { positionMs: 22000 },
    });
    badEnv.body = base64UrlEncode(enc.encode("tampered"));
    await f.hub.webSocketMessage(android.serverWs as unknown as WebSocket, JSON.stringify(badEnv));
    const [sigErr] = android.clientWs.takeAll();
    assert.equal(sigErr.type, "ERROR");
    assert.equal(sigErr.code, "INVALID_SIGNATURE");
  });

  it("serializes competing TRANSFER_TO atomically (1 wins epoch+1, loser gets EPOCH_CONFLICT)", async () => {
    const f = await createHubFixture();
    const android = await f.connectPeer("dev_android_1", "Pixel 6a");
    const desktop = await f.connectPeer("dev_desktop_1", "Windows PC");
    const tablet = await f.connectPeer("dev_tablet_1", "Tablet");
    android.clientWs.takeAll();
    desktop.clientWs.takeAll();
    tablet.clientWs.takeAll();

    // Publish an initial snapshot on epoch 1 so TRANSFER_GRANTED carries it.
    const snap = await f.buildSignedEnvelope(android, {
      type: "STATE_SNAPSHOT",
      id: "snap_init",
      epoch: 1,
      bodyObj: { positionMs: 42000, videoId: "dQw4w9WgXcQ" },
    });
    await f.hub.webSocketMessage(android.serverWs as unknown as WebSocket, JSON.stringify(snap));
    desktop.clientWs.takeAll();
    tablet.clientWs.takeAll();

    // Both desktop and tablet race to claim transfer at expectedEpoch = 1.
    const winTransfer = await f.buildSignedEnvelope(desktop, {
      type: "TRANSFER_TO",
      id: "tx_desktop",
      to: desktop.deviceId,
      epoch: 1,
      bodyObj: { transferId: "tx_desktop", targetDeviceId: desktop.deviceId, expectedEpoch: 1 },
    });
    const loseTransfer = await f.buildSignedEnvelope(tablet, {
      type: "TRANSFER_TO",
      id: "tx_tablet",
      to: tablet.deviceId,
      epoch: 1,
      bodyObj: { transferId: "tx_tablet", targetDeviceId: tablet.deviceId, expectedEpoch: 1 },
    });

    await f.hub.webSocketMessage(desktop.serverWs as unknown as WebSocket, JSON.stringify(winTransfer));
    await f.hub.webSocketMessage(tablet.serverWs as unknown as WebSocket, JSON.stringify(loseTransfer));

    const androidMsgs = android.clientWs.takeAll();
    const granted = androidMsgs.find((m) => m.type === "TRANSFER_GRANTED");
    assert.ok(granted);
    assert.equal(granted.epoch, 2);
    assert.equal(granted.newActiveDeviceId, desktop.deviceId);
    assert.equal(granted.previousActiveDeviceId, android.deviceId);
    assert.equal((granted.carriedSnapshotEnvelope as Record<string, unknown>).id, "snap_init");

    const tabletMsgs = tablet.clientWs.takeAll();
    const conflict = tabletMsgs.find((m) => m.type === "ERROR" && m.code === "EPOCH_CONFLICT");
    assert.ok(conflict, "Second concurrent TRANSFER_TO must receive EPOCH_CONFLICT");
    assert.equal(conflict.currentEpoch, 2);
    assert.equal(conflict.activeDeviceId, desktop.deviceId);
  });

  it("preserves active lease during 15s offline_grace and releases after alarm expires", async () => {
    const f = await createHubFixture();
    const android = await f.connectPeer("dev_android_1", "Pixel 6a");
    const desktop = await f.connectPeer("dev_desktop_1", "Windows PC");
    desktop.clientWs.takeAll();

    // Active device drops socket -> enters offline_grace for 15s
    await f.hub.webSocketClose(android.serverWs as unknown as WebSocket, 1006, "", false);
    const [gracePresence] = desktop.clientWs.takeAll();
    assert.equal(gracePresence.type, "PRESENCE");
    assert.equal(gracePresence.activeDeviceId, android.deviceId);
    const peers = gracePresence.peers as Array<Record<string, unknown>>;
    const gracePeer = peers.find((p) => p.deviceId === android.deviceId);
    assert.equal(gracePeer?.role, "offline_grace");
    assert.equal(gracePeer?.online, false);

    // Reconnect within 10s -> keeps epoch 1!
    f.advance(10_000);
    const androidReconnected = await f.connectPeer("dev_android_1", "Pixel 6a");
    desktop.clientWs.takeAll();
    const snapAfterReconnect = await f.buildSignedEnvelope(androidReconnected, {
      type: "STATE_SNAPSHOT",
      id: "snap_after_grace",
      epoch: 1,
      bodyObj: { positionMs: 55000 },
    });
    await f.hub.webSocketMessage(
      androidReconnected.serverWs as unknown as WebSocket,
      JSON.stringify(snapAfterReconnect),
    );
    assert.equal(desktop.clientWs.takeAll()[0].id, "snap_after_grace");

    // Now disconnect and exceed 15s -> alarm clears activeDeviceId
    await f.hub.webSocketClose(androidReconnected.serverWs as unknown as WebSocket, 1001, "", true);
    desktop.clientWs.takeAll();
    f.advance(CONNECT_OFFLINE_GRACE_MS + 500);
    await f.hub.alarm();
    const [postGracePresence] = desktop.clientWs.takeAll();
    assert.equal(postGracePresence.type, "PRESENCE");
    assert.equal(postGracePresence.activeDeviceId, null);
  });

  it("supports hub revocation signed by sk_hub and rejects subsequent connections", async () => {
    const f = await createHubFixture();
    const android = await f.connectPeer("dev_android_1");
    const desktop = await f.connectPeer("dev_desktop_1");
    android.clientWs.takeAll();
    desktop.clientWs.takeAll();

    const ts = f.getNow();
    const revokeEnv = await f.buildSignedEnvelope(android, {
      type: "REVOKE_HUB",
      id: "rev_1",
      epoch: 1,
      bodyObj: { reason: "lost_device" },
      overrideTs: ts,
      extra: {
        hubRevokeSig: await signEd(f.hubKey, `REVOKE|${f.hubId}|rev_1|${ts}`),
      },
    });
    await f.hub.webSocketMessage(android.serverWs as unknown as WebSocket, JSON.stringify(revokeEnv));
    assert.equal(desktop.clientWs.closed, true);
    assert.equal(desktop.clientWs.closeCode, 4010);

    const afterRevoke = await f.hub.fetch(
      new Request(`https://relay.test/connect/v1/hubs/${f.hubId}/ws`, {
        headers: { Upgrade: "websocket" },
      }),
    );
    assert.equal(afterRevoke.status, 410);
  });

  it("routes POST /connect/v1/hubs, WS COMMAND/COMMAND_ACK, TARGET_OFFLINE, enc=none, and fresh sessionId seq=1 after reconnect", async () => {
    const hubs = new Map<string, ConnectHub>();
    let nowMs = 1_800_000_000_000;
    const env = {
      JAM_ROOMS: {
        idFromName: (n: string) => n,
        get: () => {
          throw new Error("should not hit JAM_ROOMS");
        },
      },
      CONNECT_HUBS: {
        idFromName: (name: string) => name,
        get: (id: string) => {
          let hub = hubs.get(id);
          if (!hub) {
            hub = new ConnectHub(
              new MockDoState() as unknown as DurableObjectState,
              {},
              { nowFn: () => nowMs },
            );
            hubs.set(id, hub);
          }
          return hub;
        },
      },
    };

    const hubKey = await genEd25519();
    const hubId = await computeHubId(hubKey.pubBytes);
    const createResp = await worker.fetch(
      new Request("https://relay.test/connect/v1/hubs", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          hubId,
          pkHub: hubKey.pubB64,
          ts: nowMs,
          proofSig: await signEd(hubKey, `CREATE|${hubId}|${nowMs}`),
        }),
      }),
      env as never,
    );
    assert.equal(createResp.status, 201);

    // Non-websocket GET to /ws must return 426
    const noUpgrade = await worker.fetch(
      new Request(`https://relay.test/connect/v1/hubs/${hubId}/ws`),
      env as never,
    );
    assert.equal(noUpgrade.status, 426);

    const hub = hubs.get(hubId)!;
    const openAndAuth = async (deviceId: string) => {
      const kp = await genEd25519();
      const wsResp = (await worker.fetch(
        new Request(`https://relay.test/connect/v1/hubs/${hubId}/ws`, {
          headers: { Upgrade: "websocket" },
        }),
        env as never,
      )) as unknown as CfResponse;
      assert.equal(wsResp.status, 101);
      const clientWs = wsResp.webSocket!;
      const [ch] = clientWs.takeAll();
      const nonce = ch.nonce as string;
      const certTs = nowMs - 500;
      const helloInput = `HELLO|${hubId}|${deviceId}|${nonce}|${nowMs}`;
      await hub.webSocketMessage(
        clientWs.peer as unknown as WebSocket,
        JSON.stringify({
          v: 1,
          type: "HELLO",
          id: `hello_${deviceId}_${nowMs}`,
          hubId,
          from: deviceId,
          ts: nowMs,
          nonce,
          pkDev: kp.pubB64,
          deviceCert: await signEd(
            hubKey,
            `PAWSE-CERT-V1|${hubId}|${deviceId}|${kp.pubB64}|${certTs}`,
          ),
          certIssuedAtMs: certTs,
          hubProof: await signEd(hubKey, helloInput),
          sig: await signEd(kp, helloInput),
          device: { name: deviceId, platform: "android", appVersion: "2.1.1" },
        }),
      );
      const msgs = clientWs.takeAll();
      const welcome = msgs.find((m) => m.type === "WELCOME")!;
      return { deviceId, kp, clientWs, sessionId: welcome.sessionId as string };
    };

    const a = await openAndAuth("dev_alpha");
    const b = await openAndAuth("dev_beta");
    a.clientWs.takeAll();
    b.clientWs.takeAll();

    // Send COMMAND with enc="none" (base64url JSON body) from b -> a
    const bodyB64 = base64UrlEncode(
      enc.encode(JSON.stringify({ cmdId: "cmd_1", expectedEpoch: 1, action: "PAUSE", params: {} })),
    );
    const cmdHeader = {
      sessionId: b.sessionId,
      type: "COMMAND",
      id: "cmd_1",
      hubId,
      from: b.deviceId,
      to: a.deviceId,
      epoch: 1,
      seq: 1,
      ts: nowMs,
      enc: "none",
    };
    const cmdEnv = {
      v: 1,
      ...cmdHeader,
      body: bodyB64,
      mac: base64UrlEncode(new Uint8Array(32).fill(2)),
      sig: await signEd(b.kp, buildSigningInput(cmdHeader, null, bodyB64)),
    };
    await hub.webSocketMessage(b.clientWs.peer as unknown as WebSocket, JSON.stringify(cmdEnv));
    const [deliveredCmd] = a.clientWs.takeAll();
    assert.equal(deliveredCmd.type, "COMMAND");
    assert.equal(deliveredCmd.body, bodyB64);

    // COMMAND to offline device returns TARGET_OFFLINE
    const offlineHeader = { ...cmdHeader, id: "cmd_2", to: "dev_missing", seq: 2 };
    const offlineEnv = {
      v: 1,
      ...offlineHeader,
      body: bodyB64,
      mac: base64UrlEncode(new Uint8Array(32).fill(2)),
      sig: await signEd(b.kp, buildSigningInput(offlineHeader, null, bodyB64)),
    };
    await hub.webSocketMessage(b.clientWs.peer as unknown as WebSocket, JSON.stringify(offlineEnv));
    assert.equal(b.clientWs.takeAll()[0].code, "TARGET_OFFLINE");

    // Reconnect dev_beta -> receives new sessionId so seq=1 succeeds without REPLAY_DETECTED!
    nowMs += 1_000;
    const b2 = await openAndAuth("dev_beta");
    assert.notEqual(b2.sessionId, b.sessionId);
    a.clientWs.takeAll(); // drain PRESENCE broadcast from b2 joining
    const reconnectHeader = {
      sessionId: b2.sessionId,
      type: "COMMAND",
      id: "cmd_3",
      hubId,
      from: b2.deviceId,
      to: a.deviceId,
      epoch: 1,
      seq: 1,
      ts: nowMs,
      enc: "none",
    };
    const reconnectEnv = {
      v: 1,
      ...reconnectHeader,
      body: bodyB64,
      mac: base64UrlEncode(new Uint8Array(32).fill(2)),
      sig: await signEd(b2.kp, buildSigningInput(reconnectHeader, null, bodyB64)),
    };
    await hub.webSocketMessage(b2.clientWs.peer as unknown as WebSocket, JSON.stringify(reconnectEnv));
    const [deliveredAfterReconnect] = a.clientWs.takeAll();
    assert.equal(deliveredAfterReconnect.id, "cmd_3");
  });

  it("verifies cross-language Golden Test Vectors (CREATE, deviceCert, HELLO, E2EE sig, REVOKE)", async () => {
    const goldenHubId = "K8yqLXU0CJxI_kt4pPSfcg";
    const goldenPkHub = "U8bCy0mfjy0ArKvzdYSRw0RK0eq88G6MMANsCCWllqI";
    const goldenPkDev = "T9CZzNR9eJPf6ewkQU7LDZtUICMqrTDZHEZb4zy-ZcQ";
    const goldenTs = 1798855600123;
    const goldenProofSig =
      "nuraXJoxhu9C4reVMTOwZdzttvSaTV_lBeP64fDwbLb5nIMxM17SXAcSXHiqtCKdrHSY9gzuJg8aW7nW6qLsDg";
    const goldenDeviceCert =
      "LuDT3sVVnCGvDWu9SyfLzjv7USJJRop5ldWI_s3m-iFNmUmH7FhQa2KUg7qBVyXcVmbnYomCl1TqgcIzvGBeBw";
    const goldenRevokeSig =
      "83MtChrnp5Z0Mcw-cavInN4Q16q7kaCGg_4rYURGDyApGKRek3GP3MCFSOaq2rtzul5ODbMjFMJOYHbnKR_ZCQ";

    assert.equal(await computeHubId(base64UrlDecode(goldenPkHub)!), goldenHubId);
    assert.equal(
      await verifyEd25519(
        base64UrlDecode(goldenPkHub)!,
        `PAWSE-CERT-V1|${goldenHubId}|dev_android_golden01|${goldenPkDev}|1798855000000`,
        base64UrlDecode(goldenDeviceCert)!,
      ),
      true,
    );
    assert.equal(
      await verifyEd25519(
        base64UrlDecode(goldenPkDev)!,
        buildSigningInput(
          {
            sessionId: "ses_0123456789abcdef",
            type: "COMMAND",
            id: "msg_golden_0001",
            hubId: goldenHubId,
            from: "dev_android_golden01",
            to: "dev_desktop_golden02",
            epoch: 7,
            seq: 1,
            ts: goldenTs,
            enc: "aes-256-gcm",
          },
          "EBESExQVFhcYGRob",
          "7IqrHVM_b0PtFc3Vy8VPqPlsnNiLj8oPMF4CAdN4wTEKrHSXU52lh-8bYOaOUxH40ZiE88gx9xQBeGtv1kYmAebuCg3Z0Un7fscSqXO30ETfj8MWUzOlH-2UV0DuWTo-VxeX4YM0q8A",
        ),
        base64UrlDecode(
          "JywDSNwq5u4-COb0cRIQl36yEhIpFhSMy8_sjU0F38G64t0zxCjoLpy4omIN7NJMl7CVgKa4g8RmBvEklxMKBw",
        )!,
      ),
      true,
    );
    assert.equal(
      await verifyEd25519(
        base64UrlDecode(goldenPkHub)!,
        `REVOKE|${goldenHubId}|msg_revoke_1|${goldenTs}`,
        base64UrlDecode(goldenRevokeSig)!,
      ),
      true,
    );

    // End-to-end POST /connect/v1/hubs verification against ConnectHub DO
    const state = new MockDoState();
    const hub = new ConnectHub(state as unknown as DurableObjectState, {} as never, {
      nowFn: () => goldenTs,
    });
    const resp = await hub.fetch(
      new Request("https://connect-hub/init", {
        method: "POST",
        body: JSON.stringify({
          hubId: goldenHubId,
          pkHub: goldenPkHub,
          ts: goldenTs,
          proofSig: goldenProofSig,
        }),
      }),
    );
    assert.equal(resp.status, 201);
  });
});

describe("JamRoom v1 — Zero Regression Check", () => {
  it("preserves /health, /rooms, host/guest state/tick/ping/host_left behavior", async () => {
    const rooms = new Map<string, JamRoom>();
    const env = {
      JAM_ROOMS: {
        idFromName: (name: string) => name,
        get: (id: string) => {
          let room = rooms.get(id);
          if (!room) {
            room = new JamRoom(new MockDoState() as unknown as DurableObjectState, {} as never);
            rooms.set(id, room);
          }
          return room;
        },
      },
      CONNECT_HUBS: {
        idFromName: (name: string) => name,
        get: () => {
          throw new Error("should not hit CONNECT_HUBS");
        },
      },
    };

    const health = await worker.fetch(new Request("https://relay.test/health"), env as never);
    assert.equal(health.status, 200);
    const healthJson = (await health.json()) as Record<string, unknown>;
    assert.equal(healthJson.ok, true);

    const created = await worker.fetch(
      new Request("https://relay.test/rooms", { method: "POST" }),
      env as never,
    );
    assert.equal(created.status, 201);
    const { roomCode } = (await created.json()) as { roomCode: string };
    assert.match(roomCode, /^JM[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$/);

    const hostResp = (await worker.fetch(
      new Request(`https://relay.test/ws/${roomCode}?role=host`, {
        headers: { Upgrade: "websocket" },
      }),
      env as never,
    )) as unknown as CfResponse;
    assert.equal(hostResp.status, 101);
    const hostClient = hostResp.webSocket!;
    const [hostWelcome] = hostClient.takeAll();
    assert.equal(hostWelcome.t, "welcome");
    assert.equal(hostWelcome.role, "host");

    const guestResp = (await worker.fetch(
      new Request(`https://relay.test/ws/${roomCode}?role=guest`, {
        headers: { Upgrade: "websocket" },
      }),
      env as never,
    )) as unknown as CfResponse;
    assert.equal(guestResp.status, 101);
    const guestClient = guestResp.webSocket!;
    const [guestWelcome] = guestClient.takeAll();
    assert.equal(guestWelcome.t, "welcome");
    assert.equal(guestWelcome.role, "guest");

    const room = rooms.get(roomCode.substring(2))!;
    await room.webSocketMessage(
      hostClient.peer as unknown as WebSocket,
      JSON.stringify({
        t: "state",
        queue: [{ vid: "dQw4w9WgXcQ", title: "Never", artist: "Rick", durMs: 213000 }],
        index: 0,
        vid: "dQw4w9WgXcQ",
        posMs: 5000,
        playing: true,
      }),
    );
    const [guestState] = guestClient.takeAll();
    assert.equal(guestState.t, "state");
    assert.equal(guestState.vid, "dQw4w9WgXcQ");

    await room.webSocketClose(hostClient.peer as unknown as WebSocket, 1000, "bye", true);
    const guestAfterClose = guestClient.takeAll();
    assert.ok(guestAfterClose.some((m) => m.t === "host_left"));
  });
});
