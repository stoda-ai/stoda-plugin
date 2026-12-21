#!/usr/bin/env bash
# Opens the app on localhost in the browser. Takes only a port, so the grant can't open anything else.
set -euo pipefail

if [[ $# -ne 1 || ! "$1" =~ ^[1-9][0-9]{0,4}$ ]] || (( $1 > 65535 )); then
  echo "usage: open-app.sh <port>" >&2
  exit 2
fi
if [[ "$(uname -s)" == Darwin ]]; then
  open "http://localhost:$1"
elif command -v powershell.exe >/dev/null; then
  powershell.exe -NoProfile -Command "Start-Process 'http://localhost:$1'"
else
  printf 'Open http://localhost:%s in your browser.\n' "$1"
fi
