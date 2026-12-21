#!/usr/bin/env bash
# Opens this folder's .env in TextEdit and nothing else, so the user pastes a secret there instead of into
# the chat. Prints `opened`, or `not-macos` and what to do instead. A .env that is a symbolic link, or a hard link (a link count above 1), is refused (exit 7,
# `refused link`, a line to relay and a Next: line) and nothing opens: the paste would land in the link's target, which
# in a template app the container could make a file Git saves. Both kinds of app refuse it.
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

if [[ $# -ne 0 ]]; then
  echo "usage: open-env.sh" >&2
  exit 2
fi
# shellcheck source=env-lib.sh source-path=SCRIPTDIR
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env-lib.sh"
state=0
env_file_state || state=$?
if (( state == 1 )); then
  echo "refused link"
  echo "The .env file in your app's folder is a link to another file, so I won't open it for your key. Remove the link (ask me to if you like), then run /stoda:add-secret again."
  echo "Next: /stoda:add-secret"
  exit 7
fi
[[ -f .env ]] || { echo "error no .env in this folder"; exit 1; }
if [[ "$(uname -s)" == Darwin ]]; then
  open -e .env
  echo opened
else
  echo "not-macos"
  echo "Open the file .env in this folder with a plain-text editor (it is hidden, so show hidden files)."
fi
