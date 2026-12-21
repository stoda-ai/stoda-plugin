#!/usr/bin/env bash
# Which push to ask Stoda about, for any app: ship and status. Read-only: it asks GitHub for the default branch and
# its newest commit (git ls-remote), and fetches nothing. Prints, in this order:
#   branch <name>        the branch this folder is on, or `none`
#   default <name>       the repo's default branch on GitHub, the only one Stoda deploys
#   commit <sha>         this folder's latest save
#   head <sha>           the newest commit of the default branch on GitHub
#   repo <owner>/<name>  from origin
#   workflow <file>      for each of the repository's own GitHub workflows (.github/workflows/) that runs on a push to
#                        the default branch: what deploys the app when Stoda does not list the repository
#   until <seconds>      when a wait that starts now stops, for wait-seconds.sh: 15 minutes from now, a placeholder
#                        until dev deploys are measured
# or one `error <reason>` line: not-app (app-probe.sh doesn't answer `app`), git, not-github (origin isn't a github.com repo), github (no answer in 20 seconds, signed out, or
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

[[ "$("$scripts/app-probe.sh" | head -n 1)" == app ]] || fail not-app
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
# ls-remote runs the ssh command and the sign-in helper Git's settings name, so none may come from a file the
# container can write (git-guard.sh). .git itself is read-only in the container.
# shellcheck source=git-guard.sh source-path=SCRIPTDIR
source "$scripts/git-guard.sh"
[[ -z "$(gg_config_in_app)" ]] || fail git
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
# A workflow runs on a push to the default branch when its triggers name push and either name no branches or name the
# default one. Read as text, not run; a heuristic, since a workflow's YAML can say the same thing many ways.
# Every character but a letter, digit, - or _ is matched literally ([.] and so on): BSD sed has no portable escape.
default_re=
for (( i = 0; i < ${#default}; i++ )); do
  c=${default:i:1}
  case "$c" in
    [A-Za-z0-9_-]) default_re+=$c ;;
    *) default_re+="[$c]" ;;
  esac
done
for file in .github/workflows/*.yml .github/workflows/*.yaml; do
  [[ -f "$file" && ! -L "$file" ]] || continue
  grep -qE '^[[:space:]]*(on:[[:space:]]*(push|\[[^]]*push)|"?push"?:|-[[:space:]]*push[[:space:]]*$)' "$file" || continue
  if grep -qE '^[[:space:]]*branches:' "$file" && ! grep -qE "(^|[^A-Za-z0-9_./-])['\"]?${default_re}['\"]?([^A-Za-z0-9_./-]|$)" "$file"; then continue; fi
  echo "workflow $(printable "${file##*/}")"
done
echo "until $(( $(date +%s) + wait_limit ))"
