#!/usr/bin/env bash
# An app's local secrets: adds an empty NAME= line to the top folder's .env, so the builder can paste the value there
# through open-env.sh, never into the chat. The same for every app: the run path hands .env to the app's container.
#   add <NAME>   creates .env under umask 077 (mode 600) when it is missing, from .env.example when there is one,
#                keeps an existing file's mode, and appends `NAME=` unless a line already sets NAME (`NAME=`, `export NAME=`, `NAME: …`, spaces around the
#                separator), so an existing value is kept. Prints `added` or `exists`. Then, when the app has a
#                .env.example (a plain file with one link) that doesn't declare NAME, appends an empty `NAME=` there too,
#                so the next copy of the app knows the key exists, and prints `declared .env.example`. Never a value.
# .env is read line by line as data (env-lib.sh's dotenv_line), never sourced, and no value is printed.
# Refusals print a verdict, a line to relay and a Next: line:
#   exit 6  not an app: the app probe's lines
#   exit 7  refused link | not-a-file: .env is a symbolic link, shares its file with another name (a hard link), or is
#           not a regular file, and is left alone
# Usage: app-env.sh add NAME   (NAME: UPPER_SNAKE_CASE, at most 64 characters)
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=env-lib.sh source-path=SCRIPTDIR
source "$scripts/env-lib.sh"

if [[ $# -ne 2 || "$1" != add || ! "$2" =~ ^[A-Z][A-Z0-9_]{0,63}$ ]]; then
  echo "usage: app-env.sh add NAME   (NAME: an UPPER_SNAKE_CASE name, at most 64 characters)" >&2
  exit 2
fi
name=$2

require_app

refuse() {
  echo "refused $1"
  echo "$2"
  echo "Next: /stoda:add-secret"
  exit 7
}

# Is .env.example a plain file with one link?
example_ok() {
  [[ -f .env.example && ! -L .env.example && "$(find .env.example -prune -links 1 2>/dev/null)" == .env.example ]]
}

# Never through a link, symbolic or hard: the app's container can write the app's folder, so a planted .env link could point
# anywhere on the Mac, or at a file Git saves. Every read and write below goes through one descriptor opened without
# following a link and checked for one link (env-lib.sh), so a link swapped in after this test fails it too.
link_msg="The .env file in your app's folder is a link to another file, so I won't write to it. Remove the link (ask me to if you like), then try again."
state=0
env_file_state || state=$?
case $state in
  1) refuse link "$link_msg" ;;
  2)
    # noclobber opens with O_EXCL, so a link planted since the test above makes this fail instead of writing through
    # it; umask 077 makes the new file mode 600. An existing .env keeps its mode.
    # Made from .env.example (names and placeholders only) when there is a plain one, as /stoda:start makes it.
    if example_ok; then
      (umask 077 && set -o noclobber && cat .env.example > .env) 2>/dev/null
    else
      (umask 077 && set -o noclobber && : > .env) 2>/dev/null
    fi ||
      refuse not-a-file "I couldn't create the .env file in your app's folder. Try again; if it keeps failing, ask me to look at the folder."
    ;;
  3) refuse not-a-file "The .env file in your app's folder isn't a plain file, so I won't write to it. Remove it (ask me to if you like), then try again." ;;
esac

set +e
env_read_nofollow | awk -v name="$name" "$(dotenv_awk)"'
  dotenv_line($0) && dotenv_name == name { found = 1 }
  END { exit !found }
'
codes=("${PIPESTATUS[@]}")
set -e
(( codes[0] == 0 )) || refuse link "$link_msg"
if (( codes[1] == 0 )); then
  echo exists
else
  rc=0
  env_append_nofollow "$name" || rc=$?
  (( rc != 7 )) || refuse link "$link_msg"
  (( rc == 0 )) || { echo "error could not write .env"; exit 1; }
  echo added
fi

# The name, never a value, in .env.example, which Git saves: only a plain file with one link, written through one
# descriptor opened without following a link; anything else is left alone, silently, since .env already has the line.
if example_ok && ! example_names | grep -qxF -- "$name"; then
  if env_append_nofollow "$name" .env.example; then echo "declared .env.example"; fi
fi
