# Polyforge

A free, open-source 3D modeling app written in Rust, built for touch screens first.
It runs in **Safari on iPad** (no App Store, no Mac, no fees) and also as a desktop app.

![icon](assets/icon-192.png)

## Features

- **Clean, flat interface**: solid dark surfaces without gloss or highlights, one warm accent
  color, a floating toolbar with animated vector icons, a sliding mode switch, chips for
  X-ray / Wire / Snap, and shape pickers
- **Object mode**: add primitives (cube, plane, UV sphere, ico sphere, cylinder, cone, torus, capsule),
  select, move / rotate / scale with an on-screen gizmo, duplicate, array, join, delete,
  apply transform, origin to geometry. New shapes are placed beside what is already there.
- **Architecture**: walls, walls with a window, door or arch, floor slabs, stairs, columns and
  gable roofs in real meters (all adjustable afterwards), a Measure tool that snaps to corners,
  editable dimensions, drop to floor, snap to grid, align, distribute, mirror and Solidify
  (give a plane real thickness)
- **Edit mode** with vertex / edge / face selection: extrude, inset, **bevel**, **loop cut**,
  **knife** (draw a line to cut), **bisect** (cut with a plane, optionally removing one half),
  **bridge** two open borders, subdivide, smooth, spin, merge, fill, triangulate, flip / recalculate
  normals, delete, select linked, **edge loop / ring select**, box select, and **soft
  (proportional) editing** that pulls nearby vertices along
- **Boolean**: difference, union and intersect between objects
- **Sculpt mode** built for the Apple Pencil: Draw, Clay, Inflate, Smooth, Flatten, Pinch, Crease,
  Grab, Snake Hook and Mask brushes, pencil pressure, X/Y/Z mirror, stroke stabilizer, auto-smooth, palm rejection,
  a "Sculpt Ball" primitive with up to ~100k faces, and subdivide while sculpting
- **Modifiers**, non-destructive and in a stack you can reorder, switch off and apply: Mirror (X, Y, Z),
  Array, Bevel, Solidify, Smooth, Displace (noise), Screw, Simple Deform (twist, bend, taper,
  stretch), Cast, Decimate, Weld, Triangulate, Wireframe, plus Catmull–Clark subdivision (0–3 levels)
- **Lights, cameras and rendering**: point, sun, spot and area lights with color and power; cameras with
  field of view and "look through"; Render Image (F12) is a path tracer with soft shadows, reflections,
  bounced light, world light, exposure and transparent background, saved as PNG
- **Animation**: keyframes for location, rotation and scale with a timeline (play, scrub, jump between keys,
  auto-key, smooth / linear / constant motion); render the animation to PNG frames or export it in glTF
- **Parents and collections**: children follow their parent (Ctrl+P / Alt+P); collections group objects in
  the Outliner, which also shows the hierarchy
- **Rigging**: armatures (single bone or a ready human skeleton), bone editing (extrude, subdivide,
  duplicate, parent, symmetrize .L/.R), Pose Mode with drag-to-pose Auto IK and IK targets, pose
  copy / paste / mirror, bone keyframes, and binding meshes with automatic (heat), envelope or empty weights
- **Weight Paint**: a blue-to-red heat map per vertex group, Draw / Blur / Sample with pencil pressure,
  auto-normalize, and group tools (normalize, clean, smooth, invert, mirror)
- **Shape keys**: shape a key in Edit or Sculpt Mode, mix them with sliders, mute and keyframe their values
- **"Adjust last operation" panel**: tweak extrude distance, primitive size/segments, array count… after the fact
- **Materials**: base color, roughness, metallic; flat or smooth shading
- **Viewport**: orbit / pan / zoom, axis navigation ball, perspective / orthographic, floor grid,
  X-ray and wireframe modes, selection outlines
- Undo / redo, snapping, numeric transform fields
- Selecting an object smoothly turns the camera to it (can be switched off in View); a quick
  orbit swipe lets the view glide on and come gently to rest
- Hide objects, show only the selection, show all
- Save a picture of the 3D view as PNG
- **Files**: autosave in the browser, save/open project files (`.polyforge.json`), import / export OBJ,
  **STL** (for 3D printing) and **glTF / GLB** (with materials; opens in Blender, web viewers, game
  engines)
- **2D drawing and animation** (tap **2D** at the top left), in the spirit of Blender's Grease Pencil:
  pressure-sensitive lines with the Apple Pencil, eraser (points or whole strokes), fill bucket that
  closes small gaps, eyedropper, line / polyline / arc / box / circle (filled or not), select,
  move / rotate / scale, flip, smooth, simplify, arrange; layers (show, lock, opacity, reorder,
  duplicate, merge down, rename); colors with a line and / or fill color; a timeline with keyframes
  that hold until the next, playback, onion skin, additive drawing and automatic inbetweens;
  canvas size presets and background; export as PNG, transparent PNG, animated PNG, SVG and
  animated SVG. Drawings are saved with the project and autosaved.
- **ESP32**: switch, dim, move and read the parts wired to an ESP32 over Wi-Fi, and program it
  from steps (or as text). The program stays on the board and runs without the app. See below.

## Use it on your iPad (free)

1. Open the app's web address in **Safari** (see "Publish it for free" below).
2. Tap **Share → Add to Home Screen**. It now opens full screen like a normal app and works offline.

The app **updates itself**, like apps from the App Store: it downloads a new version quietly in
the background and switches to it only while it is not on screen (when you go to the Home Screen
or another app) or the next time you open it. It never restarts while you are working, and you
come back to the same scene and mode.

### Touch controls

| Gesture | Action |
| --- | --- |
| One finger on empty space | Orbit the view |
| Two fingers drag / pinch | Pan / zoom |
| Tap | Select (turn on **＋ Multi-select** to add to the selection) |
| Drag gizmo arrows / rings / squares | Move / rotate / scale along an axis |
| Drag gizmo center | Move freely / rotate on screen / scale evenly |
| ✋ 🔍 buttons (top-right) | Drag to pan / zoom with one finger |
| Axis ball (top-right) | Drag to orbit, tap a ball to look along that axis |

### Sculpting with the Apple Pencil

Add **Sculpt Ball** (or use any object) and tap **Sculpt Mode**. Then:

| Input | Action |
| --- | --- |
| Apple Pencil | Sculpt; press harder for a stronger stroke (and a bigger brush, if turned on) |
| One finger | Orbit (only the pencil sculpts, so a resting palm does nothing) |
| Two fingers | Pan / zoom / twist |
| Two-finger tap / three-finger tap | Undo / redo |
| Hold **≈ Smooth** or **± Invert** with the other hand | Smooth or invert while held; tap to latch |
| Size / Str. sliders (top-left) | Brush size and strength |

The **Brush** panel on the right has the pressure curve, stabilizer, auto-smooth, mirror axes,
"front faces only", and an option to sculpt with a finger too. Big sculpts are autosaved in the
browser's IndexedDB storage.

A hardware keyboard works too (Blender-style keys: Tab, G/R/S, E, I, X, Shift+D, Ctrl+Z, …).
See **Help → Touch & keyboard controls** in the app.

## Control and program an ESP32

Polyforge talks to ESP32 boards (ESP32, ESP32-S3, ESP32-C3) that run its firmware
(`esp32/PolyforgeESP32`). Tap **ESP32** in the header.

1. **Install the firmware once** from a computer with Chrome or Edge: open the installer at
   `https://<your-user>.github.io/<repo-name>/esp32/`, plug the board in by USB and press **Install**.
   (Or open `esp32/PolyforgeESP32` in the Arduino IDE with ESP32 core 3 or newer.)
2. **Wi-Fi**: the board opens a Wi-Fi called `Polyforge-…`. Join it from the iPad; a page asks for
   your own Wi-Fi. Hold BOOT for 3 seconds to set it up again later.
3. **Open `http://polyforge.local`** in Safari. The ESP32 loads Polyforge from GitHub Pages into its own
   address, which is the only way Safari lets a page talk to a device on the network. The ESP32
   window opens by itself. Projects saved there are kept separately from the normal web app.

In the window:

- **Control**: add the parts you wired (light/switch, dimmer, servo, buzzer, button, sensor), pick
  their pins and use them live.
- **Program**: build a program from steps: switch, brightness, servo, tone, wait, wait until,
  repeat, forever, if / otherwise, sensor sets output, message, stop. **Run** sends it to the board,
  which saves it and runs it, also after a restart. The running step lights up. Nine examples
  (blink, traffic light, servo sweep, night light, melody, …) are included in `esp32/examples`.
- **Firmware**: board details, firmware updates over Wi-Fi (from this site, or your own `.bin`),
  Wi-Fi settings, restart.

The programs are plain text, one step per line:

```text
# Blink the LED on pin 2
on 2
wait 500
off 2
wait 500
```

`esp32/PolyforgeESP32/pf_lang.h` runs them on the board; `src/esp.rs` reads and writes them in the
app; `esp32/test/lang_test.cpp` tests the board side on a computer
(`g++ -std=c++17 esp32/test/lang_test.cpp && ./a.out esp32/examples`).

The board's web API (all JSON, `POST`s need the header `X-Polyforge: 1`):
`GET /api/info`, `GET /api/state?in=4&analog=34`, `POST /api/cmd` (live steps),
`GET|POST /api/program?run=1`, `POST /api/run`, `POST /api/reset`, `POST /api/update` (firmware
image as the body), `GET|POST /api/wifi`, `GET /api/scan`, `POST /api/restart`.

## Publish it for free

The included GitHub Actions workflow (`.github/workflows/pages.yml`) builds the web version and
deploys it to **GitHub Pages** on every push to `main`.

1. GitHub Pages is free for **public** repositories (private repos need a paid plan).
2. In the repository settings: **Settings → Pages → Build and deployment → Source: GitHub Actions**.
3. Push to `main`. The app appears at `https://<your-user>.github.io/<repo-name>/`.

Any static host works too (Cloudflare Pages, Netlify, …): upload the `dist/` folder from `trunk build --release`.

## Build it yourself

Requires [Rust](https://rustup.rs).

```bash
# Desktop app
cargo run --release

# Web app (what runs on iPad)
rustup target add wasm32-unknown-unknown
cargo install trunk --locked
trunk serve --release          # open http://127.0.0.1:8080
trunk build --release          # static site in dist/

# Tests
cargo test
```

## Code map

| File | What it does |
| --- | --- |
| `src/mesh.rs` | Polygon mesh, primitives and all modeling operations (extrude, inset, Catmull–Clark, OBJ…) |
| `src/meshops.rs` | Bevel, loop cut, edge loops / rings, bridge, bisect and knife |
| `src/csg.rs` | Boolean operations (BSP tree) |
| `src/modifiers.rs` | The modifier stack (Array, Bevel, Displace, Screw, Simple Deform, …) |
| `src/anim.rs` | Keyframes, interpolation and the timeline |
| `src/raytrace.rs` | Render Image: BVH path tracer with lights, shadows and reflections |
| `src/formats.rs` | STL and glTF / GLB import and export |
| `src/scene.rs` | Objects, transforms, materials, modifiers |
| `src/camera.rs` | Orbit camera, projection and picking rays |
| `src/sculpt.rs` | Sculpt engine: BVH raycasts, brushes, mirror, incremental normals |
| `src/pen.rs` | Apple Pencil input (pressure, 240 Hz coalesced samples, palm rejection) |
| `src/update.rs` | Automatic updates: downloads a new version in the background and switches while hidden |
| `src/store.rs` | IndexedDB autosave for large scenes and 2D drawings |
| `src/draw.rs` | 2D drawings: layers, keyframes, strokes, fill bucket, inbetweens, PNG / SVG export |
| `src/app/draw2d.rs` | The 2D workspace: tools, canvas, layers, colors, timeline |
| `src/app/sculpt_ui.rs` | Sculpt mode UI, strokes and gestures |
| `src/app/glass.rs` | Flat buttons, chips, panels and the animated vector icons |
| `src/render.rs` | WebGL2 / OpenGL renderer (shaded meshes, outlines, grid, overlays) |
| `src/app.rs` | User interface, tools, gestures, gizmo, undo |
| `src/io.rs` | File open/save on web and desktop |
| `src/app/esp_ui.rs` | The ESP32 window: connection, live parts, step editor, firmware updates |
| `src/esp.rs` | The ESP32 step language in the app (read, write, check) |
| `src/net.rs` | Small HTTP client (fetch on the web, a socket on desktop) |
| `esp32/` | ESP32 firmware, its step language, examples, tests and the install page |

## License

MIT or Apache-2.0, at your option.
