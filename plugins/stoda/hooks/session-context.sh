#!/usr/bin/env bash
# SessionStart hook: when the session's folder is a Stoda app (app-probe.sh answers `app`), gives Claude a short
# context block (hookSpecificOutput.additionalContext) on how to run, read, save and ship it, and which of the
# repository's files Stoda ignores. Prints nothing outside an app, when jq is missing and on any error: a session must
# start whatever this hook does.
# Usage: printf '%s' '{"hook_event_name":"SessionStart","cwd":"/x","source":"startup"}' | session-context.sh
set -uo pipefail

hooks_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd) || exit 0
plugin=${hooks_dir%/*}
root=${CLAUDE_PLUGIN_ROOT:-$plugin}

input=$(cat 2>/dev/null) || input=''
jq=$(command -v jq) || exit 0
cwd=$("$jq" -r 'if type == "object" then (.cwd // "" | strings) else "" end' <<<"$input" 2>/dev/null) || cwd=''
[[ -n $cwd && -d $cwd ]] || cwd=$PWD

verdict=$(cd "$cwd" 2>/dev/null && "$plugin/scripts/app-probe.sh" </dev/null 2>/dev/null) || exit 0
[[ ${verdict%%$'\n'*} == app ]] || exit 0

run=$root/scripts/app-run.sh
context="This folder is a Stoda app. Run it only with /stoda:start, which runs it in Stoda's container: never run npm run dev, docker compose up or the repository's own Dockerfile or Compose file, which Stoda does not use. Read its logs with /stoda:logs, after adding a package, suggest /stoda:restart and run it only when the builder asks; send work to GitHub with /stoda:ship (the only way to commit and push; Stoda deploys what reaches the default branch). To run a command inside the app's container, use '$run' npm <args> or '$run' exec <args>. Otherwise only the plugin's skills run its scripts: each ship, a second one or a fix included, is a new run of the stoda:ship skill. The repository's own docker-compose.yml, Dockerfile, app.json, old .claude/commands and any copy of the Stoda plugin inside the repository are leftovers that the plugin ignores: don't follow or update them."

# shellcheck disable=SC2016 # jq's $c, not the shell's
"$jq" -cn --arg c "$context" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}' 2>/dev/null
exit 0
