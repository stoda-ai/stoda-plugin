#!/usr/bin/env bash
# Installs the stoda plugin on a Mac. Claude runs it when the builder pastes install/prompt.md; it also runs in
# Terminal. It is what has to be on the Mac before the plugin, and so before /stoda:setup, can run. Safe to run again:
# every step checks first and skips what is done, and a run with nothing to do says so. It does every install it can
# itself, and stops only where the person has to act (a click, the Mac's password), with what to do, then "Run this
# again."
#   1 git          the Xcode command-line tools (the first git opens their installer)
#   2 Homebrew     /stoda:setup installs with it. Its installer needs the Mac's password, which only a terminal can
#                  ask for: run from Claude, this stops with the one line to paste into Terminal. Then its line in
#                  ~/.zprofile
#   3 Claude       the claude command, the Claude app's own copy, or, run in Terminal on a Mac with neither, the Claude
#                  app (brew install --cask claude) or the claude command, the person's choice
#   4 plugin       marketplace stoda from stoda-ai/stoda-plugin with auto-update on, plugin stoda@stoda, checked in
#                  ~/.claude/settings.json; an old stoda-harness marketplace is removed first
# No GitHub sign-in: the marketplace repository is public, and /stoda:setup signs in to GitHub.
# Publish it next to mac-install.sh.sha256 (just test checks the two agree); the sum is checked before it runs. It
# checks only that the download arrived whole, not who made it: both files come from the same repository.
# --source installs from a built published set (scripts/build-published.sh) instead, with the same auto-update.
# Usage: bash mac-install.sh [--source /path/to/published-set]
set -euo pipefail

source_path=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --source) [[ $# -ge 2 ]] || exit 2; source_path=$2; shift 2 ;;
    *) echo 'Usage: bash mac-install.sh [--source /path/to/published-set]'; exit 2 ;;
  esac
done
zprofile=$HOME/.zprofile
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
  printf '%s\n' "$@"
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
  stop "1/4 git: a window is asking to install the command line developer tools. Click Install and wait for it to finish."
fi
say "1/4 git: ready"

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
# Homebrew's installer asks for the Mac's password, so it runs here only in a terminal. Run by Claude, there is none.
# STODA_TERMINAL is for the tests, which give the script no terminal.
if ! find_brew && [[ -t 0 || -n "${STODA_TERMINAL:-}" ]]; then
  say "2/4 Homebrew: installing it. It asks for your Mac password (nothing shows while you type), then to press Return."
  /bin/bash -c "$(curl -fsSL "$brew_installer")" || true
fi
if ! find_brew; then
  # shellcheck disable=SC2016 # printed for the person to paste, not expanded here
  stop "2/4 Homebrew: it needs your Mac password, which only Terminal can ask for. Open Terminal (press Command and Space, type Terminal, press Return), paste this line and press Return:" \
    '/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"' \
    "Type your Mac password when it asks (nothing shows while you type) and press Return when it asks. When it says Installation successful, close Terminal; skip the Next steps it prints."
fi
say "2/4 Homebrew: ready"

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
    stop "3/4 Claude: the Claude app is installed but hasn't set up Claude Code yet. Open Claude, sign in, open its Code tab once, then quit it."
  fi
  say "3/4 Claude isn't installed. Which do you want?"
  say "  1  The Claude app, with Claude Code in its Code tab (the usual choice)"
  say "  2  The claude command, for people who work in Terminal"
  choice=
  read -r -p "Type 1 or 2 and press Return (Return alone means 1): " choice || true
  if [[ "$choice" == 2 ]]; then
    say "3/4 Claude: installing the claude command."
    curl -fsSL "$claude_installer" | bash || stop "3/4 Claude: the claude command's installer didn't finish. Check this Mac is online."
    find_claude || stop "3/4 Claude: the claude command was installed but can't be found. Ask Stoda."
  else
    say "3/4 Claude: installing the Claude app. This can take a few minutes."
    brew install --cask claude >/dev/null 2>&1 || stop "3/4 Claude: brew install --cask claude didn't work. Check this Mac is online."
    open -a Claude >/dev/null 2>&1 || true
    stop "3/4 Claude: the Claude app is installed and opening. Sign in, open its Code tab once, then quit it."
  fi
fi
say "3/4 Claude: ready"
claude=claude
plugin_label='4/4 Plugin'
# --- plugin step: the same text in mac-install.sh and wsl-bootstrap.sh (tests/install-plugin.bats checks) ---
# Before it: $claude is the claude command to use, $plugin_label starts each line it prints, $source_path is empty or
# a built published set, and say and stop are defined. In this order, so a stop leaves a working old install alone:
#   1 check   stop, changing nothing, on a different marketplace named stoda, or on a stoda-harness marketplace that
#             isn't Stoda's or supplies anything but the stoda plugin (removing it would uninstall the rest)
#   2 new     add marketplace stoda from stoda-ai/stoda-plugin, turn its auto-update on in ~/.claude/settings.json,
#             install stoda@stoda and enable it at user scope, then check that file, not the commands' output
#   3 old     only then remove the stoda-harness marketplace, naming what it took with it
# A run with nothing to do changes nothing and says so.
plugin_settings=$HOME/.claude/settings.json
command -v python3 >/dev/null 2>&1 || stop "$plugin_label: python3 isn't here, and this step needs it to read Claude Code's settings."
if [[ -n "$source_path" ]]; then
  [[ -f "$source_path/.claude-plugin/marketplace.json" ]] || stop "$plugin_label: $source_path holds no marketplace."
  source_path=$(cd "$source_path" && pwd -P)
  plugin_source=$source_path
  plugin_source_json=$(python3 -I -c 'import json, sys; print(json.dumps({"source": "directory", "path": sys.argv[1]}))' "$source_path")
else
  plugin_source=stoda-ai/stoda-plugin
  plugin_source_json='{"source": "github", "repo": "stoda-ai/stoda-plugin"}'
fi
# Reads Claude Code's JSON:
#   marketplace <name> <source json>   stdin `claude plugin marketplace list --json`: none, same or other
#   old <marketplace list json>        stdin `claude plugin list --json`: ok when stoda-harness is Stoda's (this
#                                      repository on GitHub, by an exact address, or a local folder, as the ZIP
#                                      installs were), its marketplace.json lists only the plugin stoda, nothing but
#                                      stoda@stoda-harness is installed from it, and that only at user scope; else one
#                                      line saying why not
#   from <name>                        stdin `claude plugin list --json`: the plugins installed from it, comma-separated
#   installed <id>                     stdin `claude plugin list --json`: yes when installed at user scope
#   readable <settings>                yes when the settings file is absent or a JSON object
#   autoupdate <settings> <name> <source json>   sets autoUpdate on that marketplace's entry: changed or unchanged
#   enabled <settings> <id>            yes when enabledPlugins has the plugin on
#   check <settings> <name> <source json> <id>   what the settings file lacks, one item a line
plugin_json() {
  python3 -I -c '
import json, os, stat, sys, tempfile
cmd, args = sys.argv[1], sys.argv[2:]
def same(entry, want):
    if want["source"] == "github":
        return entry.get("source") == "github" and entry.get("repo") == want["repo"]
    return want["source"] == "directory" and entry.get("source") == "directory" and entry.get("path") == want["path"]
def load(path):
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return json.load(f)
def save(path, value):
    # A new file is 0600 from mkstemp; an existing one keeps its mode.
    folder = os.path.dirname(path)
    os.makedirs(folder, exist_ok=True)
    mode = stat.S_IMODE(os.stat(path).st_mode) if os.path.exists(path) else 0o600
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".settings.json.")
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(value, f, indent=2)
            f.write("\n")
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise
if cmd == "marketplace":
    found = [m for m in json.load(sys.stdin) if m.get("name") == args[0]]
    print("none" if not found else "same" if same(found[0], json.loads(args[1])) else "other")
elif cmd == "old":
    market = [m for m in json.loads(args[0]) if m.get("name") == "stoda-harness"][0]
    source, where = market.get("source"), market.get("installLocation") or market.get("path") or ""
    # Exactly this repository on GitHub, by any address Claude Code takes for it, or a local folder; nothing else.
    git_urls = {prefix + "stoda-ai/stoda-harness" + end
                for prefix in ("https://github.com/", "git@github.com:", "ssh://git@github.com/") for end in ("", ".git")}
    ours = (source == "github" and market.get("repo") == "stoda-ai/stoda-harness") or source == "directory" or (
        source == "git" and market.get("url") in git_urls)
    try:
        with open(os.path.join(where, ".claude-plugin", "marketplace.json")) as f:
            listed = sorted(p.get("name") for p in json.load(f).get("plugins", []))
    except (OSError, ValueError):
        listed = None
    plugins = json.load(sys.stdin)
    others = sorted(p["id"] for p in plugins if p.get("id", "").endswith("@stoda-harness") and p["id"] != "stoda@stoda-harness")
    elsewhere = sorted({p.get("scope", "") for p in plugins if p.get("id") == "stoda@stoda-harness"} - {"user"})
    if not ours:
        print("it comes from somewhere other than Stoda")
    elif listed != ["stoda"]:
        print("it lists other plugins than stoda")
    elif others:
        print("other plugins are installed from it: " + ", ".join(others))
    elif elsewhere:
        print("stoda@stoda-harness is installed at " + ", ".join(elsewhere) + " scope, not only for you")
    else:
        print("ok")
elif cmd == "from":
    print(", ".join(sorted({p["id"] for p in json.load(sys.stdin) if p.get("id", "").endswith("@" + args[0])})))
elif cmd == "installed":
    print("yes" if any(p.get("id") == args[0] and p.get("scope") == "user" for p in json.load(sys.stdin)) else "no")
elif cmd == "readable":
    print("yes" if isinstance(load(args[0]), dict) else "no")
elif cmd == "autoupdate":
    path, name, want = args[0], args[1], json.loads(args[2])
    settings = load(path)
    entry = settings.setdefault("extraKnownMarketplaces", {}).setdefault(name, {"source": want})
    if entry.get("autoUpdate") is True:
        print("unchanged")
    else:
        entry["autoUpdate"] = True
        save(path, settings)
        print("changed")
elif cmd == "enabled":
    print("yes" if load(args[0]).get("enabledPlugins", {}).get(args[1]) is True else "no")
elif cmd == "check":
    path, name, want, plugin = args[0], args[1], json.loads(args[2]), args[3]
    settings = load(path)
    entry = settings.get("extraKnownMarketplaces", {}).get(name)
    if not isinstance(entry, dict) or not same(entry.get("source", {}), want):
        print("marketplace " + name)
    elif entry.get("autoUpdate") is not True:
        print("auto-update")
    if settings.get("enabledPlugins", {}).get(plugin) is not True:
        print("plugin " + plugin)
' "$@"
}
[[ $(plugin_json readable "$plugin_settings" 2>/dev/null) == yes ]] ||
  stop "$plugin_label: ~/.claude/settings.json couldn't be read or written. Ask Stoda."
export CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1
plugin_changed=no
marketplaces=$("$claude" plugin marketplace list --json) || stop "$plugin_label: claude plugin marketplace list didn't work."
old_marketplace=$(plugin_json marketplace stoda-harness '{"source": "none"}' <<< "$marketplaces" 2>/dev/null) || true
stoda_marketplace=$(plugin_json marketplace stoda "$plugin_source_json" <<< "$marketplaces" 2>/dev/null) || true
[[ -n "$old_marketplace" && -n "$stoda_marketplace" ]] || stop "$plugin_label: Claude Code's list of marketplaces couldn't be read. Ask Stoda."
installed=$("$claude" plugin list --json) || stop "$plugin_label: claude plugin list didn't work."
# 1 check
[[ $stoda_marketplace != other ]] ||
  stop "$plugin_label: a different marketplace named stoda is installed. In Claude, type /plugin, open Marketplaces and remove stoda."
if [[ $old_marketplace != none ]]; then
  old_check=$(plugin_json old "$marketplaces" <<< "$installed" 2>/dev/null) || true
  [[ -n $old_check ]] || old_check="it couldn't be read"
  [[ $old_check == ok ]] ||
    stop "$plugin_label: the old marketplace stoda-harness can't be removed automatically: $old_check. Nothing was changed: stoda@stoda isn't installed, and your old stoda@stoda-harness still works. In Claude, type /plugin, open Marketplaces, check what stoda-harness holds and remove it yourself, or ask Stoda."
  old_plugins=$(plugin_json from stoda-harness <<< "$installed" 2>/dev/null) || true
fi
# 2 new
if [[ $stoda_marketplace == none ]]; then
  "$claude" plugin marketplace add "$plugin_source" >/dev/null || stop "$plugin_label: adding the stoda marketplace didn't work. Check this computer is online."
  plugin_changed=yes
fi
auto_update=$(plugin_json autoupdate "$plugin_settings" stoda "$plugin_source_json" 2>/dev/null) || true
case $auto_update in
  unchanged) ;;
  changed) plugin_changed=yes ;;
  *) stop "$plugin_label: ~/.claude/settings.json couldn't be read or written. Ask Stoda." ;;
esac
if [[ $(plugin_json installed stoda@stoda <<< "$installed" 2>/dev/null) != yes ]]; then
  "$claude" plugin install stoda@stoda --scope user >/dev/null || stop "$plugin_label: installing stoda@stoda didn't work."
  plugin_changed=yes
fi
if [[ $(plugin_json enabled "$plugin_settings" stoda@stoda 2>/dev/null) != yes ]]; then
  "$claude" plugin enable stoda@stoda --scope user >/dev/null || stop "$plugin_label: turning stoda@stoda on didn't work."
  plugin_changed=yes
fi
missing=$(plugin_json check "$plugin_settings" stoda "$plugin_source_json" stoda@stoda 2>/dev/null) || missing=everything
[[ -z "$missing" ]] || stop "$plugin_label: ~/.claude/settings.json still lacks: $(printf '%s' "$missing" | tr '\n' ',' | sed 's/,/, /g'). Ask Stoda."
# 3 old: stoda@stoda works, so the old one can go. Whatever its source, a ZIP's folder or this repository on GitHub, its
# stoda@stoda-harness never updates and would give the same /stoda: commands as stoda@stoda. It is turned off before
# the marketplace is removed; when either step fails, the old one is turned back on and stoda@stoda off, so there is
# one working install, and the settings file is read to say which state the machine is in.
on_off() { [[ $(plugin_json enabled "$plugin_settings" "$1" 2>/dev/null) == yes ]] && echo on || echo off; }
plugin_put_back() {
  "$claude" plugin enable stoda@stoda-harness --scope user >/dev/null 2>&1 || true
  "$claude" plugin disable stoda@stoda --scope user >/dev/null 2>&1 || true
  if [[ $(on_off stoda@stoda) == off && $(on_off stoda@stoda-harness) == on ]]; then
    stop "$plugin_label: $1 didn't work, so stoda@stoda is installed but turned off and the old stoda@stoda-harness is on again: one working install, the old one. In Claude, type /plugin, open Marketplaces and remove stoda-harness, then run this again."
  fi
  stop "$plugin_label: $1 didn't work, and putting the old install back didn't work either. Now stoda@stoda is $(on_off stoda@stoda) and stoda@stoda-harness is $(on_off stoda@stoda-harness): with both on, /stoda: commands show twice; with both off, there are none. Ask Stoda."
}
if [[ $old_marketplace != none && -z "$old_plugins" ]]; then
  # Nothing installed from it: stoda@stoda is the one working install whether or not the empty marketplace goes.
  "$claude" plugin marketplace remove stoda-harness >/dev/null 2>&1 ||
    stop "$plugin_label: stoda@stoda is installed and on, but removing the old marketplace stoda-harness, which has no plugin installed, didn't work. In Claude, type /plugin, open Marketplaces and remove stoda-harness."
elif [[ $old_marketplace != none ]]; then
  "$claude" plugin disable stoda@stoda-harness --scope user >/dev/null 2>&1 || plugin_put_back "turning off the old stoda@stoda-harness"
  "$claude" plugin marketplace remove stoda-harness >/dev/null 2>&1 || plugin_put_back "removing the old marketplace stoda-harness"
fi
# Said in the order it happened: stoda@stoda first, then the old marketplace that went after it.
[[ $old_marketplace == none ]] || plugin_changed=yes
if [[ $plugin_changed == yes ]]; then
  say "$plugin_label: stoda@stoda installed, with auto-update on."
else
  say "$plugin_label: stoda@stoda was already installed, with auto-update on. Nothing changed."
fi
[[ $old_marketplace == none ]] ||
  say "$plugin_label: removed the old marketplace stoda-harness and the plugin it installed: ${old_plugins:-none}."
# --- end of plugin step ---
say "Next: quit Claude completely and open it again. Type /stoda:setup and follow it. Then type /mcp, choose stoda and sign in."
