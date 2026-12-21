#!/usr/bin/env bash
# The one path from any app's skills to Docker. An app is what app-probe.sh says it is (a Git repository with a root
# package.json and a GitHub remote); how it was made is never read. Runs the plugin's compose/app.yml from the plugin's
# compose/ folder, with --project-directory there and --env-file /dev/null: Docker reads nothing from the app's folder.
# app-postgres.yml is added when Aegis's own detect_database_need (scripts/contract/) answers `needed`, and
# app-readonly.yml (the read-only .git, .claude and .stoda folders) unless STODA_HARDEN=0.
#   detect          the facts the run path uses, one `key value` per line
#   preflight       start_preflight alone (below), then `ok`: what start runs before it records the port, so a link
#                   is refused before anything is written, also when the app is already running
#   up              start_preflight, then stops the project if dev is running and starts net, init, dev and, for a
#                   database app, db; ends with "started in <n>s"
#   restart         the same, always stopping first and recreating every container
#                   up, restart and reset-db publish STODA_APP_PORT; when Docker refuses it because another app or
#                   program holds it, they move to the next free port, record it in .stoda/state.json, print
#                   `port-moved <old> <new>` and try again, 5 attempts in all (compose_up). When only recording the
#                   new port fails, the start goes on and ends with `note port-not-recorded <port>` (the port it
#                   publishes) before `started in`
# start_preflight, the first thing up, restart, reset-db and preflight do, before anything is stopped, removed or
#                   written: refuses a .git, .claude or .stoda that is a link (.stoda whatever STODA_HARDEN says: the
#                   plugin writes its state there) and an app with no dev script; makes .env from .env.example when
#                   .env is missing (mode 600, says so in a `note` line); makes the read-only folders exist; marks the
#                   repository (git config --local stoda.app true, which the run guard reads)
#   wait [secs]     waits for the dev server and Aegis's default health gate: / answering 200-499, asked as Aegis's
#                   health check arrives, with no viewer, for every app (database or not). Aegis asks /api/health only
#                   of a repository whose Stoda record declares its own database endpoint, which the plugin can't see.
#                   It asks the port the project publishes (else STODA_APP_PORT), and takes an answer only from a
#                   running dev container that has finished its install and boot (/tmp/stoda-ready), so a listener an
#                   install or boot step opened doesn't count. Each request is capped by the time left (at least 2s,
#                   and 5s for /), so `wait 0` is one attempt of a few seconds; curl's own failure is no answer.
#                   Prints one verdict line, then a block for each of this run's steps 2 to 4 that failed (see
#                   report_steps): `generate-failed`, `postbuild-failed`, `boot-failed`:
#                     healthy <secs>s <path> <code> port <upstream>
#                     exited <code> <install|boot|dev>     dev stopped (exit 1)
#                     unhealthy <secs>s <path> <code> port <upstream>   answers, but not by the rule (exit 2)
#                     timeout <secs>s <stage>              nothing listened in time (exit 3)
#                   and, when Docker gives no log for the blocks, one `report-warning` line (the verdict and exit
#                   code stand).
#   wait running    the already-running check start makes before it would stop the app: `not-running <state>`
#                   (exit 3) at once unless dev is running and ready; otherwise wait with STODA_RUNNING_WAIT (60), so a
#                   slow first compile isn't taken for a missing app
#   stop | down [-v]   stops the project, or removes its containers (and with -v its volumes); every service the
#                   plugin's files name, db included, whatever package.json declares now
#   is-running      running | stopped (dev)
#   port            the port net publishes on 127.0.0.1, or nothing; exits 0
#   image-ready     yes when the image is built, else no; exits 0
#   logs [n]        dev's last n lines (default 50), with .env values and token shapes masked
#   exec <args>     runs <args> in dev once it is ready
#   npm <args>      npm <args> in dev once it is ready
#   prisma <args>   Prisma's CLI in dev once it is ready and, for a database app, once db answers pg_isready; stdin is
#                   passed on (prisma db execute --stdin)
#   reset-db        a database app only: start_preflight, then removes db and its volume, starts again with --wait,
#                   waits for the health rule; ends with "reset in <n>s". Data is deleted: the skill asks first. Every
#                   failure after the wipe says the database is wiped
#   compose <args>  experiment only: any compose verb on this app's project
# stop, down, logs, is-running, port and wait also work on an app whose package.json has since broken (missing or not
# JSON) while its project has containers: the project is the folder's, not the manifest's.
# Refusals print a verdict, a line to relay and a Next: line:
#   exit 6  not an app: the app probe's lines
#   exit 7  refused <reason>: .git, .claude or .stoda is a link, or .claude/.stoda is not a folder; or no dev script
#   exit 3  not-running or not-ready (exec, npm, prisma)
#   exit 4  reset-db: the app didn't meet the health rule after the reset
#   exit 5  error docker-unavailable, error compose-up (the runtime answers, but Compose couldn't start the app), or
#           error port-busy (Docker refused 5 ports in a row)
#   exit 10 reset-db: no-database
# Environment: STODA_APP_PORT (default: recorded in .stoda/state.json, else 3001), STODA_HARDEN (1), STODA_BOOT_STRICT
# (0; 1: a failed stoda:boot stops the start, as it stops a deploy), STODA_VIEWER_EMAIL (default: git's user.email,
# else builder@example.com; empty: no viewer), STODA_READY_LIMIT (600).
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
# shellcheck source=port-lib.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/port-lib.sh"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
compose_dir=$(cd "$scripts/../compose" && pwd -P)

usage="usage: app-run.sh detect | preflight | up | restart | wait [secs|running] | stop | down [-v] | is-running | port | image-ready | logs [n] | exec <args> | npm <args> | prisma <args> | reset-db"
verb=${1:-}
case "$verb $#" in
  "detect 1" | "preflight 1" | "up 1" | "restart 1" | "reset-db 1" | "stop 1" | "down 1" | "down 2" | "is-running 1" | "port 1" \
    | "image-ready 1" | "logs 1" | "logs 2" | "wait 1" | "wait 2") ;;
  exec\ * | npm\ * | prisma\ * | compose\ *) (( $# >= 2 )) || { echo "$usage" >&2; exit 2; } ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
shift

probe=$("$scripts/app-probe.sh")
# An app whose package.json broke after it started: only the verbs that look at or stop its project go on, and only
# when the project has containers (checked below, once its name is known).
broken_manifest=
if [[ "$probe" != app ]]; then
  case "$verb ${probe%%$'\n'*}" in
    "stop no-app no-package-json" | "stop no-app bad-package-json" | "down no-app no-package-json" \
      | "down no-app bad-package-json" | "logs no-app no-package-json" | "logs no-app bad-package-json" \
      | "is-running no-app no-package-json" | "is-running no-app bad-package-json" | "port no-app no-package-json" \
      | "port no-app bad-package-json" | "wait no-app no-package-json" | "wait no-app bad-package-json")
      [[ -z "$stoda_app_root" ]] || broken_manifest=1 ;;
  esac
  if [[ -z "$broken_manifest" ]]; then
    # port and image-ready answer in a `!` injection: outside an app they print nothing.
    if [[ "$verb" == port || "$verb" == image-ready ]]; then exit 0; fi
    printf '%s\n' "$probe"
    exit 6
  fi
fi
root=$stoda_app_root

sha256() { if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# The Compose project: stoda-<folder name>-<first 8 hex digits of the SHA-256 of its path>, so two apps with the same
# folder name share no container or volume.
name=$(printf '%s' "${root##*/}" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '-')
STODA_PROJECT="stoda-${name:0:40}-$(printf '%s' "$root" | sha256 | cut -c1-8)"
# The image tag follows the Dockerfile, so a moved pin builds a new image.
STODA_IMAGE="stoda-template-dev:$(sha256 < "${STODA_TEMPLATE_DOCKERFILE:-$compose_dir/Dockerfile.template}" | cut -c1-12)"
STODA_APP_DIR=$root
STODA_COMPOSE_DIR=$compose_dir
STODA_UID=$(id -u)
STODA_GID=$(id -g)
valid_port() { [[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )); }
valid_port "${STODA_APP_PORT:-}" || STODA_APP_PORT=$("$scripts/app-state.sh" get app_port)
valid_port "$STODA_APP_PORT" || STODA_APP_PORT=3001
STODA_HARDEN=${STODA_HARDEN:-1}
if [[ -z "${STODA_VIEWER_EMAIL+x}" ]]; then
  STODA_VIEWER_EMAIL=$(git config user.email 2>/dev/null || true)
  [[ -n "$STODA_VIEWER_EMAIL" ]] || STODA_VIEWER_EMAIL=builder@example.com
fi
STODA_BOOT_STRICT=${STODA_BOOT_STRICT:-0}

# The contract's facts, from Aegis's own rules, through database-need.sh (a plain sh, as Aegis runs them).
database_need=$("$scripts/database-need.sh") || database_need="indeterminate detection_failed"
read -r database_need database_reason <<< "$database_need" || true
has_db=; [[ "$database_need" == needed ]] && has_db=1
# "1" when package.json's script $1 is a string with something in it; nothing for any other manifest, a broken one
# or one whose "scripts" isn't an object.
script_declared() {
  jq -r --arg s "$1" 'try (if (.scripts | type) == "object" and (.scripts[$s] | type) == "string"
    and (.scripts[$s] | test("[^[:space:]]")) then "1" else "" end) catch ""' package.json 2>/dev/null || true
}
STODA_BOOT=$(script_declared stoda:boot)
has_dev=$(script_declared dev)
# Build output the dev server writes stays in a volume, off the shared folder. The one place a framework is named, and
# only to pick a folder: any other app keeps its output where its tool puts it.
if jq -e '(.dependencies.next // .devDependencies.next) != null' package.json >/dev/null 2>&1; then STODA_CACHE_TARGET=/app/.next
elif jq -e '(.dependencies["@sveltejs/kit"] // .devDependencies["@sveltejs/kit"]) != null' package.json >/dev/null 2>&1; then STODA_CACHE_TARGET=/app/.svelte-kit
else STODA_CACHE_TARGET=/tmp/stoda-cache; fi
# Aegis's default health gate, for every app: / answering 200-499 with no viewer (ADR-035 Decision 3).
health_path=/ health_ok='^[234][0-9][0-9]$'
export STODA_PROJECT STODA_IMAGE STODA_APP_DIR STODA_COMPOSE_DIR STODA_UID STODA_GID STODA_APP_PORT STODA_VIEWER_EMAIL \
  STODA_BOOT STODA_BOOT_STRICT STODA_CACHE_TARGET
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_ENV_FILES COMPOSE_PROFILES COMPOSE_PATH_SEPARATOR DOCKER_DEFAULT_PLATFORM

# The verbs that only look at or stop a project name every service the plugin's files have, db included: a database
# the app had when it started stays part of its project after package.json stops declaring one.
all_services=
case "$verb" in stop | down | logs | is-running | port | wait) all_services=1 ;; esac

compose() {
  local files=(-f "$compose_dir/app.yml")
  [[ -z "$has_db$all_services" ]] || files+=(-f "$compose_dir/app-postgres.yml")
  [[ "$STODA_HARDEN" == 0 ]] || files+=(-f "$compose_dir/app-readonly.yml")
  (cd "$compose_dir" && docker compose -p "$STODA_PROJECT" "${files[@]}" --project-directory "$compose_dir" --env-file /dev/null "$@")
}

refuse() { echo "refused $1"; echo "$2"; echo "Next: ${3:-/stoda:start}"; exit 7; }

if [[ -n "$broken_manifest" ]] \
  && [[ -z "$(docker ps -aq --filter "label=com.docker.compose.project=$STODA_PROJECT" 2>/dev/null < /dev/null | head -1)" ]]; then
  [[ "$verb" != port ]] || exit 0
  printf '%s\n' "$probe"
  exit 6
fi

docker_unavailable() {
  echo "error docker-unavailable"
  echo "The container runtime stopped answering; open it and try again."
  echo "Next: /stoda:start"
  exit 5
}

# Compose couldn't start the app: says whether the runtime stopped answering or Compose itself failed, and, after
# reset-db's wipe ($wiped), that the database is already wiped. Any other exit after the wipe says so too (an EXIT
# trap in reset-db: `error reset-incomplete`).
wiped='' wipe_told=''
compose_up_failed() {
  local category=compose-up
  [[ -z "$wiped" ]] || wipe_told=1
  docker info >/dev/null 2>&1 < /dev/null || category=docker-unavailable
  echo "error $category"
  if [[ -n "$wiped" ]]; then
    if [[ "$category" == docker-unavailable ]]; then
      echo "Your app's database is wiped, but the container runtime stopped answering before your app started again."
    else
      echo "Your app's database is wiped, but the container runtime couldn't start your app again."
    fi
  elif [[ "$category" == docker-unavailable ]]; then
    echo "The container runtime stopped answering; open it and try again."
  else
    echo "The container runtime couldn't start your app."
  fi
  if [[ "$category" == docker-unavailable ]]; then echo "Next: /stoda:start"; else echo "Next: /stoda:logs"; fi
  exit 5
}

# Did the `compose up` whose output is in file $1 fail because Docker couldn't publish STODA_APP_PORT, something else
# already holding it? Only Docker's bind wording around this port's endpoint counts, so no other failure (a
# `dial tcp ... connect: address already in use`, say) is taken for a busy port:
#   Bind for 127.0.0.1:<p> failed: port is already allocated            another container (Docker Desktop, Linux)
#   ports are not available: exposing port TCP 127.0.0.1:<p> -> ... bind: address already in use
#                                                                         another program (Docker Desktop)
#   listen tcp4 127.0.0.1:<p>: bind: address already in use              another program (Docker Engine's proxy)
#   failed to bind host port for 127.0.0.1:<p>:...: address already in use
#                                                                         another program (Docker Engine 28 and later)
port_refused() {
  local e="127\.0\.0\.1:$STODA_APP_PORT"
  grep -qE "Bind for $e failed: port is already allocated|ports are not available: exposing port TCP $e -> .*bind: address already in use|listen tcp4? $e: bind: address already in use|failed to bind host port (for )?$e:.*address already in use" "$1" 2>/dev/null
}

# The retry's log, made before anything is stopped or wiped (a start that can't make it changes nothing) and removed
# when this script ends.
up_log=
prepare_up_log() {
  up_log=$(mktemp "${TMPDIR:-/tmp}/stoda-up.XXXXXX") || compose_up_failed
  trap 'rm -f "$up_log"' EXIT
}

# `compose up -d <flags>` on STODA_APP_PORT (ADR-035 Story 20: two starts at once must not publish the same port, and
# Docker's bind is what decides). When Docker refuses the port (port_refused), it removes what the attempt created
# (compose down; volumes kept), moves to the next free port (port-lib.sh next_free_port), records it in
# .stoda/state.json, prints `port-moved <old> <new>` and tries again: 5 attempts in all, then error port-busy. Any other
# failure is compose_up_failed's, as before. Compose's own output goes to stderr, as it did.
compose_up() {
  local attempt=1 rc log=$up_log next unrecorded=''
  [[ -n "$log" ]] || prepare_up_log
  log=$up_log
  while :; do
    rc=0
    compose up -d "$@" > "$log" 2>&1 < /dev/null || rc=$?
    cat "$log" >&2
    if (( rc == 0 )); then
      # The app runs on the port Docker took; only recording it failed, so say which port that is.
      if [[ -n "$unrecorded" ]]; then echo "note port-not-recorded $STODA_APP_PORT"; fi
      return 0
    fi
    if ! port_refused "$log"; then compose_up_failed; fi
    compose down --remove-orphans >/dev/null 2>&1 < /dev/null || true
    next=$(next_free_port "$STODA_APP_PORT" "$STODA_PROJECT")
    if (( attempt >= 5 )) || [[ -z "$next" ]]; then
      echo "error port-busy"
      [[ -z "$wiped" ]] || wipe_told=1
      if [[ -n "$wiped" ]]; then echo "Your app's database is wiped, but Docker refused every port I tried for your app ($attempt), because other apps or programs on this computer hold them."
      else echo "Docker refused every port I tried for your app ($attempt), because other apps or programs on this computer hold them."; fi
      echo "Next: stop an app you don't need (/stoda:stop in its folder), then run /stoda:start"
      exit 5
    fi
    unrecorded=''
    "$scripts/app-state.sh" set app_port "$next" >/dev/null 2>&1 || unrecorded=1
    echo "port-moved $STODA_APP_PORT $next"
    STODA_APP_PORT=$next
    attempt=$((attempt + 1))
  done
}

# Prints stdin with secrets masked: save-lib.sh's mask_env, with the app's own .env files.
redact() {
  # shellcheck source=save-lib.sh source-path=SCRIPTDIR
  (source "$scripts/save-lib.sh" && mask_env)
}

# The read-only folders must be real folders (or not exist yet): Docker would otherwise follow a link out of the app's
# folder. Checks only; writes nothing.
check_readonly() {
  local path
  for path in .git .claude; do
    [[ ! -L "$path" ]] || refuse link "$path in your app's folder is a link to somewhere else, so I won't start the app with it. Remove the link (ask me to if you like), then try again."
  done
  for path in .claude .stoda; do
    [[ -d "$path" || ! -e "$path" ]] || refuse not-a-folder "$path in your app's folder should be a folder, so I won't start the app. Remove it and try again."
  done
}

# The read-only folders exist before Compose runs: Docker would otherwise create one as root. .stoda is the plugin's
# own and stays out of git. Runs after check_readonly.
prepare_readonly() {
  local exclude
  mkdir -p .claude .stoda
  exclude=$(git rev-parse --git-path info/exclude)
  mkdir -p "${exclude%/*}"
  [[ -f "$exclude" ]] || : > "$exclude"
  grep -qxF -- /.stoda/ "$exclude" || printf '/.stoda/\n' >> "$exclude"
}

# Marks the repository as one Stoda runs: the run guard (hooks/run-guard.sh) acts only where this is set.
mark_app() {
  [[ "$(git config --local --get stoda.app 2>/dev/null || true)" == true ]] || git config --local stoda.app true
}

# The shared start preflight (see the header): the first thing up, restart, reset-db and preflight do, before anything
# is stopped, removed or written. .stoda is checked whatever STODA_HARDEN says: the plugin writes its state there.
# Everything it refuses is checked before it writes anything, so a refused app is left as it was.
start_preflight() {
  [[ ! -L .stoda ]] || refuse link ".stoda in your app's folder is a link to somewhere else, so I won't start the app with it. Remove the link (ask me to if you like), then try again."
  [[ "$STODA_HARDEN" == 0 ]] || check_readonly
  [[ -n "$has_dev" ]] || refuse no-dev-script "Your app's package.json has no \"dev\" script, so I can't run it on this computer." "ask me to add a dev script to package.json"
  [[ "$STODA_HARDEN" == 0 ]] || prepare_readonly
  if [[ ! -e .env && ! -L .env && -f .env.example && ! -L .env.example ]]; then
    (umask 077 && cp .env.example .env)
    echo "note created .env from .env.example"
  fi
  mark_app
}

dev_state() {
  local id
  id=$(compose ps -aq dev 2>/dev/null < /dev/null | head -1)
  [[ -n "$id" ]] || { echo "missing 0"; return; }
  docker inspect --format '{{.State.Status}} {{.State.ExitCode}}' "$id" 2>/dev/null || echo "missing 0"
}

dev_running() { compose ps --status running --services 2>/dev/null < /dev/null | grep -qx dev; }

# Waits until dev's install and boot have finished (/tmp/stoda-ready in the container's own /tmp) and, for a database
# app, db answers pg_isready.
wait_ready() {
  local limit=${STODA_READY_LIMIT:-600}
  SECONDS=0
  while :; do
    if ! dev_running; then
      echo "not-running"
      echo "Your app isn't running, so I can't run that in it yet."
      echo "Next: /stoda:start"
      exit 3
    fi
    if compose exec -T dev test -f /tmp/stoda-ready < /dev/null 2>/dev/null; then
      if [[ -z "$has_db" ]] || compose exec -T db pg_isready -h localhost -U app -d app -q < /dev/null 2>/dev/null; then return 0; fi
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

# The last STODA_LOG_TAIL (2000) lines of dev's log, from this run's `stoda: installing packages` on when it's among
# them. Bounded, so a long-running app's log is never read whole. Fails when Docker gives no log.
run_log() {
  local tail
  tail=$(compose logs dev --no-color --no-log-prefix --tail "${STODA_LOG_TAIL:-2000}" 2>/dev/null < /dev/null) || return 1
  awk '/^stoda: installing packages$/ { n = 0 } { line[++n] = $0 } END { for (i = 1; i <= n; i++) print line[i] }' <<< "$tail"
}

# The lines of log $1 from the last `stoda: running <step>` line starting with $2 to the line $3, redacted, printable,
# at most 15.
step_lines() {
  awk -v start="$2" -v stop="$3" 'index($0, start) == 1 { n = 0; on = 1; next } $0 == stop { on = 0; next }
       on { line[++n] = $0 } END { for (i = 1; i <= n; i++) print line[i] }' <<< "$1" \
    | redact | { grep -v '^[[:space:]]*$' || true; } | tr -c '[:print:]\n\t' '?' | tail -n 15
}

report_warning="report-warning Docker didn't give me your app's log, so I can't show whether, or how, a setup step failed."

# Prints a block for each of this run's steps 2 to 4 that failed (ADR-035 Decision 3: reported with its last lines,
# secrets masked): `generate-failed`, `postbuild-failed`, `boot-failed`, each followed by a sentence and the step's
# last lines. In a running dev, a step failed when dev's command left its marker (/tmp/stoda-<step>-failed): the
# markers are read first, and the log only when one is there. When dev isn't running (a strict boot stopped it, say),
# the bounded log's failure lines say it. $1 is the wait's exit code: 1 means dev stopped. Never fails the command:
# when Docker gives no log, one `report-warning` line says so, and the caller keeps its verdict and exit code.
report_steps() {
  local log='' have_log='' step failed=() start stop header sentence
  if dev_running; then
    for step in generate postbuild boot; do
      if compose exec -T dev test -f "/tmp/stoda-$step-failed" < /dev/null 2>/dev/null; then failed+=("$step"); fi
    done
    (( ${#failed[@]} > 0 )) || return 0
    if log=$(run_log); then have_log=1; fi
  else
    log=$(run_log) || { echo "$report_warning"; return 0; }
    have_log=1
    grep -qxF "stoda: prisma generate failed" <<< "$log" && failed+=(generate)
    grep -qxF "stoda: postbuild failed" <<< "$log" && failed+=(postbuild)
    grep -qxF "stoda: boot failed" <<< "$log" && failed+=(boot)
  fi
  for step in ${failed[@]+"${failed[@]}"}; do
    case "$step" in
      generate)
        start="stoda: running prisma generate" stop="stoda: prisma generate failed" header=generate-failed
        sentence="Your app's prisma generate step failed, so your app runs with the Prisma client it already had, if any. Its last lines:" ;;
      postbuild)
        start="stoda: running postbuild" stop="stoda: postbuild failed" header=postbuild-failed
        sentence="Your app's postbuild step failed (it makes the files stoda:boot runs), and Stoda went on without it. Its last lines:" ;;
      boot)
        start="stoda: running stoda:boot" stop="stoda: boot failed" header=boot-failed
        if [[ "${1:-0}" == 1 ]]; then
          sentence="Your app's stoda:boot step failed. Its last lines:"
        else
          sentence="Your app's stoda:boot step failed, so your app is running without it (its database may have no tables or data). Its last lines:"
        fi ;;
    esac
    echo "$header"
    echo "$sentence"
    if [[ -n "$have_log" ]]; then step_lines "$log" "$start" "$stop" || true; fi
  done
  [[ -n "$have_log" ]] || echo "$report_warning"
}

# up and restart: nothing in the container runs while the bind sources are checked.
start_project() {
  local live wait=()
  start_preflight
  prepare_up_log
  if [[ "$1" == restart ]]; then
    compose stop >/dev/null 2>&1 < /dev/null || docker_unavailable
  else
    live=$(compose ps --services --status running --status paused --status restarting 2>/dev/null < /dev/null) || docker_unavailable
    if grep -qx dev <<< "$live"; then compose stop >/dev/null 2>&1 < /dev/null || docker_unavailable; fi
  fi
  SECONDS=0
  wait=(--remove-orphans)
  [[ -z "$has_db" ]] || wait+=(--wait --wait-timeout "${STODA_READY_LIMIT:-600}")
  [[ "$1" != restart ]] || wait+=(--force-recreate)
  compose_up "${wait[@]}"
  echo "started in ${SECONDS}s"
}

# Seconds for one request: $1, capped by what is left of limit $2 (SECONDS counts from the wait's start), and never
# under $3, so a last attempt still gets its floor.
request_cap() {
  local left=$(( $2 - SECONDS ))
  (( left < $1 )) || left=$1
  (( left >= $3 )) || left=$3
  echo "$left"
}

# Waits for Aegis's health rule; prints the verdict line and exits with its code (see wait above).
wait_health() {
  local limit=$1 status exit_code info up code stage=install answered_at='' ready=''
  SECONDS=0
  while :; do
    read -r status exit_code <<< "$(dev_state)"
    if [[ "$status" == exited || "$status" == dead ]]; then
      case "$exit_code" in 41) stage=install ;; 43) stage=boot ;; *) stage=dev ;; esac
      echo "exited $exit_code $stage"; return 1
    fi
    # An answer counts only from a running dev that has finished its install and boot.
    if [[ -z "$ready" && "$status" == running ]] && compose exec -T dev test -f /tmp/stoda-ready < /dev/null 2>/dev/null; then
      ready=1
    fi
    if [[ -n "$ready" ]]; then
      info=$(curl -s --max-time "$(request_cap 3 "$limit" 2)" "http://127.0.0.1:$STODA_APP_PORT/__stoda/local" 2>/dev/null) || info=
      up=$(jq -r '.upstream.port // "-"' <<< "$info" 2>/dev/null || echo -)
      [[ -n "$up" ]] || up=-
      if [[ "$up" != - ]]; then
        stage=health
        # curl prints the status it read even when the response then hangs and it gives up: only a whole answer counts.
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time "$(request_cap 20 "$limit" 5)" -H 'x-stoda-local-anonymous: 1' \
          "http://127.0.0.1:$STODA_APP_PORT$health_path" 2>/dev/null) || code=
        if [[ "$code" =~ $health_ok ]]; then echo "healthy ${SECONDS}s $health_path $code port $up"; return 0; fi
        # A server that answers outside the rule gets a grace period: a dev server compiles its first page slowly.
        if [[ "$code" =~ ^[1-5][0-9][0-9]$ ]]; then
          answered_at=${answered_at:-$SECONDS}
          if (( SECONDS - answered_at >= ${STODA_UNHEALTHY_GRACE:-45} )); then echo "unhealthy ${SECONDS}s $health_path $code port $up"; return 2; fi
        fi
      fi
    fi
    if (( SECONDS >= limit )); then echo "timeout ${SECONDS}s $stage"; return 3; fi
    sleep "${STODA_POLL_INTERVAL:-2}"
  done
}

case "$verb" in
  detect)
    echo "root $root"
    echo "project $STODA_PROJECT"
    echo "database $database_need${database_reason:+ $database_reason}"
    echo "boot ${STODA_BOOT:-0}"
    echo "dev ${has_dev:-0}"
    echo "health $health_path"
    echo "cache $STODA_CACHE_TARGET"
    echo "port $STODA_APP_PORT"
    ;;
  preflight) start_preflight; echo ok ;;
  up | restart) start_project "$verb" ;;
  wait)
    limit=${1:-${STODA_READY_LIMIT:-600}}
    if [[ "$limit" == running ]]; then
      # The already-running check start makes before it would stop the app: a dev that isn't running and ready says so
      # at once; one that is gets a longer, bounded wait, since a dev server can take a while to compile a page.
      read -r status _ <<< "$(dev_state)"
      if [[ "$status" != running ]] || ! compose exec -T dev test -f /tmp/stoda-ready < /dev/null 2>/dev/null; then
        echo "not-running $status"
        exit 3
      fi
      limit=${STODA_RUNNING_WAIT:-60}
    fi
    [[ "$limit" =~ ^[0-9]{1,5}$ ]] || { echo "$usage" >&2; exit 2; }
    # The port the project publishes, so the answer is this app's whatever state.json says.
    p=$(compose port net 3999 2>/dev/null < /dev/null | head -1) || p=
    p=${p##*:}
    if valid_port "$p"; then STODA_APP_PORT=$p; fi
    rc=0
    wait_health "$limit" || rc=$?
    report_steps "$rc" || echo "$report_warning"
    exit "$rc"
    ;;
  reset-db)
    if [[ -z "$has_db" ]]; then
      echo "no-database"
      echo "Stoda doesn't give this app a database (${database_reason:-no database found}), so there is nothing to reset."
      echo "Next: /stoda:status"
      exit 10
    fi
    start_preflight
    prepare_up_log
    SECONDS=0
    compose stop >/dev/null 2>&1 < /dev/null || docker_unavailable
    compose rm -f -s db >/dev/null 2>&1 < /dev/null || docker_unavailable
    docker volume rm -f "${STODA_PROJECT}_pgdata" >/dev/null 2>&1 || docker_unavailable
    wiped=1
    # Any exit after this point without its own wipe-aware outcome still says the database is gone. This trap
    # replaces prepare_up_log's, so it removes the retry's log too.
    trap 'rc=$?; rm -f "$up_log"; if (( rc != 0 )) && [[ -z "$wipe_told" ]]; then
      echo "error reset-incomplete"
      echo "Your app'"'"'s database is wiped, but something failed after that, so I can'"'"'t say whether your app is back."
      echo "Next: /stoda:status"
    fi' EXIT
    compose_up --remove-orphans --wait --wait-timeout "${STODA_READY_LIMIT:-600}"
    rc=0
    verdict=$(wait_health "${STODA_RESET_WAIT:-300}") || rc=$?
    if (( rc != 0 )); then
      echo "not-answering"
      echo "Your app's database is wiped, but your app didn't come back afterwards ($verdict)."
      report_steps "$rc" || echo "$report_warning"
      echo "Next: /stoda:logs"
      wipe_told=1
      exit 4
    fi
    report_steps 0 || echo "$report_warning"
    echo "reset in ${SECONDS}s"
    ;;
  stop) compose stop ;;
  down) compose down "$@" ;;
  is-running)
    services=$(compose ps --status running --services 2>/dev/null < /dev/null) || docker_unavailable
    if grep -qx dev <<< "$services"; then echo running; else echo stopped; fi
    ;;
  port)
    p=$(compose port net 3999 2>/dev/null < /dev/null | head -1) || p=
    p=${p##*:}
    if [[ "$p" =~ ^[1-9][0-9]{0,4}$ ]]; then echo "$p"; fi
    exit 0
    ;;
  image-ready)
    if docker image inspect "$STODA_IMAGE" >/dev/null 2>&1; then echo yes; else echo no; fi
    exit 0
    ;;
  logs)
    lines=${1:-50}
    [[ "$lines" =~ ^[1-9][0-9]{0,2}$ ]] || { echo "error lines '$lines' must be 1 to 999" >&2; exit 2; }
    compose logs dev --tail="$lines" --no-color 2>&1 < /dev/null | redact
    ;;
  exec)
    wait_ready
    compose exec -T dev "$@"
    ;;
  npm)
    wait_ready
    compose exec -T dev npm "$@"
    ;;
  prisma)
    wait_ready
    compose exec -T dev node_modules/.bin/prisma "$@"
    ;;
  # Experiment only: any compose verb on this app's project, with the read-only folders prepared.
  compose)
    [[ ! -L .stoda ]] || refuse link ".stoda in your app's folder is a link to somewhere else, so I won't start the app with it. Remove the link (ask me to if you like), then try again."
    [[ "$STODA_HARDEN" == 0 ]] || prepare_readonly
    compose "$@"
    ;;
esac
