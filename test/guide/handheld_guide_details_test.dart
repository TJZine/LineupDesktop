import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart'
    show LineupScenario, SetupStage;
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/material_tooltip.dart';
import '../support/ui_fixture.dart';

final _origin = DateTime(2026, 1, 15, 9);
final _longSynopsis = List.filled(
  40,
  'Every complete sentence is available.',
).join(' ');
final _items = [
  for (var i = 0; i < 16; i++)
    ChannelItem(
      id: 'item-$i',
      title: 'Program $i',
      showTitle: i == 1 ? 'Harbor Lights' : null,
      summary: i == 1 ? _longSynopsis : null,
      duration: const Duration(hours: 1),
    ),
];

void main() {
  setUpAll(loadPinnedTestFonts);

  testWidgets('Sheets draw their handles in one dim color', (tester) async {
    await _mount(tester);
    Color? handle(Finder sheet) => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: sheet, matching: find.byType(DecoratedBox)),
        )
        .where((box) {
          final size = tester.getSize(find.byWidget(box));
          return size.height <= 5 && size.width >= 32 && size.width <= 44;
        })
        .map(
          (box) => switch (box.decoration) {
            ShapeDecoration(:final color) => color,
            BoxDecoration(:final color) => color,
            _ => null,
          },
        )
        .single;
    final muted = LineupTheme.of(
      tester.element(materialTooltip('Search channels')),
    ).mutedText;
    await tester.tap(materialTooltip('Search channels'));
    await tester.pumpAndSettle();
    expect(handle(find.byType(BottomSheet)), muted);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.longPress(
      find.bySemanticsLabel(RegExp(r'^Program 0, channel 1\.')),
    );
    await tester.pumpAndSettle();
    expect(handle(find.byKey(const Key('handheld-program-sheet'))), muted);
  });

  testWidgets('Clear filter preserves the search and its original spelling', (
    tester,
  ) async {
    final guide = await _mount(tester);
    await tester.tap(materialTooltip('Channel filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(guide.channels.single.id, 'one');

    await tester.tap(materialTooltip('Search channels'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('guide-channel-search')),
      'ZZz',
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('No channels match "ZZz" in Favorites'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('guide-now-line')), findsNothing);
    await _clear(tester, 'Clear filter');
    expect(guide.channelFilterKey, ChannelFilter.all);
    expect(find.bySemanticsLabel('No channels match "ZZz"'), findsOneWidget);
    expect(find.text('Clear filter'), findsNothing);
    await _clear(tester, 'Clear search');
    expect(guide.channels, hasLength(2));
  });

  testWidgets(
    'An empty library names the filter and offers only Clear filter',
    (tester) async {
      final guide = await _mount(tester);
      guide.setChannelFilter((
        group: ChannelFilterGroup.library,
        value: 'movies',
      ));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('No channels in Movies'), findsOneWidget);
      expect(find.text('Clear search'), findsNothing);
      await _clear(tester, 'Clear filter');
      expect(guide.channels, hasLength(2));
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('Successor times and titles stay grouped at text $scale', (
      tester,
    ) async {
      const long = 'Documentaries from around the world and beyond';
      final items = [
        ..._items.take(2),
        const ChannelItem(
          id: 'long',
          title: long,
          duration: Duration(hours: 1),
        ),
        ..._items.skip(3),
      ];
      await _mount(
        tester,
        scale: scale,
        reload: (channel) async => buildChannelSchedule(channel, items),
      );
      await tester.longPress(
        find.bySemanticsLabel(RegExp(r'^Program 0, channel 1\.')),
      );
      await tester.pumpAndSettle();

      final sheet = find.byKey(const Key('handheld-program-sheet'));
      Finder text(String value) => find.descendant(
        of: sheet,
        matching: find.text(value, findRichText: true),
      );
      final entries = [
        ('10:00 AM', 'Harbor Lights'),
        ('11:00 AM', long),
        ('12:00 PM', 'Program 3'),
        ('1:00 PM', 'Program 4'),
        ('2:00 PM', 'Program 5'),
      ];
      final titleLeft = tester.getTopLeft(text(entries.first.$2)).dx;
      final timeLeft = tester.getTopLeft(text(entries.first.$1)).dx;
      for (final (time, title) in entries) {
        final timestamp = tester.getRect(text(time));
        final name = tester.getRect(text(title));
        expect(timestamp.left, closeTo(timeLeft, .01));
        expect(name.left, closeTo(titleLeft, .01));
        if (scale == 1) {
          expect(name.left, greaterThan(timestamp.right));
          expect(name.top, closeTo(timestamp.top, .01));
        } else {
          expect(name.left, closeTo(timestamp.left, .01));
          expect(name.top, greaterThanOrEqualTo(timestamp.bottom));
        }
        if (title == long) {
          expect(name.height, greaterThan(timestamp.height * 1.5));
          expectHandheldWords([
            tester.renderObject<RenderParagraph>(text(title)),
          ]);
        }

        await tester.ensureVisible(text(title));
        await tester.pumpAndSettle();
        final spoken = title == 'Harbor Lights' ? '$title, Program 1' : title;
        final labels = tester.semantics
            .simulatedAccessibilityTraversal()
            .where(
              (node) =>
                  node.label.startsWith(time) ||
                  node.label == title ||
                  node.label == spoken,
            )
            .toList();
        expect(labels, hasLength(1));
        expect(labels.single.label, '$time  $spoken');
        expect(
          labels.single.getSemanticsData().hasAction(SemanticsAction.tap),
          isFalse,
        );
      }
    });
  }

  testWidgets('A held program lists its next five, even after index eviction', (
    tester,
  ) async {
    final reload = Completer<ScheduleIndex>();
    var loads = 0;
    final guide = await _mount(
      tester,
      reload: (channel) async {
        if (channel.id == 'one' && ++loads > 1) return reload.future;
        return buildChannelSchedule(channel, _items);
      },
    );
    await tester.longPress(
      find.bySemanticsLabel(RegExp('^Program 0, channel 1\\.')),
    );
    await tester.pumpAndSettle();
    const expected = [
      '10:00 AM  Harbor Lights',
      '11:00 AM  Program 2',
      '12:00 PM  Program 3',
      '1:00 PM  Program 4',
      '2:00 PM  Program 5',
    ];
    expect(_laterLabels(tester), expected);
    expectHandheldWords(
      tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('handheld-program-sheet')),
          matching: find.byType(RichText),
        ),
      ),
    );
    final entry = find.bySemanticsLabel('10:00 AM  Harbor Lights, Program 1');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    expect(
      tester
          .getSemantics(entry)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );
    // Keep the underlying Guide from requesting the inspected channel.
    guide.setSearchQuery('zzz');
    guide.requestChannels([guide.lineup.channels.last]);
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('Later on this channel'), findsNothing);
    reload.complete(buildChannelSchedule(guide.lineup.channels.first, _items));
    await tester.pumpAndSettle();
    expect(_laterLabels(tester), expected);
    await expectHandheldReachable(
      tester,
      find.byKey(const Key('handheld-program-watch')),
      touch: true,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('handheld-program-sheet')), findsNothing);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('No line of the sheet begins with a dot at text $scale', (
      tester,
    ) async {
      await _mount(tester, scale: scale);
      await tester.longPress(
        find.bySemanticsLabel(RegExp(r'^Program 0, channel 1\.')),
      );
      await tester.pumpAndSettle();
      final facts = find.descendant(
        of: find.byKey(const Key('handheld-program-sheet')),
        matching: find.textContaining('·', findRichText: true),
      );
      expect(facts, findsWidgets);
      for (final fact in facts.evaluate()) {
        if (fact.renderObject case final RenderParagraph paragraph) {
          expectTiedDots(paragraph);
        }
      }
      expect(find.bySemanticsLabel(RegExp(r'AM · 1h\sleft')), findsOneWidget);
    });
  }

  testWidgets('A long synopsis is whole above pinned buttons', (tester) async {
    await _mount(tester);
    final horizontal = tester
        .state<ScrollableState>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.right,
          ),
        )
        .position;
    horizontal.jumpTo(horizontal.maxScrollExtent / 24);
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsLabel(RegExp(r'^Harbor Lights.*channel 1\.')).first,
    );
    await tester.pumpAndSettle();
    final sheet = find.byKey(const Key('handheld-program-sheet'));
    final buttons = [
      find.byKey(const Key('handheld-program-watch')),
      find.widgetWithText(OutlinedButton, 'Close'),
    ];
    final scroll = find.descendant(
      of: sheet,
      matching: find.byType(SingleChildScrollView),
    );
    final synopsis = find.descendant(
      of: sheet,
      matching: find.text(_longSynopsis, findRichText: true),
    );
    final paragraph = tester.renderObject<RenderParagraph>(synopsis);
    expect(paragraph.maxLines, isNull);
    expect(paragraph.didExceedMaxLines, isFalse);
    void expectPinned() {
      for (final button in buttons) {
        expectHandheldTarget(tester, button, touch: true);
        expect(
          tester.getTopLeft(button).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(scroll).dy),
        );
      }
    }

    expectPinned();
    final places = [for (final button in buttons) tester.getRect(button)];
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)),
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(800));
    await tester.drag(scroll, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expectPinned();
    expect([for (final button in buttons) tester.getRect(button)], places);
    final note = find.descendant(
      of: sheet,
      matching: find.textContaining('Airs at', findRichText: true),
    );
    expect(
      tester.getBottomLeft(note).dy,
      lessThanOrEqualTo(tester.getBottomLeft(scroll).dy + .01),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(buttons.last);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('The sheet keeps the available part of a short chain', (
    tester,
  ) async {
    // The schedule repeats, but this final item ends outside DateTime's range.
    final guide = await _mount(
      tester,
      reload: (channel) async => buildChannelSchedule(channel, [
        ..._items.take(4),
        const ChannelItem(
          id: 'end',
          title: 'Unrepresentable',
          duration: Duration(days: 99999999),
        ),
      ]),
    );
    await tester.longPress(
      find.bySemanticsLabel(RegExp('^Program 0, channel 1\\.')),
    );
    await tester.pumpAndSettle();
    expect(_laterLabels(tester), [
      '10:00 AM  Harbor Lights',
      '11:00 AM  Program 2',
      '12:00 PM  Program 3',
    ]);
    expect(guide.row('one').state, GuideLoadState.ready);
  });

  testWidgets('The sheet never mixes an old slot with a replacement schedule', (
    tester,
  ) async {
    final guide = await _mount(tester);
    await tester.longPress(
      find.bySemanticsLabel(RegExp('^Program 0, channel 1\\.')),
    );
    await tester.pumpAndSettle();
    expect(_laterLabels(tester), hasLength(5));
    final lineup = guide.lineup;
    final expected = _laterLabels(tester);
    lineup.fixtureActor.replaceChannels([
      lineup.channels.first.copyWith(name: 'New name', favorite: false),
      lineup.channels.last.copyWith(
        anchor: _origin.add(const Duration(minutes: 5)),
      ),
    ]);
    await tester.pumpAndSettle();
    expect(_laterLabels(tester), expected);
    lineup.fixtureActor.replaceChannels([
      lineup.channels.first.copyWith(
        anchor: _origin.add(const Duration(minutes: 20)),
      ),
      lineup.channels.last,
    ]);
    await tester.pumpAndSettle();
    expect(guide.currentProgram('one')!.scheduled.item.title, 'Program 15');
    expect(find.byKey(const Key('handheld-program-sheet')), findsOneWidget);
    expect(find.text('Later on this channel'), findsNothing);
  });

  testWidgets('Inspecting a program ten hours ahead survives rotation', (
    tester,
  ) async {
    final guide = await _mount(tester, scale: 1);
    final horizontal = tester
        .state<ScrollableState>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.right,
          ),
        )
        .position;
    horizontal.jumpTo(horizontal.maxScrollExtent * 10 / 24);
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsLabel(RegExp('^Program 10, channel 2\\.')),
    );
    await tester.pumpAndSettle();
    expect(_laterLabels(tester), [
      '8:00 PM  Program 11',
      '9:00 PM  Program 12',
      '10:00 PM  Program 13',
      '11:00 PM  Program 14',
      '12:00 AM  Program 15',
    ]);
    final before = horizontal.pixels;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(horizontal.pixels, before);
    expect(guide.focusedProgram!.scheduled.item.title, 'Program 10');
    tester.view.physicalSize = const Size(1280, 800) * 2;
    await tester.pumpAndSettle();
    expect(guide.focusedChannelId, 'two');
    expect(guide.windowStart, _origin);
    expect(guide.row('two').programs.first.scheduled.item.title, 'Program 0');
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-information-area')),
        matching: find.text('Program 10', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

List<String> _laterLabels(WidgetTester tester) {
  expect(find.text('Later on this channel'), findsOneWidget);
  final entries = find.descendant(
    of: find.byKey(const Key('handheld-program-sheet')),
    matching: find.bySemanticsLabel(RegExp(r'^[0-9]+:[0-9]+ [AP]M  ')),
  );
  return [
    for (var i = 0; i < entries.evaluate().length; i++)
      tester
          .widgetList<RichText>(
            find.descendant(of: entries.at(i), matching: find.byType(RichText)),
          )
          .map((text) => text.text.toPlainText())
          .join('  '),
  ];
}

Future<void> _clear(WidgetTester tester, String label) async {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byType(TextButton),
  );
  await expectHandheldReachable(tester, button, touch: true);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

// ChannelFilter normally removes empty entries. Exercise the empty-result
// presentation independently of that policy, retaining the real filter label.
class _Guide extends GuideController {
  _Guide({
    required super.lineup,
    required super.loadSchedule,
    required super.maximumCachedRows,
  }) : super(clock: () => _origin);

  @override
  List<Channel> get channels =>
      channelFilterKey.group == ChannelFilterGroup.library
      ? const []
      : super.channels;
}

Future<GuideController> _mount(
  WidgetTester tester, {
  GuideScheduleLoader? reload,
  double scale = 2,
}) async {
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = const Size(360, 800) * 2
    ..padding = const FakeViewPadding(top: 48, bottom: 48);
  addTearDown(tester.view.reset);
  final lineup = FixtureController(
    scenario: LineupScenario(
      stage: SetupStage.ready,
      channels: [
        for (final id in ['one', 'two'])
          Channel(
            id: id,
            number: id == 'one' ? 1 : 2,
            name: id,
            source: ManualSource(_items),
            sourceLibraries: const {'movies': 'Movies'},
            favorite: id == 'one',
            playbackMode: PlaybackMode.sequential,
            anchor: _origin,
            shuffleSeed: 0,
          ),
      ],
    ),
  );
  addTearDown(lineup.dispose);
  final guide = _Guide(
    lineup: lineup,
    maximumCachedRows: reload == null ? 2 : 1,
    loadSchedule:
        reload ?? (channel) async => buildChannelSchedule(channel, _items),
  );
  addTearDown(guide.dispose);
  if (reload != null) guide.setSearchQuery('one');
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      builder: (context, child) => DeviceProfileScope(
        profile: const DeviceProfile(
          host: TargetPlatform.android,
          formFactor: FormFactor.handheld,
        ),
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: AndroidFontScale(scale)),
          child: LineupCanvas(child: child!),
        ),
      ),
      home: GuideView(
        controller: guide,
        onClose: (_, _) {},
        onTune: (id) async => fail('Unexpected tune to $id'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return guide;
}
