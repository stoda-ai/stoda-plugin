#!/usr/bin/env bash
# Reads what `gh auth login --web` printed and prints one verdict line; always exits 0:
#   code <XXXX-XXXX>   the one-time code to enter at github.com/login/device
#   env-token          gh refused because GH_TOKEN or GITHUB_TOKEN is set, so there is no code
#   none               no code yet (or no readable file)
# Usage: gh-device-code.sh <logfile>
set -euo pipefail
export LC_ALL=C
exec 2>/dev/null

file=${1:-}
if [[ $# -ne 1 || ! -f "$file" ]]; then
  echo none
  exit 0
fi

# With a terminal gh colours the code and ends lines with \r.
esc=$'\033'
text=$(tr -d '\r' < "$file" | sed -E "s/${esc}\[[0-9;]*m//g" || true)

# The code is the first XXXX-XXXX standing alone. Only its shape is matched: gh 2.102 reworded "! First copy your
# one-time code: XXXX-XXXX" as "! One-time code (XXXX-XXXX) copied to clipboard".
code=$(grep -oE '(^|[^A-Za-z0-9-])[A-Z0-9]{4}-[A-Z0-9]{4}([^A-Za-z0-9-]|$)' <<< "$text" | head -1 | grep -oE '[A-Z0-9]{4}-[A-Z0-9]{4}' || true)
if [[ -n "$code" ]]; then
  echo "code $code"
elif grep -qE '(GH|GITHUB)_TOKEN environment variable is being used' <<< "$text"; then
  echo env-token
else
  echo none
fi
