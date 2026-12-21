#!/usr/bin/env bash
# Keeps .stoda/ship.json, the record of one /stoda:ship run, and answers its gates in order; each verb refuses with
# `error out-of-order` until the one before it has passed in this run:
#   attest yes|no   starts a new record {attested, started_at}; prints `ok`
#   deploy-check    reads deploy_check from .stoda/state.json (deploy-check.sh writes it). `ready <YYYY-MM-DD>` when a
#                   full run since attest failed nothing, or only check 9 (unsaved work, which the save step settles
#                   and `pushed` re-checks) and/or check 12 (team access, which the message asks the admin for), and
#                   records deploy_check_at; `red <n>...` when it failed anything else
#                   (`unreadable` for a failed entry that isn't a check number); `missing` when no full run finished
#                   since attest, or its time isn't a UTC timestamp no later than now. red and missing drop every
#                   later step's record
#   pushed          needs state.json's deploy_check.at to still be the one recorded, then runs save-preflight.sh:
#                   `pushed <sha> <owner>/<repo>` when nothing waits to be saved or pushed (the repo from origin, or
#                   `unknown`), recording pushed_sha; otherwise `not-pushed <verdict>`
#   sent            records message_sent_at; prints `ok`
# Refuses `error symlinked-path` when .stoda or ship.json is a symlink.
# Usage: ship-state.sh attest yes|no | deploy-check | pushed | sent
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
exec 2>/dev/null

file=.stoda/ship.json
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

case "${1:-} $#" in
  "attest 2") [[ "$2" == yes || "$2" == no ]] || set -- usage ;;
  "deploy-check 1" | "pushed 1" | "sent 1") ;;
  *) set -- usage ;;
esac
if [[ "$1" == usage ]]; then
  echo "usage: ship-state.sh attest yes|no | deploy-check | pushed | sent"
  exit 2
fi

if [[ -L .stoda || -L "$file" ]]; then
  echo "error symlinked-path"
  exit 1
fi

# The record's single JSON object, or {} when there is none or it is unreadable.
record() {
  jq -se 'if length == 1 and (.[0] | type) == "object" then .[0] else error end' "$file" || echo '{}'
}

# Merges key $1 = JSON $2 into the record.
put() {
  local tmp
  mkdir -p .stoda
  tmp=$(mktemp .stoda/ship.json.XXXXXX)
  record | jq --arg k "$1" --argjson v "$2" '.[$k] = $v' > "$tmp"
  mv "$tmp" "$file"
}

# Removes every later step's record.
drop_later() {
  local tmp
  tmp=$(mktemp .stoda/ship.json.XXXXXX)
  record | jq 'del(.deploy_check_at, .pushed_sha, .message_sent_at)' > "$tmp"
  mv "$tmp" "$file"
}

# Is string field $1 of the record set?
has() { [[ -n "$(record | jq -r --arg k "$1" '.[$k] | strings')" ]]; }

out_of_order() {
  echo "error out-of-order"
  exit 1
}

case $1 in
  attest)
    mkdir -p .stoda
    tmp=$(mktemp .stoda/ship.json.XXXXXX)
    jq -n --argjson a "$([[ "$2" == yes ]] && echo true || echo false)" --arg at "$now" \
      '{attested: $a, started_at: $at}' > "$tmp"
    mv "$tmp" "$file"
    echo ok
    ;;
  deploy-check)
    if [[ "$(record | jq -r '.attested')" != true ]] || ! has started_at; then out_of_order; fi
    started=$(record | jq -r '.started_at')
    check=$(jq -c '.deploy_check | select(type == "object" and (.failed | type) == "array")' < .stoda/state.json) \
      || check=
    at=$(jq -r '.at | strings' <<< "$check") || at=
    if [[ ! "$at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ || "$at" < "$started" || "$at" > "$now" ]]; then
      drop_later
      echo missing
      exit 0
    fi
    failed=$(jq -r '.failed[] | if type == "number" and . == floor and . >= 1 and . <= 14 then tostring else "unreadable" end' \
      <<< "$check" | sort -un | tr '\n' ' ')
    failed=${failed% }
    if [[ -z "$failed" || "$failed" =~ ^(9|12|9\ 12)$ ]]; then
      put deploy_check_at "$(jq -n --arg at "$at" '$at')"
      echo "ready ${at%%T*}"
    else
      drop_later
      echo "red $failed"
    fi
    ;;
  pushed)
    if ! has deploy_check_at; then out_of_order; fi
    current=$(jq -r '.deploy_check.at | strings' < .stoda/state.json) || current=
    if [[ "$current" != "$(record | jq -r '.deploy_check_at')" ]]; then
      drop_later
      out_of_order
    fi
    preflight=$("$scripts/save-preflight.sh") || true
    if [[ "$preflight" == env-staged* ]]; then preflight=$(tail -n +3 <<< "$preflight"); fi
    verdict=$(head -n 1 <<< "$preflight")
    if [[ "$verdict" != nothing ]]; then
      echo "not-pushed ${verdict%% *}"
      exit 0
    fi
    sha=$(git rev-parse HEAD)
    repo=$(git remote get-url origin | sed -E 's#/+$##; s#\.git$##' | sed -nE 's#^.*[:/]([^/:]+/[^/:]+)$#\1#p')
    [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || repo=unknown
    put pushed_sha "$(jq -n --arg s "$sha" '$s')"
    echo "pushed $sha $repo"
    ;;
  sent)
    if ! has pushed_sha; then out_of_order; fi
    put message_sent_at "$(jq -n --arg at "$now" '$at')"
    echo ok
    ;;
esac
