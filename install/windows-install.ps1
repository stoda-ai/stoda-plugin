# Installs the stoda plugin into Ubuntu on WSL2: run from PowerShell, by Claude when the builder pastes
# install/prompt.md, with wsl-bootstrap.sh beside it. Safe to run again; it stops where the person has to act.
# Plugins run in Claude inside Ubuntu, never in Windows itself.
[CmdletBinding()]
param(
    [string]$SourcePath = ''
)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Run this entry point on Windows.' }
$build = [Environment]::OSVersion.Version.Build
if ($build -lt 19045) { throw 'Update Windows before onboarding (minimum build 19045; supported Windows 11 preferred).' }
# The same line wsl-bootstrap.sh gives (tests/install-plugin.bats checks): typed right after the user is made, it saves
# a second stop.
$tools = 'sudo apt-get update && sudo apt-get install -y git gh jq curl python3 ca-certificates'
$firstStart = "Open Ubuntu from the Start menu and choose a user name and password when it asks. Then, in that window, paste this line and press Return, type that password (nothing shows while you type) and press Return: $tools . When the prompt comes back, run this again."
$adminInstall = 'Open PowerShell as administrator (Start menu, type PowerShell, right-click it, Run as administrator), paste this line and press Return: wsl --install -d Ubuntu --no-launch . Restart the PC if it asks, then run this again.'
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Write-Output "WSL isn't installed. $adminInstall"
    exit 1
}
$distros = (& wsl.exe --list --quiet 2>$null) -replace "`0", ''
if ($LASTEXITCODE -ne 0 -or -not ($distros | Where-Object { $_.Trim() -eq 'Ubuntu' })) {
    # --no-launch: Ubuntu's first start asks for a user name and password, which only its own window can do.
    & wsl.exe --install -d Ubuntu --no-launch
    if ($LASTEXITCODE -notin @(0, 3010)) {
        Write-Output "Installing Ubuntu didn't work ($LASTEXITCODE). $adminInstall"
        exit 1
    }
    Write-Output "Ubuntu is installed. Restart the PC if Windows asked to. $firstStart"
    exit 1
}
# Check the guest kernel rather than parsing localized --list --verbose text.
$kernel = & wsl.exe -d Ubuntu -e uname -r
if ($LASTEXITCODE -ne 0) {
    Write-Output "Ubuntu doesn't start. Usually virtualisation is switched off in this PC's firmware (BIOS or UEFI: Intel VT-x, AMD-V or SVM), and Claude can't switch it on. Turn it on there, restart the PC, then run this again. If it is on, ask Stoda."
    exit 1
}
if ($kernel -notmatch 'WSL2|microsoft-standard') {
    throw 'Ubuntu must use WSL2. Run wsl --set-version Ubuntu 2, then rerun this script.'
}
# Until Ubuntu's first start has made a user, commands run in it as root.
$uid = "$(& wsl.exe -d Ubuntu -e id -u)".Trim()
if ($uid -eq '0') {
    Write-Output "Ubuntu has no user yet. $firstStart"
    exit 1
}
$bootstrap = Join-Path $PSScriptRoot 'wsl-bootstrap.sh'
if (-not (Test-Path -LiteralPath $bootstrap)) { throw 'Keep wsl-bootstrap.sh beside this script.' }
$linuxBootstrap = & wsl.exe -d Ubuntu -e wslpath -u $bootstrap
if ($LASTEXITCODE -ne 0 -or -not "$linuxBootstrap".Trim()) { throw 'Could not translate the bootstrap path.' }
$linuxBootstrap = "$linuxBootstrap".Trim()
$linuxSource = ''
if ($SourcePath) {
    $resolved = (Resolve-Path -LiteralPath $SourcePath).Path
    $linuxSource = & wsl.exe -d Ubuntu -e wslpath -u $resolved
    if ($LASTEXITCODE -ne 0 -or -not "$linuxSource".Trim()) { throw 'Could not translate the published set path.' }
    $linuxSource = "$linuxSource".Trim()
}
# -e runs bash directly, not through Ubuntu's default shell, which would reparse the arguments (the STO-2248 fix, as
# for wslpath above). Paths go as separate arguments, and the published set's only when one was given. The bootstrap
# needs no login shell: it sets its own PATH and runs claude by its full path. It prints what to do when it stops;
# its exit code is this script's.
$bootstrapArgs = @($linuxBootstrap)
if ($linuxSource) { $bootstrapArgs += $linuxSource }
& wsl.exe -d Ubuntu -e bash @bootstrapArgs
exit $LASTEXITCODE
