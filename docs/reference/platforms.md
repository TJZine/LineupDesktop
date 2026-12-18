---
title: Platform support
description: See Lineup's current platform support and testing status.
---
# Platform support

See which systems Lineup targets and what still needs testing.
{ .lead }

| Platform | Current support |
| --- | --- |
| Windows 10 and 11, x64 | Primary desktop target. The release package is an unsigned portable ZIP. Use a current GPU driver or Vulkan Runtime that provides `vulkan-1.dll`. See [Windows installation](../getting-started/windows.md). |
| macOS, Apple Silicon | Development and private testing with libmpv playback, Guide picture-in-picture, HDR presentation, and Mac integration. The supported minimum is macOS 14 Sonoma. See [macOS](../getting-started/macos.md). |
| Android TV, Google TV, and Android-based Fire TV | Sideloaded APK for Android 9 or later on ARM (`armeabi-v7a` and `arm64-v8a`), with Media3 playback and D-pad controls. Vega OS devices cannot install Android APKs. See [Android TV and Fire TV](../getting-started/android-tv.md). |
| Apple TV | Feasibility research only. There is no tvOS implementation. |
| Linux | Lineup does not currently target Linux. |

See [Architecture](https://github.com/TJZine/LineupDesktop/blob/main/docs/architecture.md) for the playback platform boundaries.

## Testing status

Lineup has automated tests, and some builds have also been tested on real devices. These areas still need further checks.

### Windows

- Playback on different PCs, including the transition from one program to the next
- Video in the Guide and fullscreen Player
- Fullscreen HDR matching on Windows 10 and 11, including switching between HDR and SDR and restoring your original display setting
- HDR video, TrueHD and DTS audio decoded to PCM, and text and image subtitles
- Multiple monitors, high-DPI scaling, keyboard controls, screen readers and gamepads
- Running the portable ZIP on a clean PC

See [Windows Native Acceptance](https://github.com/TJZine/LineupDesktop/blob/main/docs/windows-native-validation.md) for the full checklist.

### Android TV and Fire TV

- Direct Play and everyday use with a remote across different devices
- Using Channel Studio's manual editor and schedule preview with only a remote
- Updating from one signed release to the next while keeping your lineup and sign-in

See [Android runtime](https://github.com/TJZine/LineupDesktop/blob/main/docs/android-runtime.md) for device and playback details.

### macOS

- Playback on Macs running macOS 14 Sonoma, the minimum supported version. The current test build has run on a newer version of macOS.
- Signed distribution and the remaining playback checks
