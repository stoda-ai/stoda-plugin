#!/usr/bin/env bash
# Prints the host port the app's web server (app) or database (db) should publish on, as one verdict line:
#   ours <p>                    the app's own container already publishes p
#   free <p> [busy <ports>…]    p is the first free port from the recorded or default one; the busy ones were skipped
#   error <reason>              exit 1
#   n/a                         db in a template app (ADR-035): its Postgres is never published on this computer
# OrbStack binds a busy host port without complaint and the other process keeps the traffic, so
# the check has to happen here, before `compose up`.
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=port-lib.sh source-path=SCRIPTDIR
source "$scripts/port-lib.sh"
cap=20

case "${1:-} $#" in
  "app 1") service=dev target=3000 ;;
  "db 1") service=db target=5432 ;;
  *) echo "error usage: pick-port.sh <app|db>"; exit 1 ;;
esac
if [[ "$1" == db && -n "$stoda_template_root" ]]; then
  echo "n/a"
  exit 0
fi
start=$("$scripts/app-state.sh" port "$1")
if (( start < 1024 || start + cap - 1 > 65535 )); then
  echo "error recorded port $start is outside 1024 to $((65535 - cap + 1))"
  exit 1
fi

published=$(published_port "$service" "$target")
if [[ -n "$published" ]]; then
  echo "ours $published"
  exit 0
fi

busy=()
for (( port = start; port < start + cap; port++ )); do
  if ! listening "$port"; then
    echo "free $port${busy[*]:+ busy ${busy[*]}}"
    exit 0
  fi
  busy+=("$port")
done
echo "error no free port from $start to $((start + cap - 1))"
exit 1
