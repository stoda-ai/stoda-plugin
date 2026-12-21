#!/usr/bin/env bash
# Where this computer is in setup. Since ADR-035 Story 7 setup has one path, the Stoda-wide default's (Decisions 12
# and 13), so this prints onboard-state.sh's lines; the client-specific Mac stages it printed before are removed.
# Kept by name for doctor-state.sh and the setup skill's older callers.
# Usage: setup-state.sh
set -euo pipefail
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/onboard-state.sh"
