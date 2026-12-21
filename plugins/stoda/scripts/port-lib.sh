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

# The host port Compose service $1 publishes for its container port $2, or nothing. Always exits 0. In a template app
# (ADR-035) only the app's port exists, and it comes from template-compose.sh, never `docker compose` in the app's folder.
published_port() {
  local published
  if [[ -n "${stoda_template_root:-}" ]]; then
    published=
    if [[ "$1 $2" == "dev 3000" && -z "${stoda_nested_repo:-}" ]]; then
      published=$("${BASH_SOURCE[0]%/*}/template-compose.sh" port 2>/dev/null) || published=
    fi
  else
    published=$(docker compose port "$1" "$2" 2>/dev/null | head -1) || published=
  fi
  published=${published##*:}
  if [[ "$published" =~ ^[0-9]+$ ]]; then echo "$published"; fi
  return 0
}
