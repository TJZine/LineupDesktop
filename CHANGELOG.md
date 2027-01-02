# Changelog

## Unreleased

### New

- Keep watching a channel on your Android TV or Fire TV: choose **Continue on…** in the Lineup menu on your computer. The TV gets your lineup if it needs it and can undo that.
- Watch on Android phones and tablets: tap a program once to tune in, and pause and resume in either orientation.
- Browse 24 hours ahead in the touch Guide, shrink the picture to make room, and see the next five programs on a channel.
- Change channels from the list in the portrait Player, or from the Channels panel while you watch in landscape.
- Mark favorite channels on your phone, check which channels a new setup removes before you apply it, and see a channel's full schedule while you edit it.
- Ask your Plex server to convert titles your device can't play directly.
- A documentation site covers installing Lineup, first-run setup, the Guide and Player, channels, settings and troubleshooting.

### Improved

- See more of each episode title beside the desktop Guide preview, with season and episode numbers alongside the year and genres.
- Read focused Guide times more easily, see full channel limits, and choose visible hours from clearer menus.
- See clearer filter guidance, program counts, and scheduling feedback in Channel Studio.
- Keep sign-in steps together at larger text sizes and see which libraries are ready to use.
- Use consistent US spelling and punctuation in menus, prompts, and playback messages.
- See the show's name, not just the episode's, in the Guide header, **Up next**, channel number entry, the Lineup menu, and **On now**.
- Read times and lengths in one format, such as "10:56–11:42 PM" and "1h 54m left".
- Search a channel's matching programs in Channel Studio without mistaking the search for a channel filter.
- Open a program's full synopsis and cast from the desktop Player. On desktop and TV, see what differs when two channel edits conflict, and browse a generated channel's programs in Channel Studio.
- See every source in a mixed channel in Channel Studio, replace the mix, or keep it. When you reorder channels, see how many numbers will change.

### Fixed

- Keep focused controls clear of fading edges and preserve readable episode details and preview times at larger text settings.
- Count only confirmed usable libraries after a scan finishes.
- Restore design review captures for current navigation, TV, and scaled displays.
- Keep focused Settings controls visible, improve TV track selection and Diagnostics labels, and distinguish playback interruptions from startup failures.
- Keep the Guide header on the program you paused after its scheduled end passes.
- Show full Guide titles that contain numbers when there's room for them.
- Show matching channels, not just closed groups, when you search channels grouped by source.
- See the affected channels when you replace generated channels in a small window, and read full Settings choices at larger text sizes.
- Use Mint Noir's own focus color on desktop, and make focused Player controls easier to read on TV.
- Keep the confirmation and the channel list in view when an update removes channels, and always show which channel you're watching in the desktop Guide.
- See which row has focus in the TV Guide's channel filter and in Diagnostics.
- On phones and tablets, read a program's whole synopsis, see what's next instead of a cut-off time, and get one clear message when a sign-in code expires.
- See unchecked boxes and switched-off settings clearly in every theme.
- On TV, find missing sources and the removal confirmation above the channel list when you update your lineup, and always see which control has focus in the Guide, Manage channels and Channel Studio.
- Make out the buttons over the picture on phones and tablets when the scene is bright.
- When you move a channel with the keyboard or remote, its row and move controls stay in view.
- Holding Enter or Select no longer presses the button that gets the focus next.

## 0.1.0 — 2026-11-28

### Across platforms

- Scan the QR code or visit plex.tv/link, enter the displayed code, then choose a Plex Home profile, server and libraries.
- Generate scheduled channels from libraries, playlists, collections, and categories such as genre or decade.
- Browse the Guide with picture-in-picture playback, filter channels, and tune in to programs that are on now.
- Watch live channels with a mini Guide, direct channel entry, a sleep timer, and optional pause and seek controls.
- Choose audio and subtitle tracks and customize how text subtitles look.
- In Channel Studio, create and edit custom channels, copy generated channels into custom ones, and order hand-picked programs.
- Adjust themes, Guide hours, text size, motion, and focus indicators in Settings.
- Enable redacted Diagnostics to review playback and connection details and copy a support report.

### Windows

- Run the portable app on Windows 10 or 11 x64 with native playback and fullscreen HDR matching on compatible displays.

### macOS

- Use the Apple Silicon development build for native playback, picture-in-picture Guide browsing, and macOS fullscreen controls.

### Android TV, Google TV, and Fire TV

- Sideload the APK on Android TV and Google TV devices running Android 9 or later, or on compatible Fire TVs running Fire OS. Browse the Guide and play channels with a D-pad remote.

### Known limitations

- Windows builds are unsigned, and Smart App Control blocks them when enabled.
- macOS is available for private testing while distribution and runtime validation continue.
- The Android APK requires an ARM device. Playback uses Direct Play and depends on the device's decoders. Vega OS Fire TVs cannot install the APK.
