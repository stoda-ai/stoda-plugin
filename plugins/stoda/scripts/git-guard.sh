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
# rewrite, to name a filter, an ssh command or a sign-in helper after the checks here have read the names.
gg_config_in_app() {
  local top origin dir
  top=$(cd "$stoda_app_root" && pwd -P)
  command git -C "$stoda_app_root" config --list --show-origin --name-only 2>/dev/null | cut -f1 | sed -n 's/^file://p' \
    | sort -u | while IFS= read -r origin; do
      [[ "$origin" == /* ]] || origin=$stoda_app_root/$origin
      dir=$(cd "$(dirname "$origin")" 2>/dev/null && pwd -P) || continue
      case "$dir/" in
        "$top/.git/"*) ;;
        "$top/"*) origin=$dir/${origin##*/}; printf '%s\n' "${origin#"$top"/}" ;;
      esac
    done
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
