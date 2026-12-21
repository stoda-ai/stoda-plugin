#!/usr/bin/env bash
# A read-only snapshot of this Mac and the current folder, for /stoda:doctor. Writes nothing and never prints a
# secret or a remote URL. One fact per line:
#   setup <line>                 each line of setup-state.sh (stages, first, restart)
#   folder <path>                the current folder, ~/… under HOME; C-quoted when it holds a control character
#   place icloud-desktop|desktop|other
#                                under iCloud Drive's Desktop, under app_folder_parent, or elsewhere
#   apps desktop|icloud-desktop <name>…|none
#                                app folders (app.json, or stoda.kind template) in the app folder and iCloud's
#                                Desktop, at most 5
#   probe <line>                 app-probe.sh --template 1's verdict: app <v>, outdated <have> <need>, template (a
#                                template app, ADR-035), nested-repo, no-app or error <reason>
#   git repo|no-repo|unknown no-developer-tools
#   remote none|template <slug>|app <slug>|other <slug>…|other unknown
#                                <slug> is <owner>/<repo> from a URL without its user, query and fragment; anything
#                                else is `unknown`
#   unsaved <n>                  changed or new files not in a checkpoint
#   unpushed <n>|no-commits|not-on-github
#   containers running|stopped|env-unreadable|error docker-unavailable|no-compose|n/a
#                                no-compose: an app folder without docker-compose.yml. In a template app, its
#                                container from template-compose.sh, never a Compose file in the app's folder
#   app-port <p>|n/a             the port the app publishes or should, from app-state.sh (only the recorded one, or
#                                3001, while OrbStack isn't running)
#   port <p> free|ours|other     3000, 3001 and the app port: nothing listens, our app does, another program does
#   health ok|connection refused|HTTP <code>|no answer|other-program|n/a
#                                /api/health, or / in a template app
#                                other-program: another program holds the app port, so its answer says nothing
#   state unreadable|unknown no-jq
#                                only when .stoda/state.json exists but can't be read
#   state bootstrapped yes|no, state first_build yes|no
#   deploy-check passed|failed|none
#   shipped yes|no               .stoda/ship.json has message_sent_at
# Git is left alone on a Mac without the developer tools (`xcode-select -p` fails), where running it opens their
# install popup. Always exits 0, for a skill's `!` injection.
# Usage: doctor-state.sh   (STODA_DOCTOR_PORTS replaces the fixed ports 3000 and 3001; tests only)
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C GIT_OPTIONAL_LOCKS=0
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=port-lib.sh source-path=SCRIPTDIR
source "$scripts/port-lib.sh"
exec 2>/dev/null

config() { "$scripts/config-value.sh" "$1"; }

# Is folder $1 the folder $2, or inside it?
under() { [[ "$1" == "$2" || "$1" == "$2"/* ]]; }

setup=$("$scripts/setup-state.sh")
while IFS= read -r line; do echo "setup $line"; done <<< "$setup"
stage() { awk -v s="$1" '$1 == s { $1 = ""; sub(/^ /, ""); print; exit }' <<< "$setup"; }

here=$(pwd)
physical=$(pwd -P)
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

# Is $1 (a .git/config) a template app's? Read as a file, no git command running in the folder; without the developer
# tools, by a plain reading of its [stoda] section instead of git config.
stoda_kind_template() {
  [[ -f "$1" && ! -L "$1" ]] || return 1
  if [[ "$no_dev_tools" == yes ]]; then
    awk '/^[[:space:]]*\[/ { s = tolower($0) ~ /^[[:space:]]*\[stoda\][[:space:]]*$/; next }
      s && tolower($0) ~ /^[[:space:]]*kind[[:space:]]*=[[:space:]]*"?template"?[[:space:]]*$/ { f = 1 }
      END { exit !f }' "$1"
  else
    [[ "$(git config --no-includes --file "$1" --get stoda.kind || true)" == template ]]
  fi
}

# An app folder is an old-template app (app.json) or a template app (its .git/config sets stoda.kind).
for pair in "desktop:$desktop" "icloud-desktop:$icloud"; do
  names=()
  if [[ -n "${pair#*:}" && -d "${pair#*:}" ]]; then
    for dir in "${pair#*:}"/*; do
      name=${dir##*/}
      if [[ ! -d "$dir" || -L "$dir" ]] || ! app_repo "$name"; then continue; fi
      if [[ -f "$dir/app.json" ]] || stoda_kind_template "$dir/.git/config"; then
        (( ${#names[@]} < 5 )) && names+=("$name")
      fi
    done
  fi
  if (( ${#names[@]} > 0 )); then echo "apps ${pair%%:*} ${names[*]}"; else echo "apps ${pair%%:*} none"; fi
done

probe=$("$scripts/app-probe.sh" --template 1)
probe=${probe%%$'\n'*}
echo "probe $probe"
is_app=no is_template=no
[[ "$probe" == "app "* || "$probe" == "outdated "* ]] && is_app=yes
[[ "$probe" == template ]] && is_template=yes
# In a template app's folder, whatever the probe's verdict (a nested repository included): every git command below
# (git status reads every file) runs with Git's filters and textconvs switched off (template-lib.sh), so none runs a
# program of this computer's on files the container wrote (ADR-035 Decision 9).
if [[ -n "$stoda_template_root" ]]; then
  # shellcheck source=template-lib.sh source-path=SCRIPTDIR
  source "$scripts/template-lib.sh"
  # A filter Git's -c can't switch off, or Git settings in the app's folder the container could add one to: git
  # status is skipped rather than run with them.
  if ! tl_git_quiet_init || [[ -n "$(tl_config_in_app)" ]]; then git_unquiet=yes; fi
  git() { command git ${tl_git_quiet[@]+"${tl_git_quiet[@]}"} "$@"; }
fi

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
  if [[ -n "${git_unquiet:-}" ]]; then echo "unsaved unknown"
  else echo "unsaved $({ git status --porcelain || true; } | wc -l | tr -d ' ')"; fi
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
if [[ "$is_template" == yes ]]; then
  if [[ "$docker_up" == yes ]]; then
    containers=$("$scripts/template-compose.sh" is-running | head -1 || true)
    echo "containers ${containers:-error docker-unavailable}"
    published=$(published_port dev 3000)
  else
    echo "containers n/a"
  fi
elif [[ "$is_app" != yes ]]; then
  echo "containers n/a"
elif [[ ! -f docker-compose.yml ]]; then
  echo "containers no-compose"
elif [[ "$docker_up" == yes ]]; then
  containers=$("$scripts/app-compose.sh" is-running | head -1 || true)
  echo "containers ${containers:-error docker-unavailable}"
  published=$(published_port dev 3000)
else
  echo "containers n/a"
fi

# With OrbStack down, `app-state.sh port`'s docker call can hang, so only the recorded port is read.
app_port=
if [[ "$is_app" != yes && "$is_template" != yes ]]; then
  echo "app-port n/a"
else
  if [[ "$docker_up" == yes ]]; then
    app_port=$("$scripts/app-state.sh" port app)
  else
    app_port=$("$scripts/app-state.sh" get app_port)
    [[ "$app_port" =~ ^[1-9][0-9]{0,4}$ ]] || app_port=3001
  fi
  echo "app-port $app_port"
fi
seen=" "
for port in ${STODA_DOCTOR_PORTS:-3000 3001} $app_port; do
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ && "$seen" != *" $port "* ]] || continue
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
elif [[ "$is_app" == yes || "$is_template" == yes ]]; then
  health_path=/api/health
  [[ "$is_template" != yes ]] || health_path=/
  health=$("$scripts/wait-health.sh" "http://localhost:$app_port$health_path" 0 || true)
  case "$health" in
    ok*) echo "health ok" ;;
    *" last: "*) echo "health ${health#* last: }" ;;
    *) echo "health no answer" ;;
  esac
else
  echo "health n/a"
fi

# Prints file $1's single JSON object, or fails.
json_object() {
  jq -se 'if length == 1 and (.[0] | type) == "object" then .[0] else error end' < "$1"
}

bootstrapped=no first_build=no passed=none shipped=no
if [[ "$is_app" == yes && -f .stoda/state.json ]]; then
  if ! command -v jq >/dev/null; then
    echo "state unknown no-jq"
  elif ! state=$(json_object .stoda/state.json); then
    echo "state unreadable"
  else
    bootstrapped=$(jq -r 'if .bootstrapped == true then "yes" else "no" end' <<< "$state")
    first_build=$(jq -r 'if .first_build == true then "yes" else "no" end' <<< "$state")
    passed=$(jq -r '.deploy_check.passed? | if . == true then "passed" elif . == false then "failed" else "none" end' \
      <<< "$state")
  fi
fi
[[ "$is_app" != yes || -z "${built:-}" ]] || first_build=yes
if [[ "$is_app" == yes && -f .stoda/ship.json ]] && command -v jq >/dev/null \
  && [[ "$(json_object .stoda/ship.json | jq -r 'has("message_sent_at")')" == true ]]; then
  shipped=yes
fi
echo "state bootstrapped $bootstrapped"
echo "state first_build $first_build"
echo "deploy-check $passed"
echo "shipped $shipped"
exit 0
