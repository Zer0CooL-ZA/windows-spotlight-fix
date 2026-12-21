@echo off
rem Double-click to check and fix the Windows Spotlight image list once.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Fix-Spotlight.ps1" %*
echo.
pause
