#!/usr/bin/env bash
# GETs one path of the running app on localhost, once, and prints one verdict line:
#   ok 200                  exit 0
#   fail <code>             exit 1; any other HTTP status
#   fail refused            exit 1; nothing listens on the app's port
#   fail no-answer          exit 1; no complete reply within 60 s (a first page load compiles, which takes a while)
#   error <reason>          exit 2
# The port comes from `app-state.sh port app`. Takes a path only, never a URL: skills grant this script with
# any argument, so it must not be a way to reach another host.
# Usage: check-url.sh <path>
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
path=${1:-}

if (( $# != 1 )) || [[ ! "$path" =~ ^/[A-Za-z0-9._~%/?\&=+,:@-]*$ || "$path" == //* || "$path" == *..* ]]; then
  echo "error '$path' is not a path such as /products (no scheme, host, spaces or ..)"
  exit 2
fi

port=$("$scripts/app-state.sh" port app)
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 60 "http://localhost:$port$path") && rc=0 || rc=$?
if (( rc == 0 )) && [[ "$code" == 200 ]]; then
  echo "ok 200"
  exit 0
fi
if (( rc == 7 )); then
  echo "fail refused"
elif (( rc == 0 )) && [[ "$code" =~ ^[1-9][0-9]{2}$ ]]; then
  echo "fail $code"
else
  echo "fail no-answer"
fi
exit 1
