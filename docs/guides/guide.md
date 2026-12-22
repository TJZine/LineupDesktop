---
title: The Guide
description: Browse scheduled programs while your tuned channel keeps playing.
---
# The Guide

The Guide shows what's on every channel now and for the next few hours. The channel you're watching keeps playing in the corner while you browse.
{ .lead }

<figure>
<a href="../images/guide-live.webp"><img src="../images/guide-live.webp" alt="Lineup Guide with The Leftovers tuned on channel 1 and Mystic River on channel 4 focused." width="1920" height="1080"></a>
<figcaption>The line across the schedule marks the current time. The highlighted program is the one you're inspecting, and <strong>Watching</strong> marks the channel you're tuned to.</figcaption>
</figure>

## Move around

If your lineup is empty, the Guide shows **No channels yet**. Choose **Set up channels** to [build your lineup](generate-lineup.md). On TV, press Select to start right away. The schedule and its controls appear once you have channels.

Moving through the Guide highlights a program without changing channels. Select a program that's on now to tune its channel and open the Player.

=== "Keyboard"

    | To | Press |
    | --- | --- |
    | Move between channels | ++arrow-up++ / ++arrow-down++ |
    | Move between programs | ++arrow-left++ / ++arrow-right++ |
    | Jump a page of channels | ++page-up++ / ++page-down++ |
    | Go back to now | ++home++ or ++p++ |
    | Watch the selected program | ++enter++ or ++space++ |
    | Find a channel | ++command+f++ on Mac, ++ctrl+f++ on Windows |
    | Close the Guide and return to the Player | ++escape++, ++backspace++, ++g++ or ++f2++. Without playback, these open the Lineup menu. |

=== "TV remote"

    | To | Press |
    | --- | --- |
    | Move between channels and programs | D-pad |
    | Jump a page of channels | Channel Up / Channel Down |
    | Watch the selected program | Select |
    | Reach search and the channel filter | Up from the first channel |
    | Return to the Player | Back, or the Guide button if your remote has one |

From the root Guide, the Guide button opens the Lineup menu, and Back sends Lineup to the background.

When nothing is playing, the corner shows artwork for the highlighted program if available. If you see **Select to watch**, select the program that's on now. On TV, the preview stays in place when you return to Lineup from the background. On desktop, choose **Back to player** in the header to return to active playback.

If a channel fails to play and another matches, choose **Next channel** in the picture. It follows your filter and wraps to the first matching channel. If you return to the Guide after the failed program ends, focus moves to what's on now on that channel.

## Go back to now

The Guide follows the clock until you browse earlier or later. It then keeps the time window and program you're inspecting. Choose **Now** to bring the schedule and focus back to the current time.

!!! tip
    Press ++p++ or the Play button on a media remote to jump straight back to what's on now.

When the current time is off screen, the button points back to the present. You'll see **← Now** when you're looking ahead or **Now →** when you're looking back. The tooltip and accessible label change to **Return to live**.

## Find a channel

Each time you launch Lineup, the Guide starts on **All channels**. The channel filter shows counts for all channels, **Favorites** if you have any, the available source types, and your libraries. Filtering keeps the original channel numbers. You can still [tune by number](../reference/controls.md#player) across the whole lineup.

Search by channel name or number within the selected filter. When the controls share the header, choose **Search channels** to open the field. **Clear search** stays available in the field as you type. If no channels match your search within the filter, you can also choose **Clear search** in the results. This keeps your filter in place.

If your filter disappears, for example when you remove your last favorite, the Guide switches to **All channels** and briefly tells you why.

## See more of the schedule

The Guide shows two hours by default. Switch to three or four hours from the menu next to **Now**. You can browse earlier with the time controls. There's no setting for how much past time to show or how many rows to fit.

On TV, the Guide shows six rows when the text fits and five otherwise. On desktop, the number of rows adjusts to your window and text size. In a narrow window or with larger text, the controls wrap below the header when they need more room.

## Program details

Above the schedule, you'll see the program's airing time, year, genres, and synopsis. For a program on now, the start and end times and time left appear above its progress bar.

By default the background takes its color from the poster. In **Settings** → **Appearance** you can use the program's backdrop or your theme instead. Turn on **Use title artwork** to show Plex title logos in place of text.

!!! note
    Programs that have already finished show only their time range. Programs still to come show their length.

The synopsis uses the available height and ends with an ellipsis when it needs more room. If there's no synopsis, the rest of the program details use that space. In a compact layout, year and genres can share the time line. Catalog facts can include resolution, dynamic range and audio.

A long title scrolls in the focused program cell. Other cells keep their titles still and shorten them to fit. **Reduce motion** turns the scrolling off.

??? note "When artwork is missing"
    A program with a poster keeps the same poster space while the image loads or if it fails. A program with no poster reference uses that space for details. A missing, failed, too short or too narrow title logo falls back to text.
