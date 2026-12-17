// Relay + analytics for GTA VHS MVP (Cloudflare Worker).
//
//   GET  /play?name=  WebSocket. Auto-joins one of the public rooms (fills room 1 first).
//   GET  /status      Players per room, for the game's start menu.
//   POST /beat        Game check-in every 30 s (anonymous). Stored in D1 for analytics.
//   GET  /admin       Admin page (live players + daily stats).
//   GET  /admin/api   Stats JSON.
//   cron */5 min      Records the live player count (peaks, 24 h chart).
//
// Admin login: /admin sits behind a Cloudflare Access application (ACCESS_TEAM, ACCESS_AUD),
// and the Worker also verifies Access's signed login token. Without those settings the admin
// page only opens on localhost (local dev) and is locked everywhere else.
//
// Rooms are Durable Objects. Each forwards a player's messages to the others in the
// room, hands out player slots, decides who gets a car when two players try at once,
// and spawns gun / med kit pickups at random spots (and decides who grabbed one first).

import { ADMIN_HTML } from "./admin.js";

const ROOMS = ["1", "2"];
const MAX_PLAYERS = 8;
const MAX_MESSAGE_BYTES = 1024;
const LIVE_WINDOW_MS = 75_000; // a player counts as "playing now" if seen in the last 75 s
const ID = /^[a-f0-9-]{8,36}$/;
const NAME_MAX = 12;

/** Player name: letters, digits, space, - and _ only, at most 12 characters. */
function cleanName(raw) {
  const name = String(raw || "").replace(/[^\p{L}\p{N} _-]/gu, "").trim().slice(0, NAME_MAX);
  return name || "PLAYER";
}
const MODES = new Set(["solo", "online"]);
const DEVICES = new Set(["desktop", "web-desktop", "web-mobile"]);
const COUNTERS = ["shots", "kills", "dummy_kills", "deaths", "guns", "meds", "cars"];

// Pickups. Spot indexes map to positions in the game (scripts/pickups.gd, SPOTS).
const SPOT_COUNT = 32;
// Must match scripts/pickups.gd.
const MAX_WEAPONS = 5;
const MAX_MEDS = 2;
const WEAPON_TYPES = ["gun", "gun", "smg", "shotgun", "nade", "banana"];
const SPAWN_EVERY_MS = 6000;
// Players the room hasn't heard from in this long are dropped (lost signal, closed laptop).
// Games send state 12 times a second and a ping every 20 s, even when standing still.
const STALE_MS = 45_000;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store", ...CORS },
  });
}

function roomStub(env, name) {
  return env.ROOMS.get(env.ROOMS.idFromName("public-" + name));
}

async function roomDetails(env) {
  const list = await Promise.all(ROOMS.map(async (name) => (await roomStub(env, name).fetch("https://room/names")).json()));
  return Object.fromEntries(ROOMS.map((name, i) => [name, list[i]]));
}

async function roomCounts(env) {
  const counts = await Promise.all(
    ROOMS.map(async (name) => {
      const res = await roomStub(env, name).fetch("https://room/count");
      return (await res.json()).players;
    }),
  );
  return Object.fromEntries(ROOMS.map((name, i) => [name, counts[i]]));
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });

    if (path === "/play") {
      if (request.headers.get("Upgrade") !== "websocket") {
        return new Response("Expected a WebSocket upgrade", { status: 426 });
      }
      // Fill the fullest room that still has space, so players end up together.
      const counts = await roomCounts(env);
      const open = ROOMS.filter((r) => counts[r] < MAX_PLAYERS).sort((a, b) => counts[b] - counts[a]);
      const name = open.length > 0 ? open[0] : ROOMS[0]; // all full: that room answers "full"
      const player = encodeURIComponent(cleanName(url.searchParams.get("name")));
      const forwarded = new Request(`https://room/ws?room=${name}&name=${player}`, request);
      return roomStub(env, name).fetch(forwarded);
    }

    if (path === "/status") {
      return json({ rooms: await roomCounts(env), max: MAX_PLAYERS });
    }

    if (path === "/beat" && request.method === "POST") {
      return beat(request, env);
    }

    if (path === "/admin") {
      if (!(await adminAllowed(request, env, url))) {
        return new Response("Sign in through Cloudflare Access to open this page.", { status: 403 });
      }
      return new Response(ADMIN_HTML, {
        headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
      });
    }

    if (path === "/admin/api") {
      if (!(await adminAllowed(request, env, url))) return json({ error: "unauthorized" }, 401);
      const who = accessMode(env) ? await accessUser(request, env) : null;
      const tz = clampInt(url.searchParams.get("tz"), -840, 840, 0); // minutes east of UTC
      return json({ ...(await stats(env, tz)), signedInAs: who });
    }

    return new Response("GTA VHS relay", { status: 200, headers: CORS });
  },

  async scheduled(controller, env) {
    const now = Date.now();
    const live = await env.DB.prepare("SELECT COUNT(*) AS n FROM sessions WHERE last_seen > ?1")
      .bind(now - LIVE_WINDOW_MS)
      .first();
    const rooms = await roomCounts(env);
    const online = Object.values(rooms).reduce((a, b) => a + b, 0);
    await env.DB.batch([
      env.DB.prepare("INSERT OR REPLACE INTO snapshots (ts, live, online) VALUES (?1, ?2, ?3)").bind(now, live.n, online),
      env.DB.prepare("DELETE FROM snapshots WHERE ts < ?1").bind(now - 90 * 86_400_000),
    ]);
  },
};

// --- Admin login (Cloudflare Access) ------------------------------------------

function accessMode(env) {
  return Boolean(env.ACCESS_TEAM && env.ACCESS_AUD);
}

/** Access sign-in when configured; otherwise only local dev (localhost) gets in. */
async function adminAllowed(request, env, url) {
  if (accessMode(env)) return Boolean(await accessUser(request, env));
  return url.hostname === "localhost" || url.hostname === "127.0.0.1";
}

let accessKeys = null; // { at, keys: Map<kid, CryptoKey> }

async function accessKey(env, kid) {
  if (!accessKeys || Date.now() - accessKeys.at > 3_600_000 || !accessKeys.keys.has(kid)) {
    const res = await fetch(`https://${env.ACCESS_TEAM}.cloudflareaccess.com/cdn-cgi/access/certs`);
    const { keys } = await res.json();
    const map = new Map();
    for (const jwk of keys) {
      const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
      map.set(jwk.kid, key);
    }
    accessKeys = { at: Date.now(), keys: map };
  }
  return accessKeys.keys.get(kid);
}

function b64urlBytes(s) {
  const bin = atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

/** Email of the Cloudflare Access user, or null if the request carries no valid Access token. */
async function accessUser(request, env) {
  let token = request.headers.get("Cf-Access-Jwt-Assertion");
  if (!token) {
    const m = (request.headers.get("Cookie") || "").match(/(?:^|;\s*)CF_Authorization=([^;]+)/);
    token = m ? m[1] : null;
  }
  if (!token) return null;
  try {
    const [h, p, sig] = token.split(".");
    const header = JSON.parse(new TextDecoder().decode(b64urlBytes(h)));
    const payload = JSON.parse(new TextDecoder().decode(b64urlBytes(p)));
    if (header.alg !== "RS256") return null;
    const key = await accessKey(env, header.kid);
    if (!key) return null;
    const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64urlBytes(sig), new TextEncoder().encode(`${h}.${p}`));
    const aud = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
    const now = Date.now() / 1000;
    if (!ok || !aud.includes(env.ACCESS_AUD) || payload.exp < now || payload.iss !== `https://${env.ACCESS_TEAM}.cloudflareaccess.com`) {
      return null;
    }
    return payload.email || "access-user";
  } catch {
    return null;
  }
}

// --- Analytics ---------------------------------------------------------------

async function beat(request, env) {
  let body;
  try {
    body = await request.json();
  } catch {
    return json({ ok: false }, 400);
  }
  const sid = String(body.sid || "");
  const pid = String(body.pid || "");
  const mode = String(body.mode || "");
  const device = String(body.device || "");
  if (!ID.test(sid) || !ID.test(pid) || !MODES.has(mode) || !DEVICES.has(device)) {
    return json({ ok: false }, 400);
  }
  const c = body.stats && typeof body.stats === "object" ? body.stats : {};
  const counts = COUNTERS.map((k) => clampInt(c[k], 0, 100000, 0));
  const country = String(request.cf?.country || "").slice(0, 2);
  const now = Date.now();
  await env.DB.prepare(
    `INSERT INTO sessions (sid, pid, mode, device, started, last_seen, country,
                           shots, kills, dummy_kills, deaths, guns, meds, cars)
     VALUES (?1, ?2, ?3, ?4, ?5, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
     ON CONFLICT(sid) DO UPDATE SET last_seen = ?5, mode = ?3,
       shots = MAX(shots, ?7), kills = MAX(kills, ?8), dummy_kills = MAX(dummy_kills, ?9),
       deaths = MAX(deaths, ?10), guns = MAX(guns, ?11), meds = MAX(meds, ?12), cars = MAX(cars, ?13)
     WHERE sessions.pid = ?2 AND ?5 - sessions.last_seen < 600000`,
  )
    .bind(sid, pid, mode, device, now, country, ...counts)
    .run();
  return json({ ok: true });
}

async function stats(env, tzMinutes) {
  const now = Date.now();
  const offsetMs = tzMinutes * 60_000;
  const since = now - 30 * 86_400_000;
  const day = (col) => `date((${col} + ?1) / 1000, 'unixepoch')`;
  const [live, liveByMode, daily, newPlayers, peaks, hourly, hourSessions, countries, devices, allTime, rooms] = await Promise.all([
    env.DB.prepare("SELECT COUNT(*) AS n FROM sessions WHERE last_seen > ?1").bind(now - LIVE_WINDOW_MS).first(),
    env.DB.prepare("SELECT mode, device, COUNT(*) AS n FROM sessions WHERE last_seen > ?1 GROUP BY mode, device")
      .bind(now - LIVE_WINDOW_MS).all(),
    env.DB.prepare(
      `SELECT ${day("started")} AS day,
              COUNT(DISTINCT pid) AS players,
              COUNT(*) AS sessions,
              SUM(last_seen - started) AS total_ms,
              MAX(last_seen - started) AS longest_ms,
              SUM(CASE WHEN mode = 'online' THEN 1 ELSE 0 END) AS online_sessions,
              COUNT(DISTINCT CASE WHEN device = 'web-mobile' THEN pid END) AS mobile_players,
              SUM(shots) AS shots, SUM(kills) AS kills, SUM(dummy_kills) AS dummy_kills,
              SUM(deaths) AS deaths, SUM(guns) AS guns, SUM(meds) AS meds, SUM(cars) AS cars
       FROM sessions WHERE started > ?2 GROUP BY day ORDER BY day DESC`,
    ).bind(offsetMs, since).all(),
    env.DB.prepare(
      `SELECT ${day("first")} AS day, COUNT(*) AS n
       FROM (SELECT pid, MIN(started) AS first FROM sessions GROUP BY pid)
       WHERE first > ?2 GROUP BY day`,
    ).bind(offsetMs, since).all(),
    env.DB.prepare(`SELECT ${day("ts")} AS day, MAX(live) AS peak FROM snapshots WHERE ts > ?2 GROUP BY day`)
      .bind(offsetMs, since).all(),
    env.DB.prepare(
      `SELECT CAST((ts - ?1) / 3600000 AS INTEGER) AS hour, MAX(live) AS live, MAX(online) AS online,
              AVG(live) AS avg_live
       FROM snapshots WHERE ts > ?1 GROUP BY hour ORDER BY hour`,
    ).bind(now - 24 * 3_600_000).all(),
    // Sessions started in each of the last 24 hours (chart hover details).
    env.DB.prepare(
      `SELECT CAST((started - ?1) / 3600000 AS INTEGER) AS hour,
              COUNT(DISTINCT pid) AS players, COUNT(*) AS sessions,
              SUM(last_seen - started) AS total_ms,
              SUM(CASE WHEN mode = 'online' THEN 1 ELSE 0 END) AS online_sessions,
              COUNT(DISTINCT CASE WHEN device = 'web-mobile' THEN pid END) AS phone_players,
              SUM(kills) AS kills, SUM(deaths) AS deaths, SUM(shots) AS shots
       FROM sessions WHERE started > ?1 GROUP BY hour`,
    ).bind(now - 24 * 3_600_000).all(),
    env.DB.prepare(
      `SELECT country, COUNT(DISTINCT pid) AS players, SUM(last_seen - started) AS total_ms
       FROM sessions WHERE started > ?1 GROUP BY country ORDER BY players DESC, total_ms DESC LIMIT 12`,
    ).bind(since).all(),
    env.DB.prepare(
      `SELECT device, COUNT(DISTINCT pid) AS players, SUM(last_seen - started) AS total_ms
       FROM sessions WHERE started > ?1 GROUP BY device ORDER BY players DESC`,
    ).bind(since).all(),
    env.DB.prepare(
      `SELECT COUNT(DISTINCT pid) AS players, COUNT(*) AS sessions, SUM(last_seen - started) AS total_ms,
              SUM(kills) AS kills, SUM(shots) AS shots FROM sessions`,
    ).first(),
    roomDetails(env),
  ]);
  const roomPlayers = Object.fromEntries(Object.entries(rooms).map(([r, d]) => [r, d.names]));
  const newByDay = Object.fromEntries(newPlayers.results.map((r) => [r.day, r.n]));
  const peakByDay = Object.fromEntries(peaks.results.map((r) => [r.day, r.peak]));
  const days = daily.results.map((d) => ({
    ...d,
    new_players: newByDay[d.day] || 0,
    peak: peakByDay[d.day] || 0,
  }));
  // Fill the 24 hourly buckets (oldest first) so the chart has no gaps.
  const hours = Array.from({ length: 24 }, (_, i) => ({
    live: 0, online: 0, avg_live: 0, at: now - (24 - i) * 3_600_000,
    players: 0, sessions: 0, total_ms: 0, online_sessions: 0, phone_players: 0, kills: 0, deaths: 0, shots: 0,
  }));
  for (const h of hourly.results) {
    if (h.hour >= 0 && h.hour < 24) hours[h.hour] = { ...hours[h.hour], live: h.live, online: h.online, avg_live: h.avg_live };
  }
  for (const h of hourSessions.results) {
    if (h.hour >= 0 && h.hour < 24) {
      const { hour, ...rest } = h;
      for (const k in rest) rest[k] = rest[k] || 0;
      hours[h.hour] = { ...hours[h.hour], ...rest };
    }
  }
  return {
    now,
    live: live.n,
    liveBreakdown: liveByMode.results,
    rooms: Object.fromEntries(Object.entries(roomPlayers).map(([r, names]) => [r, names.length])),
    roomPlayers,
    roomDetails: rooms,
    maxPlayers: MAX_PLAYERS,
    daily: days,
    hours,
    countries: countries.results,
    devices: devices.results,
    allTime,
  };
}

function clampInt(v, lo, hi, dflt) {
  const n = Number.parseInt(v ?? "", 10);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : dflt;
}

// --- Rooms -------------------------------------------------------------------

export class Room {
  constructor(ctx, env) {
    this.ctx = ctx;
  }

  // Pickups live in storage so they survive the object sleeping between messages.
  async items() {
    return (await this.ctx.storage.get("items")) || [];
  }

  async spawnItem(items, type) {
    const used = new Set(items.map((i) => i.spot));
    const free = [];
    for (let i = 0; i < SPOT_COUNT; i++) if (!used.has(i)) free.push(i);
    if (free.length === 0) return null;
    const id = ((await this.ctx.storage.get("nextItem")) || 1);
    await this.ctx.storage.put("nextItem", id + 1);
    const item = { id, type, spot: free[Math.floor(Math.random() * free.length)] };
    items.push(item);
    return item;
  }

  /** Top the map up to MAX_GUNS / MAX_MEDS, one item per call (seed = fill completely). */
  async restock(seed) {
    const items = await this.items();
    const added = [];
    for (;;) {
      const meds = items.filter((i) => i.type === "med").length;
      const weapons = items.length - meds;
      const type = weapons < MAX_WEAPONS
        ? WEAPON_TYPES[Math.floor(Math.random() * WEAPON_TYPES.length)]
        : meds < MAX_MEDS ? "med" : null;
      if (!type) break;
      const item = await this.spawnItem(items, type);
      if (!item) break;
      added.push(item);
      if (!seed) break;
    }
    await this.ctx.storage.put("items", items);
    return added;
  }

  async alarm() {
    this.dropStale();
    if (this.players().length === 0) {
      await this.ctx.storage.put("items", []); // empty room: start fresh next time
      return;
    }
    for (const item of await this.restock(false)) this.broadcast({ t: "item_add", item });
    await this.ctx.storage.setAlarm(Date.now() + SPAWN_EVERY_MS);
  }

  players() {
    const now = Date.now();
    return this.ctx.getWebSockets().filter((ws) => {
      const p = this.info(ws);
      return !p.gone && now - (p.seen || 0) < STALE_MS;
    });
  }

  dropStale() {
    const now = Date.now();
    for (const ws of this.ctx.getWebSockets()) {
      const p = this.info(ws);
      if (!p.gone && now - (p.seen || 0) >= STALE_MS) this.leave(ws, "silent 45 s");
    }
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === "/count") {
      return Response.json({ players: this.players().length });
    }
    if (url.pathname === "/names") {
      const now = Date.now();
      const players = this.players().map((ws) => {
        const p = this.info(ws);
        return {
          name: p.name || "PLAYER", slot: p.slot, car: p.car,
          seenAgo: Math.round((now - (p.seen || now)) / 1000),
          joinedAgo: Math.round((now - (p.joined || now)) / 1000),
        };
      });
      const items = await this.items();
      return Response.json({ names: players.map((p) => p.name), players, items: items.length });
    }
    const room = url.searchParams.get("room") || "?";
    this.dropStale();
    const sockets = this.players();
    const used = new Set(sockets.map((ws) => this.info(ws).slot));
    let slot = -1;
    for (let i = 0; i < MAX_PLAYERS; i++) {
      if (!used.has(i)) { slot = i; break; }
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    if (slot === -1) {
      server.accept();
      server.send(JSON.stringify({ t: "full" }));
      server.close(4000, "Room full");
      return new Response(null, { status: 101, webSocket: client });
    }

    const id = crypto.randomUUID().slice(0, 8);
    const name = cleanName(url.searchParams.get("name"));
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ id, slot, name, car: -1, seen: Date.now(), joined: Date.now() });
    console.log(JSON.stringify({ event: "join", room, id, slot, name, players: sockets.length + 1 }));

    if (sockets.length === 0) {
      await this.ctx.storage.put("items", []);
      await this.restock(true);
    }
    if ((await this.ctx.storage.getAlarm()) === null) {
      await this.ctx.storage.setAlarm(Date.now() + SPAWN_EVERY_MS);
    }
    const peers = sockets.map((ws) => {
      const p = this.info(ws);
      return { id: p.id, slot: p.slot, name: p.name || "PLAYER", car: p.car };
    });
    const items = await this.items();
    server.send(JSON.stringify({ t: "welcome", id, slot, room, max: MAX_PLAYERS, peers, items }));
    this.broadcast({ t: "join", id, slot, name }, server);
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, data) {
    if (typeof data !== "string" || data.length > MAX_MESSAGE_BYTES) return;
    let msg;
    try {
      msg = JSON.parse(data);
    } catch {
      return;
    }
    if (msg === null || typeof msg !== "object" || typeof msg.t !== "string") return;
    const me = this.info(ws);
    const now = Date.now();
    if (now - (me.seen || 0) > 5000) {
      me.seen = now; // refreshed at most every 5 s to keep storage writes low
      ws.serializeAttachment(me);
    }
    if (msg.t === "p") return; // keep-alive ping

    if (msg.t === "claim") {
      const car = Number(msg.car);
      if (!Number.isInteger(car) || car < 0 || car > 15) return;
      const taken = this.players().some((o) => o !== ws && this.info(o).car === car);
      if (taken || me.car !== -1) {
        ws.send(JSON.stringify({ t: "deny", car }));
        return;
      }
      me.car = car;
      ws.serializeAttachment(me);
      this.broadcast({ t: "car_owner", car, owner: me.id });
      return;
    }
    if (msg.t === "take") {
      const items = await this.items();
      const idx = items.findIndex((i) => i.id === Number(msg.id));
      if (idx === -1) return; // someone else was faster
      const [item] = items.splice(idx, 1);
      await this.ctx.storage.put("items", items);
      this.broadcast({ t: "item_taken", id: item.id, type: item.type, by: me.id });
      return;
    }
    if (msg.t === "release") {
      if (me.car === -1) return;
      const car = me.car;
      me.car = -1;
      ws.serializeAttachment(me);
      this.broadcast({ t: "car_owner", car, owner: "" });
      return;
    }

    msg.from = me.id;
    this.broadcast(msg, ws);
  }

  async webSocketClose(ws) {
    this.leave(ws);
  }

  async webSocketError(ws) {
    this.leave(ws);
  }

  leave(ws, reason = "closed") {
    const me = this.info(ws);
    if (me.gone) return;
    me.gone = true;
    console.log(JSON.stringify({
      event: "leave", reason, id: me.id, name: me.name, slot: me.slot,
      playedSec: Math.round((Date.now() - (me.joined || Date.now())) / 1000),
    }));
    ws.serializeAttachment(me);
    if (me.car !== -1) this.broadcast({ t: "car_owner", car: me.car, owner: "" }, ws);
    this.broadcast({ t: "leave", id: me.id }, ws);
    try { ws.close(1000, "bye"); } catch {}
  }

  info(ws) {
    return ws.deserializeAttachment() || { id: "", slot: -1, car: -1 };
  }

  broadcast(msg, except) {
    const text = JSON.stringify(msg);
    for (const ws of this.ctx.getWebSockets()) {
      if (ws === except || this.info(ws).gone) continue;
      try { ws.send(text); } catch {}
    }
  }
}
