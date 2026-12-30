import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_air_check.dart';
import 'package:lineup_desktop/app/channel_studio_draft.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/channels_view.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/handheld_management.dart';
import 'package:lineup_desktop/ui/handheld_text.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_focus.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/ui_fixture.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);

const _windows = [
  (Size(412, 915), 2.625),
  (Size(360, 800), 3.0),
  (Size(800, 1280), 2.0),
  (Size(600, 960), 2.0),
  (Size(690, 840), 2.6),
  (Size(960, 600), 2.0),
  (Size(1280, 800), 2.0),
];

/// Longer than three lines at every width of the schedule page.
final _longSummary = List.filled(20, 'The first story goes on.').join(' ');

void main() {
  for (final (size, scale, cut) in [
    (const Size(360, 800), 1.0, true),
    (const Size(360, 800), 2.0, true),
    (const Size(690, 840), 1.0, false),
  ]) {
    testWidgets('Read more appears only for a cut text at $size text $scale', (
      tester,
    ) async {
      _window(tester, size, 3);
      await tester.runAsync(loadPinnedTestFonts);
      // More than three lines on the phone, fewer on the foldable.
      final controller = _StudioController(
        scenario: _studioScenario(
          summary: List.filled(12, 'The first story.').join(' '),
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_studio(controller, scale));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('studio-schedule-row'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      RenderParagraph summary() => tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.textContaining('The first story.'),
          matching: find.byType(RichText),
        ),
      );
      expect(summary().didExceedMaxLines, cut);
      expect(summary().overflow, TextOverflow.ellipsis);
      expect(find.text('Read more'), cut ? findsOneWidget : findsNothing);
      if (!cut) return;
      await tester.tap(find.text('Read more'));
      await tester.pumpAndSettle();
      expect(summary().didExceedMaxLines, isFalse);
      expect(find.text('Show less'), findsOneWidget);
    });
  }

  testWidgets('Read more appears when only bold text is cut', (tester) async {
    _window(tester, const Size(412, 915), 2);
    await tester.runAsync(loadPinnedTestFonts);
    const line = 'The first story goes on and on through the whole night';
    final controller = _StudioController(
      scenario: _studioScenario(summary: '$line\n$line\n$line'),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('studio-schedule-row'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    final summary = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.textContaining(line),
        matching: find.byType(RichText),
      ),
    );
    final width = widthOnlyRegularFits(summary, line);
    final page = tester.getSize(find.byKey(const Key('air-check-selection')));
    _window(tester, Size(412 + (width - page.width) * .9, 915), 2);
    await tester.pumpAndSettle();
    expect(find.text('Read more'), findsNothing);
    setBoldText(tester);
    await tester.pumpAndSettle();
    expect(find.text('Read more'), findsOneWidget);
  });

  testWidgets('Library switches end where the fields end', (tester) async {
    _window(tester, const Size(412, 915), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(
      scenario: _studioScenario(
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
        ),
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final watched = find.byKey(const Key('studio-filter-include-watched'));
    await tester.scrollUntilVisible(
      watched,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('studio-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      tester.getTopRight(watched).dx,
      closeTo(
        tester.getTopRight(find.byKey(const Key('studio-library-search'))).dx,
        .5,
      ),
    );
  });

  testWidgets('Stacked actions read Tune in, Save, Duplicate from the left', (
    tester,
  ) async {
    _window(tester, const Size(690, 840), 2.6);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(
      scenario: _studioScenario(generated: true),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, 1, mode: ChannelStudioMode.inspectGenerated),
    );
    await tester.pumpAndSettle();
    List<String> actions() {
      final found =
          [
            for (final label in [
              'Duplicate as custom',
              'Save identity',
              'Tune in',
            ])
              if (find.text(label).evaluate().isNotEmpty)
                (label, tester.getTopLeft(find.text(label))),
          ]..sort(
            (a, b) => a.$2.dy.round() == b.$2.dy.round()
                ? a.$2.dx.compareTo(b.$2.dx)
                : a.$2.dy.compareTo(b.$2.dy),
          );
      return [for (final (label, _) in found) label];
    }

    expect(actions(), ['Tune in', 'Duplicate as custom']);
    await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
    await tester.pumpAndSettle();
    expect(actions(), ['Tune in', 'Save identity', 'Duplicate as custom']);
    expect(
      tester.getTopLeft(find.byKey(const Key('studio-tune'))).dx,
      closeTo(
        tester.getTopLeft(find.byKey(const Key('studio-identity'))).dx,
        1,
      ),
    );
  });

  for (final (size, dpr, text, pinned) in [
    (const Size(360, 800), 3.0, 1.0, true),
    (const Size(360, 800), 3.0, 2.0, false),
    (const Size(800, 360), 3.0, 1.0, false),
  ]) {
    testWidgets(
      'Studio ${pinned ? 'keeps Back and Save above' : 'scrolls the title with'} the form at $size text $text',
      (tester) async {
        _window(tester, size, dpr);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _StudioController(scenario: _studioScenario());
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, text));
        await tester.pumpAndSettle();
        final scroll = find.byKey(const Key('studio-scroll'));
        final name = find.byKey(const Key('studio-name'));
        final editor = tester.state(name);
        final back = find.byTooltip('Back to Channels').hitTestable();
        expect(back, findsOneWidget);
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(of: scroll, matching: find.byType(Scrollable))
                  .first,
            )
            .position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(back, pinned ? findsOneWidget : findsNothing);
        expect(
          find.text('Save changes').hitTestable(),
          pinned ? findsOneWidget : findsNothing,
        );
        if (!pinned) return;
        // The keyboard needs the room; the draft and its editor stay.
        position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.enterText(name, 'Edited');
        tester.view.viewInsets = FakeViewPadding(bottom: 480 * dpr);
        await tester.pumpAndSettle();
        expect(tester.state(name), same(editor));
        expect(tester.getSize(scroll).height * .9, greaterThanOrEqualTo(48));
        expect(
          find.descendant(of: scroll, matching: find.byType(HandheldPageBar)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Library shows one spoken radio for a filtered source', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final semantics = tester.ensureSemantics();
    try {
      final controller = _StudioController(
        scenario: _studioScenario(
          source: const LibrarySource(
            libraryId: 'movies',
            libraryType: PlexLibraryType.movie,
            filters: {
              LibraryFilter.genre: ['Drama'],
            },
          ),
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_studio(controller, 1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Hand-picked'));
      await tester.pumpAndSettle();
      for (final (label, checked) in [
        ('Library', true),
        ('Plex playlist', false),
        ('Hand-picked', false),
      ]) {
        final node = tester.getSemantics(
          find.widgetWithText(RadioListTile<StudioSourceChoice>, label),
        );
        expect(
          node,
          isSemantics(
            label: label,
            isInMutuallyExclusiveGroup: true,
            hasCheckedState: true,
            isChecked: checked,
            hasTapAction: true,
          ),
        );
      }
      expect(
        find.semantics.byPredicate(
          (node) =>
              !node.isMergedIntoParent &&
              node
                  .getSemanticsData()
                  .flagsCollection
                  .isInMutuallyExclusiveGroup,
        ),
        findsExactly(3),
      );
    } finally {
      semantics.dispose();
    }
  });

  for (final (state, summary, message) in [
    ('loading', 'Calculating schedule…', 'Calculating schedule…'),
    ('updating', 'Updating…', 'Updating…'),
    ('off air', 'Off air', 'No retained hand-picked programs'),
    ('issue', 'Select at least one program.', 'Select at least one program.'),
    ('error', 'Couldn’t verify this', 'Retry preview'),
    ('comparison', 'Couldn’t compare this', 'Retry comparison'),
    ('on now', 'Ch 7 · 2 playable', 'Saving these programming changes'),
  ]) {
    testWidgets('The $state schedule is summarized and still opens', (
      tester,
    ) async {
      _window(tester, const Size(412, 915), 2.625);
      await tester.runAsync(loadPinnedTestFonts);
      final semantics = tester.ensureSemantics();
      try {
        final controller = _StudioController(
          scenario: _studioScenario(
            source: switch (state) {
              'issue' => const ManualSource([]),
              'off air' => const ManualSource([
                ChannelItem(
                  id: 'absent',
                  title: 'Absent',
                  duration: Duration(minutes: 30),
                ),
              ]),
              _ => null,
            },
          ),
        );
        addTearDown(controller.dispose);
        final edited = {'updating', 'comparison', 'on now'}.contains(state);
        controller.loader = (channel, build) async {
          final original = channel.playbackMode == PlaybackMode.sequential;
          return switch (state) {
            'loading' => Completer<ScheduleIndex>().future,
            'updating' when !original => Completer<ScheduleIndex>().future,
            'off air' => throw const ScheduleBuildException(
              ScheduleFailureReason.noContent,
            ),
            'error' => throw StateError('Preview'),
            'comparison' when original => throw StateError('Saved'),
            'on now' when !original => buildSchedule(
              (channel.source as ManualSource).items.reversed.toList(),
              mode: PlaybackMode.sequential,
              seed: 1,
            ),
            _ => build(),
          };
        };
        await tester.pumpWidget(_studio(controller, 1));
        await tester.pumpAndSettle();
        if (edited) {
          final order = find.byKey(const Key('studio-playback-order'));
          await tester.ensureVisible(order);
          await tester.pumpAndSettle();
          await tester.tap(order);
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(HandheldChoiceSheet<PlaybackMode>),
              matching: find.text('Shuffle'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
        }
        final row = find.byKey(const Key('studio-schedule-row'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final line = tester.widget<Text>(
          find.descendant(of: row, matching: find.textContaining(summary)),
        );
        expect(line.maxLines, 1);
        expect(line.overflow, TextOverflow.ellipsis);
        expect(
          find.bySemanticsLabel('Schedule preview, ${line.data}'),
          findsOneWidget,
        );
        final warning = find.byKey(const Key('air-check-on-now-warning'));
        expect(warning, state == 'on now' ? findsOneWidget : findsNothing);
        await tester.tap(row);
        await tester.pumpAndSettle();
        final page = find.byKey(const Key('studio-schedule-page'));
        expect(
          find.descendant(of: page, matching: find.textContaining(message)),
          findsWidgets,
        );
        if (state == 'error') {
          // Without a preview there is nothing to compare.
          expect(find.textContaining('Couldn’t compare'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('The schedule heads tomorrow once and gives each start once', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2.625);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(scenario: _studioScenario());
    addTearDown(controller.dispose);
    final now = DateTime(2026, 1, 1, 23, 50);
    await tester.pumpWidget(_studio(controller, 1, clock: () => now));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('studio-schedule-row'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    final current = tester
        .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
        .verification
        .result
        .preview!
        .programs
        .firstWhere((program) => program.isCurrentAt(now));
    expect(
      find.byKey(ValueKey('air-check-program-${current.id}')),
      findsNothing,
    );
    final entry = find.byWidgetPredicate(
      (w) => '${w.key}'.contains('air-check-program-'),
    );
    expect(
      tester
          .widgetList<Text>(
            find.descendant(of: entry.first, matching: find.byType(Text)),
          )
          .length,
      2,
    );
    final heading = find.text('Tomorrow');
    await tester.scrollUntilVisible(
      heading,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('studio-schedule-page')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(heading, findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(of: heading, matching: find.byType(Column)).first,
        matching: find.textContaining(RegExp(r'^12:\d\d AM$')),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'Later programs, rollover and the horizon follow Studio into its wide column',
    (tester) async {
      _window(tester, const Size(360, 800), 3);
      await tester.runAsync(loadPinnedTestFonts);
      final controller = _StudioController(
        scenario: _studioScenario(summary: _longSummary),
      );
      addTearDown(controller.dispose);
      var now = DateTime.utc(2026);
      await tester.pumpWidget(_studio(controller, 1, clock: () => now));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('studio-schedule-row'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(
            find.byKey(const Key('studio-schedule-page')),
          )
          .controller!;
      final selection = find.byKey(const Key('air-check-selection'));
      Finder selected(String title) =>
          find.descendant(of: selection, matching: find.text(title));
      expect(selected('First program'), findsOneWidget);
      final more = find.ancestor(
        of: find.text('Read more'),
        matching: find.byType(TextButton),
      );
      expect(
        tester.getTopLeft(find.text('Read more')).dx,
        closeTo(tester.getTopLeft(selection).dx, .6),
      );
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(selected('Show less'), findsOneWidget);
      await tester.tap(find.text('Show less'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.textContaining('ON NOW')).style!.fontSize,
        13.5,
      );
      final later = find.byType(LineupNavigationRow).first;
      expect(
        find.descendant(of: later, matching: find.text('Second program')),
        findsOneWidget,
      );
      await tester.tap(later);
      await tester.pumpAndSettle();
      expect(selected('Second program'), findsOneWidget);
      await tester.tap(find.text('Back to now'));
      await tester.pumpAndSettle();
      expect(selected('First program'), findsOneWidget);
      now = now.add(const Duration(minutes: 31));
      // Before the next tick, any rebuild already shows what is on now.
      await tester.tap(find.text('Read more'));
      await tester.pump();
      expect(selected('Second program'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(selected('Second program'), findsOneWidget);
      await tester.tap(later);
      await tester.pumpAndSettle();
      expect(selected('First program'), findsOneWidget);
      final extend = find.text('Show next 6 hours');
      for (final hours in [12, 18, 24]) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.ensureVisible(extend);
        await tester.pumpAndSettle();
        await tester.tap(extend);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
              .verification
              .futureHours,
          hours,
        );
      }
      expect(extend, findsNothing);
      tester.view.physicalSize = const Size(1280, 800) * 3;
      await tester.pumpAndSettle();
      expect(selected('First program'), findsOneWidget);
      expect(find.text('Back to now'), findsOneWidget);
      expect(extend, findsNothing);
      tester.view.physicalSize = const Size(360, 800) * 3;
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
    },
  );

  for (final deleted in [true, false]) {
    testWidgets(
      'An outside ${deleted ? 'deletion' : 'edit'} returns to the retained draft',
      (tester) async {
        _window(tester, const Size(360, 800), 3);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _StudioController(scenario: _studioScenario());
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, 2));
        await tester.pumpAndSettle();
        final name = find.byKey(const Key('studio-name'));
        await tester.enterText(name, 'My draft');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('studio-schedule-row'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        final original = controller.channels.single;
        controller.replace([original.copyWith()]);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('studio-schedule-page')), findsOneWidget);
        controller.replace([
          if (!deleted) original.copyWith(name: 'Their edit'),
        ]);
        await tester.pumpAndSettle();
        expect(
          find.text(
            deleted
                ? 'This channel was deleted'
                : 'Another edit was saved first',
          ),
          findsOneWidget,
        );
        expect(tester.widget<TextFormField>(name).controller!.text, 'My draft');
        expect(find.text('Save changes'), findsNothing);
        // The draft's schedule stays readable before a version is chosen, also
        // while a scan keeps the controller busy.
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        controller.replace([...controller.channels]);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('studio-schedule-page')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('studio-schedule-page')), findsNothing);
        if (!deleted) {
          expect(
            tester.widget<Text>(find.text('SAVED NOW')).style!.fontSize,
            13.5,
          );
          expect(
            tester.getBottomLeft(find.text('SAVED NOW')).dy,
            lessThanOrEqualTo(
              tester.getTopLeft(find.text('Their edit', findRichText: true)).dy,
            ),
          );
        }
        expect(
          controller.channels,
          isA<List<Channel>>().having(
            (c) => c.length,
            'length',
            deleted ? 0 : 1,
          ),
        );
      },
    );
  }

  for (final deleted in [true, false]) {
    testWidgets(
      'A second outside ${deleted ? 'change that deletes the channel' : 'edit'} returns to recovery again',
      (tester) async {
        _window(tester, const Size(412, 915), 2.625);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _StudioController(scenario: _studioScenario());
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, 1));
        await tester.pumpAndSettle();
        final name = find.byKey(const Key('studio-name'));
        await tester.enterText(name, 'My draft');
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('studio-schedule-row'));
        final page = find.byKey(const Key('studio-schedule-page'));
        final original = controller.channels.single;
        Future<void> save(String? name) async {
          controller.replace([if (name != null) original.copyWith(name: name)]);
          await tester.pumpAndSettle();
        }

        Future<void> open() async {
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(page, findsOneWidget);
        }

        await open();
        await save('Their edit');
        expect(page, findsNothing);

        // Changed again while recovery itself is on screen. Reading the
        // schedule afterwards isn't interrupted for that change.
        await save('Their next edit');
        await open();
        await save('Their next edit');
        expect(page, findsOneWidget);

        await save(deleted ? null : 'Their last edit');
        expect(page, findsNothing);
        expect(tester.widget<TextFormField>(name).controller!.text, 'My draft');
        expect(
          find.text(
            deleted
                ? 'This channel was deleted'
                : 'Another edit was saved first',
          ),
          findsOneWidget,
        );
        await open();
        await save(deleted ? null : 'Their last edit');
        expect(page, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        if (deleted) {
          // Restored as it was: the page must not go on saying it is gone.
          await open();
          await save(original.name);
          expect(page, findsNothing);
          expect(find.text('This channel was deleted'), findsNothing);
          expect(find.text('Another edit was saved first'), findsOneWidget);
          return;
        }
        expect(
          find.text('Their last edit', findRichText: true),
          findsOneWidget,
        );
        final use = find.text('Use saved version…');
        await tester.ensureVisible(use);
        await tester.pumpAndSettle();
        await tester.tap(use);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use saved version'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(name).controller!.text,
          'Their last edit',
        );
        expect(find.text('Another edit was saved first'), findsNothing);
        // The next edit is compared with the version now loaded.
        await open();
        await save('Their last edit');
        expect(page, findsOneWidget);
        await save('Their edit');
        expect(page, findsNothing);
      },
    );
  }

  for (final cut in [true, false]) {
    testWidgets(
      'The schedule page works from the keyboard alone${cut ? '' : ' without Read more'}',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          _window(tester, const Size(412, 915), 2.625);
          await tester.runAsync(loadPinnedTestFonts);
          final controller = _StudioController(
            scenario: cut
                ? _studioScenario(summary: _longSummary)
                : _studioScenario(),
          );
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            UiFixture(
              controller: controller,
              profile: _handheld,
              // Only the first program has a synopsis.
              guideClock: () => DateTime.utc(2026),
            ).build(),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Channels'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('channel-row-studio-channel')),
          );
          await tester.pumpAndSettle();
          final row = find.byKey(const Key('studio-schedule-row'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          final page = find.byKey(const Key('studio-schedule-page'));
          // Taken from inside the button: its own node, not the page's.
          FocusNode node(Finder content) => Focus.of(tester.element(content));
          Future<void> press(LogicalKeyboardKey key) async {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }

          Future<void> open() async {
            // The tab stays in the route's focus history, as after Enter on it.
            tester
                .widget<TextButton>(
                  find.descendant(of: row, matching: find.byType(TextButton)),
                )
                .focusNode!
                .requestFocus();
            await tester.pumpAndSettle();
            await press(LogicalKeyboardKey.enter);
            expect(page, findsOneWidget);
          }

          node(
            find.descendant(
              of: find.byKey(const ValueKey('handheld-tab-channels')),
              matching: find.byType(Text),
            ),
          ).requestFocus();
          await tester.pumpAndSettle();
          await open();
          await press(LogicalKeyboardKey.escape);
          expect(page, findsNothing);
          expect(row, findsOneWidget);

          bool focused(Finder content) => node(content).hasPrimaryFocus;
          final back = find.descendant(
            of: page,
            matching: find.byIcon(Icons.arrow_back),
          );
          final next = cut
              ? find.text('Read more')
              : find
                    .descendant(
                      of: find
                          .descendant(
                            of: page,
                            matching: find.byType(LineupNavigationRow),
                          )
                          .first,
                      matching: find.byType(Text),
                    )
                    .first;
          await open();
          await press(LogicalKeyboardKey.tab);
          expect(focused(back), isTrue);
          await press(LogicalKeyboardKey.tab);
          expect(focused(next), isTrue);
          expect(find.text('Read more'), cut ? findsOneWidget : findsNothing);
          await press(LogicalKeyboardKey.escape);
          await open();
          await press(LogicalKeyboardKey.arrowDown);
          expect(focused(back), isTrue);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  for (final (title, cut) in [
    ('First program', true),
    ('Second program', false),
  ]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'Enter far down the schedule moves focus with the page${cut ? '' : ' without Read more'} at text $textScale',
        (tester) async {
          // Too short for the details at large text.
          _window(tester, Size(412, textScale > 1 ? 480 : 915), 2.625);
          await tester.runAsync(loadPinnedTestFonts);
          final controller = _StudioController(
            scenario: _studioScenario(summary: _longSummary),
          );
          addTearDown(controller.dispose);
          await tester.pumpWidget(_studio(controller, textScale));
          await tester.pumpAndSettle();
          final row = await _focusLaterProgram(tester, title);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(row.hasFocus, isFalse);
          expect(find.text('Read more'), cut ? findsOneWidget : findsNothing);
          final now = find.text('Back to now');
          expect(Focus.of(tester.element(now)).hasPrimaryFocus, isTrue);
          expect(LineupFocusScope.visible(tester.element(now)), isTrue);
          expectHandheldTarget(tester, now);
          final scroll = tester.widget<CustomScrollView>(
            find.byKey(const Key('studio-schedule-page')),
          );
          if (cut) {
            expect(scroll.controller!.offset > 0, textScale > 1);
          }

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(now, findsNothing);
          expect(find.textContaining('ON NOW'), findsOneWidget);
          final page = find.byKey(const Key('studio-schedule-page'));
          final back = find.descendant(
            of: page,
            matching: find.byIcon(Icons.arrow_back),
          );
          expect(Focus.of(tester.element(back)).hasPrimaryFocus, isTrue);
          expectHandheldTarget(tester, back);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(page, findsNothing);
        },
      );
    }
  }

  testWidgets('Tapping a later program shows no focus and leaves none behind', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2.625);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(scenario: _studioScenario());
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final focused = await _focusLaterProgram(tester, 'Second program');
    final page = find.byKey(const Key('studio-schedule-page'));
    final scroll = tester.widget<CustomScrollView>(page).controller!;
    final offset = scroll.offset;
    final other = find.descendant(
      of: page,
      matching: find.text('First program'),
    );
    final now = find.text('Back to now');
    bool ring() => LineupFocusScope.visible(tester.element(page));

    // Nothing on the page has focus, so a tap must not give it to anything.
    focused.unfocus();
    await tester.pumpAndSettle();
    final before = FocusManager.instance.primaryFocus;
    await tester.tap(other.last);
    await tester.pumpAndSettle();
    expect(now, findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(before));
    expect(ring(), isFalse);
    await tester.tap(now);
    await tester.pumpAndSettle();
    expect(now, findsNothing);
    expect(FocusManager.instance.primaryFocus, same(before));
    expect(ring(), isFalse);

    // A row focused earlier would stay focused out of sight.
    scroll.jumpTo(offset);
    await tester.pumpAndSettle();
    Focus.of(
      tester.element(
        find.descendant(of: page, matching: find.text('Second program')).last,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.tap(other.last);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(now)).hasPrimaryFocus, isTrue);
    expect(ring(), isFalse);
  });

  for (final textScale in [1.0, 2.0]) {
    for (final input in ['keyboard', 'touch', 'keyboard, then touch']) {
      testWidgets(
        'A program that comes on while open leaves focus in sight, $input at text $textScale',
        (tester) async {
          _window(tester, const Size(412, 480), 2.625);
          await tester.runAsync(loadPinnedTestFonts);
          final controller = _StudioController(
            scenario: _studioScenario(summary: _longSummary),
          );
          addTearDown(controller.dispose);
          var now = DateTime.utc(2026);
          await tester.pumpWidget(
            _studio(controller, textScale, clock: () => now),
          );
          await tester.pumpAndSettle();
          final row = find.byKey(const Key('studio-schedule-row'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row);
          await tester.pumpAndSettle();
          final page = find.byKey(const Key('studio-schedule-page'));
          final scroll = tester.widget<CustomScrollView>(page).controller!;
          // The next First program, 75 minutes from now.
          final later = find.descendant(
            of: find.byType(LineupNavigationRow),
            matching: find.text('First program'),
          );
          while (later.evaluate().isEmpty) {
            scroll.jumpTo(scroll.offset + 50);
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(later.first);
          await tester.pumpAndSettle();
          if (input == 'touch') {
            await tester.tap(later.first);
          } else {
            Focus.of(tester.element(later.first)).requestFocus();
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          }
          await tester.pumpAndSettle();
          final link = find.text('Back to now');
          expect(
            Focus.of(tester.element(link)).hasPrimaryFocus,
            input != 'touch',
          );
          if (input != 'keyboard') {
            await tester.drag(page, const Offset(0, -60));
            await tester.pumpAndSettle();
          }
          final offset = scroll.offset;
          final before = FocusManager.instance.primaryFocus;

          now = now.add(const Duration(minutes: 76));
          await tester.pump(const Duration(seconds: 30));
          await tester.pumpAndSettle();
          expect(link, findsNothing);
          expect(find.textContaining('ON NOW'), findsOneWidget);
          final ring = LineupFocusScope.visible(tester.element(page));
          final back = find.descendant(
            of: page,
            matching: find.byIcon(Icons.arrow_back),
          );
          if (input == 'keyboard') {
            expect(ring, isTrue);
            expect(Focus.of(tester.element(back)).hasPrimaryFocus, isTrue);
            expectHandheldTarget(tester, back);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(page, findsNothing);
            return;
          }
          // Nothing moves under the finger, and no control out of sight waits
          // for the next key.
          expect(ring, isFalse);
          expect(offset, greaterThan(0));
          expect(scroll.offset, offset);
          if (input == 'touch') {
            expect(FocusManager.instance.primaryFocus, same(before));
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(page, findsOneWidget);
          expect(find.textContaining('ON NOW'), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(page, findsNothing);
        },
      );
    }
  }

  testWidgets('Schedule text lines up with the page edge', (tester) async {
    _window(tester, const Size(412, 915), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(scenario: _studioScenario());
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('studio-schedule-row'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    double left(Finder finder) => tester.getTopLeft(finder.first).dx;
    final edge = left(find.byKey(const Key('studio-name')));
    expect(
      left(find.text('Schedule preview', findRichText: true)),
      closeTo(edge, .6),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    final selection = find.byKey(const Key('air-check-selection'));
    expect(left(selection), closeTo(edge, .6));
    final program = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('air-check-program-'),
    );
    expect(
      left(find.descendant(of: program.first, matching: find.byType(Text))),
      closeTo(edge, .6),
    );
    final extend = find.text('Show next 6 hours');
    await tester.scrollUntilVisible(
      extend,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('studio-schedule-page')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(left(extend), closeTo(edge, .6));
  });

  testWidgets('Studio opens a single schedule without resolving or reloading', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2.625);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(scenario: _studioScenario());
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('studio-schedule-row'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(RegExp('Schedule preview, Ch 7 · 2 playable')),
      findsOneWidget,
    );
    final draft = tester.state(find.byKey(const Key('studio-name')));
    final verification = tester
        .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
        .verification;
    final window = verification.result.projectedWindow;
    final before = (controller.loads, controller.inventoryReads);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studio-name')), findsNothing);
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(
      tester.widget<ChannelAirCheck>(find.byType(ChannelAirCheck)).verification,
      same(verification),
    );
    await tester.tap(find.byTooltip('Back to Studio'));
    await tester.pumpAndSettle();
    expect(tester.state(find.byKey(const Key('studio-name'))), same(draft));
    expect(verification.result.projectedWindow, same(window));
    expect((controller.loads, controller.inventoryReads), before);
    expect(tester.widget<LineupNavigationRow>(row).focusNode!.hasFocus, isTrue);
  });

  for (final deleted in [true, false]) {
    testWidgets(
      'Opening the schedule resolves nothing after a second outside ${deleted ? 'deletion' : 'edit'} during recovery',
      (tester) async {
        _window(tester, const Size(412, 915), 2.625);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _StudioController(scenario: _studioScenario());
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, 1));
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('studio-schedule-row'));
        final page = find.byKey(const Key('studio-schedule-page'));
        final original = controller.channels.single;
        Future<void> open() async {
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(page, findsOneWidget);
        }

        await open();
        controller.replace([original.copyWith(name: 'Their edit')]);
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(
          Focus.of(tester.element(find.text('Use saved version…')))
              .hasPrimaryFocus,
          isTrue,
        );

        controller.replace([
          if (!deleted) original.copyWith(name: 'Their next edit'),
        ]);
        await tester.pumpAndSettle();
        final heading = find.text(
          deleted ? 'This channel was deleted' : 'Another edit was saved first',
        );
        final savedName = find.text('Their next edit', findRichText: true);
        final action = find.text(
          deleted ? 'Save as new custom channel' : 'Use saved version…',
        );
        final followed =
            heading.evaluate().isNotEmpty &&
            savedName.evaluate().length == (deleted ? 0 : 1);
        final keptFocus =
            action.evaluate().isNotEmpty &&
            Focus.of(tester.element(action)).hasPrimaryFocus;

        final before = (controller.loads, controller.inventoryReads);
        await open();
        await tester.tap(find.byTooltip('Back to Studio'));
        await tester.pumpAndSettle();
        await open();
        expect((controller.loads, controller.inventoryReads), before);
        // Recovery itself had followed the change, and kept its focus.
        expect(followed, isTrue);
        expect(keptFocus, isTrue);
      },
    );
  }

  for (final width in [320.0, 360.0, 412.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('The schedule summary keeps its facts whole at $width text '
          '$scale', (tester) async {
        _window(tester, Size(width, 915), 2);
        await tester.runAsync(loadPinnedTestFonts);
        PlexMediaItem episode(int index) => PlexMediaItem(
          id: 'episode-$index',
          title: 'Episode $index',
          type: 'episode',
          grandparentTitle: 'Show',
          seasonNumber: 1,
          episodeNumber: index,
          libraryId: 'shows',
          duration: const Duration(minutes: 47),
          parts: [PlexMediaPart(path: '/episode-$index')],
        );
        final media = [for (var i = 1; i <= 12; i++) episode(i)];
        final controller = _StudioController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              Channel(
                id: 'studio-channel',
                number: 107,
                name: 'Marathons',
                source: ManualSource([...media.map(channelItemFor)]),
                playbackMode: PlaybackMode.block,
                blockSize: 3,
                anchor: DateTime.utc(2026),
                shuffleSeed: 7,
              ),
            ],
            availableMedia: media,
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, scale));
        await tester.pumpAndSettle();

        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byKey(const Key('studio-schedule-row')),
            matching: find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().startsWith('Ch'),
            ),
          ),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        final drawn = paragraph.text.toPlainText();
        int lines(String words) {
          final pattern = words
              .split('')
              .map((c) => c == ' ' ? '[ \u00a0]' : RegExp.escape(c))
              .join('\u2060*');
          final match = RegExp(pattern).firstMatch(drawn)!;
          return paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: match.start, extentOffset: match.end),
              )
              .map((box) => box.top.round())
              .toSet()
              .length;
        }

        double wide(String text) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: paragraph.text.style),
            textDirection: TextDirection.ltr,
            textScaler: paragraph.textScaler,
          )..layout();
          addTearDown(painter.dispose);
          return painter.width;
        }

        const facts = [
          'Ch 107',
          '12 playable',
          '9h 24m cycle',
          'Mini-marathons of 3',
        ];
        final room = paragraph.constraints.maxWidth;
        for (final fact in facts) {
          // One that nearly fills the line may go either way.
          if (wide(fact) < room * .98) expect(lines(fact), 1, reason: fact);
        }
        if (wide(facts.join(' · ')) < room * .98) {
          expect(lines(facts.join(' · ')), 1);
        }
        for (final word in ['Mini-marathons', 'playable', 'cycle']) {
          expect(lines(word), 1, reason: word);
        }
        expect(
          find.bySemanticsLabel('Schedule preview, ${facts.join(' · ')}'),
          findsOneWidget,
        );
      });
    }
  }

  testWidgets('Source radios replace a mix and Keep the mix restores it', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(
      scenario: _studioScenario(mixed: true),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final rows = find.byWidgetPredicate((w) => w is HandheldRadioRow<Object?>);
    final studio = tester.state<ChannelStudioViewState>(
      find.byType(ChannelStudioView),
    );
    int selected() => tester
        .widgetList<HandheldRadioRow<Object?>>(rows)
        .where((w) => w.selected)
        .length;
    Future<void> press(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    for (var round = 0; round < 2; round++) {
      expect(rows, findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('studio-mix-summary')),
          matching: find.byType(FactsText),
        ),
        findsNWidgets(2),
      );
      expectHandheldTarget(
        tester,
        find
            .ancestor(
              of: find.text('Replace source'),
              matching: find.byType(LineupTouchTarget),
            )
            .first,
        touch: true,
      );
      await press(find.text('Replace source'));
      expect(rows, findsNWidgets(3));
      expect(tester.getSize(rows.first).height, greaterThanOrEqualTo(64));
      expect((selected(), studio.dirty), (0, false));
      await press(rows.last);
      expect((selected(), studio.dirty), (1, true));
      await press(find.text('Keep the mix'));
      expect(studio.dirty, isFalse);
    }
  });

  testWidgets('Replace source finds the choices a wider tablet shows', (
    tester,
  ) async {
    const portrait = Size(800, 1280);
    _window(tester, portrait, 2);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(
      scenario: _studioScenario(mixed: true),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final rows = find.byWidgetPredicate((w) => w is HandheldRadioRow<Object?>);
    Future<void> press(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    void expectFocusOnLibrary() {
      final choices = find.byKey(const Key('studio-source-choices'));
      final focus = FocusManager.instance.primaryFocus!.context!;
      expect(
        find.descendant(
          of: choices,
          matching: find.byElementPredicate((e) => identical(e, focus)),
        ),
        findsOneWidget,
      );
    }

    for (final stacked in [true, false, true]) {
      tester.view.physicalSize = (stacked ? portrait : portrait.flipped) * 2;
      await tester.pumpAndSettle();
      await press('Replace source');
      expect(rows, stacked ? findsNWidgets(3) : findsNothing);
      expectFocusOnLibrary();
      await press('Keep the mix');
    }
  });

  testWidgets('a generated mix shows its sources read-only', (tester) async {
    _window(tester, const Size(360, 800), 3);
    final controller = _StudioController(
      scenario: _studioScenario(mixed: true, generated: true),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, 1, mode: ChannelStudioMode.inspectGenerated),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studio-mix-summary')), findsOneWidget);
    expect(find.text('Replace source'), findsNothing);
  });

  for (final (size, dpr) in _windows) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      testWidgets(
        'Studio handheld layout ${size.width}×${size.height} @$dpr text $textScale',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          try {
            _window(tester, size, dpr);
            await tester.runAsync(loadPinnedTestFonts);
            final controller = _StudioController(scenario: _studioScenario());
            addTearDown(controller.dispose);
            await tester.pumpWidget(_studio(controller, textScale));
            await tester.pumpAndSettle();

            final stacked = size.width != 1280 || textScale == 2;
            expect(
              find.byType(HandheldPageBar),
              stacked ? findsOneWidget : findsNothing,
            );
            expect(find.textContaining('Alt+Up/Down reorders'), findsNothing);
            expect(tester.takeException(), isNull);

            await _reachable(
              tester,
              find
                  .ancestor(
                    of: find.byKey(const Key('studio-tune')),
                    matching: find.byType(LineupTouchTarget),
                  )
                  .last,
              touch: true,
            );
            await _reachable(
              tester,
              find
                  .ancestor(
                    of: find.widgetWithText(FilledButton, 'Save changes'),
                    matching: find.byType(LineupTouchTarget),
                  )
                  .last,
              touch: true,
            );

            if (stacked) {
              expect(find.text('Back to Channels'), findsNothing);
              final back = find.byTooltip('Back to Channels').last;
              expect(back, findsOneWidget);
              expect(find.text('Edit custom channel · Saved'), findsOneWidget);
              _checkWords(tester);

              final identity = find.byKey(const Key('studio-identity'));
              expect(identity, findsOneWidget);
              expect(
                tester.getTopLeft(find.byKey(const Key('studio-tune'))).dx,
                closeTo(tester.getTopLeft(identity).dx, 1),
              );
              final identityStacks =
                  tester.getSize(identity).width / textScale < 420;
              final nameLabel = find.text('Channel name');
              final numberLabel = find.text('Number');
              expect(nameLabel, findsOneWidget);
              expect(numberLabel, findsOneWidget);
              final numberTop = tester.getTopLeft(numberLabel).dy;
              final nameBottom = tester.getBottomLeft(nameLabel).dy;
              expect(
                numberTop,
                identityStacks
                    ? greaterThan(nameBottom)
                    : lessThanOrEqualTo(nameBottom),
              );

              expect(tester.takeException(), isNull);
            }

            await tester.ensureVisible(find.textContaining('Channel programs'));
            expect(find.text('Move to…'), findsWidgets);
            await _reachable(
              tester,
              find
                  .ancestor(
                    of: find.text('Move to…').last,
                    matching: find.byType(LineupTouchTarget),
                  )
                  .last,
              touch: true,
              scrollStudio: true,
            );
            await _reachable(
              tester,
              find
                  .ancestor(
                    of: find.byTooltip('Remove from channel').last,
                    matching: find.byType(LineupTouchTarget),
                  )
                  .last,
              touch: true,
              scrollStudio: true,
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  }

  for (final (size, dpr) in [_windows[1], _windows.last]) {
    testWidgets('Studio choice sheets edit each source at ${size.width}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        _window(tester, size, dpr);
        await tester.runAsync(loadPinnedTestFonts);
        final movies = _studioScenario();
        final episode = PlexMediaItem(
          id: 'episode',
          title: 'Pilot',
          type: 'episode',
          libraryId: 'shows',
          grandparentTitle: 'Drama',
          duration: const Duration(minutes: 22),
          parts: [PlexMediaPart(path: '/episode')],
        );
        final controller = _StudioController(
          scenario: LineupScenario(
            libraries: const [
              PlexLibrary(
                id: 'movies',
                title: 'Movies',
                type: PlexLibraryType.movie,
              ),
              PlexLibrary(
                id: 'shows',
                title: 'Shows',
                type: PlexLibraryType.show,
              ),
            ],
            libraryScanStatus: LibraryScanStatus.complete,
            selectedLibraryIds: const {'shows', 'movies'},
            availableMedia: [...movies.availableMedia!, episode],
            availablePlaylists: [
              PlexPlaylist(
                id: 'films',
                title: 'Films',
                items: movies.availableMedia!,
              ),
              PlexPlaylist(id: 'p', title: 'Weekend', items: [episode]),
            ],
          ).withDefaults(movies),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, 1));
        await tester.pumpAndSettle();
        Future<void> tap(Finder target, {bool touch = false}) async {
          await expectHandheldReachable(tester, target, touch: touch);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        Future<void> pick<T>(String key, String label, T value) async {
          final field = find.byKey(Key(key));
          expect(tester.widget(field), isA<HandheldSelectField<T>>());
          await tap(field, touch: true);
          final sheet = find.byType(HandheldChoiceSheet<T>);
          await tap(find.descendant(of: sheet, matching: find.text(label)));
          expect(tester.widget<HandheldSelectField<T>>(field).value, value);
        }

        await tap(find.byKey(const Key('studio-manual-browse-stage')));
        await pick('studio-manual-library', 'Shows', 'shows');
        await pick('studio-media-type', 'episode', 'episode');
        await tap(find.text('Plex playlist'));
        await pick('studio-playlist', 'Weekend', 'p');
        await pick(
          'studio-playback-order',
          'Mini-marathons',
          PlaybackMode.block,
        );
        await pick('studio-block-size', '5', 5);
        await pick('studio-playback-order', 'Shuffle', PlaybackMode.shuffle);
        await tap(find.text('Library'));
        await pick('studio-filter-library', 'Movies', 'movies');
        await tap(find.byKey(const Key('studio-playback-order')));
        final order = tester.widget<HandheldChoiceSheet<PlaybackMode>>(
          find.byType(HandheldChoiceSheet<PlaybackMode>),
        );
        expect(order.selected, PlaybackMode.shuffle);
        expect(
          order.choices
              .singleWhere((choice) => choice.value == PlaybackMode.block)
              .enabled,
          isFalse,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('Duplicate keeps its recipe when Shuffle is reselected', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      _window(tester, const Size(412, 915), 2.625);
      await tester.runAsync(loadPinnedTestFonts);
      final controller = _StudioController(
        scenario: LineupScenario(
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: const {'movies'},
          channels: [
            Channel(
              id: 'generated',
              number: 7,
              name: 'Documentaries',
              source: const LibrarySource(
                libraryId: 'movies',
                libraryType: PlexLibraryType.movie,
              ),
              playbackMode: PlaybackMode.shuffle,
              builderKey: 'generated:movies',
              anchor: DateTime.utc(2026),
              shuffleSeed: 7,
            ),
          ],
        ).withDefaults(_studioScenario()),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        UiFixture(controller: controller, profile: _handheld).build(),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder control) async {
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Channels'));
      await tap(find.byTooltip('Actions for Documentaries'));
      await tap(find.text('Duplicate as custom'));
      final studio = tester.state<ChannelStudioViewState>(
        find.byType(ChannelStudioView),
      );
      expect(studio.dirty, isFalse);
      for (final label in ['Shuffle', 'In order', 'Shuffle']) {
        await tap(find.byKey(const Key('studio-playback-order')));
        await tap(
          find.descendant(
            of: find.byType(HandheldChoiceSheet<PlaybackMode>),
            matching: find.text(label),
          ),
        );
        expect(studio.dirty, label == 'In order');
        final preview = tester
            .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
            .channel;
        expect(preview.blockSize, isNull);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ChannelStudioView), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final (label, editName, filtered, keyboard) in [
    ('last touch', false, false, false),
    ('touch after Name edit', true, false, false),
    ('filtered touch', false, true, false),
    ('last keyboard', false, false, true),
    ('filtered keyboard', false, true, true),
  ]) {
    testWidgets('Studio rundown removal focus: $label', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        _window(tester, const Size(412, 915), 2.625);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _StudioController(
          scenario: _studioScenario(singleProgram: !editName && !filtered),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, 1));
        await tester.pumpAndSettle();

        final search = find.byKey(const Key('studio-rundown-search'));
        final browse = find.byKey(const Key('studio-search'));
        if (editName) {
          final name = find.byKey(const Key('studio-name'));
          await tester.ensureVisible(name);
          await tester.enterText(name, 'Updated channel');
          await tester.pumpAndSettle();
          expect(tester.testTextInput.isVisible, isTrue);
        }
        if (filtered) {
          await tester.ensureVisible(search);
          await tester.enterText(search, 'First program');
          FocusManager.instance.primaryFocus!.unfocus();
          await tester.pumpAndSettle();
          expect(tester.testTextInput.isVisible, isFalse);
          expect(
            find.byKey(const Key('studio-rundown-program-2')),
            findsNothing,
          );
        }

        if (keyboard) {
          final row = find.byKey(const Key('studio-rundown-program-1'));
          final focus = find
              .ancestor(of: row, matching: find.byType(Focus))
              .first;
          tester.widget<Focus>(focus).focusNode!.requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.delete);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<TextField>(filtered ? search : browse)
                .focusNode!
                .hasPrimaryFocus,
            isTrue,
          );
        } else {
          for (var i = 0; i < (editName ? 2 : 1); i++) {
            final remove = find.byTooltip('Remove from channel').first;
            await tester.ensureVisible(remove);
            await tester.pumpAndSettle();
            await tester.tap(remove, kind: PointerDeviceKind.touch);
            await tester.pumpAndSettle();
            expect(
              tester.testTextInput.isVisible,
              isFalse,
              reason: 'After removal ${i + 1}',
            );
          }
        }

        if (filtered) {
          expect(browse, findsNothing);
          expect(find.textContaining('0\u00a0of 1 shown'), findsOneWidget);
        } else {
          expect(browse, findsOneWidget);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final useArrow in [true, false]) {
    for (final draft in ['clean', 'open mix', 'pending choice', 'dirty']) {
      testWidgets('Studio ${useArrow ? 'arrow' : 'system'} Back with $draft', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          _window(tester, const Size(412, 915), 2.625);
          await tester.runAsync(loadPinnedTestFonts);
          final controller = _StudioController(
            scenario: _studioScenario(mixed: draft == 'open mix'),
          );
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            UiFixture(controller: controller, profile: _handheld).build(),
          );
          await tester.pumpAndSettle();
          tester.view.padding = const FakeViewPadding(top: 84, bottom: 63);
          tester.view.viewPadding = const FakeViewPadding(top: 84, bottom: 63);
          await tester.tap(find.text('Channels'));
          await tester.pumpAndSettle();
          expect(find.byType(ChannelsView), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('channel-row-studio-channel')),
          );
          await tester.pumpAndSettle();
          final scroll = find.byKey(const Key('studio-scroll'));
          final tabs = find.byKey(const Key('handheld-tab-bar'));
          expect(
            tester.getBottomLeft(scroll).dy,
            closeTo(tester.getTopLeft(tabs).dy, .1),
          );
          if (draft == 'open mix') {
            await tester.ensureVisible(find.text('Replace source'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Replace source'));
            await tester.pumpAndSettle();
            expect(find.text('Keep the mix'), findsOneWidget);
          } else if (draft != 'clean') {
            await tester.enterText(
              find.byKey(const Key('studio-name')),
              'Edited',
            );
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pumpAndSettle();
          }
          if (draft == 'pending choice') {
            final browse = find.byKey(const Key('studio-manual-browse-stage'));
            await _reachable(tester, browse, scrollStudio: true);
            await tester.tap(browse);
            await tester.pumpAndSettle();
            final select = find.text('Select');
            await _reachable(tester, select, scrollStudio: true);
            await tester.tap(select);
            await tester.pumpAndSettle();
            expect(find.text('Show selected'), findsOneWidget);
          }

          final schedule = find.byKey(const Key('studio-schedule-row'));
          await tester.ensureVisible(schedule);
          await tester.pumpAndSettle();
          await tester.tap(schedule);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('studio-schedule-page')), findsOneWidget);
          if (useArrow) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
          expect(schedule, findsOneWidget);
          expect(find.text('Discard changes?'), findsNothing);
          if (draft == 'pending choice') {
            expect(find.text('Show selected'), findsOneWidget);
          }
          if (useArrow) {
            final back = find.byTooltip('Back to Channels').last;
            await _reachable(tester, back, touch: true);
            await tester.tap(back);
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
          if (draft == 'clean' || draft == 'open mix') {
            expect(find.byType(ChannelStudioView), findsNothing);
            expect(
              find.byKey(const ValueKey('channel-row-studio-channel')),
              findsOneWidget,
            );
          } else {
            expect(find.byType(ChannelStudioView), findsOneWidget);
            expect(find.text('Show selected'), findsNothing);
            expect(
              find.text('Discard changes?'),
              draft == 'dirty' ? findsOneWidget : findsNothing,
            );
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }
}

Widget _studio(
  _StudioController controller,
  double textScale, {
  DateTime Function()? clock,
  ChannelStudioMode mode = ChannelStudioMode.editCustom,
}) => MaterialApp(
  theme: LineupTheme.forName(
    LineupThemeName.emberSteel,
    formFactor: FormFactor.handheld,
  ),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(textScale),
      disableAnimations: true,
    ),
    child: DeviceProfileScope(
      profile: _handheld,
      child: LineupCanvas(child: child!),
    ),
  ),
  home: Scaffold(
    body: ChannelStudioView(
      controller: controller,
      mode: mode,
      channel: controller.channels.single,
      onBack: (_) async {},
      onSaved: (_) {},
      onDuplicate: (_) {},
      onOpenGenerateLineup: () async {},
      onTune: (_) async => false,
      clock: clock ?? () => DateTime.utc(2026),
    ),
  ),
);

LineupScenario _studioScenario({
  bool singleProgram = false,
  bool mixed = false,
  bool generated = false,
  ContentSource? source,
  String summary = 'The first story.',
}) {
  const first = ChannelItem(
    id: 'program-1',
    title: 'First program',
    duration: Duration(minutes: 30),
  );
  const second = ChannelItem(
    id: 'program-2',
    title: 'Second program',
    duration: Duration(minutes: 45),
  );
  final channel = Channel(
    id: 'studio-channel',
    number: 7,
    name: 'Documentaries',
    builderKey: generated ? 'generated:1' : null,
    source:
        source ??
        (mixed
            ? const MixedSource(
                sources: [
                  ManualSource([first]),
                  ManualSource([second]),
                ],
              )
            : ManualSource([first, if (!singleProgram) second])),
    playbackMode: PlaybackMode.sequential,
    anchor: DateTime.utc(2026),
    shuffleSeed: 7,
  );
  return LineupScenario(
    stage: SetupStage.ready,
    channels: [channel],
    availableMedia: [
      PlexMediaItem(
        id: 'program-1',
        title: 'First program',
        type: 'movie',
        summary: summary,
        libraryId: 'movies',
        duration: Duration(minutes: 30),
        parts: [PlexMediaPart(path: '/program-1')],
      ),
      PlexMediaItem(
        id: 'program-2',
        title: 'Second program',
        type: 'movie',
        libraryId: 'movies',
        duration: Duration(minutes: 45),
        parts: [PlexMediaPart(path: '/program-2')],
      ),
    ],
  );
}

class _StudioController extends FixtureController {
  _StudioController({super.scenario});

  List<Channel>? _replacement;
  @override
  List<Channel> get channels => _replacement ?? super.channels;
  void replace(List<Channel> next) {
    _replacement = next;
    notifyListeners();
  }

  Future<ScheduleIndex> Function(Channel, ScheduleIndex Function())? loader;
  int loads = 0;
  int inventoryReads = 0;
  @override
  get playableInventory {
    inventoryReads++;
    return super.playableInventory;
  }

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async {
    loads++;
    ScheduleIndex build() => buildSchedule(
      resolveContent(channel.source, availableMedia, availablePlaylists),
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      scheduleVersion: channel.scheduleVersion,
    );
    return loader?.call(channel, build) ?? build();
  }
}

Future<void> _reachable(
  WidgetTester tester,
  Finder control, {
  bool touch = false,
  bool scrollStudio = false,
}) async {
  expect(control, findsOneWidget);
  final studioScroll = find.descendant(
    of: find.byKey(const Key('studio-scroll')),
    matching: find.byType(Scrollable),
  );
  if (scrollStudio && studioScroll.evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(
      control,
      -80,
      scrollable: studioScroll.first,
    );
  }
  await tester.ensureVisible(control);
  if (scrollStudio && studioScroll.evaluate().isNotEmpty) {
    final position = tester.state<ScrollableState>(studioScroll.first).position;
    if (position.pixels > 0) {
      position.jumpTo(
        (position.pixels - 80).clamp(0.0, position.maxScrollExtent),
      );
      await tester.pumpAndSettle();
    }
  }
  await tester.pumpAndSettle();
  expectHandheldTarget(tester, control, touch: touch);
}

/// Opens the schedule with a day of programs and puts keyboard focus on the
/// last one called [title], several screens down.
Future<FocusNode> _focusLaterProgram(WidgetTester tester, String title) async {
  final row = find.byKey(const Key('studio-schedule-row'));
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
  final verification = tester
      .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
      .verification;
  while (verification.futureHours < 24) {
    verification.extendHorizon();
    await tester.pumpAndSettle();
  }
  final page = find.byKey(const Key('studio-schedule-page'));
  final scroll = tester.widget<CustomScrollView>(page).controller!;
  scroll.jumpTo(scroll.position.maxScrollExtent);
  await tester.pumpAndSettle();
  expect(scroll.offset, greaterThan(scroll.position.viewportDimension));
  final program = find.descendant(of: page, matching: find.text(title)).last;
  final node = Focus.of(tester.element(program))..requestFocus();
  await tester.pumpAndSettle();
  expect(node.hasPrimaryFocus, isTrue);
  return node;
}

void _window(WidgetTester tester, Size size, double dpr) {
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = size * dpr;
  addTearDown(tester.view.reset);
}

void _checkWords(WidgetTester tester) {
  final paragraphs = [
    ...tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('handheld-page-bar-title')),
        matching: find.byType(RichText),
      ),
    ),
    for (final finder in [
      find.text('First program'),
      find.text('Second program'),
      find.text('Programming'),
      find.textContaining('Channel programs'),
      find.text('Channel name'),
    ])
      ...tester.renderObjectList<RenderParagraph>(finder),
  ];

  expectHandheldWords(paragraphs);
}
