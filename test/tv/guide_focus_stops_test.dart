import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_playback_placeholder.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_focus.dart';
import 'package:material_ui/material_ui.dart';

import '../support/ui_fixture.dart';

const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;

/// Where the TV remote stands in the Guide is always something visible.
void main() {
  testWidgets('a search without a match has no stop on picture or grid', (
    tester,
  ) async {
    final page = _Guide(tester);
    var opened = 0;
    await page.open(onOpenPlayer: () => opened++);
    await page.press(_down);
    expect(page.guide.focusedChannelIndex, 1);
    await page.search('no such channel');
    await page.press(_down);
    expect(page.clear.hasPrimaryFocus, isTrue);
    for (final path in [
      [_left, _down, _left, _down],
      [_down, _down, _right, _down],
      [_left, _left, _up, _down],
      [_up, _left, _up, _down],
    ]) {
      for (final key in path) {
        await page.press(key);
        page.expectVisibleFocus('$path');
      }
    }
    // The shell and the picture's recovery ask for the grid itself.
    page.grid.requestFocus();
    await tester.pumpAndSettle();
    expect(page.clear.hasPrimaryFocus, isTrue);
    expect(opened, 0);
    // The picture still opens the Player for a pointer.
    await tester.tap(find.byKey(const Key('picture')));
    await tester.pumpAndSettle();
    expect(opened, 1);
    await page.focusClear();
    await page.press(LogicalKeyboardKey.select);
    expect(page.guide.searchQuery, isEmpty);
    expect(page.grid.hasPrimaryFocus, isTrue);
    expect(page.guide.focusedChannelIndex, 0);
    await page.press(_down);
    expect(page.guide.focusedChannelIndex, 1);
    expect(page.grid.hasPrimaryFocus, isTrue);
  });

  testWidgets('Retry and Next channel stay in reach without a match', (
    tester,
  ) async {
    final page = _Guide(tester);
    var retries = 0;
    await page.open(
      picture: GuidePlaybackPlaceholder(
        unavailable: true,
        reduceMotion: true,
        onRetry: () => retries++,
        onNextChannel: () {},
      ),
    );
    await page.search('no such channel');
    FocusNode action(String label) =>
        Focus.of(tester.element(find.text(label)));
    Future<void> reach() async {
      await page.focusClear();
      await page.press(_up);
      for (var i = 0; i < 8 && _focused != 'Guide channel filter'; i++) {
        await page.press(_left);
      }
      await page.press(_up);
      expect(action('Retry').hasPrimaryFocus, isTrue);
    }

    await reach();
    await page.press(_right);
    expect(action('Next channel').hasPrimaryFocus, isTrue);
    await page.press(_down);
    expect(page.clear.hasPrimaryFocus, isTrue);
    await reach();
    await page.press(LogicalKeyboardKey.select);
    expect(retries, 1);
  });

  testWidgets('coming back to a Guide without a match shows the focus', (
    tester,
  ) async {
    _tvView(tester);
    final fixture = UiFixture(
      profile: tvProfile,
      controller: _Lineup(3),
      guideClock: () => _now,
    );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    final guide = tester.widget<GuideView>(find.byType(GuideView)).controller;
    guide.setSearchQuery('no such channel');
    await tester.pumpAndSettle();
    await openDestination(tester, 'Settings');
    expect(find.byType(GuideView), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(GuideView), findsOneWidget);
    expect(guide.channels, isEmpty);
    expect(
      tester.widget<TextButton>(_clearResults).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('the Guide opens with the cursor whole in view, text $scale', (
      tester,
    ) async {
      final page = _Guide(tester, scale: scale);
      await page.open();
      final whole = page.wholeRows;
      expect(whole, inInclusiveRange(3, 6));
      // Remembered at the top, cursor far below: as few rows as it takes.
      page.guide.moveVertical(24);
      await tester.pumpAndSettle();
      for (final (remembered, cursor, first) in [
        (0, 24, 24 - whole + 1),
        (0, whole, 1),
        (0, whole - 1, 0),
        (10, 10, 10),
        (10, 10 + whole - 1, 10),
        (10, 9, 9),
        (30, 2, 2),
      ]) {
        await page.close();
        page.guide
          ..moveVertical(cursor - page.guide.focusedChannelIndex)
          ..rememberVerticalOffset(remembered * 100, 100);
        final inspected = page.guide.focusedProgramId;
        final (from, time) = (page.guide.windowStart, page.guide.focusTime);
        page.demands.clear();
        await page.open();
        final reason = 'remembered $remembered, cursor $cursor';
        expect(page.firstRow, closeTo(first, .001), reason: reason);
        page.expectCursorWhole(reason);
        // Nothing was asked for at the old position first.
        expect(page.demands.first, first, reason: reason);
        expect(page.guide.focusedChannelIndex, cursor);
        expect(page.guide.focusedProgramId, inspected);
        expect((page.guide.windowStart, page.guide.focusTime), (from, time));
      }
      // The last channel, where the list ends.
      await page.close();
      page.guide.moveVertical(100);
      page.guide.rememberVerticalOffset(0, 100);
      await page.open();
      expect(page.guide.focusedChannelIndex, 39);
      page.expectCursorWhole('last');
    });
  }

  for (final failedAtTop in [true, false]) {
    testWidgets('the first frame shows the schedules where the Guide opens, '
        'failed at the top: $failedAtTop', (tester) async {
      final page = _Guide(tester);
      page.lineup.failing.addAll([
        for (var i = 0; i < 40; i++)
          if ((i < 15) == failedAtTop) 'channel-$i',
      ]);
      // Both screens load once and stay cached.
      await page.open();
      await page.close();
      page.guide.moveVertical(24);
      await page.open();
      await page.close();
      final message = find.text('Schedules couldn’t load');
      for (final top in [false, true]) {
        page.guide
          ..moveVertical((top ? 0 : 24) - page.guide.focusedChannelIndex)
          ..rememberVerticalOffset(top ? 2400 : 0, 100);
        await page.open(settle: false);
        final failed = top == failedAtTop;
        expect(message, failed ? findsOneWidget : findsNothing);
        final cells = find.byKey(
          ValueKey('guide-timeline-${page.guide.focusedChannelId}'),
        );
        expect(cells, failed ? findsNothing : findsOneWidget);
        await tester.pumpAndSettle();
        expect(message, failed ? findsOneWidget : findsNothing);
        await page.close();
      }
    });
  }

  for (final allFailed in [false, true]) {
    testWidgets('a shorter lineup opens at its last valid row before settling, '
        'all failed: $allFailed', (tester) async {
      final page = _Guide(tester);
      await page.open();
      final whole = page.wholeRows;
      page.guide.moveVertical(35);
      await tester.pumpAndSettle();
      page.scroll.jumpTo(page.scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await page.close();
      await page.lineup.deleteChannels(
        expectedChannels: page.lineup.channels.skip(36).toList(),
      );
      final first = 36 - whole;
      page.lineup.failing.addAll([
        for (var i = allFailed ? first : first + 1; i < 36; i++) 'channel-$i',
      ]);
      page.guide.requestViewport(first, whole);
      await tester.pumpAndSettle();
      page.demands.clear();
      await page.open(settle: false);
      final message = find.text('Schedules couldn’t load');
      expect(page.guide.focusedChannelIndex, 35);
      expect(page.firstRow, closeTo(first, .001));
      expect(page.demands.first, first);
      expect(message, allFailed ? findsOneWidget : findsNothing);
      final opening = page.scroll.offset;
      await tester.pumpAndSettle();
      expect(page.scroll.offset, closeTo(opening, .001));
      expect(message, allFailed ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('scrolled rows are never pulled back to the cursor', (
    tester,
  ) async {
    final page = _Guide(tester);
    await page.open();
    page.scroll.jumpTo(page.rowHeight * 12);
    await tester.pumpAndSettle();
    page.guide.refreshForPresentation();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(page.firstRow, 12);
    expect(page.guide.focusedChannelIndex, 0);
  });

  testWidgets('Guide, Mini Guide and Player arrows never reach the shared '
      'reveal', (tester) async {
    _tvView(tester);
    final fixture = UiFixture(
      profile: tvProfile,
      controller: _Lineup(20),
      guideClock: () => _now,
    );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    final counting = _countArrows(tester);
    Future<void> press(LogicalKeyboardKey key, [int times = 1]) async {
      await tester.sendKeyDownEvent(key);
      for (var i = 1; i < times; i++) {
        await tester.sendKeyRepeatEvent(key);
      }
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
    }

    final guide = tester.widget<GuideView>(find.byType(GuideView)).controller;
    await press(_down, 12);
    expect(guide.focusedChannelIndex, 12);
    await press(_right, 3);
    await press(_left, 3);
    await press(_up, 13);
    for (final key in [_left, _right, _right, _down]) {
      await press(key);
    }
    expect(counting.count, 0);

    // Back at the grid, Select tunes and opens the Player.
    await press(_down);
    await press(LogicalKeyboardKey.select);
    if (find.byType(PlayerView).evaluate().isEmpty) {
      await openDestination(tester, 'Player');
    }
    final player = tester
        .widget<PlayerView>(find.byType(PlayerView))
        .controller;
    player.showMiniGuide();
    await tester.pumpAndSettle();
    expect(player.overlay, PlayerOverlay.miniGuide);
    await press(_down, 6);
    await press(_up, 3);
    player.showSleepTimer();
    await tester.pumpAndSettle();
    await press(_down, 3);
    await press(_up, 2);
    player.closeOverlay();
    player.showOsd();
    await tester.pumpAndSettle();
    for (final key in [_right, _right, _left, _up, _down]) {
      await press(key);
    }
    expect(counting.count, 0);

    // The same action does see an ordinary page's arrows.
    await press(LogicalKeyboardKey.contextMenu);
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await press(_down);
    await press(_right);
    await press(_down);
    expect(counting.count, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed row’s Retry leaves its arrows to the grid', (
    tester,
  ) async {
    final page = _Guide(tester);
    page.lineup.failing.add('channel-2');
    await page.open();
    final counting = _countArrows(tester);
    final retry = find.text('Retry');
    FocusNode node() => Focus.of(tester.element(retry));
    for (final (key, row) in [(_up, 1), (_down, 3), (_left, 2), (_right, 2)]) {
      for (final repeat in [false, true]) {
        page.guide.moveVertical(-page.guide.focusedChannelIndex);
        node().requestFocus();
        await tester.pumpAndSettle();
        expect(node().hasPrimaryFocus, isTrue);
        if (repeat) {
          await tester.sendKeyDownEvent(key, character: '');
          await tester.sendKeyRepeatEvent(key);
          await tester.sendKeyUpEvent(key);
        } else {
          await tester.sendKeyEvent(key);
        }
        await tester.pumpAndSettle();
        expect(page.grid.hasPrimaryFocus, isTrue, reason: '$key');
        expect(
          page.guide.focusedChannelIndex,
          repeat ? 2 * row - 2 : row,
          reason: '$key',
        );
      }
    }
    expect(counting.count, 0);
    // Select still belongs to the link.
    final before = page.lineup.loads;
    node().requestFocus();
    await tester.pumpAndSettle();
    page.lineup.failing.clear();
    await page.press(LogicalKeyboardKey.select);
    expect(page.lineup.loads, greaterThan(before));
    expect(retry, findsNothing);

    // Where every schedule failed, Right and held arrows stay on Retry.
    await page.close();
    page.lineup.failing.addAll([for (var i = 0; i < 40; i++) 'channel-$i']);
    page.guide
      ..moveVertical(30 - page.guide.focusedChannelIndex)
      ..rememberVerticalOffset(2800, 100);
    await page.open();
    final counted = _countArrows(tester);
    await page.press(_right);
    expect(node().hasPrimaryFocus, isTrue);
    for (final key in [_right, _right]) {
      await page.press(key);
      expect(node().hasPrimaryFocus, isTrue);
    }
    await tester.sendKeyDownEvent(_right);
    await tester.sendKeyRepeatEvent(_right);
    await tester.sendKeyUpEvent(_right);
    await page.press(_left);
    expect(page.grid.hasPrimaryFocus, isTrue);
    expect(counted.count, 0);
  });
}

String? get _focused => FocusManager.instance.primaryFocus?.debugLabel;

/// Puts a counting action in the place of the shared one.
_Counting _countArrows(WidgetTester tester) {
  final shared = tester
      .widgetList<Actions>(
        find.descendant(
          of: find.byType(LineupFocusScope),
          matching: find.byType(Actions),
        ),
      )
      .firstWhere((w) => w.actions.containsKey(DirectionalFocusIntent))
      .actions;
  return shared[DirectionalFocusIntent] = _Counting();
}

final _now = DateTime.utc(2026, 1, 15, 3, 17);
final _clearResults = find.byKey(const Key('guide-clear-search-results'));

void _tvView(WidgetTester tester) {
  tester.view
    ..physicalSize = const Size(1920, 1080)
    ..devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

class _Counting extends DirectionalFocusAction {
  int count = 0;
  @override
  void invoke(DirectionalFocusIntent intent) {
    count++;
    super.invoke(intent);
  }
}

class _Lineup extends FixtureController {
  _Lineup(int count)
    : super(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          settings: const LineupSettings(reduceMotion: true),
          channels: [
            for (var i = 0; i < count; i++)
              Channel(
                id: 'channel-$i',
                number: i + 1,
                name: 'Channel $i',
                source: const ManualSource([
                  ChannelItem(
                    id: 'long',
                    title: 'Long program',
                    duration: Duration(minutes: 67),
                  ),
                  ChannelItem(
                    id: 'short',
                    title: 'Short program',
                    duration: Duration(minutes: 23),
                  ),
                ]),
                playbackMode: PlaybackMode.sequential,
                anchor: DateTime.utc(2026),
                shuffleSeed: 1,
              ),
          ],
        ),
      );

  final failing = <String>{};
  int loads = 0;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async {
    loads++;
    if (failing.contains(channel.id)) throw StateError('synthetic');
    return buildChannelSchedule(
      channel,
      (channel.source as ManualSource).items,
    );
  }
}

class _RecordingGuide extends GuideController {
  _RecordingGuide(this.demands, LineupController lineup)
    : super(
        lineup: lineup,
        loadSchedule: lineup.loadScheduleFor,
        clock: () => _now,
      );
  final List<int> demands;

  @override
  void requestViewport(int first, int count) {
    demands.add(first);
    super.requestViewport(first, count);
  }
}

class _Guide {
  _Guide(this.tester, {this.scale = 1}) {
    _tvView(tester);
    guide = _RecordingGuide(demands, lineup);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(grid.dispose);
  }

  final WidgetTester tester;
  final double scale;
  final demands = <int>[];
  final lineup = _Lineup(40);
  final grid = FocusNode(debugLabel: 'grid');
  late final GuideController guide;

  FocusNode get clear => tester.widget<TextButton>(_clearResults).focusNode!;
  ScrollController get scroll => tester
      .widget<ListView>(find.byKey(const Key('guide-schedule-list')))
      .controller!;
  double get rowHeight => tester
      .widget<ListView>(find.byKey(const Key('guide-schedule-list')))
      .itemExtent!;
  double get firstRow => scroll.offset / rowHeight;
  int get wholeRows =>
      ((scroll.position.viewportDimension + .001) / rowHeight).floor();

  Future<void> open({
    Widget? picture,
    VoidCallback? onOpenPlayer,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: FormFactor.tv,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: DeviceProfileScope(
            profile: tvProfile,
            child: LineupCanvas(child: child!),
          ),
        ),
        home: GuideView(
          controller: guide,
          focusNode: grid,
          pictureInPicture:
              picture ??
              const ColoredBox(key: Key('picture'), color: Colors.black),
          onOpenPlayer: onOpenPlayer,
          onOpenMenu: (_, _) {},
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
    );
    if (!settle) return;
    await tester.pumpAndSettle();
    expect(grid.hasPrimaryFocus, isTrue);
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> search(String text) async {
    final button = find.byKey(const Key('guide-search-button'));
    if (button.evaluate().isNotEmpty) {
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const Key('guide-channel-search')), text);
    await tester.pumpAndSettle();
    expect(guide.channels, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Future<void> focusClear() async {
    clear.requestFocus();
    await tester.pumpAndSettle();
  }

  /// The top bar, the search field or Clear search, never picture or grid.
  void expectVisibleFocus(String reason) {
    final focus = FocusManager.instance.primaryFocus!;
    expect(focus, isNot(same(grid)), reason: reason);
    expect(focus, isNot(isA<FocusScopeNode>()), reason: reason);
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-information-area')),
        matching: find.byElementPredicate(
          (element) => identical(element, focus.context),
        ),
      ),
      findsNothing,
      reason: reason,
    );
  }

  void expectCursorWhole(String reason) {
    final view = tester.getRect(find.byKey(const Key('guide-schedule-list')));
    final row = tester.getRect(
      find.byKey(ValueKey('guide-timeline-${guide.focusedChannelId}')),
    );
    expect(row.top, greaterThanOrEqualTo(view.top - .5), reason: reason);
    expect(row.bottom, lessThanOrEqualTo(view.bottom + .5), reason: reason);
  }
}
