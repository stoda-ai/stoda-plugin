#!/usr/bin/env bash
# Run interactively inside Ubuntu. All package identifiers are fixed.
set -euo pipefail
# No client profile is chosen or written (ADR-035 Story 7): the plugin runs on the Stoda-wide default.
[[ $# -le 1 ]] || { echo 'Use the Windows installer supplied by Stoda.'; exit 2; }
source_path=${1:-}
[[ -n "${WSL_INTEROP:-}" ]] || grep -Eqi 'microsoft-standard|wsl2' /proc/sys/kernel/osrelease || { echo 'Use Ubuntu on WSL2.'; exit 1; }
case "$HOME" in /mnt/*) echo 'Use a Linux home directory.'; exit 1;; esac
[[ ! -L "$HOME/.stoda" ]] || exit 1
missing=no
for tool in git gh jq curl; do command -v "$tool" >/dev/null || missing=yes; done
if [[ "$missing" == yes ]]; then sudo apt-get update; sudo apt-get install -y git gh jq curl ca-certificates; fi
export PATH="$HOME/.local/bin:$PATH"
if [[ ! -x "$HOME/.local/bin/claude" ]]; then
  installer=$(mktemp)
  trap 'rm -f "$installer"' EXIT
  curl --fail --show-error --silent --location https://claude.ai/install.sh -o "$installer"
  bash "$installer"
fi
gh auth status --hostname github.com >/dev/null 2>&1 || gh auth login --hostname github.com --git-protocol https --web
gh auth setup-git --hostname github.com
export CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1
if [[ -n "$source_path" ]]; then
  [[ -f "$source_path/.claude-plugin/marketplace.json" ]] || exit 1
  [[ -f "$source_path/plugins/stoda/.claude-plugin/plugin.json" ]] || { echo 'Use the bundle supplied by Stoda.'; exit 1; }
  mkdir -p "$HOME/.stoda"
  bundle=$HOME/.stoda/onboarding-bundle
  [[ ! -L "$bundle" ]] || { echo 'Refusing symlinked bundle.'; exit 1; }
  if [[ -e "$bundle" ]]; then
    if ! diff -qr "$source_path/plugins" "$bundle/plugins" >/dev/null || ! diff -qr "$source_path/.claude-plugin" "$bundle/.claude-plugin" >/dev/null; then
      echo "An older/different bundle exists at $bundle. Ask Stoda to update it before continuing; no silent overwrite."; exit 1
    fi
  fi
  if [[ ! -e "$bundle" ]]; then
    mkdir "$bundle"
    cp -R "$source_path/.claude-plugin" "$source_path/plugins" "$bundle/"
    find "$bundle/plugins" -type f -name '*.sh' -exec chmod +x {} +
  fi
  # Use a stable Linux path. Existing marketplace registration is reused on rerun.
  registered=$(claude plugin marketplace list --json)
  if printf '%s' "$registered" | jq -e '.[] | select(.name == "stoda-harness")' >/dev/null; then
    printf '%s' "$registered" | jq -e --arg path "$bundle" '.[] | select(.name == "stoda-harness" and .source == "directory" and .path == $path)' >/dev/null || {
      echo 'A different stoda-harness marketplace is installed. Review /plugin before replacing it; no automatic replacement.'; exit 1;
    }
  else claude plugin marketplace add "$bundle"; fi
else
  gh repo view stoda-ai/stoda-harness --json name >/dev/null || { echo 'Ask Stoda for Harness read access or an onboarding bundle.'; exit 1; }
  if ! claude plugin marketplace list | grep -q stoda-harness; then claude plugin marketplace add stoda-ai/stoda-harness; fi
fi
claude plugin install stoda@stoda-harness
printf 'Ready. In Ubuntu run %s, sign in, and invoke /stoda:setup.\n' "$(command -v claude)"
