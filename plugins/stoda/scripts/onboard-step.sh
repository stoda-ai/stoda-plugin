#!/usr/bin/env bash
# Fixed action vocabulary. Human authentication, elevation and reboot remain explicit.
set -euo pipefail
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
# The runtime is the OS's (ADR-035 Decision 12): on a Mac it may be OrbStack, which the runtime action opens.
runtime=$("$scripts/config-value.sh" runtime)
case "${1:-}" in
  tools)
    case "$(uname -s)" in
      Darwin)
        command -v brew >/dev/null || { echo 'needs-user-action: install Homebrew in Terminal, then rerun setup.'; exit 1; }
        # Homebrew's installer brings the developer tools; without them git is Apple's stub (onboard-state.sh).
        if command -v xcode-select >/dev/null && ! xcode-select -p >/dev/null 2>&1; then
          echo 'needs-user-action: run xcode-select --install in Terminal, then rerun setup.'
          exit 1
        fi
        for tool in git gh jq curl; do command -v "$tool" >/dev/null || brew install "$tool"; done ;;
      Linux)
        [[ -n "${WSL_INTEROP:-}" ]] || grep -qi microsoft /proc/sys/kernel/osrelease || exit 1
        echo 'needs-user-action: in Ubuntu Terminal run sudo apt-get update && sudo apt-get install -y git gh jq curl, then rerun setup.'
        exit 1 ;;
      *) exit 1 ;;
    esac ;;
  runtime)
    case "$(uname -s)" in
      Darwin)
        if [[ "$runtime" == orbstack ]]; then
          open -a OrbStack
          echo 'Complete OrbStack prompts. Then rerun /stoda:setup.'
          exit 0
        fi
        if [[ ! -d "$fs_root/Applications/Docker.app" && ! -d "$HOME/Applications/Docker.app" ]]; then
          command -v brew >/dev/null || { echo 'needs-user-action: install Homebrew first'; exit 1; }
          brew install --cask docker-desktop
        fi
        open -a Docker ;;
      Linux)
        command -v powershell.exe >/dev/null || { echo 'needs-user-action: run Docker Desktop on Windows'; exit 1; }
        powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$scripts/windows-runtime.ps1")" -Install ;;
      *) exit 1 ;;
    esac
    echo 'Complete Docker Desktop prompts; on Windows enable Ubuntu WSL integration. Then rerun /stoda:setup.' ;;
  login)
    # Terminal interactive sign-in is also available through the existing device-code helper.
    exec "$scripts/setup-step.sh" login-start ;;
  *) echo 'usage: onboard-step.sh tools|runtime|login'; exit 2 ;;
esac
