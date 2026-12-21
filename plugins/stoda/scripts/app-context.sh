#!/usr/bin/env bash
# What a build plans from, for a skill's `!` injection. Exits 0 for each of the three arguments.
#   rules    the app's .claude/CLAUDE.md, cut at 40 KB with a marker line, lines starting --- indented, or "missing"
#   pages    each page and API route under src/app as its address (/products, /api/health), one per line, or "none";
#            an address with any other character is left out, since a folder name lands in the model's context
#   models   the database model names in prisma/schema.prisma, space-separated, or "none"
# In a template app (ADR-035 Story 8), pages and models read the template's layout: each page and API route under app/
# at the root, and prisma/schema.prisma. The container can write the app's folder, so app/ and prisma/ must be real
# folders inside the app, and schema.prisma a plain file with one link; otherwise the answer is "none". find never
# follows a link. The schema is read once, into a private copy: inside the app's container while it runs, here only
# once Compose says it is stopped, and not at all when Compose can't answer.
# Usage: app-context.sh rules|pages|models
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

# Is $1 a real folder in the app's own folder, not a link and not leading elsewhere?
real_dir() {
  [[ ! -L "$1" && -d "$1" && "$(cd "$1" && pwd -P)" == "$(pwd -P)/$1" ]]
}

# A template app's model names, one per line, from one read of prisma/schema.prisma into a private copy: inside dev
# while it runs, where a link leads only to the container's own files; on this computer only once Compose says dev is
# stopped, after the checks, when nothing else writes the folder. When Compose can't answer, nothing is read. The
# names are redacted like any relayed output.
template_models() {
  local copy out state=unknown
  # shellcheck source=template-lib.sh source-path=SCRIPTDIR
  source "${BASH_SOURCE[0]%/*}/template-lib.sh"
  tl_export
  if out=$(tl_compose ps --status running --services 2>/dev/null); then
    if grep -qx dev <<< "$out"; then state=running; else state=stopped; fi
  fi
  copy=$(mktemp "${TMPDIR:-/tmp}/stoda-schema.XXXXXX")
  case $state in
    running)
      # shellcheck disable=SC2016  # Expanded by sh in the container.
      tl_compose exec -T dev sh -c 'cd "$1" && [ ! -L prisma ] && [ -d prisma ] && [ ! -L prisma/schema.prisma ] \
        && [ -f prisma/schema.prisma ] && [ "$(find prisma/schema.prisma -prune -links 1)" = prisma/schema.prisma ] \
        && head -c 1048576 prisma/schema.prisma' sh /app < /dev/null > "$copy" 2>/dev/null \
        || : > "$copy"
      ;;
    stopped)
      if real_dir prisma && [[ ! -L prisma/schema.prisma && -f prisma/schema.prisma ]] \
        && [[ "$(find prisma/schema.prisma -prune -links 1 2>/dev/null)" == prisma/schema.prisma ]]; then
        head -c 1048576 prisma/schema.prisma > "$copy" 2>/dev/null || : > "$copy"
      fi
      ;;
  esac
  sed -nE 's/^model[[:space:]]+([A-Za-z0-9_]+).*/\1/p' "$copy" | tl_redact | grep -xE '[A-Za-z0-9_]+' || true
  rm -f "$copy"
}

case "${1:-} $#" in
  "rules 1")
    if [[ ! -f .claude/CLAUDE.md ]]; then
      echo missing
    else
      # A line starting with --- would look like the skill's own fence, so it is indented by one space.
      head -c 40960 .claude/CLAUDE.md | sed 's/^---/ ---/'
      if (( $(wc -c < .claude/CLAUDE.md) > 40960 )); then
        printf '\n[cut: the file is longer than 40 KB]\n'
      fi
    fi
    ;;
  "pages 1")
    addresses=
    pages_dir=src/app
    if [[ -n "$stoda_template_root" ]]; then
      pages_dir=app
      real_dir "$pages_dir" || pages_dir=
    fi
    if [[ -n "$pages_dir" && -d "$pages_dir" ]]; then
      safe='^/[]A-Za-z0-9._~()/[-]*$'
      names=(-name page.tsx -o -name page.jsx -o -name route.ts -o -name route.js)
      # A template app's pages may also be page.ts or page.js.
      if [[ -n "$stoda_template_root" ]]; then names+=(-o -name page.ts -o -name page.js); fi
      addresses=$(find "$pages_dir" \( "${names[@]}" \) -type f -print0 \
        | while IFS= read -r -d '' file; do
          address=${file#"$pages_dir"}
          address=${address%/*}
          # Route groups "(name)" and private "_folders" aren't part of an address.
          address=$(sed -E 's#/\([^/]*\)##g' <<< "$address")
          [[ "$address" == */_* ]] && continue
          address=${address:-/}
          if [[ "$address" =~ $safe ]]; then echo "$address"; fi
        done | LC_ALL=C sort -u)
    fi
    echo "${addresses:-none}"
    ;;
  "models 1")
    models=
    if [[ -n "$stoda_template_root" ]]; then
      models=$(template_models | tr '\n' ' ')
    elif [[ -f prisma/schema.prisma ]]; then
      models=$(sed -nE 's/^model[[:space:]]+([A-Za-z0-9_]+).*/\1/p' prisma/schema.prisma | tr '\n' ' ')
    fi
    models=${models% }
    echo "${models:-none}"
    ;;
  *) echo "usage: app-context.sh rules | pages | models" >&2; exit 2 ;;
esac
