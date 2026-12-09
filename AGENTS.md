# AGENTS.md

Notes for coding agents (and people) working on rustudio. The README covers
what the project is; this is how to find your way around and check your work.

This repository ships the browser build and a thin iOS WebView wrapper.
The desktop and Android builds are gone. Do not add native editor entry
points for them.

## Build and check

```sh
rustup target add wasm32-unknown-unknown
cargo check -p rustudio-web --target wasm32-unknown-unknown
```

A release build needs [wasi-sdk](https://github.com/WebAssembly/wasi-sdk/releases)
for the Luau C++ sources:

```sh
WASI_SDK_PATH="$HOME/.local/wasi-sdk" trunk build --release
```

The workspace is the app (`src/`) plus the engine crates under `crates/`:
`rustudio-core` (document, files, assets), `rustudio-render` (wgpu),
`rustudio-physics`, `rustudio-engine` (Luau, API domains, replication, GUI),
`rustudio-player` (Play), `rustudio-account` (Roblox session) and
`rustudio-net` (Team Create). `crates/rustudio-web` is the browser entry
point and `web/` is the page shell. Crates in `vendor/` are third-party;
change them only when there is no way around it.

`cargo test --workspace` does not run: the tests and harness were part of the
removed desktop build. Check changes with the wasm check and with a browser
run of the built site.

## iOS app

`ios/` is a WKWebView shell around a bundled copy of the web build. It starts
a loopback HTTP server on 127.0.0.1 and serves `ios/Resources/web`; it does not
load web.rustudio.org. Build the website first and copy `dist/` there:

```sh
WASI_SDK_PATH="$HOME/.local/wasi-sdk" scripts/build-web-release.sh
rm -rf ios/Resources/web && mkdir -p ios/Resources/web && cp -R dist/. ios/Resources/web/
brew install xcodegen
./ios/bundle.sh
# target/ios/rustudio-web-<version>-ios.ipa  (unsigned)
```

Studio content comes from Roblox's CDN on first launch. The app's loopback
server has its own `/__rbx` proxy, so sign-in and publishing work without the
website; Team Create still has no WebSocket relay. `.rbxl`/`.rbxlx` and
`.rbxm`/`.rbxmx` files open and save through the iOS Files app.

The server uses `LocalWebServer.stablePort` (8088). WebKit keys storage by
origin, so do not use a random port: a new port loses the Studio asset cache,
signed-in accounts and settings. If 8088 is busy, fail with a clear error
instead of silently switching ports. An external keyboard, mouse or trackpad
on iPad is supported: the web view is the first responder, the canvas takes
DOM focus on launch and when the app becomes active, and the page switches the
editor from touch-sized UI to desktop UI when it sees indirect input. The
`.github/workflows/ios.yml` workflow builds the site on Ubuntu and the
unsigned `.ipa` on a macOS runner. It cannot run on Linux.

## Seeing a change work

Build it, serve `dist/` with `node scripts/serve-web.mjs`, and use the page in
a browser. [docs/WEB.md](docs/WEB.md) has the build and hosting details.
Look at the result. A check that passes while the page is wrong is not a fix.

## Where things are

[docs/DEVELOPING.md](docs/DEVELOPING.md) maps each workspace crate to its responsibilities and lists the main source files.
The rest of `docs/`:

- [docs/MECHANICS.md](docs/MECHANICS.md): every tuning number and where it
  comes from. The values live in `crates/rustudio-core/src/mech.rs` and `mechanics.json`.
- [docs/ENGINE-GAPS.md](docs/ENGINE-GAPS.md): engine API that's still missing,
  measured by playing real places.
- [docs/UI-PARITY.md](docs/UI-PARITY.md), [docs/MATERIALS.md](docs/MATERIALS.md): matching Studio's editor UI and materials.
- [docs/TEAMCREATE.md](docs/TEAMCREATE.md), [docs/AUTH.md](docs/AUTH.md): Team Create and sign-in.
- `checks/`: sample places and notes comparing rustudio with Studio.

## How changes should look

- The goal is to behave like Roblox Studio. When you change a behaviour or a
  number, say what it's based on (Studio's behaviour, the API dump, a
  measurement) or mark it as an estimate, the way docs/MECHANICS.md does.
- New tuning values go in `crates/rustudio-core/src/mech.rs` / `mechanics.json` with a line in
  docs/MECHANICS.md, not as constants scattered in the code.
- Engine API is checked against Roblox's real API (`api-dump.json`). Only add
  members Roblox actually has, and update docs/ENGINE-GAPS.md when you close
  a gap.
- Keep a change to one thing, match the style of the surrounding code.
