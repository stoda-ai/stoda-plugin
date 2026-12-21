#!/usr/bin/env bash
# Sourced by the setup scripts, new-app.sh, save-commit.sh and deploy-target.sh. Claude Code keeps the PATH it started with, so a
# Homebrew installed during setup, and the gh, jq and docker it brings, are found by their install locations as well
# as on PATH.
# STODA_FS_ROOT prefixes every fixed machine path (tests only).

fs_root=${STODA_FS_ROOT:-}
# What Claude Code passed in, before the install locations are added below.
inherited_path=$PATH
lib_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Homebrew's prefix (/opt/homebrew on Apple Silicon, /usr/local on Intel), or nothing when it isn't installed.
brew_prefix=""
for candidate in /opt/homebrew /usr/local; do
  if [[ -x "$fs_root$candidate/bin/brew" ]]; then
    brew_prefix=$candidate
    break
  fi
done
if [[ -z "$brew_prefix" ]] && command -v brew >/dev/null; then
  brew_prefix=$(cd "$(dirname "$(command -v brew)")/.." && pwd)
  brew_prefix=${brew_prefix#"$fs_root"}
fi
if [[ -n "$brew_prefix" ]]; then
  PATH=$fs_root$brew_prefix/bin:$PATH
fi
PATH=$PATH:$HOME/.orbstack/bin:$HOME/.docker/bin
export PATH

stoda_dir=$HOME/.stoda
zprofile=${ZDOTDIR:-$HOME}/.zprofile

# Prints customer config value $1.
config() { "$lib_dir/config-value.sh" "$1"; }

# Was folder $1 on the PATH Claude Code started with?
on_inherited_path() { [[ ":$inherited_path:" == *":$1:"* ]]; }

orbstack_installed() { [[ -d "$fs_root/Applications/OrbStack.app" ]]; }

# Does ~/.zprofile already load Homebrew? Same test as Homebrew's installer.
has_shellenv() {
  [[ -f "$zprofile" ]] && grep -q "eval \"\$($brew_prefix/bin/brew shellenv[^\"]*)\"" < "$zprofile"
}

# Makes ~/.stoda (mode 700); fails when it, or anything named in $@ inside it, is a symlink.
stoda_dir_ready() {
  local f
  [[ -L "$stoda_dir" ]] && return 1
  for f in "$@"; do
    [[ -L "$stoda_dir/$f" ]] && return 1
  done
  mkdir -p "$stoda_dir" && chmod 700 "$stoda_dir"
}

# Seconds each gh call that goes to GitHub may take (STODA_GH_LIMIT overrides it in tests).
gh_limit=${STODA_GH_LIMIT:-10}

# Runs $2… for at most $1 seconds; exits 124 when it was cut off. macOS has no `timeout`. The watchdog writes nowhere,
# so a caller's $( ) returns as soon as the command does.
bounded() {
  local secs=$1 pid watchdog rc=0
  shift
  "$@" &
  pid=$!
  { sleep "$secs"; kill "$pid"; } >/dev/null 2>&1 3>&- &
  watchdog=$!
  wait "$pid" || rc=$?
  if kill "$watchdog" 2>/dev/null; then
    wait "$watchdog" 2>/dev/null || true
  elif (( rc != 0 )); then
    rc=124
  fi
  return "$rc"
}

# The signed-in GitHub login, or nothing when gh says it is signed out (exit 4, or HTTP 401 for a revoked token);
# exits 124 when GitHub didn't answer or couldn't be reached. gh's own output never leaves here.
gh_login() {
  local login rc=0
  command -v gh >/dev/null || return 0
  login=$(bounded "$gh_limit" gh api user -q .login 2>&1) || rc=$?
  (( rc == 0 || rc == 4 )) || grep -q 'HTTP 401' <<< "$login" || return 124
  # The login is its own line: a warning gh prints beside it (stderr is read too, for the 401) is passed over.
  (( rc == 0 )) && grep -m 1 -xE '[A-Za-z0-9][A-Za-z0-9-]{0,38}' <<< "$login"
  return 0
}
