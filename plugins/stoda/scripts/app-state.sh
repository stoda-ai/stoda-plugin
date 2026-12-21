#!/usr/bin/env bash
# Reads and merges keys in the app's .stoda/state.json without touching the others.
#   get <key>          the value when it is one line of [A-Za-z0-9:/._-], else nothing; always exits 0
#   set <key> <value>  same character rule; *_port values must be ports; whole numbers and true/false are stored
#                      as JSON numbers and booleans
#   set-json <key> <json>  stores one JSON value of at most 4000 characters as it is
#   port app           the port the running app publishes (app-run.sh port), else the recorded app_port, else 3001;
#                      always exits 0. The database is never published on this computer
# get and port are safe in a `!` injection: state.json is writable by anything in the app folder.
# set and set-json refuse (exit 7, `refused link` or `refused not-a-folder` and the lines to relay) when .stoda is a
# link or not a folder, before anything is written.
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

file=.stoda/state.json
usage="usage: app-state.sh get <key> | set <key> <value> | set-json <key> <json> | port app"
safe='^[A-Za-z0-9:/._-]{1,200}$'
port_re='^[1-9][0-9]{0,4}$'

# Prints the file's single JSON object, or fails.
read_state() {
  jq -se 'if length == 1 and (.[0] | type) == "object" then .[0] else error end' "$file" 2>/dev/null
}

get() {
  local value=
  if [[ -f "$file" ]]; then
    value=$(read_state | jq -r --arg k "$1" '.[$k] | if . == null then empty else tostring end' 2>/dev/null) || value=
  fi
  if [[ "$value" =~ $safe ]]; then echo "$value"; fi
}

is_port() { [[ "$1" =~ $port_re ]] && (( $1 <= 65535 )); }

case "${1:-} $#" in
  "get 2" | "set 3" | "set-json 3") ;;
  "port 2")
    [[ "$2" == app ]] || { echo "$usage" >&2; exit 2; }
    default=3001
    # The running app's port wins over state: it comes from app-run.sh, never `docker compose` in the app's folder.
    published=$("${BASH_SOURCE[0]%/*}/app-run.sh" port 2>/dev/null) || published=
    recorded=$(get "$2_port")
    for candidate in "$published" "$recorded" "$default"; do
      if is_port "$candidate"; then
        echo "$candidate"
        break
      fi
    done
    exit 0
    ;;
  *) echo "$usage" >&2; exit 2 ;;
esac

key=$2
[[ "$key" =~ ^[a-z][a-z0-9_]{0,40}$ ]] || { echo "error key '$key' must be lower_snake_case" >&2; exit 2; }

if [[ "$1" == get ]]; then
  get "$key"
  exit 0
fi

value=$3
if [[ "$1" == set-json ]]; then
  if (( ${#value} > 4000 )) || ! jq -se 'length == 1' <<< "$value" >/dev/null 2>&1; then
    echo "error $key value must be one JSON value of at most 4000 characters" >&2
    exit 2
  fi
elif [[ "$key" == *_port ]]; then
  is_port "$value" || { echo "error $key '$value' is not a port number" >&2; exit 2; }
elif [[ ! "$value" =~ $safe ]]; then
  echo "error $key value must be one line of letters, digits and : / . _ -" >&2
  exit 2
fi

# Never through a link: a .stoda that is a link would put the write, and the rename over state.json, somewhere else.
# Refused in app-run.sh's words, before anything is written (exit 7).
if [[ -L .stoda ]]; then
  echo "refused link"
  echo ".stoda in your app's folder is a link to somewhere else, so I won't start the app with it. Remove the link (ask me to if you like), then try again."
  echo "Next: /stoda:start"
  exit 7
fi
if [[ -e .stoda && ! -d .stoda ]]; then
  echo "refused not-a-folder"
  echo ".stoda in your app's folder should be a folder, so I won't start the app. Remove it and try again."
  echo "Next: /stoda:start"
  exit 7
fi
mkdir -p .stoda
current='{}'
if [[ -f "$file" ]]; then
  current=$(read_state) || { echo "error $file is not a single JSON object; not overwriting it" >&2; exit 1; }
fi
tmp=$(mktemp .stoda/state.json.XXXXXX)
trap 'rm -f "$tmp"' EXIT
if [[ "$1" == set-json ]]; then
  jq --arg k "$key" --argjson v "$value" '.[$k] = $v' <<< "$current" > "$tmp"
else
  jq --arg k "$key" --arg v "$value" '.[$k] = (if $v | test("^(0|[1-9][0-9]{0,15})$") then $v | tonumber
    elif $v == "true" or $v == "false" then $v == "true" else $v end)' \
    <<< "$current" > "$tmp"
fi
mv "$tmp" "$file"
