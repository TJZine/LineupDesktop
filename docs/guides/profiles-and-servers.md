---
title: Profiles and servers
description: Choose your Plex Home profile and server.
---
# Profiles and servers

Choose who is watching and where Lineup gets your Plex libraries.
{ .lead }

## Plex Home profiles

After you link Plex, Lineup shows the picker if Plex returns more than one profile. Choose the person watching. Lineup uses a single profile automatically. If Plex returns no profiles, Lineup goes straight to server discovery.

A protected profile opens a four-digit PIN keypad. You can also use the number row or numeric keypad. A lock on the avatar marks a protected profile. **Admin** and **Restricted** appear when Plex identifies those roles. **Current** marks the selected profile when you reopen the picker, regardless of which card has focus.

On TV, a ring in your theme's focus color marks the focused avatar. Turn on **Large focus indicators** for a thicker ring. **Reduce motion** keeps the avatar at its usual size.

Each profile remembers its selected server. Your libraries, lineup, channel order and last channel are saved separately for each profile and server. App settings such as appearance, subtitles and diagnostic recording are shared on this device.

In **Settings** → **Account**, choose **Switch profile** or turn on **Show profile picker on startup** to ask who is watching when Plex returns multiple profiles.

## Plex Media Server

On first run, Lineup opens **Choose libraries** if Plex lists one server and Lineup connects to it. If the connection fails or Plex lists several servers, choose a server from the list. Lineup tries direct connections before relays.

Select anywhere on a row. **Yours** and **Shared with you** tell you who owns the server. **Current** marks your connection and **Previously used** marks a saved choice. If a connection check fails, the row shows **Unreachable**. Choose **Retry** to check again.

If you see **No servers found**, confirm the server is online and reachable, then choose **Refresh servers**. If your server works in another Plex app but is missing here, check that Plex offers a secure HTTPS connection. Lineup skips servers that offer only HTTP. Choose **Switch profile** if you expect to find the server under a different profile, or choose another server when one is available. In **Settings** → **Account**, you can see the connection route and latency or choose **Switch server** to reopen the list.

??? note "Connection labels"
    Each row shows the connection route and latency when Lineup has measured them. **Limited** means the connection uses a relay. **Very slow** means a delay of 500 ms or more.

## Sign out

Choose **Sign out of Plex** in **Settings** → **Account**, or **Sign out** from the server picker or an empty library setup. Confirm to stop playback and return to Plex linking. See [Privacy and stored data](../reference/privacy.md#update-or-remove-lineup) for what stays on the device.
