import '../support/material_tooltip.dart';
import '../support/device_profile_test_support.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Tristate;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/lineup_shell.dart';
import 'package:lineup_desktop/app/handheld_navigation.dart';
import 'package:lineup_desktop/platform/handheld_system_ui.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/handheld_program.dart';
import 'package:lineup_desktop/diagnostics/diagnostics.dart';
import 'package:lineup_desktop/guide/guide_playback_placeholder.dart';
import 'package:lineup_desktop/ui/channel_identity.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/native_video_surface.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/playback/subtitle_layer.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/settings/subtitle_style.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/ui/handheld_sheet.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/icon_shadow.dart';
import '../support/test_doubles.dart';

part 'portrait_player_cases.dart';
part 'handheld_osd_fit.dart';
part 'handheld_player_channels.dart';
part 'handheld_native_recovery.dart';
part 'handheld_tune_admission.dart';

final _fixtureArtwork = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
final _fixtureLogoArtwork = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAlgAAAB4AQMAAAAUmx6AAAAAIGNIUk0AAHomAACAhAAA+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAADUExURfPo0u6COk8AAAAHdElNRQfqCQwOHSj8iqZhAAAAJXRFWHRkYXRlOmNyZWF0ZQAyMDI2LTA5LTEyVDE0OjI5OjQwKzAwOjAw3a1YngAAACV0RVh0ZGF0ZTptb2RpZnkAMjAyNi0wOS0xMlQxNDoyOTo0MCswMDowMKzw4CIAAAAodEVYdGRhdGU6dGltZXN0YW1wADIwMjYtMDktMTJUMTQ6Mjk6NDArMDA6MDD75cH9AAAAIElEQVRo3u3BMQEAAADCoPVPbQo/oAAAAAAAAAAAgJcBI6AAAZ0TDkkAAAAASUVORK5CYII=',
);
final _extremeWideArtwork = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAABLAAAAAUCAIAAAASgVNzAAAAIGNIUk0AAHomAACAhAAA+gAAAIDoAAB1MAAA6mAAADqYAAAXcJy6UTwAAAAGYktHRAD/AP8A/6C9p5MAAAAHdElNRQfqCQQBEhHq/110AAAAJXRFWHRkYXRlOmNyZWF0ZQAyMDI2LTA5LTA0VDAxOjE4OjE3KzAwOjAwct2ViQAAACV0RVh0ZGF0ZTptb2RpZnkAMjAyNi0wOS0wNFQwMToxODoxNyswMDowMAOALTUAAAAodEVYdGRhdGU6dGltZXN0YW1wADIwMjYtMDktMDRUMDE6MTg6MTcrMDA6MDBUlQzqAAAAjUlEQVR42u3XMQEAIAzAMMC/5yFjRxMFfXtn5gAAANDztgMAAADYYQgBAACiDCEAAECUIQQAAIgyhAAAAFGGEAAAIMoQAgAARBlCAACAKEMIAAAQZQgBAACiDCEAAECUIQQAAIgyhAAAAFGGEAAAIMoQAgAARBlCAACAKEMIAAAQZQgBAACiDCEAAEDUB/B/AyWGhzYyAAAAAElFTkSuQmCC',
);

Widget _playerDesktopCanvasBuilder(BuildContext context, Widget? child) =>
    DeviceProfileScope(
      profile: desktopProfile,
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

Widget _playerTvCanvasBuilder(BuildContext context, Widget? child) =>
    DeviceProfileScope(
      profile: tvProfile,
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

TransitionBuilder _playerCanvasBuilderFor(bool tv) =>
    (_, child) => DeviceProfileScope(
      profile: profileFor(tv),
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

void main() {
  tearDown(debugResetClearLogoCache);

  testWidgets('refinement controls show values and one inset timing row', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    final fixture = _Fixture(
      PlayerState.playing,
      shortPrograms: true,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          language: 'en',
          codec: 'aac',
        ),
      ],
    );
    addTearDown(fixture.dispose);
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          openGuide: () {},
          openMenu: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Playing'), findsNothing);
    final subtitles = find.byKey(const Key('player-osd-subtitles'));
    final label = tester.widget<Text>(
      find.descendant(of: subtitles, matching: find.byType(Text)),
    );
    expect(label.textSpan!.toPlainText(), 'Subtitles Off');
    final spans = (label.textSpan! as TextSpan).children!;
    expect(spans[0].style!.fontWeight, FontWeight.w600);
    expect(spans[1].style!.fontWeight, FontWeight.w400);
    expect(_drawnSize(tester, subtitles).height, 60);
    expect(
      tester
          .widget<Icon>(
            find.descendant(of: subtitles, matching: find.byType(Icon)),
          )
          .size,
      26,
    );
    expect(find.text('Audio English', findRichText: true), findsOneWidget);
    expect(find.text('More', findRichText: true), findsOneWidget);
    final line = _drawnRect(
      tester,
      find.byKey(const Key('player-osd-progress-line')),
    );
    final elapsed = _drawnRect(
      tester,
      find.byKey(const Key('player-osd-timing')),
    );
    final remaining = _drawnRect(
      tester,
      find.byKey(const Key('player-osd-remaining')),
    );
    final next = _drawnRect(tester, find.byKey(const Key('player-osd-next')));
    expect(line.center.dy, closeTo(1080 - 54, .01));
    expect(elapsed.left, 96);
    expect(line.left, greaterThan(elapsed.right));
    expect(remaining.left, greaterThan(line.right));
    expect(next.left, greaterThan(remaining.right));
    fixture.native.emitState(PlayerState.paused);
    await tester.pumpAndSettle();
    expect(find.text('Paused'), findsOneWidget);
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();
    expect(find.text('Playing'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'refinement number entry includes current program and unknown state',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing, shortPrograms: true);
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      fixture.player.appendChannelDigit('7');
      await tester.pumpAndSettle();
      final program = find.byKey(const Key('channel-number-program'));
      expect(program, findsOneWidget);
      final text = tester.widget<Text>(program);
      expect(
        text.data,
        contains(fixture.guide.currentProgram('channel')!.scheduled.item.title),
      );
      expect(text.data, contains('left'));
      expect(text.style!.fontSize, 19);
      final knownLabel = 'Channel 7, Channel. ${text.data}';
      final knownNodes = tester.semantics
          .simulatedAccessibilityTraversal()
          .where((node) => node.label == knownLabel)
          .toList();
      expect(knownNodes, hasLength(1));
      expect(
        knownNodes.single.getSemanticsData().flagsCollection.isLiveRegion,
        isTrue,
      );
      expect(
        tester.semantics.simulatedAccessibilityTraversal().where(
          (node) => node.label == text.data,
        ),
        isEmpty,
      );
      fixture.player.closeOverlay();
      fixture.player.appendChannelDigit('9');
      await tester.pumpAndSettle();
      expect(find.text('Not in this lineup'), findsOneWidget);
      expect(program, findsNothing);
      final unknownNodes = tester.semantics
          .simulatedAccessibilityTraversal()
          .where((node) => node.label == '9. Not in this lineup')
          .toList();
      expect(unknownNodes, hasLength(1));
      expect(
        unknownNodes.single.getSemanticsData().flagsCollection.isLiveRegion,
        isTrue,
      );
      expect(
        tester.semantics.simulatedAccessibilityTraversal().where(
          (node) => node.label == 'Not in this lineup',
        ),
        isEmpty,
      );
      fixture.player.closeOverlay();
      await tester.pumpWidget(const SizedBox.shrink());
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'refinement Mini Guide insets focus and protects every row with scrim',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final fixture = _Fixture(PlayerState.playing, channelCount: 5);
      addTearDown(fixture.dispose);
      fixture.player.showMiniGuide();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: _playerTvCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Browse ·'), findsNothing);
      final shelf = find.byKey(const Key('mini-guide-shelf'));
      final row = find.byKey(const Key('mini-guide-row-channel'));
      expect(_drawnSize(tester, row).height, 84);
      final clip = tester.widget<ClipRRect>(
        find.ancestor(of: row, matching: find.byType(ClipRRect)).first,
      );
      expect(clip.borderRadius, BorderRadius.circular(6));
      final identity = tester.widget<ChannelIdentity>(
        find.descendant(of: row, matching: find.byType(ChannelIdentity)),
      );
      expect(identity.numberWidth, 46);
      expect(identity.numberAlignment, TextAlign.end);
      final paintFinder = find
          .ancestor(of: shelf, matching: find.byType(CustomPaint))
          .first;
      final last = _drawnRect(
        tester,
        find.byKey(const Key('mini-guide-row-channel-4')),
      );
      final shelfRect = _drawnRect(tester, paintFinder);
      final solidEnd = last.bottom - shelfRect.top + 24;
      final [alphaBefore, alphaAfter] = await _miniGuideScrimAlpha(
        tester,
        paintFinder,
        [solidEnd - 2, solidEnd + 30],
      );
      expect(alphaBefore, closeTo(255 * .78, 1));
      expect(alphaAfter, lessThan(alphaBefore));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('short desktop Mini Guide keeps the fade below visible rows', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    const window = Size(960, 540);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = window;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2026, 11, 16, 12, 18);
    final fixture = _Fixture(
      PlayerState.playing,
      channelCount: 5,
      shortPrograms: true,
      guideClock: () => now,
    );
    addTearDown(fixture.dispose);
    const textSize = LineupTextSize.larger;
    fixture.lineup.fixtureActor.publishSettings(
      const LineupSettings(textSize: textSize, reduceMotion: true),
    );
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textSize.multiplier)),
          child: _playerDesktopCanvasBuilder(context, child),
        ),
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();

    final shelf = find.byKey(const Key('mini-guide-shelf'));
    final paint = find
        .ancestor(of: shelf, matching: find.byType(CustomPaint))
        .first;
    final scroll = find.byKey(const Key('mini-guide-scroll'));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)),
        )
        .position;
    final last = find.byKey(const Key('mini-guide-row-channel-4'));
    expect(find.byKey(const Key('mini-guide-next-channel-4')), findsOneWidget);
    expect(position.maxScrollExtent, greaterThan(0));
    final viewport = _drawnRect(tester, scroll);
    final scrim = tester.renderObject<RenderBox>(paint);
    double scrimY(double y) => scrim.globalToLocal(Offset(0, y)).dy;
    expect(_drawnRect(tester, last).bottom, greaterThan(viewport.bottom));
    final [initialAlpha] = await _miniGuideScrimAlpha(tester, paint, [
      scrimY(viewport.bottom) - 2,
    ]);
    expect(initialAlpha, closeTo(255 * .78, 1));

    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final solidEnd = scrimY(_drawnRect(tester, last).bottom) + 24;
    expect(solidEnd + 16, lessThan(scrimY(viewport.bottom)));
    final [rowAlpha, extensionAlpha, fadeAlpha] = await _miniGuideScrimAlpha(
      tester,
      paint,
      [solidEnd - 25, solidEnd - 2, solidEnd + 16],
    );
    expect(rowAlpha, closeTo(initialAlpha, 1));
    expect(extensionAlpha, closeTo(initialAlpha, 1));
    expect(fadeAlpha, lessThan(extensionAlpha));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('handheld Player composition', () {
    const configs = [
      (Size(412, 915), 2.625),
      (Size(360, 800), 3.0),
      (Size(800, 1280), 2.0),
      (Size(600, 960), 2.0),
      (Size(690, 840), 2.6),
      (Size(960, 600), 2.0),
      (Size(1280, 800), 2.0),
    ];
    const scales = [1.0, 1.3, 2.0];
    const audio = PlayerTrack(
      id: 1,
      type: PlayerTrackType.audio,
      language: 'eng',
      selected: true,
    );
    const secondAudio = PlayerTrack(
      id: 2,
      type: PlayerTrackType.audio,
      language: 'fra',
      selected: false,
    );
    const subtitle = PlayerTrack(
      id: 3,
      type: PlayerTrackType.subtitle,
      language: 'eng',
      selected: false,
    );

    void handheldTest(String name, WidgetTesterCallback callback) {
      testWidgets(name, (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await tester.runAsync(loadPinnedTestFonts);
          await callback(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    _portraitPlayerCases(handheldTest);
    _osdFitCases(handheldTest);

    _handheldChannelTests(handheldTest);
    _handheldNativeRecoveryTests(handheldTest);
    _handheldTuneAdmissionTests(handheldTest);

    for (final dvr in [false, true]) {
      handheldTest(
        'viewer and outside pauses, media keys and drag, controls=$dvr',
        (tester) async {
          var now = DateTime(2026, 12, 23, 12);
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
            shortPrograms: true,
            guideClock: () => now,
            playerClock: () => now,
            dvrControlsEnabled: dvr,
          );
          addTearDown(f.dispose);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(360, 800);
          addTearDown(tester.view.reset);
          f.native.emitControlEvents = true;
          final c = f.player;
          await _pumpHandheldPlayer(tester, f);
          expect(await c.tune('channel'), isTrue);
          f.native.emitState(PlayerState.playing);
          c.closeOverlay();
          await tester.pumpAndSettle();
          final pause = find.byTooltip('Pause');
          final resume = find.byTooltip('Resume');
          final video = find.byKey(const Key('handheld-player-video'));
          Future<void> picture() async {
            await tester.tapAt(tester.getTopLeft(video) + const Offset(80, 80));
            await tester.pump();
          }

          await picture();
          expect(pause, findsOneWidget);
          await picture();
          expect(pause, findsNothing);
          await picture();
          final timeout = Duration(
            seconds: f.lineup.settings.osdAutoHideSeconds,
          );
          await tester.pump(timeout);
          expect(pause, findsNothing);
          await picture();
          await tester.tap(pause);
          await tester.pumpAndSettle();
          expect(f.native.pausedValues, [true]);
          final watched = c.watchingProgram!;
          now = now.add(const Duration(minutes: 31));
          await tester.pump(const Duration(seconds: 31));
          expect(c.guide.currentProgram('channel')!.id, isNot(watched.id));
          expect(c.watchingProgram, same(watched));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const Key('handheld-player-strip')),
              matching: find.text('Program', findRichText: true),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const PageStorageKey('handheld-player-content')),
              matching: find.text('Replacement Program', findRichText: true),
            ),
            findsWidgets,
          );
          expect(resume, findsOneWidget);
          final beforeDrag = f.native.transportCommands;
          final progress = find.byType(Slider);
          expect(progress, dvr ? findsOneWidget : findsNothing);
          if (dvr) expectHandheldTarget(tester, progress, touch: true);
          await tester.dragFrom(
            tester.getBottomLeft(video) + const Offset(35, -10),
            const Offset(150, 0),
          );
          await tester.pumpAndSettle();
          expect(f.native.transportCommands - beforeDrag, dvr ? 1 : 0);
          tester.view.physicalSize = const Size(915, 412);
          await tester.pumpAndSettle();
          await tester.pump(timeout);
          await tester.pumpAndSettle();
          expect(resume, findsOneWidget);
          expect(f.native.pausedValues, [true]);
          await tester.tap(resume);
          await tester.pumpAndSettle();
          expect(f.native.pausedValues, [true, false]);
          expect(f.native.loadCalls, 1);
          for (final key in [
            LogicalKeyboardKey.space,
            LogicalKeyboardKey.keyK,
            LogicalKeyboardKey.mediaPlayPause,
            LogicalKeyboardKey.mediaPause,
          ]) {
            final before = f.native.pausedValues.length;
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
            expect(f.native.pausedValues.skip(before), [
              true,
            ], reason: key.keyLabel);
            await tester.sendKeyEvent(
              key == LogicalKeyboardKey.mediaPause
                  ? LogicalKeyboardKey.mediaPlay
                  : key,
            );
            await tester.pumpAndSettle();
            expect(f.native.pausedValues.skip(before), [true, false]);
          }
          const hook = LogicalKeyboardKey.headsetHook;
          const physical = PhysicalKeyboardKey.mediaPlayPause;
          final beforeHook = f.native.pausedValues.length;
          await tester.sendKeyDownEvent(hook, physicalKey: physical);
          await tester.pumpAndSettle();
          await tester.sendKeyRepeatEvent(hook, physicalKey: physical);
          await tester.sendKeyUpEvent(hook, physicalKey: physical);
          await tester.pumpAndSettle();
          expect(f.native.pausedValues.skip(beforeHook), [true]);
          await tester.sendKeyEvent(hook, physicalKey: physical);
          await tester.pumpAndSettle();
          expect(f.native.pausedValues.skip(beforeHook), [true, false]);
          await tester.tap(pause);
          await tester.pumpAndSettle();
          expect(f.native.pausedValues.skip(beforeHook), [true, false, true]);
          tester.view.physicalSize = const Size(360, 800);
          await tester.pumpAndSettle();
          await tester.tap(resume);
          await tester.pumpAndSettle();
          expect(f.native.pausedValues.skip(beforeHook), [
            true,
            false,
            true,
            false,
          ]);
          expect(f.native.loadCalls, 1);
          f.native.emitState(PlayerState.paused);
          await tester.pumpAndSettle();
          final beforeDedicated = f.native.pausedValues.length;
          await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
          await tester.pumpAndSettle();
          expect(f.native.loadCalls, 1);
          expect(f.native.pausedValues.skip(beforeDedicated), [true, false]);

          f.native.emitState(PlayerState.paused);
          await tester.pumpAndSettle();
          await tester.pump(timeout);
          expect(f.native.loadCalls, 1);
          await tester.tap(resume);
          await tester.pumpAndSettle();
          expect(f.native.loadCalls, 2);
          expect(f.native.pausedValues.skip(beforeDedicated), [true, false]);
        },
      );
      handheldTest('pause during a tune dispatches once, controls=$dvr', (
        tester,
      ) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          blockLoad: true,
          dvrControlsEnabled: dvr,
        );
        addTearDown(f.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        f.native.emitControlEvents = true;
        final tune = f.player.tune('channel');
        await tester.pump();
        expect(f.native.loadStarted.isCompleted, isTrue);
        await tester.tap(find.byTooltip('Pause'));
        await tester.pump();
        expect(find.byTooltip('Resume'), findsOneWidget);
        f.native.completeLoad();
        await tester.pumpAndSettle();
        expect(await tune, isTrue);
        expect(f.native.pausedValues, [true]);
        expect(find.byTooltip('Resume'), findsOneWidget);
      });
    }

    for (final state in [
      PlayerState.loading,
      PlayerState.ready,
      PlayerState.ended,
      PlayerState.playing,
    ]) {
      handheldTest('portrait pause presentation after $state', (tester) async {
        var now = DateTime(2026, 12, 24, 12);
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          guideClock: () => now,
          playerClock: () => now,
          shortPrograms: true,
          failControls: state == PlayerState.playing,
        );
        addTearDown(f.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        final c = f.player;
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        await tester.pump();
        if (state == PlayerState.ended) {
          now = now.add(const Duration(minutes: 30));
        }
        f.native.emitState(
          state,
          at: state == PlayerState.ended ? const Duration(hours: 1) : null,
        );
        await tester.pump();
        await tester.pump();
        if (state == PlayerState.ended) expect(f.native.loadCalls, 2);
        c.showOsd();
        await tester.pump();
        if (state == PlayerState.playing) {
          await tester.tap(find.byTooltip('Pause'));
          await tester.pump();
          expect(c.notice, isNotNull);
          expect(find.byTooltip('Pause'), findsOneWidget);
        }
        expect(find.byTooltip('Resume'), findsNothing);
        c.closeOverlay();
        await tester.pump();
        expect(find.byTooltip('Resume'), findsNothing);
        expect(find.byTooltip('Pause'), findsNothing);
      });
    }

    Future<_Fixture> immersive(
      WidgetTester tester, {
      bool block = false,
    }) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        blockLoad: block,
        dvrControlsEnabled: true,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f);
      f.native.emitControlEvents = true;
      return f;
    }

    Future<Completer<LineupPlaybackRequest>> rejectPlayingLoad(
      WidgetTester tester,
      _Fixture f,
    ) async {
      final recovery = Completer<LineupPlaybackRequest>();
      f.lineup.recover = () => recovery.future;
      f.lineup.diagnostics.enabled = true;
      expect(await f.player.tune('channel'), isTrue);
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      f.native.emitState(
        PlayerState.error,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await tester.pump();
      await tester.pump();
      return recovery;
    }

    for (final input in ['Pause', 'K', 'mediaPause', 'failure']) {
      handheldTest('slow handheld recovery accepts $input once', (
        tester,
      ) async {
        final f = await immersive(tester);
        final c = f.player;
        var preparing = false;
        c.addListener(() {
          if (c.status.state == PlayerState.loading) preparing = true;
        });
        final recovery = await rejectPlayingLoad(tester, f);
        expect(preparing, isTrue);
        expect(c.handheldPlaybackAction, HandheldPlaybackAction.pause);
        f.native.emitState(
          PlayerState.error,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await tester.pump();
        expect(c.status.state, PlayerState.loading);
        expect(find.byTooltip('Pause'), findsOneWidget);
        if (input == 'Pause') {
          await tester.tap(find.byTooltip('Pause'));
        } else {
          await tester.sendKeyEvent(
            input == 'K'
                ? LogicalKeyboardKey.keyK
                : LogicalKeyboardKey.mediaPause,
          );
        }
        await tester.pump();
        expect(f.native.pausedValues, isEmpty);
        expect(find.byTooltip('Resume'), findsOneWidget);
        final fail = input == 'failure';
        if (fail) {
          recovery.completeError(const PlayerUnavailable('Rejected'));
        } else {
          recovery.complete(f.lineup.playbackFor('program'));
        }
        await tester.pumpAndSettle();
        expect(f.native.pausedValues, isEmpty);
        expect(f.native.startPausedValues, fail ? [false] : [false, true]);
        expect(c.canRetry, fail);
        expect(c.notice, isNull);
        expect(
          f.lineup.diagnostics.entries.where(
            (e) =>
                e.message == DiagnosticEvent.playbackRequestFailed.message ||
                e.message == DiagnosticEvent.nativePlaybackFailed.message,
          ),
          hasLength(fail ? 1 : 0),
        );
      });
    }

    for (final state in [PlayerState.loading, PlayerState.ready]) {
      handheldTest('immersive playback disables the toggle at settled $state', (
        tester,
      ) async {
        final f = await immersive(tester);
        await f.player.tune('channel');
        f.native.emitState(state);
        f.player.showOsd();
        await tester.pump();
        expect(find.byTooltip('Resume'), findsNothing);
        expect(find.byTooltip('Pause'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.pump();
        expect(f.native.pausedValues, isEmpty);
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        f.player.showOsd();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Pause'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Resume'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.pumpAndSettle();
        expect(f.native.pausedValues, [true, false]);
      });
    }

    handheldTest('paused immersive preparation keeps the viewer command', (
      tester,
    ) async {
      final f = await immersive(tester, block: true);
      final tune = f.player.tune('channel');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(find.byTooltip('Resume'), findsOneWidget);
      f.native.completeLoad();
      await tester.pumpAndSettle();
      expect(await tune, isTrue);
      expect(f.native.pausedValues, [true]);
    });

    handheldTest('retiring playback cannot resume while waiting for stop', (
      tester,
    ) async {
      final f = await immersive(tester);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.paused);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Resume'), findsOneWidget);
      final gate = f.native.stopGate = Completer<void>();
      final stopping = f.player.stop();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      gate.complete();
      await stopping;
      expect(f.native.pausedValues, isEmpty);
      expect(f.native.loadCalls, 1);
    });

    for (final failed in [true, false]) {
      for (final key in [true, false]) {
        handheldTest('immersive playback recovery failed=$failed key=$key', (
          tester,
        ) async {
          final f = await immersive(tester);
          final c = f.player;
          await c.tune('channel');
          f.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          if (failed) {
            f.native.emitState(PlayerState.error, failureCode: 'network_error');
          } else {
            await c.requestStop();
          }
          await tester.pumpAndSettle();
          if (key) {
            await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
          } else {
            c.showOsd();
            await tester.pumpAndSettle();
            expect(find.byTooltip('Resume'), findsNothing);
            expect(find.byType(Slider), findsNothing);
            expect(find.byKey(const Key('player-osd-audio')), findsNothing);
            final action = find.widgetWithText(
              FilledButton,
              failed ? 'Retry' : 'Play',
            );
            expectHandheldTarget(tester, action, touch: true);
            await tester.tap(action);
          }
          await tester.pumpAndSettle();
          expect(f.native.loadCalls, 2);
          expect(f.native.pausedValues, isEmpty);
        });
      }
    }

    Future<_Fixture> recoverySlate(WidgetTester tester, bool failed) async {
      final f = await immersive(tester);
      final c = f.player;
      await c.tune('channel');
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      if (failed) {
        f.native.emitState(PlayerState.error, failureCode: 'network_error');
      } else {
        await c.requestStop();
      }
      await tester.pumpAndSettle();
      return f;
    }

    Future<void> sendPlayerKey(
      WidgetTester tester,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    handheldTest('rejected media Pause preserves the outside pause for Play', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        failControls: true,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f);
      final c = f.player;
      expect(await c.tune('channel'), isTrue);
      f.native.emitState(PlayerState.playing);
      f.native.emitState(PlayerState.paused);
      await tester.pumpAndSettle();
      expect(c.canPauseHandheld, isTrue);
      await sendPlayerKey(tester, LogicalKeyboardKey.mediaPause);
      expect(c.notice, isNotNull);
      expect(f.native.pausedValues, [true]);
      expect(c.handheldPaused, isTrue);
      await sendPlayerKey(tester, LogicalKeyboardKey.mediaPlay);
      expect(f.native.loadCalls, 2);
      expect(f.native.pausedValues, [true]);
      expect(f.native.startPausedValues, [false, false]);
    });

    for (final failed in [false, true]) {
      for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
        handheldTest('Sleep sheet activation ${key.debugName} failed=$failed', (
          tester,
        ) async {
          final f = await recoverySlate(tester, failed);
          final c = f.player;
          final before = (f.native.transportCommands, f.native.stopCalls);
          for (final choice in ['Done', '30 minutes']) {
            await tester.tap(find.text('Sleep'));
            await tester.pumpAndSettle();
            final focus = Focus.of(tester.element(find.text(choice)));
            if (choice != 'Done') focus.requestFocus();
            await tester.pumpAndSettle();
            expect(focus.hasPrimaryFocus, isTrue);
            final generation = c.overlayPresentationGeneration;
            await sendPlayerKey(tester, key);
            expect(c.overlayPresentationGeneration, generation);
            expect(f.native.loadCalls, 1);
            expect((f.native.transportCommands, f.native.stopCalls), before);
            expect(c.overlay, PlayerOverlay.osd);
            expect(c.sleepPickerOpen, isFalse);
            expect(
              c.sleepDuration,
              choice == 'Done' ? null : const Duration(minutes: 30),
            );
          }
        });
      }

      handheldTest('Sleep sheet arrows stay local failed=$failed', (
        tester,
      ) async {
        final f = await recoverySlate(tester, failed);
        final before = (f.native.transportCommands, f.native.stopCalls);
        await tester.tap(find.text('Sleep'));
        await tester.pumpAndSettle();
        for (final (key, label) in [
          (LogicalKeyboardKey.arrowUp, 'Done'),
          (LogicalKeyboardKey.arrowDown, 'Off'),
          (LogicalKeyboardKey.arrowDown, '30 minutes'),
          (LogicalKeyboardKey.arrowUp, 'Off'),
          (LogicalKeyboardKey.arrowUp, 'Done'),
        ]) {
          await sendPlayerKey(tester, key);
          expect(f.player.overlay, PlayerOverlay.osd);
          expect(f.player.sleepPickerOpen, isTrue);
          expect(
            Focus.of(tester.element(find.text(label))).hasPrimaryFocus,
            isTrue,
            reason: label,
          );
        }
        expect(f.native.loadCalls, 1);
        expect((f.native.transportCommands, f.native.stopCalls), before);
      });
    }

    for (final type in [
      null,
      PlayerTrackType.subtitle,
      PlayerTrackType.audio,
    ]) {
      handheldTest(
        'portrait sheet keys stay local for ${type?.name ?? 'Sleep'}',
        (tester) async {
          final f = await immersive(tester);
          tester.view.physicalSize = const Size(412, 915);
          await f.player.tune('channel');
          f.native.emitTracks(const [audio, secondAudio, subtitle]);
          await tester.pumpAndSettle();
          if (type == null) {
            f.player.showSleepTimer();
          } else {
            f.player.showTracks(type);
          }
          await tester.pumpAndSettle();
          final overlay = f.player.overlay;
          final before = (f.native.transportCommands, f.native.stopCalls);
          final done = Focus.of(tester.element(find.text('Done')));
          expect(done.hasPrimaryFocus, isTrue);
          await sendPlayerKey(tester, LogicalKeyboardKey.arrowDown);
          expect(f.player.overlay, overlay);
          expect(done.hasPrimaryFocus, isFalse);
          await sendPlayerKey(tester, LogicalKeyboardKey.arrowUp);
          expect(done.hasPrimaryFocus, isTrue);
          await sendPlayerKey(tester, LogicalKeyboardKey.space);
          expect(find.byKey(const Key('handheld-player-sheet')), findsNothing);
          expect(f.player.overlay, PlayerOverlay.osd);
          expect(f.native.loadCalls, 1);
          expect((f.native.transportCommands, f.native.stopCalls), before);
          expect(f.native.selectedTracks, isEmpty);
        },
      );
    }

    for (final failed in [false, true]) {
      handheldTest('slate Sleep focus stays in the sheet failed=$failed', (
        tester,
      ) async {
        final f = await recoverySlate(tester, failed);
        final c = f.player;
        FocusNode button(String text) =>
            Focus.of(tester.element(find.text(text)));
        for (final close in ['Done', '30 minutes', 'Back']) {
          button('Sleep').requestFocus();
          await tester.pump();
          expect(button('Sleep').hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(c.sleepPickerOpen, isTrue);
          expect(button(failed ? 'Retry' : 'Play').canRequestFocus, isFalse);
          expect(button('Sleep').canRequestFocus, isFalse);
          expect(button('Done').hasPrimaryFocus, isTrue);
          if (close == 'Back') {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.tap(find.text(close));
          }
          await tester.pumpAndSettle();
          expect(c.sleepPickerOpen, isFalse);
          expect(button('Sleep').hasPrimaryFocus, isTrue, reason: close);
          expect(f.native.loadCalls, 1);
        }
      });
    }

    handheldTest('retiring playback rejects seeks and still offers Sleep', (
      tester,
    ) async {
      final f = await immersive(tester);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      await f.player.requestStop();
      f.player.showOsd();
      await tester.pumpAndSettle();
      final before = f.native.transportCommands;
      for (final key in [
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyI,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(f.player.overlay, PlayerOverlay.osd);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();
      expect(f.native.transportCommands, before);
      await tester.tap(find.text('Sleep'));
      await tester.pumpAndSettle();
      expect(find.text('Sleep timer'), findsOneWidget);
    });

    handheldTest('mini playback uses the failed tune recovery action', (
      tester,
    ) async {
      final f = await immersive(tester);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.error, failureCode: 'network_error');
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: (_, child) => DeviceProfileScope(
            profile: _handheldPlayerProfile,
            child: LineupCanvas(child: child!),
          ),
          home: Scaffold(
            body: Align(
              child: HandheldMiniPlayer(
                controller: f.player,
                onOpenPlayer: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('handheld-mini-playback')));
      await tester.pumpAndSettle();
      expect(f.native.pausedValues, isEmpty);
      expect(f.native.loadCalls, 2);
    });

    for (final portrait in [false, true]) {
      handheldTest('slider cancellation and release portrait=$portrait', (
        tester,
      ) async {
        final f = await immersive(tester);
        final c = f.player;
        if (portrait) tester.view.physicalSize = const Size(412, 915);
        await c.tune('channel');
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        final slider = find.byType(Slider);
        final timeout = Duration(
          seconds: f.lineup.settings.osdAutoHideSeconds + 1,
        );
        for (final cancel in [true, false]) {
          c.showOsd();
          await tester.pumpAndSettle();
          final before = f.native.transportCommands;
          final gesture = await tester.startGesture(
            tester.getTopLeft(slider) + const Offset(5, 20),
          );
          await gesture.moveBy(const Offset(95, 0));
          await tester.pump(timeout);
          if (!portrait) expect(c.overlay, PlayerOverlay.osd);
          expect(
            tester.widget<Slider>(slider).value,
            isNot(c.position.inMilliseconds),
          );
          if (cancel) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          await tester.pump();
          expect(f.native.transportCommands - before, cancel ? 0 : 1);
          if (cancel) {
            expect(
              tester.widget<Slider>(slider).value,
              c.position.inMilliseconds,
            );
          }
          await tester.pump(timeout);
          expect(c.overlay, PlayerOverlay.none);
        }
      });
    }

    for (final change in [
      'rollover',
      'channel',
      'disable',
      'part',
      'recovery',
      'reflow',
    ]) {
      handheldTest('handheld drag ownership through $change', (tester) async {
        var now = DateTime(2026, 12, 24, 12);
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          shortPrograms: true,
          channelCount: 2,
          dvrControlsEnabled: true,
          guideClock: () => now,
          playerClock: () => now,
        );
        addTearDown(f.dispose);
        f.lineup.multipart = change == 'part';
        if (change == 'reflow') {
          f.native.capabilities = const PlayerCapabilities(
            displayMatching: false,
            fullscreen: PlayerFullscreenMode.systemBars,
          );
          await f.player.toggleFullscreen();
        }
        final refreshed = Completer<LineupPlaybackRequest>();
        if (change == 'recovery') f.lineup.recover = () => refreshed.future;
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = change == 'recovery'
              ? const Size(915, 412)
              : const Size(412, 915);
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        final c = f.player;
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing, at: const Duration(minutes: 5));
        await tester.pumpAndSettle();
        final slider = find.byType(Slider);
        double painted() => tester
            .widget<LinearProgressIndicator>(
              find.descendant(
                of: find.byKey(const Key('player-osd-progress-line')),
                matching: find.byType(LinearProgressIndicator),
              ),
            )
            .value!;
        final gesture = await tester.startGesture(tester.getCenter(slider));
        await gesture.moveBy(const Offset(90, 0));
        await tester.pump();
        final preview = painted();
        expect(preview, greaterThan(.5));
        switch (change) {
          case 'rollover':
            now = now.add(const Duration(minutes: 30));
            f.native.emitState(PlayerState.ended, at: const Duration(hours: 1));
            await tester.pumpAndSettle();
            expect(f.native.loadCalls, 2);
          case 'channel':
            expect(await c.tune('channel-1'), isTrue);
            expect(c.currentChannel!.id, 'channel-1');
          case 'disable':
            await f.lineup.updateSettings(
              (s) => s.copyWith(dvrControlsEnabled: false),
            );
          case 'recovery':
            f.native.emitState(
              PlayerState.error,
              failureCode: 'http_error',
              httpStatus: 401,
            );
            await tester.pump();
            expect(tester.widget<Slider>(slider).onChanged, isNull);
            refreshed.complete(f.lineup.playbackFor('program'));
            await tester.pump();
            expect(f.native.loadCalls, 2);
          case 'reflow':
            tester.view.physicalSize = const Size(690, 840);
          case 'part':
            await c.seekTo(const Duration(minutes: 2));
            expect(f.native.loadCalls, 2);
        }
        if (change == 'channel' || change == 'rollover') {
          await tester.pumpAndSettle();
          expect(painted(), 0);
          expect(tester.widget<Slider>(slider).onChanged, isNull);
        }
        f.native.emitState(PlayerState.playing, at: const Duration(minutes: 1));
        await tester.pumpAndSettle();
        if (change == 'rollover') {
          expect(c.watchingProgram!.scheduled.item.id, 'program-next');
        }
        final before = f.native.transportCommands;
        final progress = c.position.inMilliseconds / c.duration.inMilliseconds;
        expect(painted(), closeTo(progress, .001));
        if (change == 'disable') {
          expect(slider, findsNothing);
          await f.lineup.updateSettings(
            (s) => s.copyWith(dvrControlsEnabled: true),
          );
          await tester.pumpAndSettle();
        }
        await gesture.moveBy(const Offset(-20, 0));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(f.native.transportCommands - before, 0);
        expect(painted(), closeTo(progress, .001));
        if (change == 'recovery') {
          await tester.pump(
            Duration(seconds: f.lineup.settings.osdAutoHideSeconds + 1),
          );
          expect(c.overlay, PlayerOverlay.none);
        }
      });
    }

    for (final window in [const Size(915, 412), const Size(1280, 800)]) {
      handheldTest('handheld channel buttons follow the badge at $window', (
        tester,
      ) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 3,
        );
        addTearDown(f.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = window;
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        expect(await f.player.tune('channel-1'), isTrue);
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        final badge = find.byKey(const Key('player-osd-channel-bug'));
        final down = find.byTooltip('Channel down');
        final up = find.byTooltip('Channel up');
        expectHandheldTarget(tester, down, touch: true);
        expectHandheldTarget(tester, up, touch: true);
        expect(tester.getCenter(down).dx, lessThan(tester.getCenter(up).dx));
        final scale = LineupCanvas.scaleOf(tester.element(badge));
        expect(
          tester.getTopLeft(up).dy - tester.getBottomLeft(badge).dy,
          closeTo(8 * scale, .01),
        );
        expect(find.bySemanticsLabel(RegExp('Open Mini Guide')), findsNothing);
        for (final (button, target) in [(down, 'channel'), (up, 'channel-1')]) {
          await tester.tap(button);
          await tester.pump(const Duration(milliseconds: 350));
          f.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          expect(f.player.currentChannel?.id, target);
          f.player.showOsd();
          await tester.pumpAndSettle();
        }
        for (final show in [
          f.player.showSleepTimer,
          f.player.showNowPlaying,
          f.player.showMiniGuide,
        ]) {
          show();
          await tester.pumpAndSettle();
          expect(down, findsNothing);
          expect(up, findsNothing);
          f.player.closeSleepPicker();
          f.player.showOsd();
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const Key('player-osd-channels')));
        await tester.pumpAndSettle();
        expect(f.player.overlay, PlayerOverlay.miniGuide);
      });
    }
    handheldTest('Now playing and program info hide the channel badge', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        richProgram: true,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f);
      expect(await f.player.tune('channel'), isTrue);
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      final badge = find.byKey(const Key('player-osd-channel-bug'));
      expect(badge, findsOneWidget);
      for (final open in [f.player.showNowPlaying, f.player.showProgramInfo]) {
        open();
        await tester.pumpAndSettle();
        expect(badge, findsNothing);
      }
      f.player.showOsd();
      await tester.pumpAndSettle();
      expect(badge, findsOneWidget);
    });

    handheldTest('Channels panel browses the lineup and wraps only on keys', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 40,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      var openedGuide = false;
      await _pumpHandheldPlayer(tester, f, onGuide: () => openedGuide = true);
      final player = f.player;
      expect(await player.tune('channel-12'), isTrue);
      f.native.emitState(PlayerState.playing);
      player.showMiniGuide();
      await tester.pumpAndSettle();
      final list = find.byKey(const Key('handheld-channels-list'));
      Finder row(int index) => find.byKey(
        ValueKey('handheld-channel-${f.lineup.channels[index].id}'),
      );
      expect(row(0), findsNothing);
      expect(row(39), findsNothing);
      expect(
        tester.getTopLeft(row(11)).dy,
        closeTo(tester.getTopLeft(list).dy, 4),
      );
      expect(row(12).hitTestable(), findsOneWidget);
      expect(f.guide.currentProgram('channel-11', f.guide.now), isNotNull);
      expect(f.guide.currentProgram('channel-10', f.guide.now), isNull);
      expect(f.guide.currentProgram('channel-39', f.guide.now), isNull);
      await tester.drag(list, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(row(12), findsNothing);
      expect(player.miniGuideChannelIndex, 12);
      await tester.pump(const Duration(seconds: 20));
      expect(player.overlay, PlayerOverlay.miniGuide);
      Future<void> move(LogicalKeyboardKey key, int index) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(player.miniGuideChannelIndex, index);
        expect(row(index).hitTestable(), findsOneWidget);
        expect(
          tester.getRect(list).contains(tester.getCenter(row(index))),
          isTrue,
        );
      }

      await move(LogicalKeyboardKey.pageUp, 5);
      await move(LogicalKeyboardKey.pageUp, 38);
      await move(LogicalKeyboardKey.arrowDown, 39);
      await tester.drag(list, const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(row(39).hitTestable(), findsOneWidget);
      expect(f.guide.currentProgram('channel-39', f.guide.now), isNotNull);
      await move(LogicalKeyboardKey.arrowDown, 0);
      await move(LogicalKeyboardKey.arrowUp, 39);
      Focus.of(tester.element(find.text('Full Guide'))).requestFocus();
      await tester.pump();
      await move(LogicalKeyboardKey.pageDown, 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(player.currentChannel?.id, 'channel-6');
      expect(f.native.loadCalls, 2);
      expect(player.overlay, isNot(PlayerOverlay.miniGuide));
      player.showMiniGuide();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(
        LogicalKeyboardKey.goBack,
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.pumpAndSettle();
      expect(player.overlay, PlayerOverlay.osd);
      player.showMiniGuide();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Full Guide'));
      await tester.pumpAndSettle();
      expect(openedGuide, isTrue);
      expect(player.overlay, PlayerOverlay.fullGuide);
    });

    for (final extras in [false, true]) {
      handheldTest(
        'Channels panel tuned row closes or resumes once, extras=$extras',
        (tester) async {
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
            dvrControlsEnabled: extras,
          );
          addTearDown(f.dispose);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(800, 360);
          addTearDown(tester.view.reset);
          await _pumpHandheldPlayer(tester, f);
          f.native.emitControlEvents = true;
          final c = f.player;
          expect(await c.tune('channel'), isTrue);
          f.native.emitState(PlayerState.playing);
          c.showMiniGuide();
          await tester.pumpAndSettle();
          final row = find.byKey(const ValueKey('handheld-channel-channel'));
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(c.overlay, PlayerOverlay.none);
          expect(f.native.loadCalls, 1);
          expect(f.native.pausedValues, isEmpty);
          await c.pause();
          await tester.pumpAndSettle();
          c.showMiniGuide();
          await tester.pumpAndSettle();
          final node = tester.getSemantics(row);
          node.owner!.performAction(node.id, SemanticsAction.tap);
          await tester.pumpAndSettle();
          expect(c.overlay, isNot(PlayerOverlay.miniGuide));
          expect(f.native.loadCalls, 1);
          expect(f.native.pausedValues, [true, false]);
          f.native.emitState(PlayerState.paused);
          await tester.pumpAndSettle();
          c.showMiniGuide();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(f.native.loadCalls, 2);
          expect(f.native.pausedValues, [true, false]);
        },
      );
    }

    handheldTest(
      'Channels panel reveals the selection after a full-page wrap',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 7,
        );
        addTearDown(f.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(800, 360);
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        f.player.showMiniGuide();
        await tester.pumpAndSettle();
        final list = find.byKey(const Key('handheld-channels-list'));
        final first = find.byKey(const ValueKey('handheld-channel-channel'));
        await tester.drag(list, const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(first, findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(first.hitTestable(), findsOneWidget);
      },
    );

    handheldTest('Channels survives the previous load stopping during a tune', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 3,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f);
      expect(await f.player.tune('channel'), isTrue);
      final gate = f.native.stopGate = Completer<void>();
      final tune = f.player.tune('channel-1');
      await tester.pump();
      f.player.showMiniGuide();
      await tester.pump();
      // The adapter clears its generation and publishes Stopped before
      // completing the pending stop, while the next load is still queued.
      f.native.lastLoadGeneration = null;
      f.native.emitState(PlayerState.stopped);
      await tester.pump();
      expect(f.player.tuning, isTrue);
      gate.complete();
      await tester.pumpAndSettle();
      expect(await tune, isTrue);
      expect(f.player.overlay, PlayerOverlay.miniGuide);
      expect(f.player.miniGuideChannelId, 'channel-1');
    });

    handheldTest('Channels panel survives completion of a pending tune', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 30,
        blockLoad: true,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f);
      final tune = f.player.tune('channel');
      await tester.pump();
      f.player.showMiniGuide();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(f.player.overlay, PlayerOverlay.miniGuide);
      expect(f.native.loadCalls, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      await tester.pump();
      final list = find.byKey(const Key('handheld-channels-list'));
      final scroll = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      double pixels() => tester.state<ScrollableState>(scroll).position.pixels;
      final offset = pixels();
      expect(offset, greaterThan(0));
      void expectBrowsing() {
        expect(f.player.overlay, PlayerOverlay.miniGuide);
        expect(f.player.miniGuideChannelIndex, 7);
        expect(pixels(), offset);
      }

      f.native.completeLoad();
      await tester.pumpAndSettle();
      expect(await tune, isTrue);
      expectBrowsing();
      for (final state in [PlayerState.ready, PlayerState.paused]) {
        f.native.emitState(state);
        await tester.pumpAndSettle();
        expectBrowsing();
      }
      f.native.emitState(PlayerState.error);
      await tester.pumpAndSettle();
      expect(f.player.overlay, PlayerOverlay.error);
      expect(list, findsNothing);
    });

    for (final size in const [Size(412, 915), Size(915, 412)]) {
      handheldTest('Sleep survives a pending tune at $size', (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          blockLoad: true,
        );
        addTearDown(f.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        final tune = f.player.tune('channel');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final sleep = size.height > size.width
            ? 'handheld-player-sleep'
            : 'player-osd-sleep';
        await tester.tap(find.byKey(Key(sleep)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(f.player.sleepPickerOpen, isTrue);
        f.native.completeLoad();
        await tester.pumpAndSettle();
        expect(await tune, isTrue);
        expect(f.player.sleepPickerOpen, isTrue);
        expect(find.text('Sleep timer', findRichText: true), findsOneWidget);
        f.native.emitState(PlayerState.loading);
        await tester.pump();
        expect(f.player.sleepPickerOpen, isTrue);
        f.native.emitState(PlayerState.ready);
        await tester.pumpAndSettle();
        expect(f.player.sleepPickerOpen, isTrue);
      });
    }

    for (final failed in [false, true]) {
      handheldTest(
        'Channels panel shields and restores slate, failed=$failed',
        (tester) async {
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
            failLoad: failed,
          );
          addTearDown(f.dispose);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(915, 412);
          addTearDown(tester.view.reset);
          await _pumpHandheldPlayer(tester, f);
          final c = f.player;
          expect(await c.tune('channel'), !failed);
          if (!failed) await c.requestStop();
          await tester.pumpAndSettle();
          final browse = find.text(
            failed ? 'Choose another channel' : 'Browse channels',
          );
          final recovery = find.text(failed ? 'Retry' : 'Play');
          final recoveryCenter = tester.getCenter(recovery);
          expect(recoveryCenter.dx, lessThan(915 - 455 * .9));
          for (final close in ['outside', 'Close', 'Escape']) {
            final recoveryFocus = Focus.of(tester.element(recovery));
            expect(recoveryFocus.canRequestFocus, isTrue);
            await tester.tap(browse);
            await tester.pumpAndSettle();
            expect(find.text('Full Guide'), findsOneWidget);
            expect(recovery, findsNothing);
            expect(browse, findsNothing);
            expect(recoveryFocus.parent, isNull);
            expect(recoveryFocus.hasFocus, isFalse);
            expect(
              tester.semantics.simulatedAccessibilityTraversal().map(
                (node) => node.getSemanticsData().label,
              ),
              isNot(contains(failed ? 'Retry' : 'Play')),
            );
            switch (close) {
              case 'outside':
                await tester.tapAt(recoveryCenter);
              case 'Close':
                await tester.tap(find.byTooltip('Close'));
              case 'Escape':
                await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            }
            await tester.pumpAndSettle();
            expect(c.overlay, PlayerOverlay.none);
            expect(recovery.hitTestable(), findsOneWidget);
            expect(f.native.loadCalls, 1);
          }
          await tester.tap(browse);
          await tester.pumpAndSettle();
          f.native.failLoad = false;
          await tester.tap(
            find.byKey(const ValueKey('handheld-channel-channel')),
          );
          await tester.pumpAndSettle();
          expect(f.native.loadCalls, 2);
          expect(c.overlay, isNot(PlayerOverlay.miniGuide));
        },
      );
    }

    handheldTest('Channels panel tunes another row with one tap', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 3,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f);
      f.player.showMiniGuide();
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('handheld-channel-channel-1'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pump();
      expect(f.native.loadCalls, 1);
      expect(f.player.currentChannel?.id, 'channel-1');
    });

    for (final size in const [Size(915, 412), Size(800, 360)]) {
      handheldTest('landscape OSD opens Sleep on Android at $size', (
        tester,
      ) async {
        final fixture = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
        );
        addTearDown(fixture.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        fixture.player.showOsd();
        await _pumpHandheldPlayer(tester, fixture);

        await tester.tap(find.byKey(const Key('player-osd-sleep')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Sleep timer').hitTestable(), findsOneWidget);
      });
    }

    for (final (size, dpr) in configs) {
      for (final scale in scales) {
        handheldTest(
          '${size.width.toInt()}×${size.height.toInt()}@$dpr text $scale',
          (tester) async {
            final f = _Fixture(
              PlayerState.playing,
              channelCount: 12,
              richProgram: true,
              dvrControlsEnabled: true,
              tracks: const [audio, secondAudio, subtitle],
            );
            f.native.capabilities = const PlayerCapabilities.unavailable();

            tester.view
              ..devicePixelRatio = dpr
              ..physicalSize = size * dpr;
            addTearDown(tester.view.reset);
            final semantics = tester.ensureSemantics();

            final portrait = size.height > size.width;
            await _pumpHandheldPlayer(
              tester,
              f,
              scale: scale,
              shell: !portrait,
            );
            final player = tester
                .widget<PlayerView>(find.byType(PlayerView))
                .controller;
            expect(await player.tune('channel'), isTrue);
            f.native.emitState(PlayerState.playing);
            player.showOsd();
            await tester.pumpAndSettle();

            if (portrait) {
              final video = find.byKey(const Key('handheld-player-video'));
              expect(tester.getSize(video).aspectRatio, closeTo(16 / 9, .01));
              expect(find.byTooltip('Full screen'), findsNothing);
              await _handheldPlayerTarget(
                tester,
                find.byTooltip('Minimize to Guide'),
                'Minimize to Guide',
              );
              if (size.width == 412 && scale == 1) {
                expect(
                  find.textContaining(
                    'S2 E6\u00a0· Program\u00a0· ',
                    findRichText: true,
                  ),
                  findsOneWidget,
                );
              }
              _expectUnbrokenPlayerWords(tester, find.text('CHANNELS'));
              final content = find.byKey(
                const PageStorageKey('handheld-player-content'),
              );
              final sleep = find.byKey(const Key('handheld-player-sleep'));
              await tester.ensureVisible(sleep);
              await tester.pumpAndSettle();
              await _handheldPlayerTarget(tester, sleep, 'Sleep');
              await tester.tap(sleep);
              await tester.pumpAndSettle();
              final sheet = find.byKey(const Key('handheld-player-sheet'));
              // Handle, title with Done, the four choices, list padding and the
              // inset. A sheet any shorter or taller than its content fails.
              final sheetContext = tester.element(sheet);
              final rows = find.descendant(
                of: sheet,
                matching: find.byType(HandheldSheetRow),
              );
              expect(rows, findsNWidgets(4));
              final listBottom = tester.getRect(rows.last).bottom;
              final unit = LineupCanvas.scaleOf(sheetContext);
              expect(
                tester.getRect(sheet).bottom - listBottom,
                closeTo(12 * unit, .5),
              );
              expect(
                tester.getRect(rows.first).top - tester.getRect(sheet).top,
                closeTo(
                  tester.getRect(find.byType(HandheldSheetHeader)).height,
                  .5,
                ),
              );
              expect(tester.getRect(sheet).height, lessThan(size.height * .62));
              final done = find.widgetWithText(TextButton, 'Done');
              await _handheldPlayerTarget(tester, done, 'Done');
              await tester.tap(find.text('30 minutes'));
              await tester.pumpAndSettle();
              expect(player.sleepDuration, const Duration(minutes: 30));
              expect(sheet, findsNothing);
              final audioChip = find.byKey(const Key('handheld-player-audio'));
              expect(
                find.descendant(of: audioChip, matching: find.text('English')),
                findsOneWidget,
              );
              await tester.ensureVisible(audioChip);
              await tester.pumpAndSettle();
              await tester.tap(audioChip);
              await tester.pumpAndSettle();
              await tester.tap(find.text('French'));
              await tester.pump();
              expect(f.native.selectedTracks, [(PlayerTrackType.audio, 2)]);
              expect(
                player.tracks.singleWhere((track) => track.selected).id,
                1,
              );
              f.native.emitTracks(const [
                PlayerTrack(
                  id: 1,
                  type: PlayerTrackType.audio,
                  language: 'eng',
                  selected: false,
                ),
                PlayerTrack(
                  id: 2,
                  type: PlayerTrackType.audio,
                  language: 'fra',
                  selected: true,
                ),
                subtitle,
              ]);
              await tester.pumpAndSettle();
              expect(
                player.tracks.singleWhere((track) => track.selected).id,
                2,
              );
              await tester.tap(done);
              await tester.pumpAndSettle();
              final scroll = find.descendant(
                of: content,
                matching: find.byType(Scrollable),
              );
              final row = find.byKey(
                const ValueKey('handheld-channel-channel-1'),
              );
              await tester.scrollUntilVisible(
                row.hitTestable(),
                100,
                scrollable: scroll,
              );
              // The name may ellipsize. The spoken name and visible time survive.
              expect(tester.getSemantics(row).label, contains('Channel 1'));
              _expectUnbrokenPlayerWords(
                tester,
                find.descendant(
                  of: row,
                  matching: find.textContaining('23h left', findRichText: true),
                ),
              );
              await tester.tap(row);
              await tester.pumpAndSettle();
              expect(player.currentChannel?.id, 'channel-1');
            } else {
              expect(
                find.byKey(const Key('handheld-player-video')),
                findsNothing,
              );
              final pause = find.byTooltip('Pause');
              await _handheldPlayerTarget(tester, pause, 'Pause');
              expect(find.byTooltip('Full screen'), findsNothing);
              player.closeOverlay();
              await tester.pumpAndSettle();
              await tester.tapAt(Offset(size.width / 2, 40));
              await tester.pumpAndSettle();
              expect(pause, findsOneWidget);
              await tester.tapAt(Offset(size.width / 2, 40));
              await tester.pumpAndSettle();
              expect(pause, findsNothing);
              if (size.width == 1280) {
                final closeSizes = <String, Size>{};
                for (final (name, open) in [
                  ('sleep', player.showSleepTimer),
                  ('audio', () => player.showTracks(PlayerTrackType.audio)),
                  (
                    'info',
                    () {
                      player.showNowPlaying();
                      player.showProgramInfo();
                    },
                  ),
                ]) {
                  open();
                  await tester.pumpAndSettle();
                  final close = find
                      .widgetWithText(TextButton, 'Close')
                      .hitTestable()
                      .last;
                  expectHandheldTarget(tester, close);
                  closeSizes[name] = tester.getRect(close).size;
                  await tester.tap(close);
                  await tester.pumpAndSettle();
                }
                expect(
                  closeSizes.values,
                  everyElement(
                    isA<Size>()
                        .having(
                          (size) => size.width,
                          'width',
                          greaterThanOrEqualTo(47.99),
                        )
                        .having(
                          (size) => size.height,
                          'height',
                          greaterThanOrEqualTo(47.99),
                        ),
                  ),
                  reason: '$closeSizes',
                );
              }
              player.showOsd();
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(const Key('player-app-menu')));
              await tester.pumpAndSettle();
              final menu = find.byKey(const Key('immersive-app-menu'));
              final entry = find.descendant(
                of: menu,
                matching: find.text('Mini Guide'),
              );
              expect(entry, findsNothing);
              expect(
                find.descendant(of: menu, matching: find.text('Player')),
                findsNothing,
              );
              final nowPlayingEntry = find.descendant(
                of: menu,
                matching: find.byKey(const Key('app-menu-now-playing')),
              );
              final guideEntry = find.descendant(
                of: menu,
                matching: find.text('Guide'),
              );
              expect(
                tester.getTopLeft(nowPlayingEntry).dy,
                lessThan(tester.getTopLeft(guideEntry).dy),
              );
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
              expect(menu, findsNothing);
              player.showMiniGuide();
              await tester.pumpAndSettle();
              expect(find.text('Mini Guide'), findsNothing);
              expect(find.textContaining('Enter Tune'), findsNothing);
              await _handheldPlayerTarget(
                tester,
                find.widgetWithText(TextButton, 'Full Guide'),
                'Full Guide',
              );
              await _handheldPlayerTarget(
                tester,
                find.byTooltip('Close'),
                'Close',
              );
              final selected = player.miniGuideChannelId;
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
              await tester.pumpAndSettle();
              expect(player.miniGuideChannelId, isNot(selected));
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            semantics.dispose();
            f.dispose();
          },
        );
      }
    }

    handheldTest(
      'rotation keeps the surface, sheet, and scroll position including top',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          channelCount: 12,
          tracks: const [audio, subtitle],
        );

        final portrait = const Size(412, 915);
        final landscape = const Size(800, 360);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = portrait;
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        final native = tester.state(find.byType(NativeVideoSurface));
        final content = find.byKey(
          const PageStorageKey('handheld-player-content'),
        );
        final scroll = find.descendant(
          of: content,
          matching: find.byType(Scrollable),
        );
        double offset() =>
            tester.state<ScrollableState>(scroll).position.pixels;

        Future<void> rotate(Size size) async {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(NativeVideoSurface)), same(native));
        }

        f.player.showTracks(PlayerTrackType.audio);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('handheld-player-sheet')), findsOneWidget);
        await rotate(landscape);
        expect(find.byKey(const Key('handheld-player-sheet')), findsNothing);
        expect(f.player.overlay, PlayerOverlay.audioTracks);
        await rotate(portrait);
        expect(find.byKey(const Key('handheld-player-sheet')), findsOneWidget);
        f.player.closeOverlay();
        await tester.pumpAndSettle();
        expect(offset(), 0);
        await tester.drag(content, const Offset(0, -350));
        await tester.pumpAndSettle();
        final scrolled = offset();
        expect(scrolled, greaterThan(0));
        await rotate(landscape);
        await rotate(portrait);
        expect(offset(), scrolled);
        expect(
          f.native.videoRects.any((r) => r.width == 0 || r.height == 0),
          isFalse,
        );
        expect(
          f.native.videoRects.map((r) => r.width),
          containsAllInOrder([412, 800, 412]),
        );
        expect(f.native.loadCalls, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        f.dispose();
      },
    );

    handheldTest('Removing an open More sheet releases its timer', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final f = _Fixture(PlayerState.playing, profile: _handheldPlayerProfile);
      await _pumpHandheldPlayer(tester, f);
      await tester.tap(find.byKey(const Key('handheld-player-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('handheld-program-sheet')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      f.dispose();
    });

    for (final scope in ['content', 'authorization']) {
      handheldTest(
        'More follows the opened airing and closes on $scope changes',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(360, 800);
          addTearDown(tester.view.reset);
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
            channelCount: 2,
            failStop: scope == 'authorization',
          );
          final pending = Completer<List<PlexCastMember>?>();
          f.lineup.castHandler = (_) => pending.future;
          await _pumpHandheldPlayer(
            tester,
            f,
            scaler: const AndroidFontScale(2),
          );
          final other = await f.guide.ensureCurrentProgram('channel-1');
          f.guide.focusProgram(other!);
          final selected = f.guide.selectedProgramId;
          final focus = f.guide.focusedProgramId;
          await tester.tap(find.byKey(const Key('handheld-player-more')));
          await tester.pumpAndSettle();
          final sheet = find.byKey(const Key('handheld-program-sheet'));
          Finder inside(String text) =>
              find.descendant(of: sheet, matching: find.text(text));
          expect(sheet, findsOneWidget);
          expect(inside(tieFactDots('7 · Channel')), findsOneWidget);
          expect(find.byKey(const Key('handheld-program-watch')), findsNothing);
          expect(inside('Close'), findsOneWidget);
          expect(inside('Later on this channel'), findsOneWidget);
          expect(inside('Cast'), findsNothing);
          expect(f.guide.selectedProgramId, selected);
          expect(f.guide.focusedProgramId, focus);
          expect(f.lineup.castRequests, ['program']);
          tester.view.physicalSize = const Size(800, 360);
          await tester.pumpAndSettle();
          await f.lineup.setCurrentChannel('channel-1');
          await tester.pumpAndSettle();
          pending.complete(const [
            PlexCastMember(name: 'Guest', role: 'Agent'),
          ]);
          await tester.pumpAndSettle();
          expect(inside(tieFactDots('7 · Channel')), findsOneWidget);
          expect(inside('Cast'), findsOneWidget);
          expect(inside('Guest'), findsOneWidget);
          expect(inside('Agent'), findsOneWidget);
          expect(
            f.lineup.castRequests.where((item) => item == 'program'),
            hasLength(1),
          );
          f.lineup.removeFirstChannel();
          await tester.pumpAndSettle();
          expect(inside(tieFactDots('7 · Channel')), findsOneWidget);
          expect(inside('Later on this channel'), findsNothing);
          if (scope == 'content') {
            f.lineup.bumpContentGeneration();
          } else {
            expect(await f.player.logout(), isFalse);
          }
          await tester.pumpAndSettle();
          expect(sheet, findsNothing);
          expect(find.byType(PlayerView), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
          f.dispose();
        },
      );
    }

    for (final source in ['playing', 'paused', 'recovering', 'authorization']) {
      handheldTest('failed sleep stop retires $source controls', (
        tester,
      ) async {
        final f = await immersive(tester);
        final c = f.player;
        Completer<LineupPlaybackRequest>? pending;
        if (source == 'recovering') {
          pending = await rejectPlayingLoad(tester, f);
        } else {
          await c.tune('channel');
          f.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          if (source == 'paused') {
            await c.pause();
            await tester.pumpAndSettle();
          }
        }
        f.native.failStop = true;
        if (source == 'authorization') expect(await c.logout(), isFalse);
        final prior = c.error;
        final stops = f.native.stopCalls;
        c.setSleepTimer(const Duration(minutes: 15));
        await tester.pump(const Duration(minutes: 15));
        pending?.complete(f.lineup.playbackFor('program'));
        await tester.pump();
        expect(f.native.stopCalls, stops + 1);
        expect(
          c.error,
          source == 'authorization' ? prior : 'Playback could not be stopped. Retry or choose another channel.',
        );
        expect(c.canSeekHandheld, isFalse);
        expect(c.watchingProgram, isNull);
        expect(c.notice, isNull);
        await tester.pumpAndSettle();
        expect(find.byType(Slider), findsNothing);
        expect(find.byTooltip('Pause'), findsNothing);
        expect(find.byTooltip('Resume'), findsNothing);
        if (source == 'authorization') {
          expect(c.handheldPlaybackAction, isNull);
          expect(await c.tune('channel'), isFalse);
        } else {
          f.native.failStop = false;
          await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
          await tester.pumpAndSettle();
          expect(f.native.stopCalls, stops + 2);
          expect(f.native.loadCalls, 2);
        }
      });
    }

    for (final source in ['failed tune', 'failed stop', 'authorization']) {
      for (final timer in [false, true]) {
        handheldTest('later confirmed stop after $source timer=$timer', (
          tester,
        ) async {
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
            failLoad: source == 'failed tune',
          );
          addTearDown(f.dispose);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(412, 915);
          addTearDown(tester.view.reset);
          await _pumpHandheldPlayer(tester, f);
          final c = f.player;
          expect(await c.tune('channel'), source != 'failed tune');
          if (source != 'failed tune') {
            f.native.failStop = true;
            if (source == 'authorization') {
              expect(await c.logout(), isFalse);
            } else {
              await c.requestStop();
            }
            f.native.failStop = false;
          }
          final failure = c.error!;
          expect(c.canRetry, isTrue);
          if (timer) {
            c.setSleepTimer(const Duration(minutes: 15));
            await tester.pump(const Duration(minutes: 15));
          } else {
            await c.requestStop();
          }
          await tester.pumpAndSettle();
          if (source == 'authorization') {
            expect(c.error, failure);
            expect(c.handheldRecoveryChannel, isNull);
            expect(await c.tune('channel'), isFalse);
          } else {
            expect(c.error, isNull);
            expect(c.failureCause, isNull);
            expect(c.failedChannelId, isNull);
            expect(c.canRetry, isFalse);
            expect(find.text(failure), findsNothing);
            expect(find.text('Playback stopped'), findsOneWidget);
            expect(find.textContaining('Retry'), findsNothing);
            expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
          }
        });
      }
    }

    for (final state in [
      'stop',
      'timer',
      'retry',
      'play',
      'deleted',
      'unsupported',
      'blocked',
      'failed stop',
    ]) {
      handheldTest('portrait recovery for $state', (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          failStop: state == 'blocked' || state == 'failed stop',
          channelCount: 2,
          tracks: const [audio, subtitle],
        );
        addTearDown(f.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        await _pumpHandheldPlayer(tester, f);
        final c = f.player;
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        await tester.pump();
        switch (state) {
          case 'stop' || 'failed stop':
            await c.requestStop();
          case 'timer':
            c.setSleepTimer(const Duration(minutes: 15));
            await tester.pump(const Duration(minutes: 15));
          case 'blocked':
            expect(await c.logout(), isFalse);
          case 'unsupported':
            f.native.emitState(PlayerState.unsupported);
          default:
            f.native.emitState(
              PlayerState.error,
              failureCode: 'network_error',
              recoverable: state != 'play',
            );
            await tester.pumpAndSettle();
            if (state == 'deleted') f.lineup.removeFirstChannel();
        }
        await tester.pumpAndSettle();
        expect(find.text('Or choose another channel below.'), findsNothing);
        expect(
          find.text('Stopped'),
          ['stop', 'timer'].contains(state) ? findsOneWidget : findsNothing,
        );
        expect(find.text('Playback stopped by timer'), findsNothing);
        expect(find.byKey(const Key('player-osd-progress-line')), findsNothing);
        if (['deleted', 'retry', 'play'].contains(state)) {
          expect(
            find.text(PlaybackFailureCause.serverUnreachable.message),
            findsOneWidget,
          );
        }
        for (final icon in [
          Icons.subtitles_outlined,
          Icons.audiotrack,
          Icons.bedtime_outlined,
        ]) {
          final button = tester.widget<TextButton>(
            find.widgetWithIcon(TextButton, icon),
          );
          expect(button.enabled, icon == Icons.bedtime_outlined);
        }
        final action = switch (state) {
          'stop' || 'timer' || 'play' => 'Play',
          'failed stop' || 'retry' => 'Retry',
          _ => null,
        };
        for (final label in ['Play', 'Retry']) {
          final button = find.widgetWithText(FilledButton, label);
          expect(button, label == action ? findsOneWidget : findsNothing);
          if (label == action) {
            expect(
              tester.widget(button).key,
              const Key('handheld-player-playback'),
            );
            await tester.ensureVisible(button);
            await tester.tap(button);
            await tester.pumpAndSettle();
          }
        }
        if (state == 'blocked') expect(await c.tune('channel'), isFalse);
        expect(
          f.native.loadCalls,
          action == null || state == 'failed stop' ? 1 : 2,
        );
      });
    }

    for (final size in const [
      Size(360, 800),
      Size(412, 915),
      Size(915, 412),
      Size(800, 360),
      Size(690, 840),
      Size(800, 1280),
      Size(960, 600),
      Size(1280, 800),
    ]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        handheldTest('failure strip at $size text $scale', (tester) async {
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
            channelCount: 2,
          );
          addTearDown(f.dispose);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size
            ..padding = size.height < 500
                ? const FakeViewPadding(left: 36, right: 36)
                : const FakeViewPadding(top: 36, bottom: 24);
          addTearDown(tester.view.reset);
          await _pumpHandheldPlayer(
            tester,
            f,
            shell: true,
            scaler: AndroidFontScale(scale),
          );
          final c = tester
              .widget<PlayerView>(find.byType(PlayerView))
              .controller;
          expect(await c.tune('channel-1'), isTrue);
          f.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          for (final retry in [true, false]) {
            f.native.emitState(
              PlayerState.error,
              failureCode: 'network_error',
              recoverable: retry,
            );
            await tester.pumpAndSettle();
            final strip = find.byKey(const Key('handheld-guide-failure'));
            expect(strip, findsOneWidget);
            expect(
              tester.widget<Semantics>(strip).properties.liveRegion,
              isTrue,
            );
            expect(
              find.descendant(
                of: strip,
                matching: find.text('8\u00a0· Channel\u00a01'),
              ),
              findsOneWidget,
            );
            expect(
              find.text(PlaybackFailureCause.serverUnreachable.message),
              findsOneWidget,
            );
            final button = find.widgetWithText(
              FilledButton,
              retry ? 'Retry' : 'Play',
            );
            expectHandheldTarget(tester, button, touch: true);
            final loads = f.native.loadCalls;
            await tester.tap(button);
            await tester.pumpAndSettle();
            expect(f.native.loadCalls, loads + 1);
            expect(c.currentChannel?.id, 'channel-1');
            f.native.emitState(PlayerState.playing);
            await tester.pumpAndSettle();
            expect(strip, findsNothing);
          }
        });
      }
    }

    handheldTest(
      'portrait stopped state and minimize use existing recovery paths',
      (tester) async {
        final f = _Fixture(
          PlayerState.stopped,
          failLoad: true,
          channelCount: 2,
        );

        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(360, 800);
        addTearDown(tester.view.reset);
        var minimized = false;
        await _pumpHandheldPlayer(
          tester,
          f,
          scale: 2,
          onGuide: () => minimized = true,
        );
        expect(find.text('Playback stopped'), findsOneWidget);
        expect(find.byType(NativeVideoSurface), findsNothing);
        expect(await f.player.tune('channel'), isFalse);
        await tester.pumpAndSettle();
        final retry = find.widgetWithText(FilledButton, 'Retry');
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(f.native.loadCalls, 2);
        await tester.tap(find.byTooltip('Minimize to Guide'));
        expect(minimized, isTrue);
        expect(f.player.overlay, PlayerOverlay.fullGuide);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        f.dispose();
      },
    );

    Future<void> sendMultiWindow(WidgetTester tester, bool value) async {
      const channel = MethodChannel('lineup/platform');
      final done = Completer<void>();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('multiWindowChanged', value)),
        (_) => done.complete(),
      );
      await done.future;
      await tester.pumpAndSettle();
    }

    Future<(_Fixture, PlayerCoordinator)> mountPlayer(
      WidgetTester tester,
      Size size, {
      bool extras = false,
      bool delayedLogo = false,
      int channelCount = 1,
      double? text,
    }) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        dvrControlsEnabled: extras,
        blockArtwork: delayedLogo,
        richProgram: delayedLogo,
        channelCount: channelCount,
        tracks: const [
          audio,
          PlayerTrack(
            id: 5,
            type: PlayerTrackType.subtitle,
            selected: true,
            title: 'English SDH',
          ),
        ],
      );
      addTearDown(f.dispose);
      f.native.capabilities = const PlayerCapabilities(
        displayMatching: false,
        fullscreen: PlayerFullscreenMode.systemBars,
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      tester.view.display
        ..devicePixelRatio = 1
        ..size = size;
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);
      if (text != null) {
        tester.view.padding = switch (size.width) {
          800 when size.height < 500 => const FakeViewPadding(
            left: 28,
            right: 28,
          ),
          915 => const FakeViewPadding(left: 36, right: 36),
          360 => const FakeViewPadding(top: 28, bottom: 24),
          412 || 690 => const FakeViewPadding(top: 36, bottom: 24),
          _ => const FakeViewPadding(top: 24, bottom: 24),
        };
      }
      await _pumpHandheldPlayer(
        tester,
        f,
        shell: true,
        scaler: text == null ? null : AndroidFontScale(text),
      );
      final player = tester
          .widget<PlayerView>(find.byType(PlayerView))
          .controller;
      player.showOsd();
      await tester.pumpAndSettle();
      return (f, player);
    }

    handheldTest(
      'a late handheld logo never covers channel buttons, even on first paint',
      (tester) async {
        final (f, c) = await mountPlayer(
          tester,
          const Size(360, 800),
          text: 2,
          extras: true,
          delayedLogo: true,
        );
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        await c.toggleFullscreen();
        c.showOsd();
        await tester.pumpAndSettle();
        final logo = find.byKey(const Key('player-osd-logo'));
        final steps = find.byTooltip('Channel down');
        expect(find.byKey(const Key('player-osd-title')), findsOneWidget);
        expect(steps.hitTestable(), findsOneWidget);
        final before = _drawnRect(tester, steps);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(const Color(0xff227755), BlendMode.src);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(160, 90);
        final bytes = await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.png),
        );
        image.dispose();
        picture.dispose();
        f.lineup.artworkCompletions[Uri.parse('/library/metadata/test/logo')]!
            .complete(bytes!.buffer.asUint8List());
        final elapsed = Stopwatch()..start();
        while (logo.evaluate().isEmpty &&
            elapsed.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }
        expect(logo, findsOneWidget);
        // Verify this raster actually needs the space occupied by the pair.
        expect(_drawnRect(tester, logo).overlaps(before), isTrue);
        // No pumpAndSettle here: the first decoded frame must be safe.
        for (var frame = 0; frame < 3; frame++) {
          expect(steps, findsNothing, reason: 'logo frame $frame');
          expect(find.byTooltip('Channel up'), findsNothing);
          await tester.pump();
        }
      },
    );

    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.select,
    ]) {
      handheldTest(
        'channel number takes priority over Play for ${key.debugName}',
        (tester) async {
          final (f, c) = await mountPlayer(
            tester,
            const Size(915, 412),
            channelCount: 2,
          );
          expect(await c.tune('channel'), isTrue);
          await c.requestStop();
          c.closeOverlay();
          await tester.pumpAndSettle();
          final play = Focus.of(tester.element(find.text('Play')));
          play.requestFocus();
          await tester.pumpAndSettle();
          expect(play.hasPrimaryFocus, isTrue);

          final loads = f.native.loadCalls;
          await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
          await tester.pump();
          expect(c.overlay, PlayerOverlay.channelNumber);
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(c.currentChannel?.id, 'channel-1');
          expect(f.native.loadCalls, loads + 1);
          // The numeric timeout must not tune again.
          await tester.pump(const Duration(seconds: 3));
          expect(f.native.loadCalls, loads + 1);
        },
      );
    }

    handheldTest(
      'focused seek slider adjusts with arrows and leaves Space to Player',
      (tester) async {
        final (f, c) = await mountPlayer(
          tester,
          const Size(915, 412),
          extras: true,
        );
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        final slider = tester
            .widget<FocusableActionDetector>(
              find.descendant(
                of: find.byType(Slider),
                matching: find.byType(FocusableActionDetector),
              ),
            )
            .focusNode!;
        slider.requestFocus();
        await tester.pumpAndSettle();
        final commands = f.native.transportCommands;
        for (final key in [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowLeft,
        ]) {
          expect(slider.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }
        expect(f.native.transportCommands, commands + 2);
        expect(f.native.pausedValues, isEmpty);
        expect(slider.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(f.native.pausedValues, [true]);
        expect(f.native.transportCommands, commands + 3);
      },
    );

    for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
      for (final (state, labels) in const [
        (
          PlayerState.playing,
          [
            'Channels',
            'Channel down',
            'Channel up',
            'Subtitles',
            'Audio',
            'Sleep',
            'More',
          ],
        ),
        (PlayerState.stopped, ['Browse channels', 'Sleep', 'More']),
        (PlayerState.error, ['Choose another channel', 'Sleep', 'More']),
      ]) {
        for (final label in labels) {
          handheldTest(
            'focused landscape $label owns ${key.debugName} at ${state.name}',
            (tester) async {
              final (f, c) = await mountPlayer(
                tester,
                const Size(915, 412),
                channelCount: 3,
              );
              expect(await c.tune('channel-1'), isTrue);
              f.native.emitState(PlayerState.playing);
              f.native.emitTracks(f.native.tracks);
              await tester.pumpAndSettle();
              if (state == PlayerState.stopped) {
                await c.requestStop();
                c.closeOverlay();
              } else if (state == PlayerState.error) {
                f.native.emitState(
                  PlayerState.error,
                  failureCode: 'network_error',
                );
              }
              await tester.pumpAndSettle();
              final target = switch (label) {
                'Channel down' => find.byIcon(Icons.keyboard_arrow_down),
                'Channel up' => find.byIcon(Icons.keyboard_arrow_up),
                _ => find.textContaining(label, findRichText: true).first,
              };
              final button = Focus.of(tester.element(target));
              button.requestFocus();
              await tester.pumpAndSettle();
              expect(button.hasPrimaryFocus, isTrue);
              final loads = f.native.loadCalls;
              final transport = f.native.transportCommands;
              final stops = f.native.stopCalls;
              final stepped = label == 'Channel down' || label == 'Channel up';
              void checkAction() {
                expect(f.native.transportCommands, transport);
                expect(f.native.stopCalls, stops + (stepped ? 1 : 0));
                expect(f.native.loadCalls, loads + (stepped ? 1 : 0));
                expect(f.native.selectedTracks, isEmpty);
                switch (label) {
                  case 'Channels' ||
                      'Browse channels' ||
                      'Choose another channel':
                    expect(c.overlay, PlayerOverlay.miniGuide);
                  case 'Channel up':
                    expect(c.currentChannel?.id, 'channel-2');
                  case 'Channel down':
                    expect(c.currentChannel?.id, 'channel');
                  case 'Subtitles':
                    expect(c.overlay, PlayerOverlay.subtitleTracks);
                  case 'Audio':
                    expect(c.overlay, PlayerOverlay.audioTracks);
                  case 'Sleep':
                    expect(c.sleepPickerOpen, isTrue);
                  case 'More':
                    expect(
                      find.byKey(const Key('immersive-app-menu')),
                      findsOneWidget,
                    );
                }
              }

              await tester.sendKeyDownEvent(key);
              try {
                await tester.pumpAndSettle();
                checkAction();
                await tester.sendKeyRepeatEvent(key);
              } finally {
                await tester.sendKeyUpEvent(key);
              }
              await tester.pumpAndSettle();
              checkAction();
            },
          );
        }
      }
    }

    for (final size in const [
      Size(360, 800),
      Size(412, 915),
      Size(915, 412),
      Size(800, 360),
      Size(690, 840),
      Size(800, 1280),
      Size(960, 600),
      Size(1280, 800),
    ]) {
      for (final scale in scales) {
        for (final extras in [false, true]) {
          handheldTest('handheld action row $size text=$scale extras=$extras', (
            tester,
          ) async {
            final (f, player) = await mountPlayer(
              tester,
              size,
              extras: extras,
              text: scale,
            );
            f.native.emitTracks(f.native.tracks);
            final portrait = size.height > size.width;
            if (portrait) await player.toggleFullscreen();
            player.showOsd();
            await tester.pumpAndSettle();
            expect(
              find.byTooltip('Exit full screen'),
              portrait ? findsOneWidget : findsNothing,
            );
            expect(find.byTooltip('Previous channel'), findsNothing);
            expect(find.byTooltip('Next channel'), findsNothing);
            final channels = find.byKey(const Key('player-osd-channels'));
            expectHandheldTarget(tester, channels, touch: true);
            final actions = tester.widget<Wrap>(
              find.byKey(const Key('player-osd-standard-actions')),
            );
            expect(
              find.descendant(
                of: find.byWidget(actions.children[1]),
                matching: channels,
              ),
              findsOneWidget,
            );
            expect(
              find.bySemanticsLabel(RegExp('Open Mini Guide')),
              findsNothing,
            );
            final block = find.byKey(const Key('player-osd-progress-block'));
            final lane = find.byKey(const Key('player-osd-progress-line'));
            final timing = find.byKey(const Key('player-osd-timing'));
            final remaining = find.byKey(const Key('player-osd-remaining'));
            expect(find.textContaining('1:00:00'), findsWidgets);
            expect(remaining, findsOneWidget);
            expect(tester.getSize(lane).width, greaterThanOrEqualTo(120));
            if (size.width <= 412) {
              expect(tester.getSize(lane).width, tester.getSize(block).width);
              expect(
                tester.getBottomLeft(lane).dy,
                lessThanOrEqualTo(tester.getTopLeft(timing).dy),
              );
              final upcoming = find.byKey(const Key('player-osd-next'));
              expect(
                tester.getTopLeft(upcoming).dy,
                greaterThanOrEqualTo(tester.getBottomLeft(remaining).dy),
              );
              if (scale == 2) {
                expect(
                  tester.getTopLeft(remaining).dy,
                  greaterThanOrEqualTo(tester.getBottomLeft(timing).dy),
                );
                expect(
                  tester.getTopLeft(remaining).dx,
                  tester.getTopLeft(timing).dx,
                );
              } else {
                expect(
                  tester.getTopLeft(remaining).dx -
                      tester.getTopRight(timing).dx,
                  greaterThanOrEqualTo(24 * .9),
                );
                expect(
                  tester.getTopRight(remaining).dy,
                  tester.getTopLeft(timing).dy,
                );
                expect(
                  tester.getTopRight(remaining).dx,
                  closeTo(tester.getTopRight(block).dx, .001),
                );
              }
              if (extras) {
                final slider = find.byType(Slider);
                expectHandheldTarget(tester, slider, touch: true);
                final before = f.native.transportCommands;
                await tester.drag(slider, const Offset(64, 0));
                await tester.pumpAndSettle();
                expect(f.native.transportCommands - before, 1);
              } else {
                expect(find.byType(Slider), findsNothing);
              }
            }
            final row = find.byKey(const Key('player-osd-standard-actions'));
            final labels = find.descendant(
              of: row,
              matching: find.byType(Text),
            );
            final strings = tester
                .widgetList<Text>(labels)
                .map((t) => t.data ?? t.textSpan!.toPlainText())
                .toList();
            final values = strings.contains('Audio English');
            expect(
              strings.contains('Subtitles English SDH'),
              values,
              reason: strings.toString(),
            );
            final wrap = tester.widget<Wrap>(row);
            final centers = wrap.children
                .map((child) => tester.getCenter(find.byWidget(child)).dy)
                .toList();
            final wrapped = centers.any((y) => (centers.first - y).abs() > 1);
            if (wrapped) {
              expect(values, isFalse, reason: strings.toString());
            }
            if (scale == 1 && size.width >= 800) {
              expect(wrapped, isFalse, reason: strings.toString());
            }
            if (scale == 1 && size.width == 1280) {
              expect(values, isTrue, reason: strings.toString());
            }
            if (scale == 2 && size.width <= 915) expect(values, isFalse);
            for (final value in ['English SDH', 'Audio track: English']) {
              final tips = tester
                  .widgetList<Tooltip>(
                    find.descendant(of: row, matching: find.byType(Tooltip)),
                  )
                  .map((tip) => tip.message);
              expect(tips, contains(contains(value)));
              expect(find.bySemanticsLabel(RegExp('.*$value.*')), findsWidgets);
            }
          });
        }
      }
    }

    handheldTest('stacked timing drops Up next before it forces scrolling', (
      tester,
    ) async {
      final (_, player) = await mountPlayer(
        tester,
        const Size(360, 420),
        text: 2,
        extras: true,
      );
      await player.toggleFullscreen();
      player.showOsd();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player-osd-next')), findsNothing);
      expect(find.byKey(const Key('player-osd-remaining')), findsOneWidget);
      expect(find.byKey(const Key('player-osd-timing')), findsOneWidget);
      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      expectHandheldTarget(tester, find.byType(Slider), touch: true);
    });

    for (final size in const [Size(915, 412), Size(1280, 800)]) {
      handheldTest('natural landscape offers no full screen action at $size', (
        tester,
      ) async {
        final (_, player) = await mountPlayer(tester, size);
        await sendMultiWindow(tester, false);
        expect(find.byTooltip('Full screen'), findsNothing);
        for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.f11]) {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(player.handheldFullscreenRequested, isFalse);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PlayerView), findsNothing);
      });
    }

    for (final panel in [PlayerOverlay.miniGuide, PlayerOverlay.nowPlaying]) {
      for (final rotate in [false, true]) {
        handheldTest(
          'immersive panel $panel retires on portrait rotate=$rotate',
          (tester) async {
            final (f, c) = await mountPlayer(
              tester,
              rotate ? const Size(1280, 800) : const Size(800, 1280),
            );
            expect(await c.tune('channel'), isTrue);
            f.native.emitState(PlayerState.playing);
            await tester.pumpAndSettle();
            if (!rotate) await c.toggleFullscreen();
            if (panel == PlayerOverlay.miniGuide) {
              c.showMiniGuide();
            } else {
              c.showNowPlaying();
            }
            await tester.pumpAndSettle();
            expect(c.overlay, panel);
            final loads = f.native.loadCalls;
            if (rotate) {
              tester.view.physicalSize = const Size(800, 1280);
            } else if (panel == PlayerOverlay.miniGuide) {
              await tester.sendKeyEvent(LogicalKeyboardKey.f11);
            } else {
              await tester.tap(find.byTooltip('Exit full screen'));
            }
            await tester.pumpAndSettle();
            expect(c.handheldFullscreenRequested, isFalse);
            expect(c.overlay, PlayerOverlay.osd);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(f.native.loadCalls, loads);
          },
        );
      }
    }

    handheldTest(
      'portrait key ownership keeps a timed channel entry visible on exit',
      (tester) async {
        final (_, c) = await mountPlayer(tester, const Size(360, 800), text: 2);
        await c.toggleFullscreen();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
        await tester.pumpAndSettle();
        final buffer = find.byKey(const Key('channel-number-buffer'));
        expect(buffer, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(c.handheldFullscreenRequested, isFalse);
        expect(buffer, findsOneWidget);
        c.closeOverlay();
      },
    );

    handheldTest('portrait key ownership excludes invisible immersive panels', (
      tester,
    ) async {
      final (_, c) = await mountPlayer(tester, const Size(412, 915));
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.keyI,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(c.overlay, PlayerOverlay.osd);
      }
    });

    handheldTest(
      'immersive failure exit responds to F11 as well as the button',
      (tester) async {
        final (f, c) = await mountPlayer(tester, const Size(800, 1280));
        await c.toggleFullscreen();
        f.native.failLoad = true;
        expect(await c.tune('channel'), isFalse);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Exit full screen'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.f11);
        await tester.pumpAndSettle();
        expect(c.handheldFullscreenRequested, isFalse);
      },
    );

    handheldTest('Channels panel cannot remain active in portrait', (
      tester,
    ) async {
      final (_, c) = await mountPlayer(tester, const Size(412, 915));
      c.showMiniGuide();
      await tester.pumpAndSettle();
      expect(find.text('Full Guide'), findsNothing);
      expect(c.overlay, PlayerOverlay.osd);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(c.overlay, PlayerOverlay.osd);
    });

    for (final failed in [false, true]) {
      handheldTest('slate More traversal after OSD retirement failed=$failed', (
        tester,
      ) async {
        final (f, c) = await mountPlayer(tester, const Size(915, 412));
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        c.showOsd();
        await tester.pumpAndSettle();
        final more = find.byKey(const Key('player-app-menu'));
        expect(more, findsOneWidget);
        if (failed) {
          f.native.emitState(PlayerState.error, failureCode: 'network_error');
        } else {
          await c.requestStop();
        }
        await tester.pumpAndSettle();
        final sleep = Focus.of(tester.element(find.text('Sleep')));
        sleep.requestFocus();
        await tester.pump();
        expect(sleep.hasPrimaryFocus, isTrue);
        await sendPlayerKey(tester, LogicalKeyboardKey.tab);
        final button = Focus.of(tester.element(find.text('More')));
        expect(button.hasPrimaryFocus, isTrue);
        await sendPlayerKey(tester, LogicalKeyboardKey.enter);
        final menu = find.byKey(const Key('immersive-app-menu'));
        expect(menu, findsOneWidget);
        await sendPlayerKey(tester, LogicalKeyboardKey.escape);
        expect(menu, findsNothing);
        expect(button.hasPrimaryFocus, isTrue);
        expect(c.showStoppedVideo, isTrue);
      });

      handheldTest('slate window actions match Sleep failed=$failed', (
        tester,
      ) async {
        final (f, c) = await mountPlayer(tester, const Size(800, 1280));
        await c.toggleFullscreen();
        await tester.pumpAndSettle();
        f.native.failLoad = failed;
        expect(await c.tune('channel'), !failed);
        if (!failed) await c.requestStop();
        await tester.pumpAndSettle();
        final sleep = find.text('Sleep');
        for (final label in ['More', 'Exit full screen']) {
          final text = find.text(label);
          expect(text, findsOneWidget);
          expect(
            DefaultTextStyle.of(tester.element(text)).style,
            DefaultTextStyle.of(tester.element(sleep)).style,
          );
          expect(text.hitTestable(), findsOneWidget);
        }
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
      });
    }

    handheldTest('immersive menu omits Mini Guide in portrait full screen', (
      tester,
    ) async {
      final (_, player) = await mountPlayer(tester, const Size(800, 1280));
      await tester.tap(find.byTooltip('Full screen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('player-app-menu')));
      await tester.pumpAndSettle();
      final entry = find.descendant(
        of: find.byKey(const Key('immersive-app-menu')),
        matching: find.text('Mini Guide'),
      );
      expect(entry, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(player.overlay, PlayerOverlay.miniGuide);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(player.overlay, PlayerOverlay.osd);
      expect(player.handheldFullscreenRequested, isTrue);
    });

    for (final size in const [Size(412, 915), Size(800, 1280)]) {
      handheldTest(
        'full screen request in rotated $size follows multi-window facts',
        (tester) async {
          final (_, player) = await mountPlayer(tester, size);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.pumpAndSettle();
          expect(player.handheldFullscreenRequested, isTrue);
          tester.view.physicalSize = size.flipped;
          await tester.pumpAndSettle();
          final exit = find.byTooltip('Exit full screen');
          // No orientation restriction before the first Android fact.
          expect(exit, findsNothing);
          await sendMultiWindow(tester, false);
          expect(exit, size.shortestSide < 600 ? findsOneWidget : findsNothing);
          if (size.shortestSide < 600) await sendMultiWindow(tester, true);
          expect(exit, findsNothing);
          for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.f11]) {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
            expect(player.handheldFullscreenRequested, isTrue);
          }
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(PlayerView), findsNothing);
          expect(player.handheldFullscreenRequested, isFalse);
        },
      );
    }

    for (final size in const [
      Size(800, 1280),
      Size(412, 915),
      Size(690, 840),
    ]) {
      handheldTest('requested full screen overrides $size through rotation', (
        tester,
      ) async {
        final (f, c) = await mountPlayer(tester, size);
        await sendMultiWindow(tester, false);
        expect(await c.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        final portrait = find.byKey(const Key('handheld-player-video'));
        expect(portrait, findsOneWidget);
        final loads = f.native.loadCalls;
        await tester.tap(find.byTooltip('Full screen'));
        f.native.emitFullscreen(true);
        expect(c.presentedState, PlayerState.playing);
        await tester.pumpAndSettle();
        expect(portrait, findsNothing);
        expect(f.native.pausedValues, isEmpty);
        expect(
          tester
              .widget<HandheldSystemUi>(find.byType(HandheldSystemUi))
              .fullscreen,
          isTrue,
        );
        c.showOsd();
        await tester.pumpAndSettle();
        expect(find.byTooltip('Exit full screen'), findsOneWidget);
        tester.view.physicalSize = size.flipped;
        await tester.pumpAndSettle();
        expect(
          find.byTooltip('Exit full screen'),
          size.shortestSide < 600 ? findsOneWidget : findsNothing,
        );
        expect(c.handheldFullscreenRequested, isTrue);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(portrait, findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(portrait, findsOneWidget);
        expect(
          tester
              .widget<HandheldSystemUi>(find.byType(HandheldSystemUi))
              .fullscreen,
          isFalse,
        );
        expect(f.native.loadCalls, loads);
        await tester.tap(find.byTooltip('Full screen'));
        await tester.pumpAndSettle();
        tester.widget<PlayerView>(find.byType(PlayerView)).openGuide();
        await tester.pumpAndSettle();
        expect(c.fullscreenControlActive, isFalse);
      });
    }

    for (final mode in [
      PlayerFullscreenMode.systemBars,
      PlayerFullscreenMode.fixed,
    ]) {
      handheldTest('Android Back and phone orientation with $mode', (
        tester,
      ) async {
        final f = _Fixture(PlayerState.playing);
        final player = f.native
          ..capabilities = PlayerCapabilities(
            displayMatching: false,
            fullscreen: mode,
          );
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        tester.view.display
          ..devicePixelRatio = 1
          ..size = const Size(412, 915);
        addTearDown(tester.view.display.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: FormFactor.handheld,
            ),
            builder: (context, child) => DeviceProfileScope(
              profile: _handheldPlayerProfile,
              child: LineupCanvas(child: child!),
            ),
            home: LineupShell(
              player: player,
              controller: f.lineup,
              profile: _handheldPlayerProfile,
              initialMediaPath: 'file:///fixture.mp4',
            ),
          ),
        );
        await tester.pump();
        player.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        await sendMultiWindow(tester, false);
        final view = find.byType(PlayerView);
        final coordinator = tester.widget<PlayerView>(view).controller;
        final canToggle = mode != PlayerFullscreenMode.fixed;
        if (canToggle) await coordinator.toggleFullscreen();
        coordinator.showSleepTimer();
        await tester.pumpAndSettle();
        final policy = tester.widget<HandheldSystemUi>(
          find.byType(HandheldSystemUi),
        );
        expect(policy.fullscreen, canToggle);
        expect(coordinator.fullscreen, isFalse);
        player.emitFullscreen(true);
        await tester.pumpAndSettle();
        expect(coordinator.fullscreenControlActive, isTrue);
        Future<void> back() async {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }

        await back();
        expect(coordinator.sleepPickerOpen, isFalse);
        expect(coordinator.fullscreen, isTrue);
        // Fixed-mode phones reach Channels by rotation. A native fullscreen
        // observation alone leaves the portrait composition in place.
        if (!canToggle) {
          tester.view.physicalSize = const Size(915, 412);
          await tester.pumpAndSettle();
        }
        coordinator.showOsd();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('player-osd-channels')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('handheld-channels-panel')),
          findsOneWidget,
        );
        await back();
        expect(coordinator.overlay, PlayerOverlay.osd);
        expect(coordinator.fullscreen, isTrue);
        if (!canToggle) {
          tester.view.physicalSize = const Size(412, 915);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('handheld-player-strip')),
            findsOneWidget,
          );
        }
        if (canToggle) {
          tester.view.physicalSize = const Size(915, 412);
          expect(await coordinator.tune('channel'), isTrue);
          coordinator.showNowPlaying();
          coordinator.showProgramInfo();
          await tester.pumpAndSettle();
          expect(coordinator.overlay, PlayerOverlay.programInfo);
          await back();
          expect(coordinator.overlay, PlayerOverlay.nowPlaying);
          expect(coordinator.fullscreen, isTrue);
          await back();
          expect(coordinator.overlay, PlayerOverlay.osd);

          final requests = List<bool>.of(player.fullscreenValues);
          player.emitFullscreen(false);
          await tester.pumpAndSettle();
          expect(coordinator.fullscreenControlActive, isTrue);
          expect(player.fullscreenValues, requests);
          await back();
          expect(coordinator.fullscreenControlActive, isFalse);
          expect(view, findsOneWidget);
          // Landscape remains immersive until the phone rotates or leaves Player.
          expect(player.fullscreenValues, requests);
        }
        await back();
        expect(view, findsNothing);
        if (!canToggle) {
          expect(coordinator.fullscreen, isTrue);
          expect(player.fullscreenValues, isEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        f.dispose();
      });
    }

    handheldTest('portrait title keeps a long word together at text 2.0', (
      tester,
    ) async {
      const title = 'Broadcasting Tonight';
      final overwide = List.filled(24, 'Broadcast').join();
      final f = _Fixture(
        PlayerState.playing,
        richItemOverride: const ChannelItem(
          id: 'broadcast',
          title: title,
          duration: Duration(hours: 24),
        ),
      );
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
      expect(await f.player.tune('channel'), isTrue);
      await _pumpHandheldPlayer(tester, f, scale: 2);
      final stripTitle = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('handheld-player-strip')),
          matching: find.text(title, findRichText: true),
        ),
      );
      expect(stripTitle.maxLines, 1);
      expect(stripTitle.overflow, TextOverflow.ellipsis);
      // The second word can be hidden now. The first must stay on one line.
      expect(
        stripTitle
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 12),
            )
            .map((box) => box.bottom)
            .toSet(),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      f.dispose();

      final long = _Fixture(
        PlayerState.playing,
        richItemOverride: ChannelItem(
          id: 'overwide',
          title: overwide,
          duration: const Duration(hours: 24),
        ),
      );
      expect(await long.player.tune('channel'), isTrue);
      final semantics = tester.ensureSemantics();
      for (final scale in [2.0, 1.0]) {
        await _pumpHandheldPlayer(tester, long, scale: scale);
        final paragraph = find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().startsWith('Broad'),
        );
        final rendered = tester.renderObject<RenderParagraph>(paragraph.first);
        expect(
          rendered.text.toPlainText(),
          endsWith('…'),
          reason: 'text scale $scale',
        );
        expectHandheldWords([rendered]);
        final titleNodes = find.semantics.byPredicate(
          (node) =>
              !node.isInvisible &&
              !node.isMergedIntoParent &&
              node.label.contains('7 · Channel') &&
              node.label.contains(overwide),
        );
        expect(titleNodes, findsOne);
        expect(
          titleNodes
              .evaluate()
              .single
              .label
              .split('\n')
              .where((line) => line == overwide),
          hasLength(1),
        );
      }
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      long.dispose();
    });

    handheldTest(
      '412×915@2.625 text 1.0 loads an uncached visible channel before tune',
      (tester) async {
        const dpr = 2.625;
        tester.view
          ..devicePixelRatio = dpr
          ..physicalSize = const Size(412, 915) * dpr;
        addTearDown(tester.view.reset);
        final f = _Fixture(PlayerState.playing, channelCount: 20);
        expect(await f.player.tune('channel'), isTrue);
        await _pumpHandheldPlayer(tester, f);
        expect(f.guide.currentProgram('channel-19'), isNull);
        final scroll = find.descendant(
          of: find.byKey(const PageStorageKey('handheld-player-content')),
          matching: find.byType(Scrollable),
        );
        final row = find.text('Channel 19', findRichText: true);
        // The name-only fallback changes once the schedule arrives.
        await tester.scrollUntilVisible(
          find.text('26'),
          250,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        expect(row, findsNothing);
        expect(find.text('Program 19').hitTestable(), findsOneWidget);
        expect(
          find.textContaining(
            RegExp(r'^Channel 19 · 23h left$'),
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(f.player.currentChannel?.id, 'channel');
        await tester.pumpWidget(const SizedBox.shrink());
        f.dispose();
      },
    );

    handheldTest(
      'portrait paused DVR Up next stays with the represented program',
      (tester) async {
        var now = DateTime(2026, 1, 15, 12);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        final f = _Fixture(
          PlayerState.playing,
          shortPrograms: true,
          dvrControlsEnabled: true,
          guideClock: () => now,
          playerClock: () => now,
        );
        expect(await f.player.tune('channel'), isTrue);
        f.native.emitState(PlayerState.paused);
        await _pumpHandheldPlayer(tester, f);
        expect(
          find.descendant(
            of: find.byKey(const Key('handheld-player-next')),
            matching: find.text('Replacement Program'),
          ),
          findsOneWidget,
        );
        now = now.add(const Duration(minutes: 31));
        await tester.pump(const Duration(seconds: 30));
        expect(
          f.guide.currentProgram('channel')?.scheduled.item.title,
          'Replacement Program',
        );
        expect(f.player.currentProgram?.scheduled.item.title, 'Program');
        expect(
          find.descendant(
            of: find.byKey(const Key('handheld-player-next')),
            matching: find.text('Replacement Program'),
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        f.dispose();
      },
    );

    for (final theme in LineupThemeName.values) {
      handheldTest('the portrait video icons stay visible in $theme', (
        tester,
      ) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
        );
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        f.native.capabilities = const PlayerCapabilities(
          displayMatching: false,
          fullscreen: PlayerFullscreenMode.systemBars,
        );
        await _pumpHandheldPlayer(
          tester,
          f,
          theme: LineupTheme.forName(theme, formFactor: FormFactor.handheld),
        );
        final video = tester.getRect(
          find.byKey(const Key('handheld-player-video')),
        );
        Finder button(String label) => find.ancestor(
          of: find.byTooltip(label),
          matching: find.byType(IconButton),
        );
        final drawn = [
          for (final label in ['Minimize to Guide', 'Full screen'])
            (
              label,
              videoIconOf(tester, button(label)),
              () {
                final center = tester.getCenter(button(label));
                return [
                  center.dx - video.left,
                  center.dy - video.top,
                  video.right - center.dx,
                  video.bottom - center.dy,
                ].reduce(math.min);
              }(),
            ),
        ];
        // Without a picture there is no shadow.
        await f.player.stop();
        await tester.pumpAndSettle();
        expect(f.player.showStoppedVideo, isTrue);
        expect(
          videoIconOf(tester, button('Minimize to Guide')).icon.overVideo,
          isFalse,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        f.dispose();

        for (final (label, icon, room) in drawn) {
          expect(icon.icon.overVideo, isTrue, reason: label);
          final pixels = await measureOverWhite(tester, icon);
          expect(pixels.contrast, greaterThanOrEqualTo(3), reason: label);
          // The shadow ends inside the picture. The canvas is drawn at .9.
          expect(
            (icon.icon.size / 2 + pixels.reach) * .9,
            lessThan(room),
            reason: label,
          );
        }
      });
    }

    handheldTest(
      'system-bars capability enables the portrait fullscreen action',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
        );

        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        f.native.capabilities = const PlayerCapabilities(
          displayMatching: false,
          fullscreen: PlayerFullscreenMode.systemBars,
        );
        await _pumpHandheldPlayer(tester, f);
        final fullscreen = find.byTooltip('Full screen');
        final semantics = tester.ensureSemantics();

        await _handheldPlayerTarget(tester, fullscreen, 'Full screen');
        await tester.tap(fullscreen);
        await tester.pumpAndSettle();
        expect(f.player.handheldFullscreenRequested, isTrue);
        f.player.showOsd();
        await tester.pumpAndSettle();
        expect(find.byTooltip('Exit full screen'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        semantics.dispose();
        f.dispose();
      },
    );
  });

  testWidgets(
    'surface subtitles stay above native video and can be hidden for Settings',
    (tester) async {
      final f = _Fixture(PlayerState.playing);
      addTearDown(f.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: PlayerSurface(controller: f.player),
        ),
      );
      f.native.subtitleCues.value = SubtitleCues([
        SubtitleCue(
          align: 2,
          lines: [
            [const SubtitleSegment(text: 'Fixture caption')],
          ],
        ),
      ]);
      await tester.pump();
      final stack = tester.widget<Stack>(
        find
            .ancestor(
              of: find.byType(NativeVideoSurface),
              matching: find.byType(Stack),
            )
            .first,
      );
      expect(stack.children[0], isA<NativeVideoSurface>());
      expect(stack.children[1], isA<SubtitleLayer>());
      expect(
        find.descendant(
          of: find.byType(SubtitleLayer),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: PlayerSurface(controller: f.player, showSubtitles: false),
        ),
      );
      expect(find.byType(SubtitleLayer), findsNothing);
      expect(find.byType(NativeVideoSurface), findsOneWidget);
    },
  );

  testWidgets('SD-17 follows panel geometry and moves only bottom cues', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(
      PlayerState.playing,
      richProgram: true,
      dvrControlsEnabled: true,
    );
    addTearDown(() {
      fixture.player.closeOverlay();
      fixture.dispose();
    });
    fixture.native.subtitleCues.value = SubtitleCues([
      SubtitleCue(
        align: 1,
        lines: [
          [const SubtitleSegment(text: 'Bottom cue')],
        ],
      ),
      SubtitleCue(
        align: 5,
        lines: [
          [const SubtitleSegment(text: 'Middle cue')],
        ],
      ),
      SubtitleCue(
        align: 7,
        lines: [
          [const SubtitleSegment(text: 'Top cue')],
        ],
      ),
    ]);
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    final reporter = tester.widget<SubtitlePanelReporter>(
      find.byType(SubtitlePanelReporter),
    );
    final panelBox = tester.renderObject<RenderBox>(
      find.byKey(const Key('player-osd-surface')),
    );
    final layerBox = tester.renderObject<RenderBox>(find.byType(SubtitleLayer));
    final expectedPanelTop = layerBox.globalToLocal(
      panelBox.localToGlobal(const Offset(0, -55)),
    );
    expect(reporter.avoidance.value.highestPanelTop, isNotNull);
    expect(
      reporter.avoidance.value.highestPanelTop,
      closeTo(expectedPanelTop.dy, .5),
    );
    final paint =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(SubtitleLayer),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as SubtitlePainter;
    expect(paint.avoidance, same(reporter.avoidance.value));
    expect(
      paint.clearanceLift(
        fixture.native.subtitleCues.value.cues.first,
        layerBox.size,
        panelTop: reporter.avoidance.value.highestPanelTop!,
      ),
      greaterThan(0),
    );
    expect(
      paint.clearanceLift(
        fixture.native.subtitleCues.value.cues[1],
        layerBox.size,
        panelTop: reporter.avoidance.value.highestPanelTop!,
      ),
      0,
    );
    expect(
      paint.clearanceLift(
        fixture.native.subtitleCues.value.cues[2],
        layerBox.size,
        panelTop: reporter.avoidance.value.highestPanelTop!,
      ),
      0,
    );
    fixture.player.closeOverlay();
    await tester.pumpAndSettle();
  });

  testWidgets('SD-17 retains retiring geometry and resizes Now Playing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    addTearDown(() {
      fixture.player.closeOverlay();
      fixture.dispose();
    });
    fixture.native.subtitleCues.value = SubtitleCues([
      SubtitleCue(
        align: 1,
        lines: [
          [const SubtitleSegment(text: 'Transition cue')],
        ],
      ),
    ]);
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    final reporter = tester.widget<SubtitlePanelReporter>(
      find.byType(SubtitlePanelReporter),
    );
    expect(find.byType(SubtitlePanelAnimationRepaint), findsOneWidget);
    final osdTop = reporter.avoidance.value.highestPanelTop!;

    void expectCurrentPanelTop() {
      final panelBox = tester.renderObject<RenderBox>(
        find.byKey(const Key('player-osd-surface')),
      );
      final layerBox = tester.renderObject<RenderBox>(
        find.byType(SubtitleLayer),
      );
      final expected = layerBox.globalToLocal(
        panelBox.localToGlobal(
          Offset(
            0,
            fixture.player.overlay == PlayerOverlay.nowPlaying ? -180 : -55,
          ),
        ),
      );
      final paint =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(SubtitleLayer),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as SubtitlePainter;
      expect(paint.panelTopForPaint, closeTo(expected.dy, .5));
      expect(
        reporter.avoidance.currentHighestPanelTop,
        closeTo(expected.dy, .5),
      );
    }

    expectCurrentPanelTop();

    fixture.player.showNowPlaying();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reporter.avoidance.value.panels, hasLength(1));
    expectCurrentPanelTop();
    final transitionTop = reporter.avoidance.value.highestPanelTop!;
    expect(transitionTop, lessThanOrEqualTo(osdTop));

    await tester.pumpAndSettle();
    expect(reporter.avoidance.value.panels, hasLength(1));
    expectCurrentPanelTop();
    final nowPlayingTop = reporter.avoidance.value.highestPanelTop!;
    expect(nowPlayingTop, lessThan(osdTop));

    fixture.player.showOsd();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reporter.avoidance.value.panels, hasLength(1));
    expectCurrentPanelTop();
    await tester.pumpAndSettle();
    expect(reporter.avoidance.value.panels, hasLength(1));
    expectCurrentPanelTop();

    fixture.player.closeOverlay();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reporter.avoidance.value.panels, hasLength(1));
    expectCurrentPanelTop();
    await tester.pumpAndSettle();
    expect(reporter.avoidance.value.panels, isEmpty);
  });

  testWidgets('SD-17 settles immediately with Reduce Motion', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    addTearDown(() {
      fixture.player.closeOverlay();
      fixture.dispose();
    });
    fixture.player.showOsd();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pump();
    final reporter = tester.widget<SubtitlePanelReporter>(
      find.byType(SubtitlePanelReporter),
    );
    expect(reporter.avoidance.value.panels, hasLength(1));
    expect(find.byKey(const Key('player-now-playing-surface')), findsOneWidget);
  });

  testWidgets('SD-17 raster keeps cue clear during panel motion', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    addTearDown(() {
      fixture.player.closeOverlay();
      fixture.dispose();
    });
    await fixture.lineup.updateSettings(
      (settings) => settings.copyWith(
        subtitleStyle: settings.subtitleStyle.copyWith(
          textColor: SubtitleColor.cyan,
          edge: SubtitleEdge.none,
          windowOpacity: SubtitleBoxOpacity.off,
          backgroundOpacity: SubtitleBoxOpacity.off,
        ),
      ),
    );
    fixture.native.subtitleCues.value = SubtitleCues([
      SubtitleCue(
        align: 1,
        lines: [
          [const SubtitleSegment(text: 'Current frame cue')],
        ],
      ),
    ]);
    final captureKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> expectRasterClearance() async {
      final pixels = await _captureBoundaryPixels(tester, captureKey);
      final cue = _cyanBounds(pixels);
      expect(cue, isNotNull);
      final panelBox = tester.renderObject<RenderBox>(
        find.byKey(const Key('player-osd-surface')),
      );
      final layerBox = tester.renderObject<RenderBox>(
        find.byType(SubtitleLayer),
      );
      final panelTop = panelBox.localToGlobal(const Offset(0, -55)).dy;
      final layerTop = layerBox.localToGlobal(Offset.zero).dy;
      final layerBottom = layerBox
          .localToGlobal(Offset(0, layerBox.size.height))
          .dy;
      final scale = (layerBottom - layerTop) / layerBox.size.height;
      expect(
        cue!.bottom,
        lessThanOrEqualTo(panelTop - .02 * layerBox.size.height * scale + 2),
      );
    }

    fixture.player.showOsd();
    await tester.pump(const Duration(milliseconds: 100));
    await expectRasterClearance();

    await tester.pumpAndSettle();
    fixture.player.showNowPlaying();
    fixture.native.subtitleCues.value = SubtitleCues([
      SubtitleCue(
        align: 1,
        lines: [
          [const SubtitleSegment(text: 'Cue arrived during expansion')],
        ],
      ),
    ]);
    await tester.pump(const Duration(milliseconds: 100));
    await expectRasterClearance();

    fixture.player.showOsd();
    await tester.pump(const Duration(milliseconds: 100));
    await expectRasterClearance();

    fixture.player.closeOverlay();
    await tester.pump(const Duration(milliseconds: 100));
    await expectRasterClearance();
  });

  testWidgets(
    'hidden progress leaves Player subtree idle and visible OSD progress stays live',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        overlayTimeout: const Duration(minutes: 1),
        dvrControlsEnabled: true,
      );
      addTearDown(fixture.dispose);
      await fixture.player.tune('channel');
      fixture.native.emitState(PlayerState.playing);
      await tester.pump();
      await tester.pump();
      fixture.player.closeOverlay();
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final rebuilt = <String>[];
      debugOnRebuildDirtyWidget = (element, _) =>
          rebuilt.add(element.widget.runtimeType.toString());
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      fixture.native.emitState(
        PlayerState.playing,
        at: const Duration(minutes: 11),
      );
      await tester.pump();
      await tester.pump();
      expect(fixture.player.position, const Duration(minutes: 11));
      expect(rebuilt, isEmpty);
      fixture.native.emitState(
        PlayerState.loading,
        at: const Duration(minutes: 11),
      );
      await tester.pump();
      await tester.pump();
      expect(rebuilt, contains('PlayerView'));
      expect(find.bySemanticsLabel('Preparing playback'), findsOneWidget);
      fixture.native.emitState(
        PlayerState.playing,
        at: const Duration(minutes: 11),
      );
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      final before = tester.widget<Slider>(find.byType(Slider)).value;
      rebuilt.clear();
      fixture.native.emitState(
        PlayerState.playing,
        at: const Duration(minutes: 12),
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        greaterThan(before),
      );
      expect(rebuilt, isNot(contains('PlayerView')));
      expect(rebuilt, isNot(contains('_Osd')));
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      final beforeNowPlaying = tester.widget<Slider>(find.byType(Slider)).value;
      rebuilt.clear();
      fixture.native.emitState(
        PlayerState.playing,
        at: const Duration(minutes: 13),
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        greaterThan(beforeNowPlaying),
      );
      expect(rebuilt, isNot(contains('PlayerView')));
      expect(rebuilt, isNot(contains('_NowPlaying')));
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  for (final tv in [false, true]) {
    for (final reduceMotion in [false, true]) {
      testWidgets('channel tag motion tv=$tv reduceMotion=$reduceMotion', (
        tester,
      ) async {
        await tester.runAsync(loadPinnedTestFonts);
        await tester.binding.setSurfaceSize(
          tv ? const Size(960, 540) : const Size(1920, 1080),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = _Fixture(
          PlayerState.playing,
          overlayTimeout: const Duration(minutes: 1),
        );
        final captureKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(tv).formFactor,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduceMotion),
                child: _playerCanvasBuilderFor(tv)(context, child),
              ),
              home: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tag = find.byKey(const Key('player-osd-channel-bug'));
        expect(tag, findsNothing);
        fixture.player.showOsd();
        await tester.pump();
        final entryTops = <double>[];
        for (var frame = 0; frame <= 4; frame++) {
          if (frame > 0) await tester.pump(const Duration(microseconds: 87500));
          final opacity = _channelTagOpacity(tester);
          if (frame == 0) expect(opacity, 0);
          if (frame > 0 && frame < 4) {
            expect(opacity, allOf(greaterThan(0), lessThan(1)));
          }
          entryTops.add(_drawnRect(tester, tag).top);
          await _captureChannelTag(
            tester,
            captureKey,
            'tv-$tv-reduce-$reduceMotion-entry-$frame',
            tv: tv,
          );
        }
        expect(_channelTagOpacity(tester), 1);
        final restingTop = entryTops.last;
        expect(
          entryTops.first,
          closeTo(
            restingTop -
                (reduceMotion
                    ? 0
                    : tv
                    ? 6
                    : 12),
            .01,
          ),
        );
        for (final top in entryTops.take(4)) {
          if (reduceMotion) {
            expect(top, restingTop);
          } else {
            expect(top, lessThan(restingTop));
          }
        }
        expect(
          find.bySemanticsLabel(
            tv ? 'Channel 7, Channel' : 'Channel 7, Channel. Open Mini Guide',
          ),
          findsOneWidget,
        );
        fixture.player.closeOverlay();
        await tester.pump();
        for (var frame = 0; frame <= 4; frame++) {
          if (frame > 0) await tester.pump(const Duration(microseconds: 87500));
          if (frame < 4) {
            final opacity = _channelTagOpacity(tester);
            if (frame == 0) expect(opacity, 1);
            if (frame > 0) expect(opacity, allOf(greaterThan(0), lessThan(1)));
            final top = _drawnRect(tester, tag).top;
            expect(
              top,
              reduceMotion ? restingTop : lessThanOrEqualTo(restingTop),
            );
            if (!reduceMotion && frame > 0) expect(top, lessThan(restingTop));
          } else {
            expect(tag, findsNothing);
          }
          await _captureChannelTag(
            tester,
            captureKey,
            'tv-$tv-reduce-$reduceMotion-exit-$frame',
            tv: tv,
          );
        }
        await fixture.player.tune('channel');
        fixture.player.closeOverlay();
        fixture.native.emitState(PlayerState.playing);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('player-osd-surface')), findsNothing);
        expect(_channelTagOpacity(tester), 1);
        await _captureChannelTag(
          tester,
          captureKey,
          'tv-$tv-reduce-$reduceMotion-tune-window',
          tv: tv,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      }, semanticsEnabled: true);
    }
  }

  for (final dismissAfterPlaying in [false, true]) {
    testWidgets(
      'channel tag gets four seconds from playing, dismissAfterPlaying=$dismissAfterPlaying',
      (tester) async {
        final fixture = _Fixture(PlayerState.playing, channelCount: 2);
        final captureKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              builder: LineupCanvas.builder,
              home: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          ),
        );
        await fixture.player.tune('channel-1');
        fixture.native.emitState(PlayerState.loading);
        if (!dismissAfterPlaying) fixture.player.closeOverlay();
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(fixture.player.channelTagWindowActive, isFalse);
        expect(fixture.player.busyLabel, isNotNull);
        expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
        fixture.native.emitState(PlayerState.playing);
        await tester.pump();
        if (dismissAfterPlaying) fixture.player.closeOverlay();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(fixture.player.channelTagWindowActive, isTrue);
        expect(_channelTagOpacity(tester), 1);
        expect(find.byKey(const Key('player-osd-surface')), findsNothing);
        await _captureChannelTag(
          tester,
          captureKey,
          'tune-window-dismiss-$dismissAfterPlaying',
        );
        await tester.pump(const Duration(milliseconds: 3649));
        expect(fixture.player.channelTagWindowActive, isTrue);
        fixture.native.emitState(
          PlayerState.playing,
        ); // Repeated playing never renews it.
        await tester.pump(const Duration(milliseconds: 1));
        expect(fixture.player.channelTagWindowActive, isFalse);
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets(
    'channel tag follows OSD without restarting during the tune window',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        overlayTimeout: const Duration(minutes: 1),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await fixture.player.tune('channel');
      fixture.player.closeOverlay();
      await tester.pumpAndSettle();
      fixture.native.emitState(PlayerState.playing);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 175));
      final halfway = _channelTagOpacity(tester);
      expect(halfway, allOf(greaterThan(0), lessThan(1)));
      final tag = find.byKey(const Key('player-osd-channel-bug'));
      final element = tester.element(tag);
      fixture.player.showOsd();
      await tester.pump();
      expect(_channelTagOpacity(tester), halfway);
      expect(tester.element(tag), same(element));
      await tester.pump(const Duration(milliseconds: 175));
      expect(_channelTagOpacity(tester), 1);
      await tester.pump(const Duration(seconds: 4));
      expect(fixture.player.channelTagWindowActive, isFalse);
      expect(tag, findsOneWidget);
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      expect(_channelTagOpacity(tester), 1);
      fixture.player.closeOverlay();
      await tester.pumpAndSettle();
      expect(tag, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('channel tag suppression applies during the tune window', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: LineupCanvas.builder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    final suppressors = <VoidCallback>[
      () => fixture.player.appendChannelDigit('9'),
      () {
        fixture.player.showNowPlaying();
        fixture.player.showProgramInfo();
      },
      fixture.player.showMiniGuide,
      fixture.player.showFullGuide,
      () => fixture.player.showTracks(PlayerTrackType.audio),
      () => fixture.player.showTracks(PlayerTrackType.subtitle),
      () => fixture.native.emitState(PlayerState.error),
    ];
    for (final suppress in suppressors) {
      await fixture.player.tune('channel');
      fixture.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player-osd-channel-bug')), findsOneWidget);
      suppress();
      await tester.pump();
      await tester
          .pump(); // Deliver native events and paint, without advancing time.
      expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
    }
    await fixture.player.tune('channel');
    fixture.native.emitState(PlayerState.playing);
    await tester.pumpAndSettle();
    fixture.player.appendChannelDigit('9');
    await fixture.player.commitChannelNumber();
    fixture.player.showOsd();
    await tester.pump();
    expect(fixture.player.notice, isNotNull);
    expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
    // Busy suppression, independently of the overlay and notice timeout.
    await fixture.player.tune('channel');
    fixture.native.emitState(PlayerState.playing);
    await tester.pumpAndSettle();
    fixture.native.emitState(PlayerState.loading);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(fixture.player.busyLabel, isNotNull);
    expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'visible cast surfaces share the hydrated shelf, semantics, and TV More info',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = _Fixture(
        PlayerState.playing,
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 24),
          summary: 'Short synopsis.',
          cast: [
            ChannelCastMember(name: 'Catalog Actor', role: 'Catalog role'),
          ],
        ),
      );
      final pending = Completer<List<PlexCastMember>?>();
      fixture.lineup.castHandler = (_) => pending.future;
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(true).formFactor,
          ),
          builder: _playerTvCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await fixture.player.tune('channel');
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player-osd-surface')), findsOneWidget);
      expect(find.byKey(const Key('player-osd-title')), findsOneWidget);
      expect(fixture.lineup.castRequests, isEmpty);
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      expect(fixture.lineup.castRequests, ['program']);
      expect(find.text('Catalog Actor'), findsOneWidget);
      expect(find.byKey(const Key('player-more-info')), findsNothing);
      pending.complete(const [
        PlexCastMember(
          name: 'Detail Lead',
          role: 'Lead',
          thumbPath: '/hydrated/lead',
        ),
        PlexCastMember(name: 'Catalog Actor', role: 'Detail role'),
        PlexCastMember(name: 'Detail Third'),
        PlexCastMember(name: 'Detail Fourth'),
        PlexCastMember(name: 'Detail Fifth', role: 'Guest'),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Detail Lead'), findsOneWidget);
      expect(
        find.byKey(const Key('player-now-playing-cast-portrait-0')),
        findsOneWidget,
      );
      expect(
        fixture.lineup.artworkRequests,
        contains(Uri.parse('/hydrated/lead')),
      );
      expect(find.text('Detail Fourth'), findsOneWidget);
      expect(find.text('Detail Fifth'), findsNothing);
      expect(
        find.bySemanticsLabel(
          RegExp('Cast: Detail Lead as Lead, Catalog Actor as Detail role'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('player-more-info')), findsOneWidget);
      await tester.tap(find.byKey(const Key('player-more-info')));
      await tester.pumpAndSettle();
      expect(find.text('Detail Fifth'), findsOneWidget);
      expect(find.text('Guest'), findsOneWidget);
      expect(fixture.lineup.castRequests, ['program']);
      expect(
        fixture.player.currentProgram!.scheduled.item.cast.single.name,
        'Catalog Actor',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  for (final tv in [false, true]) {
    testWidgets(
      'open Now Playing adopts hydrated cast between position buckets tv=$tv',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = _Fixture(
          PlayerState.playing,
          richItemOverride: _fixtureItem(
            0,
            rich: true,
            duration: const Duration(hours: 24),
            summary: 'Short synopsis.',
            cast: [
              ChannelCastMember(name: 'Catalog Lead'),
              ChannelCastMember(name: 'Catalog Second'),
              ChannelCastMember(name: 'Catalog Third'),
            ],
          ),
        );
        final pending = Completer<List<PlexCastMember>?>();
        fixture.lineup.castHandler = (_) => pending.future;
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(tv).formFactor,
            ),
            builder: _playerCanvasBuilderFor(tv),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        await fixture.player.tune('channel');
        fixture.player.showNowPlaying();
        await tester.pumpAndSettle();
        expect(fixture.lineup.castRequests, ['program']);
        expect(find.text('Catalog Lead'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('player-now-playing-cast-role-0')),
          findsNothing,
        );
        final focused = FocusManager.instance.primaryFocus;
        final surface = tester.element(
          find.byKey(const Key('player-now-playing-surface')),
        );

        // The first transport event settles the visible playback facts.
        fixture.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        // Playback then advances inside one 250 ms visible-position bucket, so
        // the coordinator records it without notifying. The next notification
        // is the cast arrival and must not be mistaken for a position tick.
        fixture.native.emitState(
          PlayerState.playing,
          at: fixture.native.position + const Duration(milliseconds: 100),
        );
        await tester.pump();
        expect(
          fixture.player.position,
          fixture.native.position + const Duration(milliseconds: 100),
        );
        pending.complete(const [
          PlexCastMember(
            name: 'Catalog Lead',
            role: 'Lead (voice)',
            thumbPath: '/hydrated/lead',
          ),
          PlexCastMember(name: 'Catalog Second', role: 'Second (voice)'),
          PlexCastMember(name: 'Catalog Third', role: 'Third (voice)'),
          PlexCastMember(name: 'Detail Fourth', role: 'Fourth (voice)'),
        ]);
        await tester.pumpAndSettle();

        expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
        expect(find.text('Detail Fourth'), findsOneWidget);
        expect(find.text('Lead (voice)'), findsOneWidget);
        expect(
          find.byKey(const Key('player-now-playing-cast-portrait-0')),
          findsOneWidget,
        );
        expect(
          fixture.lineup.artworkRequests,
          contains(Uri.parse('/hydrated/lead')),
        );
        // Updated in place: same surface element and the same focused control.
        expect(
          tester.element(find.byKey(const Key('player-now-playing-surface'))),
          same(surface),
        );
        expect(FocusManager.instance.primaryFocus, same(focused));
        expect(fixture.lineup.castRequests, ['program']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  for (final size in [
    const Size(1280, 720),
    const Size(1920, 1080),
    const Size(960, 540),
  ]) {
    testWidgets('R2 matched Player size=$size', (tester) async {
      await tester.runAsync(loadPinnedTestFonts);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tv = size.width == 960;
      debugDefaultTargetPlatformOverride = tv
          ? TargetPlatform.android
          : TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final fixture = _Fixture(
        PlayerState.playing,
        guideClock: () => DateTime(2026, 1, 15, 12),
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 24),
          summary: List.filled(20, 'A synthetic synopsis.').join(' '),
          cast: _fixtureCast,
        ),
        tracks: const [
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.audio,
            selected: true,
            language: 'eng',
          ),
        ],
      );
      await fixture.guide.ensureCurrentProgram('channel');
      fixture.player.showNowPlaying();
      final captureKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(tv).formFactor,
            ),
            builder: _playerCanvasBuilderFor(tv),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _settleNowPlayingArtwork(tester);
      await _r2Capture(
        tester,
        captureKey,
        'matched-$tv-${size.width.toInt()}-NowPlaying',
      );
      fixture.player.showMiniGuide();
      await tester.pumpAndSettle();
      await _r2Capture(
        tester,
        captureKey,
        'matched-$tv-${size.width.toInt()}-MiniGuide',
      );
      fixture.player.showOsd();
      fixture.player.showTracks(PlayerTrackType.audio);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player-track-popover')), findsOneWidget);
      await _r2Capture(
        tester,
        captureKey,
        'matched-$tv-${size.width.toInt()}-Audio',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
      debugDefaultTargetPlatformOverride = null;
    }, skip: Platform.environment['R2_CAPTURE'] == null);
  }

  for (final variant in [
    (tv: true, long: false, cast: 4, shown: false),
    (tv: true, long: true, cast: 4, shown: true),
    (tv: true, long: false, cast: 24, shown: true),
    (tv: false, long: false, cast: 4, shown: false),
    (tv: false, long: true, cast: 4, shown: true),
    (tv: false, long: false, cast: 24, shown: true),
  ]) {
    testWidgets('O1 More info uses actual synopsis and cast clamp $variant', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final item = _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 24),
        summary: variant.long
            ? List.filled(50, 'A lengthy program synopsis.').join(' ')
            : 'Short synopsis.',
        cast: List.generate(
          variant.cast,
          (i) => ChannelCastMember(name: 'Performer $i', role: 'Role $i'),
        ),
      );
      final fixture = _Fixture(
        PlayerState.playing,
        richItemOverride: item,
        profile: profileFor(variant.tv),
      );
      await fixture.player.tune('channel');
      fixture.player.showNowPlaying();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(variant.tv).formFactor,
          ),
          builder: _playerCanvasBuilderFor(variant.tv),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('player-more-info')),
        variant.shown ? findsOneWidget : findsNothing,
      );
      expect(fixture.player.canToggleFullscreen, !variant.tv);
      expect(
        find.byTooltip('Full screen'),
        variant.tv ? findsNothing : findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });
  }

  for (final large in [false, true]) {
    for (final textScale in [1.0, 1.3]) {
      testWidgets(
        'O1 remote reads full drawer and returns Large=$large scale=$textScale',
        (tester) async {
          await tester.runAsync(loadPinnedTestFonts);
          await tester.binding.setSurfaceSize(const Size(960, 540));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final item = _fixtureItem(
            0,
            rich: true,
            duration: const Duration(hours: 24),
            summary: List.filled(
              30,
              'A lengthy program synopsis with all its details.',
            ).join(' '),
            cast: List.generate(
              24,
              (i) => ChannelCastMember(name: 'Performer $i', role: 'Role $i'),
            ),
          );
          final fixture = _Fixture(
            PlayerState.playing,
            richItemOverride: item,
            guideClock: () => DateTime(2026, 1, 15, 12),
          );
          await fixture.lineup.updateSettings(
            (s) => s.copyWith(reduceMotion: large, largeFocusIndicators: large),
          );
          await fixture.player.tune('channel');
          fixture.player.showNowPlaying();
          final captureKey = GlobalKey();
          await tester.pumpWidget(
            DeviceProfileScope(
              profile: profileFor(true),
              child: RepaintBoundary(
                key: captureKey,
                child: MaterialApp(
                  theme: LineupTheme.forName(
                    LineupThemeName.emberSteel,
                    formFactor: profileFor(true).formFactor,
                    largeFocusIndicators: large,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(textScale)),
                    child: LineupCanvas(reduceMotion: large, child: child!),
                  ),
                  home: PlayerView(
                    controller: fixture.player,
                    openGuide: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          Future<void> key(LogicalKeyboardKey key) async {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }

          final shelf = tester.getRect(
            find.byKey(const Key('player-now-playing-details')),
          );
          final fourthRole = tester.getRect(
            find.byKey(const ValueKey('player-now-playing-cast-role-3')),
          );
          expect(fourthRole.bottom, lessThanOrEqualTo(shelf.bottom + .1));
          expect(
            tester
                .getRect(find.byKey(const Key('player-now-playing-collapse')))
                .top,
            greaterThanOrEqualTo(27),
          );
          await _r2Capture(
            tester,
            captureKey,
            'now-playing-entry-large$large-scale$textScale',
          );
          final more = find.byKey(const Key('player-more-info'));
          await key(LogicalKeyboardKey.arrowUp);
          expect(Focus.of(tester.element(more)).hasFocus, isTrue);
          await _r2Capture(
            tester,
            captureKey,
            'now-playing-large$large-scale$textScale',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pump();
          expect(
            tester
                .widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher).first)
                .duration,
            large ? Duration.zero : const Duration(milliseconds: 300),
          );
          expect(find.byKey(const Key('player-osd-surface')), findsNothing);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('player-more-info-close')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('player-more-info-cast-23')),
            findsOneWidget,
          );
          expect(
            tester
                .widget<Text>(find.byKey(const Key('player-more-info-summary')))
                .maxLines,
            isNull,
          );
          await _r2Capture(
            tester,
            captureKey,
            'info-entry-large$large-scale$textScale',
          );
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'More info reading',
          );
          expect(fixture.player.overlay.name, 'programInfo');
          expect(find.byKey(const Key('player-osd-surface')), findsNothing);
          expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
          final hint = find.text('Up/Down Scroll · Back Close');
          expect(tester.widget<Text>(hint).style?.fontSize, 20);
          final reader = find.byKey(const Key('player-more-info-reading'));
          expect(Focus.of(tester.element(reader)).hasPrimaryFocus, isTrue);
          final decoration =
              tester.widget<DecoratedBox>(reader).decoration as BoxDecoration;
          expect(decoration.color, isNull);
          expect(
            (decoration.border! as Border).left,
            const BorderSide(color: Color(0xFFE9DCC3), width: 4),
          );
          expect(
            tester
                .widget<RawScrollbar>(
                  find.byKey(const Key('player-more-info-scrollbar')),
                )
                .thickness,
            4,
          );
          expect(
            tester
                .widget<RawScrollbar>(
                  find.byKey(const Key('player-more-info-scrollbar')),
                )
                .thumbColor,
            const Color(0xFFE9DCC3),
          );
          final summaryInk = tester
              .widget<RichText>(
                find.descendant(
                  of: find.byKey(const Key('player-more-info-summary')),
                  matching: find.byType(RichText),
                ),
              )
              .text
              .style!
              .color;
          expect(summaryInk, const Color(0xFFF3E8D2));
          await _expectInfoPaint(
            tester,
            captureKey,
            reader,
            focused: true,
            name: 'paint-large$large-scale$textScale-reader',
          );
          await _r2Capture(
            tester,
            captureKey,
            'info-top-large$large-scale$textScale',
          );
          final scroll = tester
              .widget<SingleChildScrollView>(
                find.byKey(const Key('player-more-info-scroll')),
              )
              .controller!;
          for (
            var n = 0;
            n < 160 && scroll.offset < scroll.position.maxScrollExtent;
            n++
          ) {
            await key(LogicalKeyboardKey.arrowDown);
          }
          expect(scroll.offset, scroll.position.maxScrollExtent);
          final last = tester.getRect(
            find.byKey(const Key('player-more-info-cast-23')),
          );
          final viewport = tester.getRect(reader);
          expect(last.top, greaterThanOrEqualTo(viewport.top));
          expect(last.bottom, lessThanOrEqualTo(viewport.bottom));
          await _r2Capture(
            tester,
            captureKey,
            'info-end-large$large-scale$textScale',
          );
          for (var n = 0; n < 160 && scroll.offset > 0; n++) {
            await key(LogicalKeyboardKey.arrowUp);
          }
          expect(scroll.offset, 0);
          await key(LogicalKeyboardKey.arrowUp);
          expect(
            tester
                .widget<TextButton>(
                  find.byKey(const Key('player-more-info-close')),
                )
                .focusNode!
                .hasPrimaryFocus,
            isTrue,
          );
          await _expectInfoPaint(
            tester,
            captureKey,
            reader,
            focused: false,
            name: 'paint-large$large-scale$textScale-close',
          );
          await _r2Capture(
            tester,
            captureKey,
            'info-close-large$large-scale$textScale',
          );
          await key(LogicalKeyboardKey.select);
          expect(Focus.of(tester.element(more)).hasFocus, isTrue);
          await _r2Capture(
            tester,
            captureKey,
            'info-return-large$large-scale$textScale',
          );
          await key(LogicalKeyboardKey.arrowUp);
          await key(LogicalKeyboardKey.arrowDown);
          expect(Focus.of(tester.element(more)).hasFocus, isTrue);
          await key(LogicalKeyboardKey.select);
          await key(LogicalKeyboardKey.escape);
          expect(Focus.of(tester.element(more)).hasFocus, isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
        },
      );
    }
  }

  testWidgets('More info advertises scrolling only when the reader overflows', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final reader = find.byKey(const Key('player-more-info-scroll'));
    final hint = find.byKey(const Key('player-more-info-hint'));
    Rect? readerBounds;

    for (final overflow in [false, true]) {
      final fixture = _Fixture(
        PlayerState.playing,
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 24),
          summary: overflow
              ? List.filled(100, 'A lengthy program synopsis.').join(' ')
              : 'Short synopsis.',
        ),
      );
      try {
        await fixture.player.tune('channel');
        fixture.player.showNowPlaying();
        fixture.player.showProgramInfo();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(true).formFactor,
            ),
            builder: _playerTvCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final position = tester
            .widget<SingleChildScrollView>(reader)
            .controller!
            .position;
        expect(position.maxScrollExtent, overflow ? greaterThan(0) : 0);
        expect(
          tester.widget<Text>(hint).data,
          overflow ? 'Up/Down Scroll · Back Close' : 'Back Close',
        );
        readerBounds ??= _drawnRect(tester, reader);
        expect(_drawnRect(tester, reader), readerBounds);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      }
    }
  });

  testWidgets('O1 amendment reader owns initial focus', (tester) async {
    final fixture = _amendmentFixture();
    await _openInfoForAmendment(tester, fixture);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'More info reading');
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('O1 amendment reader paint stays dark instead of inverting', (
    tester,
  ) async {
    final fixture = _amendmentFixture();
    await _openInfoForAmendment(tester, fixture);
    // On d155 entry is Close; establish its old reading state to isolate paint.
    if (FocusManager.instance.primaryFocus?.debugLabel != 'More info reading') {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final text = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(const Key('player-more-info-summary')),
        matching: find.byType(RichText),
      ),
    );
    expect(text.text.style?.color, const Color(0xFFF3E8D2));
    expect(find.byKey(const Key('player-more-info-scrollbar')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  testWidgets('O1 amendment replaces chrome without a Navigator route', (
    tester,
  ) async {
    final fixture = _amendmentFixture();
    await _openInfoForAmendment(tester, fixture);
    expect(find.byKey(const Key('player-osd-surface')), findsNothing);
    expect(find.byKey(const Key('player-osd-channel-bug')), findsNothing);
    expect(find.byKey(const Key('player-status-bug')), findsNothing);
    expect(find.text('Up/Down Scroll · Back Close'), findsOneWidget);
    expect(
      Navigator.of(
        tester.element(find.byKey(const Key('player-more-info-close'))),
      ).canPop(),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final dvr in [false, true]) {
    for (final key in [
      LogicalKeyboardKey.mediaPlayPause,
      LogicalKeyboardKey.mediaPause,
      LogicalKeyboardKey.mediaPlay,
    ]) {
      testWidgets('O1 amendment media action $key DVR=$dvr', (tester) async {
        final fixture = _amendmentFixture(dvr: dvr);
        fixture.native.emitControlEvents = true;
        await _openInfoForAmendment(tester, fixture);
        final count = fixture.native.pausedValues.length;
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        if (dvr) {
          final pause = key != LogicalKeyboardKey.mediaPlay;
          expect(fixture.native.pausedValues.skip(count), [pause]);
          expect(
            fixture.player.status.state,
            pause ? PlayerState.paused : PlayerState.playing,
          );
        } else {
          expect(fixture.native.pausedValues.length, count);
        }
        expect(fixture.player.overlay.name, 'programInfo');
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'More info reading',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      });
    }
  }
  for (final key in [
    LogicalKeyboardKey.channelUp,
    LogicalKeyboardKey.channelDown,
  ]) {
    testWidgets('O1 amendment actual channel action $key', (tester) async {
      final fixture = _amendmentFixture(channels: 3);
      await _openInfoForAmendment(tester, fixture);
      final before = fixture.native.loadCalls;
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(
        fixture.lineup.currentChannelId,
        key == LogicalKeyboardKey.channelUp ? 'channel-2' : 'channel-1',
      );
      expect(fixture.native.loadCalls, greaterThan(before));
      expect(find.byKey(const Key('player-more-info-reading')), findsNothing);
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('More info reading'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });
  }
  testWidgets('O1 amendment Close keeps media PlayPause in Player policy', (
    tester,
  ) async {
    final fixture = _amendmentFixture(dvr: true);
    fixture.native.emitControlEvents = true;
    await _openInfoForAmendment(tester, fixture);
    if (FocusManager.instance.primaryFocus?.debugLabel == 'More info reading') {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
    await tester.pumpAndSettle();
    expect(fixture.native.pausedValues, [true]);
    expect(fixture.player.status.state, PlayerState.paused);
    expect(fixture.player.overlay.name, 'programInfo');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'More info Close');
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'O1 amendment reads a real scheduled boundary live and safely returns without invoker',
    (tester) async {
      var now = DateTime(2026, 1, 15, 12);
      final fixture = _amendmentFixture(now: () => now, short: true);
      await _openInfoForAmendment(tester, fixture);
      final old = fixture.player.currentProgram!.id;
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const Key('player-more-info-scroll')),
          )
          .controller!;
      if (FocusManager.instance.primaryFocus?.debugLabel !=
          'More info reading') {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      now = now.add(const Duration(hours: 1));
      fixture.guide.playToNow();
      fixture.native.emitState(PlayerState.ended, at: const Duration(hours: 1));
      await tester.pumpAndSettle();
      expect(fixture.native.loadCalls, 2);
      expect(fixture.player.currentProgram!.id, isNot(old));
      expect(
        fixture.player.currentProgram!.scheduled.item.title,
        'Replacement Program',
      );
      expect(find.text('Replacement Program'), findsOneWidget);
      expect(find.text('Program'), findsNothing);
      expect(scroll.offset, 0);
      expect(fixture.player.overlay.name, 'programInfo');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      expect(find.byKey(const Key('player-more-info')), findsNothing);
      final sleep = tester
          .widget<TextButton>(find.byKey(const Key('player-osd-sleep')))
          .focusNode!;
      final close = tester
          .widget<TextButton>(
            find.byKey(const Key('player-now-playing-collapse')),
          )
          .focusNode!;
      // A retired FocusNode keeps its last context. Prove an attached action
      // receives focus and that the absent More info action is skipped both ways.
      expect(sleep.hasPrimaryFocus, isTrue);
      expect(sleep.parent, isNotNull);
      final transportCommands = fixture.native.transportCommands;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(close.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(sleep.hasPrimaryFocus, isTrue);
      expect(fixture.native.transportCommands, transportCommands);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );
  for (final failure in ['stop', 'error']) {
    testWidgets('O1 amendment $failure retires reader to live recovery focus', (
      tester,
    ) async {
      final fixture = _amendmentFixture(dvr: true);
      await _openInfoForAmendment(tester, fixture);
      if (failure == 'stop') {
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaStop);
      } else {
        fixture.native.emitState(PlayerState.error);
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player-more-info-reading')), findsNothing);
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('More info reading'),
      );
      expect(
        Focus.of(
          tester.element(
            find.text(failure == 'error' ? 'Try again' : 'Browse channels'),
          ),
        ).hasFocus,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });
  }

  testWidgets('C5 TV Mini Guide virtual cursor paints cream and leaf ink', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, channelCount: 12);
    await fixture.player.tune('channel');
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(true).formFactor,
        ),
        builder: _playerTvCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();
    // Establish remote modality first so this negative isolates virtual-cursor
    // paint from the separate cold-focus correction.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final owner = FocusManager.instance.primaryFocus;
    for (var i = 0; i < 13; i++) {
      final id = fixture.player.miniGuideChannelId!;
      final text = find.byKey(Key('mini-guide-channel-$id'));
      final rich = find
          .descendant(of: text, matching: find.byType(RichText))
          .first;
      expect(
        tester.widget<RichText>(rich).text.style?.color,
        const Color(0xFF090806),
      );
      expect(tester.widget<RichText>(rich).text.style?.shadows, isEmpty);
      final row = find
          .ancestor(of: text, matching: find.byType(LineupRowSurface))
          .first;
      for (final text in tester.widgetList<RichText>(
        find.descendant(of: row, matching: find.byType(RichText)),
      )) {
        if (text.text.style?.fontFamily == 'MaterialIcons') continue;
        expect(
          text.text.style?.shadows ?? const [],
          isEmpty,
          reason: text.text.toPlainText(),
        );
      }
      final paints = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).color == const Color(0xFFE9DCC3),
        ),
      );
      expect(paints, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(owner));
    }
    // Pointer modality hides the fill; restore the ordinary overlay shadow.
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 5));
    await mouse.moveTo(const Offset(10, 10));
    await tester.pumpAndSettle();
    final cursor = find.byKey(
      Key('mini-guide-channel-${fixture.player.miniGuideChannelId}'),
    );
    final pointerText = tester.widget<RichText>(
      find.descendant(of: cursor, matching: find.byType(RichText)).first,
    );
    expect(pointerText.text.style?.shadows, isNotEmpty);
    expect(pointerText.text.style?.color, const Color(0xFFF3E8D2));
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'TV Sleep presets keep focus ink separate from selected preset in touch mode',
    (tester) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      final fixture = _Fixture(PlayerState.playing);
      fixture.player.showOsd();
      fixture.player.showSleepTimer();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(true).formFactor,
          ),
          builder: _playerTvCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      Color? ink(String text) => tester
          .widget<RichText>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          )
          .text
          .style
          ?.color;
      final off = tester.element(find.byKey(const Key('sleep-timer-off')));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
      expect(ink('30 minutes'), const Color(0xFF090806));
      expect(ink('Off'), const Color(0xFFF3E8D2));
      expect(fixture.player.sleepDuration, isNull);
      expect(
        tester.element(find.byKey(const Key('sleep-timer-off'))),
        same(off),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(fixture.player.sleepDuration, const Duration(minutes: 30));
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );
  for (final state in [
    PlayerState.error,
    PlayerState.stopped,
    PlayerState.unsupported,
  ]) {
    testWidgets(
      'TV recovery slate owns remote focus and retires controls: $state',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 2;
        final fixture = _Fixture(
          state == PlayerState.error ? PlayerState.playing : state,
          failLoad: state == PlayerState.error,
        );
        final root = FocusNode();
        var closed = false;
        Future<void> key(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(
            key,
            physicalKey: key == LogicalKeyboardKey.goBack
                ? PhysicalKeyboardKey.escape
                : null,
          );
          await tester.pumpAndSettle();
        }

        bool focused(String label) =>
            Focus.of(tester.element(find.text(label))).hasFocus;
        final failed = state == PlayerState.error;
        final browse = failed ? 'Choose another channel' : 'Browse channels';
        const details = 'Details';
        var openedDiagnostics = false;
        try {
          if (state == PlayerState.error) {
            await fixture.player.tune('channel');
            expect(fixture.player.canRetry, isTrue);
          }
          await tester.pumpWidget(
            MaterialApp(
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(true).formFactor,
              ),
              builder: _playerTvCanvasBuilder,
              home: PlayerView(
                controller: fixture.player,
                focusNode: root,
                openGuide: () => closed = true,
                onOpenDiagnostics: () => openedDiagnostics = true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(focused(failed ? 'Try again' : browse), isTrue);
          if (state == PlayerState.error) {
            await key(LogicalKeyboardKey.arrowRight);
          }
          expect(focused(browse), isTrue);
          for (var i = 0; i < 3; i++) {
            fixture.lineup.notifyListeners();
            await tester.pumpAndSettle();
            expect(
              focused(browse),
              isTrue,
              reason: 'Rebuilds must not restart autofocus',
            );
          }
          await key(LogicalKeyboardKey.arrowRight);
          expect(focused(failed ? details : 'Close'), isTrue);
          if (failed) {
            expect(find.text('Close'), findsNothing);
            await key(LogicalKeyboardKey.select);
            expect(openedDiagnostics, isTrue);
          }
          await key(LogicalKeyboardKey.arrowLeft);
          expect(focused(browse), isTrue);
          await key(LogicalKeyboardKey.select);
          expect(fixture.player.overlay, PlayerOverlay.miniGuide);
          expect(
            tester.semantics.simulatedAccessibilityTraversal().any(
              (node) =>
                  node.getSemanticsData().label == browse &&
                  node.getSemanticsData().hasAction(SemanticsAction.tap),
            ),
            isFalse,
          );
          if (failed) {
            expect(find.text("Couldn’t start playback"), findsNothing);
          }
          await key(LogicalKeyboardKey.goBack);
          if (failed) {
            expect(find.text("Couldn’t start playback"), findsOneWidget);
          }
          expect(focused(failed ? 'Try again' : browse), isTrue);
          if (state == PlayerState.error) {
            final loads = fixture.native.loadCalls;
            fixture.native.failLoad = false;
            await key(LogicalKeyboardKey.select);
            expect(fixture.native.loadCalls, greaterThan(loads));
            expect(fixture.player.error, isNull);
            expect(find.widgetWithText(FilledButton, 'Retry'), findsNothing);
            expect(root.hasPrimaryFocus, isTrue);
          } else {
            await key(LogicalKeyboardKey.arrowRight);
            await key(LogicalKeyboardKey.select);
            expect(closed, isTrue);
            expect(find.bySemanticsLabel('Browse channels'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
          root.dispose();
          tester.view.reset();
          debugDefaultTargetPlatformOverride = null;
        }
      },
      semanticsEnabled: true,
    );
  }
  for (final dvr in [false, true]) {
    testWidgets('TV Player remote action and return model DVR=$dvr', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      final root = FocusNode();
      final fixture = _Fixture(
        PlayerState.playing,
        richProgram: true,
        dvrControlsEnabled: dvr,
        overlayTimeout: const Duration(seconds: 3),
        tracks: const [
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.audio,
            title: 'English',
            selected: true,
          ),
          PlayerTrack(
            id: 2,
            type: PlayerTrackType.subtitle,
            title: 'English',
            selected: false,
          ),
        ],
      );
      Future<void> key(LogicalKeyboardKey key) async {
        // Flutter has no inferred physical key for normalized Android Back.
        await tester.sendKeyEvent(
          key,
          physicalKey: key == LogicalKeyboardKey.goBack
              ? PhysicalKeyboardKey.escape
              : null,
        );
        await tester.pumpAndSettle();
      }

      void focused(String label) {
        expect(FocusManager.instance.primaryFocus!.debugLabel, switch (label) {
          'menu' => 'Player Lineup menu',
          'sleep' => 'Player sleep timer',
          _ => 'Player $label',
        });
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(true).formFactor,
            ),
            builder: _playerTvCanvasBuilder,
            home: PlayerView(
              controller: fixture.player,
              focusNode: root,
              openGuide: () {},
              openMenu: (_, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await key(LogicalKeyboardKey.select);
        focused('subtitles');
        final initialCommands = fixture.native.transportCommands;
        await key(LogicalKeyboardKey.arrowRight);
        focused('audio');
        await key(LogicalKeyboardKey.select);
        expect(fixture.player.overlay, PlayerOverlay.audioTracks);
        await key(LogicalKeyboardKey.goBack);
        expect(fixture.player.overlay, PlayerOverlay.osd);
        focused('audio');
        await key(LogicalKeyboardKey.arrowLeft);
        focused('subtitles');
        await key(LogicalKeyboardKey.select);
        expect(fixture.player.overlay, PlayerOverlay.subtitleTracks);
        await key(LogicalKeyboardKey.goBack);
        focused('subtitles');
        await key(LogicalKeyboardKey.arrowRight);
        await key(LogicalKeyboardKey.arrowRight);
        focused('sleep');
        await key(LogicalKeyboardKey.select);
        expect(fixture.player.sleepPickerOpen, isTrue);
        await key(LogicalKeyboardKey.arrowDown);
        expect(fixture.player.sleepPickerOpen, isTrue);
        await key(LogicalKeyboardKey.goBack);
        expect(fixture.player.sleepPickerOpen, isFalse);
        focused('sleep');
        await key(LogicalKeyboardKey.arrowRight);
        focused('menu');
        await key(LogicalKeyboardKey.arrowLeft);
        focused('sleep');
        expect(fixture.native.transportCommands, initialCommands);
        await key(LogicalKeyboardKey.arrowUp);
        expect(fixture.player.overlay, PlayerOverlay.miniGuide);
        await key(LogicalKeyboardKey.goBack);
        expect(root.hasPrimaryFocus, isTrue);
        await key(LogicalKeyboardKey.arrowDown);
        expect(fixture.player.overlay, PlayerOverlay.osd);
        focused('subtitles');
        await key(LogicalKeyboardKey.arrowDown);
        expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
        focused('subtitles');
        await key(LogicalKeyboardKey.arrowUp);
        focused('close');
        await key(LogicalKeyboardKey.arrowDown);
        focused('subtitles');
        await key(LogicalKeyboardKey.arrowRight);
        focused('audio');
        await key(LogicalKeyboardKey.select);
        expect(fixture.player.overlay, PlayerOverlay.audioTracks);
        await key(LogicalKeyboardKey.goBack);
        expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
        focused('audio');
        await key(LogicalKeyboardKey.arrowUp);
        focused('close');
        await key(LogicalKeyboardKey.select);
        expect(fixture.player.overlay, PlayerOverlay.osd);
        focused('audio');
        await key(LogicalKeyboardKey.arrowDown);
        focused('subtitles');
        await key(LogicalKeyboardKey.arrowRight);
        focused('audio');
        await key(LogicalKeyboardKey.mediaRewind);
        await key(LogicalKeyboardKey.mediaFastForward);
        expect(
          fixture.player.overlay,
          dvr ? PlayerOverlay.osd : PlayerOverlay.nowPlaying,
        );
        expect(
          fixture.native.transportCommands,
          initialCommands + (dvr ? 2 : 0),
        );
        if (dvr) {
          await key(LogicalKeyboardKey.arrowDown);
          focused('subtitles');
          await key(LogicalKeyboardKey.arrowRight);
          focused('audio');
        }
        await key(LogicalKeyboardKey.goBack);
        expect(fixture.player.overlay, PlayerOverlay.osd);
        focused('audio');
        await tester.pump(const Duration(seconds: 2));
        await key(LogicalKeyboardKey.arrowRight);
        focused('sleep');
        await tester.pump(const Duration(seconds: 2));
        expect(fixture.player.overlay, PlayerOverlay.osd);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(fixture.player.overlay, PlayerOverlay.none);
        expect(root.hasPrimaryFocus, isTrue);
        await key(LogicalKeyboardKey.arrowLeft);
        await key(LogicalKeyboardKey.arrowRight);
        expect(
          fixture.native.transportCommands,
          initialCommands + (dvr ? 4 : 0),
        );
        if (dvr) await key(LogicalKeyboardKey.goBack);
        await key(LogicalKeyboardKey.select);
        focused('sleep');
        await key(LogicalKeyboardKey.goBack);
        expect(fixture.player.overlay, PlayerOverlay.none);
        expect(root.hasPrimaryFocus, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
        root.dispose();
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('M1 TV Menu stays on the shell callback and Down expands once', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    final root = FocusNode();
    addTearDown(root.dispose);
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    final invokerContexts = <BuildContext>[];
    final invokerFocus = <FocusNode>[];
    final menuCalls = <int>[];
    await fixture.player.tune('channel');
    fixture.player.closeOverlay();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(true).formFactor,
          ),
          builder: _playerTvCanvasBuilder,
          home: PlayerView(
            controller: fixture.player,
            focusNode: root,
            openGuide: () {},
            openMenu: (context, focus) {
              invokerContexts.add(context);
              invokerFocus.add(focus);
              menuCalls.add(menuCalls.length);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final initialCommands = fixture.native.transportCommands;

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.none);
      expect(menuCalls, [0]);
      expect(invokerContexts.single.findRenderObject(), isA<RenderBox>());
      expect(invokerFocus.single, same(root));

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(FocusManager.instance.primaryFocus?.debugLabel, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(menuCalls, [0, 1]);
      expect(invokerContexts.last.findRenderObject(), isA<RenderBox>());

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(menuCalls, [0, 1, 2]);
      expect(fixture.native.transportCommands, initialCommands);

      // Minimize and hide the Player, then verify ordinary Select reveals only
      // compact OSD. The next Down is the deliberate details transition.
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      fixture.player.closeOverlay();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.osd);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      expect(fixture.native.transportCommands, initialCommands);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
      tester.view.reset();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final hasProgram in [true, false]) {
    testWidgets(
      'M1 mounted menu survives TV OSD retirement program=$hasProgram',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 2;
        final fixture = _Fixture(
          PlayerState.playing,
          richProgram: true,
          tracks: const [
            PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
          ],
        );
        fixture.lineup.fixtureActor.present(
          const LineupPresentation(stage: SetupStage.ready),
        );
        Future<void> key(LogicalKeyboardKey value) async {
          await tester.sendKeyEvent(
            value,
            physicalKey: value == LogicalKeyboardKey.goBack
                ? PhysicalKeyboardKey.escape
                : null,
          );
          await tester.pumpAndSettle();
        }

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(true).formFactor,
              ),
              builder: _playerTvCanvasBuilder,
              home: LineupShell(
                player: fixture.native,
                controller: fixture.lineup,
                initialMediaPath: '/synthetic.mp4',
                profile: profileFor(true),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final player = tester
              .widget<PlayerView>(find.byType(PlayerView))
              .controller;
          if (hasProgram) {
            final tuning = player.tune('channel');
            await tester.pumpAndSettle();
            expect(await tuning, isTrue);
            expect(player.currentProgram, isNotNull);
          } else {
            expect(player.currentProgram, isNull);
          }
          fixture.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          // Establish hidden playback through actual Back, then exercise both
          // ordinary compact reveals and fully retire their animated OSD subtree.
          await key(LogicalKeyboardKey.goBack);
          final initialCommands = fixture.native.transportCommands;
          final initialLoads = fixture.native.loadCalls;
          final store = fixture.lineup.store as MemoryAppStore;
          final initialSaves = store.savedStates.length;
          for (final reveal in [
            LogicalKeyboardKey.arrowDown,
            LogicalKeyboardKey.select,
            if (!hasProgram) ...[
              LogicalKeyboardKey.info,
              LogicalKeyboardKey.keyI,
            ],
          ]) {
            await key(reveal);
            expect(player.overlay, PlayerOverlay.osd);
            expect(find.byKey(const Key('player-osd-surface')), findsOneWidget);
            await key(LogicalKeyboardKey.goBack);
            expect(player.overlay, PlayerOverlay.none);
            expect(find.byKey(const Key('player-osd-surface')), findsNothing);
            expect(FocusManager.instance.primaryFocus?.debugLabel, 'Player');

            await key(LogicalKeyboardKey.contextMenu);
            expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
            expect(find.text('Plex account'), findsOneWidget);
            expect(player.overlay, PlayerOverlay.none);
            await key(LogicalKeyboardKey.goBack);
            expect(find.byKey(const Key('immersive-app-menu')), findsNothing);
            expect(FocusManager.instance.primaryFocus?.debugLabel, 'Player');
          }

          // A live OSD menu button remains the keyboard invoker when visible.
          await key(LogicalKeyboardKey.select);
          await key(LogicalKeyboardKey.contextMenu);
          expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
          await key(LogicalKeyboardKey.goBack);
          expect(player.overlay, PlayerOverlay.osd);
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'Player Lineup menu',
          );
          await key(LogicalKeyboardKey.arrowDown);
          expect(
            player.overlay,
            hasProgram ? PlayerOverlay.nowPlaying : PlayerOverlay.osd,
          );
          await key(LogicalKeyboardKey.contextMenu);
          expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
          await key(LogicalKeyboardKey.goBack);
          expect(
            player.overlay,
            hasProgram ? PlayerOverlay.nowPlaying : PlayerOverlay.osd,
          );
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'Player Lineup menu',
          );
          // Track readers have no OSD invoker, even while its retiring button
          // context is still retained by the shared FocusNode.
          await key(LogicalKeyboardKey.arrowLeft);
          await key(LogicalKeyboardKey.arrowLeft);
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'Player audio',
          );
          await key(LogicalKeyboardKey.select);
          expect(player.overlay, PlayerOverlay.audioTracks);
          await key(LogicalKeyboardKey.contextMenu);
          expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
          await key(LogicalKeyboardKey.goBack);
          expect(player.overlay, PlayerOverlay.audioTracks);
          expect(
            tester
                .widget<PlayerView>(find.byType(PlayerView))
                .focusNode!
                .hasFocus,
            isTrue,
          );
          expect(fixture.native.transportCommands, initialCommands);
          expect(fixture.native.loadCalls, initialLoads);
          expect(store.savedStates.length, initialSaves);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
          tester.view.reset();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  for (final reader in [
    PlayerOverlay.audioTracks,
    PlayerOverlay.subtitleTracks,
    PlayerOverlay.programInfo,
  ]) {
    testWidgets('M1 mounted reader remains usable after menu: $reader', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      final fixture = _Fixture(
        PlayerState.playing,
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 24),
          summary: List.filled(100, 'A synthetic long synopsis.').join(' '),
        ),
        tracks: const [
          PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
          PlayerTrack(id: 2, type: PlayerTrackType.audio, selected: false),
          PlayerTrack(id: 11, type: PlayerTrackType.subtitle, selected: true),
          PlayerTrack(id: 12, type: PlayerTrackType.subtitle, selected: false),
        ],
      );
      Future<void> key(LogicalKeyboardKey value) async {
        await tester.sendKeyEvent(
          value,
          physicalKey: value == LogicalKeyboardKey.goBack
              ? PhysicalKeyboardKey.escape
              : null,
        );
        await tester.pumpAndSettle();
      }

      bool rowFocused(String key) {
        final element = tester.element(find.byKey(Key(key)));
        return Focus.of(element).hasFocus;
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(true).formFactor,
            ),
            builder: _playerTvCanvasBuilder,
            home: LineupShell(
              player: fixture.native,
              controller: fixture.lineup,
              initialMediaPath: '/synthetic.mp4',
              profile: profileFor(true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final player = tester
            .widget<PlayerView>(find.byType(PlayerView))
            .controller;
        final tuning = player.tune('channel');
        await tester.pumpAndSettle();
        expect(await tuning, isTrue);
        fixture.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        final commands = fixture.native.transportCommands;
        final loads = fixture.native.loadCalls;
        final store = fixture.lineup.store as MemoryAppStore;
        final saves = store.savedStates.length;
        await key(LogicalKeyboardKey.info);
        expect(player.overlay, PlayerOverlay.nowPlaying);
        if (reader == PlayerOverlay.programInfo) {
          await key(LogicalKeyboardKey.arrowUp);
          await key(LogicalKeyboardKey.select);
        } else {
          if (reader == PlayerOverlay.audioTracks) {
            await key(LogicalKeyboardKey.arrowRight);
          }
          await key(LogicalKeyboardKey.select);
        }
        expect(player.overlay, reader);
        final primary = FocusManager.instance.primaryFocus;
        await key(LogicalKeyboardKey.contextMenu);
        expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
        await key(LogicalKeyboardKey.goBack);
        expect(player.overlay, reader);
        if (reader == PlayerOverlay.programInfo) {
          expect(FocusManager.instance.primaryFocus, same(primary));
          final scroll = tester
              .widget<SingleChildScrollView>(
                find.byKey(const Key('player-more-info-scroll')),
              )
              .controller!;
          await key(LogicalKeyboardKey.arrowDown);
          expect(scroll.offset, greaterThan(0));
          await key(LogicalKeyboardKey.arrowUp);
          expect(scroll.offset, 0);
          await key(LogicalKeyboardKey.arrowUp);
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'More info Close',
          );
          await key(LogicalKeyboardKey.select);
          expect(player.overlay, PlayerOverlay.nowPlaying);
          expect(fixture.native.selectedTracks, isEmpty);
        } else {
          final type = reader == PlayerOverlay.audioTracks
              ? PlayerTrackType.audio
              : PlayerTrackType.subtitle;
          final secondId = type == PlayerTrackType.audio ? 2 : 12;
          expect(
            rowFocused('playback-track-${type.name}-${secondId - 1}'),
            isTrue,
          );
          await key(LogicalKeyboardKey.arrowDown);
          expect(rowFocused('playback-track-${type.name}-$secondId'), isTrue);
          await key(LogicalKeyboardKey.select);
          expect(fixture.native.selectedTracks, [(type, secondId)]);
          // Refresh real native track data while the menu hides its invoker.
          // All rows of this type retire; Close/Off remains a live fallback.
          await key(LogicalKeyboardKey.contextMenu);
          fixture.native.emitTracks(const []);
          await tester.pumpAndSettle();
          await key(LogicalKeyboardKey.goBack);
          expect(player.overlay, reader);
          expect(player.tracks, isEmpty);
          if (type == PlayerTrackType.audio) {
            await key(LogicalKeyboardKey.select);
            expect(player.overlay, PlayerOverlay.nowPlaying);
          } else {
            // The retired row falls back to Close; Down reaches Off.
            await key(LogicalKeyboardKey.arrowDown);
            expect(rowFocused('playback-track-off'), isTrue);
            await key(LogicalKeyboardKey.select);
            expect(fixture.native.selectedTracks, [
              (type, secondId),
              (type, null),
            ]);
          }
        }
        expect(fixture.native.transportCommands, commands);
        expect(fixture.native.loadCalls, loads);
        expect(store.savedStates.length, saves);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final window in const [Size(960, 540), Size(1920, 1080)]) {
    for (final dvr in [false, true]) {
      for (final padding in const [
        EdgeInsets.zero,
        EdgeInsets.fromLTRB(70, 35, 65, 40),
      ]) {
        testWidgets(
          'TV Player keeps video full-frame and overlay content safe: $window DVR=$dvr padding=$padding',
          (tester) async {
            debugDefaultTargetPlatformOverride = TargetPlatform.android;
            tester.view
              ..physicalSize = window * 2
              ..devicePixelRatio = 2;
            final fixture = _Fixture(
              PlayerState.playing,
              richProgram: true,
              channelCount: 5,
              dvrControlsEnabled: dvr,
              tracks: const [
                PlayerTrack(
                  id: 1,
                  type: PlayerTrackType.audio,
                  selected: true,
                  title: 'English',
                ),
              ],
            );
            final safe = padding.deflateRect(Offset.zero & window);
            void inside(Finder finder) {
              final rect = _drawnRect(tester, finder);
              expect(rect.left, greaterThanOrEqualTo(safe.left - .01));
              expect(rect.top, greaterThanOrEqualTo(safe.top - .01));
              expect(rect.right, lessThanOrEqualTo(safe.right + .01));
              expect(rect.bottom, lessThanOrEqualTo(safe.bottom + .01));
            }

            try {
              fixture.player.showOsd();
              await tester.pumpWidget(
                MaterialApp(
                  theme: LineupTheme.forName(
                    LineupThemeName.emberSteel,
                    formFactor: profileFor(true).formFactor,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(padding: padding),
                    child: _playerTvCanvasBuilder(context, child),
                  ),
                  home: PlayerView(
                    controller: fixture.player,
                    openGuide: () {},
                  ),
                ),
              );
              await tester.pumpAndSettle();
              expect(
                _drawnRect(tester, find.byType(NativeVideoSurface)),
                Offset.zero & window,
              );
              final nativeRect = fixture.native.videoRects.last;
              expect(nativeRect.left, 0);
              expect(nativeRect.top, 0);
              expect(nativeRect.width, closeTo(window.width, .001));
              expect(nativeRect.height, closeTo(window.height, .001));
              expect(nativeRect.scale, 2);
              for (final key in [
                'player-osd-title',
                'player-osd-subtitles',
                'player-osd-audio',
                'player-osd-sleep',
                'player-osd-channel-bug',
              ]) {
                inside(find.byKey(Key(key)));
              }
              final scale = LineupCanvas.scaleFor(
                window,
                formFactor: profileFor(true).formFactor,
              );
              final bug = _drawnRect(
                tester,
                find.byKey(const Key('player-osd-channel-bug')),
              );
              expect(bug.top, closeTo(math.max(padding.top, 24 * scale), .001));
              expect(
                window.width - bug.right,
                closeTo(math.max(padding.right, 96 * scale), .001),
              );
              expect(
                _drawnRect(
                  tester,
                  find.byKey(const Key('player-osd-progress-line')),
                ).bottom,
                closeTo(
                  window.height - math.max(30 * scale, padding.bottom),
                  .001,
                ),
              );
              if (dvr) {
                final target = find.byKey(const Key('player-safe-dvr-target'));
                inside(target);
                final sliderNode = tester.semantics
                    .simulatedAccessibilityTraversal()
                    .where(
                      (node) =>
                          node.getSemanticsData().flagsCollection.isSlider,
                    )
                    .single;
                final range = sliderNode.getSemanticsData();
                expect(range.label, 'Playback progress');
                expect(range.value, '10:00 of 1:00:00');
                expect(range.hasAction(SemanticsAction.increase), isTrue);
                expect(range.hasAction(SemanticsAction.decrease), isTrue);
                final box = tester.renderObject<RenderBox>(target);
                final accessibleBounds = Rect.fromPoints(
                  box.localToGlobal(sliderNode.rect.topLeft),
                  box.localToGlobal(sliderNode.rect.bottomRight),
                );
                expect(accessibleBounds.top, greaterThanOrEqualTo(safe.top));
                expect(
                  accessibleBounds.bottom,
                  lessThanOrEqualTo(safe.bottom + .001),
                );
                fixture.player.closeOverlay();
                await tester.pump();
                expect(
                  tester.semantics.simulatedAccessibilityTraversal().where(
                    (node) => node.getSemanticsData().flagsCollection.isSlider,
                  ),
                  isEmpty,
                );
                fixture.player.showOsd();
                await tester.pumpAndSettle();
              }
              fixture.player.showSleepTimer();
              await tester.pumpAndSettle();
              inside(find.byKey(const Key('sleep-timer-picker')));
              fixture.player.closeSleepPicker();
              fixture.player.showNowPlaying();
              await tester.pumpAndSettle();
              inside(find.byKey(const Key('player-now-playing-surface')));
              fixture.player.closeOverlay();
              fixture.player.showTracks(PlayerTrackType.audio);
              await tester.pumpAndSettle();
              expect(
                find.byKey(const Key('playback-options-footer')),
                findsNothing,
              );
              inside(find.byKey(const Key('playback-track-audio-1')));
              fixture.player.closeOverlay();
              fixture.player.showMiniGuide();
              await tester.pumpAndSettle();
              expect(
                find.text('Up/Down Browse · Select Tune · Back Close'),
                findsNothing,
              );
              inside(find.byTooltip('Next channel').last);
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              fixture.dispose();
              tester.view.reset();
              debugDefaultTargetPlatformOverride = null;
            }
          },
        );
      }
    }
  }
  testWidgets('deferred tune transport name and icon agree with K', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      channelCount: 3,
      dvrControlsEnabled: true,
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => LineupCanvas.builder(
          context,
          MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
        ),
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await fixture.player.tune('channel');
    unawaited(fixture.player.nextChannel());
    final step = fixture.player.nextChannel();
    fixture.native._events.add(
      PlayerEvent(
        status: const PlayerStatus(
          state: PlayerState.stopped,
          message: 'Stopped',
        ),
        position: Duration.zero,
        duration: Duration.zero,
        telemetry: const PlayerTelemetry(),
        tracks: const [],
      ),
    );
    await tester.pump();
    fixture.player.showOsd();
    await tester.pump();
    void expectToggle(String name, IconData icon) {
      final button = find.byTooltip(name);
      expect(button, findsOneWidget);
      final semantics = tester.getSemantics(button);
      expect(semantics.label, name);
      expect(semantics.getSemanticsData().flagsCollection.isButton, isTrue);
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: button, matching: find.byType(Icon)),
            )
            .icon,
        icon,
      );
    }

    expectToggle('Pause', Icons.pause);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pump();
    expectToggle('Play', Icons.play_arrow);
    expect(fixture.native.transportCommands, 0);
    // The visible button reverses K's pending intent without a native command.
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expectToggle('Pause', Icons.pause);
    expect(fixture.native.transportCommands, 0);
    await tester.pump(const Duration(milliseconds: 250));
    await step;
    fixture.player.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  }, semanticsEnabled: true);

  for (final tooltipsVisible in [true, false]) {
    testWidgets(
      'retiring OSD removes tooltips and preserves inherited visibility $tooltipsVisible',
      (tester) async {
        final fixture = _Fixture(PlayerState.playing, dvrControlsEnabled: true);
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: TooltipVisibility(
              visible: tooltipsVisible,
              child: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        fixture.player.showOsd();
        await tester.pumpAndSettle();
        final pauseTooltip = find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Pause',
        );
        expect(
          tester.state<TooltipState>(pauseTooltip).ensureTooltipVisible(),
          tooltipsVisible,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.text('Pause'),
          tooltipsVisible ? findsOneWidget : findsNothing,
        );

        fixture.player.closeOverlay();
        await tester.pump();
        expect(pauseTooltip, findsOneWidget);
        expect(find.text('Pause'), findsNothing);
        expect(
          tester.state<TooltipState>(pauseTooltip).ensureTooltipVisible(),
          isFalse,
        );

        fixture.player.showOsd();
        await tester.pumpAndSettle();
        expect(pauseTooltip, findsOneWidget);
        expect(
          tester.state<TooltipState>(pauseTooltip).ensureTooltipVisible(),
          tooltipsVisible,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.text('Pause'),
          tooltipsVisible ? findsOneWidget : findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets(
    'Player icon actions have accessible names in OSD and Now Playing',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing, dvrControlsEnabled: true);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      for (final overlay in [PlayerOverlay.osd, PlayerOverlay.nowPlaying]) {
        if (overlay == PlayerOverlay.osd) {
          fixture.player.showOsd();
        } else {
          fixture.player.showNowPlaying();
        }
        await tester.pumpAndSettle();
        for (final label in [
          'Previous channel',
          'Pause',
          'Next channel',
          'Full screen',
        ]) {
          final node = tester.getSemantics(find.byTooltip(label));
          expect(node.label, label, reason: '$overlay');
          expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  testWidgets('Android TV omits the ineffective fullscreen action', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final fixture = _Fixture(PlayerState.playing, dvrControlsEnabled: true);
    fixture.native.capabilities = const PlayerCapabilities.unavailable();
    try {
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(true).formFactor,
          ),
          builder: _playerTvCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Full screen'), findsNothing);
      expect(find.byTooltip('Exit full screen'), findsNothing);
    } finally {
      fixture.dispose();
      debugDefaultTargetPlatformOverride = previousPlatform;
    }
  });

  testWidgets(
    'presentation getters distinguish watching from selected and held state',
    (tester) async {
      for (final state in PlayerState.values) {
        final fixture = _Fixture(state);
        expect(fixture.player.presentedState, state);
        expect(fixture.player.watchingChannelId, isNull);
        expect(await fixture.player.tune('channel'), isTrue);
        expect(
          fixture.player.watchingChannelId,
          const {PlayerState.playing, PlayerState.paused}.contains(state)
              ? 'channel'
              : null,
          reason: '$state',
        );
        fixture.dispose();
      }
      final empty = _Fixture(PlayerState.playing, channelCount: 0);
      expect(empty.player.watchingChannelId, isNull);
      empty.dispose();
    },
  );

  for (final overlay in [PlayerOverlay.osd, PlayerOverlay.nowPlaying]) {
    testWidgets('display hold projects preparing and loading in $overlay', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.paused,
        dvrControlsEnabled: true,
        richProgram: true,
        nativeTelemetry: const PlayerTelemetry(gamma: 'pq'),
        tracks: const [
          PlayerTrack(id: 1, type: PlayerTrackType.video, selected: true),
        ],
      );
      await f.guide.ensureCurrentProgram('channel');
      await f.player.toggleFullscreen();
      await f.player.loadInitialMedia(
        Uri.parse('https://synthetic.test/local'),
      );
      expect(f.player.displayHoldActive, isTrue);
      expect(f.player.presentedState, PlayerState.loading);
      expect(f.player.status.state, PlayerState.paused);
      if (overlay == PlayerOverlay.nowPlaying) f.player.showNowPlaying();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            largeFocusIndicators: false,
          ),
          home: PlayerView(controller: f.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      expect(f.player.displayHoldActive, isTrue);
      expect(f.player.presentedState, PlayerState.loading);
      expect(f.player.status.state, PlayerState.paused);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Preparing playback',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Loading'), findsWidgets);
      expect(find.text('Paused'), findsNothing);
      expect(find.byTooltip('Play'), findsNothing);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow), findsNothing);
      expect(f.player.status.state, PlayerState.paused);
      expect(f.player.overlay, overlay);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Starting playback…'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      f.dispose();
    });
  }

  testWidgets(
    'shell Diagnostics reacts to display reports without media events',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final f = _Fixture(PlayerState.playing);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            largeFocusIndicators: false,
          ),
          home: LineupShell(
            player: f.native,
            controller: f.lineup,
            initialMediaPath: 'https://synthetic.test/local',
            profile: desktopProfile,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('player-app-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Support'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Open Diagnostics'));
      await tester.tap(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Technical details'));
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      f.native.emitDisplay(
        const DisplayMatchingReport(
          revision: 1,
          session: DisplayMatchingSessionState.active,
          observed: DisplayMatchingState.hdr,
          outcome: DisplayMatchingOutcome.matched,
          wrote: true,
          owned: true,
          reason: null,
          route: DisplayMatchingRoute.advancedColor,
          activeColorMode: null,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('hdr · advancedColor'), findsOneWidget);
      expect(find.textContaining('revision=1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      f.dispose();
      await f.native.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'paused Mini Guide clock refreshes without player events and stops in background',
    (tester) async {
      var now = DateTime(2026, 1, 15, 12);
      final fixture = _Fixture(
        PlayerState.paused,
        guideClock: () => now,
        shortPrograms: true,
      );
      await fixture.guide.ensureCurrentProgram('channel');
      fixture.player.showMiniGuide();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('12:00 PM'), findsOneWidget);
      final beforeProgress = tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value!;
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('12:01 PM'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value!,
        greaterThan(beforeProgress),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('12:01 PM'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('12:02 PM'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  for (final overlay in [PlayerOverlay.osd, PlayerOverlay.nowPlaying]) {
    testWidgets(
      'paused ${overlay.name} schedule changes without player events',
      (tester) async {
        var now = DateTime(2026, 1, 15, 12);
        final fixture = _Fixture(
          PlayerState.paused,
          guideClock: () => now,
          shortPrograms: true,
          overlayTimeout: const Duration(hours: 1),
        );
        await fixture.guide.ensureCurrentProgram('channel');
        if (overlay == PlayerOverlay.osd) {
          fixture.player.showOsd();
        } else {
          fixture.player.showNowPlaying();
        }
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.byKey(
          Key(
            overlay == PlayerOverlay.osd
                ? 'player-osd-title'
                : 'player-now-playing-title',
          ),
        );
        expect(tester.widget<Text>(title).data, 'Program');
        now = now.add(const Duration(minutes: 31));
        await tester.pump(const Duration(seconds: 30));
        expect(tester.widget<Text>(title).data, 'Replacement Program');
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets(
    'stopped slate stays opaque at every level with working Browse and Close',
    (tester) async {
      final fixture = _Fixture(PlayerState.stopped);
      var closed = false;
      for (final level in OverlayTransparency.values) {
        fixture.lineup.fixtureActor.publishSettings(
          fixture.lineup.settings.copyWith(overlayTransparency: level),
        );
        fixture.lineup.notifyListeners();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.slatePine),
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(
              controller: fixture.player,
              openGuide: () => closed = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Playback stopped'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
        expect(find.byType(NativeVideoSurface), findsNothing);
        final roles = LineupTheme.of(
          tester.element(find.text('Playback stopped')),
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is ColoredBox &&
                w.color == roles.deepBackground &&
                w.color.a == 1,
          ),
          findsWidgets,
        );
      }
      await tester.tap(find.text('Browse channels'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mini-guide-shelf')), findsOneWidget);
      fixture.player.closeOverlay();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'overlay settings update the mounted Player with each theme tint',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing);
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fixture.player.showOsd();
      for (final theme in LineupThemeName.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(theme),
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final surface = find.byKey(const Key('player-osd-surface'));
        final roles = LineupTheme.of(tester.element(surface));
        final before = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-title')),
        );
        for (final level in OverlayTransparency.values) {
          fixture.lineup.fixtureActor.publishSettings(
            fixture.lineup.settings.copyWith(overlayTransparency: level),
          );
          fixture.lineup.notifyListeners();
          await tester.pumpAndSettle();
          final painter = tester
              .widget<CustomPaint>(
                find
                    .ancestor(of: surface, matching: find.byType(CustomPaint))
                    .first,
              )
              .painter!;
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)..translate(0, 55);
          painter.paint(canvas, const Size(8, 256));
          final picture = recorder.endRecording();
          final image = await tester.runAsync(() => picture.toImage(8, 311));
          final pixels = await tester.runAsync(
            () => image!.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
          );
          final offset = (310 * 8 + 4) * 4;
          final tint = roles.overlaySurface;
          expect(pixels!.getUint8(offset), closeTo(tint.r * 255, 2));
          expect(pixels.getUint8(offset + 1), closeTo(tint.g * 255, 2));
          expect(pixels.getUint8(offset + 2), closeTo(tint.b * 255, 2));
          expect(
            pixels.getUint8(offset + 3) / 255,
            closeTo(switch (level) {
              OverlayTransparency.moreTransparent => .45,
              OverlayTransparency.standard => .78,
              OverlayTransparency.reduced => .94,
            }, .006),
          );
          if (level != OverlayTransparency.moreTransparent) {
            final above = pixels.getUint8((54 * 8 + 4) * 4 + 3);
            final below = pixels.getUint8((55 * 8 + 4) * 4 + 3);
            expect(above, closeTo(below, 3));
          }
          image!.dispose();
          picture.dispose();
          expect(
            _drawnRect(tester, find.byKey(const Key('player-osd-title'))),
            before,
          );
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'expanded proposal displays approved title artwork within its cap',
    (tester) async {
      final bytes = await tester.runAsync(
        () =>
            File('test/support/now_playing/signal-after-midnight-title.png')
                .readAsBytes(),
      );
      final inkFraction = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(bytes!);
        final image = (await codec.getNextFrame()).image;
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        var top = image.height, bottom = -1;
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            if (pixels!.getUint8((y * image.width + x) * 4 + 3) >= 32) {
              top = math.min(top, y);
              bottom = math.max(bottom, y);
            }
          }
        }
        final fraction = (bottom - top + 1) / image.height;
        image.dispose();
        codec.dispose();
        return fraction;
      });
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
        for (final textScale in [1.0, 1.5]) {
          await tester.binding.setSurfaceSize(size);
          final fixture = _Fixture(
            PlayerState.playing,
            richProgram: true,
            artworkBytes: bytes,
          );
          await fixture.guide.ensureCurrentProgram('channel');
          fixture.player.showNowPlaying();
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: _playerDesktopCanvasBuilder(context, child),
              ),
              home: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          );
          await tester.pumpAndSettle();
          await _settleNowPlayingArtwork(tester);
          final logo = find.byKey(const Key('player-now-playing-logo'));
          expect(logo, findsOneWidget, reason: '$size text$textScale');
          final image = tester.widget<RawImage>(logo);
          expect(image.image, isNotNull);
          final visibleLogo = find
              .ancestor(of: logo, matching: find.byType(ClearLogoImage))
              .first;
          final drawn = _drawnSize(tester, visibleLogo);
          expect(
            drawn.height,
            lessThanOrEqualTo(110 * LineupCanvas.scaleFor(size) + .01),
          );
          expect(
            drawn.height,
            greaterThanOrEqualTo(48 * LineupCanvas.scaleFor(size)),
          );
          expect(drawn.width, greaterThan(0));
          final paintedInkHeight =
              _drawnSize(tester, logo).height * inkFraction!;
          final canvasScale = LineupCanvas.scaleFor(size);
          expect(
            paintedInkHeight,
            inInclusiveRange(48 * canvasScale, 110 * canvasScale),
          );

          expect(
            find.byKey(const Key('player-now-playing-series')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
        }
      }
    },
  );

  testWidgets('expanded proposal keeps metadata, cast and controls reachable', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
      for (final textScale in [1.0, 1.5]) {
        await tester.binding.setSurfaceSize(size);
        final fixture = _Fixture(
          PlayerState.playing,
          richItemOverride: _fixtureItem(
            0,
            rich: true,
            duration: const Duration(hours: 1),
            cast: _fixtureCast,
          ),
          shortPrograms: true,
          dvrControlsEnabled: textScale > 1,
          guideClock: () => DateTime(2026, 1, 15, 12),
          tracks: const [
            PlayerTrack(
              id: 1,
              type: PlayerTrackType.audio,
              language: 'eng',
              selected: true,
            ),
            PlayerTrack(
              id: 2,
              type: PlayerTrackType.subtitle,
              language: 'eng',
              selected: true,
            ),
          ],
        );
        await fixture.guide.ensureCurrentProgram('channel');
        fixture.player.showNowPlaying();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: _playerDesktopCanvasBuilder(context, child),
            ),
            home: PlayerView(
              controller: fixture.player,
              openGuide: () {},
              openMenu: (_, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _settleNowPlayingArtwork(tester);
        expect(
          find.text('S2 E6 · 1h · 2026 · Drama · Adventure'),
          findsOneWidget,
        );
        expect(find.textContaining('Season 2'), findsNothing);
        final logo = find.byKey(const Key('player-now-playing-logo'));
        final canvasScale = LineupCanvas.scaleFor(size);
        expect(
          _drawnSize(
            tester,
            find
                .ancestor(of: logo, matching: find.byType(ClearLogoImage))
                .first,
          ).height,
          lessThanOrEqualTo(110 * canvasScale + .01),
        );
        final summaryFinder = find.byKey(
          const Key('player-now-playing-summary'),
        );
        final summary = tester.widget<Text>(summaryFinder);
        expect(summary.maxLines, 3);
        expect(summary.overflow, TextOverflow.ellipsis);
        expect(
          _drawnSize(tester, summaryFinder).width,
          lessThanOrEqualTo(1040 * canvasScale + .01),
        );
        final castFinder = find.byKey(const Key('player-now-playing-cast'));
        final castLeft = _drawnRect(tester, castFinder).left;
        final roleStyle = tester
            .widget<Text>(
              find.byKey(const ValueKey('player-now-playing-cast-role-0')),
            )
            .style!;
        final roles = LineupTheme.of(tester.element(castFinder));
        expect(roleStyle.color, roles.secondaryText);
        for (var i = 0; i < 4; i++) {
          final nameFinder = find.byKey(
            ValueKey('player-now-playing-cast-name-$i'),
          );
          final roleFinder = find.byKey(
            ValueKey('player-now-playing-cast-role-$i'),
          );
          final name = tester.widget<Text>(nameFinder);
          expect(name.style!.color, roles.primaryText);
          expect(name.maxLines, 2);
          final nameRect = _drawnRect(tester, nameFinder);
          final roleRect = _drawnRect(tester, roleFinder);
          expect(roleRect.left, closeTo(nameRect.left, .01));
          expect(roleRect.top - nameRect.bottom, closeTo(3 * canvasScale, .01));
          if (i == 0) expect(nameRect.left, closeTo(castLeft, .01));
          final roleParagraph = tester.renderObject<RenderParagraph>(
            roleFinder,
          );
          expect(roleParagraph.didExceedMaxLines, isFalse);
        }
        expect(
          find.byKey(const ValueKey('player-now-playing-cast-name-4')),
          findsNothing,
        );
        for (final key in [
          'player-osd-subtitles',
          'player-osd-audio',
          'player-osd-sleep',
        ]) {
          final labelFinder = find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Text),
          );
          final text = tester.widget<Text>(labelFinder);
          expect(text.overflow, isNot(TextOverflow.ellipsis));
          expect(
            tester.renderObject<RenderParagraph>(labelFinder).didExceedMaxLines,
            isFalse,
          );
        }
        final standardActions = [
          find.byKey(const Key('player-osd-subtitles')),
          find.byKey(const Key('player-osd-audio')),
          find.byKey(const Key('player-osd-sleep')),
          find.byKey(const Key('player-app-menu')),
          find.byTooltip('Full screen'),
        ].map((finder) => _drawnRect(tester, finder)).toList();
        for (var index = 0; index < standardActions.length; index++) {
          for (final other in standardActions.skip(index + 1)) {
            expect(standardActions[index].overlaps(other), isFalse);
          }
        }
        final actions = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-action-groups')),
        );
        final close = _drawnRect(
          tester,
          find.byKey(const Key('player-now-playing-collapse')),
        );
        expect(close.right, closeTo(actions.right, .01));
        final closeGlyph = find.descendant(
          of: find.byKey(const Key('player-now-playing-collapse')),
          matching: find.byIcon(Icons.close),
        );
        final fullscreenGlyph = find.byIcon(Icons.fullscreen);
        expect(
          await _paintedIconRight(tester, closeGlyph),
          closeTo(await _paintedIconRight(tester, fullscreenGlyph), .5),
        );

        final next = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-next')),
        );
        expect(next.right, closeTo(actions.right, .01));
        expect(next.top, greaterThanOrEqualTo(actions.bottom));
        expect(tester.takeException(), isNull, reason: '$size text$textScale');
        fixture.player.showOsd();
        await tester.pumpAndSettle();
        for (final key in [
          'player-osd-subtitles',
          'player-osd-audio',
          'player-osd-sleep',
        ]) {
          final labelFinder = find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Text),
          );
          expect(
            tester.renderObject<RenderParagraph>(labelFinder).didExceedMaxLines,
            isFalse,
          );
        }
        final collapsedActions = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-action-groups')),
        );
        final collapsedNext = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-next')),
        );
        expect(collapsedNext.right, closeTo(collapsedActions.right, .01));
        expect(
          collapsedNext.top,
          greaterThanOrEqualTo(collapsedActions.bottom),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      }
    }
  });

  testWidgets('sleep popover is above its real button and remains clickable', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(id: 1, type: PlayerTrackType.subtitle, selected: false),
      ],
    );
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();
    final generation = fixture.player.overlayPresentationGeneration;
    await tester.tap(find.byKey(const Key('player-osd-sleep')));
    await tester.pumpAndSettle();
    expect(fixture.player.overlay, PlayerOverlay.osd);
    expect(fixture.player.sleepPickerOpen, isTrue);
    expect(fixture.player.overlayPresentationGeneration, generation);
    final popup = _drawnRect(
      tester,
      find.byKey(const Key('sleep-timer-picker')),
    );
    final button = _drawnRect(
      tester,
      find.byKey(const Key('player-osd-sleep')),
    );
    expect(popup.bottom, lessThan(button.top));
    expect(popup.right, closeTo(button.right, .1));
    expect(popup.left, greaterThanOrEqualTo(0));
    expect(popup.top, greaterThanOrEqualTo(0));
    await tester.tap(find.byKey(const Key('player-osd-subtitles')));
    await tester.pumpAndSettle();
    expect(fixture.player.overlay, PlayerOverlay.subtitleTracks);
    expect(fixture.player.sleepPickerOpen, isFalse);
    fixture.player.closeOverlay();
    await tester.pumpAndSettle();
    fixture.player.showSleepTimer();
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 minutes'));
    await tester.pumpAndSettle();
    expect(find.text('Sleep 30m', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final scale in [1.0, 1.3]) {
    for (final (control, key) in [
      ('sleep', 'sleep-timer-picker'),
      ('audio', 'player-track-popover'),
      ('subtitles', 'player-track-popover'),
    ]) {
      testWidgets(
        'TV $control picker uses the OSD inset at text scale $scale',
        (tester) async {
          await tester.runAsync(loadPinnedTestFonts);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(1920, 1080);
          addTearDown(tester.view.reset);
          final maxPickerRight = tester.view.physicalSize.width - 96;
          final fixture = _Fixture(PlayerState.playing);
          addTearDown(fixture.dispose);
          expect(await fixture.player.tune('channel'), isTrue);
          fixture.native.emitTracks(const [
            PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
            PlayerTrack(id: 2, type: PlayerTrackType.subtitle, selected: false),
          ]);
          fixture.player.showOsd();
          await tester.pumpWidget(
            MaterialApp(
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(true).formFactor,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: _playerTvCanvasBuilder(context, child),
              ),
              home: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          );
          await tester.pumpAndSettle();

          for (final expanded in [false, true]) {
            if (expanded) {
              fixture.player.showNowPlaying();
              await tester.pumpAndSettle();
              expect(
                find.byKey(const Key('player-now-playing-surface')),
                findsOneWidget,
              );
            }
            final button = find.byKey(Key('player-osd-$control'));
            final popup = find.byKey(Key(key));
            final timing = find.byKey(const Key('player-osd-progress-block'));
            await tester.tap(button);
            void expectPlacement(String phase) {
              final reason = '$control expanded=$expanded $phase';
              expect(popup, findsOneWidget, reason: reason);
              final picker = _drawnRect(tester, popup);
              final progress = _drawnRect(tester, timing);
              expect(picker.height, greaterThan(0), reason: reason);
              expect(
                picker.right,
                lessThanOrEqualTo(maxPickerRight + .1),
                reason: reason,
              );
              expect(
                picker.bottom,
                lessThanOrEqualTo(progress.top),
                reason: reason,
              );
              expect(
                picker.bottom,
                lessThan(_drawnRect(tester, button).top),
                reason: reason,
              );
            }

            await tester.pump();
            // Inspect every frame up to the first one that can paint inside
            // the player. An unanchored picker may be outside its clip.
            final screen = Offset.zero & tester.view.physicalSize;
            var firstVisible = false;
            for (var frame = 0; frame < 8; frame++) {
              if (popup.evaluate().isNotEmpty &&
                  _drawnRect(tester, popup).overlaps(screen)) {
                expectPlacement('first visible frame');
                firstVisible = true;
                break;
              }
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(firstVisible, isTrue, reason: '$control expanded=$expanded');
            await tester.pumpAndSettle();
            expectPlacement('settled');
            final picker = _drawnRect(tester, popup);
            if (control == 'sleep') {
              for (final preset in ['off', '30', '60', '90']) {
                final option = find.byKey(Key('sleep-timer-$preset'));
                expect(option.hitTestable(), findsOneWidget);
                final bounds = _drawnRect(tester, option);
                expect(bounds.top, greaterThanOrEqualTo(picker.top));
                expect(bounds.bottom, lessThanOrEqualTo(picker.bottom));
              }
            }
            fixture.player.closeOverlay();
            fixture.player.showOsd();
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets('TV Sleep uses the measured header and tile width up to 720 px', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    final fixture = _Fixture(PlayerState.playing);
    addTearDown(fixture.dispose);
    fixture.player.showSleepTimer();
    final theme = LineupTheme.forName(
      LineupThemeName.emberSteel,
      formFactor: profileFor(true).formFactor,
    );
    Future<void> show({
      double? headerSize,
      double? tileSize,
      bool wideClose = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.copyWith(
            textButtonTheme: wideClose
                ? TextButtonThemeData(
                    style: theme.textButtonTheme.style!.copyWith(
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 42),
                      ),
                      textStyle: const WidgetStatePropertyAll(
                        TextStyle(fontFamily: 'Ahem', fontSize: 22),
                      ),
                    ),
                  )
                : null,
            textTheme: theme.textTheme.copyWith(
              titleLarge: theme.textTheme.titleLarge!.copyWith(
                fontSize: headerSize,
                fontFamily: wideClose ? 'Ahem' : null,
              ),
            ),
            listTileTheme: theme.listTileTheme.copyWith(
              titleTextStyle: theme.listTileTheme.titleTextStyle!.copyWith(
                fontSize: tileSize,
              ),
            ),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: _playerTvCanvasBuilder(context, child),
          ),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    final picker = find.byKey(const Key('sleep-timer-picker'));
    double width() => _drawnRect(tester, picker).width;
    await show();
    final baseline = width();
    await show(headerSize: 44);
    expect(width(), closeTo(baseline, .01));
    await show(headerSize: 29, wideClose: true);
    final heading = tester.renderObject<RenderParagraph>(
      find.text('Sleep timer', findRichText: true),
    );
    final lines = heading.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: 'Sleep timer'.length),
    );
    expect(lines.map((box) => box.top).toSet(), hasLength(1));
    expect(width(), lessThan(720));

    await show(tileSize: 104);
    expect(width(), closeTo(baseline, .01));
    expect(find.text('Close'), findsOneWidget);
    final lastPreset = find.byKey(const Key('sleep-timer-90'));
    await tester.ensureVisible(lastPreset);
    await tester.pumpAndSettle();
    expect(lastPreset.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'video click closes the sleep picker and restarts the OSD timer',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        overlayTimeout: const Duration(seconds: 1),
      );
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('player-osd-sleep')));
      await tester.pumpAndSettle();
      expect(fixture.player.sleepPickerOpen, isTrue);

      await tester.tapAt(const Offset(8, 8), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(fixture.player.sleepPickerOpen, isFalse);
      await tester.pump(const Duration(milliseconds: 999));
      expect(fixture.player.overlay, PlayerOverlay.osd);
      await tester.pump(const Duration(milliseconds: 1));
      expect(fixture.player.overlay, PlayerOverlay.none);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'pointer activity and timeout changes do not dismiss an open picker',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('player-osd-sleep')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      await tester.sendEventToBinding(
        PointerHoverEvent(position: const Offset(8, 8)),
      );
      fixture.lineup.fixtureActor.publishSettings(
        fixture.lineup.settings.copyWith(osdAutoHideSeconds: 2),
      );
      fixture.lineup.notifyListeners();
      await tester.pump(const Duration(seconds: 3));
      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(fixture.player.sleepPickerOpen, isTrue);

      fixture.player.closeOverlay();
      await tester.pump(const Duration(milliseconds: 1999));
      expect(fixture.player.overlay, PlayerOverlay.osd);
      await tester.pump(const Duration(milliseconds: 1));
      expect(fixture.player.overlay, PlayerOverlay.none);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'native fullscreen changes update OSD icon without another command',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Full screen'), findsOneWidget);
      fixture.native.emitFullscreen(true);
      await tester.pump();
      expect(find.byTooltip('Exit full screen'), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen_exit), findsOneWidget);
      fixture.native.emitFullscreen(false);
      await tester.pump();
      expect(find.byTooltip('Full screen'), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen), findsOneWidget);
      expect(fixture.native.fullscreenValues, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('OSD menu and fullscreen actions close the picker first', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    var menuOpened = false;
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          openGuide: () {},
          openMenu: (_, _) => menuOpened = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final generation = fixture.player.overlayPresentationGeneration;

    await tester.tap(find.byKey(const Key('player-osd-sleep')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('player-app-menu')));
    await tester.pump();
    expect(menuOpened, isTrue);
    expect(fixture.player.overlay, PlayerOverlay.osd);
    expect(fixture.player.sleepPickerOpen, isFalse);
    expect(fixture.player.overlayPresentationGeneration, generation);

    fixture.player.showSleepTimer();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Full screen'));
    await tester.pumpAndSettle();
    expect(fixture.native.fullscreenValues, [true]);
    expect(fixture.player.overlay, PlayerOverlay.osd);
    expect(fixture.player.sleepPickerOpen, isFalse);
    expect(fixture.player.overlayPresentationGeneration, generation);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('sleep picker keeps arrow navigation within its focused rows', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, dvrControlsEnabled: true);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();

    final thirtyMinutes = find.text('30 minutes');
    final oneHour = find.text('1 hour');
    void expectPickerFocus(Finder row) {
      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(fixture.player.sleepPickerOpen, isTrue);
      expect(Focus.of(tester.element(row)).hasPrimaryFocus, isTrue);
    }

    expectPickerFocus(find.text('Off'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expectPickerFocus(thirtyMinutes);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expectPickerFocus(oneHour);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expectPickerFocus(thirtyMinutes);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();
    expect(fixture.player.sleepPickerOpen, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();
    expect(fixture.player.sleepPickerOpen, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final dvrControlsEnabled in [false, true]) {
    testWidgets(
      'sleep picker Space activates a preset without playback commands '
      '(DVR ${dvrControlsEnabled ? 'on' : 'off'})',
      (tester) async {
        final fixture = _Fixture(
          PlayerState.playing,
          dvrControlsEnabled: dvrControlsEnabled,
        );
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        fixture.player.showOsd();
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(fixture.player.sleepDuration, const Duration(minutes: 30));
        expect(fixture.native.transportCommands, 0);
        expect(fixture.player.overlay, PlayerOverlay.osd);
        expect(fixture.player.sleepPickerOpen, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets('OSD Up still opens Mini Guide outside the sleep picker', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();
    final sleepButton = tester.widget<TextButton>(
      find.byKey(const Key('player-osd-sleep')),
    );
    sleepButton.focusNode!.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(fixture.player.overlay, PlayerOverlay.miniGuide);
    expect(fixture.player.sleepPickerOpen, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'keyboard track traversal reveals each focused row below its header',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: [
          for (var index = 0; index < 30; index++)
            PlayerTrack(
              id: index + 1,
              type: PlayerTrackType.audio,
              selected: index == 0,
              title: 'Audio choice ${index + 1}',
            ),
        ],
      );
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('player-osd-audio')));
      await tester.pumpAndSettle();
      final selected = find.byKey(const Key('playback-track-audio-1'));
      final selectedSurface = find.ancestor(
        of: selected,
        matching: find.byType(LineupRowSurface),
      );
      final ring =
          tester
                  .widget<Container>(
                    find
                        .descendant(
                          of: selectedSurface,
                          matching: find.byWidgetPredicate(
                            (w) =>
                                w is Container &&
                                w.foregroundDecoration != null,
                          ),
                        )
                        .first,
                  )
                  .foregroundDecoration!
              as BoxDecoration;
      expect((ring.border! as Border).top.color.a, 0);
      for (var index = 2; index <= 12; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final row = find.byKey(Key('playback-track-audio-$index'));
        expect(Focus.of(tester.element(row)).hasFocus, isTrue);
        final rowSurface = find.ancestor(
          of: row,
          matching: find.byType(LineupRowSurface),
        );
        final keyboardRing =
            tester
                    .widget<Container>(
                      find
                          .descendant(
                            of: rowSurface,
                            matching: find.byWidgetPredicate(
                              (w) =>
                                  w is Container &&
                                  w.foregroundDecoration != null,
                            ),
                          )
                          .first,
                    )
                    .foregroundDecoration!
                as BoxDecoration;
        final roles = LineupTheme.of(tester.element(row));
        final keyboardBorder = keyboardRing.border! as Border;
        expect(keyboardBorder.top.color, roles.focusBorder);
        expect(keyboardBorder.top.width, roles.focusBorderWidth);
        final rect = _drawnRect(tester, row);
        final list = _drawnRect(
          tester,
          find.byKey(const Key('playback-options-list')),
        );
        expect(rect.top, greaterThanOrEqualTo(list.top));
        expect(rect.bottom, lessThanOrEqualTo(list.bottom));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('unsupported macOS backend keeps the Flutter player accessible', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.unsupported);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          focusNode: focus,
          openGuide: () {},
        ),
      ),
    );
    await tester.pump();
    focus.requestFocus();
    await tester.pump();

    expect(find.byType(NativeVideoSurface), findsNothing);
    expect(find.text('Playback unavailable'), findsOneWidget);
    expect(find.text('Playback is unavailable on macOS.'), findsOneWidget);
    expect(focus.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    for (final key in [
      LogicalKeyboardKey.keyF,
      LogicalKeyboardKey.f11,
      LogicalKeyboardKey.keyJ,
      LogicalKeyboardKey.keyK,
      LogicalKeyboardKey.keyL,
      LogicalKeyboardKey.mediaPlayPause,
    ]) {
      await tester.sendKeyEvent(key);
    }
    expect(fixture.native.transportCommands, 0);
    expect(fixture.native.fullscreenValues, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('macOS Command leaves Player keys for the app menu', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          focusNode: focus,
          openGuide: () {},
        ),
      ),
    );
    await tester.pump();
    focus.requestFocus();
    await tester.pump();

    Future<int> fullscreenAfter({required bool command}) async {
      final before = fixture.native.fullscreenValues.length;
      if (command) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      if (command) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      return fixture.native.fullscreenValues.length - before;
    }

    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(await fullscreenAfter(command: true), 0);
      expect(await fullscreenAfter(command: false), 1);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await fullscreenAfter(command: true), 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('Player propagates Ctrl route repeats and keeps local keys', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    final propagated = <KeyEvent>[];
    var guideOpens = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: Focus(
          onKeyEvent: (_, event) {
            if (event.logicalKey == LogicalKeyboardKey.digit1 &&
                (event is KeyDownEvent || event is KeyRepeatEvent)) {
              propagated.add(event);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: PlayerView(
            controller: fixture.player,
            openGuide: () => guideOpens++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await tester.sendKeyDownEvent(modifier);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
    expect(propagated, hasLength(2));
    expect(propagated.first, isA<KeyDownEvent>());
    expect(propagated.last, isA<KeyRepeatEvent>());
    expect(fixture.player.overlay, PlayerOverlay.none);
    for (final modifier in [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
    ]) {
      await tester.sendKeyUpEvent(modifier);
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    expect(fixture.player.overlay, PlayerOverlay.channelNumber);
    expect(fixture.player.enteredChannelNumber, startsWith('1'));
    expect(propagated, hasLength(2));
    fixture.player.closeOverlay();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    expect(fixture.player.overlay, PlayerOverlay.none);
    expect(guideOpens, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    expect(fixture.player.overlay, PlayerOverlay.fullGuide);
    expect(guideOpens, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('edge-triggered player shortcuts ignore repeat events', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyI);
    expect(fixture.player.overlay, PlayerOverlay.nowPlaying);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.f11);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    expect(fixture.native.fullscreenValues, [true]);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
    await tester.pump();
    expect(fixture.player.overlay, PlayerOverlay.osd);
    expect(fixture.player.sleepPickerOpen, isTrue);
    expect(find.byKey(const Key('sleep-timer-picker')), findsOneWidget);

    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f11);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('documented player shortcut aliases reach their public actions', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      dvrControlsEnabled: true,
      tracks: const [
        PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
        PlayerTrack(id: 2, type: PlayerTrackType.subtitle, selected: false),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    for (final key in [
      LogicalKeyboardKey.keyJ,
      LogicalKeyboardKey.keyK,
      LogicalKeyboardKey.keyL,
      LogicalKeyboardKey.mediaPlayPause,
    ]) {
      await tester.sendKeyEvent(key);
    }
    expect(fixture.native.transportCommands, 4);

    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    expect(fixture.native.fullscreenValues, [true]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();
    expect(fixture.player.overlay, PlayerOverlay.osd);
    expect(fixture.player.sleepPickerOpen, isTrue);
    final sleepChoice = find.text('30 minutes');
    await tester.tap(sleepChoice);
    await tester.pump();
    expect(fixture.player.sleepDuration, const Duration(minutes: 30));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(fixture.player.overlay, PlayerOverlay.audioTracks);
    fixture.player.closeOverlay();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    expect(fixture.player.overlay, PlayerOverlay.subtitleTracks);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('classic TV mode hides and ignores DVR transport controls', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('Previous channel'), findsNothing);
    expect(find.byTooltip('Play'), findsNothing);
    expect(find.byTooltip('Next channel'), findsNothing);
    for (final key in [
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.keyJ,
      LogicalKeyboardKey.keyK,
      LogicalKeyboardKey.keyL,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.mediaPlay,
      LogicalKeyboardKey.mediaPause,
      LogicalKeyboardKey.mediaPlayPause,
      LogicalKeyboardKey.mediaStop,
      LogicalKeyboardKey.mediaRewind,
      LogicalKeyboardKey.mediaFastForward,
    ]) {
      await tester.sendKeyEvent(key);
    }
    expect(fixture.native.transportCommands, 0);
    expect(fixture.player.overlay, PlayerOverlay.osd);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('classic TV mode keeps PageUp and PageDown channel surfing', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, channelCount: 2);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(fixture.player.currentChannel?.id, 'channel-1');
    await tester.pump(const Duration(milliseconds: 250));
    expect(fixture.lineup.currentChannelId, 'channel-1');
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    expect(fixture.player.currentChannel?.id, 'channel');
    await tester.pump(const Duration(milliseconds: 250));
    expect(fixture.lineup.currentChannelId, 'channel');
    final afterSurfing = fixture.native.transportCommands;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(fixture.native.transportCommands, afterSurfing);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('media Stop reports failures without an unhandled error', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      dvrControlsEnabled: true,
      failStop: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.mediaStop);
    await tester.pump();

    expect(fixture.player.overlay, PlayerOverlay.error);
    expect(
      fixture.player.error,
      'Playback could not be stopped. Retry or choose another channel.',
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('media Play and Pause route through safe coordinator controls', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      dvrControlsEnabled: true,
      failControls: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    for (final key in [
      LogicalKeyboardKey.mediaPlay,
      LogicalKeyboardKey.mediaPause,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(
        fixture.player.notice,
        'Playback controls are temporarily unavailable. Try again.',
      );
      expect(fixture.player.error, isNull);
      expect(fixture.player.overlay, isNot(PlayerOverlay.error));
      expect(find.byType(NativeVideoSurface), findsOneWidget);
      expect(tester.takeException(), isNull);
      fixture.player.closeOverlay();
    }

    expect(fixture.native.transportCommands, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('numpad Enter commits channel entry', (tester) async {
    final fixture = _Fixture(PlayerState.playing, channelCount: 2);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pump();

    expect(fixture.lineup.currentChannelId, 'channel-1');
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('non-OSD overlays guard transport shortcuts', (tester) async {
    final fixture = _Fixture(PlayerState.playing);
    var guideOpened = false;
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          openGuide: () => guideOpened = true,
        ),
      ),
    );

    for (final key in [
      LogicalKeyboardKey.keyJ,
      LogicalKeyboardKey.keyK,
      LogicalKeyboardKey.mediaPlayPause,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);

    expect(fixture.native.transportCommands, 0);
    expect(guideOpened, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('Mini Guide activates with its supported keyboard selectors', (
    tester,
  ) async {
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.select,
    ]) {
      final fixture = _Fixture(PlayerState.playing, channelCount: 2);
      fixture.player.showMiniGuide();
      fixture.player.moveMiniGuide(1);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(
        fixture.native.loadCalls,
        1,
        reason: '$key tunes the selected Mini Guide channel',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets(
    'track drawers keep Guide shortcuts and errors keep channel recovery',
    (tester) async {
      final errorFixture = _Fixture(
        PlayerState.playing,
        failLoad: true,
        channelCount: 2,
      );
      await errorFixture.player.loadInitialMedia(
        Uri.parse('lineup-test://failure'),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: errorFixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(errorFixture.player.overlay, PlayerOverlay.error);
      final loadsBeforeRecovery = errorFixture.native.loadCalls;

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(errorFixture.native.loadCalls, loadsBeforeRecovery + 1);
      expect(errorFixture.player.overlay, PlayerOverlay.error);

      await tester.pumpWidget(const SizedBox.shrink());
      errorFixture.dispose();

      for (final type in [PlayerTrackType.audio, PlayerTrackType.subtitle]) {
        for (final key in [LogicalKeyboardKey.keyG, LogicalKeyboardKey.f2]) {
          var guideOpened = false;
          final fixture = _Fixture(
            PlayerState.playing,
            tracks: const [
              PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
              PlayerTrack(
                id: 2,
                type: PlayerTrackType.subtitle,
                selected: true,
              ),
            ],
          );
          await tester.pumpWidget(
            MaterialApp(
              builder: _playerTvCanvasBuilder,
              home: PlayerView(
                controller: fixture.player,
                openGuide: () => guideOpened = true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          fixture.player.showTracks(type);
          await tester.pumpAndSettle();

          await tester.sendKeyEvent(key);
          await tester.pump();
          expect(
            guideOpened,
            isTrue,
            reason: '$key opens Guide from ${type.name} drawer',
          );

          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
        }
      }
    },
  );

  testWidgets('Back clears the error overlay before leaving Player', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, failLoad: true);
    addTearDown(fixture.dispose);
    await fixture.player.loadInitialMedia(Uri.parse('lineup-test://failure'));
    var guideOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          openGuide: () => guideOpened = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(guideOpened, isFalse);
    expect(fixture.player.overlay, PlayerOverlay.none);
    expect(find.text("Couldn’t start playback"), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(guideOpened, isTrue);
    expect(fixture.player.overlay, PlayerOverlay.fullGuide);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'network failure after observed playback says Playback stopped even at zero',
    (tester) async {
      final fixture = _Fixture(PlayerState.idle, channelCount: 2);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      expect(await fixture.player.tune('channel'), isTrue);
      fixture.native.emitState(PlayerState.playing, at: Duration.zero);
      await tester.pumpAndSettle();
      expect(fixture.player.hasStartedPlayback, isTrue);

      fixture.native.emitState(
        PlayerState.error,
        at: Duration.zero,
        failureCode: 'network_error',
      );
      await tester.pumpAndSettle();
      expect(
        fixture.player.failureCause,
        PlaybackFailureCause.serverUnreachable,
      );
      expect(find.text('Playback stopped'), findsOneWidget);
      expect(find.text("Couldn’t start playback"), findsNothing);
      expect(find.text("Lineup can’t reach your Plex server."), findsOneWidget);

      expect(await fixture.player.tune('channel-1'), isTrue);
      fixture.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      expect(fixture.player.failureCause, isNull);
      expect(fixture.player.error, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  for (final started in [false, true]) {
    testWidgets(
      'unknown playback failure uses the observed phase (started: $started)',
      (tester) async {
        final fixture = _Fixture(PlayerState.idle);
        addTearDown(fixture.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        expect(await fixture.player.tune('channel'), isTrue);
        if (started) {
          fixture.native.emitState(PlayerState.playing, at: Duration.zero);
          await tester.pumpAndSettle();
        }

        fixture.native.emitState(PlayerState.error, at: Duration.zero);
        await tester.pumpAndSettle();

        expect(fixture.player.failureCause, PlaybackFailureCause.unknown);
        final message = started
            ? 'Playback was interrupted.'
            : 'Playback could not start.';
        expect(fixture.player.error, message);
        expect(find.text(message), findsOneWidget);
        if (started) expect(find.text('Playback stopped'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Guide slot shows typed causes and preserves message-only status',
    (tester) async {
      for (final (cause, message, visible) in [
        (
          PlaybackFailureCause.serverUnreachable,
          'Unused fallback',
          "Lineup can’t reach your Plex server.",
        ),
        (PlaybackFailureCause.unknown, 'Unused fallback', null),
        (
          null,
          'Playback could not be stopped.',
          'Playback could not be stopped.',
        ),
        (
          null,
          'Playback is unavailable on this platform.',
          'Playback is unavailable on this platform.',
        ),
      ]) {
        var retries = 0;
        var advances = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: GuidePlaybackPlaceholder(
              unavailable: true,
              reduceMotion: true,
              message: message,
              failureCause: cause,
              onRetry: () => retries++,
              onNextChannel: () => advances++,
            ),
          ),
        );
        expect(find.text('Playback unavailable'), findsOneWidget);
        if (visible != null) {
          expect(find.text(visible), findsOneWidget);
          expect(find.bySemanticsLabel(visible), findsOneWidget);
        } else {
          expect(find.text(message), findsNothing);
          expect(find.bySemanticsLabel(message), findsNothing);
        }
        await tester.tap(find.text('Retry'));
        await tester.tap(find.text('Next channel'));
        expect(retries, 1);
        expect(advances, 1);
      }
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'Guide failure slot offers Retry and Next channel independently',
    (tester) async {
      var retried = false;
      var advanced = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: GuidePlaybackPlaceholder(
            unavailable: true,
            reduceMotion: true,
            message: "This video’s audio can’t play on this device.",
            onRetry: () => retried = true,
            onNextChannel: () => advanced = true,
          ),
        ),
      );
      expect(
        find.text("This video’s audio can’t play on this device."),
        findsOneWidget,
      );
      final retry = find.text('Retry');
      final next = find.text('Next channel');
      expect(tester.getCenter(next).dy, tester.getCenter(retry).dy);
      await tester.tap(next);
      expect(advanced, isTrue);
      expect(retried, isFalse);
      await tester.tap(retry);
      expect(retried, isTrue);
    },
  );

  testWidgets('channel entry places the digits over the matched identity', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    fixture.player.appendChannelDigit(
      '${fixture.lineup.channels.first.number}',
    );
    await tester.pumpAndSettle();
    final chip = find.byKey(const Key('channel-number-buffer'));
    final digits = find.descendant(
      of: chip,
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && widget.style?.fontSize == 84,
      ),
    );
    final identity = find.descendant(
      of: chip,
      matching: find.byType(ChannelIdentity),
    );
    expect(digits, findsOneWidget);
    expect(tester.widget<ChannelIdentity>(identity).nameStyle?.fontSize, 22);
    expect(
      tester.getCenter(digits).dx,
      closeTo(tester.getCenter(find.byType(PlayerView)).dx, .001),
    );
    expect(
      tester.getBottomLeft(digits).dy,
      lessThanOrEqualTo(tester.getTopLeft(identity).dy),
    );
    expect(
      find.descendant(of: identity, matching: find.text('•')),
      findsNothing,
    );
    fixture.player.closeOverlay();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Guide-sized player surface keeps load failures reachable', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, failLoad: true);
    await fixture.player.loadInitialMedia(Uri.parse('lineup-test://failure'));

    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: SizedBox(
          width: 320,
          height: 180,
          child: PlayerSurface(controller: fixture.player, showErrors: true),
        ),
      ),
    );

    expect(find.text('Playback could not start.'), findsOneWidget);
    expect(find.textContaining('synthetic load failure'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('player errors remain named live regions', (tester) async {
    final fixture = _Fixture(PlayerState.playing, failLoad: true);
    await fixture.player.loadInitialMedia(Uri.parse('lineup-test://failure'));
    expect(fixture.player.error, isNotNull);
    expect(fixture.player.watchingChannelId, isNull);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    final errorSemantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Playback error',
      ),
    );
    expect(errorSemantics.properties.liveRegion, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('preparing remains visible during a pending tune', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.loading, blockLoad: true);
    var disposed = false;
    void disposeFixture() {
      if (disposed) return;
      disposed = true;
      fixture.native.completeLoad();
      fixture.dispose();
    }

    addTearDown(disposeFixture);
    final tuning = fixture.player.tune('channel');
    await tester.pump();
    await fixture.native.loadStarted.future;
    expect(fixture.player.tuning, isTrue);
    expect(fixture.player.watchingChannelId, isNull);

    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerSurface(controller: fixture.player),
      ),
    );

    expect(find.bySemanticsLabel('Preparing playback'), findsOneWidget);

    fixture.native.completeLoad();
    await tuning;
    await tester.pumpWidget(const SizedBox.shrink());
    disposeFixture();
  });

  testWidgets('keyboard routes OSD, mini Guide, and full Guide consistently', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    var guideOpened = false;
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          openGuide: () => guideOpened = true,
        ),
      ),
    );
    await tester.pump();

    expect(find.bySemanticsLabel(RegExp('Playback controls')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(fixture.player.overlay, PlayerOverlay.miniGuide);
    expect(find.byKey(const Key('mini-guide-shelf')), findsOneWidget);

    fixture.player.closeOverlay();
    fixture.player.showOsd();
    await tester.pumpAndSettle();
    final sleepButton = tester.widget<TextButton>(
      find.byKey(const Key('player-osd-sleep')),
    );
    sleepButton.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(fixture.player.overlay, PlayerOverlay.miniGuide);

    fixture.player.closeOverlay();
    fixture.player.showOsd();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.bySemanticsLabel(RegExp('Mini Guide')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    expect(guideOpened, isTrue);

    guideOpened = false;
    fixture.player.closeOverlay();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(guideOpened, isTrue);

    guideOpened = false;
    fixture.player.closeOverlay();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(guideOpened, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('playback errors replace timed overlays and loading states', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.loading, failLoad: true);
    fixture.player.showMiniGuide();
    await fixture.player.loadInitialMedia(Uri.parse('lineup-test://failure'));

    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(fixture.player.overlay, PlayerOverlay.error);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Playback error',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('mini-guide-shelf')), findsNothing);
    expect(find.byKey(const Key('player-osd-surface')), findsNothing);
    expect(find.bySemanticsLabel('Preparing playback'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('core player keyboard controls work while the OSD is visible', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, dvrControlsEnabled: true);
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();

    expect(fixture.native.transportCommands, 2);
    expect(fixture.native.fullscreenValues, [true]);
    expect(fixture.player.overlay, PlayerOverlay.osd);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    expect(fixture.player.overlay, PlayerOverlay.osd);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    expect(fixture.player.overlay, PlayerOverlay.osd);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('player OSD and mini Guide reflow at desktop sizes', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, channelCount: 5);
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in const [
      Size(800, 600),
      Size(LineupLayout.compact - 1, 700),
      Size(LineupLayout.compact, 700),
      Size(1280, 720),
      Size(1600, 900),
      Size(1920, 1080),
      Size(3840, 2160),
      Size(1360, 840),
    ]) {
      await tester.binding.setSurfaceSize(size);
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.bySemanticsLabel(RegExp('Playback controls')),
        findsOneWidget,
      );
      expect(
        _drawnSize(tester, find.byKey(const Key('player-osd-surface'))).width,
        closeTo(size.width, .001),
      );
      final progressLine = _drawnRect(
        tester,
        find.byKey(const Key('player-osd-progress-line')),
      );
      expect(progressLine.left, greaterThan(0), reason: '$size');
      expect(progressLine.right, lessThan(size.width), reason: '$size');
      expect(progressLine.bottom, lessThan(size.height), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
    }

    for (final size in const [
      Size(480, 900),
      Size(800, 600),
      Size(1280, 720),
      Size(1600, 900),
      Size(1920, 1080),
      Size(3840, 2160),
    ]) {
      await tester.binding.setSurfaceSize(size);
      fixture.player.showMiniGuide();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(size),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel(RegExp('Mini Guide')), findsOneWidget);
      expect(
        _drawnSize(tester, find.byKey(const Key('mini-guide-shelf'))).width,
        closeTo(size.width, .001),
      );
      expect(fixture.player.miniGuideChannels, hasLength(5));
      expect(
        find.textContaining('Browse · Enter Tune · Esc Close'),
        findsNothing,
      );
      final shelf = _drawnRect(
        tester,
        find.byKey(const Key('mini-guide-shelf')),
      );
      expect(
        MediaQuery.sizeOf(
          tester.element(find.byKey(const Key('mini-guide-shelf'))),
        ),
        size / LineupCanvas.scaleFor(size),
      );
      for (final channel in fixture.player.miniGuideChannels) {
        final row = _drawnRect(
          tester,
          find.byKey(Key('mini-guide-row-${channel.id}')),
        );
        expect(row.top, greaterThanOrEqualTo(shelf.top), reason: '$size');
        final miniScroll = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byKey(const Key('mini-guide-scroll')),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        if (miniScroll.maxScrollExtent == 0) {
          expect(row.bottom, lessThanOrEqualTo(shelf.bottom), reason: '$size');
        }
        if (LineupLayout.isCompactWidth(
              (size / LineupCanvas.scaleFor(size)).width,
            ) ||
            (size / LineupCanvas.scaleFor(size)).height < 720) {
          expect(
            row.height,
            greaterThan(48 * LineupCanvas.scaleFor(size)),
            reason: '$size',
          );
        } else {
          expect(
            row.height,
            closeTo(84 * LineupCanvas.scaleFor(size), 0.01),
            reason: '$size',
          );
        }
        for (final fact in ['current', 'next']) {
          final factRect = _drawnRect(
            tester,
            find.byKey(Key('mini-guide-$fact-${channel.id}')),
          );
          expect(row.contains(factRect.topLeft), isTrue, reason: '$size');
          expect(row.contains(factRect.bottomRight), isTrue, reason: '$size');
        }
      }
      if (size.height >= 900 && !LineupLayout.isCompactWidth(size.width)) {
        expect(shelf.height, lessThanOrEqualTo(size.height), reason: '$size');
      }
      expect(tester.takeException(), isNull, reason: '$size');
      fixture.player.closeOverlay();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD uses a shallow horizontal widescreen hierarchy', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      shortPrograms: true,
      longNextTitle: true,
      guideClock: () => DateTime(2026, 1, 15, 12),
    );
    expect(await fixture.guide.ensureCurrentProgram('channel'), isNotNull);
    expect(fixture.player.nextProgram, isNotNull);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final size in const [
      Size(800, 600),
      Size(1280, 720),
      Size(1600, 900),
      Size(1920, 1080),
      Size(3840, 2160),
    ]) {
      await tester.binding.setSurfaceSize(size);
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(size),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(fixture.player.nextProgram, isNotNull, reason: '$size');

      final surface = _drawnRect(
        tester,
        find.byKey(const Key('player-osd-surface')),
      );
      expect(surface.width, size.width, reason: '$size');
      if (size.width >= 1200 && size.height >= 640) {
        expect(
          find.byKey(const Key('player-osd-horizontal-layout')),
          findsOneWidget,
        );
        expect(
          surface.height / size.height,
          lessThan(size.height < 900 ? 0.30 : 0.26),
          reason: '$size',
        );
        final timeline = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-progress-block')),
        );
        final controls = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-horizontal-layout')),
        );
        final identity = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-identity')),
        );
        final actions = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-action-groups')),
        );
        expect(identity.left, lessThan(actions.left), reason: '$size');
        expect(
          actions.right,
          lessThanOrEqualTo(surface.right),
          reason: '$size',
        );
        expect(timeline.bottom, lessThan(surface.bottom));
        expect(timeline.top, greaterThan(controls.bottom));
      } else {
        final identity = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-identity')),
        );
        final actions = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-action-groups')),
        );
        expect(identity.bottom, lessThan(actions.top), reason: '$size');
      }
      expect(
        find.byKey(const Key('player-osd-next')),
        findsOneWidget,
        reason: '$size',
      );
      {
        final timing = tester.widget<Text>(
          find.byKey(const Key('player-osd-timing')),
        );
        expect(timing.data, contains('10:00 / 1:00:00'));
        expect(find.text('50m left'), findsOneWidget);
        final next = tester.widget<Text>(
          find.byKey(const Key('player-osd-next')),
        );
        expect(next.data, contains('deliberately long synthetic next program'));
        final localizedStart =
            MaterialLocalizations.of(
              tester.element(find.byKey(const Key('player-osd-surface'))),
            ).formatTimeOfDay(
              TimeOfDay.fromDateTime(
                fixture.player.nextProgram!.scheduled.start.toLocal(),
              ),
              alwaysUse24HourFormat: false,
            );
        expect(next.data, contains('Up next · $localizedStart ·'));
        expect(next.maxLines, 1);
        expect(next.overflow, TextOverflow.ellipsis);
        final timeline = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-progress-block')),
        );
        final nextRect = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-next')),
        );
        expect(
          timeline.inflate(0.1).contains(nextRect.topLeft),
          isTrue,
          reason: '$size',
        );
        expect(
          timeline.inflate(0.1).contains(nextRect.bottomRight),
          isTrue,
          reason: '$size',
        );
      }
      expect(tester.takeException(), isNull, reason: '$size');
    }

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD keeps status facts and unsupported actions disabled', (
    tester,
  ) async {
    for (final state in [PlayerState.loading, PlayerState.unsupported]) {
      final fixture = _Fixture(state, dvrControlsEnabled: true);
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(state),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final status = tester.widget<Text>(
        find.byKey(const Key('player-osd-status')),
      );
      expect(status.data, isNot(contains('Channel')));
      expect(status.data, contains(_statusLabelForTest(state)));
      if (state == PlayerState.unsupported) {
        for (final icon in [
          Icons.skip_previous,
          Icons.play_arrow,
          Icons.skip_next,
          Icons.fullscreen,
        ]) {
          expect(
            tester
                .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
                .onPressed,
            isNull,
          );
        }
      }
      for (final label in [
        'Audio tracks unavailable',
        'Subtitles unavailable',
      ]) {
        expect(materialTooltip(label), findsOneWidget);
        final semantics = tester
            .getSemantics(find.bySemanticsLabel(label))
            .getSemanticsData();
        expect(semantics.flagsCollection.isEnabled, Tristate.isFalse);
        expect(semantics.hasAction(SemanticsAction.tap), isFalse);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  }, semanticsEnabled: true);

  testWidgets(
    'desktop Guide action preserves the title status and timing stack across viewports',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _Fixture(
        PlayerState.paused,
        richProgram: true,
        tracks: const [
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.audio,
            selected: true,
            language: 'en',
            title: 'Synthetic choice 1',
          ),
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.subtitle,
            selected: true,
            language: 'en',
            title: 'Synthetic choice 1',
          ),
        ],
      );
      await fixture.player.tune('channel');
      fixture.native.emitState(PlayerState.paused);
      for (final size in const [
        Size(1280, 720),
        Size(1512, 945),
        Size(1920, 1080),
        Size(2560, 1080),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(
              controller: fixture.player,
              openGuide: () {},
              openMenu: (_, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(clearLogoDecodesSettled);
        await tester.pumpAndSettle();

        final art = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-logo')),
        );
        final status = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-status')),
        );
        final timing = _drawnRect(
          tester,
          find.byKey(const Key('player-osd-timing')),
        );
        final scale = LineupCanvas.scaleFor(size);
        expect(status.top, closeTo(art.bottom + 8 * scale, 1), reason: '$size');
        expect(
          timing.top,
          greaterThanOrEqualTo(status.bottom + 10 * scale),
          reason: '$size',
        );
        expect(timing.left, closeTo(art.left, 1), reason: '$size');
        expect(
          find.byKey(const Key('player-osd-guide')).hitTestable(),
          findsOneWidget,
        );
        expect(find.byTooltip('Full screen').hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'desktop OSD Guide and live channel badge open their destinations',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        channelCount: 3,
        overlayTimeout: const Duration(seconds: 2),
      );
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var guideOpened = false;
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(
            controller: fixture.player,
            openGuide: () => guideOpened = true,
          ),
        ),
      );
      fixture.player.showOsd();
      await tester.pumpAndSettle();

      final guide = find.byKey(const Key('player-osd-guide'));
      final subtitles = find.byKey(const Key('player-osd-subtitles'));
      expect(
        tester.getCenter(guide).dx,
        lessThan(tester.getCenter(subtitles).dx),
      );
      final badge = find.byKey(const Key('player-osd-channel-bug'));
      final identity = find.descendant(
        of: badge,
        matching: find.byType(ChannelIdentity),
      );
      final semantics = tester.getSemantics(
        find.bySemanticsLabel('Channel 7, Channel. Open Mini Guide'),
      );
      expect(semantics.getSemanticsData().flagsCollection.isButton, isTrue);
      expect(
        semantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      final down = find.byTooltip('Channel down');
      final up = find.byTooltip('Channel up');
      expect(down, findsNothing);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer();
      await pointer.moveTo(tester.getCenter(identity));
      await tester.pumpAndSettle();
      final pill = find.byKey(const Key('player-channel-step-pill'));
      final badgeBox = find
          .ancestor(of: identity, matching: find.byType(InkWell))
          .first;
      expect(
        _drawnRect(tester, pill).height,
        closeTo(_drawnRect(tester, badgeBox).height, .1),
      );
      expect(
        _drawnRect(tester, pill).center.dy,
        closeTo(_drawnRect(tester, badgeBox).center.dy, .1),
      );
      fixture.player.closeOverlay();
      await tester.pump();
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      expect(pill, findsNothing);
      await pointer.moveTo(tester.getCenter(identity) + const Offset(1, 0));
      await tester.pumpAndSettle();
      expect(up, findsOneWidget);
      expect(down, findsOneWidget);
      expect(
        Focus.of(
          tester.element(
            find.descendant(
              of: down,
              matching: find.byIcon(Icons.keyboard_arrow_down),
            ),
          ),
        ).canRequestFocus,
        isFalse,
      );
      await tester.tap(down);
      await tester.pumpAndSettle();
      expect(fixture.player.currentChannel?.number, 8);
      await pointer.moveTo(const Offset(15, 15));
      await tester.pumpAndSettle();
      expect(down, findsNothing);

      fixture.player.showOsd();
      await tester.pumpAndSettle();
      await tester.tap(identity);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.miniGuide);

      fixture.player.showOsd();
      await tester.pumpAndSettle();
      // Tab navigation reaches the real badge, without its pointer-only steppers.
      for (
        var i = 0;
        i < 20 && !Focus.of(tester.element(identity)).hasFocus;
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(Focus.of(tester.element(identity)).hasFocus, isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(fixture.player.overlay, PlayerOverlay.osd);
      fixture.player.closeOverlay();
      await tester.pump();
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(identity)).hasFocus, isFalse);
      expect(
        tester.widget<InkWell>(badgeBox).customBorder,
        isA<StadiumBorder>().having(
          (shape) => shape.side.width,
          'resting border width',
          1,
        ),
      );
      for (
        var i = 0;
        i < 20 && !Focus.of(tester.element(identity)).hasFocus;
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.miniGuide);

      fixture.player.showOsd();
      await tester.pumpAndSettle();
      await tester.tap(guide);
      await tester.pumpAndSettle();
      expect(guideOpened, isTrue);
      expect(fixture.player.overlay, PlayerOverlay.fullGuide);
      await pointer.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'desktop program block shows Now Playing through pointer and semantics',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing, richProgram: true);
      expect(await fixture.player.tune('channel'), isTrue);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.bySemanticsLabel('Show program details');
      expect(
        tester
            .getSemantics(action)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      await tester.tap(find.byKey(const Key('player-osd-identity')));
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  testWidgets('OSD uses stateful labeled track and sleep actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'English stereo',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.subtitle,
          selected: false,
          language: 'English',
        ),
      ],
    );
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('Subtitles Off', findRichText: true), findsOneWidget);
    expect(
      find.text('Audio English stereo', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Sleep'), findsOneWidget);
    expect(find.byKey(const Key('player-osd-subtitles')), findsOneWidget);
    expect(find.byKey(const Key('player-osd-audio')), findsOneWidget);
    expect(find.byKey(const Key('player-osd-sleep')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('Player menu supplies its exact button context and focus owner', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    BuildContext? invokerContext;
    FocusNode? invokerFocus;
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          openGuide: () {},
          openMenu: (context, focus) {
            invokerContext = context;
            invokerFocus = focus;
          },
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('player-app-menu')));

    expect(invokerContext, isNotNull);
    expect(invokerFocus?.debugLabel, 'Player Lineup menu');
    expect(
      find.descendant(
        of: find.byWidget(invokerContext!.widget),
        matching: find.byKey(const Key('player-app-menu')),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('Player panels remain unclipped at text scale two', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      channelCount: 5,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'A long descriptive English surround audio track label',
          language: 'English',
          codec: 'eac3',
        ),
      ],
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in const [
      Size(800, 600),
      Size(1280, 720),
      Size(1920, 1080),
      Size(3840, 2160),
    ]) {
      await tester.binding.setSurfaceSize(size);
      for (final (show, overlay) in <(VoidCallback, Finder)>[
        (
          fixture.player.showMiniGuide,
          find.byKey(const Key('mini-guide-shelf')),
        ),
        (
          () => fixture.player.showTracks(PlayerTrackType.audio),
          find.byKey(const Key('player-track-popover')),
        ),
        (
          fixture.player.showSleepTimer,
          find.byKey(const Key('sleep-timer-picker')),
        ),
      ]) {
        fixture.player.closeOverlay();
        show();
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: PlayerView(controller: fixture.player, openGuide: () {}),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));
        expect(overlay, findsOneWidget, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD omits normal-state status and quality telemetry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(
      PlayerState.playing,
      richProgram: true,
      nativeTelemetry: const PlayerTelemetry(
        width: 1920,
        height: 1080,
        videoCodec: 'h264',
      ),
    );
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();

    final status = tester.widget<Text>(
      find.byKey(const Key('player-osd-status')),
    );
    expect(status.data, 'S2 E6 — Program');
    expect(status.data, isNot(contains('Playing')));
    expect(find.text('1080p'), findsNothing);
    expect(find.text('1920×1080'), findsNothing);
    expect(find.text('h264'), findsNothing);

    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();
    final nowPlayingSemantics = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(const Key('player-now-playing-details')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(
      nowPlayingSemantics.properties.label,
      allOf(contains('H.264'), isNot(contains('1920×1080'))),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD rounds positive remaining minutes up', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final (position, duration, expected) in [
      (const Duration(seconds: 1), const Duration(minutes: 1), '1m left'),
      (
        const Duration(milliseconds: 59999),
        const Duration(minutes: 2),
        '2m left',
      ),
      (const Duration(minutes: 1), const Duration(minutes: 1), '0m left'),
      (
        const Duration(minutes: 2),
        const Duration(minutes: 1),
        '01:00 / 01:00 · 0m left',
      ),
      (
        const Duration(seconds: -1),
        const Duration(minutes: 1),
        '00:00 / 01:00 · 1m left',
      ),
      (
        const Duration(minutes: 6),
        const Duration(hours: 2),
        '06:00 / 2:00:00 · 1h 54m left',
      ),
      (const Duration(seconds: 10), Duration.zero, '00:10 / 00:00'),
    ]) {
      final fixture = _Fixture(
        PlayerState.playing,
        nativePosition: position,
        nativeDuration: duration,
      );
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(position),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      expect(
        [
          tester.widget<Text>(find.byKey(const Key('player-osd-timing'))).data,
          if (find
              .byKey(const Key('player-osd-remaining'))
              .evaluate()
              .isNotEmpty)
            tester
                .widget<Text>(find.byKey(const Key('player-osd-remaining')))
                .data,
        ].join(' · '),
        contains(expected),
      );
      if (duration == Duration.zero) {
        expect(find.byKey(const Key('player-osd-remaining')), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(const Key('player-osd-timing'))).data,
          isNot(contains('left')),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets('OSD clamps the seek slider when duration is unknown', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      dvrControlsEnabled: true,
      nativePosition: const Duration(seconds: 10),
      nativeDuration: Duration.zero,
    );
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, inInclusiveRange(slider.min, slider.max));
    expect(slider.value, 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('player-osd-timing'))).data,
      contains('00:10 / 00:00'),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'chosen OSD logo height preserves width and small-window bounds',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final config in [
        (
          window: const Size(1920, 1080),
          maximum: const Size(520, 168),
          minimum: const Size(96, 28),
        ),
        (
          window: const Size(1280, 720),
          maximum: const Size(360, 168),
          minimum: const Size(96, 28),
        ),
        (
          window: const Size(800, 600),
          maximum: const Size(360, 168),
          minimum: const Size(96, 24),
        ),
      ]) {
        await tester.binding.setSurfaceSize(config.window);
        final fixture = _Fixture(PlayerState.playing, richProgram: true);
        await fixture.guide.ensureCurrentProgram('channel');
        fixture.player.showOsd();
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final logo = tester.widget<ClearLogoImage>(
          find.descendant(
            of: find.byKey(const Key('player-osd-identity')),
            matching: find.byType(ClearLogoImage),
          ),
        );
        expect(logo.maximumSize, config.maximum);
        expect(logo.minimumVisibleSize, config.minimum);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      }
    },
  );

  testWidgets('OSD uses official title artwork with a text fallback', (
    tester,
  ) async {
    final logoBytes = File(
      'test/support/now_playing/signal-after-midnight-title.png',
    ).readAsBytesSync();
    final cases = [
      (
        fixture: _Fixture(
          PlayerState.playing,
          richProgram: true,
          artworkBytes: logoBytes,
        ),
        logo: true,
        description: 'loaded logo',
      ),
      (
        fixture: _Fixture(
          PlayerState.playing,
          richProgram: true,
          preferClearLogos: false,
        ),
        logo: false,
        description: 'disabled logos',
      ),
      (
        fixture: _Fixture(
          PlayerState.playing,
          richProgram: true,
          failArtwork: true,
        ),
        logo: false,
        description: 'failed artwork',
      ),
    ];
    for (final item in cases) {
      await item.fixture.guide.ensureCurrentProgram('channel');
      item.fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(item.logo),
          home: PlayerView(controller: item.fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      if (item.logo) {
        // ClearLogoImage decodes its own raster outside the fake test clock;
        // precaching MemoryImage does not wait for that work to finish.
        final elapsed = Stopwatch()..start();
        while (find.byKey(const Key('player-osd-logo')).evaluate().isEmpty &&
            elapsed.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      }
      expect(
        find.byKey(const Key('player-osd-logo')),
        item.logo ? findsOneWidget : findsNothing,
        reason: item.description,
      );
      final titleSemantics = find.bySemanticsLabel('Lineup Stories');
      expect(titleSemantics, findsOneWidget, reason: item.description);
      final titleData = tester
          .getSemantics(
            find.byKey(Key(item.logo ? 'player-osd-logo' : 'player-osd-title')),
          )
          .getSemanticsData();
      expect(titleData.label, 'Lineup Stories', reason: item.description);
      expect(
        titleData.flagsCollection.isImage,
        item.logo,
        reason: item.description,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('player-osd-status'))).data,
        'S2 E6 — Program',
        reason: item.description,
      );
      if (item.logo) {
        expect(find.byKey(const Key('player-osd-title')), findsNothing);
      } else {
        expect(find.byKey(const Key('player-osd-title')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      item.fixture.dispose();
    }
  }, semanticsEnabled: true);

  testWidgets('OSD keeps show identity and compact episode facts', (
    tester,
  ) async {
    final cases = [
      (
        item: _fixtureItem(
          0,
          rich: true,
          title: 'Episode title',
          duration: const Duration(hours: 1),
        ),
        primary: 'Lineup Stories',
        facts: 'S2 E6 — Episode title',
      ),
      (
        item: const ChannelItem(
          id: 'un-numbered-episode',
          title: 'Episode title',
          duration: Duration(hours: 1),
          showTitle: 'Un-numbered Show',
        ),
        primary: 'Un-numbered Show',
        facts: 'Episode title',
      ),
      (
        item: const ChannelItem(
          id: 'season-zero',
          title: 'Special',
          duration: Duration(hours: 1),
          showTitle: 'Zero Show',
          seasonNumber: 0,
        ),
        primary: 'Zero Show',
        facts: 'S0 — Special',
      ),
      (
        item: const ChannelItem(
          id: 'episode-zero',
          title: 'Pilot',
          duration: Duration(hours: 1),
          showTitle: 'Episode Zero Show',
          episodeNumber: 0,
        ),
        primary: 'Episode Zero Show',
        facts: 'E0 — Pilot',
      ),
      (
        item: const ChannelItem(
          id: 'duplicate-title',
          title: 'Same Show',
          duration: Duration(hours: 1),
          showTitle: 'Same Show',
          seasonNumber: 0,
          episodeNumber: 0,
        ),
        primary: 'Same Show',
        facts: 'S0 E0',
      ),
      (
        item: const ChannelItem(
          id: 'movie-with-numbers',
          title: 'Movie',
          duration: Duration(hours: 1),
          seasonNumber: 0,
          episodeNumber: 0,
        ),
        primary: 'Movie',
        facts: 'S0 E0',
      ),
      (
        item: const ChannelItem(
          id: 'movie',
          title: 'Movie',
          duration: Duration(hours: 1),
        ),
        primary: 'Movie',
        facts: null,
      ),
    ];

    for (final itemCase in cases) {
      final fixture = _Fixture(
        PlayerState.playing,
        preferClearLogos: false,
        richItemOverride: itemCase.item,
      );
      await fixture.guide.ensureCurrentProgram('channel');
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(itemCase.item.id),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('player-osd-title'))).data,
        itemCase.primary,
        reason: itemCase.item.id,
      );
      final status = find.byKey(const Key('player-osd-status'));
      if (itemCase.facts == null) {
        expect(status, findsNothing, reason: itemCase.item.id);
      } else {
        expect(tester.widget<Text>(status).data, itemCase.facts);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets('OSD keeps its widescreen hierarchy at DPR2', (tester) async {
    final fixture = _Fixture(PlayerState.playing);
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(3840, 2160);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    fixture.player.showOsd();

    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();

    final surface = _drawnSize(
      tester,
      find.byKey(const Key('player-osd-surface')),
    );
    expect(surface.width, 1920);
    expect(surface.height / 1080, lessThan(0.20));
    final progressLine = _drawnRect(
      tester,
      find.byKey(const Key('player-osd-progress-line')),
    );
    expect(progressLine.left, greaterThan(96));
    expect(progressLine.right, lessThan(1920 - 96));
    expect(progressLine.center.dy, closeTo(1080 - 54, .01));
    expect(
      find.byKey(const Key('player-osd-horizontal-layout')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('DVR seek target stays clear of OSD action buttons', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, dvrControlsEnabled: true);
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      await tester.binding.setSurfaceSize(size);
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          key: ValueKey(size),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      final seekTarget = _drawnRect(
        tester,
        find.byKey(const Key('player-osd-progress-line')),
      );
      final actions = _drawnRect(
        tester,
        find.byKey(const Key('player-osd-action-groups')),
      );
      expect(seekTarget.overlaps(actions), isFalse, reason: '$size');
      expect(
        find.bySemanticsLabel('Playback progress'),
        findsOneWidget,
        reason: '$size',
      );
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await tester.binding.setSurfaceSize(null);
    fixture.player.closeOverlay();
    await tester.pump();
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets('player overlays retain 1280x720 layout at DPR2', (tester) async {
    final fixture = _Fixture(PlayerState.playing);
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(2560, 1440);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    fixture.player.showOsd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      _drawnSize(tester, find.byKey(const Key('player-osd-surface'))).width,
      1280,
    );

    fixture.player.showMiniGuide();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      _drawnSize(tester, find.byKey(const Key('mini-guide-shelf'))).width,
      1280,
    );
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(3840, 2160);
    await tester.pump();
    expect(
      _drawnSize(tester, find.byKey(const Key('mini-guide-shelf'))).width,
      1920,
    );
    expect(
      _drawnSize(tester, find.byKey(const Key('mini-guide-shelf'))).height /
          1080,
      lessThan(0.55),
    );
    for (final channel in fixture.player.miniGuideChannels) {
      expect(
        _drawnSize(
          tester,
          find.byKey(Key('mini-guide-row-${channel.id}')),
        ).height,
        84,
      );
    }
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD and Mini Guide enter and exit from their attached edges', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    fixture.player.showMiniGuide();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final transitions = find.byType(AnimatedSwitcher);
    final switcher = tester.widget<AnimatedSwitcher>(transitions);
    expect(switcher.duration, const Duration(milliseconds: 300));
    expect(switcher.reverseDuration, const Duration(milliseconds: 300));
    expect(
      find.descendant(of: transitions, matching: find.byType(FadeTransition)),
      findsWidgets,
    );
    final miniSlide = tester.widget<SlideTransition>(
      find
          .ancestor(
            of: find.byKey(const Key('mini-guide-shelf')),
            matching: find.byType(SlideTransition),
          )
          .first,
    );
    expect(miniSlide.position.value.dx, 0);
    expect(miniSlide.position.value.dy, lessThan(0));

    await tester.pumpAndSettle();
    fixture.player.closeOverlay();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(miniSlide.position.value.dy, lessThan(0));

    await tester.pumpAndSettle();
    fixture.player.showOsd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final osdSwitcher = tester.widget<AnimatedSwitcher>(transitions);
    expect(osdSwitcher.duration, const Duration(milliseconds: 350));
    expect(osdSwitcher.reverseDuration, const Duration(milliseconds: 350));
    final osdSlide = tester.widget<SlideTransition>(
      find
          .ancestor(
            of: find.byKey(const Key('player-osd-surface')),
            matching: find.byType(SlideTransition),
          )
          .first,
    );
    expect(osdSlide.position.value.dx, 0);
    expect(osdSlide.position.value.dy, greaterThan(0));

    await tester.pumpAndSettle();
    fixture.player.closeOverlay();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(osdSlide.position.value.dy, greaterThan(0));

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'Reduce Motion settles panels in one pump while the channel tag fades',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: _playerTvCanvasBuilder(context, child),
          ),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );

      fixture.player.showOsd();
      await tester.pump();

      final switcher = tester.widget<AnimatedSwitcher>(
        find.byType(AnimatedSwitcher),
      );
      expect(switcher.duration, Duration.zero);
      expect(switcher.reverseDuration, Duration.zero);
      expect(
        find.bySemanticsLabel(RegExp('Playback controls')),
        findsOneWidget,
      );

      final panel = find.byKey(const Key('player-osd-surface'));
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: panel, matching: find.byType(FadeTransition)).first,
      );
      final slide = tester.widget<SlideTransition>(
        find.ancestor(of: panel, matching: find.byType(SlideTransition)).first,
      );
      expect(fade.opacity.value, 1);
      expect(slide.position.value, Offset.zero);

      fixture.player.closeOverlay();
      await tester.pump();
      fixture.player.showMiniGuide();
      await tester.pump();
      expect(switcher.duration, Duration.zero);
      expect(switcher.reverseDuration, Duration.zero);
      expect(find.bySemanticsLabel(RegExp('Mini Guide')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'reopened OSD rejects outgoing focus loss and keeps focused semantics',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        overlayTimeout: const Duration(milliseconds: 100),
      );
      final rootFocus = FocusNode();
      addTearDown(rootFocus.dispose);
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(
            controller: fixture.player,
            focusNode: rootFocus,
            openGuide: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(rootFocus.hasPrimaryFocus, isFalse);

      fixture.player.closeOverlay();
      await tester.pump();
      fixture.player.showOsd();
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      rootFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(
        find.bySemanticsLabel(RegExp('Playback controls')),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Playback progress',
        ),
        findsOneWidget,
      );

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 99));
      expect(fixture.player.overlay, PlayerOverlay.osd);
      await tester.pump(const Duration(milliseconds: 2));
      expect(fixture.player.overlay, PlayerOverlay.none);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  testWidgets('reopened mini Guide rejects outgoing descendant focus loss', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    final rootFocus = FocusNode();
    addTearDown(rootFocus.dispose);
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          focusNode: rootFocus,
          openGuide: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(rootFocus.hasPrimaryFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 9));
    expect(fixture.player.overlay, PlayerOverlay.miniGuide);

    fixture.player.closeOverlay();
    await tester.pump();
    fixture.player.showMiniGuide();
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    rootFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 8));

    expect(fixture.player.overlay, PlayerOverlay.miniGuide);
    expect(find.bySemanticsLabel(RegExp('Mini Guide')), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 7999));
    expect(fixture.player.overlay, PlayerOverlay.miniGuide);
    await tester.pump(const Duration(milliseconds: 2));
    expect(fixture.player.overlay, PlayerOverlay.miniGuide);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final keyboard in [false, true]) {
    testWidgets(
      '${keyboard ? 'keyboard' : 'mouse'} Sleep choice restores appropriate focus and timeout',
      (tester) async {
        final fixture = _Fixture(
          PlayerState.playing,
          overlayTimeout: const Duration(seconds: 1),
        );
        fixture.player.showOsd();
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        if (keyboard) {
          final sleep = find.byKey(const Key('player-osd-sleep'));
          tester.widget<TextButton>(sleep).focusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(
            Focus.of(tester.element(find.text('Off'))).hasPrimaryFocus,
            isTrue,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(fixture.player.sleepPickerOpen, isFalse);
          expect(
            tester.widget<TextButton>(sleep).focusNode!.hasPrimaryFocus,
            isTrue,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        } else {
          await tester.tap(
            find.byKey(const Key('player-osd-sleep')),
            kind: PointerDeviceKind.mouse,
          );
        }
        await tester.pump();
        if (keyboard) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(
            find.text('30 minutes'),
            kind: PointerDeviceKind.mouse,
          );
        }
        await tester.pump();
        expect(fixture.player.sleepDuration, const Duration(minutes: 30));
        await tester.pump(const Duration(seconds: 2));
        expect(
          fixture.player.overlay,
          keyboard ? PlayerOverlay.osd : PlayerOverlay.none,
        );
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          keyboard ? 'Player sleep timer' : 'Player root',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );

    testWidgets(
      '${keyboard ? 'keyboard' : 'mouse'} app menu dismissal restores appropriate Player focus and timeout',
      (tester) async {
        final fixture = _Fixture(
          PlayerState.playing,
          overlayTimeout: const Duration(seconds: 1),
        );
        fixture.lineup.fixtureActor.present(
          LineupPresentation(stage: SetupStage.ready),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: LineupShell(
              player: fixture.native,
              controller: fixture.lineup,
              initialMediaPath: '/synthetic.mp4',
              profile: desktopProfile,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final player = tester
            .widget<PlayerView>(find.byType(PlayerView))
            .controller;
        player.showOsd();
        await tester.pump(const Duration(milliseconds: 400));
        if (keyboard) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          final menu = tester.widget<TextButton>(
            find.byKey(const Key('player-app-menu')),
          );
          menu.focusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(
            find.byKey(const Key('player-app-menu')),
            kind: PointerDeviceKind.mouse,
          );
        }
        await tester.pump();
        expect(find.text('Plex account'), findsOneWidget);
        if (keyboard) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.tapAt(const Offset(5, 5), kind: PointerDeviceKind.mouse);
        }
        await tester.pump();
        expect(find.text('Plex account'), findsNothing);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          keyboard ? 'Player Lineup menu' : 'Player',
        );
        await tester.pump(const Duration(seconds: 5));
        expect(
          player.overlay,
          keyboard ? PlayerOverlay.osd : PlayerOverlay.none,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets('pointer and root focus do not suspend a timed OSD', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      overlayTimeout: const Duration(milliseconds: 100),
    );
    final rootFocus = FocusNode();
    addTearDown(rootFocus.dispose);
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(
          controller: fixture.player,
          focusNode: rootFocus,
          openGuide: () {},
        ),
      ),
    );
    await tester.pump();
    rootFocus.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 101));

    expect(fixture.player.overlay, PlayerOverlay.none);

    fixture.player.showOsd();
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 101));
    expect(fixture.player.overlay, PlayerOverlay.none);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('selected track rows receive initial focus', (tester) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: false),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'Selected audio',
        ),
        PlayerTrack(
          id: 3,
          type: PlayerTrackType.subtitle,
          selected: true,
          title: 'Selected subtitles',
        ),
      ],
    );
    fixture.player.showOsd();
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    expect(
      Focus.of(tester.element(find.text('Selected audio'))).hasFocus,
      isTrue,
    );
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Selected audio'))
          .selected,
      isTrue,
    );

    fixture.player.closeOverlay();
    fixture.player.showTracks(PlayerTrackType.subtitle);
    await tester.pump();
    expect(
      Focus.of(tester.element(find.text('Selected subtitles'))).hasFocus,
      isTrue,
    );
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Selected subtitles'))
          .selected,
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final type in [PlayerTrackType.audio, PlayerTrackType.subtitle]) {
    testWidgets('keyboard track drawer restores its ${type.name} action', (
      tester,
    ) async {
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: const [
          PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
          PlayerTrack(id: 2, type: PlayerTrackType.subtitle, selected: true),
        ],
      );
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();

      final action = find.byKey(
        Key(
          type == PlayerTrackType.audio
              ? 'player-osd-audio'
              : 'player-osd-subtitles',
        ),
      );
      tester.widget<TextButton>(action).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        fixture.player.overlay,
        type == PlayerTrackType.audio
            ? PlayerOverlay.audioTracks
            : PlayerOverlay.subtitleTracks,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(
        tester.widget<TextButton>(action).focusNode!.hasPrimaryFocus,
        isTrue,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });
  }

  testWidgets('track rows distinguish focused and selected presentation', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: false,
          title: 'Stereo',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'Surround',
        ),
      ],
    );
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    final focused = tester.widget<ListTile>(
      find.byKey(const Key('playback-track-audio-1')),
    );
    final selected = tester.widget<ListTile>(
      find.byKey(const Key('playback-track-audio-2')),
    );
    expect(Focus.of(tester.element(find.text('Stereo'))).hasFocus, isTrue);
    expect(focused.selected, isFalse);
    expect(selected.selected, isTrue);
    expect(focused.shape, isNull);
    expect(selected.shape, isNull);
    final focusSurface = tester.widget<Container>(
      find
          .ancestor(
            of: find.byKey(const Key('playback-track-audio-1')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container && widget.foregroundDecoration != null,
            ),
          )
          .first,
    );
    final focusBorder =
        (focusSurface.foregroundDecoration! as BoxDecoration).border! as Border;
    expect(
      focusBorder.top.color,
      LineupTheme.of(tester.element(find.text('Stereo'))).focusBorder,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('playback-track-audio-2')),
        matching: find.byWidgetPredicate(
          (widget) => widget is Icon && widget.icon == Icons.check,
        ),
      ),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(fixture.native.selectedTracks, [(PlayerTrackType.audio, 1)]);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('subtitle Off receives focus only when no track is selected', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(id: 3, type: PlayerTrackType.subtitle, selected: false),
      ],
    );
    fixture.player.showOsd();
    fixture.player.showTracks(PlayerTrackType.subtitle);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    expect(Focus.of(tester.element(find.text('Off'))).hasFocus, isTrue);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, 'Off')).selected,
      isTrue,
    );
    expect(
      tester.getTopLeft(find.text('Off')).dy,
      lessThan(tester.getTopLeft(find.text('Subtitle track 3')).dy),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('track rail normalizes blank titles to language and ID labels', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: '   ',
          language: 'English',
          codec: 'eac3',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: false,
          title: '',
          language: '  ',
          codec: '',
        ),
        PlayerTrack(id: 3, type: PlayerTrackType.audio, selected: false),
        PlayerTrack(
          id: 4,
          type: PlayerTrackType.audio,
          selected: false,
          title: '  Director commentary  ',
          language: 'en',
          codec: 'aac',
        ),
      ],
    );
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('English'), findsOneWidget);
    expect(find.text('Dolby Digital Plus'), findsOneWidget);
    expect(find.text('English · eac3'), findsNothing);
    expect(find.text('Audio track 2', findRichText: true), findsOneWidget);
    expect(find.text('Audio track 3', findRichText: true), findsOneWidget);
    expect(
      find.bySemanticsLabel('Select Audio track: Audio track 2.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Select Audio track: Audio track 3.'),
      findsOneWidget,
    );
    for (final id in [2, 3]) {
      expect(
        tester
            .widget<ListTile>(find.byKey(Key('playback-track-audio-$id')))
            .subtitle,
        isNull,
        reason: 'track $id has no meaningful detail',
      );
    }
    expect(find.text('English · Director commentary'), findsOneWidget);
    expect(find.text('AAC'), findsOneWidget);
    expect(find.text('   '), findsNothing);
    expect(fixture.native.selectedTracks, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets('track rows expose one complete actionable semantics identity', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'Original theatrical mix',
          language: 'en',
          codec: 'aac',
          channelLayout: 'stereo',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: false,
          language: 'es-419',
          codec: 'eac3',
          channelLayout: '5.1',
        ),
      ],
    );
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('English · Original theatrical mix'), findsOneWidget);
    expect(find.text('Stereo · AAC'), findsOneWidget);
    expect(find.text('Spanish'), findsOneWidget);
    expect(
      find.text('Latin America · 5.1 surround · Dolby Digital Plus'),
      findsOneWidget,
    );

    const selectedLabel =
        'Select Audio track: English, Original theatrical mix, Stereo, AAC.';
    const alternateLabel =
        'Select Audio track: Spanish, Latin America, 5.1 surround, '
        'Dolby Digital Plus.';
    final selectedFinder = find.bySemanticsLabel(selectedLabel);
    final alternateFinder = find.bySemanticsLabel(alternateLabel);
    expect(selectedFinder, findsOneWidget);
    expect(alternateFinder, findsOneWidget);
    final selectedSemantics = tester
        .getSemantics(selectedFinder)
        .getSemanticsData();
    expect(selectedSemantics.flagsCollection.isButton, isTrue);
    expect(selectedSemantics.flagsCollection.isSelected, Tristate.isTrue);
    expect(selectedSemantics.hasAction(SemanticsAction.tap), isTrue);
    final alternateSemantics = tester
        .getSemantics(alternateFinder)
        .getSemanticsData();
    expect(alternateSemantics.flagsCollection.isButton, isTrue);
    expect(alternateSemantics.flagsCollection.isSelected, Tristate.isFalse);
    expect(alternateSemantics.hasAction(SemanticsAction.tap), isTrue);
    expect(
      find.bySemanticsLabel('English · Original theatrical mix'),
      findsNothing,
    );
    expect(find.bySemanticsLabel('Selected'), findsNothing);
    expect(find.bySemanticsLabel('Changing track'), findsNothing);
    expect(
      find.bySemanticsLabel(
        'Audio track: English · Original theatrical mix; Stereo; AAC',
      ),
      findsNothing,
    );
    for (final tooltip in [
      'Audio track: English · Original theatrical mix; Stereo; AAC',
      'Audio track: Spanish; Latin America; 5.1 surround; Dolby Digital Plus',
    ]) {
      await _showReachableTooltip(tester, tooltip);
      final reachable = tester.semantics.simulatedAccessibilityTraversal();
      expect(
        reachable.where((node) => node.label == selectedLabel),
        hasLength(1),
      );
      expect(
        reachable.where((node) => node.label == alternateLabel),
        hasLength(1),
      );
      Tooltip.dismissAllToolTips();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets(
    'pending track semantics retain confirmed selection until native update',
    (tester) async {
      const confirmed = PlayerTrack(
        id: 1,
        type: PlayerTrackType.subtitle,
        selected: true,
        title: 'Festival edition',
        language: 'en',
        codec: 'subrip',
        hearingImpaired: true,
      );
      const requested = PlayerTrack(
        id: 2,
        type: PlayerTrackType.subtitle,
        selected: false,
        language: 'en',
        codec: 'hdmv_pgs_subtitle',
        forced: true,
      );
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: const [confirmed, requested],
      );
      fixture.player.showTracks(PlayerTrackType.subtitle);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      const confirmedLabel =
          'Select Subtitle track: English, Festival edition, subtitles for '
          'deaf and hard-of-hearing viewers, SRT (text).';
      const requestedLabel =
          'Select Subtitle track: English, marked as forced, PGS (image).';
      final requestedNode = tester.getSemantics(
        find.bySemanticsLabel(requestedLabel),
      );
      requestedNode.owner!.performAction(requestedNode.id, SemanticsAction.tap);
      await tester.pump();

      expect(fixture.native.selectedTracks, [(PlayerTrackType.subtitle, 2)]);
      final pendingFinder = find.bySemanticsLabel('$requestedLabel Pending.');
      expect(pendingFinder, findsOneWidget);
      final pendingSemantics = tester
          .getSemantics(pendingFinder)
          .getSemanticsData();
      expect(pendingSemantics.flagsCollection.isSelected, Tristate.isFalse);
      expect(pendingSemantics.flagsCollection.isLiveRegion, isFalse);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel(confirmedLabel))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );

      for (final tooltip in [
        'Subtitle track: English · Festival edition; SDH; SRT (text)',
        'Subtitle track: English · Forced; PGS (image)',
      ]) {
        await _showReachableTooltip(tester, tooltip);
        final reachable = tester.semantics.simulatedAccessibilityTraversal();
        final confirmed = reachable.singleWhere(
          (node) => node.label == confirmedLabel,
        );
        final pending = reachable.singleWhere(
          (node) => node.label == '$requestedLabel Pending.',
        );
        expect(
          confirmed.getSemanticsData().flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(
          pending.getSemanticsData().flagsCollection.isSelected,
          Tristate.isFalse,
        );
        expect(
          pending.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        Tooltip.dismissAllToolTips();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }

      final pendingNodeId = tester.getSemantics(pendingFinder).id;
      fixture.lineup.notifyListeners();
      await tester.pump();
      expect(tester.getSemantics(pendingFinder).id, pendingNodeId);
      expect(fixture.native.selectedTracks, [(PlayerTrackType.subtitle, 2)]);

      fixture.native.emitTracks(const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.subtitle,
          selected: false,
          title: 'Festival edition',
          language: 'en',
          codec: 'subrip',
          hearingImpaired: true,
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.subtitle,
          selected: true,
          language: 'en',
          codec: 'hdmv_pgs_subtitle',
          forced: true,
        ),
      ]);
      await tester.pump();
      expect(
        tester
            .getSemantics(find.bySemanticsLabel(requestedLabel))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      expect(find.bySemanticsLabel('$requestedLabel Pending.'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  testWidgets('subtitle Off is one actionable confirmed choice', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 3,
          type: PlayerTrackType.subtitle,
          selected: false,
          title: 'Off',
        ),
      ],
    );
    fixture.player.showTracks(PlayerTrackType.subtitle);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    final offFinder = find.bySemanticsLabel('Select subtitle track: Off.');
    expect(offFinder, findsOneWidget);
    final trackFinder = find.bySemanticsLabel(
      'Select Subtitle track: Off, Track 3.',
    );
    expect(trackFinder, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('playback-track-subtitle-3')),
        matching: find.text('Track 3'),
      ),
      findsOneWidget,
    );
    final off = tester.getSemantics(offFinder);
    final data = off.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isSelected, Tristate.isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    await _showReachableTooltip(tester, 'Off');
    final reachableOff = tester.semantics
        .simulatedAccessibilityTraversal()
        .singleWhere((node) => node.label == 'Select subtitle track: Off.');
    expect(
      reachableOff.getSemanticsData().flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      reachableOff.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );
    off.owner!.performAction(off.id, SemanticsAction.tap);
    await tester.pump();
    expect(fixture.native.selectedTracks, [(PlayerTrackType.subtitle, null)]);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets(
    'subtitle rail preserves Unicode titles, unknown codes, and Off',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: const [
          PlayerTrack(
            id: 7,
            type: PlayerTrackType.subtitle,
            selected: true,
            title: '監督コメンタリー 🎬',
            language: 'ja',
            codec: 'ass',
          ),
          PlayerTrack(
            id: 8,
            type: PlayerTrackType.subtitle,
            selected: false,
            title: '  ',
            language: 'tlh',
            codec: '   ',
          ),
        ],
      );
      fixture.player.showTracks(PlayerTrackType.subtitle);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      expect(find.text('Japanese · 監督コメンタリー 🎬'), findsOneWidget);
      expect(find.text('ASS (styled text)'), findsNothing);
      expect(find.text('Klingon'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(
              find.byKey(const Key('playback-track-subtitle-8')),
            )
            .subtitle,
        isNull,
      );
      expect(find.text('Off'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Off')).dy,
        lessThan(tester.getTopLeft(find.text('Japanese · 監督コメンタリー 🎬')).dy),
      );
      expect(fixture.native.selectedTracks, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('OSD shares the blank-title fallback with compact labels', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 5,
          type: PlayerTrackType.audio,
          selected: true,
          title: '  ',
          language: 'German',
        ),
        PlayerTrack(id: 6, type: PlayerTrackType.subtitle, selected: false),
      ],
    );
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('Audio German', findRichText: true), findsOneWidget);
    expect(find.text('Subtitles Off', findRichText: true), findsOneWidget);
    expect(fixture.native.selectedTracks, isEmpty);

    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pump();
    expect(find.text('German'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('playback-track-audio-5')))
          .subtitle,
      isNull,
    );
    expect(fixture.native.selectedTracks, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD reads fresh selection from a display-equivalent snapshot', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          language: 'en',
          title: 'Original',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: false,
          language: 'en',
          title: 'Restored',
        ),
      ],
    );
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    expect(
      find.text('Audio English · Original', findRichText: true),
      findsOneWidget,
    );
    fixture.native.emitTracks(const [
      PlayerTrack(
        id: 1,
        type: PlayerTrackType.audio,
        selected: false,
        language: 'en',
        title: 'Original',
      ),
      PlayerTrack(
        id: 2,
        type: PlayerTrackType.audio,
        selected: true,
        language: 'en',
        title: 'Restored',
      ),
    ]);
    await tester.pump();
    expect(fixture.player.tracks.singleWhere((track) => track.selected).id, 2);
    await tester.pump();
    expect(
      find.text('Audio English · Restored', findRichText: true),
      findsOneWidget,
    );
    expect(materialTooltip('Audio track: English · Restored'), findsOneWidget);
    expect(fixture.native.selectedTracks, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('OSD keeps the bare category when no track field is meaningful', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 9,
          type: PlayerTrackType.audio,
          selected: true,
          title: ' ',
          language: '',
          codec: '  ',
        ),
      ],
    );
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    expect(find.text('Audio'), findsOneWidget);
    expect(find.textContaining('Audio •'), findsNothing);

    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pump();
    expect(find.text('Audio track 9', findRichText: true), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('playback-track-audio-9')))
          .subtitle,
      isNull,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'OSD keeps compact text and exposes the complete track identity',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: const [
          PlayerTrack(
            id: 4,
            type: PlayerTrackType.audio,
            selected: true,
            title: 'Original theatrical mix',
            language: 'en',
            codec: 'truehd',
            channelLayout: '5.1',
          ),
          PlayerTrack(id: 8, type: PlayerTrackType.subtitle, selected: false),
        ],
      );
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      expect(find.text('Audio English', findRichText: true), findsOneWidget);
      expect(find.textContaining('Dolby TrueHD'), findsNothing);
      const audioDescription =
          'Audio track: English · Original theatrical mix; 5.1 surround; '
          'Dolby TrueHD';
      expect(materialTooltip(audioDescription), findsOneWidget);
      final audioFinder = find.bySemanticsLabel(audioDescription);
      expect(audioFinder, findsOneWidget);
      final audioSemantics = tester
          .getSemantics(audioFinder)
          .getSemanticsData();
      expect(audioSemantics.flagsCollection.isButton, isTrue);
      expect(audioSemantics.flagsCollection.isEnabled, Tristate.isTrue);
      expect(audioSemantics.hasAction(SemanticsAction.tap), isTrue);

      expect(find.text('Subtitles Off', findRichText: true), findsOneWidget);
      expect(materialTooltip('Subtitle tracks: Off'), findsOneWidget);
      final subtitlesSemantics = tester
          .getSemantics(find.bySemanticsLabel('Subtitle tracks: Off'))
          .getSemanticsData();
      expect(subtitlesSemantics.flagsCollection.isEnabled, Tristate.isTrue);
      expect(subtitlesSemantics.hasAction(SemanticsAction.tap), isTrue);

      fixture.native.emitTracks(const [
        PlayerTrack(
          id: 8,
          type: PlayerTrackType.subtitle,
          selected: true,
          title: 'English text',
          language: 'en',
        ),
        PlayerTrack(
          id: 9,
          type: PlayerTrackType.subtitle,
          selected: false,
          title: 'Styled ASS',
          language: 'en',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(
        find.text('Subtitles English text', findRichText: true),
        findsOneWidget,
      );
      expect(materialTooltip('Subtitle track: English text'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  testWidgets('long track labels stay bounded with untruncated semantics', (
    tester,
  ) async {
    const longTitle =
        'A deliberately long synthetic commentary track title that must remain '
        'ellipsized inside the on-screen display and the options rail';
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 11,
          type: PlayerTrackType.audio,
          selected: true,
          title: longTitle,
          language: 'English',
          codec: 'truehd',
        ),
        PlayerTrack(
          id: 12,
          type: PlayerTrackType.audio,
          selected: false,
          title: 'Alternate mix',
          language: 'English',
          codec: 'aac',
        ),
      ],
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(800, 600));
    fixture.player.showOsd();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    // A value that cannot fit on the full-width row leaves the button for its
    // tooltip and spoken label, which are never shortened.
    final audio = find.byKey(const Key('player-osd-audio'));
    expect(
      find.descendant(
        of: audio,
        matching: find.text('Audio', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Tooltip && widget.message!.contains(longTitle),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape(longTitle))),
      findsOneWidget,
    );

    await tester.binding.setSurfaceSize(const Size(3840, 2160));
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        ),
      ),
    );
    await tester.pump();
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpAndSettle();
    expect(find.text('English · $longTitle'), findsOneWidget);
    expect(find.text('Dolby TrueHD'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Select Audio track: English, $longTitle, Dolby TrueHD.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets('displaying track metadata emits no native selection command', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'Stereo',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: false,
          title: 'Surround',
        ),
      ],
    );
    fixture.player.showOsd();
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(fixture.native.selectedTracks, isEmpty);

    await tester.tap(find.text('Surround'));
    await tester.pump();
    await tester.pump();
    expect(fixture.native.selectedTracks, [(PlayerTrackType.audio, 2)]);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'display-only track updates preserve keyed focus and selection identity',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: const [
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.audio,
            selected: true,
            title: 'Original mix',
            language: 'en',
          ),
          PlayerTrack(
            id: 2,
            type: PlayerTrackType.audio,
            selected: false,
            title: 'Alternate mix',
            language: 'en',
          ),
        ],
      );
      fixture.player.showTracks(PlayerTrackType.audio);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('English · Alternate mix'))).hasFocus,
        isTrue,
      );

      fixture.native.emitTracks(const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'Original mix remastered',
          language: 'en',
          codec: 'flac',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: false,
          title: 'Alternate mix restored',
          language: 'en',
          codec: 'aac',
        ),
        PlayerTrack(
          id: 3,
          type: PlayerTrackType.audio,
          selected: false,
          title: 'New peer',
          language: 'fr',
        ),
      ]);
      await tester.pump();

      expect(
        Focus.of(tester.element(find.text('English · Alternate mix restored')))
            .hasFocus,
        isTrue,
      );
      expect(
        tester
            .widget<ListTile>(find.byKey(const Key('playback-track-audio-1')))
            .selected,
        isTrue,
      );
      expect(fixture.native.selectedTracks, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('failed track switch keeps the rail and reports recovery', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      failTrackSelect: true,
      tracks: const [
        PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'Stereo',
        ),
        PlayerTrack(
          id: 2,
          type: PlayerTrackType.audio,
          selected: false,
          title: 'Surround',
        ),
      ],
    );
    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Surround'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Could not change this track. Try again.'),
      findsOneWidget,
    );
    expect(fixture.player.overlay, PlayerOverlay.audioTracks);
    expect(find.byKey(const Key('playback-options-list')), findsOneWidget);
    expect(find.text('Stereo'), findsOneWidget);
    expect(find.text('Surround'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('playback-track-audio-1')))
          .selected,
      isTrue,
    );
    final error = find.text('Could not change this track. Try again.');
    final errorNode = tester.getSemantics(error);
    expect(errorNode.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
    final errorNodeId = errorNode.id;
    fixture.lineup.notifyListeners();
    await tester.pump();
    expect(tester.getSemantics(error).id, errorNodeId);
    expect(fixture.native.selectedTracks, [(PlayerTrackType.audio, 2)]);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets('mini Guide scrolls in short windows', (tester) async {
    final fixture = _Fixture(PlayerState.playing, channelCount: 5);
    await tester.binding.setSurfaceSize(const Size(800, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    final scrollable = find.descendant(
      of: find.byKey(const Key('mini-guide-shelf')),
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();

    expect(
      find.textContaining('Browse · Enter Tune · Esc Close'),
      findsNothing,
    );
    expect(
      _drawnRect(tester, find.byTooltip('Next channel').last).bottom,
      lessThanOrEqualTo(240),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final isTv in [false, true]) {
    testWidgets('playback readers omit hints on ${isTv ? 'TV' : 'desktop'}', (
      tester,
    ) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      if (isTv) {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
      }
      final fixture = _Fixture(
        PlayerState.playing,
        tracks: const [
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.audio,
            selected: true,
            title: 'Original mix',
          ),
        ],
      );
      try {
        fixture.player.showMiniGuide();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(isTv).formFactor,
            ),
            builder: _playerCanvasBuilderFor(isTv),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final hint = find.text(
          isTv
              ? 'Up/Down Browse · Select Tune · Back Close'
              : 'Up / Down · Browse · Enter Tune · Esc Close',
        );
        expect(hint, findsNothing);

        fixture.player.closeOverlay();
        fixture.player.showOsd();
        fixture.player.showTracks(PlayerTrackType.audio);
        await tester.pumpAndSettle();
        final trackHint = find.descendant(
          of: find.byKey(const Key('playback-options-footer')),
          matching: find.text(
            isTv
                ? 'Up/Down Browse · Select Choose · Back Close'
                : 'Up/Down Browse · Enter Select · Esc Close',
          ),
        );
        expect(trackHint, findsNothing);
        fixture.player.closeOverlay();
        fixture.native.emitTracks([
          for (var id = 1; id <= 8; id++)
            PlayerTrack(
              id: id,
              type: PlayerTrackType.audio,
              selected: id == 1,
              title: 'Synthetic track $id',
            ),
        ]);
        await tester.pump();
        fixture.player.showTracks(PlayerTrackType.audio);
        await tester.pumpAndSettle();
        expect(trackHint, findsNothing);
      } finally {
        fixture.dispose();
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    });
  }

  testWidgets('mini Guide wheel changes selection without scrolling', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, channelCount: 7);
    await tester.binding.setSurfaceSize(const Size(800, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    final scrollable = find.descendant(
      of: find.byKey(const Key('mini-guide-scroll')),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    final pixels = position.pixels;
    final selectedIndex = fixture.player.miniGuideChannelIndex;
    final scroll = find.byKey(const Key('mini-guide-scroll'));

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(scroll),
        scrollDelta: const Offset(0, 40),
      ),
    );
    await tester.pump();
    expect(fixture.player.miniGuideChannelIndex, (selectedIndex + 1) % 7);
    expect(position.pixels, pixels);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(scroll),
        scrollDelta: const Offset(0, -40),
      ),
    );
    await tester.pump();
    expect(fixture.player.miniGuideChannelIndex, selectedIndex);
    expect(position.pixels, pixels);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('mini Guide announces unavailable schedules as shown', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, failSchedule: true);
    addTearDown(fixture.dispose);
    fixture.player.showMiniGuide();

    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Schedule unavailable'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Now Schedule unavailable\.')),
      findsOneWidget,
    );
  }, semanticsEnabled: true);

  testWidgets('Now Playing preserves nullable episode facts including zero', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      preferClearLogos: false,
      richItemOverride: const ChannelItem(
        id: 'zero-episode',
        title: 'Zero Episode',
        duration: Duration(hours: 1),
        showTitle: 'Zero Stories',
        episodeNumber: 0,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();

    expect(find.text('E0 · 1h'), findsOneWidget);
    expect(find.textContaining('Season'), findsNothing);
    expect(find.text('Zero Episode'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'Mini Guide single selects, double tunes, and outside dismisses',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = _Fixture(PlayerState.playing, channelCount: 7);
      fixture.player.showMiniGuide();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      final visibleBefore = fixture.player.miniGuideChannels
          .map((channel) => channel.id)
          .toList();
      final target = fixture.player.miniGuideChannels.last;
      final row = find.byKey(Key('mini-guide-row-${target.id}'));

      await tester.tap(row);
      await tester.pump(const Duration(milliseconds: 350));
      expect(fixture.player.miniGuideChannelId, target.id);
      expect(fixture.native.loadCalls, 0);
      expect(
        fixture.player.miniGuideChannels.map((channel) => channel.id),
        visibleBefore,
      );

      await tester.tap(row);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(row);
      await tester.pump();
      await tester.pump();
      expect(fixture.native.loadCalls, greaterThan(0));

      fixture.player.showMiniGuide();
      await tester.pump();
      final commands = fixture.native.transportCommands;
      await tester.tapAt(const Offset(640, 700));
      await tester.pump();
      expect(fixture.player.overlay, PlayerOverlay.none);
      expect(fixture.native.transportCommands, commands);
      await tester.pump(const Duration(milliseconds: 50));

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('playback options keep all 256 native track rows reachable', (
    tester,
  ) async {
    final tracks = List.generate(
      256,
      (index) => PlayerTrack(
        id: index + 1,
        type: PlayerTrackType.audio,
        selected: index == 0,
        title: 'Audio choice ${index + 1}',
      ),
    );
    final fixture = _Fixture(PlayerState.playing, tracks: tracks);
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in const [Size(800, 600), Size(1280, 720)]) {
      await tester.binding.setSurfaceSize(size);
      fixture.player.showOsd();
      fixture.player.showTracks(PlayerTrackType.audio);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      final scrollable = find.descendant(
        of: find.byKey(const Key('playback-options-list')),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      final rail = _drawnRect(
        tester,
        find.byKey(const Key('playback-options-rail')),
      );
      expect(rail.right, size.width);
      expect(rail.height, size.height);
      expect(
        rail.width,
        math.min(size.width * 0.4, 600 * LineupCanvas.scaleFor(size)),
      );
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Audio choice 256', findRichText: true), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size');
    }

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('1280 track pickers keep wrapped rows inside the reading rail', (
    tester,
  ) async {
    const audioTracks = [
      PlayerTrack(
        id: 1,
        type: PlayerTrackType.audio,
        selected: true,
        title: 'Original theatrical mix',
        language: 'en',
        codec: 'truehd',
        channelLayout: '5.1',
      ),
      PlayerTrack(
        id: 2,
        type: PlayerTrackType.audio,
        selected: false,
        title: 'Director commentary',
        language: 'en',
        codec: 'aac',
        channelLayout: 'stereo',
        commentary: true,
      ),
      PlayerTrack(
        id: 3,
        type: PlayerTrackType.audio,
        selected: false,
        language: 'es-419',
        codec: 'eac3',
        channelLayout: '5.1(side)',
      ),
      PlayerTrack(
        id: 4,
        type: PlayerTrackType.audio,
        selected: false,
        title: 'Descriptive restoration',
        language: 'fr',
        codec: 'ac3',
        channelCount: 6,
        channelLayout: 'unknown-layout',
        visualImpaired: true,
      ),
      PlayerTrack(
        id: 5,
        type: PlayerTrackType.audio,
        selected: false,
        title: 'Long shared archival presentation title ending in theatrical',
        language: 'en',
        codec: 'flac',
        channelLayout: 'stereo',
      ),
      PlayerTrack(
        id: 6,
        type: PlayerTrackType.audio,
        selected: false,
        title: 'Long shared archival presentation title ending in commentary',
        language: 'en',
        codec: 'flac',
        channelLayout: 'stereo',
      ),
    ];
    const subtitleTracks = [
      PlayerTrack(
        id: 11,
        type: PlayerTrackType.subtitle,
        selected: true,
        language: 'en',
        codec: 'subrip',
        hearingImpaired: true,
      ),
      PlayerTrack(
        id: 12,
        type: PlayerTrackType.subtitle,
        selected: false,
        language: 'en',
        codec: 'hdmv_pgs_subtitle',
        forced: true,
      ),
      PlayerTrack(
        id: 13,
        type: PlayerTrackType.subtitle,
        selected: false,
        title: 'Festival edition',
        language: 'fr',
        codec: 'ass',
      ),
      PlayerTrack(
        id: 14,
        type: PlayerTrackType.subtitle,
        selected: false,
        language: 'es-419',
        codec: 'subrip',
        external: true,
      ),
      PlayerTrack(
        id: 15,
        type: PlayerTrackType.subtitle,
        selected: false,
        title:
            'Long shared restored subtitle presentation ending in theatrical',
        language: 'en',
        codec: 'subrip',
      ),
      PlayerTrack(
        id: 16,
        type: PlayerTrackType.subtitle,
        selected: false,
        title:
            'Long shared restored subtitle presentation ending in commentary',
        language: 'en',
        codec: 'subrip',
      ),
    ];
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final scenario in [
      (type: PlayerTrackType.audio, tracks: audioTracks),
      (type: PlayerTrackType.subtitle, tracks: subtitleTracks),
    ]) {
      final fixture = _Fixture(PlayerState.playing, tracks: scenario.tracks);
      fixture.player.showTracks(scenario.type);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();

      final rail = _drawnRect(
        tester,
        find.byKey(
          Key(
            scenario.type == PlayerTrackType.audio
                ? 'player-track-popover'
                : 'playback-options-rail',
          ),
        ),
      );
      final list = _drawnRect(
        tester,
        find.byKey(const Key('playback-options-list')),
      );
      expect(find.byKey(const Key('playback-options-footer')), findsNothing);
      expect(rail.inflate(.1).contains(list.topLeft), isTrue);
      expect(rail.inflate(.1).contains(list.bottomRight), isTrue);

      for (var index = 0; index < 5; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final focusedRow = _drawnRect(
        tester,
        find.byKey(
          Key(
            'playback-track-${scenario.type.name}-${scenario.tracks.last.id}',
          ),
        ),
      );
      expect(list.inflate(.1).contains(focusedRow.topLeft), isTrue);
      expect(list.inflate(.1).contains(focusedRow.bottomRight), isTrue);
      final prefix = scenario.type == PlayerTrackType.audio
          ? 'English · Long shared archival presentation title ending in '
          : 'English · Long shared restored subtitle presentation ending in ';
      final theatrical = find.text('${prefix}theatrical');
      final commentary = find.text('${prefix}commentary');
      expect(theatrical, findsOneWidget);
      expect(commentary, findsOneWidget);
      expect(list.contains(_drawnRect(tester, theatrical).center), isTrue);
      expect(list.contains(_drawnRect(tester, commentary).center), isTrue);
      expect(Focus.of(tester.element(commentary)).hasFocus, isTrue);
      expect(tester.takeException(), isNull, reason: '${scenario.type}');

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets('selected subtitle in a long list is focused and visible', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: [
        for (var index = 0; index < 30; index++)
          PlayerTrack(
            id: index,
            type: PlayerTrackType.subtitle,
            selected: index == 24,
            title: index == 24
                ? 'Subtitle track $index'
                : 'Subtitle track $index — Closed captions for deaf and hard '
                      'of hearing viewers with additional descriptions in the '
                      'extended restoration',
            language: 'English',
            codec: 'hdmv_pgs_subtitle',
          ),
      ],
    );
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.player.showTracks(PlayerTrackType.subtitle);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();

    final selected = find.text('English · Subtitle track 24');
    final list = find.byKey(const Key('playback-options-list'));
    expect(Focus.of(tester.element(selected)).hasFocus, isTrue);
    expect(
      _drawnRect(tester, list).contains(tester.getCenter(selected)),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final selectedId in [18, 30]) {
    testWidgets(
      'TV track list aligns the whole row with legible focus (selected: $selectedId)',
      (tester) async {
        final fixture = _Fixture(
          PlayerState.playing,
          tracks: [
            for (var index = 1; index <= 30; index++)
              PlayerTrack(
                id: index,
                type: PlayerTrackType.subtitle,
                selected: index == selectedId,
                title: index == selectedId - 1
                    ? 'Track $selectedId'
                    : index.isEven
                    ? 'Track $index'
                    : 'Track $index · Commentary with captions for deaf and hard '
                          'of hearing viewers in the extended restoration',
                language: 'English',
                codec: index == selectedId ? 'hdmv_pgs_subtitle' : 'subrip',
              ),
          ],
        );
        addTearDown(fixture.dispose);
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final oldStrategy = FocusManager.instance.highlightStrategy;
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        addTearDown(
          () => FocusManager.instance.highlightStrategy = oldStrategy,
        );

        fixture.player.showTracks(PlayerTrackType.subtitle);
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: tvProfile.formFactor,
            ),
            builder: _playerTvCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();

        final list = find.byKey(const Key('playback-options-list'));
        final viewport = tester.getRect(list);
        final selected = find.byKey(Key('playback-track-subtitle-$selectedId'));
        final selectedBounds = tester.getRect(selected);
        final roles = LineupTheme.of(tester.element(list));
        final rowTops = tester
            .renderObjectList<RenderBox>(
              find.descendant(of: list, matching: find.byType(ListTile)),
            )
            .map((row) => row.localToGlobal(Offset.zero).dy);
        expect(rowTops, contains(closeTo(viewport.top, .01)));
        expect(selectedBounds.top, greaterThanOrEqualTo(viewport.top));
        expect(selectedBounds.bottom, lessThanOrEqualTo(viewport.bottom + .01));
        if (selectedId == 18) {
          expect(
            viewport.center.dy,
            closeTo(selectedBounds.center.dy, selectedBounds.height),
          );
        }
        final title = find.descendant(
          of: selected,
          matching: find.text('English · Track $selectedId'),
        );
        final metadata = find.descendant(
          of: selected,
          matching: find.text('PGS (image)'),
        );
        final check = find.descendant(
          of: selected,
          matching: find.byIcon(Icons.check),
        );
        expect(Focus.of(tester.element(title)).hasFocus, isTrue);
        expect(tester.widget<Text>(title).style?.shadows, isEmpty);
        expect(tester.widget<Text>(metadata).style?.shadows, isEmpty);
        expect(tester.widget<Icon>(check).color, roles.onFocus);

        await tester.sendKeyEvent(
          selectedId == 18
              ? LogicalKeyboardKey.arrowDown
              : LogicalKeyboardKey.arrowUp,
        );
        await tester.pumpAndSettle();
        expect(Focus.of(tester.element(title)).hasFocus, isFalse);
        expect(tester.widget<Text>(title).style?.shadows, isNotEmpty);
        expect(tester.widget<Text>(metadata).style?.shadows, isNotEmpty);
        expect(tester.widget<Icon>(check).color, roles.progressFill);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('track panel scales its reading rail and soft fade through 4K', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: [
        const PlayerTrack(
          id: 1,
          type: PlayerTrackType.audio,
          selected: true,
          title: 'A long descriptive English surround audio track label',
          language: 'English',
          codec: 'eac3',
        ),
        for (var id = 2; id <= 7; id++)
          PlayerTrack(id: id, type: PlayerTrackType.audio, selected: false),
      ],
    );
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      tester.view.resetDevicePixelRatio();
    });
    for (final layout in const [
      (
        viewport: Size(800, 600),
        dpr: 1.0,
        width: 320.0,
        fade: 44.0,
        scale: 1.0,
      ),
      (
        viewport: Size(1280, 720),
        dpr: 1.0,
        width: 480.0,
        fade: 44.0,
        scale: 1.0,
      ),
      (
        viewport: Size(1920, 1080),
        dpr: 1.25,
        width: 600.0,
        fade: 55.0,
        scale: 1.0,
      ),
      (
        viewport: Size(1360, 840),
        dpr: 1.0,
        width: 480.0,
        fade: 44.0,
        scale: 1.0,
      ),
      (
        viewport: Size(1600, 900),
        dpr: 1.0,
        width: 500.0,
        fade: 55 * 5 / 6,
        scale: 1.0,
      ),
      (
        viewport: Size(2560, 1440),
        dpr: 1.5,
        width: 800.0,
        fade: 55 * 4 / 3,
        scale: 4 / 3,
      ),
      (
        viewport: Size(3840, 2160),
        dpr: 2.0,
        width: 1200.0,
        fade: 110.0,
        scale: 2.0,
      ),
    ]) {
      await tester.binding.setSurfaceSize(layout.viewport);
      tester.view.devicePixelRatio = layout.dpr;
      fixture.player.showOsd();
      fixture.player.showTracks(PlayerTrackType.audio);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                devicePixelRatio: layout.dpr,
                textScaler: const TextScaler.linear(2),
              ),
              child: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rail = _drawnRect(
        tester,
        find.byKey(const Key('playback-options-rail')),
      );
      final expectedRail = Rect.fromLTWH(
        layout.viewport.width - layout.width,
        0,
        layout.width,
        layout.viewport.height,
      );
      expect(rail.left, closeTo(expectedRail.left, .001));
      expect(rail.top, closeTo(expectedRail.top, .001));
      expect(rail.width, closeTo(expectedRail.width, .001));
      expect(rail.height, closeTo(expectedRail.height, .001));
      final fade = _drawnRect(
        tester,
        find.byKey(const Key('playback-options-fade')),
      );
      expect(fade.right, layout.viewport.width);
      expect(fade.left, closeTo(rail.left - layout.fade, 0.01));
      final decoration =
          tester
                  .widget<Container>(
                    find.byKey(const Key('playback-options-fade')),
                  )
                  .decoration!
              as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.stops![1], closeTo(layout.fade / fade.width, .001));
      expect(gradient.stops![2], gradient.stops![1]);
      expect(gradient.colors.first.a, 0);
      expect(gradient.colors.last.a, closeTo(0.78, 0.01));
      expect(find.text('Audio'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(find.text('PLAYBACK OPTIONS'), findsNothing);
      expect(
        materialTooltip(
          'Audio track: English · '
          'A long descriptive English surround audio track label; '
          'Dolby Digital Plus',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .getSemantics(
              find.text(
                'English · A long descriptive English surround audio track label',
              ),
            )
            .label,
        contains('A long descriptive English surround audio track label'),
      );
      expect(
        tester
            .widget<Text>(
              find.text(
                'English · A long descriptive English surround audio track label',
              ),
            )
            .style
            ?.fontSize,
        closeTo(23, 0.01),
      );
      final label = _drawnRect(
        tester,
        find.text(
          'English · A long descriptive English surround audio track label',
        ),
      );
      expect(rail.overlaps(label), isTrue);
      expect(
        _drawnRect(
          tester,
          find.byKey(const Key('playback-options-list')),
        ).contains(label.center),
        isTrue,
      );
      expect(
        Focus.of(
          tester.element(
            find.text(
              'English · A long descriptive English surround audio track label',
            ),
          ),
        ).hasFocus,
        isTrue,
      );
      expect(tester.takeException(), isNull, reason: '${layout.viewport}');
    }

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
    semantics.dispose();
  });

  testWidgets('track rails enter from the right and exit in 300ms', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: [
        const PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
        for (var id = 2; id <= 7; id++)
          PlayerTrack(id: id, type: PlayerTrackType.audio, selected: false),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pump();
    var switcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher),
    );
    expect(switcher.duration, const Duration(milliseconds: 300));
    expect(switcher.reverseDuration, const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 150));
    var positions = tester
        .widgetList<SlideTransition>(
          find.ancestor(
            of: find.byKey(const Key('playback-options-rail')),
            matching: find.byType(SlideTransition),
          ),
        )
        .map((slide) => slide.position.value);
    expect(positions.any((position) => position.dx > 0), isTrue);
    expect(positions.every((position) => position.dy == 0), isTrue);

    await tester.pumpAndSettle();
    fixture.player.closeOverlay();
    final generation = fixture.player.overlayPresentationGeneration;
    await tester.pump();
    switcher = tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
    expect(switcher.duration, const Duration(milliseconds: 300));
    final close = find.descendant(
      of: find.byKey(const Key('playback-options-rail')),
      matching: find.text('Close'),
    );
    await tester.tapAt(tester.getCenter(close));
    await tester.pump();
    expect(fixture.player.overlay, PlayerOverlay.osd);
    expect(fixture.player.overlayPresentationGeneration, generation);
    expect(fixture.native.selectedTracks, isEmpty);

    await tester.pump(const Duration(milliseconds: 150));
    positions = tester
        .widgetList<SlideTransition>(
          find.ancestor(
            of: find.byKey(const Key('playback-options-rail')),
            matching: find.byType(SlideTransition),
          ),
        )
        .map((slide) => slide.position.value);
    expect(positions.any((position) => position.dx > 0), isTrue);
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final handheld in [false, true]) {
    testWidgets(
      'retiring track row passes taps to ${handheld ? 'handheld' : 'desktop'} video',
      (tester) async {
        final fixture = _Fixture(
          PlayerState.playing,
          tracks: [
            // Short lists use a desktop popover with no retiring rail.
            for (var id = 1; id <= 7; id++)
              PlayerTrack(
                id: id,
                type: PlayerTrackType.audio,
                selected: id == 2,
              ),
          ],
        );
        await tester.binding.setSurfaceSize(const Size(960, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        if (handheld) {
          await _pumpHandheldPlayer(tester, fixture);
        } else {
          await tester.pumpWidget(
            MaterialApp(
              builder: _playerDesktopCanvasBuilder,
              home: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          );
        }
        fixture.player.showTracks(PlayerTrackType.audio);
        await tester.pumpAndSettle();
        fixture.player.closeOverlay();
        final generation = fixture.player.overlayPresentationGeneration;
        await tester.pump();
        await tester.tapAt(
          tester.getCenter(find.byKey(const Key('playback-track-audio-1'))),
        );
        await tester.pumpAndSettle();
        expect(fixture.native.selectedTracks, isEmpty);
        expect(
          fixture.player.overlay,
          handheld ? PlayerOverlay.none : PlayerOverlay.osd,
        );
        if (!handheld) {
          expect(fixture.player.overlayPresentationGeneration, generation);
        }

        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets('Reduce Motion settles track rails in one pump', (tester) async {
    final fixture = _Fixture(
      PlayerState.playing,
      tracks: [
        const PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
        for (var id = 2; id <= 7; id++)
          PlayerTrack(id: id, type: PlayerTrackType.audio, selected: false),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: _playerDesktopCanvasBuilder(context, child),
        ),
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    fixture.player.showTracks(PlayerTrackType.audio);
    await tester.pump();
    final switcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher),
    );
    expect(switcher.duration, Duration.zero);
    expect(switcher.reverseDuration, Duration.zero);
    expect(find.byKey(const Key('playback-options-rail')), findsOneWidget);
    final slides = tester.widgetList<SlideTransition>(
      find.ancestor(
        of: find.byKey(const Key('playback-options-rail')),
        matching: find.byType(SlideTransition),
      ),
    );
    expect(slides, isNotEmpty);
    expect(
      slides.every((slide) => slide.position.value == Offset.zero),
      isTrue,
    );

    fixture.player.closeOverlay();
    await tester.pump();
    expect(find.byKey(const Key('playback-options-rail')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  for (final (type, choices, isTv) in [
    (PlayerTrackType.audio, 6, false),
    (PlayerTrackType.audio, 7, false),
    (PlayerTrackType.subtitle, 6, true),
    (PlayerTrackType.subtitle, 7, true),
  ]) {
    testWidgets(
      '${type.name} uses the right picker for $choices choices on ${isTv ? 'TV' : 'desktop'}',
      (tester) async {
        final count = choices - (type == PlayerTrackType.subtitle ? 1 : 0);
        final fixture = _Fixture(
          PlayerState.playing,
          tracks: [
            for (var id = 1; id <= count; id++)
              PlayerTrack(id: id, type: type, selected: id == 2),
          ],
        );
        final size = isTv ? const Size(1920, 1080) : const Size(1280, 720);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        fixture.player.showOsd();
        final material = MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(isTv).formFactor,
          ),
          builder: _playerCanvasBuilderFor(isTv),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        );
        await tester.pumpWidget(material);
        await tester.pumpAndSettle();
        final control = find.byKey(
          Key(
            type == PlayerTrackType.subtitle
                ? 'player-osd-subtitles'
                : 'player-osd-audio',
          ),
        );
        final controlRect = _drawnRect(tester, control);
        if (isTv) {
          tester.widget<TextButton>(control).focusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          await tester.tap(control);
        }
        await tester.pumpAndSettle();
        final short = choices <= 6;
        final popup = find.byKey(const Key('player-track-popover'));
        final rail = find.byKey(const Key('playback-options-rail'));
        expect(popup, short ? findsOneWidget : findsNothing);
        expect(rail, short ? findsNothing : findsOneWidget);
        if (short) {
          final rect = _drawnRect(tester, popup);
          expect(rect.right, closeTo(controlRect.right, 1));
          expect(rect.bottom, lessThan(controlRect.top));
        }
        final selected = find.byKey(Key('playback-track-${type.name}-2'));
        expect(
          Focus.of(
            tester.element(
              find
                  .descendant(of: selected, matching: find.byType(InkWell))
                  .first,
            ),
          ).hasFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(fixture.player.overlay, PlayerOverlay.osd);
        if (isTv) {
          expect(
            tester.widget<TextButton>(control).focusNode!.hasPrimaryFocus,
            isTrue,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets(
    'desktop track picker fits choices, keeps its mode and restores keyboard focus',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const words =
          'Restored broadcast with descriptive commentary for the original international cut';
      final singleWord = List.filled(16, 'unbroken').join();

      List<PlayerTrack> tracks(int count) => [
        for (var id = 1; id <= count; id++)
          PlayerTrack(
            id: id,
            type: PlayerTrackType.audio,
            selected: id == 1,
            title: switch (id) {
              1 => words,
              2 => singleWord,
              _ => null,
            },
          ),
      ];
      final fixture = _Fixture(PlayerState.playing, tracks: tracks(2));
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final anchor = find.byKey(const Key('player-osd-audio'));
      final button = tester.widget<TextButton>(anchor).focusNode!;
      button.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final popup = find.byKey(const Key('player-track-popover'));
      final panel = find.byKey(const Key('playback-options-rail'));
      expect(tester.getSize(popup).width, greaterThan(354));
      expect(_drawnRect(tester, popup).width, closeTo(1280 * .4, 1));
      expect(find.byKey(const Key('playback-options-footer')), findsNothing);
      final word = find.text(words);
      final paragraph = tester.renderObject<RenderParagraph>(word);
      final first = words.indexOf('international');
      final wordBoxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: first,
          extentOffset: first + 'international'.length,
        ),
      );
      expect(wordBoxes, hasLength(1));
      final oversized = find.descendant(
        of: find.byKey(const Key('playback-track-audio-2')),
        matching: find.byType(Text),
      );
      expect(tester.widget<Text>(oversized).data, endsWith('…'));
      expect(TooltipVisibility.of(tester.element(anchor)), isFalse);

      fixture.native.emitTracks(tracks(9));
      await tester.pumpAndSettle();
      expect(popup, findsOneWidget);
      expect(panel, findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(button.hasPrimaryFocus, isTrue);
      expect(TooltipVisibility.of(tester.element(anchor)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      fixture.native.emitTracks(tracks(2));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(popup, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('audio requires a track and empty subtitles explains Off', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(fixture.player.overlay, PlayerOverlay.none);

    fixture.player.showOsd();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    expect(fixture.player.overlay, PlayerOverlay.subtitleTracks);
    expect(find.byKey(const Key('player-track-popover')), findsOneWidget);
    expect(find.text('No subtitle tracks available'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'focused horizontal Mini Guide scrolls only titles with fitting words',
    (tester) async {
      const oneWord = 'ExtraordinarilyLongUnbrokenChannelName';
      const manyWords =
          'Independent Productions From Across the World and Beyond';
      final fixture = _Fixture(PlayerState.playing, channelCount: 2);
      addTearDown(fixture.dispose);
      fixture.lineup.fixtureActor.replaceChannels([
        fixture.lineup.channels.first.copyWith(name: oneWord),
        fixture.lineup.channels.last.copyWith(name: manyWords),
      ]);
      tester.view
        ..physicalSize = const Size(1280, 720)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      fixture.player.showMiniGuide();
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      Future<void> waitForTicker() async {
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pump(const Duration(milliseconds: 150));
      }

      final overwide = find.text(oneWord);
      expect(fixture.player.miniGuideChannelId, 'channel');
      await waitForTicker();
      expect(tester.widget<Text>(overwide).overflow, TextOverflow.ellipsis);
      expect(tester.widget<Text>(overwide).maxLines, 1);
      expect(
        tester.renderObject<RenderParagraph>(overwide).didExceedMaxLines,
        isTrue,
      );

      fixture.player.focusMiniGuideChannel('channel-1');
      await tester.pump();
      expect(
        tester.widget<Text>(find.text(manyWords)).overflow,
        TextOverflow.ellipsis,
      );
      await waitForTicker();
      expect(
        tester.widget<Text>(find.text(manyWords)).overflow,
        TextOverflow.clip,
      );
    },
  );

  testWidgets(
    'Mini Guide separates episode titles and keyboard focus from Watching',
    (tester) async {
      DateTime clock() => DateTime(2026, 1, 15, 3, 45);
      final fixture = _Fixture(
        PlayerState.playing,
        channelCount: 2,
        shortPrograms: true,
        guideClock: clock,
        playerClock: clock,
        richItemOverride: const ChannelItem(
          id: 'episode',
          title: 'The Lost Frequency',
          showTitle: 'Signal Station',
          duration: Duration(hours: 1),
        ),
      );
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      expect(await fixture.player.tune('channel'), isTrue);
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      fixture.player.showMiniGuide();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      Finder row(String id) => find.byKey(Key('mini-guide-row-$id'));
      Finder inRow(String id, Finder child) =>
          find.descendant(of: row(id), matching: child);
      expect(inRow('channel', find.text('Signal Station')), findsOneWidget);
      expect(inRow('channel', find.text('The Lost Frequency')), findsOneWidget);
      expect(inRow('channel', find.text(' · 3:15–4:15 AM')), findsOneWidget);
      expect(inRow('channel-1', find.text('Program 1')), findsOneWidget);
      expect(inRow('channel-1', find.text('3:15–4:15 AM')), findsOneWidget);
      expect(inRow('channel', find.text('Watching')), findsOneWidget);
      expect(inRow('channel-1', find.text('Watching')), findsNothing);

      LineupRowSurface surface(String id) => tester.widget(
        find
            .ancestor(of: row(id), matching: find.byType(LineupRowSurface))
            .first,
      );
      expect(surface('channel').selected, isTrue);
      expect(surface('channel').focused, isFalse);
      expect(surface('channel-1').selected, isFalse);
      expect(surface('channel-1').focused, isTrue);
      final roles = LineupTheme.of(tester.element(row('channel-1')));
      expect(
        find.ancestor(
          of: row('channel-1'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                (widget.foregroundDecoration as BoxDecoration?)?.border ==
                    Border.all(
                      color: roles.focusBorder,
                      width: roles.focusBorderWidth,
                    ),
          ),
        ),
        findsOneWidget,
      );
      final announcement = tester
          .widget<Semantics>(row('channel'))
          .properties
          .label!;
      expect(announcement, contains('The Lost Frequency · 3:15–4:15 AM'));
      await tester.tap(row('channel-1'));
      await tester.pumpAndSettle();
      expect(fixture.player.miniGuideChannelId, 'channel-1');
      expect(surface('channel-1').selected, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('one-line program slots show the series and announce both', (
    tester,
  ) async {
    DateTime clock() => DateTime(2026, 1, 15, 3, 45);
    final fixture = _Fixture(
      PlayerState.playing,
      shortPrograms: true,
      richProgram: true,
      guideClock: clock,
      playerClock: clock,
    );
    addTearDown(fixture.dispose);
    await fixture.guide.ensureCurrentProgram('channel');
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    fixture.player.showOsd();
    await tester.pumpAndSettle();
    final next = tester.widget<Text>(find.byKey(const Key('player-osd-next')));
    expect(next.data, 'Up next · 4:15 AM · Lineup Stories');
    expect(
      next.semanticsLabel,
      'Up next · 4:15 AM · Lineup Stories, Replacement Program',
    );

    fixture.player.appendChannelDigit('7');
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('channel-number-program'))).data,
      'Lineup Stories · 30m left',
    );
    expect(
      find.bySemanticsLabel(
        'Channel 7, Channel. Lineup Stories, Program · 30m left',
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Mini Guide shortens a long episode name, never the time', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 15, 3, 45);
    DateTime clock() => now;
    const name =
        'An episode name long enough to overrun either program column '
        'of the Mini Guide at any supported width or text size';
    final fixture = _Fixture(
      PlayerState.playing,
      shortPrograms: true,
      guideClock: clock,
      playerClock: clock,
      richItemOverride: const ChannelItem(
        id: 'episode',
        title: name,
        showTitle: 'Signal Station',
        duration: Duration(hours: 1),
      ),
    );
    addTearDown(fixture.dispose);
    fixture.player.showMiniGuide();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await fixture.guide.ensureCurrentProgram('channel');
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pumpAndSettle();
    bool cut(String text) {
      final rich = find.descendant(
        of: find.text(text),
        matching: find.byType(RichText),
      );
      return tester.renderObject<RenderParagraph>(rich).didExceedMaxLines;
    }

    expect(cut(name), isTrue);
    expect(cut(' · 3:15–4:15 AM'), isFalse);

    // An hour later the film is on and the episode is next.
    now = DateTime(2026, 1, 15, 4, 45);
    fixture.lineup.notifyListeners();
    fixture.player.closeOverlay();
    await tester.pumpAndSettle();
    fixture.player.showMiniGuide();
    await tester.pumpAndSettle();
    expect(find.text('4:15–5:15 AM'), findsOneWidget);
    expect(cut(name), isTrue);
    expect(cut(' · 5:15–6:15 AM'), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final theme in [LineupThemeName.emberSteel, LineupThemeName.directv]) {
    testWidgets('TV filled focus paints crisp dark ink: ${theme.name}', (
      tester,
    ) async {
      final fixture = _Fixture(PlayerState.playing, channelCount: 2);
      addTearDown(fixture.dispose);
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await fixture.player.tune('channel');
      fixture.player.setSleepTimer(const Duration(minutes: 30));
      fixture.player.showOsd();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(theme, formFactor: tvProfile.formFactor),
          builder: _playerTvCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final roles = LineupTheme.of(tester.element(find.byType(PlayerView)));

      // Every painted run in the action: icon glyph, label and value.
      Iterable<TextStyle> runs(Finder action) sync* {
        for (final rich in tester.widgetList<RichText>(
          find.descendant(of: action, matching: find.byType(RichText)),
        )) {
          final styles = <TextStyle>[];
          void visit(InlineSpan span, TextStyle inherited) {
            final style = inherited.merge(span.style);
            if (span is! TextSpan) return;
            if (span.text != null) styles.add(style);
            for (final child in span.children ?? const <InlineSpan>[]) {
              visit(child, style);
            }
          }

          visit(rich.text, const TextStyle());
          yield* styles;
        }
      }

      final sleep = find.byKey(const Key('player-osd-sleep'));
      Color surface() => tester
          .widget<Material>(
            find.descendant(of: sleep, matching: find.byType(Material)).first,
          )
          .color!;
      expect(runs(sleep), hasLength(3));
      expect(
        runs(sleep).where((run) => run.shadows?.isNotEmpty == true),
        hasLength(2),
        reason: 'Unfocused label and value keep the shadow over video.',
      );
      tester.widget<TextButton>(sleep).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      expect(surface(), roles.focusedSurface);
      for (final run in runs(sleep)) {
        expect(run.shadows ?? const [], isEmpty);
        expect(_contrast(run.color!, surface()), greaterThanOrEqualTo(4.5));
      }

      fixture.player.showSleepTimer();
      await tester.pumpAndSettle();
      final check = find.descendant(
        of: find.byKey(const Key('sleep-timer-30')),
        matching: find.byIcon(Icons.check),
      );
      expect(
        _contrast(runs(check).single.color!, roles.focusedSurface),
        greaterThanOrEqualTo(4.5),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(runs(check).single.color, roles.progressFill);
      expect(
        _contrast(
          roles.progressFill,
          Color.alphaBlend(roles.selectedSurface, roles.deepBackground),
        ),
        greaterThanOrEqualTo(3),
      );

      fixture.player.showMiniGuide();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final focusedId = fixture.player.miniGuideChannelId!;
      LinearProgressIndicator progress(String id) => tester.widget(
        find.descendant(
          of: find.byKey(Key('mini-guide-row-$id')),
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      final filled = progress(focusedId);
      final track = Color.alphaBlend(
        filled.backgroundColor!,
        roles.focusedSurface,
      );
      expect(
        _contrast(filled.color!, roles.focusedSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(_contrast(track, roles.focusedSurface), greaterThanOrEqualTo(3));
      expect(_contrast(filled.color!, track), greaterThanOrEqualTo(3));
      final resting = progress(
        focusedId == 'channel' ? 'channel-1' : 'channel',
      );
      expect(resting.color, roles.progressFill);
      expect(
        resting.backgroundColor,
        roles.progressTrack.withValues(alpha: 0.72),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Mini Guide selection keeps its primary foreground', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing);
    fixture.lineup.fixtureActor.publishSettings(
      const LineupSettings(theme: LineupThemeName.directv),
    );
    fixture.player.showMiniGuide();
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        theme: LineupTheme.forName(LineupThemeName.directv),
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(
      tester
          .widget<Text>(
            find
                .descendant(
                  of: find.byKey(const Key('mini-guide-channel-channel')),
                  matching: find.byType(Text),
                )
                .first,
          )
          .style
          ?.color,
      LineupTheme.of(tester.element(find.text('Channel').first)).primaryText,
    );
    expect(find.bySemanticsLabel(RegExp(r'^Now watching$')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'Mini Guide keeps channel 1000 complete beside its icon at enlarged text',
    (tester) async {
      await tester.runAsync(loadPinnedTestFonts);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final fixture = _Fixture(PlayerState.playing, channelCount: 2);
      addTearDown(fixture.dispose);
      final original = fixture.lineup.channels.first;
      final other = fixture.lineup.channels.last;
      fixture.lineup.fixtureActor.replaceChannels([
        Channel(
          id: original.id,
          number: 1000,
          name: 'Four digit channel',
          kind: ChannelKind.tv,
          source: const ManualSource([
            ChannelItem(
              id: 'four-digit-program',
              title: 'Four digit program',
              duration: Duration(hours: 1),
              mediaKind: ChannelMediaKind.episode,
            ),
          ]),
          playbackMode: original.playbackMode,
          anchor: original.anchor,
          shuffleSeed: original.shuffleSeed,
        ),
        other,
      ]);
      fixture.lineup.notifyListeners();
      expect(await fixture.player.tune(original.id), isTrue);
      fixture.player.showMiniGuide();
      for (final (size, scale, tv, columnWidth) in const [
        (Size(1920, 1080), 1.0, true, 365.0),
        (Size(1920, 1080), 1.3, true, 365.0),
        // On desktop the column grows for the watched name and Watching.
        (Size(1280, 720), 2.0, false, 365.0),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(tv).formFactor,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: _playerCanvasBuilderFor(tv)(context, child),
            ),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('mini-guide-row-channel'));
        final number = find.descendant(of: row, matching: find.text('1000'));
        final paragraph = tester.renderObject<RenderParagraph>(number);
        expect(paragraph.didExceedMaxLines, isFalse, reason: 'text $scale');
        final boxes = paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 4),
        );
        expect(boxes, hasLength(1));
        expect(
          boxes.single.right - boxes.single.left,
          lessThanOrEqualTo(paragraph.size.width + .01),
        );
        final identity = tester.widget<ChannelIdentity>(
          find.descendant(of: row, matching: find.byType(ChannelIdentity)),
        );
        expect(identity.numberWidth, greaterThanOrEqualTo(46 * scale));
        final otherIdentity = tester.widget<ChannelIdentity>(
          find.descendant(
            of: find.byKey(Key('mini-guide-row-${other.id}')),
            matching: find.byType(ChannelIdentity),
          ),
        );
        expect(otherIdentity.numberWidth, identity.numberWidth);
        final icon = find.descendant(
          of: row,
          matching: find.byIcon(Icons.tv_outlined),
        );
        final ticker = find.byKey(const Key('mini-guide-channel-channel'));
        final name = tv
            ? ticker
            : find.descendant(
                of: row,
                matching: find.text('Four digit channel'),
              );
        final numberRect = _drawnRect(tester, number);
        final iconRect = _drawnRect(tester, icon);
        final nameRect = _drawnRect(tester, name);
        expect(numberRect.right, lessThan(iconRect.left));
        expect(iconRect.right, lessThan(nameRect.left));
        expect(_drawnRect(tester, row).contains(nameRect.bottomRight), isTrue);
        final watching = find.descendant(
          of: row,
          matching: find.text('Watching'),
        );
        expect(watching, findsOneWidget);
        final channelColumn = find
            .ancestor(of: watching, matching: find.byType(Row))
            .first;
        expect(tester.getSize(channelColumn).width, columnWidth);
        final canvasScale = LineupCanvas.scaleOf(tester.element(row));
        final statusRect = _drawnRect(tester, watching);
        expect(statusRect.left, greaterThan(nameRect.right));
        expect(
          statusRect.center.dy,
          closeTo(nameRect.center.dy, 2 * canvasScale),
        );
        expect(nameRect.width, greaterThan(18 * scale * canvasScale));
        expect(statusRect.width, greaterThan(18 * scale * canvasScale));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Mini Guide shows a whole name and Watching on desktop', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = _Fixture(PlayerState.playing, channelCount: 2);
    addTearDown(fixture.dispose);
    final channels = fixture.lineup.channels;
    void name(String name) {
      fixture.lineup.fixtureActor.replaceChannels([
        for (final (index, channel) in channels.indexed)
          Channel(
            id: channel.id,
            number: index + 2,
            name: name,
            kind: ChannelKind.tv,
            source: const ManualSource([
              ChannelItem(
                id: 'program',
                title: 'Program',
                duration: Duration(hours: 1),
              ),
            ]),
            sourceLibraries: {'library': index == 0 ? 'TV Shows' : 'Movies'},
            playbackMode: channel.playbackMode,
            anchor: channel.anchor,
            shuffleSeed: channel.shuffleSeed,
          ),
      ]);
      fixture.lineup.notifyListeners();
    }

    name('Drama');
    expect(await fixture.player.tune(channels.first.id), isTrue);
    fixture.player.showMiniGuide();
    final row = find.byKey(Key('mini-guide-row-${channels.first.id}'));
    Finder inRow(Finder child) => find.descendant(of: row, matching: child);
    bool whole(Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      return paragraph.size.width + .01 >=
          paragraph.getMaxIntrinsicWidth(double.infinity);
    }

    for (final size in const [Size(1280, 720), Size(1366, 768)]) {
      for (final scale in [1.0, 1.3]) {
        final reason = '$size at $scale';
        tester.view.physicalSize = size;
        name('Drama');
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: _playerDesktopCanvasBuilder(context, child),
            ),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        expect(whole(inRow(find.text('Watching'))), isTrue, reason: reason);
        expect(whole(inRow(find.text('Drama'))), isTrue, reason: reason);
        final column = find
            .ancestor(
              of: inRow(find.text('Watching')),
              matching: find.byType(Row),
            )
            .first;
        // The library never widens the column; the name and Watching do, at
        // larger text only.
        final width = tester.getSize(column).width;
        expect(
          width,
          scale == 1
              ? 250
              : allOf(greaterThan(250), lessThan(250 * scale - 10)),
          reason: reason,
        );
        expect(inRow(find.text('· TV Shows')), findsNothing, reason: reason);
        expect(tester.takeException(), isNull, reason: reason);

        // A name too long for the column gives way last, after the library.
        name('Documentary and Discovery Programming');
        await tester.pumpAndSettle();
        expect(whole(inRow(find.text('Watching'))), isTrue, reason: reason);
        expect(inRow(find.textContaining('· T')), findsNothing);
        expect(
          tester.getSize(column).width,
          closeTo(250 * scale, .01),
          reason: reason,
        );
        expect(tester.takeException(), isNull, reason: reason);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rich Now Playing renders metadata, artwork, and one surface', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    expect(fixture.lineup.settings.preferClearLogos, isTrue);
    fixture.player.showNowPlaying();
    await tester.pump();
    await tester.pumpAndSettle();
    await _settleNowPlayingArtwork(tester);

    expect(find.byKey(const Key('player-now-playing-surface')), findsOneWidget);
    expect(find.byKey(const Key('player-osd-channel-bug')), findsOneWidget);
    expect(find.byKey(const Key('player-now-playing-channel')), findsNothing);
    expect(
      _drawnSize(tester, find.byKey(const Key('player-osd-surface'))).width,
      1280,
    );
    expect(
      _drawnSize(tester, find.byKey(const Key('player-osd-surface'))).height,
      lessThan(720),
    );
    expect(
      MediaQuery.sizeOf(
        tester.element(find.byKey(const Key('player-now-playing-surface'))),
      ),
      const Size(1600, 900),
    );
    expect(fixture.lineup.artworkRequests, hasLength(2));
    expect(find.byKey(const Key('player-now-playing-logo')), findsOneWidget);
    expect(
      find.byType(Image),
      findsOneWidget,
    ); // Poster; the logo owns a RawImage.
    expect(find.text('S2 E6 · 1h · 2026 · Drama · Adventure'), findsOneWidget);
    final title = tester.widget<Text>(
      find.byKey(const Key('player-now-playing-title')),
    );
    expect(title.style?.fontSize, 40);
    expect(title.style?.fontWeight, FontWeight.w600);
    expect(
      find.text('A synthetic synopsis for deterministic tests.'),
      findsOneWidget,
    );
    expect(find.text('TV-14'), findsOneWidget);
    expect(find.byKey(const Key('player-osd-channel-bug')), findsOneWidget);
    expect(
      find.bySemanticsLabel('Channel 7, Channel. Open Mini Guide'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('7 • Channel'), findsNothing);
    expect(find.text('H.264'), findsOneWidget);
    expect(
      find.byKey(const Key('player-now-playing-runtime-facts')),
      findsNothing,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^Now playing\..*Program')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Playback progress'), findsOneWidget);

    final progressSemantics = tester.widget<Semantics>(
      find.descendant(
        of: find.byKey(const Key('player-osd-progress-line')),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Playback progress',
        ),
      ),
    );
    expect(progressSemantics.properties.value, '10:00 of 1:00:00');
    fixture.player.showOsd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.bySemanticsLabel(RegExp(r'^Now playing\.')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Playback controls')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  }, semanticsEnabled: true);

  testWidgets(
    'Now Playing renders bounded cast portraits, fallbacks, names, and semantics',
    (tester) async {
      final cast = [
        ..._fixtureCast.take(3),
        ChannelCastMember(name: 'Alexander Maximilian Montgomery'),
        ..._fixtureCast.skip(5),
      ];
      final fixture = _Fixture(
        PlayerState.playing,
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 1),
          cast: cast,
        ),
      );
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player-now-playing-cast')), findsOneWidget);
      expect(
        find.byKey(const Key('player-now-playing-cast-portrait-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('player-now-playing-cast-fallback-3')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('player-now-playing-cast-more')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('player-now-playing-cast-name-4')),
        findsNothing,
      );
      for (final (index, member) in cast.take(4).indexed) {
        expect(
          find.byKey(ValueKey('player-now-playing-cast-name-$index')),
          findsOneWidget,
        );
        expect(materialTooltip(member.name), findsOneWidget);
      }
      expect(
        find.byKey(const Key('player-now-playing-cast-names')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('player-now-playing-cast-name-3')),
        findsOneWidget,
      );
      expect(
        materialTooltip('Alexander Maximilian Montgomery'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Cast:.*Alexander Maximilian Montgomery')),
        findsOneWidget,
      );
      expect(fixture.lineup.artworkRequests, hasLength(5));
      expect(
        find.bySemanticsLabel(
          RegExp(
            r'Cast: Avery Vale as Detective Rowan.*Mina Park as Dr\. Lena Quill',
          ),
        ),
        findsOneWidget,
      );
      final canonical = tester.semantics
          .simulatedAccessibilityTraversal()
          .singleWhere((node) => node.label.startsWith('Now playing.'))
          .label;
      final visualLabels = [
        for (final member in cast.take(4)) ...[
          member.name,
          if (member.role != null) member.role!,
        ],
        tester
            .widget<Text>(find.byKey(const Key('player-now-playing-title')))
            .data!,
        tester
            .widget<Text>(find.byKey(const Key('player-now-playing-editorial')))
            .data!,
        tester
            .widget<Text>(find.byKey(const Key('player-now-playing-summary')))
            .data!,
      ];
      expect(
        tester.semantics.simulatedAccessibilityTraversal().map(
          (node) => node.label,
        ),
        isNot(anyElement(isIn(visualLabels))),
      );
      for (final message in [
        'Alexander Maximilian Montgomery',
        cast.first.role!,
      ]) {
        await _showReachableTooltip(tester, message);
        expect(
          tester.semantics.simulatedAccessibilityTraversal().where(
            (node) => node.label == canonical,
          ),
          hasLength(1),
        );
        Tooltip.dismissAllToolTips();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
    semanticsEnabled: true,
  );

  for (final config in [
    (size: const Size(1920, 1080), dpr: 1.0),
    (size: const Size(3840, 2160), dpr: 1.0),
    (size: const Size(1536, 864), dpr: 1.25),
  ]) {
    testWidgets(
      'portrait requests match painted pixels ${config.size}/${config.dpr}',
      (tester) async {
        tester.view
          ..devicePixelRatio = config.dpr
          ..physicalSize = config.size * config.dpr;
        addTearDown(tester.view.reset);
        final fixture = _Fixture(
          PlayerState.playing,
          richItemOverride: _fixtureItem(
            0,
            rich: true,
            duration: const Duration(hours: 1),
            cast: _fixtureCast,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        fixture.player.showNowPlaying();
        await tester.pumpAndSettle();
        final size = _drawnSize(
          tester,
          find.byKey(const Key('player-now-playing-cast-portrait-0')),
        );
        final request =
            fixture.lineup.portraitSizes[_fixtureCast.first.portrait]!;
        expect(request.width, (size.width * config.dpr).ceil());
        expect(request.height, (size.height * config.dpr).ceil());
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  testWidgets('failed cast portrait uses the neutral person fallback', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      failArtwork: true,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        cast: [
          ChannelCastMember(
            name: 'Avery Vale',
            portrait: Uri.parse('/library/metadata/test/cast-avery'),
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('player-now-playing-cast-fallback-0')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.person), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('Now Playing omits cast without cast facts', (tester) async {
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('player-now-playing-cast')), findsNothing);
    expect(
      find.byKey(const Key('player-now-playing-cast-names')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'Now Playing falls back to schedule timing without native duration',
    (tester) async {
      final now = DateTime.utc(2026, 1, 15, 3);
      final fixture = _Fixture(
        PlayerState.playing,
        richProgram: true,
        shortPrograms: true,
        nativeDuration: Duration.zero,
        dvrControlsEnabled: true,
        guideClock: () => now,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();

      expect(find.text('30:00 / 1:00:00'), findsOneWidget);
      expect(find.text('30m left'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.descendant(
                of: find.byKey(const Key('player-osd-progress-line')),
                matching: find.byType(LinearProgressIndicator),
              ),
            )
            .value,
        0.5,
      );

      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      expect(fixture.native.transportCommands, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('Now Playing omits unknown dynamic range', (tester) async {
    final fixture = _Fixture(
      PlayerState.playing,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        dynamicRange: 'unknown',
      ),
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();

    // This assertion must fail on the unchanged production baseline if NF-23
    // is confirmed. The surface assertion prevents an absent-panel false pass.
    expect(find.byKey(const Key('player-now-playing-surface')), findsOneWidget);
    expect(find.text('TV-14'), findsOneWidget);
    expect(find.text('UNKNOWN'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'\. UNKNOWN\.')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (videoFormat, catalogCodec, runtimeCodec, expected) in [
    ('hevc', 'h264', 'vp9', 'HEVC'),
    ('', 'h264', 'vp9', 'H.264'),
    ('', null, 'vp9', 'VP9'),
  ]) {
    testWidgets(
      'Now Playing codec precedence $videoFormat/$catalogCodec/$runtimeCodec',
      (tester) async {
        final fixture = _Fixture(
          PlayerState.playing,
          richItemOverride: ChannelItem(
            id: 'program',
            title: 'Program',
            duration: const Duration(hours: 1),
            contentRating: 'TV-14',
            videoCodec: catalogCodec,
          ),
          nativeTelemetry: PlayerTelemetry(
            videoFormat: videoFormat,
            videoCodec: runtimeCodec,
          ),
        );
        addTearDown(fixture.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pump();
        fixture.player.showNowPlaying();
        await tester.pumpAndSettle();

        final badges = find.byKey(const Key('player-now-playing-badges'));
        expect(badges, findsOneWidget);
        expect(
          find.descendant(of: badges, matching: find.text(expected)),
          findsOneWidget,
        );
        final displayedCodecs = tester
            .widgetList<Text>(
              find.descendant(of: badges, matching: find.byType(Text)),
            )
            .map((text) => text.data)
            .where((text) => const {'HEVC', 'H.264', 'VP9'}.contains(text));
        expect(displayedCodecs, [expected]);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('runtime HDR overrides stale catalog SDR', (tester) async {
    final fixture = _Fixture(
      PlayerState.playing,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        dynamicRange: 'sdr',
      ),
      nativeTelemetry: const PlayerTelemetry(gamma: 'pq'),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(RegExp(r'\. HDR\.')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'\. SDR\.')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('film Now Playing replaces duplicate text only with usable art', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Rect? fallbackWithoutBytes;
    for (final (bytes, hasLogo) in [
      (null, false),
      (_fixtureLogoArtwork, true),
      (Uint8List.fromList([1, 2, 3]), false),
    ]) {
      final fixture = _Fixture(
        PlayerState.playing,
        artworkBytes: bytes,
        failArtwork: bytes == null,
        richItemOverride: ChannelItem(
          id: 'synthetic-film',
          title: 'A Synthetic Film with a Deliberately Long Title for Testing',
          duration: const Duration(hours: 1),
          mediaKind: ChannelMediaKind.movie,
          clearLogo: Uri.parse('/library/metadata/film/clearLogo'),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      await tester.runAsync(clearLogoDecodesSettled);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('player-now-playing-logo')),
        hasLogo ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const Key('player-now-playing-title')),
        hasLogo ? findsNothing : findsOneWidget,
      );
      if (!hasLogo) {
        final rect = _drawnRect(
          tester,
          find.byKey(const Key('player-now-playing-title')),
        );
        if (bytes == null) {
          fallbackWithoutBytes = rect;
        } else {
          expect(rect, fallbackWithoutBytes);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets('Now Playing keeps series identity when logo is unusable', (
    tester,
  ) async {
    for (final (bytes, description, precache) in [
      (Uint8List.fromList(const [1, 2, 3]), 'invalid', false),
      (_extremeWideArtwork, 'extreme-wide', true),
    ]) {
      final fixture = _Fixture(
        PlayerState.playing,
        richProgram: true,
        artworkBytes: bytes,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      fixture.player.showNowPlaying();
      await tester.pump();
      if (precache) {
        await tester.runAsync(
          () => precacheImage(
            MemoryImage(bytes),
            tester.element(find.byType(PlayerView)),
          ),
        );
      }
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('player-now-playing-series')),
        findsOneWidget,
        reason: description,
      );
      expect(
        find.byKey(const Key('player-now-playing-title')),
        findsOneWidget,
        reason: description,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets('Now Playing input replaces the surface and still executes', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      dvrControlsEnabled: true,
      richProgram: true,
      tracks: const [
        PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(fixture.native.transportCommands, 1);
    expect(fixture.player.overlay, PlayerOverlay.osd);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(fixture.player.overlay, PlayerOverlay.audioTracks);

    fixture.player.closeOverlay();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('player-now-playing-details')));
    expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
    await tester.tapAt(const Offset(799, 5));
    expect(fixture.player.overlay, PlayerOverlay.osd);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'compact layout retains the poster and disabled logos skip fetching',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing, richProgram: true);
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      await _settleNowPlayingArtwork(tester);
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(_fixtureArtwork),
          tester.element(find.byType(PlayerView)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player-now-playing-title')), findsOneWidget);
      expect(
        find.byKey(const Key('player-now-playing-poster')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('player-now-playing-logo')), findsOneWidget);
      expect(fixture.lineup.artworkRequests, hasLength(2));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();

      final disabled = _Fixture(
        PlayerState.playing,
        richProgram: true,
        preferClearLogos: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: disabled.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      disabled.player.showNowPlaying();
      await tester.pumpAndSettle();

      expect(disabled.lineup.artworkRequests, hasLength(1));
      expect(
        disabled.lineup.artworkRequests,
        isNot(contains(Uri.parse('/library/metadata/test/logo'))),
      );
      expect(find.byKey(const Key('player-now-playing-logo')), findsNothing);
      expect(find.byKey(const Key('player-now-playing-title')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      disabled.dispose();
    },
  );

  testWidgets('compact Now Playing with cast does not overflow', (
    tester,
  ) async {
    final fixture = _Fixture(
      PlayerState.playing,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        cast: _fixtureCast.take(5).toList(growable: false),
      ),
    );
    await tester.binding.setSurfaceSize(const Size(640, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('player-now-playing-cast')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('player-now-playing-cast-name-3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('player-now-playing-cast-name-4')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('Guide clock replacement updates the visible current program', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 1, 1, 12);
    final fixture = _Fixture(
      PlayerState.playing,
      shortPrograms: true,
      guideClock: () => now,
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pump();
    expect(find.text('Program'), findsOneWidget);

    now = now.add(const Duration(hours: 1));
    fixture.guide.playToNow();
    await tester.pump();

    expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
    expect(find.text('Replacement Program'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('same program ID with a new path rejects stale artwork', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = _Fixture(
      PlayerState.playing,
      richProgram: true,
      blockArtwork: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pump();
    expect(fixture.lineup.artworkRequests, hasLength(2));

    fixture.lineup.replaceArtwork('-replacement');
    expect(fixture.player.overlay, PlayerOverlay.none);
    fixture.guide.requestViewport(0, 1);
    await tester.pump();
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pump();

    for (final entry in fixture.lineup.artworkCompletions.entries.where(
      (entry) => !entry.key.toString().contains('replacement'),
    )) {
      entry.value.complete(_fixtureArtwork);
    }
    await tester.pump();

    expect(find.byKey(const Key('player-now-playing-logo')), findsNothing);
    expect(find.byKey(const Key('player-now-playing-title')), findsOneWidget);

    expect(
      fixture.lineup.artworkRequests.map((path) => path.toString()),
      containsAll([
        '/library/metadata/test/poster-replacement',
        '/library/metadata/test/logo-replacement',
      ]),
    );
    for (final entry in fixture.lineup.artworkCompletions.entries.where(
      (entry) => entry.key.toString().contains('replacement'),
    )) {
      entry.value.complete(_fixtureArtwork);
    }
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets('content generation retires and refetches Now Playing artwork', (
    tester,
  ) async {
    final fixture = _Fixture(PlayerState.playing, richProgram: true);
    await tester.pumpWidget(
      MaterialApp(
        builder: _playerDesktopCanvasBuilder,
        home: PlayerView(controller: fixture.player, openGuide: () {}),
      ),
    );
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();
    expect(fixture.lineup.artworkRequests, hasLength(2));

    fixture.lineup.bumpContentGeneration();
    await tester.pump();
    expect(fixture.player.overlay, PlayerOverlay.none);
    fixture.guide.requestViewport(0, 1);
    await tester.pump();
    await tester.pump();
    fixture.player.showNowPlaying();
    await tester.pumpAndSettle();
    await _settleNowPlayingArtwork(tester);

    expect(fixture.lineup.artworkRequests, hasLength(4));
    expect(find.byKey(const Key('player-now-playing-logo')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });

  testWidgets(
    'artwork failure falls back and cached failure is not refetched',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        richProgram: true,
        failArtwork: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player-now-playing-logo')), findsNothing);
      expect(find.byKey(const Key('player-now-playing-title')), findsOneWidget);
      expect(fixture.lineup.artworkRequests, hasLength(2));

      fixture.player.closeOverlay();
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      expect(fixture.lineup.artworkRequests, hasLength(2));

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets('Now Playing reflows with and without cast through 4K', (
    tester,
  ) async {
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final wideArtwork = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAAAAAA+i0toAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
    );

    for (final variant in const [
      (
        castPresent: false,
        maxShelves: [
          Size(760, 336),
          Size(1180, 380),
          Size(1180, 450),
          Size(1180, 540),
          Size(2360, 1080),
        ],
        dpr2MaxShelf: Size(1180, 540),
      ),
      (
        castPresent: true,
        maxShelves: [
          Size(760, 378),
          Size(1180, 432),
          Size(1180, 486),
          Size(1180, 580),
          Size(2360, 1160),
        ],
        dpr2MaxShelf: Size(1180, 580),
      ),
    ]) {
      final fixture = variant.castPresent
          ? _Fixture(
              PlayerState.playing,
              artworkBytes: wideArtwork,
              richItemOverride: _fixtureItem(
                0,
                rich: true,
                duration: const Duration(hours: 1),
                cast: _fixtureCast.take(5).toList(growable: false),
              ),
            )
          : _Fixture(PlayerState.playing, richProgram: true);
      tester.view.devicePixelRatio = 1;

      for (final (index, viewport) in const [
        Size(800, 600),
        Size(1280, 720),
        Size(1600, 900),
        Size(1920, 1080),
        Size(3840, 2160),
      ].indexed) {
        final scale = LineupCanvas.scaleFor(viewport);
        tester.view.physicalSize = viewport;
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pump();
        fixture.player.showNowPlaying();
        await tester.pumpAndSettle();
        await _settleNowPlayingArtwork(tester);

        if (index == 0) {
          await tester.runAsync(
            () => precacheImage(
              MemoryImage(variant.castPresent ? wideArtwork : _fixtureArtwork),
              tester.element(find.byType(PlayerView)),
            ),
          );
          await tester.pumpAndSettle();
        }

        final shelfSize = _drawnSize(
          tester,
          find.byKey(const Key('player-osd-surface')),
        );
        final posterSize = _drawnSize(
          tester,
          find.byKey(const Key('player-now-playing-poster')),
        );
        expect(shelfSize.width, closeTo(viewport.width, .01));
        expect(shelfSize.height, lessThanOrEqualTo(viewport.height));
        expect(posterSize.width, closeTo(248 * scale, .01));
        expect(
          posterSize.height,
          lessThanOrEqualTo(posterSize.width * 1.5 + .01),
        );
        expect(
          _drawnRect(
            tester,
            find.byKey(const Key('player-osd-surface')),
          ).bottom,
          closeTo(viewport.height, .01),
        );
        expect(
          _drawnRect(
            tester,
            find.byKey(const Key('player-now-playing-title')).last,
          ).top,
          greaterThan(
            _drawnRect(
              tester,
              find.byKey(const Key('player-now-playing-logo')),
            ).top,
          ),
        );
        if (viewport == const Size(1920, 1080)) {
          final title = tester.widget<Text>(
            find.byKey(const Key('player-now-playing-title')).last,
          );
          expect(title.style?.fontSize, 40);
          expect(title.style?.fontWeight, FontWeight.w600);
        }
        expect(
          find.byKey(const Key('player-now-playing-cast')),
          variant.castPresent ? findsOneWidget : findsNothing,
        );
        if (variant.castPresent) {
          final name = find.byKey(const Key('player-now-playing-cast-name-0'));
          final text = tester.widget<Text>(name);
          final context = tester.element(name);
          final measure = TextPainter(
            text: TextSpan(text: text.data, style: text.style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 2,
          )..layout(maxWidth: tester.getSize(name).width);
          expect(
            tester.getSize(name).height,
            greaterThanOrEqualTo(measure.height),
            reason: 'Cast name must fit at $viewport',
          );
          measure.dispose();
        }
        expect(tester.takeException(), isNull, reason: '$viewport');
      }

      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(3840, 2160);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await _settleNowPlayingArtwork(tester);
      expect(
        _drawnSize(tester, find.byKey(const Key('player-osd-surface'))).width,
        1920,
      );
      expect(
        _drawnSize(tester, find.byKey(const Key('player-osd-surface'))).height,
        lessThan(1080),
      );
      expect(
        find.byKey(const Key('player-now-playing-cast')),
        variant.castPresent ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull, reason: 'DPR2');

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    }
  });

  testWidgets(
    'Now Playing keeps essential hierarchy with missing, long, and sparse metadata',
    (tester) async {
      final cases = [
        (
          viewport: const Size(1920, 1080),
          item: _fixtureItem(
            0,
            rich: true,
            includeClearLogo: false,
            title: 'Missing Logo Program',
            duration: const Duration(hours: 2),
          ),
          logo: false,
          summary: true,
          badges: true,
        ),
        (
          viewport: const Size(1600, 900),
          item: _fixtureItem(
            0,
            rich: true,
            title: 'A deliberately long synthetic episode title that must stay inside the text column',
            duration: const Duration(hours: 2),
            summary:
                'A deliberately long synthetic synopsis that repeats enough detail to exercise the bounded summary allocation without introducing private media facts. '
                'The remaining text verifies that progress stays reachable below the description.',
          ),
          logo: true,
          summary: true,
          badges: true,
        ),
        (
          viewport: const Size(800, 600),
          item: _fixtureItem(
            0,
            rich: false,
            title: 'Sparse Program',
            duration: const Duration(hours: 2),
          ),
          logo: false,
          summary: false,
          badges: false,
        ),
      ];
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final testCase in cases) {
        final fixture = _Fixture(
          PlayerState.playing,
          richItemOverride: testCase.item,
        );
        tester.view.physicalSize = testCase.viewport;
        await tester.pumpWidget(
          MaterialApp(
            builder: _playerDesktopCanvasBuilder,
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        fixture.player.showNowPlaying();
        await tester.pumpAndSettle();
        await _settleNowPlayingArtwork(tester);

        expect(
          find.byKey(const Key('player-now-playing-title')),
          findsOneWidget,
        );
        expect(find.text(testCase.item.title), findsOneWidget);
        expect(
          MediaQuery.sizeOf(
            tester.element(find.byKey(const Key('player-now-playing-surface'))),
          ),
          testCase.viewport / LineupCanvas.scaleFor(testCase.viewport),
        );
        expect(
          find.byKey(const Key('player-now-playing-logo')),
          testCase.logo ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const Key('player-osd-progress-line')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('player-now-playing-summary')),
          testCase.summary ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const Key('player-now-playing-badges')),
          testCase.badges && testCase.viewport.height >= 650
              ? findsOneWidget
              : findsNothing,
          reason: testCase.item.id,
        );
        expect(tester.takeException(), isNull, reason: testCase.item.id);

        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      }
    },
  );

  testWidgets(
    'Reduce Motion skips Now Playing animation while artwork resolves',
    (tester) async {
      final fixture = _Fixture(PlayerState.playing, richProgram: true);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: _playerDesktopCanvasBuilder(context, child),
          ),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();

      fixture.player.showNowPlaying();
      await tester.pump();

      final switcher = tester.widget<AnimatedSwitcher>(
        find.byType(AnimatedSwitcher),
      );
      expect(switcher.duration, Duration.zero);
      expect(switcher.reverseDuration, Duration.zero);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      final panel = find.byKey(const Key('player-now-playing-surface'));
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: panel, matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, 1);
      expect(
        find.byKey(const Key('player-now-playing-surface')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'retained OSD action focus suspends hide across expansion and collapse',
    (tester) async {
      final fixture = _Fixture(
        PlayerState.playing,
        richProgram: true,
        overlayTimeout: const Duration(seconds: 1),
      );
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(
            controller: fixture.player,
            openGuide: () {},
            openMenu: (_, _) {},
          ),
        ),
      );
      await tester.pump();
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      final menu = tester.widget<TextButton>(
        find.byKey(const Key('player-app-menu')),
      );
      menu.focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();
      expect(menu.focusNode!.hasFocus, isTrue);
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();
      expect(menu.focusNode!.hasFocus, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(fixture.player.overlay, PlayerOverlay.osd);
      menu.focusNode!.unfocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(fixture.player.overlay, PlayerOverlay.none);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  testWidgets(
    'Now Playing expands the same bottom panel and collapses in 200ms',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = _Fixture(PlayerState.playing, richProgram: true);
      await tester.pumpWidget(
        MaterialApp(
          builder: _playerDesktopCanvasBuilder,
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pump();
      fixture.player.showOsd();
      await tester.pumpAndSettle();
      final collapsed = _drawnRect(
        tester,
        find.byKey(const Key('player-osd-surface')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      expect(find.byKey(const Key('player-osd-surface')), findsOneWidget);
      expect(find.byKey(const Key('player-osd-progress-line')), findsOneWidget);
      await tester.pumpAndSettle();
      final expanded = _drawnRect(
        tester,
        find.byKey(const Key('player-osd-surface')),
      );
      expect(expanded.top, lessThan(collapsed.top));
      expect(expanded.bottom, collapsed.bottom);
      expect(expanded.left, collapsed.left);
      expect(
        tester.widget<AnimatedSize>(find.byType(AnimatedSize)).duration,
        const Duration(milliseconds: 200),
      );
      await tester.tap(find.byKey(const Key('player-now-playing-collapse')));
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.osd);
      expect(
        _drawnRect(tester, find.byKey(const Key('player-osd-surface'))),
        collapsed,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(fixture.player.overlay, PlayerOverlay.osd);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    },
  );

  for (final size in const [
    Size(1280, 720),
    Size(1366, 768),
    Size(1600, 900),
    // Narrow enough that the track values no longer fit on one full line.
    Size(1000, 640),
  ]) {
    testWidgets('Full screen shares a line with More at $size', (tester) async {
      await tester.runAsync(loadPinnedTestFonts);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final now = DateTime(2026, 1, 15, 12);
      final standard = find.byKey(const Key('player-osd-standard-actions'));
      final subtitles = find.byKey(const Key('player-osd-subtitles'));
      String label(Finder action) => tester
          .widget<Text>(
            find.descendant(of: action, matching: find.byType(Text)),
          )
          .textSpan!
          .toPlainText();
      var valuesHidden = 0;
      for (final scale in [1.0, 1.15, 1.3, 1.5]) {
        for (final dvr in [false, true]) {
          for (final longTracks in [false, true]) {
            final fixture = _Fixture(
              PlayerState.playing,
              dvrControlsEnabled: dvr,
              preferClearLogos: false,
              richItemOverride: _fixtureItem(
                0,
                rich: true,
                duration: const Duration(hours: 24),
              ),
              guideClock: () => now,
              playerClock: () => now,
            );
            await fixture.player.tune('channel');
            fixture.player.showOsd();
            await tester.pumpWidget(
              MaterialApp(
                key: UniqueKey(),
                theme: LineupTheme.forName(LineupThemeName.emberSteel),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: _playerDesktopCanvasBuilder(context, child),
                ),
                home: PlayerView(
                  controller: fixture.player,
                  openGuide: () {},
                  openMenu: (_, _) {},
                ),
              ),
            );
            await tester.pump();
            fixture.native.emitTracks([
              PlayerTrack(
                id: 1,
                type: PlayerTrackType.audio,
                selected: true,
                language: longTracks ? 'pt-BR' : 'en',
                codec: 'eac3',
                channelCount: 6,
              ),
              PlayerTrack(
                id: 2,
                type: PlayerTrackType.subtitle,
                selected: longTracks,
                language: longTracks ? 'pt-BR' : 'en',
              ),
            ]);
            for (final sleep in [false, true]) {
              if (sleep) {
                fixture.player.setSleepTimer(const Duration(minutes: 90));
              }
              for (final (expanded, fullscreen) in const [
                (false, false),
                (false, true),
                (true, false),
                (true, true),
              ]) {
                expanded
                    ? fixture.player.showNowPlaying()
                    : fixture.player.showOsd();
                fixture.native.emitFullscreen(fullscreen);
                await tester.pumpAndSettle();
                final reason =
                    '$scale dvr=$dvr long=$longTracks sleep=$sleep '
                    '${expanded ? 'expanded' : 'compact'} '
                    '${fullscreen ? 'full screen' : 'windowed'}';
                expect(tester.takeException(), isNull, reason: reason);
                expect(
                  find.byTooltip(
                    fullscreen ? 'Exit full screen' : 'Full screen',
                  ),
                  findsOneWidget,
                  reason: reason,
                );
                final actions = [
                  for (final element
                      in find
                          .descendant(
                            of: standard,
                            matching: find.byWidgetPredicate(
                              (widget) => widget is ButtonStyleButton,
                            ),
                          )
                          .evaluate())
                    element.renderObject! as RenderBox,
                ];
                final centers = [
                  for (final box in actions)
                    box.localToGlobal(box.size.center(Offset.zero)),
                ];
                expect(centers, hasLength(6), reason: reason);
                expect(
                  centers.last.dy,
                  closeTo(centers[4].dy, .5),
                  reason: reason,
                );
                expect(
                  centers.last.dx,
                  greaterThan(centers[4].dx),
                  reason: reason,
                );
                // Every window in the desktop range keeps one complete row.
                if (size.width >= 1280) {
                  expect(
                    centers.first.dy,
                    closeTo(centers.last.dy, .5),
                    reason: reason,
                  );
                  if (scale < 1.5) {
                    expect(
                      label(subtitles),
                      isNot('Subtitles'),
                      reason: reason,
                    );
                  }
                } else if (label(subtitles) == 'Subtitles') {
                  valuesHidden++;
                  expect(
                    label(find.byKey(const Key('player-osd-audio'))),
                    'Audio',
                    reason: reason,
                  );
                  expect(
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is Tooltip &&
                          widget.message!.contains(
                            longTracks ? 'Portuguese' : 'Subtitle tracks: Off',
                          ),
                    ),
                    findsWidgets,
                    reason: reason,
                  );
                }
              }
            }
            await tester.pumpWidget(const SizedBox.shrink());
            fixture.dispose();
          }
        }
      }
      if (size.width < 1280) expect(valuesHidden, greaterThan(0));
    });
  }

  for (final profile in [desktopProfile, tvProfile, _handheldPlayerProfile]) {
    testWidgets(
      'Now playing speaks the season and episode once on ${profile.formFactor.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = _Fixture(
          PlayerState.playing,
          profile: profile,
          richProgram: true,
        );
        await fixture.player.tune('channel');
        fixture.player.showNowPlaying();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profile.formFactor,
            ),
            builder: (context, child) => DeviceProfileScope(
              profile: profile,
              child: LineupCanvas(child: child!),
            ),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final label = tester
            .widgetList<Semantics>(find.byType(Semantics))
            .map((widget) => widget.properties.label)
            .nonNulls
            .singleWhere((label) => label.startsWith('Now playing. '));
        expect('Season 2 · Episode 6'.allMatches(label), hasLength(1));
        // Handheld speech keeps the wording it shipped with.
        expect(
          'S2 E6'.allMatches(label),
          hasLength(profile.isHandheld ? 1 : 0),
        );
        expect(label, contains('2026 · Drama · Adventure'));
        expect(label, contains(RegExp(r'\d+h · 2026')));
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      },
    );
  }

  for (final tv in [false, true]) {
    testWidgets('Sleep menu aligns the time left with its title tv=$tv', (
      tester,
    ) async {
      await tester.runAsync(loadPinnedTestFonts);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final now = DateTime(2026, 1, 15, 12);
      final fixture = _Fixture(
        PlayerState.playing,
        profile: profileFor(tv),
        playerClock: () => now,
      );
      await fixture.player.tune('channel');
      fixture.player
        ..setSleepTimer(const Duration(minutes: 42))
        ..showSleepTimer();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(tv).formFactor,
          ),
          builder: _playerCanvasBuilderFor(tv),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final remaining = find.descendant(
        of: find.byKey(const Key('sleep-timer-picker')),
        matching: find.text('42m left'),
      );
      expect(remaining, findsOneWidget);
      expect(find.textContaining('Sleep ·'), findsNothing);
      expect(
        _drawnRect(tester, remaining).left,
        closeTo(_drawnRect(tester, find.text('Sleep timer')).left, .1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });
  }

  for (final tv in [false, true]) {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('Mini Guide On now heading meets its column tv=$tv $size', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = _Fixture(
          PlayerState.playing,
          profile: profileFor(tv),
          channelCount: 5,
        );
        fixture.player.showMiniGuide();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(tv).formFactor,
            ),
            builder: _playerCanvasBuilderFor(tv),
            home: PlayerView(controller: fixture.player, openGuide: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final heading = _drawnRect(tester, find.text('On now')).left;
        for (final id in ['channel', 'channel-1', 'channel-4']) {
          expect(
            heading,
            closeTo(
              _drawnRect(
                tester,
                find.byKey(Key('mini-guide-current-$id')),
              ).left,
              .1,
            ),
            reason: id,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      });
    }
  }

  for (final (control, tracks, room) in const [
    ('audio', 2, true),
    ('audio', 6, false),
    ('sleep', 2, true),
  ]) {
    testWidgets(
      'TV $control picker clears both action rows, $tracks audio tracks',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1920, 1080);
        addTearDown(tester.view.reset);
        final fixture = _Fixture(PlayerState.playing, profile: tvProfile);
        addTearDown(fixture.dispose);
        expect(await fixture.player.tune('channel'), isTrue);
        List<PlayerTrack> tracksWith(String? subtitle) => [
          for (var id = 1; id <= tracks; id++)
            PlayerTrack(
              id: id,
              type: PlayerTrackType.audio,
              selected: id == 1,
              language: 'en',
              // Three lines each leave no room above both rows.
              title: tracks == 2 || subtitle == null
                  ? null
                  : 'Commentary $id with ${List.filled(20, 'everyone').join(' ')}',
              codec: 'aac',
            ),
          PlayerTrack(
            id: 20,
            type: PlayerTrackType.subtitle,
            selected: true,
            language: 'es',
            title: subtitle,
          ),
          // A second Spanish track, so the action names the selected one.
          if (subtitle != null)
            const PlayerTrack(
              id: 21,
              type: PlayerTrackType.subtitle,
              selected: false,
              language: 'es',
              title: 'Original',
            ),
        ];
        const longSubtitle =
            'Commentary with the director, the writers and several members of the original cast and crew';
        fixture.native.emitTracks(tracksWith(longSubtitle));
        fixture.player.showOsd();
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: tvProfile.formFactor,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: _playerTvCanvasBuilder(context, child),
            ),
            home: PlayerView(
              controller: fixture.player,
              openGuide: () {},
              openMenu: (_, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(Key('player-osd-$control'));
        final subtitles = find.byKey(const Key('player-osd-subtitles'));
        final popup = find.byKey(
          Key(
            control == 'sleep' ? 'sleep-timer-picker' : 'player-track-popover',
          ),
        );
        Rect rect(Finder finder) => _drawnRect(tester, finder);
        RenderObject anchor() {
          var node = tester.renderObject(subtitles);
          while (!'${node.runtimeType}'.contains('PickerAnchor')) {
            node = node.parent!;
          }
          return node;
        }

        Future<void> open() async {
          tester.widget<TextButton>(button).focusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pumpAndSettle();
          expect(popup, findsOneWidget);
          expect(rect(popup).right, closeTo(rect(button).right, .1));
        }

        expect(rect(subtitles).bottom, lessThan(rect(button).top));
        expect(anchor(), isNot(paintsNothing));
        void expectTwoRows() {
          expect(rect(subtitles).bottom, lessThan(rect(button).top));
          if (room) {
            expect(rect(popup).bottom, closeTo(rect(subtitles).top - 8, .1));
            expect(anchor(), isNot(paintsNothing));
          } else {
            expect(rect(popup).bottom, closeTo(rect(button).top - 8, .1));
            expect(anchor(), paintsNothing);
          }
        }

        void expectOneRow() {
          expect(rect(subtitles).top, closeTo(rect(button).top, .1));
          expect(rect(popup).bottom, closeTo(rect(button).top - 8, .1));
          expect(anchor(), isNot(paintsNothing));
        }

        await open();
        expectTwoRows();

        // The rows can change under an open picker. One frame is enough.
        fixture.native.emitTracks(tracksWith(null));
        await tester.idle();
        await tester.pump();
        expectOneRow();
        fixture.native.emitTracks(tracksWith(longSubtitle));
        await tester.idle();
        await tester.pump();
        expectTwoRows();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(popup, findsNothing);
        expect(
          tester.widget<TextButton>(button).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        expect(anchor(), isNot(paintsNothing));

        // With one row the picker stays right above its action.
        fixture.native.emitTracks(tracksWith(null));
        await tester.pumpAndSettle();
        await open();
        expectOneRow();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final (name, tv, size, poster) in const [
    ('desktop', false, Size(1280, 720), true),
    ('desktop without the poster', false, Size(540, 720), false),
    ('TV', true, Size(1920, 1080), true),
  ]) {
    testWidgets('More info starts with the text around it on $name', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final fixture = _Fixture(
        PlayerState.playing,
        profile: profileFor(tv),
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 24),
          summary: List.filled(60, 'The harbor floods again.').join(' '),
          cast: [ChannelCastMember(name: 'Elias Vale', role: 'Jonah')],
        ),
      );
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(tv).formFactor,
          ),
          builder: _playerCanvasBuilderFor(tv),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await fixture.player.tune('channel');
      fixture.player.showNowPlaying();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('player-now-playing-poster')),
        poster ? findsOneWidget : findsNothing,
      );
      final button = find.byKey(const Key('player-more-info'));
      await tester.ensureVisible(button);
      tester.widget<TextButton>(button).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      final unit = LineupCanvas.scaleOf(tester.element(button));
      final summary = _drawnRect(
        tester,
        find.byKey(const Key('player-now-playing-summary')),
      );
      final cast = _drawnRect(
        tester,
        find.byKey(const Key('player-now-playing-cast-name-0')),
      );
      final text = _drawnRect(tester, find.text('More info'));
      final shape = _drawnRect(tester, button);
      expect(text.left, closeTo(summary.left, .01));
      expect(text.left, closeTo(cast.left, .01));
      expect(shape.left, closeTo(text.left - 20 * unit, .01));
      expect(shape.top, closeTo(summary.bottom + 8 * unit, .01));

      // Nothing between the shape and the window cuts it off at the sides.
      RenderObject child = tester.renderObject(button);
      final bounds = Offset.zero & (child as RenderBox).size;
      for (var parent = child.parent; parent != null; parent = parent.parent) {
        final clip = parent.describeApproximatePaintClip(child);
        if (clip != null) {
          final painted = MatrixUtils.transformRect(
            tester.renderObject(button).getTransformTo(parent),
            bounds,
          );
          expect(clip.left, lessThanOrEqualTo(painted.left + .01));
          expect(clip.right, greaterThanOrEqualTo(painted.right - .01));
        }
        child = parent;
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final profile in [
    profileFor(false),
    profileFor(true),
    _handheldPlayerProfile,
  ]) {
    testWidgets('disabled Subtitles dims its Off value, '
        '${profile.formFactor.name}', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = _Fixture(PlayerState.playing, profile: profile);
      await fixture.player.tune('channel');
      fixture.player.showOsd();
      final theme = LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: profile.formFactor,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (_, child) => DeviceProfileScope(
            profile: profile,
            child: LineupCanvas(child: child!),
          ),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('player-osd-subtitles'));
      Color? drawnColor(String part) {
        Color? color;
        final text = tester
            .widget<RichText>(
              find.descendant(
                of: action,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is RichText &&
                      widget.text.toPlainText().contains('Subtitles'),
                ),
              ),
            )
            .text;
        void visit(InlineSpan span, TextStyle? inherited) {
          final style = inherited?.merge(span.style) ?? span.style;
          if (span is! TextSpan) return;
          if (span.text?.trim() == part) color = style?.color;
          for (final child in span.children ?? const <InlineSpan>[]) {
            visit(child, style);
          }
        }

        visit(text, null);
        return color;
      }

      final secondary = LineupTheme.of(tester.element(action)).secondaryText;
      expect(tester.widget<TextButton>(action).onPressed, isNull);
      expect(drawnColor('Subtitles'), secondary.withValues(alpha: .45));
      expect(drawnColor('Off'), secondary.withValues(alpha: .45));

      fixture.native.emitTracks(const [
        PlayerTrack(id: 1, type: PlayerTrackType.subtitle, selected: false),
      ]);
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(action).onPressed, isNotNull);
      expect(drawnColor('Off'), secondary);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });
  }

  for (final variant in [
    (tv: false, size: const Size(1280, 720), scale: 1.0),
    (tv: false, size: const Size(1280, 720), scale: 1.3),
    (tv: true, size: const Size(960, 540), scale: 1.0),
    (tv: true, size: const Size(960, 540), scale: 1.3),
  ]) {
    testWidgets('long track panels open and end on whole rows $variant', (
      tester,
    ) async {
      await tester.runAsync(loadPinnedTestFonts);
      await tester.binding.setSurfaceSize(variant.size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final list = find.byKey(const Key('playback-options-list'));
      for (final type in [PlayerTrackType.audio, PlayerTrackType.subtitle]) {
        final rowCount = type == PlayerTrackType.subtitle ? 25 : 24;
        for (final selected in [2, 11, 22, 24]) {
          final fixture = _Fixture(
            PlayerState.playing,
            profile: profileFor(variant.tv),
          );
          await fixture.player.tune('channel');
          fixture.player.showOsd();
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(variant.tv).formFactor,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(variant.scale)),
                child: _playerCanvasBuilderFor(variant.tv)(context, child),
              ),
              home: PlayerView(controller: fixture.player, openGuide: () {}),
            ),
          );
          await tester.pump();
          fixture.native.emitTracks([
            for (var id = 1; id <= 24; id++)
              PlayerTrack(
                id: id,
                type: type,
                selected: id == selected,
                language: 'en',
                // Different wrapping gives neighboring rows different heights.
                title: id % 3 == 0
                    ? 'Commentary $id with the director, the writers and '
                          'several members of the original cast'
                    : 'Track $id',
              ),
          ]);
          await tester.pump();
          fixture.player.showTracks(type);
          await tester.pumpAndSettle();

          void expectWholeRows(int focused, String phase) {
            final reason = '$type selected=$selected $phase';
            final viewport = _drawnRect(tester, list);
            final rows = find.descendant(
              of: list,
              matching: find.byType(LineupRowSurface),
            );
            expect(rows, findsNWidgets(rowCount), reason: reason);
            final rects = [
              for (final element in rows.evaluate())
                _drawnRect(
                  tester,
                  find.byElementPredicate((e) => e == element),
                ),
            ];
            final first = rects.firstWhere(
              (rect) => rect.bottom > viewport.top + 1.5,
            );
            expect(first.top, closeTo(viewport.top, .6), reason: reason);
            final rect = _drawnRect(
              tester,
              find.ancestor(
                of: find.byKey(Key('playback-track-${type.name}-$focused')),
                matching: find.byType(LineupRowSurface),
              ),
            );
            expect(
              rect.top,
              greaterThanOrEqualTo(viewport.top - .6),
              reason: reason,
            );
            expect(
              rect.bottom,
              lessThanOrEqualTo(viewport.bottom + .6),
              reason: reason,
            );
          }

          expectWholeRows(selected, 'opening');
          final position = tester
              .widget<SingleChildScrollView>(list)
              .controller!
              .position;
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();
          expectWholeRows(24, 'end');
          for (var id = selected; id < 24; id++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.pumpAndSettle();
          }
          expect(
            Focus.of(
              tester.element(
                find
                    .descendant(
                      of: find.byKey(Key('playback-track-${type.name}-24')),
                      matching: find.byType(Text),
                    )
                    .first,
              ),
            ).hasFocus,
            isTrue,
          );
          expectWholeRows(24, 'focused end');
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
        }
      }
    });
  }

  group('desktop More info', () {
    _Fixture reading({
      String? summary,
      int cast = 6,
      DateTime Function()? now,
      bool controls = false,
      DeviceProfile profile = desktopProfile,
    }) => _Fixture(
      PlayerState.playing,
      profile: profile,
      dvrControlsEnabled: controls,
      guideClock: now ?? () => DateTime(2026, 1, 15, 12),
      preferClearLogos: false,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 24),
        summary:
            summary ??
            List.filled(80, 'A complete program synopsis.').join(' '),
        cast: List.generate(
          cast,
          (i) => ChannelCastMember(name: 'Performer $i', role: 'Role $i'),
        ),
      ),
    );

    Future<void> pump(
      WidgetTester tester,
      _Fixture fixture, {
      Size size = const Size(1280, 720),
      double scale = 1,
      bool tune = true,
      bool tv = false,
    }) async {
      await tester.runAsync(loadPinnedTestFonts);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await fixture.guide.ensureCurrentProgram('channel');
      if (tune) await fixture.player.tune('channel');
      fixture.player.showNowPlaying();
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(tv).formFactor,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: _playerCanvasBuilderFor(tv)(context, child),
          ),
          home: PlayerView(controller: fixture.player, openGuide: () {}),
        ),
      );
      await tester.pumpAndSettle();
    }

    final more = find.byKey(const Key('player-more-info'));
    final scroll = find.byKey(const Key('player-more-info-scroll'));
    String? focusLabel() => FocusManager.instance.primaryFocus?.debugLabel;
    ScrollPosition position(WidgetTester tester) =>
        tester.widget<SingleChildScrollView>(scroll).controller!.position;
    Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    Future<void> tabToMoreInfo(WidgetTester tester) async {
      for (var n = 0; n < 12 && focusLabel() != 'Player moreInfo'; n++) {
        await key(tester, LogicalKeyboardKey.tab);
      }
      expect(focusLabel(), 'Player moreInfo');
    }

    testWidgets('opens from the keyboard and returns focus every way out', (
      tester,
    ) async {
      // With playback controls on, Space elsewhere pauses.
      final fixture = reading(controls: true);
      await pump(tester, fixture);
      final commands = fixture.native.transportCommands;
      for (final (open, leave) in [
        (LogicalKeyboardKey.enter, 'escape'),
        (LogicalKeyboardKey.space, 'close'),
        (LogicalKeyboardKey.numpadEnter, 'picture'),
        (LogicalKeyboardKey.enter, 'fade'),
      ]) {
        await tabToMoreInfo(tester);
        await key(tester, open);
        expect(fixture.player.overlay, PlayerOverlay.programInfo);
        expect(focusLabel(), 'More info reading');
        expect(find.byKey(const Key('player-more-info-hint')), findsNothing);

        // A click on the reader itself stays in the reader.
        await tester.tapAt(
          _drawnRect(
                tester,
                find.byKey(const Key('playback-options-rail')),
              ).bottomRight -
              const Offset(4, 4),
        );
        await tester.pumpAndSettle();
        expect(fixture.player.overlay, PlayerOverlay.programInfo);

        switch (leave) {
          case 'escape':
            await key(tester, LogicalKeyboardKey.escape);
          case 'close':
            await tester.tap(find.byKey(const Key('player-more-info-close')));
          case 'picture':
            await tester.tapAt(const Offset(200, 300));
          case 'fade':
            // The edge of the drawer still looks like picture.
            await tester.tapAt(
              _drawnRect(
                    tester,
                    find.byKey(const Key('playback-options-fade')),
                  ).centerLeft +
                  const Offset(8, 0),
            );
        }
        await tester.pumpAndSettle();
        expect(fixture.player.overlay, PlayerOverlay.nowPlaying, reason: leave);
        expect(focusLabel(), 'Player moreInfo', reason: leave);
      }
      expect(fixture.native.transportCommands, commands);

      // Elsewhere in the shelf Enter keeps its Player meaning.
      await key(tester, LogicalKeyboardKey.tab);
      expect(focusLabel(), isNot('Player moreInfo'));
      await key(tester, LogicalKeyboardKey.enter);
      expect(fixture.player.overlay, PlayerOverlay.osd);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });

    for (final tv in [false, true]) {
      testWidgets('is offered when only bold text is cut (tv: $tv)', (
        tester,
      ) async {
        RenderParagraph summary() => tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byKey(const Key('player-now-playing-summary')),
            matching: find.byType(RichText),
          ),
        );
        final probe = reading(
          summary: 'Synopsis',
          cast: 4,
          profile: profileFor(tv),
        );
        await pump(tester, probe, tv: tv);
        // Three lines that each fit in regular weight and not in bold.
        final available = summary().constraints.maxWidth;
        final words = 'The first story goes on and on through the night '
            .split(' ')
            .where((word) => word.isNotEmpty)
            .toList();
        var line = words.first;
        for (var n = 1; ; n++) {
          final next = '$line ${words[n % words.length]}';
          if (widthOnlyRegularFits(summary(), next) > available) break;
          line = next;
        }
        while (widthOnlyRegularFits(summary(), '${line}i') < available) {
          line = '${line}i';
        }
        await tester.pumpWidget(const SizedBox.shrink());
        probe.dispose();

        final fixture = reading(
          summary: '$line\n$line\n$line',
          cast: 4,
          profile: profileFor(tv),
        );
        await pump(tester, fixture, tv: tv);
        expect(summary().didExceedMaxLines, isFalse);
        expect(more, findsNothing);
        setBoldText(tester);
        await tester.pumpAndSettle();
        expect(summary().didExceedMaxLines, isTrue);
        expect(more, findsOneWidget);
        if (tv) {
          await key(tester, LogicalKeyboardKey.arrowUp);
          expect(focusLabel(), 'Player moreInfo');
          await key(tester, LogicalKeyboardKey.select);
          expect(fixture.player.overlay, PlayerOverlay.programInfo);
          expect(focusLabel(), 'More info reading');
        }
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
      });
    }

    testWidgets('returns to a More info that needs scrolling to', (
      tester,
    ) async {
      final fixture = reading();
      await pump(tester, fixture, size: const Size(800, 600), scale: 1.6);
      final shelf = find.ancestor(of: more, matching: find.byType(Scrollable));
      expect(shelf, findsOneWidget);
      // What is drawn, without the padding around it.
      final button = find.descendant(of: more, matching: find.byType(Material));
      expect(
        _drawnRect(tester, button).bottom,
        greaterThan(_drawnRect(tester, shelf).bottom),
      );
      await tabToMoreInfo(tester);
      await key(tester, LogicalKeyboardKey.enter);
      expect(fixture.player.overlay, PlayerOverlay.programInfo);
      await key(tester, LogicalKeyboardKey.escape);
      expect(focusLabel(), 'Player moreInfo');
      expect(
        _drawnRect(tester, button).bottom,
        lessThanOrEqualTo(_drawnRect(tester, shelf).bottom + .1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });

    testWidgets('reads by key, wheel and scrollbar', (tester) async {
      final fixture = reading();
      await pump(tester, fixture);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(position(tester).maxScrollExtent, greaterThan(200));
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(position(tester).pixels, 48);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(scroll),
          scrollDelta: const Offset(0, 60),
        ),
      );
      await tester.pumpAndSettle();
      final wheeled = position(tester).pixels;
      expect(wheeled, greaterThan(48));
      final bar = _drawnRect(
        tester,
        find.byKey(const Key('player-more-info-scrollbar')),
      );
      await tester.dragFrom(
        Offset(bar.right - 3, bar.top + 40),
        const Offset(0, 80),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(position(tester).pixels, greaterThan(wheeled));
      expect(fixture.player.overlay, PlayerOverlay.programInfo);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });

    testWidgets('a new program starts at the top and may retire the button', (
      tester,
    ) async {
      var now = DateTime(2026, 1, 15, 12);
      final fixture = _Fixture(
        PlayerState.playing,
        guideClock: () => now,
        shortPrograms: true,
        preferClearLogos: false,
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 1),
          summary: List.filled(80, 'A complete program synopsis.').join(' '),
        ),
      );
      // The clock, not a tuned position, moves this channel on.
      await pump(tester, fixture, tune: false);
      await tester.tap(more);
      await tester.pumpAndSettle();
      final first = fixture.player.currentProgram!.id;
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      now = now.add(const Duration(minutes: 45));
      fixture.guide.playToNow();
      await tester.pumpAndSettle();
      expect(fixture.player.currentProgram!.id, isNot(first));
      expect(fixture.player.overlay, PlayerOverlay.programInfo);
      expect(position(tester).pixels, 0);
      // The next program has no long details, so Close takes the focus.
      await key(tester, LogicalKeyboardKey.escape);
      expect(fixture.player.overlay, PlayerOverlay.nowPlaying);
      expect(more, findsNothing);
      expect(focusLabel(), 'Player close');
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
    });

    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('keeps the badge clear and cast reachable $size $scale', (
          tester,
        ) async {
          final fixture = reading();
          await pump(tester, fixture, size: size, scale: scale);
          expect(more, findsOneWidget);
          expect(
            _drawnRect(
              tester,
              find.byKey(const Key('player-now-playing-collapse')),
            ).top,
            greaterThanOrEqualTo(
              _drawnRect(
                tester,
                find.byKey(const Key('player-osd-channel-bug')),
              ).bottom,
            ),
          );
          final details = find.byKey(const Key('player-now-playing-details'));
          final fourth = find.byKey(
            const ValueKey('player-now-playing-cast-role-3'),
          );
          await tester.ensureVisible(fourth);
          await tester.pumpAndSettle();
          expect(
            _drawnRect(tester, fourth).bottom,
            lessThanOrEqualTo(_drawnRect(tester, details).bottom + .5),
          );
          expect(
            _drawnRect(tester, details).bottom,
            lessThanOrEqualTo(
              _drawnRect(
                tester,
                find.byKey(const Key('player-osd-action-groups')),
              ).top,
            ),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.dispose();
        });
      }
    }
  });
}

const _handheldPlayerProfile = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);

Future<void> _pumpHandheldPlayer(
  WidgetTester tester,
  _Fixture fixture, {
  double scale = 1,
  VoidCallback? onGuide,
  bool shell = false,
  TextScaler? scaler,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme:
          theme ??
          LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: FormFactor.handheld,
          ),
      builder: (context, child) => DeviceProfileScope(
        profile: _handheldPlayerProfile,
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: scaler ?? TextScaler.linear(scale)),
          child: LineupCanvas(child: child!),
        ),
      ),
      home: shell
          ? LineupShell(
              player: fixture.native,
              controller: fixture.lineup,
              profile: _handheldPlayerProfile,
              initialMediaPath: 'file:///fixture.mp4',
            )
          : PlayerView(controller: fixture.player, openGuide: onGuide ?? () {}),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _handheldPlayerTarget(
  WidgetTester tester,
  Finder target,
  String label,
) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  final rect = tester.getRect(target);
  expect(rect.width, greaterThanOrEqualTo(47.99), reason: label);
  expect(rect.height, greaterThanOrEqualTo(47.99), reason: label);
  final nodes = find.semantics
      .byPredicate(
        (node) =>
            !node.isInvisible &&
            !node.isMergedIntoParent &&
            (node.label == label || node.getSemanticsData().tooltip == label),
      )
      .evaluate();
  expect(nodes, hasLength(1), reason: label);
  final node = nodes.single;
  expect(
    node.getSemanticsData().hasAction(SemanticsAction.tap),
    isTrue,
    reason: label,
  );
  var bounds = node.rect;
  for (
    SemanticsNode? current = node;
    current != null;
    current = current.parent
  ) {
    if (current.transform case final transform?) {
      bounds = MatrixUtils.transformRect(transform, bounds);
    }
  }
  expect(bounds.width, greaterThanOrEqualTo(47.99), reason: label);
  expect(bounds.height, greaterThanOrEqualTo(47.99), reason: label);
}

void _expectUnbrokenPlayerWords(WidgetTester tester, Finder text) =>
    expectHandheldWords([tester.renderObject<RenderParagraph>(text)]);

class _Fixture {
  _Fixture(
    PlayerState state, {
    DeviceProfile profile = desktopProfile,
    bool failLoad = false,
    bool failStop = false,
    bool failControls = false,
    bool failTrackSelect = false,
    bool blockLoad = false,
    List<PlayerTrack> tracks = const [],
    int channelCount = 1,
    Duration? overlayTimeout,
    bool richProgram = false,
    bool preferClearLogos = true,
    bool dvrControlsEnabled = false,
    bool failArtwork = false,
    Uint8List? artworkBytes,
    bool blockArtwork = false,
    bool shortPrograms = false,
    bool longNextTitle = false,
    bool failSchedule = false,
    ChannelItem? richItemOverride,
    DateTime Function()? guideClock,
    DateTime Function()? playerClock,
    Duration nativePosition = const Duration(minutes: 10),
    Duration nativeDuration = const Duration(hours: 1),
    PlayerTelemetry nativeTelemetry = const PlayerTelemetry(),
  }) {
    lineup = _Lineup(
      channelCount,
      richProgram: richProgram,
      preferClearLogos: preferClearLogos,
      dvrControlsEnabled: dvrControlsEnabled,
      failArtwork: failArtwork,
      artworkBytes: artworkBytes,
      blockArtwork: blockArtwork,
      shortPrograms: shortPrograms,
      longNextTitle: longNextTitle,
      richItemOverride: richItemOverride,
      anchorNow: guideClock?.call(),
    );
    guide = GuideController(
      lineup: lineup,
      clock: guideClock,
      loadSchedule: (channel) async {
        scheduleLoads.add(channel.id);
        if (failSchedule) throw StateError('Synthetic schedule failure');
        return buildSchedule(
          (channel.source as ManualSource).items,
          mode: channel.playbackMode,
          seed: channel.shuffleSeed,
        );
      },
    )..requestViewport(0, 1);
    native = _Native(
      state,
      profile: profile,
      failLoad: failLoad,
      failStop: failStop,
      failControls: failControls,
      failTrackSelect: failTrackSelect,
      blockLoad: blockLoad,
      tracks: tracks,
      positionValue: nativePosition,
      durationValue: nativeDuration,
      telemetryValue: nativeTelemetry,
    );
    player = PlayerCoordinator(
      player: native,
      lineup: lineup,
      guide: guide,
      overlayTimeout: overlayTimeout,
      clock: playerClock,
      controlsHandheldPresentation: profile.isHandheld,
      resumeOnInactive: profile.isHandheld,
    );
  }

  final scheduleLoads = <String>[];
  late final _Lineup lineup;
  late final GuideController guide;
  late final _Native native;
  late final PlayerCoordinator player;

  void dispose() {
    player.dispose();
    guide.dispose();
    lineup.dispose();
  }
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance() + .05;
  final b = second.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

class _Lineup extends LineupController {
  Future<List<PlexCastMember>?> Function(String)? castHandler;
  final castRequests = <String>[];
  @override
  Future<List<PlexCastMember>?> castForItem(
    String itemId, {
    Future<void>? cancelled,
  }) async {
    castRequests.add(itemId);
    return castHandler?.call(itemId);
  }

  factory _Lineup(
    int channelCount, {
    LineupScenario? scenario,
    bool richProgram = false,
    bool preferClearLogos = true,
    bool dvrControlsEnabled = false,
    bool failArtwork = false,
    Uint8List? artworkBytes,
    bool blockArtwork = false,
    bool shortPrograms = false,
    bool longNextTitle = false,
    ChannelItem? richItemOverride,
    DateTime? anchorNow,
  }) {
    final initialChannels = List.generate(
      channelCount,
      (index) => Channel(
        id: index == 0 ? 'channel' : 'channel-$index',
        number: 7 + index,
        name: index == 0 ? 'Channel' : 'Channel $index',
        source: ManualSource([
          if (index == 0 && richItemOverride != null)
            richItemOverride
          else
            _fixtureItem(
              index,
              rich: richProgram,
              duration: shortPrograms
                  ? const Duration(hours: 1)
                  : const Duration(hours: 24),
            ),
          if (shortPrograms)
            _fixtureItem(
              index,
              rich: richProgram,
              suffix: '-next',
              title: longNextTitle
                  ? 'A deliberately long synthetic next program title that must remain ellipsized'
                  : null,
              duration: const Duration(hours: 1),
            ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: (anchorNow ?? DateTime.now()).subtract(
          shortPrograms
              ? const Duration(minutes: 30)
              : const Duration(hours: 1),
        ),
        shuffleSeed: index + 1,
      ),
      growable: false,
    );

    return _Lineup._(
      failArtwork,
      artworkBytes,
      blockArtwork,
      (scenario ?? const LineupScenario()).withDefaults(
        LineupScenario(
          channels: initialChannels,
          currentChannelId: initialChannels.firstOrNull?.id,
          settings: LineupSettings(
            preferClearLogos: preferClearLogos,
            dvrControlsEnabled: dvrControlsEnabled,
          ),
          stage: SetupStage.ready,
        ),
      ),
    );
  }

  _Lineup._(
    this.failArtwork,
    this.artworkBytes,
    this.blockArtwork,
    LineupScenario scenario,
  ) : super(
        store: MemoryAppStore(clientId: 'test'),
        credentials: MemoryCredentialStore(),
        plex: PlexClient(
          clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
        ),
        scenario: scenario,
      );

  final artworkRequests = <Uri>[];
  final portraitSizes = <Uri, ({int? width, int? height})>{};
  final bool failArtwork;
  final Uint8List? artworkBytes;
  final bool blockArtwork;
  final artworkCompletions = <Uri, Completer<Uint8List?>>{};
  int _contentGeneration = 0;

  @override
  int get contentGeneration => _contentGeneration;

  @override
  Future<Uint8List?> artworkForPath(Uri path, {int? width, int? height}) async {
    artworkRequests.add(path);
    if (width != null || height != null) {
      portraitSizes[path] = (width: width, height: height);
    }
    if (failArtwork) return null;
    if (blockArtwork) {
      return (artworkCompletions[path] ??= Completer<Uint8List?>()).future;
    }
    return artworkBytes ??
        (path.path.contains('/logo') ? _fixtureLogoArtwork : _fixtureArtwork);
  }

  void replaceArtwork(String tag, {bool bumpGeneration = false}) {
    final channel = channels.first;
    fixtureActor.replaceChannels([
      Channel(
        id: channel.id,
        number: channel.number,
        name: channel.name,
        source: ManualSource([
          _fixtureItem(
            0,
            rich: true,
            artworkTag: tag,
            duration: const Duration(hours: 24),
          ),
        ]),
        playbackMode: channel.playbackMode,
        anchor: channel.anchor,
        shuffleSeed: channel.shuffleSeed,
      ),
    ]);
    if (bumpGeneration) _contentGeneration++;
    notifyListeners();
  }

  void removeFirstChannel() {
    fixtureActor.replaceChannels(channels.skip(1).toList());
    notifyListeners();
  }

  void bumpContentGeneration() {
    _contentGeneration++;
    notifyListeners();
  }

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async => buildSchedule(
    (channel.source as ManualSource).items,
    mode: channel.playbackMode,
    seed: channel.shuffleSeed,
  );

  bool multipart = false;
  Future<LineupPlaybackRequest> Function()? recover;

  @override
  LineupPlaybackRequest playbackFor(String itemId) =>
      LineupPlaybackRequest.parts([
        if (multipart) ...[
          LineupPlaybackPart(
            uri: Uri.parse('lineup-test://$itemId/1'),
            duration: const Duration(minutes: 30),
          ),
          LineupPlaybackPart(
            uri: Uri.parse('lineup-test://$itemId/2'),
            duration: const Duration(minutes: 30),
          ),
        ] else
          LineupPlaybackPart(uri: Uri.parse('lineup-test://$itemId')),
      ], authorizationRecovery: recover);
}

ChannelItem _fixtureItem(
  int index, {
  required bool rich,
  String suffix = '',
  String artworkTag = '',
  String? title,
  String? summary,
  bool includeClearLogo = true,
  String? dynamicRange,
  required Duration duration,
  List<ChannelCastMember> cast = const [],
}) => ChannelItem(
  id: '${index == 0 ? 'program' : 'program-$index'}$suffix',
  title:
      title ??
      (suffix.isEmpty
          ? (index == 0 ? 'Program' : 'Program $index')
          : 'Replacement Program'),
  duration: duration,
  showTitle: rich ? 'Lineup Stories' : null,
  poster: rich ? Uri.parse('/library/metadata/test/poster$artworkTag') : null,
  backdrop: rich
      ? Uri.parse('/library/metadata/test/backdrop$artworkTag')
      : null,
  clearLogo: rich && includeClearLogo
      ? Uri.parse('/library/metadata/test/logo$artworkTag')
      : null,
  summary: rich
      ? summary ?? 'A synthetic synopsis for deterministic tests.'
      : null,
  contentRating: rich ? 'TV-14' : null,
  genres: rich ? const ['Drama', 'Adventure'] : const [],
  year: rich ? 2026 : null,
  seasonNumber: rich ? 2 : null,
  episodeNumber: rich ? 6 : null,
  resolution: rich ? '1080p' : null,
  dynamicRange: dynamicRange,
  videoCodec: rich ? 'h264' : null,
  cast: cast,
);

final _fixtureCast = [
  ChannelCastMember(
    name: 'Avery Vale',
    role: 'Detective Rowan',
    portrait: Uri.parse('/library/metadata/test/cast-avery'),
  ),
  ChannelCastMember(
    name: 'Mina Park',
    role: 'Dr. Lena Quill',
    portrait: Uri.parse('/library/metadata/test/cast-mina'),
  ),
  ChannelCastMember(
    name: 'Solomon Reed',
    role: 'Arthur Bell',
    portrait: Uri.parse('/library/metadata/test/cast-solomon'),
  ),
  ChannelCastMember(
    name: 'Clara Wynn',
    role: 'June Mercer',
    portrait: Uri.parse('/library/metadata/test/cast-clara'),
  ),
  ChannelCastMember(name: 'Noa Bell', role: 'Evelyn Shaw'),
  ChannelCastMember(name: 'Theo March', role: 'Deputy Ames'),
  ChannelCastMember(name: 'Imani Cross', role: 'Nora Venn'),
];

Future<void> _settleNowPlayingArtwork(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}

Future<double> _paintedIconRight(WidgetTester tester, Finder icon) async {
  final text = find.descendant(of: icon, matching: find.byType(RichText));
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
  )..layout(maxWidth: paragraph.size.width);
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), Offset.zero);
  final picture = recorder.endRecording();
  final image = await tester.runAsync(
    () => picture.toImage(
      paragraph.size.width.ceil(),
      paragraph.size.height.ceil(),
    ),
  );
  final pixels = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  var right = -1;
  for (var y = 0; y < image!.height; y++) {
    for (var x = 0; x < image.width; x++) {
      if (pixels!.getUint8((y * image.width + x) * 4 + 3) >= 32) {
        right = math.max(right, x);
      }
    }
  }
  expect(right, greaterThanOrEqualTo(0));
  final drawn = _drawnRect(tester, text);
  final scale = drawn.width / paragraph.size.width;
  image.dispose();
  picture.dispose();
  painter.dispose();
  return drawn.left + (right + 1) * scale;
}

String _statusLabelForTest(PlayerState state) => switch (state) {
  PlayerState.loading => 'Loading',
  PlayerState.unsupported => 'Unsupported',
  _ => throw ArgumentError.value(state),
};

class _Native implements NativePlayer {
  @override
  final ValueNotifier<SubtitleCues> subtitleCues = ValueNotifier<SubtitleCues>(
    const SubtitleCues.empty(),
  );
  @override
  Future<void> setSubtitlePresentation({
    required double scale,
    required double imageRaise,
    required bool lineupDrawsStyled,
  }) async {}

  _Native(
    PlayerState state, {
    DeviceProfile profile = desktopProfile,
    this.failLoad = false,
    this.failStop = false,
    this.failControls = false,
    this.failTrackSelect = false,
    this.blockLoad = false,
    List<PlayerTrack> tracks = const [],
    this.positionValue = const Duration(minutes: 10),
    this.durationValue = const Duration(hours: 1),
    this.telemetryValue = const PlayerTelemetry(),
  }) : capabilities = PlayerCapabilities.forHost(profile.host),
       status = PlayerStatus(
         state: state,
         message: state == PlayerState.unsupported
             ? 'Playback is unavailable on macOS.'
             : 'Playing',
       ) {
    _tracks = tracks;
  }

  bool failLoad;
  bool failStop;
  final bool failControls;
  final bool failTrackSelect;
  final bool blockLoad;
  final Duration positionValue;
  final Duration durationValue;
  final PlayerTelemetry telemetryValue;
  final loadStarted = Completer<void>();
  final _loadCompletion = Completer<void>();
  final _events = StreamController<PlayerEvent>.broadcast();
  int transportCommands = 0;
  final pausedValues = <bool>[];
  final startPausedValues = <bool>[];
  bool emitControlEvents = false;
  int? lastLoadGeneration;

  void emitState(
    PlayerState state, {
    Duration? at,
    String failureCode = 'synthetic',
    int? httpStatus,
    bool recoverable = true,
  }) {
    _events.add(
      PlayerEvent(
        status: PlayerStatus(
          state: state,
          message: state.name,
          recoverable: recoverable,
          failureCode: state == PlayerState.error ? failureCode : null,
          httpStatus: httpStatus,
        ),
        position: at ?? position,
        duration: duration,
        telemetry: telemetry,
        tracks: tracks,
        generation: lastLoadGeneration,
      ),
    );
  }

  int loadCalls = 0;
  final fullscreenValues = <bool>[];
  Completer<void>? fullscreenCommandGate;
  final selectedTracks = <(PlayerTrackType, int?)>[];

  @override
  final PlayerStatus status;
  @override
  Duration get position => positionValue;
  @override
  Duration get duration => durationValue;
  @override
  PlayerTelemetry get telemetry => telemetryValue;
  @override
  List<PlayerTrack> get tracks => _tracks;
  late List<PlayerTrack> _tracks;
  @override
  Stream<PlayerEvent> get events => _events.stream;
  @override
  DisplayMatchingReport get displayReport =>
      const DisplayMatchingReport.initial();
  final _displayReports = StreamController<DisplayMatchingReport>.broadcast();
  @override
  Stream<DisplayMatchingReport> get displayReports => _displayReports.stream;
  void emitDisplay(DisplayMatchingReport report) => _displayReports.add(report);
  @override
  bool fullscreen = false;
  @override
  PlayerCapabilities capabilities;
  final _fullscreenChanges = StreamController<bool>.broadcast(sync: true);
  @override
  Stream<bool> get fullscreenChanges => _fullscreenChanges.stream;
  void emitFullscreen(bool observed) {
    fullscreen = observed;
    if (!_fullscreenChanges.isClosed) _fullscreenChanges.add(observed);
  }

  @override
  Future<MediaCapabilities> mediaCapabilities() async =>
      MediaCapabilities.desktop;

  @override
  Future<void> initialize() async {}
  @override
  Future<void> load(
    Uri media, {
    String? plexToken,
    int? generation,
    bool startPaused = false,
    Duration? startPosition,
    LoadKind kind = LoadKind.direct,
    NativeSessionPlaylist? sessionPlaylist,
  }) async {
    loadCalls++;
    startPausedValues.add(startPaused);
    lastLoadGeneration = generation;
    if (failLoad) throw const PlayerUnavailable('synthetic load failure');
    if (blockLoad) {
      if (!loadStarted.isCompleted) loadStarted.complete();
      await _loadCompletion.future;
    }
    if (startPaused) {
      _events.add(
        PlayerEvent(
          status: const PlayerStatus(
            state: PlayerState.paused,
            message: 'Paused',
          ),
          position: position,
          duration: duration,
          telemetry: telemetry,
          tracks: tracks,
          generation: generation,
        ),
      );
    }
  }

  @override
  Future<void> setDisplayMatching(DisplayMatchingRequest request) async {}

  void completeLoad() {
    if (!_loadCompletion.isCompleted) _loadCompletion.complete();
  }

  @override
  Future<void> play() async {
    transportCommands++;
    pausedValues.add(false);
    if (emitControlEvents) emitState(PlayerState.playing);
    if (failControls) {
      throw const PlayerUnavailable(
        'Synthetic play failure.',
        failureCode: 'command_error',
      );
    }
  }

  @override
  Future<void> pause() async {
    transportCommands++;
    pausedValues.add(true);
    if (emitControlEvents) emitState(PlayerState.paused);
    if (failControls) {
      throw const PlayerUnavailable(
        'Synthetic pause failure.',
        failureCode: 'command_error',
      );
    }
  }

  @override
  Future<void> seek(Duration position, {SeekMode mode = SeekMode.exact}) async {
    transportCommands++;
  }

  final videoRects = <PlayerVideoRect>[];
  @override
  Future<void> setVideoRect(PlayerVideoRect rect) async {
    videoRects.add(rect);
  }

  @override
  Future<void> setFullscreen(bool fullscreen) async {
    fullscreenValues.add(fullscreen);
    final gate = fullscreenCommandGate;
    if (gate != null) await gate.future;
    emitFullscreen(fullscreen);
  }

  @override
  Future<void> selectTrack(PlayerTrackType type, int? id) async {
    selectedTracks.add((type, id));
    if (failTrackSelect) throw StateError('synthetic track failure');
  }

  void emitTracks(List<PlayerTrack> tracks) {
    _tracks = List.unmodifiable(tracks);
    _events.add(
      PlayerEvent(
        status: status,
        position: position,
        duration: duration,
        telemetry: telemetry,
        tracks: _tracks,
        tracksUpdated: true,
        generation: lastLoadGeneration,
      ),
    );
  }

  @override
  Future<void> setVolume(double volume) async {}
  int stopCalls = 0;
  Completer<void>? stopGate;
  @override
  Future<void> stop() async {
    stopCalls++;
    if (stopGate != null) await stopGate!.future;
    if (failStop) throw const PlayerUnavailable('Synthetic stop failure.');
  }

  @override
  Future<void> dispose() async {
    await _events.close();
    await _displayReports.close();
    await _fullscreenChanges.close();
  }
}

Future<List<int>> _miniGuideScrimAlpha(
  WidgetTester tester,
  Finder finder,
  List<double> sampleY,
) async {
  final custom = tester.widget<CustomPaint>(finder);
  final size = tester.getSize(finder);
  final recorder = ui.PictureRecorder();
  custom.painter!.paint(Canvas(recorder), size);
  final picture = recorder.endRecording();
  final alpha = await tester.runAsync(() async {
    final width = size.width.ceil();
    final image = await picture.toImage(width, (size.height + 55).ceil());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return [
      for (final y in sampleY) bytes!.getUint8(y.floor() * width * 4 + 3),
    ];
  });
  picture.dispose();
  return alpha!;
}

Rect _drawnRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

Size _drawnSize(WidgetTester tester, Finder finder) =>
    _drawnRect(tester, finder).size;

/// An excluded origin can still have a local node. Walk from the view's root
/// through Flutter's accessibility traversal to prove the overlay is reachable.
Future<void> _showReachableTooltip(WidgetTester tester, String message) async {
  expect(
    tester.semantics.simulatedAccessibilityTraversal().where(
      (node) => node.label == message,
    ),
    isEmpty,
  );
  final tooltip = find.byElementPredicate(
    (element) =>
        element.widget is Tooltip &&
        (element.widget as Tooltip).message == message &&
        TooltipVisibility.of(element),
  );
  expect(tooltip, findsOneWidget);
  expect(tester.state<TooltipState>(tooltip).ensureTooltipVisible(), isTrue);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  final overlay = tester.semantics.simulatedAccessibilityTraversal().where(
    (node) => node.label == message,
  );
  expect(overlay, hasLength(1));
  expect(
    overlay.single.getSemanticsData().hasAction(SemanticsAction.tap),
    isFalse,
  );
}

Future<void> _r2Capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['R2_CAPTURE'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

typedef _Raster = ({Uint8List pixels, int width, int height});

Future<_Raster> _captureBoundaryPixels(
  WidgetTester tester,
  GlobalKey key,
) async {
  final raster = await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final result = (
      pixels: bytes!.buffer.asUint8List(),
      width: image.width,
      height: image.height,
    );
    image.dispose();
    return result;
  });
  return raster!;
}

Rect? _cyanBounds(_Raster raster) {
  var left = raster.width;
  var top = raster.height;
  var right = -1;
  var bottom = -1;
  for (var y = 0; y < raster.height; y++) {
    for (var x = 0; x < raster.width; x++) {
      final index = (y * raster.width + x) * 4;
      final red = raster.pixels[index];
      final green = raster.pixels[index + 1];
      final blue = raster.pixels[index + 2];
      final alpha = raster.pixels[index + 3];
      if (red < 100 && green > 120 && blue > 120 && alpha > 100) {
        left = math.min(left, x);
        top = math.min(top, y);
        right = math.max(right, x);
        bottom = math.max(bottom, y);
      }
    }
  }
  return right < 0
      ? null
      : Rect.fromLTRB(left.toDouble(), top.toDouble(), right + 1, bottom + 1);
}

_Fixture _amendmentFixture({
  bool dvr = false,
  int channels = 1,
  DateTime Function()? now,
  bool short = false,
}) {
  final clock = now ?? () => DateTime(2026, 1, 15, 12);
  return _Fixture(
    PlayerState.playing,
    dvrControlsEnabled: dvr,
    channelCount: channels,
    guideClock: clock,
    playerClock: clock,
    shortPrograms: short,
    richItemOverride: _fixtureItem(
      0,
      rich: true,
      duration: Duration(hours: short ? 1 : 24),
      summary: List.filled(
        30,
        'Complete program details for reading.',
      ).join(' '),
      cast: List.generate(
        24,
        (i) => ChannelCastMember(name: 'Performer $i', role: 'Role $i'),
      ),
    ),
  );
}

Future<void> _openInfoForAmendment(
  WidgetTester tester,
  _Fixture fixture,
) async {
  await fixture.player.tune('channel');
  fixture.player.showNowPlaying();
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: profileFor(true).formFactor,
      ),
      builder: _playerTvCanvasBuilder,
      home: PlayerView(controller: fixture.player, openGuide: () {}),
    ),
  );
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await tester.pumpAndSettle();
}

Future<void> _expectInfoPaint(
  WidgetTester tester,
  GlobalKey captureKey,
  Finder reader, {
  required bool focused,
  required String name,
}) async {
  final rect = tester.getRect(reader);
  final box = tester.renderObject<RenderBox>(reader);
  final scale = rect.width / box.size.width;
  final sampleY = (rect.top + 20).floor();
  final pixels = (await tester.runAsync(() async {
    final image =
        await (captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    List<int> sample(double x) {
      final offset = (sampleY * image.width + x.floor()) * 4;
      return data.sublist(offset, offset + 4);
    }

    final values = {
      'bar': sample(rect.left + 2 * scale),
      'body': sample(rect.left + 12 * scale),
      'thumb': sample(rect.right - 2 * scale),
    };
    image.dispose();
    final directory = Platform.environment['R2_CAPTURE'];
    if (directory != null) {
      await File('$directory/$name.json').writeAsString(
        jsonEncode({
          'focused': focused,
          'scale': scale,
          'reader': [rect.left, rect.top, rect.right, rect.bottom],
          'sample_y': sampleY,
          'rgba': values,
        }),
      );
    }
    return values;
  }))!;
  expect(pixels['bar'], focused ? [233, 220, 195, 255] : [43, 38, 30, 255]);
  expect(pixels['body']!.take(3).reduce((a, b) => a + b), lessThan(100));
  if (focused) {
    expect(pixels['thumb'], [233, 220, 195, 255]);
  } else {
    expect(pixels['thumb'], isNot([233, 220, 195, 255]));
    expect(
      pixels['thumb']!.take(3).reduce((a, b) => a + b),
      greaterThan(pixels['body']!.take(3).reduce((a, b) => a + b)),
    );
  }
}

double _channelTagOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find
          .ancestor(
            of: find.byKey(const Key('player-osd-channel-bug')),
            matching: find.byType(Opacity),
          )
          .first,
    )
    .opacity;

Future<void> _captureChannelTag(
  WidgetTester tester,
  GlobalKey key,
  String name, {
  bool tv = false,
}) async {
  final directory = Platform.environment['CHANNEL_TAG_CAPTURE'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: tv ? 2 : 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
