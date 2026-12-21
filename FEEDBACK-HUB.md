# Feedback Hub report (ready to paste)

Open Feedback Hub (**Win + F**), choose **Report a problem**, and use the category **Desktop Environment → Windows Spotlight**.

**Title**

> Spotlight "Learn about this picture" falls back to the 4 stock images when a downloaded batch has fewer than 4 images

**Details**

> Windows Spotlight on the desktop sometimes downloads a batch of only 3 (once 2) images instead of 4. Whenever that happens, right-clicking the "Learn about this picture" icon, or choosing "Next desktop background", switches to the built-in DefaultCreatives set (entityIds 100–103: Nusa Penida, Ronda, Corinthia, Sagano). Automatic rotation keeps using the downloaded images.
>
> Registry: HKCU\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Creatives, value "Creatives" (a JSON array). With 3 entries the panel falls back to the stock set. Duplicating one entry so the array has 4, then restarting Explorer, fixes it immediately. Every 4-image batch over about 6 weeks worked; every short batch (five with 3 images, one with 2) broke it.
>
> Also seen with short batches: the desktop icon key (HKCU\Software\Classes\CLSID\{2cc5ca98-6485-489a-920e-b3e88a6ccce3}\shell\SpotlightClick\contentId) is set to a stock ID while the wallpaper shows a downloaded image. Once, Spotlight disabled itself (DesktopSpotlight\Settings\EnabledState = 0, background reverted to Picture). Separately, the content fetch sometimes stalls: State.RetrieveIrisContentRetryDate passes without a new attempt.
>
> Expected: the panel shows however many downloaded images there are, or Spotlight fetches a full batch, instead of falling back to the stock set.

**Steps to reproduce**

> 1. Use Windows spotlight as the desktop background.
> 2. Wait for a download where DesktopSpotlight\Creatives\Creatives has fewer than 4 entries.
> 3. Right-click the "Learn about this picture" desktop icon → Learn more, or Next desktop background.
> 4. The wallpaper and panel switch to the 4 stock images.

Attach a screenshot of the panel showing the stock images if you can. Ticking "Recreate my problem" while doing step 3 also helps.
