---
name: stop
description: Stop your app (the app in this folder). Its data is kept, so the next start picks up where it left off
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/wait-docker.sh 0), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-run.sh stop)
---
## Runtime
- Runtime: !`${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime`

`<runtime>` is the Runtime line's: `orbstack` is OrbStack and `docker-desktop` is Docker Desktop.
Substitute that name for `<runtime>` in all messages.

## Current State
- App: !`${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh`

If the App line is `no-app no-package-json` or `no-app bad-package-json` and the Runtime line under Current State is `running`, the app may still be running: say in one line that its package.json is missing or can't be read, so it won't start again until that's fixed, then go on, relaying any script's `no-app` lines word for word and stopping there. Otherwise, if the App line is not `app`, reply with only the lines after it, word for word, and stop without running anything.

- Runtime: !`${CLAUDE_PLUGIN_ROOT}/scripts/wait-docker.sh 0`

## Workflow

1. If the Runtime line isn't `running`, nothing is running: say so and end with `Next: /stoda:start`, without
   running anything else.
2. Run `${CLAUDE_PLUGIN_ROOT}/scripts/app-run.sh stop`. It stops the app's containers (and its database, if it has
   one) and frees its port; the data is kept. A first line starting `no-app` or `error`: reply with only the lines
   after it, word for word, and stop. If it fails otherwise, explain its error in plain English and end with
   `Next: /stoda:doctor`.

## Always
- Run the command as its own Bash call, exactly as written.
- Plain English; name the runtime as the Runtime line gives it.

## Never
- Never delete data; never run `docker` yourself.

## Report

```markdown
Your app is stopped. Its data is kept for the next start.
Next: /stoda:start
```
