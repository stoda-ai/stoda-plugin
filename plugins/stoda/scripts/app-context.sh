#!/usr/bin/env bash
# What the code-writing skills (add-page, build, db-model, import-prototype, add-secret) know about the app: its layout
# and framework, read from its files, never from where the app came from. The only place framework knowledge lives in
# the harness besides those skills' prose. Exits 0 for each verb, so a skill can inject it with `!`.
#   facts (or no argument)   one `key value` line per fact, in this order:
#     framework  next | sveltekit | vite | other       from package.json's dependencies and devDependencies
#     router     app | src/app | pages | src/pages | src/routes | none
#                where pages and routes live: Next's App Router (app/ wins over src/app, as Next decides), Next's
#                Pages Router, SvelteKit's src/routes; none for a Vite app (its routes live in code) or anything else
#     viewer     lib/viewer.ts | src/lib/viewer.ts (the helper that reads the signed-in viewer, .js too), else header
#                when the app's code reads X-Stoda-Viewer-Email or Cf-Access-Authenticated-User-Email itself, else none
#     orm        prisma | drizzle | none
#     db_client  the file that creates the app's database client (lib/db.ts, src/lib/prisma.ts,
#                src/lib/server/prisma.ts, ...), or none
#     database   Aegis's own verdict (scripts/contract/detect_database.sh): needed | not_needed |
#                indeterminate [reason]
#     boot       yes when package.json has a "stoda:boot" script, else no
#   rules    the app's rules file: .claude/CLAUDE.md, else CLAUDE.md, else AGENTS.md; cut at 40 KB with a marker line,
#            lines starting --- indented; or "missing"
#   pages    each page and API route as its address (/products, /api/health), one per line, read from the router's
#            folder; or "none". An address with a character outside a small safe set is left out, since a folder name
#            lands in the model's context
#   models   the Prisma model names (prisma/schema.prisma, or every .prisma file in prisma/schema/), space-separated,
#            or "none"
# The app's container can write the app's folder, so nothing here follows a link: find never does, a folder read must
# be a real folder inside the app, and a schema or rules file is opened without following a link and only when it has
# one link. Model names are masked like any relayed output (save-lib.sh's mask_env).
# Usage: app-context.sh [facts] | rules | pages | models
set -euo pipefail
export LC_ALL=C
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "$scripts/app-root.sh"

# Is $1 a real folder in the app's own folder, not a link and not leading elsewhere?
real_dir() {
  [[ ! -L "$1" && -d "$1" && "$(cd "$1" && pwd -P)" == "$(pwd -P)/$1" ]]
}

# Is $1 a regular file (not a link) whose folder is a real folder in the app?
real_file() {
  local dir=${1%/*}
  [[ "$dir" == "$1" ]] || real_dir "$dir" || return 1
  [[ ! -L "$1" && -f "$1" ]]
}

# Does package.json name package $1 in dependencies or devDependencies?
has_dep() {
  jq -e --arg p "$1" '((.dependencies // {}) | has($p)) or ((.devDependencies // {}) | has($p))' package.json \
    >/dev/null 2>&1
}

framework() {
  if [[ ! -f package.json || -L package.json ]]; then echo other
  elif has_dep next; then echo next
  elif has_dep @sveltejs/kit; then echo sveltekit
  elif has_dep vite; then echo vite
  else echo other; fi
}

router() {
  case $1 in
    next)
      local dir
      for dir in app src/app pages src/pages; do
        if real_dir "$dir"; then echo "$dir"; return; fi
      done
      ;;
    sveltekit) if real_dir src/routes; then echo src/routes; return; fi ;;
  esac
  echo none
}

viewer() {
  local file dirs=() dir
  for file in lib/viewer.ts src/lib/viewer.ts lib/viewer.js src/lib/viewer.js; do
    if real_file "$file"; then echo "$file"; return; fi
  done
  for dir in app src lib pages components; do
    if real_dir "$dir"; then dirs+=("$dir"); fi
  done
  # grep -r follows no link it finds while walking.
  if (( ${#dirs[@]} > 0 )) && grep -rqiIE --exclude-dir=node_modules --exclude-dir=generated \
    'x-stoda-viewer-email|cf-access-authenticated-user-email' "${dirs[@]}" 2>/dev/null; then
    echo header
    return
  fi
  echo none
}

orm() {
  if real_file prisma/schema.prisma || real_dir prisma/schema || has_dep prisma || has_dep @prisma/client; then
    echo prisma
  elif has_dep drizzle-orm; then echo drizzle
  else echo none; fi
}

db_client() {
  local file
  for file in lib/db.ts lib/prisma.ts src/lib/db.ts src/lib/prisma.ts src/lib/server/db.ts src/lib/server/prisma.ts \
    src/lib/server/db/index.ts src/db/index.ts src/db.ts lib/db.js lib/prisma.js src/lib/db.js src/lib/prisma.js \
    src/lib/server/db.js src/lib/server/prisma.js; do
    if real_file "$file"; then echo "$file"; return; fi
  done
  echo none
}

# Aegis's verdict, from the verbatim copy of its rule, through database-need.sh: in a plain sh, as app-run.sh asks it.
database() {
  local out
  out=$("$scripts/database-need.sh") || out=
  echo "${out:-indeterminate detection_failed}"
}

boot() {
  if jq -e '(.scripts["stoda:boot"] // "") | type == "string" and length > 0' package.json >/dev/null 2>&1; then
    echo yes
  else
    echo no
  fi
}

# Prints one file's text, at most 1 MB, opened without following a link and only when it has one link.
read_nofollow() {
  perl -e 'use Fcntl; sysopen(my $f, $ARGV[0], O_RDONLY | O_NOFOLLOW) or exit 7; my @s = stat $f;
    exit 7 unless -f _ && $s[3] == 1; my $c = ""; sysread($f, $c, 1048576); print $c' "$1" 2>/dev/null || true
}

schema_files() {
  if real_file prisma/schema.prisma; then echo prisma/schema.prisma; fi
  if real_dir prisma/schema; then find prisma/schema -maxdepth 2 -type f -name '*.prisma' 2>/dev/null | sort; fi
}

# Prints the page or route address of file $2 under folder $1, or nothing when it is not one.
address_of() {
  local dir=$1 file=$2 address name
  address=${file#"$dir"}
  case $dir in
    app | src/app | src/routes) address=${address%/*} ;;
    pages | src/pages)
      address=${address%.*}
      name=${address##*/}
      # _app, _document and _error are Next's own files, not pages.
      [[ "$name" != _* ]] || return 0
      [[ "$name" != index ]] || address=${address%/index}
      ;;
  esac
  # Route groups "(name)" aren't part of an address, nor are private "_folders".
  address=$(sed -E 's#/\([^/]*\)##g' <<< "$address")
  [[ "$address" != */_* ]] || return 0
  echo "${address:-/}"
}

pages() {
  local dir names=() safe='^/[]A-Za-z0-9._~()/[-]*$' file address out
  dir=$(router "$(framework)")
  case $dir in
    app | src/app) names=(-name 'page.[jt]s' -o -name 'page.[jt]sx' -o -name 'route.[jt]s') ;;
    pages | src/pages) names=(-name '*.[jt]s' -o -name '*.[jt]sx') ;;
    src/routes) names=(-name '+page.svelte' -o -name '+server.[jt]s') ;;
    *) echo none; return ;;
  esac
  out=$(find "$dir" \( "${names[@]}" \) -type f -print0 2>/dev/null \
    | while IFS= read -r -d '' file; do
      address=$(address_of "$dir" "$file")
      if [[ -n "$address" && "$address" =~ $safe ]]; then echo "$address"; fi
    done | sort -u)
  echo "${out:-none}"
}

models() {
  local file found=
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    found+=$(read_nofollow "$file" | sed -nE 's/^model[[:space:]]+([A-Za-z0-9_]+).*/\1/p')$'\n'
  done < <(schema_files)
  # shellcheck source=save-lib.sh source-path=SCRIPTDIR
  found=$(printf %s "$found" | (source "$scripts/save-lib.sh" && mask_env) | { grep -xE '[A-Za-z0-9_]+' || true; } \
    | tr '\n' ' ')
  found=${found% }
  echo "${found:-none}"
}

# The rules file, then each file it imports on a line of its own (`@AGENTS.md`, as Claude Code reads it): one level,
# relative paths inside the app only.
rules_text() {
  local text line
  text=$(read_nofollow "$1")
  printf '%s\n' "$text"
  while IFS= read -r line; do
    line=${line#@}
    case "/$line/" in */../* | //*) continue ;; esac
    if [[ "$line" != "$1" ]] && real_file "$line"; then
      printf '\n# (imported from %s)\n' "$line"
      read_nofollow "$line"
    fi
  done < <(sed -nE 's/^@([A-Za-z0-9._/-]+\.md)[[:space:]]*$/@\1/p' <<< "$text")
}

rules() {
  local file text
  for file in .claude/CLAUDE.md CLAUDE.md AGENTS.md; do
    if real_file "$file"; then
      text=$(rules_text "$file"; printf x)
      text=${text%x}
      # A line starting with --- would look like the skill's own fence, so it is indented by one space.
      printf '%s' "$text" | head -c 40960 | sed 's/^---/ ---/'
      if (( ${#text} > 40960 )); then
        printf '\n[cut: the file is longer than 40 KB]\n'
      fi
      return
    fi
  done
  echo missing
}

case "${1:-facts} $#" in
  "facts 0" | "facts 1")
    fw=$(framework)
    echo "framework $fw"
    echo "router $(router "$fw")"
    echo "viewer $(viewer)"
    echo "orm $(orm)"
    echo "db_client $(db_client)"
    echo "database $(database)"
    echo "boot $(boot)"
    ;;
  "rules 1") rules ;;
  "pages 1") pages ;;
  "models 1") models ;;
  *) echo "usage: app-context.sh [facts] | rules | pages | models" >&2; exit 2 ;;
esac
