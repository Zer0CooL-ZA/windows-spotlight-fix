@echo off
rem Double-click to install the automatic fix (no admin rights needed).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-AutoFix.ps1" %*
echo.
pause
