import 'dart:async';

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
    recovered.complete(buildChannelSchedule(guide.channels.single, _items));
    await tester.pumpAndSettle();
    expect(last, findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'^Program 0, channel 1\. Starts')),
      findsOneWidget,
    );
    expect(retry, findsNothing);
    expect(find.text('Loading schedule…'), findsNothing);
    expect(guide.row('one'), same(desktop));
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
    clock: () => _origin,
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
