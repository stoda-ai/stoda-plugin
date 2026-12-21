#!/usr/bin/env bash
# Is this app ready to hand to Stoda? Runs the deploy checks and prints one row per check, in order:
#   <n> ok [<note>]
#   <n> fail <what is wrong and the one-line fix>
#   <n> skip <why it couldn't be checked>
# then `result passed`, or `result failed <n>...`. Never prints a .env value; names and places only.
#    1 health endpoint          src/app/api/health/route.ts answers {status: 'ok'}
#    2 no keys in the code      save's secret scan over every file git would save; a key only in an earlier
#                               checkpoint is a note for the admin, since replacing the key can't clear history
#    3 .env stays private       .env.example is saved, .env is git-ignored and no .env file is saved (one in an
#                               earlier checkpoint is a note, as in 2)
#    4 database schema          prisma/schema.prisma has at least one model
#    5 Dockerfile               present; a change since the first checkpoint is noted
#    6 no localhost             nothing under src/ points at this Mac
#    7 boot test                builds the production image and runs the app's scripts/boot-test.sh against it;
#                               takes minutes, and the test is cut off after 300s. The output, with .env secrets
#                               masked, is in .stoda/boot-test.log
#    8 own repo                 origin is a GitHub repo, not the shared template (config/stoda.md's template_repo)
#    9 saved                    save-preflight.sh says nothing is waiting to be saved or pushed
#   10 environment variables    env-inventory.sh finds nothing
#   11 names match              app.json and package.json have the same name
#   12 team access              always skipped: no team is named since the client profiles went (ADR-035 Story 5)
#   13 app answers              /api/health returns 200 on the running app
#   14 migrations               every schema change has a migration (app-compose.sh migrate-check)
# With check numbers, runs only those. A full run records deploy_check in .stoda/state.json as {at, passed, failed}:
# its time, whether nothing failed, and the failed check numbers. A partial run updates an earlier record's failed
# list for the checks it ran and sets rows_at; it never sets passed to true and records nothing without a full run.
# Usage: deploy-check.sh [n...]
set -uo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
# Tools' own messages can quote a URL with a token in it, or a .env line.
exec 2>/dev/null

config() { "$scripts/config-value.sh" "$1"; }
admin=$(config admin_contact)
template=$(config template_repo | tr '[:upper:]' '[:lower:]')
word='^[A-Za-z0-9._-]{1,100}$'

selected=()
if (( $# == 0 )); then
  selected=(1 2 3 4 5 6 7 8 9 10 11 12 13 14)
else
  for n in "$@"; do
    if [[ ! "$n" =~ ^([1-9]|1[0-4])$ ]]; then
      echo "usage: deploy-check.sh [n...]   (n: a check number from 1 to 14)"
      exit 2
    fi
    selected+=("$n")
  done
fi

ok() { echo "$current ok${1:+ $1}"; }
fail() { echo "$current fail $1"; failed+=("$current"); }
skip() { echo "$current skip $1"; }

in_repo() { [[ "$(git rev-parse --show-toplevel)" == "$(pwd -P)" ]]; }
not_repo() { fail "this folder isn't linked to GitHub: /stoda:doctor"; }

# The origin repo's lowercased <owner>/<repo>, when its characters are plain.
origin_slug() {
  local slug
  slug=$(repo_slug "$(git remote get-url origin)")
  slug_ok "$slug" && echo "$slug"
}

check_1() {
  local f=src/app/api/health/route.ts
  if [[ -f "$f" ]] && grep -qE "status:[[:space:]]*['\"]ok['\"]" < "$f"; then
    ok
  else
    fail "the health check ($f) is missing or changed: ask me to put back the template's version"
  fi
}

# Prints "<path> (<kind>)" for each file git would save now that holds a key or is a key file.
tree_secrets() {
  {
    git ls-files -z -co --exclude-standard | while IFS= read -r -d '' path; do
      if is_env_path "$path"; then continue; fi
      [[ "$path" != *[[:cntrl:]]* && -f "$path" && ! -L "$path" ]] || continue
      if (( $(wc -c < "$path") > 5242880 )) || ! grep -Iq . < "$path"; then continue; fi
      printf 'diff --git a/x b/x\n+++ b/%s\n@@\n' "$path"
      sed 's/^/+/' < "$path"
    done | secret_text_hits
    git ls-files -z -co --exclude-standard | secret_name_hits
  } | sort -u
}

# The same, for every line and file ever added in any checkpoint on any branch.
history_secrets() {
  {
    git -c core.quotePath=false log -p -m --no-renames --all -U0 --format= --no-ext-diff --no-color | secret_text_hits
    git log -m --no-renames --all --format= --name-only -z --diff-filter=A | secret_name_hits
  } | sort -u
}

check_2() {
  local now saved hits
  in_repo || { not_repo; return; }
  now=$(tree_secrets)
  # Every checkpoint, HEAD included, so a key only in an unsaved edit of a saved file doesn't count as saved.
  saved=$(history_secrets)
  if [[ -n "$now" ]]; then
    hits=$(joined ', ' "$(head -n 5 <<< "$now")")
    if [[ -n "$saved" ]]; then
      fail "a key is written into $hits: move it into .env with /stoda:add-secret; it is already saved, so tell $admin so the key can be replaced"
    else
      fail "a key is written into $hits: move it into .env with /stoda:add-secret"
    fi
  elif [[ -n "$saved" ]]; then
    ok "an earlier checkpoint holds a key, in $(joined ', ' "$(head -n 5 <<< "$saved")"): tell $admin so the key can be replaced"
  else
    ok
  fi
}

check_3() {
  in_repo || { not_repo; return; }
  local now saved
  now=$(git ls-files -z | env_paths | sort -u)
  saved=$(git log -m --no-renames --all --format= --name-only -z | env_paths | sort -u)
  if [[ -n "$now" ]]; then
    fail "$(joined ', ' "$(head -n 5 <<< "$now")") is saved, so your keys may be on GitHub: tell $admin, who will help you replace them"
  elif ! git ls-files --error-unmatch .env.example >/dev/null; then
    fail ".env.example isn't saved: ask me to create it, then /stoda:save"
  elif ! git check-ignore -q .env; then
    fail ".gitignore doesn't keep .env on this Mac: ask me to add .env, .env.* and !.env.example to it"
  elif [[ -n "$saved" ]]; then
    ok "$(joined ', ' "$(head -n 5 <<< "$saved")") was saved in an earlier checkpoint: tell $admin so the keys in it can be replaced"
  else
    ok
  fi
}

check_4() {
  if [[ ! -f prisma/schema.prisma ]]; then
    fail "prisma/schema.prisma is missing: ask $admin"
  elif grep -qE '^[[:space:]]*model[[:space:]]+[A-Za-z_]' < prisma/schema.prisma; then
    ok
  else
    fail "prisma/schema.prisma has no tables: add one with /stoda:db-model"
  fi
}

check_5() {
  local first
  if [[ ! -f Dockerfile ]]; then
    fail "the Dockerfile is missing: ask $admin"
    return
  fi
  first=$(git rev-list --max-parents=0 HEAD | tail -n 1)
  if [[ -n "$first" ]] && ! git diff --quiet "$first" -- Dockerfile; then
    ok "changed since your app was made; mention it to $admin"
  else
    ok
  fi
}

check_6() {
  local hits
  hits=$(grep -rnE --exclude-dir=generated 'localhost|127\.0\.0\.1' src \
    | awk '{ rest = $0; sub(/^[^:]*:[0-9]+:/, "", rest); if (rest !~ /^[ \t]*(\/\/|\/\*|\*)/) { match($0, /^[^:]*:[0-9]+/); print substr($0, 1, RLENGTH) } }' \
    | while IFS= read -r hit; do printable "$hit"; done | head -n 3)
  hits=$(joined ', ' "$hits")
  if [[ -z "$hits" ]]; then
    ok
  else
    fail "$hits point at this Mac (localhost), which won't exist once deployed: ask me to use an environment variable"
  fi
}

# Removes what an interrupted or finished boot test leaves behind: the unmasked output and the image.
boot_cleanup() {
  if [[ -n "${boot_raw-}" ]]; then rm -f "$boot_raw"; fi
  if [[ -n "${boot_tag-}" ]]; then docker image rm "$boot_tag" >/dev/null; fi
  boot_raw=''
  boot_tag=''
}

check_7() {
  local log=.stoda/boot-test.log masked status
  if [[ ! -f scripts/boot-test.sh ]]; then
    fail "scripts/boot-test.sh is missing, so the app can't be tested the way Stoda deploys it: ask $admin"
    return
  fi
  if ! docker info >/dev/null; then
    fail "OrbStack isn't running: open it, then check again"
    return
  fi
  # A log from an earlier run must not be read as this one's.
  if [[ -L .stoda || -L "$log" ]] || ! mkdir -p .stoda; then log=; else rm -f "$log"; fi
  # One tag per app folder, so two apps checked at once don't share an image.
  boot_tag=stoda-deploy-check-$(pwd -P | git hash-object --stdin | cut -c1-12)
  boot_raw=$(mktemp)
  trap boot_cleanup EXIT
  trap 'boot_cleanup; exit 130' INT TERM HUP
  SECONDS=0
  status=build
  if docker build -t "$boot_tag" . > "$boot_raw" 2>&1; then
    status=boot
    if bounded "${STODA_BOOT_LIMIT:-300}" sh scripts/boot-test.sh "$boot_tag" >> "$boot_raw" 2>&1; then status=ok; fi
  fi
  if [[ -n "$log" ]]; then
    masked=$(mktemp .stoda/boot-test.log.XXXXXX)
    mask_env < "$boot_raw" > "$masked"
    mv "$masked" "$log"
  fi
  boot_cleanup
  trap - EXIT INT TERM HUP
  case $status in
    ok) ok "built and passed in ${SECONDS}s" ;;
    build) fail "the production version of your app didn't build: ask me to read .stoda/boot-test.log" ;;
    boot) fail "the production version built but failed its boot test: ask me to read .stoda/boot-test.log" ;;
  esac
}

check_8() {
  local slug
  in_repo || { not_repo; return; }
  if ! git remote get-url origin >/dev/null; then
    fail "this folder isn't linked to a GitHub repo: /stoda:doctor"
  elif ! slug=$(origin_slug); then
    fail "this folder saves to an unusual address: ask $admin"
  elif [[ -n "$template" && "$slug" == "$template" ]]; then
    fail "this folder is the shared template, not your own app: make your own with /stoda:new-app"
  else
    ok "$slug"
  fi
}

check_9() {
  local out verdict guidance next
  out=$("$scripts/save-preflight.sh")
  if [[ "$out" == env-staged* ]]; then out=$(tail -n +3 <<< "$out"); fi
  verdict=$(head -n 1 <<< "$out")
  guidance=$(sed -n 2p <<< "$out")
  next=$(sed -n 's/^Next: //p' <<< "$out" | head -n 1)
  case $verdict in
    nothing) ok ;;
    "ok "*) fail "you have changes that aren't saved yet: run /stoda:save" ;;
    "unpushed "*) fail "you have saves that aren't on GitHub yet: run /stoda:save" ;;
    *)
      [[ -n "$guidance" ]] || guidance="The save check couldn't run."
      [[ -n "$next" ]] || next=/stoda:doctor
      fail "$guidance Then: $next"
      ;;
  esac
}

check_10() {
  local out parts=() list
  out=$("$scripts/env-inventory.sh")
  if [[ "$out" == error* ]]; then
    fail "there is no src folder to check"
    return
  fi
  list=$(joined ', ' "$(sed -n 's/^missing-example //p' <<< "$out")")
  [[ -z "$list" ]] || parts+=(".env.example has no line for $list: I can add the missing lines")
  list=$(joined ', ' "$(sed -n 's/^empty //p' <<< "$out")")
  [[ -z "$list" ]] || parts+=(".env has no value for $list: add it with /stoda:add-secret")
  list=$(joined ', ' "$(sed -n 's/^invalid //p' <<< "$out")")
  [[ -z "$list" ]] || parts+=("Docker can't read the .env line for $list: fix it with /stoda:add-secret")
  list=$(joined ', ' "$(sed -n 's/^in-compose //p' <<< "$out")")
  [[ -z "$list" ]] || parts+=("$list is written into docker-compose.yml, which is saved to GitHub: ask me to move it into .env with /stoda:add-secret, and tell $admin so the key can be replaced")
  list=$(joined ', ' "$(sed -n 's/^public //p' <<< "$out")")
  [[ -z "$list" ]] || parts+=("$list is fixed into the page when the app is built, so the value Stoda sets when it deploys never reaches it, and every visitor can read it: ask me to read it in server code under a name without NEXT_PUBLIC_")
  list=$(joined ', ' "$(sed -n 's/^untrimmed //p' <<< "$out" | head -n 3)")
  [[ -z "$list" ]] || parts+=("a key is read without .trim() ($list): if the key is required, ask me to throw an error when it's missing; if it's optional, ask me to read it with .trim()")
  if (( ${#parts[@]} > 0 )); then
    fail "$(joined '; ' "$(printf '%s\n' "${parts[@]}")")"
    return
  fi
  list=$(joined ', ' "$(sed -n 's/^dynamic //p' <<< "$out" | head -n 3)")
  if [[ -n "$list" ]]; then ok "process.env is read by a computed name at $list; check those by hand"; else ok; fi
}

check_11() {
  local app pkg slug
  app=$(jq -r '.name // ""' < app.json) || app=
  pkg=$(jq -r '.name // ""' < package.json) || pkg=
  [[ "$app" =~ $word ]] || app="(none)"
  [[ "$pkg" =~ $word ]] || pkg="(none)"
  if [[ "$app" == "$pkg" && "$app" != "(none)" ]]; then
    ok "$app"
  else
    if in_repo && slug=$(origin_slug) && app_repo "${slug#*/}"; then
      fail "app.json says $app but package.json says $pkg: I can set both to your repo's name, ${slug#*/}"
    else
      fail "app.json says $app but package.json says $pkg: fix check 8 first"
    fi
  fi
}

check_12() {
  if ! command -v gh >/dev/null || ! gh auth status >/dev/null; then
    skip "GitHub isn't signed in on this Mac (/stoda:setup), so team access wasn't checked"
    return
  fi
  # No team is named since the client profiles went (ADR-035 Story 5), so team access isn't checked.
  skip "the GitHub team isn't configured; ask $admin"
}

check_13() {
  local out
  out=$("$scripts/check-url.sh" /api/health)
  case $out in
    "ok 200") ok ;;
    "fail refused") fail "the app isn't running: start it with /stoda:start, then check again" ;;
    "fail no-answer") fail "the app didn't answer within a minute: see what went wrong with /stoda:logs" ;;
    *) fail "the app answered /api/health with ${out#fail }: see what went wrong with /stoda:logs" ;;
  esac
}

check_14() {
  local out
  if ! docker info >/dev/null; then
    fail "OrbStack isn't running: open it, then check again"
    return
  fi
  out=$("$scripts/app-compose.sh" migrate-check | head -n 1)
  case $out in
    ok) ok ;;
    missing) fail "a change in prisma/schema.prisma has no migration: ask me to make one with /stoda:db-model" ;;
    no-migrations) fail "prisma/migrations is missing: ask $admin" ;;
    not-running) fail "the app isn't running: start it with /stoda:start, then check again" ;;
    env-unreadable) fail "Docker can't read .env: fix it with /stoda:add-secret" ;;
    "error docker-unavailable") fail "OrbStack isn't running: open it, then check again" ;;
    *) fail "the migration check couldn't run: /stoda:restart, then run the check again; if it still fails, ask $admin" ;;
  esac
}

failed=()
for current in "${selected[@]}"; do
  case $current in
    1) check_1 ;; 2) check_2 ;; 3) check_3 ;; 4) check_4 ;; 5) check_5 ;; 6) check_6 ;; 7) check_7 ;;
    8) check_8 ;; 9) check_9 ;; 10) check_10 ;; 11) check_11 ;; 12) check_12 ;; 13) check_13 ;; 14) check_14 ;;
  esac
done

if (( ${#failed[@]} == 0 )); then echo "result passed"; else echo "result failed ${failed[*]}"; fi

# A full run replaces the record; a partial one updates the failed list of an earlier full run's record.
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
ran=$(joined ' ' "$(printf '%s\n' "${selected[@]}")")
new_failed=${failed[*]-}
if (( $# == 0 )); then
  record=$(jq -cn --arg at "$now" --arg failed "$new_failed" '
    ($failed | split(" ") | map(select(. != "") | tonumber)) as $f | {at: $at, passed: ($f == []), failed: $f}')
  "$scripts/app-state.sh" set-json deploy_check "$record" >/dev/null
elif [[ -f .stoda/state.json ]] && record=$(jq -ce --arg now "$now" --arg ran "$ran" --arg failed "$new_failed" '
    .deploy_check | select(type == "object" and (.at | type) == "string" and (.failed | type) == "array")
    | ($ran | split(" ") | map(tonumber)) as $ran
    | ($failed | split(" ") | map(select(. != "") | tonumber)) as $new
    | .failed = ((.failed | map(select(type == "number")) - $ran) + $new | unique)
    | .passed = (.passed == true and .failed == []) | .rows_at = $now' < .stoda/state.json); then
  "$scripts/app-state.sh" set-json deploy_check "$record" >/dev/null
fi
exit 0
