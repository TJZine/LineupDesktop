---
title: Custom channels
description: Build and tune a custom channel in Channel Studio.
---
# Custom channels

Build, preview, and tune your own channel in Channel Studio.
{ .lead }

## Manage channels

Open **Manage channels** and select a channel to open it in Studio. Search by name or number, or filter by **Favorites**, source type, or library. If your search finds nothing, choose **Clear search**.

- In **Channel order**, the **Source** column shows the programming type and library. An outlined **Custom** tag marks custom channels. A filled star marks a favorite.
- In **Grouped by source**, expand or collapse groups to see what's playing and how much time is left. **Custom** starts open. Search and filters work within groups, and a search opens every group with a match. Lineup remembers the view for this session.

Use **Select** to mark channels for **Delete selected**. **Reorder channels** returns you to **Channel order**.

Open the three-dot menu on a row to choose **Watch**, **Favorite** or **Remove from favorites**, and **Delete…**. You can also choose **Edit** for a custom channel or **Duplicate as custom** for a generated one.

- On desktop, right-click the row, press ++shift+f10++, or press ++menu++.
- On TV, press Right on the row and then Select, or hold Select on the row. Back closes the menu and returns focus to the channel. Menu switches to the Lineup menu.

## Start a channel

Choose **Add a custom channel**. On TV, focus starts on the programming source. Studio suggests a name based on that source. Once you edit the name, switching sources keeps your wording.

You can inspect a generated channel in Studio. Its programming is read-only, but you can edit the channel name and number and choose **Save identity**.

Choose **Duplicate as custom** to start a separate draft from a generated channel without changing the original. Lineup gives the draft the lowest available channel number.

## Choose programs

Choose **Library** for a channel based on library filters, **Plex playlist** to follow a playlist whose contents you manage in Plex, or **Hand-picked** to put titles in an order you choose. For a library, Studio shows whether the channel includes watched items. Filters apply as you choose them. Choose **Back** to close the picker and keep your selections. You can still use **Save channel** or **Tune in** while the picker is open. **Matching programs** lists what the filters find. Its search only looks through that list and doesn't change the channel.

A channel made from mixed sources lists each of them in order. To change what a custom one plays, choose **Replace source**, then **Library**, **Plex playlist**, or **Hand-picked**. This replaces the whole mix, not just one of its sources. **Keep the mix** brings the original back until you save.

In **Hand-picked**, use **Browse library** to search, filter, and select matching programs. You can select visible results together. Use **Channel programs** to reorder the list with the up and down arrow buttons. Counts remain visible, and your search and filters stay in place when you switch tabs.

A saved item missing from the current playable library shows **Unavailable — retained until removed**. Lineup keeps it in the list and leaves it out of the schedule until it can play it again.

## Preview the schedule

<figure>
<a href="../images/home-air-check.webp"><img src="../images/home-air-check.webp" alt="Channel Studio draft with the schedule preview showing what plays now and next." width="1920" height="1080"></a>
<figcaption>Channel Studio with the schedule preview on the right.</figcaption>
</figure>

Beside the channel name, **Draft**, **Unsaved changes**, or **Saved** tells you the current state.

**Schedule preview** shows what's on now and next, how timing and the repeat cycle work, and why programs are included. It uses the same scheduling rules as Guide and Player. It flags unavailable or invalid programming so you can fix it. See [How schedules work](schedules.md) for ordering and schedule stability.

The list starts with **ON NOW**. Select a later program to see its details. Use **Read more** for a longer synopsis or **Back to now** to return. A plain placeholder appears when a program has no artwork.

Scroll inside the preview. The footer shows how far the schedule reaches and whether it reflects your edits. Choose **Show next 6 hours** to extend the preview, up to 24 hours ahead.

??? note "When a new channel starts"
    Lineup staggers the start of each new or duplicated channel based on the length of its schedule cycle. This also applies to **Save as new custom channel**. Lineup saves the starting point that the schedule preview verified. If the available programs change before you save, Lineup verifies the new schedule first.

## Save, tune, or delete

Choose **Save channel** when you have valid changes. After saving, **Tune in** becomes the main action. Save again after making another edit before you can tune. A failed tune leaves your channel saved. If you leave with unsaved changes, choose **Discard changes** or **Keep editing**.

Deletion requires confirmation and is permanent.

??? note "If a save fails or conflicts"
    A failed save keeps the previous lineup and the entire draft. Fix the source, schedule, channel number, or storage issue shown and try again.

    If the saved channel changes while Studio is open, choose **Use saved version…** or **Replace saved version with my draft…**. Both paths ask you to confirm. If the saved channel changes again before you finish, Lineup asks you to resolve the conflict again.
