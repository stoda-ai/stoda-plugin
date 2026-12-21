# Share the complete bundle; run from PowerShell. Rerun after a requested reboot.
[CmdletBinding()]
param(
    [string]$SourcePath = ''
)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Run this entry point on Windows.' }
$build = [Environment]::OSVersion.Version.Build
if ($build -lt 19045) { throw 'Update Windows before onboarding (minimum build 19045; supported Windows 11 preferred).' }
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw 'Enable/install WSL2 from an Administrator PowerShell using wsl --install -d Ubuntu, restart if requested, then rerun this script.'
}
$distros = (& wsl.exe --list --quiet 2>$null) -replace "`0", ''
if ($LASTEXITCODE -ne 0 -or -not ($distros | Where-Object { $_.Trim() -eq 'Ubuntu' })) {
    & wsl.exe --install -d Ubuntu
    if ($LASTEXITCODE -notin @(0, 3010)) { throw "WSL install failed ($LASTEXITCODE). Follow its error; use Administrator PowerShell if elevation is required." }
    Write-Output 'Finish Ubuntu user creation. Restart if requested, then rerun this same script.'
    exit 1
}
# Check the guest kernel rather than parsing localized --list --verbose text.
$kernel = & wsl.exe -d Ubuntu -- uname -r
if ($LASTEXITCODE -ne 0 -or $kernel -notmatch 'WSL2|microsoft-standard') {
    throw 'Ubuntu must use WSL2. Run wsl --set-version Ubuntu 2, then rerun this script.'
}
$bootstrap = Join-Path $PSScriptRoot 'wsl-bootstrap.sh'
if (-not (Test-Path -LiteralPath $bootstrap)) { throw 'Keep wsl-bootstrap.sh beside this script (extract the complete bundle).' }
$linuxBootstrap = (& wsl.exe -d Ubuntu -e wslpath -u $bootstrap).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Could not translate the bootstrap path.' }
$linuxSource = ''
if ($SourcePath) {
    $resolved = (Resolve-Path -LiteralPath $SourcePath).Path
    $linuxSource = (& wsl.exe -d Ubuntu -e wslpath -u $resolved).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'Could not translate the bundle path.' }
}
# The supplied bootstrap has LF endings. Pass paths as argv: Windows PowerShell 5.1
# strips embedded quotes in bash -c strings, breaking extracted paths with spaces.
& wsl.exe -d Ubuntu -- bash $linuxBootstrap $linuxSource
if ($LASTEXITCODE -ne 0) { throw 'Bootstrap stopped. Follow the preceding next action, then rerun this script.' }
