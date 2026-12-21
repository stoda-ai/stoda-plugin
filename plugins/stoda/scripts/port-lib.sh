# Sourced by pick-port.sh and doctor-state.sh.
# shellcheck shell=bash

# Does anything listen on local TCP port $1? lsof run as the user misses root-owned listeners (Docker's port proxy on
# Linux), and the connect probe misses listeners bound to one non-loopback address; either one seeing it counts.
listening() {
  if command -v lsof >/dev/null && lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; then
    return 0
  fi
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

# The host port the app's running project publishes (app-run.sh port), or nothing. Always exits 0. Never
# `docker compose` in the app's folder.
published_port() {
  local published
  published=$("${BASH_SOURCE[0]%/*}/app-run.sh" port 2>/dev/null) || published=
  if [[ "$published" =~ ^[0-9]+$ ]]; then echo "$published"; fi
  return 0
}
