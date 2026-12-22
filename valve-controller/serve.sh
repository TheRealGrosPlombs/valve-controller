#!/usr/bin/env bash
# Serve the valve-controller web page locally and open it in the default browser.
# (Web Serial needs a localhost secure context: Chrome or Edge.)
#
#   ./serve.sh                 serve on http://127.0.0.1:8765 and open the browser
#   PORT=9000 ./serve.sh       use another port
#   NO_BROWSER=1 ./serve.sh    only serve, print the URL
#   BROWSER_CMD=... ./serve.sh open with a custom command instead (e.g. for tests)
#
# Ctrl+C stops the server.
#
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="${PORT:-8765}"
URL="http://127.0.0.1:$PORT/"
# page root: ./web in the dev repo, or this folder in the laptop package
if [ -f "$HERE/web/index.html" ]; then WEB="$HERE/web"; else WEB="$HERE"; fi

# --- refuse to start if the port is already taken ---------------------------
if python - "$PORT" <<'PY'
import socket, sys
s = socket.socket()
s.settimeout(0.3)
try:
    busy = s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0
finally:
    s.close()
sys.exit(0 if busy else 1)
PY
then
  echo "Port $PORT is already in use — is serve.sh already running?"
  echo "Opening $URL in the default browser anyway..."
  URL="$URL"
else
  python -m http.server "$PORT" --bind 127.0.0.1 --directory "$WEB" &
  SERVER_PID=$!
  trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT

  # wait until the server actually answers (max ~5 s)
  ready=0
  for _ in $(seq 1 50); do
    kill -0 "$SERVER_PID" 2>/dev/null || break
    if python -c "import sys, urllib.request; urllib.request.urlopen(sys.argv[1], timeout=0.5).close()" "$URL" 2>/dev/null; then
      ready=1
      break
    fi
    sleep 0.1
  done
  if [ "$ready" != 1 ]; then
    echo "Server failed to start on $URL"
    exit 1
  fi
  echo "Valve Controller page: $URL   (Ctrl+C to stop the server)"
fi

# --- open the page -----------------------------------------------------------
open_browser() {
  local url="$1"
  if [ -n "${BROWSER_CMD:-}" ]; then
    $BROWSER_CMD "$url"
    return 0
  fi
  if command -v powershell.exe >/dev/null 2>&1; then
    # Start-Process hands the URL to the shell -> the user's default browser
    powershell.exe -NoProfile -Command "Start-Process '$url'" >/dev/null 2>&1 && return 0
  fi
  if command -v cmd.exe >/dev/null 2>&1; then
    cmd.exe //c start "" "$url" >/dev/null 2>&1 && return 0
  fi
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 && return 0
  fi
  if command -v open >/dev/null 2>&1; then
    open "$url" >/dev/null 2>&1 && return 0
  fi
  python -m webbrowser -t "$url" >/dev/null 2>&1 || true
}

if [ "${NO_BROWSER:-0}" = "1" ]; then
  echo "NO_BROWSER=1: open $URL yourself in Chrome or Edge."
else
  open_browser "$URL"
  echo "Opening $URL in the default browser (Web Serial needs Chrome or Edge)."
fi

# Keep the server in the foreground until Ctrl+C (or until it is stopped)
if [ -n "${SERVER_PID:-}" ]; then
  wait "$SERVER_PID"
fi
