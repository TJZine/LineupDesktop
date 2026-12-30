import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lineup_desktop/app/channel_setup_view.dart';
import 'package:lineup_desktop/app/channel_setup/library_step.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/lineup_shell.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/playback/native_player_factory.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

import '../support/test_doubles.dart';
import '../support/device_profile_test_support.dart';

void main() {
  for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
    testWidgets(
      'changed selection shows failed scan facts before and after saved-scope restart at $size',
      (tester) async {
        final fixture = await _ScanFixture.restored(savedLibraryIds: {'first'});
        addTearDown(fixture.controller.dispose);
        await _showSetup(tester, fixture, size: size);
        final previous = fixture.store.state;
        final previousMedia = fixture.controller.availableMedia;
        fixture.failedLibraries.add('second');
        fixture.itemReads.clear();
        await tester.tap(find.byKey(const ValueKey('library-row-second')));
        await _settleScan(tester, fixture.controller);
        await tester.tap(find.byKey(const ValueKey('scan-again-libraries')));
        await _settleScan(tester, fixture.controller);

        expect(fixture.itemReads.toSet(), _libraries);
        expect(fixture.controller.error, isNotNull);
        expect(fixture.store.state, same(previous));
        expect(fixture.controller.availableMedia, same(previousMedia));
        expect(fixture.controller.libraryScanReadyIds, {'first'});
        expect(fixture.controller.libraryScanRetryIds, {'second'});
        expect(
          fixture.controller.libraryScanFacts['second']?.status,
          LibraryScanStatus.transientFailure,
        );
        final retry = find.byKey(const ValueKey('retry-library-second'));
        expect(retry, findsOneWidget);
        expect(find.text('Couldn’t scan'), findsOneWidget);
        fixture.itemReads.clear();
        await tester.tap(retry);
        await _settleScan(tester, fixture.controller);
        expect(fixture.itemReads, ['second']);
        expect(retry, findsOneWidget);
        expect(fixture.store.state, same(previous));

        fixture.failedLibraries.clear();
        await tester.tap(retry);
        await _settleScan(tester, fixture.controller);
        expect(find.text('Choose channels'), findsOneWidget);
        expect(fixture.controller.selectedLibraryIds, _libraries);

        // Restart the same saved selection with the same service failure. Both
        // paths must expose the failed row, without installing controller facts.
        await tester.pumpWidget(const SizedBox.shrink());
        final restarted = (await tester.runAsync(
          () => _ScanFixture.restored(
            failedLibraryIds: {'second'},
            initialState: fixture.store.state,
          ),
        ))!;
        addTearDown(restarted.controller.dispose);
        await _showSetup(tester, restarted, size: size);
        expect(
          restarted.controller.libraryScanFacts['second']?.status,
          LibraryScanStatus.transientFailure,
        );
        expect(retry, findsOneWidget);
        expect(find.text('Couldn’t scan'), findsOneWidget);
      },
    );
  }

  testWidgets('a successful row retry updates the confirmed selection count', (
    tester,
  ) async {
    final fixture = await _ScanFixture.restored(savedLibraryIds: {'first'});
    addTearDown(fixture.controller.dispose);
    await _showSetup(tester, fixture);
    fixture.failedLibraries.add('second');
    await tester.tap(find.byKey(const ValueKey('library-row-second')));
    await _settleScan(tester, fixture.controller);
    await tester.tap(find.byKey(const ValueKey('scan-again-libraries')));
    await _settleScan(tester, fixture.controller);
    expect(find.text('1 usable library selected'), findsOneWidget);
    expect(find.text('Only first will be used.'), findsOneWidget);

    fixture.failedLibraries.clear();
    final step = tester.widget<SetupLibraryStep>(find.byType(SetupLibraryStep));
    // Observe the completed count on Choose libraries before auto-advance.
    unawaited(
      step.onScan(retryLibraryIds: {'second'}, advanceWhenReady: false),
    );
    await _settleScan(tester, fixture.controller);

    expect(find.text('2 usable libraries selected'), findsOneWidget);
    expect(find.text('Only first and second will be used.'), findsOneWidget);
    expect(find.byKey(const ValueKey('retry-library-second')), findsNothing);
  });

  testWidgets(
    'failed reentry rescan retries real library reads before advancing',
    (tester) async {
      final fixture = await _ScanFixture.restored();
      addTearDown(fixture.controller.dispose);
      final previous = fixture.store.state;
      await _showSetup(tester, fixture);
      fixture.failedLibraries.addAll(_libraries);
      await tester.tap(find.byKey(const ValueKey('scan-again-libraries')));
      await _settleScan(tester, fixture.controller);

      expect(fixture.controller.libraryScanReadyIds, _libraries);
      expect(fixture.store.state, same(previous));
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isFalse,
      );
      fixture.itemReads.clear();
      await tester.tap(find.byKey(const ValueKey('scan-again-libraries')));
      await _settleScan(tester, fixture.controller);

      expect(fixture.itemReads.toSet(), _libraries);
      expect(find.byType(UpstreamChannelSetupView), findsOneWidget);
      expect(find.text('Choose channels'), findsNothing);
      expect(fixture.controller.error, isNotNull);
      expect(fixture.controller.libraryScanReadyIds, _libraries);
      expect(fixture.controller.libraryScanRetryIds, _libraries);
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isFalse,
      );
      expect(fixture.store.state, same(previous));

      fixture.failedLibraries.clear();
      fixture.revision = 'recovered';
      fixture.itemReads.clear();
      await tester.tap(find.byKey(const ValueKey('scan-again-libraries')));
      await _settleScan(tester, fixture.controller);

      expect(fixture.itemReads.toSet(), _libraries);
      // Scan again intentionally stays on Libraries; Continue commits the same
      // selected ready inventory after the removed redundant retry action.
      await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
      await tester.pumpAndSettle();
      expect(find.text('Choose channels'), findsOneWidget);
      expect(fixture.controller.error, isNull);
      expect(fixture.controller.libraryScanRetryIds, isEmpty);
      expect(
        fixture.controller.availableMedia.every(
          (item) => item.id.contains('recovered'),
        ),
        isTrue,
      );
      expect(fixture.store.savedStates.length, greaterThan(1));
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isTrue,
      );
    },
  );

  test(
    'mixed rescan keeps fresh successes and retries only failed reads',
    () async {
      final fixture = await _ScanFixture.restored();
      addTearDown(fixture.controller.dispose);
      final previous = fixture.store.state;
      fixture.revision = 'fresh';
      fixture.failedLibraries.add('second');
      await fixture.controller.scanLibraries(_libraries);
      expect(fixture.controller.libraryScanReadyIds, _libraries);
      expect(fixture.store.state, same(previous));
      expect(
        fixture.controller.availableMedia.every(
          (item) => item.id.contains('original'),
        ),
        isTrue,
      );

      fixture.itemReads.clear();
      fixture.failedLibraries.clear();
      fixture.revision = 'recovered';
      await fixture.controller.scanLibraries(_libraries, retryFailedOnly: true);
      expect(fixture.itemReads, ['second']);
      expect(await fixture.controller.commitLibraryScan(_libraries), isTrue);
      expect(fixture.controller.availableMedia.map((item) => item.id), [
        for (var index = 0; index < 5; index++) 'first-fresh-$index',
        for (var index = 0; index < 5; index++) 'second-recovered-$index',
      ]);
      expect(fixture.controller.libraryScanRetryIds, isEmpty);
    },
  );

  testWidgets(
    'recovering one row does not auto-advance with another retained failure',
    (tester) async {
      final fixture = await _ScanFixture.restored();
      addTearDown(fixture.controller.dispose);
      await _showSetup(tester, fixture);
      fixture.failedLibraries.addAll(_libraries);
      await tester.tap(find.byKey(const ValueKey('scan-again-libraries')));
      await _settleScan(tester, fixture.controller);
      fixture.failedLibraries.remove('first');
      fixture.itemReads.clear();
      // Exercise the row-scan command even though retained ready rows do not
      // render a per-row Retry button. The footer is exercised above.
      final step = tester.widget<SetupLibraryStep>(
        find.byType(SetupLibraryStep),
      );
      unawaited(step.onScan(retryLibraryIds: {'first'}));
      await _settleScan(tester, fixture.controller);
      expect(fixture.itemReads, ['first']);
      expect(fixture.controller.error, isNull);
      expect(fixture.controller.libraryScanRetryIds, {'second'});
      expect(find.text('Choose channels'), findsNothing);
      expect(
        find.byKey(const ValueKey('continue-ready-libraries')),
        findsOneWidget,
      );
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isFalse,
      );

      await tester.tap(find.byKey(const ValueKey('continue-ready-libraries')));
      await _settleScan(tester, fixture.controller);
      expect(find.text('Choose channels'), findsOneWidget);
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isFalse,
      );
    },
  );

  test(
    'cancelled refresh retries unfinished work and preserves completed reads',
    () async {
      final fixture = await _ScanFixture.restored();
      addTearDown(fixture.controller.dispose);
      final started = Completer<void>();
      final release = Completer<void>();
      final firstFinished = Completer<void>();
      var firstStarted = false;
      fixture.controller.addListener(() {
        final status = fixture.controller.libraryScanFacts['first']?.status;
        if (status == LibraryScanStatus.scanning) firstStarted = true;
        if (firstStarted &&
            !firstFinished.isCompleted &&
            status == LibraryScanStatus.complete) {
          firstFinished.complete();
        }
      });
      fixture.revision = 'fresh';
      fixture.beforeRead = (id) async {
        if (id == 'second') {
          started.complete();
          await release.future;
        }
      };
      final refreshing = fixture.controller.scanLibraries(_libraries);
      await started.future;
      await firstFinished.future.timeout(const Duration(seconds: 2));
      fixture.controller.cancelLibraryScan();
      release.complete();
      expect(await refreshing, isFalse);
      expect(fixture.controller.libraryScanReadyIds, _libraries);
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isFalse,
      );

      fixture.beforeRead = null;
      fixture.itemReads.clear();
      fixture.revision = 'recovered';
      await fixture.controller.scanLibraries(_libraries, retryFailedOnly: true);
      expect(fixture.itemReads, ['second']);
      expect(await fixture.controller.commitLibraryScan(_libraries), isTrue);
      expect(fixture.controller.availableMedia.first.id, 'first-fresh-0');
      expect(fixture.controller.availableMedia.last.id, 'second-recovered-4');
    },
  );

  test(
    'catalog failure retries only catalog after fresh library reads',
    () async {
      final fixture = await _ScanFixture.restored(requiredPlaylist: true);
      addTearDown(fixture.controller.dispose);
      fixture.revision = 'fresh';
      fixture.catalogUnavailable = true;
      await fixture.controller.scanLibraries(_libraries);
      expect(fixture.controller.error, isNotNull);
      expect(fixture.controller.libraryScanReadyIds, _libraries);
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isFalse,
      );

      fixture.itemReads.clear();
      final catalogReads = fixture.catalogReads;
      fixture.catalogUnavailable = false;
      await fixture.controller.scanLibraries(_libraries, retryFailedOnly: true);
      expect(fixture.itemReads, isEmpty);
      expect(fixture.catalogReads, catalogReads + 1);
      expect(await fixture.controller.commitLibraryScan(_libraries), isTrue);
      expect(
        fixture.controller.availableMedia.every(
          (item) => item.id.contains('fresh'),
        ),
        isTrue,
      );
      expect(
        fixture.controller.isGeneratedSourceConfirmedGone(_missing),
        isTrue,
      );
    },
  );

  for (final (outcome, notice) in [
    (
      LibraryScanStatus.transientFailure,
      'Library loading failed. The last usable programming and this draft were preserved.',
    ),
    (
      LibraryScanStatus.cancelled,
      'Library loading was cancelled. The last usable programming and this draft were preserved.',
    ),
  ]) {
    testWidgets('a generated channel names a ${outcome.name} refresh over '
        'the programs it left', (tester) async {
      final fixture = await _ScanFixture.restored(
        channels: [_generated, _missing, _noMatch],
      );
      addTearDown(fixture.controller.dispose);
      final controller = fixture.controller;
      expect(controller.libraryRefreshStatus, LibraryScanStatus.complete);
      final media = controller.availableMedia;
      await controller.enterChannelSetup();
      await tester.runAsync(
        () => outcome == LibraryScanStatus.cancelled
            ? fixture.cancelScan()
            : fixture.failScan(),
      );
      controller.cancelChannelSetup();
      expect(controller.stage, SetupStage.ready);
      expect(controller.availableMedia, same(media));
      expect(controller.libraryScanStatus, LibraryScanStatus.complete);
      expect(controller.libraryRefreshStatus, outcome);

      final requests = fixture.requests;
      await _showGenerated(tester, controller, _generated);
      expect(find.text(notice), findsOneWidget);
      expect(find.text('5 matching programs'), findsOneWidget);
      expect(find.text('first-original-0'), findsWidgets);
      for (final channel in [_missing, _noMatch]) {
        await _showGenerated(tester, controller, channel);
        expect(find.text(notice), findsOneWidget);
        for (final absence in [
          'No programs match',
          'has no playable programs',
          'unavailable',
          'No usable programming',
        ]) {
          expect(find.textContaining(absence), findsNothing);
        }
      }
      expect(fixture.requests, requests);

      await tester.runAsync(() => controller.scanLibraries(_libraries));
      await tester.pump();
      expect(controller.libraryRefreshStatus, LibraryScanStatus.complete);
      expect(find.text(notice), findsNothing);
      expect(find.text('No programs match.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final (failure, affected) in [
    ('playlist', {'playlist', 'playlist mix'}),
    ('collection', {'collection', 'collection mix'}),
    // Without the list, no collection of the library is known.
    ('collection list', {'collection', 'collection mix', 'other collection'}),
  ]) {
    testWidgets('a failed $failure marks only the generated channels that '
        'use it', (tester) async {
      const notice =
          'Library loading failed. The last usable programming and this draft were preserved.';
      const sources = {
        'library': LibrarySource(
          libraryId: 'first',
          libraryType: PlexLibraryType.movie,
        ),
        'playlist': _playlist,
        'playlist mix': _playlistMix,
        'collection': _collection,
        'collection mix': _collectionMix,
        'other collection': _otherCollection,
      };
      final fixture = await _ScanFixture.restored(
        channels: [
          for (final (index, MapEntry(:key, :value)) in sources.entries.indexed)
            _builderChannel(key, index + 2, value),
        ],
      );
      addTearDown(fixture.controller.dispose);
      final controller = fixture.controller;
      final media = controller.availableMedia;
      final channels = controller.channels;
      await controller.enterChannelSetup();
      fixture
        ..playlistFails = failure == 'playlist'
        ..collectionFails = failure == 'collection'
        ..collectionListFails = failure == 'collection list';
      await tester.runAsync(() => controller.scanLibraries(_libraries));
      expect(controller.libraryScanStatus, LibraryScanStatus.complete);
      expect(controller.libraryRefreshStatus, LibraryScanStatus.complete);
      controller.cancelChannelSetup();
      expect(controller.availableMedia, same(media));

      final requests = fixture.requests;
      Future<Set<String>> marked() async {
        final names = <String>{};
        for (final channel in channels) {
          await _showGenerated(tester, controller, channel);
          expect(find.textContaining('matching program'), findsOneWidget);
          expect(find.textContaining('unavailable'), findsNothing);
          if (find.text(notice).evaluate().isNotEmpty) names.add(channel.name);
        }
        return names;
      }

      expect(await marked(), affected);
      expect(fixture.requests, requests);

      fixture
        ..playlistFails = false
        ..collectionFails = false
        ..collectionListFails = false;
      await tester.runAsync(() => controller.scanLibraries(_libraries));
      expect(await marked(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test(
    'keeping a failed refresh keeps its outcome until it is replaced',
    () async {
      final fixture = await _ScanFixture.restored();
      addTearDown(fixture.controller.dispose);
      final controller = fixture.controller;
      await fixture.failScan();
      expect(await controller.commitLibraryScan(_libraries), isTrue);
      expect(controller.libraryScanStatus, LibraryScanStatus.complete);
      expect(
        controller.libraryRefreshStatus,
        LibraryScanStatus.transientFailure,
      );

      // A retry that reads one library leaves the other one's older programs.
      fixture.failedLibraries.add('second');
      await controller.scanLibraries(_libraries, retryFailedOnly: true);
      expect(await controller.commitLibraryScan(_libraries), isTrue);
      expect(controller.libraryScanStatus, LibraryScanStatus.complete);
      expect(
        controller.libraryRefreshStatus,
        LibraryScanStatus.transientFailure,
      );
      expect(await controller.commitLibraryScan({'first'}), isTrue);
      expect(controller.libraryRefreshStatus, LibraryScanStatus.complete);

      fixture.failedLibraries.clear();
      await fixture.failScan();
      expect(
        controller.libraryRefreshStatus,
        LibraryScanStatus.transientFailure,
      );
      await controller.selectServer(controller.server!);
      expect(controller.libraryRefreshStatus, LibraryScanStatus.complete);
    },
  );

  for (final changeSelection in [true, false]) {
    test(
      'retained retry inventory is retired by ${changeSelection ? 'a different selection' : 'a new server lifetime'}',
      () async {
        final fixture = await _ScanFixture.restored();
        addTearDown(fixture.controller.dispose);
        fixture.revision = 'discarded';
        fixture.failedLibraries.add('second');
        await fixture.controller.scanLibraries(_libraries);
        fixture.failedLibraries.clear();
        fixture.revision = 'current';
        fixture.itemReads.clear();

        if (changeSelection) {
          await fixture.controller.scanLibraries({
            'first',
          }, retryFailedOnly: true);
          expect(fixture.itemReads, ['first']);
          expect(await fixture.controller.commitLibraryScan({'first'}), isTrue);
        } else {
          await fixture.controller.selectServer(fixture.controller.server!);
          expect(fixture.itemReads.toSet(), _libraries);
        }
        expect(
          fixture.controller.availableMedia.every(
            (item) => item.id.contains('current'),
          ),
          isTrue,
        );
      },
    );
  }
}

const _libraries = {'first', 'second'};
Channel _builderChannel(String id, int number, ContentSource source) => Channel(
  id: id,
  number: number,
  name: id,
  builderKey: id,
  source: source,
  playbackMode: PlaybackMode.sequential,
  anchor: DateTime.utc(2026),
  shuffleSeed: 1,
);
final _missing = _builderChannel(
  'missing',
  2,
  const LibrarySource(
    libraryId: 'first',
    libraryType: PlexLibraryType.movie,
    filters: {
      LibraryFilter.genre: ['missing'],
    },
  ),
);
final _generated = _builderChannel(
  'generated',
  3,
  const LibrarySource(libraryId: 'first', libraryType: PlexLibraryType.movie),
);
final _noMatch = _builderChannel(
  'no-match',
  4,
  const LibrarySource(
    libraryId: 'first',
    libraryType: PlexLibraryType.movie,
    filters: {
      LibraryFilter.studio: ['Watched studio'],
    },
    includeWatched: false,
  ),
);

const _playlist = PlaylistSource('saved');
const _playlistMix = MixedSource(
  sources: [
    LibrarySource(libraryId: 'first', libraryType: PlexLibraryType.movie),
    _playlist,
  ],
);
const _collection = LibrarySource(
  libraryId: 'first',
  libraryType: PlexLibraryType.movie,
  filters: {
    LibraryFilter.collection: ['Shelf'],
  },
);
const _collectionMix = MixedSource(
  sources: [
    LibrarySource(libraryId: 'second', libraryType: PlexLibraryType.movie),
    _collection,
  ],
);
const _otherCollection = LibrarySource(
  libraryId: 'first',
  libraryType: PlexLibraryType.movie,
  filters: {
    LibraryFilter.collection: ['Other shelf'],
  },
);

Future<void> _showGenerated(
  WidgetTester tester,
  LineupController controller,
  Channel channel,
) async {
  tester.view
    ..physicalSize = const Size(1280, 720)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = UniqueKey();
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      builder: (context, child) => DeviceProfileScope(
        profile: desktopProfile,
        child: LineupCanvas(child: child!),
      ),
      home: Scaffold(
        // The shell rebuilds its page with the controller.
        body: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => ChannelStudioView(
            key: key,
            controller: controller,
            mode: ChannelStudioMode.inspectGenerated,
            channel: channel,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onTune: (_) async => false,
            clock: () => DateTime.utc(2026, 1, 1, 0, 1),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump(const Duration(seconds: 1));
}

// Stream cancellation in MockClient can complete on the real async queue.
// A scan now waits for that cleanup before publishing failure/readiness. Pump
// both queues until the real controller operation has settled; retain every UI
// and saved-inventory assertion rather than observing an in-flight scan.
Future<void> _settleScan(
  WidgetTester tester,
  LineupController controller,
) async {
  await tester.pumpAndSettle();
  final elapsed = Stopwatch()..start();
  while (controller.busy) {
    if (elapsed.elapsed > const Duration(seconds: 5)) {
      fail('Scan did not settle after transport cleanup.');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _showSetup(
  WidgetTester tester,
  _ScanFixture fixture, {
  Size size = const Size(1920, 1080),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await fixture.controller.enterChannelSetup();
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      builder: LineupCanvas.builder,
      home: LineupShell(
        controller: fixture.controller,
        player: createPlatformNativePlayer(isWindows: false, isMacOS: false),
        profile: desktopProfile,
      ),
    ),
  );
  await _settleScan(tester, fixture.controller);
}

// Only the external service response is controlled. The controller, Plex parser,
// scan state, persistence commands and Setup widgets run their production paths.
class _ScanFixture {
  _ScanFixture({
    required bool requiredPlaylist,
    Set<String> savedLibraryIds = _libraries,
    PersistedState? initialState,
    List<Channel>? channels,
  }) {
    store = MemoryAppStore(
      initial:
          initialState ??
          PersistedState(
            profileId: 'owner',
            selectedServerByProfile: const {'owner': 'server'},
            selectedLibraryIdsByProfileServer: {
              'owner': {'server': savedLibraryIds.toList()},
            },
            channelsByProfileServer: {
              'owner': {
                'server':
                    channels ??
                    [
                      Channel(
                        id: 'saved',
                        number: 1,
                        name: 'Saved',
                        source: requiredPlaylist
                            ? const PlaylistSource('saved')
                            : const LibrarySource(
                                libraryId: 'first',
                                libraryType: PlexLibraryType.movie,
                              ),
                        playbackMode: PlaybackMode.sequential,
                        anchor: DateTime.utc(2026),
                        shuffleSeed: 1,
                        scheduleVersion: currentScheduleVersion,
                      ),
                    ],
              },
            },
          ),
    );
    controller = LineupController(
      store: store,
      credentials: MemoryCredentialStore(accountToken: 'synthetic-account'),
      plex: PlexClient(
        clientIdentifier: 'lineup-scan-regression-abcdefghijklmnop',
        httpClient: MockClient(_respond),
      ),
    );
  }
  static Future<_ScanFixture> restored({
    bool requiredPlaylist = false,
    Set<String> savedLibraryIds = _libraries,
    Set<String> failedLibraryIds = const {},
    PersistedState? initialState,
    List<Channel>? channels,
  }) async {
    final fixture = _ScanFixture(
      requiredPlaylist: requiredPlaylist,
      savedLibraryIds: savedLibraryIds,
      initialState: initialState,
      channels: channels,
    )..failedLibraries.addAll(failedLibraryIds);
    await fixture.controller.initialize();
    expect(
      fixture.controller.stage,
      failedLibraryIds.isEmpty ? SetupStage.ready : SetupStage.servers,
    );
    fixture.itemReads.clear();
    return fixture;
  }

  late final MemoryAppStore store;
  late final LineupController controller;
  final failedLibraries = <String>{};
  final itemReads = <String>[];
  String revision = 'original';
  bool catalogUnavailable = false;
  int catalogReads = 0;
  bool playlistFails = false;
  bool collectionFails = false;
  bool collectionListFails = false;
  Future<void> Function(String id)? beforeRead;
  int requests = 0;

  Future<void> failScan() async {
    failedLibraries.addAll(_libraries);
    await controller.scanLibraries(_libraries);
    failedLibraries.clear();
  }

  Future<void> cancelScan() async {
    final started = Completer<void>();
    final release = Completer<void>();
    beforeRead = (_) async {
      if (!started.isCompleted) started.complete();
      await release.future;
    };
    final scan = controller.scanLibraries(_libraries);
    await started.future;
    controller.cancelLibraryScan();
    release.complete();
    expect(await scan, isFalse);
    beforeRead = null;
  }

  Map<String, Object> _page(List<Object> items) => {
    'MediaContainer': {
      'offset': 0,
      'size': items.length,
      'totalSize': items.length,
      'Metadata': items,
    },
  };
  Map<String, Object> _movie(String id) => {
    'ratingKey': id,
    'title': id,
    'type': 'movie',
    'duration': 1800000,
    if (id.endsWith('-0')) ...{'studio': 'Watched studio', 'viewCount': 1},
    'Media': [
      {
        'Part': [
          {'key': '/library/parts/$id'},
        ],
      },
    ],
  };
  Future<http.Response> _respond(http.Request request) async {
    requests++;
    final path = request.url.path;
    Object body;
    if (path == '/users/account.json') {
      body = {
        'user': {'id': 'owner', 'username': 'Owner'},
      };
    } else if (path == '/api/v2/home/users') {
      body = {
        'User': [
          {'id': 'owner', 'title': 'Owner', 'protected': false},
        ],
      };
    } else if (path == '/api/v2/resources') {
      body = [
        {
          'name': 'Server',
          'clientIdentifier': 'server',
          'provides': 'server',
          'accessToken': 'synthetic-pms',
          'connections': [
            {'uri': 'https://fixture.invalid:32400', 'local': true},
          ],
        },
      ];
    } else if (path == '/identity') {
      body = {
        'MediaContainer': {'machineIdentifier': 'server'},
      };
    } else if (path == '/library/sections') {
      body = {
        'MediaContainer': {
          'size': 2,
          'Directory': [
            for (final id in _libraries)
              {'key': id, 'title': id, 'type': 'movie'},
          ],
        },
      };
    } else if (path.startsWith('/library/sections/')) {
      final id = request.url.pathSegments[2];
      if (request.url.queryParameters['type'] == '18') {
        if (collectionListFails) return http.Response('{}', 503);
        body = _page([
          if (id == 'first')
            for (final title in ['Shelf', 'Other shelf'])
              {'ratingKey': title, 'title': title, 'type': 'collection'},
        ]);
      } else {
        itemReads.add(id);
        await beforeRead?.call(id);
        if (failedLibraries.contains(id)) return http.Response('{}', 503);
        body = _page([
          for (var index = 0; index < 5; index++)
            _movie('$id-$revision-$index'),
        ]);
      }
    } else if (path.startsWith('/library/collections/')) {
      if (collectionFails && request.url.pathSegments[2] == 'Shelf') {
        return http.Response('{}', 503);
      }
      body = _page([
        for (var index = 0; index < 2; index++)
          _movie('first-$revision-$index'),
      ]);
    } else if (path == '/playlists/all') {
      catalogReads++;
      if (catalogUnavailable) return http.Response('{}', 503);
      body = _page([
        {
          'ratingKey': 'saved',
          'title': 'Saved playlist',
          'playlistType': 'video',
        },
      ]);
    } else if (path == '/playlists/saved/items') {
      if (playlistFails) return http.Response('{}', 503);
      body = _page([_movie('playlist-item')]);
    } else {
      throw StateError('Unexpected fixture request: $path');
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
