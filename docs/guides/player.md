---
title: The Player
description: Watch the tuned channel with Lineup's playback controls.
---
# The Player

Watch the tuned channel and open its controls without leaving the picture.
{ .lead }

## On-screen controls

Move the pointer, click or tap the picture, or press ++enter++ to show the controls. On TV, press Select while they're hidden.

<figure>
<a href="../images/home-osd.webp"><img src="../images/home-osd.webp" alt="Player showing Princess Mononoke with its title, progress and actions along the bottom." width="1920" height="1080"></a>
<figcaption>The controls over the picture: the title and progress on the left, actions on the right, and the channel badge at the top.</figcaption>
</figure>

The progress bar shows elapsed time, total time, and time left when known. **Up next** shows the next program's start time and its show or movie title when available. On a phone or tablet, the time is left out first when space is short.

With **Use title artwork** enabled, Lineup shows Plex title artwork when it can load and fit it. Otherwise it shows the title in text. The Player uses the duration reported during playback when available and the schedule duration otherwise.

The controls hide after the time you choose in [Settings](settings.md). They stay open while keyboard focus is inside them, and the full timeout restarts when focus leaves. On TV, action keys reset the timeout and focus returns to the video when the controls hide. **Reduce motion** removes the Player overlay transition.

Open [Audio, subtitles and sleep](tracks-and-sleep.md) for track and timer controls. Unavailable playback actions stay disabled. See [Keyboard and remote](../reference/controls.md) for channel numbers, surfing, menu, and fullscreen shortcuts.

### Pause and seek

Lineup starts with **Pause and seek controls** off. The playback buttons are hidden, and Player shortcuts for play, pause, seek, stop, rewind, and fast forward are disabled. Channel surfing, number entry, Guide and Mini Guide tuning, tracks, sleep, menu, and fullscreen remain available.

Turn **Pause and seek controls** on under **Settings** → **Playback** for previous and next channel buttons, play and pause, and seeking. See [Keyboard and remote](../reference/controls.md) for supported keys. For playback through multiple media parts, see [How schedules work](schedules.md#program-endings).

## Now Playing

On desktop, click the program title or artwork in the controls to open Now Playing. On a keyboard, press ++i++ or ++arrow-down++ to expand the controls when a program is available. On TV, press Info if your remote has it, or press Down from the compact controls’ action row.

<figure>
<a href="../images/home-now-playing.webp"><img src="../images/home-now-playing.webp" alt="Now Playing for Princess Mononoke with poster, synopsis and cast." width="1920" height="1080"></a>
<figcaption>Now Playing adds the poster, synopsis and cast above the same controls.</figcaption>
</figure>

Now Playing stays open when the pointer moves. You still see the usual actions, inset progress bar, timing, and **Up next**. The panel shows the loaded program's title, episode, runtime, year, genres, poster, and up to three lines of synopsis when available. If a movie's title artwork appears, it takes the place of the title text. Format information can include rating, resolution, HDR, a video codec such as HEVC or H.264, the audio codec, and the audio channel count.

When Plex supplies cast details, up to four portraits appear with names and roles. Assistive technology can read the full cast details. Missing or failed portraits use a person silhouette. With no cast details, the layout leaves the space available for the rest of the panel.

On desktop and TV, choose **More info** when the synopsis is cut short or there are more than four cast members.

- On desktop, scroll with the mouse wheel, the scroll bar, or the arrow keys. Press ++escape++, choose **Close**, or click the picture to return to Now Playing.
- On TV, a hint tells you to scroll with Up and Down if the details don't fit. Press Back to return to Now Playing.

Press ++i++, ++enter++, ++escape++, Back, or **Close** to return to the compact controls. Use [Audio, subtitles and sleep](tracks-and-sleep.md) to go directly to a track list.

## Mini Guide

On a keyboard, press ++arrow-up++ from the video or compact controls. On TV, press Up with the controls hidden. The Mini Guide shows nearby channels over the picture. For episodes, you see the series name first, then the episode and time. The list stays open while you browse. Select a channel to tune it, open the full Guide, or close it when you're done.

## Fullscreen HDR on Windows

**Match display HDR in fullscreen** is on by default in **Settings** → **Playback**. Matching starts when you enter fullscreen playback in Player with the full Guide closed. Opening the Guide afterward keeps matching active. On compatible displays, Lineup tries to switch Windows HDR on for HDR programs and off for SDR programs, even if HDR was already on.

Leaving fullscreen, turning the setting off, stopping playback, an error, signing out, or closing Lineup ends matching, and Lineup tries to restore your original setting. A manual HDR change suspends matching and Lineup respects your choice. Moving to another display releases the old display and checks the new one.

Fullscreen HDR matching still needs testing on physical Windows systems. See [Platform support](../reference/platforms.md#testing-status).

??? note "How HDR switching works"
    Eligible starts can show **Preparing playback**, then **Starting playback…** after two seconds. Playback waits for a display switch and 1.5 seconds to settle. It starts sooner when a switch is unnecessary or cannot proceed. A switch request can hold playback for up to four seconds. If video information remains unknown, Lineup eventually proceeds. Play releases the hold immediately, and Pause cancels automatic resume if you've enabled **Pause and seek controls**. Holds also work with the setting off and count toward delays between programs.

    Lineup treats PQ and HLG video as HDR. It aims to present Dolby Vision as HDR10, using the HDR10 base layer for profile 7, and HDR10+ as static HDR10.

    A separate recovery process attempts to restore the original display setting if Lineup exits unexpectedly. Lineup changes display state only after confirming that process is ready. Power loss, an operating system crash, an interrupted shutdown, or ending both processes can leave the display in its last state.

## One window on Windows

If Lineup is already running, opening it again brings the existing window to the front. Any media file you pass to the second copy is ignored.
