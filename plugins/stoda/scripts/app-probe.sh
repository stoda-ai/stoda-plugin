#!/usr/bin/env bash
# Is the current directory a Stoda app, and of which kind (ADR-035 Decision 1, in app-root.sh)? Prints a verdict line;
# every verdict but `app` and `template` is followed by the lines the skill relays to the user word for word, ending in
# a `Next:` line:
#   app <template_version>     an old-template app: app.json with "stack": "nextjs-prisma"; a missing or unreadable
#                              version is 0
#   template                   a template app, only with --template: the skill has opted in to template apps
#   not-for-template           a template app, without --template: the skill hasn't, so it says so and starts nothing
#   nested-repo                a template app with another git repository below its root; nothing acts until it's gone
#   no-app                     anything else
#   outdated <have> <need>     only for an old-template app, when min_version is given and its version is below it
#   error <reason>             the probe itself could not run
# --template changes no answer for an old-template app. The probe writes nothing.
# Always exits 0: it runs inside a skill's `!` injection, where a non-zero exit breaks the skill.
# Usage: app-probe.sh [--template] [min_version]
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# The probe resolves no client profile (ADR-035 Decision 13): it never answers `error customer-profile`.
template_ok=
if [[ "${1:-}" == --template ]]; then
  template_ok=yes
  shift
fi
need=${1:-}
whole='^(0|[1-9][0-9]{0,8})$'

config_value() {
  "$scripts/config-value.sh" "$1"
}

if [[ -n "$need" && ! "$need" =~ $whole ]]; then
  echo "error min_version '$need' is not a whole number"
  echo "Stoda hit a bug in this command. Please tell $(config_value admin_contact) in $(config_value support_channel)."
  echo "Next: /stoda:doctor"
  exit 0
fi
if ! command -v jq >/dev/null; then
  echo "error jq not found"
  echo "Stoda needs a small helper tool (jq) that isn't on this Mac yet. Run /stoda:setup to install it."
  echo "Next: /stoda:setup"
  exit 0
fi

if [[ -n "$stoda_nested_repo" ]]; then
  echo "nested-repo"
  echo "Your app's folder has a separate Git repository inside it, in $stoda_nested_repo. Remove $stoda_nested_repo/.git, then run this command again."
  echo "Next: /stoda:doctor"
  exit 0
fi
if [[ -n "$stoda_template_root" ]]; then
  if [[ -n "$template_ok" ]]; then
    echo "template"
  else
    echo "not-for-template"
    echo "This command doesn't work yet for apps made from the Stoda template. You can still ask Claude for what you need in your own words."
    echo "Next: /stoda:doctor"
  fi
  exit 0
fi

have=
if [[ -f app.json ]]; then
  # Normalised in jq: jq 1.7+ prints 2.0 as written, which the whole-number check below would read as 0.
  have=$(jq -rs 'if length == 1 then .[0] else empty end | select(.stack == "nextjs-prisma")
    | .template_version // 0 | tonumber? // 0 | if . >= 0 and . == floor then floor else 0 end' app.json 2>/dev/null) || have=
  [[ -z "$have" || "$have" =~ $whole ]] || have=0
fi

if [[ -z "$have" ]]; then
  parent=$(config_value app_folder_parent)
  parent=${parent##*/}
  # The folder is named for the app (there is no repo prefix: ADR-035 Story 5). Only a Desktop can have an iCloud
  # Drive twin.
  folder="your app's folder"
  icloud=
  if [[ "$parent" == Desktop ]]; then icloud=" If you see two Desktops, use the one that is not under iCloud Drive."; fi
  echo "no-app"
  echo "You're not in your app's folder. Open it with the folder button in Claude Code: choose $parent," \
    "then $folder, and run this command again.$icloud No app yet? Run /stoda:new-app."
  echo "Next: /stoda:doctor"
elif [[ -n "$need" ]] && (( 10#$have < 10#$need )); then
  echo "outdated $have $need"
  echo "Your app is older than this command needs, and the plugin no longer updates older apps. Ask $(config_value admin_contact) in $(config_value support_channel) for help."
  echo "Next: /stoda:doctor"
else
  echo "app $have"
fi
