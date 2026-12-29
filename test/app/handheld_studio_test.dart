import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_air_check.dart';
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
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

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

void main() {
  testWidgets(
    'Later programs, rollover and the horizon follow Studio into its wide column',
    (tester) async {
      _window(tester, const Size(360, 800), 3);
      await tester.runAsync(loadPinnedTestFonts);
      final controller = _StudioController(scenario: _studioScenario());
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

  testWidgets('Source radios can restore a preserved mix', (tester) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _StudioController(
      scenario: _studioScenario(mixed: true),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_studio(controller, 1));
    await tester.pumpAndSettle();
    final rows = find.byWidgetPredicate((w) => w is HandheldRadioRow);
    expect(rows, findsNWidgets(3));
    expect(tester.getSize(rows.first).height, greaterThanOrEqualTo(64));
    final studio = tester.state<ChannelStudioViewState>(
      find.byType(ChannelStudioView),
    );
    for (final selected in [false, true, false]) {
      expect(
        tester
            .widgetList<HandheldRadioRow>(rows)
            .where((w) => w.selected)
            .length,
        selected ? 1 : 0,
      );
      expect(studio.dirty, selected);
      expect(
        find.textContaining('mixed source is preserved'),
        selected ? findsNothing : findsOneWidget,
      );
      await tester.ensureVisible(rows.last);
      await tester.pumpAndSettle();
      await tester.tap(rows.last);
      await tester.pumpAndSettle();
    }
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
          expect(find.textContaining('0 of 1 shown'), findsOneWidget);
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
    for (final draft in ['clean', 'pending choice', 'dirty']) {
      testWidgets('Studio ${useArrow ? 'arrow' : 'system'} Back with $draft', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          _window(tester, const Size(412, 915), 2.625);
          await tester.runAsync(loadPinnedTestFonts);
          final controller = _StudioController(scenario: _studioScenario());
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
          if (draft != 'clean') {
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
          if (draft == 'pending choice')
            expect(find.text('Show selected'), findsOneWidget);
          if (useArrow) {
            final back = find.byTooltip('Back to Channels').last;
            await _reachable(tester, back, touch: true);
            await tester.tap(back);
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
          if (draft == 'clean') {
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
      mode: ChannelStudioMode.editCustom,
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
    source: mixed
        ? const MixedSource(
            sources: [
              ManualSource([first]),
              ManualSource([second]),
            ],
          )
        : ManualSource([first, if (!singleProgram) second]),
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
    return buildSchedule(
      resolveContent(channel.source, availableMedia, availablePlaylists),
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      scheduleVersion: channel.scheduleVersion,
    );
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
