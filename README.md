# Windows Spotlight "Learn about this picture" fix

Fixes the Windows 11 bug where right-clicking the **Learn about this picture** desktop icon, or choosing **Next desktop background**, switches you to Windows' four built-in stock images. Those are Nusa Penida (Indonesia), Ronda (Spain), a pier in Corinthia (Greece) and Sagano Bamboo Forest (Japan). Meanwhile your wallpaper keeps rotating through fresh Spotlight images as normal.

Common "fixes" (switching the background to Picture and back, deleting the `DesktopSpotlight` registry key, resetting the ContentDeliveryManager package, SFC/DISM) only work until it happens again. This fixes the actual cause.

## The cause

Windows Spotlight downloads desktop images in batches. **Usually a batch has 4 images, but sometimes it has only 3 or even 2.**

The "Learn about this picture" panel shows 4 thumbnails: the current image plus 3 more from the set. When the downloaded batch has fewer than 4, Spotlight falls back to its built-in list (`DefaultCreatives`), which always has exactly 4 stock images. Automatic rotation only needs one image at a time, which is why the wallpaper keeps working while right-click breaks.

Spotlight keeps the downloaded list in:

```
HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Creatives
    Creatives   (REG_SZ, a JSON array: one entry per downloaded image)
    ImageIndex  (REG_DWORD, which entry is on screen)
```

Evidence from about 6 weeks of monitoring one PC (Windows 11, build 26300):

| Downloaded batch | Right-click panel |
|---|---|
| Every batch with 4 images | worked |
| 5 batches with 3 images | showed the stock images every time |
| 1 batch with 2 images | showed the stock images |
| Same short batch, padded to 4 entries | **worked straight away** |

Things that turned out **not** to be the cause: monitor wake-up order or multi-monitor setups, sleep/resume, corrupted system files, the image cache, Explorer, and the desktop icon's own registry key. That key does flip to a stock image ID (100–103), but that's a symptom; correcting it alone doesn't help.

Occasionally a short batch also makes Spotlight **switch itself off**, so Settings shows **Picture** instead of Windows spotlight. That has to be turned back on by hand (see below).

## What the fix does

`Fix-Spotlight.ps1` reads the downloaded list. If it has fewer than 4 **different** images, it:

1. backs up the current list;
2. fills the gaps with **earlier Spotlight images that are still on your PC** (from previous downloads it has seen), and only repeats images if there are none;
3. restarts Explorer so Spotlight reloads the list. The taskbar blinks for a few seconds, and open File Explorer windows close.

With 4 or more different images it changes nothing. The next full download from Spotlight replaces the list as usual, so the change is temporary by design.

It doesn't download anything, contact any server, or change any other setting. Backups and saved lists are kept in `%LOCALAPPDATA%\SpotlightFix`.

## Use it

**Requirements:** Windows 11 (Windows 10 should work but is untested), Windows PowerShell 5.1 (built in), and Windows spotlight selected under Settings → Personalization → Background. No admin rights needed.

### Option 1: run it once when it breaks

Double-click **`Fix-Spotlight.cmd`**. It lists your current Spotlight images and fixes the list if needed.

To check without changing anything:

```powershell
.\Fix-Spotlight.ps1 -Check
```

### Option 2: fix it automatically (recommended)

Double-click **`Install-AutoFix.cmd`**. This copies the script to `%LOCALAPPDATA%\SpotlightFix` and adds a scheduled task, **Windows Spotlight 4-image fix**, for your user only. It runs hidden:

- every hour,
- 5 minutes after the PC wakes from sleep,
- 3 minutes after you sign in.

Spotlight doesn't signal when a download finishes, so the task checks regularly instead. Most runs find 4 images and do nothing. Each run is logged to `%LOCALAPPDATA%\SpotlightFix\auto-fix-log.txt`.

To remove it, double-click **`Uninstall-AutoFix.cmd`**. To also delete the log and backups:

```powershell
.\Uninstall-AutoFix.ps1 -RemoveData
```

### If the background switched to "Picture" on its own

1. Settings → Personalization → Background → set **Personalize your background** to **Windows spotlight**.
2. Run `Fix-Spotlight.cmd`, or wait for the automatic task.
3. Right-click the desktop icon → **Next desktop background** to move off the stock image.

## Notes

- **Run it from a normal PowerShell window, the `.cmd` files, or the scheduled task.** Apps installed as MSIX/Store packages, including some AI assistant desktop apps, get a *virtualized* copy of `HKEY_CURRENT_USER`. Registry writes made from inside them never reach Windows, even though they appear to succeed.
- **Don't share your `%LOCALAPPDATA%\SpotlightFix` folder or your registry exports publicly.** Spotlight's image entries include tracking URLs with device identifiers and your IP address.
- Spotlight's internals are undocumented and could change in any Windows update. The script only acts when the list looks as expected, and backs it up before every change.

## Reporting it to Microsoft

[`FEEDBACK-HUB.md`](FEEDBACK-HUB.md) has a ready-to-paste Feedback Hub report. More reports with this explanation make a proper fix more likely.

## License

MIT, see [LICENSE](LICENSE).
