Install the Stoda plugin for Claude Code on this computer. Follow these steps in order and don't work around a step
that stops.

1. Ask me whether I have a GitHub account. If I don't, tell me to make one at https://github.com/signup and then paste
   this prompt again, and stop.
2. Work out which computer this is: a Mac (macOS), Windows (you are running on Windows itself, in PowerShell, cmd or
   Git Bash), or Ubuntu on Windows (Linux whose `/proc/sys/kernel/osrelease` contains `microsoft`). If it is none of
   these, tell me this prompt is for a Mac or a Windows PC, and stop.
3. Make a new, empty temporary folder. Download into it, from
   `https://raw.githubusercontent.com/stoda-ai/stoda-plugin/main/install/`:
   - Mac: `mac-install.sh` and `mac-install.sh.sha256`, then run `shasum -a 256 -c mac-install.sh.sha256` in that
     folder and stop if it fails. This only checks that the download arrived whole: both files come from the same
     repository.
   - Windows: `windows-install.ps1` and `wsl-bootstrap.sh`.
   - Ubuntu on Windows: `wsl-bootstrap.sh`.

   Read what you downloaded before you run it.
4. In that folder, run the installer with no arguments:
   - Mac: `bash mac-install.sh`
   - Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File .\windows-install.ps1`
   - Ubuntu on Windows: `bash wsl-bootstrap.sh`

   It can take several minutes. It checks each step first and skips what is already done.
5. If it stops and asks me to do something myself, show me its message word for word, with any line I have to paste
   in a code block of its own, and wait until I tell you it's done. Then run the same command again. Don't do that
   step another way, don't run sudo yourself and don't change the installer.
6. When it finishes, show me its last lines word for word. They say what to do next.
