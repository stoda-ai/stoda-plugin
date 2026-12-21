---
name: probe
description: "Diagnostic: replies `probe ok: <arguments>` and a Next line, to confirm the plugin loaded"
argument-hint: [anything]
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime), Read
disable-model-invocation: true
---
## Runtime
- Runtime: !`${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime`

`<runtime>` is the Runtime line's: `orbstack` is OrbStack and `docker-desktop` is Docker Desktop.

Reply with exactly two lines and nothing else:
`probe ok: $ARGUMENTS`
`Next: /stoda:status`
