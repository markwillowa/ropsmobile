# Starts the ROPS resource server in the background from the repo root (C:\ropsmobile).
# Usage:  .\tools\resource_server\start.ps1                       (uses tools\resource_server\config.json)
#         .\tools\resource_server\start.ps1 -Config other.json
#         .\tools\resource_server\start.ps1 -Foreground           (logs to this window; Ctrl+C stops it)
param(
    [string]$Config = "tools\resource_server\config.json",
    [switch]$Foreground
)
$ErrorActionPreference = "Stop"
$repo = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $repo
if (-not (Test-Path $Config)) {
    Write-Error "Config $Config not found. Copy tools\resource_server\config.example.json to tools\resource_server\config.json and edit it."
}
$cfg = Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json
$port = if ($cfg.port) { [int]$cfg.port } else { 7338 }
if (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) {
    Write-Error "Port $port is already in use. Run stop.ps1 first, or check: Get-NetTCPConnection -LocalPort $port"
}
New-Item -ItemType Directory -Force -Path logs | Out-Null
$python = $null
foreach ($name in @("python", "python3", "py")) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { $python = $cmd.Source; break }
}
if (-not $python) { Write-Error "Python 3 not found on PATH" }
$serverArgs = @("tools\resource_server\server.py", "--config", $Config)
if ($Foreground) {
    & $python @serverArgs
    exit $LASTEXITCODE
}
$p = Start-Process -FilePath $python -ArgumentList $serverArgs -WorkingDirectory $repo -WindowStyle Hidden `
    -RedirectStandardOutput "logs\resource_server.out.log" -RedirectStandardError "logs\resource_server.err.log" -PassThru
$null = $p.Handle  # keep the handle so ExitCode is available after the process ends
Start-Sleep -Seconds 2
if ($p.HasExited) {
    Get-Content "logs\resource_server.out.log", "logs\resource_server.err.log" -ErrorAction SilentlyContinue | Select-Object -Last 20
    $p.WaitForExit()
    Write-Error "Resource server did not start (exit code $($p.ExitCode)). The reason is in the lines above."
}
Write-Host "Resource server started (pid $($p.Id)) on port $port. Log: logs\resource_server.log"
