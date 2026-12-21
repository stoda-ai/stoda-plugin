#!/usr/bin/env bash
# db-model's schema changes, the first table included, for any app whose database Aegis provides: Aegis's verdict
# (scripts/contract/detect_database.sh) is `needed` and the app declares Prisma with prisma/schema.prisma. Runs nothing
# from the app on this computer: every Prisma command runs in the app's container through app-run.sh prisma, and every
# step on a migration file runs in the container too (app-run.sh exec), so this computer never reads or writes under
# prisma/migrations.
#   schema-check              ok when prisma/schema.prisma is a regular file with one link, in a prisma folder whose
#                             real path is inside the app; otherwise "refused schema" (exit 7). db-model runs it
#                             before each read, edit or restore of the schema on this computer. It narrows, but
#                             can't close, the race with code running in dev, which can swap the file afterwards
#   migrate <name>            applies the committed migrations, creates the next one with
#                             prisma migrate dev --create-only --name <name>, and refuses a change that deletes data
#                             (Prisma stops on data loss without a terminal): "data-loss", Prisma's warnings, Next:
#   migrate-accept-loss <name>
#                             the same change, diffed from the up-to-date database (prisma migrate diff), so a change
#                             that deletes data is applied. With a prisma.config.* (Prisma 7) the diff reads the
#                             config's datasource; without one (Prisma 5 and 6) the schema's datasource
# Both migrate verbs wrap the migration in BEGIN; … COMMIT;, try it first inside BEGIN; … ROLLBACK; (prisma db execute
# --file, in dev's /tmp), apply it with prisma migrate deploy, then run prisma generate. A failed apply is marked rolled
# back and its folder removed, so the database and prisma/migrations stay as they were. They end
# "created <dir>/migration.sql", or "no-change" when the schema needs no database change (prisma generate still runs).
# Refusals print a verdict, a line to relay and a Next: line:
#   exit 6  not an app: the app probe's lines
#   exit 10 no-database: Aegis gives this app no database (its verdict and reason); no-prisma: the app's database
#           isn't managed with Prisma's one prisma/schema.prisma, which is all this script changes
#   exit 7  refused link: prisma/ or prisma/migrations is a link
#   exit 8  data-loss (migrate only)
#   exit 1  error prisma: Prisma's last lines, between the verdict and Next:
#   exit 11 generate-failed: the change is applied (or none was needed) and only prisma generate failed; keep the schema
#   exit 3, 5  app-run.sh's not-running, not-ready or error docker-unavailable, relayed
# Every line of Prisma's output it relays has the app's .env values and secret-shaped tokens masked (mask_env).
# Usage: app-db.sh schema-check | migrate <name> | migrate-accept-loss <name>
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

usage="usage: app-db.sh schema-check | migrate <name> | migrate-accept-loss <name>"
case "${1:-} $#" in
  "schema-check 1") verb=schema-check ;;
  "migrate 2" | "migrate-accept-loss 2") verb=$1 name=$2 ;;
  *) echo "$usage" >&2; exit 2 ;;
esac

# Prints stdin with the app's .env values and secret shapes masked.
redact() {
  # shellcheck source=save-lib.sh source-path=SCRIPTDIR
  (source "$scripts/save-lib.sh" && mask_env)
}

require_app

if [[ "$verb" == schema-check ]]; then
  root=$(pwd -P)
  # find counts links the same way on BSD and GNU; `stat -f` is the file system's stat on GNU and never fails.
  one_link=$(find prisma/schema.prisma -prune -links 1 2>/dev/null) || one_link=
  parent=$(cd prisma 2>/dev/null && pwd -P) || parent=
  if [[ -L prisma || -L prisma/schema.prisma || ! -f prisma/schema.prisma || "$one_link" != prisma/schema.prisma \
    || "$parent" != "$root/prisma" ]]; then
    echo "refused schema"
    echo "prisma/schema.prisma in your app's folder isn't a plain file in the app's own prisma folder (it is missing, a link, or shares its content with another file), so I won't read or change it."
    echo "Next: ask me to put back a real prisma/schema.prisma from Git, then ask me again"
    exit 7
  fi
  echo ok
  exit 0
fi

[[ "$name" =~ ^[a-z][a-z0-9_]{0,59}$ ]] \
  || { echo "error name '$name' must be lower_snake_case, at most 60 characters" >&2; exit 2; }

# The database is Aegis's to give: only an app whose verdict is `needed` has one where it is deployed, and only one
# managed with Prisma's prisma/schema.prisma is changed here.
facts=$("$scripts/app-context.sh" facts)
database=$(sed -n 's/^database //p' <<< "$facts")
orm=$(sed -n 's/^orm //p' <<< "$facts")
if [[ "$database" != needed ]]; then
  echo "no-database"
  echo "Stoda gives this app no database (Aegis's check says: ${database:-unknown}), so there is nowhere to keep a table. Aegis creates an app's Postgres database on a deploy when package.json declares one (Prisma with Postgres, for example); whether one can be added to an app already deployed without one is a question for the Stoda team."
  echo "Next: ask the Stoda team about a database for this app, or tell me what to build without stored data"
  exit 10
fi
if [[ "$orm" != prisma ]]; then
  echo "no-prisma"
  echo "Your app's database isn't managed with Prisma (it uses ${orm/none/no tool I recognise}), and this command changes tables only through Prisma's migrations."
  echo "Next: tell me what to store, and I'll change it with the tool your app already uses"
  exit 10
fi
if [[ ! -e prisma/schema.prisma && ! -L prisma/schema.prisma ]]; then
  echo "no-prisma"
  echo "Your app's Prisma schema isn't the one file prisma/schema.prisma (it may be split across prisma/schema/), and this command changes only that file."
  echo "Next: tell me what to store, and I'll change it with the tool your app already uses"
  exit 10
fi
for path in prisma prisma/migrations; do
  if [[ -L "$path" ]]; then
    echo "refused link"
    echo "$path in your app's folder is a link to somewhere else, so I won't write a migration through it. Remove the link and put back a real folder (ask me to if you like), then try again."
    echo "Next: /stoda:db-model"
    exit 7
  fi
done

# Prisma 7 reads its datasource from prisma.config.*; Prisma 5 and 6 from the schema.
config=
for file in prisma.config.ts prisma.config.mts prisma.config.js prisma.config.mjs prisma.config.cjs; do
  if [[ -f "$file" ]]; then config=1; fi
done
schema_flags=()
[[ -n "$config" ]] || schema_flags=(--schema prisma/schema.prisma)

out=$(mktemp "${TMPDIR:-/tmp}/stoda-db.XXXXXX")
trap 'rm -f "$out"' EXIT

# Runs Prisma in the container with the remaining arguments, its output in $out. Relays app-run.sh's own refusals
# (not-running, not-ready, docker-unavailable, not an app) and exits with its status.
prisma() {
  local rc=0
  "$scripts/app-run.sh" prisma "$@" > "$out" 2>&1 < /dev/null || rc=$?
  case "$(head -1 "$out")" in
    not-running | not-ready | error\ * | no-app*)
      if (( rc == 3 || rc == 5 || rc == 6 )); then cat "$out"; exit "$rc"; fi ;;
  esac
  return "$rc"
}

# The file steps run in dev, as the builder, where the container can already write everything they touch: this
# computer never reads, writes or removes a file under prisma/migrations, which code in the container could swap for
# a link to somewhere outside the app between a check and the write.
#   list            the migration folders, one name per line
#   mkdir|remove <folder>
#   prepare <folder> its migration.sql without Prisma's own BEGIN; and COMMIT; lines, kept in dev's /tmp, and the dry
#                    run (BEGIN; … ROLLBACK;) beside it; prints ready, empty (no statement) or missing
#   wrap <folder>    writes the migration.sql as BEGIN; … COMMIT;
# shellcheck disable=SC2016  # expanded by sh in dev
dev_steps='
set -eu
f="prisma/migrations/${2:-}/migration.sql"
case "$1" in
  list) [ -d prisma/migrations ] || exit 0
        for d in prisma/migrations/*/; do if [ -d "$d" ]; then basename "$d"; fi; done ;;
  mkdir) mkdir "prisma/migrations/$2" ;;
  remove) rm -rf "prisma/migrations/$2" ;;
  prepare)
    if [ ! -f "$f" ] || [ -L "$f" ]; then echo missing; exit 0; fi
    grep -vxE "BEGIN;|COMMIT;" "$f" > /tmp/stoda-body.sql || true
    if ! grep -qE "^[[:space:]]*[^-[:space:]]" /tmp/stoda-body.sql; then echo empty; exit 0; fi
    { echo "BEGIN;"; cat /tmp/stoda-body.sql; echo "ROLLBACK;"; } > /tmp/stoda-dry.sql
    echo ready ;;
  wrap) { echo "BEGIN;"; cat /tmp/stoda-body.sql; echo "COMMIT;"; } > "$f" ;;
esac'
in_dev() {
  if [[ $# -gt 1 && ! "$2" =~ ^[0-9A-Za-z_]{1,80}$ ]]; then
    echo "error prisma"
    echo "Prisma made a migration folder with a name I don't expect, so I changed nothing more."
    echo "Next: tell me what you wanted to store, and I'll try again"
    exit 1
  fi
  "$scripts/app-run.sh" exec sh -c "$dev_steps" stoda-db "$@" < /dev/null 2>/dev/null
}

# Prisma's last lines, as data: control characters shown as ?, at most 15 lines.
prisma_failed() {
  echo "error prisma"
  echo "Prisma stopped with this, so your database and prisma/migrations are as they were:"
  redact < "$out" | { grep -v '^[[:space:]]*$' || true; } | LC_ALL=C tr -c '[:print:]\n\t' '?' | tail -n 15
  echo "Next: $1"
  exit 1
}

# After the migration is applied (or none was needed), only generating the client failed: the database and
# prisma/migrations keep the change, so nothing is rolled back and the schema must stay as it is.
generate_failed() {
  echo "generate-failed"
  echo "$1 Only generating your app's database code failed, so keep prisma/schema.prisma as it is (don't undo it):"
  redact < "$out" | { grep -v '^[[:space:]]*$' || true; } | LC_ALL=C tr -c '[:print:]\n\t' '?' | tail -n 15
  echo "Next: /stoda:restart, which generates it again"
  exit 11
}

prisma migrate deploy || prisma_failed "/stoda:db-reset, then ask me again"
before=$(in_dev list | sort)

if [[ "$verb" == migrate ]]; then
  rc=0
  prisma migrate dev --create-only --name "$name" || rc=$?
  created=$(comm -13 <(echo "$before") <(in_dev list | sort))
  if (( rc != 0 )); then
    while IFS= read -r folder; do [[ -z "$folder" ]] || in_dev remove "$folder"; done <<< "$created"
    if grep -q 'Warnings for the current datasource' "$out"; then
      echo "data-loss"
      echo "This change deletes data that is in your app's database:"
      redact < "$out" | { grep -E '^[[:space:]]*•' || true; } | sed -E 's/^[[:space:]]*•[[:space:]]*/- /' | LC_ALL=C tr -c '[:print:]\n' '?'
      echo "Next: say whether to delete it; nothing changed yet"
      exit 8
    fi
    prisma_failed "tell me what you wanted to store, and I'll try again"
  fi
  if [[ -z "$created" || "$created" == *$'\n'* ]]; then
    echo "error prisma"
    echo "Prisma didn't create exactly one migration folder, so I changed nothing more."
    echo "Next: tell me what you wanted to store, and I'll try again"
    exit 1
  fi
  folder=$created
else
  folder=$(date -u +%Y%m%d%H%M%S)_$name
  in_dev mkdir "$folder"
  rc=0
  if [[ -n "$config" ]]; then
    prisma migrate diff --from-config-datasource --to-schema prisma/schema.prisma --script --exit-code \
      -o "prisma/migrations/$folder/migration.sql" || rc=$?
  else
    prisma migrate diff --from-schema-datasource prisma/schema.prisma --to-schema-datamodel prisma/schema.prisma \
      --script --exit-code -o "prisma/migrations/$folder/migration.sql" || rc=$?
  fi
  if (( rc != 0 && rc != 2 )); then in_dev remove "$folder"; prisma_failed "tell me what you wanted to store, and I'll try again"; fi
fi

case "$(in_dev prepare "$folder")" in
  ready) ;;
  empty)
    in_dev remove "$folder"
    prisma generate || generate_failed "No database change was needed."
    echo "no-change"
    exit 0
    ;;
  *)
    in_dev remove "$folder"
    echo "error prisma"
    echo "Prisma didn't write a migration file, so I changed nothing more."
    echo "Next: tell me what you wanted to store, and I'll try again"
    exit 1
    ;;
esac

# Prisma doesn't wrap a migration in a transaction: the dry run reports the real error (inside BEGIN Prisma says only
# "current transaction is aborted"), and the wrapped file makes a failed apply leave the database as it was.
if ! prisma db execute --file /tmp/stoda-dry.sql ${schema_flags[@]+"${schema_flags[@]}"}; then
  in_dev remove "$folder"
  prisma_failed "tell me what you wanted to store, and I'll try again"
fi
in_dev wrap "$folder"
if ! prisma migrate deploy; then
  cp "$out" "$out.deploy"
  prisma migrate resolve --rolled-back "$folder" || true
  in_dev remove "$folder"
  mv "$out.deploy" "$out"
  prisma_failed "tell me what you wanted to store, and I'll try again"
fi
prisma generate || generate_failed "Your change is applied to the database and saved as prisma/migrations/$folder/migration.sql."
echo "created prisma/migrations/$folder/migration.sql"
