# Sourced by prototype-files.sh, prototype-move.sh and prototype-read.sh, after app-root.sh, from the app's folder;
# expects LC_ALL=C. Works in an old-template app and in a template app (ADR-035 Story 8), where git runs as
# `git -C <root>` and the app's own folders are the template's.
# shellcheck shell=bash
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/save-lib.sh"

# Untracked files in the app's own folders are unsaved work, not a prototype; prototype/ holds what was already
# imported. Every dot folder and dotfile (.git, .claude, .env, .npmrc) is left out too. A template app keeps its code
# in app/, lib/ and components/ at the root.
if [[ -n "${stoda_template_root:-}" ]]; then
  app_owned='^(app|lib|components|prisma|public|prototype|scripts|node_modules)(/|$)|(^|/)\.'
else
  app_owned='^(src|prisma|public|prototype|scripts|node_modules)(/|$)|(^|/)\.'
fi

# git in the app: `git -C <root>` in a template app (ADR-035 Decision 1), as before in an old-template app.
pl_git() {
  if [[ -n "${stoda_template_root:-}" ]]; then git -C "$stoda_template_root" "$@"; else git "$@"; fi
}
# A name outside this set is excluded until renamed: it lands in the model's context and in shell commands.
safe_name='^[A-Za-z0-9._ ()/-]+$'

# Prints folder $1 relative to the app's folder, or returns 1 when it is missing, holds a "..", is the app's folder
# itself, or lies outside the app, symlinks included.
scope_folder() {
  local folder=$1 root real
  [[ -n "$folder" && "$folder" != *[[:cntrl:]]* ]] || return 1
  case "/$folder/" in */../*) return 1 ;; esac
  root=$(pwd -P)
  real=$(cd -- "$folder" 2>/dev/null && pwd -P) || return 1
  [[ "$real" == "$root"/* ]] || return 1
  echo "${real#"$root"/}"
}

# Could untracked path $1 be a prototype: a regular file, or a folder holding its own .git (git lists it as
# "<dir>/"), outside the app's own folders, with no symlink anywhere along it?
candidate_ok() {
  local path=${1%/} prefix='' rest part owned
  # In a template app, in any letter case: on a Mac's case-insensitive disk APP/ is app/.
  owned=$path
  if [[ -n "${stoda_template_root:-}" ]]; then owned=$(tr '[:upper:]' '[:lower:]' <<< "$path"); fi
  [[ -n "$path" && ! "$owned" =~ $app_owned ]] || return 1
  rest=$path
  while [[ -n "$rest" ]]; do
    part=${rest%%/*}
    prefix=${prefix:+$prefix/}$part
    if [[ -L "$prefix" ]]; then return 1; fi
    if [[ "$rest" == */* ]]; then rest=${rest#*/}; else rest=; fi
  done
  if [[ "$1" == */ ]]; then [[ -d "$path" && -e "$path/.git" ]]; else [[ -f "$path" ]]; fi
}

# NUL-separated untracked, non-ignored paths that pass candidate_ok, in the app or under scoped folder $1.
candidate_paths() {
  local path
  pl_git --literal-pathspecs ls-files -z --others --exclude-standard -- "${1:-.}" 2>/dev/null \
    | while IFS= read -r -d '' path; do
      if candidate_ok "$path"; then printf '%s\0' "$path"; fi
    done
}

# Is $1 itself one of git's untracked, non-ignored paths? Asks git about that path only.
is_untracked() {
  [[ "$(pl_git --literal-pathspecs ls-files -z --others --exclude-standard -- "$1" 2>/dev/null | tr '\0' '\n')" == "$1" ]]
}

# Why candidate $1 must not be imported, or nothing. Its contents are only ever matched, never printed.
excluded_kind() {
  local hit
  # A leading "-" would read as an option to the tools below.
  if [[ ! "$1" =~ $safe_name || "$1" == -* || "$1" == */-* ]]; then echo "rename it"; return; fi
  if [[ "$1" == */ ]]; then echo "its own git folder; remove .git or unzip a fresh copy"; return; fi
  if [[ ! -r "$1" ]]; then echo "unreadable"; return; fi
  case $(tr '[:upper:]' '[:lower:]' <<< "${1##*.}") in zip) echo zip; return ;; esac
  if [[ "$(file --brief --mime-type -- "$1" 2>/dev/null || true)" == application/zip ]]; then echo zip; return; fi
  hit=$(printf '%s\0' "$1" | secret_name_hits)
  if [[ -z "$hit" ]] && grep -qI '' < "$1" 2>/dev/null; then
    hit=$({ printf 'diff --git a/f b/f\n+++ b/f\n@@ -0,0 +1 @@\n'; sed 's/^/+/' < "$1"; } | secret_text_hits)
  fi
  [[ -z "$hit" ]] && return 0
  hit=${hit%%$'\n'*}
  hit=${hit##* (}
  echo "${hit%)}"
}

# --- A template app's container (ADR-035 Story 8) ---------------------------------------------------------------------
# Work that touches files the container can rewrite runs inside the container while it runs, so a link it planted can
# lead only to the container's own files.

# The template app's dev container: prints `running`, `stopped` (Compose answered, and dev is not running) or
# `unknown` (Compose could not answer, so dev may still be running). Only `stopped` lets a caller work on the host:
# on `unknown` it refuses, because a container that runs could change a path checked earlier. template-lib.sh is
# sourced as this file is, not inside pl_dev_state: callers run that in a subshell, and need tl_compose themselves.
if [[ -n "${stoda_template_root:-}" ]]; then
  # shellcheck source=template-lib.sh source-path=SCRIPTDIR
  source "${BASH_SOURCE[0]%/*}/template-lib.sh"
  tl_export
fi
pl_dev_state() {
  local out
  if [[ -z "${stoda_template_root:-}" ]]; then echo unknown; return; fi
  if ! out=$(tl_compose ps --status running --services 2>/dev/null); then echo unknown; return; fi
  if grep -qx dev <<< "$out"; then echo running; else echo stopped; fi
}

# The lines a script prints, and exits 5 after, when pl_dev_state is unknown: it changes or reads nothing.
pl_docker_unknown() {
  echo "error docker-unavailable"
  echo "The container runtime isn't answering, so I can't tell whether your app is running, and I won't touch your files until I can. Open it and try again."
  echo "Next: /stoda:import-prototype"
  exit 5
}

# Runs POSIX sh script $1 in dev, at /app, with the remaining arguments; prints its output.
pl_in_dev() {
  local script=$1
  shift
  tl_compose exec -T dev sh -c "$script" sh /app "$@" < /dev/null 2>/dev/null
}

# In dev: each pair of arguments after the app's folder is <path> <target>. Prints per pair `ok` (moved), `exists`
# (the target is there, or the path is no longer a plain file) or `blocked` (a link or a file on the way in
# prototype/). Never overwrites.
# shellcheck disable=SC2016,SC2034  # Expanded by sh in the container; used by prototype-move.sh.
pl_move_sh='cd "$1" || exit 1
shift
blocked() {
  dir=$(dirname -- "$1")
  while :; do
    if [ -L "$dir" ] || { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then return 0; fi
    case $dir in */*) dir=${dir%/*} ;; *) return 1 ;; esac
  done
}
while [ "$#" -ge 2 ]; do
  path=$1 target=$2
  shift 2
  if blocked "$target"; then echo blocked; continue; fi
  if [ -L "$path" ] || [ ! -f "$path" ] || [ -e "$target" ] || [ -L "$target" ]; then echo exists; continue; fi
  mkdir -p -- "$(dirname -- "$target")" && mv -n -- "$path" "$target" 2>/dev/null
  if [ ! -e "$path" ] && [ ! -L "$path" ] && [ -f "$target" ]; then echo ok; else echo exists; fi
done'
