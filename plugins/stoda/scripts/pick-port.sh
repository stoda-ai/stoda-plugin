#!/usr/bin/env bash
# Prints the host port the app should publish on (127.0.0.1 only), as one verdict line:
#   ours <p>                    the app's own project already publishes p
#   free <p> [busy <ports>…]    p is the first free port from the recorded or default one; the busy ones were skipped
#   error <reason>              exit 1
# OrbStack binds a busy host port without complaint and the other process keeps the traffic, so
# the check has to happen here, before `compose up`.
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=port-lib.sh source-path=SCRIPTDIR
source "$scripts/port-lib.sh"
cap=20

# The database is never published on this computer, so only the app has a port.
[[ "${1:-} $#" == "app 1" ]] || { echo "error usage: pick-port.sh app"; exit 1; }
start=$("$scripts/app-state.sh" port "$1")
if (( start < 1024 || start > 65535 )); then
  echo "error recorded port $start is outside 1024 to 65535"
  exit 1
fi
# The scan stops at 65535.
last=$(( start + cap - 1 > 65535 ? 65535 : start + cap - 1 ))

published=$(published_port)
if [[ -n "$published" ]]; then
  echo "ours $published"
  exit 0
fi

busy=()
for (( port = start; port <= last; port++ )); do
  if ! listening "$port"; then
    echo "free $port${busy[*]:+ busy ${busy[*]}}"
    exit 0
  fi
  busy+=("$port")
done
echo "error no free port from $start to $last"
exit 1
