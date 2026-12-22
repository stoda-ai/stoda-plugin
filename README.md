# Stoda for Claude Code

The Stoda plugin adds `/stoda:` commands to Claude Code. They set up your computer, then build and run the app you
make with Stoda, and ship it to GitHub (`/stoda:ship`), where Stoda deploys it. This page is the whole install guide,
for a Mac and for Windows.

There are two ways in:

- **[Install it yourself](#install-it-yourself)**: you paste one message into Claude, and Claude does the install.
- **[Your company turns it on for everyone](#for-claude-team-and-enterprise-owners)**: if your company has Claude
  Team or Enterprise, an Owner can switch it on once. On a Mac that already has Claude, you install nothing. On
  Windows you still paste the install message once, to set up Ubuntu.

Either way, once it is in, **updates arrive on their own** ([more below](#updates-arrive-on-their-own)).

## Before you start

- A Mac, or a Windows computer (on Windows, read [the Windows notes](#windows) first).
- A GitHub account. If you don't have one, make one at https://github.com/signup.
- A Claude account that includes Claude Code: a Pro, Max, Team or Enterprise plan, for example (see
  https://claude.com/pricing). A free account can't use Claude Code.
- Claude, signed in with that account: the Claude desktop app (https://claude.com/download), or `claude` in a
  terminal.
- About 20 minutes. Claude may ask you to do a few things yourself, such as typing your computer's password, or,
  during setup, signing in to GitHub in your browser.

## Install it yourself

1. Open Claude on this computer.
   - **In the Claude desktop app** (Mac or Windows): choose **Code**. Under the message box, set where it runs to
     **Local** (this computer, not Cloud or another machine), then open a folder on this computer with
     **Open folder…**. Any folder will do; an empty new one is fine.
   - **In a terminal on a Mac:** open Terminal and type `claude`.
   - **On Windows, if you already use Claude inside Ubuntu:** open **Ubuntu** and type `claude`. Read
     [the Windows notes](#windows) for what to use afterwards.
2. Open the install message, [`install/prompt.md`](install/prompt.md), copy all of it (on GitHub, the **Copy** button
   at the top right of the file copies the whole text), and paste it into Claude as your first message.
3. Let Claude work. What you will see:
   - Claude first asks whether you have a GitHub account.
   - Claude may ask before it runs a command. Read each request before you allow it.
   - Claude stops when it needs you: for example to type your Mac's password in Terminal, to open the Claude app's
     **Code** tab once, or (on Windows) to run one line in PowerShell as administrator and restart the PC. Do what it
     asks, then come back and tell Claude it's done.
   - At the end, Claude shows you the installer's last lines. They say what to do next.
4. Quit Claude completely and open it again: the `/stoda:` commands load when Claude starts. On Windows, open a
   new **Ubuntu** window from the Start menu and type `claude` there.
5. Do [the two steps after install](#after-install).

### If a step fails

| What you see | What to do |
|---|---|
| Claude stopped partway, or you closed it by mistake | Paste the same message again. It skips what is already done and carries on. |
| `/stoda:setup` says the command is unknown | Quit Claude completely and open it again. Still unknown: paste the message again. |
| Claude says a step failed and you don't know why | Paste the message again once. If it fails at the same place, copy Claude's last message and send it to your Stoda contact. |
| On Windows, a message about virtualization or "WSL" | Your computer may need a setting your IT team controls. Send them the message. |

Never paste a password, a token or an API key into Claude, even if a step seems to ask for one.

## After install

1. Type `/stoda:setup` and press Enter. It checks your computer and installs what is missing, one step at a time.
   When it asks you to do something yourself, do it, then type `/stoda:setup` again. It is finished when it says so.
2. Sign in to Stoda: type `/mcp`, choose **stoda**, and sign in in the browser window that opens.

That's it. You only do these once per computer.

## Windows

On Windows the plugin runs inside **Ubuntu**, a Linux system that runs on Windows (through WSL, the Windows Subsystem
for Linux). The install message sets up Ubuntu if needed and installs Claude and the plugin inside it.

What works:

- **Start Claude inside Ubuntu for anything that uses a `/stoda:` command.** Open **Ubuntu** from the Start menu,
  then type `claude`. Do `/stoda:setup`, the `/mcp` sign-in and all your app work in that window.
- Keep your apps in Ubuntu's own home folder (setup uses `~/Stoda`), not on the Windows Desktop, in OneDrive or under
  `/mnt/c`.
- Setup installs or opens Docker Desktop on Windows. When it asks, turn on Ubuntu in Docker Desktop under
  **Settings > Resources > WSL integration**, then run `/stoda:setup` again.

Not yet tested:

- `/stoda:` commands in the Windows Claude desktop app, on a folder inside Ubuntu. Claude's documentation says plugins
  aren't available in the desktop app's WSL sessions. Until Stoda has tested it, use Claude in the Ubuntu window.

## Updates arrive on their own

You don't need to do anything to update. When you start Claude and send your first message, Claude Code checks for
a new version of the plugin in the background (within about ten minutes) and downloads it. The new version loads the
next time you open Claude.

The install turns this on. If you installed the plugin some other way and updates don't arrive: type `/plugin`, open
the **Marketplaces** tab, choose **stoda** and turn auto-update on.

Updates don't arrive if your company has switched off Claude Code's background downloads (for example with
`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` or `DISABLE_UPDATES`).

## For Claude Team and Enterprise Owners

> **Not yet run.** The steps below follow Claude's documentation, but Stoda has not yet tried them on a Team or
> Enterprise organization. What is still to be confirmed is listed after the block. Until it is, builders can always
> [install it themselves](#install-it-yourself).

An Owner or Primary Owner of your Claude organization pastes this block once. The plugin then arrives, with updates
on, wherever a builder runs Claude Code signed in to your organization. It doesn't prepare the computer itself:

- **Mac:** a builder who already has Claude installed goes straight to [the steps after install](#after-install).
- **Windows:** the plugin runs only in Claude inside Ubuntu, which this block doesn't install. A builder without
  Ubuntu and Claude in it pastes [the install message](#install-it-yourself) first, then starts Claude in Ubuntu and
  signs in with their account in your organization.

1. On claude.ai, open **Organization settings > Claude Code > Managed settings**.
2. Paste this block. If there are managed settings already, add the two keys to them instead of replacing them.

```json
{
  "extraKnownMarketplaces": {
    "stoda": {
      "source": { "source": "github", "repo": "stoda-ai/stoda-plugin" },
      "autoUpdate": true
    }
  },
  "enabledPlugins": {
    "stoda@stoda": true
  }
}
```

3. Save. If your settings use `strictKnownMarketplaces` to allow only some marketplaces, add
   `{ "source": "github", "repo": "stoda-ai/stoda-plugin" }` to that list too, or the marketplace is refused.

What builders see: Claude Code picks up the settings the next time it starts (or within an hour, if it is open). At the
start of the session after that, it adds the `stoda` marketplace and installs the plugin. Builders must be signed in
to Claude with their account in your organization. Ask them to quit and open Claude once, then run `/stoda:setup`.

Not yet confirmed:

- **Stoda's own test.** Claude's documentation says plugins an organization manages are available in the desktop
  app's local sessions as in a terminal (not in its WSL sessions; see [the Windows notes](#windows)). Stoda has not yet
  run this block on an organization to see it. If a builder doesn't get the `/stoda:` commands, tell Stoda.
- **A marketplace in another company's repository.** This marketplace lives in Stoda's public GitHub repository,
  `stoda-ai/stoda-plugin`, not in your organization's. The documentation doesn't say whether that is accepted. If the
  plugin doesn't appear, tell Stoda.

## About this repository

This repository holds the published copy of the plugin. Stoda replaces it on every release, and changes are not taken
here: for help, or to report a problem, ask your Stoda contact. The plugin is released under the MIT licence
([LICENSE](LICENSE)).
