@echo off
rem Stops the ROPS resource server gracefully (forcefully after 10 seconds).
rem Double-click it, or run it from any folder.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "tools\resource_server\stop.ps1" %*
echo.
pause
