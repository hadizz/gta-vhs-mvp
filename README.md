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

## Controls

| Action | Keys |
|---|---|
| Move / drive | W A S D or arrow keys (on foot, movement follows screen directions) |
| Aim | Mouse |
| Shoot | Left click or Space (hold for auto-fire, 0.25 s cooldown) |
| Enter or exit car | F (stand near the car) |
| Toggle VHS effect | F1 |
| Restart | R |

**Touch (phones and tablets):** on-screen controls appear after the first touch.

| Control | What it does |
|---|---|
| Left half of the screen | Floating stick: walk, or throttle and steer in the car |
| Right half of the screen | Floating stick: aim; push past about a third of the way to fire |
| CAR button | Enter or exit the car |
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
