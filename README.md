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

Occasionally a short batch also makes Spotlight **switch itself off**, so Settings shows **Picture** instead of Windows spotlight. That has to be turned back on by hand (see below).

## What the fix does

`Fix-Spotlight.ps1` reads the downloaded list. If it has fewer than 4 **different** images, it:

1. **saves the current batch** to its backups folder;
2. **asks Spotlight to download a new batch** straight away (at most once every 4 hours). If that batch has 4 images, it's done;
3. otherwise it **fills the new batch up to 4** with the images it just saved, then with older ones still on your PC. It only repeats images if there are none;
4. restarts Explorer so Spotlight reloads the list. The taskbar blinks for a few seconds, and open File Explorer windows close.

With 4 or more different images it changes nothing. The next full download from Spotlight replaces the list as usual, so the change is temporary by design.

It also notices when Spotlight has **stopped downloading**: its scheduled retry passed hours ago without an attempt. In that case it asks for a new batch the same way.

The download goes through Windows' own Spotlight service, which fetches from Microsoft as it normally does. Spotlight sometimes ignores the request if it downloaded very recently; the script then just fills the list. Nothing else is sent anywhere, and no other setting changes. Backups and saved lists are kept in `%LOCALAPPDATA%\SpotlightFix`. Use `-NoDownload` to skip the download step.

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

## Questions and feedback

- **Did it work for you, or have a question?** Post in [Discussions](https://github.com/Zer0CooL-ZA/windows-spotlight-fix/discussions). Your Windows build number (`winver`) helps.
- **Found a bug in the script?** [Open an issue](https://github.com/Zer0CooL-ZA/windows-spotlight-fix/issues) with the output of `Fix-Spotlight.ps1 -Check`. Remove any URLs from it first.

## Reporting it to Microsoft

**Please upvote the Feedback Hub report: https://aka.ms/AA14omur** (the link opens in Feedback Hub on Windows). Upvotes are what get a report in front of the Spotlight team.

If you'd rather file your own report, [`FEEDBACK-HUB.md`](FEEDBACK-HUB.md) has ready-to-paste text.

## Credits

The download trigger is adapted from [spotlight-unstick](https://github.com/yamisagi/spotlight-unstick) by CNDN Dev (Eren), MIT License. That project also explains why Spotlight's downloads stall.

## License

MIT, see [LICENSE](LICENSE).
