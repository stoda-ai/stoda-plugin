# Invoked from the installed plugin in WSL; does not change WSL settings silently.
param([switch]$Install)
$ErrorActionPreference = 'Stop'
$paths = @("$env:LOCALAPPDATA\Programs\DockerDesktop\Docker Desktop.exe", "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe")
$docker = $paths | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $docker) {
    if (-not $Install) { throw 'Docker Desktop is missing. Run /stoda:setup.' }
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'Install App Installer (winget), then rerun setup.' }
    & winget.exe install --id Docker.DockerDesktop --exact --source winget --interactive
    if ($LASTEXITCODE -ne 0) { throw "Docker Desktop installer stopped ($LASTEXITCODE). Complete its prompts and rerun setup." }
    $docker = $paths | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $docker) { throw 'Docker Desktop was not found. Finish installation or restart if requested, then rerun setup.' }
Start-Process -FilePath $docker
Write-Output 'Complete Docker Desktop prompts; enable Settings > Resources > WSL integration > Ubuntu.'
