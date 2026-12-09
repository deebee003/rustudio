<p align="center">
  <img src="assets/icons/rustudio-256.png" width="128" alt="rustudio icon">
</p>

<h1 align="center">rustudio</h1>

<p align="center">
  <a href="https://web.rustudio.org"><img src="https://img.shields.io/badge/Web-web.rustudio.org-26bdfd?logo=webassembly&logoColor=white" alt="Open Rustudio Web"></a>
  <a href="https://discord.gg/pdVZpADpWr"><img src="https://img.shields.io/badge/Discord-join%20the%20server-5865F2?logo=discord&logoColor=white" alt="Join the rustudio Discord"></a>
</p>

**A Roblox Studio that runs in the browser.** Open, edit and save Roblox
places, press Play and run them with real Luau, physics, characters and GUIs,
without installing anything.

> The desktop and Android builds are gone. iOS users get a small WebView app
> (`ios/`); the website is the product.

## Features

- **Editor:** Explorer, Properties, Output, script tabs, move/scale/rotate
  tools, terrain brushes, and Studio's menus and shortcuts.
- **Files:** open and save `.rbxl` / `.rbxlx` places and `.rbxm` / `.rbxmx`
  models in the browser.
- **Play / Run:** separate server and client, remotes, physics that follows
  Studio's solver, R15/R6 characters, sounds, tweens, 2D and 3D GUIs.
- **Luau:** the real Luau VM with most of the engine API real games use
  ([what's missing](docs/ENGINE-GAPS.md)).
- **Rendering:** WebGPU and WebGL2, with lighting, shadows, sky, atmosphere,
  materials, meshes and terrain tuned against Studio.
- **Plugins and Toolbox:** Studio plugins run in the editor, and the Toolbox
  searches the Creator Store and your inventory.
- **Roblox account:** open, save and publish your places, load assets and
  avatars, and use DataStores. The session stays in browser storage.
- **Profiler:** the MicroProfiler window (Ctrl+F6).

## Use it

Open <https://web.rustudio.org>. It works in current Chrome, Edge, Firefox and
Safari on desktop and mobile. The site uses WebGPU when the browser supports
it, and falls back to WebGL2.

Signing in is optional. Everything above works signed out. To open your own
places or private assets, use the account button at the top right and paste
your `.ROBLOSECURITY` cookie; it stays in your browser. See
[docs/AUTH.md](docs/AUTH.md) and [docs/WEB.md](docs/WEB.md).

On an iPhone or iPad you can also use Share > Add to Home Screen. It opens the
site full screen, with no Safari bar.

## iOS app

The iOS app bundles the website build and serves it from a loopback HTTP
server inside the app. It does not load web.rustudio.org. On first launch it
downloads Studio's built-in content from Roblox's CDN, the same content source
the website uses. The app has its own `/__rbx` proxy, so Roblox sign-in and
publishing work without the website. Team Create is off. Open and Save use the
iOS Files app. Downloaded Studio content, accounts and settings stay in the
app's storage on the iPad between launches.

Build the website, copy it into the app, then build the unsigned `.ipa` on
macOS with Xcode 15 or newer:

```sh
WASI_SDK_PATH="$HOME/.local/wasi-sdk" scripts/build-web-release.sh
rm -rf ios/Resources/web && mkdir -p ios/Resources/web && cp -R dist/. ios/Resources/web/
brew install xcodegen
./ios/bundle.sh
# target/ios/rustudio-web-0.10.2-ios.ipa
```

Install it with AltStore, Sideloadly or Xcode. The sideload tool signs it with
your Apple ID. You can also run the **iOS IPA** workflow in GitHub Actions and
download the artifact. See [ios/README.md](ios/README.md).

## Build from source

You need Rust 1.95 or newer, the `wasm32-unknown-unknown` target, and
[wasi-sdk](https://github.com/WebAssembly/wasi-sdk/releases) at
`~/.local/wasi-sdk` (or `WASI_SDK_PATH`) to build Luau.

```sh
rustup target add wasm32-unknown-unknown
cargo install trunk --locked

# Fetch Studio's built-in content once (from Roblox's CDN)
python3 scripts/build-web-bundle.py --fetch

# Build the website into dist/
scripts/build-web-release.sh

# Serve it on http://127.0.0.1:8088
node scripts/serve-web.mjs
```

See [docs/WEB.md](docs/WEB.md) for the full build, self-hosting and
`web.rustudio.org` architecture. [docs/DEVELOPING.md](docs/DEVELOPING.md)
describes the workspace and the checks.

## Docs

- [WEB.md](docs/WEB.md): browser build (WASM), self-hosting, and `web.rustudio.org` architecture
- [DEVELOPING.md](docs/DEVELOPING.md): workspace layout, build and checks
- [MECHANICS.md](docs/MECHANICS.md): every tuning number and where it comes from
- [ENGINE-GAPS.md](docs/ENGINE-GAPS.md): engine API that's still missing
- [AUTH.md](docs/AUTH.md): Roblox sign-in and sessions
- [TEAMCREATE.md](docs/TEAMCREATE.md): Team Create
- [MATERIALS.md](docs/MATERIALS.md): where material textures come from
- [STUDIO-PANELS.md](docs/STUDIO-PANELS.md): panels and pop-out windows
- [UI-PARITY.md](docs/UI-PARITY.md): how the UI was matched to Studio

## Not affiliated with Roblox

rustudio is an independent project. It is not made, endorsed or supported
by Roblox Corporation. "Roblox" and "Roblox Studio" are trademarks of Roblox
Corporation.

This repository doesn't redistribute Roblox Studio or its content. Studio's
built-in content is downloaded from Roblox's own CDN into the browser on
first visit.

## License

Licensed under the [GNU General Public License v3.0](LICENSE) (`GPL-3.0-only`).
Forks and derivative works must remain under GPL-3.0, preserve copyright and
license notices, and clearly state any changes made. Vendored crates in
`vendor/` keep their own licences.
