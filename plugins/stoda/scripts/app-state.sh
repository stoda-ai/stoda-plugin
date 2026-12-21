#!/usr/bin/env bash
# Reads and merges keys in the app's .stoda/state.json without touching the others.
#   get <key>          the value when it is one line of [A-Za-z0-9:/._-], else nothing; always exits 0
#   set <key> <value>  same character rule; *_port values must be ports; whole numbers and true/false are stored
#                      as JSON numbers and booleans
#   set-json <key> <json>  stores one JSON value of at most 4000 characters as it is
#   port <app|db>      the port the running dev / db container publishes, else the recorded app_port /
#                      db_port, else the template's default; always exits 0. In a template app (ADR-035) the app's
#                      port comes from template-compose.sh port, and never from `docker compose` in the app's folder;
#                      Postgres is never published there, so db is the recorded or default port
# get and port are safe in a `!` injection: state.json is writable by anything in the app folder.
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

file=.stoda/state.json
usage="usage: app-state.sh get <key> | set <key> <value> | set-json <key> <json> | port <app|db>"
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
    case "$2" in
      app) default=3001 service=dev target=3000 ;;
      db) default=5433 service=db target=5432 ;;
      *) echo "$usage" >&2; exit 2 ;;
    esac
    # A container started outside /stoda:start, or an older template's fixed mapping, wins over state.
    published=
    if [[ -n "$stoda_template_root" ]]; then
      if [[ "$2" == app && -z "$stoda_nested_repo" ]]; then
        published=$("${BASH_SOURCE[0]%/*}/template-compose.sh" port 2>/dev/null) || published=
      fi
    elif command -v docker >/dev/null; then
      published=$(docker compose port "$service" "$target" 2>/dev/null | head -1) || published=
      published=${published##*:}
    fi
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
