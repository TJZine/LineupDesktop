import 'package:lineup_desktop/app/lineup_controller.dart';

import 'dart:async';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

// Clock fixtures intentionally reassign their local time source.
// ignore_for_file: prefer_final_locals

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/text_measure.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/app/channel_air_check.dart';
import 'package:lineup_desktop/app/air_check_verification.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/ui/program_text.dart';

import '../support/ui_fixture.dart';

void main() {
  for (final tv in [true, false]) {
    testWidgets('schedule row focus ink preserves live identity tv=$tv', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      final controller = _AirController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _airCheck(
          controller,
          _channel(items: [_item('one'), _item('two')]),
          compact: true,
          isTv: tv,
          theme:
              LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(tv).formFactor,
              ).copyWith(
                platform: tv ? TargetPlatform.android : TargetPlatform.windows,
              ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: find.text('ON NOW'),
        matching: find.byType(LineupNavigationRow),
      );
      expect(row, findsOneWidget);
      final live = find.descendant(of: row, matching: find.text('ON NOW'));
      final metadata = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is Text && (w.data?.contains('–') ?? false),
        ),
      );
      expect(metadata, findsOneWidget);
      Color? ink(Finder text) => tester.widget<Text>(text).style?.color;
      final base = ink(live);
      final baseMeta = ink(metadata);
      final element = tester.element(live);
      // Enter the real shared row's focus owner, then use D-pad to leave it.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      final button = find.descendant(
        of: row,
        matching: find.byType(TextButton),
      );
      Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(Padding)).last,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(live)).hasFocus, isTrue);
      expect(ink(live), tv ? const Color(0xFF090806) : base);
      expect(
        ink(metadata),
        tv ? LineupTheme.of(tester.element(metadata)).focusMutedText : baseMeta,
      );
      expect(tester.element(live), same(element));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(live)).hasFocus, isFalse);
      expect(ink(live), base);
      expect(ink(metadata), baseMeta);
    });
  }
  testWidgets(
    'successful Air Check load with failed projection offers a recovering retry',
    (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      var validity = ChannelAirCheckValidity.valid;
      controller.scheduleOverride = buildSchedule(
        [
          const ChannelItem(
            id: 'long',
            title: 'Long',
            duration: Duration(microseconds: 8640000000000000000),
          ),
        ],
        mode: PlaybackMode.sequential,
        seed: 1,
      );
      final channel = _channel(items: [_item('one')]);
      await tester.pumpWidget(
        _airCheck(
          controller,
          channel,
          onValidityChanged: (value) => validity = value,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Retry preview'), findsOneWidget);
      expect(validity, ChannelAirCheckValidity.unknown);
      controller.scheduleOverride = null;
      await tester.tap(find.text('Retry preview'));
      await tester.pumpAndSettle();
      expect(controller.requests, 2);
      expect(find.text('One'), findsWidgets);
      expect(find.text('Retry preview'), findsNothing);
      expect(validity, ChannelAirCheckValidity.valid);
    },
  );

  testWidgets(
    'later Air Check transition failure retires the cached preview and retries',
    (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      var now = DateTime.utc(2026, 1, 1, 0, 10);
      final boundary = now.add(const Duration(days: 1));
      controller.scheduleOverride = buildSchedule(
        [
          const ChannelItem(
            id: 'long',
            title: 'Long',
            duration: Duration(microseconds: 8640000000000000000),
          ),
        ],
        mode: PlaybackMode.sequential,
        seed: 1,
        transition: ScheduleTransition(
          boundary: boundary,
          legacyCycleItems: [_item('one')],
        ),
      );
      await tester.pumpWidget(
        _airCheck(
          controller,
          _channel(items: [_item('one')]),
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('One'), findsWidgets);
      now = boundary;
      await tester.pump(const Duration(seconds: 30));
      expect(tester.takeException(), isNull);
      expect(find.text('Retry preview'), findsOneWidget);
      expect(find.text('One'), findsNothing);
      controller.scheduleOverride = null;
      await tester.tap(find.text('Retry preview'));
      await tester.pumpAndSettle();
      expect(controller.requests, 2);
      expect(find.text('One'), findsWidgets);
      expect(find.text('Retry preview'), findsNothing);
    },
  );

  testWidgets(
    'synchronous comparison failure recovers through revision-bound retry',
    (tester) async {
      final controller = _AirController(controlled: true);
      addTearDown(controller.dispose);
      var now = DateTime.utc(2026, 1, 1, 0, 10);
      final boundary = now.add(const Duration(days: 1));
      final original = _channel(items: [_item('one')]);
      final draft = _channel(items: [_item('two')]);
      controller.scheduleOverride = buildSchedule(
        [
          const ChannelItem(
            id: 'long',
            title: 'Long',
            duration: Duration(microseconds: 8640000000000000000),
          ),
        ],
        mode: PlaybackMode.sequential,
        seed: 1,
        transition: ScheduleTransition(
          boundary: boundary,
          legacyCycleItems: [_item('one')],
        ),
      );
      final verification = AirCheckVerification(
        loadSchedule: controller.loadScheduleFor,
        clock: () => now,
      );
      verification.update(draft, original, 0, null);
      controller.scheduleOverride = null;
      controller.completeNext();
      await tester.pump();
      controller.completeNext();
      await tester.pump();
      expect(verification.result.preview, isNotNull);
      now = boundary;
      await tester.pump(const Duration(seconds: 30));
      expect(verification.result.preview, isNull);
      expect(verification.result.validity, ChannelAirCheckValidity.unknown);
      expect(verification.result.error, isA<ScheduleBuildException>());
      now = boundary.subtract(const Duration(days: 1));
      verification.retry();
      await tester.pump(
        channelAirCheckDebounce + const Duration(milliseconds: 1),
      );
      controller.completeNext();
      await tester.pump();
      controller.completeNext();
      await tester.pump();
      expect(
        verification.result.preview!.channel.source.toJson(),
        draft.source.toJson(),
      );
      expect(verification.result.validity, ChannelAirCheckValidity.valid);
      expect(controller.requests, 4);
      expect(tester.takeException(), isNull);
      verification.dispose();
    },
  );

  testWidgets(
    'sequential Air Check exposes authoritative facts, selection, and clock rollover',
    (tester) async {
      var now = DateTime.utc(2026, 1, 1, 0, 29, 59);
      final controller = _AirController();
      addTearDown(controller.dispose);
      final channel = _channel(
        items: const [
          ChannelItem(id: 'one', title: 'One', duration: Duration(minutes: 30)),
          ChannelItem(id: 'two', title: 'Two', duration: Duration(minutes: 30)),
        ],
      );
      final schedule = buildSchedule(
        (channel.source as ManualSource).items,
        mode: channel.playbackMode,
        seed: channel.shuffleSeed,
        blockSize: 3,
      );

      await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
      await tester.pumpAndSettle();

      expect(controller.requests, 1);
      expect(find.textContaining('2 playable'), findsOneWidget);
      expect(find.textContaining('1h cycle'), findsOneWidget);
      expect(find.textContaining('In order'), findsOneWidget);
      expect(find.text('ON NOW'), findsOneWidget);
      final heading = tester.widget<Semantics>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Schedule preview',
        ),
      );
      expect(heading.properties.header, isTrue);
      expect(
        find.descendant(
          of: find.byKey(const Key('air-check-selection')),
          matching: find.text('One'),
        ),
        findsNothing,
      );
      now = DateTime.utc(2026, 1, 1, 0, 29, 59, 500);
      await tester.pump(const Duration(seconds: 30));

      now = DateTime.utc(2026, 1, 1, 0, 30);
      await tester.pump(const Duration(seconds: 30));

      expect(controller.requests, 1);
      expect(find.text('Two'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const Key('air-check-selection')),
          matching: find.text('Two'),
        ),
        findsNothing,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Channel 4 .*Two.*current')),
        findsOneWidget,
      );
      await _revealAirProgram(
        tester,
        find.bySemanticsLabel(RegExp(r'Channel 4 .*One.*upcoming')),
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Channel 4 .*One.*upcoming')),
        findsWidgets,
      );
      final ended = GuideProgram(
        channelId: 'air-check',
        scheduled: programAt(channel.anchor, channel.anchor, schedule),
      );
      expect(
        find.byKey(ValueKey('air-check-program-${ended.id}')),
        findsNothing,
      );
    },
  );

  testWidgets('every rhythm matches programAt and Guide boundary semantics', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    final items = [
      for (var index = 0; index < 6; index++)
        ChannelItem(
          id: '$index',
          title: 'Episode $index',
          duration: const Duration(minutes: 20),
          showTitle: index.isEven ? 'Even' : 'Odd',
        ),
    ];
    final anchor = DateTime.utc(2026);
    const special = ChannelItem(
      id: 'special',
      title: 'Special',
      duration: Duration(minutes: 20),
      mediaKind: ChannelMediaKind.episode,
      showTitle: 'Even',
      seasonNumber: 0,
      episodeNumber: 1,
    );
    const regular = ChannelItem(
      id: 'regular',
      title: 'Regular',
      duration: Duration(minutes: 20),
      mediaKind: ChannelMediaKind.episode,
      showTitle: 'Even',
      seasonNumber: 1,
      episodeNumber: 1,
    );
    final migrated = _channel(
      items: items,
      mode: PlaybackMode.shuffle,
      transition: ScheduleTransition(
        boundary: anchor.add(const Duration(minutes: 40)),
        legacyCycleItems: [special, items.first],
      ),
    );
    final specialsOff = _channel(
      items: [special, items.first],
      mode: PlaybackMode.block,
      blockSize: 2,
      includeSpecials: false,
    );
    final shuffle = _channel(items: items, mode: PlaybackMode.shuffle);
    final specialsOn = _channel(
      items: [special, regular],
      mode: PlaybackMode.block,
      blockSize: 2,
    );
    for (final (channel, differingMinutes) in [
      for (final mode in PlaybackMode.values)
        (
          _channel(
            items: items,
            mode: mode,
            blockSize: mode == PlaybackMode.block ? 2 : null,
            scheduleVersion: 1,
          ),
          <int>[],
        ),
      (migrated, [10, 45]),
      (specialsOff, [5]),
      (shuffle, [25]),
      (specialsOn, [5, 25]),
    ]) {
      final beforeAnchor = anchor.subtract(const Duration(microseconds: 1));
      var now = beforeAnchor;
      final content = (channel.source as ManualSource).items;
      final schedule = buildChannelSchedule(channel, content);
      final distinguishingInstants = [
        for (final minute in differingMinutes)
          anchor.add(Duration(minutes: minute)),
      ];
      if (distinguishingInstants.isNotEmpty) {
        final v1 = buildSchedule(
          content,
          mode: channel.playbackMode,
          seed: channel.shuffleSeed,
          blockSize: channel.blockSize ?? 3,
        );
        for (final instant in distinguishingInstants) {
          expect(
            programAt(instant, anchor, schedule).item.id,
            isNot(programAt(instant, anchor, v1).item.id),
          );
        }
      }
      await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
      await tester.pumpAndSettle();
      for (final instant in [
        beforeAnchor,
        anchor,
        anchor.add(const Duration(microseconds: 1)),
        ...distinguishingInstants,
      ]) {
        now = instant;
        await tester.pump(const Duration(seconds: 30));
        final expected = programAt(now, channel.anchor, schedule);
        final guideProgram = GuideProgram(
          channelId: 'air-check',
          scheduled: expected,
        );
        expect(guideProgram.isCurrentAt(now), isTrue);
        expect(
          find.byKey(ValueKey('air-check-program-${guideProgram.id}')),
          findsOneWidget,
          reason: '${channel.playbackMode.name} at $now',
        );
        expect(
          find.bySemanticsLabel(
            RegExp(
              '${expected.item.title}.*${_formatted(expected.start)} to ${_formatted(expected.end)}.*current',
            ),
          ),
          findsOneWidget,
        );
      }
    }
  });

  testWidgets('rapid changes keep one active and one latest pending request', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    final verification = AirCheckVerification(
      loadSchedule: controller.loadScheduleFor,
      clock: () => DateTime.utc(2026, 1, 1, 0, 10),
    );
    void update(String id) =>
        verification.update(_channel(items: [_item(id)]), null, 0, null);
    update('one');
    expect(controller.requests, 1);
    update('two');
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    update('three');
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    expect(controller.requests, 1);
    controller.completeNext();
    await tester.pump();
    expect(controller.requests, 2);
    controller.completeNext();
    await tester.pump();
    expect(controller.requests, 2);
    expect(
      verification.result.preview!.channel.source.toJson(),
      ManualSource([_item('three')]).toJson(),
    );
    expect(verification.result.validity, ChannelAirCheckValidity.valid);
    verification.dispose();
  });

  testWidgets('same-key source recovery keeps the newest pending request', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    final verification = AirCheckVerification(
      loadSchedule: controller.loadScheduleFor,
      clock: () => DateTime.utc(2026, 1, 1, 0, 10),
    );
    final channel = _channel(items: [_item('latest')]);
    verification.update(channel, null, 0, null);
    verification.update(channel, null, 0, 'Incomplete source choice');
    verification.update(channel, null, 0, null);
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    expect(controller.requests, 1);
    controller.completeNext();
    await tester.pump();
    expect(controller.requests, 2);
    controller.completeNext();
    await tester.pump();
    expect(
      verification.result.preview!.channel.source.toJson(),
      channel.source.toJson(),
    );
    expect(verification.result.validity, ChannelAirCheckValidity.valid);
    expect(controller.requests, 2);
    verification.dispose();
  });

  testWidgets('content generation, retry, and disposal reject stale results', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    final verification = AirCheckVerification(
      loadSchedule: controller.loadScheduleFor,
      clock: () => DateTime.utc(2026, 1, 1, 0, 10),
    );
    final channel = _channel(items: [_item('one')]);
    verification.update(channel, null, 0, null);
    verification.update(channel, null, 1, null);
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    expect(controller.requests, 1);
    controller.completeNext();
    await tester.pump();
    expect(controller.requests, 2);
    controller.failNext(StateError('synthetic worker failure'));
    await tester.pump();
    expect(verification.result.error, isA<StateError>());
    expect(verification.result.validity, ChannelAirCheckValidity.unknown);
    verification.retry();
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    expect(controller.requests, 3);
    var notifications = 0;
    verification.addListener(() => notifications++);
    verification.dispose();
    controller.completeNext();
    await tester.pump();
    expect(notifications, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'empty, missing, unsupported, stale, and truncated states are explicit',
    (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      final missing = _channel(items: const []);
      await tester.pumpWidget(
        _airCheck(
          controller,
          missing,
          sourceIssue: 'The saved playlist is unavailable. Choose another.',
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('saved playlist is unavailable'),
        findsOneWidget,
      );
      expect(find.text('ON NOW'), findsNothing);

      await tester.pumpWidget(
        _airCheck(
          controller,
          missing,
          sourceIssue: 'This source contains an unsupported filter. Choose a replacement.',
        ),
      );
      await tester.pump();
      expect(find.textContaining('unsupported filter'), findsOneWidget);

      final short = _channel(
        items: [
          const ChannelItem(
            id: 'short',
            title: 'Short',
            duration: Duration(seconds: 1),
          ),
        ],
      );
      await tester.pumpWidget(_airCheck(controller, short));
      await tester.pumpAndSettle();
      expect(find.textContaining('Preview truncated at'), findsOneWidget);
      expect(find.textContaining('last projected program end'), findsOneWidget);
    },
  );

  testWidgets('compact Air Check retains projected semantic entries', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _airCheck(
        controller,
        _channel(items: [_item('one'), _item('two'), _item('three')]),
        compact: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('One'), findsWidgets);
    expect(find.text('Two'), findsWidgets);
    await _revealAirProgram(tester, find.text('Three'));
    expect(find.text('Three'), findsWidgets);
    await _scrollAirStart(tester);
    expect(
      find.bySemanticsLabel(RegExp(r'Channel 4 .*One.*current')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Air Check hides ended retained entries and preserves a future inspection',
    (tester) async {
      var now = DateTime.utc(2026, 1, 1, 0, 10);
      final controller = _AirController();
      addTearDown(controller.dispose);
      final channel = _channel(
        items: [_item('one'), _item('two'), _item('three')],
      );
      final schedule = buildSchedule(
        (channel.source as ManualSource).items,
        mode: channel.playbackMode,
        seed: channel.shuffleSeed,
        blockSize: 3,
      );
      final future = GuideProgram(
        channelId: 'air-check',
        scheduled: programAt(
          DateTime.utc(2026, 1, 1, 3),
          channel.anchor,
          schedule,
        ),
      );

      await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Show next 6 hours'));
      await tester.pump();
      final extension = find.widgetWithText(TextButton, 'Show next 6 hours');
      final link = tester.widget<TextButton>(extension);
      final roles = LineupTheme.of(tester.element(extension));
      expect(link.style!.foregroundColor!.resolve({}), roles.progressFill);
      expect(
        link.style!.foregroundColor!.resolve({WidgetState.hovered}),
        roles.progressFill,
      );
      await tester.tap(find.text('Show next 6 hours'));
      await tester.pump();
      final futureRow = find.byKey(ValueKey('air-check-program-${future.id}'));
      await tester.scrollUntilVisible(
        futureRow,
        230,
        scrollable: find.descendant(
          of: find.byKey(const Key('air-check-schedule-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pump();
      await tester.tap(futureRow);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('air-check-selection')),
          matching: find.text('One'),
        ),
        findsOneWidget,
      );

      now = DateTime.utc(2026, 1, 1, 2, 10);
      await tester.pump(const Duration(seconds: 30));
      expect(
        find.descendant(
          of: find.byKey(const Key('air-check-selection')),
          matching: find.text('One'),
        ),
        findsOneWidget,
      );
      await _revealAirProgram(
        tester,
        find.bySemanticsLabel(RegExp(r'Channel 4 .*One.*upcoming')),
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Channel 4 .*One.*upcoming')),
        findsWidgets,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Channel 4 .*Two.*upcoming')),
        findsWidgets,
      );
    },
    semanticsEnabled: true,
  );

  testWidgets('Air Check falls back to now when an inspection ends', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 1, 1, 0, 10);
    final controller = _AirController();
    addTearDown(controller.dispose);
    final channel = _channel(items: [_item('one'), _item('two')]);
    final schedule = buildSchedule(
      (channel.source as ManualSource).items,
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      blockSize: 3,
    );
    final future = GuideProgram(
      channelId: 'air-check',
      scheduled: programAt(
        DateTime.utc(2026, 1, 1, 1),
        channel.anchor,
        schedule,
      ),
    );

    await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
    await tester.pumpAndSettle();
    await _revealAirProgram(
      tester,
      find.byKey(ValueKey('air-check-program-${future.id}')),
    );
    await tester.tap(find.byKey(ValueKey('air-check-program-${future.id}')));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('One'),
      ),
      findsOneWidget,
    );

    now = DateTime.utc(2026, 1, 1, 1, 40);
    await tester.pump(const Duration(seconds: 30));
    expect(
      find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('Two'),
      ),
      findsNothing,
    );
  });

  testWidgets('Air Check preserves inspection after successful recalculation', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 1, 1, 0, 10);
    final controller = _AirController();
    addTearDown(controller.dispose);
    final channel = _channel(items: [_item('one'), _item('two')]);
    final schedule = buildSchedule(
      (channel.source as ManualSource).items,
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      blockSize: 3,
    );
    final future = GuideProgram(
      channelId: 'air-check',
      scheduled: programAt(
        DateTime.utc(2026, 1, 1, 1),
        channel.anchor,
        schedule,
      ),
    );

    await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
    await tester.pumpAndSettle();
    await _revealAirProgram(
      tester,
      find.byKey(ValueKey('air-check-program-${future.id}')),
    );
    await tester.tap(find.byKey(ValueKey('air-check-program-${future.id}')));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('One'),
      ),
      findsOneWidget,
    );

    controller.generation++;
    await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('One'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('program rows expose selection detail and semantics', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    final channel = _channel(
      items: const [
        ChannelItem(id: 'a', title: 'A', duration: Duration(minutes: 1)),
        ChannelItem(id: 'b', title: 'B', duration: Duration(minutes: 1)),
      ],
    );
    await tester.pumpWidget(_airCheck(controller, channel));
    await tester.pumpAndSettle();
    final firstProgram = find.bySemanticsLabel(
      RegExp(r'Channel 4 .*A.*current'),
    );
    final firstSemantics = tester.getSemantics(firstProgram);
    firstSemantics.owner!.performAction(firstSemantics.id, SemanticsAction.tap);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('A'),
      ),
      findsNothing,
    );
    final nextB = GuideProgram(
      channelId: 'air-check',
      scheduled: programAt(
        DateTime.utc(2026, 1, 1, 0, 11),
        channel.anchor,
        buildSchedule(
          (channel.source as ManualSource).items,
          mode: channel.playbackMode,
          seed: channel.shuffleSeed,
          blockSize: 3,
        ),
      ),
    );
    final nextRow = find.byKey(ValueKey('air-check-program-${nextB.id}'));
    await _revealAirProgram(tester, nextRow);
    final secondProgram = tester.getSemantics(
      find
          .ancestor(
            of: nextRow,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics &&
                  (widget.properties.label?.contains('Channel 4') ?? false),
            ),
          )
          .first,
    );
    secondProgram.owner!.performAction(secondProgram.id, SemanticsAction.tap);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('B'),
      ),
      findsOneWidget,
    );
    final viewport = find.byKey(const Key('air-check-schedule-list'));
    final fadeHeight = 28 * LineupCanvas.scaleOf(tester.element(viewport));
    final footer = find.byKey(const Key('air-check-footer'));
    final savedFooterTop = tester.getTopLeft(footer);
    final backToNow = find.text('Back to now');
    expect(backToNow, findsOneWidget);
    expect(
      tester.getBottomLeft(find.widgetWithText(TextButton, 'Back to now')).dy,
      lessThanOrEqualTo(tester.getBottomLeft(viewport).dy - fadeHeight),
    );
    await tester.tap(backToNow);
    await tester.pumpAndSettle();
    expect(backToNow, findsNothing);
    expect(tester.getTopLeft(footer), savedFooterTop);
    final currentRow = find.ancestor(
      of: find.text('ON NOW'),
      matching: find.byType(LineupNavigationRow),
    );
    expect(
      tester.getBottomLeft(currentRow).dy,
      lessThanOrEqualTo(tester.getBottomLeft(viewport).dy - fadeHeight),
    );
    await _revealAirProgram(tester, nextRow);
    expect(
      find.bySemanticsLabel(RegExp(r'Channel 4 .*B.*upcoming')),
      findsWidgets,
    );
  }, semanticsEnabled: true);

  for (final profile in [
    tvProfile,
    desktopProfile,
    const DeviceProfile(
      host: TargetPlatform.android,
      formFactor: FormFactor.handheld,
    ),
  ]) {
    testWidgets('a held Enter opens the synopsis and leaves it open, '
        '${profile.formFactor.name}', (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      final channel = _channel(
        items: [
          _item('current'),
          ChannelItem(
            id: 'upcoming',
            title: 'Upcoming with synopsis',
            duration: const Duration(minutes: 30),
            summary: List.filled(24, 'A scene from the program.').join(' '),
          ),
        ],
      );
      await tester.pumpWidget(_airCheck(controller, channel, profile: profile));
      await tester.pumpAndSettle();
      final upcoming = find
          .widgetWithText(LineupNavigationRow, 'Upcoming with synopsis')
          .first;
      await _revealAirProgram(tester, upcoming);
      await tester.tap(upcoming);
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Read more'))).requestFocus();
      await tester.pumpAndSettle();
      for (final label in ['Show less', 'Read more']) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        for (var i = 0; i < 3; i++) {
          expect(find.text(label), findsOneWidget);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        expect(find.text(label), findsOneWidget);
      }
    });
  }

  testWidgets('the focused synopsis control clears the fade after toggling', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    final summary = List.filled(
      24,
      'A scene from the upcoming program.',
    ).join(' ');
    final channel = _channel(
      items: [
        _item('current'),
        ChannelItem(
          id: 'upcoming',
          title: 'Upcoming with synopsis',
          duration: const Duration(minutes: 30),
          summary: summary,
        ),
      ],
    );
    await tester.pumpWidget(_airCheck(controller, channel));
    await tester.pumpAndSettle();
    final upcoming = find
        .widgetWithText(LineupNavigationRow, 'Upcoming with synopsis')
        .first;
    await _revealAirProgram(tester, upcoming);
    await tester.tap(upcoming);
    await tester.pumpAndSettle();

    final abbreviated = find.text('Read more');
    final focus = Focus.of(tester.element(abbreviated));
    focus.requestFocus();
    await tester.pumpAndSettle();

    final viewport = find.byKey(const Key('air-check-schedule-list'));
    final fadeHeight = 28 * LineupCanvas.scaleOf(tester.element(viewport));
    void expectClear(String label) {
      final control = find.widgetWithText(TextButton, label);
      expect(Focus.of(tester.element(find.text(label))), same(focus));
      expect(focus.hasPrimaryFocus, isTrue);
      expect(
        tester.getBottomLeft(control).dy,
        lessThanOrEqualTo(tester.getBottomLeft(viewport).dy - fadeHeight + .01),
      );
      expect(
        tester.getTopLeft(control).dy,
        greaterThanOrEqualTo(tester.getTopLeft(viewport).dy - .01),
      );
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expectClear('Show less');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expectClear('Read more');
  });

  testWidgets('time labels show and announce local twelve-hour wall time', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    final start = DateTime.utc(2026, 1, 1, 13);
    final end = start.add(const Duration(minutes: 30));
    final now = start.add(const Duration(minutes: 10));
    final twelveHourStart = _formatted(start);
    final twelveHourEnd = _formatted(end);
    final twentyFourHourStart = _formatted(start, always24: true);
    expect(twelveHourStart, isNot(twentyFourHourStart));
    await tester.pumpWidget(
      _airCheck(
        controller,
        _channel(items: [_item('one'), _item('two')]),
        clock: () => now,
        always24: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(joinTimeLabels(twelveHourStart, twelveHourEnd)),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        RegExp(
          'One, ${RegExp.escape(twelveHourStart)} to '
          '${RegExp.escape(twelveHourEnd)}, current',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text(twentyFourHourStart), findsNothing);
  });

  testWidgets(
    'schedule labels fit with enlarged text and accessibility spacing',
    (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      final start = DateTime(2026, 1, 1, 10);
      final next = start.add(const Duration(minutes: 30));
      final channel = _channel(items: [_item('one'), _item('two')]);

      for (final (scale, letterSpacing, wordSpacing) in [
        (1.0, null, null),
        (1.5, null, null),
        (1.5, 8.0, 14.0),
      ]) {
        await tester.pumpWidget(
          _airCheck(
            controller,
            channel,
            clock: () => start.add(const Duration(minutes: 10)),
            textScale: scale,
            letterSpacing: letterSpacing,
            wordSpacing: wordSpacing,
          ),
        );
        await tester.pumpAndSettle();
        final columnLabels = [find.text('ON NOW'), find.text(_formatted(next))];
        final columnWidths = <double>[];
        for (final label in columnLabels) {
          await _revealAirProgram(tester, label);
          final bounds = tester.getSize(label);
          final paragraph = tester.widget<RichText>(
            find.descendant(of: label, matching: find.byType(RichText)),
          );
          expect(paragraph.maxLines, 1);
          expect(paragraph.softWrap, isFalse);
          expect(paragraph.textScaler.scale(18), 18 * scale);
          final naturalWidth = TextMeasure.size(
            text: paragraph.text.toPlainText(),
            style: paragraph.text.style,
            textDirection: Directionality.of(tester.element(label)),
            textScaler: paragraph.textScaler,
            maxLines: 1,
          ).width;
          expect(bounds.width, greaterThanOrEqualTo(naturalWidth));
          columnWidths.add(bounds.width);
        }
        expect(columnWidths[0], columnWidths[1]);
      }
    },
  );

  testWidgets(
    'a stable projection only reformats time labels when inputs change',
    (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      final start = DateTime(2026, 1, 1, 10);
      var now = start.add(const Duration(seconds: 10));
      final next = start.add(const Duration(minutes: 1));
      final channel = _channel(
        items: const [
          ChannelItem(id: 'one', title: 'One', duration: Duration(minutes: 1)),
          ChannelItem(id: 'two', title: 'Two', duration: Duration(minutes: 1)),
        ],
      );
      final first = _CountingTimeFormatter('A');
      final second = _CountingTimeFormatter('Next');
      Future<void> mount(_CountingTimeFormatter formatter, double scale) async {
        await tester.pumpWidget(
          _airCheck(
            controller,
            channel,
            clock: () => now,
            textScale: scale,
            localizationsDelegates: [_TimeFormatterDelegate(formatter)],
          ),
        );
        await tester.pumpAndSettle();
      }

      ScheduleWindowResult window() => tester
          .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
          .verification
          .result
          .preview!
          .window;

      await mount(first, 1);
      final projection = window();
      expect(projection.programs.length, greaterThan(200));
      final firstLabel = find.text('A ${_formatted(next)}');
      expect(firstLabel, findsOneWidget);
      final before = first.formatCalls;

      await mount(first, 1.1);
      expect(window(), same(projection));
      expect(first.formatCalls - before, lessThan(projection.programs.length));

      now = next.add(const Duration(seconds: 10));
      final preRollover = first.formatCalls;
      await mount(first, 1.1);
      expect(window(), same(projection));
      expect(firstLabel, findsNothing);
      expect(
        first.formatCalls - preRollover,
        lessThan(projection.programs.length),
      );

      await mount(second, 1.1);
      expect(window(), same(projection));
      final later = next.add(const Duration(minutes: 1));
      expect(find.text('Next ${_formatted(later)}'), findsOneWidget);
      expect(find.text('A ${_formatted(later)}'), findsNothing);
    },
  );

  testWidgets('before, at, and after anchor match authoritative boundaries', (
    tester,
  ) async {
    var now = DateTime.utc(2025, 12, 31, 23, 59, 59, 999, 999);
    final controller = _AirController();
    addTearDown(controller.dispose);
    final channel = _channel(items: [_item('one'), _item('two')]);
    final schedule = buildSchedule(
      (channel.source as ManualSource).items,
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      blockSize: 3,
    );
    await tester.pumpWidget(_airCheck(controller, channel, clock: () => now));
    await tester.pumpAndSettle();

    for (final instant in [
      DateTime.utc(2025, 12, 31, 23, 59, 59, 999, 999),
      channel.anchor,
      channel.anchor.add(const Duration(microseconds: 1)),
    ]) {
      now = instant;
      await tester.pump(const Duration(seconds: 30));
      final expected = programAt(now, channel.anchor, schedule);
      expect(
        find.bySemanticsLabel(
          RegExp('Channel 4 .*${expected.item.title}.*current'),
        ),
        findsOneWidget,
      );
      if (instant == channel.anchor) {
        final ended = GuideProgram(
          channelId: 'air-check',
          scheduled: programAt(
            channel.anchor.subtract(const Duration(microseconds: 1)),
            channel.anchor,
            schedule,
          ),
        );
        expect(
          find.byKey(ValueKey('air-check-program-${ended.id}')),
          findsNothing,
        );
      }
    }
    expect(controller.requests, 1);
  });

  testWidgets('stale preview stays visible and only latest data publishes', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    final first = _channel(items: [_item('one')]);
    final second = _channel(items: [_item('two')]);
    final latest = _channel(items: [_item('three')]);
    await tester.pumpWidget(_airCheck(controller, first));
    controller.completeNext();
    await tester.pump();
    expect(find.text('One'), findsWidgets);

    await tester.pumpWidget(_airCheck(controller, second));
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    expect(find.text('Updating…'), findsOneWidget);
    expect(find.text('One'), findsWidgets);
    await tester.pumpWidget(_airCheck(controller, latest));
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    controller.completeNext();
    await tester.pump();
    expect(find.text('Two'), findsNothing);
    controller.completeNext();
    await tester.pump();
    expect(find.text('Three'), findsWidgets);
    expect(controller.requests, 3);
  });

  testWidgets('cycle and program lengths round up once, after summing', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    ChannelItem item(String title) => ChannelItem(
      id: title,
      title: title,
      duration: const Duration(minutes: 29, seconds: 20),
    );
    await tester.pumpWidget(
      _airCheck(
        controller,
        _channel(items: [item('One'), item('Two')]),
        inclusionReason: 'Source',
        clock: () => DateTime.utc(2026),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Ch 4 · 2 playable · 59m cycle · In order'),
      findsOneWidget,
    );
    final upcoming = find.text('Two').first;
    await _revealAirProgram(tester, upcoming);
    await tester.tap(upcoming);
    await tester.pumpAndSettle();
    expect(find.text('30m · Source'), findsOneWidget);
  });

  testWidgets(
    'source and worker errors visibly mark a retained preview stale',
    (tester) async {
      final controller = _AirController(controlled: true);
      addTearDown(controller.dispose);
      final first = _channel(items: [_item('one')]);
      final changed = _channel(items: [_item('two'), _item('three')]);
      await tester.pumpWidget(
        _airCheck(controller, first, inclusionReason: 'Original source'),
      );
      controller.completeNext();
      await tester.pump();

      await tester.pumpWidget(
        _airCheck(
          controller,
          first,
          sourceIssue: 'Choose the missing source value.',
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('air-check-state-note')), findsNothing);
      expect(find.text('One'), findsWidgets);

      await tester.pumpWidget(
        _airCheck(controller, changed, inclusionReason: 'Replacement source'),
      );
      await tester.pump(
        channelAirCheckDebounce + const Duration(milliseconds: 1),
      );
      controller.failNext(StateError('synthetic worker failure'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('air-check-state-note')), findsNothing);
      expect(find.text('One'), findsWidgets);
      expect(
        find.textContaining('Couldn’t verify this schedule preview'),
        findsOneWidget,
      );
      const label = 'Previous schedule · Original source';
      expect(find.text(label), findsOneWidget);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(find.textContaining('Replacement source'), findsNothing);

      await tester.tap(find.text('Retry preview'));
      await tester.pump(
        channelAirCheckDebounce + const Duration(milliseconds: 1),
      );
      controller.completeNext();
      await tester.pumpAndSettle();
      expect(find.text(label), findsNothing);
      expect(find.text('One'), findsNothing);
      expect(find.text('Two'), findsWidgets);
      expect(find.text('Updates as you edit'), findsOneWidget);
      final upcoming = find.text('Three').first;
      await _revealAirProgram(tester, upcoming);
      await tester.tap(upcoming);
      await tester.pumpAndSettle();
      expect(find.text('30m · Replacement source'), findsOneWidget);
    },
  );

  testWidgets(
    'retained schedule keeps its source and dims without offering invalid-source retry',
    (tester) async {
      final controller = _AirController(controlled: true);
      addTearDown(controller.dispose);
      final first = _channel(items: [_item('one')]);
      final next = _channel(items: [_item('two')]);
      await tester.pumpWidget(
        _airCheck(controller, first, inclusionReason: 'Original source'),
      );
      controller.completeNext();
      await tester.pump();
      await tester.pumpWidget(
        _airCheck(
          controller,
          next,
          inclusionReason: 'Replacement source',
          sourceIssue: 'Choose available programming.',
        ),
      );
      await tester.pump();
      const label = 'Previous schedule · Original source';
      expect(find.text(label), findsOneWidget);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      final retainedCount = find.textContaining('1 playable');
      expect(retainedCount, findsOneWidget);
      expect(
        tester.getTopLeft(find.text(label)).dy,
        lessThan(tester.getTopLeft(retainedCount).dy),
      );
      final selectedFacts = find.descendant(
        of: find.byKey(const Key('air-check-selection')),
        matching: find.text('30m · Original source'),
      );
      expect(selectedFacts, findsNothing);
      expect(
        tester
            .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
            .verification
            .result
            .preview!
            .sourceLabel,
        'Original source',
      );
      expect(find.textContaining('Replacement source'), findsNothing);
      expect(
        tester
            .widget<SliverOpacity>(
              find.byKey(const Key('air-check-schedule-content')),
            )
            .opacity,
        .5,
      );
      expect(find.text('Retry preview'), findsNothing);
      final renamed = Channel(
        id: next.id,
        number: 9,
        name: 'Renamed draft',
        source: next.source,
        playbackMode: next.playbackMode,
        anchor: next.anchor,
        shuffleSeed: next.shuffleSeed,
      );
      await tester.pumpWidget(
        _airCheck(
          controller,
          renamed,
          inclusionReason: 'Replacement source',
          sourceIssue: 'Choose available programming.',
        ),
      );
      await tester.pump();
      expect(find.textContaining('Ch 4 · 1 playable'), findsOneWidget);
      expect(find.text(label), findsOneWidget);
      expect(selectedFacts, findsNothing);
      expect(
        tester
            .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
            .verification
            .result
            .preview!
            .sourceLabel,
        'Original source',
      );
      expect(find.textContaining('Replacement source'), findsNothing);
      expect(controller.requests, 1);
    },
  );

  testWidgets('schedule failures render their typed recovery messages', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    final retained = _channel(items: [_item('retained')]);
    final nested = Channel.fromJson({
      ...retained.toJson(),
      'source': MixedSource(
        sources: [
          ManualSource([_item('retained')]),
        ],
      ).toJson(),
    });
    for (final (channel, failure, message) in [
      (
        _channel(items: const []),
        const ScheduleBuildException(ScheduleFailureReason.noContent),
        'no playable programs',
      ),
      (
        retained,
        const ScheduleBuildException(ScheduleFailureReason.unsupportedSource),
        'unsupported filter',
      ),
      (
        retained,
        const ScheduleBuildException(ScheduleFailureReason.noContent),
        'explicitly off air',
      ),
      (
        retained,
        StateError('synthetic worker failure'),
        'Couldn’t verify this schedule preview',
      ),
      (
        nested,
        const ScheduleBuildException(ScheduleFailureReason.noContent),
        'explicitly off air',
      ),
    ]) {
      controller.nextFailure = failure;
      await tester.pumpWidget(_airCheck(controller, channel, key: UniqueKey()));
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
    }
  });

  testWidgets('failure states gate validity except retained manual off-air', (
    tester,
  ) async {
    final controller = _AirController();
    addTearDown(controller.dispose);
    final verification = AirCheckVerification(
      loadSchedule: controller.loadScheduleFor,
      clock: () => DateTime.utc(2026, 1, 1, 0, 10),
    );
    verification.update(_channel(items: const []), null, 0, null);
    await tester.pump();
    expect(verification.result.error, isA<ScheduleBuildException>());
    expect(verification.result.validity, ChannelAirCheckValidity.unknown);
    for (final (id, failure, expected) in [
      (
        'unsupported',
        const ScheduleBuildException(ScheduleFailureReason.unsupportedSource),
        ChannelAirCheckValidity.unknown,
      ),
      (
        'missing',
        const ScheduleBuildException(ScheduleFailureReason.noContent),
        ChannelAirCheckValidity.retainedOffAir,
      ),
      (
        'worker',
        StateError('synthetic worker failure'),
        ChannelAirCheckValidity.unknown,
      ),
    ]) {
      controller.nextFailure = failure;
      verification.update(_channel(items: [_item(id)]), null, 0, null);
      expect(verification.result.validity, ChannelAirCheckValidity.unknown);
      await tester.pump(
        channelAirCheckDebounce + const Duration(milliseconds: 1),
      );
      expect(verification.result.error, same(failure));
      expect(verification.result.validity, expected);
    }
    verification.dispose();
  });

  testWidgets(
    'nested retained manual content permits only no-content off-air',
    (tester) async {
      final controller = _AirController();
      addTearDown(controller.dispose);
      final channel = Channel.fromJson({
        ..._channel(items: [_item('retained')]).toJson(),
        'source': MixedSource(
          sources: [
            ManualSource([_item('retained')]),
          ],
        ).toJson(),
      });
      expect(
        hasNonemptyRetainedManualContent(
          const MixedSource(
            sources: [ManualSource([]), PlaylistSource('live')],
          ),
        ),
        isFalse,
      );
      final verification = AirCheckVerification(
        loadSchedule: controller.loadScheduleFor,
        clock: () => DateTime.utc(2026, 1, 1, 0, 10),
      );
      controller.nextFailure = const ScheduleBuildException(
        ScheduleFailureReason.noContent,
      );
      verification.update(channel, null, 0, null);
      await tester.pump();
      expect(
        verification.result.validity,
        ChannelAirCheckValidity.retainedOffAir,
      );
      controller.nextFailure = StateError('synthetic worker failure');
      verification.retry();
      await tester.pump(
        channelAirCheckDebounce + const Duration(milliseconds: 1),
      );
      expect(verification.result.validity, ChannelAirCheckValidity.unknown);
      expect(verification.result.error, isA<StateError>());
      verification.dispose();
    },
  );

  testWidgets(
    'partially playable mixed source reports every nested retained occurrence',
    (tester) async {
      final controller = _MixedAirController(
        scenario: LineupScenario(availableMedia: [_playableMedia('live')]),
      );
      addTearDown(controller.dispose);
      final channel = Channel.fromJson({
        ..._channel(items: [_item('live')]).toJson(),
        'source': MixedSource(
          sources: [
            ManualSource([_item('live'), _item('missing')]),
            MixedSource(
              sources: [
                ManualSource([_item('missing'), _item('other')]),
              ],
            ),
          ],
        ).toJson(),
      });

      await tester.pumpWidget(_airCheck(controller, channel));
      await tester.pumpAndSettle();

      const explanation =
          '3 unavailable hand-picked items are retained but off air until available or removed.';
      expect(find.text(explanation), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('3 unavailable hand-picked items')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'pending Air Check publishes the latest same-key channel identity',
    (tester) async {
      final controller = _AirController(controlled: true);
      addTearDown(controller.dispose);
      final original = _channel(items: [_item('one'), _item('two')]);
      await tester.pumpWidget(_airCheck(controller, original));
      expect(controller.requests, 1);
      final renamed = Channel.fromJson({
        ...original.toJson(),
        'name': 'Renamed while loading',
        'number': 9,
      });
      await tester.pumpWidget(_airCheck(controller, renamed));
      expect(controller.requests, 1);
      controller.completeNext();
      await tester.pumpAndSettle();
      final preview = tester
          .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
          .verification
          .result
          .preview!;
      expect(preview.channel.anchor, original.anchor);
      expect(preview.channel.shuffleSeed, original.shuffleSeed);
      expect(
        canonicalScheduleIdentity(preview.channel),
        canonicalScheduleIdentity(original),
      );
      expect(
        {
          'latest facts': find.textContaining('Ch 9 ·').evaluate().length,
          'latest program semantics': find
              .bySemanticsLabel(
                RegExp(r'Channel 9 Renamed while loading, .*current'),
              )
              .evaluate()
              .length,
          'old facts': find.textContaining('Ch 4 ·').evaluate().length,
          'schedule loads': controller.requests,
        },
        {
          'latest facts': 1,
          'latest program semantics': 1,
          'old facts': 0,
          'schedule loads': 1,
        },
      );
    },
  );

  testWidgets('on-now warning is exact and ignores identity-only edits', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 1, 1, 0, 10);
    final controller = _AirController();
    addTearDown(controller.dispose);
    final original = _channel(items: [_item('one'), _item('two')]);
    await tester.pumpWidget(
      _airCheck(
        controller,
        original,
        originalChannel: original,
        clock: () => now,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('air-check-on-now-warning')), findsNothing);

    final requestsBeforeRename = controller.requests;
    final renamed = Channel.fromJson({
      ...original.toJson(),
      'name': 'Renamed',
      'number': 9,
    });
    await tester.pumpWidget(
      _airCheck(
        controller,
        renamed,
        originalChannel: original,
        clock: () => now,
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('air-check-on-now-warning')), findsNothing);
    expect(find.textContaining('Ch 9 ·'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Channel 9 Renamed, .*current')),
      findsOneWidget,
    );
    expect(controller.requests, requestsBeforeRename);

    final changed = Channel.fromJson({
      ...original.toJson(),
      'source': ManualSource([_item('two'), _item('one')]).toJson(),
    });
    await tester.pumpWidget(
      _airCheck(
        controller,
        changed,
        originalChannel: original,
        clock: () => now,
      ),
    );
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Saving these programming changes may change what is on now'),
      findsOneWidget,
    );
    final requests = controller.requests;
    now = DateTime.utc(2026, 1, 1, 0, 40);
    await tester.pump(const Duration(seconds: 30));
    expect(
      find.text('Saving these programming changes may change what is on now'),
      findsOneWidget,
    );
    expect(controller.requests, requests);
  });

  testWidgets('retry establishes the original schedule before warning', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    final original = _channel(items: [_item('one'), _item('two')]);
    await tester.pumpWidget(
      _airCheck(controller, original, originalChannel: original),
    );
    controller.failNext(StateError('first load failed'));
    await tester.pump();
    await tester.tap(find.text('Retry preview'));
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    controller.completeNext();
    await tester.pump();
    await tester.pump();

    final changed = Channel.fromJson({
      ...original.toJson(),
      'source': ManualSource([_item('two'), _item('one')]).toJson(),
    });
    await tester.pumpWidget(
      _airCheck(controller, changed, originalChannel: original),
    );
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    controller.completeNext();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    expect(controller.requests, 3);
  });

  testWidgets(
    'baseline comparison failure keeps the draft visible and invalid until retry',
    (tester) async {
      final controller = _AirController(controlled: true);
      addTearDown(controller.dispose);
      var validity = ChannelAirCheckValidity.valid;
      final original = _channel(items: [_item('one'), _item('two')]);
      final changed = Channel.fromJson({
        ...original.toJson(),
        'source': ManualSource([_item('two'), _item('one')]).toJson(),
      });
      await tester.pumpWidget(
        _airCheck(
          controller,
          changed,
          originalChannel: original,
          onValidityChanged: (value) => validity = value,
        ),
      );
      expect(controller.requests, 1);
      controller.failNext(StateError('baseline worker unavailable'));
      await tester.pump();
      expect(controller.requests, 2);
      controller.completeNext();
      await tester.pump();
      await tester.pump();

      await _revealAirProgram(tester, find.text('Two'));
      expect(find.text('Two'), findsWidgets);
      await _scrollAirStart(tester);
      expect(
        find.textContaining('Couldn’t compare this schedule preview'),
        findsOneWidget,
      );
      expect(find.text('Retry comparison'), findsOneWidget);
      expect(find.text('Updating…'), findsNothing);
      expect(find.byKey(const Key('air-check-state-note')), findsNothing);
      expect(find.textContaining('Previous schedule ·'), findsNothing);
      expect(validity, ChannelAirCheckValidity.unknown);
      expect(controller.requests, 2);

      await tester.ensureVisible(find.text('Retry comparison'));
      await tester.tap(find.text('Retry comparison'));
      await tester.pump(
        channelAirCheckDebounce + const Duration(milliseconds: 1),
      );
      expect(controller.requests, 3);
      controller.completeNext();
      await tester.pump();
      expect(controller.requests, 4);
      controller.completeNext();
      await tester.pump();
      await tester.pump();

      expect(
        find.textContaining('Couldn’t compare this schedule preview'),
        findsNothing,
      );
      expect(find.text('Updates as you edit'), findsOneWidget);
      expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
      expect(validity, ChannelAirCheckValidity.valid);
      expect(controller.requests, 4);
    },
  );

  testWidgets('an explicitly off-air original remains repairable', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    var validity = ChannelAirCheckValidity.unknown;
    final original = _channel(items: [_item('missing')]);
    final changed = Channel.fromJson({
      ...original.toJson(),
      'source': ManualSource([_item('replacement')]).toJson(),
    });
    await tester.pumpWidget(
      _airCheck(
        controller,
        changed,
        originalChannel: original,
        onValidityChanged: (value) => validity = value,
      ),
    );
    controller.failNext(
      const ScheduleBuildException(ScheduleFailureReason.noContent),
    );
    await tester.pump();
    controller.completeNext();
    await tester.pump();
    await tester.pump();

    expect(find.text('Replacement'), findsWidgets);
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    expect(
      find.textContaining('Couldn’t compare this schedule preview'),
      findsNothing,
    );
    expect(validity, ChannelAirCheckValidity.valid);
    expect(controller.requests, 2);
  });

  testWidgets('content generation refreshes original before the draft', (
    tester,
  ) async {
    final controller = _AirController(controlled: true);
    addTearDown(controller.dispose);
    final original = _channel(items: [_item('one'), _item('two')]);
    final changed = Channel.fromJson({
      ...original.toJson(),
      'source': ManualSource([_item('two'), _item('one')]).toJson(),
    });
    await tester.pumpWidget(
      _airCheck(controller, original, originalChannel: original),
    );
    controller.completeNext();
    await tester.pump();
    await tester.pump();
    await tester.pumpWidget(
      _airCheck(controller, changed, originalChannel: original),
    );
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    controller.completeNext();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);

    controller.generation++;
    await tester.pumpWidget(
      _airCheck(controller, changed, originalChannel: original),
    );
    await tester.pump(
      channelAirCheckDebounce + const Duration(milliseconds: 1),
    );
    expect(controller.requests, 3);
    controller.completeNext();
    await tester.pump();
    await tester.pump();
    expect(controller.requests, 4);
    controller.completeNext();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    expect(controller.requests, 4);
  });

  testWidgets(
    'long-open rollover uses loaded schedule without live semantics',
    (tester) async {
      var now = DateTime.utc(2026, 1, 1, 0, 10);
      final controller = _AirController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _airCheck(
          controller,
          _channel(items: [_item('one'), _item('two'), _item('three')]),
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      now = DateTime.utc(2026, 1, 1, 8, 40);
      await tester.pump(const Duration(seconds: 30));

      expect(controller.requests, 1);
      expect(
        find.descendant(
          of: find.byKey(const Key('air-check-selection')),
          matching: find.text('Three'),
        ),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.liveRegion == true,
        ),
        findsNothing,
      );
    },
  );

  for (final (surface, profile) in [
    ('desktop', desktopProfile),
    ('wide tablet', _tabletProfile),
    ('TV', tvProfile),
  ]) {
    for (final notices in [false, true]) {
      testWidgets(
        'keys keep the focus in sight in the schedule panel on $surface${notices ? ' below notices' : ''}',
        (tester) async {
          final panel = _PanelKeys(tester, profile);
          addTearDown(panel.controller.dispose);
          await panel.pump();
          if (notices) {
            // Fills the panel, so that the first row starts below it.
            panel.issue = List.filled(
              150,
              'Choose other programming.',
            ).join(' ');
            await panel.pump();
            expect(panel.scroll.pixels, 0);
            expect(panel.firstRow, findsNothing);
          }

          await panel.goTo('Program 20');
          expect(panel.scroll.pixels, greaterThan(400));
          await panel.key(panel.choose);
          panel.expectFocus(panel.link);
          expect(panel.row('Program 20'), findsNothing);

          await panel.key(panel.choose);
          expect(_PanelKeys.backToNow, findsNothing);
          panel.expectFocus(panel.firstRow);

          // On now: there is no way back to offer.
          await panel.key(panel.choose);
          expect(_PanelKeys.backToNow, findsNothing);
          panel.expectFocus(panel.firstRow);

          await panel.goTo('Program 20');
          await panel.key(panel.choose);
          panel.expectFocus(panel.link);
          panel.now = DateTime.utc(2026, 1, 1, 5, 10);
          if (notices) {
            await panel.pump();
          } else {
            await tester.pump(const Duration(seconds: 30));
            await tester.pumpAndSettle();
          }
          expect(_PanelKeys.backToNow, findsNothing);
          panel.expectFocus(panel.firstRow);
          expect(
            find.descendant(
              of: panel.firstRow,
              matching: find.text('Program 20'),
            ),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('without a row the focus goes to Retry preview on $surface', (
      tester,
    ) async {
      final panel = _PanelKeys(tester, profile);
      addTearDown(panel.controller.dispose);
      final boundary = panel.now.add(const Duration(days: 1));
      panel.controller.scheduleOverride = buildSchedule(
        const [
          ChannelItem(
            id: 'long',
            title: 'Long',
            duration: Duration(microseconds: 8640000000000000000),
          ),
        ],
        mode: PlaybackMode.sequential,
        seed: 1,
        transition: ScheduleTransition(
          boundary: boundary,
          legacyCycleItems: (panel.channel.source as ManualSource).items,
        ),
      );
      await panel.pump();
      await panel.goToFirst();
      for (var i = 0; i < 8; i++) {
        await panel.key(LogicalKeyboardKey.arrowDown);
      }
      await panel.key(panel.choose);
      panel.expectFocus(panel.link);
      panel.now = boundary;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.byType(LineupNavigationRow), findsNothing);
      panel.expectFocus(panel.retry);
    });

    testWidgets(
      'without a row or a retry nothing takes the focus on $surface',
      (tester) async {
        final panel = _PanelKeys(tester, profile);
        addTearDown(panel.controller.dispose);
        await panel.pump();
        await panel.goTo('Program 20');
        await panel.key(panel.choose);
        panel.issue = 'Choose available programming.';
        await panel.pump();
        panel.expectFocus(panel.link);
        panel.now = panel.now.add(const Duration(days: 2));
        await panel.pump();
        expect(find.byType(LineupNavigationRow), findsNothing);
        expect(find.text('Choose available programming.'), findsOneWidget);
        expect(find.textContaining('Retry'), findsNothing);
        final focus = FocusManager.instance.primaryFocus!.context;
        expect(
          find.descendant(
            of: _PanelKeys.list,
            matching: find.byElementPredicate((element) => element == focus),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Back to now brings the first row back into the page', (
    tester,
  ) async {
    final panel = _PanelKeys(tester, desktopProfile)
      ..highContrast = true
      ..below = 800;
    addTearDown(panel.controller.dispose);
    await panel.pump();
    await panel.goTo('Program 20');
    await panel.key(panel.choose);
    panel.expectFocus(panel.link);
    final page = Scrollable.of(tester.element(find.byType(ChannelAirCheck)))
        .position;
    page.jumpTo(tester.getRect(panel.link).top);
    await tester.pumpAndSettle();
    await panel.key(panel.choose);
    panel.expectFocus(panel.firstRow);
  });

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets('a ${kind.name} opens a program without moving the focus', (
      tester,
    ) async {
      final panel = _PanelKeys(tester, desktopProfile);
      addTearDown(panel.controller.dispose);
      await panel.pump();
      await panel.goTo('Program 20');
      await tester.tap(panel.row('Program 20'), kind: kind);
      await tester.pumpAndSettle();
      expect(_PanelKeys.backToNow, findsOneWidget);
      expect(panel.focused(panel.link), isFalse);
      await tester.tap(_PanelKeys.backToNow, kind: kind);
      await tester.pumpAndSettle();
      expect(panel.scroll.pixels, 0);
      expect(panel.focused(panel.firstRow), isFalse);
    });

    testWidgets('a ${kind.name} keeps its place when Back to now goes', (
      tester,
    ) async {
      final panel = _PanelKeys(tester, desktopProfile);
      addTearDown(panel.controller.dispose);
      await panel.pump();
      // The link gets the focus from a key, then the pointer takes over.
      await panel.goTo('Program 20');
      await panel.key(panel.choose);
      panel.expectFocus(panel.link);
      final pointer = await tester.createGesture(kind: kind);
      await pointer.down(tester.getTopLeft(_PanelKeys.list));
      await pointer.up();
      panel.scroll.jumpTo(150);
      await tester.pumpAndSettle();
      panel.now = DateTime.utc(2026, 1, 1, 5, 10);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(_PanelKeys.backToNow, findsNothing);
      expect(panel.scroll.pixels, 150);
      expect(panel.focused(panel.firstRow), isFalse);
    });
  }
}

const _tabletProfile = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);

/// The wide schedule panel, used with keys only.
class _PanelKeys {
  _PanelKeys(this.tester, this.profile);

  final WidgetTester tester;
  final DeviceProfile profile;
  final controller = _AirController();
  final channel = _channel(
    items: [
      for (var i = 10; i < 30; i++)
        ChannelItem(
          id: 'program-$i',
          title: 'Program $i',
          summary: 'A scene from the program. ' * 12,
          duration: const Duration(minutes: 30),
        ),
    ],
  );
  DateTime now = DateTime.utc(2026, 1, 1, 0, 10);
  String? issue;
  bool highContrast = false;
  double below = 0;

  static final list = find.byKey(const Key('air-check-schedule-list'));
  static final backToNow = find.text('Back to now');

  LogicalKeyboardKey get choose =>
      profile.isTv ? LogicalKeyboardKey.select : LogicalKeyboardKey.enter;

  ScrollPosition get scroll =>
      tester.widget<CustomScrollView>(list).controller!.position;

  Future<void> pump() async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _airCheck(
        controller,
        channel,
        clock: () => now,
        profile: profile,
        focusScope: true,
        sourceIssue: issue,
        highContrast: highContrast,
        below: below,
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profile.formFactor,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> key(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Finder row(String title) => find.ancestor(
    of: find.descendant(of: list, matching: find.text(title)),
    matching: find.byType(LineupNavigationRow),
  );
  Finder get firstRow => row('ON NOW');

  bool focused(Finder control) =>
      control.evaluate().isNotEmpty &&
      Focus.of(
        tester.element(
          find.descendant(of: control, matching: find.byType(Text)).first,
        ),
      ).hasPrimaryFocus;

  Future<void> goToFirst() async {
    for (var i = 0; i < 20 && !focused(firstRow); i++) {
      await key(LogicalKeyboardKey.tab);
    }
    expect(focused(firstRow), isTrue);
  }

  Future<void> goTo(String title) async {
    await goToFirst();
    for (var i = 0; i < 20 && !focused(row(title)); i++) {
      await key(LogicalKeyboardKey.arrowDown);
    }
    expect(focused(row(title)), isTrue);
  }

  /// [control] has the focus, and all of it can be seen.
  void expectFocus(Finder control) {
    expect(control, findsOneWidget);
    expect(focused(control), isTrue);
    expect(LineupFocusScope.visible(tester.element(control)), isTrue);
    expectWhole(control);
  }

  void expectWhole(Finder control) {
    final box = tester.getRect(control);
    final viewport = tester.getRect(list);
    final fade = highContrast
        ? 0
        : 28 * LineupCanvas.scaleOf(tester.element(list));
    expect(box.top, greaterThanOrEqualTo(viewport.top - .1));
    expect(box.top, greaterThanOrEqualTo(-.1));
    expect(box.bottom, lessThanOrEqualTo(viewport.bottom - fade + .1));
  }

  Finder get link => find.widgetWithText(LineupInlineLink, 'Back to now');
  Finder get retry => find.widgetWithText(LineupInlineLink, 'Retry preview');
}

Future<void> _revealAirProgram(WidgetTester tester, Finder row) async {
  final scrollable = find.descendant(
    of: find.byKey(const Key('air-check-schedule-list')),
    matching: find.byType(Scrollable),
  );
  for (var attempt = 0; row.evaluate().isEmpty && attempt < 30; attempt++) {
    await tester.drag(scrollable, const Offset(0, -120));
    await tester.pump();
  }
  expect(row, findsWidgets);
  await tester.ensureVisible(row.first);
  await tester.pump();
}

Future<void> _scrollAirStart(WidgetTester tester) async {
  tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('air-check-schedule-list')),
          matching: find.byType(Scrollable),
        ),
      )
      .position
      .jumpTo(0);
  await tester.pump();
}

Widget _airCheck(
  _AirController controller,
  Channel channel, {
  Key? key,
  DateTime Function()? clock,
  bool compact = false,
  String? sourceIssue,
  String inclusionReason = 'Hand-picked programming',
  Channel? originalChannel,
  ValueChanged<ChannelAirCheckValidity>? onValidityChanged,
  bool always24 = false,
  double textScale = 1,
  double? letterSpacing,
  double? wordSpacing,
  Iterable<LocalizationsDelegate<dynamic>> localizationsDelegates = const [],
  bool hasUnsavedChanges = true,
  bool isTv = false,
  DeviceProfile? profile,
  bool focusScope = false,
  bool highContrast = false,
  double below = 0,
  ThemeData? theme,
}) => MaterialApp(
  theme: theme,
  localizationsDelegates: localizationsDelegates,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(
          alwaysUse24HourFormat: always24,
          highContrast: highContrast,
          textScaler: TextScaler.linear(textScale),
        )
        .applyTextStyleOverrides(
          lineHeightScaleFactorOverride: null,
          letterSpacingOverride: letterSpacing,
          wordSpacingOverride: wordSpacing,
          paragraphSpacingOverride: null,
        ),
    child: DeviceProfileScope(
      profile: profile ?? profileFor(isTv),
      child: LineupCanvas(
        child: focusScope ? LineupFocusScope(child: child!) : child!,
      ),
    ),
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: EdgeInsets.only(bottom: below),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 520,
          child: _VerificationSurface(
            hasUnsavedChanges: hasUnsavedChanges,
            key: key,
            controller: controller,
            channel: channel,
            originalChannel: originalChannel,
            clock: clock ?? () => DateTime.utc(2026, 1, 1, 0, 10),
            compact: compact,
            inclusionReason: inclusionReason,
            sourceIssue: sourceIssue,
            onValidityChanged: onValidityChanged,
          ),
        ),
      ),
    ),
  ),
);

class _VerificationSurface extends StatefulWidget {
  const _VerificationSurface({
    required this.controller,
    required this.channel,
    required this.clock,
    required this.compact,
    required this.inclusionReason,
    required this.hasUnsavedChanges,
    this.originalChannel,
    this.sourceIssue,
    this.onValidityChanged,
    super.key,
  });
  final _AirController controller;
  final Channel channel;
  final Channel? originalChannel;
  final DateTime Function() clock;
  final bool compact;
  final String inclusionReason;
  final bool hasUnsavedChanges;
  final String? sourceIssue;
  final ValueChanged<ChannelAirCheckValidity>? onValidityChanged;
  @override
  State<_VerificationSurface> createState() => _VerificationSurfaceState();
}

class _VerificationSurfaceState extends State<_VerificationSurface> {
  late final AirCheckVerification verification;
  @override
  void initState() {
    super.initState();
    verification = AirCheckVerification(
      loadSchedule: widget.controller.loadScheduleFor,
      clock: () => widget.clock(),
    );
    verification.addListener(_observed);
    _update();
  }

  void _observed() =>
      widget.onValidityChanged?.call(verification.result.validity);
  void _update() => verification.update(
    widget.channel,
    widget.originalChannel,
    widget.controller.contentGeneration,
    widget.sourceIssue,
    sourceLabel: widget.inclusionReason,
  );
  @override
  void didUpdateWidget(_VerificationSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    verification.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChannelAirCheck(
    hasUnsavedChanges: widget.hasUnsavedChanges,
    controller: widget.controller,
    channel: widget.channel,
    clock: widget.clock,
    compact: widget.compact,
    inclusionReason: widget.inclusionReason,
    sourceIssue: widget.sourceIssue,
    verification: verification,
  );
}

Channel _channel({
  required List<ChannelItem> items,
  PlaybackMode mode = PlaybackMode.sequential,
  int? blockSize,
  int scheduleVersion = currentScheduleVersion,
  bool includeSpecials = true,
  ScheduleTransition? transition,
}) => Channel(
  id: 'channel',
  number: 4,
  name: 'Test channel',
  source: ManualSource(items),
  playbackMode: mode,
  anchor: DateTime.utc(2026),
  shuffleSeed: 17,
  blockSize: blockSize,
  scheduleVersion: scheduleVersion,
  includeSpecials: includeSpecials,
  scheduleTransition: transition,
);

ChannelItem _item(String id) => ChannelItem(
  id: id,
  title: id[0].toUpperCase() + id.substring(1),
  duration: const Duration(minutes: 30),
);

String _formatted(DateTime value, {bool always24 = false}) =>
    const DefaultMaterialLocalizations().formatTimeOfDay(
      TimeOfDay.fromDateTime(value.toLocal()),
      alwaysUse24HourFormat: always24,
    );

class _CountingTimeFormatter extends DefaultMaterialLocalizations {
  _CountingTimeFormatter(this.prefix);

  final String prefix;
  int formatCalls = 0;

  @override
  String formatTimeOfDay(TimeOfDay time, {bool alwaysUse24HourFormat = false}) {
    formatCalls++;
    return '$prefix ${super.formatTimeOfDay(time, alwaysUse24HourFormat: alwaysUse24HourFormat)}';
  }
}

class _TimeFormatterDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _TimeFormatterDelegate(this.formatter);

  final _CountingTimeFormatter formatter;

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture(formatter);

  @override
  bool shouldReload(_TimeFormatterDelegate old) =>
      !identical(old.formatter, formatter);
}

class _AirController extends FixtureController {
  _AirController({super.scenario, this.controlled = false});

  final bool controlled;
  final _pending = <(Completer<ScheduleIndex>, ScheduleIndex)>[];
  int requests = 0;
  int generation = 0;
  Object? nextFailure;
  ScheduleIndex? scheduleOverride;

  @override
  int get contentGeneration => generation;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) {
    requests++;
    if (nextFailure case final error?) {
      nextFailure = null;
      return Future.error(error);
    }
    final source = channel.source as ManualSource;
    if (source.items.isEmpty) {
      return Future.error(
        const ScheduleBuildException(ScheduleFailureReason.noContent),
      );
    }
    final schedule =
        scheduleOverride ?? buildChannelSchedule(channel, source.items);
    if (!controlled) return Future.value(schedule);
    final completer = Completer<ScheduleIndex>();
    _pending.add((completer, schedule));
    return completer.future;
  }

  void completeNext() {
    final request = _pending.removeAt(0);
    request.$1.complete(request.$2);
  }

  void failNext(Object error) {
    _pending.removeAt(0).$1.completeError(error);
  }
}

class _MixedAirController extends _AirController {
  _MixedAirController({super.scenario});
  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      buildChannelSchedule(channel, [_item('live')]);
}

PlexMediaItem _playableMedia(String id) => PlexMediaItem(
  id: id,
  title: 'Live',
  type: 'movie',
  duration: const Duration(minutes: 30),
  libraryId: 'movies',
  parts: [PlexMediaPart(path: '/$id')],
);
