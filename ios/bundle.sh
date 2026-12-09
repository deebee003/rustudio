#!/usr/bin/env bash
# Build an unsigned iOS .ipa for the Rustudio web wrapper.
# Needs macOS, Xcode 15 or newer, and XcodeGen (brew install xcodegen).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/ios"

command -v xcodegen >/dev/null 2>&1 || {
  echo "error: xcodegen not found. Install it with: brew install xcodegen" >&2
  exit 1
}
command -v xcodebuild >/dev/null 2>&1 || {
  echo "error: xcodebuild not found. Install Xcode 15 or newer." >&2
  exit 1
}

VERSION="$(awk '/^version = / { gsub(/"/, "", $3); print $3; exit }' "$ROOT/Cargo.toml")"
VERSION="${VERSION:-0.10.2}"

WEB="$ROOT/ios/Resources/web"
if [ ! -f "$WEB/index.html" ]; then
  echo "error: $WEB/index.html is missing." >&2
  echo "Build the website, then copy dist/ into the app:" >&2
  echo "  WASI_SDK_PATH=\$HOME/.local/wasi-sdk scripts/build-web-release.sh" >&2
  echo "  rm -rf ios/Resources/web && mkdir -p ios/Resources/web && cp -R dist/. ios/Resources/web/" >&2
  exit 1
fi

xcodegen generate --spec project.yml

DERIVED="$ROOT/target/ios"
BUILD_DIR="$DERIVED/Build/Products/Release-iphoneos"
rm -rf "$BUILD_DIR"

xcodebuild \
  -project Rustudio.xcodeproj \
  -target Rustudio \
  -configuration Release \
  -sdk iphoneos \
  -arch arm64 \
  -derivedDataPath "$DERIVED/DerivedData" \
  ONLY_ACTIVE_ARCH=NO \
  CONFIGURATION_BUILD_DIR="$BUILD_DIR" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  MARKETING_VERSION="$VERSION" \
  build

APP="$BUILD_DIR/Rustudio.app"
[ -d "$APP" ] || { echo "error: app not found at $APP" >&2; exit 1; }
[ -x "$APP/Rustudio" ] || { echo "error: Rustudio binary missing" >&2; exit 1; }

STAGE="$DERIVED/ipa"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/Rustudio.app"

IPA="$DERIVED/rustudio-web-${VERSION}-ios.ipa"
rm -f "$IPA"
(cd "$STAGE" && /usr/bin/zip -qry "$IPA" Payload)

# (no grep -q here: it closes the pipe early and pipefail reports unzip's SIGPIPE)
unzip -l "$IPA" | grep "Payload/Rustudio.app/Rustudio" >/dev/null || {
  echo "error: bad .ipa layout" >&2
  exit 1
}

echo "unsigned IPA: $IPA"
