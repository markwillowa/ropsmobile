# Registers a Windows scheduled task that starts the resource server at boot (as SYSTEM) and
# restarts it up to 999 times, one minute apart, if it exits. Run in an elevated PowerShell.
# Remove with:  Unregister-ScheduledTask -TaskName "ROPS Resource Server" -Confirm:$false
param([string]$Config = "tools\resource_server\config.json")
$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$python = $null
foreach ($name in @("python", "python3", "py")) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { $python = $cmd.Source; break }
}
if (-not $python) { Write-Error "Python 3 not found on PATH" }
$action = New-ScheduledTaskAction -Execute $python `
    -Argument "tools\resource_server\server.py --config $Config" -WorkingDirectory $repo
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -AllowStartIfOnBatteries
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Limited
Register-ScheduledTask -TaskName "ROPS Resource Server" -Action $action -Trigger $trigger `
    -Settings $settings -Principal $principal -Force | Out-Null
Write-Host "Registered. Start it now with:  Start-ScheduledTask -TaskName 'ROPS Resource Server'"
