# shellcheck shell=bash
# Sourced first by every script that works on the app's folder. A skill's command runs wherever the session's shell
# last cd'd (prisma/, say), so the script first moves to the top folder of the Git repository around it, before it
# reads anything by a relative path. That top folder is the app's folder: Stoda builds from its package.json, and
# app-probe.sh alone decides whether it is an app. Git is left alone without the developer tools (`xcode-select -p`
# fails), where running it opens their install popup.
# Sets stoda_app_root: the top folder's path, or empty outside a Git repository.

# Whether git may run: it exists, and on a Mac the developer tools are installed.
stoda_git_ok() {
  command -v git >/dev/null && { ! command -v xcode-select >/dev/null || xcode-select -p >/dev/null 2>&1; }
}

# The top folder of the git repository around the current folder (git rev-parse --show-toplevel). Keeps every byte:
# $( ) strips trailing newlines, which a folder name may end in, so the capture prints a sentinel after the path.
stoda_git_toplevel() {
  local out
  out=$(git rev-parse --show-toplevel 2>/dev/null && printf x) || return 1
  out=${out%x}
  printf '%s' "${out%$'\n'}"
}

stoda_start_dir=$PWD
stoda_app_root=
if stoda_git_ok; then
  stoda_app_root=$(stoda_git_toplevel; printf x) || stoda_app_root=x
  stoda_app_root=${stoda_app_root%x}
  if [[ -n "$stoda_app_root" ]]; then cd "$stoda_app_root" || stoda_app_root=; fi
fi

# For a script that needs an app. The skills' gate is an instruction to Claude; this is the check itself: outside an
# app the script prints the app probe's verdict and the lines to relay (ending in Next:), changes nothing and exits 6.
require_app() {
  local verdict
  verdict=$("${BASH_SOURCE[0]%/*}/app-probe.sh")
  [[ "$verdict" == app ]] && return 0
  printf '%s\n' "$verdict"
  exit 6
}

# For a script that looks at an app the skill already identified (stop, logs, the check after a start): also goes on
# when the probe's only objection is package.json itself (no-package-json or bad-package-json), which the app's own
# code can break while it runs.
require_app_repo() {
  local verdict
  verdict=$("${BASH_SOURCE[0]%/*}/app-probe.sh")
  [[ "$verdict" == app ]] && return 0
  case "${verdict%%$'\n'*}" in
    "no-app no-package-json" | "no-app bad-package-json")
      if [[ -n "$stoda_app_root" ]]; then return 0; fi ;;
  esac
  printf '%s\n' "$verdict"
  exit 6
}

# Whether the app's repository stands alone (STO-2344). Found without git, by plain file tests: walking up from the
# folder the script started in, the first folder holding a `.git` entry (a folder or a file) must be stoda_app_root,
# and no folder above it, up to /, may hold one. The container can write anywhere in the app's folder but its top
# `.git`, so a repository nested inside the app (its own `.git`, origin and settings such as core.sshCommand) or a
# core.worktree that makes git name another top folder are both refused, before any git command reads that
# repository's settings to reach GitHub. An app that itself lives inside another repository is refused too.
# Returns 0 when it stands alone, 1 otherwise. Used by deploy-target.sh; other scripts don't call it yet.
stoda_repo_alone() {
  local dir top="" root parent
  [[ -n "$stoda_app_root" ]] || return 1
  root=$(cd "$stoda_app_root" 2>/dev/null && pwd -P) || return 1
  dir=$(cd "$stoda_start_dir" 2>/dev/null && pwd -P) || return 1
  while :; do
    if [[ -e "$dir/.git" || -L "$dir/.git" ]]; then
      [[ -z "$top" ]] || return 1
      top=$dir
    fi
    [[ "$dir" != / ]] || break
    parent=${dir%/*}
    dir=${parent:-/}
  done
  [[ -n "$top" && "$top" == "$root" ]]
}
