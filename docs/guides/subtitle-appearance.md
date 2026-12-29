---
title: Subtitle appearance
description: Adjust how subtitles look in Lineup.
---
# Subtitle appearance

Open **Settings** → **Subtitles** to change how subtitles look across Lineup.
{ .lead }

## Preview and saving

The preview shows a complete 16:9 picture. Sample subtitles scale with that picture, independently of the app's text size. This doesn't change how large subtitles appear during playback.

In a wide pane, the preview sits beside the controls. In a narrower pane, it appears above the controls and scrolls with them. You can see it on both the main page and **Customize**.

Changes appear in the preview while they save. A save failure restores the previous value and shows feedback beneath its control.

??? note "Changing several settings quickly"
    Later queued choices stay in order. A control stays focused and available during its own save.

## Style and layout

For **Style**, choose **Standard**, **Drop shadow**, **Classic box**, **High contrast**, or **Light**. **Custom** means your current style differs from the presets. Presets preserve **Size**, **Position**, **Font**, **Bold**, and both subtitle toggles.

Adjust **Size** from 50% to 300% and choose a **Position** on the main page. Open **Customize** to change text, edges, background, and window. Choose **‹ Subtitles**, or **Back** on a phone or tablet, to return to the main page with focus on **Customize**.

- For text, set **Text color**, **Opacity**, **Font**, and **Bold**. All seven fonts come with Lineup.
- In the edges group, choose a **Style** and an **Edge color**. Edge color is available when the style is above **None**. Phones and tablets call both text and edge color **Color**.
- The background paints behind each line. The window paints one box behind the caption. Each **Color** control becomes available when its **Opacity** is above **Off**.

**Reset to standard** restores all Lineup subtitle preferences and keeps your choice for **Use device subtitle settings**.

## Device and track behavior

On Android TV, **Use device subtitle settings** uses Android's caption style for plain text subtitles, even when Android's captions are off. Android's caption size also scales styled subtitles and supported image subtitles. Image subtitles keep their original colors and design.

**Position** and **Bold** stay in Lineup. While device settings are on, Lineup's style, font and size controls are disabled. Other platforms use Lineup's settings.

**Apply my style to styled subtitles** uses your style for ASS/SSA dialogue and drops signs and author positioning. Leave it off to preserve authored styling.

| Track kind | Windows and macOS | Android TV, Google TV and Fire OS |
| --- | --- | --- |
| Plain text (SRT, WebVTT, mov_text, CEA-608/708) | All appearance settings. WebVTT cue positions are unavailable. | All appearance settings. WebVTT and CEA-608 positions map to top, middle, or bottom. |
| ASS/SSA | Size, or all appearance settings with **Apply my style to styled subtitles** on. | Size, or all appearance settings with **Apply my style to styled subtitles** on. |
| Image subtitles (PGS, VobSub, DVB) | Size and position. Large subtitles can extend beyond the picture. | Size and position when the track supplies placement information Lineup can use. Otherwise, the original placement is preserved. |

See [Known limitations](../reference/limitations.md) for paused seeking with ASS/SSA on Android.

??? note "Before a device style is available"
    Until an Android caption style is available, the preview uses your saved Lineup style. If an update fails, it keeps the latest valid device style.

## TV remote

From the category rail, press Right to enter the controls. Up and Down move between enabled controls. Left returns to **Subtitles**. Select opens the menu at the current value or at **Standard** when the style is **Custom**. Select applies the choice. Back closes the menu and leaves the preview unchanged.
