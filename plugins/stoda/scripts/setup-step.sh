#!/usr/bin/env bash
# Does one setup stage's work. Prints one verdict line; never prints a tool's own output:
#   zprofile          adds Homebrew's shellenv line to ~/.zprofile once (Apple Silicon only):
#                     `ok added` | `ok present` | `ok not-needed` | `error no-brew` | `error symlinked-path`
#   install gh|jq|orbstack
#                     `brew install` it unless it is already there: `ok installed` | `ok present` | `error no-brew` |
#                     `error install-failed`
#   login-start       starts `gh auth login --web` in the background, opens github.com/login/device, and prints
#                     `code <XXXX-XXXX>` | `error env-token` | `error no-code` | `error no-gh` | `error symlinked-path`
#   login-wait        waits up to 100 s for that sign-in to finish: `ok <login>` |
#                     `waiting` (still running; call again) | `error not-signed-in` | `error not-started`
#   login-stop        stops it: `stopped`
#   wait-orbstack <s> wait-docker.sh <s>, with OrbStack's docker on PATH even when Claude Code started before it
# gh's output goes to ~/.stoda/gh-login.log (mode 600) and is deleted once the sign-in ends. A pid file whose process
# is alive but isn't `gh auth login` (the pid was reused) is stale: it and the log are removed, and nothing is killed.
# Usage: setup-step.sh zprofile | install gh|jq|orbstack | login-start | login-wait | login-stop | wait-orbstack <s>
# (STODA_POLL_INTERVAL overrides the 1 s poll, STODA_LOGIN_WAIT the 100 s wait, STODA_CODE_WAIT the 15 s wait for the
# code)
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec 2>/dev/null
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"

interval=${STODA_POLL_INTERVAL:-1}
log=$stoda_dir/gh-login.log
pidfile=$stoda_dir/gh-login.pid

case "${1:-} $#" in
  "zprofile 1" | "login-start 1" | "login-wait 1" | "login-stop 1") ;;
  "install 2") [[ "$2" == gh || "$2" == jq || "$2" == orbstack ]] || set -- usage ;;
  "wait-orbstack 2") [[ "$2" =~ ^[0-9]{1,4}$ ]] || set -- usage ;;
  *) set -- usage ;;
esac
if [[ "${1:-}" == usage ]]; then
  echo "usage: setup-step.sh zprofile | install gh|jq|orbstack | login-start | login-wait | login-stop | wait-orbstack <s>"
  exit 2
fi

# The pid of the running sign-in, or nothing; removes a stale pid file and the log.
login_pid() {
  local pid
  [[ -f "$pidfile" ]] || return 0
  pid=$(tr -cd '0-9' < "$pidfile")
  [[ -n "$pid" ]] && kill -0 "$pid" || return 0
  # args, not comm: on macOS, comm is the interpreter ("bash") when gh is a script, as in the tests.
  if [[ "$(ps -p "$pid" -o args=)" == *gh\ auth\ login* ]]; then
    echo "$pid"
  else
    rm -f "$log" "$pidfile"
  fi
  return 0
}

stop_login() {
  local pid
  pid=$(login_pid)
  if [[ -n "$pid" ]]; then kill "$pid" || true; fi
  rm -f "$log" "$pidfile"
}

case $1 in
  zprofile)
    if [[ -z "$brew_prefix" ]]; then
      echo "error no-brew"
    elif [[ "$brew_prefix" != /opt/homebrew ]]; then
      echo "ok not-needed"
    elif [[ -L "$zprofile" ]]; then
      echo "error symlinked-path"
    elif has_shellenv; then
      echo "ok present"
    else
      if [[ -s "$zprofile" && -n "$(tail -c 1 < "$zprofile")" ]]; then echo >> "$zprofile"; fi
      printf 'eval "%s(%s/bin/brew shellenv zsh)"\n' '$' "$brew_prefix" >> "$zprofile"
      echo "ok added"
    fi
    ;;
  install)
    if [[ -z "$brew_prefix" ]]; then
      echo "error no-brew"
    elif { [[ "$2" == orbstack ]] && orbstack_installed; } || { [[ "$2" != orbstack ]] && command -v "$2" >/dev/null; }; then
      echo "ok present"
    else
      if [[ "$2" == orbstack ]]; then set -- brew install --cask orbstack; else set -- brew install "$2"; fi
      if "$@" >/dev/null 2>&1 < /dev/null; then echo "ok installed"; else echo "error install-failed"; fi
    fi
    ;;
  login-start)
    if ! command -v gh >/dev/null; then
      echo "error no-gh"
      exit 0
    fi
    if ! stoda_dir_ready gh-login.log gh-login.pid; then
      echo "error symlinked-path"
      exit 0
    fi
    stop_login
    umask 077
    nohup gh auth login --hostname github.com --git-protocol https --web < /dev/null > "$log" 2>&1 &
    gh_pid=$!
    echo "$gh_pid" > "$pidfile"
    SECONDS=0
    while :; do
      # Checked before reading the log, so a gh that wrote and exited is read after its last write. gh is this
      # script's child here, so once it exits it is a zombie (stat Z) until this script ends.
      running=yes
      if ! kill -0 "$gh_pid" || [[ "$(ps -p "$gh_pid" -o stat=)" == Z* ]]; then running=""; fi
      verdict=$("$scripts/gh-device-code.sh" "$log")
      if [[ "$verdict" == code\ * ]]; then
        if [[ "$(uname -s)" == Linux ]] && command -v powershell.exe >/dev/null; then
          powershell.exe -NoProfile -Command "Start-Process 'https://github.com/login/device'" >/dev/null 2>&1 || true
        else open https://github.com/login/device >/dev/null 2>&1 || true; fi
        echo "$verdict"
        exit 0
      fi
      if [[ "$verdict" == env-token || -z "$running" ]] || (( SECONDS >= ${STODA_CODE_WAIT:-15} )); then
        stop_login
        if [[ "$verdict" == env-token ]]; then echo "error env-token"; else echo "error no-code"; fi
        exit 0
      fi
      sleep "$interval"
    done
    ;;
  login-wait)
    login_pid > /dev/null
    if [[ ! -f "$pidfile" ]]; then
      echo "error not-started"
      exit 0
    fi
    SECONDS=0
    while [[ -n "$(login_pid)" ]]; do
      if (( SECONDS >= ${STODA_LOGIN_WAIT:-100} )); then
        echo waiting
        exit 0
      fi
      sleep "$interval"
    done
    rm -f "$log" "$pidfile"
    login=$(gh_login || true)
    if [[ -n "$login" ]]; then
      echo "ok $login"
    else
      echo "error not-signed-in"
    fi
    ;;
  login-stop)
    stop_login
    echo stopped
    ;;
  wait-orbstack)
    exec "$scripts/wait-docker.sh" "$2"
    ;;
esac
