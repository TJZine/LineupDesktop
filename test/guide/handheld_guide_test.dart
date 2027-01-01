import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart'
    show LineupScenario, SetupStage;
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/handheld_text.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/material_tooltip.dart';
import '../support/ui_fixture.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);
const _scheduleKey = Key('guide-schedule-list');
const _nowLineKey = Key('guide-now-line');
const _sheetKey = Key('handheld-program-sheet');
const _watchKey = Key('handheld-program-watch');
const _searchKey = Key('guide-channel-search');
const _activePillKey = Key('handheld-guide-active-pill');
final _origin = DateTime(2026, 1, 15, 9);

const _configs = [
  (Size(412, 915), 2.625),
  (Size(360, 800), 3.0),
  (Size(800, 1280), 2.0),
  (Size(600, 960), 2.0),
  (Size(690, 840), 2.6),
  (Size(960, 600), 2.0),
  (Size(1280, 800), 2.0),
];

const _programs = [
  ChannelItem(
    id: 'first',
    title: 'First episode',
    showTitle: 'Morning Cinema',
    seasonNumber: 3,
    episodeNumber: 3,
    duration: Duration(minutes: 30),
  ),
  ChannelItem(
    id: 'second',
    title: 'Documentary and Discovery',
    duration: Duration(minutes: 30),
    summary: 'A synthetic story for exercising the Guide details sheet.',
  ),
  ChannelItem(
    id: 'third',
    title: 'Midday Cinema',
    duration: Duration(minutes: 30),
  ),
];

void main() {
  setUpAll(loadPinnedTestFonts);
  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  void focused(WidgetTester t, Finder target, {bool large = false}) {
    expect(target.hitTestable(), findsOneWidget);
    final focus = FocusManager.instance.primaryFocus!;
    expect(
      find.descendant(
        of: target,
        matching: find.byElementPredicate((e) => identical(e, focus.context)),
      ),
      findsOneWidget,
    );
    final roles = LineupTheme.of(t.element(target));
    final frames = t.widgetList<DecoratedBox>(
      find.descendant(of: target, matching: find.byType(DecoratedBox)),
    );
    expect(
      frames.any(
        (box) =>
            box.position == DecorationPosition.foreground &&
            box.decoration is BoxDecoration &&
            (box.decoration as BoxDecoration).border ==
                Border.all(color: roles.focusBorder, width: large ? 5 : 3),
      ),
      isTrue,
    );
  }

  for (final (sheet, replace) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    _testGuideWidgets(
      'Lost airing returns to the grid after a tile detour, sheet=$sheet replacement=$replace',
      (t) async {
        _configure(t, const Size(412, 915), 3, 1);
        final f = _GuideFixture();
        await f.mount(t);
        final live = find.byKey(ValueKey(f.guide.currentProgram('ch-0')!.id));
        await press(t, LogicalKeyboardKey.arrowDown);
        focused(t, live);
        await press(t, LogicalKeyboardKey.arrowLeft);
        focused(t, _tile(0));
        await press(t, LogicalKeyboardKey.arrowRight);
        focused(t, live);
        if (sheet) {
          await t.longPress(live);
          await t.pumpAndSettle();
          expect(find.byKey(_sheetKey), findsOneWidget);
          await press(t, LogicalKeyboardKey.tab);
          await press(t, LogicalKeyboardKey.tab);
          expect(
            find.descendant(
              of: find.byKey(_sheetKey),
              matching: find.byElementPredicate(
                (e) =>
                    identical(e, FocusManager.instance.primaryFocus?.context),
              ),
            ),
            findsOneWidget,
          );
        }
        final before = FocusManager.instance.primaryFocus;
        if (replace) {
          f.lineup.fixtureActor.replaceChannels([
            f.lineup.channels.first.copyWith(
              anchor: _origin.add(const Duration(minutes: 1)),
            ),
            ...f.lineup.channels.skip(1),
          ]);
        } else {
          f.now = _origin.add(const Duration(minutes: 30));
          await t.pump(const Duration(seconds: 30));
        }
        await t.pumpAndSettle();
        expect(live, findsNothing);
        if (sheet) {
          expect(FocusManager.instance.primaryFocus, same(before));
          expect(find.byKey(_sheetKey), findsOneWidget);
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
        }
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
        await press(t, LogicalKeyboardKey.enter);
        expect(f.tunes, isEmpty);
        expect(find.byKey(_sheetKey), findsNothing);
        await f.unmount(t);
      },
    );
  }

  _testGuideWidgets(
    'Global failure moves tile focus to Retry and Enter retries',
    (t) async {
      _configure(t, const Size(360, 800), 3, 1);
      final f = _GuideFixture(channelCount: 2);
      for (final channel in f.guide.channels) {
        f.pending[channel.id] = Completer<ScheduleIndex>();
      }
      await f.mount(t);
      await press(t, LogicalKeyboardKey.arrowRight);
      focused(t, _tile(0));
      for (final pending in f.pending.values) {
        pending.completeError(StateError('offline'));
      }
      f.pending.clear();
      await t.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      final retry = t
          .widget<OutlinedButton>(find.byType(OutlinedButton))
          .focusNode!;
      final moved = retry.hasPrimaryFocus;
      await press(t, LogicalKeyboardKey.enter);
      expect(f.tunes, isEmpty);
      expect(moved, isTrue);
      expect(find.text('Retry'), findsNothing);
      expect(f.guide.row('ch-0').state, GuideLoadState.ready);
      await f.unmount(t);
    },
  );

  _testGuideWidgets('Tab skips tiles covered by global failure', (t) async {
    _configure(t, const Size(360, 800), 3, 1);
    final f = _GuideFixture(channelCount: 2)..failAll = true;
    await f.mount(t);
    final retry = t
        .widget<OutlinedButton>(find.byType(OutlinedButton))
        .focusNode!;
    var reachedRetry = false;
    for (var i = 0; i < 10; i++) {
      await press(t, LogicalKeyboardKey.tab);
      reachedRetry |= retry.hasPrimaryFocus;
      final primary = FocusManager.instance.primaryFocus;
      expect(
        find.descendant(
          of: find.byKey(_scheduleKey),
          matching: find.byElementPredicate(
            (e) => identical(e, primary?.context),
          ),
        ),
        findsNothing,
      );
    }
    expect(reachedRetry, isTrue);
    await f.unmount(t);
  });

  _testGuideWidgets(
    'Shrinking text keeps keyboard focus on the first scrolled row',
    (t) async {
      _configure(t, const Size(412, 915), 3, 2);
      final f = _GuideFixture(channelCount: 32);
      await f.mount(t);
      final list = t.widget<ListView>(find.byKey(_scheduleKey));
      list.controller!.jumpTo(6 * list.itemExtent!);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.arrowDown);
      final live = find.byKey(ValueKey(f.guide.currentProgram('ch-6')!.id));
      focused(t, live);
      t.platformDispatcher.textScaleFactorTestValue = 1;
      await t.pumpAndSettle();
      focused(t, live);
      await press(t, LogicalKeyboardKey.enter);
      expect(f.tunes, ['ch-6']);
      await f.unmount(t);
    },
  );

  for (final size in const [
    Size(412, 915),
    Size(360, 800),
    Size(690, 840),
    Size(960, 600),
    Size(1280, 800),
  ]) {
    for (final scale in [1.0, 2.0]) {
      _testGuideWidgets('the last channel can be seen whole at $size, $scale', (
        t,
      ) async {
        _configure(t, size, 2, scale);
        final f = _GuideFixture(channelCount: 32);
        await f.mount(t);
        final list = find.byKey(_scheduleKey);
        for (var i = 0; i < 12; i++) {
          await t.fling(list, const Offset(0, -300), 4000);
          await t.pumpAndSettle();
        }
        final viewport = t.getRect(list);
        final view = t.widget<ListView>(list);
        final row = view.itemExtent!;
        final position = view.controller!.position;
        expect(position.pixels, position.maxScrollExtent);
        // Whole rows from the top, and nothing of the last one below the edge.
        expect(
          position.pixels / row,
          closeTo((position.pixels / row).round(), .001),
        );
        final unit = viewport.height / position.viewportDimension;
        final end = viewport.top + (32 * row - position.pixels) * unit;
        expect(end, lessThanOrEqualTo(viewport.bottom + .1));
        expect(viewport.bottom - end, lessThan(row * unit - .1));
        await f.unmount(t);
      });
    }
  }

  _testGuideWidgets(
    'Removing the controller selection keeps the portrait row offset',
    (t) async {
      _configure(t, const Size(412, 915), 3, 1);
      final f = _GuideFixture(channelCount: 32);
      await f.mount(t);
      final rows = t.widget<ListView>(find.byKey(_scheduleKey)).controller!;
      rows.jumpTo(5 * 84);
      _horizontal(t).jumpTo(3500);
      await t.pumpAndSettle();
      expect(f.guide.focusedChannelId, 'ch-0');
      f.lineup.fixtureActor.replaceChannels(f.lineup.channels.skip(1).toList());
      await t.pumpAndSettle();
      expect(f.guide.focusedChannelId, 'ch-1');
      expect(rows.offset, 5 * 84);
      expect(_horizontal(t).extentBefore, 0);
      await press(t, LogicalKeyboardKey.arrowDown);
      focused(t, find.byKey(ValueKey(f.guide.currentProgram('ch-6')!.id)));
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(rows.offset, 4 * 84);
      focused(t, find.byKey(ValueKey(f.guide.currentProgram('ch-5')!.id)));
      f.lineup.fixtureActor.replaceChannels(
        f.lineup.channels.skip(1).take(12).toList(),
      );
      await t.pumpAndSettle();
      expect(rows.position.maxScrollExtent, inExclusiveRange(0, 4 * 84));
      // Guide scrolling ends at a whole row, with the last channel in sight.
      expect(rows.offset, closeTo(rows.position.maxScrollExtent, .01));
      expect(rows.offset / 84, closeTo((rows.offset / 84).round(), .001));
      await f.unmount(t);
    },
  );

  for (final large in [false, true]) {
    _testGuideWidgets(
      'Portrait keys require visible focus before activating, large=$large',
      (t) async {
        _configure(t, const Size(360, 800), 3, 1);
        final f = _GuideFixture();
        await f.mount(t, large: large);
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.select,
          LogicalKeyboardKey.space,
        ]) {
          await press(t, key);
          expect(f.tunes, isEmpty);
        }
        await press(t, LogicalKeyboardKey.arrowDown);
        final card = find.byKey(ValueKey(f.guide.currentProgram('ch-0')!.id));
        focused(t, card, large: large);
        await press(t, LogicalKeyboardKey.select);
        expect(f.tunes, ['ch-0']);
        await press(t, LogicalKeyboardKey.arrowLeft);
        focused(t, _tile(0), large: large);
        await press(t, LogicalKeyboardKey.arrowDown);
        focused(t, _tile(1), large: large);
        await press(t, LogicalKeyboardKey.space);
        expect(f.tunes, ['ch-0', 'ch-1']);
        await press(t, LogicalKeyboardKey.arrowRight);
        focused(
          t,
          find.byKey(ValueKey(f.guide.currentProgram('ch-1')!.id)),
          large: large,
        );
        await f.unmount(t);
      },
    );
  }
  _testGuideWidgets(
    'Portrait keys traverse short and long airings beyond the desktop window',
    (t) async {
      _configure(t, const Size(412, 915), 3, 1);
      final f = _GuideFixture(
        channelCount: 32,
        programs: const [
          ChannelItem(
            id: 'long',
            title: 'Long',
            duration: Duration(minutes: 110),
          ),
          ChannelItem(
            id: 'short',
            title: 'Short',
            duration: Duration(minutes: 5),
          ),
          ChannelItem(
            id: 'next',
            title: 'Next',
            duration: Duration(minutes: 5),
          ),
        ],
      )..now = _origin;
      await f.mount(t);

      final vertical = t.widget<ListView>(find.byKey(_scheduleKey)).controller!;
      final ppm = (412 / .9 - 108) * .55 / 30;
      _horizontal(t).jumpTo(624 * ppm);
      await t.pumpAndSettle();
      Finder at(int minutes, [int row = 0]) => find.byKey(
        ValueKey(
          f.guide
              .currentProgram(
                'ch-$row',
                _origin.add(Duration(minutes: minutes)),
              )!
              .id,
        ),
      );
      await press(t, LogicalKeyboardKey.arrowRight);
      focused(t, at(590));
      await press(t, LogicalKeyboardKey.arrowRight);
      focused(t, at(595));
      await press(t, LogicalKeyboardKey.arrowRight);
      focused(t, at(600));
      await press(t, LogicalKeyboardKey.enter);
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(
        f.guide.focusedProgram!.scheduled.start.toLocal(),
        _origin.add(const Duration(hours: 10)),
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      focused(t, at(600));
      await press(t, LogicalKeyboardKey.arrowRight);
      focused(t, at(710));
      expect(
        _horizontal(t).pixels,
        closeTo(715 * ppm - (412 / .9 - 108) * .38, .01),
      );
      for (var i = 1; i <= 14; i++) {
        await press(t, LogicalKeyboardKey.arrowDown);
        focused(t, at(710, i));
      }
      expect(vertical.offset, greaterThan(0));
      await press(t, LogicalKeyboardKey.arrowUp);
      focused(t, at(710, 13));
      await press(t, LogicalKeyboardKey.arrowLeft);
      focused(t, at(600, 13));
      final before = vertical.offset;
      await press(t, LogicalKeyboardKey.pageDown);
      expect(vertical.offset, greaterThan(before + 5 * 84));
      await press(t, LogicalKeyboardKey.pageUp);
      expect(vertical.offset, closeTo(before, .01));
      for (final key in [
        LogicalKeyboardKey.home,
        LogicalKeyboardKey.keyP,
        LogicalKeyboardKey.mediaPlay,
      ]) {
        _horizontal(t).jumpTo(600 * ppm);
        await t.pumpAndSettle();
        await press(t, key);
        expect(_horizontal(t).extentBefore, 0);
      }
      expect(f.tunes, isEmpty);
      await f.unmount(t);
    },
  );
  _testGuideWidgets(
    'Portrait keys retain the airing until it expires or leaves the viewport',
    (t) async {
      _configure(t, const Size(412, 915), 3, 1);
      final f = _GuideFixture(channelCount: 32);
      await f.mount(t);

      final live = find.byKey(ValueKey(f.guide.currentProgram('ch-0')!.id));
      await press(t, LogicalKeyboardKey.arrowLeft);
      focused(t, live);
      _horizontal(t).jumpTo(60);
      f.now = f.now.add(const Duration(minutes: 1));
      await t.pump(const Duration(seconds: 30));
      await f.lineup.setFavorite('ch-0', false);
      await t.pumpAndSettle();
      focused(t, live);
      final before = f.lineup.channels;
      f.lineup.fixtureActor.replaceChannels([
        before[1].copyWith(number: 1),
        before[0].copyWith(number: 2, name: 'Renamed'),
        ...before.skip(2),
      ]);
      await t.pumpAndSettle();
      expect(f.guide.channels[1].id, 'ch-0');
      focused(t, live);
      f.now = _origin.add(const Duration(minutes: 30));
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(live, findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
      await press(t, LogicalKeyboardKey.arrowUp);
      _horizontal(t).jumpTo(3000);
      await t.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
      await press(t, LogicalKeyboardKey.enter);
      expect(find.byKey(_sheetKey), findsNothing);
      _horizontal(t).jumpTo(0);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.arrowRight);
      t.widget<ListView>(find.byKey(_scheduleKey)).controller!.jumpTo(84 * 2);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.enter);
      expect(f.tunes, isEmpty);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide grid');
      await f.unmount(t);
    },
  );

  _testGuideWidgets(
    'Returning from Settings restores the absolute edge through metadata changes',
    (tester) async {
      _configure(tester, const Size(412, 915), 3, 1);
      final f = _GuideFixture();
      final app = UiFixture(
        profile: _handheld,
        controller: f.lineup,
        guideClock: () => f.now,
      );
      await tester.pumpWidget(app.build());
      await tester.pumpAndSettle();
      Future<void> tab(String id) async {
        await tester.tap(find.byKey(ValueKey('handheld-tab-$id')));
        await tester.pumpAndSettle();
      }

      final ppm = (412 / .9 - 108) * .55 / 30;
      _horizontal(tester).jumpTo(600 * ppm);
      await tester.pumpAndSettle();
      await tab('settings');
      f.now = f.now.add(const Duration(minutes: 3));
      await tab('guide');
      expect(_horizontal(tester).extentBefore, closeTo(597 * ppm, .01));
      await tab('settings');
      await f.lineup.setFavorite('ch-0', false);
      await tab('guide');
      expect(_horizontal(tester).extentBefore, closeTo(597 * ppm, .01));
      await f.unmount(tester);
    },
  );

  _testGuideWidgets(
    'Schedule replacement retires a fling before its next frame',
    (tester) async {
      _configure(tester, const Size(412, 915), 3, 1);
      final f = _GuideFixture(channelCount: 32);
      await tester.pumpWidget(
        UiFixture(
          profile: _handheld,
          controller: f.lineup,
          guideClock: () => f.now,
        ).build(),
      );
      await tester.pumpAndSettle();
      ScrollController rows() =>
          tester.widget<ListView>(find.byKey(_scheduleKey)).controller!;
      const fifth = 5 * 84.0;
      rows().jumpTo(fifth);
      await tester.pumpAndSettle();
      _horizontal(tester).jumpTo(3500);
      await tester.pump();
      await tester.fling(find.byKey(_scheduleKey), const Offset(-120, 0), 2200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(_horizontal(tester).isScrollingNotifier.value, isTrue);
      f.lineup.fixtureActor.replaceChannels([
        f.lineup.channels.first.copyWith(
          anchor: _origin.add(const Duration(minutes: 10)),
        ),
        ...f.lineup.channels.skip(1),
      ]);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pumpAndSettle();
      expect(_horizontal(tester).extentBefore, 0);
      expect(rows().offset, fifth);
      for (final id in ['settings', 'guide']) {
        await tester.tap(find.byKey(ValueKey('handheld-tab-$id')));
        await tester.pumpAndSettle();
      }
      expect(_horizontal(tester).extentBefore, 0);
      expect(rows().offset, fifth);
      await f.unmount(tester);
    },
  );

  _testGuideWidgets(
    'Resting ruler retains the next half hour when its period would fall offscreen',
    (tester) async {
      _configure(tester, const Size(412, 915), 3, 1);
      final f = _GuideFixture()..now = DateTime(2026, 1, 15, 22, 17);
      await f.mount(tester);
      final marker = find.descendant(
        of: find.byKey(const Key('handheld-guide-ruler')),
        matching: find.text('10:30'),
      );
      expect(marker, findsOneWidget);
      expect(_windowRect(tester, marker).right, lessThanOrEqualTo(412));
      await f.unmount(tester);
    },
  );

  _testGuideWidgets('Cached fling work stays bounded near both ends of a day', (
    tester,
  ) async {
    _configure(tester, const Size(412, 915), 3, 1);
    final f = _GuideFixture(
      channelCount: 12,
      programs: const [
        ChannelItem(id: 'short', title: 'News', duration: Duration(minutes: 7)),
      ],
    );
    await f.mount(tester);
    final pos = _horizontal(tester);
    final id = f.guide.currentProgram('ch-0')!.id;
    final cardType = tester
        .widget<Positioned>(find.byKey(ValueKey(id)))
        .child
        .runtimeType;
    final previous = debugOnRebuildDirtyWidget;
    var builds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget.runtimeType == cardType) builds++;
      previous?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    for (final hour in [1, 22]) {
      // Prime every row, including the ListView cache, from the live edge.
      for (final channel in f.guide.channels) {
        f.guide.portraitPrograms(
          channel.id,
          f.now.add(Duration(hours: hour + 2)),
        );
      }
      pos.jumpTo(hour * 60 * (412 / .9 - 108) * .55 / 30);
      await tester.pumpAndSettle();
      final count = f.guide.debugPortraitProjectionCount;
      await tester.fling(find.byKey(_scheduleKey), const Offset(-100, 0), 1500);
      await tester.pump();
      final frames = <int>[];
      for (var i = 0; i < 10; i++) {
        builds = 0;
        final x = pos.pixels;
        await tester.pump(const Duration(milliseconds: 16));
        expect(pos.pixels, greaterThan(x));
        frames.add(builds);
      }
      debugPrint('Guide hour $hour card builds: $frames');
      expect(f.guide.debugPortraitProjectionCount, count);
      expect(frames.reduce((a, b) => a + b), greaterThan(0));
      expect(frames, everyElement(lessThanOrEqualTo(12 * 5)));
      await tester.pumpAndSettle();
    }
    await f.unmount(tester);
  });

  _testGuideWidgets(
    'Scrolled traversal is row-major and both endpoints expose only the way back',
    (tester) async {
      _configure(tester, const Size(360, 800), 3, 2);
      final f = _GuideFixture()..now = _origin.add(const Duration(minutes: 29));
      await f.mount(tester);
      final pos = _horizontal(tester);
      Iterable<SemanticsNode> nodes(SemanticsAction action) => find.semantics
          .byPredicate((node) => node.getSemanticsData().hasAction(action))
          .evaluate();
      expect(nodes(SemanticsAction.scrollLeft), hasLength(1));
      expect(nodes(SemanticsAction.scrollRight), isEmpty);
      pos.jumpTo(60 * (400 - 108) * .55 / 30);
      await tester.pumpAndSettle();
      final labels = tester.semantics
          .simulatedAccessibilityTraversal()
          .where(
            (node) =>
                node.label.contains(' Starts ') &&
                node.getSemanticsData().hasAction(SemanticsAction.tap),
          )
          .map((node) => node.label)
          .take(6)
          .toList();
      expect(labels, [
        for (final channel in [1, 2]) ...[
          startsWith(
            'Documentary and Discovery, channel $channel. Starts 9:30 AM',
          ),
          startsWith('Midday Cinema, channel $channel. Starts 10:00 AM'),
          startsWith(
            'Morning Cinema, First episode, channel $channel. Starts 10:30 AM',
          ),
        ],
      ]);
      pos.jumpTo(pos.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(nodes(SemanticsAction.scrollLeft), isEmpty);
      final back = nodes(SemanticsAction.scrollRight).single;
      back.owner!.performAction(back.id, SemanticsAction.scrollRight);
      await tester.pumpAndSettle();
      expect(pos.extentAfter, greaterThan(0));
      await f.unmount(tester);
    },
  );

  _testGuideWidgets('Scroll actions and individual cards remain ordered', (
    tester,
  ) async {
    _configure(tester, const Size(360, 800), 3, 2);
    final f = _GuideFixture()..now = _origin.add(const Duration(minutes: 29));
    await f.mount(tester, picture: true);
    final first = _card('Morning Cinema, First episode, channel 1.');
    final second = _card('Documentary and Discovery, channel 1.');
    expect(tester.getSemantics(first).label, contains('Watching, 1m left'));
    final labels = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .toList();
    expect(
      labels.indexOf(tester.getSemantics(first).label),
      inInclusiveRange(
        0,
        labels.indexOf(tester.getSemantics(second).label) - 1,
      ),
    );
    for (final action in [
      SemanticsAction.scrollLeft,
      SemanticsAction.scrollRight,
    ]) {
      final nodes = find.semantics
          .byPredicate((node) => node.getSemanticsData().hasAction(action))
          .evaluate();
      expect(nodes, isNotEmpty);
      nodes.first.owner!.performAction(nodes.first.id, action);
      await tester.pumpAndSettle();
      expect(
        _horizontal(tester).extentBefore > 0,
        action == SemanticsAction.scrollLeft,
      );
    }
    await f.unmount(tester);
  });

  _testGuideWidgets(
    'Clock and favorite changes preserve drag and fling five rows down',
    (tester) async {
      _configure(tester, const Size(412, 915), 3, 1);
      final f = _GuideFixture(channelCount: 32)
        ..now = _origin.add(const Duration(minutes: 29));
      await f.mount(tester);
      final rows = tester
          .widget<ListView>(find.byKey(_scheduleKey))
          .controller!;
      rows.jumpTo(5 * 84);
      await tester.pumpAndSettle();
      final pos = _horizontal(tester);
      final start = _windowRect(tester, find.byKey(_scheduleKey)).center;
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(-90, 0));
      await tester.pump();
      await drag.moveBy(const Offset(-90, 0));
      await tester.pump();
      final held = pos.pixels;
      expect(held, greaterThan(0));
      void tick() {
        f.now = f.now.add(const Duration(minutes: 1));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }

      tick();
      await f.lineup.setFavorite('ch-0', false);
      await tester.pump();
      expect(rows.offset, 5 * 84);
      expect(_horizontal(tester), same(pos));
      expect(pos.pixels, closeTo(held, .001));
      await drag.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(pos.pixels, greaterThan(held));
      await drag.up();
      await tester.pumpAndSettle();
      await tester.flingFrom(start, const Offset(-120, 0), 2200);
      await tester.pump();
      for (var i = 0; i < 15; i++) {
        final before = pos.pixels;
        if (i == 3) tick();
        if (i == 5) await f.lineup.setFavorite('ch-0', true);
        await tester.pump(const Duration(milliseconds: 16));
        expect(pos.pixels - before, inExclusiveRange(0, 48));
      }
      await tester.pumpAndSettle();
      expect(_horizontal(tester), same(pos));
      expect(rows.offset, 5 * 84);
      expect(pos.extentBefore, greaterThan(held));
      await f.unmount(tester);
    },
  );

  for (final (transition, label) in [
    (DateTime.utc(2026, 3, 8, 7), '3:00 AM'),
    (DateTime.utc(2026, 11, 1, 6), '1:00 AM'),
  ]) {
    _testGuideWidgets('Absolute scroll crosses Eastern DST at $transition', (
      tester,
    ) async {
      if (transition.toLocal().hour != (label == '3:00 AM' ? 3 : 1)) {
        markTestSkipped('Requires America/New_York');
        return;
      }
      _configure(tester, const Size(800, 1280), 2, 1);
      final f = _GuideFixture()
        ..now = transition.subtract(const Duration(hours: 10));
      await f.mount(tester);
      final pos = _horizontal(tester);
      final scale = (800 / .9 - 128) / 75;
      pos.jumpTo(580 * scale);
      await tester.pumpAndSettle();
      final ruler = find.byKey(const Key('handheld-guide-ruler'));
      Finder tick(String label) =>
          find.descendant(of: ruler, matching: find.text(label));
      expect(tick('1:30 AM'), findsOneWidget);
      expect(tick(label), findsOneWidget);
      expect(
        _windowRect(tester, tick(label)).left -
            _windowRect(tester, tick('1:30 AM')).left,
        closeTo(30 * scale * .9, .01),
      );
      await f.unmount(tester);
    });
  }

  _testGuideWidgets(
    'Channel names are centered and sources grow the row at large text',
    (tester) async {
      _configure(tester, const Size(360, 800), 3, 2);
      final f = _GuideFixture();
      await f.mount(tester);
      final name = find.descendant(
        of: _tile(0),
        matching: find.text('Documentary Stories', findRichText: true),
      );
      final text = tester.widget<HandheldWordText>(
        find.descendant(of: _tile(0), matching: find.byType(HandheldWordText)),
      );
      expect(text.textAlign, TextAlign.center);
      expect(text.style!.fontSize, 13.5);
      expect(text.maxLines, 2);
      expect(tester.getSize(name).width, lessThanOrEqualTo(88));
      final height = tester.getSize(_tile(0)).height;
      expect(
        tester.getSemantics(_tile(0)).label,
        isNot(contains('Cinema library')),
      );
      await f.lineup.updateSettings(
        (s) => s.copyWith(guideShowChannelSources: true),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(_tile(0)).height, closeTo(height + 18 * 1.3, .01));
      for (final (index, source) in [
        (0, 'Cinema library'),
        (1, '3 picked programs'),
      ]) {
        expect(tester.getSemantics(_tile(index)).label, contains(source));
        final texts = tester.widgetList<HandheldWordText>(
          find.descendant(
            of: _tile(index),
            matching: find.byType(HandheldWordText),
          ),
        );
        expect(texts.last.text, source);
        expect(texts.last.maxLines, 1);
      }
      await f.unmount(tester);
    },
  );

  _testGuideWidgets(
    'Watching shortens visually only where needed and follows the picture',
    (tester) async {
      _configure(tester, const Size(360, 800), 3, 2);
      final f = _GuideFixture();
      await f.mount(tester, picture: true);
      final current = _card('Morning Cinema, First episode, channel 1.');
      expect(
        tester.getSemantics(current).label,
        contains('Watching, 17m left'),
      );
      expect(find.text('● 17m left'), findsOneWidget);
      tester.view.physicalSize = const Size(800, 1280) * 3;
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await tester.pumpAndSettle();
      expect(find.text('● Watching · 17m left'), findsOneWidget);
      f.now = _origin.add(const Duration(minutes: 35));
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      final replacement = _card('Documentary and Discovery, channel 1.');
      expect(
        tester.getSemantics(replacement).label,
        contains('On now, 25m left. Watch.'),
      );
      expect(find.textContaining('●'), findsNothing);
      expect(
        find.descendant(of: replacement, matching: find.text('25m left')),
        findsOneWidget,
      );
      await f.unmount(tester);
    },
  );

  for (final width in [360.0, 412.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      _testGuideWidgets('On now holds the title at $width and $scale', (
        tester,
      ) async {
        _configure(tester, Size(width, width == 360 ? 800 : 915), 3, scale);
        final fixture = _GuideFixture(
          programs: [
            for (final minutes in [7, 11, 22, 46, 104, 163])
              ChannelItem(
                id: '$minutes',
                title: 'Film $minutes',
                duration: Duration(minutes: minutes),
              ),
          ],
        )..now = _origin;
        await fixture.mount(tester, picture: true);
        for (final minutes in [7, 11, 22, 46, 104, 163]) {
          final card = _card('Film $minutes, channel 1.');
          final title = find.descendant(
            of: card,
            matching: find.text('Film $minutes', findRichText: true),
          );
          expect(title, findsOneWidget);
          expect(
            _windowRect(tester, title).right,
            lessThanOrEqualTo(
              _windowRect(tester, find.byKey(_nowLineKey)).left,
            ),
          );
          expect(
            tester.getSemantics(card).label.contains('Watching'),
            minutes == 7,
          );
          fixture.now = fixture.now.add(Duration(minutes: minutes));
          await tester.pump(const Duration(seconds: 30));
          await tester.pumpAndSettle();
        }
        await fixture.unmount(tester);
      });
    }
  }

  _testGuideWidgets(
    'Horizontal fling locks, preserves absolute time and stops on tap',
    (tester) async {
      _configure(tester, const Size(412, 915), 3, 1);
      final fixture = _GuideFixture(channelCount: 32);
      await fixture.mount(tester);
      final position = _horizontal(tester);
      final list = tester
          .widget<ListView>(find.byKey(_scheduleKey))
          .controller!;
      final start = _windowRect(tester, find.byKey(_scheduleKey)).center;
      await tester.dragFrom(start, const Offset(-20, -240));
      await tester.pumpAndSettle();
      expect(list.offset, greaterThan(0));
      expect(position.pixels, 0);
      final vertical = list.offset;
      await tester.flingFrom(start, const Offset(-120, -8), 1800);
      await tester.pump();
      final before = position.pixels;
      await tester.pump(const Duration(milliseconds: 32));
      expect(position.pixels, greaterThan(before));
      expect(list.offset, vertical);
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      expect(fixture.tunes, isEmpty);
      expect(find.byKey(_sheetKey), findsNothing);
      final stopped = position.pixels;
      fixture.now = fixture.now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 30));
      expect(position.pixels, closeTo(stopped, .01));
      expect(position.minScrollExtent, greaterThan(0));
      await tester.tap(find.byKey(const Key('handheld-guide-now')));
      await tester.pumpAndSettle();
      expect(position.extentBefore, 0);
      expect(list.offset, vertical);
      await fixture.unmount(tester);
    },
  );

  for (final size in [const Size(360, 800), const Size(412, 915)]) {
    _testGuideWidgets('A left-edge drag rests after clock changes at $size', (
      tester,
    ) async {
      _configure(tester, size, 3, 1);
      final fixture = _GuideFixture();
      final initial = fixture.now;
      await fixture.mount(tester);
      final pos = _horizontal(tester);
      final line = find.byKey(_nowLineKey);
      final live = _card('Morning Cinema, First episode, channel 1.');
      final progress = find.descendant(
        of: live,
        matching: find.byType(LinearProgressIndicator),
      );
      final initialTrack = _windowRect(tester, progress);
      final initialLine = _windowRect(tester, line);
      for (final seconds in [30, -30]) {
        fixture.now = initial.add(Duration(seconds: seconds));
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(pos.extentBefore, closeTo(0, .00001));
        pos.jumpTo(40);
        await tester.pumpAndSettle();
        expect(find.text('On now'), findsNothing);
        final drag = await tester.startGesture(const Offset(40, 250));
        await drag.moveBy(const Offset(36, 0));
        await drag.moveBy(Offset(seconds > 0 ? 252 : 108, 0));
        await drag.up();
        await tester.pumpAndSettle();
        expect(pos.extentBefore, closeTo(0, .00001));
        expect(find.text('On now'), findsOneWidget);
        expect(_windowRect(tester, line), initialLine);
        expect(_windowRect(tester, progress), initialTrack);
        final context = tester.element(find.byType(GuideView));
        final saved = PageStorage.of(context)
            .readState(context, identifier: 'handheld-guide-timeline-start');
        expect(saved, (fixture.guide, fixture.guide.scheduleGeneration, null));
      }
      await fixture.unmount(tester);
    });
  }

  _testGuideWidgets('Without a tick the clock stays beside the moving line', (
    tester,
  ) async {
    _configure(tester, const Size(360, 800), 3, 2);
    final fixture = _GuideFixture()..now = DateTime(2026, 1, 15, 22, 1);
    await fixture.mount(tester);
    final ruler = find.byKey(const Key('handheld-guide-ruler'));
    final clock = find.descendant(of: ruler, matching: find.text('10:01 PM'));
    final pos = _horizontal(tester);
    final perMinute = (400 - 108) * .55 / 30;
    for (final minutes in [1, 10]) {
      pos.jumpTo(minutes * perMinute);
      await tester.pumpAndSettle();
      expect(find.text('On now'), findsNothing);
      expect(clock, findsOneWidget);
      final line = _windowRect(tester, find.byKey(_nowLineKey));
      final time = _windowRect(tester, clock);
      final gap = minutes == 1
          ? line.left - time.right
          : time.left - line.right;
      expect(gap, inInclusiveRange(1, 5));
      expect(
        tester.widget<Text>(clock).style!.color,
        LineupTheme.of(tester.element(ruler)).mutedText,
      );
    }
    await fixture.unmount(tester);
  });

  _testGuideWidgets('Fallback clock at the left edge tells its visible time', (
    tester,
  ) async {
    _configure(tester, const Size(264, 800), 3, 2);
    final fixture = _GuideFixture()..now = DateTime(2026, 1, 15, 22);
    await fixture.mount(tester);
    final width = 264 / .9 - 108;
    _horizontal(tester).jumpTo(width * .62 + width * .55 / 30);
    await tester.pumpAndSettle();
    expect(find.byKey(_nowLineKey), findsNothing);
    final time = find.descendant(
      of: find.byKey(const Key('handheld-guide-ruler')),
      matching: find.text('10:01 PM'),
    );
    expect(time, findsOneWidget);
    expect(_windowRect(tester, time).left, closeTo((108 + 4) * .9, .01));
    await fixture.unmount(tester);
  });

  _testGuideWidgets('Rolling horizon clamps and crosses midnight', (
    tester,
  ) async {
    _configure(tester, const Size(360, 800), 3, 1);
    final fixture = _GuideFixture()..now = DateTime(2026, 1, 15, 23, 25);
    await fixture.mount(tester);
    final pos = _horizontal(tester);
    final perMinute = (400 - 108) * .55 / 30;
    expect(pos.extentAfter, closeTo(1440 * perMinute - (400 - 108) * .38, .01));
    pos.jumpTo(40 * perMinute);
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('On now'), findsNothing);
    final midnight = (400 - 108) * .62 + 35 * perMinute;
    for (final offset in [-1, 0, 1]) {
      pos.jumpTo(midnight + offset);
      await tester.pumpAndSettle();
      expect(find.text(offset < 0 ? 'Today' : 'Tomorrow'), findsOneWidget);
      if (offset == 0) {
        final tick = find.descendant(
          of: find.byKey(const Key('handheld-guide-ruler')),
          matching: find.text('12:00 AM'),
        );
        expect(tick, findsOneWidget);
        expect(_windowRect(tester, tick).left, closeTo((108 + 4) * .9, .01));
      }
    }
    pos.jumpTo(40 * perMinute);
    await tester.pumpAndSettle();
    fixture.now = fixture.now.add(const Duration(minutes: 40));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('On now'), findsOneWidget);
    for (final direction in [1, -1]) {
      pos.jumpTo(
        direction == 1 ? pos.maxScrollExtent - 5 : pos.minScrollExtent + 5,
      );
      await tester.pump();
      await tester.fling(
        find.byKey(_scheduleKey),
        Offset(-100.0 * direction, 0),
        1500,
      );
      await tester.pumpAndSettle();
      expect(direction == 1 ? pos.extentAfter : pos.extentBefore, 0);
    }
    await fixture.unmount(tester);
  });

  for (final size in [
    const Size(960, 600),
    const Size(1280, 800),
    const Size(915, 412),
  ]) {
    _testGuideWidgets('one tap tunes only on-now programs at $size', (
      tester,
    ) async {
      _configure(tester, size, 2, 1);
      final f = _GuideFixture();
      await f.mount(tester);
      Finder cell(String title) => find
          .byWidgetPredicate(
            (w) =>
                w is Semantics &&
                (w.properties.label?.startsWith(title) ?? false) &&
                w.properties.button == true,
          )
          .hitTestable()
          .first;
      final now = cell('Morning Cinema, First episode,');
      final later = cell('Documentary and Discovery,');
      final current = f.guide.currentProgram('ch-0')!;
      final next = f.guide.nextProgram('ch-0')!;
      await tester.tap(later);
      await tester.pump();
      expect(f.guide.focusedProgramId, next.id);
      await tester.longPress(now);
      await tester.pump();
      expect(f.guide.focusedProgramId, current.id);
      await tester.longPress(later);
      await tester.pump();
      expect(f.guide.focusedProgramId, next.id);
      expect(f.tunes, isEmpty);
      await tester.tap(now);
      expect(f.tunes, ['ch-0']);
      await f.unmount(tester);
    });
  }

  for (final (size, dpr) in _configs) {
    for (final text in [1.0, 1.3, 2.0]) {
      _testGuideWidgets(
        'Handheld Guide reaches controls at $size @$dpr text $text',
        (tester) async {
          _configure(tester, size, dpr, text);
          final fixture = _GuideFixture()
            ..now = _origin.add(const Duration(minutes: 25));
          await fixture.mount(tester, picture: true);
          expect(tester.takeException(), isNull);

          if (!LineupCanvas.usesPortraitCompositionFor(
            size,
            formFactor: FormFactor.handheld,
          )) {
            expect(materialTooltip('Channel filter'), findsNothing);
            final now = find.byKey(const Key('guide-now'));
            expect(now.hitTestable(), findsOneWidget);
            await tester.tap(now);
            await tester.pumpAndSettle();
            expect(fixture.guide.windowStart, _origin);
            await fixture.unmount(tester);
            return;
          }

          final filter = materialTooltip('Channel filter');
          final search = materialTooltip('Search channels');
          final tile = _tile(0);
          final onNow = _card('Morning Cinema, First episode, channel 1.');
          final later = _card('Documentary and Discovery, channel 1.');
          final picture = find.byKey(const Key('guide-picture-in-picture'));
          for (final (control, label) in [
            (filter, 'Channel filter'),
            (search, 'Search channels'),
            (tile, 'Channel 1, Documentary Stories. Watch.'),
            (
              onNow,
              'Morning Cinema, First episode, channel 1. On now, Watching, 5m left. Watch.',
            ),
            (
              later,
              'Documentary and Discovery, channel 1. Starts 9:30 AM. Details.',
            ),
            (picture, 'Now playing picture in picture. Open full player.'),
          ]) {
            _expectTapTarget(tester, control, size, expectedLabel: label);
          }
          final expectedScale = LineupCanvas.scaleFor(
            size,
            formFactor: FormFactor.handheld,
          );
          expect(
            tester.getSize(picture).width * expectedScale,
            closeTo(size.width, .01),
          );
          expect(tester.getSize(picture).aspectRatio, closeTo(16 / 9, .001));
          expect(
            tester.getSize(tile).width,
            size.shortestSide < 600 ? 100 : 120,
          );

          final tileText = find.descendant(
            of: tile,
            matching: find.text('Documentary Stories', findRichText: true),
          );
          expectHandheldWords([tester.renderObject<RenderParagraph>(tileText)]);

          await tester.tap(later);
          await tester.pumpAndSettle();
          expect(find.byKey(_sheetKey), findsOneWidget);
          if (size == const Size(800, 1280)) {
            final sheet = _windowRect(tester, find.byKey(_sheetKey));
            expect(sheet.width, lessThanOrEqualTo(640));
            expect(sheet.center.dx, closeTo(size.width / 2, .01));
          }
          expectHandheldWords([
            tester.renderObject<RenderParagraph>(
              find
                  .descendant(
                    of: find.byKey(_sheetKey),
                    matching: find.text(
                      'Documentary and Discovery',
                      findRichText: true,
                    ),
                  )
                  .first,
            ),
          ]);
          await tester.ensureVisible(find.byKey(_watchKey));
          await tester.pumpAndSettle();
          _expectTapTarget(
            tester,
            find.byKey(_watchKey),
            size,
            expectedLabel: 'Watch channel 1',
          );

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byKey(_sheetKey), findsNothing);

          await tester.tap(search);
          await tester.pumpAndSettle();
          tester.view.viewInsets = FakeViewPadding(bottom: 300 * dpr);
          await tester.pumpAndSettle();
          final field = find.byKey(_searchKey);
          final fieldRect = _windowRect(tester, field);
          expect(fieldRect.bottom, lessThanOrEqualTo(size.height - 300 + .1));
          expect(field.hitTestable(), findsOneWidget);
          await tester.enterText(field, 'Documentary');
          await tester.pumpAndSettle();
          final clear = materialTooltip('Clear search');
          _expectTapTarget(
            tester,
            clear,
            size,
            bottomInset: 300,
            expectedLabel: 'Clear search',
          );
          tester.view.resetViewInsets();
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();
          expect(field, findsNothing);
          final activeSearch = materialTooltip('Search channels: Documentary');
          _expectActivePill(
            tester,
            activeSearch,
            size,
            'Search channels: Documentary',
          );
          final fullRoundTrip =
              size == const Size(360, 800) && dpr == 3.0 && text == 2.0;
          if (fullRoundTrip) {
            await tester.tap(activeSearch);
            await tester.pumpAndSettle();
            await tester.tap(clear);
            await tester.pumpAndSettle();
            expect(fixture.guide.searchQuery, isEmpty);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(field, findsNothing);
            expect(search, findsOneWidget);

            await tester.tap(filter);
            await tester.pumpAndSettle();
            expect(find.text('Favorites'), findsOneWidget);
            expect(find.text('Custom'), findsOneWidget);
            await tester.tap(find.text('Cinema library'));
            await tester.pumpAndSettle();
            expect(fixture.guide.channelFilterKey, (
              group: ChannelFilterGroup.library,
              value: 'cinema',
            ));
            final activeFilter = materialTooltip(
              'Channel filter: Cinema library',
            );
            _expectActivePill(
              tester,
              activeFilter,
              size,
              'Channel filter: Cinema library',
            );
            await tester.tap(activeFilter);
            await tester.pumpAndSettle();
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(fixture.guide.channelFilterKey, (
              group: ChannelFilterGroup.library,
              value: 'cinema',
            ));
            await tester.tap(activeFilter);
            await tester.pumpAndSettle();
            await tester.tap(find.text('All channels'));
            await tester.pumpAndSettle();
            expect(fixture.guide.channelFilterKey, ChannelFilter.all);
          }
          expect(tester.takeException(), isNull);
          await fixture.unmount(tester);
        },
      );
    }
  }

  _testGuideWidgets(
    'Guide keeps the channel filter when clearing an empty search across resize',
    (tester) async {
      const portrait = Size(800, 1280);
      _configure(tester, portrait, 2, 1);
      final fixture = _GuideFixture();
      await fixture.mount(tester);
      await tester.tap(materialTooltip('Channel filter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Favorites'));
      await tester.pumpAndSettle();
      expect(fixture.guide.channels.single.id, 'ch-0');
      tester.view.physicalSize = const Size(1280, 800) * 2;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('guide-active-channel-filter-label')),
        findsOneWidget,
      );
      expect(fixture.guide.channelFilterKey, ChannelFilter.favourites);
      tester.view.physicalSize = portrait * 2;
      await tester.pumpAndSettle();
      expect(materialTooltip('Channel filter: Favorites'), findsOneWidget);
      await tester.tap(materialTooltip('Search channels'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_searchKey), 'Family Movies');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('No channels match "Family Movies" in Favorites'),
        findsOneWidget,
      );
      expect(find.text('Set up channels'), findsNothing);
      await tester.tap(find.text('Clear search'));
      await tester.pumpAndSettle();
      expect(fixture.guide.searchQuery, isEmpty);
      expect(fixture.guide.channelFilterKey, ChannelFilter.favourites);
      expect(fixture.guide.channels.single.id, 'ch-0');
      await fixture.unmount(tester);
    },
  );

  _testGuideWidgets('Guide program sheet follows a live height cap', (
    tester,
  ) async {
    _configure(tester, const Size(800, 1280), 2, 1);
    final fixture = _GuideFixture();
    await fixture.mount(tester);

    await tester.tap(_card('Documentary and Discovery, channel 1.'));
    await tester.pumpAndSettle();
    final sheet = find.byKey(_sheetKey);
    expect(sheet, findsOneWidget);
    expect(
      _windowRect(tester, sheet).height,
      lessThanOrEqualTo(1280 * .9 + .1),
    );

    tester.view.physicalSize = const Size(800, 360) * 2;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_windowRect(tester, sheet).height, lessThanOrEqualTo(360 * .9 + .1));

    await fixture.unmount(tester);
  });

  _testGuideWidgets('Shell exposes only the pinned picture as its tap target', (
    tester,
  ) async {
    const size = Size(412, 915);
    _configure(tester, size, 2.625, 1);
    final fixture = _GuideFixture(channelCount: 4);
    final player = FixturePlayer.preloaded()
      ..emit(
        const PlayerStatus(state: PlayerState.ready, message: 'Synthetic'),
      );
    final app = UiFixture(
      profile: _handheld,
      controller: fixture.lineup,
      guideClock: () => fixture.now,
      player: player,
    );
    await tester.pumpWidget(app.build());
    await tester.pumpAndSettle();
    final picture = find.byKey(const Key('guide-picture-in-picture'));
    const label = 'Now playing picture in picture. Open full player.';
    _expectTapTarget(tester, picture, size, expectedLabel: label);
    final node = find.semantics
        .byPredicate((node) => node.label == label)
        .evaluate()
        .single;
    expect(node.rect.size, tester.getSize(picture));
    await fixture.unmount(tester);
  });

  _testGuideWidgets('the strip keeps the watched episode after its slot', (
    tester,
  ) async {
    _configure(tester, const Size(412, 915), 2.625, 1);
    final fixture = _GuideFixture();
    await fixture.mount(tester, picture: true);
    double progress() => tester
        .widget<LinearProgressIndicator>(
          find.byKey(const Key('guide-program-progress')),
        )
        .value!;
    final initial = progress();
    fixture.now = fixture.now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 30));
    expect(progress(), greaterThan(initial));
    fixture.now = fixture.now.add(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(
      fixture.guide.currentProgram('ch-0')!.scheduled.item.title,
      'Documentary and Discovery',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('handheld-guide-now-strip')),
        matching: find.text('Morning Cinema'),
      ),
      findsOneWidget,
    );
    await fixture.unmount(tester);
  });

  _testGuideWidgets('Guide uses measured threshold for pinned thumbnail', (
    tester,
  ) async {
    const dpr = 3.0;
    _configure(tester, const Size(800, 1280), dpr, 1);
    final fixture = _GuideFixture();
    await fixture.mount(tester, picture: true);
    final picture = find.byKey(const Key('guide-picture-in-picture'));
    final strip = find.byKey(const Key('handheld-guide-now-strip'));
    final schedule = find.byKey(_scheduleKey);
    final originalPicture = tester.element(picture);
    final belowPicture = _windowRect(tester, picture).bottom;
    await tester.tap(materialTooltip('Shrink picture'));
    await tester.pumpAndSettle();
    final threshold =
        belowPicture + _windowRect(tester, strip).height + (32 + 2 * 80) * .9;
    await tester.tap(materialTooltip('Enlarge picture'));
    await tester.pumpAndSettle();
    void resize(double height) {
      tester.view.physicalSize = Size(800 * dpr, (height * dpr).ceilToDouble());
    }

    resize(threshold + 1);
    await tester.pumpAndSettle();
    expect(_windowRect(tester, picture).width, closeTo(800, .01));
    expect(
      _windowRect(tester, schedule).height,
      greaterThanOrEqualTo(2 * 80 * .9),
    );
    resize(threshold - 1);
    await tester.pumpAndSettle();
    expect(_windowRect(tester, picture).width, lessThan(800));
    expect(tester.element(picture), same(originalPicture));

    resize(360);
    await tester.pumpAndSettle();
    final thumb = _windowRect(tester, picture);
    final details = _windowRect(tester, strip);
    expect(thumb.size.aspectRatio, closeTo(16 / 9, .001));
    expect(thumb.height, closeTo(details.height, .01));
    expect(thumb.top, closeTo(details.top, .01));
    expect(thumb.right, closeTo(details.left, .01));
    expect(
      _windowRect(tester, schedule).height,
      greaterThanOrEqualTo(2 * 84 * .9),
    );
    expect(tester.element(picture), same(originalPicture));
    await tester.tap(picture);
    await tester.tap(strip);
    expect(fixture.openPlayerCalls, 2);
    expect(fixture.tunes, isEmpty);
    expect(tester.takeException(), isNull);
    await fixture.unmount(tester);
  });

  _testGuideWidgets(
    'Short Guide keeps the natural strip height beside the picture',
    (tester) async {
      _configure(tester, const Size(800, 1280), 3, 1.3);
      final fixture = _GuideFixture();
      await fixture.mount(tester, picture: true, tabBarHeight: 78);
      final strip = find.byKey(const Key('handheld-guide-now-strip'));
      final picture = find.byKey(const Key('guide-picture-in-picture'));
      await tester.tap(materialTooltip('Shrink picture'));
      await tester.pumpAndSettle();
      final naturalHeight = _windowRect(tester, strip).height;
      await tester.tap(materialTooltip('Enlarge picture'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(800, 360) * 3;
      await tester.pumpAndSettle();
      expect(_windowRect(tester, picture).height, closeTo(naturalHeight, .01));
      expect(_windowRect(tester, strip).height, closeTo(naturalHeight, .01));
      expect(
        find.byKey(const Key('guide-program-progress')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await fixture.unmount(tester);
    },
  );

  _testGuideWidgets('Narrow Guide cards own their interval and long press', (
    tester,
  ) async {
    _configure(tester, const Size(360, 800), 3, 1);
    final fixture = _GuideFixture(
      programs: const [
        ChannelItem(
          id: 'first',
          title: 'First short',
          duration: Duration(minutes: 5),
        ),
        ChannelItem(
          id: 'second',
          title: 'Second short',
          duration: Duration(minutes: 5),
        ),
        ..._programs,
      ],
    )..now = _origin;
    await fixture.mount(tester);
    final first = _card('First short, channel 1.');
    final second = _card('Second short, channel 1.');
    final firstRect = _windowRect(tester, first);
    final secondRect = _windowRect(tester, second);
    expect(
      firstRect.width,
      closeTo((360 - 108 * .9) * (.62 + .55 * 5 / 30), .01),
    );
    expect(secondRect.width, lessThan(48));
    expect(firstRect.right, closeTo(secondRect.left, .01));
    for (final card in [first, second]) {
      final node = tester.getSemantics(card);
      final data = node.getSemanticsData();
      expect(node.isMergedIntoParent, isFalse);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.hasAction(SemanticsAction.longPress), isTrue);
    }
    await tester.tapAt(Offset(firstRect.right - .1, firstRect.center.dy));
    expect(fixture.tunes, ['ch-0']);
    await tester.longPressAt(
      Offset(secondRect.left + .1, secondRect.center.dy),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(_sheetKey),
        matching: find.text('Second short', findRichText: true),
      ),
      findsNWidgets(2),
    );
    expect(fixture.tunes, ['ch-0']);
    await fixture.unmount(tester);
  });

  _testGuideWidgets(
    'Guide activates live or tile, inspects later or held card',
    (tester) async {
      _configure(tester, const Size(412, 915), 2.625, 1);
      final fixture = _GuideFixture();
      await fixture.mount(tester);

      await tester.tap(_tile(1));
      await tester.tap(_card('Morning Cinema, First episode, channel 1.'));
      expect(fixture.tunes, ['ch-1', 'ch-0']);

      await tester.tap(_card('Documentary and Discovery, channel 1.'));
      await tester.pumpAndSettle();
      expect(fixture.tunes, hasLength(2));
      expect(find.byKey(_sheetKey), findsOneWidget);
      await tester.ensureVisible(find.byKey(_watchKey));
      await tester.tap(find.byKey(_watchKey));
      await tester.pumpAndSettle();
      expect(fixture.tunes, ['ch-1', 'ch-0', 'ch-0']);
      expect(fixture.guide.selectedProgram?.scheduled.item.id, 'first');

      await tester.longPress(
        _card('Morning Cinema, First episode, channel 1.'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(fixture.tunes, hasLength(3));
      expect(find.text(tieFactDots('S3 E3 · First episode')), findsOneWidget);
      // This button was built while the program aired. Simulate rollover before
      // the next widget tick and confirm the press rechecks the schedule.
      fixture.now = _origin.add(const Duration(minutes: 30));
      await tester.ensureVisible(find.byKey(_watchKey));
      await tester.tap(find.byKey(_watchKey));
      expect(fixture.tunes, hasLength(3));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(_card('Morning Cinema, First episode, channel 1.'));
      await tester.pumpAndSettle();
      expect(fixture.tunes, hasLength(3));
      expect(find.byKey(_sheetKey), findsOneWidget);
      await fixture.unmount(tester);
    },
  );

  for (final atTop in [true, false]) {
    _testGuideWidgets(
      'Guide retains horizontal time and row anchor, top=$atTop',
      (tester) async {
        _configure(tester, const Size(800, 1280), 2, 1.3);
        final fixture = _GuideFixture(channelCount: 32);
        await fixture.mount(tester);

        ScrollController scroll() =>
            tester.widget<ListView>(find.byKey(_scheduleKey)).controller!;
        double labelLeft() => _windowRect(
          tester,
          find.descendant(
            of: find.byKey(const Key('handheld-guide-ruler')),
            matching: find.text('9:30 AM'),
          ),
        ).left;
        final initialLeft = labelLeft();
        if (!atTop) {
          await tester.dragFrom(
            _windowRect(tester, find.byKey(_scheduleKey)).center,
            const Offset(-100, 0),
          );
          scroll().jumpTo(5 * 80 * 1.3);
          await tester.pumpAndSettle();
        }
        final leftBefore = labelLeft();
        final originBefore = fixture.guide.windowStart;
        expect(leftBefore, atTop ? initialLeft : lessThan(initialLeft));

        tester.view.physicalSize = const Size(1280, 800) * 2;
        await tester.pumpAndSettle();
        expect(fixture.guide.windowStart, originBefore);
        expect(fixture.guide.verticalOffsetFor(1), closeTo(atTop ? 0 : 5, .01));

        tester.view.physicalSize = const Size(800, 1280) * 2;
        await tester.pumpAndSettle();
        expect(fixture.guide.windowStart, originBefore);
        expect(fixture.guide.verticalOffsetFor(1), closeTo(atTop ? 0 : 5, .01));
        expect(labelLeft(), closeTo(leftBefore, .01));
        expect(fixture.tunes, isEmpty);
        await tester.tap(find.byKey(const Key('handheld-guide-now')));
        await tester.pumpAndSettle();
        expect(labelLeft(), closeTo(initialLeft, .01));
        expect(fixture.guide.verticalOffsetFor(1), closeTo(atTop ? 0 : 5, .01));
        expect(tester.takeException(), isNull);
        await fixture.unmount(tester);
      },
    );
  }

  _testGuideWidgets('Guide owns one global Retry when every row failed', (
    tester,
  ) async {
    _configure(tester, const Size(360, 800), 3, 2);
    final fixture = _GuideFixture(channelCount: 3)..failAll = true;
    await fixture.mount(tester);
    expect(find.text("Schedules couldn’t load"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Schedule unavailable'), findsNothing);
    fixture.failAll = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text("Schedules couldn’t load"), findsNothing);
    expect(find.text('Morning Cinema'), findsWidgets);
    await fixture.unmount(tester);
  });

  _testGuideWidgets('Guide shows a row Retry and independent loading state', (
    tester,
  ) async {
    _configure(tester, const Size(360, 800), 3, 2);
    final fixture = _GuideFixture(channelCount: 3)
      ..failed.add('ch-0')
      ..pending['ch-2'] = Completer<ScheduleIndex>();
    await fixture.mount(tester);
    expect(find.text('Schedule unavailable'), findsOneWidget);
    expect(find.text('Loading schedule…'), findsOneWidget);
    expect(find.text("Schedules couldn’t load"), findsNothing);
    for (final offset in [0.0, 48.0]) {
      _horizontal(tester).jumpTo(offset);
      await tester.pumpAndSettle();
      final marker = _windowRect(tester, find.byKey(_nowLineKey));
      final retry = find.ancestor(
        of: find.text('Retry'),
        matching: find.byType(TextButton),
      );
      expectHandheldTarget(tester, retry, touch: true);
      expect(marker.overlaps(_windowRect(tester, retry)), isFalse);
      for (final label in [
        'Schedule unavailable',
        'Loading schedule…',
        'Retry',
      ]) {
        expect(
          marker.overlaps(_windowRect(tester, find.text(label))),
          isFalse,
          reason: label,
        );
      }
      if (offset > 0) {
        expect(
          marker.bottom,
          lessThanOrEqualTo(
            _windowRect(tester, find.byKey(_scheduleKey)).top + .01,
          ),
        );
      }
    }
    fixture.failed.clear();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Schedule unavailable'), findsNothing);
    expect(find.text('Loading schedule…'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await fixture.unmount(tester);
  });

  _testGuideWidgets('Guide marker keeps its exact time coordinate', (
    tester,
  ) async {
    _configure(tester, const Size(412, 915), 2.625, 1);
    final fixture = _GuideFixture()..now = _origin;
    await fixture.mount(tester);
    final first = _windowRect(tester, find.byKey(_nowLineKey)).left;
    final schedule = _windowRect(tester, find.byKey(_scheduleKey));
    expect(first, closeTo(108 * .9 + (schedule.width - 108 * .9) * .62, .01));
    fixture.now = _origin.add(const Duration(minutes: 15));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(
      _windowRect(tester, find.byKey(_nowLineKey)).left,
      closeTo(first, .01),
    );
    await fixture.unmount(tester);
  });
}

void _testGuideWidgets(String description, WidgetTesterCallback callback) {
  testWidgets(description, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final semantics = tester.ensureSemantics();
    try {
      await callback(tester);
    } finally {
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

ScrollPosition _horizontal(WidgetTester tester) => tester
    .state<ScrollableState>(find.byKey(const Key('handheld-guide-scroll')))
    .position;
Finder _tile(int index) =>
    find.byKey(ValueKey('handheld-guide-channel-ch-$index'));
Finder _card(String title) =>
    find.bySemanticsLabel(RegExp('^${RegExp.escape(title)}'));

void _configure(WidgetTester tester, Size size, double dpr, double text) {
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = size * dpr;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Rect _windowRect(WidgetTester tester, Finder finder) {
  final render = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    render.getTransformTo(null),
    Offset.zero & render.size,
  );
}

void _expectTapTarget(
  WidgetTester tester,
  Finder finder,
  Size window, {
  double bottomInset = 0,
  String? expectedLabel,
}) {
  expect(finder.hitTestable(), findsOneWidget);
  // A semantics finder also finds widgets with non-tappable text labels.
  // Confirm that precisely one visible unmerged node carries the action.
  final label = expectedLabel ?? tester.getSemantics(finder).label;
  expect(label, isNotEmpty, reason: finder.toString());
  final matching = find.semantics
      .byPredicate(
        (candidate) =>
            candidate.label == label &&
            !candidate.isInvisible &&
            !candidate.isMergedIntoParent,
      )
      .evaluate();
  expect(matching, hasLength(1), reason: label);
  final node = matching.single;
  expect(
    node.getSemanticsData().hasAction(SemanticsAction.tap),
    isTrue,
    reason: label,
  );
  var transform = Matrix4.identity();
  for (
    SemanticsNode? ancestor = node;
    ancestor != null;
    ancestor = ancestor.parent
  ) {
    final local = ancestor.transform;
    if (local != null) transform = local.multiplied(transform);
  }
  final dpr = tester.view.devicePixelRatio;
  final bounds = MatrixUtils.transformRect(transform, node.rect);
  expect(bounds.width / dpr, greaterThanOrEqualTo(48 - .1), reason: label);
  expect(bounds.height / dpr, greaterThanOrEqualTo(48 - .1), reason: label);
  final visible = Rect.fromLTWH(
    0,
    0,
    window.width,
    window.height - bottomInset,
  );
  expect(
    visible.inflate(.1).contains(bounds.center / dpr),
    isTrue,
    reason: label,
  );
}

void _expectActivePill(
  WidgetTester tester,
  Finder finder,
  Size window,
  String label,
) {
  _expectTapTarget(tester, finder, window, expectedLabel: label);
  final pill = find.descendant(
    of: finder,
    matching: find.byKey(_activePillKey),
  );
  expect(pill, findsOneWidget);
  expect(tester.getSize(pill), const Size(64, 32));
}

class _GuideFixture {
  _GuideFixture({
    int channelCount = 14,
    List<ChannelItem> programs = _programs,
  }) {
    lineup = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        libraries: const [
          PlexLibrary(
            id: 'cinema',
            title: 'Cinema library',
            type: PlexLibraryType.movie,
          ),
        ],
        channels: [
          for (var index = 0; index < channelCount; index++)
            Channel(
              id: 'ch-$index',
              number: index + 1,
              name: index.isEven ? 'Documentary Stories' : 'Family Movies',
              favorite: index == 0,
              sourceLibraries: index.isEven
                  ? const {'cinema': 'Cinema library'}
                  : const {},
              source: index.isEven
                  ? const LibrarySource(
                      libraryId: 'cinema',
                      libraryType: PlexLibraryType.movie,
                    )
                  : ManualSource(programs),
              playbackMode: PlaybackMode.sequential,
              anchor: _origin,
              shuffleSeed: index,
            ),
        ],
        settings: const LineupSettings(reduceMotion: true),
      ),
    );
    guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async {
        if (failAll || failed.contains(channel.id)) {
          throw StateError('synthetic schedule failure');
        }
        if (pending[channel.id] case final result?) return result.future;
        return buildChannelSchedule(channel, programs);
      },
    );
  }

  late final FixtureController lineup;
  late final GuideController guide;
  DateTime now = _origin.add(const Duration(minutes: 13));
  final tunes = <String>[];
  int openPlayerCalls = 0;
  bool failAll = false;
  final failed = <String>{};
  final pending = <String, Completer<ScheduleIndex>>{};

  Future<void> mount(
    WidgetTester tester, {
    bool picture = false,
    bool large = false,
    double tabBarHeight = 0,
  }) async {
    final watching = picture ? await guide.ensureCurrentProgram('ch-0') : null;
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          largeFocusIndicators: large,
        ),
        builder: (_, child) => DeviceProfileScope(
          profile: _handheld,
          child: LineupCanvas(child: child!),
        ),
        home: Column(
          children: [
            Expanded(
              child: GuideView(
                controller: guide,
                watchingChannelId: picture ? 'ch-0' : null,
                watchingProgram: watching,
                pictureInPicture: picture
                    ? const ColoredBox(color: Colors.blue)
                    : null,
                onOpenPlayer: picture ? () => openPlayerCalls++ : null,
                onClose: (_, _) {},
                onTune: (id) async => tunes.add(id),
              ),
            ),
            SizedBox(height: tabBarHeight),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    guide.dispose();
    lineup.dispose();
  }
}
