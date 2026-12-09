# Rustudio iOS app

The app bundles the web build and serves it from a loopback HTTP server inside
the app. It does not load <https://web.rustudio.org>. The page is a normal
HTTP origin (`http://127.0.0.1:8088`) on the loopback interface only, so
WebAssembly, fetch, ES modules and browser storage work as they do on the site.

The app still uses Roblox's CDN for Studio's built-in content when the boot
pack is not in the bundle. That is the same content source as the website; no
Roblox content is shipped in the IPA. The app's loopback server has its own
`/__rbx` proxy, so Roblox sign-in and publishing work without the website.
Team Create is off because the WebSocket relay is not in the app.

Open and Save use the iOS Files app. The app declares `.rbxl`/`.rbxlx` and
`.rbxm`/`.rbxmx` document types, and `application(_:open:options:)` opens a
place sent from Files or another app.

## Keyboard and mouse

An external keyboard, mouse or trackpad works on iPad. The app makes the web
view the first responder and focuses the canvas on launch and when the app
becomes active again, so hardware key events reach the editor. Pointer events,
hover, right-click, the wheel and trackpad scrolling use the normal web APIs.
The page detects indirect input and switches the editor from touch-sized rows
to desktop rows; a phone keeps its touch UI. If iPadOS does not provide
Pointer Lock, the system pointer stays visible so the mouse can still reach
menus.

## Build

Needs macOS with Xcode 15 or newer and XcodeGen, plus the website build
requirements from [../docs/WEB.md](../docs/WEB.md) for step 1.

```sh
# 1. Build the website (wasi-sdk + trunk)
WASI_SDK_PATH="$HOME/.local/wasi-sdk" scripts/build-web-release.sh

# 2. Put the build inside the app
rm -rf ios/Resources/web
mkdir -p ios/Resources/web
cp -R dist/. ios/Resources/web/

# 3. Build the unsigned IPA
brew install xcodegen
./ios/bundle.sh
```

Output: `target/ios/rustudio-web-<version>-ios.ipa`.

The build is unsigned (`CODE_SIGNING_ALLOWED=NO`). Install it with AltStore,
Sideloadly, or Xcode: the sideload tool signs it with your Apple ID. A free
Apple ID signing lasts 7 days and needs a re-sign after that.

The `iOS IPA` GitHub Actions workflow builds the site on Ubuntu, downloads it
on a macOS runner, and builds the same unsigned IPA. Run it from the Actions
tab, or create a `v*` tag.

## Storage

The server always uses port 8088 (`LocalWebServer.stablePort`). WebKit stores
data by page origin, and the port is part of the origin. A fixed port keeps
the Studio asset cache (CacheStorage), accounts and settings (localStorage)
and local plugins (IndexedDB) in the app's data container on the iPad between
launches. If 8088 is busy, the app shows an error instead of starting on a new
port, because a new port would hide that saved data.

The first launch after this change starts on a new origin. Let the Studio
assets download once, and sign in once. After that, the app reuses them.

## Test the local server

```sh
./ios/test-local-server.sh
```

This compiles `LocalWebServer.swift` and `RobloxProxy.swift` on macOS, starts
the server on 127.0.0.1, and checks the fixed port, `/`, a missing path, path
traversal, the WASM MIME type, `/__rbx_health`, a disallowed proxy host and a
staged file.
Set `RUSTUDIO_TEST_PROXY=1` to also fetch a public Roblox user through the
proxy.

## Limits

- Studio content comes from Roblox's CDN on first launch. The app needs a
  network connection for that content. It does not contact the website. The
  download is kept in the app's storage for the next launch.
- Roblox sign-in and publishing go through the app's `/__rbx` proxy. Team
  Create is off; `/__rbx_ws` returns 501.
- The `.ipa` is unsigned. AltStore, Sideloadly or Xcode must sign it before a
  device can install it.
- The app is still a thin wrapper around the web build. Apple may reject it
  from the App Store under guideline 4.2. Sideloading is not affected.
- External keyboard, mouse and trackpad support is implemented but not tested
  on a physical iPad here.
- No iOS build runs on Linux; it needs the Apple SDK and `xcodebuild`.
