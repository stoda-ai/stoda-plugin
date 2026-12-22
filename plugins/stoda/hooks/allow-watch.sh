#!/usr/bin/env bash
# PreToolUse hook: lets /stoda:ship's background deploy watch run unattended (ADR-035 Decision 14, Story 16).
# A background agent has nowhere to show a permission prompt in a session with no approval surface, and a skill's
# allowed-tools grant lasts only until the builder's next message. This hook allows the watch's two calls at every
# turn, and the main session's one check after the watch ends, and nothing else:
#   - the tool mcp__plugin_stoda_stoda__commit_status, compared as one literal string: the read-only commit_status
#     tool of the `stoda` server this plugin's .mcp.json declares (Claude Code names a plugin's server's tools
#     mcp__plugin_<plugin>_<server>__<tool>);
#   - the Bash command `<plugin root>/scripts/wait-seconds.sh <seconds> <until>`, compared as a literal string:
#     <plugin root> is this hook's own folder's parent; <seconds> is a whole number from 0 to 900 of at most three
#     digits (the script sleeps at most 30 seconds a call and never past <until>, and a watch lasts 15 minutes); <until>
#     is the script's deadline, ten digits with no leading zero (seconds since 1970). One space between the parts,
#     nothing before or after: no quotes, operators, newlines or NULs.
#     When the plugin root holds any character but letters, digits and `._/-` (a space, say), the unquoted command
#     would not run the script, so the hook allows no wait at all (fails closed); commit_status is still allowed.
#   - the Bash command `<plugin root>/scripts/deploy-target.sh`, with no arguments, compared as one literal string
#     under the same rules (the same plugin root, nothing before or after, no quotes; none when the root holds any
#     other character). After the watch ends, ship runs it once to confirm the watched push is still the newest commit
#     on the default branch (STO-2344). It changes no app, repository or deployment: local git reads, files read under
#     the app, and one `git ls-remote` to GitHub. Its own temporary file is removed when it exits; Git's transport
#     helpers on this computer (ssh, a credential helper) may still update their own files, such as known_hosts or a
#     credential cache. It goes on only for a repository that stands alone (no `.git` above it, or between it and the
#     shell's folder) and whose Git settings include no file in the app's folder; otherwise it prints `error git`.
# The approval is session-wide: it does not check which agent calls, or which repository or commit is asked about.
# None of the three changes an app, a repository or a deployment. Every other tool, the stage-log read
# (run_stage_logs) included, stays with Claude Code's normal permission flow.
# The whole input is read by one jq call that requires exactly one JSON object and does every comparison itself, so
# nothing is lost between jq and bash (a trailing newline, a NUL, a second document). It returns a fixed token.
# For any other call, input it cannot parse, or when jq is missing, it prints nothing and exits 0, so the call goes
# through Claude Code's normal permission flow. It never blocks anything.
set -uo pipefail

jq=$(command -v jq) || exit 0
# The script's folder by parameter expansion and shell builtins only, so a PATH without dirname prints nothing.
src=${BASH_SOURCE[0]}
[[ $src == */* ]] || src=./$src
hooks_dir=$(cd "${src%/*}" 2>/dev/null && pwd) || exit 0
root=${hooks_dir%/*}
prefix=
target=
if [[ $root =~ ^[A-Za-z0-9._/-]+$ ]]; then
  prefix="$root/scripts/wait-seconds.sh "
  target="$root/scripts/deploy-target.sh"
fi

# shellcheck disable=SC2016 # $o, $prefix and $target are jq's variables, not the shell's
decision=$("$jq" -rse --arg prefix "$prefix" --arg target "$target" '
  if length == 1 and (.[0] | type) == "object" then
    .[0] as $o
    | if $o.tool_name == "mcp__plugin_stoda_stoda__commit_status" then "allow-status"
      elif $o.tool_name == "Bash" and $prefix != "" and ($o.tool_input | type) == "object"
        and ($o.tool_input.command | type) == "string"
        and ($o.tool_input.command | startswith($prefix))
        and ($o.tool_input.command[($prefix | length):]
             | test("\\A[0-9]{1,3} [1-9][0-9]{9}\\z")
               and (split(" ")[0] | tonumber) <= 900)
      then "allow-wait"
      elif $o.tool_name == "Bash" and $target != "" and ($o.tool_input | type) == "object"
        and $o.tool_input.command == $target
      then "allow-target"
      else "none" end
  else "none" end
' 2>/dev/null) || exit 0

case $decision in
  allow-status) reason="Stoda deploy watch: a read-only status check" ;;
  allow-wait) reason="Stoda deploy watch: the plugin's wait between two status checks" ;;
  allow-target) reason="Stoda deploy watch: a read-only check that the watched push is still the newest" ;;
  *) exit 0 ;;
esac
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"%s"}}\n' "$reason"
exit 0
