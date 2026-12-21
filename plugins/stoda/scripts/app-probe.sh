#!/usr/bin/env bash
# Is the current folder a Stoda app? An app is whatever Aegis can build and deploy: the top folder of a Git repository
# with a regular, parseable package.json and an `origin` remote on github.com. Nothing else is read: not how the app
# was made, which framework it uses or any template version. Prints one verdict line:
#   app                       the folder is an app
#   no-app <reason>           no-repository | no-package-json | bad-package-json | no-github-remote
#   error <what>              the probe itself could not run: jq or git
# Every verdict but `app` is followed by the lines the skill relays to the user word for word, ending in a `Next:`
# line. The probe writes nothing and takes no arguments.
# Always exits 0: it runs inside a skill's `!` injection, where a non-zero exit breaks the skill.
# Usage: app-probe.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if ! command -v jq >/dev/null; then
  echo "error jq"
  echo "Stoda needs a small helper tool (jq) that isn't on this computer yet. Run /stoda:setup to install it."
  echo "Next: /stoda:setup"
  exit 0
fi
if ! stoda_git_ok; then
  echo "error git"
  echo "Stoda needs Git, which isn't ready on this computer yet. Run /stoda:setup to install it."
  echo "Next: /stoda:setup"
  exit 0
fi

if [[ -z "$stoda_app_root" ]]; then
  parent=$("$scripts/config-value.sh" app_folder_parent)
  parent=${parent##*/}
  # Only a Desktop can have an iCloud Drive twin.
  icloud=
  if [[ "$parent" == Desktop ]]; then icloud=" If you see two Desktops, use the one that is not under iCloud Drive."; fi
  echo "no-app no-repository"
  echo "You're not in your app's folder. Open it with the folder button in Claude Code: choose ${parent:-the folder that holds your apps}," \
    "then your app's folder, and run this command again.$icloud No app yet? Run /stoda:new-app."
  echo "Next: /stoda:doctor"
  exit 0
fi

if [[ ! -f package.json || -L package.json ]]; then
  echo "no-app no-package-json"
  echo "This repository has no package.json in its top folder. Stoda builds an app from the package.json in the" \
    "repository's top folder, so an app in a subfolder, or an app that isn't a Node.js app (a Python app, say), isn't supported."
  echo "Next: /stoda:doctor"
  exit 0
fi

if ! jq -se 'length == 1 and (.[0] | type == "object")' package.json >/dev/null 2>&1; then
  echo "no-app bad-package-json"
  echo "Your app's package.json can't be read: it isn't one valid JSON object. Ask me to fix package.json, then run this command again."
  echo "Next: ask me to fix package.json"
  exit 0
fi

# origin's URL as written, and as Git resolves it (an insteadOf rule can map either way).
github='^(https://|ssh://|git://)?([^/@]+@)?github\.com[:/]'
written=$(git config --get remote.origin.url 2>/dev/null || true)
resolved=$(git remote get-url origin 2>/dev/null || true)
if [[ ! "$written" =~ $github && ! "$resolved" =~ $github ]]; then
  echo "no-app no-github-remote"
  echo "This repository isn't linked to GitHub (its origin remote isn't on github.com), so Stoda can't build or deploy it."
  echo "Next: /stoda:doctor"
  exit 0
fi

echo app
