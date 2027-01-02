---
title: Privacy and stored data
description: Learn what Lineup stores and how diagnostics protect private data.
---
# Privacy and stored data

Lineup keeps your Plex sign-in in your system's secure credential storage and saves your lineup on your device.
{ .lead }

## Plex sign-in and servers

Your Plex account and profile credentials stay out of ordinary app data. Each discovered Plex Media Server has a separate credential. Lineup uses it only to contact that server during the current session and keeps it out of saved app data and the interface.

Canceling Plex sign-in clears the pending credentials before returning you to the welcome screen. If Lineup cannot confirm secure cancellation, follow the [sign-in recovery steps](../guides/troubleshooting.md#plex-linking-and-servers).

## Continue on another device

A computer and a TV talk directly over your home network, and only after you confirm the same number on both. What they send is encrypted: the channel you are watching and, when the TV needs it, your lineup. Your Plex sign-in is never sent. The TV answers only while Lineup is open and a computer has been added, or while its **Add a computer** page is open.

Each TV keeps copies of the last five lineups that were replaced. Signing out of Plex on a device also makes it forget the devices you added.

## Update or remove Lineup

Signing out stops playback and removes Plex sign-in credentials. Your lineup and media metadata remain in local app data. Removing that data through the operating system permanently deletes your saved setup, settings, and lineups.

On Windows, replacing or deleting the portable application folder leaves local app data in place. Sign out before removing the app folder if you want to remove your sign-in.

On Android TV and Fire TV, install an update over the Lineup app you already have. Uninstalling first removes your saved lineups and sign-in credentials.

## Diagnostics

Lineup records fixed event messages and a limited set of structured facts. It leaves out raw exceptions and error text from the playback engine, and filters the facts again when you copy a report. [Review a support report](../guides/support-reports.md) before sharing it because it can still describe private activity.
