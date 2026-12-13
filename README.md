# Polyforge

A free, open-source 3D modeling app written in Rust, built for touch screens first.
It runs in **Safari on iPad** (no App Store, no Mac, no fees) and also as a desktop app.

![icon](assets/icon-192.png)

## Features

- **Object mode**: add primitives (cube, plane, UV sphere, ico sphere, cylinder, cone, torus, capsule),
  select, move / rotate / scale with an on-screen gizmo, duplicate, array, join, delete,
  apply transform, origin to geometry
- **Edit mode** with vertex / edge / face selection: extrude, inset, subdivide, smooth, spin,
  merge, fill, triangulate, flip / recalculate normals, delete, select linked, box select
- **Modifiers**: Mirror (X) and Catmull–Clark subdivision surface (0–3 levels), non-destructive
- **"Adjust last operation" panel**: tweak extrude distance, primitive size/segments, array count… after the fact
- **Materials**: base color, roughness, metallic; flat or smooth shading
- **Viewport**: orbit / pan / zoom, axis navigation ball, perspective / orthographic, floor grid,
  X-ray and wireframe modes, selection outlines
- Undo / redo, snapping, numeric transform fields
- **Files**: autosave in the browser, save/open project files (`.polyforge.json`), import / export OBJ
  (opens in most other 3D apps and 3D-printing slicers)

## Use it on your iPad (free)

1. Open the app's web address in **Safari** (see "Publish it for free" below).
2. Tap **Share → Add to Home Screen**. It now opens full screen like a normal app and works offline.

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
| `src/render.rs` | WebGL2 / OpenGL renderer (shaded meshes, outlines, grid, overlays) |
| `src/app.rs` | User interface, tools, gestures, gizmo, undo |
| `src/io.rs` | File open/save on web and desktop |

## License

MIT or Apache-2.0, at your option.
