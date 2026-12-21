#!/usr/bin/env bash
# A template app's local secrets (ADR-035 Decision 11): adds an empty NAME= line to the root's .env, so the builder can
# paste the value there through open-env.sh, never into the chat.
#   add <NAME>   creates .env under umask 077 (mode 600) when it is missing, keeps an existing file's mode, and
#                appends `NAME=` unless a line already sets NAME (`NAME=`, `export NAME=`, `NAME: …`, spaces around the
#                separator), so an existing value is kept. Prints `added` or `exists`.
# .env is read line by line as data (env-lib.sh's dotenv_line), never sourced, and no value is printed. The template
# ships no example file and its .gitignore hides .env*, so nothing here is committed.
# Refusals print a verdict, a line to relay and a Next: line:
#   exit 6  not a template app, or a repository nested below its root: the app probe's lines
#   exit 7  refused link | not-a-file: .env is a symbolic link, shares its file with another name (a hard link), or is
#           not a regular file, and is left alone
# Usage: template-env.sh add NAME   (NAME: UPPER_SNAKE_CASE, at most 64 characters)
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=env-lib.sh source-path=SCRIPTDIR
source "$scripts/env-lib.sh"

if [[ $# -ne 2 || "$1" != add || ! "$2" =~ ^[A-Z][A-Z0-9_]{0,63}$ ]]; then
  echo "usage: template-env.sh add NAME   (NAME: an UPPER_SNAKE_CASE name, at most 64 characters)" >&2
  exit 2
fi
name=$2

if [[ -z "$stoda_template_root" || -n "$stoda_nested_repo" ]]; then
  "$scripts/app-probe.sh" --template | { read -r first; if [[ "$first" == "app "* ]]; then
    echo "not-template"
    echo "This command is for apps made from the Stoda template, and this one was made before it."
    echo "Next: /stoda:doctor"
  else echo "$first"; cat; fi; }
  exit 6
fi

refuse() {
  echo "refused $1"
  echo "$2"
  echo "Next: /stoda:add-secret"
  exit 7
}

# Never through a link, symbolic or hard: the container can write the app's folder, so a planted .env link could point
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
    (umask 077 && set -o noclobber && : > .env) 2>/dev/null ||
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
  exit 0
fi
rc=0
env_append_nofollow "$name" || rc=$?
(( rc != 7 )) || refuse link "$link_msg"
(( rc == 0 )) || { echo "error could not write .env"; exit 1; }
echo added
