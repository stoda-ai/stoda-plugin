#!/usr/bin/env bash
# Is OrbStack running? With a timeout above 0, opens OrbStack when it isn't and waits for it.
# Prints one verdict line and always exits 0, so it can run in a skill's `!` injection:
#   running                      `docker info` answers
#   not-running                  it doesn't, and the timeout was 0
#   started <seconds>s           it didn't; OrbStack was opened and came up
#   timeout <timeout>s           OrbStack was opened but `docker info` still fails
#   missing                      OrbStack could not be opened
#   error <reason>               a bad argument
# Usage: wait-docker.sh [timeout_s=120]   (STODA_POLL_INTERVAL overrides the 5 s interval,
# STODA_DOCKER_INFO_LIMIT the 10 s bound on each `docker info`)
set -euo pipefail

timeout=${1:-120}
interval=${STODA_POLL_INTERVAL:-5}
limit=${STODA_DOCKER_INFO_LIMIT:-10}

if [[ ! "$timeout" =~ ^[0-9]{1,4}$ ]]; then
  echo "error timeout '$timeout' is not a whole number of seconds"
  exit 0
fi

# A half-started OrbStack can leave `docker info` hanging; macOS has no `timeout`, so bound it here.
# The docker CLI is checked on every call: OrbStack installs it on first launch.
up() {
  command -v docker >/dev/null || return 1
  docker info >/dev/null 2>&1 &
  local pid=$! tenths
  for (( tenths = 0; tenths < limit * 10; tenths++ )); do
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid"
      return
    fi
    sleep 0.1
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  return 1
}

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
runtime=$("$scripts/config-value.sh" runtime)
if up; then
  if [[ "$runtime" == docker-desktop ]] && ! docker info --format '{{.OperatingSystem}}' 2>/dev/null | grep -qi 'docker desktop'; then
    echo 'error wrong-runtime: select Docker Desktop, then rerun /stoda:setup'
    exit 0
  fi
  echo running
  exit 0
fi
if (( timeout == 0 )); then
  echo not-running
  exit 0
fi
launch() {
  if [[ "$runtime" == docker-desktop ]]; then
    case "$(uname -s)" in
      Darwin) open -a Docker ;;
      Linux) powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$scripts/windows-runtime.ps1")" ;;
      *) return 1 ;;
    esac
  elif [[ "$runtime" == orbstack ]]; then open -a OrbStack
  else return 1; fi
}
if ! launch >/dev/null 2>&1; then
  echo missing
  exit 0
fi

SECONDS=0
until up; do
  if (( SECONDS >= timeout )); then
    echo "timeout ${timeout}s"
    exit 0
  fi
  sleep "$interval"
done
echo "started ${SECONDS}s"
