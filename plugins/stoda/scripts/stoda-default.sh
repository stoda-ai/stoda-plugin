# shellcheck shell=bash
# The Stoda-wide default (ADR-035 Decision 12), read from config/stoda.md.
#
# There are no client profiles (ADR-035 Story 5): every folder reads this default, a template app and an
# old-template app alike.
#
# The runtime is chosen by the OS: Docker Desktop under WSL, none named on other Linux; on a Mac, whichever of OrbStack and Docker Desktop is
# installed, the running one when both are, and config/stoda.md's mac_runtime when neither is (or neither runs).

stoda_default_dir=$(cd "${BASH_SOURCE[0]%/*}" && pwd)

# Is this Linux under WSL?
stoda_on_wsl() {
  [[ "$(uname -s)" == Linux ]] &&
    { [[ -n "${WSL_INTEROP:-}" ]] || grep -Eqi 'microsoft|wsl' /proc/sys/kernel/osrelease 2>/dev/null; }
}

# Does the Mac have app $1 (OrbStack or Docker), in /Applications or ~/Applications? STODA_FS_ROOT is for tests.
stoda_mac_has() {
  [[ -d "${STODA_FS_ROOT:-}/Applications/$1.app" || -d "$HOME/Applications/$1.app" ]]
}

# What the running engine is: orbstack, docker-desktop, other, or nothing when `docker info` doesn't answer within
# 5 s. macOS has no `timeout`, so the call is bounded here.
stoda_running_runtime() {
  command -v docker >/dev/null || return 0
  local out pid tenths
  out=$(mktemp "${TMPDIR:-/tmp}/stoda-runtime.XXXXXX") || return 0
  docker info --format '{{.OperatingSystem}}' > "$out" 2>/dev/null &
  pid=$!
  for (( tenths = 0; tenths < 50; tenths++ )); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rm -f "$out"
    return 0
  fi
  if wait "$pid"; then
    case "$(tr '[:upper:]' '[:lower:]' < "$out")" in
      *orbstack*) echo orbstack ;;
      *'docker desktop'*) echo docker-desktop ;;
      *) echo other ;;
    esac
  fi
  rm -f "$out"
}

# The runtime by OS: orbstack or docker-desktop, or nothing on a computer that is neither a Mac nor WSL (Linux
# with Docker Engine, as in CI), where no runtime is named and `wait-docker.sh` checks no engine's name.
stoda_runtime_by_os() {
  if [[ "$(uname -s)" != Darwin ]]; then
    if stoda_on_wsl; then echo docker-desktop; fi
    return 0
  fi
  local orb=no desktop=no running
  stoda_mac_has OrbStack && orb=yes
  stoda_mac_has Docker && desktop=yes
  if [[ $orb == yes && $desktop == no ]]; then echo orbstack; return 0; fi
  if [[ $orb == no && $desktop == yes ]]; then echo docker-desktop; return 0; fi
  if [[ $orb == yes ]]; then
    running=$(stoda_running_runtime)
    if [[ "$running" == orbstack || "$running" == docker-desktop ]]; then echo "$running"; return 0; fi
  fi
  stoda_default_value mac_runtime
}

# Prints the default's value for key $1 (runtime: by OS), or nothing when it has none.
stoda_default_value() {
  if [[ "$1" == runtime ]]; then
    stoda_runtime_by_os
    return 0
  fi
  awk -F'|' -v key="$1" '{ k = $2; gsub(/^ +| +$/, "", k) } k == key { v = $3; gsub(/^ +| +$/, "", v); print v; exit }' \
    "$stoda_default_dir/../config/stoda.md" 2>/dev/null || true
}
