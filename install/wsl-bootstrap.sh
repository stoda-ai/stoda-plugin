#!/usr/bin/env bash
# Installs the stoda plugin inside Ubuntu on WSL2. windows-install.ps1 runs it from Windows; Claude runs it directly
# when the builder pastes install/prompt.md into Claude inside Ubuntu. Safe to run again: every step checks first and
# skips what is done, and a run with nothing to do says so. It stops only where the person has to act, with what to do.
#   tools    git, gh, jq, curl and python3, which /stoda:setup and this script need. Installing them needs the Ubuntu
#            password, which only the Ubuntu window can ask for: without it this stops with the line to paste there
#   Claude   the Linux claude command in ~/.local/bin, used by its full path, never a Windows claude on the PATH
#   plugin   marketplace stoda from stoda-ai/stoda-plugin with auto-update on, plugin stoda@stoda, checked in
#            ~/.claude/settings.json; an old stoda-harness marketplace is removed first
# No GitHub sign-in: the marketplace repository is public, and /stoda:setup signs in to GitHub.
# Usage: bash wsl-bootstrap.sh [/path/to/published-set]
set -euo pipefail
[[ $# -le 1 ]] || { echo 'Usage: bash wsl-bootstrap.sh [/path/to/published-set]'; exit 2; }
source_path=${1:-}
say() { printf '%s\n' "$*"; }
stop() {
  printf '%s\n' "$@"
  say "Run this again when that's done."
  exit 1
}
[[ -n "${WSL_INTEROP:-}" ]] || grep -Eqi 'microsoft-standard|wsl2' /proc/sys/kernel/osrelease || { echo 'Use Ubuntu on WSL2.'; exit 1; }
case "$HOME" in /mnt/*) echo 'Use a Linux home directory.'; exit 1;; esac
[[ ! -L "$HOME/.stoda" ]] || exit 1

packages='git gh jq curl python3 ca-certificates'
missing=no
for tool in git gh jq curl python3; do command -v "$tool" >/dev/null || missing=yes; done
if [[ "$missing" == yes ]]; then
  # sudo asks for the Ubuntu password only in a terminal; run by Claude or from Windows there is none.
  if sudo -n true 2>/dev/null; then
    # shellcheck disable=SC2086 # the package list splits on purpose
    sudo apt-get update && sudo apt-get install -y $packages
  else
    stop "Tools: installing them needs your Ubuntu password, which only the Ubuntu window can ask for. Open Ubuntu from the Start menu, paste this line and press Return:" \
      "sudo apt-get update && sudo apt-get install -y $packages" \
      "Type the Ubuntu password you chose (nothing shows while you type) and press Return. Wait for the prompt to come back."
  fi
fi
say "Tools: ready"

# The Linux claude only: a Windows claude can be on this PATH too, and it can't install a plugin for Ubuntu.
claude=$HOME/.local/bin/claude
if [[ ! -x "$claude" ]]; then
  installer=$(mktemp)
  trap 'rm -f "$installer"' EXIT
  curl --fail --show-error --silent --location https://claude.ai/install.sh -o "$installer"
  bash "$installer"
  [[ -x "$claude" ]] || stop "Claude: the claude command's installer didn't finish. Check this computer is online."
fi
export PATH="$HOME/.local/bin:$PATH"
# So that claude is found in an Ubuntu window, as the builder is told to start it there. Once.
# shellcheck disable=SC2016 # written for bash to expand
path_line='export PATH="$HOME/.local/bin:$PATH"'
grep -qxF "$path_line" "$HOME/.bashrc" 2>/dev/null || printf '\n%s\n' "$path_line" >> "$HOME/.bashrc"
say "Claude: ready"
plugin_label=Plugin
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
say "Next: open a new Ubuntu window from the Start menu, start Claude with the command claude and sign in; if Claude is already running in Ubuntu, quit it and start it again. Type /stoda:setup and follow it. Then type /mcp, choose stoda and sign in. Use Claude in Ubuntu for every /stoda: command: the Claude app on Windows doesn't load plugins in its WSL sessions."
