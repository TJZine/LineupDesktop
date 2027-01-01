---
title: Generate a lineup
description: Build suggested channels from your Plex libraries.
---
# Generate a lineup

Let Lineup suggest channels from your Plex libraries, then review what it will change.
{ .lead }

## Choose libraries

During first-run setup, start with **Choose libraries**. To generate channels later, open **Manage channels** and choose **Update lineup…**. If your lineup is empty, choose **Generate lineup…**.

Select the libraries to use, then choose **Scan selected libraries**. If all selected libraries are ready after the first scan, Lineup saves your selection. Once it succeeds, **Choose channels** opens automatically.

The scan shows page and item counts and marks each library as ready, empty, unsupported, canceled, or failed. Lineup remembers your saved choices even when it dims, unchecks, and disables unavailable libraries. You can cancel a scan, retry a failed row, scan again, or continue with just the selected libraries that are ready.

On TV, focus starts on the first library. If you stay on this screen with libraries ready, focus moves to the button that shows how many libraries you can continue with, such as **Continue with 2 libraries**.

Before you advance, you may see **Back to profiles** or **Back to sign-in**, depending on where you started. Choosing a protected profile again requires its PIN. Going back to sign-in ends your linked session. On TV, press Back on the remote. If a scan is running, Back cancels it first.

If there are no usable movie or show libraries, choose **Switch server** or [sign out](profiles-and-servers.md#sign-out).

??? note "Scan limits and partial scans"
    Continuing saves the selected ready libraries. Canceled or failed scans preserve the previous selection. Successful libraries remain available when you retry failures with the same profile and server.

    Collection discovery supports up to 100,000 records per collection listing and 100,000 member occurrences per library scan. Each listing or member stream stops at 1,000 pages. Repeated members and reads used to recover recreated collections count toward the member limit. If you hit the limit, reduce the collection inventory in Plex before rescanning. Retrying the same inventory reaches the same limit.

    Saved channels remain in place. An incomplete scan cannot establish that a saved collection source disappeared. If a saved lineup needs those collections, Lineup cannot restore or save that library selection until discovery succeeds. For temporary failures, use **Retry**.

## Choose channels

Choose playlists, collections, recently added content, genres, studios, actors, decades, or directors. Pick sources from individual libraries or group libraries. Choose a [playback order](schedules.md#playback-order), minimum programs per channel, and a limit for generated channels.

If no channels are suggested, open **Lineup rules** and lower **Minimum programs per channel** from 5 to 1.

Under **Lineup rules**, set **Channel order**. The default, **Mixed, like live TV**, interleaves channel types. When you build or replace a lineup, **Grouped by type** numbers channels together in the source order shown, largest first within each type. Lineup reserves custom channel numbers and saves your choice for next time.

A generated channel takes its name from its source, such as Drama. If two libraries share a channel name, Lineup shows the library beside it where space allows. Extra schedules can have numbers or playback labels, such as Drama 2 or Drama In Order. Icons distinguish TV, film, and mixed channels. Custom channels keep the names you give them.

??? note "Numbering and which channels fit"
    When you update a grouped lineup without changing the order, new channels take the first free number after the last channel of their type within its group. If the group has no room, Lineup puts them after the highest channel number.

    Lineup takes one eligible original from each enabled source in order, then repeats the order and skips exhausted sources. Extra versions start off and come after originals when enabled. Review distinguishes exclusions caused by your configured limit from those caused by running out of channel numbers.

## Review and apply

On **Review channels**, check the proposed lineup. For your first lineup, you see how many channels are ready to create. When updating a lineup, compare the totals now and after the change. Tabs show counts for **Added**, **Removed**, **Updated**, and **Unchanged**, in that order. Only tabs with channels appear. Search by name or number within the selected tab.

Choose how to apply an update. All three options keep your custom channels.

| Mode | What it does |
| --- | --- |
| **Update and add** | Updates matching generated channels and adds new ones. Existing numbers, including manual moves, stay the same unless you change **Channel order**. |
| **Replace generated channels** | Replaces generated programming. Matching channels keep their favorite status but can start at a different point in the schedule. |
| **Add as new channels** | Keeps all existing numbers and applies your chosen order only to new channels. |

If the plan removes channels, confirm the removals before applying your changes. On desktop, the confirmation stays visible while you inspect the list. On TV, it stands above the tabs and the search field.

On TV, press Right on a channel or group heading to jump to the main button, or to **Back to channels** if the main button isn't available yet. The hint reads **Press right on any channel to jump here**. While only your confirmation is missing, it reads **Confirm the removals above to continue** instead. Press Up to go back to the channel you were on. Moving around leaves your search and confirmation intact and saves nothing.

After an unchanged plan or a successful save, **View lineup** opens **Manage channels** on desktop. On TV, **Open guide** goes to the Guide. After a successful save, **Add a custom channel** opens Channel Studio.

??? note "Starting points and changes during review"
    Each new channel starts at its own point in its schedule. Lineup saves that starting point with the channel. **Update and add** keeps a matching channel's name, schedule starting point and favorite status. Changes to its programs or their lengths can change what plays when.

    If your lineup changes during review, review it again and apply it explicitly. A failed save preserves the prior lineup and review choices. If there are no changes, you can view the lineup without saving.
