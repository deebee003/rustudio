# Developing rustudio

rustudio is built for the browser (`wasm32-unknown-unknown`, WebGPU / WebGL2).
There is no desktop build, CLI harness or installer.

## Build and run

```sh
rustup target add wasm32-unknown-unknown
cargo check -p rustudio-web --target wasm32-unknown-unknown
```

The release build needs [wasi-sdk](https://github.com/WebAssembly/wasi-sdk/releases)
for the Luau C++ sources:

```sh
# Once: Studio's built-in content
python3 scripts/build-web-bundle.py --fetch

# Website into dist/
scripts/build-web-release.sh

# http://127.0.0.1:8088
node scripts/serve-web.mjs
```

`scripts/build-web-fast.sh` builds a faster, unoptimized bundle for local
iteration. [WEB.md](WEB.md) covers self-hosting and `web.rustudio.org`.

## Which crate do I edit?

| Package | Edit here for |
|---|---|
| `rustudio` (root) | Studio UI, editing tools, plugins, and project workflows |
| `rustudio-core` | Documents, undo, file I/O, math, assets, meshes, and terrain data |
| `rustudio-physics` | Rigid bodies, collisions, queries, and humanoid physics |
| `rustudio-render` | Rendering, shaders, lighting, skinning, and world-space GUIs |
| `rustudio-engine` | Luau APIs, simulation, replication, GUIs, avatar, and audio |
| `rustudio-player` | Play and Run, game input, and the game menu |
| `rustudio-net` | Team Create connections and live synchronization |
| `rustudio-account` | Sign-in, avatars, asset access, and publishing |
| `rustudio-web` | The browser entry point and canvas setup |
| `web/` | The page shell, loading screen and browser input bridges |

## Source paths

| Path | What it does |
|---|---|
| `crates/rustudio-core/src/doc.rs` | the document: DOM, undo/redo, copy/paste, group, file I/O |
| `crates/rustudio-render/src/render.rs`, `crates/rustudio-render/src/shader.wgsl` | wgpu renderer (offscreen MSAA texture shown in egui) |
| `crates/rustudio-render/src/scene.rs` | turns parts and Lighting into draw data |
| `src/viewport.rs` | camera input, picking, selection boxes, gizmos |
| `src/explorer.rs`, `src/properties.rs` | the Explorer and Properties panels |
| `src/app.rs` | menus, toolbar, shortcuts, docking |
| `crates/rustudio-engine/src/runtime.rs`, `crates/rustudio-engine/src/ltypes.rs` | Luau runtime: Instance API, signals, scheduler; Roblox datatypes |
| `crates/rustudio-player/src/play.rs`, `crates/rustudio-physics/src/physics.rs` | Play / Run / Stop, character, rapier3d physics |
| `src/script_editor.rs` | script tabs: highlighting, line numbers, syntax check |
| `crates/rustudio-engine/src/replicate.rs` | server → client copy and per-frame replication |
| `crates/rustudio-engine/src/rig.rs`, `crates/rustudio-engine/src/avatar.rs` | R15 / R6 rigs, posing from Motor6D.Transform, states; avatar loading and dressing |
| `crates/rustudio-core/src/terrain.rs`, `crates/rustudio-engine/src/audio.rs` | voxel terrain (SmoothGrid) decoding and meshing; sound playback (Web Audio) |
| `crates/rustudio-engine/src/gui.rs`, `crates/rustudio-engine/src/gui_walk.rs`, `crates/rustudio-engine/src/gui_input.rs` | GUIs: fonts, images, rich text; layout and drawing of one GUI; placing GUIs on screen / surfaces / billboards and the mouse and keyboard |
| `crates/rustudio-account` | the Roblox session (cookie, browser storage, CSRF), profile and avatar, experiences, downloads, publishing |

## Checks

- `cargo check -p rustudio-web --target wasm32-unknown-unknown` for the Rust
  side.
- `python3 tools/web/check-wasm-panics.py` guards against wasm runtime panics.
- `node --check scripts/serve-web.mjs` and the relay tests under `scripts/`
  for the self-host server.
- Open the built page and try the change. There is no screenshot harness any
  more; the browser is the test.
