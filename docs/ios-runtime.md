# iOS runtime

**Status: it builds and passes its Swift tests in the iOS simulator on CI.
Nothing has run on an iPhone or iPad, or against a real Plex server.** The list
at the end says what that leaves open.

On December 29, 2026, a temporary test also played two of Apple's public
sample streams in the simulator, one H.264 and one HEVC, both fragmented MP4.
Each one opened paused, landed an exact seek within 0.1 seconds while still
paused, played, paused, and reached its end without reporting a pause. A
missing stream and an unreachable server each reported an error. The test is
not kept, because it needs the network.

Lineup's iOS host targets iPhone and iPad, iOS 15 or later, with the handheld
interface that Android phones and tablets use. The project is Flutter's own
template with Swift Package Manager.

## What each part is for

| Part | Needed by |
| --- | --- |
| `lib/` changes for the iOS host, `ios/` project, `PlatformChannel`, `PlayerViewController` | Any iOS build |
| `ios/Runner/NowPlaying.swift`, `lib/playback/now_playing.dart` | Any player |
| `ios/Runner/NativePlayer/`, its two hooks in `AppDelegate` and `SceneDelegate` | AVPlayer only |

The player is still to be confirmed by the channel-change speed test on a Mac.
If AVPlayer is too slow, an iOS build of the macOS libmpv player replaces
`NativePlayer/`. It would also change the sessions-only choices below.

## Playback

AVPlayer has no supported way to send Plex's token header with a direct file
and can't open MKV, so every program plays as a Plex HLS session, whose
address carries no token. `mediaCapabilities` says so with an empty
`containers` list, and Dart asks for a session at once. Plex copies streams
that fit Apple's HLS limits and converts the rest. The server therefore works
harder for an iPhone than for a device that plays files directly.

The video is an `AVPlayerLayer` view in the window, under a transparent
Flutter view. Plex burns the chosen subtitles into the picture, so Lineup's
subtitle style settings have no effect on iOS.

Audio uses the `playback` category, so it ignores the silent switch.

## Leaving the app

Playback stops when the viewer leaves the app and rejoins the schedule on
return, as on Android. It carries on only while the picture is in a Picture in
Picture window, which iOS opens by itself, or on a TV over AirPlay. The
`audio` background mode in `Info.plist` is for these two.

## Storage

Credentials are in the Keychain, readable only while the device is unlocked
and never copied to another device. Keychain items outlive the app: deleting
and reinstalling Lineup can find the old sign-in.

## Not done

- An AirPlay button in the Player. Control Center can already send the picture
  to a TV.
- The swipe back from the screen's edge.
- An app icon drawn for iOS. The current one is the macOS icon on a plain
  background.
- Signing, `PrivacyInfo.xcprivacy` and the export compliance key. The iOS
  workflow is not one of the required checks.
- Letting music from another app come back after Lineup stops.
- Codec and HDR facts in Diagnostics.

## To check on a Mac or a device

1. The app reaches the Guide after a real sign-in.
2. Video shows through the Flutter view, in the right place, in portrait and
   landscape and on iPad.
3. A channel joins at the right moment in the program. The clock assumes that
   AVPlayer's position in Plex's playlist is the position in the file.
4. H.264, HEVC and HDR10 play when Plex copies them. Apple requires HEVC in HLS
   to be tagged `hvc1`; what Plex writes is unknown.
5. Dolby Vision profile 8 looks right, and profiles 5 and 7 are converted.
6. The end of a program rolls into the next one, in the app and in Picture in
   Picture.
7. Picture in Picture opens on leaving the app before Dart hears that the app
   is hidden, and closing it stops playback.
8. AirPlay to a TV can reach the Plex server's address.
9. A server that is off, a lost network and an expired session each show the
   right message.
10. A phone call pauses playback, and it can be resumed.
11. The status bar and home indicator hide with the controls.
12. Lock screen and headphone buttons work.
