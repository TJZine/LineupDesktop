import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/channels_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/ui_fixture.dart';

const _profile = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);
Finder _key(String key) => find.byKey(Key(key));

void main() {
  setUpAll(loadPinnedTestFonts);
  for (final size in const [Size(960, 600), Size(1280, 800)]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('Wide Guide header ${size.width}, text $scale', (t) async {
        final f = _Fixture(t, size, scale);
        var closed = 0;
        await f.pump(
          GuideView(
            controller: f.guide,
            watchingChannelId: 'synthetic-guide',
            onClose: (_, _) => closed++,
            onTune: (_) async {},
            onOpenMenu: (_, _) {},
          ),
        );
        final start = f.guide.windowStart;
        final later = _key('guide-later');
        final earlier = _key('guide-earlier');
        final now = _key('guide-now');
        await f.tapEdge(later);
        expect(f.guide.windowStart, start.add(const Duration(minutes: 30)));
        await f.tapEdge(earlier, right: true);
        expect(f.guide.windowStart, start);
        await f.tapEdge(later);
        await f.tapEdge(now, right: true);
        expect(f.guide.windowStart, start);
        await f.tapEdge(_key('guide-hours'));
        await f.choose('2 hours', '3 hours');
        expect(f.guide.guideHours, 3);
        await f.tapEdge(_key('guide-channel-filter'), right: true);
        await f.choose('All channels', 'Custom');
        expect(f.guide.channelFilterKey.value, 'custom');
        if (size.width == 960 && scale > 1) {
          expect(
            f.bounds(_key('guide-channel-filter')).bottom + 6 * .9,
            lessThanOrEqualTo(f.bounds(_key('guide-channel-search')).top + .01),
          );
        }
        await f.tapEdge(find.byTooltip('Remove channel filter'), right: true);
        expect(f.guide.channelFilterKey, ChannelFilter.all);
        final search = _key('guide-channel-search');
        final open = _key('guide-search-button');
        if (open.evaluate().isNotEmpty) {
          await f.tapEdge(open);
        } else {
          await f.tapEdge(search);
        }
        await f.reopenKeyboard(search);
        await t.enterText(search, 'Synth');
        await t.pumpAndSettle();
        expect(f.guide.searchQuery, isNotEmpty);
        final focus = t.widget<TextField>(search).focusNode!;
        focus.unfocus();
        await t.pumpAndSettle();
        expect(focus.hasFocus, isFalse);
        await f.tapEdge(search);
        expect(focus.hasFocus, isTrue);
        expect(t.testTextInput.isVisible, isTrue);
        final clear = find.byTooltip('Clear search');
        expect(
          (f.bounds(search).right - f.bounds(clear).left).abs(),
          lessThan(.01),
        );
        await f.tapEdge(clear);
        expect(f.guide.searchQuery, isEmpty);
        await f.tapEdge(_key('guide-back-to-player'));
        expect(closed, 1);
        await t.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final width in [915.0, 1280.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final failure in [false, true]) {
        testWidgets(
          'Landscape Guide keeps rows while typing at $width, $scale, failure $failure',
          (t) async {
            final f = _Fixture(t, Size(width, 412), scale, count: 32);
            t.view
              ..padding = const FakeViewPadding(left: 72, right: 72)
              ..viewPadding = const FakeViewPadding(left: 72, right: 72);
            await f.pump(
              GuideView(
                controller: f.guide,
                watchingChannelId: failure ? null : 'synthetic-guide',
                onClose: (_, _) {},
                onOpenMenu: (_, _) {},
                onTune: (_) async {},
                handheldFailureStrip: failure
                    ? const SizedBox(
                        height: 130,
                        child: Text('Playback failed'),
                      )
                    : null,
              ),
            );
            final search = _key('guide-channel-search');
            final button = _key('guide-search-button');
            if (button.evaluate().isNotEmpty) await f.tapEdge(button);
            await t.tap(search);
            await t.enterText(search, 'Synth');
            await t.pumpAndSettle();
            final focus = t.widget<TextField>(search).focusNode!;
            final list = _key('guide-schedule-list');
            final scroller = find
                .descendant(of: list, matching: find.byType(Scrollable))
                .first;
            final state = t.state<ScrollableState>(scroller);
            void checkFirst(int index) {
              final row = _key('guide-row-cursor-row-$index');
              expect(
                f.transformedBounds(row).top,
                closeTo(f.transformedBounds(list).top, 1),
              );
            }

            var first = 4;
            state.position.jumpTo(first * t.widget<ListView>(list).itemExtent!);
            await t.pumpAndSettle();
            checkFirst(first);
            for (final height in [200, 240, 300, 0]) {
              t.view.viewInsets = FakeViewPadding(bottom: height * 2.0);
              await t.pumpAndSettle();
              expect(focus.hasPrimaryFocus, isTrue);
              final viewport = f.transformedBounds(list);
              expect(viewport.bottom, lessThanOrEqualTo(412 - height + .01));
              expect(viewport.height, greaterThanOrEqualTo(48 - .01));
              expect(
                f.bounds(search).bottom,
                lessThanOrEqualTo(viewport.top + .01),
              );
              f.bounds(find.byTooltip('Clear search'));
              expect(t.state<ScrollableState>(scroller), same(state));
              checkFirst(first);
              if (height == 300 || (height > 0 && (width == 915 || failure))) {
                for (final key in [
                  'guide-channel-filter',
                  'guide-hours',
                  'guide-app-menu',
                  'guide-later',
                ]) {
                  expect(_key(key), findsNothing);
                }
                expect(find.text('Playback failed'), findsNothing);
                expect(f.bounds(search).top, closeTo(0, .1));
                // Playback shows through anything the Guide leaves open.
                expect(
                  find.ancestor(
                    of: list,
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w is ColoredBox &&
                          w.color ==
                              LineupTheme.of(t.element(list)).deepBackground,
                    ),
                  ),
                  findsOneWidget,
                );
              }
              if (height == 300) {
                first = 12;
                state.position.jumpTo(
                  first * t.widget<ListView>(list).itemExtent!,
                );
                await t.pumpAndSettle();
                checkFirst(first);
              }
            }
            expect(
              find.text('Playback failed'),
              failure ? findsOneWidget : findsNothing,
            );
            final filter = _key('guide-channel-filter');
            await f.tapEdge(filter);
            await f.choose('All channels', 'Custom');
            expect(f.guide.channelFilterKey.value, 'custom');
            await t.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }

  testWidgets(
    'Guide keeps its first channel when the keyboard hides the focus',
    (t) async {
      final f = _Fixture(t, const Size(960, 600), 1, count: 32);
      await f.pump(
        GuideView(
          controller: f.guide,
          watchingChannelId: 'synthetic-guide',
          onClose: (_, _) {},
          onOpenMenu: (_, _) {},
          onTune: (_) async {},
        ),
      );
      final list = _key('guide-schedule-list');
      double top(int index) =>
          f.transformedBounds(_key('guide-row-cursor-row-$index')).top;
      f.guide.moveVertical(3);
      await t.pumpAndSettle();
      expect(f.guide.focusedChannelIndex, 3);
      final origin = f.transformedBounds(list).top;
      final rowOne = top(1) - origin;
      await t.tap(_key('guide-channel-search'));
      t.view.viewInsets = const FakeViewPadding(bottom: 600);
      await t.pumpAndSettle();
      ScrollPosition position() => t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      expect(position().pixels, closeTo(0, .1));
      t.view.viewInsets = FakeViewPadding.zero;
      await t.pumpAndSettle();
      expect(position().pixels, closeTo(0, .1));
      expect(top(1) - f.transformedBounds(list).top, closeTo(rowOne, 1));
    },
  );

  testWidgets('Guide menu selection survives keyboard dismissal', (t) async {
    final f = _Fixture(t, const Size(915, 412), 1);
    await f.pump(
      GuideView(
        controller: f.guide,
        onClose: (_, _) {},
        onOpenMenu: (_, _) {},
        onTune: (_) async {},
      ),
    );
    await t.tap(_key('guide-channel-search'));
    t.view.viewInsets = const FakeViewPadding(bottom: 400);
    await t.pumpAndSettle();
    final hours = _key('guide-hours');
    await t.drag(_key('guide-schedule-list'), const Offset(0, 400));
    await t.pumpAndSettle();
    expect(hours, findsNothing);
    t.view.viewInsets = const FakeViewPadding(bottom: 100);
    await t.pumpAndSettle();
    await f.tapEdge(hours);
    // A late inset during the keyboard animation can hide the trigger
    // after its popup has opened. It must survive until selection.
    t.view.viewInsets = const FakeViewPadding(bottom: 400);
    await t.pumpAndSettle();
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await f.choose('2 hours', '3 hours');
    expect(f.guide.guideHours, 3);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Short Guide scrolls failed schedules and Retry with the rows', (
    t,
  ) async {
    final attempts = <String, int>{};
    final f = _Fixture(
      t,
      const Size(915, 412),
      2,
      count: 10,
      loadSchedule: (channel) async {
        attempts.update(channel.id, (i) => i + 1, ifAbsent: () => 1);
        throw StateError('offline');
      },
    );
    t.view
      ..padding = const FakeViewPadding(left: 72, right: 72)
      ..viewPadding = const FakeViewPadding(left: 72, right: 72);
    await f.pump(
      GuideView(
        controller: f.guide,
        onClose: (_, _) {},
        onOpenMenu: (_, _) {},
        onTune: (_) async {},
      ),
    );
    await t.tap(_key('guide-channel-search'));
    t.view.viewInsets = const FakeViewPadding(bottom: 600);
    await t.pumpAndSettle();
    final list = _key('guide-schedule-list');
    final retry = find
        .descendant(of: list, matching: find.text('Retry'))
        .hitTestable();
    expect(retry, findsOneWidget);
    expect(_key('guide-now-line'), findsNothing);
    await t.drag(list, const Offset(0, -110));
    await t.pumpAndSettle();
    expect(t.widget<ListView>(list).controller!.offset, greaterThan(0));
    expect(retry, findsOneWidget);
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(attempts['synthetic-guide'], 2);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final (size, scales) in [
    (const Size(840, 360), [1.0, 1.3, 2.0]),
    (const Size(915, 412), [1.0, 1.3, 2.0]),
    (const Size(960, 600), [1.0, 2.0]),
    (const Size(1280, 800), [2.0]),
  ]) {
    for (final scale in scales) {
      testWidgets(
        'Wide Guide always shows a whole Retry at $size, text $scale',
        (t) async {
          final f = _Fixture(
            t,
            size,
            scale,
            count: 32,
            loadSchedule: (_) async => throw StateError('offline'),
          );
          await f.pump(
            GuideView(
              controller: f.guide,
              onClose: (_, _) {},
              onOpenMenu: (_, _) {},
              onTune: (_) async {},
            ),
          );
          final list = _key('guide-schedule-list');
          // Search and Retry are each a touch target high. Where the keyboard
          // leaves less than both, Retry begins whole and scrolls.
          void checkRetry(String where, {double keyboard = 0}) {
            expect(t.takeException(), isNull, reason: where);
            final grid = f.transformedBounds(list);
            final room = size.height - 24 - keyboard >= 48 + 56;
            final retry = find.widgetWithText(OutlinedButton, 'Retry');
            expect(retry, findsOneWidget, reason: where);
            final heading = find.text("Schedules couldn’t load");
            for (final part in [retry, heading]) {
              final box = f.transformedBounds(part);
              expect(box.top, greaterThan(grid.top - .1), reason: where);
              expect(box.top, lessThan(grid.bottom), reason: where);
              if (room) {
                expect(box.bottom, lessThan(grid.bottom + .1), reason: where);
              }
            }
            if (room) f.transformedBounds(retry.hitTestable());
          }

          checkRetry('at rest');
          final button = _key('guide-search-button');
          if (button.evaluate().isNotEmpty) await f.tapEdge(button);
          await t.tap(_key('guide-channel-search'));
          await t.pumpAndSettle();
          // Every whole-row offset, among them those whose division by the row
          // height lands just below the row.
          for (final height in [300.0, 240.0, 0.0]) {
            if (size.height - height < 100) continue;
            t.view
              ..viewInsets = FakeViewPadding(bottom: height * 2)
              ..padding = FakeViewPadding(top: 48, bottom: height > 0 ? 0 : 48);
            await t.pumpAndSettle();
            final extent = t.widget<ListView>(list).itemExtent!;
            final position = t.widget<ListView>(list).controller!.position;
            for (var row = 0; row * extent <= position.maxScrollExtent; row++) {
              position.jumpTo(row * extent);
              await t.pumpAndSettle();
              checkRetry('keyboard $height, row $row', keyboard: height);
            }
          }
          await t.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  for (final size in const [Size(840, 360), Size(915, 412)]) {
    testWidgets(
      'A channel that loaded stays within reach below a failed one at $size',
      (t) async {
        final f = _Fixture(
          t,
          size,
          2,
          count: 2,
          loadSchedule: (channel) async => channel.id == 'row-1'
              ? buildSchedule(
                  (channel.source as ManualSource).items,
                  mode: channel.playbackMode,
                  seed: channel.shuffleSeed,
                )
              : throw StateError('offline'),
        );
        await f.pump(
          GuideView(
            controller: f.guide,
            onClose: (_, _) {},
            onOpenMenu: (_, _) {},
            onTune: (_) async {},
          ),
        );
        expect(f.guide.row('row-1').state, GuideLoadState.ready);
        expect(find.text('Retry'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pumpAndSettle();
        expect(f.guide.focusedChannelId, 'row-1');
        final grid = f.transformedBounds(_key('guide-schedule-list'));
        final row = f.transformedBounds(_key('guide-row-cursor-row-1'));
        expect(row.top, closeTo(grid.top, 1));
        expect(find.text('Retry'), findsNothing);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          isNot('Guide retry all schedules'),
        );
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Arrow keys leave the inline Retry of a short Guide', (t) async {
    final f = _Fixture(
      t,
      const Size(840, 360),
      2,
      count: 10,
      loadSchedule: (_) async => throw StateError('offline'),
    );
    await f.pump(
      GuideView(
        controller: f.guide,
        onClose: (_, _) {},
        onOpenMenu: (_, _) {},
        onTune: (_) async {},
      ),
    );
    String? focus() => FocusManager.instance.primaryFocus?.debugLabel;
    expect(
      find.descendant(
        of: _key('guide-schedule-list'),
        matching: find.text('Retry'),
      ),
      findsOneWidget,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    final row = f.guide.focusedChannelIndex;
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(focus(), 'Guide retry all schedules');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focus(), isNot('Guide retry all schedules'));
    expect(f.guide.focusedChannelIndex, row + 1);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(focus(), isNot('Guide retry all schedules'));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A long press on the outer edge shows only the tooltip', (
    t,
  ) async {
    final f = _Fixture(t, const Size(1280, 800), 1);
    await f.pump(
      GuideView(
        controller: f.guide,
        watchingChannelId: 'synthetic-guide',
        onClose: (_, _) {},
        onOpenMenu: (_, _) {},
        onTune: (_) async {},
      ),
    );
    final start = f.guide.windowStart;
    final target = f.bounds(_key('guide-later'));
    await t.longPressAt(target.topLeft + const Offset(.5, .5));
    await t.pump(const Duration(milliseconds: 200));
    expect(
      find.text('Later by 30 minutes', findRichText: true),
      findsOneWidget,
    );
    expect(f.guide.windowStart, start);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Large focus indicators do not resize hours across layout changes',
    (t) async {
      final f = _Fixture(t, const Size(1280, 800), 1, largeFocus: true);
      await f.pump(
        GuideView(
          controller: f.guide,
          watchingChannelId: 'synthetic-guide',
          onClose: (_, _) {},
          onOpenMenu: (_, _) {},
          onTune: (_) async {},
        ),
      );
      final hours = _key('guide-hours');
      final box = find.ancestor(
        of: hours,
        matching: find.byType(LineupDropdownBox),
      );
      final later = _key('guide-later');
      final search = _key('guide-channel-search');
      final layouts = <String>{};
      for (final width in [1280, 1100, 960, 915, 880]) {
        t.view.physicalSize =
            Size(width.toDouble(), width == 1280 ? 800 : 600) * 2;
        await t.pumpAndSettle();
        final focus = t.widget<DropdownButton<int>>(hours).focusNode!;
        t.widget<IconButton>(later).focusNode!.requestFocus();
        await t.pumpAndSettle();
        final before = f.transformedBounds(box);
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        expect(f.transformedBounds(box), before);
        layouts.add(
          search.evaluate().isEmpty
              ? 'merged'
              : f.bounds(_key('guide-channel-filter')).bottom <=
                    f.bounds(search).top
              ? 'wrapped'
              : 'single',
        );
      }
      expect(layouts, {'merged', 'single', 'wrapped'});
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final empty in [false, true]) {
    testWidgets('Wide Channels header, empty $empty', (t) async {
      final f = _Fixture(t, const Size(1280, 800), 1, empty: empty);
      final menu = FocusNode();
      addTearDown(menu.dispose);
      final player = PlayerCoordinator(
        player: FixturePlayer(),
        lineup: f.lineup,
        guide: f.guide,
        clock: f.clock,
      );
      addTearDown(player.dispose);
      await f.pump(
        ChannelsView(
          controller: f.lineup,
          player: player,
          onOpenPlayer: () {},
          onOpenMenu: (_, _) {},
          menuFocusNode: menu,
        ),
      );
      if (!empty) {
        final search = _key('channels-search');
        await f.tapEdge(search, right: true);
        await f.reopenKeyboard(search);
        await f.tapEdge(_key('channels-filter'));
        await f.choose('All channels', 'Custom');
        expect(find.text('Custom').hitTestable(), findsWidgets);
        await f.tapEdge(_key('channels-view'), right: true);
        await f.choose('Channel order', 'Grouped by source');
        expect(
          find.text('Your lineup, grouped by where each channel comes from.'),
          findsOneWidget,
        );
        expect(
          f.bounds(find.text('Reorder channels')).left -
              f.bounds(find.text('Select')).right,
          greaterThanOrEqualTo(8 * .8 - .01),
        );
        await f.tapEdge(find.text('Select'), right: true);
        expect(find.text('Select all matching'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        await f.tapEdge(find.text('Reorder channels'));
        expect(_key('channels-reorder-list'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
      }
      await f.tapEdge(
        find.text(empty ? 'Generate lineup…' : 'Update lineup…'),
        right: true,
      );
      expect(f.lineup.stage, SetupStage.channelSetup);
      await f.tapEdge(find.text('Add a custom channel'));
      expect(find.byType(ChannelStudioView), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}

class _Fixture {
  _Fixture(
    this.t,
    this.size,
    this.scale, {
    bool empty = false,
    int count = 1,
    GuideScheduleLoader? loadSchedule,
    this.largeFocus = false,
  }) {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.view
      ..devicePixelRatio = 2
      ..physicalSize = size * 2
      ..padding = const FakeViewPadding(top: 48, bottom: 48)
      ..viewPadding = const FakeViewPadding(top: 48, bottom: 48);
    addTearDown(t.view.reset);
    lineup = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        settings: const LineupSettings(reduceMotion: true),
        channels: [
          if (!empty) syntheticGuideChannel(),
          for (var i = 1; i < count; i++)
            Channel(
              id: 'row-$i',
              number: 7 + i,
              name: 'Synthetic $i',
              source: syntheticGuideChannel().source,
              playbackMode: PlaybackMode.sequential,
              anchor: clock(),
              shuffleSeed: i,
            ),
        ],
      ),
    );
    guide = GuideController(
      lineup: lineup,
      clock: clock,
      loadSchedule: loadSchedule,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
  }

  final WidgetTester t;
  final Size size;
  final double scale;
  final bool largeFocus;
  late final FixtureController lineup;
  late final GuideController guide;
  DateTime clock() => DateTime.utc(2026, 1, 15, 9);

  Future<void> pump(Widget child) async {
    await t.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.handheld,
          largeFocusIndicators: largeFocus,
        ),
        builder: (context, navigator) => DeviceProfileScope(
          profile: _profile,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: AndroidFontScale(scale),
              disableAnimations: true,
            ),
            child: LineupCanvas(child: navigator!),
          ),
        ),
        home: Scaffold(body: SafeArea(child: child)),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> reopenKeyboard(Finder search) async {
    final focus = t.widget<TextField>(search).focusNode!;
    expect(focus.hasFocus, isTrue);
    expect(t.testTextInput.isVisible, isTrue);
    t.testTextInput.hide();
    await t.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    expect(t.testTextInput.isVisible, isFalse);
    await tapEdge(search);
    expect(t.testTextInput.isVisible, isTrue);
  }

  // The closed trigger and its popup have separate geometry.
  Future<void> choose(String first, String second) async {
    Rect option(String label) {
      final item = find
          .ancestor(
            of: find.text(label).hitTestable().last,
            matching: find.byType(InkWell),
          )
          .first;
      expectHandheldTarget(t, item, touch: true);
      return transformedBounds(item);
    }

    final upper = option(first);
    final lower = option(second);
    expect(upper.bottom, closeTo(lower.top, .01));
    await t.tapAt(lower.topCenter + const Offset(0, .5));
    await t.pumpAndSettle();
  }

  Rect transformedBounds(Finder finder) {
    final box = t.renderObject<RenderBox>(finder);
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  Rect bounds(Finder visual) {
    final target = find
        .ancestor(of: visual, matching: find.byType(LineupTouchTarget))
        .first;
    expectHandheldTarget(t, target, touch: true);
    final box = t.renderObject<RenderBox>(target);
    expect(
      box.size.shortestSide,
      greaterThanOrEqualTo(
        LineupCanvas.compositionOf(t.element(target)) ==
                LineupComposition.handheld
            ? 54
            : 60,
      ),
    );
    return transformedBounds(target);
  }

  Future<void> tapEdge(Finder visual, {bool right = false}) async {
    final rect = bounds(visual);
    await t.tapAt(
      right
          ? rect.bottomRight - const Offset(.5, .5)
          : rect.topLeft + const Offset(.5, .5),
    );
    await t.pumpAndSettle();
  }
}
