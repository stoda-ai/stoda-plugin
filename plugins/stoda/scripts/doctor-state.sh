#!/usr/bin/env bash
# A read-only snapshot of this Mac and the current folder, for /stoda:doctor. Writes nothing and never prints a
# secret or a remote URL. One fact per line:
#   setup <line>                 each line of setup-state.sh (stages, first, restart)
#   folder <path>                the current folder, ~/… under HOME; C-quoted when it holds a control character
#   place icloud-desktop|desktop|other
#                                under iCloud Drive's Desktop, under app_folder_parent, or elsewhere
#   apps desktop|icloud-desktop <name>…|none
#                                app folders (a .git and a package.json at the top) in the app folder and iCloud's
#                                Desktop, at most 5
#   probe <line>                 app-probe.sh's verdict: app, no-app <reason> or error <what>
#   git repo|no-repo|unknown no-developer-tools
#   remote none|template <slug>|app <slug>|other <slug>…|other unknown
#                                <slug> is <owner>/<repo> from a URL without its user, query and fragment; anything
#                                else is `unknown`
#   unsaved <n>|unknown          changed or new files not in a checkpoint, read through the Git guard (git-guard.sh:
#                                no filter, textconv, fsmonitor or hook runs); unknown when a Git setting file lies in
#                                the app's folder, so Git doesn't read the working tree
#   unpushed <n>|no-commits|not-on-github
#   containers running|stopped|error docker-unavailable|n/a
#                                the app's project from app-run.sh, never a Compose file in the app's folder
#   app-port <p>|n/a             the port the app publishes or should, from app-state.sh (only the recorded one, or
#                                3001, while OrbStack isn't running)
#   port <p> free|ours|other     3000, 3001 and the app port: nothing listens, our app does, another program does
#   health ok|connection refused|HTTP <code>|no answer|other-program|n/a
#                                app-run.sh wait's rule, Aegis's default health gate: / answering 200-499, asked with
#                                no viewer, for every app; HTTP <code> is any other answer
#                                other-program: another program holds the app port, so its answer says nothing
#   state unreadable|unknown no-jq
#                                only when .stoda/state.json exists but can't be read
#   state first_build yes|no
# Git is left alone on a Mac without the developer tools (`xcode-select -p` fails), where running it opens their
# install popup. Always exits 0, for a skill's `!` injection.
# Usage: doctor-state.sh   (STODA_DOCTOR_PORTS replaces the fixed ports 3000 and 3001; tests only)
set -euo pipefail
# The folder the builder is in, before app-root.sh moves to the repository's top (a resolved path).
here=$(pwd)
physical=$(pwd -P)
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C GIT_OPTIONAL_LOCKS=0
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=port-lib.sh source-path=SCRIPTDIR
source "$scripts/port-lib.sh"
# shellcheck source=git-guard.sh source-path=SCRIPTDIR
source "$scripts/git-guard.sh"
exec 2>/dev/null

config() { "$scripts/config-value.sh" "$1"; }

# Is folder $1 the folder $2, or inside it?
under() { [[ "$1" == "$2" || "$1" == "$2"/* ]]; }

setup=$("$scripts/setup-state.sh")
while IFS= read -r line; do echo "setup $line"; done <<< "$setup"
stage() { awk -v s="$1" '$1 == s { $1 = ""; sub(/^ /, ""); print; exit }' <<< "$setup"; }

if under "$here" "$HOME"; then shown="~${here#"$HOME"}"; else shown=$here; fi
echo "folder $(printable "$shown")"

parent=$(config app_folder_parent)
desktop=${parent/#\~/$HOME}
icloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs/Desktop"
if under "$here" "$icloud" || under "$physical" "$icloud"; then
  echo "place icloud-desktop"
elif [[ -n "$desktop" ]] && under "$here" "$desktop"; then
  echo "place desktop"
else
  echo "place other"
fi

# Git is never run on a Mac without the developer tools, where it opens their install dialog: not here either.
no_dev_tools=no
if command -v xcode-select >/dev/null && ! xcode-select -p >/dev/null; then no_dev_tools=yes; fi

# An app folder has a .git and a regular package.json at its top. Read as files: no git command runs in it.
for pair in "desktop:$desktop" "icloud-desktop:$icloud"; do
  names=()
  if [[ -n "${pair#*:}" && -d "${pair#*:}" ]]; then
    for dir in "${pair#*:}"/*; do
      name=${dir##*/}
      if [[ ! -d "$dir" || -L "$dir" ]] || ! app_repo "$name"; then continue; fi
      if [[ -e "$dir/.git" && -f "$dir/package.json" && ! -L "$dir/package.json" ]]; then
        (( ${#names[@]} < 5 )) && names+=("$name")
      fi
    done
  fi
  if (( ${#names[@]} > 0 )); then echo "apps ${pair%%:*} ${names[*]}"; else echo "apps ${pair%%:*} none"; fi
done

probe=$("$scripts/app-probe.sh")
probe=${probe%%$'\n'*}
echo "probe $probe"
is_app=no
[[ "$probe" == app ]] && is_app=yes

if [[ "$no_dev_tools" == yes ]]; then
  echo "git unknown no-developer-tools"
elif [[ "$(git rev-parse --is-inside-work-tree)" != true ]]; then
  echo "git no-repo"
else
  echo "git repo"
  urls=$(git remote get-url --all origin; git remote get-url --push --all origin || true)
  slugs=$(while IFS= read -r url; do
    [[ -n "$url" ]] || continue
    url=${url%%\?*}
    url=${url%%#*}
    slug=$(repo_slug "$(sed -E 's#^([A-Za-z][A-Za-z0-9+.-]*://)[^/]*@#\1#' <<< "$url")")
    if slug_ok "$slug"; then echo "$slug"; else echo unknown; fi
  done <<< "$urls" | sort -u)
  template=$(config template_repo | tr '[:upper:]' '[:lower:]')
  if [[ -z "$slugs" ]]; then
    echo "remote none"
  elif [[ -n "$template" ]] && grep -qxF "$template" <<< "$slugs"; then
    echo "remote template $template"
  elif grep -qx unknown <<< "$slugs"; then
    echo "remote other unknown"
  elif [[ "$slugs" != *$'\n'* ]] && app_repo "${slugs#*/}"; then
    echo "remote app $slugs"
  else
    echo "remote other $(joined ' ' "$slugs")"
  fi
  # A commit to src/ other than the template's and the setup's: built before the plugin, or on another Mac.
  built=$(git log -1 --format=%h --invert-grep --grep='^Initial commit$' --grep='^Set up .* from the template$' \
    -- src || true)
  if gg_ready; then
    echo "unsaved $({ gg_git status --porcelain || true; } | wc -l | tr -d ' ')"
  else
    echo "unsaved unknown"
  fi
  if ! git rev-parse -q --verify HEAD >/dev/null; then
    echo "unpushed no-commits"
  elif ahead=$(git rev-list --count '@{u}..HEAD'); then
    echo "unpushed $ahead"
  else
    echo "unpushed not-on-github"
  fi
fi

docker_up=no
# Setup's one path (the Stoda-wide default, S220 and S234) answers `runtime ok orbstack` or `runtime ok docker-desktop`.
case "$(stage runtime)" in
  "ok docker-desktop" | "ok orbstack") docker_up=yes ;;
esac
published=
if [[ "$is_app" == yes && "$docker_up" == yes ]]; then
  containers=$("$scripts/app-run.sh" is-running | head -1 || true)
  echo "containers ${containers:-error docker-unavailable}"
  published=$(published_port)
else
  echo "containers n/a"
fi

# With OrbStack down, `app-state.sh port`'s docker call can hang, so only the recorded port is read.
app_port=
if [[ "$is_app" != yes ]]; then
  echo "app-port n/a"
else
  if [[ "$docker_up" == yes ]]; then
    app_port=$("$scripts/app-state.sh" port app)
  else
    app_port=$("$scripts/app-state.sh" get app_port)
    if [[ ! "$app_port" =~ ^[1-9][0-9]{0,4}$ ]] || (( app_port > 65535 )); then app_port=3001; fi
  fi
  echo "app-port $app_port"
fi
seen=" "
for port in ${STODA_DOCTOR_PORTS:-3000 3001} $app_port; do
  if [[ ! "$port" =~ ^[1-9][0-9]{0,4}$ || "$seen" == *" $port "* ]] || (( port > 65535 )); then continue; fi
  seen="$seen$port "
  if ! listening "$port"; then
    verdict=free
  elif [[ "$port" == "$published" ]]; then
    verdict=ours
  else
    verdict=other
  fi
  echo "port $port $verdict"
  [[ "$port" == "$app_port" ]] && app_port_verdict=$verdict
done

if [[ "${app_port_verdict:-}" == other ]]; then
  echo "health other-program"
elif [[ "$is_app" == yes ]]; then
  # The same rule start, restart and status wait on (app-run.sh wait): / answering 200-499, asked with no viewer.
  # Asked only while the runtime runs, as the containers are: with it down nothing of the app can answer.
  health=
  if [[ "$docker_up" == yes ]]; then
    health=$(STODA_APP_PORT=$app_port STODA_UNHEALTHY_GRACE=0 "$scripts/app-run.sh" wait 0 2>/dev/null | head -1 || true)
  fi
  case "$health" in
    healthy*) echo "health ok" ;;
    unhealthy*) read -r _ _ _ code _ <<< "$health"; echo "health HTTP $code" ;;
    *) if listening "$app_port"; then echo "health no answer"; else echo "health connection refused"; fi ;;
  esac
else
  echo "health n/a"
fi

# Prints file $1's single JSON object, or fails.
json_object() {
  jq -se 'if length == 1 and (.[0] | type) == "object" then .[0] else error end' < "$1"
}

first_build=no
if [[ "$is_app" == yes && -f .stoda/state.json ]]; then
  if ! command -v jq >/dev/null; then
    echo "state unknown no-jq"
  elif ! state=$(json_object .stoda/state.json); then
    echo "state unreadable"
  else
    first_build=$(jq -r 'if .first_build == true then "yes" else "no" end' <<< "$state")
  fi
fi
[[ "$is_app" != yes || -z "${built:-}" ]] || first_build=yes
echo "state first_build $first_build"
exit 0
