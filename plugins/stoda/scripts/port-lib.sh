# Sourced by pick-port.sh, doctor-state.sh and app-run.sh.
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

# ADR-035 Story 20: the next port to try after Docker refused port $1 for Compose project $2 because something already
# holds it. Prints the first of the 20 ports after $1 that nothing listens on and no other container publishes (this
# project's own publications don't count), or nothing. Docker's own bind stays the judge: a port taken between this
# check and the next `compose up` is refused again and moves again.
next_free_port() {
  local from=$1 project=$2 taken port
  taken=$(docker ps --format '{{.Label "com.docker.compose.project"}}	{{.Ports}}' 2>/dev/null < /dev/null \
    | awk -F'\t' -v own="$project" '$1 != own { n = split($2, a, ", ");
        for (i = 1; i <= n; i++) if (match(a[i], /:[0-9]+->/)) print substr(a[i], RSTART + 1, RLENGTH - 3) }') || taken=
  for (( port = from + 1; port <= from + 20 && port <= 65535; port++ )); do
    if grep -qx "$port" <<< "$taken" || listening "$port"; then continue; fi
    echo "$port"
    return 0
  done
  return 0
}
