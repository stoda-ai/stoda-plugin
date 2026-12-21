#!/usr/bin/env bash
# Which units of an approved prototype import are still to build, in the app's .stoda/import.json. A unit is
# `<address>=<original>`, such as `/products=product-list.html`: the page and the file under prototype/ it recreates.
#   start <unit>...   records the units as pending, replacing any earlier import; prints `started <n>`
#   done <unit>       marks a pending unit built; prints `done <unit>`, then `all-done` (and clears) when none is left;
#                     `unknown <unit>` when it isn't pending
#   pending           the pending units, one per line, or `none`; always exits 0 (safe in a `!` injection, where any
#                     unit that fails validation is dropped, since the file is writable by anything in the app)
#   clear             forgets the import; prints `cleared`
# Exits 2 for a usage error or an invalid unit.
# It runs from the app's top folder. The app's container can write the app's folder, so .stoda/ must be a real folder
# in it, the record is read only when it is a plain file with one link, and it is written as a new file made by mktemp
# in .stoda/ and renamed into place.
# Usage: import-progress.sh start <unit>... | done <unit> | pending | clear
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

file=.stoda/import.json
usage="usage: import-progress.sh start <unit>... | done <unit> | pending | clear"
unit_re='^/[A-Za-z0-9._~-]*(/[A-Za-z0-9._~-]+)*=[A-Za-z0-9._ ()-]+(/[A-Za-z0-9._ ()-]+)*$'

valid() {
  [[ ${#1} -le 200 && "$1" =~ $unit_re ]] || return 1
  case "/${1#*=}/" in */../* | */./*) return 1 ;; esac
}

# Is .stoda/ a real folder inside the app (no link), so a write there stays in the app?
stoda_dir_ok() {
  [[ ! -L .stoda && -d .stoda && "$(cd .stoda && pwd -P)" == "$(pwd -P)/.stoda" ]]
}

pending() {
  [[ -f "$file" && ! -L "$file" ]] || return 0
  stoda_dir_ok || return 0
  [[ "$(find "$file" -prune -links 1 2>/dev/null)" == "$file" ]] || return 0
  jq -r 'if type == "object" and (.pending | type) == "array" then .pending[] | strings else empty end' \
    "$file" 2>/dev/null || true
}

write() {
  local tmp
  [[ -L .stoda ]] || mkdir -p .stoda
  stoda_dir_ok || { echo "error .stoda is not a folder in your app's folder; not writing" >&2; exit 1; }
  tmp=$(mktemp .stoda/import.json.XXXXXX)
  printf '%s\n' "$@" | jq -R . | jq -s '{pending: .}' > "$tmp"
  mv -f "$tmp" "$file"
}

case "${1:-}" in
  start)
    shift
    (( $# >= 1 )) || { echo "$usage" >&2; exit 2; }
    units=()
    for unit in "$@"; do
      valid "$unit" || { echo "invalid unit: $(printf '%q' "$unit")" >&2; exit 2; }
      seen=0
      for have in ${units[@]+"${units[@]}"}; do
        if [[ "$have" == "$unit" ]]; then seen=1; fi
      done
      (( seen )) || units+=("$unit")
    done
    write "${units[@]}"
    echo "started ${#units[@]}"
    ;;
  done)
    if (( $# != 2 )) || ! valid "$2"; then echo "$usage" >&2; exit 2; fi
    left=()
    found=0
    while IFS= read -r unit; do
      if [[ "$unit" == "$2" ]]; then found=1; elif valid "$unit"; then left+=("$unit"); fi
    done < <(pending)
    if (( ! found )); then echo "unknown $2"; exit 0; fi
    echo "done $2"
    if (( ${#left[@]} == 0 )); then
      rm -f "$file"
      echo all-done
    else
      write "${left[@]}"
    fi
    ;;
  pending)
    (( $# == 1 )) || { echo "$usage" >&2; exit 2; }
    out=
    while IFS= read -r unit; do
      if valid "$unit"; then out+=$unit$'\n'; fi
    done < <(pending)
    printf '%s' "${out:-none$'\n'}"
    ;;
  clear)
    (( $# == 1 )) || { echo "$usage" >&2; exit 2; }
    rm -f "$file"
    echo cleared
    ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
