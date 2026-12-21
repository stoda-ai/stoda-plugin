#!/usr/bin/env bash
# Polls a local URL until it answers HTTP 200. Prints one verdict line:
#   ok <seconds>s                         exit 0
#   timeout <timeout>s last: <what>       exit 1; <what> is "connection refused", "HTTP <code>" or "no answer"
#   error <reason>                        exit 2
# Only localhost URLs: the skills grant this script with any argument.
# Usage: wait-health.sh <url> <timeout_s>   (STODA_POLL_INTERVAL overrides the 5 s interval)
set -euo pipefail

url=${1:-}
timeout=${2:-}
interval=${STODA_POLL_INTERVAL:-5}

if [[ ! "$url" =~ ^http://(localhost|127\.0\.0\.1):[0-9]{1,5}(/[^[:space:]]*)?$ ]]; then
  echo "error '$url' is not an http://localhost:<port> URL"
  exit 2
fi
if [[ ! "$timeout" =~ ^[0-9]{1,5}$ ]]; then
  echo "error timeout '$timeout' is not a whole number of seconds"
  exit 2
fi

SECONDS=0
while true; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url") && rc=0 || rc=$?
  if [[ "$code" == 200 ]]; then
    echo "ok ${SECONDS}s"
    exit 0
  fi
  if (( rc == 7 )); then
    last="connection refused"
  elif [[ "$code" =~ ^[1-9][0-9]{2}$ ]]; then
    last="HTTP $code"
  else
    last="no answer"
  fi
  if (( SECONDS >= timeout )); then
    echo "timeout ${timeout}s last: $last"
    exit 1
  fi
  sleep "$interval"
done
