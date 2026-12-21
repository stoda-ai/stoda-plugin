#!/usr/bin/env bash
# Declares NAME in .env.example and adds an empty NAME= to .env, creating .env from .env.example first when it
# is missing. In each file, a commented-out empty `# NAME=` line is uncommented in place; otherwise `NAME=` is
# appended (after a "# comment" line in .env.example, when given). A line that already sets NAME is never
# changed, so an existing value is kept. Leaves .env readable by its owner only.
# Prints `added`, or `exists` when both files already had NAME. Outside an app folder it prints the app probe's
# lines and exits 6, changing nothing.
# Usage: env-add-key.sh NAME [comment]
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

usage="usage: env-add-key.sh NAME [comment]   (NAME: an UPPER_SNAKE_CASE name, at most 64 characters)"
if [[ $# -lt 1 || $# -gt 2 || ! "$1" =~ ^[A-Z][A-Z0-9_]{0,63}$ ]]; then
  echo "$usage" >&2
  exit 2
fi
name=$1
comment=${2:-}
# The comment lands in a committed file and is passed in single quotes, so it is limited to plain words (no ').
if [[ ! "$comment" =~ ^[A-Za-z0-9\ ,.\(\)/-]{0,200}$ ]]; then
  echo "error the comment may use only letters, digits, spaces and , . ( ) / - (at most 200 characters)" >&2
  exit 2
fi

require_app
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [[ ! -e .env ]]; then
  verdict=$("$scripts/ensure-env.sh")
  [[ "$verdict" == created ]] || { echo "$verdict"; exit 1; }
fi
[[ -f .env.example ]] || { echo "error no .env.example in this folder"; exit 1; }
chmod 600 .env

# Matches dotenv's own rules: `export NAME=`, `NAME: value` and spaces around the separator declare it.
has_key() {
  awk -v name="$name" '
    { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/^export[ \t]+/, "") }
    index($0, name) == 1 && substr($0, length(name) + 1) ~ /^[ \t]*[=:]/ { found = 1; exit }
    END { exit !found }
  ' "$1"
}

# Rewrites the first `# NAME=` line with nothing after the `=` as `NAME=` in file $1, keeping its line ending.
# Fails when there is none. Writes through the same file so its permissions are kept.
uncomment() {
  local updated
  updated=$(awk -v name="$name" '
    !done {
      line = $0; cr = sub(/\r$/, "", line)
      if (line ~ /^[ \t]*#[ \t]*/) {
        rest = line; sub(/^[ \t]*#[ \t]*/, "", rest); sub(/^export[ \t]+/, "", rest)
        if (index(rest, name) == 1 && substr(rest, length(name) + 1) ~ /^[ \t]*=[ \t]*$/) {
          print name "=" (cr ? "\r" : ""); done = 1; next
        }
      }
    }
    { print }
    END { exit !done }
  ' "$1") || return 1
  printf '%s\n' "$updated" > "$1"
}

# Appends lines $2... to file $1 with the file's own line ending, after a newline if its last line lacks one.
append() {
  local file=$1 eol=$'\n' line
  shift
  if awk 'NR == 1 { crlf = /\r$/; exit } END { exit !crlf }' "$file"; then eol=$'\r\n'; fi
  if [[ -s "$file" && -n "$(tail -c 1 "$file")" ]]; then printf '%s' "$eol" >> "$file"; fi
  for line in "$@"; do printf '%s%s' "$line" "$eol" >> "$file"; done
}

added=0
if ! has_key .env.example; then
  if uncomment .env.example; then :
  elif [[ -n "$comment" ]]; then append .env.example "" "# $comment" "$name="
  else append .env.example "$name="
  fi
  added=1
fi
if ! has_key .env; then
  uncomment .env || append .env "$name="
  added=1
fi
if (( added )); then echo added; else echo exists; fi
