@echo off
rem Starts the ROPS resource server (port 7338) in the background.
rem Double-click it, or run it from any folder. Settings: tools\resource_server\config.json
rem Add -Foreground to keep it in this window (Ctrl+C stops it): start_resource_server.bat -Foreground
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "tools\resource_server\start.ps1" %*
if errorlevel 1 (
    echo.
    echo The resource server did NOT start. The reason is in the messages above.
    echo Log: logs\resource_server.log
) else (
    echo.
    echo Check it: open https://YOUR-DOMAIN:7338/health in a browser
    echo Stop it:  stop_resource_server.bat
)
echo.
pause
