#!/usr/bin/env bash
# Checks a new app's name and says where the app will live. Prints
#   name <name>, folder <app_folder_parent>/<name>   (exit 0)
# The name is also the repository's: Aegis's policy picks the organisation (ADR-035 Decision 10).
# or `error missing|uppercase|spaces|characters|hyphen-edge|length`, a line of guidance to relay, and, when the
# input can be turned into a valid name, `suggest <name>` (exit 2). The name is never changed silently.
# `--rule` prints `rule <the rule, as the guidance lines give it>`, for a skill to quote.
# STODA_FS_ROOT prefixes the folder, as in new-app.sh (tests only).
# Usage: app-name.sh <input> | --rule
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
exec 2>/dev/null

if [[ $# -eq 1 && "$1" == --rule ]]; then
  echo "rule $(app_name_rule)"
  exit 0
fi
input=${1-}

refuse() {
  local suggestion
  echo "error $1"
  echo "$2"
  # Only case and word separators are changed; a name with any other character gets no suggestion.
  suggestion=$(tr '[:upper:]_[:blank:]' '[:lower:]--' <<< "$input" | tr -s '-' | sed -E 's/^-+|-+$//g')
  if [[ "$suggestion" != "$input" ]] && app_name_ok "$suggestion"; then echo "suggest $suggestion"; fi
  exit 2
}

if [[ -z "$input" ]]; then
  refuse missing "Your app needs a name. $(app_name_rule)"
elif [[ "$input" == *[A-Z]* ]]; then
  refuse uppercase "App names use lowercase letters only. $(app_name_rule)"
elif [[ "$input" == *[[:space:]]* ]]; then
  refuse spaces "App names can't have spaces; use hyphens between words instead. $(app_name_rule)"
elif [[ "$input" == *[!a-z0-9-]* ]]; then
  refuse characters "App names can't have that character. $(app_name_rule)"
elif [[ "$input" == -* || "$input" == *- ]]; then
  refuse hyphen-edge "App names can't start or end with a hyphen. $(app_name_rule)"
elif ! app_name_ok "$input"; then
  refuse length "That name has ${#input} characters. $(app_name_rule)"
fi

parent=$("$scripts/config-value.sh" app_folder_parent)
echo "name $input"
printable "folder ${STODA_FS_ROOT:-}${parent/#\~/$HOME}/$input"
