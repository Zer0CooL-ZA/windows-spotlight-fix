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
  If it has fewer than 4 different images, or Spotlight has stopped
  downloading, it:
    1. asks Spotlight to download a new batch straight away (at most once
       every few hours);
    2. if that batch still has fewer than 4 images, backs the list up,
       fills the gaps with earlier Spotlight images that are still on disk
       (repeating images only if none are left), and restarts Explorer.
  With 4 or more different images it changes nothing.

  Every new set of images Spotlight downloads is saved to the data folder,
  so later short batches have something to borrow from.

  The download is requested from Windows' own Spotlight service, which
  fetches from Microsoft as it normally does. Nothing else is sent anywhere.

  The download trigger is adapted from spotlight-unstick by CNDN Dev (Eren),
  https://github.com/yamisagi/spotlight-unstick (MIT License).

.PARAMETER Check
  Only report the current state; change nothing and download nothing.

.PARAMETER NoDownload
  Don't ask Spotlight for a new batch; only top up the current list.

.PARAMETER NoRestart
  Don't restart Explorer after changing the list.

.PARAMETER LogPath
  Append this run's output to a log file (the scheduled task uses this).

.PARAMETER DataPath
  Where backups and saved image sets are kept.
  Default: %LOCALAPPDATA%\SpotlightFix

.PARAMETER KeyPath
  Registry key to work on. Only for testing; defaults to the real Spotlight
  key. Downloads are only requested when the real key is used.

.EXAMPLE
  .\Fix-Spotlight.ps1 -Check
  Shows the current image list and whether it needs fixing.
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$NoDownload,
    [switch]$NoRestart,
    [string]$LogPath,
    [string]$DataPath = (Join-Path $env:LOCALAPPDATA 'SpotlightFix'),
    [string]$KeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Creatives'
)

$ErrorActionPreference = 'Stop'
$Target = 4
$DownloadEveryHours = 4      # don't ask Spotlight for a new batch more often than this
$StalledAfterHours = 6       # retry date passed this long ago with no attempt = downloads have stalled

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

function Read-ImageList {
    # Reads the list: raw text, all entries, and the distinct images in order
    $raw = (Get-ItemProperty -Path $KeyPath -Name Creatives -ErrorAction SilentlyContinue).Creatives
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    $entries = @(Split-TopLevelObjects $raw | ForEach-Object { Get-EntryInfo $_ })
    $seen = @{}
    $unique = @($entries | Where-Object { if ($seen.ContainsKey($_.Id)) { $false } else { $seen[$_.Id] = $true; $true } })
    [pscustomobject]@{ Raw = $raw; Entries = $entries; Unique = $unique }
}

function Save-Batch($list) {
    # Remember every new set of downloaded images, so later short batches can borrow from it.
    # Lists this script wrote itself are not saved again.
    $key = (($list.Unique | ForEach-Object { $_.Id }) | Sort-Object) -join ','
    $isOurOwnList = ($script:lastWritten -ne '') -and ((($list.Entries | ForEach-Object { $_.Id }) -join ',') -eq $script:lastWritten)
    $known = @{}
    Get-ChildItem $backupDir -Filter 'batch-*.json' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $known[((@(Split-TopLevelObjects ([IO.File]::ReadAllText($_.FullName)) | ForEach-Object { (Get-EntryInfo $_).Id }) | Sort-Object) -join ',')] = $true } catch {}
    }
    if (-not $isOurOwnList -and -not $known.ContainsKey($key)) {
        $file = Join-Path $backupDir ("batch-{0}.json" -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
        [IO.File]::WriteAllText($file, '[' + (($list.Unique | ForEach-Object { $_.Text }) -join ',') + ']', $utf8)
        Write-Host "Saved this set of images for later: $(Split-Path $file -Leaf)"
    }
}

function Show-List($list) {
    Write-Host "Spotlight image list: $($list.Entries.Count) entries, $($list.Unique.Count) different image(s)"
    $n = 0
    foreach ($e in $list.Entries) { Write-Host ("  [{0}] {1}" -f $n, $e.Title); $n++ }
}

function Get-SpotlightState {
    $s = (Get-ItemProperty -Path $spotlightKey -Name State -ErrorAction SilentlyContinue).State
    if ($s) { try { return ($s | ConvertFrom-Json) } catch {} }
    return $null
}

function Invoke-SpotlightDownload {
    # Asks Windows' own Spotlight service to fetch a new batch now.
    # Adapted from spotlight-unstick by CNDN Dev (Eren), MIT License:
    # https://github.com/yamisagi/spotlight-unstick
    # Spotlight skips the fetch if WallpaperRefresh is under an hour old,
    # so that timestamp is moved back first.
    $before = Get-SpotlightState
    $back = (Get-Date).ToUniversalTime().AddDays(-2).ToString('yyyy-MM-ddTHH:mm:ssZ')
    Set-ItemProperty -Path $spotlightKey -Name WallpaperRefresh -Value $back -Type String

    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
            $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
    $await = {
        param($op, $type)
        $t = $asTaskGeneric.MakeGenericMethod($type).Invoke($null, @($op))
        if (-not $t.Wait(60000)) { throw 'Timed out waiting for the Spotlight service.' }
        $t.Result
    }
    [Windows.ApplicationModel.AppService.AppServiceConnection, Windows.ApplicationModel.AppService, ContentType = WindowsRuntime] | Out-Null
    [Windows.Foundation.Collections.ValueSet, Windows.Foundation.Collections, ContentType = WindowsRuntime] | Out-Null
    $conn = [Windows.ApplicationModel.AppService.AppServiceConnection]::new()
    try {
        $conn.AppServiceName = 'com.microsoft.desktopspotlight'
        $conn.PackageFamilyName = 'MicrosoftWindows.Client.CBS_cw5n1h2txyewy'
        $open = & $await ($conn.OpenAsync()) ([Windows.ApplicationModel.AppService.AppServiceConnectionStatus])
        if ("$open" -ne 'Success') { throw "Could not reach the Spotlight service ($open)." }
        [void](& $await ($conn.SendMessageAsync([Windows.Foundation.Collections.ValueSet]::new())) ([Windows.ApplicationModel.AppService.AppServiceResponse]))
    } finally { $conn.Dispose() }

    # Wait up to a minute for the fetch to be recorded
    for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Seconds 5
        $after = Get-SpotlightState
        if ($after -and $after.RetrieveIrisContentLastAttemptDate -ne $before.RetrieveIrisContentLastAttemptDate) {
            Start-Sleep -Seconds 5   # give it a moment to write the new list
            return [bool]($after.RetrieveIrisContentSuccess -and $after.RetrieveIrisContentStatusCode -eq 200)
        }
    }
    return $false
}

$spotlightKey = Split-Path $KeyPath -Parent
$isRealKey = $KeyPath -eq 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Creatives'

# Spotlight switched off entirely is a different failure: report it, don't touch the list
$enabled = (Get-ItemProperty -Path (Join-Path $spotlightKey 'Settings') -Name EnabledState -ErrorAction SilentlyContinue).EnabledState
if ($null -ne $enabled -and $enabled -eq 0) {
    Write-Host "Windows Spotlight is switched OFF. Turn it back on in Settings > Personalization > Background (choose 'Windows spotlight'), then run this again." -ForegroundColor Yellow
    exit 0
}

if (-not (Test-Path $KeyPath)) {
    Write-Host "Spotlight image list not found ($KeyPath)." -ForegroundColor Yellow
    Write-Host "Is Windows Spotlight selected as your desktop background? It may not have downloaded any images yet. Nothing to do."
    exit 0
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
$backupDir = Join-Path $DataPath 'backups'
if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$lastWrittenFile = Join-Path $backupDir 'last-written.txt'
$script:lastWritten = if (Test-Path $lastWrittenFile) { (Get-Content $lastWrittenFile -Raw).Trim() } else { '' }
$lastDownloadFile = Join-Path $DataPath 'last-download.txt'

$list = Read-ImageList
if (-not $list) {
    Write-Host "The downloaded image list is empty. Wait for Spotlight to download images, then run this again." -ForegroundColor Yellow
    exit 0
}
Show-List $list
if (-not $Check) { Save-Batch $list }

# Has Spotlight stopped downloading? (its retry date passed long ago without a new attempt)
$state = if ($isRealKey) { Get-SpotlightState } else { $null }
$stalled = $false
if ($state -and $state.RetrieveIrisContentRetryDate) {
    try {
        $retry = [DateTime]::Parse($state.RetrieveIrisContentRetryDate).ToUniversalTime()
        $attempt = [DateTime]::Parse($state.RetrieveIrisContentLastAttemptDate).ToUniversalTime()
        $stalled = ($attempt -lt $retry) -and (((Get-Date).ToUniversalTime() - $retry).TotalHours -ge $StalledAfterHours)
    } catch {}
}
if ($stalled) { Write-Host "Spotlight's next download was due $($state.RetrieveIrisContentRetryDate) but never happened." -ForegroundColor Yellow }

$short = $list.Unique.Count -lt $Target
if (-not $short -and -not $stalled) {
    Write-Host "OK: $($list.Unique.Count) different images, so 'Learn about this picture' should work. No change needed." -ForegroundColor Green
    exit 0
}

# Ask Spotlight for a new batch first (not in check mode, not too often)
if ($isRealKey -and -not $Check -and -not $NoDownload) {
    $lastDownload = if (Test-Path $lastDownloadFile) { try { [DateTime]::Parse((Get-Content $lastDownloadFile -Raw).Trim()) } catch { [DateTime]::MinValue } } else { [DateTime]::MinValue }
    if (((Get-Date) - $lastDownload).TotalHours -ge $DownloadEveryHours) {
        Set-Content -Path $lastDownloadFile -Value (Get-Date -Format 'o') -Encoding ASCII
        Write-Host "Asking Spotlight to download a new batch of images..."
        $ok = $false
        try { $ok = Invoke-SpotlightDownload } catch { Write-Host "Download request failed: $($_.Exception.Message)" -ForegroundColor Yellow }
        if ($ok) {
            $new = Read-ImageList
            if ($new) {
                $list = $new
                Write-Host "Download finished."
                Show-List $list
                Save-Batch $list
            }
        } else {
            Write-Host "Spotlight didn't download anything new (it may be holding off for a while)." -ForegroundColor Yellow
        }
    } else {
        Write-Host "Already asked Spotlight for a new batch at $($lastDownload.ToString('yyyy-MM-dd HH:mm')); not asking again yet."
    }
}

$entries = $list.Entries
$unique = $list.Unique
$raw = $list.Raw
$count = $entries.Count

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
    Write-Host "Check mode: nothing changed. Running without -Check would first ask Spotlight for a new batch, and if that is short too, set the list to:"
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
