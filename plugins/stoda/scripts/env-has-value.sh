#!/usr/bin/env bash
# Says whether .env gives NAME a usable value, without printing any part of it (nothing goes to stderr):
#   set      (exit 0) a value that isn't blank
#   empty    (exit 1) no line sets NAME, or its value is blank after trimming the whitespace JavaScript's
#                     .trim() removes, Unicode spaces such as NBSP included. One space is how a switched-off
#                     optional secret ships, and the app's .trim() reads it as off
#   invalid  (exit 2) a quote that never closes, a double quote that closes on a later line, or a `$` outside
#                     single quotes, which Docker Compose would read as a variable. A single-quoted value that runs
#                     over several lines (a PEM key, a JSON blob) is read by Compose as written, so it can be set
#   refused link (exit 4) .env is a symbolic link, or a hard link (a link count above 1): nothing is read, and a line to relay and a Next: line follow. In a
#                     template app the container can write the folder, so a planted link could point the check, and
#                     the builder's paste through open-env.sh, at a file Git saves. Both kinds of app refuse it
# Reads .env with env-lib.sh's dotenv_line. The last line that sets NAME wins, as in Docker Compose.
# Usage: env-has-value.sh NAME
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

if [[ $# -ne 1 || ! "$1" =~ ^[A-Z][A-Z0-9_]{0,63}$ ]]; then
  echo "usage: env-has-value.sh NAME"
  exit 3
fi

# shellcheck source=env-lib.sh source-path=SCRIPTDIR
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env-lib.sh"
state=0
env_file_state || state=$?
if (( state == 1 )); then
  echo "refused link"
  echo "The .env file in your app's folder is a link to another file, so I won't read it or open it for your key. Remove the link (ask me to if you like), then run /stoda:add-secret again."
  echo "Next: /stoda:add-secret"
  exit 4
fi

verdict=$(LC_ALL=C awk -v name="$1" "$(dotenv_awk)"'
  BEGIN { verdict = "empty" }
  dotenv_line($0) && dotenv_name == name { verdict = dotenv_open == "\047" ? "open" : dotenv_bad ? "invalid" : (dotenv_value != "" ? "set" : "empty") }
  END { if (verdict == "open") verdict = dotenv_open == "" ? "set" : "invalid"; print verdict }
' .env 2>/dev/null) || verdict=empty
[[ "$verdict" =~ ^(set|empty|invalid)$ ]] || verdict=empty

echo "$verdict"
case $verdict in
  set) exit 0 ;;
  invalid) exit 2 ;;
  *) exit 1 ;;
esac
