#!/usr/bin/env bash
# Can this app folder be saved and pushed? Read-only, except that it unstages any added or changed .env file.
# When it unstaged something it first prints "env-staged <names>" and a line to relay. Then one verdict line:
#   ok <n>          n files to commit, then "<n> file(s) changed (+a -d)" and one "<path> +a -d" line per file
#   unpushed <n>    nothing to commit, n commits not on GitHub yet
#   nothing         nothing to commit, nothing to push
# Every other verdict refuses, and is followed by the lines the skill relays word for word, ending in Next::
#   no-repo, busy, detached, no-remote, template-remote, remote-mismatch, branch-mismatch, env-tracked,
#   env-in-history, too-big, nested-repo, env-not-ignored, secret-in-files, error git, and outside an app folder the
#   app probe's own verdict (no-app, nested-repo, error)
# In a template app (ADR-035) it first runs template-check.sh save, the host-execution rule's check:
#   template-refused   something only removing it settles (the check's lines follow)
#   template-confirm   an AGENTS.md or .gitignore change the builder may accept with template-check.sh accept
# Counts come from what `git add -A` would stage, so they match what save-commit.sh commits. Nothing is
# fetched: "unpushed" is measured against the last known state of origin.
# Usage: save-preflight.sh
set -Eeuo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
probe=$("${BASH_SOURCE[0]%/*}/app-probe.sh" --template)
[[ "$probe" == "app "* || "$probe" == template ]] || { printf '%s\n' "$probe"; exit 0; }

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
if [[ "$probe" == template ]]; then
  check=$("$scripts/template-check.sh" save) || check=
  case "${check%%$'\n'*}" in
    ok) ;;
    confirm) printf 'template-confirm\n%s\n' "${check#*$'\n'}"; exit 0 ;;
    refused) printf 'template-refused\n%s\n' "${check#*$'\n'}"; exit 0 ;;
    *)
      echo "template-refused"
      echo "I couldn't check your app's folder before saving, so nothing was saved."
      echo "Next: /stoda:doctor"
      exit 0
      ;;
  esac
  # Every git command below runs with Git's filters and textconvs switched off (template-lib.sh), so none
  # runs a program of this computer's on files the container wrote (ADR-035 Decision 9).
  # shellcheck source=template-lib.sh source-path=SCRIPTDIR
  source "$scripts/template-lib.sh"
  if ! tl_git_quiet_init; then
    echo "template-refused"
    echo "Git's settings on this computer name a filter I can't switch off for this save, so nothing was saved."
    echo "Next: /stoda:doctor"
    exit 0
  fi
  git() { command git ${tl_git_quiet[@]+"${tl_git_quiet[@]}"} "$@"; }
fi
# Git's own messages can quote a URL with a token in it; the verdicts say everything the user needs.
exec 2>/dev/null
trap 'echo "error git"; echo "Something in git stopped the save; nothing was pushed."; echo "Next: /stoda:doctor"; exit 6' ERR

big=52428800
admin=$("$scripts/config-value.sh" admin_contact)
channel=$("$scripts/config-value.sh" support_channel)

refuse() {
  echo "$1"
  echo "$2"
  echo "Next: $3"
  exit 0
}

# "<name> was" for one line in $1, "These files (<names>) were" for several.
subject() {
  if [[ "$1" == *$'\n'* ]]; then echo "These files ($(joined ', ' "$1")) were"; else echo "$1 was"; fi
}

top=$(git rev-parse --show-toplevel) \
  || refuse no-repo "This folder isn't set up to save to GitHub yet." "/stoda:doctor"
cd "$top"

for marker in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
  if [[ -e "$(git rev-parse --git-path "$marker")" ]]; then
    refuse busy "Git is in the middle of combining two versions of your work, so I can't save right now." \
      "ask me to finish combining them (or to cancel it), then save again"
  fi
done

git symbolic-ref -q HEAD >/dev/null \
  || refuse detached "This folder is showing an older checkpoint rather than your latest work, so a save would have nowhere to go." \
    "ask me to go back to your latest work, then save again"
branch=$(git symbolic-ref --short HEAD)

fetch_urls=$(git remote get-url --all origin) \
  || refuse no-remote "This folder isn't linked to a GitHub repo, so there's nowhere to save it to." "/stoda:doctor"
push_urls=$(git remote get-url --push --all origin)

template=$("$scripts/config-value.sh" template_repo | tr '[:upper:]' '[:lower:]')
fetch_slugs=$(while IFS= read -r url; do repo_slug "$url"; done <<< "$fetch_urls" | sort -u)
push_slugs=$(while IFS= read -r url; do repo_slug "$url"; done <<< "$push_urls" | sort -u)
if [[ -n "$template" ]] && grep -qxF "$template" <<< "$fetch_slugs"$'\n'"$push_slugs"; then
  refuse template-remote "This folder is the shared template everyone starts from, not your own app, so I won't save into it. Make your own app with /stoda:new-app; to bring work from here across, ask $admin." \
    "/stoda:new-app"
fi
if [[ "$fetch_slugs" != "$push_slugs" ]]; then
  refuse remote-mismatch "This folder reads from one GitHub repo but would save to another, so I won't save until that's sorted out. Ask $admin in $channel to look at it." \
    "ask $admin before saving again"
fi

if upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}') && [[ "$upstream" != "origin/$branch" ]]; then
  refuse branch-mismatch "This copy of your work is linked to a different place on GitHub than its own name, so a save could land in the wrong spot. Ask $admin in $channel to look at it." \
    "ask $admin before saving again"
fi

# range: the commits a push would send; empty before the first commit. Its scans use -m, since a merge's own
# patch (a conflict resolution) is otherwise left out, and --no-renames, so a rename into .env counts as added.
base=$(diff_base)
range=
if [[ "$base" == HEAD ]]; then
  if pushed=$(git rev-parse -q --verify "refs/remotes/origin/$branch"); then range=$pushed..HEAD; else range=HEAD; fi
fi

staged=$(git diff --cached --name-only -z --diff-filter=d "$base" | env_paths)
if [[ -n "$staged" ]]; then
  while IFS= read -r path; do
    if [[ "$base" == HEAD ]]; then git reset -q -- "$path"; else git rm -q --cached -- "$path"; fi
  done <<< "$staged"
  echo "env-staged $(joined ' ' "$staged")"
  echo "I took $(joined ', ' "$staged") out of this save: it holds your keys and stays on this Mac, never on GitHub."
fi

if [[ -n "$range" ]]; then
  tracked=$(git ls-tree -r -z --name-only HEAD | env_paths)
  if [[ -n "$tracked" ]]; then
    refuse env-tracked "$(subject "$tracked") saved in an earlier checkpoint, so your keys may already be on GitHub. Don't save again yet: tell $admin in $channel, who will take it out and help you replace the keys." \
      "tell $admin before saving again"
  fi
  history=$(git log -m --no-renames --format= --name-only -z --diff-filter=A "$range" | env_paths | sort -u)
  if [[ -n "$history" ]]; then
    refuse env-in-history "$(subject "$history") saved in an earlier checkpoint that isn't on GitHub yet, so saving now would send your keys with it. Don't save again yet: tell $admin in $channel, who will take it out." \
      "tell $admin before saving again"
  fi
fi

too_big() {
  refuse too-big "Something that shouldn't be saved is about to be: $1. Your app's .gitignore should keep it on this Mac." \
    "ask me to fix .gitignore, then save again"
}
generated='(^|/)(node_modules|\.next|\.stoda)(/|$)'
# --directory names an untracked folder without reading it, so a missing node_modules rule stops here unhashed.
# sed, not head: head exits early, and under pipefail that would turn this refusal into `error git`.
untracked=$(git ls-files -z --others --exclude-standard --directory | printable_paths | { grep -E "$generated" || true; } | sed -n 1,3p)
[[ -z "$untracked" ]] || too_big "$(joined ', ' "$untracked")"

# What `git add -A` would stage, built in a throwaway index so the real one is untouched.
index=$(mktemp)
trap 'rm -f "$index"' EXIT
real_index=$(git rev-parse --git-path index)
if [[ -f "$real_index" ]]; then cp "$real_index" "$index"; else rm -f "$index"; fi
GIT_INDEX_FILE=$index git add -A
staged_diff() {
  GIT_INDEX_FILE=$index git -c core.quotePath=false diff --cached --no-renames --no-ext-diff --no-color "$@" "$base"
}

exposed=$(GIT_INDEX_FILE=$index git ls-files -z | env_paths)
if [[ -n "$exposed" ]]; then
  refuse env-not-ignored "$(subject "$exposed") about to be saved to GitHub, and .env files hold your keys. Your app's .gitignore is missing the lines that keep it on this Mac: .env, .env.* and !.env.example." \
    "ask me to add those lines to .gitignore, then save again"
fi

generated_staged=$(staged_diff --name-only --diff-filter=d | { grep -E "$generated" || true; } | sed -n 1,3p)
[[ -z "$generated_staged" ]] || too_big "$(joined ', ' "$generated_staged")"
nested=$(staged_diff --raw --diff-filter=d | awk -F'\t' '{ split($1, m, " ") } m[2] == "160000" { print $2 }' | sed -n 1,3p)
[[ -z "$nested" ]] || refuse nested-repo "$(joined ', ' "$nested") has its own .git folder, so Git can't save what's in it. Remove that .git folder (or unzip a fresh copy), then save again." \
  "save again once that .git folder is gone"
large=$(staged_diff --raw --no-abbrev --diff-filter=d | awk -F'\t' '{ split($1, m, " "); print m[4] " " $2 }' \
  | while read -r blob path; do
    size=$(git cat-file -s "$blob")
    if (( size > big )); then echo "$path ($(( size / 1048576 )) MB)"; fi
  done | sed -n 1,3p)
[[ -z "$large" ]] || too_big "$(joined ', ' "$large")"

secrets=$(
  {
    staged_diff -U0 --diff-filter=d | secret_text_hits
    staged_diff --name-only -z --diff-filter=AM | secret_name_hits
    if [[ -n "$range" ]]; then
      git -c core.quotePath=false log -p -m --no-renames -U0 --format= --no-ext-diff --no-color "$range" | secret_text_hits
      git log -m --no-renames --format= --name-only -z --diff-filter=A "$range" | secret_name_hits
    fi
  } | sort -u
)
if [[ -n "$secrets" ]]; then
  refuse secret-in-files "This save would put a key or password on GitHub, in $(joined ', ' "$secrets"). Keys belong in .env, which stays on this Mac." \
    "ask me to move that key into .env with /stoda:add-secret, then save again; if this same message comes back, tell $admin before saving again"
fi

numstat=$(staged_diff --numstat)
if [[ -n "$numstat" ]]; then
  awk -F'\t' '
    { n++; if ($1 == "-") { line[n] = $3 " (binary)" } else { a += $1; d += $2; line[n] = $3 " +" $1 " -" $2 } }
    END {
      print "ok " n
      print n (n == 1 ? " file" : " files") " changed (+" a " -" d ")"
      for (i = 1; i <= n && i <= 30; i++) print line[i]
      if (n > 30) print "and " n - 30 " more"
    }
  ' <<< "$numstat"
  exit 0
fi

ahead=0
[[ -z "$range" ]] || ahead=$(git rev-list --count "$range")
if (( ahead > 0 )); then
  echo "unpushed $ahead"
else
  echo nothing
  echo "There's nothing new to save: everything is already on GitHub."
  echo "Next: tell me what to build or change next"
fi
