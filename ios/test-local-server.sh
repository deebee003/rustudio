#!/usr/bin/env bash
# Compile and exercise LocalWebServer on macOS. iOS cannot run here, but the
# socket code, path checks, MIME types and responses are the same.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
PID=""

cleanup() {
  if [ -n "$PID" ]; then
    kill "$PID" 2>/dev/null || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "$TMP/web"
printf '<!doctype html><meta charset="utf-8"><title>ok</title>' > "$TMP/web/index.html"
printf '\0asm' > "$TMP/web/test.wasm"
printf 'secret\n' > "$TMP/secret.txt"

cat > "$TMP/main.swift" <<'SWIFT'
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let server = LocalWebServer(root: root)
let port = try server.start()
FileHandle.standardOutput.write(Data("PORT \(port)\n".utf8))
RunLoop.main.run()
SWIFT

swiftc -O "$ROOT/ios/Sources/LocalWebServer.swift" "$TMP/main.swift" -o "$TMP/server"
"$TMP/server" "$TMP/web" > "$TMP/server.log" 2>&1 &
PID=$!

for _ in $(seq 1 50); do
  if grep -q '^PORT ' "$TMP/server.log"; then
    break
  fi
  sleep 0.1
done
PORT="$(awk '/^PORT / { print $2; exit }' "$TMP/server.log")"
if [ -z "${PORT:-}" ]; then
  cat "$TMP/server.log"
  echo "error: server did not report a port" >&2
  exit 1
fi

curl -fsS "http://127.0.0.1:$PORT/" | grep -q '<title>ok</title>'
test "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/index.html")" = "200"
test "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "http://127.0.0.1:$PORT/../secret.txt")" = "404"
test "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "http://127.0.0.1:$PORT/%2e%2e/secret.txt")" = "404"
test "$(curl -s -o /dev/null -w '%{content_type}' "http://127.0.0.1:$PORT/test.wasm")" = "application/wasm"

echo "local server ok on 127.0.0.1:$PORT"
