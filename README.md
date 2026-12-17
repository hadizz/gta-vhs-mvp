# GTA-style VHS MVP (Godot 4)

A tiny top-down, fixed-camera 3D sandbox: two crossing streets, box buildings, a character with a pistol, one drivable car, and a few target dummies, all under a full-screen VHS filter. Everything is built from primitive meshes in code. There are no external assets.

Tested with **Godot 4.7.2** (Compatibility renderer, so it also runs on the web) on macOS.

**Play in the browser:** https://hadizz.github.io/gta-vhs-mvp/ (click the game once so it gets keyboard focus).

Every push to `main` rebuilds and redeploys the web version through GitHub Actions (`.github/workflows/deploy-web.yml`): the workflow downloads Godot 4.7.2 and its web export template, exports with the `Web` preset, and publishes to GitHub Pages.

## Run

Open the folder in Godot and press **Play** (F5). Or from a terminal:

```bash
/Applications/Godot.app/Contents/MacOS/Godot --path /path/to/gta-vhs-mvp
```

Headless sanity check (should print nothing but the engine banner):

```bash
/Applications/Godot.app/Contents/MacOS/Godot --headless --path . --quit
```

## Multiplayer (online, 2 rooms × 8 players)

The start menu has your **name**, **Play online**, **Play solo** and **Instructions**, and shows how many players are online.

- **Play online** puts you in a public room. It fills room 1 first, then room 2, so players end up together.
- Everyone sees each other walk, drive and shoot.
- **Hearts:** every player has 3. A bullet takes 1, and getting run over by a car takes all 3. Shooting a car hurts its driver; a driver who loses the last heart blows up with the car, and the car goes back to its parking spot. At 0 hearts you are "WASTED" and respawn after 3 seconds with full hearts, no gun, and a short spawn protection. Each player's hearts float above their head.
- Knocking down a player or a dummy counts as a kill.
- There are 2 cars, and only one player can drive a car at a time.
- **Names:** set your name in the start menu (max 12 characters, saved on the device). It shows at the top right of your screen, and other players see it in messages like "HADI WASTED ALEX". The top of the screen shows how many players are in your game.
- In online mode **R** respawns you instead of reloading the world.

How it works: `relay/` is a Cloudflare Worker. Each room is a Durable Object that forwards messages between its players, gives out player slots, and decides who gets a car when two players try to enter it. Each game is in charge of its own player and the car it drives, and sends its state 12 times a second. When a bullet hits another player, the shooter's game asks the victim's game to fall over.

## Weapons, demons and destruction

- **Guns** (one at a time): pistol (20 bullets), SMG (40, fast), shotgun (8 shells, 6 pellets, short range).
- **Grenades** (G or Q, phone: NADE): thrown toward the mouse, explode after a moment. Hurt everyone close, you included.
- **Banana peels** (B or E, phone: PEEL): dropped behind you. Whoever steps on one slips and loses a heart; cars spin out; demons fall over.
- **Destruction:** crates, red barrels (they explode and set off others), bins, hydrants, lamps and trees break from bullets, fast cars and explosions, and come back after 45 s.
- **Demons** come in waves from the edges and chase the nearest player. Every third wave is a **boss fight**: a big demon with a health bar that throws fireballs and hits hard. Online, the player with the lowest slot runs the demons for everyone.
- **Cars:** 20 seconds of driving, then you're dropped out and can't take a car for 10 seconds. Shooting a car hurts its driver; a driver who dies blows up with the car.
- The map has invisible walls at its edge (white curb).
- **Phones:** lower 3D resolution, no shadows or glow, 30 fps, to keep them cool.
- If the connection drops (screen locked, tab in the background), the game reconnects by itself.

## Watching the server

- **Admin page** → "Live rooms": who is in each room, their car, when the server last heard from them, and how long they've been connected.
- **Live server log:** run `npx wrangler tail` in `relay/`, or open Cloudflare dashboard → Workers → gta-vhs-relay → Logs. It logs every join and leave, with the reason ("closed" or "silent 45 s").

## Guns and med kits

- Everyone starts **unarmed**. Pick up a gun from the street to get a pistol with **20 bullets**. When it's empty you're unarmed again.
- A **med kit** gives back 1 heart. You only pick one up when you're missing a heart.
- Pickups float above a glowing ring: yellow for guns, green for med kits.
- They appear at random spots on the streets and sidewalks. There are up to 3 guns and 2 med kits at a time, and a new one spawns every 6 seconds until the map is full again.
- **Online,** the room server spawns pickups and decides who grabbed one first, so everyone sees the same items. **Solo,** the game spawns them itself with the same rules.
- Spots: `SPOTS` in `scripts/pickups.gd`, which must match `SPOT_COUNT` in the relay.

## Analytics and admin panel

Every running game, solo or online, checks in with the relay when it starts and every 30 seconds after that.

A check-in is anonymous. It contains:
- a random player id kept on the device
- a random session id
- solo or online
- the device type: desktop, web-desktop or web-mobile
- this session's counters: shots, players wasted, dummies wasted, deaths, guns and med kits picked up, car rides

The relay adds the country from Cloudflare and stores everything in a Cloudflare D1 database (`relay/migrations/`). A cron job saves the number of live players every 5 minutes, for the peaks and the 24-hour chart.

Open **`https://gta-vhs-relay.hadiz.workers.dev/admin`**. In production it sits behind **Cloudflare Access**, so you sign in with your own email and nobody else gets in (see "Admin login" below). It shows:

- who is playing right now: solo, online, or on phone
- how many players are in each room
- today: players (new and returning), play time, average per player, and the peak number of players at once
- all-time totals
- a chart of players over the last 24 hours
- today's gameplay: kills, deaths, shots, guns and med kits looted, car rides
- a table of the last 30 days: players, new, returning, peak, sessions, play time, average per player, average session, longest session, online sessions, phone players, kills, deaths, shots
- top countries and devices over the last 30 days

Days are counted in your browser's time zone.

Limits: play time is measured in 30-second steps. A tab left in the background for more than 5 minutes starts a new session. A "player" means one browser or device.

| Piece | File |
|---|---|
| Relay, rooms, analytics API | `relay/src/index.js`, `relay/wrangler.toml` |
| Admin page | `relay/src/admin.js` |
| Connection and check-ins (autoload `Net`) | `scripts/net.gd` (`DEFAULT_RELAY` holds the server address) |
| Start menu | `scripts/lobby.gd` |
| Guns and med kits | `scripts/pickups.gd` |
| Other players | `scripts/remote_player.gd`; shared look in `scripts/avatar.gd` |
| Sync, PvP, car ownership | the "Online" section of `scripts/main.gd` |

**Run locally.** On localhost the admin page opens without a login.

```bash
cd relay && npm install
npx wrangler d1 migrations apply gta-vhs-analytics --local
npx wrangler dev --port 8787
```

Then:

- Web: open `http://localhost:8060/?relay=ws://127.0.0.1:8787`.
- Desktop: `Godot --path . -- --relay=ws://127.0.0.1:8787`.
- Admin page: `http://127.0.0.1:8787/admin`.

**Deploy.** This needs a free Cloudflare account and `npx wrangler login`.

```bash
cd relay
npx wrangler d1 create gta-vhs-analytics      # paste the printed database_id into wrangler.toml
npx wrangler d1 migrations apply gta-vhs-analytics --remote
npx wrangler deploy
```

**Admin login (Cloudflare Access)**

In the Cloudflare dashboard, go to **Zero Trust → Access → Applications → Add an application → Self-hosted**, then:

1. Set **Domain** to `gta-vhs-relay.hadiz.workers.dev` and **Path** to `admin`.
2. Add a policy: **Allow**, **Include → Emails →** your email address.
3. Save. Copy the application's **AUD tag**, and note your **team name** (the `<team>` in `<team>.cloudflareaccess.com`).
4. Tell the Worker both values, so it also checks the login itself:

   ```bash
   npx wrangler secret put ACCESS_TEAM   # the team name
   npx wrangler secret put ACCESS_AUD    # the AUD tag
   ```

Once both are set, `/admin` only opens for someone who signed in through Access. Without them, the admin page only opens on localhost (local dev).

## Controls

| Action | Keys |
|---|---|
| Walk | W walks toward the mouse, S walks back. To turn, point the mouse. |
| Aim | Mouse (the player always faces it) |
| Drive | W / S throttle and brake, A / D steer |
| Shoot | Left click or Space (hold for auto-fire, 0.25 s cooldown). Needs a looted gun. |
| Enter or exit car | F (stand near the car) |
| Toggle VHS effect | F1 |
| Restart | R |

**Touch (phones and tablets):** on-screen controls appear after the first touch.

| Control | What it does |
|---|---|
| Left half of the screen | Floating stick: walk, or throttle and steer in the car |
| FIRE button (bottom right) | Shoot; hold for auto-fire. You shoot the way you walk or last walked. |
| CAR button | Enter or exit the car (shows only next to a car, or while driving) |
| VHS / R buttons | Toggle the VHS effect / restart |

Landscape plays best. Portrait works too: the camera keeps a fixed width and the HUD is scaled up. The touch UI is `scripts/touch_controls.gd`; it drives the same input actions as the keyboard, so player and car code are shared.

The input map is registered in code at startup (`scripts/main.gd`, `_setup_input`), not in `project.godot`.

## Tweaking the VHS look

The effect is `shaders/vhs.gdshader`, on `VHS/VHSRect` in `scenes/main.tscn` (CanvasLayer, layer 100). Select **VHSRect**, then open **Material → Shader Parameters** in the Inspector. While the game is running, use the **Remote** tab of the Scene dock to change values live.

| Group | Uniform | What it does |
|---|---|---|
| master | `effect_mix` | 0 = clean image, 1 = full VHS |
| chromatic_aberration | `chroma_offset`, `chroma_edge_boost` | Red/blue split, and how much stronger it gets toward the edges |
| wobble_jitter | `wobble_amount`, `wobble_freq`, `jitter_amount` | Slow sideways wave and per-line shake |
| | `glitch_chance`, `glitch_rate`, `glitch_strength` | Random "tracking glitch" bands that shove lines sideways |
| tracking_bar | `bar_strength`, `bar_speed`, `bar_height`, `bar_shift` | The rolling noisy distorted band |
| scanlines | `scanline_intensity`, `scanline_count` | Line darkening (capped to half the real pixel rows so it never aliases on Retina) |
| color_bleed | `bleed_amount`, `luma_soften` | Horizontal chroma smear, plus a little luma blur |
| noise | `noise_amount`, `dropout_amount` | Animated grain and white dropout specks |
| color_grade | `black_lift`, `contrast`, `saturation`, `tint_shift`, `bloom_amount`, `bloom_threshold` | Faded, magenta/cyan, slightly blown-out tape look |
| vignette_crt | `vignette_amount`, `crt_curvature`, `curvature` | Dark corners and optional barrel curvature |

Distortion offsets are measured on a virtual 640×480 tape grid, so the look stays the same at any window size and on HiDPI displays.

The camcorder overlay (blinking `● REC`, `PLAY ▶`, date and a ticking clock) is a set of Labels in `scripts/hud.gd`. It uses the system font Menlo/Monaco. It sits below the VHS layer, so the filter distorts it like text burned into the tape. F1 hides the shader and the overlay together. The kill counter and the hint line stay visible.

Other tunables:

- **Car feel:** the exported vars at the top of `scripts/car.gd` (`max_speed`, `accel`, `grip`, `steer_speed`, `drag`, …).
- **Camera:** `scripts/camera_rig.gd` (`follow_speed`, `look_ahead`, pitch and yaw). Orthographic size is on `CameraRig/Camera3D` (22).

## Files

```
project.godot
scenes/main.tscn        root, camera rig, HUD layer, VHS layer
scripts/main.gd         builds the world, spawns things, input map, enter/exit car, F1, restart
scripts/player.gd       on-foot movement, mouse aim, hitscan pistol, tracer, muzzle flash
scripts/car.gd          arcade car controller on CharacterBody3D
scripts/camera_rig.gd   fixed 45°/45° orthographic follow camera
scripts/dummy.gd        target: flash red, tip over, respawn after 4 s
scripts/hud.gd          kills, hint, camcorder overlay
scripts/touch_controls.gd  on-screen sticks and buttons for touch devices
scripts/net.gd          autoload: relay connection and analytics check-ins
scripts/lobby.gd        start menu (online / solo)
scripts/remote_player.gd  other players, moved by network state
scripts/avatar.gd       character look, gun, hurt flash, knock-down animation, tracers
scripts/pickups.gd      guns and med kits (random spots, solo spawner, server-synced online)
relay/                  Cloudflare Worker: room relay, analytics API, admin page
scripts/mesh_util.gd    small helpers for primitive meshes and colliders (extra helper file)
shaders/vhs.gdshader    the VHS post-process
```

## Notes and simplifications

- **No gravity.** The player and car are floating CharacterBody3Ds locked to y = 0 on a flat world. Sidewalks are visual only and have no collision.
- **Collision layers:** 1 world, 2 player, 3 car, 4 dummies. The car passes through dummies. Above about 5 m/s it knocks them over.
- **Shooting:** shots are horizontal, from the muzzle toward the cursor's point on the ground. If the cursor is behind the player or very close, the shot goes straight ahead.
- **Exiting the car:** you exit on the driver (left) side. If a building is there, you exit on the right side, then behind the car.
- **Walls:** the car bounces off walls when it hits them hard, and slides along them otherwise.
- **Kill count:** it goes up for every knockdown. Dummies respawn, so it keeps growing.
- **Renderer:** Compatibility (OpenGL / WebGL 2), required for the web build. Forward+ also works on desktop if you prefer it.
- **Local web build:** `Godot --headless --path . --export-release "Web" build/web/index.html`, then serve `build/web` with `python3 -m http.server`. Threads are off in the preset, so no special server headers are needed.
