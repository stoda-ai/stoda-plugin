#!/usr/bin/env bash
# Installs the stoda plugin on a Mac whose Claude account doesn't get it from the organization's claude.ai plugin
# settings (the usual way; see the README). Run it in Terminal, not through Claude: it is what has to be on the Mac
# before the plugin, and so before /stoda:setup, can run. Safe to run again: every step checks first and skips what is
# done. It does every install itself, and stops only where the person has to act (a click, a browser sign-in, opening
# the Claude app once), with one line saying what to do, then "Run this again."
#   1 git          the Xcode command-line tools (the first git opens their installer)
#   2 Homebrew     runs its installer, which asks for the Mac's password; then its line in ~/.zprofile
#   3 gh           brew install gh
#   4 sign-in      gh auth login in the browser, then gh auth setup-git, because Claude Code runs git with prompts off
#   5 access       the GitHub account can read the plugin's repo
#   6 HTTPS        CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1 in ~/.zprofile, so installs and updates work without an SSH key
#   7 Claude       the Claude app (brew install --cask claude) or the claude command, the person's choice; then
#                  claude plugin marketplace add and claude plugin install, with the app's own Claude Code when
#                  there is no claude command
# Publish it next to mac-install.sh.sha256 (just test checks the two agree); the person checks the sum before running.
# No client profile is written (ADR-035 Story 7): the plugin runs on the Stoda-wide default.
# Usage: bash mac-install.sh [--source /path/to/bundle]
set -euo pipefail

source_path=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --source) [[ $# -ge 2 ]] || exit 2; source_path=$2; shift 2 ;;
    *) echo 'Usage: bash mac-install.sh [--source /path/to/bundle]'; exit 2 ;;
  esac
done
repo=stoda-ai/stoda-harness
plugin=stoda@stoda-harness
zprofile=$HOME/.zprofile
https_line='export CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1'
# shellcheck disable=SC2016 # written to ~/.zprofile for zsh to expand, not expanded here
path_line='export PATH="$HOME/.local/bin:$PATH"'
brew_installer=https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
claude_installer=https://claude.ai/install.sh
# STODA_APPLICATIONS is for the tests, which run on Macs that have the Claude app.
applications=${STODA_APPLICATIONS:-/Applications}
# The Claude app downloads its own Claude Code here the first time its Code tab is opened.
app_claude_code="$HOME/Library/Application Support/Claude/claude-code"

say() { printf '%s\n' "$*"; }
stop() {
  say "$1"
  say "Run this again when that's done."
  exit 1
}
has() { command -v "$1" >/dev/null 2>&1; }
# Adds a line to ~/.zprofile once, so a Terminal window opened later has it too.
zprofile_add() {
  if ! grep -qxF "$1" "$zprofile" 2>/dev/null; then printf '\n%s\n' "$1" >> "$zprofile"; fi
}

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install >/dev/null 2>&1 || true
  stop "1/7 git: a window is asking to install the command line developer tools. Click Install and wait for it to finish."
fi
say "1/7 git: ready"

# Finds a Homebrew that isn't on PATH yet, and puts it in ~/.zprofile the way /stoda:setup does.
find_brew() {
  has brew && return 0
  # STODA_BREW_PREFIXES is for the tests, which run on Macs that have Homebrew.
  local prefix
  for prefix in ${STODA_BREW_PREFIXES:-/opt/homebrew /usr/local}; do
    if [[ -x "$prefix/bin/brew" ]]; then
      eval "$("$prefix/bin/brew" shellenv)"
      # shellcheck disable=SC2016 # written for zsh to expand
      if [[ "$prefix" == /opt/homebrew && ! -L "$zprofile" ]]; then zprofile_add 'eval "$(/opt/homebrew/bin/brew shellenv zsh)"'; fi
      return 0
    fi
  done
  return 1
}
if ! find_brew; then
  say "2/7 Homebrew: installing it. It asks for your Mac password (nothing shows while you type), then to press Return."
  # The installer needs a terminal to ask for the password; a run without one (sudo -n fails) ends here with the line
  # to paste.
  /bin/bash -c "$(curl -fsSL "$brew_installer")" || true
fi
if ! find_brew; then
  # shellcheck disable=SC2016 # printed for the person to paste, not expanded here
  stop '2/7 Homebrew: its installer didn'"'"'t finish. Check this Mac is online, or paste this into Terminal, press Return and follow what it asks: /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
fi
say "2/7 Homebrew: ready"

if ! has gh; then
  brew install gh >/dev/null 2>&1 || stop "3/7 GitHub CLI: brew install gh didn't work. Check this Mac is online."
fi
say "3/7 GitHub CLI: ready"

if ! gh auth status >/dev/null 2>&1; then
  say "4/7 GitHub sign-in: answer Y when it asks to authenticate Git, press Return to open your browser, then sign in with your GitHub account and enter the code shown here."
  gh auth login --hostname github.com --git-protocol https --web || stop "4/7 GitHub sign-in didn't finish."
fi
gh auth setup-git >/dev/null 2>&1 || stop "4/7 GitHub sign-in: gh auth setup-git didn't work."
say "4/7 GitHub sign-in: ready"

if [[ -z "$source_path" ]] && ! gh repo view "$repo" >/dev/null 2>&1; then
  stop "5/7 Access: your GitHub account can't see $repo yet. Ask Stoda to give $(gh api user --jq .login 2>/dev/null || echo 'your account') read access."
fi
say "5/7 Access: ready"

zprofile_add "$https_line"
export CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1
say "6/7 HTTPS for plugins: ready"

# Finds a claude command: on PATH, in ~/.local/bin (the command's installer puts it there and only asks the person to
# add that to PATH), or the Claude app's own copy.
find_claude() {
  has claude && return 0
  if [[ -x "$HOME/.local/bin/claude" ]]; then
    export PATH="$HOME/.local/bin:$PATH"
    zprofile_add "$path_line"
    return 0
  fi
  local dir
  for dir in "$app_claude_code"/*/claude.app/Contents/MacOS; do
    if [[ -x "$dir/claude" ]]; then export PATH="$dir:$PATH"; fi
  done
  has claude
}
if ! find_claude; then
  if [[ -d "$applications/Claude.app" ]]; then
    stop "7/7 Claude: the Claude app is installed but hasn't set up Claude Code yet. Open Claude, sign in, open its Code tab once, then quit it."
  fi
  say "7/7 Claude isn't installed. Which do you want?"
  say "  1  The Claude app, with Claude Code in its Code tab (the usual choice)"
  say "  2  The claude command, for people who work in Terminal"
  choice=
  read -r -p "Type 1 or 2 and press Return (Return alone means 1): " choice || true
  if [[ "$choice" == 2 ]]; then
    say "7/7 Claude: installing the claude command."
    curl -fsSL "$claude_installer" | bash || stop "7/7 Claude: the claude command's installer didn't finish. Check this Mac is online."
    find_claude || stop "7/7 Claude: the claude command was installed but can't be found. Ask Stoda."
  else
    say "7/7 Claude: installing the Claude app. This can take a few minutes."
    brew install --cask claude >/dev/null 2>&1 || stop "7/7 Claude: brew install --cask claude didn't work. Check this Mac is online."
    open -a Claude >/dev/null 2>&1 || true
    stop "7/7 Claude: the Claude app is installed and opening. Sign in, open its Code tab once, then quit it."
  fi
fi
if [[ -n "$source_path" ]]; then
  [[ -f "$source_path/.claude-plugin/marketplace.json" ]] || stop 'The source bundle is missing its marketplace manifest.'
  echo 'Installing the supplied candidate bundle. Remove an existing stoda-harness marketplace first if it points elsewhere.'
  has jq || brew install jq
  source_path=$(cd "$source_path" && pwd -P)
  registered=$(claude plugin marketplace list --json)
  if printf '%s' "$registered" | jq -e '.[] | select(.name == "stoda-harness")' >/dev/null; then
    printf '%s' "$registered" | jq -e --arg path "$source_path" '.[] | select(.name == "stoda-harness" and .source == "directory" and .path == $path)' >/dev/null || stop 'A different marketplace is installed. Review /plugin before replacing it.'
  else
    claude plugin marketplace add "$source_path" || stop 'Could not add the supplied marketplace; check /plugin.'
  fi
  claude plugin install "$plugin" || stop 'Could not install the supplied plugin.'
  say 'Open Claude Code and run /stoda:setup. This candidate has not enabled auto-updates.'
  exit 0
fi
if ! claude plugin marketplace list 2>/dev/null | grep -q 'stoda-harness'; then
  # marketplace add reads the repo's default branch; running again can't help until the plugin is there.
  if ! gh api "repos/$repo/contents/.claude-plugin/marketplace.json" >/dev/null 2>&1; then
    say "7/7 Plugin: $repo doesn't hold the plugin yet, so there is nothing to install. Ask Stoda when it will be ready."
    exit 1
  fi
  claude plugin marketplace add "$repo" >/dev/null || stop "7/7 Plugin: adding the stoda-harness marketplace didn't work. Check this Mac is online."
fi
if ! claude plugin list 2>/dev/null | grep -q "$plugin"; then
  claude plugin install "$plugin" >/dev/null || stop "7/7 Plugin: installing $plugin didn't work."
fi
say "7/7 Plugin: installed"
say "Last step, once: in Claude Code type /plugin, open Marketplaces, choose stoda-harness and turn on Enable auto-update."
say "Then quit Claude Code, open it again, and run /stoda:setup."
