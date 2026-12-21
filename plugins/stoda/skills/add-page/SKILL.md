---
name: add-page
description: Help the user add a new page to their app.
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh --template), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/app-state.sh port app), Read, Write(src/app/**), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/template-compose.sh npm install *), Write(app/**)
---
## Runtime
- Runtime: !`${CLAUDE_PLUGIN_ROOT}/scripts/config-value.sh runtime`

`<runtime>` is the Runtime line's: `orbstack` is OrbStack and `docker-desktop` is Docker Desktop.

## Current State
- App: !`${CLAUDE_PLUGIN_ROOT}/scripts/app-probe.sh --template`

If the App line starts with neither `app ` nor `template`, reply with only the lines after it, word for word, and stop without running anything.
If the App line is `template`, the app was made from the Stoda template: follow only the Template app section at the end of this file, instead of the Workflow and everything after it.

- App port: !`${CLAUDE_PLUGIN_ROOT}/scripts/app-state.sh port app`

Help the user add a new page to their app.

Ask the user:
1. What should the page be called? (e.g., "dashboard", "settings", "about")
2. What should be on the page? (brief description)

Then:
1. Create the page file at `src/app/{page-name}/page.tsx`
2. Use Tailwind CSS for styling
3. If the page needs data from the database, create a corresponding API route at `src/app/api/{page-name}/route.ts`
4. Keep it simple — use server components by default, only add `'use client'` if the page needs interactivity (click handlers, forms, state)

Let the user know the page is available at `http://localhost:<app port>/{page-name}` (no restart needed — Next.js picks up new pages automatically).

## Template app

`<runtime>` is the Runtime line's: `orbstack` is OrbStack and `docker-desktop` is Docker Desktop; say that name in all messages.

Only when the App line is `template`, and instead of the steps above. Ask the same two questions, then:

1. Create the page file at `app/{page-name}/page.tsx`, never under `src/`.
2. Use Tailwind CSS for styling, and server components by default; add `'use client'` only to a component that needs
   interactivity.
3. When the page shows who is signed in, read the viewer only with `getViewer()` from `@/lib/viewer`, in an async
   component rendered inside a `<Suspense>` boundary, as `app/page.tsx` does.
4. Add no API route, no database code and no sign-in code.
5. When the page needs a package, run `${CLAUDE_PLUGIN_ROOT}/scripts/template-compose.sh npm install <name>`, the
   package's name only. It installs inside the app's container. On a first line starting `refused`, `confirm`,
   `not-running`, `not-ready`, `nested-repo` or `error`, reply with only the lines after it, word for word, and stop.

Never run `npm`, `npx` or `node` yourself. Let the user know the page is at `http://localhost:<app port>/{page-name}`
(no restart needed: Next.js picks up new pages by itself).
