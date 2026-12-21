#!/usr/bin/env bash
# Sets `name` in package.json and app.json to the GitHub repo's name (origin's: a plain repo name, not the shared
# template's), so the two files agree with each other and with the repo. One line per file:
#   done <file>          renamed
#   skip <file>          already that name
# or one refusal, changing nothing (exit 2):
#   error no-repo-name   origin isn't an app's repo (none, the shared template, or no plain name), so there is no name
#   error unreadable <file>   missing, a symlink, or not a single JSON object
# Usage: app-name-sync.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
exec 2>/dev/null

url=$(git remote get-url origin) || url=
slug=$(repo_slug "$url")
repo=${slug#*/}
template=$("$scripts/config-value.sh" template_repo | tr '[:upper:]' '[:lower:]')
if [[ "$slug" != */* || "$slug" == "$template" ]] || ! app_repo "$repo"; then
  echo "error no-repo-name"
  exit 2
fi

files=(package.json app.json)
for file in "${files[@]}"; do
  if [[ -L "$file" || ! -f "$file" ]] || ! jq -se 'length == 1 and (.[0] | type) == "object"' < "$file" >/dev/null; then
    echo "error unreadable $file"
    exit 2
  fi
done

for file in "${files[@]}"; do
  if [[ "$(jq -r '.name // ""' < "$file")" == "$repo" ]]; then
    echo "skip $file"
    continue
  fi
  renamed=$(jq --indent 2 --arg n "$repo" '.name = $n' < "$file")
  printf '%s\n' "$renamed" > "$file"
  echo "done $file"
done
