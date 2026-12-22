# shellcheck shell=bash
# stoda_app_root comes from app-root.sh, sourced first.
# shellcheck disable=SC2154
# Keeps this computer's Git from running a program on bytes the app's container wrote (ADR-035 Decision 9, kept for
# every app by the one harness). Sourced after app-root.sh, by save-preflight.sh, save-commit.sh and deploy-target.sh.

# Sets gg_quiet to the -c options that empty every filter driver Git's configuration names and make every textconv
# plain cat, so a git command run with them starts no clean, smudge or process filter and no textconv program of the
# builder's on files the container wrote; and that turn off core.fsmonitor and every hook (core.hooksPath=/dev/null),
# for every guarded command, not only the commit and the push. External diff drivers stay off through --no-ext-diff,
# where a command prints a patch. The names come from configuration the container can't write, as long as
# gg_config_in_app prints nothing. Returns 1 for a driver name Git's -c can't spell.
gg_quiet_init() {
  local key name
  gg_quiet=(-c core.fsmonitor=false -c core.hooksPath=/dev/null)
  while IFS= read -r key; do
    name=${key#*.}
    name=${name%.*}
    [[ "$name" != *=* ]] || return 1
    case "$key" in
      filter.*) gg_quiet+=(-c "filter.$name.clean=" -c "filter.$name.smudge=" -c "filter.$name.process=" -c "filter.$name.required=false") ;;
      # An empty textconv is an error, not "none": cat hands Git the bytes as they are.
      diff.*) gg_quiet+=(-c "diff.$name.textconv=cat") ;;
    esac
  done < <(command git -C "$stoda_app_root" config --name-only --get-regexp '^(filter\..+\.(clean|smudge|process)|diff\..+\.textconv)$' 2>/dev/null || true)
}

# Each Git configuration file in the app's folder outside .git, relative to the root: an include the container could
# rewrite, to name a filter, an ssh command or a sign-in helper after the checks here have read the names. Also every
# include or includeIf destination that resolves into the app's folder outside .git, whether or not it exists or has
# anything in it yet: an empty one adds no setting now, but the container could fill it before the next git command
# reads it (STO-2344). When Git's settings can't be listed, it prints `.git/config`, so the caller refuses (fails closed).
gg_config_in_app() { gg_config_in_app_all | LC_ALL=C sort -u; }
gg_config_in_app_all() {
  local top origin dir listed includes rc line value target real rest
  top=$(cd "$stoda_app_root" && pwd -P) || { echo .git/config; return 0; }
  listed=$(command git -C "$stoda_app_root" config --list --show-origin --name-only 2>/dev/null) || { echo .git/config; return 0; }
  cut -f1 <<< "$listed" | sed -n 's/^file://p' | sort -u | while IFS= read -r origin; do
      [[ "$origin" == /* ]] || origin=$stoda_app_root/$origin
      dir=$(cd "$(dirname "$origin")" 2>/dev/null && pwd -P) || continue
      case "$dir/" in
        "$top/.git/"*) ;;
        "$top/"*) origin=$dir/${origin##*/}; printf '%s\n' "${origin#"$top"/}" ;;
      esac
    done
  rc=0
  includes=$(command git -C "$stoda_app_root" config --show-origin --get-regexp '^include(if\..+)?\.path$' 2>/dev/null) || rc=$?
  if (( rc > 1 )); then echo .git/config; return 0; fi
  while IFS= read -r line; do
    [[ "$line" == file:* ]] || continue
    origin=${line%%$'\t'*}
    origin=${origin#file:}
    value=${line#*$'\t'}
    [[ "$value" == *" "* ]] || continue
    value=${value#* }
    [[ "$origin" == /* ]] || origin=$stoda_app_root/$origin
    case "$value" in
      \~/*) target=$HOME/${value#\~/} ;;
      \~*) echo .git/config; continue ;;
      /*) target=$value ;;
      *) target=$(dirname "$origin")/$value ;;
    esac
    # The nearest folder on the way that exists, resolved; the parts below it are kept as written.
    dir=$target rest=
    while [[ ! -d "$dir" ]]; do
      rest=/${dir##*/}$rest
      dir=$(dirname "$dir")
    done
    real=$(cd "$dir" 2>/dev/null && pwd -P) || { echo .git/config; continue; }
    # A `..` below a folder that doesn't exist yet can't be resolved here: refused.
    case "$rest/" in */../*) echo .git/config; continue ;; esac
    real=$real$rest
    case "$real/" in
      "$top/.git/"*) ;;
      "$top/"*) printf '%s\n' "${real#"$top"/}" ;;
    esac
  done <<< "$includes"
}

# Readies the guard for a read of the working tree (git status) in a script that is not save's: 0 when gg_git may run,
# 1 when a Git configuration file lies in the app's folder outside .git (the container could rewrite it) or a driver
# name can't be spelled, so no git command should read the working tree.
gg_ready() {
  gg_quiet_init || return 1
  [[ -z "$(gg_config_in_app)" ]]
}

# git, with the guard's options (gg_ready or gg_quiet_init first).
gg_git() { command git ${gg_quiet[@]+"${gg_quiet[@]}"} "$@"; }
