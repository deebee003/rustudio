# Rustudio iOS app

The app bundles the web build and serves it from a loopback HTTP server inside
the app. It does not load <https://web.rustudio.org>. The page is a normal
HTTP origin (`http://127.0.0.1:<port>`) on the loopback interface only, so
WebAssembly, fetch, ES modules and browser storage work as they do on the site.

The app still uses Roblox's CDN for Studio's built-in content when the boot
pack is not in the bundle. That is the same content source as the website; no
Roblox content is shipped in the IPA. Sign-in, publishing and Team Create use
the hosted `/__rbx` proxy, so they are off. Editing and local place files work.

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

## Test the local server

```sh
./ios/test-local-server.sh
```

This compiles `LocalWebServer.swift` on macOS, starts it on 127.0.0.1, and
checks `/`, a missing path, path traversal and the WASM MIME type.

## Limits

- Studio content comes from Roblox's CDN on first launch. The app needs a
  network connection for that content. It does not contact the website.
- Roblox sign-in, publishing, Team Create and the hosted asset proxy are off.
- The app is still a thin wrapper around the web build. Apple may reject it
  from the App Store under guideline 4.2. Sideloading is not affected.
- No iOS build runs on Linux; it needs the Apple SDK and `xcodebuild`.
