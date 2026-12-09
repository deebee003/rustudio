# Rustudio iOS wrapper

A small WKWebView shell around <https://web.rustudio.org>. It is not a native
editor and it needs a network connection. The page runs full screen with no
Safari bar, no rubber-band scrolling, hidden status bar and WebGL2 forced
(`?webgl=1`), which is the reliable renderer in WKWebView.

This is the "website in an app" build. The old native iOS app (Rust linked
into UIKit) was removed from the repository.

## Build

Needs macOS with Xcode 15 or newer and XcodeGen:

```sh
brew install xcodegen
./ios/bundle.sh
```

Output: `target/ios/rustudio-web-<version>-ios.ipa`.

The build is unsigned (`CODE_SIGNING_ALLOWED=NO`). Install it with AltStore,
Sideloadly, or Xcode: the sideload tool signs it with your Apple ID. A free
Apple ID signing lasts 7 days and needs a re-sign after that.

The `iOS IPA` GitHub Actions workflow builds the same file on a macOS runner.
Run it from the Actions tab, or create a `v*` tag.

## Limits

- The app loads the hosted site. It does not bundle the WASM or Studio content.
- Roblox sign-in and publishing use the hosted proxy, so they need the site to
  be reachable.
- Apple may reject a thin web wrapper from the App Store under guideline 4.2.
  Sideloading is not affected.
- No iOS build runs on Linux; it needs the Apple SDK and `xcodebuild`.
