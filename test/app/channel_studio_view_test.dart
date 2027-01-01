import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/air_check_verification.dart'
    show AirCheckVerification;
import 'package:lineup_desktop/app/channel_air_check.dart';
import 'package:lineup_desktop/app/channels_view.dart';
import 'package:lineup_desktop/app/channel_studio_draft.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';

import '../support/ui_fixture.dart';

Widget _studioDesktopCanvasBuilder(BuildContext context, Widget? child) =>
    DeviceProfileScope(
      profile: desktopProfile,
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

void main() {
  testWidgets('Studio labels and pinned preview footer fit at 1280 by 720', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = _channel(
      id: 'fit',
      number: 42,
      name: 'Evening films',
      source: const ManualSource([
        ChannelItem(id: 'one', title: 'One', duration: Duration(minutes: 30)),
      ]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [_media('one')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await _settleAirCheck(tester);
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Edited films',
    );
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    for (final label in ['Channel name', 'Number', 'Playback order']) {
      final text = find.text(label).first;
      expect(tester.getRect(text).height, greaterThan(0));
      expect(
        tester.getTopLeft(text).dy,
        greaterThanOrEqualTo(
          tester.getTopLeft(find.byKey(const Key('studio-scroll'))).dy,
        ),
      );
    }
    await tester.ensureVisible(find.byKey(const Key('air-check-footer')));
    final footer = tester.getRect(find.byKey(const Key('air-check-footer')));
    final panel = tester.getRect(find.byKey(const Key('channel-air-check')));
    expect(footer.bottom, lessThanOrEqualTo(panel.bottom));
    expect(find.byKey(const Key('air-check-selection')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final mode in ChannelStudioMode.values) {
    for (final tv in [false, true]) {
      testWidgets('Studio full field labels and status mode=$mode tv=$tv', (
        tester,
      ) async {
        tester.view
          ..physicalSize = tv ? const Size(1920, 1080) : const Size(1280, 720)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final original = _channel(
          id: 'modes',
          number: 42,
          name: 'Mode example',
          builderKey: mode == ChannelStudioMode.inspectGenerated
              ? 'builder:modes'
              : null,
          source: const ManualSource([
            ChannelItem(
              id: 'one',
              title: 'One',
              duration: Duration(minutes: 30),
            ),
          ]),
        );
        final controller = _RecordingSaveController(
          scenario: LineupScenario(
            channels: [original],
            availableMedia: [_media('one')],
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(
            controller,
            mode,
            channel: mode == ChannelStudioMode.createCustom ? null : original,
            profile: profileFor(tv),
            textScaler: const TextScaler.linear(1.3),
          ),
        );
        await _settleAirCheck(tester);
        final persisted =
            mode == ChannelStudioMode.editCustom ||
            mode == ChannelStudioMode.inspectGenerated;
        expect(
          find.descendant(
            of: find.byKey(const Key('studio-status-tag')),
            matching: find.text(persisted ? 'Saved' : 'Draft'),
          ),
          findsOneWidget,
        );
        for (final label in ['Channel name', 'Number', 'Playback order']) {
          final rect = tester.getRect(find.text(label).first);
          final viewport = tester.getRect(
            find.byKey(const Key('studio-scroll')),
          );
          expect(
            viewport.inflate(.01).contains(rect.topLeft),
            isTrue,
            reason: '$label top',
          );
          expect(
            viewport.inflate(.01).contains(rect.bottomRight),
            isTrue,
            reason: '$label bottom',
          );
        }
        if (persisted) {
          await tester.enterText(
            find.byKey(const Key('studio-name')),
            'Changed mode',
          );
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const Key('studio-status-tag')),
              matching: find.text('Unsaved changes'),
            ),
            findsOneWidget,
          );
          for (final label in ['Channel name', 'Number', 'Playback order']) {
            final rect = tester.getRect(find.text(label).first);
            final viewport = tester.getRect(
              find.byKey(const Key('studio-scroll')),
            );
            expect(
              viewport.inflate(.01).contains(rect.topLeft),
              isTrue,
              reason: '$label edited top',
            );
            expect(
              viewport.inflate(.01).contains(rect.bottomRight),
              isTrue,
              reason: '$label edited bottom',
            );
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final manual in [false, true]) {
    for (final configuration in [
      (name: 'desktop', size: const Size(1280, 720), tv: false, text: 1.0),
      (name: 'tv', size: const Size(1920, 1080), tv: true, text: 1.0),
      (name: 'tv130', size: const Size(1920, 1080), tv: true, text: 1.3),
      (name: 'stacked', size: const Size(700, 720), tv: false, text: 1.3),
    ]) {
      testWidgets(
        'Studio preview stays in actual viewport ${configuration.name} manual=$manual',
        (tester) async {
          tester.view
            ..physicalSize = configuration.size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final expandSynopsis = configuration.name == 'stacked' && manual;
          final items = [
            for (var i = 0; i < 10; i++)
              _media(
                'fit-$i',
                libraryId: 'movies',
                summary: expandSynopsis
                    ? 'A long program synopsis. ' * 60
                    : null,
              ),
          ];
          final original = _channel(
            id: 'viewport',
            number: 42,
            name: 'Viewport',
            source: manual
                ? ManualSource([
                    for (final item in items)
                      ChannelItem(
                        id: item.id,
                        title: item.title,
                        duration: item.duration,
                      ),
                  ])
                : const LibrarySource(
                    libraryId: 'movies',
                    libraryType: PlexLibraryType.movie,
                  ),
          );
          final controller = _FailingSaveController(
            scenario: LineupScenario(
              channels: [original],
              libraries: const [
                PlexLibrary(
                  id: 'movies',
                  title: 'Movies',
                  type: PlexLibraryType.movie,
                ),
              ],
              selectedLibraryIds: {'movies'},
              availableMedia: items,
            ),
          );
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            _studio(
              controller,
              ChannelStudioMode.editCustom,
              channel: original,
              clock: expandSynopsis
                  ? () => DateTime.utc(2026, 1, 1, 0, 10)
                  : null,
              profile: profileFor(configuration.tv),
              textScaler: TextScaler.linear(configuration.text),
            ),
          );
          await _settleAirCheck(tester);
          final outer = find
              .descendant(
                of: find.byKey(const Key('studio-scroll')),
                matching: find.byType(Scrollable),
              )
              .first;
          final outerState = tester.state<ScrollableState>(outer);
          Future<void> revealPreview() => _revealStudioPreview(tester);
          void expectFooterVisible() {
            final viewport = tester
                .getRect(find.byKey(const Key('studio-scroll')))
                .inflate(.1);
            final footer = tester.getRect(
              find.byKey(const Key('air-check-footer')),
            );
            expect(
              viewport.contains(footer.topLeft),
              isTrue,
              reason: 'footer top in real viewport',
            );
            expect(
              viewport.contains(footer.bottomRight),
              isTrue,
              reason: 'footer bottom in real viewport',
            );
            expect(
              footer.bottom,
              lessThanOrEqualTo(tester.view.physicalSize.height + .1),
            );
            expect(
              find.text('Show next 6 hours').hitTestable(),
              findsOneWidget,
            );
          }

          await revealPreview();
          expectFooterVisible();
          final height = tester
              .getSize(find.byKey(const Key('channel-air-check')))
              .height;
          final prior = outerState.position.pixels;
          await tester.dragFrom(
            Offset(
              tester.getRect(find.byKey(const Key('studio-scroll'))).left + 2,
              400,
            ),
            const Offset(0, -60),
          );
          await tester.pumpAndSettle();
          expect(
            tester.getSize(find.byKey(const Key('channel-air-check'))).height,
            closeTo(height, .1),
            reason: 'ordinary scroll does not resize preview',
          );
          outerState.position.jumpTo(prior);
          await tester.pumpAndSettle();
          // A save failure inserts the existing notice above the station. The
          // allocation must follow its actual new position, preserving the error.
          await tester.enterText(
            find.byKey(const Key('studio-name')),
            'Changed viewport',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Save changes'));
          await tester.pumpAndSettle();
          expect(find.byType(LineupNotice), findsOneWidget);
          await revealPreview();
          expectFooterVisible();
          final preview = tester.widget<ChannelAirCheck>(
            find.byType(ChannelAirCheck),
          );
          final future = preview.verification.result.preview!.programs
              .firstWhere(
                (program) => program.scheduled.start.isAfter(preview.clock()),
              );
          final row = find.byKey(ValueKey('air-check-program-${future.id}'));
          final inner = find.descendant(
            of: find.byKey(const Key('air-check-schedule-list')),
            matching: find.byType(Scrollable),
          );
          for (
            var attempt = 0;
            row.hitTestable().evaluate().isEmpty && attempt < 30;
            attempt++
          ) {
            final rect = tester.getRect(inner);
            await tester.dragFrom(
              Offset(rect.center.dx, rect.bottom - 20),
              const Offset(0, -100),
            );
            await tester.pumpAndSettle();
          }
          expect(row.hitTestable(), findsOneWidget);

          await tester.tap(row);
          await tester.pumpAndSettle();
          final detail = tester.getRect(
            find.byKey(const Key('air-check-selection')),
          );
          final previewViewport = tester.getRect(inner).inflate(.1);
          expect(previewViewport.contains(detail.topLeft), isTrue);
          expect(previewViewport.contains(detail.bottomRight), isTrue);
          expect(find.text('Back to now').hitTestable(), findsOneWidget);
          expectFooterVisible();
          final backToNow = find.text('Back to now');
          if (expandSynopsis) {
            await tester.tap(find.text('Read more'));
            await tester.pumpAndSettle();
            await tester
                .state<ScrollableState>(inner)
                .position
                .ensureVisible(tester.renderObject(backToNow), alignment: 1);
            await tester.pumpAndSettle();
            expect(find.text('Show less'), findsOneWidget);
            expect(backToNow.hitTestable(), findsOneWidget);
            expect(find.text('ON NOW').hitTestable(), findsNothing);
          }
          await tester.tap(backToNow);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('air-check-selection')), findsNothing);
          if (expandSynopsis) {
            final live = find.text('ON NOW').hitTestable();
            expect(live, findsOneWidget);
            expect(
              tester.getRect(inner).contains(tester.getCenter(live)),
              isTrue,
            );
          }
          if (configuration.name != 'stacked') {
            outerState.position.jumpTo(0);
            tester.view.physicalSize = configuration.tv
                ? const Size(1512, 945)
                : const Size(1152, 720);
            await tester.pumpAndSettle();
            await revealPreview();
            expectFooterVisible();
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'Studio wide tall controls use a reachable bounded viewport at remainder boundaries',
    (tester) async {
      tester.view
        ..physicalSize = const Size(800, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final original = _channel(
        id: 'remainder',
        number: 7,
        name: 'Remainder',
        source: const PlaylistSource('playlist'),
        mode: PlaybackMode.block,
        blockSize: 5,
      );
      final controller = _ExpectedBaseController(
        scenario: LineupScenario(
          channels: [original],
          availablePlaylists: [_playlist('playlist')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      final outer = find
          .descendant(
            of: find.byKey(const Key('studio-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(outer).position;
      double remainder() {
        final viewport = tester.getRect(find.byKey(const Key('studio-scroll')));
        final panel = tester.getRect(
          find.byKey(const Key('channel-air-check')),
        );
        final scale = LineupCanvas.scaleOf(
          tester.element(find.byType(ChannelAirCheck)),
        );
        return viewport.bottom - panel.top - position.pixels * scale;
      }

      Future<void> revealAndVerify() async {
        await _revealStudioPreview(tester);
        final viewport = tester
            .getRect(find.byKey(const Key('studio-scroll')))
            .inflate(.1);
        final panel = tester.getRect(
          find.byKey(const Key('channel-air-check')),
        );
        final footer = tester.getRect(
          find.byKey(const Key('air-check-footer')),
        );
        expect(panel.height, closeTo(viewport.height - .2, .1));
        expect(viewport.contains(footer.topLeft), isTrue);
        expect(viewport.contains(footer.bottomRight), isTrue);
        expect(find.text('Show next 6 hours').hitTestable(), findsOneWidget);
        expect(
          tester
              .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
              .viewportHeight,
          isNotNull,
        );
      }

      final smallPositive = remainder();
      expect(smallPositive, greaterThan(0));
      expect(
        smallPositive,
        lessThan(
          tester.getRect(find.byKey(const Key('channel-air-check'))).height,
        ),
      );
      await revealAndVerify();
      tester.view.physicalSize = Size(800, 600 - smallPositive);
      await tester.pumpAndSettle();
      expect(remainder(), closeTo(0, .1));
      await revealAndVerify();
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'My retained draft',
      );
      await tester.pumpAndSettle();
      controller.fixtureActor.replaceChannels([
        _channel(
          id: original.id,
          number: original.number,
          name:
              'A different saved version with a longer synthetic channel name',
          source: original.source,
          mode: original.playbackMode,
          blockSize: original.blockSize,
        ),
      ]);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Another edit was saved first'), findsOneWidget);
      expect(remainder(), lessThan(0));
      await revealAndVerify();
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in [
    ChannelStudioMode.createCustom,
    ChannelStudioMode.duplicateCustom,
    ChannelStudioMode.inspectGenerated,
  ]) {
    testWidgets('Studio owns untouched preview footer state $mode', (
      tester,
    ) async {
      final original = _channel(
        id: 'footer-mode',
        number: 7,
        name: 'Mode',
        builderKey: mode == ChannelStudioMode.inspectGenerated
            ? 'builder:mode'
            : null,
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
        ),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [_media('one', libraryId: 'movies')],
        ),
      );
      addTearDown(controller.dispose);
      final studio = GlobalKey<ChannelStudioViewState>();
      await tester.pumpWidget(
        _studio(
          controller,
          mode,
          studioKey: studio,
          channel: mode == ChannelStudioMode.createCustom ? null : original,
        ),
      );
      await _settleAirCheck(tester);
      expect(studio.currentState!.dirty, isFalse);
      expect(
        find.text(
          mode == ChannelStudioMode.inspectGenerated
              ? 'Matches the saved channel'
              : 'Updates as you edit',
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets(
    'Studio footer distinguishes refreshed metadata from unsaved identity and recipe edits',
    (tester) async {
      final original = _channel(
        id: 'footer-edits',
        number: 7,
        name: 'Original title',
        source: const ManualSource([
          ChannelItem(
            id: 'one',
            title: 'Old snapshot title',
            duration: Duration(minutes: 30),
          ),
        ]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [
            _media(
              'one',
              title: 'Fresh catalog title',
              thumbPath: '/library/metadata/one/thumb',
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      final studio = GlobalKey<ChannelStudioViewState>();
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: studio,
        ),
      );
      await _settleAirCheck(tester);
      expect(studio.currentState!.dirty, isFalse);
      expect(find.text('Fresh catalog title'), findsWidgets);
      expect(find.text('Matches the saved channel'), findsOneWidget);
      for (final change in [
        ('studio-name', 'New title', 'Original title'),
        ('studio-number', '8', '7'),
      ]) {
        await tester.enterText(find.byKey(Key(change.$1)), change.$2);
        await tester.pumpAndSettle();
        expect(find.text('Unsaved changes'), findsOneWidget);
        expect(find.text('Updates as you edit'), findsOneWidget);
        await tester.enterText(find.byKey(Key(change.$1)), change.$3);
        await tester.pumpAndSettle();
        expect(studio.currentState!.dirty, isFalse);
        expect(find.text('Matches the saved channel'), findsOneWidget);
      }
      await _chooseDropdown(tester, 'studio-playback-order', 'Shuffle');
      await _settleAirCheck(tester);
      expect(find.text('Updates as you edit'), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(controller.saved, isNotNull);
      expect(studio.currentState!.dirty, isFalse);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Matches the saved channel'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Another edit',
      );
      await tester.pumpAndSettle();
      expect(find.text('Updates as you edit'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Original title',
      );
      await tester.pumpAndSettle();
      expect(find.text('Matches the saved channel'), findsOneWidget);
    },
  );

  testWidgets('Studio requests sized artwork only for built program rows', (
    tester,
  ) async {
    final media = [
      for (var i = 0; i < 200; i++) _media('art-$i', thumbPath: '/art/$i'),
    ];
    final original = _channel(
      id: 'art',
      number: 42,
      name: 'Artwork',
      source: ManualSource([
        for (final item in media)
          ChannelItem(
            id: item.id,
            title: item.title,
            duration: item.duration,
            poster: Uri.parse(item.thumbPath!),
          ),
      ]),
    );
    final controller = _SizedArtworkController(
      scenario: LineupScenario(channels: [original], availableMedia: media),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await _settleAirCheck(tester);
    expect(controller.artworkRequests, isNotEmpty);
    expect(
      controller.artworkRequests.map((call) => call.$1).toSet().length,
      lessThan(200),
    );
    expect(
      controller.artworkRequests.every(
        (call) => call.$2 == 132 && call.$3 == 192,
      ),
      isTrue,
    );
    final before = controller.artworkRequests.map((call) => call.$1).toSet();
    final list = find.descendant(
      of: find.byKey(const Key('studio-rundown')),
      matching: find.byType(Scrollable),
    );
    await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(list).position;
    final offset = position.pixels;
    await tester.drag(list, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(offset));
    expect(
      controller.artworkRequests
          .map((call) => call.$1)
          .toSet()
          .difference(before),
      isNotEmpty,
    );
  });

  for (final tv in [false, true]) {
    testWidgets('Studio rundown hint names available controls TV=$tv', (
      tester,
    ) async {
      final channel = _channel(
        id: 'manual-hint',
        number: 1,
        name: 'Manual',
        source: const ManualSource([
          ChannelItem(
            id: 'first',
            title: 'First',
            duration: Duration(minutes: 20),
          ),
          ChannelItem(
            id: 'second',
            title: 'Second',
            duration: Duration(minutes: 20),
          ),
        ]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(channels: [channel]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: channel,
          profile: profileFor(tv),
        ),
      );
      await _settleAirCheck(tester);

      void expectHint(String? count, String controls) {
        final hint = find.text([?count, controls].join(' · '));
        expect(hint, findsOneWidget);
        if (tv) {
          final text = tester.widget<Text>(hint).data!;
          for (final key in ['Alt', 'Delete', 'drag', 'Clear search']) {
            expect(text, isNot(contains(key)));
          }
        }
      }

      const tvControls =
          'Use Move to… or the arrows on each program to reorder';
      const desktopControls = 'Alt+Up/Down reorders · Delete removes';
      const desktopFilteredControls =
          '$desktopControls · Clear search to drag reorder';
      expectHint(null, tv ? tvControls : desktopControls);
      await tester.enterText(
        find.byKey(const Key('studio-rundown-search')),
        's',
      );
      await tester.pumpAndSettle();
      expectHint('2 of 2 shown', tv ? tvControls : desktopFilteredControls);
      await tester.enterText(
        find.byKey(const Key('studio-rundown-search')),
        'Second',
      );
      await tester.pumpAndSettle();
      expectHint('1 of 2 shown', tv ? tvControls : desktopFilteredControls);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'manual counts distinguish total programs from filtered matches',
    (tester) async {
      final media = [
        for (var index = 0; index < 20; index++)
          _media('program-$index', title: 'Program $index'),
      ];
      final channel = _channel(
        id: 'manual-counts',
        number: 1,
        name: 'Manual counts',
        source: ManualSource([
          for (final item in media)
            ChannelItem(
              id: item.id,
              title: item.title,
              duration: item.duration,
            ),
        ]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(channels: [channel], availableMedia: media),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: channel),
      );
      await _settleAirCheck(tester);
      Finder tab(String key, String label) => find.descendant(
        of: find.byKey(Key(key)),
        matching: find.text(label, findRichText: true),
      );
      expect(
        tab('studio-manual-rundown-stage', 'Channel programs · 20'),
        findsOneWidget,
      );
      expect(find.text('20 added'), findsNothing);
      expect(find.text('20 hand-picked programs'), findsNothing);
      expect(
        find.text('Alt+Up/Down reorders · Delete removes'),
        findsOneWidget,
      );
      expect(find.textContaining('1 of 20'), findsWidgets);
      final rundownSearch = find.byKey(const Key('studio-rundown-search'));
      await tester.enterText(rundownSearch, 'Program');
      await tester.pumpAndSettle();
      expect(
        find.text(
          '20 of 20 shown · Alt+Up/Down reorders · Delete removes · Clear search to drag reorder',
        ),
        findsOneWidget,
      );
      await tester.enterText(rundownSearch, 'Program 1');
      await tester.pumpAndSettle();
      expect(
        find.text(
          '11 of 20 shown · Alt+Up/Down reorders · Delete removes · Clear search to drag reorder',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('2 of 20'), findsWidgets);

      await _selectStudioStage(tester, 'studio-manual-browse-stage');
      final browseSearch = find.byKey(const Key('studio-search'));
      await tester.enterText(browseSearch, 'Program');
      await tester.pumpAndSettle();
      expect(
        tab('studio-manual-browse-stage', 'Browse library · 20'),
        findsOneWidget,
      );
      await tester.enterText(browseSearch, 'Program 1');
      await tester.pumpAndSettle();
      expect(
        tab('studio-manual-browse-stage', 'Browse library · 11'),
        findsOneWidget,
      );
      expect(find.textContaining(' added'), findsNothing);
      await tester.enterText(browseSearch, '');
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester
            .widgetList<Semantics>(find.byType(Semantics))
            .where((widget) => widget.properties.liveRegion == true)
            .map((widget) => widget.properties.label),
        contains('20 added'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Studio rundown icon actions expose accessible names', (
    tester,
  ) async {
    const first = ChannelItem(
      id: 'first',
      title: 'First',
      duration: Duration(minutes: 20),
    );
    const second = ChannelItem(
      id: 'second',
      title: 'Second',
      duration: Duration(minutes: 20),
    );
    final channel = _channel(
      id: 'manual',
      number: 1,
      name: 'Manual',
      source: const ManualSource([first, second]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(channels: [channel]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: channel),
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Move First earlier in channel Manual',
      'Move First later in channel Manual',
      'Remove from channel',
    ]) {
      final node = tester.getSemantics(find.byTooltip(label).first);
      expect(node.label, label);
      expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
    }
    final move = tester.getSemantics(
      find.byTooltip('Move First later in channel Manual'),
    );
    expect(move.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await tester.enterText(
      find.byKey(const Key('studio-rundown-search')),
      'First',
    );
    await tester.pumpAndSettle();
    final clearSearch = find.byTooltip('Clear channel program search');
    final clearNode = tester.getSemantics(clearSearch);
    expect(clearNode.label, 'Clear channel program search');
    expect(clearNode.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(clearNode.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    final rundownSearch = find.byKey(const Key('studio-rundown-search'));
    final rundownEditable = find.descendant(
      of: rundownSearch,
      matching: find.byType(EditableText),
    );
    final searchFocus = tester.widget<EditableText>(rundownEditable).focusNode;
    void expectExposedClearButton() {
      final traversedClearNode = tester.semantics
          .simulatedAccessibilityTraversal()
          .singleWhere(
            (node) =>
                node.label == 'Clear channel program search' &&
                node.getSemanticsData().flagsCollection.isButton,
          );
      for (
        var ancestor = traversedClearNode.parent;
        ancestor != null;
        ancestor = ancestor.parent
      ) {
        expect(
          ancestor.getSemanticsData().flagsCollection.isTextField,
          isFalse,
          reason:
              'macOS exposes native text fields as leaves, hiding descendants',
        );
      }
    }

    expectExposedClearButton();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(clearSearch));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Clear channel program search'), findsOneWidget);
    expectExposedClearButton();
    await mouse.removePointer();
    expect(searchFocus.hasPrimaryFocus, isTrue);
    await tester.tap(clearSearch);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('studio-rundown-search')))
          .controller!
          .text,
      isEmpty,
    );
    expect(searchFocus.hasPrimaryFocus, isTrue);
    expect(
      find.byTooltip('Move First later in channel Manual'),
      findsOneWidget,
    );
    expect(clearSearch, findsNothing);
    await tester.enterText(rundownSearch, 'Second');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final clearIcon = find.descendant(
      of: clearSearch,
      matching: find.byType(Icon),
    );
    expect(Focus.of(tester.element(clearIcon)).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(rundownSearch).controller!.text, isEmpty);
    expect(clearSearch, findsNothing);
    expect(searchFocus.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  }, semanticsEnabled: true);
  testWidgets(
    'NF-12 conflict replacement clears browse undo and pending choices',
    (tester) async {
      final original = _channel(
        id: 'undo-conflict',
        number: 27,
        name: 'Undo conflict',
        source: ManualSource([channelItemFor(_media('one'))]),
      );
      final external = _channel(
        id: original.id,
        number: original.number,
        name: 'External edit',
        source: original.source,
      );
      final controller = _ExpectedBaseController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [_media('one'), _media('two'), _media('three')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      await tester.ensureVisible(find.textContaining('Browse library'));
      await tester.tap(find.textContaining('Browse library'));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('studio-result-two')));
      await tester.tap(find.byKey(const Key('studio-result-two')));
      await _settleAirCheck(tester);
      expect(find.text('Undo last addition'), findsOneWidget);
      controller.fixtureActor.replaceChannels([external]);
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('studio-search')), 'three');
      await tester.ensureVisible(find.text('Select'));
      await tester.tap(find.text('Select'));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('studio-result-three')));
      await tester.tap(find.byKey(const Key('studio-result-three')));
      await tester.pump();
      expect(find.text('Add selected (1)'), findsOneWidget);
      await tester.ensureVisible(find.text('Use saved version…'));
      await tester.tap(find.text('Use saved version…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use saved version'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Browse library'));
      await tester.tap(find.textContaining('Browse library'));
      await tester.pump();
      expect(find.text('Undo last addition'), findsNothing);
      expect(find.text('Select'), findsOneWidget);
      expect(find.text('Add selected (1)'), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('studio-search')))
            .controller!
            .text,
        isEmpty,
      );
    },
  );

  for (final removeAll in [false, true]) {
    testWidgets(
      'NF-12 removal prunes ${removeAll ? 'last' : 'partial'} undo occurrences',
      (tester) async {
        final controller = _RecordingSaveController(
          scenario: LineupScenario(
            availableMedia: [_media('one'), _media('two')],
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.createCustom),
        );
        await _settleAirCheck(tester);
        await tester.ensureVisible(find.text('Select'));
        await tester.tap(find.text('Select'));
        await tester.pump();
        for (final id in ['one', 'two']) {
          await tester.ensureVisible(find.byKey(Key('studio-result-$id')));
          await tester.tap(find.byKey(Key('studio-result-$id')));
        }
        await tester.pump();
        await tester.ensureVisible(find.text('Add selected (2)'));
        await tester.tap(find.text('Add selected (2)'));
        await tester.pump();
        expect(find.text('Undo last addition'), findsOneWidget);
        await tester.ensureVisible(find.textContaining('Channel programs · 2'));
        await tester.tap(find.textContaining('Channel programs · 2'));
        await tester.pump();
        for (var index = 0; index < (removeAll ? 2 : 1); index++) {
          final button = find
              .ancestor(
                of: find.byTooltip('Remove from channel').first,
                matching: find.byType(IconButton),
              )
              .first;
          tester.widget<IconButton>(button).onPressed!();
          await tester.pump();
        }
        if (!removeAll) {
          await tester.ensureVisible(find.textContaining('Browse library'));
          await tester.tap(find.textContaining('Browse library'));
          await tester.pump();
          expect(find.text('Undo last addition'), findsOneWidget);
          await tester.ensureVisible(find.text('Undo last addition'));
          await tester.tap(find.text('Undo last addition'));
          await tester.pump();
          expect(find.textContaining('Channel programs · 0'), findsOneWidget);
        } else {
          expect(find.text('Undo last addition'), findsNothing);
        }
      },
    );
  }

  testWidgets(
    'desktop programming shows source facts with its original separators',
    (tester) async {
      final controller = FixtureController(
        scenario: LineupScenario(
          libraries: const [
            PlexLibrary(
              id: 'shows',
              title: 'TV Shows',
              type: PlexLibraryType.show,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      for (final (source, summary) in <(ContentSource, String)>[
        (
          const LibrarySource(
            libraryId: 'shows',
            libraryType: PlexLibraryType.show,
            includeWatched: false,
            filters: {
              LibraryFilter.collection: ['Prestige'],
              LibraryFilter.genre: ['Drama'],
            },
            order: LibraryOrder.addedDescending,
          ),
          'Library: TV Shows · Collection: Prestige · Genre: Drama · Newest first · unwatched only',
        ),
        (const ManualSource([]), '0 hand-picked programs'),
        (ManualSource([_itemForHealth(1)]), '1 hand-picked program'),
        (
          ManualSource([_itemForHealth(1), _itemForHealth(2)]),
          '2 hand-picked programs',
        ),
        (
          const MixedSource(
            sources: [PlaylistSource('one'), PlaylistSource('two')],
            interleave: true,
          ),
          '2-source mix · interleaved',
        ),
      ]) {
        final channel = _channel(
          id: 'source',
          number: 1,
          name: 'Source',
          source: source,
        );
        await tester.pumpWidget(
          _studio(
            controller,
            ChannelStudioMode.inspectGenerated,
            channel: channel,
          ),
        );
        await _settleAirCheck(tester);
        expect(
          find.descendant(
            of: find.byKey(const Key('studio-programming')),
            matching: find.text(summary),
          ),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets('new, edit, inspect, and duplicate are full-page Studio modes', (
    tester,
  ) async {
    final custom = _channel(id: 'custom', number: 4, name: 'Custom four');
    final generated = _channel(
      id: 'generated',
      number: 8,
      name: 'Generated eight',
      builderKey: 'builder:eight',
      source: const PlaylistSource('playlist'),
      mode: PlaybackMode.block,
      blockSize: 4,
    );
    final fixture = UiFixture(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [custom, generated],
      ),
    );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');

    await tester.tap(find.text('Add a custom channel'));
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsOneWidget);
    expect(find.text('Schedule preview'), findsOneWidget);
    expect(find.text('New channel'), findsWidgets);
    expect(find.text('1'), findsWidgets);
    await tester.tap(find.text('‹ Manage channels'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Open Custom four'));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Schedule preview'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('‹ Manage channels'));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Open Custom four');

    await tester.tap(find.byTooltip('Open Generated eight'));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Schedule preview'), findsOneWidget);
    expect(
      find.text(
        'Programming and playback order are read-only and will be preserved exactly.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Mini-marathons of 4'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Renamed eight',
    );
    await tester.enterText(find.byKey(const Key('studio-number')), '13');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate as custom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(_fieldText(tester, 'studio-name'), 'Renamed eight');
    expect(_fieldText(tester, 'studio-number'), '13');
    await tester.tap(find.text('Duplicate as custom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard changes'));
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsOneWidget);
    expect(find.text('Schedule preview'), findsOneWidget);
    expect(find.text('Draft'), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('studio-name')))
          .controller!
          .text,
      'Generated eight copy',
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('studio-number')))
          .controller!
          .text,
      '1',
    );
    expect(fixture.controller.channels.map((channel) => channel.toJson()), [
      custom.toJson(),
      generated.toJson(),
    ]);
  });

  testWidgets('saved Studio restores focus to its lineup row', (tester) async {
    final fixture = UiFixture(
      controller: _ShellTuneController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel(
              id: 'custom',
              number: 4,
              name: 'Custom',
              source: ManualSource([
                ChannelItem(
                  id: 'program',
                  title: 'Program',
                  duration: const Duration(hours: 1),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.tap(find.byTooltip('Open Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('‹ Manage channels'));
    await tester.pumpAndSettle();

    final open = find.byTooltip('Open Renamed');
    expect(open, findsOneWidget);
    expect(Focus.of(tester.element(open)).hasFocus, isTrue);
  });

  testWidgets('duplicate and generated saves preserve the complete recipe', (
    tester,
  ) async {
    final original = _channel(
      id: 'source-id',
      number: 7,
      name: 'Source',
      builderKey: 'builder:source',
      source: const PlaylistSource('playlist-7'),
      mode: PlaybackMode.shuffle,
      blockSize: 11,
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availablePlaylists: [_playlist('playlist-7')],
      ),
    );
    addTearDown(controller.dispose);

    final createdAt = DateTime.utc(2026, 11, 15, 16);
    await tester.pumpWidget(
      _studio(
        controller,
        ChannelStudioMode.duplicateCustom,
        channel: original,
        clock: () => createdAt,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    final duplicate = controller.saved!;
    expect(duplicate.id, isNot(original.id));
    expect(duplicate.number, 1);
    expect(duplicate.name, 'Source copy');
    expect(duplicate.builderKey, isNull);
    expect(duplicate.source.toJson(), original.source.toJson());
    expect(duplicate.playbackMode, original.playbackMode);
    expect(duplicate.blockSize, original.blockSize);
    expect(
      duplicate.anchor,
      _staggeredPreviewAnchor(duplicate, controller, createdAt),
    );
    expect(duplicate.shuffleSeed, original.shuffleSeed);
    expect(controller.expectedBase, isNull);
    expect(controller.channels.single.toJson(), original.toJson());

    final custom = _channel(
      id: 'custom-id',
      number: 9,
      name: 'Custom source',
      source: const PlaylistSource('custom-playlist'),
      mode: PlaybackMode.block,
      blockSize: 5,
    );
    controller
      ..fixtureActor.publishInventory(playlists: [_playlist('custom-playlist')])
      ..fixtureActor.replaceChannels([custom])
      ..saved = null;
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: custom),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Edited');
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(controller.saved!.id, custom.id);
    expect(controller.saved!.number, custom.number);
    expect(controller.saved!.builderKey, isNull);
    expect(controller.saved!.source.toJson(), custom.source.toJson());
    expect(controller.saved!.playbackMode, custom.playbackMode);
    expect(controller.saved!.blockSize, custom.blockSize);
    expect(controller.saved!.anchor, custom.anchor);
    expect(controller.saved!.shuffleSeed, custom.shuffleSeed);
    expect(controller.expectedBase?.toJson(), custom.toJson());

    controller.fixtureActor.replaceChannels([original]);
    controller.fixtureActor.publishInventory(
      playlists: [_playlist('playlist-7')],
    );
    controller.saved = null;
    await tester.pumpWidget(
      _studio(
        controller,
        ChannelStudioMode.inspectGenerated,
        channel: original,
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
    await tester.pump();
    expect(find.text('Unsaved changes'), findsOneWidget);
    tester
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Save identity'),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    expect(controller.saved!.id, original.id);
    expect(controller.saved!.builderKey, original.builderKey);
    expect(controller.saved!.source.toJson(), original.source.toJson());
    expect(controller.saved!.playbackMode, original.playbackMode);
    expect(controller.saved!.blockSize, original.blockSize);
    expect(controller.saved!.anchor, original.anchor);
    expect(controller.saved!.shuffleSeed, original.shuffleSeed);
    expect(controller.expectedBase?.toJson(), original.toJson());
  });

  testWidgets('all occupied numbers produce an explicit unsaveable draft', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (var number = 1; number <= 1000; number++)
            _channel(
              id: 'channel-$number',
              number: number,
              name: 'Channel $number',
            ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.tap(find.text('Add a custom channel'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('No channel numbers are available'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save channel'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('studio-number')))
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('exhausted duplicate stays exact while edit reuses its number', (
    tester,
  ) async {
    final channels = [
      for (var number = 1; number <= 1000; number++)
        _channel(
          id: 'channel-$number',
          number: number,
          name: 'Channel $number',
          source: number == 500
              ? const PlaylistSource('kept-playlist')
              : const LibrarySource(
                  libraryId: 'movies',
                  libraryType: PlexLibraryType.movie,
                ),
          mode: number == 500 ? PlaybackMode.shuffle : PlaybackMode.sequential,
          blockSize: number == 500 ? 13 : null,
        ),
    ];
    final controller = FixtureController(
      scenario: LineupScenario(channels: channels),
    );
    addTearDown(controller.dispose);
    final original = channels[499];

    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.duplicateCustom, channel: original),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No channel numbers are available'),
      findsOneWidget,
    );
    expect(_fieldText(tester, 'studio-number'), isEmpty);
    expect(find.text('Playlist: kept-playlist'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save channel'),
          )
          .onPressed,
      isNull,
    );

    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    expect(_fieldText(tester, 'studio-number'), '500');
    expect(
      find.textContaining('No channel numbers are available'),
      findsNothing,
    );
  });

  testWidgets(
    'identity validation names conflicts and focuses the first error',
    (tester) async {
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [_channel(id: 'taken', number: 7, name: 'The Seven')],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [_media('valid', libraryId: 'movies')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('studio-name')), '');
      await tester.enterText(find.byKey(const Key('studio-number')), '7');
      await tester.tap(find.text('Save channel'));
      await tester.pump();

      expect(find.text('Enter a channel name.'), findsOneWidget);
      expect(
        find.text('Channel 7 is already used by The Seven.'),
        findsOneWidget,
      );
      expect(find.text('Use next available'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Channel name');
      await tester.ensureVisible(find.text('Use next available'));
      await tester.tap(find.text('Use next available'));
      await tester.pump();
      expect(_fieldText(tester, 'studio-number'), '1');
    },
  );

  testWidgets('failed save preserves the draft and announces rollback', (
    tester,
  ) async {
    final original = _channel(
      id: 'custom',
      number: 3,
      name: 'Original',
      source: const PlaylistSource('playlist'),
    );
    final controller = _FailingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availablePlaylists: [_playlist('playlist')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Complete draft',
    );
    await tester.pump();
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save changes'))
        .onPressed!();
    await tester.pumpAndSettle();

    expect(controller.channels.single.toJson(), original.toJson());
    expect(find.textContaining('No lineup changes were saved'), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('studio-name')))
          .controller!
          .text,
      'Complete draft',
    );
  });

  testWidgets('save progress is live and failure restores the save action', (
    tester,
  ) async {
    final original = _channel(
      id: 'custom',
      number: 3,
      name: 'Original',
      source: const PlaylistSource('playlist'),
    );
    final controller = _BlockingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availablePlaylists: [_playlist('playlist')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Draft');
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pump();

    final savingText = find.text('Saving channel…');
    expect(savingText, findsOneWidget);
    final savingSemantics = tester.widget<Semantics>(
      find.ancestor(of: savingText, matching: find.byType(Semantics)).first,
    );
    expect(savingSemantics.properties.liveRegion, isTrue);
    expect(savingSemantics.properties.label, 'Saving channel');
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('studio-name')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, '‹ Manage channels'),
          )
          .onPressed,
      isNull,
    );
    controller.release.complete();
    await tester.pumpAndSettle();

    expect(controller.channels.single.toJson(), original.toJson());
    expect(_fieldText(tester, 'studio-name'), 'Draft');
    expect(find.textContaining('No lineup changes were saved'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Save channel');
  });

  testWidgets('successful save becomes clean and failed tune stays in Studio', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [_media('movie', libraryId: 'movies')],
      ),
    );
    var tuneCalls = 0;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _studioDesktopCanvasBuilder,
        home: Scaffold(
          body: ChannelStudioView(
            controller: controller,
            mode: ChannelStudioMode.createCustom,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onTune: (_) async {
              tuneCalls++;
              return false;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Saved station',
    );
    await tester.pump();
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();

    expect(find.text('Channel saved.'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Tune in'), findsOneWidget);
    expect(find.text('Save changes'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );
    final saved = controller.saved!;
    expect(saved.id, isNotEmpty);
    expect(saved.number, 1);
    expect(saved.name, 'Saved station');
    expect(saved.builderKey, isNull);
    expect(
      saved.source.toJson(),
      const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
      ).toJson(),
    );
    expect(saved.playbackMode, PlaybackMode.shuffle);
    expect(saved.blockSize, isNull);
    expect(saved.anchor.isUtc, isTrue);
    expect(saved.shuffleSeed, stableChannelSeed(saved.id));
    expect(controller.expectedBase, isNull);
    await tester.tap(find.text('Tune in'));
    await tester.pumpAndSettle();
    expect(tuneCalls, 1);
    expect(find.text('Saved station'), findsWidgets);
    expect(find.textContaining('Playback could not start'), findsOneWidget);
    expect(find.text('Channel saved.'), findsOneWidget);
    expect(controller.saved?.name, 'Saved station');

    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Unsaved station',
    );
    await tester.pump();
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Tune in'),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Tune in'));
    await tester.pumpAndSettle();
    expect(find.text('Save changes and tune in?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(tuneCalls, 1);
    expect(controller.saved?.name, 'Saved station');

    await tester.tap(find.text('Tune in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and tune in'));
    await tester.pumpAndSettle();
    expect(tuneCalls, 2);
    expect(controller.saved?.name, 'Unsaved station');
  });

  testWidgets('empty manual save retains the draft and reports validation', (
    tester,
  ) async {
    final controller = _RecordingSaveController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _studioDesktopCanvasBuilder,
        home: Scaffold(
          body: ChannelStudioView(
            controller: controller,
            mode: ChannelStudioMode.createCustom,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onTune: (_) async => false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Empty draft');
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();

    expect(controller.saved, isNull);
    expect(find.text('Select at least one program.'), findsOneWidget);
    expect(_fieldText(tester, 'studio-name'), 'Empty draft');
    expect(find.text('Draft'), findsOneWidget);
  });

  testWidgets('tune completion owns one blocking Studio action', (
    tester,
  ) async {
    final original = _channel(
      id: 'blocking-tune',
      number: 8,
      name: 'Blocking tune',
      source: ManualSource([_itemForHealth(1)]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [_media('program-1')],
      ),
    );
    final release = Completer<bool>();
    var calls = 0;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _studioDesktopCanvasBuilder,
        home: Scaffold(
          body: ChannelStudioView(
            controller: controller,
            mode: ChannelStudioMode.editCustom,
            channel: original,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onTune: (_) {
              calls++;
              return release.future;
            },
          ),
        ),
      ),
    );
    await _settleAirCheck(tester);
    final tune = tester
        .widget<FilledButton>(find.byKey(const Key('studio-tune')))
        .onPressed!;
    tune();
    await tester.pump();
    tune();
    await tester.pump();
    expect(calls, 1);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, '‹ Manage channels'),
          )
          .onPressed,
      isNull,
    );
    release.complete(true);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('studio-tune')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('successful Studio tune opens Player', (tester) async {
    final item = PlexMediaItem(
      id: 'program',
      title: 'Program',
      type: 'movie',
      duration: const Duration(hours: 24),
      parts: [PlexMediaPart(path: '/program')],
    );
    final controller = _ShellTuneController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel(
            id: 'custom',
            number: 3,
            name: 'Custom',
            source: const ManualSource([
              ChannelItem(
                id: 'program',
                title: 'Program',
                duration: Duration(hours: 24),
              ),
            ]),
          ),
        ],
        availableMedia: [item],
      ),
    );
    final player = FixturePlayer();
    final fixture = UiFixture(controller: controller, player: player);
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.tap(find.byTooltip('Open Custom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tune in'));
    for (var index = 0; index < 10; index++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(player.generation, 1);
    expect(find.byType(PlayerView), findsOneWidget);
    expect(find.byType(ChannelStudioView), findsNothing);
  });

  for (final destination in ['Settings', 'Guide']) {
    testWidgets('late Studio Tune respects newer $destination route', (
      tester,
    ) async {
      final controller = _ShellTuneController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel(
              id: 'custom',
              number: 3,
              name: 'Custom',
              source: ManualSource([_itemForHealth(1)]),
            ),
          ],
          availableMedia: [_media('program-1')],
        ),
      );
      final player = _DelayedStudioPlayer();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        UiFixture(controller: controller, player: player).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await tester.tap(find.byTooltip('Open Custom'));
      await _settleAirCheck(tester);
      await tester.tap(find.text('Tune in'));
      await tester.pump();
      await tester.pump();
      expect(player.started.isCompleted, isTrue);
      await tester.tap(find.byTooltip('Open Lineup menu'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text(destination).last);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Edit custom channel'), findsNothing);
      expect(find.byType(ChannelStudioView), findsNothing);
      player.release.complete();
      await tester.pumpAndSettle();
      expect(player.generation, 1);
      expect(player.status.state, PlayerState.playing);
      expect(find.byTooltip('Open Lineup menu'), findsOneWidget);
      if (destination == 'Settings') {
        expect(find.text('Appearance'), findsWidgets);
      } else {
        expect(find.byType(GuideView), findsOneWidget);
      }
    });
  }

  testWidgets('saved Air Check agrees with Guide and Player boundaries', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 1, 1, 0, 10);
    final channel = _channel(
      id: 'agreement',
      number: 7,
      name: 'Agreement',
      source: ManualSource([_itemForHealth(1), _itemForHealth(2)]),
    );
    final controller = _AgreementController(
      scenario: LineupScenario(stage: SetupStage.ready, channels: [channel]),
    );
    final player = _AgreementPlayer();
    final fixture = UiFixture(
      controller: controller,
      player: player,
      guideClock: () => now,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.tap(find.byTooltip('Open Agreement'));
    await tester.pumpAndSettle();
    final expected = programAt(
      now,
      channel.anchor,
      await controller.loadScheduleFor(channel),
    );
    final preview = find.byKey(const Key('channel-air-check'));
    await tester.ensureVisible(preview);
    await tester.pump();
    final previewScroll = find.descendant(
      of: find.byKey(const Key('air-check-schedule-list')),
      matching: find.byType(Scrollable),
    );
    final expectedPreview = GuideProgram(
      channelId: 'air-check',
      scheduled: expected,
    );
    final expectedRow = find.byKey(
      ValueKey('air-check-program-${expectedPreview.id}'),
    );
    await tester.scrollUntilVisible(
      expectedRow,
      120,
      scrollable: previewScroll,
    );
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        RegExp(
          'Channel 7 Agreement, ${expected.item.title}, ${_testTime(expected.start.toLocal())} to ${_testTime(expected.end.toLocal())}, current',
        ),
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Saved agreement',
    );
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = controller.channels.single;
    final savedProgram = programAt(
      now,
      saved.anchor,
      await controller.loadScheduleFor(saved),
    );
    expect(savedProgram.item.id, expected.item.id);
    expect(savedProgram.start, expected.start);
    expect(savedProgram.end, expected.end);

    await tester.tap(find.text('‹ Manage channels'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(
        RegExp(
          '${savedProgram.item.title}, ${_testTime(savedProgram.start.toLocal())} to ${_testTime(savedProgram.end.toLocal())}, currently airing',
        ),
      ),
      findsOneWidget,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open Saved agreement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tune in'));
    for (var index = 0; index < 10; index++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(player.loaded?.path, '/${savedProgram.item.id}');
  });

  testWidgets(
    'changed and deleted bases never overwrite or recreate silently',
    (tester) async {
      final original = _channel(
        id: 'custom',
        number: 3,
        name: 'Original',
        source: const PlaylistSource('playlist'),
      );
      final changed = _channel(
        id: 'custom',
        number: 3,
        name: 'External',
        source: const PlaylistSource('playlist'),
      );
      final controller = _ExpectedBaseController(
        scenario: LineupScenario(
          channels: [original],
          availablePlaylists: [_playlist('playlist')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
      await tester.pump();
      controller.fixtureActor.replaceChannels([changed]);
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(find.text('Use saved version…'), findsOneWidget);
      expect(find.text('Replace saved version with my draft…'), findsOneWidget);
      expect(controller.channels.single.name, 'External');
      final useSavedButton = find.widgetWithText(
        OutlinedButton,
        'Use saved version…',
      );
      final useSaved = tester.widget<OutlinedButton>(useSavedButton);
      expect(FocusManager.instance.primaryFocus, same(useSaved.focusNode));
      expect(tester.getTopLeft(useSavedButton).dy, greaterThanOrEqualTo(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      final roles = LineupTheme.of(tester.element(useSavedButton));
      final focusedSide = Theme.of(tester.element(useSavedButton))
          .outlinedButtonTheme
          .style!
          .side!
          .resolve({WidgetState.focused})!;
      expect(focusedSide.color, roles.focusBorder);
      expect(focusedSide.width, roles.focusBorderWidth);

      await tester.ensureVisible(find.text('Use saved version…'));
      await tester.tap(find.text('Use saved version…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use saved version'));
      await tester.pumpAndSettle();
      expect(_fieldText(tester, 'studio-name'), 'External');
      await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
      await tester.pump();
      final changedAgain = _channel(
        id: 'custom',
        number: 3,
        name: 'External again',
        source: const PlaylistSource('playlist'),
      );
      controller.fixtureActor.replaceChannels([changedAgain]);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.text('Replace saved version with my draft…'),
      );
      await tester.tap(find.text('Replace saved version with my draft…'));
      await tester.pumpAndSettle();
      controller.fixtureActor.replaceChannels([
        _channel(
          id: 'custom',
          number: 3,
          name: 'Intervening',
          source: const PlaylistSource('playlist'),
        ),
      ]);
      await tester.tap(find.text('Replace saved version'));
      await tester.pumpAndSettle();
      expect(controller.channels.single.name, 'Intervening');
      expect(find.text('Replace saved version with my draft…'), findsOneWidget);

      await tester.ensureVisible(
        find.text('Replace saved version with my draft…'),
      );
      await tester.tap(find.text('Replace saved version with my draft…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace saved version'));
      await tester.pumpAndSettle();
      expect(controller.channels.single.name, 'Mine');

      await tester.enterText(find.byKey(const Key('studio-name')), 'Again');
      await tester.pump();
      controller.fixtureActor.replaceChannels(const []);
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(find.text('This channel was deleted'), findsOneWidget);
      expect(find.text('Replace saved version with my draft…'), findsNothing);
      expect(controller.channels, isEmpty);
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Return to Channels'),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(controller.channels, isEmpty);
    },
  );

  // Text large enough to put the action below the first third.
  for (final (profile, scale) in [(desktopProfile, 2.0), (tvProfile, 3.0)]) {
    testWidgets('a deleted channel keeps its save action a third down on '
        '${profile.formFactor.name}', (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 720)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final original = _channel(
        id: 'c',
        number: 3,
        name: 'Original',
        source: const PlaylistSource('playlist'),
      );
      final controller = _ExpectedBaseController(
        scenario: LineupScenario(
          channels: [original],
          availablePlaylists: [_playlist('playlist')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          profile: profile,
          textScaler: TextScaler.linear(scale),
        ),
      );
      await _settleAirCheck(tester);
      await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
      await _settleAirCheck(tester);
      controller.fixtureActor.replaceChannels(const []);
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('This channel was deleted'), findsOneWidget);
      final save = find.widgetWithText(
        OutlinedButton,
        'Save as new custom channel',
      );
      final focus = tester.widget<OutlinedButton>(save).focusNode!;
      expect(focus.hasPrimaryFocus, isTrue);
      final position = Scrollable.of(focus.context!).position;
      final target = RenderAbstractViewport.of(
        focus.context!.findRenderObject(),
      ).getOffsetToReveal(focus.context!.findRenderObject()!, .35).offset;
      expect(target, inExclusiveRange(0, position.maxScrollExtent));
      expect(position.pixels, closeTo(target, .1));
    });
  }

  group('a conflict lists what differs from the saved version', () {
    final savedLabel = find.text('SAVED NOW');
    final comparison = find.byKey(const Key('studio-recovery-comparison'));
    Future<_ExpectedBaseController> openConflict(
      WidgetTester tester, {
      required Channel original,
      required Channel saved,
      Future<void> Function()? edit,
      DeviceProfile profile = desktopProfile,
      TextScaler? textScaler,
    }) async {
      final controller = _ExpectedBaseController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            for (final id in ['one', 'two', 'three'])
              _media(
                id,
                libraryId: 'movies',
                type: 'episode',
                showTitle: 'Show',
              ),
          ],
          availablePlaylists: [_playlist('first'), _playlist('second')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          profile: profile,
          textScaler: textScaler,
        ),
      );
      await _settleAirCheck(tester);
      if (edit == null) {
        await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
      } else {
        await edit();
      }
      await _settleAirCheck(tester);
      controller.fixtureActor.replaceChannels([saved]);
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Another edit was saved first'), findsOneWidget);
      return controller;
    }

    Finder shown(String text) =>
        find.descendant(of: comparison, matching: find.text(text));
    void expectFields(List<String> labels) {
      for (final label in ['Number', 'Name', 'Source', 'Playback order']) {
        expect(
          shown(label),
          labels.contains(label) ? findsOneWidget : findsNothing,
          reason: label,
        );
      }
    }

    testWidgets('number and name, saved version first', (tester) async {
      final original = _channel(id: 'c', number: 3, name: 'Original');
      await openConflict(
        tester,
        original: original,
        saved: original.copyWith(number: 9, name: 'Theirs'),
      );
      expectFields(['Number', 'Name']);
      expect(
        tester.getTopLeft(shown('Number')).dy,
        lessThan(tester.getTopLeft(shown('Name')).dy),
      );
      expect(
        tester.getTopLeft(shown('Theirs')).dx,
        lessThan(tester.getTopLeft(shown('Mine')).dx),
      );
      expect(
        find.text(
          'Your complete draft is retained. Choose which version to keep.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('should own channel'), findsNothing);
      expect(tester.widget<Text>(savedLabel).style!.fontSize, 18);
      expect(
        find.bySemanticsLabel('Name, saved now Theirs, your draft Mine'),
        findsOneWidget,
      );
    });

    testWidgets('source by its detailed description', (tester) async {
      final original = _channel(
        id: 'c',
        number: 3,
        name: 'Mine',
        source: const PlaylistSource('first'),
      );
      await openConflict(
        tester,
        original: original,
        saved: _channel(
          id: 'c',
          number: 3,
          name: 'Mine',
          source: const PlaylistSource('second'),
        ),
        edit: () =>
            tester.enterText(find.byKey(const Key('studio-number')), '4'),
      );
      expectFields(['Number', 'Source']);
      expect(shown('Playlist: Playlist second'), findsOneWidget);
      expect(shown('Playlist: Playlist first'), findsOneWidget);
    });

    testWidgets('playback with its effective block size and specials', (
      tester,
    ) async {
      Channel version({int? blockSize, bool specials = false}) => Channel(
        id: 'c',
        number: 3,
        name: 'Same',
        source: ManualSource([
          channelItemFor(_media('one', type: 'episode', showTitle: 'Show')),
        ]),
        playbackMode: PlaybackMode.block,
        anchor: DateTime.utc(2026),
        shuffleSeed: 3,
        blockSize: blockSize,
        includeSpecials: specials,
      );
      await openConflict(
        tester,
        original: version(blockSize: 2),
        saved: version(specials: true),
        edit: () => _chooseDropdown(tester, 'studio-block-size', '5'),
      );
      expectFields(['Playback order']);
      expect(shown('Mini-marathons of 3 · Include specials'), findsOneWidget);
      expect(shown('Mini-marathons of 5'), findsOneWidget);
    });

    testWidgets('a playback edit is not also a source difference', (
      tester,
    ) async {
      final original = _channel(
        id: 'c',
        number: 3,
        name: 'Same',
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          order: LibraryOrder.title,
        ),
      );
      await openConflict(
        tester,
        original: original,
        saved: original.copyWith(favorite: true),
        edit: () => _choosePlayback(tester, 'Shuffle'),
      );
      expectFields(['Playback order']);
      expect(shown('In order'), findsOneWidget);
      expect(shown('Shuffle'), findsOneWidget);
      expect(find.text('Programming is different'), findsNothing);
    });

    testWidgets('different programs behind the same description', (
      tester,
    ) async {
      ManualSource picked(List<String> ids) => ManualSource([
        for (final id in ids)
          channelItemFor(_media(id, type: 'episode', showTitle: 'Show')),
      ]);
      await openConflict(
        tester,
        original: _channel(
          id: 'c',
          number: 3,
          name: 'Original',
          source: picked(['one', 'two']),
        ),
        saved: _channel(
          id: 'c',
          number: 3,
          name: 'Original',
          source: picked(['one', 'three']),
        ),
      );
      expectFields(['Name']);
      expect(shown('Programming is different'), findsOneWidget);
    });

    for (final (reason, saved, note) in [
      (
        'other saved details',
        _channel(id: 'c', number: 3, name: 'Mine').copyWith(favorite: true),
        'Other channel details changed',
      ),
      (
        'nothing',
        _channel(id: 'c', number: 3, name: 'Mine'),
        'The saved version matches your draft.',
      ),
    ]) {
      testWidgets('$reason left to differ', (tester) async {
        await openConflict(
          tester,
          original: _channel(id: 'c', number: 3, name: 'Original'),
          saved: saved,
        );
        expectFields([]);
        expect(savedLabel, findsNothing);
        expect(shown(note), findsOneWidget);
      });
    }

    testWidgets('opens at its heading with the first action in reach', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1280, 720)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await openConflict(
        tester,
        original: _channel(id: 'c', number: 3, name: 'Original'),
        saved: _channel(
          id: 'c',
          number: 9,
          name: 'Theirs',
          source: const PlaylistSource('second'),
          mode: PlaybackMode.shuffle,
        ),
      );
      expectFields(['Number', 'Name', 'Source', 'Playback order']);
      final viewport = tester.getRect(find.byKey(const Key('studio-scroll')));
      for (final text in [
        'Another edit was saved first',
        'Use saved version…',
      ]) {
        final rect = tester.getRect(find.text(text));
        expect(rect.top, greaterThanOrEqualTo(viewport.top), reason: text);
        expect(rect.bottom, lessThanOrEqualTo(viewport.bottom), reason: text);
      }
      expect(
        Focus.of(tester.element(find.text('Use saved version…')))
            .hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('large text stacks both versions on TV', (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final original = _channel(id: 'c', number: 3, name: 'Original');
      await openConflict(
        tester,
        original: original,
        saved: original.copyWith(name: 'Theirs'),
        profile: tvProfile,
        textScaler: const TextScaler.linear(3),
      );
      expect(
        tester.getTopLeft(shown('Theirs')).dx,
        tester.getTopLeft(shown('Mine')).dx,
      );
      expect(
        tester.getTopLeft(shown('Theirs')).dy,
        lessThan(tester.getTopLeft(shown('Mine')).dy),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('conflict reload refreshes visible recipe fields', (
    tester,
  ) async {
    final original = _channel(
      id: 'custom',
      number: 3,
      name: 'Original',
      source: const PlaylistSource('original'),
      mode: PlaybackMode.block,
      blockSize: 2,
    );
    final external = _channel(
      id: 'custom',
      number: 3,
      name: 'External',
      source: const PlaylistSource('external'),
      mode: PlaybackMode.block,
      blockSize: 4,
    );
    final controller = _ExpectedBaseController(
      scenario: LineupScenario(
        channels: [original],
        availablePlaylists: [
          _playlist('original'),
          _playlist('draft'),
          _playlist('external'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();

    await _chooseDropdown(tester, 'studio-playlist', 'Playlist draft');
    await _chooseDropdown(tester, 'studio-block-size', '5');
    controller.fixtureActor.replaceChannels([external]);
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Use saved version…'));
    await tester.tap(find.text('Use saved version…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use saved version'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<DropdownButton<String>>(
            find.descendant(
              of: find.byKey(const Key('studio-playlist')),
              matching: find.byType(DropdownButton<String>),
            ),
          )
          .value,
      'external',
    );
    expect(
      tester
          .widget<DropdownButton<int>>(
            find.descendant(
              of: find.byKey(const Key('studio-block-size')),
              matching: find.byType(DropdownButton<int>),
            ),
          )
          .value,
      4,
    );

    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );
    final saved = controller.channels.single;
    expect(saved.source.toJson(), external.source.toJson());
    expect(saved.blockSize, external.blockSize);
    expect(find.text('Playlist: Playlist external'), findsOneWidget);
    expect(find.textContaining('Mini-marathons of 4'), findsOneWidget);
  });

  testWidgets('offers three source choices and retains inactive drafts', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
          PlexLibrary(id: 'shows', title: 'Shows', type: PlexLibraryType.show),
        ],
        selectedLibraryIds: {'movies', 'shows'},
        availableMedia: [
          _media('movie', libraryId: 'movies'),
          _media(
            'episode',
            libraryId: 'shows',
            type: 'episode',
            showTitle: 'Show',
          ),
        ],
        availablePlaylists: [_playlist('favorites'), _playlist('later')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();

    for (final label in const ['Library', 'Plex playlist', 'Hand-picked']) {
      expect(find.text(label), findsWidgets);
    }
    await tester.ensureVisible(find.text('Include watched items'));
    await tester.tap(find.text('Include watched items'));
    await tester.pump();
    await tester.ensureVisible(find.text('Plex playlist'));
    await tester.tap(find.text('Plex playlist'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('studio-playlist')));
    await tester.tap(find.byKey(const Key('studio-playlist')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playlist later').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Library').first);
    await tester.tap(find.text('Library').first);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await tester.ensureVisible(find.text('Plex playlist'));
    await tester.tap(find.text('Plex playlist'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('studio-playlist')),
          )
          .initialValue,
      'later',
    );
    await tester.tap(find.text('Library').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Library pick',
    );
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    final saved = controller.saved!.source as LibrarySource;
    expect(saved.libraryId, 'movies');
    expect(saved.libraryType, PlexLibraryType.movie);
    expect(saved.includeWatched, isFalse);
  });

  testWidgets('source switch retains live filter values and completed drafts', (
    tester,
  ) async {
    final original = _channel(
      id: 'playlist-channel',
      number: 3,
      name: 'Playlist channel',
      source: const PlaylistSource('favorites'),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          _media('drama', libraryId: 'movies', genres: ['Drama']),
          _media('comedy', libraryId: 'movies', genres: ['Comedy']),
        ],
        availablePlaylists: [_playlist('favorites'), _playlist('later')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await _settleAirCheck(tester);
    await _chooseDropdown(tester, 'studio-playlist', 'Playlist later');
    await tester.ensureVisible(find.text('Library').first);
    await tester.tap(find.text('Library').first);
    await _settleAirCheck(tester);
    await _openStudioFilter(tester, 'genre');
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Drama'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settleAirCheck(tester);
    await _openStudioFilter(tester, 'genre');
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Comedy'));
    await tester.ensureVisible(find.text('Plex playlist'));
    await tester.tap(find.text('Plex playlist'));
    await _settleAirCheck(tester);
    expect(
      tester
          .widget<ButtonStyleButton>(find.byKey(const Key('studio-tune')))
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('studio-playlist')),
          )
          .initialValue,
      'later',
    );
    await tester.ensureVisible(find.text('Library').first);
    await tester.tap(find.text('Library').first);
    await _settleAirCheck(tester);
    expect(find.text('Genre: Drama, Comedy'), findsOneWidget);
    expect(find.byKey(const Key('studio-filter-picker-genre')), findsNothing);
    await _openStudioFilter(tester, 'genre');
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Comedy'),
          )
          .value,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.ensureVisible(find.text('Plex playlist'));
    await tester.tap(find.text('Plex playlist'));
    await _settleAirCheck(tester);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(
      controller.saved!.source.toJson(),
      const PlaylistSource('later').toJson(),
    );
    expect(
      tester
          .widget<ButtonStyleButton>(find.byKey(const Key('studio-tune')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('custom mixed sources stay lossless until explicitly replaced', (
    tester,
  ) async {
    final source = MixedSource(
      interleave: true,
      sources: [
        ManualSource([
          ChannelItem(
            id: 'one',
            title: 'One retained',
            duration: const Duration(minutes: 30),
          ),
        ]),
        const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
        ),
      ],
    );
    final original = _channel(
      id: 'mixed',
      number: 6,
      name: 'Mixed',
      source: source,
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [_media('movie', libraryId: 'movies')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('The sources in a mix can’t be edited one by one.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Mixed renamed',
    );
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(controller.saved!.source.toJson(), source.toJson());
    expect(controller.saved!.builderKey, isNull);
  });

  group('a chosen segment keeps its focus', () {
    /// The fill of the segment on TV, the ring of the whole control with a
    /// desktop keyboard.
    void expectFocusShown(
      WidgetTester tester,
      Finder label,
      DeviceProfile profile,
    ) {
      expect(Focus.of(tester.element(label)).hasPrimaryFocus, isTrue);
      final roles = LineupTheme.of(tester.element(find.byType(Scaffold)));
      if (profile.isTv) {
        final segment = tester.widget<Material>(
          find.ancestor(of: label, matching: find.byType(Material)).first,
        );
        expect(segment.color, roles.focusedSurface);
        return;
      }
      final control = tester.renderObject(
        find
            .ancestor(
              of: label,
              matching: find.byWidgetPredicate(
                (widget) => widget is SegmentedButton,
              ),
            )
            .first,
      );
      expect(
        control,
        paints..something((method, arguments) {
          if (method != #drawPath &&
              method != #drawRRect &&
              method != #drawRect &&
              method != #drawDRRect) {
            return false;
          }
          final paint = arguments.last as Paint;
          return paint.color.toARGB32() == roles.focusBorder.toARGB32();
        }),
      );
    }

    Widget studio(
      FixtureController controller,
      ChannelStudioMode mode,
      DeviceProfile profile, {
      Channel? channel,
    }) => _studio(
      controller,
      mode,
      channel: channel,
      profile: profile,
      theme: LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: profile.formFactor,
      ),
    );

    LineupScenario scenario(List<Channel> channels, {bool library = true}) =>
        LineupScenario(
          channels: channels,
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {if (library) 'movies'},
          availableMedia: [
            for (final id in ['a', 'b', 'c']) _media(id, libraryId: 'movies'),
          ],
          availablePlaylists: [_playlist('one')],
        );

    Finder source(String label) => find.descendant(
      of: find.byKey(const Key('studio-source-choices')),
      matching: find.text(label),
    );

    for (final profile in [desktopProfile, tvProfile]) {
      final register = profile.isTv ? _studioTvTest : testWidgets;
      final choose = profile.isTv
          ? LogicalKeyboardKey.select
          : LogicalKeyboardKey.enter;

      void window(WidgetTester tester) {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = profile.isTv ? 2 : 1;
        addTearDown(tester.view.reset);
      }

      register('source choice (TV: ${profile.isTv})', (tester) async {
        window(tester);
        final original = _channel(id: 'movies', number: 4, name: 'Movies');
        final controller = _RecordingSaveController(
          scenario: scenario([original]),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          studio(
            controller,
            ChannelStudioMode.editCustom,
            profile,
            channel: original,
          ),
        );
        await _settleAirCheck(tester);
        Focus.of(tester.element(source('Library'))).requestFocus();
        await tester.pumpAndSettle();
        for (final label in ['Plex playlist', 'Hand-picked']) {
          await _studioKey(tester, LogicalKeyboardKey.arrowRight);
          expectFocusShown(tester, source(label), profile);
          await _studioKey(tester, choose);
          await _settleAirCheck(tester);
          expect(
            tester
                .widget<LineupSegmentedControl<StudioSourceChoice>>(
                  find.byKey(const Key('studio-source-choices')),
                )
                .selected,
            {
              label == 'Hand-picked'
                  ? StudioSourceChoice.handPicked
                  : StudioSourceChoice.playlist,
            },
          );
          expectFocusShown(tester, source(label), profile);
        }
      });

      register('Before and After (TV: ${profile.isTv})', (tester) async {
        window(tester);
        final original = _channel(
          id: 'picked',
          number: 5,
          name: 'Picked',
          source: ManualSource([
            for (final id in ['a', 'b', 'c']) channelItemFor(_media(id)),
          ]),
        );
        final controller = _RecordingSaveController(
          scenario: scenario([original]),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          studio(
            controller,
            ChannelStudioMode.editCustom,
            profile,
            channel: original,
          ),
        );
        await _settleAirCheck(tester);
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Move to…').first,
            )
            .onPressed!();
        await tester.pumpAndSettle();
        Focus.of(tester.element(find.text('Before'))).requestFocus();
        await tester.pumpAndSettle();
        await _studioKey(tester, LogicalKeyboardKey.arrowRight);
        expectFocusShown(tester, find.text('After'), profile);
        await _studioKey(tester, choose);
        expect(
          tester
              .widget<LineupSegmentedControl<bool>>(
                find.byType(LineupSegmentedControl<bool>),
              )
              .selected,
          {true},
        );
        expectFocusShown(tester, find.text('After'), profile);
      });
    }

    for (final library in [true, false]) {
      final label = library ? 'Library' : 'Hand-picked';
      _studioTvTest('a new channel starts on $label, in sight', (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final controller = _RecordingSaveController(
          scenario: scenario(const [], library: library),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          studio(controller, ChannelStudioMode.createCustom, tvProfile),
        );
        await _settleAirCheck(tester);
        expectFocusShown(tester, source(label), tvProfile);
      });
    }
  });

  group('mixed source summary', () {
    const mix = MixedSource(
      interleave: true,
      sources: [
        LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            LibraryFilter.genre: ['Drama'],
          },
        ),
        MixedSource(sources: [PlaylistSource('one'), PlaylistSource('two')]),
        PlaylistSource('two'),
      ],
    );
    const entries = [
      'Library: Movies · Genre: Drama · includes watched',
      '2-source mix · in sequence',
      'Playlist: Playlist one',
      'Playlist: Playlist two',
      'Playlist: Playlist two',
    ];
    const sentence =
        'This replaces the whole mix, not just one of its sources.';
    final summary = find.byKey(const Key('studio-mix-summary'));
    final choices = find.byKey(const Key('studio-source-choices'));
    final action = find.byKey(const Key('studio-mix-action'));

    LineupScenario scenario(Channel channel, {bool playlists = true}) =>
        LineupScenario(
          channels: [channel],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media('movie', libraryId: 'movies', genres: ['Drama']),
          ],
          availablePlaylists: [
            if (playlists) ...[_playlist('one'), _playlist('two')],
          ],
        );

    Channel channel({
      String? builderKey,
      String name = 'Mix',
      ContentSource source = mix,
    }) => _channel(
      id: 'mix',
      number: 6,
      name: name,
      source: source,
      builderKey: builderKey,
    );

    List<String> shown(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(of: summary, matching: find.byType(Text)),
      ))
        text.semanticsLabel ?? text.data!,
    ];

    Future<void> press(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await _settleAirCheck(tester);
    }

    Finder choice(String label) =>
        find.descendant(of: choices, matching: find.text(label));

    FilledButton save(WidgetTester tester, String label) =>
        tester.widget(find.widgetWithText(FilledButton, label));

    for (final mode in [
      ChannelStudioMode.editCustom,
      ChannelStudioMode.duplicateCustom,
      ChannelStudioMode.inspectGenerated,
    ]) {
      testWidgets('lists every source in order (${mode.name})', (tester) async {
        final generated = mode == ChannelStudioMode.inspectGenerated;
        final original = channel(builderKey: generated ? 'builder:mix' : null);
        final controller = _RecordingSaveController(
          scenario: scenario(original),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(_studio(controller, mode, channel: original));
        await _settleAirCheck(tester);

        expect(shown(tester), entries);
        expect(find.text('3-source mix · interleaved'), findsOneWidget);
        Offset at(String label) =>
            tester.getTopLeft(find.textContaining(label).last);
        expect(
          at('Playlist: Playlist one').dx,
          greaterThan(at('Library: Movies').dx),
        );
        expect(at('Playlist: Playlist two').dx, at('Library: Movies').dx);
        expect(choices, findsNothing);
        expect(find.text(sentence), findsNothing);
        expect(
          find.text('Replace source'),
          generated ? findsNothing : findsOneWidget,
        );
      });
    }

    testWidgets('opening the choices and Keep the mix lose nothing', (
      tester,
    ) async {
      final key = GlobalKey<ChannelStudioViewState>();
      final original = channel();
      final controller = _RecordingSaveController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: key,
        ),
      );
      await _settleAirCheck(tester);

      await press(tester, action);
      expect(find.text(sentence), findsOneWidget);
      expect(find.text('Replace source'), findsNothing);
      expect(find.text('Keep the mix'), findsOneWidget);
      expect(shown(tester), entries);
      expect(
        tester
            .widget<LineupSegmentedControl<StudioSourceChoice>>(choices)
            .selected,
        isEmpty,
      );
      expect(key.currentState!.dirty, isFalse);

      await press(tester, choice('Plex playlist'));
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('studio-playlist')),
          )
          .onChanged!('two');
      await _settleAirCheck(tester);
      expect(key.currentState!.dirty, isTrue);
      expect(shown(tester), entries);
      expect(
        find.text('Being replaced · 3-source mix · interleaved'),
        findsOneWidget,
      );
      await press(tester, action);
      expect(choices, findsNothing);
      expect(find.text('Replace source'), findsOneWidget);
      expect(key.currentState!.dirty, isFalse);

      await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Plex playlist'));
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const Key('studio-playlist')),
            )
            .initialValue,
        'two',
      );
      await press(tester, action);
      expect(_fieldText(tester, 'studio-name'), 'Renamed');
      await press(tester, find.text('Save changes'));
      expect(controller.saved!.name, 'Renamed');
      expect(controller.saved!.source.toJson(), mix.toJson());
      expect(find.text('Replace source'), findsOneWidget);
    });

    testWidgets('a duplicate can replace its mix or keep it', (tester) async {
      final original = channel(builderKey: 'builder:mix');
      final controller = _RecordingSaveController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.duplicateCustom,
          channel: original,
        ),
      );
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Library'));
      await press(tester, action);
      await press(tester, find.text('Save channel'));
      expect(controller.saved!.source.toJson(), mix.toJson());
      expect(controller.saved!.builderKey, isNull);
    });

    testWidgets('a replacement is validated and saved like any source', (
      tester,
    ) async {
      final original = channel();
      final controller = _RecordingSaveController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Hand-picked'));
      expect(save(tester, 'Save changes').onPressed, isNull);
      expect(controller.saved, isNull);

      await press(tester, choice('Plex playlist'));
      await press(tester, find.text('Save changes'));
      expect(
        controller.saved!.source.toJson(),
        const PlaylistSource('one').toJson(),
      );
      expect(summary, findsNothing);
      expect(action, findsNothing);
      expect(choices, findsOneWidget);
    });

    testWidgets('a failed save keeps the replacement and the way back', (
      tester,
    ) async {
      final key = GlobalKey<ChannelStudioViewState>();
      final original = channel();
      final controller = _FailingSaveController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: key,
        ),
      );
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Plex playlist'));
      await press(tester, find.text('Save changes'));
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(key.currentState!.dirty, isTrue);
      expect(shown(tester), entries);
      await press(tester, action);
      expect(find.text('Replace source'), findsOneWidget);
      expect(key.currentState!.dirty, isFalse);
    });

    testWidgets('an outside change shows the newer mix, closed', (
      tester,
    ) async {
      final original = channel();
      final controller = _ExpectedBaseController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Plex playlist'));
      controller.fixtureActor.replaceChannels([
        _channel(
          id: 'mix',
          number: 6,
          name: 'Mix',
          source: const MixedSource(sources: [PlaylistSource('one')]),
        ),
      ]);
      await _settleAirCheck(tester);
      await press(tester, find.text('Save changes'));
      await press(tester, find.text('Use saved version…'));
      await press(tester, find.text('Use saved version'));
      expect(shown(tester), ['Playlist: Playlist one']);
      expect(choices, findsNothing);
      expect(find.text('Replace source'), findsOneWidget);
    });

    testWidgets('an incomplete replacement names the mix once', (tester) async {
      final original = channel();
      final controller = FixtureController(
        scenario: scenario(original, playlists: false),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Plex playlist'));
      expect(find.textContaining('Select a playlist.'), findsWidgets);
      expect(find.text('3-source mix · interleaved'), findsOneWidget);
      expect(find.textContaining('Being replaced'), findsNothing);

      // A playlist that went away doesn't replace the mix either.
      controller.fixtureActor.publishInventory(playlists: [_playlist('one')]);
      await _settleAirCheck(tester);
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('studio-playlist')),
          )
          .onChanged!('one');
      await _settleAirCheck(tester);
      expect(find.textContaining('Being replaced'), findsOneWidget);
      controller.fixtureActor.publishInventory(playlists: const []);
      await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
      await _settleAirCheck(tester);
      expect(find.text('3-source mix · interleaved'), findsOneWidget);
      expect(find.textContaining('Being replaced'), findsNothing);
      await press(tester, choice('Library'));
      expect(find.text('3-source mix · interleaved'), findsNothing);
      expect(
        find.text('Being replaced · 3-source mix · interleaved'),
        findsOneWidget,
      );
    });

    testWidgets('a hand-picked replacement counts on its tab only', (
      tester,
    ) async {
      final original = channel();
      final controller = FixtureController(scenario: scenario(original));
      addTearDown(controller.dispose);
      for (final profile in [desktopProfile, tvProfile]) {
        await tester.pumpWidget(
          _studio(
            controller,
            ChannelStudioMode.editCustom,
            channel: original,
            profile: profile,
          ),
        );
        await _settleAirCheck(tester);
        await press(tester, action);
        await press(tester, choice('Hand-picked'));
        // Nothing is picked yet, so the heading still names the mix.
        expect(find.text('3-source mix · interleaved'), findsOneWidget);
        expect(find.textContaining('Being replaced'), findsNothing);
        tester
            .widget<ListTile>(find.byKey(const Key('studio-result-movie')))
            .onTap!();
        await _settleAirCheck(tester);
        expect(find.text('3-source mix · interleaved'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('studio-programming')),
            matching: find.textContaining('hand-picked program'),
          ),
          findsNothing,
        );
        expect(
          find.text('Being replaced · 3-source mix · interleaved'),
          findsOneWidget,
        );
      }
    });

    for (final load in [
      'Save changes',
      'Use saved version',
      'Replace saved version',
      'Save as new custom channel',
    ]) {
      testWidgets('choices opened before $load are closed after it', (
        tester,
      ) async {
        final original = channel();
        final controller = _ExpectedBaseController(
          scenario: scenario(original),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.editCustom, channel: original),
        );
        await _settleAirCheck(tester);
        await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
        await _settleAirCheck(tester);
        await press(tester, action);
        expect(choices, findsOneWidget);
        if (load != 'Save changes') {
          controller.fixtureActor.replaceChannels([
            if (load != 'Save as new custom channel') channel(name: 'Newer'),
          ]);
          await press(tester, find.text('Save changes'));
          // The draft is still the same one.
          expect(choices, findsOneWidget);
        }
        await press(tester, switch (load) {
          'Use saved version' => find.text('Use saved version…'),
          'Replace saved version' => find.text(
            'Replace saved version with my draft…',
          ),
          _ => find.text(load),
        });
        if (load.endsWith('saved version')) {
          await press(tester, find.text(load));
        }
        expect(
          _fieldText(tester, 'studio-name'),
          load == 'Use saved version' ? 'Newer' : 'Mine',
        );
        expect(choices, findsNothing);
        expect(find.text(sentence), findsNothing);
        expect(find.text('Replace source'), findsOneWidget);
        expect(shown(tester), entries);
      });
    }

    testWidgets('Save as new keeps a chosen replacement and the way back', (
      tester,
    ) async {
      final original = channel();
      final controller = _ExpectedBaseController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      await press(tester, action);
      await press(tester, choice('Plex playlist'));
      controller.fixtureActor.replaceChannels([]);
      await press(tester, find.text('Save changes'));
      await press(tester, find.text('Save as new custom channel'));
      expect(find.text('Keep the mix'), findsOneWidget);
      expect(find.byKey(const Key('studio-playlist')), findsOneWidget);
      await press(tester, action);
      expect(find.text('Replace source'), findsOneWidget);
      expect(choices, findsNothing);
    });

    testWidgets('a generated mix saved as new can be replaced', (tester) async {
      final original = channel(builderKey: 'builder:mix');
      final controller = _ExpectedBaseController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.inspectGenerated,
          channel: original,
        ),
      );
      await _settleAirCheck(tester);
      await tester.enterText(find.byKey(const Key('studio-name')), 'Mine');
      await _settleAirCheck(tester);
      controller.fixtureActor.replaceChannels([]);
      await press(tester, find.text('Save identity'));
      await press(tester, find.text('Save as new custom channel'));
      expect(shown(tester), entries);
      expect(choices, findsNothing);
      expect(find.text('Replace source'), findsOneWidget);
    });

    for (final count in [3, 20]) {
      for (final chosen in [false, true]) {
        _studioTvTest(
          'Select shows the focus after Replace source and Keep the mix '
          '($count sources, replacement chosen: $chosen)',
          (tester) async {
            tester.view
              ..physicalSize = const Size(1920, 1080)
              ..devicePixelRatio = 2;
            addTearDown(tester.view.reset);
            final original = channel(
              source: MixedSource(
                sources: [
                  for (var index = 0; index < count; index++)
                    PlaylistSource(index.isEven ? 'one' : 'two'),
                ],
              ),
            );
            final controller = _RecordingSaveController(
              scenario: scenario(original),
            );
            addTearDown(controller.dispose);
            await tester.pumpWidget(
              _studio(
                controller,
                ChannelStudioMode.editCustom,
                channel: original,
                profile: tvProfile,
                theme: LineupTheme.forName(
                  LineupThemeName.emberSteel,
                  formFactor: FormFactor.tv,
                ),
              ),
            );
            await _settleAirCheck(tester);
            Future<void> key(LogicalKeyboardKey key) async {
              await tester.sendKeyEvent(key);
              await _settleAirCheck(tester);
            }

            void expectFocusShown(String label) {
              final text = label == 'Library'
                  ? choice(label)
                  : find.text(label);
              final node = Focus.of(tester.element(text));
              expect(node.hasPrimaryFocus, isTrue, reason: label);
              final fill = tester.widget<Material>(
                find.ancestor(of: text, matching: find.byType(Material)).first,
              );
              expect(
                fill.color,
                LineupTheme.of(
                  tester.element(find.byKey(const Key('studio-programming'))),
                ).focusedSurface,
                reason: label,
              );
              final view = tester.getRect(
                find.byKey(const Key('studio-scroll')),
              );
              final button = node.context!.findRenderObject()! as RenderBox;
              final top = button.localToGlobal(Offset.zero).dy;
              final bottom = button
                  .localToGlobal(Offset(0, button.size.height))
                  .dy;
              expect(top, greaterThanOrEqualTo(view.top), reason: label);
              expect(bottom, lessThanOrEqualTo(view.bottom), reason: label);
            }

            Focus.of(tester.element(find.text('Replace source')))
                .requestFocus();
            await tester.pumpAndSettle();
            expectFocusShown('Replace source');
            await key(LogicalKeyboardKey.select);
            expectFocusShown('Library');
            if (chosen) {
              await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
              await tester.pumpAndSettle();
              await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
              await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
              await tester.pumpAndSettle();
              expect(find.textContaining('Being replaced'), findsOneWidget);
              expectFocusShown('Library');
            }
            await key(LogicalKeyboardKey.arrowUp);
            expectFocusShown('Keep the mix');
            await key(LogicalKeyboardKey.select);
            expectFocusShown('Replace source');
          },
        );
      }
    }

    _studioTvTest('the remote reaches every source of a long mix', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final original = channel(
        source: MixedSource(
          sources: [
            for (var index = 0; index < 20; index++)
              PlaylistSource(index.isEven ? 'one' : 'two'),
          ],
        ),
      );
      final controller = _RecordingSaveController(scenario: scenario(original));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          profile: tvProfile,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: FormFactor.tv,
          ),
        ),
      );
      await _settleAirCheck(tester);
      final rows = find.descendant(
        of: summary,
        matching: find.byType(FactsText),
      );
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const Key('studio-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      bool focused(Finder target) =>
          Focus.of(tester.element(target)).hasPrimaryFocus;
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      Focus.of(tester.element(rows.first)).requestFocus();
      await tester.pumpAndSettle();
      final step = tester.getSize(rows.first).height + 40;
      var before = scroll.pixels;
      for (var index = 1; index < 20; index++) {
        await key(LogicalKeyboardKey.arrowDown);
        expect(focused(rows.at(index)), isTrue, reason: 'down to $index');
        expect(scroll.pixels - before, inInclusiveRange(0, step));
        before = scroll.pixels;
      }
      await key(LogicalKeyboardKey.arrowDown);
      expect(focused(find.text('Replace source')), isTrue);
      await key(LogicalKeyboardKey.enter);
      expect(focused(choice('Library')), isTrue);
      expect(
        tester.getRect(choices).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const Key('studio-scroll'))).bottom,
        ),
      );

      // The heading above changes out of sight; the choices stay in place.
      final place = tester.getTopLeft(choices);
      await key(LogicalKeyboardKey.enter);
      await _settleAirCheck(tester);
      expect(find.textContaining('Being replaced'), findsOneWidget);
      expect(tester.getTopLeft(choices).dy, closeTo(place.dy, .5));
      expect(focused(choice('Library')), isTrue);

      await key(LogicalKeyboardKey.arrowUp);
      await key(LogicalKeyboardKey.enter);
      await _settleAirCheck(tester);
      expect(focused(find.text('Replace source')), isTrue);
      for (var index = 19; index >= 0; index--) {
        await key(LogicalKeyboardKey.arrowUp);
        expect(focused(rows.at(index)), isTrue, reason: 'up to $index');
      }
    });

    for (final profile in [desktopProfile, tvProfile]) {
      final register = profile.isTv ? _studioTvTest : testWidgets;
      register(
        'keys open the choices and return to Replace source (TV: ${profile.isTv})',
        (tester) async {
          tester.view
            ..physicalSize = const Size(1920, 1080)
            ..devicePixelRatio = profile.isTv ? 2 : 1;
          addTearDown(tester.view.reset);
          final original = channel();
          final controller = _RecordingSaveController(
            scenario: scenario(original),
          );
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            _studio(
              controller,
              ChannelStudioMode.editCustom,
              channel: original,
              profile: profile,
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profile.formFactor,
              ),
            ),
          );
          await _settleAirCheck(tester);
          Future<void> key(LogicalKeyboardKey key) async {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }

          bool focused(Finder target) =>
              Focus.of(tester.element(target)).hasPrimaryFocus;
          void expectInView(Finder target) {
            final view = tester.getRect(find.byKey(const Key('studio-scroll')));
            final rect = tester.getRect(target);
            expect(rect.top, greaterThanOrEqualTo(view.top - .5));
            expect(rect.bottom, lessThanOrEqualTo(view.bottom + .5));
          }

          if (profile.isTv) {
            // Each source is a stop, so a long mix can be read to its end.
            final rows = find.descendant(
              of: summary,
              matching: find.byType(FactsText),
            );
            Focus.of(tester.element(rows.first)).requestFocus();
            await tester.pumpAndSettle();
            for (var index = 0; index < entries.length; index++) {
              expect(focused(rows.at(index)), isTrue, reason: '$index');
              expectInView(rows.at(index));
              await key(LogicalKeyboardKey.arrowDown);
            }
          } else {
            Focus.of(tester.element(find.text('Replace source')))
                .requestFocus();
            await tester.pumpAndSettle();
          }
          expect(focused(find.text('Replace source')), isTrue);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(focused(choice('Library')), isTrue);
          expectInView(choices);
          await key(LogicalKeyboardKey.arrowUp);
          expect(focused(find.text('Keep the mix')), isTrue);
          // The same node now offers the opposite action.
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(choices, findsOneWidget);
          expect(focused(find.text('Keep the mix')), isTrue);
          await key(LogicalKeyboardKey.enter);
          expect(focused(find.text('Replace source')), isTrue);
          expectInView(action);
          expect(choices, findsNothing);
        },
      );
    }
  });

  testWidgets(
    'nested retained mixed source permits identity-only off-air save',
    (tester) async {
      const source = MixedSource(
        sources: [
          ManualSource([
            ChannelItem(
              id: 'unavailable',
              title: 'Unavailable retained program',
              duration: Duration(minutes: 30),
            ),
          ]),
        ],
      );
      final original = _channel(
        id: 'mixed-off-air',
        number: 16,
        name: 'Mixed off air',
        source: source,
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(channels: [original]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('explicitly off air'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Mixed off air renamed',
      );
      await tester.pump();
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save changes'),
      );
      expect(save.onPressed, isNotNull);
      save.onPressed!();
      await tester.pumpAndSettle();
      expect(controller.saved!.source.toJson(), source.toJson());
      expect(controller.saved!.name, 'Mixed off air renamed');
    },
  );

  testWidgets('playlist editor saves the selected live playlist', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(availablePlaylists: [_playlist('playlist')]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Plex playlist'));
    await tester.tap(find.text('Plex playlist'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Playlist');
    await tester.ensureVisible(find.text('Save channel'));
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    expect(
      controller.saved!.source.toJson(),
      const PlaylistSource('playlist').toJson(),
    );
    expect(controller.saved!.builderKey, isNull);
  });

  testWidgets(
    'reverting programming restores clean without hiding other edits',
    (tester) async {
      final key = GlobalKey<ChannelStudioViewState>();
      final original = _channel(id: 'revert', number: 7, name: 'Revert');
      final controller = FixtureController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [_media('movie', libraryId: 'movies')],
          availablePlaylists: [_playlist('playlist')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: _studioDesktopCanvasBuilder,
          home: Scaffold(
            body: ChannelStudioView(
              key: key,
              controller: controller,
              mode: ChannelStudioMode.editCustom,
              channel: original,
              onBack: (_) async {},
              onSaved: (_) {},
              onDuplicate: (_) {},
              onOpenGenerateLineup: () async {},
              onTune: (_) async => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Plex playlist'));
      await tester.tap(find.text('Plex playlist'));
      await tester.pumpAndSettle();
      expect(key.currentState!.dirty, isTrue);
      await tester.ensureVisible(find.text('Library'));
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(key.currentState!.dirty, isFalse);

      await tester.enterText(find.byKey(const Key('studio-name')), 'Changed');
      await tester.ensureVisible(find.text('Plex playlist'));
      await tester.tap(find.text('Plex playlist'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Library'));
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(key.currentState!.dirty, isTrue);
    },
  );

  testWidgets('inventory metadata refresh does not prevent a clean revert', (
    tester,
  ) async {
    final key = GlobalKey<ChannelStudioViewState>();
    final original = _channel(
      id: 'metadata-revert',
      number: 15,
      name: 'Metadata',
      source: const ManualSource([
        ChannelItem(
          id: 'item',
          title: 'Stored title',
          duration: Duration(minutes: 30),
        ),
      ]),
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [_media('item', title: 'First live title')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _studioDesktopCanvasBuilder,
        home: Scaffold(
          body: ChannelStudioView(
            key: key,
            controller: controller,
            mode: ChannelStudioMode.editCustom,
            channel: original,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onTune: (_) async => false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Remove from channel').first,
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!();
    await tester.pump();
    expect(key.currentState!.dirty, isTrue);
    await _selectStudioStage(tester, 'studio-manual-browse-stage');
    tester
        .widget<ListTile>(find.byKey(const Key('studio-result-item')))
        .onTap!();
    await tester.pump();
    expect(key.currentState!.dirty, isFalse);

    controller.fixtureActor.publishInventory(
      media: [_media('item', title: 'Refreshed title')],
    );
    await tester.enterText(find.byKey(const Key('studio-name')), 'Changed');
    expect(key.currentState!.dirty, isTrue);
    await tester.enterText(find.byKey(const Key('studio-name')), 'Metadata');
    expect(key.currentState!.dirty, isFalse);
  });

  testWidgets('mixed live children must remain controller-valid', (
    tester,
  ) async {
    final original = _channel(
      id: 'mixed-invalid',
      number: 8,
      name: 'Mixed invalid',
      source: const MixedSource(
        sources: [
          ManualSource([
            ChannelItem(
              id: 'retained',
              title: 'Retained',
              duration: Duration(minutes: 30),
            ),
          ]),
          LibrarySource(
            libraryId: 'movies',
            libraryType: PlexLibraryType.movie,
          ),
        ],
      ),
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        channels: [original],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        libraryScanStatus: LibraryScanStatus.scanning,
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Loading programming'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );
    await expectLater(
      controller.saveChannel(original, expectedBase: original),
      throwsFormatException,
    );
    for (final state in [
      LibraryScanStatus.idle,
      LibraryScanStatus.cancelled,
      LibraryScanStatus.transientFailure,
    ]) {
      controller.fixtureActor.reportScan(status: state);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      expect(
        state == LibraryScanStatus.idle
            ? find.textContaining('No usable programming is loaded')
            : find.textContaining('last usable programming'),
        findsOneWidget,
      );
    }

    final unsupported = _channel(
      id: 'mixed-unsupported',
      number: 9,
      name: 'Mixed unsupported',
      source: const MixedSource(
        sources: [
          ManualSource([
            ChannelItem(
              id: 'retained',
              title: 'Retained',
              duration: Duration(minutes: 30),
            ),
          ]),
          LibrarySource(
            libraryId: 'movies',
            libraryType: PlexLibraryType.movie,
            filters: {
              LibraryFilter.decade: ['invalid'],
            },
          ),
        ],
      ),
    );
    controller
      ..fixtureActor.reportScan(status: LibraryScanStatus.idle)
      ..fixtureActor.publishInventory(
        media: [_media('movie', libraryId: 'movies')],
      )
      ..fixtureActor.replaceChannels([unsupported]);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: unsupported),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('unsupported filter'), findsOneWidget);

    final emptyPlaylist = _channel(
      id: 'mixed-empty-playlist',
      number: 10,
      name: 'Mixed empty playlist',
      source: const MixedSource(
        sources: [
          ManualSource([
            ChannelItem(
              id: 'retained',
              title: 'Retained',
              duration: Duration(minutes: 30),
            ),
          ]),
          PlaylistSource('empty'),
        ],
      ),
    );
    controller
      ..fixtureActor.publishInventory(
        playlists: const [PlexPlaylist(id: 'empty', title: 'Empty', items: [])],
      )
      ..fixtureActor.replaceChannels([emptyPlaylist]);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: emptyPlaylist),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('playlist has no playable programs'),
      findsOneWidget,
    );
  });

  testWidgets('mini-marathons require grouping and expose sizes 2 through 5', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(availableMedia: [_media('movie')]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('studio-result-movie')));
    await tester.tap(find.byKey(const Key('studio-result-movie')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Ungrouped');
    await tester.pump();
    expect(
      tester
          .widget<DropdownButton<PlaybackMode>>(
            find.descendant(
              of: find.byKey(const Key('studio-playback-order')),
              matching: find.byType(DropdownButton<PlaybackMode>),
            ),
          )
          .items!
          .singleWhere((item) => item.value == PlaybackMode.block)
          .enabled,
      isFalse,
    );
    expect(
      find.textContaining(
        'Mini-marathons are available when this source includes episodes',
      ),
      findsOneWidget,
    );

    controller.fixtureActor.publishInventory(
      media: [
        for (final show in ['a', 'b'])
          for (var episode = 1; episode <= 5; episode++)
            _media(
              '$show$episode',
              type: 'episode',
              showThumb: '/library/metadata/$show/thumb',
            ),
      ],
    );
    const expectedOrders = {
      2: ['a1', 'a2', 'b1', 'b2', 'a3', 'a4', 'b3', 'b4', 'a5', 'b5'],
      3: ['a1', 'a2', 'a3', 'b1', 'b2', 'b3', 'a4', 'a5', 'b4', 'b5'],
      4: ['a1', 'a2', 'a3', 'a4', 'b1', 'b2', 'b3', 'b4', 'a5', 'b5'],
      5: ['a1', 'a2', 'a3', 'a4', 'a5', 'b1', 'b2', 'b3', 'b4', 'b5'],
    };
    for (var size = 2; size <= 5; size++) {
      controller.saved = null;
      final original = _channel(
        id: 'blocks-$size',
        number: 1,
        name: 'Blocks',
        source: ManualSource(
          controller.availableMedia.map(channelItemFor).toList(),
        ),
      );
      controller.fixtureActor.replaceChannels([original]);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      await _choosePlayback(tester, 'Mini-marathons');
      await tester.ensureVisible(find.byKey(const Key('studio-block-size')));
      await tester.tap(find.byKey(const Key('studio-block-size')));
      await tester.pumpAndSettle();
      for (var option = 2; option <= 5; option++) {
        expect(find.text('$option'), findsWidgets);
      }
      await tester.tap(find.text('$size').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final saved = controller.saved!;
      expect(saved.playbackMode, PlaybackMode.block);
      expect(saved.blockSize, size);
      final source = saved.source as ManualSource;
      expect(
        buildSchedule(
          source.items,
          mode: saved.playbackMode,
          seed: saved.shuffleSeed,
          blockSize: saved.blockSize!,
        ).items.map((item) => item.id),
        expectedOrders[size],
      );
    }
  });

  for (final removeFirst in [true, false]) {
    testWidgets(
      removeFirst
          ? 'all-missing Mini-marathons save off air after removing one entry'
          : 'all-missing Mini-marathons save off air after a rename',
      (tester) async {
        final original = _channel(
          id: 'missing-shows',
          number: 12,
          name: 'Missing shows',
          source: ManualSource([_itemForHealth(1), _itemForHealth(2)]),
          mode: PlaybackMode.block,
          blockSize: 2,
        );
        final controller = _RecordingSaveController(
          scenario: LineupScenario(channels: [original]),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.editCustom, channel: original),
        );
        await tester.pumpAndSettle();

        if (removeFirst) {
          final remove = find.byTooltip('Remove from channel').first;
          await tester.ensureVisible(remove);
          await tester.tap(remove);
        } else {
          await tester.enterText(
            find.byKey(const Key('studio-name')),
            'Renamed',
          );
        }
        await _settleAirCheck(tester);

        expect(find.textContaining('explicitly off air'), findsOneWidget);
        expect(
          find.textContaining('Mini-marathons needs episodes grouped'),
          findsNothing,
        );
        expect(
          tester
              .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
              .verification
              .result
              .validity,
          ChannelAirCheckValidity.retainedOffAir,
        );
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();
        final saved = controller.saved!;
        expect(saved.name, removeFirst ? original.name : 'Renamed');
        expect(saved.playbackMode, PlaybackMode.block);
        expect((saved.source as ManualSource).items.map((item) => item.id), [
          if (!removeFirst) 'program-1',
          'program-2',
        ]);
      },
    );
  }

  const excludedSpecials =
      'All available episodes are specials. Turn on Include specials to put them on air.';

  testWidgets(
    'excluded specials cannot bypass Save by joining a missing entry',
    (tester) async {
      final original = _channel(
        id: 'missing',
        number: 12,
        name: 'Retained show',
        source: ManualSource([_itemForHealth(1)]),
        mode: PlaybackMode.block,
        blockSize: 2,
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [
            _media(
              'special',
              type: 'episode',
              showTitle: 'Show',
              seasonNumber: 0,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(controller.saved?.name, 'Renamed');

      final browse = find.byKey(const Key('studio-manual-browse-stage'));
      await tester.ensureVisible(browse);
      await tester.tap(browse);
      await tester.pumpAndSettle();
      tester
          .widget<ListTile>(find.byKey(const Key('studio-result-special')))
          .onTap!();
      await tester.pumpAndSettle();
      expect(find.text(excludedSpecials), findsOneWidget);
      expect(
        find.textContaining('1 unavailable hand-picked item'),
        findsOneWidget,
      );
      expect(find.textContaining('No retained hand-picked'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save changes'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  for (final mixed in [false, true]) {
    testWidgets(
      'excluded hand-picked specials block both rename and copy (mixed: $mixed)',
      (tester) async {
        final special = _media(
          'special',
          type: 'episode',
          showTitle: 'Show',
          seasonNumber: 0,
        );
        final available = ManualSource([channelItemFor(special)]);
        final original = _channel(
          id: 'specials',
          number: 12,
          name: 'Specials',
          source: mixed
              ? MixedSource(
                  sources: [
                    ManualSource([_itemForHealth(1)]),
                    available,
                  ],
                )
              : available,
          mode: PlaybackMode.block,
          blockSize: 2,
        );
        final controller = _RecordingSaveController(
          scenario: LineupScenario(
            channels: [original],
            availableMedia: [special],
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.editCustom, channel: original),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
        await tester.pumpAndSettle();
        expect(find.text(excludedSpecials), findsOneWidget);
        expect(find.textContaining('No retained hand-picked'), findsNothing);
        expect(
          find.textContaining('unavailable hand-picked'),
          mixed ? findsOneWidget : findsNothing,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Save changes'),
              )
              .onPressed,
          isNull,
        );
        expect(controller.saved, isNull);
        expect(controller.loaded, isNull);

        await tester.pumpWidget(
          _studio(
            controller,
            ChannelStudioMode.duplicateCustom,
            channel: original,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(excludedSpecials), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Save channel'),
              )
              .onPressed,
          isNull,
        );
        expect(controller.loaded, isNull);
      },
    );
  }

  testWidgets(
    'Air Check explains scheduler-only empty specials and recovers when enabled',
    (tester) async {
      final specials = [
        _media(
          'special-1',
          libraryId: 'shows',
          type: 'episode',
          showTitle: 'Synthetic show',
          showThumb: '/library/metadata/show/thumb',
          seasonNumber: 0,
          episodeNumber: 1,
        ),
        _media(
          'special-2',
          libraryId: 'shows',
          type: 'episode',
          showTitle: 'Synthetic show',
          showThumb: '/library/metadata/show/thumb',
          seasonNumber: 0,
          episodeNumber: 2,
        ),
      ];
      final original = _channel(
        id: 'specials-only',
        number: 12,
        name: 'Specials only',
        source: const LibrarySource(
          libraryId: 'shows',
          libraryType: PlexLibraryType.show,
        ),
        mode: PlaybackMode.block,
        blockSize: 2,
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'shows',
              title: 'Shows',
              type: PlexLibraryType.show,
            ),
          ],
          selectedLibraryIds: {'shows'},
          availableMedia: specials,
        ),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.inspectGenerated,
          channel: original,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Duplicate as custom to change Include specials'),
        findsOneWidget,
      );
      expect(find.textContaining('no playable programs'), findsNothing);

      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();

      expect(find.text(excludedSpecials), findsOneWidget);
      expect(find.text('Retry preview'), findsNothing);
      expect(find.textContaining('2 playable'), findsNothing);

      await tester.ensureVisible(
        find.byKey(const Key('studio-include-specials')),
      );
      await tester.tap(find.byKey(const Key('studio-include-specials')));
      await tester.pumpAndSettle();

      expect(find.text(excludedSpecials), findsNothing);
      expect(find.textContaining('2 playable'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save changes'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'Mini-marathons distinguishes movie-only, episode, mixed, and loading sources',
    (tester) async {
      final controller = _RecordingSaveController();
      addTearDown(controller.dispose);
      Future<bool?> miniEnabled(
        Channel channel,
        List<PlexMediaItem> media,
      ) async {
        controller.fixtureActor.replaceChannels([channel]);
        controller.fixtureActor.publishInventory(media: media);
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.editCustom, channel: channel),
        );
        await tester.pumpAndSettle();
        return tester
            .widget<DropdownButton<PlaybackMode>>(
              find.descendant(
                of: find.byKey(const Key('studio-playback-order')),
                matching: find.byType(DropdownButton<PlaybackMode>),
              ),
            )
            .items!
            .singleWhere((item) => item.value == PlaybackMode.block)
            .enabled;
      }

      final episode = _media('episode', type: 'episode', showTitle: 'One show');
      final movie = _media('movie');
      expect(
        await miniEnabled(
          _channel(
            id: 'episode-source',
            number: 1,
            name: 'Episode source',
            source: ManualSource([channelItemFor(episode)]),
          ),
          [episode],
        ),
        isTrue,
      );
      expect(
        await miniEnabled(
          _channel(
            id: 'mixed-source',
            number: 2,
            name: 'Mixed source',
            source: ManualSource([
              channelItemFor(movie),
              channelItemFor(episode),
            ]),
          ),
          [movie, episode],
        ),
        isTrue,
      );
      expect(
        await miniEnabled(
          _channel(
            id: 'retained-block',
            number: 3,
            name: 'Retained block',
            source: ManualSource([channelItemFor(movie)]),
            mode: PlaybackMode.block,
            blockSize: 3,
          ),
          [movie],
        ),
        isTrue,
      );

      controller
        ..fixtureActor.discoverLibraries(
          const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
        )
        ..fixtureActor.reportScan(status: LibraryScanStatus.scanning);
      final loading = _channel(
        id: 'loading-library',
        number: 4,
        name: 'Loading library',
      );
      expect(await miniEnabled(loading, [movie]), isTrue);
      expect(find.textContaining('finishes loading'), findsOneWidget);

      final filteredLoading = _channel(
        id: 'filtered-loading-library',
        number: 5,
        name: 'Filtered loading library',
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            LibraryFilter.genre: ['Comedy'],
          },
        ),
      );
      expect(await miniEnabled(filteredLoading, [movie]), isTrue);
      expect(
        find.text('Checking filters while library programming loads.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'inventory states preserve draft and use Update lineup recovery',
    (tester) async {
      final retained = _channel(
        id: 'retained',
        number: 4,
        name: 'Retained',
        source: const PlaylistSource('gone'),
      );
      final controller = FixtureController(
        scenario: LineupScenario(
          channels: [retained],
          libraryScanStatus: LibraryScanStatus.transientFailure,
        ),
      );
      var left = 0;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _RecoveryHarness(
          controller: controller,
          channel: retained,
          onLeft: () => left++,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('saved playlist is unavailable'),
        findsOneWidget,
      );
      expect(find.textContaining('last usable programming'), findsOneWidget);
      await tester.ensureVisible(find.text('Retry the lineup update'));
      await tester.tap(find.text('Retry the lineup update'));
      await tester.pump();
      expect(left, 1);
      expect(controller.stage, SetupStage.channelSetup);
    },
  );

  testWidgets('filtered edits preserve includeWatched false exactly', (
    tester,
  ) async {
    const source = LibrarySource(
      libraryId: 'movies',
      libraryType: PlexLibraryType.movie,
      includeWatched: false,
      filters: {
        LibraryFilter.genre: ['Comedy'],
      },
      order: LibraryOrder.addedDescending,
    );
    final original = _channel(
      id: 'filtered',
      number: 12,
      name: 'Filtered',
      source: source,
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          _media(
            'comedy',
            title: 'Fresh comedy',
            libraryId: 'movies',
            genres: ['Comedy'],
          ),
          _media(
            'watched-comedy',
            title: 'Watched comedy',
            libraryId: 'movies',
            genres: ['Comedy'],
            viewed: true,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 matching program'), findsOneWidget);
    expect(find.text('Fresh comedy'), findsWidgets);
    expect(find.text('Watched comedy'), findsNothing);
    await tester.ensureVisible(
      find.byKey(const Key('studio-filter-include-watched')),
    );
    await tester.tap(find.byKey(const Key('studio-filter-include-watched')));
    await tester.pump();
    expect(find.text('2 matching programs'), findsOneWidget);
    expect(find.text('Watched comedy'), findsOneWidget);
    await tester.tap(find.byKey(const Key('studio-filter-include-watched')));
    await tester.pump();
    expect(find.text('1 matching program'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
    await _settleAirCheck(tester);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    expect(controller.saved!.source.toJson(), source.toJson());
    expect(controller.saved!.builderKey, isNull);
  });

  testWidgets(
    'metadata-only library rename preserves supplied order and transition',
    (tester) async {
      const source = LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        order: LibraryOrder.supplied,
      );
      final transition = ScheduleTransition(
        boundary: DateTime.utc(2026, 1, 1, 1),
        legacyCycleItems: const [
          ChannelItem(
            id: 'movie',
            title: 'Movie',
            duration: Duration(hours: 1),
          ),
        ],
      );
      final original = Channel(
        id: 'supplied',
        number: 12,
        name: 'Supplied',
        source: source,
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: 12,
        scheduleTransition: transition,
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [_media('movie', libraryId: 'movies')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = controller.saved!;
      expect((saved.source as LibrarySource).order, LibraryOrder.supplied);
      expect(saved.scheduleTransition, same(transition));
      expect(
        canonicalScheduleIdentity(saved),
        canonicalScheduleIdentity(original),
      );

      await _choosePlayback(tester, 'In order');
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final reordered = controller.saved!;
      expect((reordered.source as LibrarySource).order, LibraryOrder.title);
      expect(reordered.scheduleTransition, isNull);
    },
  );

  testWidgets(
    'persisted people filters remain available and editable in Studio',
    (tester) async {
      final original = Channel.fromJson({
        'id': 'people',
        'number': 14,
        'name': 'People',
        'source': {
          'type': 'library',
          'libraryId': 'movies',
          'libraryType': 'movie',
          'includeWatched': true,
          'filters': {
            'actor': ['example person'],
            'director': ['director name'],
          },
        },
        'playbackMode': 'shuffle',
        'anchor': DateTime.utc(2026).toIso8601String(),
        'shuffleSeed': 14,
      });
      final media = _media(
        'people-movie',
        libraryId: 'movies',
        actors: const ['Example Person'],
        directors: const ['Director Name'],
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [media],
          libraryScanStatus: LibraryScanStatus.complete,
        ),
      );
      addTearDown(controller.dispose);

      expect(resolveContent(original.source, [media]), hasLength(1));
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 matching program'), findsOneWidget);
      expect(find.textContaining('unavailable'), findsNothing);
      expect(find.text('Actor: Example Person'), findsOneWidget);
      expect(
        find.textContaining('Actor: Example Person · Director: Director Name'),
        findsWidgets,
      );
      expect(find.textContaining('Actor: example person'), findsNothing);

      await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = controller.saved!;
      final filters = (saved.source as LibrarySource).filters;
      expect(filters[LibraryFilter.actor], ['example person']);
      expect(filters[LibraryFilter.director], ['director name']);
      expect(resolveContent(saved.source, [media]), hasLength(1));
    },
  );

  testWidgets(
    'temporary block mode preserves migrated schedule and committed base',
    (tester) async {
      final transition = ScheduleTransition(
        boundary: DateTime.utc(2026, 1, 1, 1),
        legacyCycleItems: const [
          ChannelItem(
            id: 'episode',
            title: 'Episode',
            duration: Duration(hours: 1),
          ),
        ],
      );
      final media = _media(
        'episode',
        type: 'episode',
        showTitle: 'Show',
        duration: const Duration(hours: 1),
      );
      final original = Channel(
        id: 'migrated-mode',
        number: 15,
        name: 'Migrated',
        source: ManualSource([channelItemFor(media)]),
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: 15,
        scheduleTransition: transition,
      );
      final controller = _RealSaveController(
        scenario: LineupScenario(channels: [original], availableMedia: [media]),
      );
      addTearDown(controller.dispose);
      final committedTransition =
          controller.channels.single.scheduleTransition!;
      expect(identical(committedTransition, transition), isFalse);
      expect(committedTransition.toJson(), transition.toJson());
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();

      await _choosePlayback(tester, 'Mini-marathons');
      await _choosePlayback(tester, 'Shuffle');
      await tester.enterText(find.byKey(const Key('studio-name')), 'First');
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        controller.channels.single.scheduleTransition,
        same(committedTransition),
      );

      await tester.enterText(find.byKey(const Key('studio-name')), 'Second');
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(controller.channels.single.name, 'Second');
      expect(
        controller.channels.single.scheduleTransition,
        same(committedTransition),
      );
      expect(find.text('Use saved version…'), findsNothing);

      controller.fixtureActor.replaceChannels([
        Channel.fromJson({
          ...controller.channels.single.toJson(),
          'name': 'External edit',
        }),
      ]);
      controller.notifyListeners();
      await tester.enterText(find.byKey(const Key('studio-name')), 'Third');
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Use saved version…'), findsOneWidget);
      expect(controller.channels.single.name, 'External edit');
    },
  );

  for (final recordDraft in [true, false]) {
    testWidgets(
      recordDraft
          ? 'manual rename draft retains the transition with refreshed snapshots'
          : 'manual rename keeps the frozen cycle while refreshing snapshots',
      (tester) async {
        final anchor = DateTime.utc(2026);
        final media = _media('first');
        final second = _media('second');
        const stale = ChannelItem(
          id: 'first',
          title: 'Stored title',
          duration: Duration(hours: 1),
        );
        final source = ManualSource([stale, channelItemFor(second)]);
        final original = Channel(
          id: 'manual-migration',
          number: 15,
          name: 'Migrated',
          source: source,
          playbackMode: PlaybackMode.sequential,
          anchor: anchor,
          shuffleSeed: 15,
          scheduleTransition: ScheduleTransition(
            boundary: anchor.add(stale.duration),
            legacyCycleItems: const [stale],
          ),
        );
        final scenario = LineupScenario(
          channels: [original],
          availableMedia: [media, second],
        );
        final controller = recordDraft
            ? _RecordingSaveController(scenario: scenario)
            : _RealSaveController(scenario: scenario);
        addTearDown(controller.dispose);
        final transition = controller.channels.single.scheduleTransition!;
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.editCustom, channel: original),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
        await _settleAirCheck(tester);
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        final saved = switch (controller) {
          _RecordingSaveController(:final saved) => saved!,
          _ => controller.channels.single,
        };
        expect(saved.name, 'Renamed');
        expect(saved.scheduleVersion, original.scheduleVersion);
        expect((saved.source as ManualSource).items.first.title, media.title);
        if (recordDraft) {
          expect(saved.scheduleTransition?.toJson(), transition.toJson());
          return;
        }
        expect(saved.scheduleTransition, same(transition));

        final schedule = buildChannelSchedule(saved, [
          channelItemFor(media),
          channelItemFor(second),
        ]);
        final current = programAt(
          anchor.add(const Duration(minutes: 1)),
          anchor,
          schedule,
        );
        expect(current.item.title, stale.title);
        expect(current.end, transition.boundary);

        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip(
                  'Move ${second.title} earlier in channel Renamed',
                ),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed!();
        await _settleAirCheck(tester);
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        final edited = controller.channels.single;
        expect((edited.source as ManualSource).items.map((item) => item.id), [
          second.id,
          media.id,
        ]);
        expect(edited.scheduleTransition, isNull);
      },
    );
  }

  testWidgets('Library duplicate preserves its unchanged source order', (
    tester,
  ) async {
    const source = LibrarySource(
      libraryId: 'movies',
      libraryType: PlexLibraryType.movie,
      order: LibraryOrder.title,
    );
    final original = _channel(
      id: 'original',
      number: 12,
      name: 'Original',
      source: source,
      mode: PlaybackMode.shuffle,
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [_media('movie', libraryId: 'movies')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.duplicateCustom, channel: original),
    );
    await tester.pumpAndSettle();

    await _settleAirCheck(tester);
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();

    expect(controller.saved!.source.toJson(), source.toJson());
    expect(controller.saved!.playbackMode, PlaybackMode.shuffle);
  });

  testWidgets('filter editor renders a bounded deterministic match sample', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          for (var index = 0; index < 7; index++)
            _media(
              'sample-$index',
              title: 'Sample $index',
              libraryId: 'movies',
            ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    for (var index = 0; index < 5; index++) {
      expect(find.text('Sample $index'), findsOneWidget);
    }
    expect(find.text('Sample 5'), findsNothing);
    expect(find.text('Showing 5 of 7 matching programs'), findsOneWidget);
  });

  for (final size in [const Size(1920, 1080), const Size(800, 900)]) {
    testWidgets('mini-marathon notes sit under Playback order at $size', (
      tester,
    ) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final note = find.byKey(const Key('studio-mini-marathon-explanation'));
      final order = find.byKey(const Key('studio-playback-order'));
      void expectUnderOrder() {
        expect(
          tester.getTopLeft(note).dx,
          closeTo(tester.getTopLeft(order).dx, 1),
        );
        expect(
          tester.getTopLeft(note).dy - tester.getBottomLeft(order).dy,
          inInclusiveRange(0, 30),
        );
      }

      for (final mode in [PlaybackMode.shuffle, PlaybackMode.block]) {
        final channel = _channel(
          id: 'notes',
          number: 3,
          name: 'Notes',
          mode: mode,
          blockSize: 3,
        );
        final controller = _RecordingSaveController(
          scenario: LineupScenario(
            channels: [
              channel,
              // The number conflict's link stays with the number, not the note.
              _channel(id: 'other', number: 4, name: 'Other'),
            ],
            libraries: const [
              PlexLibrary(
                id: 'movies',
                title: 'Movies',
                type: PlexLibraryType.movie,
              ),
            ],
            selectedLibraryIds: {'movies'},
            libraryScanStatus: LibraryScanStatus.complete,
            availableMedia: [_media('one', libraryId: 'movies')],
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(controller, ChannelStudioMode.editCustom, channel: channel),
        );
        await _settleAirCheck(tester);
        expectUnderOrder();
        await tester.enterText(find.byKey(const Key('studio-number')), '4');
        await tester.pumpAndSettle();
        expect(find.text('Use next available'), findsOneWidget);
        expectUnderOrder();
      }
    });
  }

  group('matching programs past five', () {
    const movies = LibrarySource(
      libraryId: 'movies',
      libraryType: PlexLibraryType.movie,
    );
    LineupScenario library({
      int count = 64,
      List<Channel> channels = const [],
    }) => LineupScenario(
      channels: channels,
      libraries: const [
        PlexLibrary(id: 'movies', title: 'Movies', type: PlexLibraryType.movie),
      ],
      selectedLibraryIds: {'movies'},
      availableMedia: [
        for (var index = 0; index < count; index++)
          _media(
            'sample-$index',
            title: 'Sample ${'$index'.padLeft(2, '0')}',
            libraryId: 'movies',
            thumbPath: '/library/metadata/$index/thumb/1',
            viewed: index.isEven,
          ),
      ],
    );
    final more = find.byKey(const Key('studio-show-more-programs'));
    final programming = find.byKey(const Key('studio-programming'));
    Finder row(int index) => find.descendant(
      of: programming,
      matching: find.text('Sample ${'$index'.padLeft(2, '0')}'),
    );
    Future<void> showMore(WidgetTester tester) async {
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
    }

    testWidgets('reveal 25 at a time until none are left', (tester) async {
      final controller = _ProgramRequestsController(scenario: library());
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom),
      );
      await _settleAirCheck(tester);
      expect(find.text('Showing 5 of 64 matching programs'), findsOneWidget);
      expect(find.text('64 matching programs'), findsNothing);
      expect(row(4), findsOneWidget);
      expect(row(5), findsNothing);
      await showMore(tester);
      expect(find.text('Showing 30 of 64 matching programs'), findsOneWidget);
      expect(row(29), findsOneWidget);
      expect(row(30), findsNothing);
      await showMore(tester);
      expect(find.text('Showing 55 of 64 matching programs'), findsOneWidget);
      await showMore(tester);
      expect(find.text('64 matching programs'), findsOneWidget);
      expect(row(63), findsOneWidget);
      expect(more, findsNothing);
    });

    testWidgets('go back to five for a new rule or search', (tester) async {
      final controller = _RecordingSaveController(scenario: library());
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom),
      );
      await _settleAirCheck(tester);
      await showMore(tester);
      final watched = find.byKey(const Key('studio-filter-include-watched'));
      await tester.ensureVisible(watched);
      await tester.tap(watched);
      await _settleAirCheck(tester);
      expect(find.text('Showing 5 of 32 matching programs'), findsOneWidget);
      await showMore(tester);
      expect(find.text('Showing 30 of 32 matching programs'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('studio-library-search')),
        'sample',
      );
      await tester.pumpAndSettle();
      expect(find.text('Showing 5 of 32 matching programs'), findsOneWidget);
    });

    testWidgets('Show more hands keyboard focus to the first new program', (
      tester,
    ) async {
      final controller = _RecordingSaveController(scenario: library(count: 7));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom),
      );
      await _settleAirCheck(tester);
      Focus.of(tester.element(find.text('Show more'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(more, findsNothing);
      expect(Focus.of(tester.element(row(5))).hasPrimaryFocus, isTrue);
      expect(row(5).hitTestable(), findsOneWidget);
    });

    _studioTvTest('moving through rows does not load their artwork again', (
      tester,
    ) async {
      final controller = _ProgramRequestsController(
        scenario: library(count: 40),
      );
      addTearDown(controller.dispose);
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: FormFactor.tv,
          ),
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      Focus.of(tester.element(row(0))).requestFocus();
      await tester.pumpAndSettle();
      final requests = controller.artwork.length;
      for (var index = 1; index < 5; index++) {
        await _studioKey(tester, LogicalKeyboardKey.arrowDown);
        expect(Focus.of(tester.element(row(index))).hasPrimaryFocus, isTrue);
      }
      for (var index = 3; index >= 0; index--) {
        await _studioKey(tester, LogicalKeyboardKey.arrowUp);
        expect(Focus.of(tester.element(row(index))).hasPrimaryFocus, isTrue);
      }
      expect(controller.artwork, hasLength(requests));
    });

    testWidgets('Show more by keyboard loads each new artwork once', (
      tester,
    ) async {
      final controller = _ProgramRequestsController(scenario: library());
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom),
      );
      await _settleAirCheck(tester);
      final before = controller.artwork.length;
      Focus.of(tester.element(find.text('Show more'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final first = Focus.of(tester.element(row(5)));
      expect(first.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(first.hasPrimaryFocus, isFalse);
      expect(
        controller.artwork
            .skip(before)
            .map((request) => request.path.pathSegments[2]),
        [for (var index = 5; index < 30; index++) '$index'],
      );
    });

    testWidgets('a generated channel lists them without another request', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final channel = _channel(
        id: 'generated',
        number: 3,
        name: 'Generated',
        source: movies,
        builderKey: 'builder:movies',
      );
      final controller = _ProgramRequestsController(
        scenario: library(channels: [channel]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.inspectGenerated,
          channel: channel,
          clock: () => DateTime.utc(2026, 1, 1, 0, 1),
        ),
      );
      await _settleAirCheck(tester);
      expect(find.textContaining('Library: Movies'), findsOneWidget);
      expect(find.textContaining('Generator recipe'), findsNothing);
      expect(find.textContaining('read-only'), findsOneWidget);
      expect(find.textContaining('Read-only'), findsNothing);
      expect(find.text('Showing 5 of 64 matching programs'), findsOneWidget);
      expect(controller.loads, 1);
      // Reading a later program does not repeat the recipe.
      final later = find.byKey(
        ValueKey(
          tester
              .widgetList(
                find.byWidgetPredicate(
                  (widget) =>
                      widget.key is ValueKey<String> &&
                      (widget.key! as ValueKey<String>).value.startsWith(
                        'air-check-program-',
                      ),
                ),
              )
              .map((widget) => (widget.key! as ValueKey<String>).value)
              .elementAt(1),
        ),
      );
      await tester.ensureVisible(later);
      await tester.tap(later);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('air-check-selection')), findsOneWidget);
      expect(find.textContaining('Library: Movies'), findsOneWidget);

      List<String> requested() => controller.artwork
          .where((request) => request.width == 132)
          .map((request) => request.path.pathSegments[2])
          .toList();
      final before = requested().length;
      final reads = controller.inventoryReads;
      await showMore(tester);
      expect(find.text('Showing 30 of 64 matching programs'), findsOneWidget);
      expect(requested().skip(before), [
        for (var index = 5; index < 30; index++) '$index',
      ]);
      expect(controller.loads, 1);
      expect(controller.scans, 0);
      expect(controller.inventoryReads, reads);
    });

    testWidgets(
      'a generated channel keeps source order, repeats and specials',
      (tester) async {
        PlexMediaItem episode(String title, int season) => _media(
          title,
          title: title,
          type: 'episode',
          showTitle: 'Show',
          seasonNumber: season,
          episodeNumber: 1,
        );
        final channel = _channel(
          id: 'generated',
          number: 3,
          name: 'Generated',
          source: const PlaylistSource('list'),
          builderKey: 'builder:list',
          mode: PlaybackMode.block,
          blockSize: 2,
        );
        final controller = _RecordingSaveController(
          scenario: LineupScenario(
            channels: [channel],
            availablePlaylists: [
              PlexPlaylist(
                id: 'list',
                title: 'List',
                items: [
                  episode('Zulu', 1),
                  episode('Special', 0),
                  episode('Alpha', 1),
                  episode('Zulu', 1),
                ],
              ),
            ],
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _studio(
            controller,
            ChannelStudioMode.inspectGenerated,
            channel: channel,
          ),
        );
        await _settleAirCheck(tester);
        expect(find.text('4 matching programs'), findsOneWidget);
        expect(
          tester
              .widgetList<Text>(
                find.descendant(of: programming, matching: find.byType(Text)),
              )
              .map((text) => text.data)
              .where((text) => ['Zulu', 'Special', 'Alpha'].contains(text)),
          ['Zulu', 'Special', 'Alpha', 'Zulu'],
        );
        expect(find.text('Show · S0 E1 · 30m'), findsOneWidget);
      },
    );

    for (final (name, source, status, selected, playable, shown) in [
      (
        'loading',
        movies,
        LibraryScanStatus.scanning,
        true,
        false,
        'Loading programming: 0 items loaded.',
      ),
      (
        'loading over retained programs',
        movies,
        LibraryScanStatus.scanning,
        true,
        true,
        'Loading programming: 0 items loaded.',
      ),
      (
        'a failed scan',
        movies,
        LibraryScanStatus.transientFailure,
        true,
        false,
        'Library loading failed. The last usable programming and this draft were preserved.',
      ),
      (
        'a failed scan over retained programs',
        movies,
        LibraryScanStatus.transientFailure,
        true,
        true,
        'Library loading failed. The last usable programming and this draft were preserved.',
      ),
      (
        'an unavailable library',
        movies,
        LibraryScanStatus.complete,
        false,
        false,
        'The saved library is unavailable.',
      ),
      (
        'an unavailable playlist',
        const PlaylistSource('gone'),
        LibraryScanStatus.complete,
        true,
        true,
        'The saved playlist is unavailable.',
      ),
      (
        'a missing filter value',
        const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            LibraryFilter.genre: ['Gone'],
          },
        ),
        LibraryScanStatus.complete,
        true,
        true,
        '1 selected filter value is unavailable.',
      ),
      (
        'confirmed empty',
        movies,
        LibraryScanStatus.complete,
        true,
        false,
        'No programs match.',
      ),
      (
        'nothing loaded yet',
        movies,
        LibraryScanStatus.idle,
        true,
        false,
        'No usable programming is loaded for this source.',
      ),
    ]) {
      testWidgets('a read-only source explains $name without advice', (
        tester,
      ) async {
        final channel = _channel(
          id: 'generated',
          number: 3,
          name: 'Generated',
          source: source,
          builderKey: 'builder:state',
        );
        final controller = _RecordingSaveController(
          scenario: LineupScenario(
            channels: [channel],
            libraries: const [
              PlexLibrary(
                id: 'movies',
                title: 'Movies',
                type: PlexLibraryType.movie,
              ),
            ],
            selectedLibraryIds: {if (selected) 'movies'},
            availableMedia: [
              if (playable) _media('one', title: 'One', libraryId: 'movies'),
            ],
          ),
        );
        addTearDown(controller.dispose);
        controller.fixtureActor.reportScan(
          status: status,
          facts: {'movies': LibraryScanFact(status: status)},
        );
        await tester.pumpWidget(
          _studio(
            controller,
            ChannelStudioMode.inspectGenerated,
            channel: channel,
          ),
        );
        await tester.pump(channelAirCheckDebounce);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(shown), findsOneWidget);
        expect(
          find.text('1 matching program'),
          playable && name.contains('retained') ? findsOneWidget : findsNothing,
        );
        for (final other in {
          'No programs match.',
          'The saved library is unavailable.',
          'No usable programming is loaded for this source.',
        }.difference({shown})) {
          expect(find.text(other), findsNothing);
        }
        for (final advice in ['Choose', 'Replace', 'Remove a filter']) {
          expect(find.textContaining(advice), findsNothing);
        }
      });
    }

    _studioTvTest('the remote travels programs, Show more and out', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final channel = _channel(
        id: 'generated',
        number: 3,
        name: 'Generated',
        source: movies,
        builderKey: 'builder:movies',
      );
      final controller = _RecordingSaveController(
        scenario: library(count: 40, channels: [channel]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.inspectGenerated,
          channel: channel,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: FormFactor.tv,
          ),
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      _studioFieldNavigation(
        tester,
        find.byKey(const Key('studio-name')),
      ).requestFocus();
      await tester.pump();
      bool onRow(int index) =>
          Focus.of(tester.element(row(index))).hasPrimaryFocus;
      bool onMore() =>
          Focus.of(tester.element(find.text('Show more'))).hasPrimaryFocus;
      for (var index = 0; index < 5; index++) {
        await _studioKey(tester, LogicalKeyboardKey.arrowDown);
        expect(onRow(index), isTrue, reason: 'row $index');
        expect(row(index).hitTestable(), findsOneWidget);
      }
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expect(onMore(), isTrue);
      await _studioKey(tester, LogicalKeyboardKey.select);
      expect(onRow(5), isTrue);
      expect(row(5).hitTestable(), findsOneWidget);
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expect(onRow(6), isTrue);
      await _studioKey(tester, LogicalKeyboardKey.arrowUp);
      await _studioKey(tester, LogicalKeyboardKey.arrowUp);
      expect(onRow(4), isTrue);
      await _studioKey(tester, LogicalKeyboardKey.arrowRight);
      expect(
        find.descendant(
          of: find.byKey(const Key('channel-air-check')),
          matching: find.byWidget(
            FocusManager.instance.primaryFocus!.context!.widget,
          ),
        ),
        findsWidgets,
      );
      await _studioKey(tester, LogicalKeyboardKey.arrowLeft);
      expect(
        find.descendant(
          of: programming,
          matching: find.byWidget(
            FocusManager.instance.primaryFocus!.context!.widget,
          ),
        ),
        findsWidgets,
      );
    });
  });

  testWidgets('matching programs carry their facts and their own search', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(id: 'shows', title: 'Shows', type: PlexLibraryType.show),
        ],
        selectedLibraryIds: {'shows'},
        availableMedia: [
          _media(
            'pilot',
            title: 'Pilot',
            libraryId: 'shows',
            type: 'episode',
            showTitle: 'Alpha Show',
            seasonNumber: 1,
            episodeNumber: 2,
            duration: const Duration(minutes: 41, seconds: 10),
          ),
          _media(
            'extra',
            title: 'Extra',
            libraryId: 'shows',
            type: 'episode',
            showTitle: 'Alpha Show',
            episodeNumber: 3,
          ),
          _media('single', title: 'Single', libraryId: 'shows'),
          _media('seen', title: 'Alpha seen', libraryId: 'shows', viewed: true),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await _settleAirCheck(tester);
    final watched = find.byKey(const Key('studio-filter-include-watched'));
    if (tester.widget<SwitchListTile>(watched).value) {
      await tester.ensureVisible(watched);
      await tester.tap(watched);
      await _settleAirCheck(tester);
    }

    final heading = find.text('Matching programs');
    final label = find.text('Search matching programs');
    final field = find.byKey(const Key('studio-library-search'));
    expect(
      tester.getTopLeft(label).dy,
      greaterThan(tester.getTopLeft(heading).dy),
    );
    expect(
      tester.getTopLeft(field).dy,
      lessThan(tester.getTopLeft(find.text('Pilot').first).dy),
    );
    expect(
      tester.widget<TextField>(field).decoration!.hintText,
      'Title or show title',
    );
    expect(find.text('3 matching programs'), findsOneWidget);
    expect(find.text('Alpha Show · S1 E2 · 42m'), findsOneWidget);
    expect(find.text('Alpha Show · E3 · 30m'), findsOneWidget);
    expect(find.text('30m'), findsOneWidget);

    await tester.enterText(field, 'alpha');
    await tester.pumpAndSettle();
    expect(find.text('2 of 3 found'), findsOneWidget);
    expect(find.text('3 matching programs'), findsNothing);

    await tester.enterText(field, 'nothing');
    await tester.pumpAndSettle();
    expect(find.text('0 of 3 found'), findsOneWidget);
    expect(find.text('No programs match your search.'), findsOneWidget);
    expect(field, findsOneWidget);

    await tester.enterText(field, ' ');
    await tester.pumpAndSettle();
    expect(find.text('3 matching programs'), findsOneWidget);
  });

  testWidgets('a retained program omits a length it does not know', (
    tester,
  ) async {
    final channel = _channel(
      id: 'unknown-length',
      number: 1,
      name: 'Unknown length',
      source: const ManualSource([
        ChannelItem(
          id: 'gone',
          title: 'Gone',
          showTitle: 'Alpha Show',
          duration: Duration.zero,
        ),
      ]),
    );
    final controller = FixtureController(
      scenario: LineupScenario(channels: [channel]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: channel),
    );
    await _settleAirCheck(tester);
    expect(find.text('1 of 1 · Alpha Show'), findsOneWidget);
  });

  testWidgets('missing live sources and zero matches remain actionable', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          _media('drama', libraryId: 'movies', genres: ['Drama']),
        ],
      ),
    );
    addTearDown(controller.dispose);
    for (final channel in [
      _channel(
        id: 'missing-library',
        number: 30,
        name: 'Missing library',
        source: const LibrarySource(
          libraryId: 'gone',
          libraryType: PlexLibraryType.movie,
        ),
      ),
      _channel(
        id: 'missing-playlist',
        number: 31,
        name: 'Missing playlist',
        source: const PlaylistSource('gone'),
      ),
      _channel(
        id: 'zero-match',
        number: 32,
        name: 'Zero match',
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            LibraryFilter.genre: ['Comedy'],
          },
        ),
      ),
    ]) {
      controller.fixtureActor.replaceChannels([channel]);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: channel),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save changes'),
            )
            .onPressed,
        isNull,
      );
    }
    expect(find.text('No programs match. Remove a filter.'), findsOneWidget);
  });

  for (final (message, includeWatched, hasFilters) in const [
    ('No programs match.', false, false),
    (
      'No programs match. Remove a filter or include watched items.',
      false,
      true,
    ),
    ('No programs match. Remove a filter.', true, true),
  ]) {
    testWidgets('empty Studio library reports $message', (tester) async {
      const rule =
          'Match any value in each filter. Programs must match every filter.';
      const searchMessage = 'No programs match your search.';
      final channel = _channel(
        id: 'empty-studio',
        number: 32,
        name: 'Empty Studio',
        source: LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          includeWatched: includeWatched,
          filters: hasFilters
              ? const {
                  LibraryFilter.genre: ['Drama'],
                  LibraryFilter.studio: ['Studio B'],
                }
              : const {},
        ),
      );
      final controller = FixtureController(
        scenario: LineupScenario(
          channels: [channel],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media(
              'one',
              libraryId: 'movies',
              genres: ['Drama'],
              studio: 'Studio A',
              viewed: true,
            ),
            _media(
              'two',
              libraryId: 'movies',
              genres: ['Comedy'],
              studio: 'Studio B',
              viewed: true,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: channel),
      );
      await _settleAirCheck(tester);
      final panel = find.byType(ChannelAirCheck);
      expect(tester.widget<ChannelAirCheck>(panel).sourceIssue, message);
      expect(find.text(message), findsOneWidget);
      expect(find.text(rule), hasFilters ? findsOneWidget : findsNothing);
      expect(find.text(searchMessage), findsNothing);

      await tester.enterText(
        find.byKey(const Key('studio-library-search')),
        'Missing title',
      );
      await tester.pumpAndSettle();
      expect(find.text(searchMessage), findsOneWidget);
      expect(tester.widget<ChannelAirCheck>(panel).sourceIssue, message);
    });
  }

  testWidgets('no inventory and scan states preserve retained programming', (
    tester,
  ) async {
    final retained = _channel(
      id: 'scan-retained',
      number: 33,
      name: 'Scan retained',
      source: const ManualSource([
        ChannelItem(
          id: 'retained',
          title: 'Retained',
          duration: Duration(minutes: 30),
        ),
      ]),
    );
    final controller = FixtureController(
      scenario: LineupScenario(channels: [retained]),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: retained),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No usable programming is loaded'),
      findsOneWidget,
    );
    expect(find.text('Unavailable — retained until removed'), findsOneWidget);

    controller.fixtureActor.reportScan(
      status: LibraryScanStatus.scanning,
      facts: {
        'fixture': LibraryScanFact(
          status: LibraryScanStatus.scanning,
          completedItems: 4,
          totalItems: 10,
        ),
      },
    );
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: retained),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('4 of 10 items loaded'), findsOneWidget);
    var statusSemantics = tester.widget<Semantics>(
      find.byKey(const Key('studio-inventory-status')),
    );
    expect(statusSemantics.properties.liveRegion, isTrue);

    for (final state in [
      LibraryScanStatus.cancelled,
      LibraryScanStatus.transientFailure,
    ]) {
      controller.fixtureActor.reportScan(status: LibraryScanStatus.scanning);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: retained),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-inventory-status')), findsOneWidget);
      controller.fixtureActor.reportScan(status: state);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: retained),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('last usable programming'), findsOneWidget);
      expect(find.text('Retry the lineup update'), findsOneWidget);
      expect(find.text('Unavailable — retained until removed'), findsOneWidget);
      expect(find.byKey(const Key('studio-inventory-status')), findsOneWidget);
      statusSemantics = tester.widget<Semantics>(
        find.byKey(const Key('studio-inventory-status')),
      );
      expect(statusSemantics.properties.liveRegion, isTrue);
    }
  });

  testWidgets('picker browsing is ephemeral and count announcements settle', (
    tester,
  ) async {
    final key = GlobalKey<ChannelStudioViewState>();
    final original = _channel(
      id: 'browse',
      number: 40,
      name: 'Browse',
      source: const ManualSource([
        ChannelItem(
          id: 'episode',
          title: 'Pilot',
          duration: Duration(minutes: 30),
          showTitle: 'Alpha Show',
        ),
      ]),
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        channels: [original],
        libraries: const [
          PlexLibrary(id: 'shows', title: 'Shows', type: PlexLibraryType.show),
        ],
        selectedLibraryIds: {'shows'},
        availableMedia: [
          _media(
            'episode',
            title: 'Pilot',
            libraryId: 'shows',
            type: 'episode',
            showTitle: 'Alpha Show',
            genres: ['Comedy'],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _studioDesktopCanvasBuilder,
        home: Scaffold(
          body: ChannelStudioView(
            key: key,
            controller: controller,
            mode: ChannelStudioMode.editCustom,
            channel: original,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onTune: (_) async => false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(key.currentState!.dirty, isFalse);
    await _selectStudioStage(tester, 'studio-manual-browse-stage');
    await tester.enterText(find.byKey(const Key('studio-search')), 'alpha');
    await _chooseDropdown(tester, 'studio-manual-library', 'Shows');
    await _chooseDropdown(tester, 'studio-media-type', 'episode');
    await _openStudioFilter(tester, 'genre', browse: true);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Comedy'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(key.currentState!.dirty, isFalse);
    await tester.enterText(find.byKey(const Key('studio-search')), 'none');
    await tester.pump(const Duration(milliseconds: 299));
    expect(
      tester
          .widgetList<Semantics>(find.byType(Semantics))
          .where((widget) => widget.properties.liveRegion == true)
          .map((widget) => widget.properties.label),
      isNot(contains('0 matching · 1 added')),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(
      tester
          .widgetList<Semantics>(find.byType(Semantics))
          .where((widget) => widget.properties.liveRegion == true)
          .map((widget) => widget.properties.label),
      contains('0 matching · 1 added'),
    );
  });

  testWidgets('selection captures metadata across inventory loss', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        availableMedia: [_media('chosen', title: 'Fresh title')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    tester
        .widget<ListTile>(find.byKey(const Key('studio-result-chosen')))
        .onTap!();
    await tester.pump();
    controller.fixtureActor.publishInventory(media: const []);
    await tester.enterText(find.byKey(const Key('studio-search')), 'reload');
    await tester.pump();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Captured');
    await _settleAirCheck(tester);
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    final item = (controller.saved!.source as ManualSource).items.single;
    expect(item.id, 'chosen');
    expect(item.title, 'Fresh title');
  });

  testWidgets(
    'rendered callbacks refresh inventory before selection and save across inventory changes',
    (tester) async {
      final selectionController = FixtureController(
        scenario: LineupScenario(
          availableMedia: [_media('candidate-a', title: 'Candidate A')],
        ),
      );
      addTearDown(selectionController.dispose);
      await tester.pumpWidget(
        _studio(selectionController, ChannelStudioMode.createCustom),
      );
      await tester.pumpAndSettle();
      final renderedSelection = tester
          .widget<ListTile>(find.byKey(const Key('studio-result-candidate-a')))
          .onTap!;

      selectionController
        ..fixtureActor.publishInventory(
          media: [_media('candidate-b', title: 'Candidate B')],
        )
        ..fixtureActor.replaceConnection(
          PlexConnection(
            uri: Uri.parse('https://replacement.invalid'),
            local: true,
            relay: false,
          ),
        )
        ..notifyListeners();
      renderedSelection();
      await tester.pump();

      expect(
        find.text('Channel programs · 0', findRichText: true),
        findsOneWidget,
      );
      expect(find.byKey(const Key('studio-result-candidate-a')), findsNothing);
      expect(
        find.byKey(const Key('studio-result-candidate-b')),
        findsOneWidget,
      );

      const retained = ChannelItem(
        id: 'retained',
        title: 'Retained snapshot',
        duration: Duration(minutes: 30),
      );
      final original = _channel(
        id: 'save-refresh',
        number: 47,
        name: 'Save refresh',
        source: const ManualSource([retained]),
      );
      final saveController = _RealSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [_media('retained', title: 'Stale projection')],
        ),
      );
      addTearDown(saveController.dispose);
      await tester.pumpWidget(
        _studio(
          saveController,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: const ValueKey('save-refresh-studio'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Save refresh changed',
      );
      await _settleAirCheck(tester);
      final renderedSave = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!;

      saveController
        ..fixtureActor.publishInventory(media: const [])
        ..fixtureActor.replaceConnection(
          PlexConnection(
            uri: Uri.parse('https://empty.invalid'),
            local: true,
            relay: false,
          ),
        )
        ..notifyListeners();
      renderedSave();
      await tester.pump();

      expect(saveController.channels.single.name, 'Save refresh');
      expect(
        find.text('Verify the schedule preview before saving.'),
        findsOneWidget,
      );

      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = saveController.channels.single;
      expect(saved.name, 'Save refresh changed');
      expect(
        (saved.source as ManualSource).items.single.toJson(),
        retained.toJson(),
      );
    },
  );

  testWidgets(
    'rendered Save waits for Air Check after content generation changes',
    (tester) async {
      final original = _channel(
        id: 'generation-save',
        number: 48,
        name: 'Generation save',
        source: ManualSource([_itemForHealth(1)]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [_media('program-1', title: 'First metadata')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Generation save changed',
      );
      await _settleAirCheck(tester);
      final renderedSave = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!;

      controller.fixtureActor.publishInventory(
        media: [
          _media(
            'program-1',
            title: 'Replacement metadata',
            duration: const Duration(minutes: 45),
          ),
        ],
      );
      controller.generation++;
      controller.notifyListeners();
      renderedSave();

      expect(controller.saved, isNull);
      await tester.pump();
      expect(
        find.text('Verify the schedule preview before saving.'),
        findsOneWidget,
      );
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = (controller.saved!.source as ManualSource).items.single;
      expect(saved.title, 'Replacement metadata');
      expect(saved.duration, const Duration(minutes: 45));
    },
  );

  testWidgets('duplicate IDs render once and save media-first metadata', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        availableMedia: [_media('shared', title: 'Library winner')],
        availablePlaylists: [
          PlexPlaylist(
            id: 'playlist',
            title: 'Playlist',
            items: [_media('shared', title: 'Playlist duplicate')],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studio-result-shared')), findsOneWidget);
    expect(find.text('Library winner'), findsOneWidget);
    expect(find.text('Playlist duplicate'), findsNothing);
    tester
        .widget<ListTile>(find.byKey(const Key('studio-result-shared')))
        .onTap!();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Winner');
    await _settleAirCheck(tester);
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    expect(
      (controller.saved!.source as ManualSource).items.single.title,
      'Library winner',
    );
  });

  testWidgets('Studio offers only the real public playable projection', (
    tester,
  ) async {
    final valid = PlexMediaItem(
      id: 'multipart',
      title: 'Multipart',
      type: 'movie',
      duration: const Duration(minutes: 2),
      parts: [
        PlexMediaPart(path: '/one'),
        PlexMediaPart(path: '/two', duration: const Duration(minutes: 1)),
      ],
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        availableMedia: [
          valid,
          _media('shared', title: 'Media winner'),
          const PlexMediaItem(
            id: 'no-parts',
            title: 'No parts',
            type: 'movie',
            duration: Duration(minutes: 1),
          ),
          PlexMediaItem(
            id: 'zero',
            title: 'Zero',
            type: 'movie',
            duration: Duration.zero,
            parts: [PlexMediaPart(path: '/zero')],
          ),
          PlexMediaItem(
            id: 'empty-path',
            title: 'Empty path',
            type: 'movie',
            duration: const Duration(minutes: 1),
            parts: [PlexMediaPart(path: '')],
          ),
          PlexMediaItem(
            id: 'hostile',
            title: 'Hostile',
            type: 'movie',
            duration: const Duration(minutes: 1),
            parts: [
              PlexMediaPart(path: '/safe'),
              PlexMediaPart(path: 'https://hostile.invalid/later'),
            ],
          ),
        ],
        availablePlaylists: [
          PlexPlaylist(
            id: 'playlist',
            title: 'Playlist',
            items: [_media('shared', title: 'Playlist duplicate')],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studio-result-multipart')), findsOneWidget);
    expect(
      controller.playableInventory.media.first.parts.first.duration,
      isNull,
    );
    expect(find.byKey(const Key('studio-result-shared')), findsOneWidget);
    expect(find.text('Media winner'), findsOneWidget);
    for (final id in ['no-parts', 'zero', 'empty-path', 'hostile']) {
      expect(find.byKey(Key('studio-result-$id')), findsNothing);
    }

    controller.fixtureActor.replaceConnection(null);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.textContaining('No usable programming'), findsOneWidget);
  });

  testWidgets('unavailable manual records persist but do not schedule', (
    tester,
  ) async {
    final original = _channel(
      id: 'retained-order',
      number: 22,
      name: 'Retained order',
      source: const ManualSource([
        ChannelItem(
          id: 'missing',
          title: 'Missing',
          duration: Duration(minutes: 30),
        ),
        ChannelItem(
          id: 'available',
          title: 'Old title',
          duration: Duration(minutes: 30),
        ),
      ]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [_media('available', title: 'Fresh title')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Retained');
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final source = controller.saved!.source as ManualSource;
    expect(source.items.map((item) => item.id), ['missing', 'available']);
    expect(source.items.last.title, 'Fresh title');
    expect(
      resolveContent(source, controller.availableMedia).map((item) => item.id),
      ['available'],
    );
  });

  testWidgets(
    'repeated persisted manual IDs keep occurrence focus and snapshots',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 480);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final studioKey = GlobalKey<ChannelStudioViewState>();
      const first = ChannelItem(
        id: 'repeat',
        title: 'First snapshot',
        duration: Duration(minutes: 20),
        summary: 'first metadata',
      );
      const second = ChannelItem(
        id: 'repeat',
        title: 'Second snapshot',
        duration: Duration(minutes: 30),
        summary: 'second metadata',
      );
      const third = ChannelItem(
        id: 'repeat',
        title: 'Third snapshot',
        duration: Duration(minutes: 40),
        summary: 'third metadata',
      );
      final original = _channel(
        id: 'repeated-manual',
        number: 24,
        name: 'Repeated manual',
        source: const ManualSource([first, second, third]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(channels: [original]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: studioKey,
        ),
      );
      await tester.pumpAndSettle();

      final firstRow = find.byKey(const Key('studio-rundown-repeat'));
      final secondRow = find.ancestor(
        of: find.text('Second snapshot'),
        matching: find.byType(ListTile),
      );
      final thirdRow = find.ancestor(
        of: find.text('Third snapshot'),
        matching: find.byType(ListTile),
      );
      expect(firstRow, findsOneWidget);
      expect(secondRow, findsOneWidget);
      expect(thirdRow, findsOneWidget);
      expect(
        tester
            .widget<CallbackShortcuts>(
              find
                  .ancestor(
                    of: secondRow,
                    matching: find.byType(CallbackShortcuts),
                  )
                  .first,
            )
            .key,
        isNot(
          tester
              .widget<CallbackShortcuts>(
                find
                    .ancestor(
                      of: thirdRow,
                      matching: find.byType(CallbackShortcuts),
                    )
                    .first,
              )
              .key,
        ),
      );
      final firstFocus = tester
          .widget<Focus>(
            find.ancestor(of: firstRow, matching: find.byType(Focus)).first,
          )
          .focusNode!;
      final thirdFocus = tester
          .widget<Focus>(
            find.ancestor(of: thirdRow, matching: find.byType(Focus)).first,
          )
          .focusNode!;
      expect(identical(firstFocus, thirdFocus), isFalse);

      await tester.enterText(
        find.byKey(const Key('studio-rundown-search')),
        'Third snapshot',
      );
      await tester.pump();
      expect(find.text('First snapshot'), findsNothing);
      expect(find.text('Second snapshot'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('studio-rundown')),
          matching: find.text('Third snapshot'),
        ),
        findsOneWidget,
      );
      expect(find.byType(ReorderableDragStartListener), findsNothing);
      expect(find.byTooltip('Drag Third snapshot to reorder'), findsNothing);
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip(
                'Move Third snapshot earlier in channel Repeated manual',
              ),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed!();
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('studio-rundown')),
          matching: find.text('Third snapshot'),
        ),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Move Third snapshot later in channel Repeated manual'),
        findsOneWidget,
      );
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip(
                'Move Third snapshot later in channel Repeated manual',
              ),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed!();
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('studio-rundown')),
          matching: find.text('Third snapshot'),
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('studio-rundown-search')),
        '',
      );
      await tester.pump();
      expect(find.byType(ReorderableDragStartListener), findsNWidgets(3));
      expect(find.byTooltip('Drag Third snapshot to reorder'), findsOneWidget);
      tester
          .widget<TextButton>(
            find.descendant(
              of: thirdRow,
              matching: find.widgetWithText(TextButton, 'Move to…'),
            ),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('move-program-search')), findsOneWidget);
      expect(find.textContaining('position 1'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      thirdFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(thirdFocus));
      expect(studioKey.currentState!.dirty, isTrue);
      expect(
        tester.getTopLeft(thirdRow).dy,
        lessThan(tester.getTopLeft(secondRow).dy),
      );

      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.descendant(
                of: secondRow,
                matching: find.byTooltip('Remove from channel'),
              ),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed!();
      await tester.pump();
      expect(secondRow, findsNothing);
      expect(firstRow, findsOneWidget);
      expect(thirdRow, findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(thirdFocus));

      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Repeated manual saved',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Save changes'));
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final saved = controller.saved!;
      final savedItems = (saved.source as ManualSource).items;
      expect(savedItems.map((item) => item.toJson()), [
        first.toJson(),
        third.toJson(),
      ]);

      controller
        ..fixtureActor.replaceChannels([saved])
        ..saved = null;
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: saved),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Repeated manual reloaded',
      );
      await tester.pump();
      await _settleAirCheck(tester);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        (controller.saved!.source as ManualSource).items.map(
          (item) => item.toJson(),
        ),
        [first.toJson(), third.toJson()],
      );
      // Reset the editor with all three original occurrences for filtered removal.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: studioKey,
        ),
      );
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('studio-rundown-search'));
      await tester.enterText(search, 'ir');
      await tester.pump();
      FocusNode rowFocus(Finder row) => tester
          .widget<Focus>(
            find.ancestor(of: row, matching: find.byType(Focus)).first,
          )
          .focusNode!;
      rowFocus(firstRow).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(rowFocus(thirdRow)));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      await tester.enterText(search, '');
      await tester.pump();
      expect(
        tester.getTopLeft(thirdRow).dy,
        greaterThan(tester.getTopLeft(secondRow).dy),
      );
      await tester.enterText(search, 'ir');
      await tester.pump();
      rowFocus(thirdRow).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    },
  );

  testWidgets(
    'identical unavailable occurrences expose distinct labels and actions',
    (tester) async {
      const item = ChannelItem(
        id: 'same-id',
        title: 'Same title',
        duration: Duration(minutes: 30),
      );
      final original = _channel(
        id: 'same-occurrences',
        number: 25,
        name: 'Same occurrences',
        source: const ManualSource([item, item]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(channels: [original]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();
      if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
        await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
        await tester.pump();
      }

      final rows = find.descendant(
        of: find.byKey(const Key('studio-rundown')),
        matching: find.byType(ListTile),
      );
      expect(rows, findsNWidgets(2));
      final firstRow = rows.at(0);
      final secondRow = rows.at(1);
      expect(
        tester
            .widget<Semantics>(
              find
                  .ancestor(of: firstRow, matching: find.byType(Semantics))
                  .first,
            )
            .properties
            .label,
        'Same title, item 1 of 2, unavailable — retained until removed',
      );
      expect(
        tester
            .widget<Semantics>(
              find
                  .ancestor(of: secondRow, matching: find.byType(Semantics))
                  .first,
            )
            .properties
            .label,
        'Same title, item 2 of 2, unavailable — retained until removed',
      );
      expect(
        find.text('Unavailable — retained until removed'),
        findsNWidgets(2),
      );
      expect(find.textContaining('1 of 2 · 30m'), findsOneWidget);
      expect(find.textContaining('2 of 2 · 30m'), findsOneWidget);
      expect(find.byKey(const Key('studio-rundown-search')), findsOneWidget);
      expect(
        find.byTooltip(
          'Move Same title, item 1 of 2 later in channel Same occurrences',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: secondRow,
          matching: find.byTooltip('Remove from channel'),
        ),
        findsOneWidget,
      );

      final secondKey = tester
          .widget<CallbackShortcuts>(
            find
                .ancestor(
                  of: secondRow,
                  matching: find.byType(CallbackShortcuts),
                )
                .first,
          )
          .key!;
      final secondFocus = tester
          .widget<Focus>(
            find.ancestor(of: secondRow, matching: find.byType(Focus)).first,
          )
          .focusNode!;
      secondFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      final movedSecond = find.byKey(secondKey);
      expect(FocusManager.instance.primaryFocus, same(secondFocus));
      expect(
        secondFocus.debugLabel,
        'Selected program Same title, item 1 of 2',
      );
      expect(
        tester.getTopLeft(movedSecond).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const Key('studio-rundown-same-id'))).dy,
        ),
      );

      tester
          .widget<IconButton>(
            find.descendant(
              of: movedSecond,
              matching: find.ancestor(
                of: find.byTooltip(
                  'Move Same title, item 1 of 2 later in channel Same occurrences',
                ),
                matching: find.byType(IconButton),
              ),
            ),
          )
          .onPressed!();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(secondFocus));
      expect(
        tester.getTopLeft(movedSecond).dy,
        greaterThan(
          tester.getTopLeft(find.byKey(const Key('studio-rundown-same-id'))).dy,
        ),
      );
    },
  );

  for (final isTv in [false, true]) {
    final register = isTv ? _studioTvTest : testWidgets;
    register('pending manual save blocks keyboard rundown edits (TV: $isTv)', (
      tester,
    ) async {
      final a = _media('a', title: 'Program A');
      final b = _media('b', title: 'Program B');
      final c = _media('c', title: 'Program C');
      final original = _channel(
        id: 'pending-manual',
        number: 26,
        name: 'Pending manual',
        source: ManualSource([channelItemFor(a)]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [a, b, c],
        ),
      )..saveGate = Completer<void>();
      addTearDown(controller.dispose);
      final studioKey = GlobalKey<ChannelStudioViewState>();
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: studioKey,
          profile: isTv ? tvProfile : desktopProfile,
        ),
      );
      await _settleAirCheck(tester);
      final browse = find.textContaining('Browse library');
      await tester.ensureVisible(browse);
      await tester.tap(browse);
      await tester.pumpAndSettle();
      final rowB = find.byKey(const Key('studio-result-b'));
      await tester.ensureVisible(rowB);
      await tester.tap(rowB);
      await _settleAirCheck(tester);
      final undo = find.widgetWithText(TextButton, 'Undo last addition');
      await tester.ensureVisible(undo);
      Focus.of(tester.element(find.text('Undo last addition'))).requestFocus();
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('Undo last addition')))
            .hasPrimaryFocus,
        isTrue,
      );
      final save = find.text('Save changes');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      expect(studioKey.currentState!.saving, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(undo, findsOneWidget, reason: 'Space must leave B in the rundown');
      expect(tester.widget<TextButton>(undo).onPressed, isNull);
      final rowC = find.byKey(const Key('studio-result-c'));
      expect(tester.widget<ListTile>(rowC).onTap, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      controller.saveGate!.complete();
      await tester.pumpAndSettle();
      expect(studioKey.currentState!.dirty, isFalse);
      expect(
        (controller.saved!.source as ManualSource).items.map((item) => item.id),
        ['a', 'b'],
      );
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Back to Channels',
      );
      if (isTv) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final name = find.byKey(const Key('studio-name'));
        expect(_studioFieldNavigation(tester, name).hasPrimaryFocus, isTrue);
      }
      final rundown = find.textContaining('Channel programs');
      await tester.ensureVisible(rundown);
      await tester.tap(rundown);
      await tester.pumpAndSettle();
      final rowA = find.byKey(const Key('studio-rundown-a'));
      final savedRowB = find.byKey(const Key('studio-rundown-b'));
      expect(
        tester.getTopLeft(rowA).dy,
        lessThan(tester.getTopLeft(savedRowB).dy),
      );
    });
  }

  for (final guard in ['Browse controls', 'Move to entry', 'Move to return']) {
    testWidgets('pending manual save pins $guard', (tester) async {
      final a = _media('a', title: 'Program A');
      final b = _media('b', title: 'Program B');
      final c = _media('c', title: 'Program C');
      final original = _channel(
        id: 'pending-manual',
        number: 26,
        name: 'Pending manual',
        source: ManualSource([channelItemFor(a), channelItemFor(b)]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [a, b, c],
        ),
      )..saveGate = Completer<void>();
      addTearDown(controller.dispose);
      final studioKey = GlobalKey<ChannelStudioViewState>();
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          studioKey: studioKey,
        ),
      );
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Updated channel',
      );
      await _settleAirCheck(tester);
      final save = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!;

      final rowA = find.byKey(const Key('studio-rundown-a'));
      final rowB = find.byKey(const Key('studio-rundown-b'));
      if (guard == 'Browse controls') {
        await _selectStudioStage(tester, 'studio-manual-browse-stage');
        final select = find.widgetWithText(OutlinedButton, 'Select');
        final startSelecting = tester.widget<OutlinedButton>(select).onPressed!;
        final rowC = find.byKey(const Key('studio-result-c'));
        final checkbox = find.descendant(
          of: rowC,
          matching: find.byType(Checkbox),
        );
        startSelecting();
        await tester.pump();
        final selectC = tester.widget<Checkbox>(checkbox).onChanged!;
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
            .onPressed!();
        await tester.pump();

        save();
        await tester.pump();
        expect(studioKey.currentState!.saving, isTrue);
        expect(tester.widget<OutlinedButton>(select).onPressed, isNull);
        final add = find.descendant(
          of: rowC,
          matching: find.widgetWithText(OutlinedButton, 'Add'),
        );
        expect(tester.widget<OutlinedButton>(add).onPressed, isNull);

        // Pending selection normally prevents Save. Replay callbacks from
        // before Save to exercise the controls in the busy selecting state.
        startSelecting();
        await tester.pump();
        expect(tester.widget<Checkbox>(checkbox).onChanged, isNull);
        expect(tester.widget<ListTile>(rowC).onTap, isNull);
        selectC(true);
        await tester.pump();
        final addSelected = find.widgetWithText(
          FilledButton,
          'Add selected (1)',
        );
        expect(tester.widget<FilledButton>(addSelected).onPressed, isNull);
      } else {
        final move = tester
            .widget<TextButton>(
              find.descendant(
                of: rowA,
                matching: find.widgetWithText(TextButton, 'Move to…'),
              ),
            )
            .onPressed!;
        final dialog = find.byKey(const Key('move-program-search'));
        if (guard == 'Move to entry') {
          save();
          await tester.pump();
          expect(studioKey.currentState!.saving, isTrue);
          move();
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
        } else {
          move();
          await tester.pumpAndSettle();
          expect(dialog, findsOneWidget);
          await tester.tap(find.text('After'));
          await tester.pump();
          save();
          await tester.pump();
          expect(studioKey.currentState!.saving, isTrue);
          await tester.tap(find.widgetWithText(FilledButton, 'Move'));
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
        }
        expect(
          tester.getTopLeft(rowA).dy,
          lessThan(tester.getTopLeft(rowB).dy),
        );
      }
      controller.saveGate!.complete();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('successful save refreshes every retained occurrence snapshot', (
    tester,
  ) async {
    const stored = ChannelItem(
      id: 'repeat-refresh',
      title: 'Stored title',
      duration: Duration(minutes: 20),
    );
    final original = _channel(
      id: 'refresh-occurrences',
      number: 26,
      name: 'Refresh occurrences',
      source: const ManualSource([stored, stored]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [
          _media(
            'repeat-refresh',
            title: 'Fresh title',
            duration: const Duration(minutes: 45),
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
    }
    final oldRows = find.descendant(
      of: find.byKey(const Key('studio-rundown')),
      matching: find.byType(ListTile),
    );
    final occurrenceFocus = tester
        .widget<Focus>(
          find.ancestor(of: oldRows.at(1), matching: find.byType(Focus)).first,
        )
        .focusNode!;

    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Refresh occurrences saved',
    );
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
    }
    expect(
      (controller.saved!.source as ManualSource).items.map(
        (item) => item.title,
      ),
      ['Fresh title', 'Fresh title'],
    );

    controller.fixtureActor.publishInventory(media: []);
    controller.generation++;
    controller.saved = null;
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Refresh occurrences saved again',
    );
    await tester.pump();
    await _settleAirCheck(tester);
    final newRows = find.descendant(
      of: find.byKey(const Key('studio-rundown')),
      matching: find.byType(ListTile),
    );
    expect(
      tester
          .widget<Focus>(
            find
                .ancestor(of: newRows.at(1), matching: find.byType(Focus))
                .first,
          )
          .focusNode,
      same(occurrenceFocus),
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
    }
    final savedAgain = (controller.saved!.source as ManualSource).items;
    expect(savedAgain.map((item) => item.title), [
      'Fresh title',
      'Fresh title',
    ]);
    expect(savedAgain.map((item) => item.duration), [
      const Duration(minutes: 45),
      const Duration(minutes: 45),
    ]);
  });

  testWidgets('conflict reload retires repeated occurrence focus ownership', (
    tester,
  ) async {
    const oldItem = ChannelItem(
      id: 'reload-repeat',
      title: 'Old repeated title',
      duration: Duration(minutes: 30),
    );
    const newItem = ChannelItem(
      id: 'reload-repeat',
      title: 'Reloaded repeated title',
      duration: Duration(minutes: 40),
    );
    final original = _channel(
      id: 'reload-occurrences',
      number: 27,
      name: 'Reload occurrences',
      source: const ManualSource([oldItem, oldItem]),
    );
    final external = _channel(
      id: original.id,
      number: original.number,
      name: 'External occurrences',
      source: const ManualSource([newItem, newItem]),
    );
    final controller = _ExpectedBaseController(
      scenario: LineupScenario(channels: [original]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();
    if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
    }
    final oldRows = find.descendant(
      of: find.byKey(const Key('studio-rundown')),
      matching: find.byType(ListTile),
    );
    final oldFirst = tester
        .widget<Focus>(
          find.ancestor(of: oldRows.at(0), matching: find.byType(Focus)).first,
        )
        .focusNode!;
    final oldSecond = tester
        .widget<Focus>(
          find.ancestor(of: oldRows.at(1), matching: find.byType(Focus)).first,
        )
        .focusNode!;

    controller.fixtureActor.replaceChannels([external]);
    await tester.enterText(find.byKey(const Key('studio-name')), 'My conflict');
    await _settleAirCheck(tester);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
    }
    await tester.ensureVisible(find.text('Use saved version…'));
    await tester.tap(find.text('Use saved version…'));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('studio-rundown')).evaluate().isNotEmpty) {
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
    }
    await tester.tap(find.text('Use saved version'));
    await tester.pump();
    expect(() => oldFirst.addListener(() {}), throwsFlutterError);
    expect(() => oldSecond.addListener(() {}), throwsFlutterError);

    final newRows = find.descendant(
      of: find.byKey(const Key('studio-rundown')),
      matching: find.byType(ListTile),
    );
    expect(newRows, findsNWidgets(2));
    final newFirst = tester
        .widget<Focus>(
          find.ancestor(of: newRows.at(0), matching: find.byType(Focus)).first,
        )
        .focusNode!;
    final newSecond = tester
        .widget<Focus>(
          find.ancestor(of: newRows.at(1), matching: find.byType(Focus)).first,
        )
        .focusNode!;
    expect(identical(newFirst, newSecond), isFalse);
    newFirst.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(newFirst));
    newSecond.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(newSecond));
  });

  for (final (name, mode) in [
    ('New', ChannelStudioMode.createCustom),
    ('Duplicate', ChannelStudioMode.duplicateCustom),
    ('Save as new', ChannelStudioMode.editCustom),
  ]) {
    testWidgets('$name saves the exact verified Air Check program boundaries', (
      tester,
    ) async {
      final previewTime = DateTime.utc(2026, 11, 15, 16);
      final saveTime = previewTime.add(const Duration(seconds: 7));
      const source = LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
      );
      final original = _channel(
        id: 'original',
        number: 3,
        name: 'Original',
        source: source,
      ).copyWith(anchor: previewTime.subtract(const Duration(minutes: 6)));
      final controller = _RealSaveController(
        scheduleClock: () => saveTime,
        scenario: LineupScenario(
          stage: SetupStage.ready,
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media('movie-a', libraryId: 'movies'),
            _media('movie-b', libraryId: 'movies'),
          ],
          channels: mode == ChannelStudioMode.createCustom ? [] : [original],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          mode,
          channel: mode == ChannelStudioMode.createCustom ? null : original,
          clock: () => previewTime,
        ),
      );
      await _settleAirCheck(tester);
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        '$name station',
      );
      await tester.pump();
      if (mode == ChannelStudioMode.editCustom) {
        controller.fixtureActor.replaceChannels(const []);
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save changes'),
            )
            .onPressed!();
        await tester.pumpAndSettle();
        final recovery = find.text('Save as new custom channel');
        await tester.ensureVisible(recovery);
        await tester.tap(recovery);
        await _settleAirCheck(tester);
      }

      AirCheckVerification verification() => tester
          .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
          .verification;
      final save = find.widgetWithText(
        FilledButton,
        mode == ChannelStudioMode.editCustom ? 'Save changes' : 'Save channel',
      );
      if (mode == ChannelStudioMode.createCustom) {
        final oldRevision = verification().result.revisionKey;
        // Publish new inventory after the click but before the queued save
        // enters its persistence operation.
        tester.widget<FilledButton>(save).onPressed!();
        controller.fixtureActor.publishInventory(
          media: [
            _media(
              'movie-c',
              libraryId: 'movies',
              duration: const Duration(minutes: 18),
            ),
            _media('movie-d', libraryId: 'movies'),
          ],
        );
        await tester.pump();
        await _settleAirCheck(tester);
        expect(controller.channels, isEmpty);
        expect(controller.fixtureStore.savedStates, isEmpty);
        expect(verification().result.revisionKey, isNot(oldRevision));
        expect(
          find.text(
            'The schedule changed. Wait for the preview to verify it again.',
          ),
          findsOneWidget,
        );
      }

      final preview = verification().result.preview!;
      expect(
        preview.channel.anchor,
        _staggeredPreviewAnchor(preview.channel, controller, previewTime),
      );
      final before = programAt(
        previewTime,
        preview.channel.anchor,
        preview.schedule,
      );
      expect(
        before.item.id,
        mode == ChannelStudioMode.createCustom
            ? isIn(['movie-c', 'movie-d'])
            : isIn(['movie-a', 'movie-b']),
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      final saved = controller.channels.singleWhere(
        (channel) => channel.id == preview.channel.id,
      );
      final actual = programAt(
        previewTime,
        saved.anchor,
        await controller.loadScheduleFor(saved),
      );
      expect(saved.anchor, preview.channel.anchor);
      expect(actual.item.id, before.item.id);
      expect(actual.start, before.start);
      expect(actual.end, before.end);
      expect(controller.fixtureStore.savedStates, isNotEmpty);
    });
  }

  testWidgets('new preview anchor and seed persist exactly through reload', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 8, 27, 13, 45);
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [_media('movie', libraryId: 'movies')],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom, clock: () => now),
    );
    await tester.pumpAndSettle();
    final previewed = controller.loaded!;
    await tester.enterText(find.byKey(const Key('studio-name')), 'Persisted');
    await tester.pump();
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    final first = controller.saved!;
    expect(first.anchor, previewed.anchor);
    expect(first.shuffleSeed, previewed.shuffleSeed);
    expect(first.anchor, _staggeredPreviewAnchor(first, controller, now));

    controller
      ..fixtureActor.replaceChannels([first])
      ..saved = null;
    await tester.pumpWidget(
      _studio(
        controller,
        ChannelStudioMode.editCustom,
        channel: first,
        clock: () => now.add(const Duration(days: 10)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Reloaded');
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(controller.saved!.anchor, first.anchor);
    expect(controller.saved!.shuffleSeed, first.shuffleSeed);
  });

  testWidgets(
    'new schedule identity starts when its source first becomes valid',
    (tester) async {
      var now = DateTime.utc(2026, 8, 27, 9);
      final validAt = now.add(const Duration(hours: 4));
      final controller = _RecordingSaveController(
        scenario: LineupScenario(availableMedia: [_media('movie')]),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom, clock: () => now),
      );
      await tester.pumpAndSettle();
      expect(controller.loaded, isNull);

      now = validAt;
      await tester.ensureVisible(find.byKey(const Key('studio-result-movie')));
      await tester.tap(find.byKey(const Key('studio-result-movie')));
      await _settleAirCheck(tester);
      final previewed = controller.loaded!;
      expect(
        previewed.anchor,
        _staggeredPreviewAnchor(previewed, controller, validAt),
      );
      expect(previewed.shuffleSeed, stableChannelSeed(previewed.id));
      expect(previewed.shuffleSeed, isNot(0));

      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Valid later',
      );
      await tester.pump();
      await tester.tap(find.text('Save channel'));
      await tester.pumpAndSettle();
      final saved = controller.saved!;
      expect(saved.anchor, previewed.anchor);
      expect(saved.shuffleSeed, previewed.shuffleSeed);

      controller
        ..fixtureActor.replaceChannels([saved])
        ..saved = null;
      now = validAt.add(const Duration(days: 3));
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: saved,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('studio-name')), 'Reloaded');
      await tester.pump();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(controller.saved!.anchor, previewed.anchor);
      expect(controller.saved!.shuffleSeed, saved.shuffleSeed);
    },
  );

  testWidgets('stale valid Air Check cannot commit a changed draft identity', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 8, 27, 14);
    final controller = _ControlledStudioController(
      scenario: LineupScenario(
        availableMedia: [_media('first'), _media('second')],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom, clock: () => now),
    );
    await tester.pumpAndSettle();
    tester
        .widget<ListTile>(find.byKey(const Key('studio-result-first')))
        .onTap!();
    await tester.pump();
    await tester.pump(channelAirCheckDebounce);
    expect(controller.pending, hasLength(1));
    final firstRequest = controller.pending.single.channel;
    final addSecond = tester
        .widget<ListTile>(find.byKey(const Key('studio-result-second')))
        .onTap!;

    addSecond();
    await tester.runAsync(() async {
      controller.completeNext();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('studio-name')),
      'Current valid',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save channel'),
          )
          .onPressed,
      isNull,
    );
    await tester.pump(channelAirCheckDebounce);

    expect(controller.pending, hasLength(1));
    final currentRequest = controller.pending.single.channel;
    expect((firstRequest.source as ManualSource).items.map((item) => item.id), [
      'first',
    ]);
    expect(
      (currentRequest.source as ManualSource).items.map((item) => item.id),
      ['first', 'second'],
    );
    await tester.runAsync(() async {
      controller.completeNext();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();

    expect(controller.saved!.anchor, currentRequest.anchor);
    expect(controller.saved!.shuffleSeed, currentRequest.shuffleSeed);
  });

  testWidgets(
    'stale retained-off-air Air Check cannot commit a changed draft identity',
    (tester) async {
      final now = DateTime.utc(2026, 8, 27, 15);
      final controller = _ControlledStudioController(
        scenario: LineupScenario(
          availableMedia: [_media('first'), _media('second')],
        ),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom, clock: () => now),
      );
      await tester.pumpAndSettle();
      tester
          .widget<ListTile>(find.byKey(const Key('studio-result-first')))
          .onTap!();
      await tester.pump();
      await tester.pump(channelAirCheckDebounce);
      expect(controller.pending, hasLength(1));
      final addSecond = tester
          .widget<ListTile>(find.byKey(const Key('studio-result-second')))
          .onTap!;

      addSecond();
      await tester.runAsync(() async {
        controller.completeNext(noContent: true);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Current after retained',
      );
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save channel'),
            )
            .onPressed,
        isNull,
      );
      await tester.pump(channelAirCheckDebounce);

      expect(controller.pending, hasLength(1));
      final currentRequest = controller.pending.single.channel;
      await tester.runAsync(() async {
        controller.completeNext();
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Save channel'));
      await tester.pumpAndSettle();

      expect(controller.saved!.anchor, currentRequest.anchor);
      expect(controller.saved!.shuffleSeed, currentRequest.shuffleSeed);
    },
  );

  testWidgets(
    'large selected rundown snapshots playable inventory once per build',
    (tester) async {
      final retained = List.generate(
        1200,
        (index) => ChannelItem(
          id: 'selected-$index',
          title: 'Selected $index',
          duration: const Duration(minutes: 30),
        ),
      );
      final original = _channel(
        id: 'large-rundown',
        number: 25,
        name: 'Large rundown',
        source: ManualSource(retained),
      );
      final controller = _CountingInventoryController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: List.generate(
            1199,
            (index) => _media('selected-${index + 1}'),
          ),
        ),
      );
      addTearDown(controller.dispose);
      controller.playableInventoryReads = 0;

      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Channel programs · 1200', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Unavailable — retained until removed'), findsOneWidget);
      expect(controller.playableInventoryReads, lessThanOrEqualTo(4));

      final readsBeforeSearch = controller.playableInventoryReads;
      await _selectStudioStage(tester, 'studio-manual-browse-stage');
      await tester.enterText(find.byKey(const Key('studio-search')), '1198');
      await tester.pump();
      expect(
        controller.playableInventoryReads - readsBeforeSearch,
        lessThanOrEqualTo(2),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        controller.playableInventoryReads - readsBeforeSearch,
        lessThanOrEqualTo(3),
      );

      await _selectStudioStage(tester, 'studio-manual-rundown-stage');
      await tester.ensureVisible(find.byKey(const Key('studio-rundown')));
      await tester.pump();
      final readsBeforeScrolling = controller.playableInventoryReads;
      final rundownScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('studio-rundown')),
          matching: find.byType(Scrollable),
        ),
      );
      final maximum = rundownScrollable.position.maxScrollExtent;
      for (final fraction in [0.2, 0.4, 0.6, 0.8, 1.0]) {
        rundownScrollable.position.jumpTo(maximum * fraction);
        await tester.pump();
      }
      expect(controller.playableInventoryReads, readsBeforeScrolling);
    },
  );

  testWidgets('Channels schedule health remains lazy for 1000 rows', (
    tester,
  ) async {
    final controller = _HealthController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (var index = 1; index <= 1000; index++)
            _channel(
              id: 'health-$index',
              number: index,
              name: 'Health $index',
              source: ManualSource([_itemForHealth(index)]),
            ),
        ],
      ),
    );
    final fixture = UiFixture(controller: controller);
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.pumpAndSettle();

    expect(controller.requests, greaterThan(0));
    expect(controller.requests, lessThanOrEqualTo(32));
    expect(find.byKey(const ValueKey('channel-row-health-1000')), findsNothing);
  });

  testWidgets('Channels health rebuilds do not serialize channel recipes', (
    tester,
  ) async {
    final channel = _CountingHealthChannel();
    final controller = _HealthController(
      scenario: LineupScenario(stage: SetupStage.ready, channels: [channel]),
    );
    final observed = controller.channels.single as _CountingHealthChannel;
    expect(identical(observed, channel), isFalse);
    final mutableInput = (channel.source as ManualSource).items;
    final publishedItems = (observed.source as ManualSource).items;
    mutableInput.clear();
    expect(publishedItems, hasLength(1));
    expect(publishedItems.clear, throwsUnsupportedError);
    final fixture = UiFixture(controller: controller);
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.pumpAndSettle();

    observed.serializations = 0;
    controller.notifyListeners();
    await tester.pump();

    expect(observed.serializations, 0);
  });

  testWidgets('Channels health follows stable channel revisions', (
    tester,
  ) async {
    final original = _channel(
      id: 'stable-health',
      number: 1,
      name: 'Stable Health',
      source: ManualSource([_itemForHealth(1)]),
    );
    final controller = _HealthController(
      scenario: LineupScenario(stage: SetupStage.ready, channels: [original]),
    );
    final fixture = UiFixture(controller: controller);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.pumpAndSettle();
    final initialRequests = controller.requests;

    final equivalent = _channel(
      id: 'stable-health',
      number: 1,
      name: 'Stable Health',
      source: ManualSource([_itemForHealth(1)]),
    );
    await controller.saveChannel(equivalent, expectedBase: original);
    await tester.pumpAndSettle();
    expect(controller.requests, initialRequests);

    final changed = _channel(
      id: 'stable-health',
      number: 1,
      name: 'Stable Health',
      source: ManualSource([_itemForHealth(2)]),
    );
    await controller.saveChannel(changed, expectedBase: equivalent);
    await tester.pumpAndSettle();
    expect(controller.requests, initialRequests + 1);
  });

  testWidgets('large Channels viewport reaches a quiescent bounded cache', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 5000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = _ControlledHealthController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (var index = 1; index <= 1000; index++)
            _channel(
              id: 'viewport-$index',
              number: index,
              name: 'Viewport $index',
              source: ManualSource([_itemForHealth(index)]),
            ),
        ],
      ),
    );
    final fixture = UiFixture(controller: controller);
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    controller.completePending();
    await tester.pump();
    controller.resetMeasurements();
    await openDestination(tester, 'Channels');
    await tester.pump();

    var stablePasses = 0;
    var previousRequests = -1;
    for (var pass = 0; pass < 100 && stablePasses < 2; pass++) {
      controller.completePending();
      await tester.pump();
      if (controller.pending.isEmpty &&
          controller.requests == previousRequests) {
        stablePasses++;
      } else {
        stablePasses = 0;
      }
      previousRequests = controller.requests;
    }
    expect(controller.requests, greaterThan(32));
    expect(controller.requests, lessThan(1000));
    expect(controller.pending, isEmpty);
    expect(controller.maximumActive, lessThanOrEqualTo(2));

    final settledRequests = controller.requests;
    await tester.pump();
    await tester.pump();
    expect(controller.requests, settledRequests);
    expect(
      find.byKey(const ValueKey('channel-row-viewport-40')),
      findsOneWidget,
    );
  });

  testWidgets('Channels health releases slots after synchronous load failure', (
    tester,
  ) async {
    final controller = _ControlledHealthController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (var index = 1; index <= 2; index++)
            _channel(
              id: 'controlled-$index',
              number: index,
              name: 'Controlled $index',
              source: ManualSource([_itemForHealth(index)]),
            ),
        ],
      ),
    );
    final fixture = UiFixture(controller: controller);
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    controller.completePending();
    await tester.pump();
    controller.resetMeasurements();
    controller.failSynchronously = true;
    await openDestination(tester, 'Channels');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.requests, 2);
    expect(controller.pending, isEmpty);
    expect(
      find.textContaining('Schedule issue — open this channel to recover'),
      findsNWidgets(2),
    );

    controller.failSynchronously = false;
    controller.generation++;
    controller.notifyListeners();
    await tester.pump();
    expect(controller.pending, hasLength(2));
    expect(controller.maximumActive, lessThanOrEqualTo(2));
    controller.completePending();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Schedule issue'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Channels health supersedes stale work and recovers issues', (
    tester,
  ) async {
    final controller = _ControlledHealthController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (var index = 1; index <= 2; index++)
            _channel(
              id: 'controlled-$index',
              number: index,
              name: 'Controlled $index',
              source: ManualSource([_itemForHealth(index)]),
            ),
        ],
      ),
    );
    final fixture = UiFixture(controller: controller);
    addTearDown(controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    controller.completePending();
    await tester.pump();
    controller.resetMeasurements();
    await openDestination(tester, 'Channels');
    await tester.pump();
    expect(controller.pending, hasLength(2));
    expect(controller.maximumActive, lessThanOrEqualTo(2));

    final original = controller.channels[0];
    await controller.saveChannel(
      Channel.fromJson({...original.toJson(), 'name': 'Controlled 1 latest'}),
      expectedBase: original,
    );
    await tester.pump();
    expect(
      controller.pending.where((call) => call.channel.id == 'controlled-1'),
      hasLength(1),
    );
    controller.complete('controlled-1', error: StateError('stale failure'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(
      controller.pending
          .singleWhere((call) => call.channel.id == 'controlled-1')
          .channel
          .name,
      'Controlled 1 latest',
    );
    expect(find.textContaining('Schedule issue'), findsNothing);

    controller.complete('controlled-2');
    controller.complete('controlled-1');
    await tester.pump();
    controller.fixtureActor.replaceChannels([
      ...controller.channels,
      for (var index = 3; index <= 4; index++)
        _channel(
          id: 'controlled-$index',
          number: index,
          name: 'Controlled $index',
          source: ManualSource([_itemForHealth(index)]),
        ),
    ]);
    controller.generation++;
    controller.notifyListeners();
    await tester.pump();
    expect(controller.pending, hasLength(2));

    var current = controller.channels[3];
    await controller.saveChannel(
      Channel.fromJson({...current.toJson(), 'name': 'Controlled 4 middle'}),
      expectedBase: current,
    );
    await tester.pump();
    current = controller.channels[3];
    await controller.saveChannel(
      Channel.fromJson({...current.toJson(), 'name': 'Controlled 4 latest'}),
      expectedBase: current,
    );
    await tester.pump();
    controller.complete('controlled-1');
    await tester.pump();
    await tester.pump();
    controller.complete('controlled-2');
    await tester.pump();
    await tester.pump();
    expect(
      controller.pending
          .singleWhere((call) => call.channel.id == 'controlled-4')
          .channel
          .name,
      'Controlled 4 latest',
    );
    controller.complete('controlled-4', error: StateError('health failure'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('channel-row-controlled-4')),
      180,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('channels-directory')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pump();
    expect(
      find.textContaining('Schedule issue — open this channel to recover'),
      findsOneWidget,
    );

    controller.generation++;
    controller.notifyListeners();
    await tester.pump();
    for (var pass = 0; pass < 6 && controller.pending.isNotEmpty; pass++) {
      controller.completePending();
      await tester.pump();
    }
    expect(controller.pending, isEmpty);
    expect(find.textContaining('Schedule issue'), findsNothing);
    expect(controller.maximumActive, lessThanOrEqualTo(2));
  });

  testWidgets('generic unavailable worker failure keeps Save disabled', (
    tester,
  ) async {
    final original = _channel(
      id: 'generic-failure',
      number: 31,
      name: 'Generic failure',
      source: ManualSource([_itemForHealth(1)]),
    );
    final controller = _ScheduleFailureController(
      StateError('Schedule worker is unavailable'),
      scenario: LineupScenario(channels: [original]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Couldn’t verify this schedule preview'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('failed saved-schedule comparison blocks Save until retry', (
    tester,
  ) async {
    final original = _channel(
      id: 'comparison-failure',
      number: 34,
      name: 'Comparison failure',
      source: ManualSource([_itemForHealth(1), _itemForHealth(2)]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [
          _media('program-1', title: 'Program 1'),
          _media('program-2', title: 'Program 2'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();

    controller.nextScheduleFailure = StateError('baseline worker unavailable');
    controller.generation++;
    controller.notifyListeners();
    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip(
              'Move Program 2 earlier in channel Comparison failure',
            ),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!();
    await _settleAirCheck(tester);

    expect(find.textContaining('2 playable'), findsOneWidget);
    expect(
      find.textContaining('Couldn’t compare this schedule preview'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );

    await tester.ensureVisible(find.text('Retry comparison'));
    await tester.tap(find.text('Retry comparison'));
    await _settleAirCheck(tester);
    expect(
      find.textContaining('Couldn’t compare this schedule preview'),
      findsNothing,
    );
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('off-air saved programming can be repaired and saved', (
    tester,
  ) async {
    final original = _channel(
      id: 'off-air-repair',
      number: 35,
      name: 'Off-air repair',
      source: ManualSource([_itemForHealth(1), _itemForHealth(2)]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [
          _media('program-1', title: 'Program 1'),
          _media('program-2', title: 'Program 2'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();

    controller.nextScheduleFailure = const ScheduleBuildException(
      ScheduleFailureReason.noContent,
    );
    controller.generation++;
    controller.notifyListeners();
    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip(
              'Move Program 2 earlier in channel Off-air repair',
            ),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!();
    await _settleAirCheck(tester);

    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    expect(
      find.textContaining('Couldn’t compare this schedule preview'),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('retained empty manual resolution remains explicitly saveable', (
    tester,
  ) async {
    final original = _channel(
      id: 'retained-off-air',
      number: 32,
      name: 'Retained off air',
      source: ManualSource([_itemForHealth(1)]),
    );
    final controller =
        _RecordingSaveController(scenario: LineupScenario(channels: [original]))
          ..scheduleFailure = const ScheduleBuildException(
            ScheduleFailureReason.noContent,
          );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('explicitly off air'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byKey(const Key('studio-name')), 'Retained');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(controller.saved?.name, 'Retained');
  });

  testWidgets('successful save becomes the next warning baseline', (
    tester,
  ) async {
    final original = _channel(
      id: 'warning-baseline',
      number: 33,
      name: 'Warning baseline',
      source: ManualSource([_itemForHealth(1), _itemForHealth(2)]),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original],
        availableMedia: [
          _media('program-1', title: 'Program 1'),
          _media('program-2', title: 'Program 2'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await tester.pumpAndSettle();

    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip(
              'Move Program 2 earlier in channel Warning baseline',
            ),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!();
    await _settleAirCheck(tester);
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    await _selectStudioStage(tester, 'studio-manual-browse-stage');
    await tester.ensureVisible(find.text('Select'));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save changes');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(find.byKey(const Key('air-check-on-now-warning')), findsNothing);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
    await _selectStudioStage(tester, 'studio-manual-rundown-stage');

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('air-check-on-now-warning')), findsNothing);

    tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip(
              'Move Program 1 earlier in channel Warning baseline',
            ),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed!();
    await _settleAirCheck(tester);
    expect(find.byKey(const Key('air-check-on-now-warning')), findsOneWidget);
  });

  testWidgets('Studio reflows across the locked viewport and DPR matrix', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(availableMedia: [_media('one'), _media('two')]),
    );
    addTearDown(controller.dispose);
    for (final size in const [
      Size(800, 600),
      Size(1280, 720),
      Size(1360, 840),
      Size(1600, 900),
      Size(1920, 1080),
      Size(2560, 1440),
      Size(3840, 2160),
    ]) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom),
      );
      await _settleAirCheck(tester);
      expect(tester.takeException(), isNull, reason: 'viewport $size');
      expect(find.text('Schedule preview'), findsOneWidget);
      expect(find.byKey(const Key('studio-programming')), findsOneWidget);
      expect(find.byKey(const Key('studio-station')), findsOneWidget);
      expect(find.text('Save channel'), findsOneWidget);
      expect(
        _drawnSize(
          tester,
          find.byKey(const ValueKey('lineup-page-content')),
        ).width,
        lessThanOrEqualTo(size.width),
      );
      final programmingTop = tester.getTopLeft(
        find.byKey(const Key('studio-programming')),
      );
      final stationTop = tester.getTopLeft(
        find.byKey(const Key('studio-station')),
      );
      expect(stationTop.dy, lessThan(programmingTop.dy));
      final airCheckTop = tester.getTopLeft(
        find.byKey(const Key('channel-air-check')),
      );
      if ((size / LineupCanvas.scaleFor(size)).width < 900) {
        expect(programmingTop.dy, lessThan(airCheckTop.dy));
        expect(_studioScrollOffset(tester), 0);
        for (final finder in [
          find.text('Draft'),
          find.byKey(const Key('channel-air-check')),
          find.text('Programming'),
          find.text('Save channel'),
        ]) {
          await tester.ensureVisible(finder);
          await tester.pump();
          _expectIntersectsViewport(tester, finder, size);
        }
        await tester.ensureVisible(find.byKey(const Key('studio-name')));
        await tester.pump();
        _expectIntersectsViewport(
          tester,
          find.byKey(const Key('studio-name')),
          size,
        );
        _expectIntersectsViewport(tester, find.text('Save channel'), size);
      } else {
        expect((programmingTop.dy - airCheckTop.dy).abs(), lessThan(1));
        _expectIntersectsViewport(
          tester,
          find.byKey(const Key('channel-air-check')),
          size,
        );
      }
    }
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(3840, 2160);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await _settleAirCheck(tester);
    expect(tester.takeException(), isNull);
    expect(
      _drawnSize(
        tester,
        find.byKey(const ValueKey('lineup-page-content')),
      ).width,
      lessThanOrEqualTo(1920),
    );
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  });

  for (final profile in [desktopProfile, tvProfile]) {
    testWidgets('Studio opens on its back link, ${profile.formFactor.name}', (
      tester,
    ) async {
      final channel = Channel(
        id: 'edited',
        number: 7,
        name: 'Edited channel',
        source: ManualSource([_itemForHealth(1)]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026),
        shuffleSeed: 7,
      );
      final controller = FixtureController(
        scenario: LineupScenario(channels: [channel]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: channel,
          profile: profile,
        ),
      );
      await _settleAirCheck(tester);
      final back = find.text('‹ Manage channels');
      expect(Focus.of(tester.element(back)).hasPrimaryFocus, isTrue);
      final inset =
          tester.getRect(back).left -
          tester.getRect(find.text('Edited channel').first).left;
      expect(inset, profile.isTv ? greaterThan(5) : closeTo(0, .1));
    });
  }

  testWidgets('200 percent text keeps Studio fields and actions unclipped', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        availableMedia: [_media('one'), _media('two')],
        libraryScanStatus: LibraryScanStatus.transientFailure,
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(
        controller,
        ChannelStudioMode.createCustom,
        textScaler: const TextScaler.linear(2),
        // The two-digit schedule-through hour wraps the footer at this size.
        clock: () => DateTime(2026, 11, 17, 18, 40),
      ),
    );
    await _settleAirCheck(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('channel-air-check')), findsOneWidget);
    for (final finder in [
      find.text('‹ Manage channels'),
      find.text('Save channel'),
    ]) {
      _expectFitsHorizontally(tester, finder, const Size(800, 600));
    }
    for (final finder in [
      find.textContaining('Library loading failed'),
      find.text('Retry the lineup update'),
      find.byKey(const Key('studio-name')),
      find.byKey(const Key('studio-number')),
    ]) {
      await tester.ensureVisible(finder);
      await tester.pump();
      _expectIntersectsViewport(tester, finder, const Size(800, 600));
      _expectFitsHorizontally(tester, finder, const Size(800, 600));
      expect(tester.takeException(), isNull);
    }
    await tester.ensureVisible(find.byKey(const Key('studio-result-one')));
    await tester.tap(find.byKey(const Key('studio-result-one')));
    await _settleAirCheck(tester);
    expect(tester.takeException(), isNull);
    await _revealStudioPreview(tester);
    expect(
      tester.getSize(find.byKey(const Key('air-check-schedule-list'))).height,
      greaterThan(0),
    );
    for (final footerItem in [
      find.text('Show next 6 hours'),
      find.byKey(const Key('air-check-state-note')),
    ]) {
      await tester.ensureVisible(footerItem);
      await tester.pumpAndSettle();
      expect(footerItem.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save channel'))
        .onPressed!();
    await tester.pump();
    _expectFitsHorizontally(
      tester,
      find.text('Enter a channel name.'),
      const Size(800, 600),
    );
  });

  testWidgets(
    'Air Check shows compact artwork and extends valid coverage in place',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 720)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final media = [
        _media(
          'valid-artwork',
          title: 'Artwork program',
          thumbPath: '/library/metadata/1/thumb',
        ),
        _media('missing-artwork', thumbPath: '/library/metadata/2/thumb'),
        _media('invalid-artwork', thumbPath: '/library/metadata/3/thumb'),
      ];
      final channel = _channel(
        id: 'artwork-channel',
        number: 44,
        name: 'Artwork channel',
        source: ManualSource(media.map(channelItemFor).toList()),
      );
      final controller =
          _ArtworkController(
              scenario: LineupScenario(
                channels: [channel],
                availableMedia: media,
              ),
            )
            ..responses[Uri.parse('/library/metadata/2/thumb')] = Future.value(
              null,
            )
            ..responses[Uri.parse('/library/metadata/3/thumb')] = Future.value(
              Uint8List(4),
            );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: channel,
          clock: () => DateTime.utc(2026, 1, 1, 0, 10),
        ),
      );
      await _settleAirCheck(tester);
      await _revealStudioPreview(tester);

      expect(
        find.descendant(
          of: find.byKey(const Key('air-check-schedule-list')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Image &&
                widget.image is MemoryImage &&
                identical(
                  (widget.image as MemoryImage).bytes,
                  _ArtworkController.posterBytes,
                ),
          ),
        ),
        findsWidgets,
      );
      final rows = find.descendant(
        of: find.byKey(const Key('air-check-schedule-list')),
        matching: find.byType(LineupNavigationRow),
      );
      for (final title in ['missing-artwork', 'invalid-artwork']) {
        final program = find.descendant(of: rows, matching: find.text(title));
        await tester.scrollUntilVisible(
          program,
          60,
          scrollable: find.descendant(
            of: find.byKey(const Key('air-check-schedule-list')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(program, findsWidgets);
        await tester.ensureVisible(program.first);
        await tester.pumpAndSettle();
        final row = find.ancestor(
          of: program.first,
          matching: find.byType(LineupNavigationRow),
        );
        final artwork = find.descendant(
          of: row,
          matching: find.byType(StudioProgramArtwork),
        );
        expect(
          find.descendant(of: artwork, matching: find.byType(ColoredBox)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: artwork, matching: find.byType(RawImage)),
          findsNothing,
        );
      }
      expect(tester.takeException(), isNull);
      final coverage = tester
          .widget<Text>(find.textContaining('Schedule through'))
          .data;
      await tester.ensureVisible(find.text('Show next 6 hours'));
      await tester.tap(find.text('Show next 6 hours'));
      await tester.pump();
      expect(
        tester.widget<Text>(find.textContaining('Schedule through')).data,
        isNot(coverage),
      );
      expect(find.text('Artwork program'), findsWidgets);
    },
  );

  testWidgets('Studio keeps artwork only for the current request', (
    tester,
  ) async {
    final controller = _ArtworkController();
    addTearDown(controller.dispose);
    final first = Uri.parse('/first');
    final second = Uri.parse('/second');
    final replacement = Completer<Uint8List?>();
    controller.responses[second] = replacement.future;
    Widget artwork(Uri path) => MaterialApp(
      home: Center(
        child: StudioProgramArtwork(controller: controller, path: path),
      ),
    );

    final image = find.byType(Image);
    await tester.pumpWidget(artwork(first));
    await tester.pumpAndSettle();
    MemoryImage displayed() => tester.widget<Image>(image).image as MemoryImage;
    expect(displayed().bytes, same(_ArtworkController.posterBytes));
    final mountedImage = tester.element(image);
    await tester.pumpWidget(artwork(first));
    expect(tester.element(image), same(mountedImage));
    expect(displayed().bytes, same(_ArtworkController.posterBytes));

    await tester.pumpWidget(artwork(second));
    expect(image, findsNothing);
    final placeholder = find.descendant(
      of: find.byType(StudioProgramArtwork),
      matching: find.byType(ColoredBox),
    );
    expect(placeholder, findsOneWidget);
    final replacementBytes = Uint8List.fromList(_ArtworkController.posterBytes);
    replacement.complete(replacementBytes);
    await tester.pumpAndSettle();
    expect(displayed().bytes, same(replacementBytes));
    expect(placeholder, findsNothing);
  });

  _studioTvTest(
    'Air Check remote Select leaves visible focus and D-pad navigation',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final genres = [
        for (var i = 0; i < 160; i++) 'Selected library genre ${i + 1}',
      ];
      const programCount = 18;
      final media = [
        for (var i = 0; i < programCount; i++)
          _media(
            'remote-$i',
            title: 'Program ${i.toString().padLeft(2, '0')}',
            libraryId: 'movies',
            genres: [
              for (var j = i; j < genres.length; j += programCount) genres[j],
            ],
            duration: const Duration(minutes: 15),
          ),
      ];
      final channel = _channel(
        id: 'remote-schedule',
        number: 4,
        name: 'Remote schedule',
        source: LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {LibraryFilter.genre: genres},
        ),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [channel],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: const {'movies'},
          availableMedia: media,
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: channel,
          clock: () => DateTime.utc(2026, 1, 1, 0, 10),
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      await _revealStudioPreview(tester);

      final schedule = find.byKey(const Key('air-check-schedule-list'));
      Finder inSchedule(Finder finder) =>
          find.descendant(of: schedule, matching: finder);
      final now = inSchedule(find.text('ON NOW'));
      final distant = inSchedule(find.text('Program 12'));
      expect(now.hitTestable(), findsOneWidget);
      expect(distant.hitTestable(), findsNothing);
      Focus.of(tester.element(now)).requestFocus();
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(distant.hitTestable(), findsOneWidget);
      expect(Focus.of(tester.element(distant)).hasPrimaryFocus, isTrue);
      expect(now.hitTestable(), findsNothing);

      FocusNode expectVisibleScheduleFocus() {
        final primary = FocusManager.instance.primaryFocus!;
        expect(
          inSchedule(
            find.byElementPredicate((element) => element == primary.context),
          ).hitTestable(),
          findsOneWidget,
        );
        return primary;
      }

      await _studioKey(tester, LogicalKeyboardKey.select);
      final detail = find.byKey(const Key('air-check-selection'));
      expect(
        find.descendant(of: detail, matching: find.text('Program 12')),
        findsOneWidget,
      );
      expect(
        tester.getSize(detail).height,
        greaterThan(tester.getSize(schedule).height),
      );
      expect(find.text('Read more'), findsNothing);
      final backToNow = find.text('Back to now');
      expect(backToNow.hitTestable(), findsOneWidget);
      expect(Focus.of(tester.element(backToNow)).hasPrimaryFocus, isTrue);
      final inspectedFocus = expectVisibleScheduleFocus();
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expect(expectVisibleScheduleFocus(), isNot(same(inspectedFocus)));
    },
  );

  testWidgets('Plex playlist lists other channels using the same identity', (
    tester,
  ) async {
    final original = _channel(
      id: 'playlist-one',
      number: 10,
      name: 'First playlist channel',
      source: const PlaylistSource('shared'),
    );
    final other = _channel(
      id: 'playlist-two',
      number: 22,
      name: 'Second playlist channel',
      source: const PlaylistSource('shared'),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [original, other],
        availablePlaylists: [_playlist('shared')],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: original),
    );
    await _settleAirCheck(tester);

    expect(find.text('Also used by'), findsOneWidget);
    expect(find.text('22  Second playlist channel'), findsOneWidget);
    expect(find.text('10  First playlist channel'), findsNothing);
    expect(
      find.text('Uses an existing Plex playlist. Manage its contents in Plex.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Hand-picked bulk addition keeps selection order and supports undo',
    (tester) async {
      final studioKey = GlobalKey<ChannelStudioViewState>();
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          availableMedia: [
            _media('one', title: 'One'),
            _media(
              'two',
              title: 'Two',
              type: 'episode',
              showTitle: 'Show',
              seasonNumber: 2,
              episodeNumber: 7,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          studioKey: studioKey,
        ),
      );
      await _settleAirCheck(tester);

      await tester.ensureVisible(find.text('Select'));
      await tester.tap(find.text('Select'));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('studio-result-two')));
      await tester.tap(find.byKey(const Key('studio-result-two')));
      await tester.ensureVisible(find.byKey(const Key('studio-result-one')));
      await tester.tap(find.byKey(const Key('studio-result-one')));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save channel'),
            )
            .onPressed,
        isNull,
      );
      controller.fixtureActor.publishInventory(
        media: [
          _media(
            'two',
            title: 'Two',
            type: 'episode',
            showTitle: 'Show',
            seasonNumber: 2,
            episodeNumber: 7,
          ),
        ],
      );
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          studioKey: studioKey,
        ),
      );
      expect(find.textContaining('1 unavailable'), findsOneWidget);
      controller.fixtureActor.publishInventory(media: const []);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          studioKey: studioKey,
        ),
      );
      expect(find.textContaining('2 unavailable'), findsOneWidget);
      await tester.ensureVisible(find.text('Show selected'));
      await tester.tap(find.text('Show selected'));
      await tester.pump();
      expect(
        find.textContaining('Unavailable — retained off air if added'),
        findsNWidgets(2),
      );
      await tester.ensureVisible(find.text('Add selected (2)'));
      await tester.tap(find.text('Add selected (2)'));
      await tester.pump();
      await tester.ensureVisible(find.textContaining('Channel programs · 2'));
      await tester.tap(find.textContaining('Channel programs · 2'));
      await tester.pump();
      final rundownTitles = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('studio-rundown')),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .whereType<String>()
          .toList();
      expect(
        rundownTitles.indexOf('Two'),
        lessThan(rundownTitles.indexOf('One')),
      );
      expect(find.text('1 of 2 · Show · S2 E7 · 30m'), findsOneWidget);
      expect(find.text('2 of 2 · 30m'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('Browse library'));
      await tester.tap(find.textContaining('Browse library'));
      await tester.pump();
      await tester.ensureVisible(find.text('Undo last addition'));
      await tester.tap(find.text('Undo last addition'));
      await tester.pump();
      expect(find.textContaining('Channel programs · 0'), findsOneWidget);
    },
  );

  testWidgets('collection facet excludes playlist-only stale tags', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          _media(
            'member',
            libraryId: 'movies',
            collections: ['Library collection'],
          ),
        ],
        availablePlaylists: [
          PlexPlaylist(
            id: 'playlist',
            title: 'Playlist',
            items: [
              _media('playlist-only', collections: ['Stale playlist tag']),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await _settleAirCheck(tester);
    await tester.ensureVisible(find.text('Hand-picked'));
    await tester.tap(find.text('Hand-picked'));
    await tester.pump();
    await _openStudioFilter(tester, 'collection', browse: true);
    await tester.pumpAndSettle();
    expect(find.text('Library collection'), findsOneWidget);
    expect(find.text('Stale playlist tag'), findsNothing);
  });

  for (final (name, profile) in [
    ('desktop', desktopProfile),
    ('TV', profileFor(true)),
    (
      'handheld',
      const DeviceProfile(
        host: TargetPlatform.android,
        formFactor: FormFactor.handheld,
      ),
    ),
  ]) {
    testWidgets('$name chevrons of disabled Studio fields match their text', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = profile.isTv ? 2 : 1;
      addTearDown(tester.view.reset);
      final original = _channel(id: 'live', number: 12, name: 'Live filters');
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media('drama', libraryId: 'movies', genres: ['Drama']),
          ],
        ),
      );
      final gate = controller.saveGate = Completer<void>();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: original,
          theme: LineupTheme.forName(
            LineupThemeName.emberSteel,
            formFactor: profile.formFactor,
          ),
          profile: profile,
        ),
      );
      await _settleAirCheck(tester);
      Color chevron(Finder field) {
        final icon = find.descendant(
          of: field,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Icon &&
                (widget.icon == Icons.keyboard_arrow_down ||
                    widget.icon == Icons.expand_more),
          ),
        );
        return tester.widget<Icon>(icon).color ??
            IconTheme.of(tester.element(icon)).color!;
      }

      Color ink(Finder field) => tester
          .widgetList<RichText>(
            find.descendant(of: field, matching: find.byType(RichText)),
          )
          .firstWhere((text) => text.text.toPlainText().length > 1)
          .text
          .style!
          .color!;

      final collection = find.byKey(
        const Key('studio-filter-collection'),
        skipOffstage: false,
      );
      expect(
        chevron(collection),
        ink(
          find.descendant(
            of: collection,
            matching: find.byType(LineupDropdownBox),
          ),
        ),
      );
      final library = find.byKey(const Key('studio-filter-library'));
      final enabled = chevron(library);
      await tester.enterText(find.byKey(const Key('studio-name')), 'Renamed');
      await tester.pump();
      await _settleAirCheck(tester);
      final save = find.widgetWithText(FilledButton, 'Save changes');
      tester.widget<FilledButton>(save).onPressed!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(chevron(library), isNot(enabled));
      expect(chevron(library), ink(library));
      gate.complete();
      await _settleAirCheck(tester);
    });
  }

  testWidgets(
    'Library filters update the draft immediately and keep Save available',
    (tester) async {
      final original = _channel(id: 'live', number: 12, name: 'Live filters');
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media('drama', libraryId: 'movies', genres: ['Drama']),
            _media('comedy', libraryId: 'movies', genres: ['Comedy']),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      final addFilter = find.byKey(const Key('studio-library-add-filter'));
      final back = find.byKey(const Key('studio-filter-back'));
      expect(find.text('None in this library'), findsOneWidget);
      expect(
        tester
            .widget<LineupFieldButton>(
              find.byKey(const Key('studio-filter-collection')),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(addFilter);
      await tester.tap(addFilter);
      await tester.pumpAndSettle();
      expect(find.text('Choose a filter'), findsOneWidget);
      await tester.ensureVisible(back);
      await tester.tap(back, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Choose a filter'), findsNothing);
      expect(addFilter, findsOneWidget);
      expect(
        tester
            .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
            .channel
            .source,
        isA<LibrarySource>().having(
          (source) => source.filters,
          'filters',
          isEmpty,
        ),
      );

      await _openStudioFilter(tester, 'genre');
      await tester.ensureVisible(
        find.widgetWithText(CheckboxListTile, 'Drama'),
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drama'));
      await _settleAirCheck(tester);
      expect(find.text('Done'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
      expect(find.textContaining('Finish this filter'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save changes'),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
            .channel
            .source,
        isA<LibrarySource>().having(
          (source) => source.filters[LibraryFilter.genre],
          'genre',
          ['Drama'],
        ),
      );
      await tester.ensureVisible(back);
      await tester.tap(back, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(back, findsNothing);
      expect(find.text('Genre: Drama'), findsOneWidget);
      await _openStudioFilter(tester, 'genre');
      await tester.tap(find.text('Clear selection'));
      await _settleAirCheck(tester);
      expect(
        tester
            .widget<ChannelAirCheck>(find.byType(ChannelAirCheck))
            .channel
            .source,
        isA<LibrarySource>().having(
          (source) => source.filters,
          'filters',
          isEmpty,
        ),
      );
      await tester.ensureVisible(back);
      await tester.tap(back);
      await tester.pumpAndSettle();
      final addFilterFocus = tester.widget<TextButton>(addFilter).focusNode!;
      expect(addFilterFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final genreField = find.byKey(const Key('studio-filter-genre'));
      expect(genreField, findsOneWidget);
      await tester.ensureVisible(genreField);
      await tester.tap(genreField);
      await tester.pumpAndSettle();
      final drama = find.widgetWithText(CheckboxListTile, 'Drama');
      await tester.ensureVisible(drama);
      await tester.tap(drama);
      await _settleAirCheck(tester);
      await tester.ensureVisible(back);
      await tester.tap(back);
      await tester.pumpAndSettle();
      final chip = find.byKey(const Key('studio-applied-genre'));
      await tester.ensureVisible(chip);
      tester.widget<InputChip>(chip).focusNode!.requestFocus();
      await tester.pump();
      await tester.tap(
        find.descendant(of: chip, matching: find.byIcon(Icons.close)),
      );
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
      expect(addFilterFocus.hasPrimaryFocus, isTrue);
      await _openStudioFilter(tester, 'genre');
      await tester.ensureVisible(back);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(addFilterFocus.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('clearing Library Collection restores focus to the field', (
    tester,
  ) async {
    final channel = _channel(
      id: 'collection-channel',
      number: 27,
      name: 'Collection channel',
      source: const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        filters: {
          LibraryFilter.collection: ['Library collection'],
        },
      ),
    );
    final controller = _RecordingSaveController(
      scenario: LineupScenario(
        channels: [channel],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          _media(
            'member',
            libraryId: 'movies',
            collections: ['Library collection'],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.editCustom, channel: channel),
    );
    await _settleAirCheck(tester);
    final collection = find.byKey(const Key('studio-filter-collection'));
    await tester.ensureVisible(collection);
    await tester.tap(collection);
    await tester.pumpAndSettle();
    final clear = find.text('Clear selection');
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pump();
    final done = find.byKey(const Key('studio-filter-back'));
    await tester.ensureVisible(done);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(
      tester.widget<LineupFieldButton>(collection).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    expect(find.text('Any collection'), findsOneWidget);
  });

  testWidgets(
    'TV Back cancels a nested Studio filter before leaving the editor',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const platform = MethodChannel('lineup/platform');
      var backgrounded = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platform, (call) async {
            expect(call.method, 'moveTaskToBack');
            backgrounded++;
            return true;
          });
      final original = _channel(
        id: 'nested-back',
        number: 12,
        name: 'Nested Back',
      );
      final controller = FixtureController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [original],
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media('drama', libraryId: 'movies', genres: ['Drama']),
            _media('comedy', libraryId: 'movies', genres: ['Comedy']),
          ],
        ),
      );
      addTearDown(controller.dispose);
      try {
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: profileFor(true)).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        await tester.tap(find.byKey(const ValueKey('channel-row-nested-back')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Library').last);
        await _settleAirCheck(tester);
        await _openStudioFilter(tester, 'genre');
        expect(
          find.byKey(const Key('studio-filter-picker-genre')),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(CheckboxListTile, 'Drama'));

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ChannelStudioView), findsOneWidget);
        expect(
          find.byKey(const Key('studio-filter-picker-genre')),
          findsNothing,
        );
        expect(find.text('Discard changes?'), findsNothing);
        expect(find.byKey(const Key('studio-applied-genre')), findsOneWidget);
        expect(backgrounded, 0);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ChannelStudioView), findsOneWidget);
        expect(find.text('Discard changes?'), findsOneWidget);
        expect(backgrounded, 0);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platform, null);
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'Studio choice cancellation works for criteria and focusless state',
    (tester) async {
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          libraries: const [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
          ],
          selectedLibraryIds: {'movies'},
          availableMedia: [
            _media('drama', libraryId: 'movies', genres: ['Drama']),
            _media('comedy', libraryId: 'movies', genres: ['Comedy']),
          ],
        ),
      );
      final studioKey = GlobalKey<ChannelStudioViewState>();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          studioKey: studioKey,
        ),
      );
      await _settleAirCheck(tester);
      await _openStudioFilter(tester, 'genre');
      expect(
        find.byKey(const Key('studio-filter-picker-genre')),
        findsOneWidget,
      );
      expect(find.text('Drama'), findsWidgets);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drama'));
      FocusManager.instance.primaryFocus?.unfocus();
      expect(studioKey.currentState!.cancelPendingChoice(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-filter-picker-genre')), findsNothing);
      expect(find.byKey(const Key('studio-applied-genre')), findsOneWidget);

      await tester.tap(find.byKey(const Key('studio-library-add-filter')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-filter-criteria')), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      expect(studioKey.currentState!.cancelPendingChoice(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-filter-criteria')), findsNothing);
      expect(find.text('Discard changes?'), findsNothing);
    },
  );

  testWidgets(
    'manual selected-only Back unwinds before dirty leave and coalesces',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final original = _channel(
        id: 'manual-back',
        number: 13,
        name: 'Manual Back',
        source: const ManualSource([
          ChannelItem(
            id: 'existing',
            title: 'Existing',
            duration: Duration(minutes: 30),
          ),
        ]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [original],
          availableMedia: [_media('new-item'), _media('other-item')],
        ),
      );
      addTearDown(controller.dispose);
      try {
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: profileFor(true)).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        final channelsState = tester.state<ChannelsViewState>(
          find.byType(ChannelsView),
        );
        await tester.tap(find.byKey(const ValueKey('channel-row-manual-back')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('studio-name')), 'Dirty');
        // Close TV editing first; an open editor consumes Back to finish.
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.tap(find.byKey(const Key('studio-manual-browse-stage')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('studio-result-new-item')));
        await tester.pump();
        await tester.tap(find.text('Show selected'));
        await tester.pumpAndSettle();
        expect(find.text('Back to results'), findsOneWidget);

        await tester.sendKeyEvent(
          LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape,
        );
        await tester.pumpAndSettle();
        expect(find.text('Back to results'), findsNothing);
        expect(find.text('Show selected'), findsOneWidget);

        expect(channelsState.handleBack(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Show selected'), findsNothing);
        expect(find.text('Discard changes?'), findsNothing);
        expect(channelsState.handleBack(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsOneWidget);
        expect(channelsState.handleBack(), isTrue);
        await tester.pump();
        expect(find.text('Discard changes?'), findsOneWidget);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(find.byType(ChannelStudioView), findsOneWidget);
        expect(find.text('Discard changes?'), findsNothing);

        expect(channelsState.handleBack(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsNothing);
        expect(controller.saved, isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'TV Back and requestLeave are consumed during a pending Studio save',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const platform = MethodChannel('lineup/platform');
      var backgrounded = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platform, (call) async {
            expect(call.method, 'moveTaskToBack');
            backgrounded++;
            return true;
          });
      final original = _channel(
        id: 'pending-save',
        number: 14,
        name: 'Pending Save',
        source: const ManualSource([
          ChannelItem(
            id: 'pending-program',
            title: 'Pending program',
            duration: Duration(minutes: 30),
          ),
        ]),
      );
      final controller = _BlockingSaveController(
        scenario: LineupScenario(stage: SetupStage.ready, channels: [original]),
      );
      addTearDown(controller.dispose);
      try {
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: profileFor(true)).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        final channelsState = tester.state<ChannelsViewState>(
          find.byType(ChannelsView),
        );
        await tester.tap(
          find.byKey(const ValueKey('channel-row-pending-save')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('studio-name')), 'Draft');
        await tester.pump();
        final save = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Save changes'),
        );
        expect(save.onPressed, isNotNull);
        save.onPressed!();
        await tester.pump();
        expect(controller.saveCalls, 1);
        expect(find.text('Saving channel…'), findsOneWidget);
        await tester.sendKeyEvent(
          LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape,
        );
        await tester.pump();
        expect(find.byType(ChannelStudioView), findsOneWidget);
        expect(backgrounded, 0);
        final firstLeave = channelsState.requestLeave();
        final secondLeave = channelsState.requestLeave();
        expect(await firstLeave, isFalse);
        expect(controller.saveCalls, 1);
        expect(await secondLeave, isFalse);
        expect(controller.saveCalls, 1);
        expect(controller.attempted?.name, 'Draft');
        controller.release.complete();
        await tester.pumpAndSettle();
        expect(controller.saveCalls, 1);
        expect(controller.saveRequests.single.name, 'Draft');
        expect(
          find.textContaining('No lineup changes were saved'),
          findsOneWidget,
        );
        expect(find.byType(ChannelStudioView), findsOneWidget);
        expect(backgrounded, 0);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platform, null);
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'pending choices keep Studio panels fixed and survive layout changes',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final original = _channel(
        id: 'fixed',
        number: 42,
        name: 'Fixed',
        source: const ManualSource([
          ChannelItem(id: 'one', title: 'One', duration: Duration(minutes: 30)),
        ]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [original],
          availableMedia: [
            _media('one', genres: ['Drama']),
            _media('two', genres: ['Comedy']),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.editCustom, channel: original),
      );
      await _settleAirCheck(tester);
      await _selectStudioStage(tester, 'studio-manual-browse-stage');
      final station = tester.getTopLeft(
        find.byKey(const Key('studio-station')),
      );
      final preview = tester.getTopLeft(
        find.byKey(const Key('channel-air-check')),
      );
      await tester.tap(find.text('Select'));
      await tester.pump();
      expect(
        tester.getTopLeft(find.byKey(const Key('studio-station'))),
        station,
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('channel-air-check'))),
        preview,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('studio-tune')))
            .onPressed,
        isNull,
      );
      expect(
        find.byTooltip(
          'Add programs or cancel selection before saving or tuning.',
        ),
        findsNWidgets(2),
      );
      final liveHint = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.text(
                'Add programs or cancel selection before saving or tuning.',
              ),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(liveHint.properties.liveRegion, isTrue);
      final selectionCount = find.text('0 selected');
      final hint = find.text(
        'Add programs or cancel selection before saving or tuning.',
      );
      for (final label in ['Show selected', 'Cancel', 'Add selected (0)']) {
        final action = find.text(label);
        expect(
          tester.getCenter(action).dy,
          closeTo(tester.getCenter(selectionCount).dy, 1),
        );
        expect(
          tester.getTopLeft(hint).dy,
          greaterThan(tester.getBottomLeft(action).dy),
        );
      }

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('studio-browse-add-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('studio-filter-genre')));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const Key('studio-station'))),
        station,
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('channel-air-check'))),
        preview,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('studio-tune')))
            .onPressed,
        isNotNull,
      );
      expect(find.byTooltip('Finish this filter'), findsNothing);
      await tester.ensureVisible(
        find.widgetWithText(CheckboxListTile, 'Drama'),
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drama'));
      for (final width in [700.0, 1920.0]) {
        tester.view.physicalSize = Size(width, 1080);
        await tester.pumpAndSettle();
        expect(
          tester.widget<ChannelAirCheck>(find.byType(ChannelAirCheck)).compact,
          width == 700,
        );
        expect(
          find.byKey(const Key('studio-filter-picker-genre')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'Drama'),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'Comedy'),
              )
              .value,
          isFalse,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('studio-tune')))
              .onPressed,
          isNotNull,
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-filter-picker-genre')), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Edit Genre filter',
      );
      expect(find.text('Genre: Drama'), findsOneWidget);
      expect(find.byKey(const Key('studio-result-two')), findsNothing);
      final genreChip = find.byKey(const Key('studio-browse-genre'));
      await tester.ensureVisible(genreChip);
      tester.widget<InputChip>(genreChip).onDeleted!();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-result-two')), findsOneWidget);
      await tester.ensureVisible(find.text('Select'));
      await tester.tap(find.text('Select'));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('studio-result-two')));
      await tester.tap(find.byKey(const Key('studio-result-two')));
      await tester.pump();
      for (final width in [700.0, 1920.0]) {
        tester.view.physicalSize = Size(width, 1080);
        await tester.pumpAndSettle();
        expect(
          tester.widget<ChannelAirCheck>(find.byType(ChannelAirCheck)).compact,
          width == 700,
        );
        expect(find.text('Add selected (1)'), findsOneWidget);
        expect(
          tester
              .widget<Checkbox>(
                find.descendant(
                  of: find.byKey(const Key('studio-result-two')),
                  matching: find.byType(Checkbox),
                ),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('studio-tune')))
              .onPressed,
          isNull,
        );
      }
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('studio-tune')))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'Browse filters apply OR within and AND across without editing the draft',
    (tester) async {
      final key = GlobalKey<ChannelStudioViewState>();
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          availableMedia: [
            _media('comedy', genres: ['Comedy'], studio: 'Studio A'),
            _media('drama', genres: ['Drama'], studio: 'Studio A'),
            _media('other-studio', genres: ['Comedy'], studio: 'Studio B'),
            _media('other-genre', genres: ['Family'], studio: 'Studio A'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(controller, ChannelStudioMode.createCustom, studioKey: key),
      );
      await tester.ensureVisible(find.text('Hand-picked'));
      await tester.tap(find.text('Hand-picked'));
      await tester.pumpAndSettle();
      const rule =
          'Match any value in each filter. Programs must match every filter.';
      expect(find.text(rule), findsNothing);
      await _openStudioFilter(tester, 'genre', browse: true);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Comedy'));
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drama'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.text('Browse library · 3', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Genre: Comedy, Drama'), findsOneWidget);
      expect(find.text(rule), findsOneWidget);
      await _openStudioFilter(tester, 'studio', browse: true);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Studio A'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.text('Browse library · 2', findRichText: true),
        findsOneWidget,
      );
      final dirty = key.currentState!.dirty;
      tester
          .widget<InputChip>(find.byKey(const Key('studio-browse-genre')))
          .onDeleted!();
      await tester.pump();
      expect(
        find.text('Browse library · 3', findRichText: true),
        findsOneWidget,
      );
      expect(key.currentState!.dirty, dirty);

      await _openStudioFilter(tester, 'studio', browse: true);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Studio A'));
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Studio B'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await _openStudioFilter(tester, 'genre', browse: true);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Family'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('No programs match. Remove a filter.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('studio-search')),
        'Missing title',
      );
      await tester.pumpAndSettle();
      expect(find.text('No programs match your search.'), findsOneWidget);
      expect(find.text('No programs match. Remove a filter.'), findsNothing);
      expect(key.currentState!.dirty, dirty);
    },
  );

  testWidgets(
    'Studio consumes every theme with motion and large focus settings',
    (tester) async {
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          availableMedia: [_media('one'), _media('two')],
        ),
      );
      addTearDown(controller.dispose);
      for (final name in LineupThemeName.values) {
        final theme = LineupTheme.forName(name, largeFocusIndicators: true);
        await tester.pumpWidget(
          _studio(
            controller,
            ChannelStudioMode.createCustom,
            theme: theme,
            disableAnimations: true,
          ),
        );
        await _settleAirCheck(tester);
        final context = tester.element(
          find.byKey(const Key('channel-air-check')),
        );
        expect(MediaQuery.disableAnimationsOf(context), isTrue);
        expect(
          Theme.of(context).extension<LineupThemeRoles>()!.focusBorderWidth,
          theme.extension<LineupThemeRoles>()!.focusBorderWidth,
        );
        expect(tester.takeException(), isNull, reason: name.label);
      }
    },
  );

  group('Studio text fields use TV navigation and Select editing', () {
    final tvTheme = LineupTheme.forName(
      LineupThemeName.emberSteel,
      formFactor: profileFor(true).formFactor,
    );

    _studioTvTest('station name and number edit only after Select', (
      tester,
    ) async {
      final controller = _RecordingSaveController(
        scenario: _studioGenreScenario(),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          theme: tvTheme,
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      final name = find.byKey(const Key('studio-name'));
      final number = find.byKey(const Key('studio-number'));
      _studioFieldNavigation(tester, name).requestFocus();
      await tester.pumpAndSettle();
      _expectStudioFieldNavigating(tester, name);

      // Arrows pass through closed fields; arrival never opens the keyboard.
      await _studioKey(tester, LogicalKeyboardKey.arrowRight);
      _expectStudioFieldNavigating(tester, number);
      await _studioKey(tester, LogicalKeyboardKey.arrowLeft);
      _expectStudioFieldNavigating(tester, name);

      await _studioKey(tester, LogicalKeyboardKey.select);
      _expectStudioFieldEditing(tester, name);
      tester.testTextInput.enterText('');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_fieldText(tester, 'studio-name'), isEmpty);
      _expectStudioFieldNavigating(tester, name);

      // TextFormField validation still runs and returns to navigation focus.
      await tester.ensureVisible(find.text('Save channel'));
      await tester.tap(find.text('Save channel'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a channel name.'), findsOneWidget);
      expect(controller.saved, isNull);
      _expectStudioFieldNavigating(tester, name);
    });

    _studioTvTest('matching program search follows the watched switch', (
      tester,
    ) async {
      final controller = _RecordingSaveController(
        scenario: _studioGenreScenario(),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          theme: tvTheme,
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      final search = find.byKey(const Key('studio-library-search'));
      void expectNavigating() {
        final focus = FocusManager.instance.primaryFocus!;
        expect(focus.debugLabel, 'TV text field');
        expect(
          find.ancestor(
            of: search,
            matching: find.byWidget(focus.context!.widget),
          ),
          findsOneWidget,
        );
        expect(tester.testTextInput.isVisible, isFalse);
      }

      final watched = Focus.of(
        tester.element(find.text('Include watched items')),
      );
      watched.requestFocus();
      await tester.pumpAndSettle();
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expectNavigating();
      expect(search.hitTestable(), findsOneWidget);

      await _studioKey(tester, LogicalKeyboardKey.select);
      _expectStudioFieldEditing(tester, search);
      tester.testTextInput.enterText('no such program');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('No programs match your search.'), findsOneWidget);
      expectNavigating();
      await _studioKey(tester, LogicalKeyboardKey.arrowUp);
      expect(watched.hasFocus, isTrue);
    });

    _studioTvTest('manual browse search edits only after Select', (
      tester,
    ) async {
      final channel = _channel(
        id: 'manual',
        number: 1,
        name: 'Manual',
        source: ManualSource([channelItemFor(_media('one'))]),
      );
      final controller = _RecordingSaveController(
        scenario: LineupScenario(
          channels: [channel],
          availableMedia: [_media('one'), _media('two')],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.editCustom,
          channel: channel,
          theme: tvTheme,
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      await _selectStudioStage(tester, 'studio-manual-browse-stage');
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('studio-search'));
      final navigation = _studioFieldNavigation(tester, search);
      navigation.requestFocus();
      await tester.pumpAndSettle();
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expect(navigation.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await _studioKey(tester, LogicalKeyboardKey.arrowUp);
      _expectStudioFieldNavigating(tester, search);

      await _studioKey(tester, LogicalKeyboardKey.select);
      _expectStudioFieldEditing(tester, search);
      tester.testTextInput.enterText('two');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-result-two')), findsOneWidget);
      await _studioKey(tester, LogicalKeyboardKey.escape);
      _expectStudioFieldNavigating(tester, search);
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expect(navigation.hasFocus, isFalse);
    });

    _studioTvTest('filter picker opens on navigation focus without keyboard', (
      tester,
    ) async {
      final controller = _RecordingSaveController(
        scenario: _studioGenreScenario(),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _studio(
          controller,
          ChannelStudioMode.createCustom,
          theme: tvTheme,
          profile: tvProfile,
        ),
      );
      await _settleAirCheck(tester);
      await _openStudioFilter(tester, 'genre');
      final picker = find.byKey(const Key('studio-filter-picker-genre'));
      final search = find.descendant(
        of: picker,
        matching: find.byType(TextField),
      );
      _expectStudioFieldNavigating(tester, search);
      await _studioKey(tester, LogicalKeyboardKey.arrowDown);
      expect(
        Focus.of(tester.element(find.text('Comedy'))).hasPrimaryFocus,
        isTrue,
      );
      await _studioKey(tester, LogicalKeyboardKey.arrowUp);
      expect(
        Focus.of(tester.element(find.text('0 selected'))).hasPrimaryFocus,
        isTrue,
      );
      await _studioKey(tester, LogicalKeyboardKey.arrowUp);
      _expectStudioFieldNavigating(tester, search);

      await _studioKey(tester, LogicalKeyboardKey.select);
      _expectStudioFieldEditing(tester, search);
      // Escape first closes editing, then the existing picker shortcut cancels.
      await _studioKey(tester, LogicalKeyboardKey.escape);
      _expectStudioFieldNavigating(tester, search);
      expect(picker, findsOneWidget);
      await _studioKey(tester, LogicalKeyboardKey.escape);
      expect(picker, findsNothing);
    });
  });

  _studioTvTest('filter value navigation returns to actionable TV controls', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final original = _channel(
      id: 'picker-navigation',
      number: 1,
      name: 'Evening films',
      source: const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        filters: {
          LibraryFilter.genre: ['Drama'],
        },
      ),
    );
    final controller = _RecordingSaveController(
      scenario: _studioGenreScenario(extraGenres: 40),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(
        controller,
        ChannelStudioMode.editCustom,
        channel: original,
        textScaler: TextScaler.linear(1.3),
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(true).formFactor,
        ),
        profile: tvProfile,
      ),
    );
    await _settleAirCheck(tester);
    final chip = find.text('Genre: Drama');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();

    bool focused(String text) =>
        Focus.of(tester.element(find.text(text))).hasPrimaryFocus;

    await _studioKey(tester, LogicalKeyboardKey.arrowDown);
    expect(focused('Comedy'), isTrue);
    await _studioKey(tester, LogicalKeyboardKey.arrowUp);
    expect(focused('1 selected'), isTrue);

    // Selected-only hides Comedy. Down now reaches the first matching value.
    await _studioKey(tester, LogicalKeyboardKey.select);
    expect(find.text('Comedy'), findsNothing);
    await _studioKey(tester, LogicalKeyboardKey.arrowDown);
    expect(focused('Drama'), isTrue);
    await _studioKey(tester, LogicalKeyboardKey.arrowUp);
    expect(focused('1 selected'), isTrue);
    await _studioKey(tester, LogicalKeyboardKey.select);

    await _studioKey(tester, LogicalKeyboardKey.arrowRight);
    expect(focused('Clear selection'), isTrue);
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.descendant(
              of: find.byKey(const Key('studio-filter-picker-genre')),
              matching: find.byType(ListView),
            ),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final comedy = find.widgetWithText(
      CheckboxListTile,
      'Comedy',
      skipOffstage: false,
    );
    position.jumpTo(80);
    await tester.pumpAndSettle();
    expect(comedy, findsOneWidget);
    expect(comedy.hitTestable(), findsNothing);
    await _studioKey(tester, LogicalKeyboardKey.arrowDown);
    expect(focused('Comedy'), isTrue);
    expect(comedy.hitTestable(), findsOneWidget);
    await _studioKey(tester, LogicalKeyboardKey.arrowUp);
    expect(focused('Clear selection'), isTrue);

    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(comedy, findsNothing);
    await _studioKey(tester, LogicalKeyboardKey.arrowDown);
    expect(focused('Comedy'), isTrue);
    expect(comedy.hitTestable(), findsOneWidget);
    await _studioKey(tester, LogicalKeyboardKey.select);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Comedy'),
          )
          .value,
      isTrue,
    );

    await _studioKey(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('studio-filter-picker-genre')), findsNothing);
    expect(find.text('Genre: Drama, Comedy'), findsOneWidget);
    expect(focused('Genre: Drama, Comedy'), isTrue);

    await _studioKey(tester, LogicalKeyboardKey.select);
    await _studioKey(tester, LogicalKeyboardKey.arrowDown);
    expect(focused('Comedy'), isTrue);
    await _studioKey(tester, LogicalKeyboardKey.select);
    await _studioKey(tester, LogicalKeyboardKey.arrowUp);
    expect(focused('1 selected'), isTrue);
    await _studioKey(tester, LogicalKeyboardKey.arrowRight);
    expect(focused('Clear selection'), isTrue);
    await _studioKey(tester, LogicalKeyboardKey.select);
    await _studioKey(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('studio-filter-picker-genre')), findsNothing);
    expect(find.byKey(const Key('studio-applied-genre')), findsNothing);
    expect(find.text('+ Filter').hitTestable(), findsOneWidget);
    expect(focused('+ Filter'), isTrue);
  });

  _studioTvTest('new Studio focuses the source and respects edited names', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _ExpectedBaseController(
      scenario: LineupScenario(
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: const {'movies'},
        libraryScanStatus: LibraryScanStatus.complete,
        availableMedia: [_media('film', libraryId: 'movies')],
        availablePlaylists: [
          PlexPlaylist(
            id: 'playlist',
            title: 'Weekend Cinema',
            items: [_media('film')],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom, profile: tvProfile),
    );
    await _settleAirCheck(tester);

    final choices = find.byKey(const Key('studio-source-choices'));
    final library = find.descendant(
      of: choices,
      matching: find.text('Library'),
    );
    final name = find.byKey(const Key('studio-name'));
    String nameValue() => _studioEditable(tester, name).widget.controller.text;
    expect(Focus.of(tester.element(library)).hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(nameValue(), 'Movies');
    await _studioKey(tester, LogicalKeyboardKey.arrowRight);
    await _studioKey(tester, LogicalKeyboardKey.select);
    expect(nameValue(), 'Weekend Cinema');
    await tester.tap(library);
    await tester.pumpAndSettle();
    expect(nameValue(), 'Movies');

    _studioFieldNavigation(tester, name).requestFocus();
    await tester.pump();
    await _studioKey(tester, LogicalKeyboardKey.select);
    await tester.enterText(name, 'My weekend channel');
    await _studioKey(tester, LogicalKeyboardKey.escape);
    await tester.tap(
      find.descendant(of: choices, matching: find.text('Plex playlist')),
    );
    await tester.pumpAndSettle();
    expect(nameValue(), 'My weekend channel');

    await _settleAirCheck(tester);
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();
    final saved = controller.channels.single;
    controller.fixtureActor.replaceChannels([
      saved.copyWith(name: 'Updated outside Studio'),
    ]);
    await tester.tap(library);
    await _settleAirCheck(tester);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Use saved version…'));
    await tester.tap(find.text('Use saved version…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use saved version'));
    await tester.pumpAndSettle();

    expect(nameValue(), 'Updated outside Studio');
    final playlist = find.descendant(
      of: choices,
      matching: find.text('Plex playlist'),
    );
    expect(Focus.of(tester.element(playlist)).hasFocus, isFalse);
  });

  testWidgets('desktop Studio fields still edit directly on focus', (
    tester,
  ) async {
    final controller = _RecordingSaveController(
      scenario: _studioGenreScenario(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _studio(controller, ChannelStudioMode.createCustom),
    );
    await _settleAirCheck(tester);
    final name = find.byKey(const Key('studio-name'));
    _studioEditable(tester, name).widget.focusNode.requestFocus();
    await tester.pumpAndSettle();
    _expectStudioFieldEditing(tester, name);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Channel name');

    await _openStudioFilter(tester, 'genre');
    _expectStudioFieldEditing(
      tester,
      find.descendant(
        of: find.byKey(const Key('studio-filter-picker-genre')),
        matching: find.byType(TextField),
      ),
    );
  });
}

void _studioTvTest(String name, WidgetTesterCallback body) {
  testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

LineupScenario _studioGenreScenario({int extraGenres = 0}) => LineupScenario(
  libraries: const [
    PlexLibrary(id: 'movies', title: 'Movies', type: PlexLibraryType.movie),
  ],
  selectedLibraryIds: {'movies'},
  availableMedia: [
    _media('drama', libraryId: 'movies', genres: ['Drama']),
    _media('comedy', libraryId: 'movies', genres: ['Comedy']),
    for (var index = 0; index < extraGenres; index++)
      _media('genre-$index', libraryId: 'movies', genres: ['Genre $index']),
  ],
);

Future<void> _studioKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

EditableTextState _studioEditable(WidgetTester tester, Finder field) =>
    tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );

FocusNode _studioFieldNavigation(WidgetTester tester, Finder field) => tester
    .widget<LineupTextFieldActivation>(
      find.ancestor(
        of: field,
        matching: find.byType(LineupTextFieldActivation),
      ),
    )
    .focusNode!;

void _expectStudioFieldNavigating(WidgetTester tester, Finder field) {
  expect(
    _studioFieldNavigation(tester, field).hasPrimaryFocus,
    isTrue,
    reason: 'primary=${FocusManager.instance.primaryFocus}',
  );
  expect(_studioEditable(tester, field).widget.focusNode.hasFocus, isFalse);
  expect(tester.testTextInput.isVisible, isFalse);
}

void _expectStudioFieldEditing(WidgetTester tester, Finder field) {
  expect(
    _studioEditable(tester, field).widget.focusNode.hasPrimaryFocus,
    isTrue,
    reason: 'primary=${FocusManager.instance.primaryFocus}',
  );
  expect(tester.testTextInput.isVisible, isTrue);
}

double _studioScrollOffset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const Key('studio-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position
    .pixels;

void _expectIntersectsViewport(
  WidgetTester tester,
  Finder finder,
  Size viewport,
) {
  expect((Offset.zero & viewport).overlaps(_drawnRect(tester, finder)), isTrue);
}

void _expectFitsHorizontally(
  WidgetTester tester,
  Finder finder,
  Size viewport,
) {
  final rect = _drawnRect(tester, finder);
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(viewport.width));
}

Future<void> _revealStudioPreview(WidgetTester tester) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    final viewport = tester.getRect(find.byKey(const Key('studio-scroll')));
    final panel = tester.getRect(find.byKey(const Key('channel-air-check')));
    final delta = panel.bottom > viewport.bottom + .1
        ? viewport.bottom - panel.bottom
        : panel.top < viewport.top - .1
        ? viewport.top - panel.top
        : 0.0;
    if (delta.abs() <= .1) return;
    await tester.dragFrom(
      Offset(viewport.left + 2, viewport.center.dy),
      Offset(0, delta),
      touchSlopY: 0,
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _openStudioFilter(
  WidgetTester tester,
  String criterion, {
  bool browse = false,
}) async {
  final add = find.byKey(
    Key('studio-${browse ? 'browse' : 'library'}-add-filter'),
  );
  await tester.ensureVisible(add);
  await tester.tap(add);
  await tester.pumpAndSettle();
  final field = find.byKey(Key('studio-filter-$criterion'));
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
}

Future<void> _chooseDropdown(
  WidgetTester tester,
  String key,
  String value,
) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Future<void> _selectStudioStage(WidgetTester tester, String key) async {
  final stage = find.byKey(Key(key));
  await tester.ensureVisible(stage);
  await tester.tap(stage);
  await tester.pump();
}

Future<void> _settleAirCheck(WidgetTester tester) async {
  await tester.pump(channelAirCheckDebounce);
  await tester.pumpAndSettle();
}

Widget _studio(
  FixtureController controller,
  ChannelStudioMode mode, {
  Channel? channel,
  Key? studioKey,
  DateTime Function()? clock,
  TextScaler? textScaler,
  ThemeData? theme,
  bool disableAnimations = false,
  DeviceProfile profile = desktopProfile,
}) => MaterialApp(
  theme: theme,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: textScaler, disableAnimations: disableAnimations),
    child: DeviceProfileScope(
      profile: profile,
      child: LineupCanvas(child: child!),
    ),
  ),
  home: Scaffold(
    body: ChannelStudioView(
      key: studioKey ?? UniqueKey(),
      controller: controller,
      mode: mode,
      channel: channel,
      onBack: (_) async {},
      onSaved: (_) {},
      onDuplicate: (_) {},
      onOpenGenerateLineup: () async {},
      onTune: (_) async => false,
      clock: clock,
    ),
  ),
);

ChannelItem _itemForHealth(int index) => ChannelItem(
  id: 'program-$index',
  title: 'Program $index',
  duration: const Duration(minutes: 30),
);

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextFormField>(find.byKey(Key(key))).controller!.text;

String _testTime(DateTime value) =>
    const DefaultMaterialLocalizations().formatTimeOfDay(
      TimeOfDay.fromDateTime(value),
      alwaysUse24HourFormat: false,
    );

PlexMediaItem _media(
  String id, {
  String? title,
  String? libraryId,
  String type = 'movie',
  String? showTitle,
  String? showThumb,
  String? summary,
  List<String> genres = const [],
  List<String> collections = const [],
  List<String> actors = const [],
  List<String> directors = const [],
  String? studio,
  int? year,
  DateTime? addedAt,
  bool viewed = false,
  String? thumbPath,
  Duration duration = const Duration(minutes: 30),
  int? seasonNumber,
  int? episodeNumber,
}) => PlexMediaItem(
  id: id,
  title: title ?? id,
  type: type,
  duration: duration,
  libraryId: libraryId,
  grandparentTitle: showTitle,
  grandparentThumbPath: showThumb,
  summary: summary,
  thumbPath: thumbPath,
  parts: [PlexMediaPart(path: '/$id')],
  genres: genres,
  collections: collections,
  actors: actors,
  directors: directors,
  studio: studio,
  year: year,
  addedAt: addedAt,
  viewed: viewed,
  seasonNumber: seasonNumber,
  episodeNumber: episodeNumber,
);

PlexPlaylist _playlist(String id) => PlexPlaylist(
  id: id,
  title: 'Playlist $id',
  items: [_media('$id-item', type: 'episode', showTitle: 'Playlist show')],
);

Channel _channel({
  required String id,
  required int number,
  required String name,
  String? builderKey,
  ContentSource source = const LibrarySource(
    libraryId: 'movies',
    libraryType: PlexLibraryType.movie,
  ),
  PlaybackMode mode = PlaybackMode.sequential,
  int? blockSize,
}) => Channel(
  id: id,
  number: number,
  name: name,
  source: source,
  playbackMode: mode,
  anchor: DateTime.utc(2026),
  shuffleSeed: number,
  blockSize: blockSize,
  builderKey: builderKey,
);

class _ArtworkController extends _RecordingSaveController {
  _ArtworkController({super.scenario});

  static final posterBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  final responses = <Uri, Future<Uint8List?>>{};

  @override
  Future<Uint8List?> programArtworkForPath(
    Uri path, {
    required int width,
    required int height,
  }) => responses[path] ?? Future.value(posterBytes);
}

class _FailingSaveController extends FixtureController {
  _FailingSaveController({super.scenario});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      _testSchedule(channel, this);

  @override
  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) => Future.error(StateError('synthetic save failure'));
}

class _BlockingSaveController extends FixtureController {
  _BlockingSaveController({super.scenario});

  final release = Completer<void>();
  int saveCalls = 0;
  final saveRequests = <Channel>[];
  Channel? attempted;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      _testSchedule(channel, this);

  @override
  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) async {
    saveCalls++;
    saveRequests.add(channel);
    attempted = channel;
    await release.future;
    throw StateError('synthetic save failure');
  }
}

class _RecordingSaveController extends FixtureController {
  _RecordingSaveController({super.scenario});

  Completer<void>? saveGate;
  Channel? saved;
  Channel? expectedBase;
  Channel? loaded;
  Object? scheduleFailure;
  Object? nextScheduleFailure;
  int generation = 0;

  @override
  int get contentGeneration => generation;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async {
    loaded = channel;
    if (scheduleFailure case final failure?) {
      // The fixture injects arbitrary failures to exercise propagation.
      // ignore: only_throw_errors
      throw failure;
    }
    if (nextScheduleFailure case final failure?) {
      nextScheduleFailure = null;
      // The fixture injects arbitrary failures to exercise propagation.
      // ignore: only_throw_errors
      throw failure;
    }
    return _testSchedule(channel, this);
  }

  @override
  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) async {
    if (saveGate case final gate?) await gate.future;
    saved = channel;
    this.expectedBase = expectedBase;
    return channel;
  }
}

class _ControlledStudioController extends FixtureController {
  _ControlledStudioController({super.scenario});

  final pending = <_StudioScheduleCall>[];
  Channel? saved;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) {
    final completer = Completer<ScheduleIndex>();
    pending.add(_StudioScheduleCall(channel, completer));
    return completer.future;
  }

  void completeNext({bool noContent = false}) {
    final call = pending.removeAt(0);
    if (noContent) {
      call.completer.completeError(
        const ScheduleBuildException(ScheduleFailureReason.noContent),
      );
      return;
    }
    call.completer.complete(
      buildSchedule(
        (call.channel.source as ManualSource).items,
        mode: call.channel.playbackMode,
        seed: call.channel.shuffleSeed,
        blockSize: call.channel.blockSize ?? 3,
      ),
    );
  }

  @override
  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) async {
    saved = channel;
    return channel;
  }
}

class _StudioScheduleCall {
  const _StudioScheduleCall(this.channel, this.completer);

  final Channel channel;
  final Completer<ScheduleIndex> completer;
}

class _RealSaveController extends FixtureController {
  _RealSaveController({super.scenario, super.scheduleClock});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      _testSchedule(channel, this);
}

class _ProgramRequestsController extends _RecordingSaveController {
  _ProgramRequestsController({super.scenario});

  int loads = 0;
  int scans = 0;
  int inventoryReads = 0;
  final artwork = <({Uri path, int width})>[];

  @override
  get playableInventory {
    inventoryReads++;
    return super.playableInventory;
  }

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) {
    loads++;
    return super.loadScheduleFor(channel);
  }

  @override
  Future<bool> scanLibraries(Set<String> ids, {bool retryFailedOnly = false}) {
    scans++;
    return super.scanLibraries(ids, retryFailedOnly: retryFailedOnly);
  }

  @override
  Future<Uint8List?> programArtworkForPath(
    Uri path, {
    required int width,
    required int height,
  }) async {
    artwork.add((path: path, width: width));
    return null;
  }
}

class _CountingInventoryController extends _RecordingSaveController {
  _CountingInventoryController({super.scenario});

  int playableInventoryReads = 0;

  @override
  ({
    List<PlexMediaItem> media,
    List<PlexPlaylist> playlists,
    Map<String, PlexMediaItem> byId,
  })
  get playableInventory {
    playableInventoryReads++;
    return super.playableInventory;
  }
}

class _ShellTuneController extends FixtureController {
  _ShellTuneController({super.scenario});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async => buildSchedule(
    (channel.source as ManualSource).items,
    mode: channel.playbackMode,
    seed: channel.shuffleSeed,
  );

  @override
  LineupPlaybackRequest playbackFor(String itemId) =>
      LineupPlaybackRequest.parts([
        LineupPlaybackPart(
          uri: Uri.parse('https://media.test/$itemId'),
          duration: const Duration(hours: 24),
        ),
      ]);
}

class _AgreementController extends FixtureController {
  _AgreementController({super.scenario});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async => buildSchedule(
    (channel.source as ManualSource).items,
    mode: channel.playbackMode,
    seed: channel.shuffleSeed,
    blockSize: channel.blockSize ?? 3,
  );

  @override
  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) async {
    fixtureActor.replaceChannels([channel]);
    notifyListeners();
    return channel;
  }

  @override
  LineupPlaybackRequest playbackFor(String itemId) =>
      LineupPlaybackRequest.parts([
        LineupPlaybackPart(
          uri: Uri.parse('https://media.test/$itemId'),
          duration: const Duration(minutes: 30),
        ),
      ]);
}

class _AgreementPlayer extends FixturePlayer {
  Uri? loaded;

  @override
  Future<void> load(
    Uri media, {
    String? plexToken,
    int? generation,
    bool startPaused = false,
    Duration? startPosition,
    LoadKind kind = LoadKind.direct,
    NativeSessionPlaylist? sessionPlaylist,
  }) async {
    loaded = media;
    await super.load(media, plexToken: plexToken, generation: generation);
  }
}

class _ExpectedBaseController extends FixtureController {
  _ExpectedBaseController({super.scenario});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      _testSchedule(channel, this);

  @override
  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) async {
    final current = channels.where((item) => item.id == channel.id).firstOrNull;
    if (!canonicalChannelValueEquals(
      current?.toJson(),
      expectedBase?.toJson(),
    )) {
      throw const FormatException('Channel has changed');
    }
    fixtureActor.replaceChannels([channel]);
    notifyListeners();
    return channel;
  }
}

class _HealthController extends FixtureController {
  _HealthController({super.scenario});

  int requests = 0;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async {
    requests++;
    return buildSchedule(
      (channel.source as ManualSource).items,
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      blockSize: channel.blockSize ?? 3,
    );
  }
}

class _CountingHealthChannel extends Channel {
  _CountingHealthChannel()
    : _publishedSnapshot = false,
      super(
        id: 'counting-health',
        number: 1,
        name: 'Counting Health',
        source: ManualSource([_itemForHealth(1)]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026),
        shuffleSeed: 1,
      );

  _CountingHealthChannel._snapshot(Channel frozen)
    : _publishedSnapshot = true,
      super(
        id: frozen.id,
        number: frozen.number,
        name: frozen.name,
        source: frozen.source,
        playbackMode: frozen.playbackMode,
        anchor: frozen.anchor,
        shuffleSeed: frozen.shuffleSeed,
        blockSize: frozen.blockSize,
        builderKey: frozen.builderKey,
        includeSpecials: frozen.includeSpecials,
        scheduleVersion: frozen.scheduleVersion,
        scheduleTransition: frozen.scheduleTransition,
      );

  final bool _publishedSnapshot;

  @override
  Channel immutableCopy() => _publishedSnapshot
      ? this
      : _CountingHealthChannel._snapshot(super.immutableCopy());

  int serializations = 0;

  @override
  Map<String, Object?> toJson() {
    serializations++;
    return super.toJson();
  }
}

class _ScheduleFailureController extends FixtureController {
  _ScheduleFailureController(this.failure, {super.scenario});

  final Object failure;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) =>
      Future.error(failure);
}

class _ControlledHealthController extends FixtureController {
  _ControlledHealthController({super.scenario});

  final pending = <_HealthCall>[];
  final _activeById = <String, int>{};
  int generation = 0;
  int requests = 0;
  int maximumActive = 0;
  bool failSynchronously = false;

  @override
  int get contentGeneration => generation;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) {
    requests++;
    if (failSynchronously) throw StateError('synchronous health failure');
    final completer = Completer<ScheduleIndex>();
    final call = _HealthCall(channel, completer);
    pending.add(call);
    _activeById.update(channel.id, (value) => value + 1, ifAbsent: () => 1);
    maximumActive = maximumActive < pending.length
        ? pending.length
        : maximumActive;
    void finished() {
      final remaining = _activeById[channel.id]! - 1;
      if (remaining == 0) {
        _activeById.remove(channel.id);
      } else {
        _activeById[channel.id] = remaining;
      }
    }

    return completer.future.whenComplete(finished);
  }

  void complete(String id, {Object? error}) {
    final call = pending.firstWhere((item) => item.channel.id == id);
    pending.remove(call);
    if (error != null) {
      call.completer.completeError(error);
    } else {
      call.completer.complete(
        buildSchedule(
          (call.channel.source as ManualSource).items,
          mode: call.channel.playbackMode,
          seed: call.channel.shuffleSeed,
          blockSize: call.channel.blockSize ?? 3,
        ),
      );
    }
  }

  void completePending() {
    for (final call in [...pending]) {
      if (pending.contains(call)) complete(call.channel.id);
    }
  }

  void resetMeasurements() {
    pending.clear();
    requests = 0;
    maximumActive = 0;
  }
}

class _HealthCall {
  const _HealthCall(this.channel, this.completer);

  final Channel channel;
  final Completer<ScheduleIndex> completer;
}

DateTime _staggeredPreviewAnchor(
  Channel channel,
  FixtureController controller,
  DateTime createdAt,
) => staggeredChannelAnchor(
  channel: channel,
  content: resolveContent(
    channel.source,
    controller.playableInventory.media,
    controller.playableInventory.playlists,
  ),
  createdAt: createdAt,
);

ScheduleIndex _testSchedule(Channel channel, FixtureController controller) =>
    buildSchedule(
      resolveContent(
        channel.source,
        controller.availableMedia,
        controller.availablePlaylists,
      ),
      mode: channel.playbackMode,
      seed: channel.shuffleSeed,
      blockSize: channel.blockSize ?? 3,
      includeSpecials: channel.includeSpecials,
      scheduleVersion: channel.scheduleVersion,
    );

class _RecoveryHarness extends StatefulWidget {
  const _RecoveryHarness({
    required this.controller,
    required this.channel,
    required this.onLeft,
  });

  final FixtureController controller;
  final Channel channel;
  final VoidCallback onLeft;

  @override
  State<_RecoveryHarness> createState() => _RecoveryHarnessState();
}

class _RecoveryHarnessState extends State<_RecoveryHarness> {
  var open = true;

  @override
  Widget build(BuildContext context) => MaterialApp(
    builder: _studioDesktopCanvasBuilder,
    home: Scaffold(
      body: open
          ? ChannelStudioView(
              controller: widget.controller,
              mode: ChannelStudioMode.editCustom,
              channel: widget.channel,
              onBack: (_) async {
                widget.onLeft();
                setState(() => open = false);
              },
              onSaved: (_) {},
              onDuplicate: (_) {},
              onOpenGenerateLineup: () async {
                widget.onLeft();
                setState(() => open = false);
                await widget.controller.enterChannelSetup();
              },
              onTune: (_) async => false,
            )
          : const SizedBox.shrink(),
    ),
  );
}

Future<void> _choosePlayback(WidgetTester tester, String label) async {
  final field = find.byKey(const Key('studio-playback-order'));
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Rect _drawnRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

Size _drawnSize(WidgetTester tester, Finder finder) =>
    _drawnRect(tester, finder).size;

class _DelayedStudioPlayer extends FixturePlayer {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> load(
    Uri media, {
    String? plexToken,
    int? generation,
    bool startPaused = false,
    Duration? startPosition,
    LoadKind kind = LoadKind.direct,
    NativeSessionPlaylist? sessionPlaylist,
  }) async {
    await super.load(media, plexToken: plexToken, generation: generation);
    started.complete();
    await release.future;
    emit(const PlayerStatus(state: PlayerState.playing, message: 'Playing'));
  }
}

class _SizedArtworkController extends _RecordingSaveController {
  _SizedArtworkController({super.scenario});
  final artworkRequests = <(Uri, int, int)>[];
  @override
  Future<Uint8List?> programArtworkForPath(
    Uri path, {
    required int width,
    required int height,
  }) async {
    artworkRequests.add((path, width, height));
    return null;
  }
}
