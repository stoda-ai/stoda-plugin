---
name: stop
description: Stop your vibe-coded app (the app in this folder) and keep its database running, so your data stays and the next start is quick
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh --template), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/wait-docker.sh 0), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-compose.sh stop), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/template-compose.sh stop)
---
## Runtime
- Runtime: !`${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime`

`<runtime>` is the Runtime line's: `orbstack` is OrbStack and `docker-desktop` is Docker Desktop.
Substitute that name for `<runtime>` in all messages.

## Current State
- App: !`${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh --template`

If the App line starts with neither `app ` nor `template`, reply with only the lines after it, word for word, and stop without running anything.
If the App line is `template`, the app was made from the Stoda template: follow only the Template app section at the end of this file, instead of the Workflow and everything after it.

- Runtime: !`${CLAUDE_PLUGIN_ROOT}/scripts/wait-docker.sh 0`

## Environment
Say the runtime's name in reports, including errors. On WSL,
settings are edited in the Linux checkout with a local editor, never pasted into chat.

## Workflow

1. If the Runtime line isn't `running`, nothing is running: say so and give the report's
   `Next:` line without running anything else.
2. Run `${CLAUDE_PLUGIN_ROOT}/scripts/app-compose.sh stop`. It stops only the app; the database keeps
   running. If it fails, explain its error in plain English and end with `Next: /stoda:status`.

## Always
- If an `app-compose.sh` command prints `env-unreadable` or `error docker-unavailable`, stop there and reply with only the lines after it, word for word.
- Run each command as its own Bash call, exactly as written here; never chain commands with `;`, `&&` or `|` (each part needs its own permission). Read files with Read, not `cat` or `grep`.
- Plain English; name the runtime as the Runtime line gives it.

## Never
- Never stop the database or delete data; never run `docker` yourself.

## Report

```markdown
Your app is stopped. The database is still running, so your data is kept and the next start is quick.
Next: /stoda:start
```

## Template app

`<runtime>` is the Runtime line's: `orbstack` is OrbStack and `docker-desktop` is Docker Desktop; say that name in all messages.

Only when the App line is `template`: the app runs in the plugin's own container on this computer.

1. If the Runtime line isn't `running`, nothing is running: say so and end with `Next: /stoda:start`, without
   running anything else.
2. Run `${CLAUDE_PLUGIN_ROOT}/scripts/template-compose.sh stop`. It stops the app's container and frees its port. A
   first line starting `refused`, `not-template`, `no-app`, `nested-repo` or `error`: reply with only the lines after
   it, word for word, and stop. If it fails otherwise, explain its error in plain English and end with
   `Next: /stoda:doctor`.

Run it as its own Bash call, exactly as written. Never run `docker` yourself, and never delete data.

```markdown
Your app is stopped.
Next: /stoda:start
```
