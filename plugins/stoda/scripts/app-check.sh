#!/usr/bin/env bash
# A tripwire for what the app's container could leave behind for this computer to run. The container cannot write
# .git, .claude or .stoda at the app's top folder (compose/app-readonly.yml); this names what it could still write that
# Git or Claude Code on this computer would act on. It asks the builder to confirm; it refuses nothing, reverts
# nothing and keeps no snapshot. Run at the end of start and restart, and by ship before it commits.
# Reads `git status --porcelain` through the Git guard (git-guard.sh: no filter, textconv, fsmonitor or hook runs) and
# one `find`, which also sees what Git ignores. Prints `ok`; or `confirm` followed by the lines to relay, one
# `- <path> (<why>)` line per finding, ending in a Next: line:
#   nested repository   a .git below the top folder, outside node_modules: Git run inside it executes its config
#   new | changed       a file, tracked or not, ignored or not, named CLAUDE.md, CLAUDE.local.md, AGENTS.md or
#                       .mcp.json (any letter case), a file or a link, or under a .claude/ folder below the top folder: Claude Code reads
#                       it as instructions or settings
# or `incomplete` followed by the lines to relay, ending in a Next: line, when the find or Git failed, or Git's
# settings name a file inside the app's folder (which the container could rewrite), so no Git command reads it.
# Runs on an app the skill already identified, even after its package.json broke (require_app_repo): the check after a
# failed start is the one that matters most. Outside an app it prints the probe's lines and exits 6; otherwise it
# always exits 0.
# Usage: app-check.sh
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
# shellcheck source=git-guard.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/git-guard.sh"
require_app_repo

# A name the container chose: shown with anything unprintable replaced.
show() { tr -c '[:print:]' '?' <<< "$1" | sed 's/?$//'; }

incomplete() {
  echo incomplete
  echo "I couldn't finish checking your app's folder for files Claude Code or Git on this computer would act on ($1), so I can't say whether something in your app wrote one."
  echo "Next: ask me to show you what changed in your app's folder before going on"
  exit 0
}

# Whether path $1 (relative, any case) is one Claude Code reads as instructions or settings.
instruction_file() {
  local lower base
  lower=$(tr '[:upper:]' '[:lower:]' <<< "$1")
  base=${lower##*/}
  case "$base" in
    claude.md | claude.local.md | agents.md | .mcp.json) return 0 ;;
  esac
  [[ "$lower" == */.claude/* ]]
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
findings=()

# One walk: nested repositories and instruction files, in any letter case (on a Mac's case-insensitive disk Git takes
# .GIT for .git), ignored by Git or not. The top .git and .claude are the read-only folders; node_modules is the
# container's own volume.
find . -mindepth 1 \( -ipath ./.git -o -ipath ./.claude -o -name node_modules \) -prune \
  -o -iname .git -print0 \
  -o \( -type f -o -type l \) \( -iname claude.md -o -iname claude.local.md -o -iname agents.md -o -iname .mcp.json -o -ipath '*/.claude/*' \) -print0 \
  > "$tmp/found" 2> /dev/null || incomplete "looking through the folder failed"
candidates=()
while IFS= read -r -d '' path; do
  path=${path#./}
  base=$(tr '[:upper:]' '[:lower:]' <<< "${path##*/}")
  if [[ "$base" == .git ]]; then
    findings+=("- $(show "${path%/*}") (nested repository: remove its .git folder)")
  elif instruction_file "$path"; then
    candidates+=("$path")
  fi
done < "$tmp/found"

gg_ready || incomplete "Git's settings name a file inside your app's folder, so I didn't run Git there"

# New or changed, as Git sees them.
gg_git -c core.untrackedCache=false status --porcelain=v1 -z --untracked-files=all --no-renames > "$tmp/status" 2> /dev/null \
  || incomplete "Git couldn't read the folder"
while IFS= read -r -d '' entry; do
  code=${entry:0:2}
  path=${entry:3}
  instruction_file "$path" || continue
  case "$code" in
    '??' | A* | ?A) why=new ;;
    D* | ?D) continue ;;
    *) why=changed ;;
  esac
  findings+=("- $(show "$path") ($why)")
done < "$tmp/status"

# Ignored by Git (by the app's .gitignore, say, or this computer's own ignore rules): status never lists them. The
# walk's names go to check-ignore on its standard input, not the command line (however many there are), each as
# ./<name> so none reads as pathspec magic (a folder named `:(exclude)x` is a name); check-ignore matches no globs.
# Only names the walk found are reported.
if (( ${#candidates[@]} > 0 )); then
  printf './%s\0' "${candidates[@]}" > "$tmp/candidates"
  rc=0
  gg_git check-ignore -z --stdin < "$tmp/candidates" > "$tmp/ignored" 2> /dev/null || rc=$?
  (( rc <= 1 )) || incomplete "Git couldn't read the folder"
  # check-ignore answers in the order it was asked, so one pass over the candidates checks every answer.
  i=0
  while IFS= read -r -d '' path; do
    path=${path#./}
    while (( i < ${#candidates[@]} )) && [[ "${candidates[i]}" != "$path" ]]; do i=$((i + 1)); done
    (( i < ${#candidates[@]} )) || break
    findings+=("- $(show "$path") (new, and Git ignores it)")
    i=$((i + 1))
  done < "$tmp/ignored"
fi

if (( ${#findings[@]} == 0 )); then
  echo ok
  exit 0
fi
echo confirm
echo "These files in your app's folder are ones Claude Code or Git on this computer would act on, and they are new or changed since your last save:"
printf '%s\n' "${findings[@]}"
echo "If you or I changed them on purpose, that's fine. If not, something in your app (a package, say) may have written them: ask me to show you what changed before going on."
echo "Next: tell me whether you expected these changes"
