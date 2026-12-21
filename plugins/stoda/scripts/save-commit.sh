#!/usr/bin/env bash
# Commits everything with the given message and pushes the current branch to origin. Never force-pushes,
# never creates a branch or pull request.
# Runs save-preflight.sh first: on any verdict but ok or unpushed it prints the preflight's output and exits 3
# (0 for nothing). Otherwise it ends with one of:
#   pushed <short sha> <url>        the commit page on GitHub, or the remote's URL when it isn't GitHub; then
#                                   `commit <full sha>`, `branch <name>` and, for a github.com origin, `repo <owner>/<name>`:
#                                   what GitHub confirmed it received
#   nothing                         GitHub already had this commit ("up to date"): nothing was sent; then a line to
#                                   relay and a Next: line; exit 0
#   commit-failed <reason>          then a line to relay and a Next: line; exit 1
#   push-failed <reason>            behind, auth, network (also a push cut off after 120 s), other or unconfirmed;
#                                   then the same; exit 1
#   error <reason>                  bad-message, env-staged or git; then the same; exit 2 (6 for git)
# The message is checked only when there is something to commit: one line, at most 72 characters, no control
# or text-direction characters.
# Usage: save-commit.sh [message]
set -Eeuo pipefail
message=${1-}
# Moves to the app's top folder first, so every git command below runs in the app's own repository.
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C GIT_TERMINAL_PROMPT=0
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
# Git's own messages can quote a URL with a token in it; the verdicts say everything the user needs.
exec 2>/dev/null
trap 'echo "error git"; echo "Something in git stopped the save; nothing was pushed."; echo "Next: /stoda:doctor"; exit 6' ERR
# A host-key or passphrase prompt would hang the push with nobody to answer it.
if [[ -z "${GIT_SSH_COMMAND-}" ]] && ! git config core.sshCommand >/dev/null; then
  export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
fi

admin=$("$scripts/config-value.sh" admin_contact)
channel=$("$scripts/config-value.sh" support_channel)

fail() {
  echo "$2"
  echo "$3"
  echo "Next: $4"
  exit "$1"
}

# Every app saves straight to its branch: the pull-request workflow went with the client profiles (ADR-035 Story 5).
preflight=$("$scripts/save-preflight.sh")
if [[ "$preflight" == env-staged* ]]; then verdict=$(sed -n 3p <<< "$preflight"); else verdict=${preflight%%$'\n'*}; fi
case ${verdict%% *} in
  ok | unpushed) if [[ "$preflight" == env-staged* ]]; then head -n 2 <<< "$preflight"; fi ;;
  nothing) echo "$preflight"; exit 0 ;;
  *) echo "$preflight"; exit 3 ;;
esac
cd "$(git rev-parse --show-toplevel)"
# Every git command below runs with Git's filters and textconvs switched off (git-guard.sh), so none runs a program
# of this computer's on files the container wrote. The preflight refused a Git setting from a file in the app's
# folder; this closes the gap since.
# shellcheck source=git-guard.sh source-path=SCRIPTDIR
source "$scripts/git-guard.sh"
if ! gg_quiet_init || [[ -n "$(gg_config_in_app)" ]]; then
  fail 6 "error git" "Something in git stopped the save; nothing was pushed." "/stoda:doctor"
fi
git() { command git ${gg_quiet[@]+"${gg_quiet[@]}"} "$@"; }
if [[ ${verdict%% *} == ok ]]; then
  trimmed=$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<< "$message")
  # Characters, not bytes: UTF-8 continuation bytes are not counted.
  chars=$(printf %s "$trimmed" | tr -d '\200-\277' | wc -c)
  if [[ -z "$trimmed" || "$message" == *[[:cntrl:]]* ]] || (( chars > 72 )) \
    || grep -qE $'\xe2\x80[\xaa-\xae]|\xe2\x81[\xa6-\xa9]' <<< "$message"; then
    fail 2 "error bad-message" "I couldn't write a short enough description for this save. Nothing was saved." "/stoda:ship"
  fi

  git add -A
  base=$(diff_base)
  # The preflight ran moments ago; this re-check closes the gap and fails closed.
  if [[ -n "$(git diff --cached --name-only -z --diff-filter=d "$base" | env_paths)" ]]; then
    if [[ "$base" == HEAD ]]; then git reset -q; else git rm -r -q --cached .; fi
    fail 2 "error env-staged" "A .env file was about to be saved, so I stopped. Nothing was saved or sent to GitHub." \
      "/stoda:ship"
  fi

  # Hooks are off for a hook planted before the run path made .git read-only in the dev container: code running
  # there could otherwise have left a .git/hooks script that runs here, on this computer.
  if ! out=$(git -c core.hooksPath=/dev/null commit -q -F - <<< "$trimmed" 2>&1); then
    if grep -qiE 'tell me who you are|user\.(name|email)' <<< "$out"; then
      fail 1 "commit-failed identity" "Git doesn't know your name and email yet, so it can't save." "/stoda:setup"
    fi
    fail 1 "commit-failed other" "Git couldn't save this checkpoint. Nothing was sent to GitHub. Ask $admin in $channel for help." \
      "/stoda:doctor"
  fi
fi

branch=$(git symbolic-ref --short HEAD)
sha=$(git rev-parse HEAD)
kept="Your work is saved on this Mac as a checkpoint; it just isn't on GitHub yet."
# git signs in to GitHub through gh's credential helper. setup's sign-in no longer sets it up, and a Mac signed in to
# gh some other way never had it, so it is set up before every push (it only writes git's global config).
if command -v gh >/dev/null; then gh auth setup-git --hostname github.com >/dev/null 2>&1 || true; fi
# A push that hangs (a stalled network) is cut off and reads as a network failure. Its output goes to a file, not a
# pipe: a helper git started (ssh, git-remote-https) would hold a pipe open after the push itself is killed.
rc=0
log=$(mktemp)
bounded "${STODA_PUSH_LIMIT:-120}" git -c core.hooksPath=/dev/null push --porcelain -u origin HEAD </dev/null >"$log" 2>&1 || rc=$?
out=$(cat "$log")
rm -f "$log"
if (( rc != 0 )); then
  if (( rc == 124 )); then
    fail 1 "push-failed network" "This Mac couldn't reach GitHub. Check the internet connection and ship again. $kept" "/stoda:ship"
  elif grep -qE 'fetch first|non-fast-forward|\[rejected\]' <<< "$out"; then
    fail 1 "push-failed behind" "Someone else saved changes to GitHub since your last save, so I didn't overwrite them. $kept" \
      "ask me to bring their changes in, then save again"
  elif grep -qiE 'authentication|permission denied|could not read username|403|repository not found|terminal prompts disabled|host key verification failed' <<< "$out"; then
    fail 1 "push-failed auth" "GitHub didn't let this Mac save to your repo: you may be signed out, or your account can't write to it. $kept" \
      "/stoda:doctor"
  elif grep -qiE 'could not resolve host|unable to access|connection (refused|timed out)|network' <<< "$out"; then
    fail 1 "push-failed network" "This Mac couldn't reach GitHub. Check the internet connection and ship again. $kept" "/stoda:ship"
  fi
  fail 1 "push-failed other" "GitHub didn't take the save. $kept Ask $admin in $channel for help." "/stoda:doctor"
fi

# Git's porcelain line for the branch says whether GitHub's ref moved: `=` is "up to date" (GitHub already had this
# commit, so nothing new was sent and no deploy starts), ` ` a fast-forward, `*` a new branch. Anything else, or no
# line, is not a confirmed update.
flag=$(awk -F'\t' -v want="refs/heads/$branch" \
  'NF >= 3 { n = index($2, ":"); if (n && substr($2, n + 1) == want) { print substr($1, 1, 1); exit } }' <<< "$out")
if [[ "$flag" == "=" ]]; then
  echo nothing
  echo "There's nothing new to send: everything is already on GitHub."
  echo "Next: tell me what to build or change next"
  exit 0
fi
remote=$(git ls-remote origin "refs/heads/$branch" | cut -f1) || remote=
if [[ "$flag" != [\ \*] || "$remote" != "$sha" ]]; then
  fail 1 "push-failed unconfirmed" "I sent your save but couldn't confirm it arrived; it may not be on GitHub yet." "/stoda:status"
fi

origin_url=$(git remote get-url --push origin)
echo "pushed $(git rev-parse --short "$sha") $(commit_url "$origin_url" "$sha")"
# What was pushed, as GitHub confirmed it: ship watches exactly this commit of this repository and branch.
echo "commit $sha"
echo "branch $branch"
repo=$(github_slug "$(git config --get remote.origin.url || true)")
[[ -n "$repo" ]] || repo=$(github_slug "$origin_url")
if [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then echo "repo $repo"; fi
exit 0
