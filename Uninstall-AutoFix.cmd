@echo off
rem Double-click to remove the automatic fix. Add -RemoveData to also delete its log and backups.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall-AutoFix.ps1" %*
echo.
pause
