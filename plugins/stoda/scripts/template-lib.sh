# shellcheck shell=bash
# Sourced by template-compose.sh, template-check.sh and deploy-target.sh, after app-root.sh: a template app's container setup
# (ADR-035 Decision 3). Docker reads only the plugin's compose/ folder: the Compose file by absolute path, that
# folder as the project directory and the working directory, and --env-file /dev/null, with every variable the file
# names exported here. Nothing in the app's folder, which the container can write, reaches Docker on this computer.

: "${stoda_template_root?template-lib.sh is sourced after app-root.sh}"
tl_compose_dir=$(cd "${BASH_SOURCE[0]%/*}/../compose" && pwd -P)
tl_scripts_dir=$(cd "${BASH_SOURCE[0]%/*}" && pwd -P)

# The SHA-256 of stdin, in hex.
tl_sha256() {
  if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi
}

# The Compose project of the app at $1: stoda-<folder name>-<first 8 hex digits of the SHA-256 of its path>, so two
# apps with the same folder name share no container or volume. Compose takes lower-case letters, digits, - and _.
tl_project() {
  local name hash
  name=$(printf '%s' "${1##*/}" | tr '[:upper:]' '[:lower:]' | LC_ALL=C tr -c 'a-z0-9_-' '-')
  name=${name:0:40}
  hash=$(printf '%s' "$1" | tl_sha256)
  printf 'stoda-%s-%s\n' "$name" "${hash:0:8}"
}

# The image: its tag is the first 12 hex digits of the SHA-256 of the Dockerfile, so a moved pin builds a new image.
tl_image() {
  local hash
  hash=$(tl_sha256 < "${STODA_TEMPLATE_DOCKERFILE:-$tl_compose_dir/Dockerfile.template}")
  printf 'stoda-template-dev:%s\n' "${hash:0:12}"
}

# Exports what template-app.yml names, for the template app at $stoda_template_root. The port is the recorded one,
# else the default; the start skill records the one pick-port.sh chose before it runs `up`.
tl_export() {
  local port
  unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_ENV_FILES COMPOSE_PROFILES COMPOSE_PATH_SEPARATOR DOCKER_DEFAULT_PLATFORM
  port=$("${BASH_SOURCE[0]%/*}/app-state.sh" get app_port)
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || port=3001
  STODA_APP_DIR=$stoda_template_root
  STODA_APP_PORT=$port
  STODA_PROJECT=$(tl_project "$stoda_template_root")
  STODA_IMAGE=$(tl_image)
  STODA_UID=$(id -u)
  STODA_GID=$(id -g)
  export STODA_APP_DIR STODA_APP_PORT STODA_PROJECT STODA_IMAGE STODA_UID STODA_GID
}

# Does the app declare Prisma (ADR-035 Decision 7): @prisma/adapter-pg in package.json's dependencies? package.json
# is read with jq as data; a file jq cannot parse declares nothing.
tl_db_app() {
  [[ -f "$stoda_template_root/package.json" && ! -L "$stoda_template_root/package.json" ]] || return 1
  jq -e '(.dependencies | type == "object") and (.dependencies | has("@prisma/adapter-pg"))' \
    "$stoda_template_root/package.json" >/dev/null 2>&1
}

# Why a template app that doesn't declare Prisma has no database: no-package when prisma/schema.prisma is there and
# only the package was taken out, else no-database (an app made before the template shipped with one).
tl_no_db_state() {
  if [[ -e "$stoda_template_root/prisma/schema.prisma" ]]; then echo no-package; else echo no-database; fi
}

# That verdict, the line to relay and its Next:. Stoda creates an app's database on its first deploy only, so a
# database added later would leave the deployed app without one.
tl_no_database() {
  local state
  state=$(tl_no_db_state)
  echo "$state"
  if [[ "$state" == no-package ]]; then
    echo "Your app's package.json no longer lists @prisma/adapter-pg in dependencies, so your app runs without its database. Nothing was changed, and your data is still there."
    echo "Next: ask me to put @prisma/adapter-pg back in package.json's dependencies, then run /stoda:restart"
  else
    echo "This app has no database, and Stoda creates an app's database only on its first deploy, so one can't be added now. To keep data, make a new app from the current template."
    echo "Next: /stoda:new-app"
  fi
}

# docker compose for this app's project, run from the plugin's compose/ folder, with template-postgres.yml for an app
# that declares Prisma.
tl_compose() {
  local files=(-f "$tl_compose_dir/template-app.yml")
  if tl_db_app; then files+=(-f "$tl_compose_dir/template-postgres.yml"); fi
  (cd "$tl_compose_dir" && docker compose -p "$STODA_PROJECT" "${files[@]}" \
    --project-directory "$tl_compose_dir" --env-file /dev/null "$@")
}

# Is dev running?
tl_dev_running() {
  tl_compose ps --status running --services 2>/dev/null | grep -qx dev
}

# Did dev stop because a committed migration failed? Its command exits 43 for that and for nothing else.
tl_migrate_failed() {
  local id
  id=$(tl_compose ps -aq dev 2>/dev/null < /dev/null | head -1) || return 1
  [[ -n "$id" && "$(docker inspect --format '{{.State.ExitCode}}' "$id" 2>/dev/null)" == 43 ]]
}

# Sets tl_git_quiet to the -c options that empty every filter driver Git's configuration names and make every textconv
# plain cat, so a git command run with them starts no clean, smudge or process filter and no textconv program of the
# builder's on files the container wrote: each
# is a program that would read container-written bytes on this computer (ADR-035 Decision 9). External diff drivers
# stay off through --no-ext-diff, where a command prints a patch. The names come from configuration the container
# can't write, as long as tl_config_in_app prints nothing. Returns 1 for a driver name Git's -c can't spell.
tl_git_quiet_init() {
  local key name
  tl_git_quiet=()
  while IFS= read -r key; do
    name=${key#*.}
    name=${name%.*}
    [[ "$name" != *=* ]] || return 1
    case "$key" in
      filter.*) tl_git_quiet+=(-c "filter.$name.clean=" -c "filter.$name.smudge=" -c "filter.$name.process=" -c "filter.$name.required=false") ;;
      # An empty textconv is an error, not "none": cat hands Git the bytes as they are.
      diff.*) tl_git_quiet+=(-c "diff.$name.textconv=cat") ;;
    esac
  done < <(git -C "$stoda_template_root" config --name-only --get-regexp '^(filter\..+\.(clean|smudge|process)|diff\..+\.textconv)$' 2>/dev/null || true)
}

# Each Git configuration file in the app's folder outside .git, relative to the root: an include the container could
# rewrite, to name a filter after tl_git_quiet_init has read the names.
tl_config_in_app() {
  local top origin dir
  top=$(cd "$stoda_template_root" && pwd -P)
  git -C "$stoda_template_root" config --list --show-origin --name-only 2>/dev/null | cut -f1 | sed -n 's/^file://p' \
    | sort -u | while IFS= read -r origin; do
      [[ "$origin" == /* ]] || origin=$stoda_template_root/$origin
      dir=$(cd "$(dirname "$origin")" 2>/dev/null && pwd -P) || continue
      case "$dir/" in
        "$top/.git/"*) ;;
        "$top/"*) origin=$dir/${origin##*/}; printf '%s\n' "${origin#"$top"/}" ;;
      esac
    done
}

# Prints stdin with secrets redacted, for any output a skill relays into the chat: save-lib.sh's mask_env, with the
# app's own .env files.
tl_redact() {
  # shellcheck source=save-lib.sh source-path=SCRIPTDIR
  (cd "$stoda_template_root" && source "$tl_scripts_dir/save-lib.sh" && mask_env)
}
