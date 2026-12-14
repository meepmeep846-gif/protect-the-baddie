# Polyforge

A free, open-source 3D modeling app written in Rust, built for touch screens first.
It runs in **Safari on iPad** (no App Store, no Mac, no fees) and also as a desktop app.

![icon](assets/icon-192.png)

## Features

- **Glass interface**: a floating toolbar of translucent "liquid glass" buttons with animated
  vector icons, a sliding mode switch, glass chips for X-ray / Wire / Snap, and glass shape pickers
- **Object mode**: add primitives (cube, plane, UV sphere, ico sphere, cylinder, cone, torus, capsule),
  select, move / rotate / scale with an on-screen gizmo, duplicate, array, join, delete,
  apply transform, origin to geometry. New shapes are placed beside what is already there.
- **Architecture**: walls, walls with a window, door or arch, floor slabs, stairs, columns and
  gable roofs in real meters (all adjustable afterwards), a Measure tool that snaps to corners,
  editable dimensions, drop to floor, snap to grid, align, distribute, mirror and Solidify
  (give a plane real thickness)
- **Edit mode** with vertex / edge / face selection: extrude, inset, subdivide, smooth, spin,
  merge, fill, triangulate, flip / recalculate normals, delete, select linked, box select
- **Sculpt mode** built for the Apple Pencil: Draw, Clay, Inflate, Smooth, Flatten, Pinch, Crease,
  Grab, Snake Hook and Mask brushes, pencil pressure, X/Y/Z mirror, stroke stabilizer, auto-smooth, palm rejection,
  a "Sculpt Ball" primitive with up to ~100k faces, and subdivide while sculpting
- **Modifiers**: Mirror (X) and Catmull–Clark subdivision surface (0–3 levels), non-destructive
- **"Adjust last operation" panel**: tweak extrude distance, primitive size/segments, array count… after the fact
- **Materials**: base color, roughness, metallic; flat or smooth shading
- **Viewport**: orbit / pan / zoom, axis navigation ball, perspective / orthographic, floor grid,
  X-ray and wireframe modes, selection outlines
- Undo / redo, snapping, numeric transform fields
- Selecting an object smoothly turns the camera to it (can be switched off in View); a quick
  orbit swipe lets the view glide on and come gently to rest
- Hide objects, show only the selection, show all
- Save a picture of the 3D view as PNG
- **Files**: autosave in the browser, save/open project files (`.polyforge.json`), import / export OBJ
  (opens in most other 3D apps and 3D-printing slicers)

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
| `src/scene.rs` | Objects, transforms, materials, modifiers |
| `src/camera.rs` | Orbit camera, projection and picking rays |
| `src/sculpt.rs` | Sculpt engine: BVH raycasts, brushes, mirror, incremental normals |
| `src/pen.rs` | Apple Pencil input (pressure, 240 Hz coalesced samples, palm rejection) |
| `src/update.rs` | Automatic updates: downloads a new version in the background and switches while hidden |
| `src/store.rs` | IndexedDB autosave for large scenes |
| `src/app/sculpt_ui.rs` | Sculpt mode UI, strokes and gestures |
| `src/app/glass.rs` | Liquid-glass buttons, chips, panels and the animated vector icons |
| `src/render.rs` | WebGL2 / OpenGL renderer (shaded meshes, outlines, grid, overlays) |
| `src/app.rs` | User interface, tools, gestures, gizmo, undo |
| `src/io.rs` | File open/save on web and desktop |

## License

MIT or Apache-2.0, at your option.
