/**
 * Paws Music - Jam relay (Cloudflare Worker + Durable Object).
 *
 * Deploy / usage (see also wrangler.toml):
 *   npm install ; npx wrangler dev ; npx wrangler deploy
 *
 * Routes:
 *   GET  /health                   -> 200 {"ok":true}
 *   POST /rooms                    -> 201 {"roomCode":"JMXXXXXX","code":"XXXXXX"}
 *   GET  /ws/<roomCode>?role=host  -> WebSocket upgrade (guest by default)
 *
 * Wire protocol (JSON text frames only - audio bytes NEVER pass through here):
 *   server -> client
 *     {"t":"welcome","peerId","roomCode","role","serverMs","participants","state"}
 *     {"t":"pong","c":<clientMs>,"s":<serverMs>}
 *     {"t":"state", ...RoomState}   (guests only; sentAtMs is stamped with SERVER time)
 *     {"t":"tick","vid","posMs","playing","sentAtMs"}  (guests only; server time)
 *     {"t":"peer_joined"|"peer_left","peerId","role","participants"}
 *     {"t":"host_left"}
 *   client -> server
 *     {"t":"ping","c":<clientMs>}
 *     {"t":"state","queue":[{vid,title,artist,durMs,art}],"index","vid","posMs","playing","sentAtMs"}  (host)
 *     {"t":"tick","vid","posMs","playing","sentAtMs"}  (host)
 *
 * Guests compute the expected position as:
 *   posMs + (clientNowMs + clockOffsetMs - sentAtMs)   while playing.
 */

import { ConnectHub, isValidHubId } from "./connect_hub.ts";

export { ConnectHub };

export interface Env {
  JAM_ROOMS: DurableObjectNamespace;
  CONNECT_HUBS: DurableObjectNamespace;
}

/** 31 chars: no 0, O, 1, I, L. */
export const ROOM_CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
export const ROOM_CODE_LENGTH = 6;
export const ROOM_PREFIX = "JM";

const VIDEO_ID_RE = /^[A-Za-z0-9_-]{11}$/;
const MAX_QUEUE = 200;
const MAX_TEXT = 200;
const MAX_URL = 512;
const MAX_MESSAGE_BYTES = 256 * 1024;
const MAX_PARTICIPANTS = 32;
const MAX_POS_MS = 24 * 60 * 60 * 1000;

export function generateRoomCode(): string {
  const bytes = new Uint8Array(ROOM_CODE_LENGTH);
  crypto.getRandomValues(bytes);
  let out = "";
  for (const b of bytes) {
    out += ROOM_CODE_ALPHABET[b % ROOM_CODE_ALPHABET.length];
  }
  return out;
}

/** Accepts "JM-ABCDEF", "jmabcdef", "ABCDEF", " abc-def " ... -> "ABCDEF" or null. */
export function normalizeRoomCode(raw: string | null | undefined): string | null {
  if (!raw) return null;
  let s = raw.replace(/[\s-]+/g, "").toUpperCase();
  if (s.length === ROOM_CODE_LENGTH + ROOM_PREFIX.length && s.startsWith(ROOM_PREFIX)) {
    s = s.substring(ROOM_PREFIX.length);
  }
  if (s.length !== ROOM_CODE_LENGTH) return null;
  for (const ch of s) {
    if (!ROOM_CODE_ALPHABET.includes(ch)) return null;
  }
  return s;
}

export function formatRoomCode(code: string): string {
  return `${ROOM_PREFIX}${code}`;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (path === "/health" && request.method === "GET") {
      return json({
        ok: true,
        service: "paws-jam-relay",
        connectV1: true,
        serverMs: Date.now(),
      });
    }

    if (path === "/connect/v1/hubs" && request.method === "POST") {
      let bodyText: string;
      try {
        bodyText = await request.text();
      } catch {
        return json({ error: "invalid_body" }, 400);
      }
      let parsed: unknown;
      try {
        parsed = JSON.parse(bodyText);
      } catch {
        return json({ error: "invalid_json" }, 400);
      }
      const hubId =
        parsed && typeof parsed === "object"
          ? (parsed as Record<string, unknown>).hubId
          : null;
      if (!isValidHubId(hubId)) {
        return json({ error: "invalid_hub_id" }, 400);
      }
      const id = env.CONNECT_HUBS.idFromName(hubId);
      const stub = env.CONNECT_HUBS.get(id);
      return stub.fetch(
        new Request("https://connect-hub/init", {
          method: "POST",
          headers: { "content-type": "application/json; charset=utf-8" },
          body: bodyText,
        }),
      );
    }

    const connectWsMatch = /^\/connect\/v1\/hubs\/([^/]+)\/ws$/.exec(path);
    if (connectWsMatch && request.method === "GET") {
      if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
        return json({ error: "expected_websocket_upgrade" }, 426);
      }
      let rawHubId: string;
      try {
        rawHubId = decodeURIComponent(connectWsMatch[1]);
      } catch {
        return json({ error: "invalid_hub_id" }, 400);
      }
      if (!isValidHubId(rawHubId)) {
        return json({ error: "invalid_hub_id" }, 400);
      }
      const id = env.CONNECT_HUBS.idFromName(rawHubId);
      const stub = env.CONNECT_HUBS.get(id);
      return stub.fetch(request);
    }

    if (path === "/rooms" && request.method === "POST") {
      const code = generateRoomCode();
      return json({ roomCode: formatRoomCode(code), code }, 201);
    }

    const wsMatch = /^\/ws\/([^/]+)$/.exec(path);
    if (wsMatch && request.method === "GET") {
      if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
        return json({ error: "expected_websocket_upgrade" }, 426);
      }
      let rawCode: string;
      try {
        rawCode = decodeURIComponent(wsMatch[1]);
      } catch {
        return json({ error: "invalid_room_code" }, 400);
      }
      const code = normalizeRoomCode(rawCode);
      if (!code) return json({ error: "invalid_room_code" }, 400);

      const id = env.JAM_ROOMS.idFromName(code);
      const stub = env.JAM_ROOMS.get(id);
      const fwd = new URL(request.url);
      fwd.searchParams.set("code", code);
      return stub.fetch(new Request(fwd.toString(), request));
    }

    return json({ error: "not_found" }, 404);
  },
} satisfies ExportedHandler<Env>;

type Role = "host" | "guest";

interface Track {
  vid: string;
  title: string;
  artist: string;
  durMs: number;
  art: string | null;
}

interface RoomState {
  queue: Track[];
  index: number;
  vid: string;
  posMs: number;
  playing: boolean;
  sentAtMs: number;
}

interface Attachment {
  peerId: string;
  role: Role;
}

function cleanText(v: unknown, fallback: string): string {
  if (typeof v !== "string") return fallback;
  // eslint-disable-next-line no-control-regex
  const t = v.replace(/[\u0000-\u001f\u007f]/g, " ").trim();
  if (!t) return fallback;
  return t.length > MAX_TEXT ? t.substring(0, MAX_TEXT) : t;
}

function cleanInt(v: unknown, min: number, max: number): number {
  const n = typeof v === "number" && Number.isFinite(v) ? Math.trunc(v) : 0;
  return Math.min(max, Math.max(min, n));
}

const ALLOWED_ARTWORK_HOSTS = ["ytimg.com", "googleusercontent.com", "ggpht.com"];

function sanitizeArtworkUrl(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > MAX_URL) return null;
  let u: URL;
  try {
    u = new URL(trimmed);
  } catch {
    return null;
  }
  if (u.protocol !== "https:" || u.username || u.password) return null;
  if (u.port && u.port !== "443") return null;
  const host = u.hostname.toLowerCase();
  const ok = ALLOWED_ARTWORK_HOSTS.some((h) => host === h || host.endsWith(`.${h}`));
  return ok ? trimmed : null;
}

function sanitizeTrack(raw: any): Track | null {
  if (!raw || typeof raw !== "object") return null;
  const vid = raw.vid;
  if (typeof vid !== "string" || !VIDEO_ID_RE.test(vid)) return null;
  return {
    vid,
    title: cleanText(raw.title, "Unknown title"),
    artist: cleanText(raw.artist, "Unknown artist"),
    durMs: cleanInt(raw.durMs, 0, MAX_POS_MS),
    art: sanitizeArtworkUrl(raw.art),
  };
}

function sanitizeState(raw: any): RoomState | null {
  if (!raw || typeof raw !== "object") return null;
  if (typeof raw.vid !== "string" || !VIDEO_ID_RE.test(raw.vid)) return null;
  const queue: Track[] = [];
  if (Array.isArray(raw.queue)) {
    for (const item of raw.queue.slice(0, MAX_QUEUE)) {
      const t = sanitizeTrack(item);
      if (t) queue.push(t);
    }
  }
  let index = queue.findIndex((t) => t.vid === raw.vid);
  if (index < 0) return null;
  const hinted = cleanInt(raw.index, 0, MAX_QUEUE);
  if (hinted < queue.length && queue[hinted].vid === raw.vid) index = hinted;
  return {
    queue,
    index,
    vid: raw.vid,
    posMs: cleanInt(raw.posMs, 0, MAX_POS_MS),
    playing: raw.playing === true,
    sentAtMs: Date.now(),
  };
}

export class JamRoom implements DurableObject {
  private roomCode = "";
  private currentState: RoomState | null = null;
  private loaded: Promise<void>;

  constructor(private readonly state: DurableObjectState, _env: Env) {
    this.loaded = this.state.blockConcurrencyWhile(async () => {
      this.currentState = (await this.state.storage.get<RoomState>("state")) ?? null;
      this.roomCode = (await this.state.storage.get<string>("code")) ?? "";
    });
  }

  async fetch(request: Request): Promise<Response> {
    await this.loaded;
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("expected websocket", { status: 426 });
    }
    const url = new URL(request.url);
    const code = normalizeRoomCode(url.searchParams.get("code"));
    if (!code) return new Response("invalid room code", { status: 400 });
    const role: Role = url.searchParams.get("role") === "host" ? "host" : "guest";

    const sockets = this.state.getWebSockets();
    if (sockets.length >= MAX_PARTICIPANTS) {
      return new Response("room full", { status: 429 });
    }
    if (role === "host" && sockets.some((s) => this.attachmentOf(s)?.role === "host")) {
      return new Response("host already connected", { status: 409 });
    }

    if (this.roomCode !== code) {
      this.roomCode = code;
      await this.state.storage.put("code", code);
    }

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];
    const peerId = crypto.randomUUID().replace(/-/g, "").substring(0, 12);
    this.state.acceptWebSocket(server);
    server.serializeAttachment({ peerId, role } satisfies Attachment);

    const participants = this.state.getWebSockets().length;
    this.send(server, {
      t: "welcome",
      peerId,
      roomCode: formatRoomCode(code),
      role,
      serverMs: Date.now(),
      participants,
      state: this.currentState,
    });
    this.broadcast({ t: "peer_joined", peerId, role, participants }, server);

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    await this.loaded;
    // Control messages only: binary / oversized frames are dropped.
    if (typeof message !== "string" || message.length > MAX_MESSAGE_BYTES) return;
    let msg: any;
    try {
      msg = JSON.parse(message);
    } catch {
      return;
    }
    if (!msg || typeof msg !== "object") return;
    const me = this.attachmentOf(ws);
    if (!me) return;

    switch (msg.t) {
      case "ping": {
        const c = typeof msg.c === "number" && Number.isFinite(msg.c) ? msg.c : 0;
        this.send(ws, { t: "pong", c, s: Date.now() });
        return;
      }
      case "state": {
        if (me.role !== "host") return;
        const next = sanitizeState(msg);
        if (!next) return;
        this.currentState = next;
        await this.state.storage.put("state", next);
        this.broadcastToGuests({ t: "state", ...next });
        return;
      }
      case "tick": {
        if (me.role !== "host" || !this.currentState) return;
        if (typeof msg.vid !== "string" || !VIDEO_ID_RE.test(msg.vid)) return;
        if (msg.vid !== this.currentState.vid) return;
        const tick = {
          vid: msg.vid as string,
          posMs: cleanInt(msg.posMs, 0, MAX_POS_MS),
          playing: msg.playing === true,
          sentAtMs: Date.now(),
        };
        this.currentState = { ...this.currentState, ...tick };
        await this.state.storage.put("state", this.currentState);
        this.broadcastToGuests({ t: "tick", ...tick });
        return;
      }
      default:
        return;
    }
  }

  async webSocketClose(ws: WebSocket, code: number, _reason: string, _wasClean: boolean): Promise<void> {
    this.handleGone(ws);
    try {
      ws.close(code >= 1000 && code < 5000 && code !== 1005 && code !== 1006 ? code : 1000, "bye");
    } catch {
      /* already closed */
    }
  }

  async webSocketError(ws: WebSocket, _error: unknown): Promise<void> {
    this.handleGone(ws);
    try {
      ws.close(1011, "error");
    } catch {
      /* already closed */
    }
  }

  private handleGone(ws: WebSocket): void {
    const me = this.attachmentOf(ws);
    if (!me) return;
    const participants = this.state.getWebSockets().filter((s) => s !== ws).length;
    this.broadcast({ t: "peer_left", peerId: me.peerId, role: me.role, participants }, ws);
    if (me.role === "host") {
      this.broadcast({ t: "host_left" }, ws);
    }
  }

  private attachmentOf(ws: WebSocket): Attachment | null {
    try {
      return (ws.deserializeAttachment() as Attachment | null) ?? null;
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

  private broadcast(payload: unknown, except?: WebSocket): void {
    const text = JSON.stringify(payload);
    for (const s of this.state.getWebSockets()) {
      if (s === except) continue;
      try {
        s.send(text);
      } catch {
        /* peer gone */
      }
    }
  }

  private broadcastToGuests(payload: unknown): void {
    const text = JSON.stringify(payload);
    for (const s of this.state.getWebSockets()) {
      if (this.attachmentOf(s)?.role !== "guest") continue;
      try {
        s.send(text);
      } catch {
        /* peer gone */
      }
    }
  }
}
