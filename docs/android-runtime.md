# Android runtime

Lineup's Android host targets phones, tablets, Android TV / Google TV and Android-based Fire TV
(Fire OS), API 28 or later. Release builds use application ID
`com.tjzine.lineup` with launcher label **Lineup**. Debug and profile builds use
`com.tjzine.lineup.dev` with launcher label **Lineup Dev**. Vega OS remains outside scope.
The private sideload APK contains `armeabi-v7a` and `arm64-v8a` only.

Flutter/Dart owns application policy, focus and interaction. `MainActivity` hosts
Flutter and installs one `lineup/platform` method handler; `PlatformChannel.kt`
dispatches platform operations. `openPlexLink` accepts no Dart URL: native code
opens the fixed public `https://plex.tv/link` address and reports whether a
browser opened. TVs without a browser retain the displayed PIN and QR code.
`moveTaskToBack` backgrounds the task without finishing it. Android does not
register the desktop `lineup/app_menu` handler.

The Dart composition root selects the existing native-player protocol on Android.
The Kotlin adapter uses Media3 for media/OS mechanisms while the shared Dart
coordinator retains playback and scheduling policy. Packages and bundled font
notices work offline, and Android native-runtime notices are generated into the
APK assets (see [Release packaging and runtime notices](#release-packaging-and-runtime-notices)). Android hides the Windows HDR-matching toggle and
exposes Settings during onboarding and the Licenses row under Support.

## Form factor

Before Dart starts, `MainActivity.getDartEntrypointArgs` appends exactly one
authoritative `--form-factor=tv|handheld` argument. It preserves other
entrypoint arguments (including debug `--media`) and removes caller-supplied
form-factor flags. Kotlin `DeviceForm.detect` is the single detection authority:
television UI mode, the leanback system feature, or `amazon.hardware.fire_tv`
means TV; all other cases mean handheld.

The activity shares one immutable result with the entrypoint and native player.
Docking or uiMode changes handled by the existing `configChanges` do not
reclassify the running composition.

Dart reads the argument synchronously before `runApp`, with no startup channel
request or timeout. Only a missing or malformed Android form-factor argument
reports through `FlutterError.reportError` and retains the TV fallback; reports
never dump entrypoint arguments. For this argument, debug builds log only the
resolved form factor.
Other hosts retain their desktop profile without requiring a native argument.
Android release builds still ignore development `--media` arguments.

This contract requires the activity-created engine used by the current plain
`FlutterActivity`. The pinned Flutter engine passes entrypoint arguments when
starting that engine; cached or already-running engines skip that execution.
Any future cached/prewarmed engine path must revise this contract first.

Dart sets handheld orientation by destination and display class. Android
reports whether the activity is in multi-window mode, where Dart leaves
orientation unrestricted. TV hardware retains its landscape orientation.
Physical Fire TV and Android 9 TV detection remain acceptance checklist items.

### Handheld system bars

Dart requests immersive bars in the Player while the OSD is hidden or the
window is in landscape, and requests visible bars on Player exit. The phone
fullscreen action requests landscape orientation independently of the observed
bar state. Kotlin uses the window insets controller on API 30+ and
immersive-sticky decor flags on API 28–29. Explicit show clears the legacy
hide flags while retaining edge-to-edge layout. TV keeps its fixed capability.

The handheld fullscreen event reports public application visibility. Android
can draw transient bars over the Player during a swipe while the application
still observes hidden bars. The overlay dismisses itself, and a swipe that
does change the application visibility produces an event.

## Playback adapter

`MainActivity` composes native default-z-order video, a Media3 SubtitleView and
transparent surface-rendered Flutter. `player/NativePlayerAdapter.kt` owns these
passive views and the method channel; `NativePlayerController.kt` owns protocol
validation, bounded queues, correlation and lifecycle fencing. A fresh
`Media3Engine` belongs to each load. See the [Android protocol details](native-player-protocol.md#android-backend)
for failure mapping, telemetry, bounded initial joins (up to 5 seconds early,
otherwise exact) and display limitations.

Media3 handles audio becoming noisy on handheld, so disconnecting headphones
pauses through the existing observed pause path. Dart retains the live-schedule
resume policy. The activity stops playback when Android stops it in the
background, including when a Recents transition backgrounds the task before
split entry.

Every load has its own HTTP dispatcher and live-call tracker. Retirement fences
new calls and cancels queued requests and delivered response bodies on the
cleanup worker. Cleanup waits up to one second for calls to terminate and retains
ownership for retry if the fence is incomplete. Idle connections and TLS session
resumption are shared across loads. Authentication stays on each request.

`plexSession` loads use the HLS module at the same Media3 version, with a
per-load origin pin before the existing redirect policy. Playlists, keys,
initialization files and segments must stay on the load's HTTPS scheme, host
and port, without userinfo or a token query. Session requests have no Plex
header or explicit player start position; a provided `startSeconds` is rejected,
including zero. HLS uses the playlist's own start. Direct Play retains the
guarded progressive source and existing start handling. `mediaCapabilities`
reads current decoder profiles, display HDR and Media3 audio-output capabilities
on the application looper; Dart owns eligibility and conversion policy.

`SessionHlsExtractors` decorates the pinned stock HLS factory for session loads.
It reads the actual initialized timestamp adjustment after the first loaded
fMP4 video sample; it does not add a renderer observer, custom HTTP client,
second playlist parser or sample timestamp rewrite. The per-load `SessionHlsClock`
publishes `pending`, `ready(adjustmentUs)` or terminal `unavailable(reason)` through
the ordinary generation/load-correlated native property channel. A normal seek
may replace the adjuster: pending is published before real initialized video
qualifies the new A1. A changed A is usable, with `clock_rebased` when the change
exceeds one actual video frame; unknown frame duration defers that diagnostic.
Replaced callbacks are ignored, while simultaneous live bases, invalid clocks,
HLS discontinuity and period/timeline mismatch become terminal unavailable with
`clock_unavailable`, not a Player error. Unsupported fMP4/video preconditions
stay pending. `time-pos` stays raw; Dart consumption and schedule alignment wait
for T4. T4 aligns on first ready only; post-seek A1 updates position only.
See the [clock wire contract](native-player-protocol.md#session-hls-adjustment-fact).

There is one authoritative Dart application; no Android Plex, schedule,
persistence or navigation implementation exists beside it. Windows/macOS keep
their existing libmpv adapters and transport contracts.

Synthetic runtime tools live in [tool/android/fixtures](../tool/android/fixtures/README.md).
The CA public certificate and trust override are debug-only. Fixture keys stay
outside the repository. Profile and release do not trust that CA. Use an assigned
device and loopback-only adb reverse; never feed private media or credentials to
the fixture entrypoint. JVM tests establish protocol/encoding behavior and
extractor regressions, while emulator media checks establish actual Media3
control behavior on that emulator. Neither replaces physical Fire TV/HDR/audio
or final integrated acceptance. Temporal G6 remains unverified; proceeding with
D8 does not establish its one-display-frame transition bound.

## Toolchain and builds

Use the Flutter identity in [tool/flutter_version.json](../tool/flutter_version.json)
(currently 3.50.1). Android uses the stock Flutter engine; desktop engine patches
are unrelated. The host uses Gradle 9.9.4, Android Gradle Plugin 9.3.3,
application KGP 2.4.21 and JDK 17. Compile/target SDK and NDK follow the pinned Flutter
SDK defaults (currently API 36 and NDK 28.2.13676358); minimum SDK is 28.
Install Android SDK platform-tools, platform 36 and build-tools 36.0.0, and the
NDK when required by the build. Current plugin/native-asset builds also require
SDK platform 35 and CMake 3.22.1. A Google TV API 36 arm64 AVD covers the modern
Back path; it cannot establish physical HDR, Dolby Vision or audio passthrough.

On the maintainer's Mac:

```sh
export PATH="$HOME/.cache/lineup-flutter/3.50.1/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
flutter pub get
# Disposable Android development key:
flutter build apk --debug --target-platform android-arm,android-arm64
```

The host explicitly filters native libraries to the two ARM ABIs, including
assets contributed by Dart native hooks. Its pinned-Flutter configuration keeps
Flutter from replacing that filter with the default ABI list.

The universal debug APK is `build/app/outputs/flutter-apk/app-debug.apk`.
Debug and profile use the disposable standard Android debug key. Release has no
Gradle signing configuration and produces an unsigned APK. The compatibility
`with-signing.sh` entrypoint only disables persistent Gradle daemons. Build code
has no production credential retrieval path. Run builds in an account/context
without production signing material or usable backups.

Development-key APKs cannot upgrade production-key installations. Use a separate
disposable emulator/device and preserve existing production installations and
data. Keep the authorized production key and protected backups in the isolated
signing context. Losing that key prevents in-place production updates.

The wrapper scripts and JAR are committed official Gradle 9.9.4 bytes.
`python3 tool/android/check-wrapper.py` checks their published identities and the
distribution checksum before Gradle execution. CI also runs the maintained
Gradle wrapper-validation action. Wrapper regeneration is a reviewed toolchain
update.

KGP 2.4.21 addresses CVE-2026-53914. The exact Guava 33.8.0-android runtime
constraint addresses the affected older transitive Android dependency. Actual
settings buildscript classpath and `releaseRuntimeClasspath` reports establish selected
versions through `check-resolved-dependencies.py`. [Kotlin advisory](https://github.com/advisories/GHSA-r937-wjx7-w2jp),
[Guava advisory](https://github.com/google/guava/security/advisories/GHSA-xxph-c9ww-hj94).
Flutter's included Gradle build requests KGP 2.2.20 and resolves 2.4.21
through Gradle's Kotlin DSL plugin. The app's settings classpath selects
KGP 2.4.21 and Guava 33.4.0-jre. The shipped runtime selects Guava
33.8.0-android. Keep the older SDK/build-tool advisory exposure
visible separately from those application dependency results.


Gradle verifies downloaded Maven metadata and artifacts against the committed
SHA-256 digests in `android/gradle/verification-metadata.xml`. After an Android
dependency or Flutter SDK change, regenerate it on macOS using a clean Gradle
user home, a disposable copy of the pinned Flutter SDK and Gradle's
`--write-verification-metadata sha256` option. Resolve ARM debug and release,
x64 debug, `:app:testDebugUnitTest` and the notice generator's Gradle report. Review the updated digests and use **Verify Android TV build** to
identify any Linux-only artifacts. The root metadata also covers Flutter's
included Gradle build. Gradle resolves the Android SDK JARs used by Robolectric,
verifies their pinned digests, and supplies their directory to the tests through
`robolectric.dependency.dir`. The JARs are test-only dependencies.

### Regenerate Gradle verification metadata on macOS

Start from a clean checkout with the intended dependency pins. Set
`FLUTTER_SDK` to the pinned SDK directory and `JAVA_HOME` to the JDK 17
directory before running these commands from the repository root in Bash.
The temporary Gradle home starts empty, and the Flutter copy keeps Gradle
writes out of the original SDK. Verify the committed wrapper before running Gradle. `flutter create` replaces
reviewed application inputs and is unsuitable for metadata regeneration.

```bash
set -euo pipefail
: "${FLUTTER_SDK:?Set FLUTTER_SDK to the pinned Flutter SDK directory}"
: "${JAVA_HOME:?Set JAVA_HOME to the JDK 17 directory}"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cp -R "$FLUTTER_SDK" "$scratch/flutter"
export PATH="$scratch/flutter/bin:$JAVA_HOME/bin:$PATH"
export ANDROID_HOME="$sdk"
export GRADLE_USER_HOME="$scratch/gradle"
export GRADLE_OPTS=-Dorg.gradle.project.android.builder.sdkDownload=false

flutter pub get --enforce-lockfile
python3 tool/android/check-wrapper.py
flutter --version
dart tool/check_toolchain.dart

apk_properties=(
  -Ptarget=lib/main.dart
  -Pbase-application-name=android.app.Application
  -Pdart-obfuscation=false
  -Ptrack-widget-creation=true
)
(
  cd android
  ./gradlew --write-verification-metadata sha256 \
    --no-daemon :app:assembleDebug :app:testDebugUnitTest \
    "${apk_properties[@]}" -Ptarget-platform=android-arm,android-arm64 -Ptree-shake-icons=false
  ./gradlew --write-verification-metadata sha256 --no-daemon :app:assembleDebug \
    "${apk_properties[@]}" -Ptarget-platform=android-x64 -Ptree-shake-icons=false
)

# Release is unsigned, including during metadata generation.
(
  cd android
  ./gradlew --write-verification-metadata sha256 --no-daemon :app:assembleRelease \
    "${apk_properties[@]}" -Ptarget-platform=android-arm,android-arm64 -Ptree-shake-icons=true \
    "-Pflutter.androidSdkRoot=$sdk" -Pflutter.installedNdkVersions=28.2.13676358 \
    "-Pflutter.sdkManagerPath=$sdk/cmdline-tools/latest/bin/sdkmanager"
)

# Inject metadata generation into the notice generator's exact Gradle command.
python3 - <<'PYTHON'
import importlib.util
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('notices', 'tool/android/generate-licenses.py')
generator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(generator)
run = generator.subprocess.run

def record(command, **kwargs):
    return run([command[0], '--write-verification-metadata', 'sha256', *command[1:]], **kwargs)

with patch.object(generator.subprocess, 'run', record):
    print(generator.run_gradle_report(Path('android').resolve(), 'releaseRuntimeClasspath'))
PYTHON
```

Review the metadata diff. For a Linux-only artifact such as AAPT2, download the
matching classifier from the same Maven repository and add its SHA-256 to the
metadata.

## Release packaging and runtime notices

The Android `versionCode` is the build number after `+` in `pubspec.yaml`.
It must strictly increase and exceed every build ever installed on maintainer
devices. Once a candidate has been signed with the production key, retire its
number permanently, even if the candidate is rejected. Before signing the
first public candidate, confirm that the planned build number `20` is higher
than every previously installed build.

Prepare a fresh full checkout at the reviewed commit, with every source input
committed and no untracked build inputs. Use non-shallow, non-sparse source
with no prior `build/` output or Android project cache. Run in a credential-free build context.
Supply the full 40-character reviewed commit and the applicable GitHub CI run URL.
The release verifier independently checks that run and its artifact digest.

```sh
export PATH="$HOME/.cache/lineup-flutter/3.50.1/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export GRADLE_OPTS=-Dorg.gradle.project.android.builder.sdkDownload=false
tool/android/build-release.sh "$REVIEWED_COMMIT" "$CI_RUN_URL"
```

The recipe resolves `releaseRuntimeClasspath`, requires Maven POM license
metadata for every external module, and checks the committed upstream license
text and dependency manifest under `android/app/src/main/assets/licenses/`.
Notice drift fails release preparation without rewriting tracked assets. After
an intentional dependency or Flutter SDK update, regenerate and commit the
notices before building:

```sh
python3 tool/android/generate-licenses.py --gradle-project android \
  --output android/app/src/main/assets \
  --flutter-root "$HOME/.cache/lineup-flutter/3.50.1/flutter" \
  --flutter-version 3.50.1 --license-cache build/android-license-cache
```

Add `--check` to verify the same graph without changing the asset tree; the
Android CI job runs this check too. Check mode bypasses the disk license cache
and fetches each distinct license URL once, so stale cached text cannot cause
false drift or conceal upstream changes. A failed fetch fails the check.
Flutter engine
artifacts are the explicit exception: their Maven POMs omit license metadata,
so the generator embeds the exact `LICENSE` file from the selected Flutter SDK.
Unknown or incomplete metadata fails closed; the generator never assumes a
license from a group name or artifact type. The generated tree includes
`BUILD-INFO.txt`, `licenses/NOTICES-SUMMARY.txt`, `licenses/DEPENDENCIES.txt`,
each resolved component's complete fetched license document, and any
artifact-specific `NOTICE` entries plus referenced license terms found in the
actual cached JAR. It is served offline through the existing `lineup/platform`
license operations using opaque asset IDs and bounded UTF-8 reads. Android
ships no LGPL runtime or Sources-and-rebuilding group.

`build-release.sh` checks the full HEAD and clean source before and after the
build, invokes the pinned Flutter checker, verifies official wrapper bytes and
uses a fresh temporary Gradle home. Each release starts with an empty Gradle
dependency cache. `android/gradle.properties` extends Gradle's retry window to
tolerate short-lived Maven Central rate limits (HTTP 429) on shared CI runners.
The `build-environment.init.gradle` adapter
uses Gradle's standard `DependencyReportTask` on the settings buildscript
classpath. The ordinary app/root `buildEnvironment` reports are empty because
this host declares its plugin dependencies in settings. It verifies committed notices and actual
resolved build/runtime dependencies, builds the two-ARM unsigned release APK,
then aligns it with SDK build-tools 36.0.0 `zipalign -P 16`. ZIP integrity and the
absence of JAR signature entries and APK Signing Blocks are checked before and
after alignment. `apksigner verify` must fail on the unsigned candidate.

Source and packaged manifests must disable backups and cleartext traffic, refer
to the reviewed extraction rules, enable modern Back, omit debug network
configuration, and remain non-debuggable. Both cloud backup and device transfer
must exclude every storage domain. Packaged extraction XML is decoded with
`apkanalyzer`; harness code and fixture CA bytes are rejected separately.

The build writes `build/android-release/lineup-unsigned-aligned.apk`, with
ordinary `SHA256SUMS`, resolved dependency reports and `build-evidence.txt` in the
same directory. Evidence records full source commit, supplied CI run URL,
application/version identity and tool versions. The CI run URL is a recorded
input. Signing never takes this local output. It takes the
`android-unsigned-<SHA>` CI artifact after the release verifier checks its GitHub
run identity and artifact digest; see
[release security](release-security.md#android-apk). A local working-diff build
establishes build behavior only. The reviewed clean candidate gate stays
mandatory.

Production signing uses maintained Android tools in a separate signing context.
Candidate scripts and build tools execute only in the build context. The release
verifier checks unsigned identity and alignment, the authorized production
certificate, the application and version, and the final signature and digest.
See [release acceptance](release-acceptance.md) for physical Android TV and Fire
TV upgrade and playback checks.


## Install, launch and logs

Always select the assigned device explicitly. Replace `emulator-5554` with the
actual assigned serial; never assume the default device.

```sh
adb -s emulator-5554 install -r -d build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -n com.tjzine.lineup.dev/com.tjzine.lineup.MainActivity
adb -s emulator-5554 shell input keyevent KEYCODE_DPAD_DOWN
adb -s emulator-5554 shell input keyevent KEYCODE_DPAD_CENTER
```

For a production-signed release upgrade, use
`adb -s <serial> install -r <apk>` with the same authorized signing key.

Debug/profile APKs use the `.dev` application ID and may use
`install -r -d` on a disposable emulator. `flutter install` uninstalls by
default, and `flutter run` can uninstall after an install failure, losing
sign-in and lineups. Use those tools only on disposable emulators.

For development media, Flutter 3.50.1 requires a **String ArrayList** extra
(`--esal`); `--esa` produces a `String[]` and crashes the embedding. Stop the
existing process first so the entrypoint runs again:

```sh
adb -s emulator-5554 shell am force-stop com.tjzine.lineup.dev
adb -s emulator-5554 shell am start -n com.tjzine.lineup.dev/com.tjzine.lineup.MainActivity --esal dart_entrypoint_args "'--media=https://localhost:8443/fixture.mp4?case=join&n=1'"
```

The nested quotes preserve `&` and `?` across the host/device shells. Escape any
commas in the URI as `\,`, because `--esal` splits on commas. This path is for
debug/profile synthetic media only; never pass credentials. Dart ignores
`--media=` in Android release builds. Desktop argument behavior is unchanged.

Capture diagnostics locally, then sanitize before sharing:

```sh
adb -s emulator-5554 logcat --pid="$(adb -s emulator-5554 shell pidof com.tjzine.lineup.dev)" > /tmp/lineup-android-local.log
adb -s emulator-5554 shell dumpsys meminfo com.tjzine.lineup.dev
adb -s emulator-5554 shell dumpsys gfxinfo com.tjzine.lineup.dev
adb -s emulator-5554 exec-out screencap -p > /tmp/lineup-android.png
```

Raw logcat and dumps are private evidence. Never commit credentials, tokens,
server addresses, account names or media titles.

## Synthetic session checks

The alternate [fixture entrypoint](../tool/android/fixtures/README.md#synthetic-session-hls-contract)
has a debug-only synthetic HLS case using the ordinary production transport and
adapter. It accepts no private capability input. The completed E6 observer and
live delivery tools are excluded from the merge candidate; historical results
remain tied to the preserved `54caf2e1` source and frozen APKs. Removing those
measurement tools does not establish new emulator, Fire TV, HDR or audio
acceptance for the production candidate.

## Storage and backup

`FileAppStore` retains its existing application-support directory and format
version guard. `flutter_secure_storage` uses Android Keystore-backed RSA OAEP
key wrapping with AES-GCM storage, without biometric prompts. Explicit
`AndroidOptions(resetOnError: false)` surfaces Keystore errors instead of
silently erasing credentials. macOS options and Windows behavior are unchanged.

Backup is disabled with `allowBackup=false`, `fullBackupContent=false`, and
[data extraction rules](../android/app/src/main/res/xml/data_extraction_rules.xml)
that exclude every credential/device-protected domain from cloud backup and
device transfer. The rules complement `allowBackup` on API 31+, where some
manufacturers still permit device transfer with that flag alone. See the
[Android backup contract](https://developer.android.com/identity/data/autobackup).
The app permits HTTPS traffic only and requests no cleartext exception.

The runtime smoke entrypoint in
[test/persistence/android_credential_smoke.dart](../test/persistence/android_credential_smoke.dart)
uses synthetic values and checks real native secure storage, exact-profile-key
restore/deletion, account/other-profile isolation, saved state and installation
identity across process restarts.
Run it **only on a fresh disposable emulator**, never a signed-in device:

```sh
flutter build apk --debug --target-platform android-arm,android-arm64 --target test/persistence/android_credential_smoke.dart
adb -s emulator-5554 install -r -d build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -n com.tjzine.lineup.dev/com.tjzine.lineup.MainActivity --esal dart_entrypoint_args "'write'"
# Observe U1_STORAGE_WRITE_PASS, force-stop, and install the same signed APK again.
adb -s emulator-5554 shell am force-stop com.tjzine.lineup.dev
adb -s emulator-5554 install -r -d build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -n com.tjzine.lineup.dev/com.tjzine.lineup.MainActivity --esal dart_entrypoint_args "'verify-and-delete'"
# Observe U1_STORAGE_RESTART_EXACT_DELETE_PASS. Restart to check deletion persisted.
adb -s emulator-5554 shell am force-stop com.tjzine.lineup.dev
adb -s emulator-5554 shell am start -n com.tjzine.lineup.dev/com.tjzine.lineup.MainActivity --esal dart_entrypoint_args "'verify-and-clear'"
# Observe U1_STORAGE_RESTART_UPGRADE_DELETE_PASS. Rebuild normal lib/main.dart.
```

## Support and acceptance limits

The primary physical target is the Fire TV Stick 4K Max (2nd generation,
AFTKRT), Fire OS 8 / API 30, with a 32-bit userland. An arm64 emulator does not
exercise its `armeabi-v7a` runtime. Record actual device/build identities with
results; installation support is not media or performance acceptance.

The 0.1.0 release uses Direct Play. The integrated Android host also supports
Plex sessions at Original quality, pending live Plex and physical acceptance.
Display-mode/HDR matching is unavailable and
unsupported audio cannot use an FFmpeg extension. Built-in ASS styling is
limited. The Studio manual editor and air check remain reachable but are not
TV-accepted. Physical playback, HDR/DV, passthrough, remote feel and viewing-
distance readability require their own device/human acceptance.

The mobile startup's pending TV36 rendering classification and physical Fire OS
detection are tracked in the [final acceptance obligations](open-obligations.md#android-mobile-startup-final-acceptance-october-30-2026).
They have not passed final acceptance.

## Subtitle presentation and device captions

Flutter owns the appearance of ordinary text subtitles. Media3 decodes them and
reports bounded styled text segments through the load-scoped `subtitle-cues`
property; the native SubtitleView receives no ordinary text. SSA keeps authored
styling unless the viewer opts into Lineup styling. Bitmap cues remain native.
Both native kinds scale live; supported bitmap geometry also raises and clamps.
The event queue reserves one of its 256 slots for the latest `subtitle-cues`
snapshot, including an empty clear; ordinary events have 255 slots. A first cue
cannot displace a completion or cause overflow. Pending cues replace in place
and remain protected during telemetry eviction and genuine ordinary overflow.

SSA's default text size compensates for letterboxing so its em size follows the
Lineup presentation rectangle. Native defaults are white with black outline,
transparent background and window, with embedded SSA styles/sizes enabled.

Device caption colors, edges, font scale and typeface come directly from
CaptioningManager through `lineup/device_captions`. Dart explicitly subscribes;
OS changes send `changed`, and cancel/activity cleanup removes the listener.
The style is read even when the OS captions switch is off. Fire OS backing of
these values still requires the physical-device check; emulator reads do not
prove that platform behavior.

The additive `subtitle-*` fixture corpus and focused generation command are
documented in [the fixture README](../tool/android/fixtures/README.md).
Routing/JVM tests establish bounds, span/alignment mapping, queue retention,
track rerouting, live transforms and view reset. Packaged emulator checks and
physical PGS/HDR/Fire OS acceptance remain separate evidence.

API 34 Android TV emulator validation confirms comparisons against all seven
specified Typeface families and live updates from the system Captions screen,
including style changes while its Display switch is off. This establishes the
Android OS channel; the Fire OS settings backing remains a physical check.

Direct Play decorates SSA through the existing extractor parser factory. The
single stock Media3 parser keeps authored behavior; bounded temporary markers
carry sign/drawing classification and inline i/b/u through cue serialization.
Private nonvisual annotations are removed before native drawing. Whole events
with pos/move/org/clip/iclip or positive p are omitted from Lineup drawing;
p0, literal backslashes and ordinary inline styles remain. Bare i/b/u and r
reset emphasis with the same grammar as the desktop parser. Live toggles use the
classification on already-decoded cues without reloading.

A decorator failure makes that track use original stock native cues, including
when styling is enabled. Already-current cues reroute immediately; fallback
never replaces them with an empty Lineup result. Original-input replay on a
failure skips callbacks already delivered, avoiding duplicate merge cues. Raw
input/rewrite scratch is capped at 64 KiB, 64 events and 256 style transitions;
there is no second parser, extra buffered timeline or retained raw-event cache.
An empty public parse releases SsaParser's reference to rewritten scratch after
each packet. HLS/transcoding is not wired to this decorator.

Media3 1.11.1 has an observed SSA overlap limitation: a paused same-load seek can
omit dialogue events with a shared start timestamp. The pinned 1.11.2 does not
change the SSA parser or seeking. A stock-parser control
reproduced the same native output, so changing Lineup styling cannot reconstruct
the missing events. See the [protocol's SSA limitation](native-player-protocol.md#android-subtitle-mechanisms)
for the control and its scope. Fresh-load recovery does not establish that the
failed seek works.
