#!/usr/bin/env bash
# Prints the value of one key from the Stoda-wide default (config/stoda.md, ADR-035 Decision 12), with the runtime
# chosen by the OS, or nothing when the default has no such key. There are no client profiles (ADR-035 Story 5).
# Always exits 0, so it is safe in a skill's `!` injection.
# Usage: config-value.sh <key>
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[[ $# -eq 1 && "$1" =~ ^[a-z_]{1,64}$ ]] || exit 0
# shellcheck source=stoda-default.sh source-path=SCRIPTDIR
source "$scripts/stoda-default.sh"
stoda_default_value "$1"
