#!/usr/bin/env bash
# The only Docker Compose calls the run-the-app skills make. Exports APP_PORT and DB_PORT from
# .stoda/state.json so every call publishes the ports /stoda:start picked; unrecorded ones fall
# back to the compose file's defaults. `up`, `restart` and `reset` end with "started in <n>s".
# restart keeps the database; reset deletes the database and installed packages.
# The migrate verbs print "not-running" and exit 3 when dev isn't running. `is-running` prints running or stopped.
# When `docker compose ps` itself fails, both print "error docker-unavailable", a guidance line and a Next: line,
# and exit 5.
# Every verb first prints only "env-unreadable" and exits 4 when Compose can't read .env (a parse error, or a `$`
# it would interpolate): Compose's own message quotes the offending line, which may hold a secret.
# `logs` replaces each value of 8 or more characters in dev's environment with *** before printing.
# The verbs that change something (up, restart, reset, stop and the migrate verbs) first check this is an app folder:
# outside one they print the app probe's lines and exit 6, reaching nothing.
#   migrate <name>               refuses a change that deletes data
#   migrate-accept-loss <name>   applies it anyway
#                                Both end with "created <dir>/migration.sql" or "no-change"
#   migrate-check                does prisma/migrations build exactly prisma/schema.prisma? One line: ok (exit 0), or
#                                missing (a schema change has no migration), no-migrations or error (exit 1)
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# .git and .claude are read-only inside dev (compose/read-only-repo.yml): code running there, such as a package's
# install script, could otherwise plant a git setting or a Claude Code hook that runs here, on the Mac. Naming the
# files stops Compose loading the override file by itself, so it is named too.
COMPOSE_FILE=docker-compose.yml
if [[ -f docker-compose.override.yml ]]; then COMPOSE_FILE+=:docker-compose.override.yml; fi
export COMPOSE_FILE+=:$scripts/../compose/read-only-repo.yml

# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
usage="usage: app-compose.sh up | restart | reset | ps | is-running | stop | logs [lines=50] | migrate <name> | migrate-accept-loss <name> | migrate-check"

for pair in APP_PORT:app_port DB_PORT:db_port; do
  value=$("$scripts/app-state.sh" get "${pair#*:}")
  # 127.0.0.1: Docker publishes on every interface, which puts the app and its database on the Wi-Fi.
  if [[ "$value" =~ ^[1-9][0-9]{0,4}$ ]]; then export "${pair%%:*}=127.0.0.1:$value"; else unset "${pair%%:*}"; fi
done

check_env() {
  local out
  if ! out=$(docker compose config -q 2>&1) || grep -q 'variable is not set' <<< "$out"; then
    echo env-unreadable
    echo "Your settings file (.env) has a line Docker can't read: usually a value with a \$ in it or a missing closing quote. Open .env in TextEdit, put that value between single quotes (NAME='value'; if TextEdit curls them, untick Edit > Substitutions > Smart Quotes and type them again), save, and try again. Don't paste the line here."
    echo "Next: /stoda:add-secret"
    exit 4
  fi
}

dev_running() {
  local services
  if ! services=$(docker compose ps --status running --services 2>/dev/null); then
    echo "error docker-unavailable"
    echo "The container runtime stopped answering; open it and try again."
    echo "Next: /stoda:start"
    exit 5
  fi
  grep -qx dev <<< "$services"
}

# Prints stdin with every value of 8+ characters in dev's environment replaced by ***, as fixed strings,
# longest first. The values are the ones the container receives, so quoting, escapes and interpolation in
# .env are already resolved; Compose's JSON escapes `$` as `$$`, so both spellings are masked. The values
# reach jq through a file descriptor, never the command line.
mask_logs() {
  local config
  if ! config=$(docker compose config --format json 2>/dev/null); then
    mask_env
    return
  fi
  jq -nRr --slurpfile cfg <(printf '%s' "$config") '
    [$cfg[0].services.dev.environment // {} | .[]? | strings | ., gsub("\\$\\$"; "$") | ., split("\n")[] | select(length >= 8)]
      | unique | sort_by(-length) as $secrets
    | inputs | reduce $secrets[] as $v (.; split($v) | join("***"))
  ' 2>/dev/null
}

case "${1:-} $#" in
  "up 1")
    require_app
    check_env
    SECONDS=0
    docker compose up -d dev
    echo "started in ${SECONDS}s"
    ;;
  "restart 1")
    require_app
    check_env
    SECONDS=0
    docker compose down
    docker compose up -d dev
    echo "started in ${SECONDS}s"
    ;;
  "reset 1")
    require_app
    check_env
    SECONDS=0
    docker compose down -v
    docker compose up -d dev
    echo "started in ${SECONDS}s"
    ;;
  "migrate 2" | "migrate-accept-loss 2")
    [[ "$2" =~ ^[a-z][a-z0-9_]{0,59}$ ]] \
      || { echo "error name '$2' must be lower_snake_case, at most 60 characters" >&2; exit 2; }
    require_app
    check_env
    if ! dev_running; then
      echo not-running
      exit 3
    fi
    # Prisma doesn't wrap a migration in a transaction, so both verbs apply theirs inside one: a failed
    # apply leaves the database as it was, which is what makes marking it rolled back and removing its
    # folder truthful. `migrate` lets `migrate dev --create-only` write the file, so Prisma still refuses
    # a change that deletes data (it stops on data loss without a TTY); Prisma 7.10 rejects --force, so
    # `migrate-accept-loss` diffs from the up-to-date local database instead. Prisma's own BEGIN/COMMIT
    # (an enum change) are stripped first, or they would commit the dry run. The dry run reports the
    # real error; a failure inside BEGIN only says "transaction is aborted".
    docker compose exec -T dev bash -c '
      set -euo pipefail
      prisma() { node node_modules/prisma/build/index.js "$@"; }
      prisma migrate deploy
      sql=$(mktemp)
      trap '\''rm -f "$sql"'\'' EXIT
      if [[ $1 == migrate ]]; then
        before=$(ls prisma/migrations)
        npm run migrate -- --create-only --name "$2"
        name=$(comm -13 <(echo "$before") <(ls prisma/migrations))
        mv "prisma/migrations/$name/migration.sql" "$sql"
        rmdir "prisma/migrations/$name"
        grep -q "^[^-]" "$sql" || { echo no-change; exit 0; }
      else
        diff=0
        prisma migrate diff --from-config-datasource --to-schema prisma/schema.prisma --script --exit-code \
          -o "$sql" || diff=$?
        if (( diff != 2 )); then
          (( diff == 0 )) && echo no-change
          exit "$diff"
        fi
        name=$(date -u +%Y%m%d%H%M%S)_$2
      fi
      sed -i "/^BEGIN;\$/d; /^COMMIT;\$/d" "$sql"
      printf "BEGIN;\n%s\nROLLBACK;\n" "$(cat "$sql")" | prisma db execute --stdin
      dir=prisma/migrations/$name
      mkdir "$dir"
      printf "BEGIN;\n%s\nCOMMIT;\n" "$(cat "$sql")" > "$dir/migration.sql"
      if ! prisma migrate deploy; then
        prisma migrate resolve --rolled-back "$name" || true
        rm -r "$dir"
        exit 1
      fi
      echo "created $dir/migration.sql"
    ' app-compose "$1" "$2"
    ;;
  "migrate-check 1")
    check_env
    if ! dev_running; then
      echo not-running
      exit 3
    fi
    # Prisma 7 diffs a migrations folder only by replaying it into a shadow database named in a config file; it has
    # no flag for one. The replay goes into a throwaway database on the dev db server, named in a throwaway config
    # that derives its URL from DATABASE_URL inside the container.
    verdict=$(docker compose exec -T dev bash -s 2>/dev/null <<'SH' | tail -n 1
set -uo pipefail
prisma() { node node_modules/prisma/build/index.js "$@" >/dev/null 2>&1; }
if [[ ! -d prisma/migrations ]]; then echo no-migrations; exit 0; fi
shadow=stoda_shadow_$(date +%s)_$$
dir=$(mktemp -d)
trap 'echo "DROP DATABASE IF EXISTS $shadow;" | prisma db execute --stdin; rm -rf "$dir"' EXIT
cat > "$dir/shadow.config.mjs" <<CONFIG
const shadow = new URL(process.env.DATABASE_URL);
shadow.pathname = '/$shadow';
export default {
  schema: '$PWD/prisma/schema.prisma',
  migrations: { path: '$PWD/prisma/migrations' },
  datasource: { url: process.env.DATABASE_URL, shadowDatabaseUrl: shadow.toString() },
};
CONFIG
echo "CREATE DATABASE $shadow;" | prisma db execute --stdin || { echo error; exit 0; }
rc=0
prisma migrate diff --config "$dir/shadow.config.mjs" --from-migrations prisma/migrations \
  --to-schema prisma/schema.prisma --exit-code || rc=$?
case $rc in
  (0) echo ok ;;
  (2) echo missing ;;
  (*) echo error ;;
esac
SH
    ) || true
    [[ "$verdict" =~ ^(ok|missing|no-migrations)$ ]] || verdict=error
    echo "$verdict"
    [[ "$verdict" == ok ]]
    ;;
  "ps 1") check_env; docker compose ps --all ;;
  "is-running 1")
    check_env
    if dev_running; then echo running; else echo stopped; fi
    ;;
  "stop 1") require_app; check_env; docker compose stop dev ;;
  "logs 1" | "logs 2")
    lines=${2:-50}
    [[ "$lines" =~ ^[1-9][0-9]{0,2}$ ]] || { echo "error lines '$lines' must be 1 to 999" >&2; exit 2; }
    check_env
    docker compose logs dev --tail="$lines" --no-color 2>&1 | mask_logs
    ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
