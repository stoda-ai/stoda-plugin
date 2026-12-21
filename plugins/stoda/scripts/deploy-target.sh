#!/usr/bin/env bash
# Which push to ask Stoda about, in a template app: ship (STO-2187) and status (STO-2188). Read-only: it asks GitHub for the default branch and
# its newest commit (git ls-remote), and fetches nothing. Prints, in this order:
#   branch <name>        the branch this folder is on, or `none`
#   default <name>       the repo's default branch on GitHub, the only one Stoda deploys
#   commit <sha>         this folder's latest save
#   head <sha>           the newest commit of the default branch on GitHub
#   repo <owner>/<name>  from origin
#   until <seconds>      when a wait that starts now stops, for wait-seconds.sh: 15 minutes from now, a placeholder
#                        until dev deploys are measured
# or one `error <reason>` line: not-template, git (also a Git configuration file inside the app's folder, which the
# container could write), not-github (origin isn't a github.com repo), github (no answer in 20 seconds, signed out, or
# a repo with nothing on its default branch).
# Usage: deploy-target.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C GIT_TERMINAL_PROMPT=0
# Git's own messages can quote a URL with a token in it.
exec 2>/dev/null

wait_limit=900

fail() {
  echo "error $1"
  exit 0
}

[[ -n "$stoda_template_root" && -z "$stoda_nested_repo" ]] || fail not-template
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
# shellcheck source=template-lib.sh source-path=SCRIPTDIR
source "$scripts/template-lib.sh"
# ls-remote runs the ssh command and the sign-in helper Git's settings name, so none may come from a file the
# container can write (ADR-035 Decision 9). .git itself is read-only in the container.
[[ -z "$(tl_config_in_app)" ]] || fail git
# A host-key or passphrase prompt would hang with nobody to answer it.
if [[ -z "${GIT_SSH_COMMAND-}" ]] && ! git config core.sshCommand >/dev/null; then
  export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
fi

sha_re='^[0-9a-f]{40}$'
branch=$(git symbolic-ref -q --short HEAD) || branch=none
commit=$(git rev-parse -q --verify HEAD) || fail git
[[ "$commit" =~ $sha_re ]] || fail git

# The URL as origin has it, before any insteadOf; then as Git resolves it, for an origin that uses a short form.
repo=$(github_slug "$(git config --get remote.origin.url || true)")
[[ -n "$repo" ]] || repo=$(github_slug "$(git remote get-url origin || true)")
[[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || fail not-github

# To a file, not a pipe: a helper Git started would hold a pipe open after Git itself is cut off.
log=$(mktemp)
trap 'rm -f "$log"' EXIT
bounded "${STODA_LS_REMOTE_LIMIT:-20}" git ls-remote --symref origin HEAD </dev/null >"$log" || fail github
default=$(sed -nE $'s#^ref: refs/heads/([^\t]+)\tHEAD$#\\1#p' "$log")
head=$(sed -nE $'s#^([0-9a-f]{40})\tHEAD$#\\1#p' "$log")
[[ -n "$default" && "$head" =~ $sha_re ]] || fail github

echo "branch $branch"
echo "default $default"
echo "commit $commit"
echo "head $head"
echo "repo $repo"
echo "until $(( $(date +%s) + wait_limit ))"
