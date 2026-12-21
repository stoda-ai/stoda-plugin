#!/usr/bin/env bash
# What Stoda's admin needs to classify the app for deployment (the template's DEPLOYMENT.md § 1), as names and places
# only, never a value. One line per finding, in this order, with `<category> none` when a category has nothing:
#   database model <Name>               a model in prisma/schema.prisma
#   database extension <name>           a Postgres extension a migration creates (CREATE EXTENSION)
#   job scripts/<path>                  a file git tracks under scripts/ other than the template's boot-test.sh, and
#                                       not under a dot-folder or a dotfile
#   job npm <name>                      a package.json script the template doesn't have
#   webhook <address> (<why>)           a best guess at an API route a third party calls: its address says webhook
#                                       or hook, or its code reads a signature header
#   service env <NAME>                  a process.env name the code reads (env-inventory.sh names) that the
#                                       template doesn't
#   service package <name>              a package.json dependency the template doesn't have
#   file-read <file>:<line>             fs.read*, readFile, readdir or process.cwd() under src/ (not src/generated/)
# These names come from the app. One that isn't a plain name (npm's name rules for a package; otherwise letters,
# digits and . _ : @ ( ) [ ] / -, at most 80 characters) is counted instead, as `<category> <n> other`.
# Usage: ship-inventory.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
exec 2>/dev/null

# The template's own (template_version 1).
template_scripts='build db:migrate:deploy dev migrate postinstall seed start typecheck'
template_deps='@prisma/adapter-pg @prisma/client dotenv next pg react react-dom'
template_env='AUTH_DEV_BYPASS DATABASE_SSL DATABASE_URL DEV_USER_EMAIL DIRECT_URL'

code_files() {
  [[ -d src ]] || return 0
  find src -path src/generated -prune -o -type f \
    \( -name '*.ts' -o -name '*.tsx' -o -name '*.js' -o -name '*.jsx' -o -name '*.mjs' -o -name '*.cjs' \) -print0 \
    | sort -z
}

safe_re='^[][A-Za-z0-9._:@()/-]{1,80}$'
npm_re='^(@[a-z0-9~-][a-z0-9._~-]*/)?[a-z0-9~-][a-z0-9._~-]*$'
extension_re='^[A-Za-z0-9_.(), -]{1,80}$'

# Prints "<category> <text>" when $2 matches regex $3, else "other".
item() {
  if [[ "$2" =~ $3 && ${#2} -le 214 ]]; then echo "$1 $2"; else echo other; fi
}

# Prints stdin's items, then "<category> <n> other" for the n `other` lines, or "<category> none" when there were
# no lines at all.
collect() {
  local lines others
  lines=$(cat)
  if [[ -z "$lines" ]]; then
    echo "$1 none"
    return
  fi
  grep -vx other <<< "$lines" || true
  others=$(grep -cx other <<< "$lines" || true)
  if (( others > 0 )); then echo "$1 $others other"; fi
}

not_in() { [[ " $1 " != *" $2 "* ]]; }

# The address a route file answers: src/app/api/x/route.ts is /api/x, a (group) folder adds nothing, and
# src/pages/api/x/index.ts is /api/x.
route_address() {
  local path=$1
  if [[ "$path" == src/app/* ]]; then
    path=${path#src/app}
    path=${path%/route.*}
    path=$(sed -E 's#/\([^/]*\)##g' <<< "$path")
  else
    path=${path#src/pages}
    path=${path%.*}
    path=${path%/index}
  fi
  echo "${path:-/}"
}

{
  if [[ -f prisma/schema.prisma ]]; then
    sed -nE 's/^[[:space:]]*model[[:space:]]+([A-Za-z_][A-Za-z0-9_]*).*/database model \1/p' < prisma/schema.prisma
    grep -sohiE 'create extension +(if not exists +)?"?[A-Za-z0-9_-]+' prisma/migrations/*/migration.sql | sed -E 's/.*[ "]//' \
      | sort -u | while IFS= read -r name; do item 'database extension' "$name" "$extension_re"; done || true
  fi
} | collect database

{
  git ls-files -z -- scripts | sort -z | while IFS= read -r -d '' path; do
    if [[ "$path" == scripts/boot-test.sh || "/$path" == */.* ]]; then continue; fi
    item job "$path" "$safe_re"
  done || true
  if [[ -f package.json ]]; then
    jq -r '(.scripts // {}) | keys[] | gsub("\n"; "\u0001")' < package.json | while IFS= read -r name; do
      if not_in "$template_scripts" "$name"; then item 'job npm' "$name" "$safe_re"; fi
    done || true
  fi
} | collect job

signature='header.*signature|signature.*header|stripe-signature|x-hub-signature|x-slack-signature|svix-signature|constructEvent'
{
  code_files | while IFS= read -r -d '' path; do
    [[ "$path" =~ ^src/app/.*/route\.[a-z]+$ || "$path" == src/pages/api/* ]] || continue
    address=$(route_address "$path")
    why=()
    if grep -qiE '(^|/)hooks?(/|$)|webhook' <<< "$address"; then why+=("its address says webhook"); fi
    if grep -qiE "$signature" < "$path"; then why+=("it reads a signature header"); fi
    (( ${#why[@]} > 0 )) || continue
    if [[ "$address" =~ $safe_re ]]; then
      echo "webhook $address ($(joined ' and ' "$(printf '%s\n' "${why[@]}")"))"
    else
      echo other
    fi
  done
} | collect webhook

{
  if [[ -d src ]]; then
    "$scripts/env-inventory.sh" names | while IFS= read -r name; do
      if [[ -n "$name" ]] && not_in "$template_env" "$name"; then echo "service env $name"; fi
    done || true
  fi
  if [[ -f package.json ]]; then
    jq -r '(.dependencies // {}) | keys[] | gsub("\n"; "\u0001")' < package.json | while IFS= read -r name; do
      if not_in "$template_deps" "$name"; then item 'service package' "$name" "$npm_re"; fi
    done || true
  fi
} | collect service

{
  code_files | while IFS= read -r -d '' path; do
    if [[ ! "$path" =~ $safe_re ]]; then shown=; else shown=$path; fi
    awk '
      /^[ \t]*(\/\/|\/\*|\*)/ { next }
      /(^|[^A-Za-z0-9_$])(fs\.(promises\.)?read[A-Za-z]*|readFile(Sync)?|readdir(Sync)?)[ \t]*\(|process\.cwd\(\)/ { print FNR }
    ' < "$path" | while IFS= read -r line; do
      if [[ -n "$shown" ]]; then echo "file-read $shown:$line"; else echo other; fi
    done
  done
} | collect file-read
