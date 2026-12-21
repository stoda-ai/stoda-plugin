#!/usr/bin/env bash
# Moves prototype files into prototype/, keeping their relative paths. Run from the app's folder. Each path must be
# one prototype-files.sh lists as a `file` line: untracked, never excluded. Repeated paths count once. Checks every
# path before moving any; never overwrites and never deletes. Prints one line per path:
#   moved <path>       now at prototype/<path>
#   already <path>     moved by an earlier run: it is gone and prototype/<path> exists
#   exists prototype/<path>   something took that place while moving: <path> stayed where it was
# or, moving nothing, `refused` followed by one line per problem and the lines to relay:
#   exists prototype/<path>   a file is already there; <path> stays where it is
#   blocked <path>            part of prototype/ on the way is a symlink or a file
#   not-listed <path>         not a file the listing shows
# Exits 0, or 2 for a usage error. Outside an app folder it prints the app probe's lines and exits 6, moving nothing.
#
# In a template app (ADR-035 Story 8) it calls no require_app: a nested repository gets the probe's lines and exit 6.
# The app's container can write the app's folder, so a link it planted between a check here and a move could make
# this computer move a file outside the app. While the app's container runs, the moves happen inside it, where a link
# can only lead to the container's own files, and each path is checked again there; while it is stopped nothing else
# writes the folder, and they happen here. When Compose can't say which (the runtime isn't answering), it prints
# `error docker-unavailable` and the lines to relay, moves nothing and exits 5. Either way prototype/ on the way is
# checked first and refused as today.
# Usage: prototype-move.sh <path>...
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=prototype-lib.sh source-path=SCRIPTDIR
source "$scripts/prototype-lib.sh"

(( $# >= 1 )) || { echo "usage: prototype-move.sh <path>..." >&2; exit 2; }
if [[ -n "$stoda_template_root" ]]; then
  if [[ -n "$stoda_nested_repo" ]]; then
    "$scripts/app-probe.sh" --template
    exit 6
  fi
else
  require_app
fi
pl_git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "error git"; echo "Next: /stoda:doctor"; exit 0; }

paths=()
for arg in "$@"; do
  arg=${arg#./}
  seen=0
  for path in ${paths[@]+"${paths[@]}"}; do
    if [[ "$path" == "$arg" ]]; then seen=1; fi
  done
  (( seen )) || paths+=("$arg")
done

# Where an original goes. A .ts or .tsx file gets .txt added, or `next build` would type-check it as app code.
dest() { case $1 in *.ts | *.tsx) echo "prototype/$1.txt" ;; *) echo "prototype/$1" ;; esac; }

movable() {
  [[ "$1" =~ $safe_name && "$1" != */ ]] && is_untracked "$1" && candidate_ok "$1" && [[ -z "$(excluded_kind "$1")" ]]
}

# Is every existing part of prototype/<dir of $1> a real folder, so the move lands inside the app?
target_dir_ok() {
  local dir=prototype part rest
  rest=$(dirname -- "$1")
  if [[ "$rest" == . ]]; then rest=; fi
  while :; do
    if [[ -L "$dir" ]] || { [[ -e "$dir" ]] && [[ ! -d "$dir" ]]; }; then return 1; fi
    [[ -n "$rest" ]] || return 0
    part=${rest%%/*}
    dir=$dir/$part
    if [[ "$rest" == */* ]]; then rest=${rest#*/}; else rest=; fi
  done
}

problems=()
todo=()
done_already=()
for path in "${paths[@]}"; do
  target=$(dest "$path")
  if movable "$path"; then
    if [[ -e "$target" || -L "$target" ]]; then
      problems+=("exists $(printable "$target")")
    elif ! target_dir_ok "$path"; then
      problems+=("blocked $(printable "$path")")
    else
      todo+=("$path")
    fi
  elif [[ ! -e "$path" && ! -L "$path" && -f "$target" && ! -L "$target" ]] && target_dir_ok "$path"; then
    done_already+=("$path")
  else
    problems+=("not-listed $(printable "$path")")
  fi
done

if (( ${#problems[@]} > 0 )); then
  echo refused
  printf '%s\n' "${problems[@]}"
  echo "I didn't move anything: I only move the files I listed, and never over a file already in prototype/. If one of yours has the same name as a file there, rename yours in Finder (for example add -v2), then run /stoda:import-prototype again."
  echo "Next: /stoda:import-prototype"
  exit 0
fi

for path in ${done_already[@]+"${done_already[@]}"}; do echo "already $(printable "$path")"; done

# A template app whose container runs: every move happens in the container, one line per path back (ok, exists or
# blocked), in order.
state=stopped
if [[ -n "$stoda_template_root" && ${#todo[@]} -gt 0 ]]; then
  state=$(pl_dev_state)
  if [[ "$state" == unknown ]]; then pl_docker_unknown; fi
fi
if [[ "$state" == running ]]; then
  pairs=()
  for path in "${todo[@]}"; do pairs+=("$path" "$(dest "$path")"); done
  results=$(pl_in_dev "$pl_move_sh" "${pairs[@]}") || results=
  i=0
  while IFS= read -r result; do
    [[ -n "$result" ]] || continue
    path=${todo[$i]}
    case $result in
      ok) echo "moved $(printable "$path")" ;;
      blocked) echo "blocked $(printable "$path")" ;;
      *) echo "exists $(printable "$(dest "$path")")" ;;
    esac
    i=$((i + 1))
  done <<< "$results"
  while (( i < ${#todo[@]} )); do
    echo "exists $(printable "$(dest "${todo[$i]}")")"
    i=$((i + 1))
  done
  exit 0
fi

for path in ${todo[@]+"${todo[@]}"}; do
  target=$(dest "$path")
  mkdir -p -- "$(dirname -- "$target")"
  mv -n -- "$path" "$target"
  if [[ -e "$path" ]]; then
    echo "exists $(printable "$target")"
  else
    echo "moved $(printable "$path")"
  fi
done
