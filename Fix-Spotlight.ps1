<#
.SYNOPSIS
  Fixes the Windows Spotlight "Learn about this picture" bug, where the
  panel, "Next desktop background" and the desktop icon fall back to the
  four built-in stock images (Nusa Penida, Ronda, Corinthia, Sagano).

.DESCRIPTION
  Windows Spotlight sometimes downloads a short batch of only 2 or 3 desktop
  images. The "Learn about this picture" panel needs 4, so with fewer it
  falls back to the built-in stock set. Automatic rotation keeps working,
  which is why the wallpaper looks fine while right-click breaks.

  This script reads the downloaded image list from
  HKCU\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Creatives.
  If it has fewer than 4 different images, it backs the list up, fills the
  gaps with earlier Spotlight images that are still on disk (repeating
  images only if none are left), and restarts Explorer. With 4 or more
  different images it changes nothing.

  Every new set of images Spotlight downloads is saved to the data folder,
  so later short batches have something to borrow from.

  Nothing is sent anywhere. Everything stays on this PC.

.PARAMETER Check
  Only report the current state; change nothing.

.PARAMETER NoRestart
  Don't restart Explorer after changing the list.

.PARAMETER LogPath
  Append this run's output to a log file (the scheduled task uses this).

.PARAMETER DataPath
  Where backups and saved image sets are kept.
  Default: %LOCALAPPDATA%\SpotlightFix

.PARAMETER KeyPath
  Registry key to work on. Only for testing; defaults to the real Spotlight key.

.EXAMPLE
  .\Fix-Spotlight.ps1 -Check
  Shows the current image list and whether it needs fixing.
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$NoRestart,
    [string]$LogPath,
    [string]$DataPath = (Join-Path $env:LOCALAPPDATA 'SpotlightFix'),
    [string]$KeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Creatives'
)

$ErrorActionPreference = 'Stop'
$Target = 4

if ($LogPath) {
    $logDir = Split-Path $LogPath -Parent
    if ($logDir -and -not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    # Keep the log small: trim it once it passes ~200 KB
    if ((Test-Path $LogPath) -and ((Get-Item $LogPath).Length -gt 200KB)) {
        $tail = Get-Content $LogPath -Tail 400
        Set-Content -Path $LogPath -Value $tail -Encoding UTF8
    }
    Add-Content -Path $LogPath -Value ("`r`n===== {0} =====" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8
    $script:LogFile = $LogPath
}
function Write-Host {
    # Mirror console output into the log when -LogPath is given
    param([Parameter(Position = 0)]$Object = '', $ForegroundColor)
    if ($script:LogFile) { Add-Content -Path $script:LogFile -Value "$Object" -Encoding UTF8 }
    if ($ForegroundColor) { Microsoft.PowerShell.Utility\Write-Host $Object -ForegroundColor $ForegroundColor }
    else { Microsoft.PowerShell.Utility\Write-Host $Object }
}

function Split-TopLevelObjects([string]$json) {
    # Returns each top-level {...} object of a JSON array as its original
    # text, so nothing inside the entries is re-encoded or reformatted.
    $objs = New-Object System.Collections.Generic.List[string]
    $depth = 0; $inStr = $false; $esc = $false; $start = -1
    for ($i = 0; $i -lt $json.Length; $i++) {
        $ch = $json[$i]
        if ($inStr) {
            if ($esc) { $esc = $false }
            elseif ($ch -eq '\') { $esc = $true }
            elseif ($ch -eq '"') { $inStr = $false }
            continue
        }
        if ($ch -eq '"') { $inStr = $true }
        elseif ($ch -eq '{') { if ($depth -eq 0) { $start = $i }; $depth++ }
        elseif ($ch -eq '}') { $depth--; if ($depth -eq 0) { $objs.Add($json.Substring($start, $i - $start + 1)) } }
    }
    return $objs.ToArray()
}

function Get-EntryInfo([string]$objText) {
    # entityId, title and whether the image file is still on disk
    $o = $objText | ConvertFrom-Json
    [pscustomobject]@{
        Text   = $objText
        Id     = [string]$o.ad.entityId
        Title  = ($o.ad.iconHoverText -split "`r`n")[0]
        Exists = [bool]($o.ad.landscapeImage.asset -and (Test-Path -LiteralPath $o.ad.landscapeImage.asset))
    }
}

# Spotlight switched off entirely is a different failure: report it, don't touch the list
$settingsKey = Join-Path (Split-Path $KeyPath -Parent) 'Settings'
$enabled = (Get-ItemProperty -Path $settingsKey -Name EnabledState -ErrorAction SilentlyContinue).EnabledState
if ($null -ne $enabled -and $enabled -eq 0) {
    Write-Host "Windows Spotlight is switched OFF. Turn it back on in Settings > Personalization > Background (choose 'Windows spotlight'), then run this again." -ForegroundColor Yellow
    exit 0
}

if (-not (Test-Path $KeyPath)) {
    Write-Host "Spotlight image list not found ($KeyPath)." -ForegroundColor Yellow
    Write-Host "Is Windows Spotlight selected as your desktop background? It may not have downloaded any images yet. Nothing to do."
    exit 0
}

$raw = (Get-ItemProperty -Path $KeyPath -Name Creatives -ErrorAction SilentlyContinue).Creatives
if ([string]::IsNullOrWhiteSpace($raw)) {
    Write-Host "The downloaded image list is empty. Wait for Spotlight to download images, then run this again." -ForegroundColor Yellow
    exit 0
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
$backupDir = Join-Path $DataPath 'backups'
if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'

$entries = @(Split-TopLevelObjects $raw | ForEach-Object { Get-EntryInfo $_ })
$count = $entries.Count

# Distinct images, in order (a padded list can repeat the same image)
$seenIds = @{}
$unique = @($entries | Where-Object { if ($seenIds.ContainsKey($_.Id)) { $false } else { $seenIds[$_.Id] = $true; $true } })

Write-Host "Spotlight image list: $count entries, $($unique.Count) different image(s)"
$n = 0
foreach ($e in $entries) { Write-Host ("  [{0}] {1}" -f $n, $e.Title); $n++ }

# Remember every new set of downloaded images, so later short batches can borrow from it.
# Lists this script wrote itself are not saved again.
$batchKey = (($unique | ForEach-Object { $_.Id }) | Sort-Object) -join ','
$lastWrittenFile = Join-Path $backupDir 'last-written.txt'
$lastWritten = if (Test-Path $lastWrittenFile) { (Get-Content $lastWrittenFile -Raw).Trim() } else { '' }
$isOurOwnList = ($lastWritten -ne '') -and ((($entries | ForEach-Object { $_.Id }) -join ',') -eq $lastWritten)
$knownKeys = @{}
Get-ChildItem $backupDir -Filter 'batch-*.json' -ErrorAction SilentlyContinue | ForEach-Object {
    try { $knownKeys[((@(Split-TopLevelObjects ([IO.File]::ReadAllText($_.FullName)) | ForEach-Object { (Get-EntryInfo $_).Id }) | Sort-Object) -join ',')] = $true } catch {}
}
if (-not $Check -and -not $isOurOwnList -and -not $knownKeys.ContainsKey($batchKey)) {
    $batchFile = Join-Path $backupDir "batch-$stamp.json"
    [IO.File]::WriteAllText($batchFile, '[' + (($unique | ForEach-Object { $_.Text }) -join ',') + ']', $utf8)
    Write-Host "Saved this set of images for later: $(Split-Path $batchFile -Leaf)"
}

if ($unique.Count -ge $Target) {
    Write-Host "OK: $($unique.Count) different images, so 'Learn about this picture' should work. No change needed." -ForegroundColor Green
    exit 0
}

# Build a list of 4: the downloaded images first, then earlier Spotlight images that are
# still on disk (newest first), and only if those run out, repeats.
$newList = New-Object System.Collections.Generic.List[object]
$used = @{}
foreach ($e in $unique) { $newList.Add($e); $used[$e.Id] = $true }
$files = Get-ChildItem $backupDir -Filter '*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
foreach ($f in $files) {
    if ($newList.Count -ge $Target) { break }
    try { $cands = @(Split-TopLevelObjects ([IO.File]::ReadAllText($f.FullName)) | ForEach-Object { Get-EntryInfo $_ }) } catch { continue }
    foreach ($c in $cands) {
        if ($newList.Count -ge $Target) { break }
        if ($c.Exists -and -not $used.ContainsKey($c.Id)) { $newList.Add($c); $used[$c.Id] = $true }
    }
}
$borrowed = $newList.Count - $unique.Count
$i = if ($unique.Count -gt 1) { 1 } else { 0 }
while ($newList.Count -lt $Target) { $newList.Add($unique[$i % $unique.Count]); $i++ }

# Nothing better than what's there already? Leave it alone (no Explorer restart).
$currentIds = ($entries | ForEach-Object { $_.Id }) -join ','
$newIds = ($newList | ForEach-Object { $_.Id }) -join ','
if ($count -ge $Target -and $borrowed -eq 0) {
    Write-Host "Only $($unique.Count) different image(s) and no earlier images left on disk to borrow; the list is already padded with repeats. No change." -ForegroundColor Yellow
    exit 0
}
if ($currentIds -eq $newIds) {
    Write-Host "The list is already as good as it can be. No change." -ForegroundColor Green
    exit 0
}

if ($count -lt $Target) {
    Write-Host "PROBLEM: only $count image(s); the panel needs $Target, so it shows the stock images." -ForegroundColor Yellow
} else {
    Write-Host "PROBLEM: only $($unique.Count) different image(s); the list is padded with repeats." -ForegroundColor Yellow
}

if ($Check) {
    Write-Host "Check mode: nothing changed. Running without -Check would set the list to:"
    foreach ($e in $newList) { Write-Host "  - $($e.Title)" }
    exit 0
}

# Back up the current list before changing it
$backupFile = Join-Path $backupDir "creatives-$stamp.json"
[IO.File]::WriteAllText($backupFile, $raw, $utf8)
Write-Host "Backed up the current list to: $backupFile"
if ($borrowed -gt 0) { Write-Host "Borrowed $borrowed image(s) from earlier Spotlight downloads still on disk." }

$newJson = '[' + (($newList | ForEach-Object { $_.Text }) -join ',') + ']'

# Sanity check before writing
$verify = @($newJson | ConvertFrom-Json | ForEach-Object { $_ })
if ($verify.Count -ne $Target) { throw "New list has $($verify.Count) entries, expected $Target. Nothing written." }

Set-ItemProperty -Path $KeyPath -Name Creatives -Value $newJson -Type String
Set-Content -Path $lastWrittenFile -Value $newIds -Encoding ASCII
$after = @(((Get-ItemProperty -Path $KeyPath -Name Creatives).Creatives | ConvertFrom-Json) | ForEach-Object { $_ })
Write-Host "Set the list to $($after.Count) images." -ForegroundColor Green

if (-not $NoRestart) {
    Write-Host "Restarting Explorer so Spotlight reloads the list..."
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
}

Write-Host "Done. Right-click 'Learn about this picture' should show the real images now." -ForegroundColor Green
