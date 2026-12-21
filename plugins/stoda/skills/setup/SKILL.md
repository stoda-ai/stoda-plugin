---
name: setup
description: Get this computer ready for Stoda apps, when you type /stoda:setup. Checks Git, the GitHub CLI, jq and curl and the container runtime (OrbStack or Docker Desktop on a Mac, Docker Desktop on Windows), signs you in to GitHub and sets the name and email on your saves, telling you exactly what to do. Anything already done is checked, not redone
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh --template), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/onboard-state.sh), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/onboard-step.sh tools), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/onboard-step.sh runtime), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/onboard-step.sh login), AskUserQuestion, Bash(${CLAUDE_PLUGIN_ROOT}/scripts/setup-step.sh login-wait), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/setup-step.sh login-stop), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/git-identity.sh suggest), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/git-identity.sh set *), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh admin_contact), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh support_channel)
---
Setup has one path, the Stoda-wide default's (ADR-035 Decisions 12 and 13): the same in an app made from the Stoda
template, in an older app and outside any app. No client profile is chosen or read.

## Current State
- Admin: !`${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh admin_contact`
- Channel: !`${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh support_channel`

## Workflow

The runtime comes from the computer: on a Mac a running OrbStack or Docker Desktop is used as it is, and under WSL it
is Docker Desktop. Say the runtime by the name its line gives, `orbstack` as OrbStack and `docker-desktop` as Docker
Desktop, in every message.

1. Run `${CLAUDE_PLUGIN_ROOT}/scripts/onboard-state.sh`. Its first line is `defaults ok stoda`. Report each stage.
2. Missing tools: run `${CLAUDE_PLUGIN_ROOT}/scripts/onboard-step.sh tools`. Relay any Terminal or password
   instruction; wait for the user.
3. `runtime todo <runtime>`: run `${CLAUDE_PLUGIN_ROOT}/scripts/onboard-step.sh runtime`, which opens <runtime>, or
   installs Docker Desktop when the computer has neither. The user completes its prompts (and, on Windows, Ubuntu
   integration). `runtime blocked expected-orbstack-or-docker-desktop`: something else runs containers on this Mac;
   ask the user to quit it and open OrbStack or Docker Desktop. `runtime blocked expected-docker-desktop`: ask the
   user to select Docker Desktop. Never switch contexts silently.
4. **GitHub sign-in.** On `auth todo github`, run `${CLAUDE_PLUGIN_ROOT}/scripts/onboard-step.sh login`.
   - `code <XXXX-XXXX>`: say "I've opened github.com/login/device in your browser (if it didn't open, go there
     yourself). Enter this code: **<XXXX-XXXX>**, then click Continue and Authorize GitHub CLI. I'll wait here."
     Then run `${CLAUDE_PLUGIN_ROOT}/scripts/setup-step.sh login-wait`, up to 3 times while it prints `waiting`.
     `ok <login>`: done; keep the login. Still `waiting` after 3 runs: run
     `${CLAUDE_PLUGIN_ROOT}/scripts/setup-step.sh login-stop`, then stop with `Next: /stoda:setup, and enter
     the new code within 5 minutes`. `error not-signed-in`: one more attempt from `onboard-step.sh login`.
   - `error env-token`: say "A GitHub key is set in this computer's environment, so GitHub CLI won't sign in another
     way." Stop, with `Next: ask <Admin> in <Channel> to remove GH_TOKEN from this computer's settings`.
   - `error no-code`: one more attempt from `onboard-step.sh login`. If that prints `error no-code` too, stop, with
     `Next: ask <Admin> in <Channel>`, saying GitHub CLI printed no sign-in code. Never blame the Claude Code
     session or suggest restarting it.
5. **Name and email on your saves.** On `identity todo configure`, run `${CLAUDE_PLUGIN_ROOT}/scripts/git-identity.sh suggest`.
   - For each field whose suggestion isn't `none`, ask with AskUserQuestion, both in one call when both have one:
     "What name should your saves show?" with the options the suggested name and "Use a different name", and
     "Which email should your saves show?" with the options the suggested email and "Use a different email".
     The suggested value is the answer. "Use a different …", or anything typed as the question's own free-text
     answer, means: ask for that field in plain text.
   - A field whose suggestion is `none` gets no AskUserQuestion: ask for it in plain text ("What's your full name?"
     or "Which email do you use at work?").
   - A plain-text question ends your reply, with `Next: reply with your answer`; their reply is the answer.
   - No answer (the question couldn't be asked): stop, with `Next: /stoda:setup`.

   Before using a typed name, keep only letters, spaces, `.`, `,` and `-`, writing an apostrophe as ’; keep a typed
   email only if it has just letters, digits, `.`, `_`, `+`, `-` and one `@`. Then run
   `${CLAUDE_PLUGIN_ROOT}/scripts/git-identity.sh set '<name>' '<email>'`. `ok` or `ok unchanged`: done.
   `error bad-name` or `error bad-email`: ask that question once more.
6. There is no repository access stage: an app needs no client template.
7. Re-run `onboard-state.sh` after each action. Stop after three failed attempts or any required human action. For
   help, name <Admin> in <Channel>.
8. Report from the latest `onboard-state.sh` output only: one row per emitted stage (Platform, Git, GitHub CLI, jq,
   curl, the runtime by its name, GitHub sign-in and Git identity), complete only for `ok`, with the reason for
   `todo` or `blocked`. When every stage is `ok`, run `${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh --template`: a
   first line `template` or `app ` ends with `Next: /stoda:start`; anything else ends with
   `Next: open your app's folder in Claude Code, then /stoda:start`. Otherwise give exactly one next action, for the
   first incomplete stage. Stop here.

## Always
- Run each command as its own Bash call, exactly as written here; never chain commands with `;`, `&&` or `|` (each part needs its own permission). Read files with Read, not `cat` or `grep`.
- Decide every stage from an `onboard-state.sh` line, run again after the stage, never from what you just did.
- Plain English for someone who isn't a developer: Terminal, <runtime> "running".

## Never
- Never ask for, show or repeat a GitHub token or password; the only code you show is the sign-in code.
- Never run `sudo`, `curl`, `git` or `gh` yourself: the scripts and Terminal do that. Use only the fixed onboard-step actions above.
- Never `git clone` the template, and never create a repo: that's /stoda:new-app.
- Never read or open `.env` files.
- Never mark a stage done that its `onboard-state.sh` line doesn't show as `ok`.
