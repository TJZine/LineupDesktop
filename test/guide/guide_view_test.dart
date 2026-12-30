import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderParagraph, RenderRepaintBoundary;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/native_video_surface.dart';

import '../support/material_tooltip.dart';
import '../support/ui_fixture.dart' show FixturePlayer;
import '../support/golden_test_support.dart' show loadPinnedTestFonts;
import '../support/test_doubles.dart';
import '../support/device_profile_test_support.dart';

import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
  'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
final _wideLogoPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAAAAAA+i0toAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
);
final _narrowLogoPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABQAAASwCAAAAADeIDU6AAAAWElEQVR4nO3IMQEAAAwCIPuX1gILsANO0kOklFJKKaWUUkoppZRSSimllFJKKaWUUkoppZRSSimllFJKKaWUUkoppZRSSimllFJKKaWUUkoppZRSSinl1xx/t2e0Ivf9MAAAAABJRU5ErkJggg==',
);
const _artI1LogoColor = Color(0xFF19E6D4);

Widget _guideCanvasBuilder(BuildContext context, Widget? child) {
  return DeviceProfileScope(
    profile: desktopProfile,
    child: LineupCanvas(child: child ?? const SizedBox.shrink()),
  );
}

Widget _desktopCanvasChild(Widget child) => DeviceProfileScope(
  profile: desktopProfile,
  child: LineupCanvas(child: child),
);

Widget _guideTvCanvasBuilder(BuildContext context, Widget? child) =>
    DeviceProfileScope(
      profile: tvProfile,
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

TransitionBuilder _guideCanvasBuilderFor(bool tv) =>
    (_, child) => DeviceProfileScope(
      profile: profileFor(tv),
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

void main() {
  tearDown(debugResetClearLogoCache);

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets('Guide non-TV capability ignores TV aliases on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final lineup = _Lineup(40);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final focus = FocusNode();
      var closes = 0;
      try {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: _guideCanvasBuilder,
            home: GuideView(
              controller: guide,
              focusNode: focus,
              onClose: (_, _) => closes++,
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        focus.requestFocus();
        await tester.pump();
        final before = guide.focusedChannelIndex;
        await tester.sendKeyEvent(
          LogicalKeyboardKey.channelDown,
          physicalKey: PhysicalKeyboardKey.escape,
          platform: 'android',
        );
        await tester.pumpAndSettle();
        expect(guide.focusedChannelIndex, before);
        await tester.sendKeyEvent(
          LogicalKeyboardKey.channelUp,
          physicalKey: PhysicalKeyboardKey.escape,
          platform: 'android',
        );
        await tester.pumpAndSettle();
        expect(guide.focusedChannelIndex, before);
        for (final key in [
          LogicalKeyboardKey.guide,
          LogicalKeyboardKey.info,
          LogicalKeyboardKey.contextMenu,
        ]) {
          await tester.sendKeyEvent(
            key,
            physicalKey: PhysicalKeyboardKey.escape,
            platform: 'android',
          );
          await tester.pumpAndSettle();
        }
        expect(closes, 0);
        await tester.sendKeyEvent(
          LogicalKeyboardKey.pageDown,
          platform: 'android',
        );
        await tester.pumpAndSettle();
        expect(guide.focusedChannelIndex, greaterThan(before));
        for (final key in [LogicalKeyboardKey.keyG, LogicalKeyboardKey.f2]) {
          await tester.sendKeyEvent(key, platform: 'android');
          await tester.pumpAndSettle();
        }
        expect(closes, 2);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.reset();
        focus.dispose();
        guide.dispose();
        lineup.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('TV Guide repeats navigation and tunes once per OK press', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 1, 15, 12, 15);
    final lineup = _Lineup(3, anchor: now.subtract(const Duration(hours: 1)));
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    final tuned = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideTvCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (id) async => tuned.add(id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(guide.focusedChannelId, 'channel-2');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(tuned, ['channel-2']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(tuned, ['channel-2', 'channel-2']);
  });

  // The width guard is form-factor-neutral by approved decision; cover the
  // desktop and Android handheld canvases so a profile branch cannot return.
  for (final (name, builder) in <(String, TransitionBuilder)>[
    ('desktop', _guideCanvasBuilder),
    (
      'Android handheld',
      (context, child) => DeviceProfileScope(
        profile: const DeviceProfile(
          host: TargetPlatform.android,
          formFactor: FormFactor.handheld,
        ),
        child: LineupCanvas(child: child ?? const SizedBox.shrink()),
      ),
    ),
  ]) {
    testWidgets('current Guide cell omits live marker below 19 cu on $name', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 720);
      addTearDown(tester.view.reset);
      final anchor = DateTime(2026, 10, 30, 12);
      final now = anchor.add(const Duration(minutes: 1));
      const duration = Duration(minutes: 3);
      final lineup = _Lineup(
        1,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
          channels: [
            Channel(
              id: 'live',
              number: 1,
              name: 'Live',
              source: ManualSource([
                ChannelItem(
                  id: 'current',
                  title: 'Current program',
                  duration: duration,
                ),
              ]),
              playbackMode: PlaybackMode.sequential,
              anchor: anchor,
              shuffleSeed: 0,
            ),
          ],
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: builder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final current = guide
          .row('live')
          .programs
          .singleWhere((p) => p.isCurrentAt(now));
      final cell = find.byKey(ValueKey(current.id));
      expect(cell, findsOneWidget);
      expect(
        find.descendant(
          of: cell,
          matching: find.byKey(const Key('guide-airing-dot')),
        ),
        findsNothing,
      );
      final semantics = tester.widget<Semantics>(
        find.descendant(of: cell, matching: find.byType(Semantics)).first,
      );
      expect(semantics.properties.label, endsWith(', currently airing'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Guide toolbar icons expose explicit accessible names', (
    tester,
  ) async {
    final lineup = _Lineup(1);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Earlier by 30 minutes', 'Later by 30 minutes']) {
      final node = tester.getSemantics(find.byTooltip(label));
      expect(node.label, label);
      expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
    }
    final later = tester.getSemantics(find.byTooltip('Later by 30 minutes'));
    expect(later.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await _openGuideSearch(tester);
    final search = find.byKey(const Key('guide-channel-search'));
    await tester.enterText(search, 'Channel');
    await tester.pumpAndSettle();
    final clear = find.byTooltip('Clear search');
    void expectExposedClearButton() {
      final buttons = tester.semantics.simulatedAccessibilityTraversal().where(
        (node) =>
            node.label == 'Clear search' &&
            node.getSemanticsData().flagsCollection.isButton &&
            node.getSemanticsData().hasAction(SemanticsAction.tap),
      );
      expect(buttons, hasLength(1));
      for (
        var ancestor = buttons.single.parent;
        ancestor != null;
        ancestor = ancestor.parent
      ) {
        expect(
          ancestor.getSemanticsData().flagsCollection.isTextField,
          isFalse,
          reason: 'macOS exposes native text fields as leaves',
        );
      }
    }

    expectExposedClearButton();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(clear));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Clear search'), findsOneWidget);
    expectExposedClearButton();
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
  }, semanticsEnabled: true);
  test('full-bleed layout and row snapping use the whole viewport', () {
    for (final size in const [
      Size(1280, 720),
      Size(1920, 1080),
      Size(1920, 1200),
      Size(2560, 1440),
      Size(3440, 1440),
    ]) {
      final canvas = size / LineupCanvas.scaleFor(size);
      final policy = GuideLayoutPolicy.forSize(canvas, hasPicture: true);
      expect(policy.padding, 0);
      expect(GuideLayoutPolicy.availableWidth(canvas), canvas.width);
      final row = policy.rowHeight;
      expect(
        GuideLayoutPolicy.snapRowOffset(row * 2.4, row, row * 10),
        closeTo(row * 2, .000001),
      );
      expect(
        GuideLayoutPolicy.snapRowOffset(row * 2.6, row, row * 10),
        closeTo(row * 3, .000001),
      );
      expect(GuideLayoutPolicy.snapRowOffset(-row, row, row * 10), 0);
      expect(
        GuideLayoutPolicy.endSpace(row * 5.25, row),
        closeTo(row / 4, .001),
      );
      for (var rows = 1; rows <= 12; rows++) {
        // An exact fit divides back with a rounding error now and then.
        final viewport = row * rows;
        expect(
          GuideLayoutPolicy.endSpace(viewport, viewport / rows),
          closeTo(0, .001),
        );
      }
      expect(GuideLayoutPolicy.endSpace(row * .9, row), 0);
      expect(
        GuideLayoutPolicy.snapRowOffset(row * 20, row, row * 10),
        closeTo(row * 10, .000001),
      );
    }
  });

  testWidgets(
    'Guide rows fill the bottom and snap wheel, scrollbar, focus and page movement',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.utc(2026, 1, 15, 3, 17);
      final anchor = DateTime.utc(2026, 1, 14, 3, 20);
      for (final (size, textScale, rowCount) in [
        (const Size(1280, 720), 1.0, 5),
        (const Size(1920, 1080), 1.0, 5),
        (const Size(1920, 1200), 1.0, 6),
        (const Size(2560, 1440), 1.0, 5),
        (const Size(3440, 1440), 1.0, 5),
        (const Size(1920, 1080), 1.5, 5),
      ]) {
        tester.view.physicalSize = size;
        final lineup = _Lineup(40, anchor: anchor);
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (c) async => _schedule(c),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel)
                .copyWith(platform: TargetPlatform.windows),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: _desktopCanvasChild(child!),
            ),
            home: GuideView(
              controller: guide,
              pictureInPicture: const SizedBox.expand(),
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final finder = find.byKey(const Key('guide-schedule-list'));
        final list = tester.widget<ListView>(finder);
        final row = list.itemExtent!;
        ScrollPosition position() => list.controller!.position;
        void expectSnapped() => expect(
          position().pixels / row,
          closeTo((position().pixels / row).round(), .000001),
          reason: '$size text=$textScale',
        );
        final bounds = _drawnRect(tester, finder);
        expect(bounds.left, closeTo(0, .001));
        expect(bounds.right, closeTo(size.width, .001));
        expect(bounds.bottom, closeTo(size.height, .001));
        expect(tester.getSize(finder).height / row, closeTo(rowCount, .000001));
        final controls = _drawnRect(
          tester,
          find.byKey(const Key('guide-control-content')),
        );
        final inset = 12 * LineupCanvas.scaleFor(size);
        final merged = find
            .byKey(const Key('guide-search-button'))
            .evaluate()
            .isNotEmpty;
        if (!merged) {
          expect(controls.left, closeTo(inset, .001));
          expect(controls.right, closeTo(size.width - inset, .001));
        } else {
          expect(controls.left, greaterThan(inset));
          expect(controls.bottom, lessThan(bounds.top));
        }
        expect(_drawnRect(tester, find.text('1')).left, closeTo(inset, .001));
        position().jumpTo(row * 2.4);
        await tester.pumpAndSettle();
        expect(position().pixels, closeTo(row * 2, .000001));
        expectSnapped();
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: bounds.center,
            scrollDelta: const Offset(0, 25),
          ),
        );
        await tester.pumpAndSettle();
        expect(position().pixels, closeTo(row * 3, .000001));
        expectSnapped();
        position().jumpTo(0);
        await tester.pumpAndSettle();
        final thumb = Offset(bounds.right - 4, bounds.top + 12);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: thumb - const Offset(24, 0));
        await mouse.moveTo(thumb);
        await tester.pumpAndSettle();
        await mouse.down(thumb);
        await mouse.moveBy(const Offset(0, 50));
        await tester.pump();
        await mouse.moveBy(const Offset(0, 50));
        await mouse.up();
        await mouse.removePointer();
        await tester.pumpAndSettle();
        expect(position().pixels, greaterThan(0));
        expectSnapped();
        for (var i = 0; i < 15; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expectSnapped();
        }
        final beforeChannel = guide.focusedChannelIndex;
        await tester.sendKeyEvent(LogicalKeyboardKey.channelDown);
        await tester.pumpAndSettle();
        // This is the desktop canvas: remote aliases do not act like PageDown.
        expect(guide.focusedChannelIndex, beforeChannel);
        await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
        await tester.pumpAndSettle();
        expect(guide.focusedChannelIndex, beforeChannel);
        final beforePage = guide.focusedChannelIndex;
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(guide.focusedChannelIndex, beforePage + rowCount);
        expectSnapped();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pumpAndSettle();
        expectSnapped();
        position().jumpTo(position().maxScrollExtent);
        await tester.pumpAndSettle();
        expectSnapped();
        expect(position().pixels, closeTo(position().maxScrollExtent, .000001));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        guide.dispose();
        lineup.dispose();
      }
    },
  );

  testWidgets(
    'hours trigger is plain text and search hint and input share the field center',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      for (final scale in [1.0, 1.5]) {
        final lineup = _Lineup(10);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (c) async => _schedule(c),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: _desktopCanvasChild(child!),
            ),
            home: GuideView(
              controller: guide,
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final hours = find.byKey(const Key('guide-hours'));
        expect(
          find.descendant(
            of: hours,
            matching: find.byType(LineupDropdownMenuRow),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: hours,
            matching: find.text('${guide.guideHours} hours'),
          ),
          findsOneWidget,
        );
        await _openGuideSearch(tester);
        final search = find.byKey(const Key('guide-channel-search'));
        final center = _drawnRect(tester, search).center.dy;
        final hint = find.descendant(
          of: search,
          matching: find.text('Search channels'),
        );
        final hintCenter = _drawnRect(tester, hint).center.dy;
        expect(
          hintCenter,
          closeTo(center, 1),
          reason: 'hint at text scale $scale',
        );
        await tester.enterText(search, 'Channel');
        await tester.pumpAndSettle();
        final editable = tester
            .state<EditableTextState>(
              find.descendant(of: search, matching: find.byType(EditableText)),
            )
            .renderEditable;
        final caret = editable.getLocalRectForCaret(
          const TextPosition(offset: 0),
        );
        final inputCenter = editable.localToGlobal(caret.center).dy;
        expect(
          inputCenter,
          closeTo(center, 1),
          reason: 'input at text scale $scale',
        );
        expect(inputCenter, closeTo(hintCenter, 1));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.tap(hours);
        await tester.pumpAndSettle();
        expect(find.byType(LineupDropdownMenuRow), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        guide.dispose();
        lineup.dispose();
      }
    },
  );

  testWidgets(
    'Guide PiP fills the L40 band and preserves native alignment across the matrix',
    (tester) async {
      addTearDown(tester.view.reset);
      for (final (size, textScale, expectedPicture, expectedInformationHeight)
          in const [
            (Size(1280.0, 720.0), 1.0, Size(358.4, 201.6), 201.6),
            (Size(1920.0, 1080.0), 1.0, Size(768.0, 432.0), 432.0),
            (Size(1920.0, 1200.0), 1.0, Size(768.0, 432.0), 432.0),
            (Size(2560.0, 1440.0), 1.0, Size(1024.0, 576.0), 576.0),
            (Size(3440.0, 1440.0), 1.0, Size(1024.0, 576.0), 576.0),
            (Size(3840.0, 2160.0), 1.0, Size(1536.0, 864.0), 864.0),
            (Size(1920.0, 1080.0), 1.5, Size(707.111111, 397.75), 397.75),
          ]) {
        for (final dpr in [1.0, 1.5]) {
          tester.view
            ..devicePixelRatio = dpr
            ..physicalSize = size * dpr;
          final lineup = _Lineup(20);
          final guide = GuideController(
            lineup: lineup,
            clock: () => DateTime.utc(2026, 1, 15, 3, 17),
            loadSchedule: (c) async => _schedule(c),
          );
          final player = _GuideBoundsPlayer();
          await tester.pumpWidget(
            MaterialApp(
              theme: LineupTheme.forName(LineupThemeName.emberSteel),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: _desktopCanvasChild(child!),
              ),
              home: GuideView(
                controller: guide,
                pictureInPicture: NativeVideoSurface(player: player),
                onClose: (_, _) {},
                onTune: (_) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          final aperture = _drawnRect(
            tester,
            find.byKey(const Key('guide-picture-in-picture')),
          );
          final clip = tester.widget<ClipRRect>(
            find.descendant(
              of: find.byKey(const Key('guide-picture-in-picture')),
              matching: find.byType(ClipRRect),
            ),
          );
          final radius = clip.borderRadius.resolve(TextDirection.ltr);
          expect(radius.topLeft, Radius.zero);
          expect(radius.bottomLeft, Radius.zero);
          expect(radius.topRight, const Radius.circular(12));
          expect(radius.bottomRight, const Radius.circular(12));
          final rect = player.rects.last;
          final canvasScale = LineupCanvas.scaleFor(size);
          final merged =
              tester
                  .getSize(find.byKey(const ValueKey('lineup-top-bar')))
                  .height ==
              72;
          final policy = GuideLayoutPolicy.forSize(
            size / canvasScale,
            hasPicture: true,
            textScale: textScale,
            mergedBar: merged,
          );
          final expectedBand = policy.showcaseHeight * canvasScale;
          final expectedAperture = Size(
            policy.pictureWidth * canvasScale,
            expectedBand,
          );
          expect(
            _drawnRect(
              tester,
              find.byKey(const Key('guide-information-area')),
            ).height,
            closeTo(merged ? expectedBand : expectedInformationHeight, .001),
            reason: '$size text=$textScale information height',
          );

          expect(
            aperture.width,
            closeTo(
              merged ? expectedAperture.width : expectedPicture.width,
              .001,
            ),
            reason: '$size text=$textScale DPR=$dpr',
          );
          expect(
            aperture.height,
            closeTo(
              merged ? expectedAperture.height : expectedPicture.height,
              .001,
            ),
            reason: '$size text=$textScale DPR=$dpr',
          );
          expect(aperture.left, closeTo(0, .001));
          expect(rect.left, closeTo(aperture.left, .001));
          expect(rect.top, closeTo(aperture.top, .001));
          expect(rect.width, closeTo(aperture.width, .001));
          expect(rect.height, closeTo(aperture.height, .001));
          expect(rect.scale, dpr);
          await tester.pumpWidget(const SizedBox.shrink());
          guide.dispose();
          lineup.dispose();
          await player.dispose();
        }
      }
    },
  );

  testWidgets(
    'short and long synopsis retain media facts in bounded small and enlarged Guide details',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final (size, textScale) in [
        (const Size(1280, 720), 1.0),
        (const Size(1920, 1080), 1.0),
        (const Size(1920, 1080), 1.5),
      ]) {
        tester.view.physicalSize = size;
        double? infoHeight;
        double? rowHeight;
        double? shortHeight;
        for (final summary in [
          'A signal arrives.',
          List.filled(80, 'A signal reaches the crew.').join(' '),
        ]) {
          final lineup = _Lineup(
            1,
            scenario: LineupScenario(
              settings: const LineupSettings(preferClearLogos: false),
            ),
          );
          final channel = lineup.channels.single;
          lineup.fixtureActor.replaceChannels([
            Channel(
              id: channel.id,
              number: 1,
              name: 'Drama',
              source: ManualSource([
                ChannelItem(
                  id: 'episode',
                  title: 'The Last Frequency',
                  showTitle: 'Signal House',
                  duration: const Duration(hours: 24),
                  summary: summary,
                  year: 2026,
                  genres: const ['Drama', 'Science Fiction'],
                  contentRating: 'TV-14',
                  resolution: '4k',
                  audioCodec: 'eac3',
                ),
              ]),
              playbackMode: PlaybackMode.sequential,
              anchor: channel.anchor,
              shuffleSeed: 1,
            ),
          ]);
          final guide = GuideController(
            lineup: lineup,
            loadSchedule: (c) async => _schedule(c),
          );
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: _desktopCanvasChild(child!),
              ),
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                largeFocusIndicators: false,
              ),
              home: GuideView(
                controller: guide,
                pictureInPicture: const ColoredBox(color: Colors.black),
                onClose: (_, _) {},
                onTune: (_) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          final synopsis = find.byKey(const Key('guide-program-synopsis'));
          expect(synopsis, findsOneWidget, reason: '$size, text $textScale');
          final text = tester.widget<Text>(synopsis);
          expect(text.maxLines, greaterThan(0));
          if (size == const Size(1920, 1080) && textScale == 1) {
            expect(text.maxLines, greaterThan(3));
          }
          expect(text.overflow, TextOverflow.ellipsis);
          final paragraph = tester.renderObject<RenderParagraph>(synopsis);
          final element = tester.element(synopsis);
          final natural = TextPainter(
            text: TextSpan(
              text: summary,
              style: DefaultTextStyle.of(element).style.merge(text.style),
            ),
            textScaler: MediaQuery.textScalerOf(element),
            textDirection: Directionality.of(element),
            maxLines: text.maxLines,
            ellipsis: '…',
          )..layout(maxWidth: tester.getSize(synopsis).width);
          expect(tester.getSize(synopsis).height, closeTo(natural.height, .1));
          natural.dispose();
          if (shortHeight == null) {
            shortHeight = tester.getSize(synopsis).height;
            expect(paragraph.didExceedMaxLines, isFalse);
          } else {
            expect(paragraph.didExceedMaxLines, isTrue);
            expect(tester.getSize(synopsis).height, greaterThan(shortHeight));
          }
          final area = find.byKey(const Key('guide-information-area'));
          final currentHeight = tester.getSize(area).height;
          final list = tester.widget<ListView>(
            find.byKey(const Key('guide-schedule-list')),
          );
          if (infoHeight == null) {
            infoHeight = currentHeight;
            rowHeight = list.itemExtent;
          } else {
            expect(currentHeight, infoHeight);
            expect(list.itemExtent, rowHeight);
          }
          expect(
            _detailsMetadata(tester),
            contains('2026 · Drama · Science Fiction'),
          );
          for (final badge in ['TV-14', '4K', 'EAC3']) {
            expect(find.text(badge), findsOneWidget);
          }
          final progressRect = tester.getRect(
            find.byKey(const Key('guide-program-progress')),
          );
          expect(
            tester.getRect(synopsis).bottom,
            lessThanOrEqualTo(progressRect.top),
          );
          await tester.ensureVisible(
            find.byKey(const Key('guide-program-badges')),
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .getRect(find.byKey(const Key('guide-program-badges')))
                .bottom,
            lessThan(progressRect.top),
          );
          await tester.ensureVisible(synopsis);
          await tester.pumpAndSettle();
          expect(synopsis.hitTestable(), findsOneWidget);
          expect(tester.getSize(area).height, infoHeight);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          guide.dispose();
          lineup.dispose();
        }
      }
    },
  );

  testWidgets(
    'enlarged Guide facts wrap with content at the start of each line and airtime spans the timing row',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final start = DateTime.utc(2026, 1, 15, 3, 12);
      final lineup = _Lineup(
        1,
        anchor: start,
        scenario: LineupScenario(
          settings: const LineupSettings(preferClearLogos: false),
        ),
      );
      final channel = lineup.channels.single;
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: channel.id,
          number: 2,
          name: 'Midnight Mysteries',
          source: const ManualSource([
            ChannelItem(
              id: 'signal',
              title: 'The Last Frequency',
              showTitle: 'Signal After Midnight',
              duration: Duration(minutes: 48),
              year: 2026,
              genres: ['Mystery', 'Drama', 'Thriller'],
              summary: 'A broadcast returns.',
            ),
          ]),
          playbackMode: channel.playbackMode,
          anchor: start,
          shuffleSeed: 1,
        ),
      ]);
      final guide = GuideController(
        lineup: lineup,
        clock: () => start.add(const Duration(minutes: 5)),
        loadSchedule: (c) async => _schedule(c),
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: _desktopCanvasChild(child!),
          ),
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final time = find.byKey(const Key('guide-program-meta'));
      final facts = find.byKey(const Key('guide-info-genres'));
      expect(tester.getRect(facts).bottom, lessThan(tester.getRect(time).top));
      expect(
        tester.widget<Text>(time).data!.replaceAll('\u00a0', ' '),
        '${_testRange(start, start.add(const Duration(minutes: 48)))} · 43m left',
      );
      expect(
        _detailsMetadata(tester),
        contains('2026 · Mystery · Drama · Thriller'),
      );
      for (final finder in [time, facts]) {
        final paragraph = tester.renderObject<RenderParagraph>(finder);
        final text = paragraph.text.toPlainText();
        final lines = <double, String>{};
        for (var offset = 0; offset < text.length; offset++) {
          final character = text.substring(offset, offset + 1);
          if (character.trim().isEmpty) continue;
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: offset + 1),
          );
          expect(boxes, isNotEmpty);
          final top = boxes.first.top;
          lines[top] = '${lines[top] ?? ''}$character';
        }
        expect(lines.length, finder == time ? 1 : greaterThan(1), reason: text);
        for (final line in lines.values) {
          expect(line.startsWith('·'), isFalse, reason: '$text: $line');
        }
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final (size, scale) in [
    (const Size(800, 600), 1.5),
    (const Size(1024, 768), 2.0),
  ]) {
    testWidgets(
      'short desktop Guide details can scroll to airtime $size at $scale',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        final now = DateTime.utc(2026, 1, 15, 15, 17);
        final lineup = _Lineup(
          40,
          anchor: now.subtract(const Duration(minutes: 17)),
        );
        final first = lineup.channels.first;
        lineup.fixtureActor.replaceChannels([
          Channel(
            id: first.id,
            number: first.number,
            name: first.name,
            playbackMode: first.playbackMode,
            anchor: first.anchor,
            shuffleSeed: first.shuffleSeed,
            source: const ManualSource([
              ChannelItem(
                id: 'short-band-program',
                title: 'Program 0',
                duration: Duration(hours: 24),
                summary: 'A synthetic synopsis for the short desktop band.',
              ),
            ]),
          ),
          ...lineup.channels.skip(1),
        ]);
        final load = Completer<void>();
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async {
            await load.future;
            return _schedule(channel);
          },
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: _desktopCanvasChild(child!),
            ),
            home: GuideView(
              controller: guide,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(const Key('guide-information-details')),
            matching: find.text('Loading schedule…'),
          ),
          findsOneWidget,
        );
        // Capture the loading layout separately so it cannot mask the loaded one.
        final placeholderException = tester.takeException();

        load.complete();
        await tester.pumpAndSettle();
        final time = find.byKey(const Key('guide-program-meta'));
        final progress = find.byKey(const Key('guide-program-progress'));
        expect(guide.focusedProgram, isNotNull);
        expect(time, findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'Loaded program details',
        );
        final viewport = find.byKey(const Key('guide-program-details-scroll'));
        expect(viewport, findsOneWidget);
        final airtime = tester.renderObject<RenderParagraph>(time);
        expect(airtime.maxLines, isNull);
        expect(airtime.didExceedMaxLines, isFalse);
        expect(airtime.text.toPlainText(), contains('23h 43m left'));
        expect(find.byKey(const Key('guide-program-synopsis')), findsOneWidget);
        expect(
          _drawnRect(tester, progress).top,
          greaterThan(_drawnRect(tester, viewport).bottom),
        );
        await tester.ensureVisible(progress);
        await tester.pumpAndSettle();
        expect(progress.hitTestable(), findsOneWidget);
        expect(
          _drawnRect(tester, time).bottom,
          lessThan(_drawnRect(tester, progress).top),
        );
        expect(placeholderException, isNull, reason: 'Loading placeholder');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('dense desktop keeps long merged facts within the timing row', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 1, 15, 3, 17);
    final lineup = _Lineup(2, anchor: now.subtract(const Duration(minutes: 5)));
    lineup.fixtureActor.replaceChannels([
      for (final channel in lineup.channels)
        Channel(
          id: channel.id,
          number: channel.number,
          name: channel.name,
          playbackMode: channel.playbackMode,
          anchor: channel.anchor,
          shuffleSeed: channel.shuffleSeed,
          source: ManualSource([
            ChannelItem(
              id: 'summary-${channel.id}',
              title: 'Synthetic program',
              duration: const Duration(minutes: 48),
              genres: channel.id == 'channel-0'
                  ? const [
                      'Long-form international culture and current affairs',
                      'Classic historical and archaeological documentaries',
                      'Independent science fiction and speculative fiction',
                    ]
                  : const [],
            ),
          ]),
        ),
    ]);
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final time = find.byKey(const Key('guide-program-meta'));
    expect(tester.widget<Text>(time).data, contains('Long-form'));
    expect(find.byKey(const Key('guide-info-genres')), findsNothing);
    expect(
      tester.renderObject<RenderParagraph>(time).didExceedMaxLines,
      isTrue,
    );
    final origin = tester.getTopLeft(time);

    guide.moveVertical(1);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(time).data, isNot(contains('Long-form')));
    expect(tester.getTopLeft(time), origin);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Guide detail time line follows start-inclusive and end-exclusive airing boundaries',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final start = DateTime.utc(2026, 1, 15, 3, 12);
      var now = start.add(const Duration(minutes: 5));
      final lineup = _Lineup(
        1,
        anchor: start,
        scenario: LineupScenario(
          settings: const LineupSettings(
            preferClearLogos: false,
            reduceMotion: true,
          ),
        ),
      );
      final old = lineup.channels.single;
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: old.id,
          number: 2,
          name: 'Midnight Mysteries',
          source: const ManualSource([
            ChannelItem(
              id: 'signal',
              title: 'The Last Frequency',
              showTitle: 'Signal After Midnight',
              duration: Duration(minutes: 48),
              year: 2026,
              genres: ['Mystery', 'Drama', 'Thriller'],
              summary: 'A broadcast returns.',
            ),
          ]),
          playbackMode: old.playbackMode,
          anchor: start,
          shuffleSeed: 1,
        ),
      ]);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (c) async => _schedule(c),
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: _guideCanvasBuilder,
            home: GuideView(
              controller: guide,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final program = guide.focusedProgram!;
        final end = start.add(const Duration(minutes: 48));
        expect(program.scheduled.start, start);
        expect(program.scheduled.end, end);
        final range = _testRange(start, end);
        final time = find.byKey(const Key('guide-program-meta'));
        final timeOrigin = tester.getTopLeft(time);
        for (final (at, suffix, progressLabel) in [
          (start.subtract(const Duration(seconds: 1)), ' · 48m', null),
          (start, ' · 48m left', '0m elapsed, 48m remaining'),
          (
            start.add(const Duration(minutes: 5)),
            ' · 43m left',
            '5m elapsed, 43m remaining',
          ),
          (
            end.subtract(const Duration(seconds: 1)),
            ' · 1m left',
            '47m elapsed, 1m remaining',
          ),
          (end, '', null),
          (end.add(const Duration(seconds: 1)), '', null),
        ]) {
          now = at;
          guide.focusProgram(program);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(time), timeOrigin);
          expect(
            tester.widget<Text>(time).data,
            '$range$suffix',
            reason: '$at',
          );
          expect(
            tester
                .widget<Text>(find.byKey(const Key('guide-info-genres')))
                .data,
            '2026 · Mystery · Drama · Thriller',
          );
          expect(
            find.byKey(const Key('guide-program-progress')),
            progressLabel == null ? findsNothing : findsOneWidget,
          );
          if (progressLabel != null) {
            expect(
              find.bySemanticsLabel(RegExp(RegExp.escape(progressLabel))),
              findsWidgets,
            );
          }
          expect(tester.takeException(), isNull);
        }
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'Guide identity uses the full companion width when synopsis is missing',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final lineup = _Lineup(
        1,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (c) async => _schedule(c),
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guide-program-synopsis')), findsNothing);
      final identity = tester.getRect(
        find.byKey(const Key('guide-program-identity')),
      );
      final progress = tester.getRect(
        find.byKey(const Key('guide-program-progress')),
      );
      expect(identity.left, progress.left);
      expect(identity.width, progress.width);
      expect(
        find.byKey(const Key('guide-clear-logo-fallback')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Guide details use companion columns and fitted cell times follow the episode',
    (tester) async {
      final now = DateTime.utc(2026, 1, 15, 3, 17);
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lineup = _Lineup(
        1,
        scenario: LineupScenario(
          settings: const LineupSettings(
            preferClearLogos: false,
            largeFocusIndicators: true,
          ),
        ),
      );
      final channel = lineup.channels.single;
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: channel.id,
          number: 1,
          name: 'Drama',
          source: const ManualSource([
            ChannelItem(
              id: 'episode',
              title: 'The Last Frequency',
              showTitle: 'Signal House',
              duration: Duration(hours: 24),
              year: 2026,
              genres: ['Drama', 'Science Fiction'],
              contentRating: 'TV-14',
              resolution: '4k',
              audioCodec: 'eac3',
              summary: 'A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew. A signal reaches the crew.',
            ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: now.subtract(const Duration(hours: 1)),
          shuffleSeed: 1,
        ),
      ]);
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (c) async => _schedule(c),
      );
      addTearDown(guide.dispose);
      for (final theme in LineupThemeName.values) {
        await tester.pumpWidget(
          MaterialApp(
            builder: _guideCanvasBuilder,
            theme: LineupTheme.forName(theme, largeFocusIndicators: true),
            home: GuideView(
              controller: guide,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final meta = find.byKey(const Key('guide-program-meta'));
        final progress = find.byKey(const Key('guide-program-progress'));
        final synopsis = find.byKey(const Key('guide-program-synopsis'));
        final identity = find.byKey(const Key('guide-program-identity'));
        expect(tester.getSize(progress).width, greaterThan(920));
        expect(
          tester.getSize(identity).width,
          closeTo((tester.getSize(progress).width - 32) * .5, .1),
        );
        expect(
          tester.getTopLeft(synopsis).dx,
          greaterThan(tester.getTopRight(identity).dx),
        );
        expect(
          tester.getTopLeft(synopsis).dy,
          closeTo(
            tester
                .getTopLeft(find.byKey(const Key('guide-clear-logo-fallback')))
                .dy,
            .1,
          ),
        );
        expect(tester.getTopLeft(meta).dx, tester.getTopLeft(progress).dx);
        final summary = tester.widget<Text>(synopsis);
        expect(
          tester.getSize(synopsis).width,
          lessThanOrEqualTo(34 * summary.style!.fontSize!),
        );
        expect(summary.maxLines, greaterThan(3));
        expect(summary.overflow, TextOverflow.ellipsis);
        final metadata = tester.widget<Text>(meta);
        expect(metadata.data, contains('left'));
        expect(
          _detailsMetadata(tester),
          contains('2026 · Drama · Science Fiction'),
        );
        final cell = find.byKey(ValueKey(guide.focusedProgram!.id));
        expect(
          find.descendant(
            of: cell,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  (w.properties.label ?? '').startsWith(
                    'Signal House, The Last Frequency, ',
                  ),
            ),
          ),
          findsOneWidget,
        );
        final episode = find.descendant(
          of: cell,
          matching: find.text('The Last Frequency'),
        );
        final time = find.descendant(
          of: cell,
          matching: find.byWidgetPredicate(
            (w) => w is Text && (w.data?.contains('–') ?? false),
          ),
        );
        final dot = find.descendant(
          of: cell,
          matching: find.byKey(const Key('guide-airing-dot')),
        );
        final title = find.descendant(
          of: cell,
          matching: find.text('Signal House'),
        );
        expect(
          tester.getTopLeft(time).dx - tester.getTopRight(episode).dx,
          tester
              .getSize(find.descendant(of: cell, matching: find.text(' · ')))
              .width,
        );
        expect(dot, findsNothing);
        expect(tester.getTopLeft(title).dx, tester.getTopLeft(episode).dx);
        final container = tester.widget<AnimatedContainer>(
          find
              .descendant(of: cell, matching: find.byType(AnimatedContainer))
              .first,
        );
        final decoration = container.decoration! as BoxDecoration;
        expect((decoration.border! as Border).top.color, Colors.transparent);
        final roles = LineupTheme.of(tester.element(cell));
        expect(
          decoration.color!.computeLuminance(),
          greaterThan(roles.primarySurface.computeLuminance()),
        );
        if (theme == LineupThemeName.directv) {
          expect(decoration.color, roles.focusedSurface);
          expect(tester.widget<Text>(title).style!.color, roles.onFocus);
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final tv in [false, true]) {
    for (final activation in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.select,
    ]) {
      testWidgets(
        'single timeline retry is reachable with $activation on TV=$tv and returns to row failures',
        (tester) async {
          tester.view.physicalSize = const Size(1920, 1080);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final lineup = _Lineup(
            12,
            scenario: LineupScenario(
              settings: const LineupSettings(reduceMotion: true),
            ),
          );
          addTearDown(lineup.dispose);
          final attempts = <String, int>{};
          final guide = GuideController(
            lineup: lineup,
            loadSchedule: (channel) async {
              final attempt = attempts.update(
                channel.id,
                (n) => n + 1,
                ifAbsent: () => 1,
              );
              if ((attempt == 2 && channel.id == 'channel-0') ||
                  (attempt == 3 && channel.id == 'channel-1')) {
                return _schedule(channel);
              }
              throw StateError('offline');
            },
          );
          addTearDown(guide.dispose);
          guide.requestChannels(lineup.channels);
          var tunes = 0;
          await tester.pumpWidget(
            MaterialApp(
              builder: _guideCanvasBuilderFor(tv),
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(tv).formFactor,
              ),
              home: GuideView(
                controller: guide,
                onClose: (_, _) {},
                onTune: (_) async => tunes++,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text("Schedules couldn’t load"), findsOneWidget);
          final failureHeading = find.text("Schedules couldn’t load");
          expect(
            tester.widget<Text>(failureHeading).style,
            Theme.of(tester.element(failureHeading)).textTheme.titleLarge,
          );
          expect(
            tester
                .getSemantics(failureHeading)
                .getSemanticsData()
                .flagsCollection
                .isHeader,
            isTrue,
          );
          expect(find.text('Retry'), findsOneWidget);
          expect(find.text('Schedule unavailable ·'), findsNothing);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          expect(guide.focusedChannelId, 'channel-1');
          expect(find.text('2  Channel 1'), findsOneWidget);
          await tester.sendKeyEvent(activation);
          await tester.pumpAndSettle();
          expect(attempts.values, everyElement(1));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'Guide retry all schedules',
          );
          await tester.sendKeyEvent(activation);
          await tester.pumpAndSettle();
          expect(attempts.length, 12);
          expect(attempts.values, everyElement(2));
          expect(find.text("Schedules couldn’t load"), findsNothing);
          expect(find.text('Schedule unavailable ·'), findsWidgets);
          expect(guide.row('channel-0').state, GuideLoadState.ready);
          expect(guide.row('channel-1').state, GuideLoadState.error);
          await tester.sendKeyEvent(activation);
          await tester.pumpAndSettle();
          if (tv) {
            expect(attempts['channel-1'], 3);
            expect(
              attempts.entries
                  .where((entry) => entry.key != 'channel-1')
                  .map((entry) => entry.value),
              everyElement(2),
              reason: 'Only the focused failed row should retry on TV',
            );
            expect(guide.row('channel-1').state, GuideLoadState.ready);
            expect(tunes, 0);
            expect(
              FocusManager.instance.primaryFocus?.debugLabel,
              'Guide grid',
            );
          } else {
            expect(attempts.values, everyElement(2));
            expect(guide.row('channel-1').state, GuideLoadState.error);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final tv in [false, true]) {
    testWidgets(
      'empty Guide setup action and filtered empty state remain distinct on TV=$tv',
      (tester) async {
        final lineup = _Lineup(0);
        addTearDown(lineup.dispose);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (c) async => _schedule(c),
        );
        addTearDown(guide.dispose);
        var setups = 0;
        await tester.pumpWidget(
          MaterialApp(
            builder: _guideCanvasBuilderFor(tv),
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(tv).formFactor,
            ),
            home: GuideView(
              controller: guide,
              onClose: (_, _) {},
              onTune: (_) async {},
              onSetUpChannels: () => setups++,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('No channels yet'), findsOneWidget);
        final emptyHeading = find.text('No channels yet');
        expect(
          tester.widget<Text>(emptyHeading).style,
          Theme.of(tester.element(emptyHeading)).textTheme.titleLarge
              ?.copyWith(fontSize: 24),
        );
        expect(
          tester
              .getSemantics(emptyHeading)
              .getSemanticsData()
              .flagsCollection
              .isHeader,
          isTrue,
        );
        expect(find.text('Move to a program for details.'), findsNothing);
        if (tv) {
          // An empty lineup starts on setup and has no search controls.
          expect(find.byKey(const Key('guide-channel-search')), findsNothing);
          expect(find.byKey(const Key('guide-search-button')), findsNothing);
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
        }
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Guide set up channels',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        expect(setups, 1);
        await tester.tap(find.text('Set up channels'));
        expect(setups, 2);
      },
    );
  }

  testWidgets('TV Guide held OK does not tune after a failed-row retry', (
    tester,
  ) async {
    final lineup = _Lineup(2);
    addTearDown(lineup.dispose);
    final attempts = <String, int>{};
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        final attempt = attempts.update(
          channel.id,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
        if (channel.id == 'channel-0' && attempt == 1) {
          throw StateError('offline');
        }
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    guide.requestChannels(lineup.channels);
    var tunes = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilderFor(true),
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.tv,
        ),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async => tunes++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(guide.row('channel-0').state, GuideLoadState.error);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(attempts['channel-0'], 2);
    expect(guide.row('channel-0').state, GuideLoadState.ready);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tunes, 0);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tunes, 1);
  });

  testWidgets('TV Guide held OK retries a still-failed row only once', (
    tester,
  ) async {
    final lineup = _Lineup(2);
    addTearDown(lineup.dispose);
    final attempts = <String, int>{};
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        final attempt = attempts.update(
          channel.id,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
        if (channel.id == 'channel-0') throw StateError('offline');
        if (attempt > 1) throw StateError('unexpected retry');
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    guide.requestChannels(lineup.channels);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilderFor(true),
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.tv,
        ),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(attempts['channel-0'], 1);
    expect(guide.row('channel-0').state, GuideLoadState.error);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(attempts['channel-0'], 2);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(attempts['channel-0'], 2);
    expect(guide.row('channel-0').state, GuideLoadState.error);
  });

  testWidgets('TV Guide held OK tunes a current program only once', (
    tester,
  ) async {
    final lineup = _Lineup(1);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    guide.requestChannels(lineup.channels);
    var tunes = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilderFor(true),
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.tv,
        ),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async => tunes++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(guide.focusedProgram?.isCurrentAt(guide.now), isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tunes, 1);
  });

  testWidgets(
    'TV Guide held OK after bulk retry does not tune the recovered row',
    (tester) async {
      final lineup = _Lineup(1);
      addTearDown(lineup.dispose);
      var attempts = 0;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          attempts++;
          if (attempts == 1) throw StateError('offline');
          return _schedule(channel);
        },
      );
      addTearDown(guide.dispose);
      guide.requestChannels(lineup.channels);
      var tunes = 0;
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilderFor(true),
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: FormFactor.tv,
          ),
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async => tunes++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(guide.row('channel-0').state, GuideLoadState.error);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Guide retry all schedules',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(guide.row('channel-0').state, GuideLoadState.ready);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tunes, 0);
    },
  );

  testWidgets('non-TV Guide held OK still tunes twice', (tester) async {
    final lineup = _Lineup(1);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    guide.requestChannels(lineup.channels);
    var tunes = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilderFor(false),
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.desktop,
        ),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async => tunes++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tunes, 2);
  });

  testWidgets('sources default hidden and Watching remains independent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lineup = _Lineup(2);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (c) async => _schedule(c),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
          watchingChannelId: 'channel-0',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Manual lineup'), findsNothing);
    expect(find.text('Watching'), findsOneWidget);
    await lineup.updateSettings(
      (s) => s.copyWith(guideShowChannelSources: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('Manual lineup'), findsOneWidget);
    expect(find.text('Watching'), findsOneWidget);
  });

  testWidgets('Watching stays whole beside a library in every rail', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2026, 1, 15, 3, 17);
    final lineup = _Lineup(
      2,
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (final (index, library) in ['TV Shows', 'Movies'].indexed)
            Channel(
              id: 'channel-$index',
              number: index + 2,
              name: 'Drama',
              kind: ChannelKind.tv,
              source: const ManualSource([
                ChannelItem(
                  id: 'program',
                  title: 'Program',
                  duration: Duration(hours: 24),
                ),
              ]),
              sourceLibraries: {'library': library},
              playbackMode: PlaybackMode.sequential,
              anchor: now.subtract(const Duration(hours: 1)),
              shuffleSeed: index,
            ),
        ],
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (c) async => _schedule(c),
    );
    addTearDown(guide.dispose);
    for (final size in const [
      Size(1280, 720),
      Size(1366, 768),
      Size(1920, 1080),
    ]) {
      for (final scale in [1.0, 1.3]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: Builder(
                builder: (context) => _guideCanvasBuilder(context, child),
              ),
            ),
            home: GuideView(
              controller: guide,
              onClose: (_, _) {},
              onTune: (_) async {},
              watchingChannelId: 'channel-0',
            ),
          ),
        );
        await tester.pumpAndSettle();
        final reason = '$size at $scale';
        final watching = tester.renderObject<RenderParagraph>(
          find.text('Watching'),
        );
        expect(
          watching.size.width + .01,
          greaterThanOrEqualTo(watching.getMaxIntrinsicWidth(double.infinity)),
          reason: reason,
        );
        expect(tester.takeException(), isNull, reason: reason);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('L40 keeps the large channel number at 115% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lineup = _Lineup(2);
    addTearDown(lineup.dispose);
    await lineup.updateSettings(
      (s) => s.copyWith(guideShowChannelSources: true),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (c) async => _schedule(c),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.15)),
          child: _guideCanvasBuilder(context, child),
        ),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
          pictureInPicture: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Rows sit at the L40 floor (92.8 cu): the source line hides at 115 %
    // text, but the channel number keeps its larger pre-L40 size.
    expect(find.text('Manual lineup'), findsNothing);
    final numbers = tester
        .widgetList<Text>(find.text('1'))
        .where((text) => text.style?.fontSize != null);
    expect(numbers, isNotEmpty);
    expect(numbers.first.style!.fontSize, 28);
  });

  testWidgets(
    'shared idle backdrop rejects stale focus artwork and honors Reduce Motion',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var now = DateTime.utc(2026, 1, 15, 3, 28);
      final pending = <String, Completer<Uint8List?>>{};
      final lineup = _Lineup(
        2,
        artworkLoader: (path) =>
            (pending[path.path] = Completer<Uint8List?>()).future,
        scenario: LineupScenario(
          settings: const LineupSettings(
            guideInfoBackgroundMode: GuideInfoBackgroundMode.artwork,
            preferClearLogos: false,
            reduceMotion: true,
          ),
        ),
      );
      lineup.fixtureActor.replaceChannels([
        for (var i = 0; i < 2; i++)
          Channel(
            id: 'channel-$i',
            number: i + 1,
            name: 'Channel $i',
            source: ManualSource([
              ChannelItem(
                id: 'item-$i',
                title: 'Program $i',
                duration: const Duration(hours: 24),
                backdrop: Uri.parse('/backdrop-$i'),
              ),
            ]),
            playbackMode: PlaybackMode.sequential,
            anchor: now.subtract(const Duration(hours: 1)),
            shuffleSeed: i,
          ),
      ]);
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (c) async => _schedule(c),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
            showIdleArtwork: true,
            pictureInPicture: const Text('Choose a channel to watch'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose a channel to watch'), findsOneWidget);
      guide.moveVertical(1);
      await tester.pump();
      expect(lineup.artworkLoads, 2);
      pending['/backdrop-1']!.complete(_wideLogoPng);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final key in ['guide-idle-backdrop', 'guide-info-backdrop']) {
          final finder = find.byKey(Key(key));
          await precacheImage(
            tester.widget<Image>(finder).image,
            tester.element(finder),
          );
        }
      });
      await tester.pumpAndSettle();
      pending['/backdrop-0']!.complete(_tinyPng);
      await tester.pumpAndSettle();
      final focusedId = guide.focusedProgramId;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      now = now.add(const Duration(minutes: 4));
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(guide.focusedProgramId, focusedId);
      expect(find.text('Choose a channel to watch'), findsNothing);
      final idle = tester.widget<Image>(
        find.byKey(const Key('guide-idle-backdrop')),
      );
      final info = tester.widget<Image>(
        find.byKey(const Key('guide-info-backdrop')),
      );
      MemoryImage source(Image image) =>
          (image.image as CoverResizeImage).imageProvider as MemoryImage;
      expect(source(idle).bytes, same(_wideLogoPng));
      expect(source(info).bytes, same(source(idle).bytes));
      final caption = find.byKey(const Key('guide-idle-caption'));
      final artwork = find.byKey(const Key('guide-idle-artwork'));
      expect(tester.widget<Text>(caption).data, 'Select to watch');
      expect(tester.getTopLeft(caption).dx - tester.getTopLeft(artwork).dx, 24);
      expect(
        tester.getBottomRight(artwork).dy - tester.getBottomRight(caption).dy,
        24,
      );
      final switcher = find.descendant(
        of: find.byKey(const Key('guide-picture-in-picture')),
        matching: find.byType(AnimatedSwitcher),
      );
      expect(tester.widget<AnimatedSwitcher>(switcher).duration, Duration.zero);
      await lineup.updateSettings((s) => s.copyWith(reduceMotion: false));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AnimatedSwitcher>(switcher).duration,
        const Duration(milliseconds: 400),
      );
      expect(lineup.artworkLoads, 2);
      expect(tester.takeException(), isNull);
    },
  );

  test('clear logo usability follows decoded size and actual constraints', () {
    const ordinary = Size(1200, 400);
    const extremeWide = Size(1200, 20);
    const extremeNarrow = Size(20, 1200);
    const guideConstraint = BoxConstraints(maxWidth: 360, maxHeight: 52);
    const osdConstraint = BoxConstraints(maxWidth: 320, maxHeight: 68);
    const nowPlayingConstraint = BoxConstraints(maxWidth: 600, maxHeight: 132);

    for (final constraint in [
      guideConstraint,
      const BoxConstraints(maxWidth: 240, maxHeight: 36),
      osdConstraint,
      nowPlayingConstraint,
      const BoxConstraints(maxWidth: 360, maxHeight: 84),
      const BoxConstraints(maxWidth: 360, maxHeight: 58),
    ]) {
      expect(clearLogoIsUsable(ordinary, constraint), isTrue);
      expect(clearLogoIsUsable(extremeWide, constraint), isFalse);
      expect(clearLogoIsUsable(extremeNarrow, constraint), isFalse);
    }
    expect(
      clearLogoIsUsable(
        const Size(1200, 400),
        const BoxConstraints(maxWidth: 120, maxHeight: 20),
      ),
      isTrue,
    );
  });

  test('layout policy stays bounded at small and non-finite sizes', () {
    for (final size in const [
      Size.zero,
      Size(320, 240),
      Size(double.infinity, 720),
      Size(1280, double.infinity),
    ]) {
      final policy = GuideLayoutPolicy.forSize(
        size / LineupCanvas.scaleFor(size),
        hasPicture: true,
      );
      expect(policy.showcaseHeight, isNonNegative, reason: '$size');
      expect(policy.showcaseHeight.isFinite, isTrue, reason: '$size');
      expect(policy.pictureWidth, isNonNegative, reason: '$size');
      expect(policy.pictureWidth.isFinite, isTrue, reason: '$size');
    }

    final comfortable = GuideLayoutPolicy.forSize(
      const Size(1920, 1080),
      hasPicture: true,
    );
    final enlarged = GuideLayoutPolicy.forSize(
      const Size(1920, 1080),
      hasPicture: true,
      textScale: 2,
    );
    expect(comfortable.rowHeight, closeTo(92.8, 0.1));
    expect(enlarged.rowHeight, greaterThanOrEqualTo(116));
    expect(comfortable.rowCount, 5);
    expect(enlarged.rowCount, 5);
  });

  testWidgets('non-positive timeline slots render safely', (tester) async {
    final lineup = _Lineup(
      1,
      scenario: LineupScenario(settings: const LineupSettings(guideHours: 0)),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('Guide Media Play jumps to now with DVR controls disabled', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 1, 1, 12, 17);
    final lineup = _Lineup(
      1,
      scenario: LineupScenario(
        settings: const LineupSettings(dvrControlsEnabled: false),
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    guide.moveHorizontal(1);
    expect(guide.windowStart, isNot(DateTime.utc(2026, 1, 1, 11, 30)));
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    await tester.pumpAndSettle();

    expect(guide.windowStart, DateTime.utc(2026, 1, 1, 12));
    expect(guide.focusTime, now);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('established viewport work is independent of lineup cardinality', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final count in [200, 500, 1000]) {
      final lineup = _Lineup(count);
      addTearDown(lineup.dispose);
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          loads++;
          return _schedule(channel);
        },
      );
      addTearDown(guide.dispose);
      final elapsed = Stopwatch()..start();
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pump();
      elapsed.stop();
      debugPrint(
        'GUIDE_CARDINALITY channels=$count firstViewportUs=${elapsed.elapsedMicroseconds} '
        'widgets=${tester.allWidgets.length} loadedRows=$loads',
      );
      expect(loads, lessThan(30));
      expect(find.text('Channel ${count - 1}'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      guide.dispose();
      lineup.dispose();
    }
  });

  testWidgets('1000-channel Guide builds a bounded accessible viewport', (
    tester,
  ) async {
    final lineup = _Lineup(1000);
    addTearDown(lineup.dispose);
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    final rssBefore = ProcessInfo.currentRss;
    final firstViewport = Stopwatch()..start();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pump();
    firstViewport.stop();

    expect(
      find.bySemanticsLabel(RegExp(r'^Channel 1, Channel 0')),
      findsOneWidget,
    );
    expect(find.text('Channel 999'), findsNothing);
    expect(loads, lessThan(30));

    final navigation = Stopwatch()..start();
    for (var index = 0; index < 500; index++) {
      guide.moveVertical(1);
    }
    navigation.stop();
    await tester.pump();

    debugPrint(
      'GUIDE_PROFILE channels=1000 firstViewportUs=${firstViewport.elapsedMicroseconds} '
      'navigation500Us=${navigation.elapsedMicroseconds} widgets=${tester.allWidgets.length} '
      'cachedRows=${guide.cachedRowCount} rssDeltaBytes=${ProcessInfo.currentRss - rssBefore}',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(guide.focusedChannelId, isNot('channel-0'));
    expect(loads, lessThan(40));

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('1000-channel four-hour Guide stays lazy and focusable', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 1, 1, 12, 15);
    final lineup = _Lineup(
      1000,
      scenario: LineupScenario(
        settings: const LineupSettings(guideHours: 4, reduceMotion: true),
      ),
    );
    lineup.fixtureActor.replaceChannels([
      for (var index = 0; index < 1000; index++)
        Channel(
          id: 'channel-$index',
          number: index + 1,
          name: 'Channel $index',
          source: ManualSource([
            for (var slot = 0; slot < 4; slot++)
              ChannelItem(
                id: 'program-$index-$slot',
                title: 'Program $index-$slot',
                duration: const Duration(minutes: 30),
              ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: now.subtract(const Duration(minutes: 15)),
          shuffleSeed: index,
        ),
    ]);
    addTearDown(lineup.dispose);
    final loadedChannelIds = <String>[];
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async {
        loadedChannelIds.add(channel.id);
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final firstViewport = Stopwatch()..start();
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    firstViewport.stop();

    final list = tester.widget<ListView>(
      find.byKey(const Key('guide-schedule-list')),
    );
    final scheduleHeight = tester
        .getSize(find.byKey(const Key('guide-schedule-list')))
        .height;
    final fullyVisibleRows = (scheduleHeight / list.itemExtent!).floor();
    final programCells = find
        .byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> &&
              key.value.startsWith('channel-') &&
              key.value.contains(':');
        })
        .evaluate()
        .length;

    expect(fullyVisibleRows, 5);
    expect(programCells, inInclusiveRange(40, 160));
    expect(loadedChannelIds.length, lessThan(20));
    expect(loadedChannelIds.toSet().length, loadedChannelIds.length);
    expect(loadedChannelIds, isNot(contains('channel-999')));
    expect(guide.cachedRowCount, loadedChannelIds.length);
    expect(guide.cachedRowCount, lessThanOrEqualTo(64));
    expect(guide.activeLoadCount, 0);
    expect(lineup.artworkLoads, 0);
    for (final channelId in loadedChannelIds) {
      expect(guide.row(channelId).programs.length, inInclusiveRange(8, 10));
    }

    final initialProgram = guide.focusedProgramId;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(guide.focusedProgramId, isNot(initialProgram));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(guide.focusedChannelId, 'channel-1');
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(guide.focusedChannelId, 'channel-6');
    expect(loadedChannelIds.length, lessThan(30));
    expect(guide.cachedRowCount, lessThanOrEqualTo(64));
    expect(find.text('Channel 999'), findsNothing);

    debugPrint(
      'GUIDE_PROFILE channels=1000 hours=4 rows=$fullyVisibleRows '
      'firstViewportUs=${firstViewport.elapsedMicroseconds} '
      'widgets=${tester.allWidgets.length} programCells=$programCells '
      'scheduleLoads=${loadedChannelIds.length} cachedRows=${guide.cachedRowCount}',
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Guide does not re-request unchanged viewport demand after a rebuild',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final lineup = _Lineup(
        12,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      addTearDown(lineup.dispose);
      final guide = _CountingGuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);

      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final initialRequests = guide.viewportRequests;
      expect(initialRequests, greaterThan(0));

      lineup.notifyListeners();
      await tester.pump();
      await tester.pump();

      expect(guide.viewportRequests, initialRequests);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'bulk Retry restores an evicted visible schedule without scrolling',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final lineup = _Lineup(
        40,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      addTearDown(lineup.dispose);
      final attempts = <String, int>{};
      final retryLoads = <String, Completer<ScheduleIndex>>{};
      final retryOrder = <String>[];
      final guide = GuideController(
        lineup: lineup,
        maximumCachedRows: 16,
        maximumConcurrentLoads: 2,
        loadSchedule: (channel) {
          final attempt = attempts.update(
            channel.id,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          if (attempt == 1) {
            return Future.error(StateError('Synthetic offline schedule'));
          }
          if (attempt == 2) {
            retryOrder.add(channel.id);
            return (retryLoads[channel.id] = Completer<ScheduleIndex>()).future;
          }
          return Future.value(_schedule(channel));
        },
      );
      addTearDown(guide.dispose);
      guide.requestChannels(lineup.channels);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(attempts.length, 40);
      expect(attempts.values, everyElement(1));
      expect(guide.activeLoadCount, 0);
      expect(find.text("Schedules couldn’t load"), findsOneWidget);
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('guide-schedule-list')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scroll.position.pixels, 0);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Retry'));
      await tester.pump();
      // Finish the early visible batch first, followed by more offscreen
      // schedules than the cache can retain. Completers establish the order;
      // elapsed time and scrolling play no part in admitting the retry work.
      for (var index = 0; index < lineup.channels.length; index++) {
        final channel = lineup.channels[index];
        expect(
          retryLoads.containsKey(channel.id),
          isTrue,
          reason: 'Bulk Retry must admit ${channel.id}',
        );
        retryLoads[channel.id]!.complete(_schedule(channel));
        await tester.pump();
        expect(guide.activeLoadCount, lessThanOrEqualTo(2));
        expect(guide.cachedRowCount, lessThanOrEqualTo(16));
        if (index == 0) {
          expect(
            guide.currentProgram(channel.id),
            isNotNull,
            reason: 'The visible schedule must actually finish first',
          );
        }
      }
      await tester.pumpAndSettle();

      expect(retryOrder, lineup.channels.map((channel) => channel.id).toList());
      expect(guide.activeLoadCount, 0);
      expect(guide.cachedRowCount, lessThanOrEqualTo(16));
      expect(scroll.position.pixels, 0);
      for (var index = 0; index < 5; index++) {
        expect(
          guide.row('channel-$index').state,
          GuideLoadState.ready,
          reason: 'Visible demand must recover after offscreen eviction',
        );
        expect(guide.currentProgram('channel-$index'), isNotNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Guide re-requests the visible viewport after same-ID content invalidation',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final lineup = _Lineup(
        12,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      addTearDown(lineup.dispose);
      var loads = 0;
      final guide = _CountingGuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          loads++;
          return _schedule(channel);
        },
      );
      addTearDown(guide.dispose);

      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final initialLoads = loads;
      final initialRequests = guide.viewportRequests;

      lineup.fixtureActor.publishInventory();
      await tester.pumpAndSettle();

      expect(loads, greaterThan(initialLoads));
      expect(guide.viewportRequests, greaterThan(initialRequests));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('loading, error, retry, and program semantics stay visible', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 1, 1, 12, 45);
    final lineup = _Lineup(1);
    addTearDown(lineup.dispose);
    lineup.fixtureActor.replaceChannels([
      Channel(
        id: 'semantic-channel',
        number: 1,
        name: 'Semantic Channel',
        source: const ManualSource([
          ChannelItem(
            id: 'ended-program',
            title: 'Ended Program',
            duration: Duration(minutes: 10),
          ),
          ChannelItem(
            id: 'current-program',
            title: 'Current Program',
            duration: Duration(minutes: 30),
          ),
          ChannelItem(
            id: 'upcoming-program',
            title: 'Upcoming Program',
            duration: Duration(hours: 4),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026, 1, 1, 12, 30),
        shuffleSeed: 1,
      ),
    ]);
    lineup.fixtureActor.selectChannel('semantic-channel');
    var fail = true;
    var tunes = 0;
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async {
        if (fail) throw StateError('offline');
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          watchingChannelId: lineup.currentChannelId,
          onTune: (_) async => tunes++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("Schedules couldn’t load"), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    final current = guide.currentProgram('semantic-channel')!;
    final startLabel = _testTime(current.scheduled.start.toLocal());
    final endLabel = _testTime(current.scheduled.end.toLocal());
    expect(
      find.textContaining(
        _testRange(current.scheduled.start, current.scheduled.end),
      ),
      findsWidgets,
    );
    expect(
      find.bySemanticsLabel(
        'Current Program, $startLabel to $endLabel, currently airing',
      ),
      findsOneWidget,
    );
    final currentCell = find.bySemanticsLabel(
      'Current Program, $startLabel to $endLabel, currently airing',
    );
    expect(
      find.descendant(
        of: currentCell,
        matching: find.byType(FractionallySizedBox),
      ),
      findsNothing,
    );
    expect(find.bySemanticsLabel('Current time'), findsOneWidget);
    final rawStartLabel = _testTime(current.scheduled.start);
    if (rawStartLabel != startLabel) {
      expect(find.textContaining(rawStartLabel), findsNothing);
    }

    final channelRail = find.bySemanticsLabel(
      RegExp(r'^Channel 1, Semantic Channel, now watching'),
    );
    expect(channelRail, findsOneWidget);
    final channelSemantics = tester
        .getSemantics(channelRail)
        .getSemanticsData();
    expect(channelSemantics.flagsCollection.isButton, isTrue);
    expect(channelSemantics.hasAction(SemanticsAction.tap), isTrue);
    expect(find.bySemanticsLabel(RegExp(r'^Now watching$')), findsNothing);

    final upcomingCell = find.bySemanticsLabel(
      RegExp(r'^Upcoming Program, .+, upcoming$'),
    );
    expect(upcomingCell, findsOneWidget);
    await tester.tap(upcomingCell);
    await tester.pump(const Duration(milliseconds: 400));
    expect(guide.focusedProgramId, isNot(current.id));
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.select,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    await tester.tap(upcomingCell);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(upcomingCell);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tunes, 0);
    await tester.tap(channelRail);
    await tester.pump();
    expect(guide.focusedProgramId, current.id);

    for (final status in ['currently airing', 'ended', 'upcoming']) {
      final programs = find.bySemanticsLabel(RegExp(status));
      expect(programs, findsOneWidget);
      final program = programs.first;
      final semantics = tester.getSemantics(program).getSemanticsData();
      expect(semantics.flagsCollection.isButton, isTrue);
      expect(semantics.hasAction(SemanticsAction.tap), isTrue);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('responsive PiP geometry and Guide focus remain coherent', (
    tester,
  ) async {
    final lineup = _Lineup(20);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      clock: () => DateTime.utc(2026, 1, 15, 3, 17),
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    final tallGeometry = <double, (double, double, double)>{};
    var tunes = 0;
    var closes = 0;

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final size in const [
      Size(800, 600),
      Size(1920, 719),
      Size(1280, 720),
      Size(800, 720),
      Size(600, 720),
      Size(1360, 840),
      Size(1920, 899),
      Size(1600, 900),
      Size(1920, 1079),
      Size(1920, 1080),
      Size(1920, 1200),
      Size(2560, 1440),
      Size(3840, 2160),
    ]) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onOpenPlayer: () {},
            onClose: (_, _) => closes++,
            onTune: (_) async => tunes++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final picture = find.byKey(const Key('guide-picture-in-picture'));
      expect(picture, findsOneWidget);
      expect(
        find.byKey(const Key('guide-picture-corner-mask')),
        findsOneWidget,
      );
      final pictureSize = _drawnSize(tester, picture);
      expect(
        pictureSize.width / pictureSize.height,
        closeTo(16 / 9, 0.001),
        reason: '$size',
      );
      final policy = GuideLayoutPolicy.forSize(
        size / LineupCanvas.scaleFor(size),
        hasPicture: true,
        mergedBar:
            tester
                .getSize(find.byKey(const ValueKey('lineup-top-bar')))
                .height ==
            72,
      );
      expect(
        pictureSize.width,
        closeTo(policy.pictureWidth * LineupCanvas.scaleFor(size), 1),
        reason: '$size',
      );
      final list = tester.widget<ListView>(
        find.byKey(const Key('guide-schedule-list')),
      );
      if (size.width == 1920 && (size.height == 1080 || size.height == 1200)) {
        tallGeometry[size.height] = (
          list.itemExtent!,
          pictureSize.width,
          _drawnSize(
            tester,
            find.byKey(const Key('guide-information-area')),
          ).height,
        );
      }
      final scheduleHeight = tester
          .getSize(find.byKey(const Key('guide-schedule-list')))
          .height;
      final standardFiveRowSize =
          size == const Size(1280, 720) ||
          size == const Size(1920, 1080) ||
          size == const Size(2560, 1440) ||
          size == const Size(3840, 2160);
      expect(
        ((scheduleHeight + 0.000001) / list.itemExtent!).floor(),
        greaterThanOrEqualTo(standardFiveRowSize ? 5 : 3),
        reason: '$size',
      );
      expect(
        tester.widget<Material>(find.byKey(const Key('classic-guide'))).color,
        Colors.transparent,
      );
      expect(tester.takeException(), isNull, reason: '$size');
    }

    expect(tallGeometry[1080]!.$1, closeTo(105.6, .001));
    expect(tallGeometry[1200]!.$1, closeTo(108, .001));
    expect(tallGeometry[1200]!.$2, tallGeometry[1080]!.$2);
    expect(tallGeometry[1200]!.$3, tallGeometry[1080]!.$3);
    final pictureSemantics = find.bySemanticsLabel(
      'Now playing picture in picture. Open full player.',
    );
    expect(pictureSemantics, findsOneWidget);
    final semantics = tester.getSemantics(pictureSemantics).getSemanticsData();
    expect(semantics.flagsCollection.isButton, isTrue);
    expect(semantics.hasAction(SemanticsAction.tap), isTrue);

    expect(guide.focusedProgram, isNotNull);
    expect(guide.selectedProgram, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(guide.selectedProgramId, guide.focusedProgramId);
    expect(tunes, 1);

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 720);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) => closes++,
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final classicList = tester.widget<ListView>(
      find.byKey(const Key('guide-schedule-list')),
    );
    expect(
      (_drawnSize(tester, find.byKey(const Key('guide-schedule-list'))).height /
                  (classicList.itemExtent! * .8) +
              0.000001)
          .floor(),
      greaterThanOrEqualTo(5),
      reason:
          'height=${_drawnSize(tester, find.byKey(const Key('guide-schedule-list'))).height} row=${classicList.itemExtent}',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(closes, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('Guide details project Plex metadata and artwork color', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lineup = _Lineup(1, artworkBytes: _tinyPng);
    addTearDown(lineup.dispose);
    lineup.fixtureActor.replaceChannels([
      Channel(
        id: 'channel',
        number: 7,
        name: 'Drama Seven',
        source: ManualSource([
          ChannelItem(
            id: 'episode',
            title: 'The Arrival',
            duration: const Duration(hours: 24),
            showTitle: 'Signal House',
            poster: Uri(path: '/poster'),
            summary: 'A mysterious signal changes the course of the mission.',
            contentRating: 'TV-14',
            genres: const ['Drama', 'Science Fiction'],
            year: 2026,
            seasonNumber: 1,
            episodeNumber: 2,
            resolution: '4k',
            videoCodec: 'hevc',
            audioCodec: 'eac3',
            audioChannels: 6,
            dynamicRange: 'hdr10',
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: 7,
      ),
    ]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.25)),
          child: _desktopCanvasChild(child!),
        ),
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('Signal House'), findsWidgets);
    expect(find.text('S01E02'), findsWidgets);
    expect(_detailsMetadata(tester), contains('2026'));
    expect(_detailsMetadata(tester), contains('Drama · Science Fiction'));
    for (final badge in ['TV-14', '4K', 'HDR10', 'EAC3', '5.1']) {
      expect(find.textContaining(badge), findsOneWidget);
    }
    expect(
      find.text('A mysterious signal changes the course of the mission.'),
      findsOneWidget,
    );
    expect(lineup.artworkLoads, 1);
    expect(tester.takeException(), isNull);
    final background = tester.widget<AnimatedContainer>(
      find.byKey(const Key('guide-info-dynamic-background')),
    );
    final gradient = (background.decoration! as BoxDecoration).gradient!;
    final roles = LineupTheme.of(
      tester.element(find.byKey(const Key('guide-info-dynamic-background'))),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('guide-info-channel')))
          .style
          ?.color,
      roles.secondaryText,
    );
    expect(gradient, isA<RadialGradient>());
  });

  testWidgets(
    'Guide band color keeps the previous sample, ignores stale posters, and reuses the cache',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final redPng = await _solidPng(tester, const Color(0xFFC62828));
      final tealPng = await _solidPng(tester, const Color(0xFF00897B));
      final posters = {
        '/poster-red': Completer<Uint8List?>(),
        '/poster-teal': Completer<Uint8List?>(),
      };
      final now = DateTime(2026, 12, 14, 12);
      Channel channel(int index, String poster) => Channel(
        id: 'channel-$index',
        number: index + 1,
        name: 'Channel $index',
        source: ManualSource([
          ChannelItem(
            id: 'program-$index',
            title: 'Program $index',
            duration: const Duration(hours: 24),
            poster: Uri.parse(poster),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: now.subtract(const Duration(hours: 1)),
        shuffleSeed: index,
      );
      final lineup = _Lineup(
        2,
        artworkLoader: (path) => posters[path.path]!.future,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
          channels: [channel(0, '/poster-red'), channel(1, '/poster-teal')],
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final background = find.byKey(const Key('guide-info-dynamic-background'));
      Color band() {
        final decoration =
            tester.widget<AnimatedContainer>(background).decoration!
                as BoxDecoration;
        return (decoration.gradient! as RadialGradient).colors.first;
      }

      // Decoding runs on the engine in real time. Poll generously and report
      // how many rounds the change took, so a stale result can be given the
      // same chance to appear.
      Future<int> waitForBand(bool Function(Color) done) async {
        for (var round = 1; round <= 200; round++) {
          if (done(band())) return round;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        fail('The band color did not change within 5 seconds.');
      }

      Future<void> idle(int rounds) async {
        for (var round = 0; round < rounds; round++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
      }

      final roles = LineupTheme.of(tester.element(background));
      final fallback = roles.primarySurface;
      final redKey = guide.artworkBandColorKey(
        guide.row('channel-0').programs.first,
      )!;
      // No hash color or accent wash while the first poster is pending.
      expect(guide.focusedChannel?.id, 'channel-0');
      expect(band(), fallback);

      // Focus moves on before the red poster arrives. The stale red poster
      // completes first, then the focused teal one.
      guide.moveVertical(1);
      await tester.pumpAndSettle();
      expect(guide.focusedChannel?.id, 'channel-1');
      posters['/poster-red']!.complete(redPng);
      await tester.pump();
      posters['/poster-teal']!.complete(tealPng);
      await tester.pump();
      final rounds = await waitForBand((color) => color != fallback);
      final teal = band();

      // Give the stale poster more than the time the teal sample needed.
      await idle(rounds + 10);
      expect(band(), teal);
      expect(guide.artworkBandColors.lookup(redKey), isNull);
      expect(guide.artworkBandColors.length, 1);

      // Returning keeps teal until the red sample is ready.
      guide.moveVertical(-1);
      await tester.pump();
      expect(guide.focusedChannel?.id, 'channel-0');
      expect(band(), teal);
      await waitForBand((color) => color != teal);
      final red = band();
      expect(red, isNot(fallback));
      expect(guide.artworkBandColors.lookup(redKey), isNotNull);

      // A cached sample applies without decoding again.
      guide.moveVertical(1);
      await tester.pump();
      expect(band(), teal);
      expect(guide.artworkBandColors.length, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Guide band without an artwork color is the untinted theme gradient',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tealPng = await _solidPng(tester, const Color(0xFF00897B));
      final now = DateTime(2026, 12, 14, 12);
      Channel channel(int index, String? poster) => Channel(
        id: 'channel-$index',
        number: index + 1,
        name: 'Channel $index',
        source: ManualSource([
          ChannelItem(
            id: 'program-$index',
            title: 'Program $index',
            duration: const Duration(hours: 24),
            poster: poster == null ? null : Uri.parse(poster),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: now.subtract(const Duration(hours: 1)),
        shuffleSeed: index,
      );
      final lineup = _Lineup(
        3,
        artworkLoader: (path) async => path.path == '/poster-teal'
            ? tealPng
            : Uint8List.fromList([1, 2, 3, 4, 5]),
        scenario: LineupScenario(
          channels: [
            channel(0, '/poster-teal'),
            channel(1, '/poster-corrupt'),
            channel(2, null),
          ],
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final background = find.byKey(const Key('guide-info-dynamic-background'));
      final roles = LineupTheme.of(tester.element(background));
      RadialGradient target() =>
          (tester.widget<AnimatedContainer>(background).decoration!
                      as BoxDecoration)
                  .gradient!
              as RadialGradient;
      Gradient? painted() =>
          (tester
                      .widget<DecoratedBox>(
                        find
                            .descendant(
                              of: background,
                              matching: find.byType(DecoratedBox),
                            )
                            .first,
                      )
                      .decoration
                  as BoxDecoration)
              .gradient;
      Future<void> waitForBand(bool Function(Color) done) async {
        for (var round = 0; round < 200; round++) {
          if (done(target().colors.first)) return;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        fail('The band color did not change within 5 seconds.');
      }

      void expectUntinted() {
        final gradient = target();
        expect(gradient.colors, [
          roles.primarySurface,
          roles.primarySurface,
          roles.deepBackground,
        ]);
        expect(gradient.stops, const [0, 0.62, 1]);
      }

      await waitForBand((color) => color != roles.primarySurface);
      await tester.pumpAndSettle();
      final colored = target();

      // An undecodable poster falls back to the untinted band, and the 400 ms
      // transition stays radial the whole way.
      guide.moveVertical(1);
      await tester.pump();
      await waitForBand((color) => color == roles.primarySurface);
      expectUntinted();
      expect(target().center, colored.center);
      expect(target().radius, colored.radius);
      await tester.pump(const Duration(milliseconds: 200));
      expect(painted(), isA<RadialGradient>());
      final midway = painted()! as RadialGradient;
      expect(midway.colors.first, isNot(roles.primarySurface));
      expect(midway.colors.first, isNot(colored.colors.first));
      await tester.pumpAndSettle();
      expect(painted(), isA<RadialGradient>());

      // A program without a poster is untinted at once.
      guide.moveVertical(1);
      await tester.pump();
      expect(guide.focusedChannel?.id, 'channel-2');
      expectUntinted();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Guide samples the band color only for Artwork colors', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tealPng = await _solidPng(tester, const Color(0xFF00897B));
    final now = DateTime(2026, 12, 14, 12);
    final lineup = _Lineup(
      1,
      artworkBytes: tealPng,
      scenario: LineupScenario(
        settings: const LineupSettings(
          reduceMotion: true,
          guideInfoBackgroundMode: GuideInfoBackgroundMode.themeDefault,
        ),
        channels: [
          Channel(
            id: 'channel-0',
            number: 1,
            name: 'Channel 0',
            source: ManualSource([
              ChannelItem(
                id: 'program-0',
                title: 'Program 0',
                duration: const Duration(hours: 24),
                poster: Uri.parse('/poster'),
              ),
            ]),
            playbackMode: PlaybackMode.sequential,
            anchor: now.subtract(const Duration(hours: 1)),
            shuffleSeed: 0,
          ),
        ],
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var round = 0; round < 10; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(lineup.artworkLoads, 0);
    expect(guide.artworkBandColors.length, 0);

    await lineup.updateSettings(
      (s) => s.copyWith(guideInfoBackgroundMode: GuideInfoBackgroundMode.bleed),
    );
    await tester.pump();
    final background = find.byKey(const Key('guide-info-dynamic-background'));
    final roles = LineupTheme.of(tester.element(background));
    final fallback = roles.primarySurface;
    Color band() {
      final decoration =
          tester.widget<AnimatedContainer>(background).decoration!
              as BoxDecoration;
      return (decoration.gradient! as RadialGradient).colors.first;
    }

    for (var round = 0; round < 200 && band() == fallback; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(band(), isNot(fallback));
    expect(lineup.artworkLoads, 1);
    expect(guide.artworkBandColors.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Guide details keep loading, retry, and error scoped to focused channel',
    (tester) async {
      final now = DateTime.utc(2026, 1, 1, 12, 30);
      final lineup = _Lineup(
        2,
        artworkBytes: _tinyPng,
        scenario: LineupScenario(
          settings: const LineupSettings(
            guideHours: 4,
            reduceMotion: true,
            guideInfoBackgroundMode: GuideInfoBackgroundMode.artwork,
          ),
        ),
      );
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: 'channel-a',
          number: 1,
          name: 'Channel A',
          source: ManualSource([
            ChannelItem(
              id: 'program-a',
              title: 'Program A',
              duration: const Duration(hours: 24),
              poster: Uri.parse('/poster-a'),
              backdrop: Uri.parse('/backdrop-a'),
            ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: now,
          shuffleSeed: 1,
        ),
        Channel(
          id: 'channel-b',
          number: 2,
          name: 'Channel B',
          source: const ManualSource([
            ChannelItem(
              id: 'program-b',
              title: 'Program B',
              duration: Duration(hours: 24),
            ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: now,
          shuffleSeed: 2,
        ),
      ]);
      lineup.fixtureActor.selectChannel('channel-a');
      addTearDown(lineup.dispose);
      final firstLoad = Completer<ScheduleIndex>();
      final retryLoad = Completer<ScheduleIndex>();
      final recoveryLoad = Completer<ScheduleIndex>();
      final tuned = <String>[];
      var channelBAttempts = 0;
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) {
          if (channel.id == 'channel-a') {
            return Future.value(_schedule(channel));
          }
          channelBAttempts++;
          return switch (channelBAttempts) {
            1 => firstLoad.future,
            2 => retryLoad.future,
            _ => recoveryLoad.future,
          };
        },
      );
      addTearDown(guide.dispose);

      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (id) async => tuned.add(id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      guide.selectProgram(guide.row('channel-a').programs.first);
      await tester.pumpAndSettle();
      final details = find.byKey(const Key('guide-information-details'));
      Finder detailText(String value) =>
          find.descendant(of: details, matching: find.text(value));
      expect(detailText('Program A'), findsOneWidget);
      expect(
        find.descendant(
          of: details,
          matching: find.byKey(const Key('guide-info-backdrop')),
        ),
        findsOneWidget,
      );

      guide.moveVertical(1);
      await tester.pump();
      expect(find.text('2  Channel B'), findsOneWidget);
      expect(find.text('Loading schedule…'), findsWidgets);
      expect(
        find.descendant(
          of: details,
          matching: find.byKey(const Key('guide-info-backdrop')),
        ),
        findsNothing,
      );

      firstLoad.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('2  Channel B'), findsOneWidget);
      expect(find.text('Schedule unavailable'), findsWidgets);
      expect(detailText('Program A'), findsNothing);
      expect(lineup.currentChannelId, 'channel-a');

      await guide.retry('channel-b');
      await tester.pump();
      expect(find.text('2  Channel B'), findsOneWidget);
      expect(find.text('Retrying…'), findsWidgets);
      expect(detailText('Program A'), findsNothing);

      retryLoad.completeError(StateError('still offline'));
      await tester.pumpAndSettle();
      expect(find.text('Schedule unavailable'), findsWidgets);
      expect(guide.focusedProgram, isNull);
      await guide.retry('channel-b');
      await tester.pump();
      recoveryLoad.complete(_schedule(lineup.channels.last));
      await tester.pumpAndSettle();

      expect(detailText('Program B'), findsOneWidget);
      expect(guide.focusedChannelId, 'channel-b');
      expect(guide.focusedProgram!.scheduled.item.id, 'program-b');
      expect(guide.selectedChannelId, 'channel-a');
      expect(lineup.currentChannelId, 'channel-a');
      expect(tuned, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(guide.selectedChannelId, 'channel-b');
      expect(guide.selectedProgramId, guide.focusedProgramId);
      expect(tuned, ['channel-b']);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(tuned, ['channel-b', 'channel-b']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Guide details identify a focused ready row with no programs', (
    tester,
  ) async {
    final lineup = _Lineup(
      2,
      scenario: LineupScenario(
        settings: const LineupSettings(guideHours: 0, reduceMotion: true),
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    guide.moveVertical(1);
    await tester.pump();

    expect(guide.row('channel-1').state, GuideLoadState.ready);
    expect(find.text('2  Channel 1'), findsOneWidget);
    expect(find.text('No programs scheduled in this time range'), findsWidgets);
  });

  testWidgets('PiP information color loads artwork only from source metadata', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lineup = _Lineup(2);
    addTearDown(lineup.dispose);
    lineup.fixtureActor.replaceChannels([
      Channel(
        id: 'without-artwork',
        number: 1,
        name: 'Home Video',
        source: const ManualSource([
          ChannelItem(
            id: 'without-artwork-item',
            title: 'Family Movie',
            duration: Duration(hours: 24),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: 1,
      ),
      Channel(
        id: 'with-artwork',
        number: 2,
        name: 'Plex Movie',
        source: ManualSource([
          ChannelItem(
            id: 'with-artwork-item',
            title: 'Catalog Movie',
            duration: const Duration(hours: 24),
            poster: Uri.parse('/poster-that-fails'),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: 2,
      ),
    ]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);

    for (final size in const [
      Size(800, 600),
      Size(1280, 720),
      Size(1920, 1080),
    ]) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            pictureInPicture: const SizedBox.expand(),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(guide.focusedChannelId, 'without-artwork');
      expect(tester.takeException(), isNull, reason: '$size');
    }
    expect(lineup.artworkLoads, 0);

    guide.moveVertical(1);
    await tester.pump();

    expect(guide.focusedChannelId, 'with-artwork');
    await tester.pumpAndSettle();
    expect(lineup.artworkLoads, 1);
  });

  for (final tv in [false, true]) {
    testWidgets('Guide episode size and tight-cell priority (TV: $tv)', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.utc(2026, 11, 15, 17, 18);
      final lineup = _Lineup(1);
      addTearDown(lineup.dispose);
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: 'episode-channel',
          number: 1,
          name: 'Synthetic channel',
          source: const ManualSource([
            ChannelItem(
              id: 'room',
              title: 'Episode title',
              showTitle: 'The Signal Room',
              duration: Duration(minutes: 70),
              seasonNumber: 3,
              episodeNumber: 1,
            ),
            ChannelItem(
              id: 'shift',
              title: 'A Short Episode',
              showTitle: 'The Signal Room',
              duration: Duration(minutes: 8),
              seasonNumber: 3,
              episodeNumber: 2,
            ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: now,
          shuffleSeed: 1,
        ),
      ]);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(tv).formFactor,
          ),
          builder: _guideCanvasBuilderFor(tv),
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final schedule = find.byKey(const Key('guide-schedule-list'));
      final visibleCodes = tester.widgetList<Text>(
        find.descendant(of: schedule, matching: find.text('S03E01')),
      );
      expect(visibleCodes, isNotEmpty);
      expect(
        visibleCodes.map((text) => text.style?.fontSize),
        everyElement(tv ? 20 : 14),
      );
      expect(
        find.descendant(of: schedule, matching: find.text('S03E02')),
        findsNothing,
      );
    });
  }

  testWidgets('Guide omits incomplete episode coordinates', (tester) async {
    final lineup = _Lineup(1);
    addTearDown(lineup.dispose);
    lineup.fixtureActor.replaceChannels([
      for (final (index, item) in [
        const ChannelItem(
          id: 'season-only',
          title: 'Season only',
          showTitle: 'Incomplete Show',
          duration: Duration(hours: 24),
          seasonNumber: 1,
        ),
        const ChannelItem(
          id: 'episode-only',
          title: 'Episode only',
          showTitle: 'Incomplete Show',
          duration: Duration(hours: 24),
          episodeNumber: 2,
        ),
      ].indexed)
        Channel(
          id: 'channel-$index',
          number: index + 1,
          name: 'Channel $index',
          source: ManualSource([item]),
          playbackMode: PlaybackMode.sequential,
          anchor: DateTime.now().subtract(const Duration(hours: 1)),
          shuffleSeed: index + 1,
        ),
    ]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('S01E00'), findsNothing);
    guide.moveVertical(1);
    await tester.pumpAndSettle();
    expect(find.text('S00E02'), findsNothing);
  });

  testWidgets('Guide artwork mode renders backdrop and preferred clear logo', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lineup = _Lineup(
      1,
      artworkBytes: _wideLogoPng,
      scenario: LineupScenario(
        settings: const LineupSettings(
          guideInfoBackgroundMode: GuideInfoBackgroundMode.artwork,
        ),
      ),
    );
    addTearDown(lineup.dispose);
    lineup.fixtureActor.replaceChannels([
      Channel(
        id: 'channel',
        number: 7,
        name: 'Drama Seven',
        source: ManualSource([
          ChannelItem(
            id: 'episode',
            title: 'The Arrival',
            showTitle: 'Signal House',
            duration: const Duration(hours: 24),
            showThumb: '/poster',
            backdrop: Uri.parse('/backdrop'),
            clearLogo: Uri.parse('/clear-logo'),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: 7,
      ),
    ]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.runAsync(
      () => precacheImage(
        MemoryImage(_wideLogoPng),
        tester.element(find.byType(GuideView)),
      ),
    );
    await tester.pumpAndSettle();

    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();
      if (find.byKey(const Key('guide-clear-logo')).evaluate().isNotEmpty) {
        break;
      }
    }
    expect(find.byKey(const Key('guide-info-backdrop')), findsOneWidget);
    expect(find.byKey(const Key('guide-clear-logo')), findsOneWidget);
    expect(find.bySemanticsLabel('Signal House logo'), findsOneWidget);
    expect(
      tester.widget<RawImage>(find.byKey(const Key('guide-clear-logo'))).image,
      isNotNull,
    );
    // Backdrop and logo only: the poster is fetched just for Artwork colors.
    expect(lineup.artworkLoads, 2);
    final background = tester.widget<AnimatedContainer>(
      find.byKey(const Key('guide-info-dynamic-background')),
    );
    expect(
      (background.decoration! as BoxDecoration).gradient,
      isA<LinearGradient>(),
    );
  });

  testWidgets(
    'focused cells and clock chrome refresh across a program boundary before the periodic tick',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final start = DateTime.utc(2026, 1, 15, 12);
      var now = start.add(const Duration(minutes: 9, seconds: 59));
      final lineup = _Lineup(
        2,
        scenario: LineupScenario(
          channels: List.generate(
            2,
            (index) => Channel(
              id: 'channel-$index',
              number: index + 1,
              name: 'Channel $index',
              source: ManualSource([
                ChannelItem(
                  id: 'earlier-$index',
                  title: 'Earlier $index',
                  duration: const Duration(minutes: 10),
                ),
                ChannelItem(
                  id: 'next-$index',
                  title: 'Next $index',
                  duration: const Duration(minutes: 10),
                ),
              ]),
              playbackMode: PlaybackMode.sequential,
              anchor: start,
              shuffleSeed: index,
            ),
          ),
          settings: const LineupSettings(
            reduceMotion: true,
            nowWatchingBanner: true,
          ),
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      Widget view([GuideProgram? watching]) => MaterialApp(
        builder: LineupCanvas.builder,
        home: GuideView(
          controller: guide,
          watchingChannelId: 'channel-0',
          watchingProgram: watching,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      );
      await tester.pumpWidget(view());
      await tester.pumpAndSettle();
      final earlier = guide
          .row('channel-0')
          .programs
          .firstWhere((program) => program.scheduled.start == start);
      final next = guide
          .row('channel-1')
          .programs
          .firstWhere(
            (program) =>
                program.scheduled.start ==
                start.add(const Duration(minutes: 10)),
          );
      guide.focusProgram(earlier);
      await tester.pumpWidget(view(earlier));
      await tester.pumpAndSettle();
      Finder cell(GuideProgram program) => find.byKey(ValueKey(program.id));
      String label(GuideProgram program) => tester
          .widgetList<Semantics>(
            find.descendant(
              of: cell(program),
              matching: find.byType(Semantics),
            ),
          )
          .map((widget) => widget.properties.label ?? '')
          .firstWhere(
            (label) => label.startsWith(program.scheduled.item.title),
          );
      Finder marker(GuideProgram program) => find.descendant(
        of: cell(program),
        matching: find.byKey(const Key('guide-cell-now-line')),
      );
      expect(label(earlier), contains('currently airing'));
      expect(label(next), contains('upcoming'));
      expect(marker(earlier), findsOneWidget);
      final markerElement = tester.element(marker(earlier));
      final cellStack = markerElement.findAncestorWidgetOfExactType<Stack>()!;
      // The marker must be drawn inside the cell, before its content.
      expect(
        cellStack.children.map((child) => child.runtimeType.toString()),
        containsAllInOrder(['_ProgramNowLine', 'Padding']),
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('guide-now-playing-context')))
            .data,
        '1  Channel 0 · Earlier 0',
      );
      final oldNowLine = tester
          .getTopLeft(find.byKey(const Key('guide-now-line')))
          .dx;
      final date = find.byKey(const Key('guide-current-date-time'));
      final contextText = tester.renderObject<RenderParagraph>(
        find.byKey(const Key('guide-now-playing-context')),
      );
      final contextEnd = contextText
          .getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: contextText.text.toPlainText().length,
            ),
          )
          .last
          .right;
      expect(
        tester.getTopLeft(date).dx -
            contextText.localToGlobal(Offset(contextEnd, 0)).dx,
        greaterThanOrEqualTo(4),
      );
      final oldClock = tester
          .widget<Text>(find.byKey(const Key('guide-current-date-time')))
          .data;
      now = start.add(const Duration(minutes: 10, seconds: 1));
      guide.focusProgram(next);
      await tester.pump();
      expect(label(earlier), contains('ended'));
      expect(
        tester
            .widget<Text>(find.byKey(const Key('guide-now-playing-context')))
            .data,
        '1  Channel 0 · Earlier 0',
        reason: 'the banner names the picture, not the wall-clock schedule',
      );
      expect(label(next), contains('currently airing'));
      final headerMarker = find.byKey(const Key('guide-now-marker'));
      expect(
        tester.getCenter(headerMarker).dx,
        tester.getCenter(find.byKey(const Key('guide-now-line'))).dx,
      );
      final markerLabel = tester
          .widget<Text>(
            find.descendant(of: headerMarker, matching: find.byType(Text)),
          )
          .data;
      expect(markerLabel, _testTime(now.toLocal()).split(' ').first);
      expect(marker(earlier), findsNothing);
      expect(marker(next), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const Key('guide-now-line'))).dx,
        greaterThan(oldNowLine),
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('guide-current-date-time')))
            .data,
        isNot(oldClock),
      );
      // Repeating the same cursor must refresh its fractional marker too.
      final markerBefore = tester.getTopLeft(marker(next)).dx;
      final rebuilt = <Element>[];
      debugOnRebuildDirtyWidget = (element, _) => rebuilt.add(element);
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      now = now.add(const Duration(seconds: 5));
      guide.focusProgram(next);
      await tester.pump();
      expect(tester.getTopLeft(marker(next)).dx, greaterThan(markerBefore));
      expect(
        tester.getCenter(headerMarker).dx,
        tester.getCenter(find.byKey(const Key('guide-now-line'))).dx,
      );
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_ProgramCell',
        ),
        isEmpty,
      );
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_Programs',
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'presentation clock updates markers and boundary cells without rebuilding the Guide layout',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final start = DateTime.utc(2026, 1, 15, 12);
      var now = start.add(const Duration(minutes: 9, seconds: 15));
      final lineup = _Lineup(
        4,
        scenario: LineupScenario(
          channels: List.generate(
            4,
            (index) => Channel(
              id: 'channel-$index',
              number: index + 1,
              name: 'Channel $index',
              source: ManualSource([
                ChannelItem(
                  id: 'earlier-$index',
                  title: 'Earlier $index',
                  duration: const Duration(minutes: 10),
                ),
                ChannelItem(
                  id: 'next-$index',
                  title: 'Next $index',
                  duration: const Duration(minutes: 110),
                ),
              ]),
              playbackMode: PlaybackMode.sequential,
              anchor: start,
              shuffleSeed: index,
            ),
          ),
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final programs = [
        for (var index = 0; index < 4; index++)
          guide.row('channel-$index').programs,
      ];
      guide.focusProgram(programs.first[1]);
      await tester.pumpAndSettle();
      Finder cell(GuideProgram program) => find.byKey(ValueKey(program.id));
      Finder marker(GuideProgram program) => find.descendant(
        of: cell(program),
        matching: find.byKey(const Key('guide-cell-now-line')),
      );
      final originalMarkers = [
        for (final row in programs) tester.getTopLeft(marker(row.first)).dx,
      ];
      final rebuilt = <Element>[];
      debugOnRebuildDirtyWidget = (element, _) => rebuilt.add(element);
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      void expectStableLayout() {
        for (final type in [
          'GuideView',
          '_GuideRow',
          '_Programs',
          '_Toolbar',
        ]) {
          expect(
            rebuilt.where(
              (element) => element.widget.runtimeType.toString() == type,
            ),
            isEmpty,
            reason: type,
          );
        }
      }

      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      expectStableLayout();
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_ProgramCell',
        ),
        isEmpty,
      );
      for (var index = 0; index < programs.length; index++) {
        expect(
          tester.getTopLeft(marker(programs[index].first)).dx,
          greaterThan(originalMarkers[index]),
        );
      }
      // An ordinary input refreshes every visible marker, but no unrelated text.
      rebuilt.clear();
      now = now.add(const Duration(seconds: 5));
      guide.focusProgram(programs.first[1]);
      await tester.pump();
      expectStableLayout();
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_ProgramCell',
        ),
        isEmpty,
      );
      final markerPositions = [
        for (final row in programs) tester.getTopLeft(marker(row.first)).dx,
      ];
      expect(
        markerPositions.every((x) => (x - markerPositions.first).abs() < .01),
        isTrue,
      );
      expect(markerPositions.first, greaterThan(originalMarkers.first));
      // On the next tick, all four old/current pairs cross a real boundary.
      rebuilt.clear();
      now = start.add(const Duration(minutes: 10, seconds: 15));
      await tester.pump(const Duration(seconds: 30));
      expectStableLayout();
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_ProgramCell',
        ),
        hasLength(8),
      );
      for (final row in programs) {
        expect(marker(row.first), findsNothing);
        expect(marker(row[1]), findsOneWidget);
        final semantics = tester.widgetList<Semantics>(
          find.descendant(of: cell(row[1]), matching: find.byType(Semantics)),
        );
        expect(
          semantics.any(
            (widget) =>
                widget.properties.label?.contains('currently airing') == true,
          ),
          isTrue,
        );
      }
    },
  );

  testWidgets(
    'focus rebuilds only affected rails and cells, preserving unrelated tickers',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lineup = _Lineup(6);
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideTvCanvasBuilder,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: FormFactor.tv,
          ),
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      guide.focusProgram(guide.row(guide.focusedChannelId!).programs.first);
      await tester.pumpAndSettle();
      final oldChannel = guide.focusedChannelId!;
      final oldProgram = guide.focusedProgramId!;
      final rebuilt = <Element>[];
      debugOnRebuildDirtyWidget = (element, _) => rebuilt.add(element);
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      guide.moveVertical(1);
      await tester.pump();
      final newChannel = guide.focusedChannelId!;
      final newProgram = guide.focusedProgramId!;
      final cursors = rebuilt
          .where(
            (element) =>
                element.widget.runtimeType.toString() == '_GuideCursorBuilder',
          )
          .map((element) => (element.widget.key as ValueKey).value)
          .toList();
      expect(
        cursors.where((key) => key.toString().startsWith('guide-row-cursor-')),
        unorderedEquals([
          'guide-row-cursor-$oldChannel',
          'guide-row-cursor-$newChannel',
        ]),
      );
      expect(
        cursors.where((key) => !key.toString().startsWith('guide-row-cursor-')),
        unorderedEquals([oldProgram, newProgram]),
      );
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_ProgramCell',
        ),
        hasLength(2),
      );
      for (final element in rebuilt.where(
        (element) => element.widget.runtimeType.toString() == 'FocusedTicker',
      )) {
        Object? programKey;
        element.visitAncestorElements((ancestor) {
          if (ancestor.widget.runtimeType.toString() != '_GuideCursorBuilder') {
            return true;
          }
          programKey = (ancestor.widget.key as ValueKey).value;
          return false;
        });
        expect([oldProgram, newProgram], contains(programKey));
      }
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_Programs',
        ),
        isEmpty,
      );
      expect(
        rebuilt.where(
          (element) => element.widget.runtimeType.toString() == '_Toolbar',
        ),
        isEmpty,
      );
    },
  );

  for (final theme in LineupThemeName.values) {
    testWidgets(
      'TV: only the grid gives the inspected cell its focus fill, $theme',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final now = DateTime.utc(2026, 1, 15, 12, 15);
        final lineup = _Lineup(
          4,
          anchor: now.subtract(const Duration(hours: 1)),
          scenario: const LineupScenario(
            settings: LineupSettings(reduceMotion: true),
          ),
        );
        addTearDown(lineup.dispose);
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => channel.id == 'channel-1'
              ? throw StateError('offline')
              : _schedule(channel),
        );
        addTearDown(guide.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: _guideTvCanvasBuilder,
            theme: LineupTheme.forName(theme, formFactor: FormFactor.tv),
            home: GuideView(
              controller: guide,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onOpenMenu: (_, _) {},
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final roles = LineupTheme.of(tester.element(find.byType(GuideView)));
        Finder rail(String id) => find
            .descendant(
              of: find.byKey(ValueKey('guide-row-cursor-$id')),
              matching: find.byType(AnimatedContainer),
            )
            .first;
        Color? fill(Finder surface) =>
            (tester.widget<AnimatedContainer>(surface).decoration!
                    as BoxDecoration)
                .color;
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final program = guide.row('channel-0').programs.first;
        guide.focusProgram(program);
        await tester.pumpAndSettle();
        final cell = find
            .descendant(
              of: find.byKey(ValueKey(program.id)),
              matching: find.byType(AnimatedContainer),
            )
            .first;
        final rebuilt = <String>[];
        debugOnRebuildDirtyWidget = (element, _) =>
            rebuilt.add(element.widget.runtimeType.toString());
        addTearDown(() => debugOnRebuildDirtyWidget = null);

        /// Runs [change] and checks the one surface of the cursor.
        Future<void> expectFill(
          bool filled,
          Finder surface,
          Future<void> Function() change, {
          bool changes = true,
        }) async {
          rebuilt.clear();
          await change();
          expect(
            fill(surface),
            filled ? roles.focusedSurface : roles.elevatedSurface,
          );
          // Moving focus rebuilds the cursor's surface and no other (#50).
          expect(
            rebuilt.where((type) => type == '_GuideCursorBuilder'),
            hasLength(changes ? 1 : 0),
          );
          expect(rebuilt, isNot(contains('_Programs')));
          expect(rebuilt, isNot(contains('_GuideRow')));
          expect(guide.focusedChannelIndex, surface == cell ? 0 : 1);
        }

        expect(fill(cell), roles.focusedSurface);
        await expectFill(false, cell, () => press(LogicalKeyboardKey.arrowUp));
        expect(guide.focusedProgramId, program.id);

        // Everything the resting cell says stays readable on its surface.
        for (final text in tester.widgetList<RichText>(
          find.descendant(of: cell, matching: find.byType(RichText)),
        )) {
          expect(
            _contrastRatio(
              Color.alphaBlend(text.text.style!.color!, roles.elevatedSurface),
              roles.elevatedSurface,
            ),
            greaterThanOrEqualTo(4.5),
            reason: text.text.toPlainText(),
          );
        }

        for (final picker in ['guide-hours', 'guide-channel-filter']) {
          final trigger = tester
              .widget<InkWell>(
                find
                    .descendant(
                      of: find.byKey(Key(picker)),
                      matching: find.byType(InkWell),
                      matchRoot: true,
                    )
                    .first,
              )
              .focusNode!;
          await expectFill(false, cell, () async {
            trigger.requestFocus();
            await tester.pumpAndSettle();
          }, changes: false);
          await expectFill(
            false,
            cell,
            () => press(LogicalKeyboardKey.select),
            changes: false,
          );
          expect(trigger.hasPrimaryFocus, isFalse, reason: 'its menu is open');
          await press(LogicalKeyboardKey.escape);
          expect(fill(cell), roles.elevatedSurface);
        }
        await _openGuideSearch(tester);
        expect(fill(cell), roles.elevatedSurface);

        final grid = tester
            .widgetList<Focus>(find.byType(Focus))
            .firstWhere((focus) => focus.focusNode?.debugLabel == 'Guide grid')
            .focusNode!;
        Future<void> enterGrid() async {
          grid.requestFocus();
          await tester.pumpAndSettle();
        }

        await enterGrid();
        expect(fill(cell), roles.focusedSurface);

        // A channel without programs has the cursor in its rail cell.
        await press(LogicalKeyboardKey.arrowDown);
        expect(guide.focusedProgramId, isNull);
        expect(fill(rail('channel-1')), roles.focusedSurface);
        Future<void> enterToolbar() async {
          tester
              .widgetList<Focus>(find.byType(Focus))
              .firstWhere((focus) => focus.focusNode?.debugLabel == 'Guide now')
              .focusNode!
              .requestFocus();
          await tester.pumpAndSettle();
        }

        await expectFill(false, rail('channel-1'), enterToolbar);
        expect(fill(rail('channel-0')), roles.primarySurface);
        for (final text in tester.widgetList<RichText>(
          find.descendant(
            of: rail('channel-1'),
            matching: find.byType(RichText),
          ),
        )) {
          expect(
            _contrastRatio(text.text.style!.color!, roles.elevatedSurface),
            greaterThanOrEqualTo(4.5),
            reason: text.text.toPlainText(),
          );
        }
        await expectFill(true, rail('channel-1'), enterGrid);

        // A control inside the rows belongs to the grid.
        final retry = Focus.of(
          tester.element(
            find.descendant(
              of: find.widgetWithText(LineupInlineLink, 'Retry'),
              matching: find.text('Retry'),
            ),
          ),
        );
        await expectFill(true, rail('channel-1'), () async {
          retry.requestFocus();
          await tester.pumpAndSettle();
          expect(retry.hasPrimaryFocus, isTrue);
        }, changes: false);

        // A program whose schedule failed to load again leaves its id behind.
        guide.focusProgram(
          GuideProgram(channelId: 'channel-1', scheduled: program.scheduled),
        );
        await enterGrid();
        expect(guide.focusedProgramId, isNotNull);
        expect(guide.focusedProgram, isNull);
        expect(fill(rail('channel-1')), roles.focusedSurface);
        await expectFill(false, rail('channel-1'), enterToolbar);
        await expectFill(true, rail('channel-1'), enterGrid);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Desktop keeps the cursor fill while the toolbar has focus', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lineup = _Lineup(2);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final program = guide.row('channel-0').programs.first;
    guide.focusProgram(program);
    await tester.pumpAndSettle();
    Color? fill() =>
        (tester
                    .widget<AnimatedContainer>(
                      find
                          .descendant(
                            of: find.byKey(ValueKey(program.id)),
                            matching: find.byType(AnimatedContainer),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    final before = fill();
    await _openGuideSearch(tester);
    expect(fill(), before);
  });

  testWidgets(
    'Guide text metrics survive route disposal and respect style, scale and system fonts',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugResetGuideTextMetrics();
      addTearDown(debugResetGuideTextMetrics);
      final now = DateTime.utc(2026, 1, 15, 12, 15);
      final lineup = _Lineup(6, anchor: now.subtract(const Duration(hours: 1)));
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      final baseTheme = LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: FormFactor.tv,
      );
      Future<void> show(ThemeData theme) async {
        await tester.pumpWidget(
          MaterialApp(
            builder: _guideTvCanvasBuilder,
            theme: theme,
            home: GuideView(
              controller: guide,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(baseTheme);
      final measured = debugGuideTextMeasureCount;
      expect(measured, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      await show(baseTheme);
      expect(
        debugGuideTextMeasureCount,
        measured,
        reason: 'A new Guide route reuses exact prior metrics',
      );
      final changedStyle = baseTheme.copyWith(
        textTheme: baseTheme.textTheme.copyWith(
          bodySmall: baseTheme.textTheme.bodySmall!.copyWith(letterSpacing: 3),
        ),
      );
      await show(changedStyle);
      expect(debugGuideTextMeasureCount, greaterThan(measured));
      final styled = debugGuideTextMeasureCount;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(debugGuideTextMeasureCount, greaterThan(styled));
      final scaled = debugGuideTextMeasureCount;
      await tester.binding.handleSystemMessage({'type': 'fontsChange'});
      expect(debugGuideTextCacheEntryCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await show(changedStyle);
      expect(debugGuideTextMeasureCount, greaterThan(scaled));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Guide text metrics stay bounded and retain recently used measurements',
    (tester) async {
      debugResetGuideTextMetrics();
      addTearDown(debugResetGuideTextMetrics);
      final first = debugMeasureGuideTextWidth('metric-0');
      for (var index = 1; index < 512; index++) {
        debugMeasureGuideTextWidth('metric-$index');
      }
      expect(debugGuideTextCacheEntryCount, 512);
      expect(debugGuideTextMeasureCount, 512);
      expect(debugMeasureGuideTextWidth('metric-0'), first);
      expect(debugGuideTextMeasureCount, 512);
      debugMeasureGuideTextWidth('metric-new');
      expect(debugGuideTextCacheEntryCount, 512);
      expect(debugGuideTextMeasureCount, 513);
      expect(debugMeasureGuideTextWidth('metric-0'), first);
      expect(debugGuideTextMeasureCount, 513);
      debugMeasureGuideTextWidth('metric-1');
      expect(
        debugGuideTextMeasureCount,
        514,
        reason: 'The least recently used entry was evicted',
      );
      expect(debugGuideTextCacheEntryCount, 512);
    },
  );

  testWidgets('TV focus moves reuse Guide control measurements', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lineup = _Lineup(6);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideTvCanvasBuilder,
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(true).formFactor,
        ),
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final measured = debugGuideControlsMeasureCount;
    final focused = guide.focusedChannelId;
    for (var move = 0; move < 3; move++) {
      guide.moveVertical(1);
      await tester.pump();
    }
    expect(guide.focusedChannelId, isNot(focused));
    expect(debugGuideControlsMeasureCount, measured);

    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(debugGuideControlsMeasureCount, greaterThan(measured));
    final rescaled = debugGuideControlsMeasureCount;
    guide.moveVertical(-1);
    await tester.pump();
    expect(debugGuideControlsMeasureCount, rescaled);
  });

  for (final tv in [true, false]) {
    testWidgets('backdrop transcode and decode follow painted slots '
        '(${tv ? 'TV 1920x1080 at DPR 2' : 'desktop 1280x800 at DPR 1'})', (
      tester,
    ) async {
      final ratio = tv ? 2.0 : 1.0;
      tester.view
        ..physicalSize = tv ? const Size(1920, 1080) : const Size(1280, 800)
        ..devicePixelRatio = ratio;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lineup = _Lineup(
        1,
        artworkBytes: _wideLogoPng,
        scenario: LineupScenario(
          settings: const LineupSettings(
            guideInfoBackgroundMode: GuideInfoBackgroundMode.artwork,
            preferClearLogos: false,
            reduceMotion: true,
          ),
        ),
      );
      addTearDown(lineup.dispose);
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: 'channel',
          number: 7,
          name: 'Drama Seven',
          source: ManualSource([
            ChannelItem(
              id: 'episode',
              title: 'The Arrival',
              duration: const Duration(hours: 24),
              backdrop: Uri.parse('/backdrop'),
            ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: DateTime.now().subtract(const Duration(hours: 1)),
          shuffleSeed: 7,
        ),
      ]);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilderFor(tv),
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(tv).formFactor,
          ),
          home: GuideView(
            controller: guide,
            showIdleArtwork: true,
            pictureInPicture: const Text('Choose a channel to watch'),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Physical pixels actually painted, through the canvas transform.
      Size painted(String key) {
        final box = tester.renderObject<RenderBox>(find.byKey(Key(key)));
        final rect = MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
        return Size(rect.width * ratio, rect.height * ratio);
      }

      const bucket = CoverResizeImage.bucket;
      final slots = <Size>[];
      for (final key in ['guide-idle-backdrop', 'guide-info-backdrop']) {
        final slot = painted(key);
        slots.add(slot);
        final decode =
            tester.widget<Image>(find.byKey(Key(key))).image
                as CoverResizeImage;
        // Never below the painted size, at most one bucket above it.
        expect(decode.width, greaterThanOrEqualTo(slot.width.floor()));
        expect(decode.width, lessThan(slot.width + bucket));
        expect(decode.height, greaterThanOrEqualTo(slot.height.floor()));
        expect(decode.height, lessThan(slot.height + bucket));
        expect(decode.width % bucket, 0);
        expect(decode.height % bucket, 0);
      }
      if (tv) {
        // Canvas scale 0.5 x DPR 2: one physical pixel per canvas pixel,
        // so the information backdrop is far below a 3840x2160 original.
        expect(slots.last.width, lessThan(1920));
        expect(slots.last.height, lessThan(400));
      }
      final (path, width, height) = lineup.programArtworkSizes.single;
      expect(path, '/backdrop');
      final widest = slots.map((s) => s.width).reduce(math.max);
      final tallest = slots.map((s) => s.height).reduce(math.max);
      expect(width, greaterThanOrEqualTo(widest.floor()));
      expect(width, lessThan(widest + bucket));
      expect(height, greaterThanOrEqualTo(tallest.floor()));
      expect(height, lessThan(tallest + bucket));
    });
  }

  for (final (label, initialBackdrop, resizedBackdrop, expectedBackdrop) in [
    ('late smaller image', _tinyPng, _wideLogoPng, _wideLogoPng),
    ('late initial failure', null, _wideLogoPng, _wideLogoPng),
    ('failed growth with initial fallback', _tinyPng, null, _tinyPng),
  ]) {
    testWidgets('Guide backdrop preserves best available image: $label', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final poster = Completer<Uint8List?>();
      final original = Completer<Uint8List?>();
      final larger = Completer<Uint8List?>();
      var backdropLoads = 0;
      final now = DateTime(2026, 10, 29, 12);
      final lineup = _Lineup(
        1,
        artworkLoader: (path) {
          if (path.path == '/poster') return poster.future;
          expect(path.path, '/backdrop');
          backdropLoads++;
          return backdropLoads == 1 ? original.future : larger.future;
        },
        scenario: LineupScenario(
          settings: const LineupSettings(
            guideInfoBackgroundMode: GuideInfoBackgroundMode.artwork,
            preferClearLogos: false,
            reduceMotion: true,
          ),
          channels: [
            Channel(
              id: 'channel',
              number: 7,
              name: 'Drama Seven',
              source: ManualSource([
                ChannelItem(
                  id: 'episode',
                  title: 'The Arrival',
                  duration: const Duration(hours: 24),
                  poster: Uri.parse('/poster'),
                  backdrop: Uri.parse('/backdrop'),
                ),
              ]),
              playbackMode: PlaybackMode.sequential,
              anchor: now.subtract(const Duration(hours: 1)),
              shuffleSeed: 7,
            ),
          ],
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideTvCanvasBuilder,
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: GuideView(
            controller: guide,
            showIdleArtwork: true,
            pictureInPicture: const Text('Choose a channel to watch'),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(backdropLoads, 1);

      tester.view.physicalSize = const Size(1920, 1080);
      await tester.pumpAndSettle();
      expect(backdropLoads, 2);
      final (_, initialWidth, initialHeight) = lineup.programArtworkSizes.first;
      final (_, largerWidth, largerHeight) = lineup.programArtworkSizes.last;
      expect(
        largerWidth > initialWidth || largerHeight > initialHeight,
        isTrue,
      );
      larger.complete(resizedBackdrop);
      await tester.pumpAndSettle();

      void expectBackdrop(Uint8List? bytes) {
        for (final key in ['guide-idle-backdrop', 'guide-info-backdrop']) {
          if (bytes == null) {
            expect(find.byKey(Key(key)), findsNothing);
            continue;
          }
          final image = tester.widget<Image>(find.byKey(Key(key))).image;
          final source =
              (image as CoverResizeImage).imageProvider as MemoryImage;
          expect(source.bytes, same(bytes));
        }
      }

      expectBackdrop(resizedBackdrop);
      original.complete(initialBackdrop);
      poster.complete(null);
      await tester.pumpAndSettle();
      expectBackdrop(expectedBackdrop);
      expect(backdropLoads, 2);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (surface, isTv, padded) in [
    ('desktop', false, false),
    ('desktop', false, true),
    ('tv', true, false),
    ('tv', true, true),
  ]) {
    testWidgets(
      'ART-I1 $surface ${padded ? 'padded' : 'regular'} Guide raster evidence',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        final now = DateTime(2026, 8, 13, 12, 47);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1600, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final logo = await _artI1LogoPng(tester, padded: padded);
        final lineup = _Lineup(
          1,
          artworkBytes: logo,
          anchor: now.subtract(const Duration(hours: 1)),
        );
        addTearDown(lineup.dispose);
        lineup.fixtureActor.replaceChannels([
          Channel(
            id: 'channel',
            number: 7,
            name: 'Drama Seven',
            source: ManualSource([
              ChannelItem(
                id: 'episode',
                title: 'The Arrival',
                showTitle: 'Signal House',
                duration: const Duration(hours: 24),
                clearLogo: Uri.parse('/clear-logo'),
              ),
            ]),
            playbackMode: PlaybackMode.sequential,
            anchor: now.subtract(const Duration(hours: 1)),
            shuffleSeed: 7,
          ),
        ]);
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => _schedule(channel),
        );
        addTearDown(guide.dispose);
        final focus = FocusNode();
        addTearDown(focus.dispose);
        const boundaryKey = Key('art-i1-guide-boundary');

        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp(
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(isTv).formFactor,
              ),
              builder: _guideCanvasBuilderFor(isTv),
              home: GuideView(
                controller: guide,
                focusNode: focus,
                pictureInPicture: const ColoredBox(color: Colors.black),
                onClose: (_, _) {},
                onTune: (_) async {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump();
        focus.requestFocus();
        await tester.pump();
        final capture = await _waitForArtI1GuideRaster(tester, boundaryKey);
        expect(
          find.byKey(const Key('guide-clear-logo-fallback')),
          findsNothing,
        );
        expect(capture.visibleBounds, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final tv in [false, true]) {
    testWidgets(
      'Guide information starts stay fixed through focus and logo loading (tv=$tv)',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = tv ? const Size(1920, 1080) : const Size(1512, 949);
        addTearDown(tester.view.reset);
        final now = DateTime(2026, 1, 14, 22, 17);
        final anchor = DateTime(2026, 1, 14, 22);
        const longTitle = 'The Long Journey Home';
        final logo = await _artI1LogoPng(
          tester,
          padded: false,
          size: const Size(540, 60),
        );
        final pendingLogo = Completer<Uint8List?>();
        final lineup = _Lineup(
          3,
          artworkLoader: (path) async => switch (path.path) {
            '/unusable' => _narrowLogoPng,
            '/wide' => pendingLogo.future,
            _ => null,
          },
          scenario: const LineupScenario(
            settings: LineupSettings(
              preferClearLogos: true,
              reduceMotion: true,
            ),
          ),
        );
        addTearDown(lineup.dispose);
        lineup.fixtureActor.replaceChannels([
          for (final (i, item) in [
            ChannelItem(
              id: 'rich',
              title: 'The Beginning',
              showTitle: longTitle,
              duration: const Duration(hours: 2),
              year: 2026,
              genres: const ['Drama'],
              resolution: '4k',
              summary: 'A signal arrives.',
              clearLogo: Uri.parse('/unusable'),
            ),
            const ChannelItem(
              id: 'sparse',
              title: 'A Quiet Evening',
              duration: Duration(hours: 2),
              summary: 'A quiet evening in the city.',
            ),
            ChannelItem(
              id: 'wide',
              title: 'The Long Way Home Again',
              duration: const Duration(hours: 2),
              summary: 'The long way home.',
              clearLogo: Uri.parse('/wide'),
            ),
          ].indexed)
            Channel(
              id: 'c$i',
              number: i + 1,
              name: 'Cinema',
              source: ManualSource([item]),
              playbackMode: PlaybackMode.sequential,
              anchor: anchor,
              shuffleSeed: i,
            ),
        ]);
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => _schedule(channel),
        );
        addTearDown(guide.dispose);
        const boundary = Key('l40-information-boundary');
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(tv).formFactor,
              ),
              builder: _guideCanvasBuilderFor(tv),
              home: GuideView(
                controller: guide,
                pictureInPicture: const ColoredBox(color: Colors.black),
                onClose: (_, _) {},
                onTune: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(clearLogoDecodesSettled);
        await tester.pump();
        final title = find.byKey(const Key('guide-clear-logo-fallback'));
        final eyebrow = find.byKey(const Key('guide-info-channel'));
        final synopsis = find.byKey(const Key('guide-program-synopsis'));
        final identity = find.byKey(const Key('guide-program-identity'));
        List<Offset> starts() => [
          tester.getTopLeft(eyebrow),
          tester.getTopLeft(title),
          tester.getTopLeft(synopsis),
        ];
        expect(find.byType(ClearLogoImage), findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(title);
        expect(paragraph.text.toPlainText(), longTitle);
        expect(paragraph.didExceedMaxLines, isFalse);
        final painter = TextPainter(
          text: paragraph.text,
          textDirection: paragraph.textDirection,
          textScaler: paragraph.textScaler,
          maxLines: 1,
        )..layout(maxWidth: tester.getSize(identity).width);
        expect(paragraph.size.height, painter.height);
        painter.dispose();

        final rich = starts();
        guide.moveVertical(1);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(title).data, 'A Quiet Evening');
        expect(starts(), rich);

        guide.moveVertical(1);
        await tester.pumpAndSettle();
        expect(starts(), rich);
        pendingLogo.complete(logo);
        final capture = await _waitForArtI1GuideRaster(tester, boundary);
        expect(title, findsNothing);
        expect(tester.getTopLeft(eyebrow), rich[0]);
        expect(tester.getTopLeft(synopsis), rich[2]);
        expect(capture.visibleBounds.top, closeTo(rich[1].dy, 2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('TV Guide keeps the title for a decoded transparent clear logo', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final transparentLogo = await _transparentLogoPng(tester);
    final lineup = _Lineup(1, artworkBytes: transparentLogo);
    addTearDown(lineup.dispose);
    lineup.fixtureActor.replaceChannels([
      Channel(
        id: 'channel',
        number: 7,
        name: 'Drama Seven',
        source: ManualSource([
          ChannelItem(
            id: 'episode',
            title: 'The Arrival',
            showTitle: 'Signal House',
            duration: const Duration(hours: 24),
            poster: Uri.parse('/poster'),
            clearLogo: Uri.parse('/clear-logo'),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: 7,
      ),
    ]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: _guideTvCanvasBuilder,
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(true).formFactor,
        ),
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(transparentLogo),
        tester.element(find.byType(GuideView)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('guide-clear-logo')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('guide-clear-logo-fallback')))
          .data,
      'Signal House',
    );
    expect(tester.takeException(), isNull);
  });

  for (final (description, bytes) in [
    ('invalid clear-logo bytes', Uint8List.fromList(const [1, 2, 3])),
    ('decoded narrow clear-logo', _narrowLogoPng),
  ]) {
    testWidgets('$description retains the textual title', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lineup = _Lineup(1, artworkBytes: bytes);
      addTearDown(lineup.dispose);
      lineup.fixtureActor.replaceChannels([
        Channel(
          id: 'channel',
          number: 7,
          name: 'Drama Seven',
          source: ManualSource([
            ChannelItem(
              id: 'episode',
              title: 'The Arrival',
              showTitle: 'Signal House',
              duration: const Duration(hours: 24),
              poster: Uri.parse('/poster'),
              clearLogo: Uri.parse('/clear-logo'),
            ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: DateTime.now().subtract(const Duration(hours: 1)),
          shuffleSeed: 7,
        ),
      ]);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);

      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            pictureInPicture: const ColoredBox(color: Colors.black),
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (bytes == _narrowLogoPng) {
        await tester.runAsync(
          () => precacheImage(
            MemoryImage(bytes),
            tester.element(find.byType(GuideView)),
          ),
        );
        await tester.pumpAndSettle();
      }

      expect(find.byKey(const Key('guide-clear-logo')), findsNothing);
      expect(
        find.byKey(const Key('guide-clear-logo-fallback')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('guide-clear-logo-fallback')))
            .data,
        'Signal House',
      );
    });
  }

  testWidgets('physical 4K at DPR 2 uses the 1080p Guide row budget', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(3840, 2160);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final lineup = _Lineup(20);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          pictureInPicture: const ColoredBox(color: Colors.black),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      MediaQuery.sizeOf(tester.element(find.byType(GuideView))),
      const Size(1920, 1080),
    );
    expect(
      _drawnSize(
        tester,
        find.byKey(const Key('guide-picture-in-picture')),
      ).width,
      closeTo(768, 0.01),
    );
    final list = tester.widget<ListView>(
      find.byKey(const Key('guide-schedule-list')),
    );
    expect(
      (_drawnSize(tester, find.byKey(const Key('guide-schedule-list'))).height /
              list.itemExtent!)
          .floor(),
      greaterThanOrEqualTo(5),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('schedule loading labels are not repeated as live regions', (
    tester,
  ) async {
    final lineup = _Lineup(1);
    addTearDown(lineup.dispose);
    final pending = Completer<ScheduleIndex>();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (_) => pending.future,
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pump();

    final status = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'Loading schedule…',
    );
    expect(status, findsOneWidget);
    expect(tester.widget<Semantics>(status).properties.liveRegion, isNot(true));

    pending.complete(_schedule(lineup.channels.single));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ultrawide long programs cover and tune from the timeline edge', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(3440, 1440);
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 8, 13, 12, 47);
    final lineup = _Lineup(2, anchor: now.subtract(const Duration(hours: 1)));
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    final tunes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (id) async => tunes.add(id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final program = guide.row('channel-0').programs.single;
    final cell = find.byKey(ValueKey(program.id));
    final cellRect = _drawnRect(tester, cell);
    final listRect = _drawnRect(
      tester,
      find.byKey(const Key('guide-schedule-list')),
    );
    expect(tester.getSize(cell).width, greaterThan(2000));
    expect(cellRect.right, closeTo(listRect.right, .01));
    guide.moveVertical(1);
    await tester.pumpAndSettle();
    final edge = Offset(listRect.right - 20, cellRect.center.dy);
    await tester.tapAt(edge);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(guide.focusedProgramId, program.id);
    await tester.tapAt(edge);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(edge);
    await tester.pumpAndSettle();
    expect(tunes, ['channel-0']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (restoredHours, message) in [
    (1, "Couldn’t change visible hours. Still showing 1 hour."),
    (2, "Couldn’t change visible hours. Still showing 2 hours."),
    (3, "Couldn’t change visible hours. Still showing 3 hours."),
  ]) {
    testWidgets(
      'Guide hours failure retains $restoredHours hours and Retry saves the choice',
      (tester) async {
        final store = _RetryStore();
        final lineup = _Lineup(
          1,
          store: store,
          scenario: LineupScenario(
            settings: LineupSettings(guideHours: restoredHours),
          ),
        );
        store.saved = PersistedState(settings: lineup.settings);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        addTearDown(guide.dispose);
        addTearDown(lineup.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: _guideCanvasBuilder,
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            home: Scaffold(
              body: GuideView(
                controller: guide,
                onClose: (_, _) {},
                onTune: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('guide-hours')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('4 hours').last);
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        final feedback = tester.widget<SnackBar>(find.byType(SnackBar));
        final roles = LineupTheme.of(tester.element(find.byType(SnackBar)));
        expect(feedback.backgroundColor, roles.elevatedSurface);
        expect(feedback.elevation, 0);
        expect(feedback.action!.textColor, roles.primaryText);
        expect(guide.guideHours, restoredHours);
        expect(lineup.settings.guideHours, restoredHours);
        expect(store.saved.settings.guideHours, restoredHours);
        expect(store.attempts, 1);
        store.fail = false;
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(guide.guideHours, 4);
        expect(lineup.settings.guideHours, 4);
        expect(store.saved.settings.guideHours, 4);
        expect(store.attempts, 2);
        expect(find.text(message), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final size in [const Size(1920, 1080), const Size(960, 720)]) {
    testWidgets('hours feedback paints above the grid and Now line at $size', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final now = DateTime(2026, 8, 13, 12, 47);
      final lineup = _Lineup(
        20,
        store: _RetryStore(),
        anchor: now.subtract(const Duration(hours: 1)),
      );
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      const boundaryKey = Key('feedback-paint-boundary');
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: _guideCanvasBuilder,
            home: GuideView(
              controller: guide,
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide-hours')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('4 hours').last);
      await tester.pumpAndSettle();
      final feedback = find.byType(SnackBar);
      final roles = LineupTheme.of(tester.element(feedback));
      final material = find.descendant(
        of: feedback,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Material && widget.color == roles.elevatedSurface,
        ),
      );
      final bannerRect = _drawnRect(tester, material);
      final lineRect = _drawnRect(
        tester,
        find.byKey(const Key('guide-now-line')),
      );
      final gridRect = _drawnRect(
        tester,
        find.byKey(const Key('guide-schedule-list')),
      );
      final crossing = Offset(lineRect.center.dx, bannerRect.top + 4);
      final gridCovered = Offset(bannerRect.right - 100, bannerRect.top + 4);
      expect(bannerRect.contains(crossing), isTrue);
      expect(lineRect.contains(crossing), isTrue);
      expect(gridRect.contains(gridCovered), isTrue);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final argb = roles.elevatedSurface.toARGB32();
        final expected = [
          (argb >> 16) & 255,
          (argb >> 8) & 255,
          argb & 255,
          255,
        ];
        for (final point in [crossing, gridCovered]) {
          final index = (point.dy.floor() * image.width + point.dx.floor()) * 4;
          expect(
            List.generate(4, (i) => bytes.getUint8(index + i)),
            expected,
            reason: 'The opaque banner must paint over the grid and Now line',
          );
        }
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final pending in [false, true]) {
    testWidgets(
      'Guide hours feedback leaves with its route (pending=$pending)',
      (tester) async {
        final store = _RetryStore();
        if (pending) store.saveGate = Completer<void>();
        final lineup = _Lineup(1, store: store);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        addTearDown(guide.dispose);
        addTearDown(lineup.dispose);
        final showGuide = ValueNotifier(true);
        addTearDown(showGuide.dispose);
        final shellMessenger = GlobalKey<ScaffoldMessengerState>();
        await tester.pumpWidget(
          MaterialApp(
            scaffoldMessengerKey: shellMessenger,
            builder: _guideCanvasBuilder,
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: showGuide,
                builder: (_, visible, _) => visible
                    ? GuideView(
                        controller: guide,
                        onClose: (_, _) {},
                        onTune: (_) async {},
                      )
                    : const Center(child: Text('Other route')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('guide-hours')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('4 hours').last);
        await tester.pumpAndSettle();
        expect(
          find.text("Couldn’t change visible hours. Still showing 2 hours."),
          pending ? findsNothing : findsOneWidget,
        );
        showGuide.value = false;
        await tester.pumpAndSettle();
        store.saveGate?.complete();
        await tester.pumpAndSettle();
        expect(find.text('Other route'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(guide.guideHours, 2);
        expect(tester.takeException(), isNull);
        shellMessenger.currentState!.showSnackBar(
          const SnackBar(content: Text('Shell feedback')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Shell feedback'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Guide ticks and resumes live while reopening preserves browsed inspection',
    (tester) async {
      var now = DateTime(2026, 8, 13, 23, 47);
      final lineup = _Lineup(2, anchor: now.subtract(const Duration(hours: 1)));
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async {
          loads++;
          return _schedule(channel);
        },
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      Widget app() => MaterialApp(
        builder: _guideCanvasBuilder,
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      now = DateTime(2026, 8, 14, 2, 17);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(guide.windowStart, DateTime(2026, 8, 14, 2));
      expect(
        guide.focusedProgram!.id,
        guide.currentProgram(guide.focusedChannelId!)!.id,
      );
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      now = DateTime(2026, 8, 14, 3, 47);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(guide.windowStart, DateTime(2026, 8, 14, 3, 30));
      guide.moveWindow(6);
      final browsed = guide.windowStart;
      guide.focusProgram(guide.row('channel-0').programs.first);
      final inspected = guide.focusedProgramId;
      await tester.pumpAndSettle();
      final roles = LineupTheme.of(
        tester.element(find.byKey(const Key('guide-now'))),
      );
      final button = tester.widget<TextButton>(
        find.byKey(const Key('guide-now')),
      );
      expect(button.style!.foregroundColor!.resolve({}), roles.primaryText);
      expect(find.text('← Now'), findsOneWidget);
      expect(materialTooltip('Return to live'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      now = now.add(const Duration(hours: 8));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(guide.windowStart, browsed);
      expect(guide.focusedProgramId, inspected);
      expect(loads, 2);
      await tester.tap(find.byKey(const Key('guide-now')));
      await tester.pumpAndSettle();
      expect(guide.followingLive, isTrue);
      expect(guide.nowOffScreen, isFalse);
      expect(
        tester.widget<TextButton>(find.byKey(const Key('guide-now'))).style,
        isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      now = now.add(const Duration(hours: 4));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(guide.windowStart.hour, now.hour);
      expect(loads, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final size in [const Size(1920, 1080), const Size(960, 720)]) {
    testWidgets(
      'Now outline points toward live time with accessible boundary states at $size',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        var now = DateTime(2026, 8, 13, 12, 47);
        final lineup = _Lineup(
          1,
          anchor: now.subtract(const Duration(hours: 1)),
        );
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => _schedule(channel),
        );
        addTearDown(guide.dispose);
        addTearDown(lineup.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(LineupThemeName.emberSteel),
            builder: _guideCanvasBuilder,
            home: GuideView(
              controller: guide,
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final control = find.byKey(const Key('guide-now'));
        final roles = LineupTheme.of(tester.element(control));
        expect(find.text('Now'), findsOneWidget);
        expect(tester.widget<TextButton>(control).style, isNull);
        guide.moveWindow(6);
        await tester.pumpAndSettle();
        void outlined(String label) {
          expect(find.text(label), findsOneWidget);
          expect(materialTooltip('Return to live'), findsOneWidget);
          expect(tester.getSemantics(control).label, 'Return to live');
          final button = tester.widget<TextButton>(control);
          final dropdown = find
              .ancestor(
                of: find.byKey(const Key('guide-hours')),
                matching: find.byType(LineupDropdownBox),
              )
              .first;
          final frame = tester
              .widgetList<Container>(
                find.descendant(of: dropdown, matching: find.byType(Container)),
              )
              .firstWhere(
                (c) =>
                    c.decoration is BoxDecoration &&
                    (c.decoration! as BoxDecoration).border != null,
              );
          final decoration = frame.decoration! as BoxDecoration;
          expect(
            button.style!.side!.resolve({}),
            (decoration.border! as Border).top,
          );
          final shape =
              button.style!.shape!.resolve({})! as RoundedRectangleBorder;
          expect(shape.borderRadius, decoration.borderRadius);
          expect(button.style!.foregroundColor!.resolve({}), roles.primaryText);
          expect(
            _drawnRect(tester, control).right,
            lessThanOrEqualTo(size.width),
          );
          expect(tester.takeException(), isNull);
        }

        outlined('← Now');
        now = guide.windowStart;
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(guide.nowOffScreen, isFalse);
        expect(find.text('Now'), findsOneWidget);
        expect(tester.widget<TextButton>(control).style, isNull);
        now = guide.windowEnd;
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(guide.nowOffScreen, isTrue);
        outlined('Now →');
        now = guide.windowEnd.subtract(const Duration(microseconds: 1));
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.text('Now'), findsOneWidget);
        expect(tester.widget<TextButton>(control).style, isNull);
        now = guide.windowStart.subtract(const Duration(microseconds: 1));
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        outlined('← Now');
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(guide.followingLive, isTrue);
        expect(guide.nowOffScreen, isFalse);
        expect(find.text('Now'), findsOneWidget);
        expect(tester.widget<TextButton>(control).style, isNull);
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final activation in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
  ]) {
    testWidgets('focused Guide controls own $activation without tuning', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final lineup = _Lineup(
        2,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      final now = DateTime.utc(2026, 10, 10, 12, 15);
      final ready = Channel(
        id: 'channel-0',
        number: 1,
        name: 'Channel 0',
        source: const ManualSource([
          ChannelItem(
            id: 'program-0',
            title: 'Program 0',
            duration: Duration(minutes: 30),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026, 10, 10, 12),
        shuffleSeed: 0,
      );
      lineup.fixtureActor.replaceChannels([
        ready,
        Channel(
          id: 'library-channel',
          number: 2,
          name: 'Library Channel',
          source: const LibrarySource(
            libraryId: 'library',
            libraryType: PlexLibraryType.show,
          ),
          playbackMode: PlaybackMode.sequential,
          anchor: ready.anchor,
          shuffleSeed: 1,
        ),
      ]);
      var retries = 0;
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async {
          if (channel.id == ready.id) return _schedule(ready);
          retries++;
          throw StateError('offline');
        },
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      var menus = 0;
      var closes = 0;
      var tunes = 0;
      var chords = 0;
      final grid = FocusNode(debugLabel: 'test grid');
      addTearDown(grid.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: Focus(
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  HardwareKeyboard.instance.isControlPressed &&
                  event.logicalKey == LogicalKeyboardKey.keyG) {
                chords++;
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: GuideView(
              watchingChannelId: ready.id,
              controller: guide,
              focusNode: grid,
              onClose: (_, _) => closes++,
              onTune: (_) async => tunes++,
              onOpenMenu: (_, _) => menus++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(guide.focusedProgram, isNotNull);
      Future<void> focus(Finder control) async {
        final leaf = find
            .descendant(
              of: control,
              matching: find.byWidgetPredicate(
                (widget) => widget is Text || widget is Icon,
              ),
            )
            .first;
        Focus.of(tester.element(leaf)).requestFocus();
        await tester.pump();
        expect(grid.hasPrimaryFocus, isFalse);
      }

      final menu = find.byKey(const Key('guide-app-menu'));
      await focus(menu);
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(menus, 1);
      expect(tunes, 0);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(chords, 1);
      expect(closes, 0);

      await focus(find.byKey(const Key('guide-back-to-player')));
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(closes, 1);
      expect(tunes, 0);
      guide.moveWindow(1);
      await tester.pumpAndSettle();
      expect(guide.followingLive, isFalse);
      await focus(find.byKey(const Key('guide-now')));
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(guide.followingLive, isTrue);
      expect(tunes, 0);

      for (final picker in ['guide-hours', 'guide-channel-filter']) {
        final control = find.byKey(Key(picker));
        // DropdownButton owns an internal focus node on its InkWell. Focus that
        // actual trigger rather than a selected-item Text inside its stack.
        final trigger = tester.widget<InkWell>(
          find.descendant(of: control, matching: find.byType(InkWell)).first,
        );
        final triggerFocus = trigger.focusNode!;
        triggerFocus.requestFocus();
        await tester.pumpAndSettle();
        expect(
          triggerFocus.hasPrimaryFocus,
          isTrue,
          reason: '$picker owns focus',
        );
        await tester.sendKeyEvent(activation);
        await tester.pumpAndSettle();
        expect(
          find.byType(LineupDropdownMenuRow),
          findsWidgets,
          reason: '$picker must open via $activation',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tunes, 0);
        expect(closes, 1, reason: 'popup Escape dismisses only the popup');
      }
      final beforeRetry = retries;
      await focus(find.widgetWithText(LineupInlineLink, 'Retry'));
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(retries, beforeRetry + 1);
      expect(tunes, 0);

      for (final key in [
        LogicalKeyboardKey.f2,
        LogicalKeyboardKey.escape,
        LogicalKeyboardKey.keyG,
        LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.goBack,
      ]) {
        await focus(menu);
        final beforeClose = closes;
        await tester.sendKeyEvent(
          key,
          // The simulator has no physical mapping for the remote Back key.
          physicalKey: key == LogicalKeyboardKey.goBack
              ? PhysicalKeyboardKey.escape
              : null,
        );
        await tester.pump();
        expect(closes, beforeClose + 1);
        expect(tunes, 0);
      }
      await _openGuideSearch(tester);
      final search = find.byKey(const Key('guide-channel-search'));
      await tester.enterText(search, 'channel');
      await tester.pump();
      final beforeSearchEscape = closes;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(guide.searchQuery, isEmpty);
      expect(closes, beforeSearchEscape);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(closes, beforeSearchEscape);
      if (search.evaluate().isNotEmpty) {
        expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      } else {
        expect(find.byKey(const Key('guide-search-button')), findsOneWidget);
      }

      final program = guide.currentProgram(ready.id)!;
      await tester.tap(find.byKey(ValueKey(program.id)));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(tunes, 0);
      await focus(find.byKey(ValueKey(program.id)));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(guide.focusedChannelId, 'library-channel');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(guide.focusedChannelId, ready.id);
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(guide.focusedProgramId, program.id);
      expect(tunes, 1);
      await focus(
        find
            .ancestor(of: find.text(ready.name), matching: find.byType(InkWell))
            .first,
      );
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(guide.focusedChannelId, ready.id);
      expect(tunes, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(guide.focusedProgramId, isNot(program.id));
      final upcoming = guide.focusedProgram!;
      expect(upcoming.isCurrentAt(guide.now), isFalse);
      await focus(find.byKey(ValueKey(upcoming.id)));
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(guide.selectedProgramId, upcoming.id);
      expect(tunes, 2);
      guide.playToNow();
      await tester.pumpAndSettle();
      grid.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(activation);
      await tester.pumpAndSettle();
      expect(tunes, 3);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'raw search editing survives row completion and unrelated notifications',
    (tester) async {
      final lineup = _Lineup(
        2,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      final pending = Completer<ScheduleIndex>();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) => channel.id == 'channel-0'
            ? Future.value(_schedule(channel))
            : pending.future,
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await _openGuideSearch(tester);
      final search = find.byKey(const Key('guide-channel-search'));
      await tester.enterText(search, 'channel ');
      await tester.pump();
      final editor = tester.widget<TextField>(search).controller!;
      final trailing = editor.value;
      expect(guide.searchQuery, 'channel');
      pending.complete(_schedule(lineup.channels.last));
      await tester.pumpAndSettle();
      expect(editor.value, trailing);
      expect(editor.text, 'channel ');
      await tester.enterText(search, 'channel 1');
      await tester.pump();
      expect(guide.channels.single.id, 'channel-1');

      const editing = TextEditingValue(
        text: 'ChAnnel 0 ',
        selection: TextSelection(baseOffset: 2, extentOffset: 5),
        composing: TextRange(start: 0, end: 7),
      );
      tester.testTextInput.updateEditingValue(editing);
      await tester.pump();
      expect(editor.value, editing);
      expect(guide.channels.single.id, 'channel-0');
      guide.refreshForPresentation();
      lineup.notifyListeners();
      await tester.pumpAndSettle();
      expect(editor.value, editing);
      guide.setSearchQuery('CHANNEL 0');
      await tester.pump();
      expect(editor.value, editing);
      guide.setSearchQuery('CHANNEL 1');
      await tester.pump();
      expect(
        editor.value,
        const TextEditingValue(
          text: 'channel 1',
          selection: TextSelection.collapsed(offset: 9),
        ),
      );
      guide.setSearchQuery('');
      await tester.pump();
      expect(editor.text, isEmpty);
      expect(guide.channels.length, 2);
      await tester.enterText(search, '   ');
      await tester.pump();
      expect(guide.searchQuery, isEmpty);
      expect(editor.text, '   ');
      expect(await lineup.logout(), isTrue);
      await tester.pumpAndSettle();
      expect(
        editor.text,
        isEmpty,
        reason: 'content reset clears even a normalized-empty raw edit',
      );
      expect(editor.value.composing, TextRange.empty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Guide find chord uses Command on macOS and Ctrl elsewhere', (
    tester,
  ) async {
    final lineup = _Lineup(3);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final search = find.byKey(const Key('guide-channel-search'));
    var findReachedParent = false;
    Future<bool> searchFocusedAfterChord(
      LogicalKeyboardKey modifier, {
      bool withControl = false,
    }) async {
      findReachedParent = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          home: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.keyF) {
                findReachedParent = true;
              }
              return KeyEventResult.ignored;
            },
            child: GuideView(
              controller: guide,
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final program = guide.currentProgram(lineup.channels.first.id)!;
      await tester.tap(find.byKey(ValueKey(program.id)));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      if (search.evaluate().isNotEmpty) {
        expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      } else {
        expect(find.byKey(const Key('guide-search-button')), findsOneWidget);
      }
      if (withControl) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      }
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      if (withControl) {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await tester.pumpAndSettle();
      return search.evaluate().isNotEmpty &&
          tester.widget<TextField>(search).focusNode!.hasFocus;
    }

    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(
        await searchFocusedAfterChord(LogicalKeyboardKey.controlLeft),
        isFalse,
      );
      expect(
        await searchFocusedAfterChord(LogicalKeyboardKey.metaLeft),
        isTrue,
      );
      expect(
        await searchFocusedAfterChord(
          LogicalKeyboardKey.metaLeft,
          withControl: true,
        ),
        isFalse,
        reason: 'Control-Command-F belongs to native fullscreen',
      );
      expect(findReachedParent, isTrue);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(
        await searchFocusedAfterChord(LogicalKeyboardKey.metaLeft),
        isFalse,
      );
      expect(
        await searchFocusedAfterChord(LogicalKeyboardKey.controlLeft),
        isTrue,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final tv in [false, true]) {
    testWidgets(
      'Guide no-match action clears and focuses the first result TV=$tv',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1920, 1080);
        addTearDown(tester.view.reset);
        final lineup = _Lineup(3);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final grid = FocusNode();
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(grid.dispose);
        var tunes = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              formFactor: profileFor(tv).formFactor,
            ),
            builder: _guideCanvasBuilderFor(tv),
            home: GuideView(
              controller: guide,
              focusNode: grid,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onClose: (_, _) {},
              onTune: (_) async => tunes++,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final nowLine = find.byKey(const Key('guide-now-line'));
        final nowMarker = find.byKey(const Key('guide-now-marker'));
        expect(nowLine, findsOneWidget);
        expect(nowMarker, findsOneWidget);
        guide.moveVertical(1);
        expect(guide.focusedChannelId, 'channel-1');
        await _openGuideSearch(tester);
        final search = find.byKey(const Key('guide-channel-search'));
        await tester.enterText(search, 'no matching channel');
        await tester.pumpAndSettle();
        expect(guide.channels, isEmpty);
        final results = find.byKey(const Key('guide-clear-search-results'));
        expect(results, findsOneWidget);
        expect(find.text('Clear search'), findsOneWidget);
        expect(find.textContaining('No matching channels'), findsOneWidget);
        final band = find.byKey(const Key('guide-information-details'));
        expect(
          find.descendant(of: band, matching: find.byType(RichText)),
          findsNothing,
        );
        expect(nowLine, findsNothing);
        expect(nowMarker, findsNothing);
        expect(find.byKey(const Key('guide-window-date')), findsOneWidget);
        expect(find.byKey(const Key('guide-time-label-2')), findsOneWidget);
        expect(
          find.byKey(const Key('guide-picture-in-picture')),
          findsOneWidget,
        );
        final resultsAction = tester.getSemantics(results).getSemanticsData();
        expect(resultsAction.label, 'Clear search');
        expect(resultsAction.hasAction(SemanticsAction.tap), isTrue);
        if (tv) {
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextButton>(results).focusNode!.hasPrimaryFocus,
            isTrue,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          expect(
            tester.widget<TextField>(search).focusNode!.hasPrimaryFocus,
            isTrue,
          );
          final resultsFocus = tester.widget<TextButton>(results).focusNode!;
          // The editor's own clear control and toolbar actions remain in traversal.
          for (var tab = 0; tab < 12 && !resultsFocus.hasPrimaryFocus; tab++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
          }
          expect(resultsFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        }
        await tester.pumpAndSettle();
        expect(guide.searchQuery, isEmpty);
        expect(guide.channels, hasLength(3));
        expect(guide.focusedChannelId, 'channel-0');
        expect(grid.hasPrimaryFocus, isTrue);
        expect(results, findsNothing);
        expect(nowLine, findsOneWidget);
        expect(nowMarker, findsOneWidget);
        expect(tunes, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      semanticsEnabled: true,
    );
  }

  for (final overrides in [false, true]) {
    testWidgets('Guide cell text is measured as drawn, overrides=$overrides', (
      tester,
    ) async {
      await tester.runAsync(loadPinnedTestFonts);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final now = DateTime.utc(2026, 1, 15, 12);
      final lineup = _Lineup(
        1,
        scenario: LineupScenario(
          channels: [
            Channel(
              id: 'digits',
              number: 1,
              name: 'Digits',
              source: const ManualSource([
                ChannelItem(
                  id: 'episode',
                  title: '11:11',
                  showTitle: '9-1-1',
                  seasonNumber: 1,
                  episodeNumber: 11,
                  duration: Duration(hours: 24),
                ),
              ]),
              playbackMode: PlaybackMode.sequential,
              anchor: now.subtract(const Duration(hours: 1)),
              shuffleSeed: 1,
            ),
          ],
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      addTearDown(lineup.dispose);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(boldText: overrides)
                .applyTextStyleOverrides(
                  lineHeightScaleFactorOverride: null,
                  letterSpacingOverride: overrides ? 3 : null,
                  wordSpacingOverride: overrides ? 5 : null,
                  paragraphSpacingOverride: null,
                ),
            child: _guideCanvasBuilder(context, child),
          ),
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final drawn = tester
          .renderObjectList<RenderParagraph>(
            find.descendant(
              of: find.byKey(ValueKey(guide.focusedProgram!.id)),
              matching: find.byType(RichText),
            ),
          )
          .toList();
      expect(
        drawn.map((paragraph) => paragraph.text.toPlainText()),
        containsAll(['9-1-1', 'S01E11', '11:11', ' · ']),
      );
      for (final paragraph in drawn) {
        final text = paragraph.text.toPlainText();
        expect(paragraph.didExceedMaxLines, isFalse, reason: text);
        expect(
          paragraph.size.width,
          closeTo(paragraph.getMaxIntrinsicWidth(double.infinity), .01),
          reason: text,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('search owns Escape and Enter focus without tuning', (
    tester,
  ) async {
    final lineup = _Lineup(3);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    var closes = 0;
    var tunes = 0;
    var appChords = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                HardwareKeyboard.instance.isControlPressed &&
                [
                  LogicalKeyboardKey.keyG,
                  LogicalKeyboardKey.keyP,
                ].contains(event.logicalKey)) {
              appChords++;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GuideView(
            controller: guide,
            onClose: (_, _) => closes++,
            onTune: (_) async => tunes++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openGuideSearch(tester);
    final search = find.byKey(const Key('guide-channel-search'));
    expect(find.byTooltip('Clear search'), findsNothing);
    await tester.tap(search);
    guide.moveWindow(2);
    final browsedStart = guide.windowStart;
    final inspected = guide.focusedProgramId;
    for (final key in [LogicalKeyboardKey.keyG, LogicalKeyboardKey.keyP]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(closes, 0);
      expect(guide.windowStart, browsedStart);
      expect(guide.focusedProgramId, inspected);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    expect(appChords, 2);

    await tester.enterText(search, '   ');
    await tester.pump();
    expect(guide.searchQuery, isEmpty);
    expect(find.byTooltip('Clear search'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.byTooltip('Clear search'), findsNothing);
    expect(tester.widget<TextField>(search).focusNode!.hasPrimaryFocus, isTrue);

    guide.setSearchQuery('CHANNEL 1');
    await tester.pump();
    final searchValue = tester.widget<TextField>(search).controller!.value;
    expect(searchValue.text, 'channel 1');
    expect(searchValue.selection, const TextSelection.collapsed(offset: 9));

    await tester.enterText(search, 'Channel 2');
    await tester.pump();
    expect(guide.channels.single.id, 'channel-2');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(guide.searchQuery, 'channel 2');
    expect(search, findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
    expect(tunes, 0);
    await tester.tap(search);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(guide.searchQuery, isEmpty);
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    expect(closes, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    if (search.evaluate().isNotEmpty) {
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
    } else {
      expect(find.byKey(const Key('guide-search-button')), findsOneWidget);
    }
    expect(tunes, 0);
    expect(closes, 0);

    if (find.byKey(const Key('guide-search-button')).evaluate().isNotEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    expect(guide.windowStart, isNot(browsedStart));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    expect(closes, 1);

    final tvLineup = _Lineup(3);
    final tvGuide = GuideController(
      lineup: tvLineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final tvFocus = FocusNode(debugLabel: 'Guide grid');
    addTearDown(tvFocus.dispose);
    addTearDown(tvGuide.dispose);
    addTearDown(tvLineup.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideTvCanvasBuilder,
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.tv,
        ),
        home: GuideView(
          controller: tvGuide,
          focusNode: tvFocus,
          onClose: (_, _) => closes++,
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tvSearchButton = find.byKey(const Key('guide-search-button'));
    final merged = tvSearchButton.evaluate().isNotEmpty;
    await _openGuideSearch(tester);
    final tvActivation = tester.widget<LineupTextFieldActivation>(
      find.byType(LineupTextFieldActivation),
    );
    final tvSearch = find.byKey(const Key('guide-channel-search'));
    tvActivation.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('   ');
    await tester.pump();
    expect(tester.widget<TextField>(tvSearch).controller!.text, '   ');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tvGuide.searchQuery, isEmpty);
    if (merged) {
      // Empty normalized search collapses directly to the merged search button.
      expect(
        tester.widget<IconButton>(tvSearchButton).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      expect(tester.testTextInput.isVisible, isFalse);
      await _openGuideSearch(tester);
      expect(tester.widget<TextField>(tvSearch).controller!.text, isEmpty);
    } else {
      expect(tester.widget<TextField>(tvSearch).controller!.text, isEmpty);
      expect(
        tester.widget<TextField>(tvSearch).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      expect(tester.testTextInput.isVisible, isTrue);
      expect(closes, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tvFocus.hasPrimaryFocus, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);
    }
    expect(closes, 1);

    tvActivation.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('retained');
    await tester.sendKeyEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(tvSearch).controller!.text, 'retained');
    expect(tvActivation.focusNode!.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);

    guide.dispose();
    lineup.dispose();
  });

  testWidgets(
    'timeline controls expose one aligned marker and 30-minute steps',
    (tester) async {
      final localMidnight = DateTime(2026, 1, 2);
      var now = localMidnight.toUtc().subtract(const Duration(minutes: 30));
      final lineup = _Lineup(2, anchor: now.subtract(const Duration(hours: 1)));
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder marker() => find.byKey(const Key('guide-now-line'));
      Finder focusedCell() => find.byKey(ValueKey(guide.focusedProgram!.id));

      expect(tester.takeException(), isNull);
      expect(marker(), findsOneWidget);
      expect(find.byKey(const Key('guide-midnight-date')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('guide-midnight-date'))).data,
        MaterialLocalizations.of(
          tester.element(find.byKey(const Key('guide-midnight-date'))),
        ).formatMediumDate(localMidnight),
      );
      expect(find.bySemanticsLabel('Current time'), findsOneWidget);
      expect(
        find.ancestor(
          of: marker(),
          matching: find.byWidgetPredicate(
            (widget) => widget is IgnorePointer && widget.ignoring,
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(marker()).dx,
        closeTo(tester.getTopLeft(focusedCell()).dx, 0.01),
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('guide-earlier')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('guide-later')));
      await tester.pump();
      expect(guide.windowStart, localMidnight.toUtc());
      expect(find.byKey(const Key('guide-midnight-date')), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide-earlier')));
      await tester.pump();
      expect(
        guide.windowStart,
        localMidnight.toUtc().subtract(const Duration(minutes: 30)),
      );

      guide.moveWindow(2);
      now = guide.windowStart.add(const Duration(hours: 1));
      await tester.pumpWidget(
        MaterialApp(
          builder: _guideCanvasBuilder,
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: GuideView(
            controller: guide,
            onClose: (_, _) {},
            onTune: (_) async {},
          ),
        ),
      );
      await tester.pump();

      expect(
        tester.getTopLeft(marker()).dx,
        closeTo(
          tester.getTopLeft(focusedCell()).dx +
              _drawnSize(tester, focusedCell()).width / 2,
          0.01,
        ),
      );

      guide.moveWindow(4);
      await tester.pump();
      expect(marker(), findsNothing);

      guide.dispose();
      lineup.dispose();
    },
  );

  testWidgets('removing a wrapping library label preserves channel search', (
    tester,
  ) async {
    const libraryId =
        'International television documentaries and limited series archive';
    final lineup = _Lineup(2);
    lineup.fixtureActor.replaceChannels([
      Channel(
        id: 'library-channel',
        number: 17,
        name: 'Library Channel',
        source: const LibrarySource(
          libraryId: libraryId,
          libraryType: PlexLibraryType.show,
        ),
        sourceLibraries: const {libraryId: libraryId},
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now(),
        shuffleSeed: 1,
      ),
      lineup.channels.last,
    ]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openGuideSearch(tester);
    await tester.enterText(
      find.byKey(const Key('guide-channel-search')),
      'Library',
    );
    guide.setChannelFilter((
      group: ChannelFilterGroup.library,
      value: libraryId,
    ));
    await tester.pump();

    final label = find.byKey(const Key('guide-active-channel-filter-label'));
    expect(label, findsOneWidget);
    expect(find.text('Channel filter'), findsOneWidget);
    expect(tester.widget<Text>(label).data, libraryId);
    expect(_drawnSize(tester, label).height, greaterThan(16));
    await tester.tap(find.byTooltip('Remove channel filter'));
    await tester.pump();
    expect(guide.channelFilterKey, ChannelFilter.all);
    expect(guide.searchQuery, 'library');

    guide.dispose();
    lineup.dispose();
  });

  testWidgets(
    'standard resolutions and enlarged text do not clip Guide controls',
    (tester) async {
      final lineup = _Lineup(
        20,
        scenario: LineupScenario(
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final size in const [
        Size(1280, 720),
        Size(1920, 1080),
        Size(2560, 1440),
        Size(3840, 2160),
      ]) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: _desktopCanvasChild(child!),
            ),
            home: GuideView(
              controller: guide,
              pictureInPicture: const ColoredBox(color: Colors.black),
              onClose: (_, _) {},
              onTune: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final search = find.byKey(const Key('guide-channel-search'));
        if (search.evaluate().isEmpty) {
          expect(find.byKey(const Key('guide-search-button')), findsOneWidget);
        } else {
          expect(search, findsOneWidget);
        }
        expect(find.byKey(const Key('guide-hours')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$size');
      }
      guide.dispose();
      lineup.dispose();
    },
  );

  testWidgets('Now Playing context remains stable while Guide focus moves', (
    tester,
  ) async {
    final lineup = _Lineup(
      2,
      scenario: LineupScenario(currentChannelId: 'channel-0'),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          watchingChannelId: lineup.currentChannelId,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final context = find.byKey(const Key('guide-now-playing-context'));
    expect(context, findsOneWidget);
    final contextText = tester.widget<Text>(context);
    expect(contextText.textAlign, TextAlign.right);
    expect(contextText.maxLines, 1);
    expect(contextText.overflow, TextOverflow.ellipsis);
    expect(tester.widget<Text>(context).data, contains('Channel 0'));

    guide.moveVertical(1);
    await tester.pump();
    expect(guide.focusedChannelId, 'channel-1');
    expect(tester.widget<Text>(context).data, contains('Channel 0'));

    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('guide-now-playing-context')), findsNothing);
    expect(find.text('Watching'), findsNothing);
    expect(lineup.currentChannelId, 'channel-0');

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('Now Playing context setting updates its Guide consumer', (
    tester,
  ) async {
    final lineup = _Lineup(
      2,
      scenario: LineupScenario(currentChannelId: 'channel-0'),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          watchingChannelId: lineup.currentChannelId,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-now-playing-context')), findsOneWidget);

    lineup.fixtureActor.publishSettings(
      lineup.settings.copyWith(nowWatchingBanner: false),
    );
    lineup.notifyListeners();
    await tester.pump();
    expect(find.byKey(const Key('guide-now-playing-context')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('vertical Guide position survives route disposal and return', (
    tester,
  ) async {
    final lineup = _Lineup(100);
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    Widget buildGuide() => MaterialApp(
      builder: _guideCanvasBuilder,
      home: GuideView(
        controller: guide,
        onClose: (_, _) {},
        onTune: (_) async {},
      ),
    );

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(buildGuide());
    await tester.pumpAndSettle();
    const scheduleList = Key('guide-schedule-list');
    final initialScrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(scheduleList),
        matching: find.byType(Scrollable),
      ),
    );
    initialScrollable.position.jumpTo(1200);
    await tester.pump();
    final rowHeight = tester
        .widget<ListView>(find.byKey(scheduleList))
        .itemExtent!;
    final remembered = guide.verticalOffsetFor(rowHeight);
    expect(remembered, greaterThan(500));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(buildGuide());
    await tester.pump();
    await tester.pump();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(scheduleList),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.pixels, closeTo(remembered, 1));

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('focused row survives row-height resize and route recreation', (
    tester,
  ) async {
    final lineup = _Lineup(
      100,
      scenario: LineupScenario(
        settings: const LineupSettings(reduceMotion: true),
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    Widget buildGuide() => MaterialApp(
      builder: _guideCanvasBuilder,
      home: GuideView(
        controller: guide,
        onClose: (_, _) {},
        onTune: (_) async {},
      ),
    );
    void expectFocusedRowVisible() {
      final list = tester.widget<ListView>(
        find.byKey(const Key('guide-schedule-list')),
      );
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('guide-schedule-list')),
          matching: find.byType(Scrollable),
        ),
      );
      final first = (scrollable.position.pixels / list.itemExtent!).floor();
      final visible = (scrollable.position.viewportDimension / list.itemExtent!)
          .ceil();
      expect(first, lessThanOrEqualTo(guide.focusedChannelIndex));
      expect(guide.focusedChannelIndex, lessThan(first + visible));
    }

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(buildGuide());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    for (var index = 0; index < 20; index++) {
      guide.moveVertical(1);
    }
    await tester.pump();
    await tester.pump();
    expect(guide.focusedChannelIndex, 20);

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 899);
    await tester.pump();
    await tester.pump();
    expectFocusedRowVisible();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    await tester.pumpWidget(buildGuide());
    await tester.pump();
    await tester.pump();
    expectFocusedRowVisible();

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('focus fully reveals a trailing partial row', (tester) async {
    final lineup = _Lineup(
      100,
      scenario: LineupScenario(
        settings: const LineupSettings(reduceMotion: true),
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pump();

    final list = tester.widget<ListView>(
      find.byKey(const Key('guide-schedule-list')),
    );
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('guide-schedule-list')),
        matching: find.byType(Scrollable),
      ),
    );
    final rowHeight = list.itemExtent!;
    scrollable.position.jumpTo(rowHeight * 3 + 5);
    await tester.pump();

    final trailingPartialRow =
        (scrollable.position.pixels / rowHeight).floor() +
        (scrollable.position.viewportDimension / rowHeight).floor();
    guide.moveVertical(trailingPartialRow);
    await tester.pump();
    await tester.pump();

    expect(guide.focusedChannelIndex, trailingPartialRow);
    final viewportTop = scrollable.position.pixels;
    final viewportBottom = viewportTop + scrollable.position.viewportDimension;
    final rowTop = rowHeight * trailingPartialRow;
    final rowBottom = rowTop + rowHeight;
    expect(rowTop, greaterThanOrEqualTo(viewportTop));
    expect(rowBottom, lessThanOrEqualTo(viewportBottom));

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });

  testWidgets('a visible focused row stays visible when the row count drops', (
    tester,
  ) async {
    final lineup = _Lineup(
      40,
      scenario: LineupScenario(
        settings: const LineupSettings(reduceMotion: true),
      ),
    );
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1920, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: _guideCanvasBuilder,
        home: GuideView(
          controller: guide,
          pictureInPicture: const SizedBox.expand(),
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    await tester.pump();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('guide-schedule-list')),
        matching: find.byType(Scrollable),
      ),
    );
    double rowHeight() => tester
        .widget<ListView>(find.byKey(const Key('guide-schedule-list')))
        .itemExtent!;
    int visibleRows() =>
        (scrollable.position.viewportDimension / rowHeight()).floor();
    expect(visibleRows(), 6);

    // Focus the last visible row; it is already visible, so nothing scrolls.
    guide.moveVertical(5);
    await tester.pump();
    await tester.pump();
    expect(scrollable.position.pixels, 0);

    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pump();
    await tester.pump();
    expect(visibleRows(), 5);
    final first = (scrollable.position.pixels / rowHeight()).round();
    expect(first, 1, reason: 'scroll only as far as the focused row needs');
    expect(guide.focusedChannelIndex, lessThan(first + visibleRows()));

    // A focused row the user scrolled away from is not pulled back.
    scrollable.position.jumpTo(rowHeight() * 20);
    await tester.pump();
    tester.view.physicalSize = const Size(1920, 1200);
    await tester.pump();
    await tester.pump();
    expect((scrollable.position.pixels / rowHeight()).round(), 20);

    await tester.pumpWidget(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  });
}

String _detailsMetadata(WidgetTester tester) => [
  tester.widget<Text>(find.byKey(const Key('guide-program-meta'))).data!,
  if (find.byKey(const Key('guide-info-genres')).evaluate().isNotEmpty)
    tester.widget<Text>(find.byKey(const Key('guide-info-genres'))).data!,
].join(' · ').replaceAll('\u00a0', ' ');

double _contrastRatio(Color first, Color second) {
  final a = first.computeLuminance() + .05;
  final b = second.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

ScheduleIndex _schedule(Channel channel) => buildSchedule(
  (channel.source as ManualSource).items,
  mode: channel.playbackMode,
  seed: channel.shuffleSeed,
);

String _testRange(DateTime start, DateTime end) {
  final from = _testTime(start.toLocal());
  final to = _testTime(end.toLocal());
  final period = to.substring(to.length - 3);
  return '${from.endsWith(period) ? from.substring(0, from.length - 3) : from}–$to';
}

String _testTime(DateTime value) =>
    const DefaultMaterialLocalizations().formatTimeOfDay(
      TimeOfDay.fromDateTime(value),
      alwaysUse24HourFormat: false,
    );

class _Lineup extends LineupController {
  _Lineup(
    int count, {
    LineupScenario? scenario,
    this.artworkBytes,
    this.artworkLoader,
    DateTime? anchor,
    AppStore? store,
  }) : super(
         store: store ?? MemoryAppStore(clientId: 'test'),
         credentials: MemoryCredentialStore(),
         plex: PlexClient(
           clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
         ),
         scenario: (scenario ?? const LineupScenario()).withDefaults(
           _defaults(count, anchor),
         ),
       );

  static LineupScenario _defaults(int count, DateTime? anchor) {
    final initialChannels = List.generate(
      count,
      (index) => Channel(
        id: 'channel-$index',
        number: index + 1,
        name: 'Channel $index',
        source: ManualSource([
          ChannelItem(
            id: 'program-$index',
            title: 'Program $index',
            duration: const Duration(hours: 24),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: anchor ?? DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: index,
      ),
    );

    return LineupScenario(channels: initialChannels, stage: SetupStage.ready);
  }

  final Uint8List? artworkBytes;
  final Future<Uint8List?> Function(Uri)? artworkLoader;
  int artworkLoads = 0;

  final programArtworkSizes = <(String, int, int)>[];

  @override
  Future<Uint8List?> artworkForPath(Uri path, {int? width, int? height}) async {
    artworkLoads++;
    return artworkLoader == null ? artworkBytes : await artworkLoader!(path);
  }

  @override
  Future<Uint8List?> programArtworkForPath(
    Uri path, {
    required int width,
    required int height,
  }) {
    programArtworkSizes.add((path.path, width, height));
    return artworkForPath(path);
  }
}

Future<Uint8List> _solidPng(WidgetTester tester, Color color) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(color, BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(40, 60);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

Future<Uint8List> _transparentLogoPng(WidgetTester tester) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder);
    final picture = recorder.endRecording();
    final image = await picture.toImage(600, 120);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

Future<Uint8List> _artI1LogoPng(
  WidgetTester tester, {
  required bool padded,
  Size size = const Size(600, 120),
}) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      padded ? const Rect.fromLTWH(140, 20, 320, 80) : Offset.zero & size,
      Paint()..color = _artI1LogoColor,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      size.width.toInt(),
      size.height.toInt(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

class _ArtI1GuideRaster {
  const _ArtI1GuideRaster({required this.visibleBounds});

  final Rect visibleBounds;
}

Future<_ArtI1GuideRaster> _waitForArtI1GuideRaster(
  WidgetTester tester,
  Key boundaryKey,
) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
    if (find.byKey(const Key('guide-clear-logo')).evaluate().isEmpty) continue;
    final capture = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      final image = await boundary.toImage();
      try {
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final bounds = _artI1VisibleBounds(rgba, image.width, image.height);
        if (bounds == null) return null;
        return _ArtI1GuideRaster(visibleBounds: bounds);
      } finally {
        image.dispose();
      }
    });
    if (capture != null) return capture;
  }
  throw TestFailure('Timed out waiting for the displayed ART-I1 logo frame');
}

Rect? _artI1VisibleBounds(ByteData rgba, int width, int height) {
  var left = width;
  var right = -1;
  var top = height;
  var bottom = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final offset = (y * width + x) * 4;
      final red = rgba.getUint8(offset);
      final green = rgba.getUint8(offset + 1);
      final blue = rgba.getUint8(offset + 2);
      final alpha = rgba.getUint8(offset + 3);
      if (alpha >= 240 &&
          (red - 25).abs() < 24 &&
          (green - 230).abs() < 24 &&
          (blue - 212).abs() < 24) {
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
      }
    }
  }
  if (right < left || bottom < top) return null;
  return Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    (right + 1).toDouble(),
    (bottom + 1).toDouble(),
  );
}

class _CountingGuideController extends GuideController {
  _CountingGuideController({
    required super.lineup,
    required super.loadSchedule,
  });

  int viewportRequests = 0;

  @override
  void requestViewport(int firstIndex, int visibleCount) {
    viewportRequests++;
    super.requestViewport(firstIndex, visibleCount);
  }
}

class _RetryStore extends MemoryAppStore {
  _RetryStore() : super(clientId: 'test');

  Completer<void>? saveGate;
  bool fail = true;
  int attempts = 0;
  PersistedState saved = const PersistedState();

  @override
  Future<void> save(PersistedState state) async {
    attempts++;
    await saveGate?.future;
    if (fail) throw StateError('Synthetic save failure');
    saved = state;
    await super.save(state);
  }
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

class _GuideBoundsPlayer extends FixturePlayer {
  final rects = <PlayerVideoRect>[];
  @override
  Future<void> setVideoRect(PlayerVideoRect rect) async => rects.add(rect);
}

Future<void> _openGuideSearch(WidgetTester tester) async {
  final button = find.byKey(const Key('guide-search-button'));
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }
}
