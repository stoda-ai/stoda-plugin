#!/usr/bin/env bash
# `git status -sb` for the status skill, through the Git guard (git-guard.sh): no filter, textconv, fsmonitor or hook
# of this computer's Git config runs on files the app's container wrote. Prints git's lines, or one line
# `error git-settings-in-app` when a Git setting file lies in the app's folder (the container could rewrite it), so
# Git doesn't read the working tree. Outside an app it prints the probe's lines and exits 6.
# Usage: git-status.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
# shellcheck source=git-guard.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/git-guard.sh"
require_app_repo
if ! gg_ready; then
  echo "error git-settings-in-app"
  exit 0
fi
export GIT_OPTIONAL_LOCKS=0
gg_git status -sb
