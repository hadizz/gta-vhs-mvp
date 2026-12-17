// Admin page served at /admin. Behind Cloudflare Access in production (your Cloudflare
// login decides who can open it). Locally it opens without a login.
export const ADMIN_HTML = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>GTA VHS · Admin</title>
<style>
  :root {
    --bg: #15111a; --panel: #1f1a26; --line: #3a3344; --text: #ece8f1; --muted: #9d94a8;
    --accent: #f2c94c; --good: #6fcf97; --bar: #bb6bd9; --bar2: #56ccf2; --bad: #eb5757;
  }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--bg); color: var(--text);
    font: 15px/1.45 ui-monospace, Menlo, Consolas, monospace; }
  main { max-width: 1100px; margin: 0 auto; padding: 24px 16px 48px; }
  header { display: flex; justify-content: space-between; align-items: baseline; flex-wrap: wrap; gap: 8px; margin-bottom: 20px; }
  h1 { font-size: 22px; margin: 0; color: var(--accent); letter-spacing: 1px; }
  .sub { color: var(--muted); font-size: 13px; }
  .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(165px, 1fr)); gap: 12px; }
  .card { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 14px 16px; }
  .label { color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: 1px; }
  .value { font-size: 30px; font-weight: 700; margin-top: 4px; font-variant-numeric: tabular-nums; }
  .note { color: var(--muted); font-size: 12px; margin-top: 2px; }
  .live .value { color: var(--good); }
  h2 { font-size: 13px; color: var(--muted); text-transform: uppercase; letter-spacing: 1px; margin: 28px 0 10px; }
  .two { display: grid; grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); gap: 12px; }
  table { width: 100%; border-collapse: collapse; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; overflow: hidden; }
  th, td { padding: 8px 10px; text-align: right; border-bottom: 1px solid var(--line); font-variant-numeric: tabular-nums; white-space: nowrap; }
  th:first-child, td:first-child { text-align: left; }
  th { color: var(--muted); font-weight: 400; font-size: 11px; text-transform: uppercase; letter-spacing: 1px; }
  tr:last-child td { border-bottom: none; }
  .scroll { overflow-x: auto; }
  .chart { display: flex; align-items: flex-end; gap: 3px; height: 120px; padding-top: 8px; }
  .chart .col { flex: 1; display: flex; flex-direction: column; justify-content: flex-end; align-items: stretch; height: 100%; position: relative; }
  .chart .b { background: var(--bar); border-radius: 2px 2px 0 0; min-height: 1px; }
  .chart .b.o { background: var(--bar2); }
  .chart .col { cursor: crosshair; border-radius: 3px; }
  .chart .col:hover { background: rgba(255,255,255,0.06); }
  .chart .col:hover .b { filter: brightness(1.25); }
  .tip { position: fixed; z-index: 10; pointer-events: none; background: #0d0d12; border: 1px solid var(--line);
    border-radius: 8px; padding: 10px 12px; font-size: 12px; line-height: 1.6; min-width: 220px;
    box-shadow: 0 6px 24px rgba(0,0,0,0.5); }
  .tip b { color: var(--accent); display: block; margin-bottom: 4px; font-size: 13px; }
  .tip .r { display: flex; justify-content: space-between; gap: 16px; }
  .tip .r span:first-child { color: var(--muted); }
  .tip hr { border: 0; border-top: 1px solid var(--line); margin: 6px 0; }
  .axis { display: flex; justify-content: space-between; color: var(--muted); font-size: 11px; margin-top: 6px; }
  .legend { color: var(--muted); font-size: 12px; margin-top: 6px; }
  .legend span::before { content: ""; display: inline-block; width: 10px; height: 10px; border-radius: 2px; margin: 0 6px 0 12px; vertical-align: -1px; background: var(--bar); }
  .legend span.o::before { background: var(--bar2); }
  .meter { height: 8px; background: var(--bar); border-radius: 3px; min-width: 2px; }
  form { display: flex; gap: 8px; flex-wrap: wrap; margin-top: 12px; }
  input, button { font: inherit; padding: 10px 12px; border-radius: 6px; border: 1px solid var(--line); background: var(--panel); color: var(--text); }
  button { cursor: pointer; background: var(--accent); color: #1b1404; border: none; font-weight: 700; }
  .ghost { background: transparent; color: var(--muted); border: 1px solid var(--line); font-weight: 400; padding: 4px 10px; }
  .err { color: var(--bad); margin-top: 10px; }
  .foot { color: var(--muted); font-size: 12px; margin-top: 18px; line-height: 1.7; }
  [hidden] { display: none !important; }
</style>
</head>
<body>
<main>
  <header>
    <h1>GTA VHS · ADMIN</h1>
    <div class="sub" id="sub">Loading…</div>
  </header>

  <section id="login" hidden>
    <div class="card">
      <div>Your Cloudflare Access sign-in expired. <a href="/admin">Reload</a> to sign in again.</div>
    </div>
  </section>

  <section id="dash" hidden>
    <div class="grid">
      <div class="card live"><div class="label">Playing now</div><div class="value" id="live">–</div><div class="note" id="liveNote"></div></div>
      <div class="card"><div class="label">In online rooms</div><div class="value" id="rooms">–</div><div class="note" id="roomsNote"></div></div>
      <div class="card"><div class="label">Players today</div><div class="value" id="today">–</div><div class="note" id="todayNote"></div></div>
      <div class="card"><div class="label">Play time today</div><div class="value" id="todayTime">–</div><div class="note" id="todayAvg"></div></div>
      <div class="card"><div class="label">Peak today</div><div class="value" id="peak">–</div><div class="note">most players at once</div></div>
      <div class="card"><div class="label">All time</div><div class="value" id="allPlayers">–</div><div class="note" id="allNote"></div></div>
    </div>

    <h2>Live rooms (on the Cloudflare server right now)</h2>
    <div class="scroll"><table>
      <thead><tr><th>Room</th><th>Player</th><th>Slot</th><th>In car</th><th>Last message</th><th>Connected</th></tr></thead>
      <tbody id="liveRooms"></tbody>
    </table></div>

    <h2>Players over the last 24 hours</h2>
    <div class="card">
      <div class="chart" id="chart"></div>
      <div class="tip" id="tip" hidden></div>
      <div class="axis"><span>24 h ago</span><span>12 h ago</span><span>now</span></div>
      <div class="legend"><span>playing (solo + online)</span><span class="o">in online rooms</span></div>
    </div>

    <h2>Today in the game</h2>
    <div class="grid" id="game"></div>

    <h2>Last 30 days</h2>
    <div class="scroll">
      <table>
        <thead><tr>
          <th>Day</th><th>Players</th><th>New</th><th>Returning</th><th>Peak</th><th>Sessions</th>
          <th>Play time</th><th>Avg / player</th><th>Avg session</th><th>Longest</th><th>Online</th><th>Mobile</th>
          <th>Kills</th><th>Deaths</th><th>Shots</th>
        </tr></thead>
        <tbody id="rows"></tbody>
      </table>
    </div>

    <div class="two">
      <div>
        <h2>Countries (30 days)</h2>
        <table><thead><tr><th>Country</th><th>Players</th><th>Play time</th><th style="width:35%"></th></tr></thead><tbody id="countries"></tbody></table>
      </div>
      <div>
        <h2>Devices (30 days)</h2>
        <table><thead><tr><th>Device</th><th>Players</th><th>Play time</th><th style="width:35%"></th></tr></thead><tbody id="devices"></tbody></table>
      </div>
    </div>

    <div class="foot">
      Updates every 15 s · days in your time zone · a player = one browser or device (anonymous id) ·
      "playing now" = checked in during the last 75 s · play time counts in 30 s steps ·
      peaks and the chart use a snapshot every 5 min.
      <span id="who"></span>
    </div>
    <div class="err" id="err"></div>
  </section>
</main>
<script>
const $ = (id) => document.getElementById(id);
const tz = -new Date().getTimezoneOffset();
const DEVICE_NAMES = { "web-mobile": "Phone / tablet (web)", "web-desktop": "Computer (web)", "desktop": "Desktop app" };
const flag = (cc) => cc && cc.length === 2 ? String.fromCodePoint(...[...cc.toUpperCase()].map((c) => 127397 + c.charCodeAt(0))) : "";
let regionNames = null;
try { regionNames = new Intl.DisplayNames(undefined, { type: "region" }); } catch {}
const countryName = (cc) => { try { return cc ? (regionNames ? regionNames.of(cc) : cc) : "Unknown"; } catch { return cc; } };

function dur(ms) {
  const m = Math.round((ms || 0) / 60000);
  if (m < 60) return m + " min";
  return Math.floor(m / 60) + " h " + String(m % 60).padStart(2, "0") + " min";
}
function localDay() {
  const d = new Date();
  return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
}
function cell(tr, text, style) {
  const td = document.createElement("td");
  td.textContent = text;
  if (style) td.style.cssText = style;
  tr.appendChild(td);
  return td;
}
function meterCell(tr, frac) {
  const td = document.createElement("td");
  const m = document.createElement("div");
  m.className = "meter";
  m.style.width = (100 * frac) + "%";
  td.appendChild(m);
  tr.appendChild(td);
}

function showTip(h) {
  const hm = (ms) => new Date(ms).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  const row = (k, v) => '<div class="r"><span>' + k + '</span><span>' + v + '</span></div>';
  const avgSession = h.sessions ? dur(h.total_ms / h.sessions) : "–";
  $("tip").innerHTML =
    "<b>" + hm(h.at) + " – " + hm(h.at + 3600000) + "</b>" +
    row("Most playing at once", h.live) +
    row("Average playing", (h.avg_live || 0).toFixed(1)) +
    row("Most in online rooms", h.online) +
    "<hr>" +
    row("Players who started", h.players) +
    row("Sessions started", h.sessions) +
    row("Online sessions", h.online_sessions) +
    row("On phone", h.phone_players) +
    row("Play time", dur(h.total_ms)) +
    row("Avg session", avgSession) +
    "<hr>" +
    row("Kills", h.kills) + row("Deaths", h.deaths) + row("Shots", h.shots);
  $("tip").hidden = false;
}

function moveTip(e) {
  const tip = $("tip");
  const w = tip.offsetWidth, hgt = tip.offsetHeight;
  let x = e.clientX + 14, y = e.clientY - hgt - 14;
  if (x + w > window.innerWidth - 8) x = e.clientX - w - 14;
  if (y < 8) y = e.clientY + 18;
  tip.style.left = x + "px";
  tip.style.top = y + "px";
}

async function load() {
  let res;
  try {
    res = await fetch("/admin/api?tz=" + tz, { cache: "no-store", credentials: "same-origin" });
  } catch (e) {
    $("err").textContent = "Can't reach the server. Retrying…";
    return;
  }
  if (res.status === 401) {
    $("dash").hidden = true;
    $("login").hidden = false;
    $("sub").textContent = "";
    return;
  }
  const s = await res.json();
  $("err").textContent = "";
  $("login").hidden = true;
  $("dash").hidden = false;
  $("who").textContent = s.signedInAs ? " · signed in as " + s.signedInAs + " (Cloudflare Access)" : "";
  $("sub").textContent = "Updated " + new Date(s.now).toLocaleTimeString();

  // Cards
  $("live").textContent = s.live;
  const parts = {};
  for (const r of s.liveBreakdown) {
    const k = r.mode + (r.device === "web-mobile" ? " on phone" : "");
    parts[k] = (parts[k] || 0) + r.n;
  }
  $("liveNote").textContent = Object.entries(parts).map(([k, n]) => n + " " + k).join(" · ") || "nobody right now";
  $("rooms").textContent = Object.values(s.rooms).reduce((a, b) => a + b, 0);
  const names = Object.values(s.roomPlayers || {}).map((list) => list.join(", ")).filter((x) => x);
  $("roomsNote").textContent = names.length ? names.join(" · ") : "nobody online";
  const t = s.daily.find((d) => d.day === localDay()) || { players: 0, sessions: 0, total_ms: 0, new_players: 0, peak: 0 };
  $("today").textContent = t.players;
  $("todayNote").textContent = t.new_players + " new · " + Math.max(0, t.players - t.new_players) + " returning";
  $("todayTime").textContent = dur(t.total_ms);
  $("todayAvg").textContent = t.players ? dur(t.total_ms / t.players) + " per player · " + t.sessions + " sessions" : "";
  $("peak").textContent = Math.max(t.peak || 0, s.live);
  $("allPlayers").textContent = s.allTime.players || 0;
  $("allNote").textContent = "players · " + dur(s.allTime.total_ms) + " played · " + (s.allTime.kills || 0) + " kills";

  // Live rooms
  const lr = $("liveRooms");
  lr.innerHTML = "";
  for (const [room, d] of Object.entries(s.roomDetails || {})) {
    const ps = d.players || [];
    if (ps.length === 0) {
      lr.insertAdjacentHTML("beforeend", "<tr><td>" + room + '</td><td colspan="5" style="text-align:left;color:var(--muted)">empty · ' + (d.items || 0) + " items on the map</td></tr>");
      continue;
    }
    for (const p of ps) {
      const tr = document.createElement("tr");
      const cells = [room + " · " + (d.items || 0) + " items", p.name, "P" + (p.slot + 1), p.car >= 0 ? "car " + (p.car + 1) : "–",
        p.seenAgo + " s ago", dur(p.joinedAgo * 1000)];
      for (const c of cells) { const td = document.createElement("td"); td.textContent = c; tr.appendChild(td); }
      if (p.seenAgo > 20) tr.style.color = "var(--muted)";
      lr.appendChild(tr);
    }
  }

  // 24 h chart
  const max = Math.max(1, ...s.hours.map((h) => Math.max(h.live, h.online)));
  $("chart").innerHTML = "";
  for (const h of s.hours) {
    const col = document.createElement("div");
    col.className = "col";
    col.addEventListener("mouseenter", () => showTip(h));
    col.addEventListener("mousemove", moveTip);
    col.addEventListener("mouseleave", () => { $("tip").hidden = true; });
    const b1 = document.createElement("div"); b1.className = "b"; b1.style.height = (100 * h.live / max) + "%";
    const b2 = document.createElement("div"); b2.className = "b o"; b2.style.height = (100 * h.online / max) + "%";
    b2.style.marginTop = "2px";
    col.append(b1, b2);
    $("chart").appendChild(col);
  }

  // Today's gameplay
  const g = [
    ["Players wasted", t.kills], ["Dummies wasted", t.dummy_kills], ["Deaths", t.deaths], ["Shots fired", t.shots],
    ["Guns looted", t.guns], ["Med kits used", t.meds], ["Car rides", t.cars],
    ["Online sessions", t.online_sessions], ["Phone players", t.mobile_players],
  ];
  $("game").innerHTML = "";
  for (const [label, v] of g) {
    const c = document.createElement("div"); c.className = "card";
    c.innerHTML = '<div class="label"></div><div class="value"></div>';
    c.children[0].textContent = label; c.children[1].textContent = v || 0;
    $("game").appendChild(c);
  }

  // Daily table
  $("rows").innerHTML = "";
  for (const d of s.daily) {
    const tr = document.createElement("tr");
    cell(tr, d.day);
    cell(tr, d.players);
    cell(tr, d.new_players);
    cell(tr, Math.max(0, d.players - d.new_players));
    cell(tr, d.peak || "–");
    cell(tr, d.sessions);
    cell(tr, dur(d.total_ms));
    cell(tr, d.players ? dur(d.total_ms / d.players) : "–");
    cell(tr, d.sessions ? dur(d.total_ms / d.sessions) : "–");
    cell(tr, dur(d.longest_ms));
    cell(tr, d.online_sessions);
    cell(tr, d.mobile_players);
    cell(tr, d.kills || 0);
    cell(tr, d.deaths || 0);
    cell(tr, d.shots || 0);
    $("rows").appendChild(tr);
  }
  if (s.daily.length === 0) $("rows").innerHTML = '<tr><td colspan="15" style="text-align:center;color:var(--muted)">No players yet</td></tr>';

  // Countries and devices
  const fill = (id, rows, name) => {
    const maxP = Math.max(1, ...rows.map((r) => r.players));
    $(id).innerHTML = "";
    for (const r of rows) {
      const tr = document.createElement("tr");
      cell(tr, name(r)); cell(tr, r.players); cell(tr, dur(r.total_ms)); meterCell(tr, r.players / maxP);
      $(id).appendChild(tr);
    }
    if (rows.length === 0) $(id).innerHTML = '<tr><td colspan="4" style="text-align:center;color:var(--muted)">No data yet</td></tr>';
  };
  fill("countries", s.countries, (r) => r.country ? flag(r.country) + " " + countryName(r.country) : "Unknown");
  fill("devices", s.devices, (r) => DEVICE_NAMES[r.device] || r.device);
}

load();
setInterval(load, 15000);
</script>
</body>
</html>`;
