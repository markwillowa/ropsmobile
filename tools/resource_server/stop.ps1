# Stops the ROPS resource server gracefully (it watches for the stop file), then forcefully
# after 10 seconds if it is still running. Run from anywhere.
param([string]$Config = "tools\resource_server\config.json")
$repo = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $repo
$cfg = if (Test-Path $Config) { Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
$stopFile = if ($cfg -and $cfg.stop_file) { $cfg.stop_file } else { "logs\resource_server.stop" }
$pidFile = if ($cfg -and $cfg.pid_file) { $cfg.pid_file } else { "logs\resource_server.pid" }
if (-not (Test-Path $pidFile)) { Write-Host "Not running (no $pidFile)."; exit 0 }
$serverPid = [int](Get-Content $pidFile)
$proc = Get-Process -Id $serverPid -ErrorAction SilentlyContinue
if (-not $proc) { Remove-Item $pidFile -Force; Write-Host "Not running (stale pid file removed)."; exit 0 }
New-Item -ItemType File -Force -Path $stopFile | Out-Null
for ($i = 0; $i -lt 10; $i++) {
    Start-Sleep -Seconds 1
    if (-not (Get-Process -Id $serverPid -ErrorAction SilentlyContinue)) { Write-Host "Resource server stopped."; exit 0 }
}
Stop-Process -Id $serverPid -Force
Remove-Item $pidFile, $stopFile -Force -ErrorAction SilentlyContinue
Write-Host "Resource server did not stop in 10 s and was terminated."
