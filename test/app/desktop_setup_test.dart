import 'dart:io';
import 'dart:ui' as ui;

import '../support/committed_state_matchers.dart';

import 'dart:async';
import 'dart:math' as math;

import 'dart:ui' show CheckedState;
import 'dart:ui' show PointerDeviceKind;

import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/channel_facts.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart'
    show RenderImage, RenderParagraph, RenderRepaintBoundary, RenderWrap;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/channel_setup_view.dart';
import 'package:lineup_desktop/app/channel_setup/review_step.dart';
import 'package:lineup_desktop/app/channel_setup/configure_step.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/setup_review.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_builder.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/plex/plex_models.dart';

import '../support/ui_fixture.dart';
import '../support/golden_test_support.dart';

void main() {
  for (final tv in [false, true]) {
    for (final status in LibraryScanStatus.values) {
      testWidgets(
        'U library status $status TV=$tv preserves selection and disables unusable row',
        (tester) async {
          final controller = _SetupController()
            ..ready = {
              if (status == LibraryScanStatus.complete) 'movies',
              'shows',
            }
            ..facts = {
              'movies': LibraryScanFact(status: status),
              'shows': const LibraryScanFact(
                status: LibraryScanStatus.complete,
              ),
              'archive': const LibraryScanFact(status: LibraryScanStatus.empty),
            }
            ..fixtureActor.reportScan(status: status);
          addTearDown(controller.dispose);
          await _pump(tester, controller, isTv: tv);
          await tester.pumpAndSettle();
          expect(find.text('Choose libraries'), findsOneWidget);
          final row = find.byKey(const ValueKey('library-row-movies'));
          final checkbox = tester.widget<Checkbox>(
            find.descendant(of: row, matching: find.byType(Checkbox)),
          );
          final unusable = [
            LibraryScanStatus.empty,
            LibraryScanStatus.unsupported,
            LibraryScanStatus.transientFailure,
          ].contains(status);
          if (unusable) {
            expect(checkbox.value, isFalse);
            expect(checkbox.onChanged, isNull);
            expect(tester.widget<InkWell>(row).onTap, isNull);
          }
          expect(controller.commitCalls, 0);
          final scanning = status == LibraryScanStatus.scanning;
          if (scanning) {
            // A running scan has no committable libraries yet. The completed
            // Shows row is unchecked while the pending Movies row stays checked.
            final shows = find.descendant(
              of: find.byKey(const ValueKey('library-row-shows')),
              matching: find.byType(Checkbox),
            );
            expect(tester.widget<Checkbox>(shows).value, isFalse);
            expect(checkbox.value, isTrue);
          }
          expect(
            find.text(switch (status) {
              LibraryScanStatus.idle ||
              LibraryScanStatus.cancelled ||
              LibraryScanStatus.scanning => '3 libraries selected',
              LibraryScanStatus.complete => '2 usable libraries selected',
              _ => '1 usable library selected',
            }),
            findsOneWidget,
          );
          expect(find.text("Won't be used"), findsNothing);
          if (status == LibraryScanStatus.transientFailure) {
            expect(
              find.byKey(const ValueKey('retry-library-movies')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
    testWidgets('U sources put available first and keep saved choices TV=$tv', (
      tester,
    ) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv);
      await _advanceToConfigure(tester);
      final step = tester.widget<SetupConfigureStep>(
        find.byType(SetupConfigureStep),
      );
      final sourceTiles = tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .toList();
      final available = sourceTiles
          .where((tile) => tile.onChanged != null)
          .toList();
      final disabled = sourceTiles
          .where((tile) => tile.onChanged == null)
          .toList();
      expect(available, isNotEmpty);
      expect(disabled, isNotEmpty);
      expect(sourceTiles.take(available.length), available);
      expect(disabled.every((tile) => tile.value == false), isTrue);
      expect(
        step.configuration.strategies,
        contains(BuilderStrategy.collections),
      );
      expect(
        find.text(
          'Choose which kinds of channels Lineup builds from your libraries.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Use one channel across libraries when they share a genre or studio.',
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('configuration-allocation-summary')),
          matching: find.textContaining('channels from'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  const reviewEvidence = String.fromEnvironment('REVIEW_EVIDENCE');
  for (final scale in [1.0, 1.3]) {
    testWidgets('R1 full production Review hint render at TV $scale', (
      tester,
    ) async {
      await tester.runAsync(loadPinnedTestFonts);
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: true, reviewRenderScale: scale);
      await _advanceToReview(tester);
      // Asset decoding runs outside the fake test clock. pumpAndSettle alone
      // can finish before the header Image receives its first decoded frame.
      final logo = find.descendant(
        of: find.byType(LineupTopBar),
        matching: find.byType(Image),
      );
      expect(logo, findsOneWidget);
      await tester.runAsync(
        () => precacheImage(
          tester.widget<Image>(logo).image,
          tester.element(logo),
        ),
      );
      await tester.pumpAndSettle();
      final logoRender = tester.renderObject<RenderImage>(
        find.descendant(of: logo, matching: find.byType(RawImage)),
      );
      expect(
        logoRender.image,
        isNotNull,
        reason: 'Capture requires the actual decoded brand mark, not its slot',
      );
      expect(logoRender.image!.width, greaterThan(0));
      expect(logoRender.image!.height, greaterThan(0));
      expect(tester.getRect(logo).isEmpty, isFalse);
      final row = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'review-channel-',
                ),
          )
          .first;
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(
          find.descendant(of: row, matching: find.byType(Text)).first,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      final hint = find.byKey(const ValueKey('review-footer-hint'));
      expect(hint, findsOneWidget);
      expect(
        find.text('Press right on any channel to jump here'),
        findsOneWidget,
      );
      final paragraph = tester.renderObject<RenderParagraph>(hint);
      expect(
        paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: 0,
                extentOffset: paragraph.text.toPlainText().length,
              ),
            )
            .map((box) => box.top)
            .toSet()
            .length,
        1,
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('review-page-raster')),
      );
      await tester.runAsync(() async {
        final raster = await boundary.toImage(pixelRatio: 2);
        final bytes = await raster.toByteData(format: ui.ImageByteFormat.png);
        File(
          '$reviewEvidence/review-full-tv-$scale${scale == 1.3 ? '-large' : ''}.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        raster.dispose();
      });
    }, skip: reviewEvidence.isEmpty);
  }

  testWidgets('Only a Channel order change enables Review without proposals', (
    tester,
  ) async {
    Channel saved(String id, int number, ContentSource source) => Channel(
      id: id,
      number: number,
      name: id,
      source: source,
      builderKey: id,
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime.utc(2026),
      shuffleSeed: number,
    );
    const scope = LineupScope(profileKey: 'owner', serverId: 'server');
    final collection = saved(
      'Collection',
      1,
      const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        filters: {
          LibraryFilter.collection: ['Archive'],
        },
      ),
    );
    final genre = saved(
      'Drama',
      2,
      const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        filters: {
          LibraryFilter.genre: ['Drama'],
        },
      ),
    );
    final initial = const PersistedState(profileId: 'owner').withLineup(
      scope,
      ScopedLineup(
        libraryIds: {'movies'},
        channels: [collection, genre],
        currentChannelId: collection.id,
        channelOrder: ChannelOrder.grouped,
      ),
    );
    final fixture = await _createBoundarySetup(initial: initial);
    addTearDown(fixture.controller.dispose);
    await _pump(tester, fixture.controller);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('configure-section-2')));
    await tester.pumpAndSettle();
    final minimum = find.byKey(const ValueKey('rules-minimum'));
    await tester.ensureVisible(minimum);
    await tester.tap(minimum);
    await tester.pumpAndSettle();
    await tester.tap(find.text('50').last);
    await tester.pumpAndSettle();
    final review = find.byKey(const ValueKey('review-channels'));
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
    for (var step = 0; step < 3; step++) {
      final row = find.byKey(const ValueKey('source-order-genres'));
      await tester.ensureVisible(row);
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Move earlier')),
      );
      await tester.pumpAndSettle();
    }
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
    final dropdown = _setupField<ChannelOrder>('Channel order');
    tester
        .state<FormFieldState<ChannelOrder>>(dropdown)
        .didChange(ChannelOrder.mixed);
    await tester.pumpAndSettle();
    await tester.ensureVisible(review);
    expect(tester.widget<FilledButton>(review).onPressed, isNotNull);
    await tester.tap(review);
    await tester.pumpAndSettle();
    final saves = fixture.store.saveCalls;
    await tester.tap(find.text('Apply changes'));
    await tester.pumpAndSettle();
    expect(fixture.store.saveCalls, saves + 1);
    final lineup = fixture.store.state.lineupFor(scope);
    expect(lineup.channelOrder, ChannelOrder.mixed);
    expect(lineup.channels.map((row) => (row.id, row.number)), [
      ('Drama', 1),
      ('Collection', 2),
    ]);
  });

  testWidgets(
    'Grouped Review recovers a new number when a missing #1000 is removed',
    (tester) async {
      Channel saved(
        String id,
        int number,
        LibraryFilter filter,
        String value,
      ) => Channel(
        id: id,
        number: number,
        name: value,
        source: LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            filter: [value],
          },
        ),
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: number,
        builderKey: id,
      );
      const scope = LineupScope(profileKey: 'owner', serverId: 'server');
      final genre = saved('genre', 1, LibraryFilter.genre, 'Drama');
      final retired = saved(
        'studio',
        1000,
        LibraryFilter.studio,
        'Missing studio',
      );
      final fixture = await _createBoundarySetup(
        initial: const PersistedState(profileId: 'owner').withLineup(
          scope,
          ScopedLineup(
            libraryIds: const {'movies'},
            channels: [genre, retired],
            currentChannelId: genre.id,
            channelOrder: ChannelOrder.grouped,
          ),
        ),
      );
      addTearDown(fixture.controller.dispose);
      await _pump(tester, fixture.controller);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
      await tester.pumpAndSettle();
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(retired),
        isTrue,
      );
      for (final type in ['Recently Added', 'Genres']) {
        final toggle = find.widgetWithText(CheckboxListTile, type);
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      final reviewButton = find.byKey(const ValueKey('review-channels'));
      await tester.ensureVisible(reviewButton);
      await tester.tap(reviewButton);
      await tester.pumpAndSettle();

      final step = find.byType(SetupReviewStep);
      final choice = find.byKey(const ValueKey('missing-source-choice-studio'));
      final initial = tester.widget<SetupReviewStep>(step).review;
      expect(initial.plan.channels, isEmpty);
      expect(initial.plan.numberLimitExcluded, 1);

      Future<void> choose(bool remove) async {
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: choice,
            matching: find.text(remove ? 'Remove' : 'Keep'),
          ),
        );
        await tester.pumpAndSettle();
      }

      await choose(true);
      expect(
        tester
            .widget<SetupReviewStep>(step)
            .review
            .finalChannels
            .map((row) => (row.name, row.number)),
        [('Drama', 1), ('Archive', 2)],
      );
      await choose(false);
      expect(
        tester.widget<SetupReviewStep>(step).review.plan.channels,
        isEmpty,
      );
      await choose(true);
      final reviewed = tester.widget<SetupReviewStep>(step).review;
      final addition = reviewed.plan.channels.single;
      expect(reviewed.base.map((row) => row.id), [genre.id, retired.id]);
      expect(reviewed.removeSourceIds, {retired.id});
      expect(addition.number, 2);

      final confirmation = find.byKey(
        const ValueKey('channel-setup-replace-confirmation'),
      );
      await tester.ensureVisible(confirmation);
      await tester.tap(confirmation);
      await tester.pumpAndSettle();
      final saves = fixture.store.saveCalls;
      await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
      await tester.pumpAndSettle();
      final persisted = fixture.store.state.lineupFor(scope);
      expect(fixture.store.saveCalls, saves + 1);
      expect(persisted.channels.map((row) => (row.id, row.number)), [
        (genre.id, 1),
        (addition.id, 2),
      ]);
      expect(persisted.currentChannelId, genre.id);
    },
  );

  testWidgets(
    'Grouped Review reserves reviewed recipes before filling the cap',
    (tester) async {
      final genres = [for (var i = 10; i < 36; i++) 'Genre $i'];
      final collections = [for (var i = 10; i < 36; i++) 'Collection $i'];
      final movies = [
        for (var i = 0; i < 5; i++)
          PlexMediaItem(
            id: 'movie-$i',
            title: 'Movie $i',
            type: 'movie',
            libraryId: 'movies',
            duration: const Duration(minutes: 30),
            genres: genres,
            collections: collections,
            parts: [PlexMediaPart(path: '/synthetic/movie-$i')],
          ),
      ];
      final genrePlan = materializeChannelPlan(
        proposals: buildChannelProposals(
          libraries: [_boundaryLibrary],
          items: movies,
          strategies: {BuilderStrategy.genres},
          minimumItems: 5,
        ),
        existing: [],
        mode: ChannelBuildMode.replace,
        anchor: DateTime.utc(2026),
      );
      expect(genrePlan.channels, hasLength(26));
      final genre = genrePlan.channels.last.copyWith(number: 1);
      final retired = Channel(
        id: 'studio',
        number: 1000,
        name: 'Missing studio',
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            LibraryFilter.studio: ['Missing studio'],
          },
        ),
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: 1000,
        builderKey: 'studio',
      );
      const scope = LineupScope(profileKey: 'owner', serverId: 'server');
      final fixture = await _createBoundarySetup(
        initial: const PersistedState(profileId: 'owner').withLineup(
          scope,
          ScopedLineup(
            libraryIds: const {'movies'},
            channels: [genre, retired],
            currentChannelId: genre.id,
            channelOrder: ChannelOrder.grouped,
          ),
        ),
        scanResult: PlexLibraryScan(
          collections: PlexCollectionMembership(
            titlesByMember: {
              for (final item in movies) item.id: collections.toSet(),
            },
          ),
          items: movies,
        ),
      );
      addTearDown(fixture.controller.dispose);
      await _pump(tester, fixture.controller);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
      await tester.pumpAndSettle();
      final recent = find.widgetWithText(CheckboxListTile, 'Recently Added');
      await tester.ensureVisible(recent);
      await tester.tap(recent);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('configure-section-2')));
      await tester.pumpAndSettle();
      final maximum = find.byKey(const ValueKey('rules-maximum'));
      await tester.ensureVisible(maximum);
      await tester.tap(maximum);
      await tester.pumpAndSettle();
      await tester.tap(find.text('50').last);
      await tester.pumpAndSettle();
      final reviewButton = find.byKey(const ValueKey('review-channels'));
      await tester.ensureVisible(reviewButton);
      await tester.tap(reviewButton);
      await tester.pumpAndSettle();

      final step = find.byType(SetupReviewStep);
      final initial = tester.widget<SetupReviewStep>(step).review;
      expect(initial.plan.channels, hasLength(26));
      expect(initial.plan.channels.last.id, genre.id);
      expect(initial.plan.numberLimitExcluded, 26);
      final choice = find.byKey(const ValueKey('missing-source-choice-studio'));
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(retired),
        isTrue,
      );
      tester.widget<LineupSegmentedControl<bool>>(choice).onSelectionChanged!({
        true,
      });
      await tester.pumpAndSettle();

      final reviewed = tester.widget<SetupReviewStep>(step).review;
      expect(reviewed.plan.allocatedOriginals, 50);
      expect(reviewed.plan.excludedOriginals, 2);
      expect(reviewed.plan.numberLimitExcluded, 0);
      expect(
        reviewed.plan.allocatedOriginalsByStrategy[BuilderStrategy.collections],
        24,
      );
      final reviewedById = {
        for (final row in reviewed.finalChannels) row.id: row,
      };
      for (final before in initial.plan.channels) {
        expect(reviewedById[before.id], channelValue(before));
      }
      expect(
        reviewed.finalChannels.skip(26).map((row) => (row.name, row.number)),
        [for (var i = 0; i < 24; i++) (collections[i], i + 27)],
      );

      final confirmation = find.byKey(
        const ValueKey('channel-setup-replace-confirmation'),
      );
      await tester.ensureVisible(confirmation);
      await tester.tap(confirmation);
      await tester.pumpAndSettle();
      final saves = fixture.store.saveCalls;
      await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
      await tester.pumpAndSettle();
      final persisted = fixture.store.state.lineupFor(scope);
      expect(fixture.store.saveCalls, saves + 1);
      expect(persisted.channels, channelValues(reviewed.finalChannels));
      expect(persisted.currentChannelId, genre.id);
    },
  );

  testWidgets('Grouped cannot advance an empty first lineup', (tester) async {
    final fixture = await _createBoundarySetup();
    addTearDown(fixture.controller.dispose);
    await _pump(tester, fixture.controller);
    await _advanceToConfigure(tester);
    await tester.tap(find.byKey(const ValueKey('configure-section-2')));
    await tester.pumpAndSettle();
    final dropdown = _setupField<ChannelOrder>('Channel order');
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grouped by type').last);
    await tester.pumpAndSettle();
    final minimum = find.byKey(const ValueKey('rules-minimum'));
    await tester.ensureVisible(minimum);
    await tester.tap(minimum);
    await tester.pumpAndSettle();
    await tester.tap(find.text('50').last);
    await tester.pumpAndSettle();
    final review = find.byKey(const ValueKey('review-channels'));
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
    final saves = fixture.store.saveCalls;
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
    expect(fixture.controller.stage, SetupStage.channelSetup);
    expect(fixture.controller.channels, isEmpty);
    expect(fixture.store.saveCalls, saves);
  });

  testWidgets(
    'R1 real controller saves and review choices stay unchanged across region keys',
    (tester) async {
      final fixture = await _createBoundarySetup();
      addTearDown(fixture.controller.dispose);
      await _pump(tester, fixture.controller, isTv: true);
      await _advanceToReview(tester);
      final search = find.byKey(const ValueKey('channel-setup-review-search'));
      await tester.enterText(search, 'Recently');
      await tester.pumpAndSettle();
      final row = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'review-channel-',
                ),
          )
          .first;
      await tester.ensureVisible(row);
      final node = Focus.of(
        tester.element(
          find.descendant(of: row, matching: find.byType(Text)).first,
        ),
      );
      node.requestFocus();
      await tester.pumpAndSettle();
      final saves = fixture.store.saveCalls;
      final channels = fixture.controller.channels;
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(
          Focus.of(tester.element(find.text('Create lineup'))).hasPrimaryFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(node.hasPrimaryFocus, isTrue);
      }
      expect(fixture.store.saveCalls, saves);
      expect(fixture.controller.channels, channels);
      expect(tester.widget<TextField>(search).controller!.text, 'Recently');
      expect(find.text('Review channels'), findsWidgets);
      debugPrint(
        'R1 real controller navigation saveDelta=${fixture.store.saveCalls - saves} query=retained lineup=unchanged',
      );
    },
  );

  testWidgets('NAV-I2 Applying Back is claimed without duplicate apply', (
    tester,
  ) async {
    final controller = _SetupController()..applyGate = Completer<void>();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await tester.pumpAndSettle();
    await _advanceToReview(tester);
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pump();

    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isTrue);
    expect(controller.applyCalls, 1);
    expect(find.text('Creating your lineup…'), findsOneWidget);
    controller.applyGate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('NAV-I2 completed Back invokes the visible primary once', (
    tester,
  ) async {
    var viewCalls = 0;
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true, onView: () => viewCalls++);
    await _advanceToReview(tester);
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pumpAndSettle();

    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isTrue);
    expect(viewCalls, 1);
  });

  testWidgets('NAV-I2 scanning Back cancels the real scan once', (
    tester,
  ) async {
    final controller = _SetupController(blockScan: true);
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await controller.scanStarted.future;

    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(controller.libraryScanStatus, LibraryScanStatus.cancelled);
    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('NAV-I2 library commit Back is claimed while persistence waits', (
    tester,
  ) async {
    final controller = _SetupController()..commitGate = Completer<void>();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await tester.pump();
    expect(controller.commitCalls, 1);

    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isTrue);
    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
    );
    controller.commitGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
  });

  testWidgets('D4 held library commit disables Cancel until save settles', (
    tester,
  ) async {
    final controller = _SetupController(
      scenario: const LineupScenario(channelSetupCanCancel: true),
    )..commitGate = Completer<void>();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);

    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await tester.pump();
    expect(controller.commitCalls, 1);
    final cancel = find.widgetWithText(TextButton, 'Cancel');
    expect(cancel, findsOneWidget);
    expect(tester.widget<TextButton>(cancel).onPressed, isNull);
    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
    );

    controller.commitGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
  });

  testWidgets('D4 settled scan commit rebuilds Cancel for held save', (
    tester,
  ) async {
    final controller = _SetupController(
      scenario: const LineupScenario(channelSetupCanCancel: true),
      mixedScan: true,
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);

    final cancel = find.widgetWithText(TextButton, 'Cancel');
    expect(cancel, findsOneWidget);
    expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t scan'), findsOneWidget);

    expect(find.text('Only Movies will be used.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('continue-ready-libraries')),
      findsOneWidget,
    );
    expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);

    controller.commitGate = Completer<void>();
    tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('continue-ready-libraries')),
        )
        .onPressed!();
    await tester.pump();

    expect(controller.commitCalls, 1);
    expect(tester.widget<TextButton>(cancel).onPressed, isNull);

    controller.commitGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
  });

  testWidgets('D4 held library commit claims Back before cancellation', (
    tester,
  ) async {
    final controller = _SetupController(
      scenario: const LineupScenario(channelSetupCanCancel: true),
    )..commitGate = Completer<void>();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);

    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await tester.pump();
    expect(controller.commitCalls, 1);
    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(controller.cancelCalls, 0);

    controller.commitGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
  });

  testWidgets('D4 review apply callback rejects unconfirmed removals', (
    tester,
  ) async {
    final controller = _SetupController(channels: [_missingChannel]);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);

    final choice = find.byKey(const ValueKey('missing-source-choice-missing'));
    await tester.ensureVisible(choice);
    await tester.tap(
      find.descendant(of: choice, matching: find.text('Remove')),
    );
    await tester.pumpAndSettle();
    final review = tester.widget<SetupReviewStep>(find.byType(SetupReviewStep));
    review.onApply();
    await tester.pumpAndSettle();

    expect(controller.applyCalls, 0);
    expect(find.text('Review channels'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('apply-reviewed-lineup')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('NAV-I2 desktop picker ignores non-Back navigation keys', (
    tester,
  ) async {
    final controller = _SetupController(
      scenario: const LineupScenario(channelSetupCanCancel: true),
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToConfigure(tester);

    final navigation = tester
        .widgetList<Focus>(find.byType(Focus))
        .firstWhere(
          (focus) => focus.onKeyEvent != null && focus.focusNode == null,
        );
    expect(navigation.onKeyEvent, isNotNull);
    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );

    for (final key in [
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.keyX,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    expect(find.text('Choose channels'), findsOneWidget);
    expect(state.handleBack(), isTrue);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
    );
  });

  testWidgets('NAV-I2 TV Libraries chooses the enabled recovery target', (
    tester,
  ) async {
    final controller = _SetupController(
      scenario: const LineupScenario(libraries: []),
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await tester.pumpAndSettle();
    final switchServer = find.byKey(const ValueKey('setup-switch-server'));
    final switchButton = tester.widget<FilledButton>(switchServer);
    expect(switchButton.onPressed, isNotNull);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Setup libraries entry',
    );

    controller.fixtureActor.present(const LineupPresentation(busy: true));
    await _pump(tester, controller, isTv: true);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(switchServer).focusNode, isNull);
  });

  testWidgets('NAV-I2 TV scan Cancel autofocus is not a desktop policy', (
    tester,
  ) async {
    for (final tv in [true, false]) {
      final controller = _SetupController(blockScan: true);
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv);
      await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
      await controller.scanStarted.future;
      await tester.pump();
      final cancel = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Cancel scan'),
      );
      expect(cancel.autofocus, tv);
      controller.cancelLibraryScan();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('NAV-I2 Libraries and Review expose their first TV focus', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await tester.pumpAndSettle();

    _expectLibraryEntryPaint(tester);
    expect(
      find.text('Choose the libraries to build channels from.'),
      findsOneWidget,
    );

    tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('scan-selected-libraries')),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    tester
        .widget<FilledButton>(find.byKey(const ValueKey('review-channels')))
        .onPressed!();
    await tester.pumpAndSettle();
    final searchFocus = tester
        .widgetList<Focus>(find.byType(Focus))
        .firstWhere(
          (focus) => focus.focusNode?.debugLabel == 'Setup review search',
        )
        .focusNode!;
    expect(searchFocus.hasPrimaryFocus, isTrue);
    final search = find.byKey(const ValueKey('channel-setup-review-search'));
    final searchInk = find.ancestor(
      of: search,
      matching: find.byType(LineupFocusInk),
    );
    expect(searchInk, findsOneWidget);
    expect(tester.widget<LineupFocusInk>(searchInk).focused, isTrue);
    final searchRoles = LineupTheme.of(
      tester.element(find.byType(UpstreamChannelSetupView)),
    );
    expect(tester.widget<TextField>(search).style!.color, searchRoles.onFocus);
    expect(
      Theme.of(tester.element(search)).inputDecorationTheme.fillColor,
      searchRoles.focusedSurface,
    );

    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(state.handleBack(), isTrue);
    await tester.pumpAndSettle();
    _expectLibraryEntryPaint(tester);
  });

  for (final isTv in [true, false]) {
    testWidgets(
      'library Select all is one target covering its checkbox (TV: $isTv)',
      (tester) async {
        final controller = _SetupController();
        addTearDown(controller.dispose);
        await _pump(tester, controller, isTv: isTv);
        await tester.pumpAndSettle();

        final selectAll = find.widgetWithText(TextButton, 'Select all');
        final checkbox = find.byKey(const ValueKey('select-all-libraries'));
        expect(
          find.descendant(of: selectAll, matching: checkbox),
          findsOneWidget,
        );
        final buttonRect = tester.getRect(selectAll);
        expect(
          buttonRect.expandToInclude(tester.getRect(checkbox)),
          buttonRect,
        );
        final checkboxElement = tester.element(checkbox);
        bool insideCheckbox(FocusNode node) {
          final context = node.context;
          if (context == null) return false;
          if (identical(context, checkboxElement)) return true;
          var inside = false;
          context.visitAncestorElements((element) {
            inside = identical(element, checkboxElement);
            return !inside;
          });
          return inside;
        }

        expect(
          FocusManager.instance.rootScope.traversalDescendants.where(
            insideCheckbox,
          ),
          isEmpty,
        );

        final semantics = tester.ensureSemantics();
        var data = tester.getSemantics(selectAll).getSemanticsData();
        expect(data.label, 'Select all');
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.flagsCollection.isChecked, CheckedState.isTrue);
        await tester.tap(find.text('Shows'));
        await tester.pump();
        expect(tester.widget<Checkbox>(checkbox).value, isNull);
        data = tester.getSemantics(selectAll).getSemanticsData();
        expect(data.label, 'Select all');
        expect(data.flagsCollection.isChecked, CheckedState.mixed);
        semantics.dispose();

        if (isTv) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          expect(
            Focus.of(tester.element(find.text('Select all'))).hasPrimaryFocus,
            isTrue,
          );
          final roles = LineupTheme.of(tester.element(selectAll));
          final fill = find
              .descendant(of: selectAll, matching: find.byType(Material))
              .first;
          expect(tester.widget<Material>(fill).color, roles.focusedSurface);
          expect(
            tester.getRect(fill).expandToInclude(tester.getRect(checkbox)),
            tester.getRect(fill),
          );
        }
      },
    );
  }

  testWidgets(
    'TV checked library rows show checked state on the checkbox only',
    (tester) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: true);
      await tester.pumpAndSettle();
      final roles = LineupTheme.of(
        tester.element(find.byType(UpstreamChannelSetupView)),
      );
      final row = find.byKey(const ValueKey('library-row-movies'));
      BoxDecoration surface() =>
          tester
                  .widget<Container>(
                    find
                        .descendant(
                          of: find.ancestor(
                            of: row,
                            matching: find.byType(LineupRowSurface),
                          ),
                          matching: find.byType(Container),
                        )
                        .first,
                  )
                  .decoration!
              as BoxDecoration;

      expect(
        tester
            .widget<Checkbox>(
              find.descendant(of: row, matching: find.byType(Checkbox)),
            )
            .value,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(surface().color, isNot(roles.selectedSurface));
      expect(surface().color, isNot(roles.focusedSurface));
      expect((surface().border! as Border).left.color, Colors.transparent);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final rowContent = find
          .descendant(of: row, matching: find.byType(Padding))
          .first;
      expect(Focus.of(tester.element(rowContent)).hasPrimaryFocus, isTrue);
      expect(surface().color, roles.focusedSurface);
      expect((surface().border! as Border).left.color, Colors.transparent);
    },
  );

  testWidgets('library row checkbox, name, and type share a vertical center', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('library-row-shows'));
    final checkbox = tester.getCenter(
      find.descendant(of: row, matching: find.byType(Checkbox)),
    );
    final name = tester.getCenter(
      find.descendant(of: row, matching: find.text('Shows')),
    );
    final type = tester.getCenter(
      find.descendant(of: row, matching: find.text('TV Shows')),
    );
    expect(name.dy, closeTo(checkbox.dy, 1));
    expect(type.dy, closeTo(checkbox.dy, 1));
    expect(type.dx, greaterThan(name.dx));
  });

  testWidgets('NAV-I2 review entry yields to a modal opened before its frame', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await _advanceToConfigure(tester);

    final reviewButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('review-channels')),
    );
    reviewButton.onPressed!();
    final modalFocus = FocusNode(debugLabel: 'NAV-I2 modal owner');
    addTearDown(modalFocus.dispose);
    final dialog = showDialog<void>(
      context: tester.element(find.byType(UpstreamChannelSetupView)),
      builder: (context) => AlertDialog(
        title: const Text('Modal owner'),
        actions: [
          TextButton(
            focusNode: modalFocus,
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(modalFocus.hasPrimaryFocus, isTrue);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('Setup review search'),
    );
    Navigator.of(tester.element(find.text('Modal owner'))).pop();
    await dialog;
    await tester.pumpAndSettle();
  });

  testWidgets(
    'NAV-I2 Libraries restores visible focus after scan cancellation',
    (tester) async {
      final controller = _SetupController(blockScan: true);
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: true);
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('scan-selected-libraries')),
          )
          .onPressed!();
      await controller.scanStarted.future;
      await tester.pump();
      expect(
        tester
            .state<UpstreamChannelSetupViewState>(
              find.byType(UpstreamChannelSetupView),
            )
            .handleBack(),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(controller.libraryScanStatus, LibraryScanStatus.cancelled);
      _expectLibraryEntryPaint(tester);
    },
  );

  for (final entry in ['Libraries', 'Review']) {
    testWidgets('NAV-I2 pending $entry entry preserves visible Support focus', (
      tester,
    ) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      final hostKey = GlobalKey<_RetainedSetupHostState>();
      await _pumpRetainedSetup(tester, controller, hostKey);
      await _advanceToConfigure(tester);

      if (entry == 'Review') {
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('review-channels')))
            .onPressed!();
      } else {
        tester
            .state<UpstreamChannelSetupViewState>(
              find.byType(UpstreamChannelSetupView),
            )
            .handleBack();
      }
      hostKey.currentState!.hide();
      FocusManager.instance.applyFocusChangesIfNeeded();
      expect(
        FocusManager.instance.primaryFocus,
        same(hostKey.currentState!.supportFocus),
      );
      await tester.pumpAndSettle();
      expect(hostKey.currentState!.supportFocus.hasPrimaryFocus, isTrue);
      expect(find.text('Support owner'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus,
        same(hostKey.currentState!.supportFocus),
      );
    });
  }

  testWidgets('NAV-I2 real scan Back rejects a late successful IO result', (
    tester,
  ) async {
    final fixture = await _createBoundarySetup();
    addTearDown(fixture.controller.dispose);
    fixture.plex.scanGate = Completer<PlexLibraryScan>();
    final saves = fixture.store.saveCalls;
    await _pump(tester, fixture.controller, isTv: true);
    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await fixture.plex.scanStarted.future;

    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isFalse);
    expect(fixture.controller.libraryScanStatus, LibraryScanStatus.cancelled);
    fixture.plex.scanGate!.complete(
      PlexLibraryScan(items: [_boundaryMediaItem]),
    );
    await tester.pumpAndSettle();

    expect(fixture.controller.stage, SetupStage.channelSetup);
    expect(fixture.controller.selectedLibraryIds, isEmpty);
    expect(find.text('Choose libraries'), findsOneWidget);
    expect(fixture.store.saveCalls, saves);
  });

  testWidgets('NAV-I2 scan failure restores visible focus and retry advances', (
    tester,
  ) async {
    final fixture = await _createBoundarySetup();
    addTearDown(fixture.controller.dispose);
    fixture.plex.scanGate = Completer<PlexLibraryScan>();
    final saves = fixture.store.saveCalls;
    await _pump(tester, fixture.controller, isTv: true);
    tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('scan-selected-libraries')),
        )
        .onPressed!();
    await fixture.plex.scanStarted.future;
    await tester.pump();
    fixture.plex.scanGate!.completeError(
      const PlexException('server-unreachable', 'Synthetic scan failure.'),
    );
    await tester.pumpAndSettle();
    expect(
      fixture.controller.libraryScanStatus,
      LibraryScanStatus.transientFailure,
    );
    expect(fixture.store.saveCalls, saves);
    _expectLibraryEntryPaint(tester);
    fixture.plex.scanGate = null;
    tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('retry-failed-libraries')),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
    expect(fixture.store.saveCalls, saves + 1);
  });

  for (final fail in [false, true]) {
    testWidgets(
      'NAV-I2 real library persistence Back is claimed before ${fail ? 'failure' : 'success'}',
      (tester) async {
        final fixture = await _createBoundarySetup();
        addTearDown(fixture.controller.dispose);
        fixture.store.blockNext(fail: fail);
        final saves = fixture.store.saveCalls;
        await _pump(tester, fixture.controller, isTv: true);
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('scan-selected-libraries')),
            )
            .onPressed!();
        await fixture.store.saveStarted.future;
        await tester.pump();
        expect(
          tester
              .widget<InkWell>(find.byKey(const ValueKey('library-row-movies')))
              .focusNode,
          isNull,
        );

        final state = tester.state<UpstreamChannelSetupViewState>(
          find.byType(UpstreamChannelSetupView),
        );
        expect(state.handleBack(), isTrue);
        expect(state.handleBack(), isTrue);
        expect(fixture.controller.canSwitchServer, isFalse);
        expect(fixture.store.saveCalls, saves + 1);
        fixture.store.releaseBlockedSave();
        await tester.pumpAndSettle();

        expect(fixture.controller.canSwitchServer, isTrue);
        expect(fixture.store.saveCalls, saves + 1);
        if (fail) {
          expect(fixture.controller.selectedLibraryIds, isEmpty);
          expect(fixture.controller.stage, SetupStage.channelSetup);
          expect(
            find.byKey(const ValueKey('library-selection-list')),
            findsOneWidget,
          );
          _expectLibraryEntryPaint(tester);
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('continue-ready-libraries')),
              )
              .onPressed!();
          await tester.pumpAndSettle();
          expect(find.text('Choose channels'), findsOneWidget);
          expect(fixture.store.saveCalls, saves + 2);
        } else {
          expect(fixture.controller.selectedLibraryIds, {'movies'});
          expect(fixture.store.state.selectedLibraryIdsByProfileServer, {
            'owner': {
              'server': ['movies'],
            },
          });
          expect(find.text('Choose channels'), findsOneWidget);
        }
      },
    );
  }

  for (final fail in [false, true]) {
    testWidgets('re-entry Cancel respects library persistence (fail=$fail)', (
      tester,
    ) async {
      final fixture = await _createBoundarySetup();
      addTearDown(fixture.controller.dispose);
      fixture.controller.completeChannelSetup();
      await fixture.controller.enterChannelSetup();
      fixture.store.blockNext(fail: fail);
      await _pump(tester, fixture.controller);
      await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
      await fixture.store.saveStarted.future;
      await tester.pump();
      final cancel = find.widgetWithText(TextButton, 'Cancel');
      final pendingCancel = tester.widget<TextButton>(cancel).onPressed;
      fixture.controller.cancelChannelSetup();
      final pendingStage = fixture.controller.stage;
      fixture.store.releaseBlockedSave();
      await tester.pumpAndSettle();

      expect((pendingCancel, pendingStage), (null, SetupStage.channelSetup));
      if (fail) {
        expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(fixture.controller.stage, SetupStage.ready);
      } else {
        expect(find.text('Choose channels'), findsOneWidget);
      }
    });
  }

  for (final failApply in [false, true]) {
    testWidgets('macOS Support retains the Setup draft (apply=$failApply)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final controller = _SetupController(
          scenario: const LineupScenario(stage: SetupStage.channelSetup),
          channels: failApply ? [_missingChannel] : [],
          failApply: failApply,
        );
        addTearDown(controller.dispose);
        tester.view
          ..physicalSize = const Size(1280, 960)
          ..devicePixelRatio = 1;
        await tester.pumpWidget(UiFixture(controller: controller).build());
        await tester.pumpAndSettle();
        await _advanceToConfigure(tester);
        final consent = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        if (failApply) {
          await tester.tap(find.byKey(const ValueKey('review-channels')));
          await tester.pumpAndSettle();
          await _chooseMissingRemoval(tester);
          controller.applyGate = Completer<void>();
          await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
          await tester.pump();
          expect(controller.applyCalls, 1);
        }

        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'lineup/app_menu',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSettings'),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(find.byType(UpstreamChannelSetupView), findsNothing);
        controller.applyGate?.complete();
        await tester.pumpAndSettle();
        await tester.tap(find.text('‹ Back to setup'));
        await tester.pumpAndSettle();

        if (failApply) {
          expect(find.text('The lineup could not be saved.'), findsOneWidget);
          await tester.tap(find.text('Back to review'));
          await tester.pumpAndSettle();
          expect(tester.widget<CheckboxListTile>(consent).value, isTrue);
          expect(
            tester
                .widget<LineupSegmentedControl<bool>>(
                  find.byKey(const ValueKey('missing-source-choice-missing')),
                )
                .selected,
            {true},
          );
        } else {
          expect(find.text('Choose channels'), findsOneWidget);
        }

        controller.completeChannelSetup();
        await tester.pumpAndSettle();
        await controller.enterChannelSetup();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('library-selection-list')),
          findsOneWidget,
        );
        expect(find.text('3 usable libraries selected'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('setup-switch-server')));
        await tester.pumpAndSettle();
        expect(controller.stage, SetupStage.servers);
        await controller.enterChannelSetup();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('library-selection-list')),
          findsOneWidget,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('NAV-I2 actual Applying save claims repeated Back until commit', (
    tester,
  ) async {
    final fixture = await _createBoundarySetup();
    addTearDown(fixture.controller.dispose);
    var completions = 0;
    await _pump(
      tester,
      fixture.controller,
      isTv: true,
      onView: () => completions++,
    );
    await _advanceToReview(tester);
    final saves = fixture.store.saveCalls;
    fixture.store.blockNext(fail: false);
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await fixture.store.saveStarted.future;
    await tester.pump();
    final state = tester.state<UpstreamChannelSetupViewState>(
      find.byType(UpstreamChannelSetupView),
    );
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isTrue);
    await tester.pump();
    expect(find.text('Creating your lineup…'), findsOneWidget);
    expect(fixture.controller.channels, isEmpty);
    expect(completions, 0);
    expect(fixture.store.saveCalls, saves + 1);
    fixture.store.releaseBlockedSave();
    await tester.pumpAndSettle();
    expect(fixture.controller.channels, isNotEmpty);
    expect(fixture.store.saveCalls, saves + 1);
    expect(completions, 0);
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isTrue);
    expect(completions, 1);
    expect(fixture.store.saveCalls, saves + 1);
  });

  testWidgets('NAV-I2 Configure Back returns to Libraries', (tester) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller, isTv: true);
    await _advanceToConfigure(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
      reason: 'Configure Back should return to Libraries',
    );
  });

  testWidgets('NAV-I2 Review and Failed Back return to their owners', (
    tester,
  ) async {
    final reviewController = _SetupController();
    addTearDown(reviewController.dispose);
    await _pump(tester, reviewController, isTv: true);
    await _advanceToReview(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    final failedController = _SetupController(failApply: true);
    addTearDown(failedController.dispose);
    await _pump(tester, failedController, isTv: true);
    await _advanceToReview(tester);
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pumpAndSettle();
    expect(find.text('We couldn’t create your lineup'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Review channels'), findsWidgets);
  });

  testWidgets(
    'Back to review restores the tab and search after a failed save',
    (tester) async {
      final controller = _SetupController(
        channels: [_missingChannel],
        failApply: true,
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToReview(tester);

      Future<void> reveal(Finder target) => tester.scrollUntilVisible(
        target,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('channel-setup-review-roster')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final search = find.byKey(const ValueKey('channel-setup-review-search'));
      await reveal(search);
      await tester.enterText(search, '90');
      await tester.pumpAndSettle();
      expect(find.text('No matching channels'), findsOneWidget);
      final unchanged = find.text('Unchanged 1');
      await tester.tap(unchanged);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('review-channel-missing'));
      await reveal(row);
      expect(row, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t update your lineup'), findsOneWidget);
      expect(controller.applyCalls, 1);
      await tester.tap(find.text('Back to review'));
      await tester.pumpAndSettle();
      await reveal(search);

      final tab = find
          .ancestor(
            of: unchanged,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected != null,
            ),
          )
          .first;
      expect(tester.widget<Semantics>(tab).properties.selected, isTrue);
      expect(tester.widget<TextField>(search).controller!.text, '90');
      await reveal(row);
      expect(row, findsOneWidget);
    },
  );

  for (final tv in [false, true]) {
    testWidgets(
      'Library explicit footer action labels follow focus ink TV=$tv',
      (tester) async {
        final controller = _SetupController(
          blockScan: true,
          scenario: const LineupScenario(channelSetupCanCancel: true),
        );
        final strategy = FocusManager.instance.highlightStrategy;
        try {
          FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.alwaysTouch;
          await _pump(tester, controller, isTv: tv);
          Future<void> checkLabel(String label) async {
            final text = find.text(label);
            expect(text, findsOneWidget);
            final element = tester.element(text);
            final originalStyle = tester.widget<Text>(text).style!;
            final originalInk = originalStyle.color;
            final node = Focus.of(element);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
            node.requestFocus();
            await tester.pumpAndSettle();
            expect(node.hasPrimaryFocus, isTrue);
            final richText = tester.widget<RichText>(
              find.descendant(of: text, matching: find.byType(RichText)),
            );
            expect(
              richText.text.style?.color,
              tv
                  ? LineupTheme.of(tester.element(text)).primaryText
                  : originalInk,
            );
            expect(
              tester.widget<Text>(text).style!.fontSize,
              originalStyle.fontSize,
            );
            expect(tester.element(text), same(element));
            node.unfocus();
            await tester.pumpAndSettle();
            expect(tester.widget<Text>(text).style!.color, originalInk);
          }

          await checkLabel('Switch server');
          await checkLabel('Cancel');
          await tester.tap(
            find.byKey(const ValueKey('scan-selected-libraries')),
          );
          await tester.pump();
          await checkLabel('Cancel scan');
          controller.cancelLibraryScan();
          await tester.pumpAndSettle();
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
          FocusManager.instance.highlightStrategy = strategy;
        }
      },
    );
  }
  testWidgets(
    'TV conditional variant selection preserves its trigger element and focus',
    (tester) async {
      final controller = _SetupController();
      try {
        await tester.runAsync(loadPinnedTestFonts);
        await _pump(tester, controller, isTv: true);
        await _openPlaybackControls(tester);
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged!(
          true,
        );
        await tester.pumpAndSettle();
        final field = _setupField<PlaybackMode?>('Different playback mode');
        await tester.ensureVisible(field);
        final element = tester.element(field);
        final node = tester
            .widget<Focus>(
              find.descendant(
                of: field,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Focus &&
                      widget.focusNode?.debugLabel ==
                          'DropdownButton<PlaybackMode?>',
                ),
              ),
            )
            .focusNode!;
        node.requestFocus();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        node.requestFocus();
        await tester.pumpAndSettle();
        expect(
          node.hasPrimaryFocus,
          isTrue,
          reason: 'The actual variant trigger owns the key',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(find.byType(LineupDropdownMenuRow), findsWidgets);
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DropdownButtonFormField<PlaybackMode?>>(field)
              .initialValue,
          PlaybackMode.block,
        );
        expect(tester.element(field), same(element));
        expect(node.hasFocus, isTrue);
        expect(find.text('Extra block size'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        tester.view.reset();
      }
    },
  );
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets('semantic failure leaves keep focused contrast: $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final tv = platform == TargetPlatform.android;
      final controller = _SetupController(mixedScan: true);
      try {
        await _pump(tester, controller, isTv: tv);
        await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
        await tester.pumpAndSettle();
        final status = find.text('Couldn’t scan');
        expect(status, findsOneWidget);
        final element = tester.element(status);
        final baseError = Theme.of(element).colorScheme.error;
        Color? ink(Finder text) => tester
            .widget<RichText>(
              find.descendant(of: text, matching: find.byType(RichText)),
            )
            .text
            .style
            ?.color;
        expect(ink(status), baseError);
        final row = find.byKey(const ValueKey('library-row-archive'));
        await tester.ensureVisible(row);
        final rowFocus = Focus.of(tester.element(status));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        rowFocus.requestFocus();
        await tester.pumpAndSettle();
        expect(ink(status), baseError);
        final retry = find.byKey(const ValueKey('retry-library-archive'));
        final retryLeaf = find.descendant(
          of: retry,
          matching: find.text('Retry'),
        );
        Focus.of(tester.element(retryLeaf)).requestFocus();
        await tester.pumpAndSettle();
        expect(ink(status), tv ? const Color(0xFF090806) : baseError);
        expect(tester.element(status), same(element));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(ink(status), baseError);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets(
      'limit dropdown trigger and menu use legible focus ink: $platform',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final controller = _SetupController();
        final tv = platform == TargetPlatform.android;
        final focusStrategy = FocusManager.instance.highlightStrategy;
        if (tv) {
          FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.alwaysTouch;
        }
        try {
          await tester.runAsync(loadPinnedTestFonts);
          await _pump(tester, controller, isTv: tv);
          if (!tv) tester.view.physicalSize = const Size(1920, 1080);
          await _advanceToConfigure(tester);
          await tester.tap(find.byKey(const ValueKey('configure-section-2')));
          await tester.pumpAndSettle();
          final dropdown = find.byKey(const ValueKey('rules-maximum'));
          await tester.ensureVisible(dropdown);
          await tester.pumpAndSettle();
          final element = tester.element(dropdown);
          final roles = LineupTheme.of(element);
          Finder label() =>
              find.descendant(of: dropdown, matching: find.text('200'));
          Color? ink(Finder text) {
            final widget = tester.widget<Text>(text);
            return DefaultTextStyle.of(tester.element(text)).style
                .merge(widget.style)
                .color;
          }

          expect(ink(label()), roles.primaryText);
          final closedElement = tester.element(label());
          final node = tester
              .widget<InkWell>(
                find.descendant(of: dropdown, matching: find.byType(InkWell)),
              )
              .focusNode!;
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          node.requestFocus();
          await tester.pumpAndSettle();
          expect(node.hasPrimaryFocus, isTrue);
          expect(ink(label()), tv ? roles.onFocus : roles.primaryText);
          final icon = find.descendant(
            of: dropdown,
            matching: find.byIcon(Icons.arrow_drop_down),
          );
          expect(
            tester.widget<Icon>(icon).color ??
                IconTheme.of(tester.element(icon)).color,
            tv ? roles.focusSecondaryText : Colors.white70,
          );
          expect(tester.element(label()), same(closedElement));
          expect(tester.element(dropdown), same(element));
          void expectWholeValue(Finder finder) {
            final label = tester.widget<Text>(finder);
            expect(label.maxLines, 1);
            expect(label.softWrap, isFalse);
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: finder, matching: find.byType(RichText)),
            );
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(
              paragraph.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(paragraph.size.width + .01),
              reason: label.data,
            );
          }

          if (!tv) expectWholeValue(label());
          await tester.sendKeyEvent(
            tv ? LogicalKeyboardKey.select : LogicalKeyboardKey.enter,
          );
          await tester.pumpAndSettle();
          final unfocusedMenuLabel = find.text('50').last;
          expect(
            LineupTheme.of(tester.element(unfocusedMenuLabel)).primaryText,
            roles.primaryText,
            reason: 'Field focus ink must not be captured by the popup',
          );
          for (final value in [50, 100, 200, 300, 500, 750, 1000]) {
            final text = find.text('$value').last;
            expect(ink(text), LineupTheme.of(tester.element(text)).primaryText);
          }
          if (tv) {
            final last = tester.element(find.text('1000').last);
            for (var n = 0; n < 4; n++) {
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
              await tester.pumpAndSettle();
            }
            expect(ink(find.text('1000').last), roles.onFocus);
            expect(ink(find.text('200').last), roles.primaryText);
            expect(tester.element(find.text('1000').last), same(last));
            await tester.sendKeyEvent(LogicalKeyboardKey.select);
            await tester.pumpAndSettle();
            expect(tester.widget<DropdownButton<int>>(dropdown).value, 1000);
          } else {
            for (final value in ['200', '1000']) {
              expectWholeValue(find.text(value).last);
            }
            await tester.tap(find.text('1000').last);
            await tester.pumpAndSettle();
            expectWholeValue(
              find.descendant(of: dropdown, matching: find.text('1000')),
            );
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
          FocusManager.instance.highlightStrategy = focusStrategy;
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  for (final textScale in [1.0, 1.3]) {
    testWidgets(
      'TV limit dropdown accounts for all trigger and menu chrome: text=$textScale',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        final controller = _SetupController();
        try {
          await tester.runAsync(loadPinnedTestFonts);
          await _pump(tester, controller, isTv: true);
          await _advanceToConfigure(tester);
          await tester.tap(find.byKey(const ValueKey('configure-section-2')));
          await tester.pumpAndSettle();
          void fits(Finder text) {
            final element = tester.element(text);
            final widget = tester.widget<Text>(text);
            final painter = TextPainter(
              text: TextSpan(
                text: widget.data,
                style: DefaultTextStyle.of(element).style.merge(widget.style),
              ),
              textScaler: MediaQuery.textScalerOf(element),
              textDirection: Directionality.of(element),
            )..layout();
            final paragraph = tester.renderObject<RenderParagraph>(text);
            expect(
              paragraph.size.width + .01,
              greaterThanOrEqualTo(painter.width),
              reason: 'Complete ${widget.data} must fit',
            );
            expect(
              paragraph.size.height,
              lessThanOrEqualTo(painter.height + .01),
              reason: '${widget.data} must stay single line',
            );
            painter.dispose();
          }

          for (final (name, choices) in [
            ('rules-maximum', [50, 100, 200, 300, 500, 750, 1000]),
            ('rules-minimum', [1, 5, 10, 20, 50]),
          ]) {
            final dropdown = find.byKey(ValueKey(name));
            await tester.ensureVisible(dropdown);
            await tester.pumpAndSettle();
            for (final value in choices) {
              await tester.tap(dropdown);
              await tester.pumpAndSettle();
              for (final option in choices) {
                fits(find.text('$option').last);
              }
              await tester.tap(find.text('$value').last);
              await tester.pumpAndSettle();
              fits(
                find.descendant(of: dropdown, matching: find.text('$value')),
              );
            }
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  testWidgets(
    'TV playback cards leave the radio group vertically using remote keys',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final strategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      final controller = _SetupController();
      try {
        await tester.runAsync(loadPinnedTestFonts);
        await _pump(tester, controller, isTv: true);
        await _advanceToConfigure(tester);
        final section = find.byKey(const ValueKey('configure-section-1'));
        await tester.tap(section);
        await tester.pumpAndSettle();
        final label = find.descendant(
          of: section,
          matching: find.text('Playback order'),
        );
        // Fixture entry only. All subsequent movement is remote-only.
        Focus.of(tester.element(label)).requestFocus();
        await tester.pumpAndSettle();
        Future<void> key(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        bool inRadio() =>
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<RawRadio<PlaybackMode>>() !=
            null;
        await key(LogicalKeyboardKey.arrowRight);
        expect(
          FocusManager.instance.primaryFocus!.debugLabel,
          'Setup playback shuffle',
        );
        await key(LogicalKeyboardKey.arrowRight);
        expect(
          FocusManager.instance.primaryFocus!.debugLabel,
          'Setup playback sequential',
        );
        await key(LogicalKeyboardKey.arrowRight);
        expect(
          FocusManager.instance.primaryFocus!.debugLabel,
          'Setup playback block',
        );
        await key(LogicalKeyboardKey.select);
        expect(find.text('Include specials'), findsOneWidget);
        await key(LogicalKeyboardKey.arrowDown);
        expect(inRadio(), isFalse, reason: 'Down must leave the radio group');
        await key(LogicalKeyboardKey.arrowDown);
        expect(inRadio(), isFalse);
        expect(
          Focus.of(tester.element(find.text('Back to libraries')))
              .hasPrimaryFocus,
          isTrue,
        );
        await key(LogicalKeyboardKey.select);
        expect(
          find.byKey(const ValueKey('library-selection-list')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        tester.view.reset();
        FocusManager.instance.highlightStrategy = strategy;
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets(
      'playback card tracks actual focus independently of toggleable highlight: $platform',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final strategy = FocusManager.instance.highlightStrategy;
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        final tv = platform == TargetPlatform.android;
        final controller = _SetupController();
        try {
          await _pump(tester, controller, isTv: tv);
          await _advanceToConfigure(tester);
          await tester.tap(find.byKey(const ValueKey('configure-section-1')));
          await tester.pumpAndSettle();
          final shuffle = find.byKey(const ValueKey('setup-playback-shuffle'));
          final sequential = find.byKey(
            const ValueKey('setup-playback-sequential'),
          );
          final element = tester.element(sequential);
          final radio = tester.widget<RawRadio<PlaybackMode>>(sequential);
          final roles = LineupTheme.of(tester.element(shuffle));
          final selectedNode = tester
              .widget<RawRadio<PlaybackMode>>(shuffle)
              .focusNode;
          // Enter through the section's real focus target, then move with D-pad.
          selectedNode.requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pumpAndSettle();
          expect(radio.focusNode.hasPrimaryFocus, isTrue);
          expect(
            (tester.state(sequential) as ToggleableStateMixin).states.contains(
              WidgetState.focused,
            ),
            isFalse,
          );
          final paint = _cardPaint(tester, sequential);
          expect(
            (paint.decoration as BoxDecoration).color,
            tv ? roles.focusedSurface : roles.elevatedSurface,
          );
          final title = tester.widget<Text>(
            find.descendant(of: sequential, matching: find.text('In order')),
          );
          expect(title.style!.color, tv ? roles.onFocus : roles.primaryText);
          expect(paint.foregroundDecoration, isNull);
          expect(tester.element(sequential), same(element));
          // Selection can change separately; moving back must repaint focus,
          // even while the selected sequential card remains selected.
          selectedNode.requestFocus();
          await tester.pumpAndSettle();
          expect(selectedNode.hasPrimaryFocus, isTrue);
          expect(
            (_cardPaint(tester, sequential).decoration as BoxDecoration).color,
            roles.elevatedSurface,
          );
          expect(
            (_cardPaint(tester, shuffle).decoration as BoxDecoration).color,
            tv ? roles.focusedSurface : roles.primarySurface,
          );
          final focused = FocusManager.instance.primaryFocus;
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(0, 0));
          await mouse.moveTo(const Offset(1, 1));
          await tester.pumpAndSettle();
          expect(
            (_cardPaint(tester, shuffle).decoration as BoxDecoration).color,
            roles.primarySurface,
          );
          expect(FocusManager.instance.primaryFocus, same(focused));
          expect(tester.element(sequential), same(element));
          await mouse.removePointer();
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
          FocusManager.instance.highlightStrategy = strategy;
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      'source-order row retains focus and hover backgrounds: $platform',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final tv = platform == TargetPlatform.android;
        final controller = _SetupController();
        try {
          await _pump(tester, controller, isTv: tv);
          await _advanceToConfigure(tester);
          await tester.tap(find.byKey(const ValueKey('configure-section-2')));
          await tester.pumpAndSettle();
          final row = find.byKey(const ValueKey('source-order-recentlyAdded'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          final action = find.descendant(
            of: row,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton && widget.tooltip == 'Move later',
            ),
          );
          final focus = tester.widget<IconButton>(action).focusNode!;
          final roles = LineupTheme.of(tester.element(row));
          Color? background() =>
              (tester.widget<DecoratedBox>(row).decoration as BoxDecoration)
                  .color;
          focus.requestFocus();
          await tester.pumpAndSettle();
          expect(background(), Colors.transparent);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          focus.requestFocus();
          await tester.pumpAndSettle();
          expect(
            background(),
            tv ? roles.focusedSurface : roles.primarySurface,
          );
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(0, 0));
          await mouse.moveTo(const Offset(1, 1));
          await tester.pumpAndSettle();
          expect(background(), Colors.transparent);
          expect(focus.hasPrimaryFocus, isTrue);
          await mouse.moveTo(tester.getCenter(row));
          await tester.pumpAndSettle();
          expect(background(), roles.primarySurface);
          expect(focus.hasPrimaryFocus, isTrue);
          await mouse.removePointer();
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  for (final tv in [false, true]) {
    testWidgets(
      'Configure entry gives TV first rail focus without an extra key TV=$tv',
      (tester) async {
        final controller = _SetupController();
        try {
          await tester.runAsync(loadPinnedTestFonts);
          await _pump(tester, controller, isTv: tv);
          await tester.pumpAndSettle();
          Future<void> activate(Finder button) async {
            final label = find
                .descendant(of: button, matching: find.byType(Text))
                .first;
            for (
              var i = 0;
              i < 80 && !Focus.of(tester.element(label)).hasFocus;
              i++
            ) {
              await tester.sendKeyEvent(LogicalKeyboardKey.tab);
              await tester.pumpAndSettle();
            }
            expect(Focus.of(tester.element(label)).hasFocus, isTrue);
            await tester.sendKeyEvent(LogicalKeyboardKey.select);
            await tester.pumpAndSettle();
          }

          void expectEntry() {
            final rail = find.byKey(const ValueKey('configure-section-0'));
            final label = find.descendant(
              of: rail,
              matching: find.text('Channel sources'),
            );
            expect(Focus.of(tester.element(label)).hasPrimaryFocus, tv);
            if (tv) {
              final button = tester.widget<TextButton>(
                find.descendant(of: rail, matching: find.byType(TextButton)),
              );
              expect(
                button.style!.backgroundColor!.resolve({WidgetState.focused}),
                LineupTheme.of(tester.element(rail)).focusedSurface,
              );
            }
          }

          await activate(find.byKey(const ValueKey('scan-selected-libraries')));
          expectEntry();
          await activate(find.byKey(const ValueKey('review-channels')));
          expect(find.text('Back to channels'), findsOneWidget);
          await activate(find.widgetWithText(TextButton, 'Back to channels'));
          expectEntry();
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
        }
      },
    );
  }
  for (final existing in [false, true]) {
    testWidgets(
      'TV Setup has a fixed footer and an initially complete Review row existing=$existing',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await tester.runAsync(loadPinnedTestFonts);
          final controller = _SetupController(
            channels: existing ? [_missingChannel] : [],
          );
          addTearDown(controller.dispose);
          await _pump(tester, controller, isTv: true);
          await _advanceToConfigure(tester);
          final configuration = find.byKey(
            const ValueKey('channel-configuration'),
          );
          expect(
            find.ancestor(of: configuration, matching: find.byType(Scrollable)),
            findsNothing,
          );
          final reviewButton = find.byKey(const ValueKey('review-channels'));
          final footerBounds = tester.getRect(reviewButton);
          expect(
            footerBounds.bottom,
            inInclusiveRange(540 - 48 * .5, 540 - 24 * .5),
          );
          await tester.drag(configuration, const Offset(0, -3000));
          await tester.pumpAndSettle();
          expect(tester.getRect(reviewButton), footerBounds);
          await tester.tap(reviewButton);
          await tester.pumpAndSettle();
          final roster = find.byKey(
            const ValueKey('channel-setup-review-roster'),
          );
          final row = find
              .byWidgetPredicate(
                (widget) =>
                    widget.key is ValueKey<String> &&
                    (widget.key as ValueKey<String>).value.startsWith(
                      'review-channel-',
                    ),
              )
              .first;
          final viewport = tester.getRect(roster);
          final rowBounds = tester.getRect(row);
          expect(rowBounds.top, greaterThanOrEqualTo(viewport.top));
          expect(rowBounds.bottom, lessThanOrEqualTo(viewport.bottom));
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          tester.view.reset();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  testWidgets('empty library recovery exposes quiet Sign out', (tester) async {
    final controller = _SetupController(
      scenario: LineupScenario(libraries: const []),
    );
    addTearDown(controller.dispose);
    var signOutCalls = 0;
    Widget buildSetup() => MaterialApp(
      builder: (context, child) =>
          LineupCanvas.builder(context, LineupFocusScope(child: child!)),
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      home: UpstreamChannelSetupView(
        controller: controller,
        onRequestLogout: () async {
          signOutCalls++;
        },
      ),
    );
    Future<void> pumpSetup() async {
      await tester.pumpWidget(buildSetup());
      await tester.pumpAndSettle();
    }

    await pumpSetup();

    expect(find.text('No movie or show libraries found'), findsOneWidget);
    expect(find.text('Switch server'), findsOneWidget);
    final signOut = find.widgetWithText(TextButton, 'Sign out');
    expect(signOut, findsOneWidget);
    expect(tester.widget<TextButton>(signOut).onPressed, isNotNull);
    controller.fixtureActor.present(LineupPresentation(busy: true));
    controller.notifyListeners();
    await pumpSetup();
    expect(tester.widget<TextButton>(signOut).onPressed, isNull);
    controller.fixtureActor.present(LineupPresentation(busy: false));
    controller.notifyListeners();
    await pumpSetup();
    expect(tester.widget<TextButton>(signOut).onPressed, isNotNull);
    await tester.tap(signOut);
    expect(signOutCalls, 1);
  });
  for (final index in [0, 1, 2]) {
    testWidgets(
      'TV playback card $index escapes upward without changing selection',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final controller = _SetupController();
        try {
          await tester.runAsync(loadPinnedTestFonts);
          await _pump(tester, controller, isTv: true);
          await _advanceToConfigure(tester);
          final section = find.byKey(const ValueKey('configure-section-1'));
          await tester.tap(section);
          await tester.pumpAndSettle();
          Focus.of(
            tester.element(
              find.descendant(
                of: section,
                matching: find.text('Playback order'),
              ),
            ),
          ).requestFocus();
          await tester.pumpAndSettle();
          for (var n = 0; n <= index; n++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pumpAndSettle();
          }
          final cards = [
            for (final mode in PlaybackMode.values)
              find.byKey(ValueKey('setup-playback-${mode.name}')),
          ];
          List<bool> selection() => [
            for (final card in cards)
              (tester.state(card) as ToggleableStateMixin).states.contains(
                WidgetState.selected,
              ),
          ];
          final before = selection();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          expect(
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<RawRadio<PlaybackMode>>(),
            isNull,
          );
          expect(selection(), before);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          tester.view.reset();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets(
    'Mini-marathon counts exclude specials-only sources until enabled',
    (tester) async {
      final controller = _SetupController(
        media: [
          for (var i = 0; i < 5; i++)
            PlexMediaItem(
              id: 'special-$i',
              title: 'Special',
              type: 'episode',
              duration: const Duration(minutes: 20),
              libraryId: 'shows',
              grandparentRatingKey: 'show',
              seasonNumber: 0,
              episodeNumber: i,
              collections: const ['Collection'],
              parts: [PlexMediaPart(path: '/parts/$i')],
            ),
        ],
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToConfigure(tester);
      final recent = find.widgetWithText(CheckboxListTile, 'Recently Added');
      await tester.ensureVisible(recent);
      await tester.tap(recent);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('configure-section-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup-playback-block')));
      await tester.pumpAndSettle();
      final summary = find.byKey(
        const ValueKey('configuration-allocation-summary'),
      );
      expect(
        find.descendant(of: summary, matching: find.text('0')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('review-channels')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('Channel limit reached'), findsNothing);

      final specials = find.widgetWithText(
        CheckboxMenuButton,
        'Include specials',
      );
      await tester.ensureVisible(specials);
      await tester.tap(specials);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: summary, matching: find.text('1')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('review-channels')))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('configure-section-0')));
      await tester.pumpAndSettle();
      final collections = find.widgetWithText(CheckboxListTile, 'Collections');
      expect(
        find.descendant(of: collections, matching: find.text('1 channel')),
        findsOneWidget,
      );
    },
  );

  for (final partial in [false, true]) {
    testWidgets(
      'Playlists ${partial ? 'partial' : 'unavailable'} supports retry',
      (tester) async {
        final controller = _SetupController(
          playlistUnavailable: !partial,
          playlistFailures: partial ? {'one', 'two'} : {},
          playlists: partial ? [_workingPlaylist] : [],
        );
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToConfigure(tester);
        await tester.ensureVisible(find.text('Playlists'));
        expect(
          find.text(
            partial
                ? '2 playlists unavailable · Retry'
                : 'Playlists unavailable · Retry',
          ),
          findsOneWidget,
        );
        final tile = find.widgetWithText(CheckboxListTile, 'Playlists');
        expect(
          find.descendant(
            of: tile,
            matching: find.text(partial ? '1 channel' : '0 channels'),
          ),
          findsOneWidget,
        );
        final retry = find.byKey(const ValueKey('retry-discovery-playlists'));
        expect(
          tester
              .getTopLeft(
                find.descendant(
                  of: retry,
                  matching: find.byIcon(Icons.refresh),
                ),
              )
              .dx,
          closeTo(
            tester
                .getTopLeft(
                  find.text('Create channels from your Plex playlists.'),
                )
                .dx,
            0.01,
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('retry-discovery-playlists')),
        );
        await tester.pumpAndSettle();
        expect(controller.rowRetryIds, {'movies', 'shows', 'archive'});
        expect(
          find.byKey(const ValueKey('retry-discovery-playlists')),
          findsNothing,
        );
      },
    );
  }
  for (final (navigate, succeeds) in [
    (true, true),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'Playlists held retry (navigate=$navigate, success=$succeeds)',
      (tester) async {
        final controller = _SetupController(playlistUnavailable: true)
          ..retryGate = Completer<bool>();
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToConfigure(tester);
        final commits = controller.commitCalls;
        final review = find.byKey(const ValueKey('review-channels'));
        final reviewCallback = tester.widget<FilledButton>(review).onPressed!;
        final retry = find.byKey(const ValueKey('retry-discovery-playlists'));
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pump();
        final pendingReview = tester.widget<FilledButton>(review).onPressed;
        if (!navigate) reviewCallback();
        await tester.pump();
        final stayedOnConfigure = find
            .text('Choose channels')
            .evaluate()
            .isNotEmpty;
        if (navigate && stayedOnConfigure) {
          await tester.tap(find.text('Back to libraries'));
          await tester.pump();
          expect(
            tester
                .widget<TextButton>(
                  find.widgetWithText(TextButton, 'Cancel scan'),
                )
                .onPressed,
            isNotNull,
          );
          expect(
            tester
                .widget<TextButton>(
                  find.widgetWithText(TextButton, 'Switch server'),
                )
                .onPressed,
            isNotNull,
          );
        }
        controller.retryGate!.complete(succeeds);
        await tester.pumpAndSettle();

        if (navigate) {
          expect(
            find.byKey(const ValueKey('library-selection-list')),
            findsOneWidget,
          );
          expect(controller.commitCalls, commits);
          if (succeeds) {
            await tester.tap(
              find.byKey(const ValueKey('continue-ready-libraries')),
            );
            await tester.pumpAndSettle();
            expect(find.text('Choose channels'), findsOneWidget);
            expect(controller.commitCalls, commits + 1);
          }
        } else {
          expect((pendingReview, stayedOnConfigure), (null, true));
          expect(find.text('Choose channels'), findsOneWidget);
          expect(controller.commitCalls, commits + 1);
        }
      },
    );
  }
  testWidgets('Playlists held commit publishes without moving Libraries', (
    tester,
  ) async {
    final controller = _SetupController(playlistUnavailable: true);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToConfigure(tester);
    final commits = controller.commitCalls;
    controller.commitGate = Completer<void>();

    final retry = find.byKey(const ValueKey('retry-discovery-playlists'));
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pump();
    expect(controller.commitCalls, commits + 1);
    await tester.tap(find.text('Back to libraries'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
    );

    controller.commitGate!.complete();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('library-selection-list')),
      findsOneWidget,
    );
    expect(controller.commitCalls, commits + 1);
    expect(controller.selectedLibraryIds, {'movies', 'shows', 'archive'});
  });

  for (final failure in [null, ...PlexCollectionFailure.values]) {
    final unavailable = failure != null;
    final scale = failure?.isScaleLimit == true;
    testWidgets('Collections $failure supports recovery', (tester) async {
      final controller = _SetupController(
        collectionDiscovery: failure == null ? {} : {'movies': failure},
        media: unavailable ? _media : _partialMedia,
        collectionFailures: unavailable
            ? {}
            : {
                'movies': {'Failed collection'},
              },
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToConfigure(tester);
      await tester.ensureVisible(find.text('Collections'));
      expect(
        find.text(
          scale
              ? 'Collection limit exceeded in 1 library · Rescan'
              : unavailable
              ? 'Collections unavailable in 1 library · Retry'
              : '1 collection unavailable · Retry',
        ),
        findsOneWidget,
      );
      final tile = find.widgetWithText(CheckboxListTile, 'Collections');
      expect(
        find.descendant(
          of: tile,
          matching: find.text(unavailable ? '0 channels' : '1 channel'),
        ),
        findsOneWidget,
      );
      final retry = find.byKey(const ValueKey('retry-discovery-collections'));
      expect(
        tester
            .getTopLeft(
              find.descendant(of: retry, matching: find.byIcon(Icons.refresh)),
            )
            .dx,
        closeTo(
          tester
              .getTopLeft(
                find.text(
                  'Create channels from collections in each selected library.',
                ),
              )
              .dx,
          0.01,
        ),
      );
      await tester.tap(
        find.byKey(const ValueKey('retry-discovery-collections')),
      );
      await tester.pumpAndSettle();
      expect(controller.rowRetryIds, {'movies'});
      expect(controller.collectionDiscoveryFailures, isEmpty);
      expect(
        find.textContaining(
          'Reduce the collection inventory in Plex before rescanning',
        ),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('retry-discovery-collections')),
        findsNothing,
      );
    });
  }
  for (final failure in [
    PlexCollectionFailure.listingLimitExceeded,
    PlexCollectionFailure.memberLimitExceeded,
  ]) {
    testWidgets(
      'Choose libraries explains $failure and preserves saved channels',
      (tester) async {
        final controller = _SetupController(
          collectionDiscovery: {'movies': failure},
          channels: [_missingChannel],
        );
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
        await tester.pumpAndSettle();
        expect(find.text('Choose libraries'), findsOneWidget);
        expect(
          find.textContaining(
            'Reduce the collection inventory in Plex before rescanning',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('100000'), findsOneWidget);
        expect(find.text('Rescan after Plex changes'), findsWidgets);
        final movies = find.byKey(const ValueKey('library-row-movies'));
        final movieCheckbox = find.descendant(
          of: movies,
          matching: find.byType(Checkbox),
        );
        expect(tester.widget<Checkbox>(movieCheckbox).value, isFalse);
        expect(tester.widget<Checkbox>(movieCheckbox).onChanged, isNull);
        expect(
          find.descendant(of: movies, matching: find.text('6 items checked')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: movies, matching: find.textContaining('Ready')),
          findsNothing,
        );
        expect(controller.channels.single.id, _missingChannel.id);
        expect(
          controller.isGeneratedSourceConfirmedGone(_missingChannel),
          isFalse,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('retry-library-movies')),
        );
        await tester.tap(find.byKey(const ValueKey('retry-library-movies')));
        await tester.pumpAndSettle();
        expect(controller.collectionDiscoveryFailures, isEmpty);
        expect(
          find.textContaining(
            'Reduce the collection inventory in Plex before rescanning',
          ),
          findsNothing,
        );
        expect(find.text('Choose channels'), findsOneWidget);
        expect(controller.channels.single.id, _missingChannel.id);
        await tester.tap(find.text('Back to libraries'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: movies,
            matching: find.text('Ready · 6 items checked'),
          ),
          findsOneWidget,
        );
        expect(tester.widget<Checkbox>(movieCheckbox).value, isTrue);
        expect(tester.widget<Checkbox>(movieCheckbox).onChanged, isNotNull);
      },
    );
  }
  testWidgets('append review reports existing sources skipped', (tester) async {
    final existing = materializeChannelPlan(
      proposals: buildChannelProposals(
        libraries: _libraries,
        items: _media,
        strategies: {BuilderStrategy.genres},
        minimumItems: 5,
      ),
      existing: [],
      mode: ChannelBuildMode.replace,
      anchor: DateTime.utc(2026),
    ).channels;
    final controller = _SetupController(channels: existing);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);
    await tester.tap(find.text('Add as new channels'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Keep existing channel numbers. The chosen order applies to the new channels only.',
      ),
      findsOneWidget,
    );
    expect(find.text('3 already in your lineup'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('back-to-configure')));
    await tester.pumpAndSettle();
    for (final strategy in BuilderStrategy.values.where(
      (strategy) => strategy != BuilderStrategy.genres,
    )) {
      final tile = find.widgetWithText(
        CheckboxListTile,
        builderStrategyLabels[strategy]!,
      );
      final label = find.descendant(
        of: tile,
        matching: find.text(builderStrategyLabels[strategy]!),
      );
      await tester.ensureVisible(label);
      await tester.pumpAndSettle();
      await tester.tap(label);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('review-channels')));
    await tester.pumpAndSettle();
    expect(find.text('3 already in your lineup'), findsOneWidget);
    expect(find.text('Your lineup is already up to date'), findsOneWidget);
  });
  testWidgets(
    'default keep preserves a missing generated source when applying',
    (tester) async {
      final controller = _SetupController(channels: [_missingChannel]);
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToReview(tester);
      await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
      await tester.pumpAndSettle();
      expect(controller.channels, contains(channelValue(_missingChannel)));
      expect(controller.applyCalls, 1);
    },
  );
  testWidgets('missing source defaults to keep and explicit remove applies', (
    tester,
  ) async {
    final controller = _SetupController(channels: [_missingChannel]);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);
    final choice = find.byKey(const ValueKey('missing-source-choice-missing'));
    await tester.ensureVisible(choice);
    expect(find.text('Source not found'), findsOneWidget);
    expect(tester.widget<LineupSegmentedControl<bool>>(choice).selected, {
      false,
    });
    await tester.tap(
      find.descendant(of: choice, matching: find.text('Remove')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<LineupSegmentedControl<bool>>(choice).selected, {
      true,
    });
    await tester.tap(
      find.byKey(const ValueKey('channel-setup-replace-confirmation')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pumpAndSettle();
    expect(
      controller.channels.any((channel) => channel.id == 'missing'),
      isFalse,
    );
  });
  testWidgets(
    'collection failure excludes unmatched channel from missing source review',
    (tester) async {
      final controller = _SetupController(channels: [_missingChannel]);
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToConfigure(tester);
      controller.collectionFailures = {
        'movies': {'Retired collection'},
      };
      await tester.tap(find.byKey(const ValueKey('review-channels')));
      await tester.pumpAndSettle();
      expect(find.text('Source not found'), findsNothing);
    },
  );
  testWidgets(
    'playlist and nested dependency failures never appear as missing sources',
    (tester) async {
      for (final unavailable in [false, true]) {
        final channel = Channel(
          id: 'missing-playlist',
          number: 90,
          name: 'Unavailable playlist',
          source: const MixedSource(
            sources: [
              PlaylistSource('failed'),
              LibrarySource(
                libraryId: 'movies',
                libraryType: PlexLibraryType.movie,
                filters: {
                  LibraryFilter.collection: ['Retired collection'],
                },
              ),
            ],
          ),
          playbackMode: PlaybackMode.shuffle,
          anchor: DateTime.utc(2026),
          shuffleSeed: 90,
          builderKey: 'missing-playlist',
        );
        final controller = _SetupController(channels: [channel]);
        await _pump(tester, controller);
        await _advanceToConfigure(tester);
        controller.playlistUnavailable = unavailable;
        controller.playlistFailures = unavailable ? {} : {'failed'};
        await tester.tap(find.byKey(const ValueKey('review-channels')));
        await tester.pumpAndSettle();
        expect(find.text('Source not found'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      }
    },
  );
  testWidgets('missing sources remain reviewable with no new proposals', (
    tester,
  ) async {
    final controller = _SetupController(channels: [_missingChannel]);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToConfigure(tester);
    for (final strategy in BuilderStrategy.values) {
      final tile = find.widgetWithText(
        CheckboxListTile,
        builderStrategyLabels[strategy]!,
      );
      final label = find.descendant(
        of: tile,
        matching: find.text(builderStrategyLabels[strategy]!),
      );
      await tester.ensureVisible(label);
      await tester.pumpAndSettle();
      await tester.tap(label);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('review-channels')));
    await tester.pumpAndSettle();
    expect(find.text('Source not found'), findsOneWidget);
  });
  testWidgets(
    '1366 canvas keeps setup stages reachable after interpolation retirement',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: UpstreamChannelSetupView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await _advanceToConfigure(tester);
      for (final section in [1, 2, 0]) {
        await tester.tap(find.byKey(ValueKey('configure-section-$section')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await tester.drag(
        find.byKey(const ValueKey('channel-configuration')),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('review-channels')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('apply-reviewed-lineup')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('setup bar and actions remain reachable with enlarged text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    expect(find.byType(LineupTopBar), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('scan-selected-libraries')),
    );
    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await tester.pumpAndSettle();
    expect(find.text('Choose channels'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('review-channels')));
    await tester.tap(find.byKey(const ValueKey('review-channels')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('apply-reviewed-lineup')),
    );
    expect(
      find.byKey(const ValueKey('apply-reviewed-lineup')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'library selection is tri-state and mixed scans continue ready rows',
    (tester) async {
      final controller = _SetupController(mixedScan: true);
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      expect(
        find.byKey(const ValueKey('select-all-libraries')),
        findsOneWidget,
      );
      expect(find.text('3 libraries selected'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Select all')).dx,
        closeTo(tester.getTopLeft(find.text('Movies').first).dx, .1),
      );
      await tester.tap(find.text('Shows'));
      await tester.pump();
      expect(find.text('2 libraries selected'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('select-all-libraries')),
            )
            .value,
        isNull,
      );

      await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
      await tester.pumpAndSettle();

      expect(find.text('1 usable library selected'), findsOneWidget);
      expect(find.text('Only Movies will be used.'), findsOneWidget);
      expect(find.text('Ready · 6 items checked'), findsOneWidget);
      expect(find.text('Couldn’t scan'), findsOneWidget);
      expect(find.text('Retry failed scans'), findsNothing);
      expect(find.text("Won't be used"), findsNothing);
      await tester.tap(find.byKey(const ValueKey('retry-library-archive')));
      await tester.pumpAndSettle();
      expect(controller.rowRetryIds, {'archive'});
      expect(controller.rowRetryInventory, {'movies', 'archive'});
      expect(find.text('1 usable library selected'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('continue-ready-libraries')),
        findsOneWidget,
      );
      await tester.tap(find.text('Movies').first);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('continue-ready-libraries')),
        findsNothing,
      );
      expect(find.text('Retry failed scans'), findsOneWidget);
      await tester.tap(find.text('Movies').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
      await tester.pumpAndSettle();
      expect(controller.committedIds, {'movies'});
      expect(find.byKey(const ValueKey('configure-section-0')), findsOneWidget);
      await tester.tap(find.text('Back to libraries'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Movies').first);
      await tester.pumpAndSettle();
      final commits = controller.commitCalls;
      controller.completeNextRowRetry = true;
      await tester.tap(find.byKey(const ValueKey('retry-library-archive')));
      await tester.pumpAndSettle();
      expect(
        find.text('The ready libraries could not be saved.'),
        findsNothing,
      );
      expect(controller.commitCalls, commits);
      expect(
        find.byKey(const ValueKey('library-selection-list')),
        findsOneWidget,
      );
      expect(find.text('0 usable libraries selected'), findsOneWidget);
    },
  );

  testWidgets(
    'Select all toggles only usable libraries and scan keeps hidden selections',
    (tester) async {
      final controller = _SetupController(mixedScan: true);
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
      await tester.pumpAndSettle();

      final check = find.byKey(const ValueKey('select-all-libraries'));
      expect(find.text('1 usable library selected'), findsOneWidget);
      expect(tester.widget<Checkbox>(check).value, isTrue);
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('0 usable libraries selected'), findsOneWidget);
      expect(
        find.text('Choose the libraries to build channels from.'),
        findsOneWidget,
      );
      expect(tester.widget<Checkbox>(check).value, isFalse);
      expect(
        find.byKey(const ValueKey('continue-ready-libraries')),
        findsNothing,
      );

      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('1 usable library selected'), findsOneWidget);
      expect(tester.widget<Checkbox>(check).value, isTrue);
      expect(find.text('Only Movies will be used.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('retry-library-archive')));
      await tester.pumpAndSettle();
      expect(controller.rowRetryInventory, {'movies', 'shows', 'archive'});
      await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
      await tester.pumpAndSettle();
      expect(controller.committedIds, {'movies'});
    },
  );

  testWidgets('the scan summary names the ready selected libraries', (
    tester,
  ) async {
    final controller = _SetupController()
      ..ready = {for (final library in _libraries) library.id}
      ..facts = {
        for (final library in _libraries)
          library.id: const LibraryScanFact(status: LibraryScanStatus.complete),
      }
      ..fixtureActor.reportScan(status: LibraryScanStatus.complete);
    addTearDown(controller.dispose);
    await _pump(tester, controller);

    expect(find.text('3 usable libraries selected'), findsOneWidget);
    expect(
      find.text('Only Movies, Shows, and Long Form Archive will be used.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('library-row-shows')));
    await tester.pumpAndSettle();
    expect(find.text('2 usable libraries selected'), findsOneWidget);
    expect(
      find.text('Only Movies and Long Form Archive will be used.'),
      findsOneWidget,
    );
  });

  testWidgets('failed libraries retain their recovery summary', (tester) async {
    final controller = _SetupController()
      ..retry = {for (final library in _libraries) library.id}
      ..facts = {
        for (final library in _libraries)
          library.id: const LibraryScanFact(
            status: LibraryScanStatus.transientFailure,
          ),
      }
      ..fixtureActor.reportScan(status: LibraryScanStatus.transientFailure);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    expect(find.text('0 usable libraries selected'), findsOneWidget);
    expect(
      find.text(
        'No libraries are ready. Retry failed scans or change your selection.',
      ),
      findsOneWidget,
    );
  });

  for (final required in [false, true]) {
    testWidgets(
      'Continue offers only committable sources and footer retry recovers (required=$required)',
      (tester) async {
        final channel = Channel(
          id: 'saved',
          number: 1,
          name: 'Saved',
          source: LibrarySource(
            libraryId: 'movies',
            libraryType: PlexLibraryType.movie,
            filters: required
                ? {
                    LibraryFilter.collection: ['Saved'],
                  }
                : {},
          ),
          playbackMode: PlaybackMode.sequential,
          anchor: DateTime.utc(2026),
          shuffleSeed: 1,
        );
        final c =
            _SetupController(
                channels: [channel],
                collectionFailures: {
                  'movies': {'Saved'},
                },
              )
              ..ready = {'movies', 'shows', 'archive'}
              ..facts = {
                for (final id in ['movies', 'shows', 'archive'])
                  id: const LibraryScanFact(status: LibraryScanStatus.complete),
              }
              ..fixtureActor.reportScan(status: LibraryScanStatus.complete);
        addTearDown(c.dispose);
        await _pump(tester, c);
        expect(
          find.text('Continue with ${required ? 2 : 3} libraries'),
          findsOneWidget,
        );
        expect(find.text('Scan again'), findsOneWidget);
        await tester.tap(find.text('Shows'));
        await tester.tap(find.text('Long Form Archive'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('continue-ready-libraries')),
          required ? findsNothing : findsOneWidget,
        );
        expect(find.text('Scan again'), findsOneWidget);
        if (required) {
          expect(
            find.text('Choose the libraries to build channels from.'),
            findsOneWidget,
          );
          expect(find.text("Won't be used"), findsNothing);
        }
        await tester.tap(
          find.byKey(
            ValueKey(
              required ? 'retry-failed-libraries' : 'retry-library-movies',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(c.footerRetries, 1);
        expect(c.committedIds, {'movies'});
        expect(find.text('Choose channels'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'required playlist failure offers Retry scan with retained library facts',
    (tester) async {
      final c =
          _SetupController(
              playlistFailures: {'saved'},
              channels: [
                Channel(
                  id: 'saved',
                  number: 1,
                  name: 'Saved',
                  source: const PlaylistSource('saved'),
                  playbackMode: PlaybackMode.sequential,
                  anchor: DateTime.utc(2026),
                  shuffleSeed: 1,
                ),
              ],
            )
            ..ready = {'movies', 'shows', 'archive'}
            ..facts = {
              for (final id in ['movies', 'shows', 'archive'])
                id: const LibraryScanFact(status: LibraryScanStatus.complete),
            }
            ..fixtureActor.reportScan(status: LibraryScanStatus.complete);
      addTearDown(c.dispose);
      await _pump(tester, c);
      expect(
        find.byKey(const ValueKey('continue-ready-libraries')),
        findsNothing,
      );
      expect(find.text('Retry scan'), findsOneWidget);
      expect(find.text('Scan again'), findsOneWidget);
      await tester.tap(find.text('Retry scan'));
      await tester.pumpAndSettle();
      expect(c.footerRetries, 1);
      expect(find.text('Choose channels'), findsOneWidget);
    },
  );

  testWidgets('cancelled scan keeps the selected libraries editable', (
    tester,
  ) async {
    final controller = _SetupController(blockScan: true);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    expect(find.text('3 libraries selected'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
    await controller.scanStarted.future;
    await tester.pump();
    expect(find.text('Cancel scan'), findsOneWidget);
    expect(find.text('3 libraries selected'), findsOneWidget);
    expect(
      tester
          .widget<Checkbox>(find.byKey(const ValueKey('select-all-libraries')))
          .onChanged,
      isNull,
    );
    await tester.tap(find.text('Cancel scan'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('continue-ready-libraries')),
      findsNothing,
    );
    expect(find.text('3 libraries selected'), findsOneWidget);
    expect(find.textContaining('Cancelled', skipOffstage: false), findsWidgets);
    expect(
      find.byKey(const ValueKey('scan-selected-libraries')),
      findsOneWidget,
    );
  });

  testWidgets('configure exposes the three approved sections and defaults', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToConfigure(tester);

    expect(find.byKey(const ValueKey('configure-section-0')), findsOneWidget);
    expect(find.text('200 generated channels'), findsNothing);
    final grouping = find.byKey(const ValueKey('source-grouping-genres'));
    final genres = find.widgetWithText(CheckboxListTile, 'Genres');
    await tester.ensureVisible(grouping);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<bool>>(grouping).value, isFalse);
    await tester.tap(grouping);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Combine matching genres').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<bool>>(grouping).value, isTrue);

    await tester.ensureVisible(genres);
    await tester.pumpAndSettle();
    await tester.tap(genres);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<bool>>(grouping).onChanged, isNull);
    expect(tester.widget<DropdownButton<bool>>(grouping).value, isTrue);
    await tester.tap(genres);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<bool>>(grouping).onChanged, isNotNull);
    expect(tester.widget<DropdownButton<bool>>(grouping).value, isTrue);

    await tester.ensureVisible(grouping);
    await tester.pumpAndSettle();
    await tester.tap(grouping);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Separate by library').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<bool>>(grouping).value, isFalse);
    await tester.tap(find.byKey(const ValueKey('configure-section-1')));
    await tester.pumpAndSettle();
    expect(find.text('Playback order'), findsNWidgets(2));
    final semantics = tester.ensureSemantics();
    try {
      final shuffle = find.byKey(const ValueKey('setup-playback-shuffle'));
      final inOrder = find.byKey(const ValueKey('setup-playback-sequential'));
      final miniMarathons = find.byKey(const ValueKey('setup-playback-block'));
      for (final card in [shuffle, inOrder, miniMarathons]) {
        expect(
          tester
              .getSemantics(card)
              .getSemanticsData()
              .flagsCollection
              .isInMutuallyExclusiveGroup,
          isTrue,
        );
      }
      final selectedPaint = _cardPaint(tester, shuffle);
      expect((selectedPaint.decoration as BoxDecoration).border!.top.width, 1);
      expect(selectedPaint.foregroundDecoration, isNull);
      tester.widget<RawRadio<PlaybackMode>>(shuffle).focusNode.requestFocus();
      await tester.pump();
      expect(_cardPaint(tester, shuffle).foregroundDecoration, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final focusedPaint = _cardPaint(tester, inOrder);
      expect(
        (focusedPaint.foregroundDecoration as BoxDecoration).border!.top.width,
        3,
      );
      expect((focusedPaint.decoration as BoxDecoration).border!.top.width, 1);
      expect(
        tester
            .getSemantics(inOrder)
            .getSemanticsData()
            .flagsCollection
            .isChecked,
        CheckedState.isTrue,
      );
      expect(
        tester
            .getSemantics(shuffle)
            .getSemanticsData()
            .flagsCollection
            .isChecked,
        CheckedState.isFalse,
      );
      expect(
        tester.widget<RawRadio<PlaybackMode>>(inOrder).focusNode.hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('Include specials'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(shuffle)
            .getSemanticsData()
            .flagsCollection
            .isChecked,
        CheckedState.isTrue,
      );
      expect(find.text('Include specials'), findsNothing);
    } finally {
      semantics.dispose();
    }
    expect(find.text('Additional channel versions'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Additional channel versions'),
          )
          .value,
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('configure-section-2')));
    await tester.pumpAndSettle();
    expect(find.text('Lineup rules'), findsOneWidget);
    expect(find.text('Maximum generated channels'), findsOneWidget);
    expect(find.text('Minimum programs per channel'), findsOneWidget);
    expect(
      find.text('Take one channel from each source, then repeat.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('configuration-allocation-summary')),
        matching: find.text('6'),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Choose more sources or lower the minimum programs per channel.',
      ),
      findsNothing,
    );
    final minimum = find.byKey(const ValueKey('rules-minimum'));
    await tester.ensureVisible(minimum);
    await tester.pumpAndSettle();
    await tester.tap(minimum);
    await tester.pumpAndSettle();
    await tester.tap(find.text('10').last);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Choose more sources or lower the minimum programs per channel.',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('configuration-allocation-summary')),
        matching: find.text('0'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('review-channels')))
          .onPressed,
      isNull,
    );
    await tester.tap(minimum);
    await tester.pumpAndSettle();
    await tester.tap(find.text('5').last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('configuration-allocation-summary')),
        matching: find.text('6'),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Choose more sources or lower the minimum programs per channel.',
      ),
      findsNothing,
    );
  });

  testWidgets(
    'Mini-marathon options share a row without hiding versions at desktop size',
    (tester) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(tester, controller);
      tester.view.physicalSize = const Size(1920, 1080);
      await tester.pumpAndSettle();
      await _openPlaybackControls(tester);
      await tester.tap(find.byKey(const ValueKey('setup-playback-block')));
      await tester.pumpAndSettle();
      double? normalSpecialsWidth;
      for (final textScale in [1.0, 1.5]) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        await tester.pumpAndSettle();
        final field = tester.getRect(_setupField<int>('Episodes per block'));
        final specials = tester.getRect(
          find.widgetWithText(CheckboxMenuButton, 'Include specials'),
        );
        expect(specials.left, greaterThan(field.right));
        expect(
          specials.center.dy,
          inInclusiveRange(field.top - 28 * textScale, field.bottom),
        );
        if (textScale == 1) {
          normalSpecialsWidth = specials.width;
        } else {
          expect(specials.width, greaterThan(normalSpecialsWidth!));
        }
        if (textScale == 1) {
          expect(
            find.text('Additional channel versions').hitTestable(),
            findsOneWidget,
          );
          expect(
            tester.getRect(find.text('Additional channel versions')).bottom,
            lessThan(
              tester
                  .getTopLeft(find.byKey(const ValueKey('review-channels')))
                  .dy,
            ),
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('setup names the steps and offers both channel orders', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    expect(find.text('Choose libraries'), findsOneWidget);
    expect(find.text('1 Libraries'), findsOneWidget);
    expect(find.text('2 Channels'), findsOneWidget);
    expect(find.text('3 Review'), findsOneWidget);

    await _advanceToConfigure(tester);
    await tester.tap(find.byKey(const ValueKey('configure-section-2')));
    await tester.pumpAndSettle();
    final order = _setupField<ChannelOrder>('Channel order');
    await tester.ensureVisible(order);
    expect(find.text('Mixed, like live TV'), findsOneWidget);
    await tester.tap(order);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grouped by type').last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: order, matching: find.text('Grouped by type')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('review-channels')));
    await tester.pumpAndSettle();
    final header = find.byKey(const ValueKey('channel-setup-header'));
    expect(
      find.descendant(of: header, matching: find.text('Review channels')),
      findsOneWidget,
    );
    expect(find.text('✓ Channels'), findsOneWidget);
  });

  testWidgets(
    'empty playlists stay off and disabled sources are not truncation',
    (tester) async {
      final controller = _SetupController(
        playlists: [
          PlexPlaylist(
            id: 'empty',
            title: 'Empty playlist',
            items: [
              PlexMediaItem(
                id: 'unusable',
                title: 'Unusable',
                type: 'movie',
                duration: const Duration(minutes: 1),
                parts: [PlexMediaPart(path: 'https://different.invalid/media')],
              ),
            ],
          ),
        ],
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToConfigure(tester);
      final playlists = find.ancestor(
        of: find.text('Playlists'),
        matching: find.byType(CheckboxListTile),
      );
      expect(
        find.descendant(
          of: playlists,
          matching: find.text('None in your libraries'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<CheckboxListTile>(playlists).onChanged, isNull);
      expect(tester.widget<CheckboxListTile>(playlists).value, isFalse);
      final recent = find.ancestor(
        of: find.text(builderStrategyLabels[BuilderStrategy.recentlyAdded]!),
        matching: find.byType(CheckboxListTile),
      );
      await tester.ensureVisible(recent);
      expect(
        find.descendant(of: recent, matching: find.text('3 channels')),
        findsOneWidget,
      );
      await tester.tap(recent);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: recent, matching: find.textContaining('included')),
        findsNothing,
      );
      final summary = find.byKey(
        const ValueKey('configuration-allocation-summary'),
      );
      expect(
        find.descendant(of: summary, matching: find.text('3')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: summary,
          matching: find.text('channels from 1 source'),
        ),
        findsOneWidget,
      );
    },
  );

  for (final deselected in [false, true]) {
    testWidgets(
      'Combine reaches eligible Genres after separate falls short, deselected=$deselected',
      (tester) async {
        final controller = _SetupController(
          scenario: const LineupScenario(
            selectedLibraryIds: {'movies', 'archive'},
          ),
          media: [
            ..._media.where((item) => item.libraryId == 'movies').take(3),
            ..._media.where((item) => item.libraryId == 'archive').take(3),
          ],
        );
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToConfigure(tester);

        final sources = find.byKey(const ValueKey('configure-section-0'));
        final rules = find.byKey(const ValueKey('configure-section-2'));
        final minimum = find.byKey(const ValueKey('rules-minimum'));
        final genres = find.widgetWithText(CheckboxListTile, 'Genres');
        final empty = find.widgetWithText(CheckboxListTile, 'Studios');
        final grouping = find.byKey(const ValueKey('source-grouping-genres'));
        final summary = find.byKey(
          const ValueKey('configuration-allocation-summary'),
        );
        final order = find.byKey(const ValueKey('source-order-genres'));
        final review = find.byKey(const ValueKey('review-channels'));

        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        if (deselected) {
          await tap(rules);
          await tap(minimum);
          await tap(find.text('1').last);
          await tap(sources);
          expect(tester.widget<CheckboxListTile>(genres).value, isTrue);
          await tap(genres);
          await tap(rules);
          await tap(minimum);
          await tap(find.text('5').last);
          await tap(sources);
        }

        expect(tester.widget<CheckboxListTile>(genres).value, !deselected);
        expect(tester.widget<CheckboxListTile>(genres).onChanged, isNotNull);
        expect(tester.widget<CheckboxListTile>(empty).value, isFalse);
        expect(tester.widget<CheckboxListTile>(empty).onChanged, isNull);
        expect(
          tester
              .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
              .first,
          same(tester.widget<CheckboxListTile>(genres)),
        );
        expect(
          find.descendant(of: genres, matching: find.text('0 channels')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: empty,
            matching: find.text('None in your libraries'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: summary, matching: find.text('0')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: summary,
            matching: find.text('channels from 0 sources'),
          ),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(review).onPressed, isNull);
        expect(
          tester.widget<DropdownButton<bool>>(grouping).onChanged,
          deselected ? isNull : isNotNull,
        );

        if (deselected) {
          await tap(genres);
          expect(tester.widget<CheckboxListTile>(genres).value, isTrue);
        }
        await tap(rules);
        expect(
          find.descendant(
            of: order,
            matching: find.textContaining('Genres  Off', findRichText: true),
          ),
          findsOneWidget,
        );
        await tap(sources);
        await tap(grouping);
        await tap(find.text('Combine matching genres').last);

        expect(
          find.descendant(of: genres, matching: find.text('1 channel')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: summary, matching: find.text('1')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: summary,
            matching: find.text('channel from 1 source'),
          ),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(review).onPressed, isNotNull);
        await tap(rules);
        expect(
          find.descendant(
            of: order,
            matching: find.textContaining('Genres  Off', findRichText: true),
          ),
          findsNothing,
        );
      },
    );
  }

  for (final eligible in [false, true]) {
    testWidgets(
      'stale merge retains only eligible removals (eligible=$eligible)',
      (tester) async {
        final controller =
            _SetupController(staleOnce: true, channels: [_missingChannel])
              ..onStale = (controller) {
                controller.fixtureActor.replaceChannels([
                  _missingChannel,
                  _generated('another', 41, builderKey: 'another'),
                ]);
                if (!eligible) {
                  controller.collectionFailures = {
                    'movies': {'Retired collection'},
                  };
                }
              };
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToReview(tester);
        await _chooseMissingRemoval(tester);

        final apply = find.byKey(const ValueKey('apply-reviewed-lineup'));
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(controller.applyCalls, 1);
        final choice = find.byKey(
          const ValueKey('missing-source-choice-missing'),
        );
        final consent = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        if (eligible) {
          expect(tester.widget<LineupSegmentedControl<bool>>(choice).selected, {
            true,
          });
          expect(tester.widget<CheckboxListTile>(consent).value, isFalse);
          expect(tester.widget<FilledButton>(apply).onPressed, isNull);
          await tester.tap(consent);
          await tester.pumpAndSettle();
        } else {
          expect(choice, findsNothing);
          expect(consent, findsNothing);
        }
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(find.text('✓ Review'), findsOneWidget);
        expect(
          controller.channels.any((channel) => channel.id == 'missing'),
          eligible ? isFalse : isTrue,
        );
        expect(
          controller.channels.any((channel) => channel.id == 'another'),
          isTrue,
        );
      },
    );
  }

  testWidgets('stale replacement resets the contained removal confirmation', (
    tester,
  ) async {
    final controller = _SetupController(
      staleOnce: true,
      channels: [_generated('retired', 40, builderKey: 'retired')],
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);
    await tester.tap(find.text('Replace generated channels').last);
    await tester.pumpAndSettle();
    final confirmation = find.byKey(
      const ValueKey('channel-setup-replace-confirmation'),
    );
    await tester.ensureVisible(confirmation);
    await tester.tap(
      find.descendant(of: confirmation, matching: find.byType(Checkbox)),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pumpAndSettle();
    expect(controller.applyCalls, 1);
    expect(tester.widget<CheckboxListTile>(confirmation).value, isFalse);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('apply-reviewed-lineup')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.byType(LineupSegmentedControl<ChannelBuildMode>),
      findsOneWidget,
    );
  });

  testWidgets(
    'creating shows actual planned count without divider or duplicate apply',
    (tester) async {
      final controller = _SetupController()..applyGate = Completer<void>();
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToReview(tester);
      expect(find.text('3 Review'), findsOneWidget);
      expect(find.text('✓ Review'), findsNothing);
      expect(find.text('+ Added'), findsWidgets);
      expect(find.text('＋ Added'), findsNothing);
      final apply = tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('apply-reviewed-lineup')),
          )
          .onPressed!;
      apply();
      apply();
      await tester.pump();
      expect(find.text('3 Review'), findsOneWidget);
      expect(find.text('✓ Review'), findsNothing);
      expect(find.text('Creating 6 channels'), findsOneWidget);
      expect(
        tester.widget<LineupTopBar>(find.byType(LineupTopBar)).divider,
        isFalse,
      );
      expect(find.byKey(const ValueKey('apply-reviewed-lineup')), findsNothing);
      expect(controller.applyCalls, 1);
      controller.applyGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('✓ Review'), findsOneWidget);
      expect(
        tester.widget<LineupTopBar>(find.byType(LineupTopBar)).divider,
        isFalse,
      );
    },
  );

  testWidgets(
    'existing review defaults to update and add and clears confirmation',
    (tester) async {
      final controller = _SetupController(
        channels: [_generated('retired', 40, builderKey: 'retired')],
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToReview(tester);

      expect(find.text('Update and add'), findsOneWidget);
      expect(
        find.byType(LineupSegmentedControl<ChannelBuildMode>),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('review-build-method'))).dy,
        lessThan(tester.getTopLeft(find.text('Changes in this review')).dy),
      );
      expect(find.text('Changes in this review'), findsOneWidget);
      await tester.tap(find.text('Replace generated channels').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('channel-setup-replace-confirmation')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('apply-reviewed-lineup')),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('channel-setup-replace-confirmation')),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('channel-setup-replace-confirmation')),
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pump();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('channel-setup-replace-confirmation')),
            )
            .value,
        isTrue,
      );
      await tester.ensureVisible(find.text('Add as new channels').last);
      await tester.tap(find.text('Add as new channels').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('channel-setup-replace-confirmation')),
        findsNothing,
      );
    },
  );

  testWidgets('review distinguishes exhausted numbers from generation limit', (
    tester,
  ) async {
    final controller = _SetupController(
      channels: [
        for (var number = 1; number <= 1000; number++)
          _generated(
            'occupied-$number',
            number,
            builderKey: 'occupied-$number',
          ),
      ],
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);

    expect(find.textContaining('Channel numbers exhausted'), findsOneWidget);
    expect(find.textContaining('Channel limit reached'), findsNothing);
    expect(controller.applyCalls, 0);
  });

  for (final tv in [true, false]) {
    testWidgets('source reorder reveals the whole row at both edges, TV $tv', (
      tester,
    ) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv, reviewRenderScale: 1.3);
      await _advanceToConfigure(tester);
      if (!tv) {
        tester.view.physicalSize = const Size(900, 580);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('configure-section-2')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('source-order-playlists'));
      final list = find.byKey(const ValueKey('channel-configuration'));
      Finder arrow(String direction) => find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Move $direction',
        ),
      );
      FocusNode node(String direction) =>
          tester.widget<IconButton>(arrow(direction)).focusNode!;
      await tester.ensureVisible(row);
      node('later').requestFocus();
      await tester.pumpAndSettle();
      for (final direction in ['later', 'earlier']) {
        for (var i = 1; i < BuilderStrategy.values.length; i++) {
          expect(node(direction).hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(
            tv ? LogicalKeyboardKey.select : LogicalKeyboardKey.enter,
          );
          await tester.pumpAndSettle();
          final view = tester.getRect(list);
          final bounds = tester.getRect(row);
          expect(bounds.top, greaterThanOrEqualTo(view.top - .01));
          expect(bounds.bottom, lessThanOrEqualTo(view.bottom + .01));
        }
      }
      expect(node('later').hasPrimaryFocus, isTrue);
    });
  }

  testWidgets(
    'source reorder keeps keyboard focus through the first boundary',
    (tester) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToConfigure(tester);
      await tester.tap(find.byKey(const ValueKey('configure-section-2')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('source-order-recentlyAdded'));
      await tester.drag(
        find.byKey(const ValueKey('channel-configuration')),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      final earlier = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == 'Move earlier',
        ),
      );
      tester.widget<IconButton>(earlier).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(earlier).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(earlier).onPressed, isNull);
      final later = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == 'Move later',
        ),
      );
      expect(tester.widget<IconButton>(later).focusNode!.hasFocus, isTrue);
      expect(
        tester.getTopLeft(row).dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('source-order-playlists')))
              .dy,
        ),
      );
    },
  );

  testWidgets('specials clears when additional Mini-marathons are disabled', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToConfigure(tester);
    await tester.tap(find.byKey(const ValueKey('configure-section-1')));
    await tester.pumpAndSettle();
    final extras = find.widgetWithText(
      SwitchListTile,
      'Additional channel versions',
    );
    await tester.ensureVisible(extras);
    await tester.pumpAndSettle();
    await tester.tap(extras);
    await tester.pumpAndSettle();
    final variant = find.byType(DropdownButtonFormField<PlaybackMode?>);
    await tester.ensureVisible(variant);
    await tester.pumpAndSettle();
    await tester.tap(variant);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mini-marathons').last);
    await tester.pumpAndSettle();
    final specials = find.widgetWithText(
      CheckboxMenuButton,
      'Include specials',
    );
    await tester.ensureVisible(specials);
    await tester.pumpAndSettle();
    await tester.tap(specials);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxMenuButton>(specials).value, isTrue);
    await tester.ensureVisible(extras);
    await tester.pumpAndSettle();
    await tester.tap(extras);
    await tester.pump();
    expect(specials, findsNothing);
    await tester.tap(extras);
    await tester.pump();
    expect(tester.widget<CheckboxMenuButton>(specials).value, isFalse);
  });

  testWidgets('playback mode transition clears ineligible copies permanently', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _openPlaybackControls(tester);

    final extras = find.widgetWithText(
      SwitchListTile,
      'Additional channel versions',
    );
    await tester.ensureVisible(extras);
    await tester.pumpAndSettle();
    await tester.tap(extras);
    await tester.pumpAndSettle();

    final copies = _setupField<int>('Alternate schedules');
    await tester.ensureVisible(copies);
    await tester.pumpAndSettle();
    await tester.tap(copies);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButtonFormField<int>>(copies).initialValue, 2);
    expect(find.textContaining('extra version'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const ValueKey('setup-playback-sequential')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('setup-playback-sequential')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<int>>(
            _setupField<int>('Alternate schedules'),
          )
          .initialValue,
      0,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<int>>(
            _setupField<int>('Alternate schedules'),
          )
          .onChanged,
      isNull,
    );
    expect(
      find.text('Alternate schedules aren’t available with In order.'),
      findsOneWidget,
    );
    expect(find.textContaining('extra version'), findsNothing);

    await tester.ensureVisible(
      find.byKey(const ValueKey('setup-playback-shuffle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('setup-playback-shuffle')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<int>>(
            _setupField<int>('Alternate schedules'),
          )
          .initialValue,
      0,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<int>>(
            _setupField<int>('Alternate schedules'),
          )
          .onChanged,
      isNotNull,
    );
    expect(find.textContaining('extra version'), findsNothing);
  });

  testWidgets(
    'valid variants survive mode changes and duplicates are cleared',
    (tester) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _openPlaybackControls(tester);

      final extras = find.widgetWithText(
        SwitchListTile,
        'Additional channel versions',
      );
      await tester.ensureVisible(extras);
      await tester.pumpAndSettle();
      await tester.tap(extras);
      await tester.pumpAndSettle();

      final variant = _setupField<PlaybackMode?>('Different playback mode');
      await tester.ensureVisible(variant);
      await tester.pumpAndSettle();
      await tester.tap(variant);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shuffle').last);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The duplicate extra version was removed because it matches your main playback order.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<PlaybackMode?>>(
              _setupField<PlaybackMode?>('Different playback mode'),
            )
            .initialValue,
        isNull,
      );

      expect(
        tester
            .widget<DropdownButton<PlaybackMode?>>(
              find.descendant(
                of: variant,
                matching: find.byType(DropdownButton<PlaybackMode?>),
              ),
            )
            .value,
        isNull,
      );

      await tester.ensureVisible(
        _setupField<PlaybackMode?>('Different playback mode'),
      );
      await tester.pumpAndSettle();
      await tester.tap(_setupField<PlaybackMode?>('Different playback mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mini-marathons').last);
      await tester.pumpAndSettle();
      final extraBlock = _setupField<int>('Extra block size');
      await tester.ensureVisible(extraBlock);
      await tester.pumpAndSettle();
      await tester.tap(extraBlock);
      await tester.pumpAndSettle();
      await tester.tap(find.text('4').last);
      await tester.pumpAndSettle();

      final inOrder = find.byKey(const ValueKey('setup-playback-sequential'));
      await tester.ensureVisible(inOrder);
      await tester.pumpAndSettle();
      await tester.tap(inOrder);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<PlaybackMode?>>(
              _setupField<PlaybackMode?>('Different playback mode'),
            )
            .initialValue,
        PlaybackMode.block,
      );

      final mainMiniMarathons = find.byKey(
        const ValueKey('setup-playback-block'),
      );
      await tester.ensureVisible(mainMiniMarathons);
      await tester.pumpAndSettle();
      await tester.tap(mainMiniMarathons);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<PlaybackMode?>>(
              _setupField<PlaybackMode?>('Different playback mode'),
            )
            .initialValue,
        PlaybackMode.block,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<int>>(
              _setupField<int>('Extra block size'),
            )
            .initialValue,
        4,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              RegExp(r'\d+ originals \+ \d+ extra versions')
                  .hasMatch(widget.data ?? ''),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('disabling extras removes allocation but preserves originals', (
    tester,
  ) async {
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _openPlaybackControls(tester);

    final extras = find.widgetWithText(
      SwitchListTile,
      'Additional channel versions',
    );
    await tester.ensureVisible(extras);
    await tester.pumpAndSettle();
    await tester.tap(extras);
    await tester.pumpAndSettle();
    final variant = _setupField<PlaybackMode?>('Different playback mode');
    await tester.ensureVisible(variant);
    await tester.pumpAndSettle();
    await tester.tap(variant);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mini-marathons').last);
    await tester.pumpAndSettle();

    final enabledSummary = tester
        .widget<Text>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                RegExp(r'\d+ originals \+ \d+ extra versions')
                    .hasMatch(widget.data ?? ''),
          ),
        )
        .data!;
    final originalCount = RegExp(r'(\d+) originals')
        .firstMatch(enabledSummary)!
        .group(1);
    expect(find.textContaining('extra version'), findsOneWidget);

    await tester.ensureVisible(extras);
    await tester.pumpAndSettle();
    await tester.tap(extras);
    await tester.pumpAndSettle();
    expect(find.textContaining('extra version'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('configuration-allocation-summary')),
        matching: find.text(originalCount!),
      ),
      findsOneWidget,
    );
    expect(find.text('No additional versions'), findsNothing);
  });

  testWidgets('stale apply refreshes review and requires another apply', (
    tester,
  ) async {
    final controller = _SetupController(staleOnce: true);
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);

    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Your lineup changed. Review the updated changes before applying.',
      ),
      findsOneWidget,
    );
    expect(controller.applyCalls, 1);
    await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
    await tester.pumpAndSettle();
    expect(controller.applyCalls, 2);
    expect(find.text('Your lineup is ready'), findsOneWidget);
  });

  testWidgets('unchanged generated lineup opens without saving', (
    tester,
  ) async {
    final existing = materializeChannelPlan(
      proposals: buildChannelProposals(
        libraries: _libraries,
        items: _media,
        playlists: const [],
        minimumItems: 5,
        maximumChannels: null,
      ),
      existing: const [],
      mode: ChannelBuildMode.replace,
      anchor: DateTime.utc(2026),
    ).channels;
    final controller = _SetupController(channels: existing);
    addTearDown(controller.dispose);
    var viewed = 0;
    await _pump(tester, controller, onView: () => viewed++);
    await _advanceToReview(tester);

    expect(find.text('Your lineup is already up to date'), findsOneWidget);
    expect(find.text('No changes needed.'), findsOneWidget);
    expect(find.text('View lineup'), findsOneWidget);
    expect(find.byKey(const ValueKey('apply-reviewed-lineup')), findsNothing);
    await tester.tap(find.text('View lineup'));
    expect(viewed, 1);
    expect(controller.applyCalls, 0);
  });

  for (final replace in [false, true]) {
    testWidgets(
      'fast failed apply retains confirmed review choices (replace: $replace)',
      (tester) async {
        final original = [_missingChannel];
        final controller = _SetupController(
          channels: original,
          failApply: true,
        );
        addTearDown(controller.dispose);
        final committedBefore = controller.channels;
        await _pump(tester, controller);
        await _advanceToReview(tester);
        if (replace) {
          await tester.tap(find.text('Replace generated channels'));
        } else {
          final choice = find.byKey(
            const ValueKey('missing-source-choice-missing'),
          );
          await tester.ensureVisible(choice);
          await tester.tap(
            find.descendant(of: choice, matching: find.text('Remove')),
          );
        }
        await tester.pumpAndSettle();
        final confirmation = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        await tester.ensureVisible(confirmation);
        await tester.tap(confirmation);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
        await tester.pumpAndSettle();
        expect(find.text('We couldn’t update your lineup'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Back to review'),
              )
              .focusNode!
              .hasPrimaryFocus,
          isTrue,
        );
        expect(find.text('3 Review'), findsOneWidget);
        expect(find.text('✓ Review'), findsNothing);
        expect(
          tester.widget<LineupTopBar>(find.byType(LineupTopBar)).divider,
          isTrue,
        );
        expect(
          find.text('Your existing lineup hasn’t changed.'),
          findsOneWidget,
        );
        expect(find.text('Your setup choices are still here.'), findsOneWidget);
        expect(find.text('The lineup could not be saved.'), findsOneWidget);
        expect(controller.channels, same(committedBefore));

        if (replace) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(find.text('Back to review'));
        }
        await tester.pumpAndSettle();
        expect(find.text('Review channels'), findsWidgets);
        expect(find.text('Update and add'), findsOneWidget);
        expect(find.text('The lineup could not be saved.'), findsOneWidget);
        expect(tester.widget<CheckboxListTile>(confirmation).value, isTrue);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('apply-reviewed-lineup')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<LineupSegmentedControl<ChannelBuildMode>>(
                find.byKey(const ValueKey('review-build-method')),
              )
              .selected,
          {replace ? ChannelBuildMode.replace : ChannelBuildMode.merge},
        );
        if (!replace) {
          final choice = find.byKey(
            const ValueKey('missing-source-choice-missing'),
          );
          await tester.scrollUntilVisible(
            choice,
            150,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('channel-setup-review-roster')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          expect(tester.widget<LineupSegmentedControl<bool>>(choice).selected, {
            true,
          });
        }
      },
    );
  }

  for (final custom in [0, 1, 2]) {
    testWidgets(
      'short desktop review keeps two channel rows beside consent custom=$custom',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _SetupController(
          channels: [
            _generated('retired', 40, builderKey: 'retired'),
            for (var i = 0; i < custom; i++)
              Channel(
                id: 'custom-$i',
                number: 90 + i,
                name: 'Custom channel $i',
                source: const ManualSource([]),
                playbackMode: PlaybackMode.shuffle,
                anchor: DateTime.utc(2026),
                shuffleSeed: 90,
              ),
          ],
        );
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToReview(tester);
        final caption = find.textContaining('Changes in this review');
        final summary = find.bySemanticsLabel(
          RegExp(r'1 removed\. \d+ channels after applying\.'),
        );
        // An ordinary update keeps the full overview at this height.
        expect(caption, findsOneWidget);

        await tester.tap(find.text('Replace generated channels').last);
        await tester.pumpAndSettle();
        final roster = find.byKey(
          const ValueKey('channel-setup-review-roster'),
        );
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(of: roster, matching: find.byType(Scrollable))
                  .first,
            )
            .position;
        expect(position.pixels, 0);
        expect(
          find.byKey(const ValueKey('channel-setup-replace-confirmation')),
          findsOneWidget,
        );
        final viewport = tester.getRect(roster);
        final complete = find
            .byWidgetPredicate(
              (widget) => switch (widget.key) {
                ValueKey<String>(:final value) => value.startsWith(
                  'review-channel-',
                ),
                _ => false,
              },
            )
            .evaluate()
            .map((row) => tester.getRect(find.byWidget(row.widget)))
            .where(
              (row) => row.top >= viewport.top && row.bottom <= viewport.bottom,
            );
        expect(complete.length, greaterThanOrEqualTo(2));

        expect(caption, findsNothing);
        expect(find.text('1 removed'), findsOneWidget);
        expect(find.textContaining('By source:'), findsOneWidget);
        expect(find.textContaining('will be kept'), switch (custom) {
          0 => findsNothing,
          _ => findsOneWidget,
        });
        if (custom > 0) {
          expect(
            find.text(
              custom == 1
                  ? '1 custom channel will be kept.'
                  : '2 custom channels will be kept.',
            ),
            findsOneWidget,
          );
        }
        expect(summary, findsOneWidget);

        // A tall desktop keeps the change bar beside the same consent.
        tester.view.physicalSize = const Size(1920, 1080);
        await tester.pumpAndSettle();
        expect(caption, findsOneWidget);
        expect(summary, findsOneWidget);
      },
      semanticsEnabled: true,
    );
  }

  // The windows set no smallest size. 800 x 600 is the size the Mac opens at.
  for (final size in const [
    Size(800, 600),
    Size(1280, 720),
    Size(1366, 768),
    Size(1600, 900),
    Size(1920, 1080),
    Size(2560, 1440),
  ]) {
    for (final text in [1.0, 1.3, 1.75, 2.0]) {
      testWidgets('Review keeps consent whole and rows in reach at '
          '${size.width.toInt()}x${size.height.toInt()}, text $text', (
        tester,
      ) async {
        await tester.runAsync(loadPinnedTestFonts);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final window = Offset.zero & size;
        final confirmation = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        final apply = find.byKey(const ValueKey('apply-reviewed-lineup'));
        final rows = find.byKey(const ValueKey('channel-setup-review-roster'));
        // There a long name can make one row taller than the list.
        final tall = size.height < 720 && text > 1.3;
        for (final (count, replace) in [
          (0, false),
          (1, false),
          (3, false),
          (20, false),
          (3, true),
        ]) {
          final reason = '$count missing, replace $replace';
          final controller = _SetupController(
            channels: [for (var i = 0; i < count; i++) _missingSource(i)],
          );
          tester.platformDispatcher.textScaleFactorTestValue = 1;
          await _pump(tester, controller);
          await _advanceToConfigure(tester);
          tester.platformDispatcher.textScaleFactorTestValue = text;
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('review-channels')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: reason);

          final review = tester.widget<SetupReviewStep>(
            find.byType(SetupReviewStep),
          );
          if (replace) {
            review.onModeChanged(ChannelBuildMode.replace);
            await tester.pumpAndSettle();
          } else if (count > 0) {
            expect(
              find.byKey(const ValueKey('source-not-found')),
              findsOneWidget,
            );
            if (text <= 1.3 && count <= 3 && size.height >= 900) {
              expect(_wholeReviewRows(tester), greaterThanOrEqualTo(2));
            }
            for (var i = 0; i < count; i++) {
              tester
                  .widget<SetupReviewStep>(find.byType(SetupReviewStep))
                  .onRemovalChanged('missing-$i', true);
              await tester.pumpAndSettle();
            }
            if (text == 1 && count <= 3 && size.height >= 900) {
              expect(_wholeReviewRows(tester), greaterThanOrEqualTo(2));
            }
          }
          expect(tester.takeException(), isNull, reason: reason);

          Rect? consent;
          if (count > 0) {
            consent = tester.getRect(confirmation);
            expect(window.expandToInclude(consent), window, reason: reason);
            expect(
              consent.top,
              greaterThanOrEqualTo(tester.getRect(rows).bottom),
              reason: reason,
            );
            expect(
              consent.bottom,
              lessThanOrEqualTo(tester.getRect(apply).top),
              reason: reason,
            );
            expect(
              find.ancestor(
                of: confirmation,
                matching: find.byType(Scrollable),
              ),
              findsNothing,
              reason: reason,
            );
            await tester.tap(confirmation);
            await tester.pumpAndSettle();
            expect(tester.widget<CheckboxListTile>(confirmation).value, isTrue);
          }
          expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
          for (final button in [
            apply,
            find.byKey(const ValueKey('back-to-configure')),
          ]) {
            expect(button.hitTestable(), findsOneWidget, reason: reason);
            final rect = tester.getRect(button);
            expect(window.expandToInclude(rect), window, reason: reason);
          }

          // The rows come into view with the panels when they have no room.
          final row = find.byWidgetPredicate(
            (widget) => switch (widget.key) {
              ValueKey<String>(:final value) => value.startsWith(
                'review-channel-',
              ),
              _ => false,
            },
          );
          for (var i = 0; i < 80 && row.evaluate().isEmpty; i++) {
            await tester.drag(rows, const Offset(0, -200));
            await tester.pumpAndSettle();
          }
          for (final alignment in [0.0, 1.0]) {
            if (!tall && _wholeReviewRows(tester) >= 2) break;
            await Scrollable.ensureVisible(
              tester.element(row.first),
              alignment: alignment,
            );
            await tester.pumpAndSettle();
            if (!tall) continue;
            final list = tester.getRect(rows);
            final first = tester.getRect(row.first);
            if (alignment == 0) {
              expect(first.top, closeTo(list.top, 1), reason: reason);
            } else {
              expect(first.bottom, closeTo(list.bottom, 1), reason: reason);
            }
          }
          if (!tall) {
            expect(
              _wholeReviewRows(tester),
              greaterThanOrEqualTo(2),
              reason: reason,
            );
          }
          if (consent != null) {
            expect(tester.getRect(confirmation), consent, reason: reason);
          }
          expect(tester.takeException(), isNull, reason: reason);
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      }, variant: _desktop);
    }
  }

  for (final (size, text) in const [
    (Size(640, 480), 2.0),
    (Size(640, 360), 1.0),
    (Size(640, 360), 1.3),
    (Size(640, 360), 1.5),
    (Size(640, 360), 2.0),
  ]) {
    for (final replace in [false, true]) {
      testWidgets('Review keeps everything in reach at ${size.width.toInt()}x'
          '${size.height.toInt()}, text $text, replace $replace', (
        tester,
      ) async {
        await tester.runAsync(loadPinnedTestFonts);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = _SetupController(channels: [_missingSource(0)]);
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToReview(tester);
        final review = tester.widget<SetupReviewStep>(
          find.byType(SetupReviewStep),
        );
        replace
            ? review.onModeChanged(ChannelBuildMode.replace)
            : review.onRemovalChanged('missing-0', true);
        await tester.pumpAndSettle();
        final confirmation = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        final focus = Focus.of(tester.element(find.text('I understand')))
          ..requestFocus();
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isTrue);

        tester.platformDispatcher.textScaleFactorTestValue = text;
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(focus.hasFocus, isTrue);
        final window = Offset.zero & size;
        final list = find.byKey(const ValueKey('channel-setup-review-roster'));
        // The whole box at once: the sentence and its checkbox.
        final message = find.text(
          '1 existing generated channel will be removed.',
        );
        await tester.ensureVisible(
          find.ancestor(of: message, matching: find.byType(Wrap)).first,
        );
        await tester.pumpAndSettle();
        for (final part in [message, confirmation]) {
          final rect = tester.getRect(part);
          final view = tester.getRect(list).intersect(window).inflate(.5);
          expect(view.expandToInclude(rect), view);
        }
        await tester.tap(find.text('I understand'));
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(confirmation).value, isTrue);
        for (final key in ['back-to-configure', 'apply-reviewed-lineup']) {
          final button = find.byKey(ValueKey(key));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          expect(tester.widget<ButtonStyleButton>(button).onPressed, isNotNull);
          expect(button.hitTestable(), findsOneWidget);
          final rect = tester.getRect(button);
          expect(window.expandToInclude(rect), window);
        }
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('review-roster-header')),
          100,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        expect(tester.takeException(), isNull);
      }, variant: _desktop);
    }
  }

  for (final (text, replace) in [(1.0, false), (2.0, false), (2.0, true)]) {
    testWidgets(
      'Review does not flip its consent, header or actions around their '
      'limits at text $text, replace $replace',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = _SetupController(channels: [_missingSource(0)]);
        addTearDown(controller.dispose);
        await _pump(tester, controller);
        await _advanceToReview(tester);
        final review = tester.widget<SetupReviewStep>(
          find.byType(SetupReviewStep),
        );
        replace
            ? review.onModeChanged(ChannelBuildMode.replace)
            : review.onRemovalChanged('missing-0', true);
        await tester.pumpAndSettle();
        await tester.tap(find.text('I understand'));
        final focus = Focus.of(tester.element(find.text('I understand')))
          ..requestFocus();
        tester.platformDispatcher.textScaleFactorTestValue = text;
        final confirmation = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
          skipOffstage: false,
        );
        bool scrolls(String key) => find
            .descendant(
              of: find.byKey(const ValueKey('channel-setup-review-roster')),
              matching: find.byKey(ValueKey(key), skipOffstage: false),
              skipOffstage: false,
            )
            .evaluate()
            .isNotEmpty;
        Future<List<bool>> resize(double height) async {
          tester.view.physicalSize = Size(640, height);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$height');
          expect(focus.hasFocus, isTrue, reason: '$height');
          expect(
            tester
                .widgetList<CheckboxListTile>(confirmation)
                .map((tile) => tile.value),
            contains(true),
            reason: '$height',
          );
          return [
            scrolls('channel-setup-replace-confirmation'),
            scrolls('channel-setup-header'),
            scrolls('apply-reviewed-lineup'),
          ];
        }

        var last = await resize(720);
        expect(last, [false, false, false]);
        final limits = <double>[];
        for (final step in [-4.0, 4.0]) {
          final changes = [0, 0, 0];
          for (
            var height = step < 0 ? 716.0 : 360.0;
            step < 0 ? height >= 360 : height <= 720;
            height += step
          ) {
            final next = await resize(height);
            if (step < 0 && '$next' != '$last') limits.add(height);
            for (final part in [0, 1, 2]) {
              if (next[part] != last[part]) changes[part]++;
            }
            last = next;
          }
          expect(changes, switch ((text, replace)) {
            (1.0, _) => [1, 0, 0],
            (_, false) => [1, 1, 0],
            _ => [1, 1, 1],
          }, reason: 'step $step');
        }
        expect(last, [false, false, false]);
        // Shaking the window at a limit changes nothing more.
        expect(limits, isNotEmpty);
        for (final limit in limits) {
          final at = await resize(limit);
          for (final nudge in [4.0, -2.0, 6.0, 0.0]) {
            expect(await resize(limit + nudge), at, reason: '$limit + $nudge');
          }
          await resize(720);
          for (final height in [
            for (var height = 700.0; height > limit; height -= 20) height,
          ]) {
            await resize(height);
          }
        }
      },
      variant: _desktop,
    );
  }

  testWidgets('Review keeps a usable list while the window shrinks, also with '
      'very tall rows', (tester) async {
    await tester.runAsync(loadPinnedTestFonts);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final name = List.filled(12, 'Extraordinarily long collection').join(' ');
    final controller = _SetupController(
      channels: [
        for (var i = 0; i < 2; i++) _missingSource(i, name: '$name $i'),
      ],
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);
    for (var i = 0; i < 2; i++) {
      tester
          .widget<SetupReviewStep>(find.byType(SetupReviewStep))
          .onRemovalChanged('missing-$i', true);
      await tester.pumpAndSettle();
    }
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    final list = find.byKey(const ValueKey('channel-setup-review-roster'));
    for (final height in [
      for (var height = 1000.0; height >= 360; height -= 4) height,
      for (var height = 360.0; height <= 1000; height += 4) height,
    ]) {
      tester.view.physicalSize = Size(640, height);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$height');
      // 60 units, which the desktop draws at .8 in this window.
      expect(
        tester.getRect(list).height,
        greaterThanOrEqualTo(48 - .01),
        reason: '$height',
      );
    }
  }, variant: _desktop);

  for (final target in ['checkbox', 'Back', 'Apply', 'overview', 'row']) {
    testWidgets(
      'Review shows the focused $target after its parts change places',
      (tester) async {
        await _pumpShortReview(tester);
        final list = find.byKey(const ValueKey('channel-setup-review-roster'));
        double offset() => tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .pixels;
        String places() => [
          for (final key in [
            'channel-setup-replace-confirmation',
            'short-review-header',
            'apply-reviewed-lineup',
            'review-build-method',
          ])
            find
                .descendant(
                  of: list,
                  matching: find.byKey(ValueKey(key), skipOffstage: false),
                  skipOffstage: false,
                )
                .evaluate()
                .isNotEmpty,
        ].join(' ');

        for (final heights in [
          [360.0, 420.0, 480.0, 1100.0],
          [480.0, 420.0, 360.0, 420.0, 480.0],
          [
            for (var height = 1100.0; height >= 360; height -= 20) height,
            for (var height = 360.0; height <= 1100; height += 20) height,
          ],
        ]) {
          // Tab leaves the list scrolled. A pinned control can also get the
          // focus while the list is at its start.
          for (final tab in [
            true,
            if (target != 'overview' && target != 'row') false,
          ]) {
            tester.view.physicalSize = const Size(640, 1100);
            await _pumpShortReview(tester, confirmed: true);
            if (tab) {
              await _tabTo(tester, target);
            } else {
              Focus.of(
                tester.element(
                  find.text(switch (target) {
                    'checkbox' => 'I understand',
                    'Back' => 'Back to channels',
                    _ => 'Replace generated channels',
                  }).last,
                ),
              ).requestFocus();
              await tester.pumpAndSettle();
              expect(_shortReviewFocus(tester), target);
              expect(offset(), 0);
            }
            var last = places();
            var switches = 0;
            for (final height in heights) {
              final before = offset();
              tester.view.physicalSize = Size(640, height);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              final reason = '$heights, now $height, places ${places()}';
              expect(_shortReviewFocus(tester), target, reason: reason);
              if (places() != last) {
                switches++;
                _expectFocusShown(tester, target, reason);
              } else {
                // Only the end of the list moves it.
                expect(offset(), lessThanOrEqualTo(before), reason: reason);
              }
              last = places();
            }
            expect(switches, greaterThan(1));
          }
        }
      },
      variant: _desktop,
    );
  }

  testWidgets('Tab and Shift+Tab show what they focus in a short Review', (
    tester,
  ) async {
    for (final height in [360.0, 420.0, 480.0]) {
      tester.view.physicalSize = Size(640, height);
      await _pumpShortReview(tester, confirmed: true);
      for (final backwards in [false, true]) {
        for (final target
            in backwards
                // Only scrolling actions are certain to come before the rows.
                ? [
                    if (height == 360) ...['Apply', 'Back'],
                    'checkbox',
                    'overview',
                  ]
                : ['overview', 'checkbox', 'Back', 'Apply', 'row']) {
          await _tabTo(tester, target, backwards: backwards);
          _expectFocusShown(tester, target, '$target at $height, $backwards');
        }
      }
    }
  }, variant: _desktop);

  testWidgets(
    'Review keeps its search, tab, consent and focus as the window changes',
    (tester) async {
      await tester.runAsync(loadPinnedTestFonts);
      final controller = _SetupController(
        channels: [for (var i = 0; i < 3; i++) _missingSource(i)],
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      tester.view.physicalSize = const Size(1280, 900);
      await _advanceToReview(tester);
      final panels = find.byKey(const ValueKey('source-not-found'));
      bool scrolls() => find
          .ancestor(
            of: panels,
            matching: find.byKey(const ValueKey('channel-setup-review-roster')),
          )
          .evaluate()
          .isNotEmpty;
      final choice = find.byKey(
        const ValueKey('missing-source-choice-missing-1'),
      );
      await tester.tap(
        find.descendant(of: choice, matching: find.text('Remove')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('channel-setup-replace-confirmation')),
      );
      await tester.tap(find.textContaining('Unchanged '));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('channel-setup-review-search'));
      await tester.enterText(search, 'Missing');
      await tester.pumpAndSettle();
      final focus = FocusManager.instance.primaryFocus;
      expect(scrolls(), isFalse);

      void expectKept() {
        expect(FocusManager.instance.primaryFocus, same(focus));
        final field = tester.widget<TextField>(
          find.byKey(
            const ValueKey('channel-setup-review-search'),
            skipOffstage: true,
          ),
        );
        expect(field.controller!.text, 'Missing');
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(
                  const ValueKey('channel-setup-replace-confirmation'),
                ),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<Semantics>(
                find
                    .ancestor(
                      of: find.textContaining('Unchanged '),
                      matching: find.byWidgetPredicate(
                        (widget) =>
                            widget is Semantics &&
                            widget.properties.selected != null,
                      ),
                    )
                    .first,
              )
              .properties
              .selected,
          isTrue,
        );
      }

      tester.view.physicalSize = const Size(1280, 760);
      await tester.pumpAndSettle();
      expect(scrolls(), isTrue);
      expectKept();
      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      expectKept();

      // Small windows and large text once put the whole step in a page scroll.
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final (size, text) in const [
        (Size(1280, 560), 1.0),
        (Size(700, 900), 1.0),
        (Size(1280, 900), 2.0),
        (Size(800, 600), 2.0),
        (Size(1280, 900), 1.0),
      ]) {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final reason = '$size, text $text';
        expect(tester.takeException(), isNull, reason: reason);
        // The field may be scrolled out of a small window's list.
        expect(FocusManager.instance.primaryFocus, same(focus), reason: reason);
        final field = focus!.context!
            .findAncestorWidgetOfExactType<TextField>();
        expect(field!.controller!.text, 'Missing', reason: reason);
        final consent = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        expect(tester.widget<CheckboxListTile>(consent).value, isTrue);
        expect(consent.hitTestable(), findsOneWidget, reason: reason);
      }
      expectKept();

      // A control inside the panels keeps the focus as they start to scroll.
      tester.view.physicalSize = const Size(1280, 1000);
      await tester.pumpAndSettle();
      expect(scrolls(), isFalse);
      final keep = Focus.of(
        tester.element(
          find.descendant(of: choice, matching: find.text('Keep')),
        ),
      )..requestFocus();
      await tester.pumpAndSettle();
      expect(keep.hasPrimaryFocus, isTrue);
      tester.view.physicalSize = const Size(1280, 760);
      await tester.pumpAndSettle();
      expect(scrolls(), isTrue);
      expect(keep.hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets('Review does not flip its layout around the limit', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _SetupController(
      channels: [for (var i = 0; i < 3; i++) _missingSource(i)],
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    tester.view.physicalSize = const Size(1280, 900);
    await _advanceToReview(tester);
    final caption = find.textContaining('Changes in this review');
    final panels = find.byKey(const ValueKey('source-not-found'));
    ({bool compact, bool scrolls}) layout() => (
      compact: caption.evaluate().isEmpty,
      scrolls: find
          .ancestor(
            of: panels,
            matching: find.byKey(const ValueKey('channel-setup-review-roster')),
          )
          .evaluate()
          .isNotEmpty,
    );
    // Shrink until each layout gives way, then shake the window there.
    var height = 1100.0;
    Future<void> resize(double value) async {
      height = value;
      tester.view.physicalSize = Size(1280, value);
      await tester.pumpAndSettle();
    }

    await resize(height);
    expect(layout(), (compact: false, scrolls: false));
    for (final next in [
      (compact: true, scrolls: false),
      (compact: true, scrolls: true),
    ]) {
      while (layout() != next && height > 720) {
        await resize(height - 10);
      }
      expect(layout(), next);
      for (final step in [10.0, -10.0, 5.0, -5.0]) {
        await resize(height + step);
        expect(layout(), next, reason: 'at $height');
      }
    }

    // Choosing Remove and Keep in turn moves nothing in the panels.
    await resize(1100);
    await resize(900);
    final choice = find.byKey(
      const ValueKey('missing-source-choice-missing-0'),
    );
    final place = tester.getRect(choice).top;
    final before = layout();
    for (final label in ['Remove', 'Keep', 'Remove', 'Keep']) {
      await tester.tap(find.descendant(of: choice, matching: find.text(label)));
      await tester.pumpAndSettle();
      expect(tester.getRect(choice).top, place, reason: label);
      expect(layout(), before, reason: label);
    }
  }, variant: _desktop);

  testWidgets('typing in a long Review neither recounts nor measures panels', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final missing = [for (var i = 0; i < 200; i++) _missingSource(i)];
    final added = [
      for (var i = 0; i < 300; i++)
        _generated('added-$i', 1000 + i, builderKey: 'added-$i'),
    ];
    var checks = 0;
    final review = _CountingReview(
      base: missing,
      plan: (
        channels: [...missing, ...added],
        allocatedOriginals: 500,
        excludedOriginals: 0,
        allocatedExtras: 0,
        excludedExtras: 0,
        numberLimitExcluded: 0,
        existingSkipped: 0,
        unmatchedGenerated: missing,
        eligibleOriginalsByStrategy: const {},
        allocatedOriginalsByStrategy: const {},
        allocatedChannelsByStrategy: const {},
        truncated: false,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        builder: LineupCanvas.builder,
        home: Scaffold(
          body: SetupReviewStep(
            review: review,
            notice: null,
            removalConfirmed: false,
            sourceOrder: const [],
            sourceLabel: (_) => 'Library',
            initialFilter: SetupReviewFilter.all,
            initialSearch: '',
            onFilterChanged: (_) {},
            onSearchChanged: (_) {},
            isGeneratedSourceConfirmedGone: (_) {
              checks++;
              return true;
            },
            onBack: () {},
            onModeChanged: (_) {},
            onRemovalChanged: (_, _) {},
            onRemovalConfirmationChanged: (_) {},
            onApply: () {},
            onViewLineup: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(review.lookups, review.finalChannels.length);
    // Measured copies are out of reach for finders.
    int built() {
      var count = 0;
      void visit(Element element) {
        if (element.widget.key == const ValueKey('source-not-found')) count++;
        element.visitChildren(visit);
      }

      tester.element(find.byType(SetupReviewStep)).visitChildren(visit);
      return count;
    }

    expect(built(), 1);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('channel-setup-review-search')),
      2000,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('channel-setup-review-roster')),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 100,
    );
    checks = 0;
    await tester.enterText(
      find.byKey(const ValueKey('channel-setup-review-search')),
      'added-29',
    );
    await tester.pump();
    // One build for the focus and one for the text.
    expect(checks, lessThanOrEqualTo(2 * missing.length));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('review-channel-added-29')),
      findsOneWidget,
    );
    expect(review.lookups, review.finalChannels.length);
    expect(built(), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review search reports and clears an empty result', (
    tester,
  ) async {
    final controller = _SetupController(
      channels: [_generated('retired', 40, builderKey: 'retired')],
    );
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    await _advanceToReview(tester);

    await tester.enterText(
      find.byKey(const ValueKey('channel-setup-review-search')),
      'not a channel',
    );
    await tester.pump();
    expect(find.text('No matching channels'), findsOneWidget);
    await tester.ensureVisible(find.text('Clear search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear search'));
    await tester.pump();
    expect(find.text('No matching channels'), findsNothing);
    expect(
      find.byKey(const ValueKey('channel-setup-review-roster')),
      findsOneWidget,
    );
  });

  testWidgets(
    'successful build reports committed total and retains both actions',
    (tester) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      var viewed = 0;
      var added = 0;
      await _pump(
        tester,
        controller,
        onView: () => viewed++,
        onAdd: () => added++,
      );
      await _advanceToReview(tester);
      await tester.tap(find.byKey(const ValueKey('apply-reviewed-lineup')));
      await tester.pumpAndSettle();

      expect(find.text('Your lineup is ready'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'View lineup'),
            )
            .focusNode!
            .hasPrimaryFocus,
        isTrue,
      );
      expect(
        tester.widget<LineupTopBar>(find.byType(LineupTopBar)).divider,
        isFalse,
      );
      for (final label in ['✓ Libraries', '✓ Channels', '✓ Review']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining('in your lineup'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(viewed, 1);
      await tester.tap(find.text('Add a custom channel'));
      await tester.tap(find.text('View lineup'));
      expect(added, 1);
      expect(viewed, 2);
    },
  );
  testWidgets(
    'Review tabs default to Added, scope search and update after removal',
    (tester) async {
      final controller = _SetupController(channels: [_missingChannel]);
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await _advanceToReview(tester);
      expect(find.text('7 after'), findsOneWidget);
      expect(find.text('0 removed'), findsOneWidget);
      expect(find.text('Show all'), findsNothing);
      expect(find.text('Change'), findsNothing);
      final reviewStep = tester.widget<SetupReviewStep>(
        find.byType(SetupReviewStep),
      );
      expect(reviewStep.review.counts.added, 6);
      Future<void> reveal(Finder target) => tester.scrollUntilVisible(
        target,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('channel-setup-review-roster')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final search = find.byKey(const ValueKey('channel-setup-review-search'));
      await reveal(search);
      await tester.enterText(search, 'Retired collection');
      await tester.pumpAndSettle();
      expect(find.text('No matching channels'), findsOneWidget);
      await tester.tap(find.text('Unchanged 1'));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('review-channel-missing'));
      await reveal(row);
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Unchanged')),
        findsNothing,
      );
      final choice = find.byKey(
        const ValueKey('missing-source-choice-missing'),
      );
      await reveal(choice);
      await tester.tap(
        find.descendant(of: choice, matching: find.text('Remove')),
      );
      await tester.pumpAndSettle();
      expect(find.text('6 after'), findsOneWidget);
      expect(find.text('1 removed'), findsOneWidget);
      await reveal(search);
      await tester.tap(find.text('Removed 1'));
      await tester.pumpAndSettle();
      await reveal(row);
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Removed')),
        findsNothing,
      );
    },
  );

  for (final tv in [false, true]) {
    final device = tv ? 'TV' : 'desktop';
    testWidgets('$device Libraries footer actions share a baseline', (
      tester,
    ) async {
      final controller =
          _SetupController(
              scenario: const LineupScenario(channelSetupCanCancel: true),
              channels: [_generated('one', 1, builderKey: 'one')],
            )
            ..ready = {'movies'}
            ..facts = {
              for (final library in _libraries)
                library.id: const LibraryScanFact(
                  status: LibraryScanStatus.complete,
                ),
            }
            ..fixtureActor.reportScan(status: LibraryScanStatus.complete);
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv);
      await tester.pumpAndSettle();
      final server = tester.getRect(find.text('Switch server'));
      for (final label in ['Cancel', 'Scan again']) {
        final action = tester.getRect(find.text(label));
        expect(action.top, closeTo(server.top, .1), reason: label);
        expect(action.bottom, closeTo(server.bottom, .1), reason: label);
      }
    });

    testWidgets('$device Review counts one channel in the singular', (
      tester,
    ) async {
      final controller = _SetupController(
        media: [
          for (var i = 0; i < 6; i++)
            PlexMediaItem(
              id: 'movie-$i',
              title: 'Movie $i',
              type: 'movie',
              duration: const Duration(minutes: 30),
              libraryId: 'movies',
              parts: [PlexMediaPart(path: '/parts/movie-$i')],
            ),
        ],
      );
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv);
      await _advanceToReview(tester);
      expect(
        tester
            .widget<SetupReviewStep>(find.byType(SetupReviewStep))
            .review
            .finalChannels,
        hasLength(1),
      );
      expect(find.text('1 channel ready to create'), findsOneWidget);
    });

    testWidgets('$device Review names sources as Manage channels does', (
      tester,
    ) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv);
      await _advanceToReview(tester);
      final step = tester.widget<SetupReviewStep>(find.byType(SetupReviewStep));
      final channel = step.review.finalChannels.first;
      final label = channelSourceColumnLabel(channel, controller.libraries);
      expect(label, contains(' · '));
      expect(
        find.descendant(
          of: find.byKey(ValueKey('review-channel-${channel.id}')),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    });

    testWidgets('$device Review never cuts a source off', (tester) async {
      final controller = _SetupController();
      addTearDown(controller.dispose);
      await _pump(tester, controller, isTv: tv);
      await _advanceToReview(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final step = tester.widget<SetupReviewStep>(find.byType(SetupReviewStep));
      final channel = step.review.finalChannels.first;
      final label = find.descendant(
        of: find.byKey(ValueKey('review-channel-${channel.id}')),
        matching: find.text(
          channelSourceColumnLabel(channel, controller.libraries),
        ),
      );
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: label, matching: find.byType(RichText)),
      );
      expect(text.maxLines, isNull);
      expect(text.didExceedMaxLines, isFalse);
    });

    testWidgets('$device Review tells changed sources apart', (tester) async {
      const genre = {
        LibraryFilter.genre: ['Drama'],
      };
      const movies = LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        filters: genre,
      );
      const archive = LibrarySource(
        libraryId: 'archive',
        libraryType: PlexLibraryType.movie,
        filters: genre,
      );
      Channel channel(String id, int number, ContentSource source) => Channel(
        id: id,
        number: number,
        name: id,
        source: source,
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: number,
        builderKey: id,
      );
      final review = SetupReview(
        base: [channel('moved', 1, movies), channel('grouped', 2, movies)],
        plan: (
          channels: [
            channel('moved', 1, archive),
            channel('grouped', 2, const MixedSource(sources: [movies])),
          ],
          allocatedOriginals: 2,
          excludedOriginals: 0,
          allocatedExtras: 0,
          excludedExtras: 0,
          numberLimitExcluded: 0,
          existingSkipped: 0,
          unmatchedGenerated: const [],
          eligibleOriginalsByStrategy: const {},
          allocatedOriginalsByStrategy: const {},
          allocatedChannelsByStrategy: const {},
          truncated: false,
        ),
        mode: ChannelBuildMode.replace,
        strategyBySource: const {},
      );
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profileFor(tv).formFactor,
          ),
          builder: (_, child) => DeviceProfileScope(
            profile: profileFor(tv),
            child: LineupCanvas(child: child!),
          ),
          home: Scaffold(
            body: SetupReviewStep(
              review: review,
              notice: null,
              removalConfirmed: false,
              sourceOrder: const [],
              sourceLabel: (source) =>
                  source is MixedSource ? 'Grouped libraries' : 'Movies',
              channelSource: (channel) =>
                  channelSourceColumnLabel(channel, _libraries),
              initialFilter: SetupReviewFilter.updated,
              initialSearch: '',
              onFilterChanged: (_) {},
              onSearchChanged: (_) {},
              isGeneratedSourceConfirmedGone: (_) => false,
              onBack: () {},
              onModeChanged: (_) {},
              onRemovalChanged: (_, _) {},
              onRemovalConfirmationChanged: (_) {},
              onApply: () {},
              onViewLineup: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final (id, change) in [
        ('moved', 'Source: Genre · Movies → Genre · Long Form Archive'),
        ('grouped', 'Source: Movies → Grouped libraries'),
      ]) {
        await tester.tap(find.byKey(ValueKey('review-channel-$id')));
        await tester.pumpAndSettle();
        expect(find.text(change), findsOneWidget);
      }
    });
  }
}

Container _cardPaint(WidgetTester tester, Finder card) =>
    tester.widget<Container>(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container && widget.constraints?.minHeight == 152,
        ),
      ),
    );

void _expectLibraryEntryPaint(WidgetTester tester) {
  final row = find.byKey(const ValueKey('library-row-movies'));
  final rowNode = tester.widget<InkWell>(row).focusNode;
  if (rowNode == null) {
    final primary = find.byWidgetPredicate(
      (widget) =>
          widget is FilledButton &&
          widget.focusNode?.debugLabel == 'Setup libraries entry',
    );
    expect(primary, findsOneWidget);
    final node = tester.widget<FilledButton>(primary).focusNode!;
    expect(node.hasPrimaryFocus, isTrue);
    expect(
      tester
          .getRect(primary)
          .overlaps(
            Offset.zero &
                tester.view.physicalSize / tester.view.devicePixelRatio,
          ),
      isTrue,
    );
    return;
  }
  final node = rowNode;
  expect(node.hasPrimaryFocus, isTrue);
  expect(node.canRequestFocus, isTrue);
  expect(node.context?.mounted, isTrue);
  expect(
    tester
        .getRect(row)
        .overlaps(
          Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio,
        ),
    isTrue,
  );
  final ink = find
      .ancestor(of: row, matching: find.byType(LineupFocusInk))
      .first;
  expect(tester.widget<LineupFocusInk>(ink).focused, isTrue);
  final label = find.descendant(of: row, matching: find.text('Movies')).first;
  final roles = LineupTheme.of(
    tester.element(find.byType(UpstreamChannelSetupView)),
  );
  expect(tester.widget<Text>(label).style!.color, roles.onFocus);
}

Future<void> _chooseMissingRemoval(WidgetTester tester) async {
  final choice = find.byKey(const ValueKey('missing-source-choice-missing'));
  await tester.ensureVisible(choice);
  await tester.tap(find.descendant(of: choice, matching: find.text('Remove')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(const ValueKey('channel-setup-replace-confirmation')),
  );
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester,
  LineupController controller, {
  VoidCallback? onView,
  VoidCallback? onAdd,
  bool isTv = false,
  double? reviewRenderScale,
}) async {
  tester.view
    ..physicalSize = isTv ? const Size(1920, 1080) : const Size(1280, 720)
    ..devicePixelRatio = isTv ? 2 : 1;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => DeviceProfileScope(
        profile: profileFor(isTv),
        child: reviewRenderScale == null
            ? LineupCanvas.builder(context, LineupFocusScope(child: child!))
            : RepaintBoundary(
                key: const ValueKey('review-page-raster'),
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(reviewRenderScale),
                    disableAnimations: true,
                  ),
                  child: LineupCanvas.builder(
                    context,
                    LineupFocusScope(child: child!),
                  ),
                ),
              ),
      ),
      theme: LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: profileFor(isTv).formFactor,
        largeFocusIndicators: reviewRenderScale == 1.3,
      ),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => UpstreamChannelSetupView(
          controller: controller,
          onViewLineup: onView,
          onAddCustomChannel: onAdd,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pumpRetainedSetup(
  WidgetTester tester,
  LineupController controller,
  GlobalKey<_RetainedSetupHostState> hostKey,
) async {
  tester.view
    ..physicalSize = const Size(1920, 1080)
    ..devicePixelRatio = 2;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => DeviceProfileScope(
        profile: profileFor(true),
        child: LineupCanvas.builder(context, LineupFocusScope(child: child!)),
      ),
      theme: LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: profileFor(true).formFactor,
      ),
      home: _RetainedSetupHost(key: hostKey, controller: controller),
    ),
  );
  await tester.pump();
}

Future<void> _advanceToConfigure(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('scan-selected-libraries')));
  await tester.pumpAndSettle();
  expect(find.text('Choose channels'), findsOneWidget);
}

Future<void> _advanceToReview(WidgetTester tester) async {
  await _advanceToConfigure(tester);
  final list = find.byKey(const ValueKey('channel-configuration'));
  await tester.drag(list, const Offset(0, -3000));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('review-channels')));
  await tester.pumpAndSettle();
}

class _RetainedSetupHost extends StatefulWidget {
  const _RetainedSetupHost({required this.controller, super.key});

  final LineupController controller;

  @override
  State<_RetainedSetupHost> createState() => _RetainedSetupHostState();
}

class _RetainedSetupHostState extends State<_RetainedSetupHost> {
  bool _inactive = false;
  final supportFocus = FocusNode(debugLabel: 'Visible Support owner');

  void hide() {
    setState(() => _inactive = true);
    supportFocus.requestFocus();
  }

  @override
  void dispose() {
    supportFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Offstage(
        offstage: _inactive,
        child: ExcludeFocus(
          excluding: _inactive,
          child: UpstreamChannelSetupView(controller: widget.controller),
        ),
      ),
      Align(
        alignment: Alignment.topRight,
        child: TextButton(
          focusNode: supportFocus,
          onPressed: () {},
          child: const Text('Support owner'),
        ),
      ),
    ],
  );
}

Future<void> _openPlaybackControls(WidgetTester tester) async {
  await _advanceToConfigure(tester);
  await tester.tap(find.byKey(const ValueKey('configure-section-1')));
  await tester.pumpAndSettle();
}

Finder _setupField<T>(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is LineupField && widget.label == label,
  ),
  matching: find.byWidgetPredicate(
    (widget) => widget is DropdownButtonFormField<T>,
  ),
);

Future<
  ({LineupController controller, _BoundaryStore store, _BoundaryPlex plex})
>
_createBoundarySetup({
  PersistedState? initial,
  PlexLibraryScan? scanResult,
}) async {
  final store = _BoundaryStore(
    initial:
        initial ??
        const PersistedState(
          profileId: 'owner',
          selectedServerByProfile: {'owner': 'server'},
        ),
  );
  final plex = _BoundaryPlex()
    ..includeGroupingTags = initial != null
    ..scanResult = scanResult;
  final controller = LineupController(
    store: store,
    credentials: MemoryCredentialStore(accountToken: 'account-token'),
    plex: plex,
  );
  await controller.initialize();
  if (initial != null) await controller.enterChannelSetup();
  expect(controller.stage, SetupStage.channelSetup);
  return (controller: controller, store: store, plex: plex);
}

final _boundaryServer = PlexServer(
  id: 'server',
  name: 'Boundary server',
  connections: [
    PlexConnection(
      uri: Uri.parse('https://boundary.invalid'),
      local: true,
      relay: false,
    ),
  ],
);

const _boundaryLibrary = PlexLibrary(
  id: 'movies',
  title: 'Movies',
  type: PlexLibraryType.movie,
);

final _boundaryMediaItem = PlexMediaItem(
  id: 'boundary-movie',
  title: 'Boundary movie',
  type: 'movie',
  duration: const Duration(minutes: 30),
  libraryId: 'movies',
  parts: [PlexMediaPart(path: '/boundary/movie')],
);

class _BoundaryStore extends MemoryAppStore {
  _BoundaryStore({required PersistedState initial}) : super(initial: initial);

  Completer<void> saveStarted = Completer<void>();
  Completer<void>? _saveGate;
  bool _failBlockedSave = false;
  int saveCalls = 0;

  void blockNext({required bool fail}) {
    saveStarted = Completer<void>();
    _saveGate = Completer<void>();
    _failBlockedSave = fail;
  }

  void releaseBlockedSave() => _saveGate!.complete();

  @override
  Future<void> save(PersistedState value) async {
    saveCalls++;
    final gate = _saveGate;
    if (gate != null) {
      saveStarted.complete();
      await gate.future;
      _saveGate = null;
      final fail = _failBlockedSave;
      _failBlockedSave = false;
      if (fail) throw StateError('synthetic boundary save failure');
    }
    await super.save(value);
  }
}

class _BoundaryPlex extends PlexClient {
  _BoundaryPlex()
    : super(
        clientIdentifier: 'lineup-desktop-boundary-client',
        httpClient: testPlexHttpClient(),
      );

  bool includeGroupingTags = false;
  PlexLibraryScan? scanResult;
  Completer<PlexLibraryScan>? scanGate;
  final scanStarted = Completer<void>();

  @override
  Future<PlexAccount> account(String token) async => const PlexAccount(
    id: 'owner',
    name: 'Owner',
    email: 'owner@example.invalid',
  );

  @override
  Future<List<PlexHomeUser>> homeUsers(String token) async => const [
    PlexHomeUser(id: 'owner', name: 'Owner', protected: false),
  ];

  @override
  Future<List<PlexServerAccess>> discoverServers(String token) async => [
    PlexServerAccess(server: _boundaryServer, token: 'pms-token'),
  ];

  @override
  Future<PlexConnection> selectConnection(
    PlexServer server,
    String token,
  ) async => server.connections.single;

  @override
  Future<List<PlexLibrary>> libraries(Uri server, String token) async => const [
    _boundaryLibrary,
  ];

  @override
  Future<PlexLibraryScan> scanLibrary(
    Uri server,
    String token,
    String libraryId,
    PlexLibraryType libraryType, {
    required bool Function() isCurrent,
    required void Function(PlexLibraryPageProgress progress) onProgress,
    void Function(PlexLibraryScanPhase phase)? onPhase,
    Future<void>? cancelled,
  }) async {
    onPhase?.call(PlexLibraryScanPhase.items);
    if (!scanStarted.isCompleted) scanStarted.complete();
    final gate = scanGate;
    if (gate != null) return gate.future;
    if (scanResult case final result?) return result;
    return PlexLibraryScan(
      collections: PlexCollectionMembership(
        titlesByMember: {
          if (includeGroupingTags)
            for (var index = 0; index < 5; index++) 'movie-$index': {'Archive'},
        },
      ),
      items: [
        for (var index = 0; index < 5; index++)
          PlexMediaItem(
            id: 'movie-$index',
            title: 'Movie $index',
            type: 'movie',
            libraryId: 'movies',
            duration: const Duration(minutes: 30),
            genres: includeGroupingTags ? const ['Drama'] : const [],
            collections: includeGroupingTags ? const ['Archive'] : const [],
            parts: [PlexMediaPart(path: '/synthetic/movie-$index')],
          ),
      ],
    );
  }

  @override
  Future<PlexPlaylistCatalog> playlists(
    Uri server,
    String token, {
    required bool Function() isCurrent,
    Future<void>? cancelled,
    void Function(PlexPlaylistProgress)? onProgress,
  }) async => const PlexPlaylistCatalog(playlists: [], failedIds: {});
}

class _SetupController extends FixtureController {
  _SetupController({
    LineupScenario? scenario,
    this.mixedScan = false,
    this.blockScan = false,
    this.staleOnce = false,
    this.failApply = false,
    this.playlistUnavailable = false,
    this.playlistFailures = const {},
    this.collectionDiscovery = const {},
    this.collectionFailures = const {},
    List<Channel> channels = const [],
    List<PlexMediaItem>? media,
    List<PlexPlaylist> playlists = const [],
  }) : super(
         scenario: (scenario ?? const LineupScenario()).withDefaults(
           LineupScenario(
             libraries: _libraries,
             channels: channels,
             availableMedia: media ?? _media,
             availablePlaylists: playlists,
           ),
         ),
       ) {
    _fixtureMedia = media ?? _media;
  }

  late final List<PlexMediaItem> _fixtureMedia;

  bool playlistUnavailable;
  Set<String> playlistFailures;
  Map<String, PlexCollectionFailure> collectionDiscovery;
  Map<String, Set<String>> collectionFailures;
  @override
  bool get playlistCatalogUnavailable => playlistUnavailable;
  @override
  Set<String> get failedPlaylistIds => playlistFailures;
  @override
  Map<String, PlexCollectionFailure> get collectionDiscoveryFailures =>
      collectionDiscovery;
  @override
  Map<String, Set<String>> get failedCollectionTitles => collectionFailures;
  final bool mixedScan;
  final bool blockScan;
  final bool staleOnce;
  final bool failApply;
  final scanStarted = Completer<void>();
  final _cancelled = Completer<void>();
  int cancelCalls = 0;
  Map<String, LibraryScanFact> facts = const {};
  Set<String> ready = const {};
  Set<String> retry = const {};
  Set<String> committedIds = const {};
  int applyCalls = 0;
  int commitCalls = 0;
  int footerRetries = 0;
  Completer<void>? applyGate;
  Completer<bool>? retryGate;
  bool completeNextRowRetry = false;
  void Function(_SetupController)? onStale;
  Completer<void>? commitGate;
  Set<String>? rowRetryIds;
  Set<String>? rowRetryInventory;

  @override
  Future<bool> retryLibraryScan(Set<String> ids, Set<String> retryIds) async {
    final gate = retryGate;
    if (gate != null) {
      fixtureActor.reportScan(status: LibraryScanStatus.scanning);
      if (!await gate.future) {
        fixtureActor.reportScan(status: LibraryScanStatus.transientFailure);
        return false;
      }
    }
    playlistUnavailable = false;
    playlistFailures = {};
    collectionDiscovery = {};
    collectionFailures = {};
    rowRetryInventory = Set.of(ids);
    rowRetryIds = Set.of(retryIds);
    return scanLibraries(ids, retryFailedOnly: true);
  }

  @override
  Map<String, LibraryScanFact> get libraryScanFacts => facts;
  @override
  Set<String> get libraryScanReadyIds => ready;
  @override
  Set<String> get libraryScanRetryIds => {
    ...retry,
    ...collectionDiscovery.keys.where(facts.containsKey),
    ...collectionFailures.keys.where(facts.containsKey),
  };

  @override
  Future<bool> scanLibraries(
    Set<String> ids, {
    bool retryFailedOnly = false,
  }) async {
    if (retryFailedOnly) {
      footerRetries++;
      collectionDiscovery = {};
      collectionFailures = {};
      playlistUnavailable = false;
      playlistFailures = {};
    }
    if (blockScan) {
      fixtureActor.reportScan(status: LibraryScanStatus.scanning);
      ready = {ids.first};
      facts = {
        for (final id in ids)
          id: LibraryScanFact(
            status: id == ids.first
                ? LibraryScanStatus.complete
                : LibraryScanStatus.scanning,
          ),
      };
      notifyListeners();
      if (!scanStarted.isCompleted) scanStarted.complete();
      await _cancelled.future;
      return false;
    }
    final completeRow = completeNextRowRetry;
    completeNextRowRetry = false;
    if (mixedScan && !completeRow) {
      ready = const {'movies'};
      retry = const {'archive'};
      facts = const {
        'movies': LibraryScanFact(
          status: LibraryScanStatus.complete,
          completedPages: 1,
          completedItems: 6,
          totalItems: 6,
        ),
        'archive': LibraryScanFact(
          status: LibraryScanStatus.transientFailure,
          completedPages: 1,
          completedItems: 2,
          totalItems: 6,
        ),
      };
      fixtureActor.reportScan(status: LibraryScanStatus.transientFailure);
    } else {
      ready = Set.unmodifiable(ids);
      retry = const {};
      facts = {
        for (final id in ids)
          id: const LibraryScanFact(
            status: LibraryScanStatus.complete,
            completedPages: 1,
            completedItems: 6,
            totalItems: 6,
          ),
      };
      fixtureActor.reportScan(status: LibraryScanStatus.complete);
    }
    notifyListeners();
    return true;
  }

  @override
  void cancelLibraryScan() {
    ready = const {};
    fixtureActor.reportScan(status: LibraryScanStatus.cancelled);
    facts = {
      for (final entry in facts.entries)
        entry.key: entry.value.status == LibraryScanStatus.complete
            ? entry.value
            : const LibraryScanFact(status: LibraryScanStatus.cancelled),
    };
    notifyListeners();
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  @override
  void cancelChannelSetup() {
    cancelCalls++;
    super.cancelChannelSetup();
  }

  @override
  Future<bool> commitLibraryScan(Set<String> readyIds) async {
    commitCalls++;
    if (readyIds.isEmpty) return false;
    if (commitGate != null) await commitGate!.future;
    committedIds = Set.unmodifiable(readyIds);
    fixtureActor.publishInventory(selectedLibraryIds: committedIds);
    fixtureActor.publishInventory(
      media: _fixtureMedia
          .where((item) => readyIds.contains(item.libraryId))
          .toList(),
    );
    return true;
  }

  @override
  Future<ChannelPlanApplyResult> applyReviewedChannelPlan(
    List<Channel> planned, {
    required ChannelBuildMode mode,
    required List<Channel> expectedBase,
    Set<String> removeChannelIds = const {},
    ChannelOrder? channelOrder,
    Map<String, int> reviewedNumbers = const {},
  }) async {
    applyCalls++;
    if (applyGate != null) await applyGate!.future;
    if (failApply) throw StateError('synthetic apply failure');
    if (staleOnce && applyCalls == 1) {
      onStale?.call(this);
      return ChannelPlanApplyResult.stale;
    }
    fixtureActor.replaceChannels(
      composeChannelPlan(
        existing: channels
            .where((channel) => !removeChannelIds.contains(channel.id))
            .toList(),
        planned: planned,
        mode: mode,
      ),
    );
    return ChannelPlanApplyResult.applied;
  }
}

const _libraries = [
  PlexLibrary(id: 'movies', title: 'Movies', type: PlexLibraryType.movie),
  PlexLibrary(id: 'shows', title: 'Shows', type: PlexLibraryType.show),
  PlexLibrary(
    id: 'archive',
    title: 'Long Form Archive',
    type: PlexLibraryType.movie,
  ),
];

final _media = [
  for (final library in const ['movies', 'shows', 'archive'])
    for (var index = 0; index < 6; index++)
      PlexMediaItem(
        id: '$library-$index',
        title: '$library $index',
        type: library == 'shows' ? 'episode' : 'movie',
        duration: const Duration(minutes: 30),
        libraryId: library,
        parts: [PlexMediaPart(path: '/parts/$library/$index')],
        genres: const ['Drama'],
        grandparentRatingKey: library == 'shows' ? 'show-$index' : null,
        grandparentTitle: library == 'shows' ? 'Show $index' : null,
      ),
];

/// A desktop Review at text 2.0 with one removal and three updated rows, below
/// a header of the height the page has.
Future<void> _pumpShortReview(
  WidgetTester tester, {
  bool confirmed = false,
}) async {
  await tester.runAsync(loadPinnedTestFonts);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final updated = [
    for (var i = 1; i <= 3; i++) _generated('row $i', i, builderKey: 'row-$i'),
  ];
  final review = SetupReview(
    base: [
      ...updated,
      _generated('gone', 9, builderKey: 'gone'),
    ],
    plan: (
      channels: [
        for (final channel in updated)
          Channel(
            id: channel.id,
            number: channel.number,
            name: channel.name,
            source: const LibrarySource(
              libraryId: 'archive',
              libraryType: PlexLibraryType.movie,
            ),
            playbackMode: channel.playbackMode,
            anchor: channel.anchor,
            shuffleSeed: channel.shuffleSeed,
            builderKey: channel.builderKey,
          ),
      ],
      allocatedOriginals: 3,
      excludedOriginals: 0,
      allocatedExtras: 0,
      excludedExtras: 0,
      numberLimitExcluded: 0,
      existingSkipped: 0,
      unmatchedGenerated: const [],
      eligibleOriginalsByStrategy: const {},
      allocatedOriginalsByStrategy: const {},
      allocatedChannelsByStrategy: const {},
      truncated: false,
    ),
    mode: ChannelBuildMode.replace,
    strategyBySource: const {},
  );
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      builder: LineupCanvas.builder,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(48, 104, 48, 24),
          child: SetupReviewStep(
            review: review,
            notice: null,
            removalConfirmed: confirmed,
            header: const SizedBox(
              key: ValueKey('short-review-header'),
              height: 187,
            ),
            sourceOrder: const [],
            sourceLabel: (_) => 'Library',
            initialFilter: SetupReviewFilter.updated,
            restoreInitialFilter: true,
            initialSearch: '',
            onFilterChanged: (_) {},
            onSearchChanged: (_) {},
            isGeneratedSourceConfirmedGone: (_) => false,
            onBack: () {},
            onModeChanged: (_) {},
            onRemovalChanged: (_, _) {},
            onRemovalConfirmationChanged: (_) {},
            onApply: () {},
            onViewLineup: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String? _shortReviewFocus(WidgetTester tester) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? found;
  void look(Widget widget) => found ??= switch (widget.key) {
    ValueKey(value: 'channel-setup-replace-confirmation') => 'checkbox',
    ValueKey(value: 'back-to-configure') => 'Back',
    ValueKey(value: 'apply-reviewed-lineup') => 'Apply',
    ValueKey(value: 'review-build-method') => 'overview',
    ValueKey(value: final String key) when key.startsWith('review-channel-') =>
      'row',
    _ => null,
  };
  look(context.widget);
  context.visitAncestorElements((element) {
    look(element.widget);
    return found == null;
  });
  return found;
}

Future<void> _tabTo(
  WidgetTester tester,
  String target, {
  bool backwards = false,
}) async {
  for (var i = 0; i < 40; i++) {
    if (backwards) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    if (backwards) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    if (_shortReviewFocus(tester) == target) return;
  }
  fail('Tab never reached $target');
}

/// Whether the focused control, and the consent's sentence with its checkbox,
/// are whole in view, or fill it where they are taller.
void _expectFocusShown(WidgetTester tester, String target, String reason) {
  final focused = FocusManager.instance.primaryFocus!.context!;
  final list = find.byKey(const ValueKey('channel-setup-review-roster'));
  final window = Offset.zero & tester.view.physicalSize;
  final view = focused.findAncestorWidgetOfExactType<CustomScrollView>() == null
      ? window
      : tester.getRect(list).intersect(window);
  Rect rect(RenderObject? box) => MatrixUtils.transformRect(
    box!.getTransformTo(null),
    Offset.zero & (box as RenderBox).size,
  );
  for (final part in [
    rect(focused.findRenderObject()),
    if (target == 'checkbox')
      rect(focused.findAncestorRenderObjectOfType<RenderWrap>()),
  ]) {
    expect(
      math.min(part.bottom, view.bottom) - math.max(part.top, view.top),
      greaterThanOrEqualTo(math.min(part.height, view.height) - .5),
      reason: '$reason: $part in $view',
    );
  }
}

Channel _generated(String id, int number, {required String builderKey}) =>
    Channel(
      id: id,
      number: number,
      name: id,
      source: const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
      ),
      playbackMode: PlaybackMode.shuffle,
      anchor: DateTime.utc(2026),
      shuffleSeed: number,
      builderKey: builderKey,
    );

/// The platform sets the height of the segmented controls.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

Channel _missingSource(int index, {String? name}) => Channel(
  id: 'missing-$index',
  number: 90 + index,
  name: name ?? 'Missing collection $index',
  source: LibrarySource(
    libraryId: 'movies',
    libraryType: PlexLibraryType.movie,
    filters: {
      LibraryFilter.collection: [name ?? 'Missing collection $index'],
    },
  ),
  playbackMode: PlaybackMode.shuffle,
  anchor: DateTime.utc(2026),
  shuffleSeed: 90 + index,
  builderKey: 'missing-$index',
);

int _wholeReviewRows(WidgetTester tester) {
  final viewport = tester.getRect(
    find.byKey(const ValueKey('channel-setup-review-roster')),
  );
  return find
      .byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith('review-channel-'),
          _ => false,
        },
      )
      .evaluate()
      .map((row) => tester.getRect(find.byWidget(row.widget)))
      .where((row) => row.top >= viewport.top && row.bottom <= viewport.bottom)
      .length;
}

final _missingChannel = Channel(
  id: 'missing',
  number: 90,
  name: 'Retired collection',
  source: const LibrarySource(
    libraryId: 'movies',
    libraryType: PlexLibraryType.movie,
    filters: {
      LibraryFilter.collection: ['Retired collection'],
    },
  ),
  playbackMode: PlaybackMode.shuffle,
  anchor: DateTime.utc(2026),
  shuffleSeed: 90,
  builderKey: 'retired-collection',
);

final _workingPlaylist = PlexPlaylist(
  id: 'working',
  title: 'Working playlist',
  items: _media.where((item) => item.libraryId == 'movies').toList(),
);
final _partialMedia = [
  ..._media,
  for (var index = 0; index < 5; index++)
    PlexMediaItem(
      id: 'member-$index',
      title: 'Collection member $index',
      type: 'movie',
      duration: const Duration(minutes: 30),
      libraryId: 'movies',
      collections: const ['Working collection'],
      parts: [PlexMediaPart(path: '/parts/member/$index')],
    ),
];

class _CountingReview extends SetupReview {
  _CountingReview({required super.base, required super.plan})
    : super(mode: ChannelBuildMode.merge, strategyBySource: const {});

  int lookups = 0;

  @override
  Map<String, BuilderStrategy> get strategyBySource {
    lookups++;
    return super.strategyBySource;
  }
}
