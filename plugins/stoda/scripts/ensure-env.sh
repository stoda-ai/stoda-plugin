#!/usr/bin/env bash
# Creates .env from .env.example, readable by its owner only, when it is missing; never overwrites one. The answer comes from a printed verdict
# (present, created, error <reason>) because a bare `test -f .env` exit status was misread in a headless run.
# Outside an app folder it prints the app probe's lines and exits 6, creating nothing.
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
require_app

if [[ -e .env ]]; then
  echo present
elif [[ ! -f .env.example ]]; then
  echo "error no .env.example in this folder"
else
  (umask 077 && cp .env.example .env)
  echo created
fi
