---
title: Support reports
description: Review and share a redacted report when you need help.
---
# Support reports

Record a problem, then review a redacted support report before sharing it.
{ .lead }

## Record and copy

Recording is off by default. In **Settings** → **Support**, turn on **Record redacted diagnostics** before reproducing a problem. Choose **Open Diagnostics** to review recent events from this session. Back returns you to **Support**.

You can also choose **Details** from a Player error. Choose **‹ Back to Player** to return. If playback has ended, **‹ Back to Guide** takes you to the Guide instead.

If the event list is empty, Diagnostics tells you whether recording is off or no events have arrived yet. When recording is off, choose **Recording settings** on the card to open **Support**. Turning recording off clears the recorded events.

Start a channel to see playback details. Four cards summarize **Playback**, **Video**, **Picture**, and **Plex**. If Lineup doesn't know the playback method, it leaves out the line for it. **Picture** shows the reported HDR or SDR signal. It can't verify what your TV displays.

Choose **Copy redacted report** to copy the report. See [Privacy and stored data](../reference/privacy.md#diagnostics) for what a report contains.

??? note "What the technical details cover"
    Open **Technical details** to see facts grouped under **Application**, **Video output**, **Media signal**, and, where supported, **Display**. You can see the Plex connection route and latency when measured, decoded dimensions, and hardware decoder information.

    Reports include the same platform-specific display facts. On Windows, source HDR, renderer output, and Windows display state are separate observations. Windows can't verify the picture on your TV.

    A completed or failed library scan can log **Library scan budget usage** with `bytes`, `entries`, `requests`, and `elapsedMs`. These fields measure scan work Lineup admitted.

## Share safely

1. Review every line and screenshot.
2. Remove account and profile details, private server and media information, and personal file paths from reports and screenshots.
3. Never share Plex tokens, authorization headers, URLs containing credentials, credential-store contents, or unredacted crash dumps.

Use the [bug-report template](https://github.com/TJZine/LineupDesktop/blob/main/.github/ISSUE_TEMPLATE/bug_report.md) for ordinary issues. Report vulnerabilities privately through the [security policy](https://github.com/TJZine/LineupDesktop/blob/main/SECURITY.md).

??? note "For testers"
    Include the source commit or package `BUILD-INFO.txt`, Windows version, GPU and driver, display resolution and scaling, connection type, and exact reproduction steps.

    For black or hidden video, record the window size, scaling, fullscreen state, Guide layout, whether audio continues, and whether the problem follows a resize, minimize, or restore. Report it as a native composition problem with the current commit.

    If a replacement channel leaves stale audio or video, stop that scenario, record both channel transitions and timestamps, and report it as a native playback-lifetime problem.
