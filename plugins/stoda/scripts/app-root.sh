# shellcheck shell=bash
# Sourced first by every script that works on the app's folder. A skill's command runs wherever the session's shell
# last cd'd (prisma/, say), so the script first moves to the app's top folder, before it reads anything by a relative
# path. Git is left alone without the developer tools (`xcode-select -p` fails), where running it opens their install
# popup.
#
# Two kinds of app (ADR-035 Decision 1):
# - A template app (stoda-templates/nextjs-app) is told from what its container cannot write: the root repository's
#   git settings and its committed tree. Before any other git command runs in the current folder, the walk below lists
#   every ancestor that holds a `.git` and tests them from the outermost in; the first that passes is the app's root
#   repository, and the script moves there. It passes when `git config --local stoda.kind` is `template`, or when its
#   HEAD commit has no app.json and no docker-compose.yml, a root package.json whose `dependencies` name `next`, and a
#   lib/viewer.ts. The tests read only `.git` (through --git-dir, so git never looks anywhere else) and never run git
#   inside a repository below the root. Any `.git` below the root is a nested repository, which the app probe answers
#   and no script acts on.
# - With no template root, as before: from a folder without its own app.json the script moves to the top of the
#   enclosing git repo, when that holds app.json. A folder with its own app.json, or one outside any app, stays put, so
#   the app probe still answers for the folder the user opened.
# Sets stoda_template_root (the root's absolute path, or empty) and stoda_nested_repo (a nested repository's folder,
# relative to the root, or empty).

# Whether git may run: it exists, and on a Mac the developer tools are installed.
stoda_git_ok() {
  command -v git >/dev/null && { ! command -v xcode-select >/dev/null || xcode-select -p >/dev/null 2>&1; }
}

# Path captures keep every byte: $( ) strips all trailing newlines, which a folder name may end in, so each capture
# prints a sentinel after the path and the sentinel (with the printer's own newline, where it adds one) is removed.
# The current folder's physical path.
stoda_physical_pwd() {
  local out
  out=$(cd -P . 2>/dev/null && printf '%sx' "$PWD") || return 1
  printf '%s' "${out%x}"
}

# The top folder of the git repository around the current folder (git rev-parse --show-toplevel).
stoda_git_toplevel() {
  local out
  out=$(git rev-parse --show-toplevel 2>/dev/null && printf x) || return 1
  out=${out%x}
  printf '%s' "${out%$'\n'}"
}

# Exits 0 when the repository at $1/.git is a template app's root repository. Reads only that .git.
stoda_is_template_repo() {
  local git_dir=$1/.git kind
  kind=$(git --git-dir="$git_dir" config --local --get stoda.kind 2>/dev/null) || kind=
  [[ "$kind" == template ]] && return 0
  git --git-dir="$git_dir" cat-file -e HEAD:app.json 2>/dev/null && return 1
  git --git-dir="$git_dir" cat-file -e HEAD:docker-compose.yml 2>/dev/null && return 1
  [[ "$(git --git-dir="$git_dir" cat-file -t HEAD:lib/viewer.ts 2>/dev/null)" == blob ]] || return 1
  [[ "$(git --git-dir="$git_dir" cat-file -t HEAD:package.json 2>/dev/null)" == blob ]] || return 1
  command -v jq >/dev/null || return 1
  git --git-dir="$git_dir" cat-file blob HEAD:package.json 2>/dev/null | jq -es 'length == 1
    and (.[0] | type == "object") and (.[0].dependencies | type == "object") and (.[0].dependencies | has("next"))' \
    >/dev/null 2>&1
}

# Finds a template app's root repository and any repository nested below it; sets the two variables above.
stoda_find_template_root() {
  stoda_template_root=''
  stoda_nested_repo=''
  stoda_git_ok || return 0
  local dir repos=() i n found=''
  dir=$(stoda_physical_pwd; printf x) || return 0
  dir=${dir%x}
  [[ -n "$dir" ]] || return 0
  # Every ancestor holding a .git, innermost first.
  while :; do
    if [[ -e "$dir/.git" || -L "$dir/.git" ]]; then repos+=("$dir"); fi
    [[ "$dir" == / || -z "$dir" ]] && break
    dir=${dir%/*}
    [[ -n "$dir" ]] || dir=/
  done
  n=${#repos[@]}
  for (( i = n - 1; i >= 0; i-- )); do
    if stoda_is_template_repo "${repos[$i]}"; then found=$i; break; fi
  done
  [[ -n "$found" ]] || return 0
  stoda_template_root=${repos[$found]}
  if (( found > 0 )); then
    # Between the current folder and the root: the one nearest the root.
    dir=${repos[$((found - 1))]}
  else
    # Anywhere else below the root, except in the root's own .git and in node_modules/. In any letter case: on a Mac's
    # case-insensitive disk, git takes a folder's .GIT for its .git.
    dir=$(cd "$stoda_template_root" 2>/dev/null &&
      find . -mindepth 1 \( -ipath ./.git -o -name node_modules \) -prune -o -iname .git -prune \
        -exec printf '%sx' {} \; -quit 2>/dev/null) || true
    dir=${dir%x}
    dir=${dir%/*}
    [[ -n "$dir" ]] && dir=$stoda_template_root/${dir#./}
  fi
  if [[ -n "$dir" ]]; then
    dir=${dir#"$stoda_template_root"/}
    # A folder name is the container's to choose: show it with anything unprintable replaced.
    stoda_nested_repo=$(LC_ALL=C tr -c '[:print:]' '?' <<< "$dir")
    stoda_nested_repo=${stoda_nested_repo%\?}
  fi
}

stoda_find_template_root
if [[ -n "$stoda_template_root" ]]; then
  cd "$stoda_template_root" || true
elif [[ ! -f app.json ]] && { ! command -v xcode-select >/dev/null || xcode-select -p >/dev/null 2>&1; }; then
  app_root=$(stoda_git_toplevel; printf x) || app_root=x
  app_root=${app_root%x}
  if [[ -n "$app_root" && -f "$app_root/app.json" ]]; then cd "$app_root" || true; fi
  unset app_root
fi

# For a script that changes something. The skills' gate is an instruction to Claude; this is the check itself: outside
# an old-template app folder the script prints the app probe's verdict and the lines to relay (ending in Next:),
# changes nothing and exits 6. A template app, or a nested repository, is refused too: no script that calls this has
# opted in to template apps.
require_app() {
  local verdict
  verdict=$("${BASH_SOURCE[0]%/*}/app-probe.sh")
  [[ "$verdict" == "app "* ]] && return 0
  printf '%s\n' "$verdict"
  exit 6
}
