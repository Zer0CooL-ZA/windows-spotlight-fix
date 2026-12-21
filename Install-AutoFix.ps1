<#
.SYNOPSIS
  Installs a scheduled task that runs Fix-Spotlight.ps1 automatically.

.DESCRIPTION
  Copies Fix-Spotlight.ps1 to %LOCALAPPDATA%\SpotlightFix and registers a
  scheduled task for the current user that runs it hidden:
    - every hour,
    - 5 minutes after the PC wakes from sleep,
    - 3 minutes after you sign in.
  Each run does nothing unless Spotlight has fewer than 4 different images.
  Output goes to %LOCALAPPDATA%\SpotlightFix\auto-fix-log.txt.

  No administrator rights needed. Run it again after updating the script.
  Remove everything with Uninstall-AutoFix.ps1.
#>
[CmdletBinding()]
param(
    [string]$TaskName = 'Windows Spotlight 4-image fix'
)

$ErrorActionPreference = 'Stop'

$source = Join-Path $PSScriptRoot 'Fix-Spotlight.ps1'
if (-not (Test-Path $source)) { throw "Fix-Spotlight.ps1 not found next to this installer." }

$dataDir = Join-Path $env:LOCALAPPDATA 'SpotlightFix'
if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory -Path $dataDir | Out-Null }
$script = Join-Path $dataDir 'Fix-Spotlight.ps1'
Copy-Item -Path $source -Destination $script -Force
$log = Join-Path $dataDir 'auto-fix-log.txt'

$user = "$env:USERDOMAIN\$env:USERNAME"

# conhost --headless runs PowerShell without flashing a window
$arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$script`" -LogPath `"$log`""
$action = New-ScheduledTaskAction -Execute "$env:WINDIR\System32\conhost.exe" -Argument $arguments -WorkingDirectory $dataDir

$atLogon = New-ScheduledTaskTrigger -AtLogOn -User $user
$atLogon.Delay = 'PT3M'

$nextHour = (Get-Date).Date.AddHours((Get-Date).Hour + 1)
$hourly = New-ScheduledTaskTrigger -Once -At $nextHour -RepetitionInterval (New-TimeSpan -Hours 1)

# "The system has returned from a low power state" (System log, Power-Troubleshooter, event 1)
$eventClass = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
$onWake = $eventClass | New-CimInstance -ClientOnly
$onWake.Enabled = $true
$onWake.Delay = 'PT5M'
$onWake.Subscription = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name=''Microsoft-Windows-Power-Troubleshooter''] and EventID=1]]</Select></Query></QueryList>'

$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew

$task = New-ScheduledTask -Action $action -Trigger @($atLogon, $hourly, $onWake) -Principal $principal -Settings $settings `
    -Description "Keeps Windows Spotlight's 'Learn about this picture' working by topping up short image batches to 4. Files and log: $dataDir"

Register-ScheduledTask -TaskName $TaskName -TaskPath '\' -InputObject $task -Force | Out-Null

Write-Host "Installed scheduled task '$TaskName'." -ForegroundColor Green
Write-Host "  Script: $script"
Write-Host "  Log:    $log"
Write-Host "Running it once now..."
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 10
if (Test-Path $log) {
    Write-Host "--- latest log entry ---"
    $lines = Get-Content $log
    $last = ($lines | Select-String '^=====' | Select-Object -Last 1).LineNumber
    if ($last) { $lines[($last - 1)..($lines.Count - 1)] | ForEach-Object { Write-Host $_ } }
} else {
    Write-Host "No log yet; check $log in a minute." -ForegroundColor Yellow
}
