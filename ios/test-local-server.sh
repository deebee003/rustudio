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

mkdir -p "$TMP/web" "$TMP/staging"
printf '<!doctype html><meta charset="utf-8"><title>ok</title>' > "$TMP/web/index.html"
printf '\0asm' > "$TMP/web/test.wasm"
printf 'secret\n' > "$TMP/secret.txt"

# Find a free port. The server must bind the port it is given, because the app
# uses a fixed port to keep WebKit storage (assets, accounts) on one origin.
# Perl is always present on macOS; Python 3 is not guaranteed.
PREFERRED_PORT="$(perl -MIO::Socket::INET -e '
my $s = IO::Socket::INET->new(
  LocalAddr => "127.0.0.1",
  LocalPort => 0,
  Listen => 1,
  ReuseAddr => 1,
) or die "no free port: $!";
print $s->sockport;
close $s;
')"
test -n "$PREFERRED_PORT"

cat > "$TMP/main.swift" <<'SWIFT'
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let staging = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let preferredPort: UInt16? = CommandLine.arguments.count > 3 ? UInt16(CommandLine.arguments[3]) : nil
precondition(LocalWebServer.stablePort == 8088, "stablePort must be 8088")
let server = LocalWebServer(root: root, stagingRoot: staging, preferredPort: preferredPort)
let port = try server.start()
FileHandle.standardOutput.write(Data("PORT \(port)\n".utf8))
RunLoop.main.run()
SWIFT

swiftc -O "$ROOT/ios/Sources/LocalWebServer.swift" "$ROOT/ios/Sources/RobloxProxy.swift" "$TMP/main.swift" -o "$TMP/server"
"$TMP/server" "$TMP/web" "$TMP/staging" "$PREFERRED_PORT" > "$TMP/server.log" 2>&1 &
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
if [ "$PORT" != "$PREFERRED_PORT" ]; then
  cat "$TMP/server.log"
  echo "error: expected fixed port $PREFERRED_PORT, got $PORT" >&2
  exit 1
fi

curl -fsS "http://127.0.0.1:$PORT/" | grep -q '<title>ok</title>'
test "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/index.html")" = "200"
test "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "http://127.0.0.1:$PORT/../secret.txt")" = "404"
test "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "http://127.0.0.1:$PORT/%2e%2e/secret.txt")" = "404"
test "$(curl -s -o /dev/null -w '%{content_type}' "http://127.0.0.1:$PORT/test.wasm")" = "application/wasm"

test "$(curl -s "http://127.0.0.1:$PORT/__rbx_health")" = "ok"
test "$(curl -s -o /dev/null -w '%{http_code}' -X OPTIONS "http://127.0.0.1:$PORT/__rbx/users.roblox.com/v1/users/1")" = "204"
test "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/__rbx/evil.example.com/x")" = "403"
test "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/__rbx_ws/realtime-signalr.roblox.com/userhub")" = "501"
TOKEN="$(curl -fsS -X POST --data-binary 'rbxl-test' "http://127.0.0.1:$PORT/__ios/stage?name=unit.rbxl")"
test -n "$TOKEN"
test -f "$TMP/staging/$TOKEN/unit.rbxl"
test "$(cat "$TMP/staging/$TOKEN/unit.rbxl")" = "rbxl-test"

# Optional live check of the proxy. The macOS runner has network access;
# keep it opt-in so the job does not depend on Roblox being reachable.
if [ "${RUSTUDIO_TEST_PROXY:-}" = "1" ]; then
  curl -fsS "http://127.0.0.1:$PORT/__rbx/users.roblox.com/v1/users/1" | grep -q '"name"'
fi

echo "local server ok on 127.0.0.1:$PORT"
