#!/usr/bin/env bash
# Read-only readiness. Stage status is derived from reality, not a saved completion flag.
set -euo pipefail
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "$scripts/app-root.sh"
# shellcheck source=stoda-default.sh source-path=SCRIPTDIR
source "$scripts/stoda-default.sh"
# One path, the Stoda-wide default (ADR-035 Decisions 12 and 13): `defaults ok stoda`, the runtime by OS (on a Mac a
# running OrbStack or Docker Desktop, named as found; under WSL Docker Desktop), and no repository access line: no app
# needs a client template. No client profile is read (Story 7).
echo 'defaults ok stoda'
platform=$(uname -s)
case "$platform" in
  Darwin) echo 'platform ok macos' ;;
  Linux)
    if [[ -n "${WSL_INTEROP:-}" ]] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then echo 'platform ok wsl';
    else echo 'platform blocked requires-wsl-on-windows'; fi ;;
  *) echo 'platform blocked unsupported'; exit 0 ;;
esac
# On a Mac without the developer tools (`xcode-select -p` fails), /usr/bin/git is Apple's stub, and running it opens
# their install popup: git counts as missing and is never run (as the Mac stages did before ADR-035 Story 7).
git_usable=yes
if [[ "$platform" == Darwin ]] && command -v xcode-select >/dev/null && ! xcode-select -p >/dev/null 2>&1; then
  git_usable=no
fi
for tool in git gh jq curl; do
  if [[ "$tool" == git && "$git_usable" == no ]]; then echo 'git todo missing'
  elif command -v "$tool" >/dev/null; then echo "$tool ok present"; else echo "$tool todo missing"; fi
done
# No `docker compose` call here: in a template app this runs in the app's folder, where the plugin runs Compose only
# on its own file (Decision 3). Both runtimes it accepts bring Compose.
want=$(stoda_runtime_by_os)
if command -v docker >/dev/null && bounded 10 docker info >/dev/null 2>&1; then
  running=$(stoda_running_runtime)
  if [[ "$platform" == Darwin && ( "$running" == orbstack || "$running" == docker-desktop ) ]]; then
    echo "runtime ok $running"
  elif [[ "$platform" == Darwin ]]; then echo 'runtime blocked expected-orbstack-or-docker-desktop'
  elif [[ "$running" == docker-desktop ]]; then echo 'runtime ok docker-desktop'
  else echo 'runtime blocked expected-docker-desktop'; fi
else echo "runtime todo $want"; fi
if command -v gh >/dev/null && bounded 10 gh auth status --hostname github.com >/dev/null 2>&1; then
  echo 'auth ok github'
else echo 'auth todo github'; fi
if [[ "$git_usable" == yes ]] && git config --global user.name >/dev/null 2>&1 \
  && git config --global user.email >/dev/null 2>&1; then echo 'identity ok configured';
else echo 'identity todo configure'; fi
