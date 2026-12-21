#!/usr/bin/env bash
# The only path from a template app's skills to Docker (ADR-035 Decision 3). Runs the plugin's compose/template-app.yml
# from the plugin's compose/ folder (template-lib.sh), never a file in the app's folder, and always acts on the whole
# project: recreating net alone would leave dev in a namespace nothing publishes.
#   up             stops the project if dev is running, makes every bind source exist with the right type, sets
#                  stoda.kind, takes template-check.sh's snapshot, then starts net, init and dev; ends with
#                  "started in <n>s". For a database app it returns once dev has applied the committed migrations
#   restart        the same, always stopping first and recreating every container (so every file mount is fresh)
#   stop | down    stops the project's containers, or removes them; volumes are kept
#   is-running     running or stopped (dev)
#   port           the port net publishes on 127.0.0.1, or nothing; exits 0
#   image-ready    yes when this plugin version's image is built, else no; exits 0
#   logs [n]       dev's last n lines (default 50), each .env value of 8 or more characters shown as ***
#   exec <args>    runs <args> in dev once it is ready, then template-check.sh exec
#   npm <args>     npm <args> in dev once it is ready, between a snapshot and template-check.sh npm
#   prisma <args>  Prisma's CLI in dev once it is ready and, for a database app, once db answers pg_isready; stdin is
#                  passed on (prisma db execute --stdin)
#   reset-db       a database app only: stops the project, removes db's container and its volume, makes the bind
#                  sources, takes template-check.sh's snapshot, brings the project up with --wait (so db's health
#                  check passes first), waits until dev has applied the committed migrations, then for / to
#                  answer (STODA_RESET_WAIT seconds, default 300), then runs template-check.sh start; ends with
#                  "reset in <n>s". Data is deleted: the reset skill asks first, and grants no permission for it
# For an app that declares Prisma (@prisma/adapter-pg in dependencies), every verb adds the plugin's
# compose/template-postgres.yml (ADR-035 Decision 7), and up and restart run with --wait, so they return only once db's
# health check passes and dev has been recreated with DATABASE_URL. When prisma/schema.prisma exists but package.json
# no longer declares @prisma/adapter-pg, dev runs without DATABASE_URL: up and restart say so in one line starting
# "note ", before "started in", and the app still serves / (the database's container, if any, is removed; its volume
# stays).
# Refusals print a verdict, a line to relay and a Next: line:
#   exit 6  not a template app: the app probe's lines
#   exit 7  refused <reason>: a bind source is a link, or CLAUDE.md is missing or not a file
#   exit 3  not-running or not-ready: dev isn't running, or its install never finished, or db never answered
#   exit 5  error docker-unavailable
#   exit 9  exec, npm and reset-db: the command ran, and template-check.sh then refused or asks (its lines follow)
#   exit 10 reset-db: no-database, or no-package when only @prisma/adapter-pg is gone from package.json
#   exit 8  up, restart and reset-db: error migrate, Prisma couldn't apply the committed migrations (its last lines
#           follow, redacted); dev has stopped, and up and restart leave the database's volume as it is
#   exit 4  reset-db: not-answering, / didn't answer in time after the reset
# Usage: template-compose.sh up | restart | stop | down | is-running | port | image-ready | logs [n] | exec <args>… |
#        npm <args>… | prisma <args>… | reset-db   (STODA_READY_LIMIT: seconds to wait for dev's install, default 600)
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=template-lib.sh source-path=SCRIPTDIR
source "$scripts/template-lib.sh"

usage="usage: template-compose.sh up | restart | stop | down | is-running | port | image-ready | logs [n] | exec <args> | npm <args> | prisma <args> | reset-db"
verb=${1:-}
case "$verb $#" in
  "up 1" | "restart 1" | "reset-db 1" | "stop 1" | "down 1" | "is-running 1" | "port 1" | "image-ready 1" | "logs 1" | "logs 2") ;;
  exec\ * | npm\ * | prisma\ *) (( $# >= 2 )) || { echo "$usage" >&2; exit 2; } ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
shift

if [[ -z "$stoda_template_root" || -n "$stoda_nested_repo" ]]; then
  if [[ "$verb" == port || "$verb" == image-ready ]]; then exit 0; fi
  "$scripts/app-probe.sh" --template | { read -r first; if [[ "$first" == "app "* ]]; then
    echo "not-template"
    echo "This command is for apps made from the Stoda template, and this one was made before it."
    echo "Next: /stoda:doctor"
  else echo "$first"; cat; fi; }
  exit 6
fi
tl_export

refuse() {
  echo "refused $1"
  echo "$2"
  echo "Next: $3"
  exit 7
}

docker_unavailable() {
  echo "error docker-unavailable"
  echo "The container runtime stopped answering; open it and try again."
  echo "Next: /stoda:start"
  exit 5
}

# Every bind source exists with the right type, before Compose runs: Docker would otherwise create a folder where a
# file was, or follow a link out of the app's folder.
prepare() {
  local path exclude line
  for path in .git .claude .stoda CLAUDE.md .mcp.json CLAUDE.local.md; do
    if [[ -L "$path" ]]; then
      refuse link "$path in your app's folder is a link to somewhere else, so I won't start the app with it. Remove the link and put back a real $path (ask me to if you like), then try again." \
        "/stoda:start"
    fi
  done
  if [[ ! -f CLAUDE.md ]]; then
    refuse claude-md "Your app's CLAUDE.md is missing or isn't a file, so I won't start the app. Bring it back with git checkout -- CLAUDE.md (or ask me to), then try again." \
      "/stoda:start"
  fi
  for path in .claude .stoda; do
    [[ -d "$path" || ! -e "$path" ]] || refuse not-a-folder "$path in your app's folder should be a folder, so I won't start the app. Remove it and try again." "/stoda:start"
    mkdir -p "$path"
  done
  [[ -e .mcp.json ]] || printf '{"mcpServers": {}}\n' > .mcp.json
  [[ -e CLAUDE.local.md ]] || : > CLAUDE.local.md
  for path in .mcp.json CLAUDE.local.md; do
    [[ -f "$path" ]] || refuse not-a-file "$path in your app's folder should be a file, so I won't start the app. Remove it and try again." "/stoda:start"
  done
  exclude=$(git -C "$stoda_template_root" rev-parse --git-path info/exclude)
  [[ "$exclude" == /* ]] || exclude=$stoda_template_root/$exclude
  mkdir -p "${exclude%/*}"
  [[ -f "$exclude" ]] || : > "$exclude"
  for line in /.stoda/ /.mcp.json /CLAUDE.local.md; do
    grep -qxF -- "$line" "$exclude" || printf '%s\n' "$line" >> "$exclude"
  done
  # The kind sticks once a start has seen the template's HEAD (ADR-035 Decision 1): a later commit that adds app.json
  # can't make this an old-template app.
  if ! git -C "$stoda_template_root" config --local --get stoda.kind >/dev/null; then
    git -C "$stoda_template_root" config --local stoda.kind template
  fi
}

# Waits until dev's install has finished: /tmp/stoda-ready exists in the container's own /tmp.
wait_ready() {
  local limit=${STODA_READY_LIMIT:-600}
  SECONDS=0
  while :; do
    if ! tl_dev_running < /dev/null; then
      echo "not-running"
      echo "Your app isn't running, so I can't run that in it yet."
      echo "Next: /stoda:start"
      exit 3
    fi
    if tl_compose exec -T dev test -f /tmp/stoda-ready < /dev/null 2>/dev/null; then
      # A database app's Prisma commands also wait for db's own health check (pg_isready), so one never meets
      # Postgres while it is still initialising.
      if ! tl_db_app || tl_compose exec -T db pg_isready -h localhost -U app -d app -q < /dev/null 2>/dev/null; then return 0; fi
    fi
    if (( SECONDS >= limit )); then
      echo "not-ready"
      echo "Your app is still installing its packages or starting its database, so I can't run that in it yet."
      echo "Next: /stoda:restart"
      exit 3
    fi
    sleep 1
  done
}

# Brings the project up with the arguments after $2. For a database app it returns only once dev has run prisma migrate
# deploy (its command does, before next dev), and exits 8 when a migration failed, relaying $1 and the Next in $2. Any
# other stop, or an install slower than the limit, is left to the caller's wait on /.
start_project() {
  local message=$1 next=$2 rc=0 from
  shift 2
  tl_compose up -d "$@" || rc=$?
  if tl_db_app; then
    from=$SECONDS
    while (( rc == 0 && SECONDS - from < ${STODA_READY_LIMIT:-600} )) && tl_dev_running < /dev/null \
      && ! tl_compose exec -T dev test -f /tmp/stoda-ready < /dev/null 2>/dev/null; do sleep 1; done
    if tl_migrate_failed; then
      echo "error migrate"
      echo "$message"
      # dev's log keeps earlier starts: only the lines after the last marker are this start's.
      tl_compose logs dev --no-color --no-log-prefix 2>&1 < /dev/null \
        | awk '/^stoda: applying migrations/ { n = 0; next } { line[++n] = $0 } END { for (i = 1; i <= n; i++) print line[i] }' \
        | tl_redact | { grep -v '^[[:space:]]*$' || true; } | LC_ALL=C tr -c '[:print:]\n\t' '?' | tail -n 15
      echo "Next: $next"
      exit 8
    fi
  fi
  return "$rc"
}

# Runs template-check.sh in mode $1 after a command whose exit status is $2; exits 9 when the check refuses.
check_after() {
  local out
  out=$("$scripts/template-check.sh" "$1") || true
  if [[ "${out%%$'\n'*}" != ok ]]; then
    printf '%s\n' "$out"
    exit 9
  fi
  exit "$2"
}

case "$verb" in
  up | restart)
    # Nothing in the container runs while the bind sources are checked: once a host-side replace has removed a file
    # mount, code still running in dev could otherwise swap a checked source for a link before Docker mounts it again.
    # restart always stops first; up stops a project whose dev may be running (running, paused or restarting), and
    # fails closed when Compose can't say. The stop is quiet, so a refusal below stays one line; if it fails, nothing
    # is checked or started. prepare has no other caller.
    if [[ "$verb" == up ]]; then
      live=$(tl_compose ps --services --status running --status paused --status restarting 2>/dev/null) ||
        docker_unavailable
    fi
    if [[ "$verb" == restart ]] || grep -qx dev <<< "${live:-}"; then
      tl_compose stop >/dev/null 2>&1 || docker_unavailable
    fi
    prepare
    "$scripts/template-check.sh" snapshot start
    SECONDS=0
    # A database container left from before the app stopped declaring Prisma (its schema is still there) is an
    # orphan: it is removed, and its volume kept, so the data is back if the app declares it again.
    wait=()
    if tl_db_app; then wait=(--wait --wait-timeout "${STODA_READY_LIMIT:-600}")
    elif [[ -f prisma/schema.prisma ]]; then wait=(--remove-orphans); fi
    if [[ "$verb" == restart ]]; then wait=(--force-recreate ${wait[@]+"${wait[@]}"}); fi
    start_project "Your app didn't start, because Prisma couldn't apply one of its migrations. Your database is still there; nothing was wiped:" \
      "ask me to fix the migration Prisma names, then run /stoda:db-reset, which asks before it deletes this computer's data" \
      ${wait[@]+"${wait[@]}"}
    if [[ -f prisma/schema.prisma ]] && ! tl_db_app; then
      echo "note DATABASE_URL isn't set: your app has prisma/schema.prisma, but package.json no longer lists @prisma/adapter-pg in dependencies, so it runs without its database."
    fi
    echo "started in ${SECONDS}s"
    ;;
  reset-db)
    if ! tl_db_app; then
      tl_no_database
      exit 10
    fi
    SECONDS=0
    # Nothing runs while the bind sources are checked (as in restart); db's container goes so its volume can.
    tl_compose stop >/dev/null 2>&1 || docker_unavailable
    tl_compose rm -f -s db >/dev/null 2>&1 || docker_unavailable
    docker volume rm -f "${STODA_PROJECT}_pgdata" >/dev/null 2>&1 || docker_unavailable
    prepare
    "$scripts/template-check.sh" snapshot start
    start_project "Your app's database is wiped, but Prisma couldn't apply your app's migrations to it:" \
      "ask me to fix the migration Prisma names, then run /stoda:db-reset again" \
      --wait --wait-timeout "${STODA_READY_LIMIT:-600}"
    wait_ready
    if ! answer=$("$scripts/wait-health.sh" "http://localhost:$STODA_APP_PORT/" "${STODA_RESET_WAIT:-300}"); then
      echo "not-answering"
      echo "Your app's database is wiped and its migrations applied, but your app didn't answer afterwards (${answer#timeout })."
      echo "Next: /stoda:restart"
      exit 4
    fi
    out=$("$scripts/template-check.sh" start) || true
    if [[ "${out%%$'\n'*}" != ok ]]; then printf '%s\n' "$out"; exit 9; fi
    echo "reset in ${SECONDS}s"
    ;;
  stop) tl_compose stop ;;
  down) tl_compose down ;;
  is-running)
    services=$(tl_compose ps --status running --services 2>/dev/null) || docker_unavailable
    if grep -qx dev <<< "$services"; then echo running; else echo stopped; fi
    ;;
  port)
    published=$(tl_compose port net 3000 2>/dev/null | head -1) || published=
    published=${published##*:}
    if [[ "$published" =~ ^[1-9][0-9]{0,4}$ ]]; then echo "$published"; fi
    exit 0
    ;;
  image-ready)
    if docker image inspect "$STODA_IMAGE" >/dev/null 2>&1; then echo yes; else echo no; fi
    exit 0
    ;;
  logs)
    lines=${1:-50}
    [[ "$lines" =~ ^[1-9][0-9]{0,2}$ ]] || { echo "error lines '$lines' must be 1 to 999" >&2; exit 2; }
    tl_compose logs dev --tail="$lines" --no-color 2>&1 | tl_redact
    ;;
  exec)
    wait_ready
    rc=0
    tl_compose exec -T dev "$@" || rc=$?
    check_after exec "$rc"
    ;;
  npm)
    "$scripts/template-check.sh" snapshot npm
    wait_ready
    rc=0
    tl_compose exec -T dev npm "$@" || rc=$?
    check_after npm "$rc"
    ;;
  prisma)
    wait_ready
    tl_compose exec -T dev node_modules/.bin/prisma "$@"
    ;;
esac
