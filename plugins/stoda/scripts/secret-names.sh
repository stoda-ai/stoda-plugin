#!/usr/bin/env bash
# The names of the keys the user hands to Stoda: every name .env sets to a non-blank value other than the one
# .env.example or docker-compose.yml's dev service gives it (the template's DATABASE_URL, AUTH_DEV_BYPASS and the
# like, left as they came, are not secrets). A value that runs over several lines (a PEM key) counts as set. Only
# names of capitals, digits and `_` are printed, and only names .env.example declares (commented out or not) or the
# code under src/ reads: keys the app doesn't use aren't handed over. One name per line, sorted, or `none`. Never
# prints a value; nothing goes to stderr. The last line that sets a name wins, as in Docker Compose.
# Usage: secret-names.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=env-lib.sh source-path=SCRIPTDIR
source "$scripts/env-lib.sh"
exec 2>/dev/null

example=/dev/null
[[ ! -f .env.example ]] || example=.env.example
names=
if [[ -f .env && -r .env ]]; then
  # The defaults reach awk through a pipe, never its command line.
  names=$(compose_env | awk "$(dotenv_awk)"'
    FILENAME == ARGV[1] { at = index($0, "\t"); known[substr($0, 1, at - 1) SUBSEP substr($0, at + 1)] = 1; next }
    FILENAME == ARGV[2] { if (dotenv_line($0)) known[dotenv_name SUBSEP dotenv_value] = 1; next }
    dotenv_line($0) { value[dotenv_name] = dotenv_multiline ? "\n" : dotenv_value }
    END {
      for (name in value)
        if (name ~ /^[A-Z_][A-Z0-9_]*$/ && value[name] != "" && !((name SUBSEP value[name]) in known)) print name
    }
  ' - "$example" .env | sort) || names=
fi
# Even if a value fooled the reader, a fragment of it can't be both a .env name and a name the app declares or reads.
used=$( { example_names; if [[ -d src ]]; then "$scripts/env-inventory.sh" names || true; fi; } | sort -u)
names=$(comm -12 <(echo "$names") <(echo "$used") | sed '/^$/d')

if [[ -n "$names" ]]; then echo "$names"; else echo none; fi
