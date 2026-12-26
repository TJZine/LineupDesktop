import 'dart:async';

import 'package:flutter/rendering.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/ui_fixture.dart';

final _origin = DateTime(2026, 1, 15, 9);
final _items = [
  for (var i = 0; i < 4; i++)
    ChannelItem(
      id: 'item-$i',
      title: 'Program $i',
      duration: const Duration(hours: 1),
    ),
];
const _overflow = ChannelItem(
  id: 'end',
  title: 'Unrepresentable',
  duration: Duration(days: 99999999),
);

void main() {
  setUpAll(loadPinnedTestFonts);

  testWidgets(
    'portrait read-ahead failure leaves valid requested hours and desktop intact',
    (tester) async {
      final guide = await _mount(tester);
      final desktop = guide.row('one');
      final before = guide.debugPortraitProjectionCount;
      final through = _origin.add(const Duration(minutes: 210));
      final programs = guide.portraitPrograms('one', through);
      expect(programs.last.scheduled.item.title, 'Program 3');
      expect(guide.debugPortraitProjectionCount - before, 2);
      expect(guide.row('one'), same(desktop));
      expect(guide.currentProgram('one')!.id, desktop.programs.first.id);
      expect(guide.laterPrograms(programs.first), hasLength(3));
      expect(guide.portraitPrograms('one', through).last, same(programs.last));
      expect(guide.debugPortraitProjectionCount - before, 2);
    },
  );

  testWidgets(
    'failed distant portrait seeks retain valid cards and do not reproject every frame',
    (tester) async {
      final guide = await _mount(tester);
      final desktop = guide.row('one');
      final live = guide
          .portraitPrograms('one', _origin.add(const Duration(minutes: 10)))
          .first;
      await _browse(tester, 300);
      expect(guide.row('one'), same(desktop));
      expect(find.text('Retry'), findsOneWidget);
      final count = guide.debugPortraitProjectionCount;
      for (var minute = 301; minute <= 305; minute++) {
        await _browse(tester, minute);
      }
      expect(guide.debugPortraitProjectionCount, count);
      await _browse(tester, 0);
      expect(find.text('Retry'), findsNothing);
      expect(
        guide
            .portraitPrograms('one', _origin.add(const Duration(minutes: 10)))
            .first,
        same(live),
      );
      expect(guide.debugPortraitProjectionCount, count);

      // The first failed seek was entirely past the bad program. A later
      // seek crossing its true boundary must still find the valid prefix.
      await _browse(tester, 215);
      expect(
        find.bySemanticsLabel(RegExp(r'^Program 3, channel 1\. Starts')),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
      final partialCount = guide.debugPortraitProjectionCount;
      await _browse(tester, 240);
      await _browse(tester, 280);
      expect(guide.debugPortraitProjectionCount, partialCount);
      expect(find.text('Retry'), findsOneWidget);
      expect(guide.row('one'), same(desktop));
    },
  );

  testWidgets(
    'Partial Retry only activates inside a full 48 dp of missing time',
    (tester) async {
      var loads = 0;
      final guide = await _mount(
        tester,
        reload: (channel) async {
          loads++;
          return buildChannelSchedule(
            channel,
            loads == 1 ? [..._items, _overflow] : _items,
          );
        },
      );
      final position = tester
          .state<ScrollableState>(
            find.byKey(const Key('handheld-guide-scroll')),
          )
          .position;
      final width = position.viewportDimension;
      final boundary = width * (.62 + 240 * .55 / 30);
      final last = find.bySemanticsLabel(
        RegExp(r'^Program 3, channel 1\. Starts'),
      );
      final retry = find.bySemanticsLabel('Schedule unavailable. Retry');
      for (final dp in [47.9, 48.1]) {
        position.jumpTo(boundary - width + dp / .9);
        await tester.pumpAndSettle();
        final edge = tester.getTopRight(last).dx;
        expect(360 - edge, closeTo(dp, .001));
        if (dp < 48) {
          expect(retry, findsNothing);
          expect(find.byIcon(Icons.refresh), findsNothing);
          final status = tester.getSemantics(
            find.bySemanticsLabel('Schedule unavailable'),
          );
          expect(
            status.getSemanticsData().hasAction(SemanticsAction.tap),
            isFalse,
          );
          await tester.tapAt(Offset(359, tester.getCenter(last).dy));
          await tester.pumpAndSettle();
          expect(loads, 1);
        } else {
          expectHandheldTarget(tester, retry, touch: true);
          expect(tester.getTopLeft(retry).dx, closeTo(edge, .001));
          await tester.tapAt(Offset(edge - .1, tester.getCenter(last).dy));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('handheld-program-sheet')),
            findsOneWidget,
          );
          expect(loads, 1);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(loads, 2);
          expect(retry, findsNothing);
          expect(guide.row('one').state, GuideLoadState.ready);
        }
      }
    },
  );

  testWidgets('Portrait recovery publishes the new prefix in landscape', (
    tester,
  ) async {
    var loads = 0;
    final guide = await _mount(
      tester,
      reload: (channel) async {
        return buildChannelSchedule(
          channel,
          ++loads == 1
              ? [..._items, _overflow]
              : const [
                  ChannelItem(
                    id: 'new',
                    title: 'New program',
                    duration: Duration(minutes: 45),
                  ),
                ],
        );
      },
    );
    final window = (guide.windowStart, guide.windowEnd);
    await _browse(tester, 215);
    await tester.tap(find.text('Program 3'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(guide.focusedProgram!.scheduled.item.id, 'item-3');
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    final recovered = guide.currentProgram('one')!;
    expect(recovered.scheduled.item.id, 'new');
    expect(guide.focusedProgram!.scheduled.item.id, 'new');
    tester.view.physicalSize = const Size(1280, 800) * 2;
    await tester.pumpAndSettle();
    expect((guide.windowStart, guide.windowEnd), window);
    expect(guide.row('one').programs.first.id, recovered.id);
    expect(
      guide.row('one').programs.every((p) => p.scheduled.item.id == 'new'),
      isTrue,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^New program, .*currently airing')),
      findsOneWidget,
    );
    expect(find.text('Program 0'), findsNothing);
  });

  testWidgets(
    'Portrait retry rejects an index that fails the desktop projection',
    (tester) async {
      // At the epoch the maximum cycle can overflow either end of DateTime.
      // First the tail is invalid, then the replacement has a valid tail but
      // its legacy airing starts outside the representable range.
      final now = DateTime.utc(1969, 12, 31, 22);
      const huge = ChannelItem(
        id: 'huge',
        title: 'Outside range',
        duration: Duration(days: 100000000),
      );
      final boundary = now.add(const Duration(hours: 4));
      final old = buildSchedule(
        [huge],
        mode: PlaybackMode.sequential,
        seed: 0,
        transition: ScheduleTransition(
          boundary: boundary,
          legacyCycleItems: _items,
        ),
      );
      final bad = buildSchedule(
        _items,
        mode: PlaybackMode.sequential,
        seed: 0,
        transition: ScheduleTransition(
          boundary: now.add(const Duration(hours: 1)),
          legacyCycleItems: const [huge],
        ),
      );
      expect(programAt(boundary, now, bad).item.id, 'item-3');
      expect(
        () => programAt(now, now, bad),
        throwsA(isA<ScheduleBuildException>()),
      );
      var loads = 0;
      final guide = await _mount(
        tester,
        now: now,
        reload: (_) async => ++loads == 1 ? old : bad,
      );
      final row = guide.row('one');
      await _browse(tester, 215);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(loads, 2);
      expect(find.text('Retry'), findsOneWidget);
      expect(guide.row('one'), same(row));
      expect(guide.currentProgram('one')!.id, row.programs.first.id);
    },
  );

  testWidgets('portrait Retry replaces only the missing range after recovery', (
    tester,
  ) async {
    var loads = 0;
    final recovered = Completer<ScheduleIndex>();
    final guide = await _mount(
      tester,
      reload: (channel) async {
        loads++;
        if (loads == 1 || loads == 3) {
          return buildChannelSchedule(channel, [..._items, _overflow]);
        }
        if (loads == 2) throw StateError('Still unavailable');
        return recovered.future;
      },
    );
    final desktop = guide.row('one');
    await _browse(tester, 215);
    final last = find.bySemanticsLabel(
      RegExp(r'^Program 3, channel 1\. Starts'),
    );
    expect(last, findsOneWidget);
    await tester.tap(last);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final inspected = guide.focusedProgram!;
    expect(inspected.scheduled.item.id, 'item-3');
    final retry = find.text('Retry');
    expect(retry, findsOneWidget);
    expect(find.text('Schedule unavailable'), findsOneWidget);
    final button = find.ancestor(of: retry, matching: find.byType(TextButton));
    expectHandheldTarget(tester, button, touch: true);
    expect(
      tester.getBottomRight(last).dx,
      lessThanOrEqualTo(tester.getTopLeft(button).dx),
    );
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(last, findsOneWidget);
    expect(retry, findsOneWidget);
    expect(guide.row('one'), same(desktop));
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(loads, 3);
    expect(last, findsOneWidget);
    expect(retry, findsOneWidget);
    expect(guide.row('one'), same(desktop));
    await tester.tap(retry);
    await tester.pump();
    expect(loads, 4);
    expect(last, findsOneWidget);
    expect(find.text('Loading schedule…'), findsOneWidget);
    expect(guide.row('one'), same(desktop));
    recovered.complete(
      buildChannelSchedule(guide.channels.single, [
        ..._items.take(3),
        const ChannelItem(
          id: 'item-3',
          title: 'Program 3',
          duration: Duration(hours: 1),
          summary: 'Refreshed listing',
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(last, findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'^Program 0, channel 1\. Starts')),
      findsOneWidget,
    );
    expect(guide.focusedProgram!.id, inspected.id);
    expect(guide.focusedProgram!.scheduled.item.summary, 'Refreshed listing');
    expect(retry, findsNothing);
    expect(find.text('Loading schedule…'), findsNothing);
    expect(
      guide.row('one').programs.map((p) => p.id),
      desktop.programs.map((p) => p.id),
    );
    expect(guide.currentProgram('one')!.id, desktop.programs.first.id);
  });
}

Future<void> _browse(WidgetTester tester, int minutes) async {
  final position = tester
      .state<ScrollableState>(find.byKey(const Key('handheld-guide-scroll')))
      .position;
  final width =
      tester.getSize(find.byKey(const Key('handheld-guide-ruler'))).width - 108;
  position.jumpTo(minutes == 0 ? 0 : width * (.62 + minutes * .55 / 30));
  await tester.pumpAndSettle();
}

Future<GuideController> _mount(
  WidgetTester tester, {
  GuideScheduleLoader? reload,
  DateTime? now,
}) async {
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = const Size(360, 800) * 2;
  addTearDown(tester.view.reset);
  final lineup = FixtureController(
    scenario: LineupScenario(
      stage: SetupStage.ready,
      channels: [
        Channel(
          id: 'one',
          number: 1,
          name: 'one',
          source: ManualSource(_items),
          playbackMode: PlaybackMode.sequential,
          anchor: _origin,
          shuffleSeed: 0,
        ),
      ],
    ),
  );
  addTearDown(lineup.dispose);
  final guide = GuideController(
    lineup: lineup,
    clock: () => now ?? _origin,
    loadSchedule:
        reload ??
        (channel) async =>
            buildChannelSchedule(channel, [..._items, _overflow]),
  );
  addTearDown(guide.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      builder: (context, child) => DeviceProfileScope(
        profile: const DeviceProfile(
          host: TargetPlatform.android,
          formFactor: FormFactor.handheld,
        ),
        child: LineupCanvas(child: child!),
      ),
      home: GuideView(
        controller: guide,
        onClose: (_, _) {},
        onTune: (id) async => fail('unexpected tune $id'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return guide;
}
