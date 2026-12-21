<#
.SYNOPSIS
  Removes the scheduled task installed by Install-AutoFix.ps1.

.PARAMETER RemoveData
  Also delete %LOCALAPPDATA%\SpotlightFix (the copied script, log, backups
  and saved image lists). Spotlight's own settings are not touched.
#>
[CmdletBinding()]
param(
    [string]$TaskName = 'Windows Spotlight 4-image fix',
    [switch]$RemoveData
)

$ErrorActionPreference = 'Stop'

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed scheduled task '$TaskName'." -ForegroundColor Green
} else {
    Write-Host "Scheduled task '$TaskName' was not installed."
}

$dataDir = Join-Path $env:LOCALAPPDATA 'SpotlightFix'
if ($RemoveData) {
    if (Test-Path $dataDir) {
        Remove-Item -Path $dataDir -Recurse -Force
        Write-Host "Deleted $dataDir." -ForegroundColor Green
    }
} elseif (Test-Path $dataDir) {
    Write-Host "Kept $dataDir (log and backups). Run with -RemoveData to delete it."
}
