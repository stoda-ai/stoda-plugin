#!/usr/bin/env bash
# Brings an app Aegis created onto this computer, for /stoda:new-app (ADR-035 Decision 10). Creation itself goes only
# through Stoda's MCP server (creation_preview, the builder's confirmation, creation_apply, creation_status); this
# script creates nothing on GitHub.
#   clone-created <owner>/<name>
#     checks GitHub's templateRepository of <owner>/<name> is the Stoda template (config/stoda.md's template_repo),
#     clones it with `gh repo clone` beside the app folder (<app_folder_parent>/<name>, as app-name.sh prints it),
#     checks the clone's origin is <owner>/<name> on github.com, sets the git setting stoda.app to true (the run guard's marker), adds
#     /.stoda/ to .git/info/exclude, and only then moves it into place. Prints `cloned <folder>` and `repo <slug>`.
# A refusal or failure prints `error <reason>`, a line to relay and a `Next:` line, and leaves no folder behind.
# Errors: bad-repo, no-gh, signed-out, offline, not-found, not-from-template, folder-exists, no-app-folder,
# clone-failed, remote-mismatch.
# Only git settings are read or written in the clone (config, never status or a hook-running command), so no Git
# filter or hook runs on the downloaded files.
# STODA_FS_ROOT prefixes the app folder, as in app-name.sh (tests only).
# Usage: new-app.sh clone-created <owner>/<name>
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C GIT_TERMINAL_PROMPT=0
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
exec 2>/dev/null

if [[ "${1:-} $#" != "clone-created 2" ]]; then
  echo "usage: new-app.sh clone-created <owner>/<name>"
  exit 2
fi
slug=$2
admin=$("$scripts/config-value.sh" admin_contact)
channel=$("$scripts/config-value.sh" support_channel)
template=$("$scripts/config-value.sh" template_repo)
ask_admin="ask $admin in $channel"
lower() { tr '[:upper:]' '[:lower:]' <<< "$1"; }

fail() {
  echo "error $2"
  echo "$3"
  echo "Next: $4"
  exit "$1"
}

# The owner is a GitHub login; the name must be one app-name.sh accepts, which also gives the folder.
owner=${slug%%/*}
name=${slug#*/}
if [[ "$slug" != */* || "$name" == */* || ! "$owner" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}$ ]] ||
  ! resolved=$("$scripts/app-name.sh" "$name"); then
  fail 2 bad-repo "Stoda named a repo I can't use as an app's folder, so I didn't download anything." "$ask_admin"
fi
folder=$(sed -n 's/^folder //p' <<< "$resolved")
parent=${folder%/*}
offline() { fail 1 offline "GitHub didn't answer. Check this computer is connected to the internet." "/stoda:new-app $name"; }

command -v gh >/dev/null || fail 2 no-gh "The GitHub CLI isn't installed yet." /stoda:setup
rc=0
login=$(gh_login) || rc=$?
(( rc == 124 )) && offline
[[ -n "$login" ]] || fail 2 signed-out "This computer isn't signed in to GitHub, so I can't download your app." "/stoda:setup"

rc=0
out=$(bounded "$gh_limit" gh repo view "$slug" --json nameWithOwner,templateRepository \
  -q '[.nameWithOwner, (.templateRepository | if . == null then "-" else "\(.owner.login)/\(.name)" end)] | join(" ")' \
  2>&1) || rc=$?
(( rc == 124 )) && offline
if (( rc != 0 )); then
  grep -q 'Could not resolve to a Repository' <<< "$out" || offline
  fail 1 not-found "Your GitHub account can't see the repo $slug that Stoda made, so I didn't download anything." "$ask_admin"
fi
if [[ "$(lower "$out")" != "$(lower "$slug $template")" ]]; then
  fail 1 not-from-template "The repo $slug wasn't made from the Stoda template, so I didn't download it." "$ask_admin"
fi

if [[ -L "$parent" ]] || ! mkdir -p "$parent" || [[ ! -d "$parent" ]]; then
  fail 2 no-app-folder "I couldn't use the folder for your apps ($(printable "$parent")), so I didn't download anything." "$ask_admin"
fi
if [[ -e "$folder" || -L "$folder" ]]; then
  fail 2 folder-exists "There's already a folder called $name in $(printable "$parent"), so I didn't download over it." "$ask_admin"
fi

# Beside the folder, so the move stays on one disk; a failed or mislinked download leaves nothing behind.
tmp=$(mktemp -d "$parent/.$name.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
rc=0
bounded 120 gh repo clone "$slug" "$tmp/app" >/dev/null 2>&1 || rc=$?
(( rc == 124 )) && offline
if (( rc != 0 )) || [[ ! -d "$tmp/app/.git" || -L "$tmp/app/.git" ]]; then
  fail 1 clone-failed "I couldn't download $slug." "$ask_admin"
fi

# Every fetch and push URL of origin, as configured, must be this repo on github.com.
while IFS= read -r url; do
  url=${url%%\?*}
  url=${url%%#*}
  if [[ "$(lower "$(github_slug "$url")")" != "$(lower "$slug")" ]]; then
    fail 1 remote-mismatch "The folder I downloaded isn't linked to $slug, so I stopped before using it." "$ask_admin"
  fi
done < <(git --git-dir="$tmp/app/.git" config --get-all remote.origin.url || echo none
  git --git-dir="$tmp/app/.git" config --get-all remote.origin.pushurl || true)

# The run guard (hooks/run-guard.sh) acts only in a repository marked as a Stoda app.
git --git-dir="$tmp/app/.git" config stoda.app true
exclude=$tmp/app/.git/info/exclude
mkdir -p "${exclude%/*}"
if ! grep -qxF /.stoda/ "$exclude" 2>/dev/null; then
  if [[ -s "$exclude" && -n "$(tail -c 1 "$exclude")" ]]; then printf '\n' >> "$exclude"; fi
  printf '/.stoda/\n' >> "$exclude"
fi

if [[ -e "$folder" || -L "$folder" ]]; then
  fail 2 folder-exists "There's already a folder called $name in $(printable "$parent"), so I didn't download over it." "$ask_admin"
fi
mv "$tmp/app" "$folder"
printable "cloned $folder"
echo "repo $slug"
