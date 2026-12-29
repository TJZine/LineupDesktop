// MethodCall.arguments is intentionally dynamic in these protocol fixtures.
// ignore_for_file: avoid_dynamic_calls
// The cancellation fixtures own stream closure through their teardown path.
// ignore_for_file: close_sinks

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/diagnostics/diagnostics.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/native_video_surface.dart';
import 'package:lineup_desktop/playback/now_playing.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/playback/plex_session_clock.dart';
import 'package:lineup_desktop/playback/subtitle_layer.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/playback/method_channel_native_player.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/plex/plex_transcode.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/settings/subtitle_style.dart';
import 'package:lineup_desktop/ui/app_theme.dart';

import '../support/test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const transitionProfile = PlexHomeUser(
    id: 'target',
    name: 'Target',
    protected: true,
  );
  const transitionServer = PlexServer(
    id: 'target',
    name: 'Target',
    connections: [],
  );
  Future<bool> transition(PlayerCoordinator coordinator, String action) =>
      switch (action) {
        'profile' => coordinator.selectProfile(transitionProfile, pin: '1234'),
        'server' => coordinator.selectServer(transitionServer),
        _ => coordinator.logout(),
      };

  for (final action in ['profile', 'server', 'logout']) {
    for (final failure in ['stop failure', 'timeout']) {
      testWidgets(
        '$action $failure blocks mutation and playback until cleanup retry',
        (tester) async {
          final lineup = _AuthorizationLineup()..diagnostics.enabled = true;
          final guide = GuideController(
            lineup: lineup,
            loadSchedule: (channel) async => _schedule(channel),
          );
          final player = _AuthorizationStopPlayer();
          final coordinator = PlayerCoordinator(
            player: player,
            lineup: lineup,
            guide: guide,
            suspendInBackground: true,
          );
          addTearDown(lineup.dispose);
          addTearDown(guide.dispose);
          addTearDown(coordinator.dispose);
          await coordinator.tune('channel-b');
          final loads = player.loads.length;
          final pending = transition(coordinator, action);
          expect(coordinator.authorizationTransitionPending, isTrue);
          expect(lineup.mutations, isEmpty);
          expect(await transition(coordinator, action), isFalse);
          expect(await coordinator.tune('channel-0'), isFalse);
          await coordinator.play();
          await coordinator.loadInitialMedia(
            Uri.parse('https://example.invalid/retired'),
          );
          expect(player.plays, 0);
          expect(player.loads.length, loads);
          if (failure == 'timeout') {
            await tester.pump(const Duration(seconds: 10));
          } else {
            player.stopResults.single.completeError(
              const PlayerUnavailable('Synthetic stop failure.'),
            );
            await tester.pump();
          }
          expect(await pending, isFalse);
          expect(lineup.mutations, isEmpty);
          expect(coordinator.authorizationTransitionPending, isFalse);
          expect(
            coordinator.authorizationTransitionError,
            contains('Playback could not be stopped'),
          );
          expect(coordinator.canRetry, isTrue);
          expect(
            _supportReport(lineup, coordinator),
            contains(
              '(operation=authorization_stop, code=${failure == 'timeout' ? 'stop_timeout' : 'player_unavailable'})',
            ),
          );
          expect(await coordinator.tune('channel-0'), isFalse);
          final background = coordinator.setApplicationForeground(false);
          await coordinator.setApplicationForeground(true);
          expect(player.loads.length, loads);

          final retry = coordinator.retry();
          await tester.pump();
          // Background cleanup can share or retry the failed native stop. Settle
          // every earlier attempt late while the current retry remains pending.
          final currentStop = player.stopResults.last;
          for (final earlier in player.stopResults.take(
            player.stopResults.length - 1,
          )) {
            if (!earlier.isCompleted) earlier.complete();
          }
          await tester.pump();
          expect(coordinator.authorizationTransitionPending, isTrue);
          expect(lineup.mutations, isEmpty);
          currentStop.complete();
          await tester.pump();
          await retry;
          await background;
          expect(coordinator.authorizationTransitionError, isNull);
          expect(lineup.mutations, isEmpty);
          expect(player.loads.length, loads);

          final explicitRetry = transition(coordinator, action);
          player.stopResults.last.complete();
          await tester.pump();
          expect(await explicitRetry, isTrue);
          expect(lineup.mutations, [action]);
          expect(player.loads.length, loads);
        },
      );
    }

    testWidgets(
      '$action stays exclusive through mutation and tolerates fullscreen failure',
      (tester) async {
        final lineup = _AuthorizationLineup()..mutationGate = Completer<void>();
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = _AuthorizationStopPlayer()..failFullscreen = true;
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);
        await coordinator.tune('channel-b');
        final pending = transition(coordinator, action);
        await tester.pump();
        expect(lineup.mutations, isEmpty);
        expect(await coordinator.logout(), isFalse);
        player.stopResults.single.complete();
        await tester.pump();
        expect(lineup.mutations, [action]);
        expect(coordinator.status.state, PlayerState.stopped);
        expect(coordinator.authorizationTransitionPending, isTrue);
        expect(coordinator.authorizationStopPending, isFalse);
        expect(await coordinator.tune('channel-0'), isFalse);
        expect(await coordinator.selectProfile(transitionProfile), isFalse);
        expect(await coordinator.selectServer(transitionServer), isFalse);
        await coordinator.play();
        expect(player.plays, 0);
        lineup.mutationGate!.complete();
        await tester.pump();
        expect(await pending, isTrue);
        expect(coordinator.authorizationTransitionPending, isFalse);
        expect(coordinator.hasPlaybackIntent, isFalse);
      },
    );
  }

  testWidgets(
    'scope reset and tune restore Retry after an authorization stop failure',
    (tester) async {
      final lineup = _AuthorizationLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _AuthorizationStopPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');
      final loadCount = player.loads.length;
      final selection = coordinator.selectServer(transitionServer);
      expect(coordinator.authorizationStopPending, isTrue);
      player.stopResults.single.completeError(
        const PlayerUnavailable('Synthetic stop failure.'),
      );
      expect(await selection, isFalse);
      expect(coordinator.authorizationStopPending, isFalse);
      final error = coordinator.authorizationTransitionError;
      expect(error, contains('Playback could not be stopped'));

      lineup.changeContentScope();
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(coordinator.error, error);
      expect(coordinator.canRetry, isTrue);
      expect(player.stopResults, hasLength(2));
      coordinator.closeOverlay();
      expect(await coordinator.tune('channel-0'), isFalse);
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(coordinator.error, error);
      expect(coordinator.canRetry, isTrue);
      expect(player.loads, hasLength(loadCount));

      final retry = coordinator.retry();
      expect(coordinator.authorizationStopPending, isTrue);
      expect(player.stopResults, hasLength(2));
      player.stopResults.last.complete();
      await retry;
      expect(coordinator.canRetry, isFalse);
      expect(coordinator.error, isNull);
      expect(lineup.mutations, isEmpty);
    },
  );

  for (final lateWork in ['load', 'authorization recovery']) {
    test(
      'authorization transition retires late $lateWork completion',
      () async {
        final recovering = lateWork == 'authorization recovery';
        final lineup = _AuthorizationLineup(
          recoverAuthorization: recovering,
          blockAuthorizationRecovery: recovering,
        );
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = recovering
            ? _SynchronousAuthorizationPlayer()
            : _ControlledPlayer();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);
        if (recovering) {
          addTearDown((player as _SynchronousAuthorizationPlayer).close);
        } else {
          addTearDown(player.dispose);
        }
        final tuning = coordinator.tune('channel-b');
        if (recovering) {
          await lineup.recoveryStarted.future;
        } else {
          await (player as _ControlledPlayer).firstLoadStarted.future;
        }
        expect(
          await coordinator.selectProfile(transitionProfile, pin: '1234'),
          isTrue,
        );
        if (recovering) {
          lineup.finishRecovery.complete();
        } else {
          (player as _ControlledPlayer).releaseFirstLoad.complete();
        }
        expect(await tuning, isFalse);
        expect(lineup.mutations, ['profile']);
        expect(player.loads, hasLength(1));
        expect(coordinator.hasPlaybackIntent, isFalse);
        expect(coordinator.status.state, PlayerState.stopped);
        expect(coordinator.error, isNull);
      },
    );
  }

  testWidgets(
    'disposal while authorization stop is pending invokes no controller mutation',
    (tester) async {
      final lineup = _AuthorizationLineup();
      final guide = GuideController(lineup: lineup);
      final player = _AuthorizationStopPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(player.dispose);
      final pending = coordinator.selectServer(transitionServer);
      coordinator.dispose();
      player.stopResults.single.complete();
      await tester.pump();
      expect(await pending, isFalse);
      expect(lineup.mutations, isEmpty);
      expect(await coordinator.logout(), isFalse);
    },
  );

  test('authorization transition during presentation prevents native load dispatch', () async {
    final lineup = _AuthorizationLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _AuthorizationDuringPresentationPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(player.dispose);
    addTearDown(coordinator.dispose);
    Future<bool>? transition;
    player.onPresentation = () {
      transition ??= coordinator.selectProfile(transitionProfile);
    };
    expect(await coordinator.tune('channel-b'), isFalse);
    expect(await transition, isTrue);
    expect(player.loads, isEmpty);
    expect(lineup.mutations, ['profile']);
    expect(coordinator.status.state, PlayerState.stopped);
  });

  group('Plex session playback', () {
    const live = Duration(minutes: 30);
    const adjustment = Duration(seconds: -2);

    test('superseded alignment has no landing outcome', () async {
      final player = _SessionNative();
      addTearDown(player.dispose);
      final clock = PlexSessionClock(
        desktop: false,
        requested: live,
        offset: live,
      );
      clock.observe(
        const PlayerEvent(
          status: PlayerStatus(state: PlayerState.paused, message: 'Paused'),
          position: live,
          duration: Duration(hours: 1),
          telemetry: PlayerTelemetry(),
          tracks: [],
          positionUpdated: true,
          sessionAdjustment: adjustment,
        ),
        active: true,
      );
      final retired = Completer<void>();
      final aligning = clock.align(player, retired.future);
      await pumpEventQueue(times: 2);
      expect(player.alignments, [live + const Duration(seconds: 8)]);
      retired.complete();
      await aligning;
      player.landing!.complete();
      expect(clock.outcome, isNull);
      expect(clock.landingMs, isNull);
    });

    for (final desktop in [false, true]) {
      test(
        'transport accepts only the matching alignment result (desktop=$desktop)',
        () async {
          const channel = MethodChannel('lineup/native_player');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          final calls = <MethodCall>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final player = MethodChannelNativePlayer();
          addTearDown(player.dispose);
          await player.initialize();
          final ready = player.load(
            Uri.parse('https://fixture.invalid/variant.m3u8'),
            kind: LoadKind.plexSession,
            startPaused: true,
            sessionPlaylist: desktop
                ? const NativeSessionPlaylist(
                    text: '#EXTM3U',
                    offsetMicroseconds: 0,
                  )
                : null,
          );
          await pumpEventQueue(times: 3);
          final loadId =
              calls.lastWhere((c) => c.method == 'load').arguments['loadId']
                  as int;
          await _nativeEvent({
            'type': 'state',
            'state': 'playing',
            'paused': true,
            'loadId': loadId,
          });
          await ready;
          final snapshots = <PlayerEvent>[];
          final subscription = player.events.listen(snapshots.add);
          addTearDown(subscription.cancel);
          await _nativeEvent({
            'type': 'property',
            'name': 'session-clock',
            'value': {'state': 'ready', 'adjustmentUs': -2000000},
            'loadId': loadId,
          });
          expect(snapshots.last.sessionAdjustment, adjustment);
          var landed = false;
          SessionSeekLanding? landedClock;
          final alignment = player
              .alignSession(const Duration(milliseconds: 8011))
              .then((clock) {
                landedClock = clock;
                landed = true;
              });
          await pumpEventQueue(times: 3);
          final arguments = calls
              .lastWhere((c) => c.method == 'alignSession')
              .arguments;
          expect(arguments['positionMs'], 8011);
          final seekId = arguments['seekId'] as int;
          Future<void> result(
            int load,
            num seek, {
            double position = 8.011,
            num start = 12.5,
          }) => _nativeEvent({
            'type': 'sessionSeekResult',
            'loadId': load,
            'seekId': seek,
            'outcome': 'landed',
            if (desktop) ...{
              'positionSeconds': position,
              'demuxerStartSeconds': start,
            },
          });
          await result(loadId + 1, seekId);
          await result(loadId, seekId + 1);
          if (desktop) {
            await result(loadId, seekId, position: double.nan);
            await result(loadId, seekId, start: -0x8000000000000000);
            expect(landed, isFalse, reason: 'the signed clock must be bounded');
          }
          await result(loadId, seekId.toDouble());
          expect(landed, isFalse, reason: 'seek identity must be an integer');
          await _nativeEvent({
            'type': 'property',
            'name': 'time-pos',
            'value': 8.011,
            'loadId': loadId,
          });
          expect(landed, isFalse);
          await result(loadId, seekId);
          await alignment;
          expect(landed, isTrue);
          expect(
            landedClock,
            desktop
                ? (
                    position: const Duration(milliseconds: 8011),
                    demuxerStart: const Duration(milliseconds: 12500),
                  )
                : null,
          );
        },
      );
    }

    for (final cell in [
      (local: true, eligible: true, decide: false),
      (local: true, eligible: false, decide: true),
      (local: false, eligible: true, decide: true),
    ]) {
      testWidgets('Original policy $cell preserves the Direct Play load', (
        tester,
      ) async {
        final f = _SessionFixture(
          android: true,
          local: cell.local,
          eligible: cell.eligible,
        );
        await f.setUp();
        f.decisionCode = 1000;
        if (cell.decide) f.expected.add('decision');
        expect(await f.tune(tester), isTrue);
        expect(f.player.kinds, [LoadKind.direct]);
        expect(f.player.loadPlexTokens, ['fixture-pms']);
        expect(f.player.loadStartPositions, [live]);
        expect(f.player.loads.single.path, '/library/parts/one/0.mp4');
        expect(f.decisions, hasLength(cell.decide ? 1 : 0));
        if (cell.decide) {
          expect(f.decisions.single['location'], cell.local ? 'lan' : 'wan');
          expect(f.decisions.single['directPlay'], '1');
        }
        await f.close(tester);
      });
    }

    testWidgets('iOS sends an eligible local file through a session', (
      tester,
    ) async {
      final f = _SessionFixture(android: false, local: true, eligible: true);
      f.player.containers = const [];
      await f.setUp(desktopPlatform: TargetPlatform.iOS);
      // No variant fetch: AVPlayer loads the playlist itself.
      f.expected.addAll(['decision', 'start.m3u8', 'stop']);
      final tune = f.coordinator.tune('one');
      await f.waitForNativeLoads(tester, 1);
      expect(f.decisions.single['directPlay'], '0');
      expect(f.player.kinds, [LoadKind.plexSession]);
      expect(f.player.loadPlexTokens, [null]);
      expect(f.player.playlists, [null]);
      // The adapter reports AVPlayer's timeline as the part's own timeline.
      f.player.observe(
        live,
        state: PlayerState.paused,
        adjustment: const Duration(seconds: -10),
      );
      await tester.pump();
      expect(await tune, isTrue);
      expect(f.player.alignments, isEmpty);
      expect(f.coordinator.position, live);
      await f.close(tester);
    });

    testWidgets(
      'desktop admits a token-free variant and uses the per-load clock',
      (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expectSession();
        f.player.autoDesktopClock = false;
        final tune = f.coordinator.tune('one');
        await f.waitForNativeLoads(tester, 1);
        await tester.pump(const Duration(seconds: 2));
        expect(await tune, isTrue);
        expect(f.starts.single['offset'], '1800');
        expect(f.player.kinds, [LoadKind.plexSession]);
        expect(f.player.loadPlexTokens, [null]);
        expect(f.player.loadStartPositions, [null]);
        final payload = f.player.playlists.single!;
        expect(payload.text, _SessionFixture.playlist);
        expect(payload.offsetMicroseconds, live.inMicroseconds);

        f.player.observe(const Duration(seconds: 1));
        expect(f.coordinator.position, const Duration(minutes: 30, seconds: 1));
        f.player.observe(const Duration(seconds: 5), demuxerStartTime: 0);
        expect(f.coordinator.position, Duration.zero);
        f.player.observe(const Duration(seconds: 12), demuxerStartTime: -1);
        expect(f.coordinator.position, const Duration(seconds: 1));
        f.player.observe(const Duration(seconds: 13));
        expect(f.coordinator.position, const Duration(seconds: 2));
        expect(f.player.seeks, isEmpty);
        expect(f.player.alignments, isEmpty);
        expect(
          f.lineup.diagnostics.entries.map(
            (entry) => entry.context['positionBasis'],
          ),
          containsAll(['estimated', 'mapped']),
        );
        await f.close(tester);
      },
    );

    for (final oversized in [false, true]) {
      testWidgets(
        'desktop variant failure cleans the issued session (oversized=$oversized)',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp();
          f.expectSession();
          if (oversized) {
            f.playlistText = 'x' * (maximumPlexVariantBytes + 1);
          } else {
            f.variantStatus = 503;
          }
          expect(await f.tune(tester), isFalse);
          expect(f.coordinator.canRetry, isTrue);
          expect(f.player.loads, isEmpty);
          expect(f.stops, f.startIds);
          await f.close(tester);
        },
      );
    }

    for (final android in [true, false]) {
      testWidgets('alignment cover and user pause (Android=$android)', (
        tester,
      ) async {
        final f = _SessionFixture(android: android, local: android);
        await f.setUp();
        f.expectSession();
        await tester.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: f.coordinator,
              builder: (context, child) =>
                  PlayerSurface(controller: f.coordinator),
            ),
          ),
        );
        final nativeFinder = find.byType(NativeVideoSurface);
        final nativeElement = tester.element(nativeFinder);
        f.player.beforeLoadResult = () {
          expectSync(
            find.bySemanticsLabel('Preparing playback'),
            findsOneWidget,
          );
          expectSync(find.byType(SubtitleLayer), findsNothing);
        };
        final tune = f.coordinator.tune('one');
        await tester.pump();
        expect(tester.element(nativeFinder), same(nativeElement));
        final stack = tester.widget<Stack>(
          find
              .descendant(
                of: find.byType(PlayerSurface),
                matching: find.byType(Stack),
              )
              .first,
        );
        expect(stack.children.first, isA<NativeVideoSurface>());
        expect(
          stack.children[1],
          isA<ColoredBox>().having(
            (box) => box.color,
            'opaque alignment cover',
            LineupTheme.of(nativeElement).deepBackground,
          ),
        );
        expect(find.byType(SubtitleLayer), findsNothing);
        expect(find.bySemanticsLabel('Preparing playback'), findsOneWidget);
        expect(f.player.loadStartPaused, [true]);
        expect(f.coordinator.sessionAlignmentHeld, isTrue);
        expect(f.coordinator.status.state, PlayerState.loading);
        expect(f.coordinator.playbackToggleWillPause, isTrue);

        final target = android
            ? live + const Duration(seconds: 8)
            : const Duration(seconds: 21);
        f.player.observe(
          android ? live : Duration.zero,
          state: PlayerState.paused,
          adjustment: android ? adjustment : null,
          demuxerStartTime: android ? null : 1789,
        );
        await tester.pump();
        expect(f.player.alignments, [target]);
        await f.coordinator.pause();
        expect(f.coordinator.playbackToggleWillPause, isFalse);
        f.player.observe(
          target,
          state: PlayerState.paused,
          adjustment: android ? adjustment : null,
          demuxerStartTime: android ? null : 1789,
        );
        await tester.pump();
        expect(f.coordinator.sessionAlignmentHeld, isTrue);
        expect(f.player.plays, 0);
        f.player.observe(target, state: PlayerState.paused);
        expect(f.coordinator.position, live);
        f.player.landing!.complete(
          android
              ? null
              : (position: target, demuxerStart: const Duration(seconds: 1789)),
        );
        await tester.pump();
        expect(await tune, isTrue);
        expect(f.coordinator.sessionAlignmentHeld, isFalse);
        expect(tester.element(nativeFinder), same(nativeElement));
        expect(find.byType(SubtitleLayer), findsOneWidget);
        expect(f.player.plays, 0);
        expect(f.player.pauseCalls, 0);
        expect(f.coordinator.position, live);

        f.player.observe(
          android
              ? live + const Duration(seconds: 9)
              : target + const Duration(seconds: 1),
          adjustment: android ? const Duration(seconds: -1) : null,
          demuxerStartTime: android ? null : 1788,
        );
        expect(f.coordinator.position, live);
        expect(f.player.alignments, hasLength(1));
        expect(f.player.seeks, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await f.close(tester);
      });
    }

    for (final release in [
      'near',
      'clockTimeout',
      'landingTimeout',
      'seekFailed',
    ]) {
      testWidgets('alignment releases without error on $release', (
        tester,
      ) async {
        final f = _SessionFixture(android: true);
        await f.setUp();
        f.expectSession();
        final tune = f.coordinator.tune('one');
        await f.waitForNativeLoads(tester, 1);
        if (release == 'clockTimeout') {
          f.player.observe(live);
          await tester.pump(const Duration(seconds: 2));
        } else if (release == 'near') {
          f.player.observe(
            live + const Duration(milliseconds: 7500),
            adjustment: adjustment,
          );
        } else {
          f.player.observe(live, adjustment: adjustment);
          await tester.pump();
          if (release == 'seekFailed') {
            f.player.landing!.completeError(const PlayerUnavailable('fixture'));
          } else {
            await tester.pump(const Duration(seconds: 5));
          }
        }
        await tester.pump();
        expect(await tune, isTrue);
        expect(f.coordinator.sessionAlignmentHeld, isFalse);
        expect(f.coordinator.error, isNull);
        expect(f.player.plays, 1);
        expect(
          f.player.alignments,
          hasLength(release == 'near' || release == 'clockTimeout' ? 0 : 1),
        );
        expect(f.player.seeks, isEmpty);
        final outcomes = f.lineup.diagnostics.entries.map(
          (entry) => entry.context['alignmentOutcome'],
        );
        expect(
          outcomes,
          contains(switch (release) {
            'near' => 'noneNeeded',
            'seekFailed' => 'failed',
            _ => 'timedOut',
          }),
        );
        await f.close(tester);
      });
    }

    testWidgets('hidden desktop session loads and releases without a frame', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      addTearDown(() {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      expect(SchedulerBinding.instance.framesEnabled, isFalse);
      final tune = f.coordinator.tune('one');
      // Drain async work without delivering a frame or advancing the clock.
      await tester.idle();
      expect(f.player.kinds, [LoadKind.plexSession]);
      expect(f.player.loadStartPaused, [true]);
      expect(await tune, isTrue);
      expect(f.coordinator.sessionAlignmentHeld, isFalse);
      expect(f.player.plays, 1);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await f.close(tester);
    });

    testWidgets('desktop cover wait is bounded with frames enabled', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      expect(SchedulerBinding.instance.framesEnabled, isTrue);
      final tune = f.coordinator.tune('one');
      await tester.idle();
      expect(f.coordinator.sessionAlignmentHeld, isTrue);
      expect(f.player.loads, isEmpty);
      await tester.binding.delayed(const Duration(milliseconds: 249));
      expect(f.player.loads, isEmpty);
      await tester.binding.delayed(const Duration(milliseconds: 1));
      expect(f.player.kinds, [LoadKind.plexSession]);
      expect(await tune, isTrue);
      await f.close(tester);
    });

    for (final cell in [
      (initialErrorMs: 600, landingErrorMs: -125, outcome: 'landed'),
      (initialErrorMs: -600, landingErrorMs: -600, outcome: 'imprecise'),
      (initialErrorMs: -600, landingErrorMs: 600, outcome: 'imprecise'),
    ]) {
      testWidgets(
        'desktop alignment from ${cell.initialErrorMs} ms to ${cell.landingErrorMs} ms',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp();
          f.expectSession();
          f.player.autoDesktopClock = false;
          final tune = f.coordinator.tune('one');
          await f.waitForNativeLoads(tester, 1);
          const target = Duration(seconds: 21);
          f.player.observe(
            target + Duration(milliseconds: cell.initialErrorMs),
            state: PlayerState.paused,
            demuxerStartTime: 1789,
          );
          await tester.pump();
          expect(f.player.alignments, [target]);
          expect(f.player.plays, 0);

          final position = target + Duration(milliseconds: cell.landingErrorMs);
          f.player.observe(position, state: PlayerState.paused);
          f.player.landing!.complete((
            position: position,
            demuxerStart: const Duration(seconds: 1789),
          ));
          await tester.pump();
          expect(await tune, isTrue);
          expect(f.coordinator.sessionAlignmentHeld, isFalse);
          expect(
            f.coordinator.position,
            live + Duration(milliseconds: cell.landingErrorMs),
          );
          expect(f.player.plays, 1);
          expect(f.player.loads, hasLength(1));
          expect(f.player.alignments, [target]);
          final alignment = f.lineup.diagnostics.entries
              .singleWhere(
                (entry) => entry.context.containsKey('alignmentOutcome'),
              )
              .context;
          expect(alignment['alignmentOutcome'], cell.outcome);
          expect(alignment['landingErrorMs'], cell.landingErrorMs);
          await f.close(tester);
        },
      );
    }

    for (final session in [false, true]) {
      for (final endPaused in [false, true]) {
        testWidgets(
          'pending decision records ${endPaused ? 'Play then Pause' : 'Pause then Play'} (session=$session)',
          (tester) async {
            final f = _SessionFixture(android: false);
            await f.setUp();
            if (session) {
              f.expectSession();
            } else {
              f.decisionCode = 1000;
              f.expected.add('decision');
            }
            final gate = f.holdDecision = Completer<void>();
            final tune = f.coordinator.tune('one');
            await tester.pump();
            expect(f.decisions, hasLength(1));

            final c = f.coordinator;
            var completed = 0;
            for (final paused in [!endPaused, endPaused]) {
              c.closeOverlay();
              unawaited(
                (paused ? c.pause() : c.play()).then((_) {
                  completed++;
                }),
              );
              await tester.pump();
              expect(c.playbackToggleWillPause, !paused);
            }
            final earlyCompletions = completed;
            final feedback = c.overlay;
            expect(f.player.loads, isEmpty);
            gate.complete();
            await f.waitForNativeLoads(tester, 1);
            expect(await tune, isTrue);
            expect(earlyCompletions, 2);
            expect(feedback, PlayerOverlay.osd);
            expect(f.player.loadStartPaused, [session || endPaused]);
            expect(f.player.pauseCalls, 0);
            expect(f.player.plays, session && !endPaused ? 1 : 0);
            await f.close(tester);
          },
        );
      }
    }

    testWidgets('pending decision Play respects a Direct Play display hold', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp(desktopPlatform: TargetPlatform.windows);
      f.player.emitFullscreen(true);
      f.decisionCode = 1000;
      f.expected.add('decision');
      final gate = f.holdDecision = Completer<void>();
      final tune = f.coordinator.tune('one');
      await tester.pump();
      expect(f.decisions, hasLength(1));
      final play = f.coordinator.play();
      await tester.pump();
      gate.complete();
      await tester.pump();
      await play;
      expect(await tune, isTrue);
      expect(f.player.kinds, [LoadKind.direct]);
      expect(f.player.loadStartPaused, [true]);
      expect(f.coordinator.displayHoldActive, isTrue);
      expect(f.player.plays, 0);
      f.player.emitFullscreen(false);
      await tester.pump();
      expect(f.player.plays, 1);
      await f.close(tester);
    });

    testWidgets(
      'pending decision rejection after Play has no controls notice',
      (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.decisionCode = 2002;
        f.expected.add('decision');
        final gate = f.holdDecision = Completer<void>();
        final tune = f.coordinator.tune('one');
        await tester.pump();
        expect(f.decisions, hasLength(1));
        final notices = <String>[];
        f.coordinator.addListener(() {
          if (f.coordinator.notice case final message?) notices.add(message);
        });
        var completed = false;
        final play = f.coordinator.play().then((_) {
          completed = true;
        });
        await tester.pump();
        final completedBeforeRejection = completed;
        gate.complete();
        await tester.pump();
        await play;
        expect(await tune, isFalse);
        expect(
          f.coordinator.failureCause,
          PlaybackFailureCause.sessionCapacity,
        );
        expect(f.player.loads, isEmpty);
        expect(notices, isEmpty);
        expect(completedBeforeRejection, isTrue);
        expect(f.coordinator.notice, isNull);
        await f.close(tester);
      },
    );

    for (final timeout in [false, true]) {
      testWidgets(
        'retiring display hold cannot resume on ${timeout ? 'timeout' : 'fullscreen exit'} during session replacement',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp(desktopPlatform: TargetPlatform.windows);
          f.player.emitFullscreen(true);
          f.expectSession();
          expect(await f.tune(tester), isTrue);
          expect(f.coordinator.displayHoldActive, isTrue);
          expect(f.player.plays, 0);
          final stop = f.player.holdStop = Completer<void>();
          f.expectSession();
          final seek = f.coordinator.seekTo(const Duration(minutes: 5));
          await tester.pump(const Duration(milliseconds: 400));
          expect(f.player.stops, 1);
          if (timeout) {
            const delay = Duration(seconds: 6);
            f.now = f.now.add(delay);
            await tester.pump(delay);
          } else {
            f.player.emitFullscreen(false);
            await tester.pump();
          }
          expect(f.player.loads, hasLength(1));
          expect(f.player.plays, 0);
          expect(f.coordinator.displayHoldActive, isFalse);
          stop.complete();
          await f.waitForNativeLoads(tester, 2);
          await seek;
          expect(f.player.plays, timeout ? 0 : 1);
          if (timeout) {
            expect(f.coordinator.displayHoldActive, isTrue);
            f.player.emitFullscreen(false);
            await tester.pump();
            expect(f.player.plays, 1);
          }
          await f.close(tester);
        },
      );
    }

    for (final matching in [false, true]) {
      testWidgets(
        'Play before session clock respects alignment and display hold (matching=$matching)',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp(
            desktopPlatform: matching
                ? TargetPlatform.windows
                : TargetPlatform.macOS,
          );
          f.expectSession();
          if (matching) f.player.emitFullscreen(true);
          f.holdStart = Completer<void>();
          final tune = f.coordinator.tune('one');
          await tester.pump();
          expect(f.startIds, hasLength(1));
          expect(f.player.loads, isEmpty);
          final pause = f.coordinator.pause();
          await tester.pump();
          final play = f.coordinator.play();
          await tester.pump();
          expect(f.player.plays, 0);
          f.holdStart!.complete();
          await f.waitForNativeLoads(tester, 1);
          await tester.pump();
          await Future.wait([pause, play]);
          expect(await tune, isTrue);
          expect(f.coordinator.sessionAlignmentHeld, isFalse);
          expect(f.coordinator.displayHoldActive, matching);
          if (matching) {
            expect(f.player.plays, 0);
            f.player.emitFullscreen(false);
            await tester.pump();
            expect(f.coordinator.displayHoldActive, isFalse);
          }
          expect(f.player.plays, 1);
          await f.close(tester);
        },
      );
    }

    for (final displayFirst in [true, false]) {
      testWidgets(
        'Windows HDR and session alignment holds (displayFirst=$displayFirst)',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp(desktopPlatform: TargetPlatform.windows);
          f.expectSession();
          f.player.autoDesktopClock = false;
          f.player.emitFullscreen(true);
          final tune = f.coordinator.tune('one');
          await f.waitForNativeLoads(tester, 1);
          expect(f.coordinator.displayHoldActive, isTrue);
          expect(f.coordinator.sessionAlignmentHeld, isTrue);
          f.player.observe(
            const Duration(seconds: 20),
            state: PlayerState.paused,
            demuxerStartTime: 1789,
            gamma: 'pq',
          );
          await tester.pump();
          const target = Duration(seconds: 21);
          expect(f.player.alignments, [target]);
          final hdr = f.player.displayMatchingRequests.last;
          expect(hdr.session, isTrue);
          expect(hdr.desired, DisplayMatchingState.hdr);

          void matchDisplay() => f.player.emitDisplayReport(
            DisplayMatchingReport(
              revision: hdr.revision,
              session: DisplayMatchingSessionState.active,
              observed: DisplayMatchingState.hdr,
              outcome: DisplayMatchingOutcome.matched,
              wrote: false,
              owned: false,
              reason: null,
              route: DisplayMatchingRoute.advancedColor,
              activeColorMode: null,
            ),
          );
          void land() => f.player.landing!.complete((
            position: target,
            demuxerStart: const Duration(seconds: 1789),
          ));

          if (displayFirst) {
            matchDisplay();
          } else {
            land();
          }
          await tester.pump();
          expect(f.coordinator.displayHoldActive, !displayFirst);
          expect(f.coordinator.sessionAlignmentHeld, displayFirst);
          expect(f.player.plays, 0);
          if (displayFirst) {
            land();
          } else {
            matchDisplay();
          }
          await tester.pump();
          expect(await tune, isTrue);
          expect(f.coordinator.displayHoldActive, isFalse);
          expect(f.coordinator.sessionAlignmentHeld, isFalse);
          expect(f.player.plays, 1);
          expect(f.player.loadStartPaused, [true]);
          await f.close(tester);
        },
      );
    }

    for (final release in [
      'near',
      'clock timeout',
      'landing timeout',
      'failed',
      'imprecise',
    ]) {
      testWidgets('desktop alignment releases on $release', (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expectSession();
        f.player.autoDesktopClock = false;
        final tune = f.coordinator.tune('one');
        await f.waitForNativeLoads(tester, 1);
        final generation = f.player.generation;
        // Old-load and invalid clocks must not settle the hold.
        f.player.observe(
          Duration.zero,
          demuxerStartTime: 1789,
          fromGeneration: generation - 1,
        );
        f.player.observe(Duration.zero, demuxerStartTime: double.nan);
        await tester.pump();
        expect(f.player.alignments, isEmpty);
        expect(f.coordinator.sessionAlignmentHeld, isTrue);
        if (release == 'clock timeout') {
          await tester.pump(const Duration(milliseconds: 1999));
          expect(f.coordinator.sessionAlignmentHeld, isTrue);
          expect(f.player.plays, 0);
          await tester.pump(const Duration(milliseconds: 1));
          expect(f.coordinator.position, live);
        } else if (release == 'near') {
          f.player.observe(
            const Duration(milliseconds: 20500),
            demuxerStartTime: 1789,
          );
        } else {
          f.player.observe(Duration.zero, demuxerStartTime: 1789);
          await tester.pump();
          expect(f.player.alignments, [const Duration(seconds: 21)]);
          // Another valid clock can rebase mapping, but never the seek target.
          f.player.observe(const Duration(seconds: 25), demuxerStartTime: 1786);
          await tester.pump();
          expect(f.coordinator.sessionAlignmentHeld, isTrue);
          expect(f.player.plays, 0);
          if (release == 'failed') {
            f.player.landing!.completeError(const PlayerUnavailable('fixture'));
          } else if (release == 'imprecise') {
            f.player.landing!.complete((
              position: const Duration(seconds: 25),
              demuxerStart: const Duration(seconds: 1786),
            ));
          } else {
            await tester.pump(const Duration(milliseconds: 4999));
            expect(f.coordinator.sessionAlignmentHeld, isTrue);
            await tester.pump(const Duration(milliseconds: 1));
          }
        }
        await tester.pump();
        expect(f.coordinator.sessionAlignmentHeld, isFalse);
        expect(await tune, isTrue);
        if (release == 'landing timeout') {
          f.player.landing!.complete((
            position: const Duration(seconds: 21),
            demuxerStart: const Duration(seconds: 1789),
          ));
          await tester.pump();
        }
        expect(f.coordinator.error, isNull);
        expect(f.player.plays, 1);
        expect(f.player.loads, hasLength(1));
        expect(f.player.seeks, isEmpty);
        expect(
          f.player.alignments,
          hasLength(release == 'near' || release == 'clock timeout' ? 0 : 1),
        );
        final alignment = f.lineup.diagnostics.entries
            .singleWhere(
              (entry) => entry.context.containsKey('alignmentOutcome'),
            )
            .context;
        expect(alignment['alignmentOutcome'], switch (release) {
          'near' => 'noneNeeded',
          'failed' || 'imprecise' => release,
          _ => 'timedOut',
        });
        if (release == 'imprecise') {
          expect(alignment['landingErrorMs'], 1000);
          expect(f.coordinator.position, live + const Duration(seconds: 1));
        }
        await f.close(tester);
      });
    }

    testWidgets(
      'session heartbeat stays live while paused and stops on background',
      (tester) async {
        final f = _SessionFixture(android: false, suspendInBackground: true);
        await f.setUp();
        f.expectSession(stop: false);
        f.expected.addAll(['ping', 'ping', 'stop']);
        expect(await f.tune(tester), isTrue);
        await f.coordinator.pause();
        await tester.pump(const Duration(seconds: 30));
        await tester.pump(const Duration(seconds: 30));
        expect(f.pings, [f.startIds.single, f.startIds.single]);
        final background = f.coordinator.setApplicationForeground(false);
        await tester.pump();
        await background;
        await tester.pump(const Duration(seconds: 31));
        expect(f.stops, f.startIds);
        expect(f.pings, hasLength(2));
        await f.close(tester);
      },
    );

    testWidgets('the lock screen follows the channel and its buttons work', (
      tester,
    ) async {
      const channel = MethodChannel('lineup/now_playing');
      final messenger = tester.binding.defaultBinaryMessenger;
      final shown = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expectSync(call.method, 'show');
        shown.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> press(String button) => messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(button)),
        null,
      );

      final f = _SessionFixture(android: false);
      await f.setUp();
      final nowPlaying = NowPlaying(f.coordinator);
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      final playing = shown.last! as Map<Object?, Object?>;
      expect(
        playing['title'],
        f.coordinator.currentProgram!.scheduled.item.title,
      );
      expect(playing['channel'], '1 Fixture 1');
      expect(playing['playing'], isTrue);

      await press('pause');
      f.player.observe(f.coordinator.position, state: PlayerState.paused);
      await tester.pump();
      expect((shown.last! as Map<Object?, Object?>)['playing'], isFalse);

      f.expectSession();
      final next = press('nextChannel');
      await tester.pump(const Duration(seconds: 1));
      await next;
      expect(f.coordinator.currentChannel!.id, 'two');
      expect((shown.last! as Map<Object?, Object?>)['channel'], '2 Fixture 2');

      await f.close(tester);
      expect(shown.last, isNull);
      nowPlaying.dispose();
    });

    testWidgets('Picture in Picture plays on until it closes while away', (
      tester,
    ) async {
      final f = _SessionFixture(android: false, suspendInBackground: true);
      await f.setUp(resumeOnInactive: true);
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      final binding = tester.binding;
      addTearDown(() {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      f.player.backgroundPlayback.value = true;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.idle();
      expect(f.player.stops, 0);

      // Coming back to the app closes it too, and nothing restarts.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      f.player.backgroundPlayback.value = false;
      await tester.idle();
      expect(f.player.stops, 0);

      f.player.backgroundPlayback.value = true;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      f.player.backgroundPlayback.value = false;
      await tester.idle();
      expect(f.player.stops, 1);
      expect(f.coordinator.hasPlaybackIntent, isFalse);
      await f.close(tester);
    });

    for (final replacing in [false, true]) {
      for (final action in [
        'Stop',
        'sleep',
        'background',
        'outside pause',
        'retune',
      ]) {
        testWidgets(
          'early Play then $action during ${replacing ? 'replacement' : 'preparation'}',
          (tester) async {
            final f = _SessionFixture(
              android: false,
              suspendInBackground: true,
            );
            final outsidePause = action == 'outside pause';
            await f.setUp(resumeOnInactive: outsidePause);
            final c = f.coordinator;
            final gate = Completer<void>();
            final resume = action == 'background';
            final retune = action == 'retune';
            Future<bool>? initial;
            Future<void>? seek;
            if (replacing || outsidePause) {
              f.expectSession();
              expect(await f.tune(tester, replacing ? 'one' : 'two'), isTrue);
              f.player.observe(
                const Duration(seconds: 10),
                demuxerStartTime: 1800,
              );
            }
            if (replacing) {
              f.player.holdStop = gate;
              seek = c.seekTo(const Duration(minutes: 5));
              await tester.pump(const Duration(milliseconds: 400));
              expect(f.player.stops, 1);
            } else {
              f.holdDecision = gate;
              if (outsidePause) {
                f.expectSession();
              } else {
                f.expected.add('decision');
              }
              final previousDecisions = f.decisions.length;
              initial = c.tune('one');
              await tester.pump();
              expect(f.decisions, hasLength(previousDecisions + 1));
            }
            final plays = f.player.plays;
            final loads = f.player.loads.length;
            final play = c.play();
            await tester.pump();
            Future<void>? retire;
            Future<bool>? next;
            switch (action) {
              case 'Stop':
                retire = c.stop();
              case 'sleep':
                c.setSleepTimer(const Duration(seconds: 1));
                f.now = f.now.add(const Duration(seconds: 1));
                retire = c.checkSleepDeadline();
              case 'background':
                retire = c.setApplicationForeground(false);
              case 'outside pause':
                // A late observation from an older native generation cannot
                // change the intent of the load that has yet to be dispatched.
                f.player.observe(
                  Duration.zero,
                  state: PlayerState.paused,
                  fromGeneration: f.player.loadGenerations.last,
                );
              case 'retune':
                next = c.tune('two');
            }
            if ((replacing && outsidePause) || resume || retune) {
              f.expectSession();
            }
            await tester.pump();
            expect(f.player.plays, plays);
            expect(f.player.loads, hasLength(loads));
            gate.complete();
            await tester.pump();
            if (resume) {
              await retire;
              expect(c.hasPlaybackIntent, isFalse);
              retire = c.setApplicationForeground(true);
            }
            await tester.pump();
            await tester.pump();
            await play;
            await retire;
            await seek;
            if (initial != null) expect(await initial, outsidePause);
            if (next != null) expect(await next, isTrue);
            final active = resume || retune || outsidePause;
            expect(f.player.loads, hasLength(loads + (active ? 1 : 0)));
            expect(f.player.plays, plays + (active ? 1 : 0));
            expect(c.hasPlaybackIntent, active);
            if (active) {
              expect(f.lineup.currentChannelId, retune ? 'two' : 'one');
            }
            if (replacing) {
              expect(f.player.stops, 1);
              expect(f.stops, [f.startIds.first]);
            }
            expect(c.notice, isNull);
            expect(c.error, isNull);
            await f.close(tester);
          },
        );
      }
    }

    for (final sleep in [false, true]) {
      testWidgets(
        '${sleep ? 'sleep expiry' : 'viewer Stop'} retires a session replacement during native stop',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp();
          f.expectSession();
          expect(await f.tune(tester), isTrue);
          f.player.holdStop = Completer<void>();
          final seek = f.coordinator.seekTo(const Duration(minutes: 5));
          await tester.pump(const Duration(milliseconds: 400));
          expect(f.player.stops, 1);
          expect(f.stops, isEmpty);
          if (sleep) {
            f.coordinator.setSleepTimer(const Duration(seconds: 1));
            f.now = f.now.add(const Duration(seconds: 1));
          }
          final stop = sleep
              ? f.coordinator.checkSleepDeadline()
              : f.coordinator.stop();
          f.player.holdStop!.complete();
          await tester.pump();
          await Future.wait([seek, stop]);
          expect(f.player.stops, 1);
          expect(f.stops, f.startIds);
          expect(f.startIds, hasLength(1));
          expect(f.player.loads, hasLength(1));
          expect(f.coordinator.status.state, PlayerState.stopped);
          expect(f.coordinator.hasPlaybackIntent, isFalse);
          await f.close(tester);
        },
      );
    }

    for (final nativeOutcome in ['result', 'failure', 'timeout']) {
      testWidgets(
        'PMS stop waits for native $nativeOutcome and always dispatches',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp();
          f.expectSession();
          expect(await f.tune(tester), isTrue);
          f.player.holdStop = Completer<void>();
          f.player.failStop = nativeOutcome == 'failure';
          final stopped = f.coordinator.stop().then<Object?>(
            (_) => null,
            onError: (Object error) => error,
          );
          await tester.pump();
          expect(f.stops, isEmpty);
          if (nativeOutcome == 'timeout') {
            await tester.pump(const Duration(milliseconds: 9999));
            expect(f.stops, isEmpty);
            await tester.pump(const Duration(milliseconds: 1));
          } else {
            f.player.holdStop!.complete();
            await tester.pump();
          }
          expect(f.stops, f.startIds);
          expect(
            await stopped,
            nativeOutcome == 'result' ? isNull : isA<PlayerUnavailable>(),
          );
          if (nativeOutcome == 'timeout') f.player.holdStop!.complete();
          f.player.failStop = false;
          await f.close(tester);
        },
      );
    }

    testWidgets('session tune shares the admission budget with slow cleanup', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      f.player.holdStop = Completer<void>();
      f.holdPmsStop = Completer<void>();
      final next = f.coordinator.tune('two');
      await tester.pump(const Duration(milliseconds: 1500));
      expect(f.stops, isEmpty);
      f.player.holdStop!.complete();
      await tester.pump();
      expect(f.stops, [f.startIds.first]);
      await tester.pump(const Duration(milliseconds: 499));
      expect(f.startIds, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(await next, isTrue);
      expect(f.startIds, hasLength(2));
      await tester.pump(const Duration(seconds: 2));
      expect(
        f.lineup.diagnostics.entries.where(
          (entry) => entry.context['operation'] == 'session_stop',
        ),
        isEmpty,
      );
      f.holdPmsStop!.complete();
      await tester.pump();
      await f.close(tester);
    });

    testWidgets(
      'abandoned start bounds admission and cleans up when it returns',
      (tester) async {
        final f = _SessionFixture(android: false)
          ..allowPendingStartOverlap = true;
        await f.setUp();
        f.expected.addAll(['decision', 'start.m3u8']);
        final held = f.holdStart = Completer<void>();
        final first = f.coordinator.tune('one');
        await tester.pump();
        expect(f.startIds, hasLength(1));
        f.holdStart = null;
        f.expected.addAll([
          'decision',
          'start.m3u8',
          'variant',
          'stop',
          'stop',
        ]);
        final next = f.coordinator.tune('two');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1999));
        expect(f.startIds, hasLength(1));
        await tester.pump(const Duration(milliseconds: 1));
        final startedOnTime = f.startIds.length == 2;
        held.complete();
        await tester.pump();
        expect(startedOnTime, isTrue);
        expect(await first, isFalse);
        expect(await next, isTrue);
        expect(f.stops, [f.startIds.first]);
        expect(f.player.loads, hasLength(1));
        await f.close(tester);
      },
    );

    for (final transition in ['logout', 'server switch', 'profile switch']) {
      testWidgets('session stops on $transition', (tester) async {
        final f = _SessionFixture(
          android: false,
          secondServer: transition == 'server switch',
          secondProfile: transition == 'profile switch',
        );
        await f.setUp();
        f.expectSession();
        expect(await f.tune(tester), isTrue);
        if (transition == 'logout') {
          final operation = f.coordinator.logout();
          await tester.pump();
          expect(await operation, isTrue);
        } else if (transition == 'profile switch') {
          final operation = f.lineup.selectProfile(f.lineup.profiles.last);
          await tester.pump();
          expect(await operation, isTrue);
          expect(f.lineup.profile?.id, 'other-profile');
          await tester.pump();
        } else {
          final operation = f.lineup.selectServer(f.lineup.servers.last);
          await tester.pump();
          await operation;
          expect(f.lineup.server?.id, 'other-server');
          await tester.pump();
        }
        expect(f.stops, f.startIds);
        expect(f.player.stops, 1);
        await f.close(tester);
      });
    }

    testWidgets(
      'a pending fullscreen exit cannot suppress a later session scope stop',
      (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp(desktopPlatform: TargetPlatform.windows);
        f.expectSession();
        expect(await f.tune(tester), isTrue);
        await f.coordinator.toggleFullscreen();
        f.player.holdExit = Completer<void>();
        f.lineup.fixtureActor.publishInventory();
        await tester.pump();
        expect(f.player.fullscreenValues.last, isFalse);
        expect(f.player.stops, 1);
        expect(f.stops, f.startIds);
        f.expectSession();
        expect(await f.tune(tester), isTrue);
        f.lineup.fixtureActor.publishInventory();
        await tester.pump();
        expect(f.player.stops, 2);
        expect(f.stops, f.startIds);
        f.player.holdExit!.complete();
        await f.close(tester);
      },
    );

    for (final action in ['logout', 'profile', 'server']) {
      testWidgets('coordinator retires a playing session before $action', (
        tester,
      ) async {
        final f = _SessionFixture(
          android: false,
          secondServer: action == 'server',
          secondProfile: action == 'profile',
        );
        await f.setUp();
        f.expectSession(stop: false);
        expect(await f.tune(tester), isTrue);
        f.expected.addAll(['ping', 'stop']);
        await tester.pump(const Duration(seconds: 30));
        expect(f.pings, f.startIds);
        f.player.holdStop = Completer<void>();
        f.holdPmsStop = Completer<void>();
        final change = switch (action) {
          'profile' => f.coordinator.selectProfile(f.lineup.profiles.last),
          'server' => f.coordinator.selectServer(f.lineup.servers.last),
          _ => f.coordinator.logout(),
        };
        await tester.pump();
        expect(f.lineup.profile?.id, 'owner');
        expect(f.lineup.server?.id, 'server');
        expect(f.stops, isEmpty);
        f.player.holdStop!.complete();
        await tester.pump();
        expect(await change, isTrue);
        switch (action) {
          case 'profile':
            expect(f.lineup.profile?.id, 'other-profile');
          case 'server':
            expect(f.lineup.server?.id, 'other-server');
          default:
            expect(f.lineup.account, isNull);
        }
        expect(f.player.stops, 1);
        expect(f.stops, f.startIds);
        f.holdPmsStop!.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 60));
        expect(f.pings, f.startIds);
        await f.close(tester);
      });
    }

    testWidgets(
      'logout retires a pending session start without dispatching media',
      (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expected.addAll(['decision', 'start.m3u8', 'stop']);
        f.holdStart = Completer<void>();
        final tune = f.coordinator.tune('one');
        await tester.pump();
        expect(f.startIds, hasLength(1));
        final logout = f.coordinator.logout();
        await tester.pump();
        expect(await logout, isTrue);
        f.holdStart!.complete();
        await tester.pump();
        expect(await tune, isFalse);
        expect(f.player.loads, isEmpty);
        expect(f.player.stops, 1);
        expect(f.stops, f.startIds);
        await f.close(tester);
      },
    );

    testWidgets('a failed session stop blocks authorization and new playback', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      f.player.failStop = true;
      final change = f.coordinator.logout();
      await tester.pump();
      expect(await change, isFalse);
      expect(f.coordinator.authorizationTransitionError, isNotNull);
      expect(f.lineup.profile?.id, 'owner');
      expect(f.lineup.server?.id, 'server');
      expect(await f.tune(tester, 'two'), isFalse);
      expect(f.player.loads, hasLength(1));
      expect(f.stops, f.startIds);
      f.player.failStop = false;
      await f.close(tester);
    });

    testWidgets('the tune alone reports an adopted session seek failure', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      f.expectSession();
      f.player.autoDesktopClock = false;
      final tune = f.coordinator.tune('one');
      await f.waitForNativeLoads(tester, 1);
      f.player.beforeLoadResult = () => throw StateError('replacement failed');
      final reports = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reports.add;
      try {
        final seek = f.coordinator.seekTo(const Duration(seconds: 15));
        await tester.pump(const Duration(milliseconds: 400));
        await f.waitForNativeLoads(tester, 2);
        await tester.pump();
        await seek;
        expect(await tune, isFalse);
      } finally {
        FlutterError.onError = previous;
      }
      expect(
        reports.single.context.toString(),
        contains('while tuning a channel'),
      );
      expect(f.coordinator.notice, isNull);
      expect(f.coordinator.canRetry, isTrue);
      await f.close(tester);
    });

    testWidgets('automatic session restart keeps preparing surface mounted', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      f.expectSession();
      Widget surface() => MaterialApp(
        home: PlayerSurface(
          controller: f.coordinator,
          fullPlayer: true,
          showErrors: true,
        ),
      );
      expect(await f.tune(tester), isTrue);
      f.player.observe(const Duration(seconds: 10), demuxerStartTime: 1800);
      await tester.pumpWidget(surface());
      final finder = find.byType(NativeVideoSurface);
      final element = tester.element(finder);
      f.holdStart = Completer<void>();
      f.player.observe(
        Duration.zero,
        state: PlayerState.error,
        failureCode: 'source_open_error',
      );
      await tester.pumpWidget(surface());
      final preparing = find
          .bySemanticsLabel('Preparing playback')
          .evaluate()
          .isNotEmpty;
      final preserved = finder.evaluate().singleOrNull == element;
      f.holdStart!.complete();
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await f.close(tester);
      expect(preparing, isTrue);
      expect(preserved, isTrue);
    });

    testWidgets('Direct Play continues while PMS stop is pending', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      f.holdPmsStop = Completer<void>();
      f.decisionCode = 1000;
      f.expected.add('decision');
      expect(await f.tune(tester, 'two'), isTrue);
      expect(f.player.kinds, [LoadKind.plexSession, LoadKind.direct]);
      expect(f.holdPmsStop!.isCompleted, isFalse);
      f.holdPmsStop!.complete();
      await tester.pump();
      await f.close(tester);
    });

    testWidgets(
      'a mapped pre-ready desktop sample cannot trigger Direct Play correction',
      (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expectSession();
        f.player.beforeLoadResult = () {
          f.player.observe(
            const Duration(seconds: 10),
            demuxerStartTime: 1788,
            state: PlayerState.loading,
          );
        };
        final tune = f.coordinator.tune('one');
        await f.waitForNativeLoads(tester, 1);
        await tester.pump(const Duration(seconds: 2));
        expect(await tune, isTrue);
        expect(
          f.coordinator.position,
          const Duration(minutes: 29, seconds: 48),
        );
        expect(f.player.seeks, isEmpty);
        await f.close(tester);
      },
    );

    for (final trigger in ['forward', 'backward', 'recovery', 'held']) {
      testWidgets('session seek base uses current clock ($trigger)', (
        tester,
      ) async {
        final f = _SessionFixture(android: true);
        await f.setUp();
        f.expectSession();
        f.expectSession();
        final tune = f.coordinator.tune('one');
        await f.waitForNativeLoads(tester, 1);
        Future<void>? seek;
        if (trigger == 'held') {
          f.player.observe(live, adjustment: adjustment);
          await tester.pump();
          final oldLanding = f.player.landing!;
          seek = f.coordinator.seekBy(const Duration(seconds: 30));
          await tester.pump(const Duration(milliseconds: 400));
          await f.waitForNativeLoads(tester, 2);
          oldLanding.complete();
        } else {
          await tester.pump(const Duration(seconds: 2));
          expect(await tune, isTrue);
          f.player.observe(const Duration(minutes: 50));
          if (trigger == 'recovery') {
            f.player.observe(
              Duration.zero,
              state: PlayerState.error,
              failureCode: 'source_open_error',
            );
            await tester.pump();
          } else {
            seek = f.coordinator.seekBy(
              Duration(seconds: trigger == 'forward' ? 30 : -30),
            );
            await tester.pump(const Duration(milliseconds: 400));
          }
          await f.waitForNativeLoads(tester, 2);
        }
        final issued = f.starts.last['offset']!;
        f.player.observe(
          Duration(seconds: int.parse(issued) + 8),
          adjustment: adjustment,
        );
        await tester.pump();
        expect(await tune, isTrue);
        await seek;
        await f.close(tester);
        expect(issued, switch (trigger) {
          'forward' => '3030',
          'backward' => '2970',
          'recovery' => '3000',
          _ => '1830',
        });
      });
    }

    testWidgets('Android fills listing stream facts once for a Home tune', (
      tester,
    ) async {
      final f = _SessionFixture(android: true, local: true, listingShape: true);
      await f.setUp();
      expect(await f.tune(tester), isTrue);
      await f.coordinator.stop();
      expect(await f.tune(tester), isTrue);
      await f.close(tester);
      expect(f.metadata, ['one']);
      expect(f.decisions, isEmpty);
      expect(f.player.kinds, [LoadKind.direct, LoadKind.direct]);
    });

    for (final local in [false, true]) {
      testWidgets(
        'desktop reads listing stream facts only for a session ($local)',
        (tester) async {
          final f = _SessionFixture(
            android: false,
            local: local,
            listingShape: true,
          );
          await f.setUp();
          if (!local) {
            f.decisionCode = 1000;
            f.expected.add('decision');
          }
          expect(await f.tune(tester), isTrue);
          expect(f.metadata, isEmpty);
          f.decisionCode = 1001;
          f.expected.addAll(['decision', 'start.m3u8', 'variant', 'stop']);
          if (local) {
            f.player.observe(
              live,
              state: PlayerState.error,
              failureCode: 'audio_decode_error',
            );
            await tester.pump();
          } else {
            expect(await f.tune(tester, 'two'), isTrue);
          }
          await f.close(tester);
          expect(f.metadata, [local ? 'one' : 'two']);
          expect(f.decisions.last['subtitles'], local ? 'burn' : 'none');
          expect(f.starts.single['subtitles'], 'burn');
        },
      );
    }

    testWidgets('subtitles burn only on forced decisions and session starts', (
      tester,
    ) async {
      final f = _SessionFixture(android: false, selectedSubtitle: true);
      await f.setUp();
      f.expectSession();
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      final seek = f.coordinator.seekTo(const Duration(seconds: 80));
      await tester.pump(const Duration(milliseconds: 400));
      await seek;
      await f.close(tester);
      expect(f.decisions.map((query) => query['subtitles']), ['none', 'burn']);
      expect(f.starts.map((query) => query['subtitles']), ['burn', 'burn']);
    });

    for (final unknown in [false, true]) {
      testWidgets(
        'Original uses Direct Play when ${unknown ? 'capabilities are unknown' : 'decision fails'}',
        (tester) async {
          final f = _SessionFixture(android: true, local: true);
          await f.setUp();
          f.player.unknownCapabilities = unknown;
          if (!unknown) {
            f.decisionStatus = 503;
            f.expected.add('decision');
          }
          final tuned = await f.tune(tester);
          final kinds = List.of(f.player.kinds);
          final reasons = f.lineup.diagnostics.entries
              .map((entry) => entry.context['reason'])
              .toList();
          await f.close(tester);
          expect(tuned, isTrue);
          expect(kinds, [LoadKind.direct]);
          expect(
            reasons,
            contains(unknown ? 'capabilitiesUnknown' : 'decisionUnavailable'),
          );
        },
      );
    }

    for (final (code, cause) in [
      (2000, PlaybackFailureCause.sessionUnsupported),
      (2003, PlaybackFailureCause.sessionUnsupported),
      (2001, PlaybackFailureCause.sessionBandwidth),
      (2999, PlaybackFailureCause.sessionUnavailable),
    ]) {
      testWidgets(
        'session decision $code retains the failed program and Retry',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp();
          f.expected.add('decision');
          f.decisionCode = code;
          expect(await f.tune(tester), isFalse);
          f.expectFailure(cause);
          expect(f.startIds, isEmpty);
          await f.close(tester);
        },
      );
    }

    testWidgets('capacity decision surfaces Retry without issuing a session', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expected.add('decision');
      f.decisionCode = 2002;
      expect(await f.tune(tester), isFalse);
      f.expectFailure(PlaybackFailureCause.sessionCapacity);
      expect(f.coordinator.canRetry, isTrue);
      expect(
        f.coordinator.error,
        "The Plex server’s stream limit has been reached.",
      );
      expect(f.startIds, isEmpty);
      await f.close(tester);
    });

    testWidgets('failed master start is cleaned and leaves Retry', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.startStatus = 503;
      f.expected.addAll(['decision', 'start.m3u8', 'stop']);
      expect(await f.tune(tester), isFalse);
      expect(f.coordinator.canRetry, isTrue);
      expect(
        f.coordinator.error,
        "The Plex server can’t convert this program right now.",
      );
      expect(f.player.loads, isEmpty);
      expect(f.stops, f.startIds);
      await f.close(tester);
    });

    testWidgets(
      'five rapid tunes discard a late start and load only the winner',
      (tester) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expected.addAll(['decision', 'start.m3u8']);
        f.holdStart = Completer<void>();
        final first = f.coordinator.tune('one');
        await tester.pump();
        expect(f.startIds, hasLength(1));
        f.expected.addAll([
          'stop',
          'decision',
          'start.m3u8',
          'variant',
          'stop',
        ]);
        final later = [
          for (final channel in ['two', 'three', 'four', 'five'])
            f.coordinator.tune(channel),
        ];
        f.holdStart!.complete();
        await f.waitForNativeLoads(tester, 1);
        expect(await first, isFalse);
        expect(await Future.wait(later), [false, false, false, true]);
        expect(f.startIds, hasLength(2));
        expect(f.stops, [f.startIds.first]);
        expect(f.player.loads, hasLength(1));
        expect(f.starts.last['path'], '/library/metadata/five');
        await f.close(tester);
      },
    );

    for (final unauthorized in [false, true]) {
      testWidgets(
        'native session failure restarts once (unauthorized=$unauthorized)',
        (tester) async {
          final f = _SessionFixture(android: false);
          await f.setUp();
          f.expectSession();
          f.expectSession();
          expect(await f.tune(tester), isTrue);
          f.player.observe(const Duration(seconds: 22), demuxerStartTime: 1800);
          void failLoad() {
            f.player.observe(
              Duration.zero,
              state: PlayerState.error,
              failureCode: unauthorized ? 'http_error' : 'source_open_error',
              httpStatus: unauthorized ? 401 : null,
            );
          }

          failLoad();
          await f.waitForNativeLoads(tester, 2);
          expect(f.startIds, hasLength(2));
          expect(f.starts.last['offset'], '1812');
          expect(f.player.loadPlexTokens, [null, null]);
          failLoad();
          await tester.pump();
          expect(f.startIds, hasLength(2));
          expect(f.coordinator.error, isNotNull);
          if (unauthorized) {
            f.expectFailure(PlaybackFailureCause.sessionChildUnauthorized);
            expect(
              f.coordinator.status.failureCode,
              'session-child-unauthorized',
            );
          }
          await f.close(tester);
        },
      );
    }

    testWidgets('audio decode fallback is forced once per occurrence', (
      tester,
    ) async {
      final f = _SessionFixture(android: false, local: true);
      await f.setUp();
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      void decodeFailure() => f.player.observe(
        live,
        state: PlayerState.error,
        failureCode: 'audio_decode_error',
      );
      decodeFailure();
      await f.waitForNativeLoads(tester, 2);
      expect(f.decisions.single['directPlay'], '0');
      expect(f.starts.single['offset'], '1800');
      expect(f.player.kinds, [LoadKind.direct, LoadKind.plexSession]);

      // Explicitly retuning the same occurrence goes through policy again.
      expect(await f.tune(tester), isTrue);
      decodeFailure();
      await tester.pump();
      expect(f.startIds, hasLength(1));
      expect(f.coordinator.error, isNotNull);
      await f.close(tester);
    });

    testWidgets(
      'session part advance stops first and starts the next part at zero',
      (tester) async {
        final f = _SessionFixture(android: false, multipart: true);
        await f.setUp();
        f.expectSession();
        f.expectSession();
        expect(await f.tune(tester), isTrue);
        f.player.observe(
          const Duration(minutes: 30, seconds: 10),
          state: PlayerState.ended,
          demuxerStartTime: 1800,
        );
        await tester.pump();
        expect(f.starts.map((entry) => entry['partIndex']), ['0', '1']);
        expect(f.starts.map((entry) => entry['offset']), ['1800', '0']);
        expect(f.coordinator.error, isNull);
        expect(f.player.seeks, isEmpty);
        await f.close(tester);
      },
    );

    for (final late in [30, 31]) {
      testWidgets('EOF rollover at $late seconds preserves media until end', (
        tester,
      ) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expectSession();
        f.expectSession();
        expect(await f.tune(tester), isTrue);
        f.player.observe(const Duration(seconds: 10), demuxerStartTime: 1792);
        expect(
          f.coordinator.position,
          const Duration(minutes: 29, seconds: 52),
        );
        f.now = f.anchor.add(
          _SessionFixture.mediaEnd + Duration(seconds: late),
        );
        expect(f.coordinator.currentProgram?.scheduled.item.id, 'one');
        expect(f.coordinator.nextProgram?.scheduled.item.id, 'two');
        expect(f.startIds, hasLength(1));
        f.player.observe(
          const Duration(minutes: 30, seconds: 18),
          state: PlayerState.ended,
          demuxerStartTime: 1792,
        );
        await tester.pump();
        expect(f.coordinator.currentProgram?.scheduled.item.id, 'two');
        expect(f.starts.last['offset'], late == 30 ? '0' : '31');
        expect(f.coordinator.error, isNull);
        expect(f.player.seeks, isEmpty);
        await f.close(tester);
      });
    }

    testWidgets('admitted session keeps its media across a slow Guide join', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.now = f.anchor.add(const Duration(minutes: 59, seconds: 59));
      f.expectSession();
      f.player.beforeLoadResult = () {
        f.now = f.anchor.add(const Duration(minutes: 60, seconds: 1));
        f.player.observe(const Duration(seconds: 10), demuxerStartTime: 3599);
      };
      expect(await f.tune(tester), isTrue);
      expect(f.coordinator.currentProgram?.scheduled.item.id, 'one');
      expect(f.coordinator.nextProgram?.scheduled.item.id, 'two');
      expect(f.starts.single['offset'], '3599');
      expect(f.player.seeks, isEmpty);
      await f.close(tester);
    });

    testWidgets('early EOF on a mapped session reports premature end', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      expect(await f.tune(tester), isTrue);
      f.player.observe(
        const Duration(seconds: 35),
        state: PlayerState.ended,
        demuxerStartTime: 1800,
      );
      await tester.pump();
      expect(f.coordinator.status.failureCode, 'premature_end');
      expect(f.coordinator.canRetry, isTrue);
      expect(f.startIds, hasLength(1));
      await f.close(tester);
    });

    for (final scenario in [
      (
        label: 'uses playback progress',
        observed: 120,
        step: -10,
        target: '110',
      ),
      (label: 'uses the mapped lead', observed: 45, step: 10, target: '55'),
      (
        label: 'uses the unsampled join',
        observed: null,
        step: 10,
        target: '70',
      ),
    ]) {
      testWidgets('separated relative session seek ${scenario.label}', (
        tester,
      ) async {
        final f = _SessionFixture(android: false);
        await f.setUp();
        f.expectSession();
        f.expectSession();
        f.expectSession();
        expect(await f.tune(tester), isTrue);

        final firstSeek = f.coordinator.seekTo(const Duration(seconds: 60));
        await tester.pump(const Duration(milliseconds: 400));
        await f.waitForNativeLoads(tester, 2);
        await firstSeek;
        expect(f.starts.last['offset'], '60');

        if (scenario.observed case final seconds?) {
          f.player.observe(
            Duration(seconds: 10),
            demuxerStartTime: seconds.toDouble(),
          );
          await tester.pump();
          expect(f.coordinator.position, Duration(seconds: seconds));
        }

        final relative = f.coordinator.seekBy(Duration(seconds: scenario.step));
        await tester.pump(const Duration(milliseconds: 400));
        await f.waitForNativeLoads(tester, 3);
        await relative;
        expect(f.starts.last['offset'], scenario.target);
        await f.close(tester);
      });
    }

    for (final newerQueued in [false, true]) {
      testWidgets(
        newerQueued
            ? 'newer queued session seek survives recovery of the previous load'
            : 'pending session seek keeps its intended target through recovery',
        (tester) async {
          final f = _SessionFixture(android: true);
          await f.setUp();
          for (var i = 0; i < 4; i++) {
            f.expectSession();
          }
          final tune = f.coordinator.tune('one');
          await f.waitForNativeLoads(tester, 1);
          f.player.observe(
            live + const Duration(seconds: 8),
            adjustment: adjustment,
          );
          await tester.pump();
          expect(await tune, isTrue);

          final first = f.coordinator.seekTo(const Duration(seconds: 60));
          await tester.pump(const Duration(milliseconds: 400));
          await f.waitForNativeLoads(tester, 2);
          f.player.observe(const Duration(seconds: 53), adjustment: adjustment);
          await tester.pump();
          final firstLanding = f.player.landing!;
          final queued = newerQueued
              ? f.coordinator.seekBy(const Duration(seconds: 10))
              : null;
          f.player.observe(
            const Duration(seconds: 53),
            state: PlayerState.error,
            failureCode: 'source_open_error',
          );
          firstLanding.complete();
          await f.waitForNativeLoads(tester, 3);
          expect(f.starts.last['offset'], '60');

          f.player.observe(const Duration(seconds: 53), adjustment: adjustment);
          await tester.pump();
          expect(f.coordinator.position, const Duration(seconds: 45));
          expect(f.coordinator.sessionAlignmentHeld, isTrue);
          final recoveryLanding = f.player.landing!;
          final relative = f.coordinator.seekBy(const Duration(seconds: 10));
          await tester.pump(const Duration(milliseconds: 400));
          await f.waitForNativeLoads(tester, 4);
          recoveryLanding.complete();
          final issued = f.starts.last['offset']!;
          f.player.observe(
            Duration(seconds: int.parse(issued) + 8),
            adjustment: adjustment,
          );
          await tester.pump();
          await Future.wait([first, ?queued, relative]);
          await f.close(tester);
          expect(issued, newerQueued ? '80' : '70');
        },
      );
    }

    testWidgets('session seek burst survives an older replacement settling', (
      tester,
    ) async {
      final f = _SessionFixture(android: false);
      await f.setUp();
      f.expectSession();
      f.expectSession();
      f.expectSession();
      expect(await f.tune(tester), isTrue);

      final hold = f.holdStart = Completer<void>();
      final first = f.coordinator.seekTo(const Duration(seconds: 60));
      await tester.pump(const Duration(milliseconds: 400));
      expect(f.starts.last['offset'], '60');

      final second = f.coordinator.seekBy(const Duration(seconds: 10));
      hold.complete();
      await f.waitForNativeLoads(tester, 2);
      await first;
      await tester.pump(const Duration(milliseconds: 200));
      final third = f.coordinator.seekBy(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 400));
      await f.waitForNativeLoads(tester, 3);
      await Future.wait([second, third]);
      expect(f.starts.map((start) => start['offset']), ['1800', '60', '80']);
      await f.close(tester);
    });

    testWidgets(
      'session seek burst uses intended target and aligns only the latest restart',
      (tester) async {
        final f = _SessionFixture(android: true);
        await f.setUp();
        f.expectSession();
        f.expectSession();
        final tune = f.coordinator.tune('one');
        await f.waitForNativeLoads(tester, 1);
        f.player.observe(
          live + const Duration(seconds: 8),
          adjustment: adjustment,
        );
        await tester.pump();
        expect(await tune, isTrue);

        final a = f.coordinator.seekBy(const Duration(seconds: 30));
        await tester.pump(const Duration(milliseconds: 200));
        final b = f.coordinator.seekBy(const Duration(seconds: -10));
        await tester.pump(const Duration(milliseconds: 399));
        expect(f.startIds, hasLength(1));
        await tester.pump(const Duration(milliseconds: 1));
        await f.waitForNativeLoads(tester, 2);
        expect(f.starts.last['offset'], '1820');
        expect(f.player.loadStartPaused, [true, true]);
        final restart = live + const Duration(seconds: 20);
        f.player.observe(
          restart,
          adjustment: adjustment,
          fromGeneration: f.player.loadGenerations.first,
        );
        await tester.pump();
        expect(f.player.alignments, isEmpty);
        f.player.observe(restart, adjustment: adjustment);
        await tester.pump();
        expect(f.player.alignments, [restart + const Duration(seconds: 8)]);
        f.player.landing!.complete();
        await tester.pump();
        await Future.wait([a, b]);
        expect(f.player.seeks, isEmpty);
        expect(f.startIds, hasLength(2));
        await f.close(tester);
      },
    );
  });

  group('subtitle selection reconciliation through the real transport', () {
    const channel = MethodChannel('lineup/native_player');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late MethodChannelNativePlayer player;
    late PlayerCoordinator coordinator;
    final calls = <MethodCall>[];
    String? rejection;
    Completer<void>? delayedInvoke;
    var autoLifecycle = false;
    int getLoadId() =>
        calls.lastWhere((c) => c.method == 'load').arguments['loadId'] as int;
    Future<void> tracks(bool selected, {int id = 1}) => _nativeEvent({
      'type': 'property',
      'name': 'track-list',
      'loadId': getLoadId(),
      'value': [
        {'id': id, 'type': 'sub', 'selected': selected},
      ],
    });
    Future<void> cues(String? text, {int? loadId}) => _nativeEvent({
      'type': 'property',
      'name': 'subtitle-cues',
      'loadId': loadId ?? getLoadId(),
      'value': text == null
          ? <Object>[]
          : [
              {
                'align': 2,
                'lines': [
                  [
                    {'text': text},
                  ],
                ],
              },
            ],
    });
    String? current(ValueListenable<SubtitleCues> source) =>
        source.value.isEmpty
        ? null
        : source.value.cues.single.lines.single.single.text;
    Future<void> result(MethodCall call, bool success) => _nativeEvent({
      'type': 'trackResult',
      'requestId': call.arguments['requestId'],
      'loadId': call.arguments['loadId'],
      'success': success,
    });
    Future<void> load() async {
      final loading = coordinator.loadInitialMedia(
        Uri.parse('file:///subtitle-reconciliation-fixture.mkv'),
      );
      await pumpEventQueue(times: 3);
      await _nativeEvent({
        'type': 'state',
        'state': 'playing',
        'loadId': getLoadId(),
      });
      await loading;
    }

    setUp(() async {
      rejection = null;
      delayedInvoke = null;
      autoLifecycle = false;
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'selectTrack' && delayedInvoke != null) {
          final pending = delayedInvoke!;
          delayedInvoke = null;
          await pending.future;
        }
        if (autoLifecycle && call.method == 'stop') {
          await _nativeEvent({
            'type': 'stopResult',
            'stopId': call.arguments['stopId'],
            'success': true,
          });
        }
        if (autoLifecycle && call.method == 'load') {
          await _nativeEvent({
            'type': 'state',
            'state': 'playing',
            'loadId': call.arguments['loadId'],
          });
        }
        if (call.method == 'selectTrack' && rejection != null) {
          throw PlatformException(code: rejection!);
        }
        return null;
      });
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      player = MethodChannelNativePlayer();
      await player.initialize();
      coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(() async {
        coordinator.dispose();
        await player.dispose();
        guide.dispose();
        lineup.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      await load();
    });
    for (final batch in ['clear-delivered', 'clear-coalesced']) {
      for (final completion in ['before-cue', 'after-cue', 'after-track']) {
        test(
          'successful selection separates execution and observation: $batch $completion',
          () async {
            await tracks(true);
            await cues('fixture A');
            final selection = coordinator.selectTrack(
              PlayerTrackType.subtitle,
              2,
            );
            await pumpEventQueue(times: 2);
            final request = calls.lastWhere((c) => c.method == 'selectTrack');
            if (batch == 'clear-delivered') await cues(null);
            if (completion == 'before-cue') {
              await result(request, true);
              await selection;
            }
            await cues('fixture B');
            if (completion == 'after-cue') {
              await result(request, true);
              await selection;
            }
            await tracks(true, id: 2);
            if (completion == 'after-track') {
              await result(request, true);
              await selection;
            }
            expect(current(player.subtitleCues), 'fixture B');
            expect(current(coordinator.subtitleCues), 'fixture B');
          },
        );
      }
      test(
        'automatic fresh cue precedes selected ID without a Dart request: $batch',
        () async {
          await tracks(true);
          await cues('fixture A');
          if (batch == 'clear-delivered') await cues(null);
          await cues('fixture B');
          await tracks(true, id: 2);
          expect(current(player.subtitleCues), 'fixture B');
          expect(current(coordinator.subtitleCues), 'fixture B');
        },
      );
    }
    test('automatic native clear without a replacement cue invalidates prior content', () async {
      await tracks(true);
      await cues('fixture A');
      await cues(null);
      await tracks(true, id: 2);
      expect(player.subtitleCues.value.isEmpty, isTrue);
      expect(coordinator.subtitleCues.value.isEmpty, isTrue);
    });
    for (final id in <int?>[null, 2]) {
      for (final failure in ['command_queue_full', 'trackResult']) {
        test(
          'rejection restores pre-request cue with no new native events: id=$id $failure',
          () async {
            await tracks(true);
            await cues('fixture unchanged long caption');
            rejection = failure == 'trackResult' ? null : failure;
            final selection = coordinator.selectTrack(
              PlayerTrackType.subtitle,
              id,
            );
            await pumpEventQueue(times: 2);
            if (failure == 'trackResult') {
              await result(
                calls.lastWhere((c) => c.method == 'selectTrack'),
                false,
              );
            }
            await selection;
            expect(
              current(player.subtitleCues),
              'fixture unchanged long caption',
            );
            expect(
              current(coordinator.subtitleCues),
              'fixture unchanged long caption',
            );
          },
        );
      }
    }
    for (final invalidation in ['empty', 'off', 'different-track']) {
      test(
        'rejection cannot roll back native $invalidation observation',
        () async {
          await tracks(true);
          await cues('fixture retired caption');
          final selection = coordinator.selectTrack(
            PlayerTrackType.subtitle,
            2,
          );
          await pumpEventQueue(times: 2);
          final request = calls.lastWhere((c) => c.method == 'selectTrack');
          switch (invalidation) {
            case 'empty':
              await cues(null);
            case 'off':
              await tracks(false);
            case 'different-track':
              await tracks(true, id: 2);
          }
          await result(request, false);
          await selection;
          expect(player.subtitleCues.value.isEmpty, isTrue);
          expect(coordinator.subtitleCues.value.isEmpty, isTrue);
          await tracks(true, id: invalidation == 'different-track' ? 2 : 1);
          expect(player.subtitleCues.value.isEmpty, isTrue);
          expect(coordinator.subtitleCues.value.isEmpty, isTrue);
        },
      );
    }
    test(
      'fresh cue during selection belongs to the newly observed track',
      () async {
        await tracks(true);
        await cues('fixture previous track');
        final selection = coordinator.selectTrack(PlayerTrackType.subtitle, 2);
        await pumpEventQueue(times: 2);
        final request = calls.lastWhere((c) => c.method == 'selectTrack');
        await cues('fixture newly selected track');
        await tracks(true, id: 2);
        await result(request, false);
        await selection;
        expect(current(player.subtitleCues), 'fixture newly selected track');
        expect(
          current(coordinator.subtitleCues),
          'fixture newly selected track',
        );
      },
    );
    for (final failure in ['command_queue_full', 'trackResult']) {
      test(
        'rejected subtitle Off resumes current cues without another track list: $failure',
        () async {
          await tracks(true);
          await cues('fixture before request');
          rejection = failure == 'trackResult' ? null : failure;
          final off = coordinator.selectTrack(PlayerTrackType.subtitle, null);
          await pumpEventQueue(times: 2);
          if (failure == 'trackResult') {
            expect(coordinator.subtitleCues.value.isEmpty, isTrue);
          } else {
            expect(current(coordinator.subtitleCues), 'fixture before request');
          }
          if (failure == 'trackResult') {
            await cues('fixture during pending Off');
          }
          if (failure == 'trackResult') {
            await result(
              calls.lastWhere((c) => c.method == 'selectTrack'),
              false,
            );
          }
          await off;
          if (failure == 'trackResult') {
            expect(
              current(coordinator.subtitleCues),
              'fixture during pending Off',
            );
          }
          await cues('fixture after rejection');
          expect(current(player.subtitleCues), 'fixture after rejection');
          expect(current(coordinator.subtitleCues), 'fixture after rejection');
          expect(coordinator.status.state, PlayerState.playing);
        },
      );
    }
    test('Off snapshot then cue before selected snapshot retains the first long cue across both gates', () async {
      await tracks(false);
      await cues('fixture first long cue');
      expect(coordinator.subtitleCues.value.isEmpty, isTrue);
      await tracks(true);
      expect(current(player.subtitleCues), 'fixture first long cue');
      expect(current(coordinator.subtitleCues), 'fixture first long cue');
      var notifications = 0;
      coordinator.addListener(() => notifications++);
      await cues('fixture next cue');
      expect(current(coordinator.subtitleCues), 'fixture next cue');
      expect(notifications, 0);
    });
    test('empty and Off events invalidate pending cues before selected observation', () async {
      for (final invalidation in ['empty', 'off']) {
        await tracks(false);
        await cues('fixture must not return');
        switch (invalidation) {
          case 'empty':
            await cues(null);
          case 'off':
            await tracks(false);
        }
        await tracks(true);
        expect(player.subtitleCues.value.isEmpty, isTrue, reason: invalidation);
        expect(
          coordinator.subtitleCues.value.isEmpty,
          isTrue,
          reason: invalidation,
        );
      }
    });
    test('stale cue leaves a pending current cue intact', () async {
      await tracks(false);
      await cues('fixture must return');
      await cues('fixture stale', loadId: -1);
      await tracks(true);
      expect(current(player.subtitleCues), 'fixture must return');
      expect(current(coordinator.subtitleCues), 'fixture must return');
    });
    test(
      'stale cue during a pending request does not cancel rejection rollback',
      () async {
        await tracks(true);
        await cues('fixture before request');
        final selection = coordinator.selectTrack(PlayerTrackType.subtitle, 2);
        await pumpEventQueue(times: 2);
        final request = calls.lastWhere((c) => c.method == 'selectTrack');
        await cues('fixture stale', loadId: -1);
        await result(request, false);
        await selection;
        expect(current(player.subtitleCues), 'fixture before request');
        expect(current(coordinator.subtitleCues), 'fixture before request');
      },
    );
    for (final terminal in ['ended', 'error']) {
      test('pending cue cannot replay after $terminal', () async {
        await tracks(false);
        await cues('fixture pending before terminal');
        autoLifecycle = true;
        await _nativeEvent({
          'type': 'state',
          'state': terminal,
          'loadId': getLoadId(),
        });
        await pumpEventQueue(times: 3);
        await tracks(true);
        await cues('fixture late after terminal');
        expect(player.subtitleCues.value.isEmpty, isTrue);
        expect(coordinator.subtitleCues.value.isEmpty, isTrue);
      });
    }
    for (final outcome in ['invoke', 'trackResult']) {
      for (final supersededBy in [
        'load',
        'stop',
        'dispose',
        'laterOff',
        'laterOn',
        'audio',
      ]) {
        test(
          'late rejected Off ($outcome) respects newer $supersededBy state across both gates',
          () async {
            await tracks(true);
            final oldLoad = getLoadId();
            await cues('fixture before Off');
            final heldInvoke = outcome == 'invoke' ? Completer<void>() : null;
            delayedInvoke = heldInvoke;
            final off = coordinator.selectTrack(PlayerTrackType.subtitle, null);
            await pumpEventQueue(times: 2);
            final oldRequest = calls.lastWhere(
              (c) => c.method == 'selectTrack',
            );
            Future<void>? later;
            switch (supersededBy) {
              case 'load':
                autoLifecycle = true;
                await coordinator.tune('channel-b');
                await tracks(false);
              case 'stop':
                autoLifecycle = true;
                await coordinator.stop();
              case 'dispose':
                coordinator.dispose();
                await player.dispose();
              case 'laterOff':
                later = coordinator.selectTrack(PlayerTrackType.subtitle, null);
              case 'laterOn':
                later = coordinator.selectTrack(PlayerTrackType.subtitle, 1);
              case 'audio':
                later = coordinator.selectTrack(PlayerTrackType.audio, 2);
            }
            await pumpEventQueue(times: 2);
            if (heldInvoke != null) {
              heldInvoke.completeError(
                PlatformException(code: 'command_queue_full'),
              );
            } else {
              await result(oldRequest, false);
            }
            await off;
            if (supersededBy == 'laterOff') {
              await cues('fixture while newer Off is pending');
              expect(player.subtitleCues.value.isEmpty, isTrue);
              expect(coordinator.subtitleCues.value.isEmpty, isTrue);
            }
            if (later != null) {
              final latestRequest = calls.lastWhere(
                (c) => c.method == 'selectTrack',
              );
              await result(latestRequest, true);
              if (supersededBy == 'laterOff') await tracks(false);
              if (supersededBy == 'laterOn') await tracks(true);
              await later;
            }
            await cues('fixture late old load', loadId: oldLoad);
            if (supersededBy == 'laterOn' || supersededBy == 'audio') {
              expect(
                current(coordinator.subtitleCues),
                'fixture late old load',
              );
            } else {
              expect(
                player.subtitleCues.value.isEmpty,
                isTrue,
                reason: supersededBy,
              );
              expect(
                coordinator.subtitleCues.value.isEmpty,
                isTrue,
                reason: supersededBy,
              );
            }
            if (supersededBy == 'load') {
              // A delayed completion from the retired load must not revive its cue.
              await tracks(true);
              expect(coordinator.subtitleCues.value.isEmpty, isTrue);
              await cues('fixture new load');
              expect(current(coordinator.subtitleCues), 'fixture new load');
            }
          },
        );
      }
    }
  });
  group('subtitle presentation', () {
    testWidgets(
      'device appearance shares native scale, coalesces and restores saved size',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const channel = MethodChannel('lineup/device_captions');
        final messenger = tester.binding.defaultBinaryMessenger;
        final response = Completer<Object?>();
        final methods = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          methods.add(call.method);
          return call.method == 'read' ? response.future : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final player = _SubtitlePlayer();
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(
              size: SubtitleSize.p150,
              useDeviceStyle: true,
            ),
          ),
        );
        await tester.pump();
        final loading = f.coordinator.loadInitialMedia(
          Uri.parse('file:///subtitle-fixture.mkv'),
        );
        await tester.pump();
        expect(player.subtitleCommandOrder, ['presentation', 'load']);
        expect(player.subtitlePresentations.single.scale, 1.5);
        final releasePreview = f.coordinator.subtitleAppearance.retain();
        expect(methods, ['listen', 'read']);
        response.complete({'enabled': false, 'fontScale': 2.0});
        await tester.pump();
        await loading;
        expect(f.coordinator.subtitleAppearance.value.scale, 2);
        expect(player.subtitlePresentations.last.scale, 2);
        Future<void> changed(double scale, {int color = 0xffffffff}) =>
            messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('changed', {
                  'enabled': false,
                  'fontScale': scale,
                  'foreground': color,
                }),
              ),
              (_) {},
            );
        final count = player.subtitlePresentations.length;
        await changed(2, color: 0xff00ffff);
        await tester.pump();
        expect(player.subtitlePresentations, hasLength(count));
        expect(f.coordinator.subtitleAppearance.value.textColor, 0xff00ffff);
        player.rejection = MissingPluginException();
        await changed(2.5);
        await tester.pump();
        final rejectedCount = player.subtitlePresentations.length;
        player.rejection = null;
        await changed(2.5, color: 0xffff00ff);
        await tester.pump();
        expect(player.subtitlePresentations, hasLength(rejectedCount));
        player.pending = Completer<void>();
        await changed(3);
        await changed(9);
        await changed(.01);
        expect(player.subtitlePresentations.last.scale, 3);
        final pending = player.pending!;
        player.pending = null;
        pending.complete();
        await tester.pump();
        expect(player.subtitlePresentations.last.scale, .25);
        expect(f.coordinator.subtitleAppearance.value.scale, .25);
        releasePreview();
        expect(methods.where((m) => m == 'cancel'), isEmpty);
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p150),
          ),
        );
        await tester.pump();
        expect(player.subtitlePresentations.last.scale, 1.5);
        expect(f.coordinator.subtitleAppearance.value.scale, 1.5);
        expect(methods, ['listen', 'read', 'cancel']);
        f.coordinator.dispose();
        f.disposed = true;
        final sent = player.subtitlePresentations.length;
        await changed(4);
        await tester.pump();
        expect(player.subtitlePresentations, hasLength(sent));
        debugDefaultTargetPlatformOverride = null;
      },
    );
    testWidgets(
      'late initial device read cannot send after coordinator disposal',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const channel = MethodChannel('lineup/device_captions');
        final response = Completer<Object?>();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'read' ? response.future : null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final player = _SubtitlePlayer();
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(useDeviceStyle: true),
          ),
        );
        await tester.pump();
        f.coordinator.dispose();
        f.disposed = true;
        final sent = player.subtitlePresentations.length;
        response.complete({'enabled': false, 'fontScale': 3.0});
        await tester.pump();
        expect(player.subtitlePresentations, hasLength(sent));
        debugDefaultTargetPlatformOverride = null;
      },
    );
    testWidgets(
      'synchronous presentation-before-load, reuse and appearance-only commits',
      (tester) async {
        final player = _SubtitlePlayer();
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        player.pending = Completer<void>();
        final loading = f.coordinator.loadInitialMedia(
          Uri.parse('file:///subtitle-fixture.mkv'),
        );
        await tester.pump();
        expect(player.subtitleCommandOrder, ['presentation', 'load']);
        player.pending!.complete();
        await loading;
        await f.coordinator.tune('channel-b');
        expect(player.subtitlePresentations, hasLength(1));
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(
              textColor: SubtitleColor.red,
              font: SubtitleFont.cursive,
            ),
          ),
        );
        await tester.pump();
        expect(player.subtitlePresentations, hasLength(1));
        f.coordinator.dispose();
        f.disposed = true;
      },
    );
    testWidgets(
      'late restore and three rapid commits coalesce to first and latest',
      (tester) async {
        final player = _SubtitlePlayer()..pending = Completer<void>();
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p125),
          ),
        );
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p150),
          ),
        );
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(
              size: SubtitleSize.p300,
              position: SubtitlePosition.highest,
              styleStyledSubtitles: true,
            ),
          ),
        );
        expect(player.subtitlePresentations.map((p) => p.scale), [1.25]);
        final pending = player.pending!;
        player.pending = null;
        pending.complete();
        await tester.pump();
        expect(player.subtitlePresentations.map((p) => p.scale), [1.25, 3]);
        expect(player.subtitlePresentations.last.imageRaise, .15);
        expect(player.subtitlePresentations.last.lineupDrawsStyled, isTrue);
        f.coordinator.dispose();
        f.disposed = true;
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p50),
          ),
        );
        await tester.pump();
        expect(player.subtitlePresentations, hasLength(2));
        f.coordinator.dispose();
        f.disposed = true;
      },
    );
    testWidgets(
      'rejection never blocks load or errors playback and next load retries',
      (tester) async {
        final player = _SubtitlePlayer()
          ..rejection = const PlayerUnavailable(
            'fixture rejection',
            failureCode: 'invalid_argument',
          );
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        f.lineup.diagnostics.enabled = true;
        await f.coordinator.loadInitialMedia(
          Uri.parse('file:///subtitle-fixture.mkv'),
        );
        await tester.pump();
        expect(player.loads, hasLength(1));
        expect(f.coordinator.status.state, isNot(PlayerState.error));
        expect(
          f.lineup.diagnostics.entries
              .where((e) => e.message == 'Subtitle presentation rejected')
              .single
              .context,
          {'subtitleError': 'invalid_argument'},
        );
        player.rejection = null;
        await f.coordinator.tune('channel-b');
        expect(player.subtitlePresentations, hasLength(2));
        f.coordinator.dispose();
        f.disposed = true;
      },
    );
    testWidgets(
      'newest commit survives rejected in-flight command; disposed completion never sends',
      (tester) async {
        final player = _SubtitlePlayer()..pending = Completer<void>();
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p125),
          ),
        );
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p300),
          ),
        );
        final pending = player.pending!;
        player.pending = null;
        pending.completeError(
          const PlayerUnavailable(
            'fixture rejection',
            failureCode: 'native_command_error',
          ),
        );
        await tester.pump();
        expect(player.subtitlePresentations.map((p) => p.scale), [1.25, 3]);
        player.pending = Completer<void>();
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p50),
          ),
        );
        f.lineup.setSettings(
          f.lineup.settings.copyWith(
            subtitleStyle: const SubtitleStyle(size: SubtitleSize.p75),
          ),
        );
        f.coordinator.dispose();
        f.disposed = true;
        player.pending!.complete();
        await tester.pump();
        expect(player.subtitlePresentations.map((p) => p.scale), [1.25, 3, .5]);
      },
    );
    testWidgets('load queues latest before an older presentation settles', (
      tester,
    ) async {
      final player = _SubtitlePlayer()..pending = Completer<void>();
      final f = _ContinuationFixture(player: player);
      addTearDown(f.close);
      f.lineup.diagnostics.enabled = true;
      f.lineup.setSettings(
        f.lineup.settings.copyWith(
          subtitleStyle: const SubtitleStyle(size: SubtitleSize.p125),
        ),
      );
      f.lineup.setSettings(
        f.lineup.settings.copyWith(
          subtitleStyle: const SubtitleStyle(size: SubtitleSize.p300),
        ),
      );
      final old = player.pending!;
      player.pending = null;
      await f.coordinator.loadInitialMedia(
        Uri.parse('file:///subtitle-fixture.mkv'),
      );
      expect(player.subtitleCommandOrder, [
        'presentation',
        'presentation',
        'load',
      ]);
      f.lineup.diagnostics.enabled = true;
      old.completeError(MissingPluginException());
      await tester.pump();
      expect(player.subtitlePresentations.map((p) => p.scale), [1.25, 3]);
      expect(
        f.lineup.diagnostics.entries
            .where((e) => e.message == 'Subtitle presentation rejected')
            .single
            .context,
        {'subtitleError': 'missing_plugin'},
      );
      await f.coordinator.tune('channel-b');
      expect(player.subtitlePresentations, hasLength(2));
      f.coordinator.dispose();
      f.disposed = true;
    });
    testWidgets(
      'cues use an independent listenable and clear through lifecycle',
      (tester) async {
        final player = _SubtitlePlayer();
        final f = _ContinuationFixture(player: player);
        addTearDown(f.close);
        await f.coordinator.loadInitialMedia(
          Uri.parse('file:///subtitle-fixture.mkv'),
        );
        await tester.pump();
        var rebuilds = 0;
        f.coordinator.addListener(() => rebuilds++);
        final cues = SubtitleCues([
          SubtitleCue(
            align: 2,
            lines: [
              [const SubtitleSegment(text: 'fixture')],
            ],
          ),
        ]);
        player.emitSubtitleCues(cues);
        expect(f.coordinator.subtitleCues.value, same(cues));
        expect(rebuilds, 0);
        await f.coordinator.tune('channel-b');
        expect(f.coordinator.subtitleCues.value.isEmpty, isTrue);
        player.emitSubtitleCues(cues);
        await f.coordinator.selectTrack(PlayerTrackType.subtitle, null);
        expect(f.coordinator.subtitleCues.value.isEmpty, isTrue);
        player.emitSubtitleCues(cues);
        expect(f.coordinator.subtitleCues.value.isEmpty, isTrue);
        await f.coordinator.tune('channel-0');
        player.emitSubtitleCues(cues);
        await f.coordinator.stop();
        expect(f.coordinator.subtitleCues.value.isEmpty, isTrue);
        await f.coordinator.tune('channel-b');
        player.emitSubtitleCues(cues);
        player.emitStatus(
          PlayerState.error,
          generation: player.loadGenerations.last,
        );
        await tester.pump();
        expect(f.coordinator.subtitleCues.value.isEmpty, isTrue);
        await f.coordinator.tune('channel-0');
        player.emitSubtitleCues(cues);
        f.coordinator.dispose();
        f.disposed = true;
        expect(f.coordinator.subtitleCues.value.isEmpty, isTrue);
      },
    );
  });
  testWidgets(
    'channel tag window rejects stale tunes, continuations and duplicate playing',
    (tester) async {
      final f = _ContinuationFixture();
      addTearDown(f.close);
      await f.coordinator.tune('channel-b');
      final firstGeneration = f.player.loadGenerations.last;
      f.player.emitStatus(PlayerState.ready, generation: firstGeneration);
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.player.emitStatus(PlayerState.playing, generation: firstGeneration);
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isTrue);
      await tester.pump(const Duration(seconds: 4));
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.player.emitStatus(PlayerState.playing, generation: firstGeneration);
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.endNaturally();
      await tester.pump();
      expect(f.player.loads, hasLength(2));
      f.player.emitStatus(
        PlayerState.ready,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      f.player.emitStatus(
        PlayerState.playing,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      await f.coordinator.tune('channel-0');
      f.player.emitStatus(PlayerState.playing, generation: firstGeneration);
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.player.emitStatus(
        PlayerState.playing,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isTrue);
      await f.coordinator.retry();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.player.emitStatus(
        PlayerState.playing,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isTrue);
      await f.coordinator.stop();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.coordinator.dispose();
      f.disposed = true;
    },
  );

  testWidgets(
    'channel tag window covers initial media, channel step and foreground resume',
    (tester) async {
      final f = _ContinuationFixture(isTv: true);
      addTearDown(f.close);
      await f.coordinator.loadInitialMedia(Uri.parse('file:///synthetic.mp4'));
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.player.emitStatus(
        PlayerState.playing,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isTrue);
      final step = f.coordinator.nextChannel();
      expect(f.coordinator.channelTagWindowActive, isFalse);
      await tester.pump(const Duration(milliseconds: 250));
      await step;
      f.player.emitStatus(
        PlayerState.playing,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isTrue);
      await f.coordinator.setApplicationForeground(false);
      expect(f.coordinator.channelTagWindowActive, isFalse);
      await f.coordinator.setApplicationForeground(true);
      expect(f.coordinator.channelTagWindowActive, isFalse);
      f.player.emitStatus(
        PlayerState.playing,
        generation: f.player.loadGenerations.last,
      );
      await tester.pump();
      expect(f.coordinator.channelTagWindowActive, isTrue);
      f.coordinator.dispose();
      f.disposed = true;
      await tester.pump(const Duration(seconds: 5));
      expect(f.coordinator.channelTagWindowActive, isFalse);
    },
  );

  group('Guide activation ownership', () {
    test(
      'different channel and explicit tune still replace playback',
      () async {
        final f = _ContinuationFixture();
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        expect(await f.coordinator.activateFromGuide('channel-b'), isTrue);
        expect(f.lineup.playbackRequests, 2);
        expect(f.player.loads, hasLength(2));
        expect(f.player.stops, 1);
        await f.coordinator.tune('channel-b');
        expect(f.lineup.playbackRequests, 3);
        expect(f.player.loads, hasLength(3));
        expect(f.player.stops, 2);
      },
    );

    for (final state in [
      PlayerState.idle,
      PlayerState.loading,
      PlayerState.ready,
      PlayerState.stopped,
      PlayerState.unsupported,
      PlayerState.error,
    ]) {
      test('$state cannot reuse a selected channel', () async {
        final f = _ContinuationFixture();
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        f.player.emitStatus(state, generation: f.player.loadGenerations.last);
        await Future<void>.delayed(Duration.zero);
        expect(await f.coordinator.activateFromGuide('channel-0'), isTrue);
        expect(f.lineup.playbackRequests, 2);
        expect(f.player.loads, hasLength(2));
        expect(f.player.stops, 1);
      });
    }

    test(
      'selected channel without active playback acquires its first request',
      () async {
        final f = _ContinuationFixture();
        addTearDown(f.close);
        expect(f.lineup.currentChannelId, 'channel-0');
        expect(await f.coordinator.activateFromGuide('channel-0'), isTrue);
        expect(f.lineup.playbackRequests, 1);
        expect(f.player.loads, hasLength(1));
      },
    );

    test('explicit stop requires a fresh request', () async {
      final f = _ContinuationFixture();
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      await f.coordinator.stop();
      expect(await f.coordinator.activateFromGuide('channel-0'), isTrue);
      expect(f.lineup.playbackRequests, 2);
      expect(f.player.loads, hasLength(2));
      expect(f.player.stops, 1);
    });

    for (final seconds in [-1, 120, 360]) {
      test(
        'clock offset $seconds catches up to the actual occurrence',
        () async {
          final f = _ContinuationFixture();
          addTearDown(f.close);
          await f.coordinator.tune('channel-0');
          final initial = f.coordinator.currentProgram!;
          f.now = f.now.add(Duration(seconds: seconds));
          expect(await f.coordinator.activateFromGuide('channel-0'), isTrue);
          expect(f.lineup.playbackRequests, 2);
          expect(f.player.loads, hasLength(2));
          expect(f.player.stops, 1);
          expect(f.coordinator.currentProgram!.id, isNot(initial.id));
          if (seconds == 360) {
            expect(
              f.coordinator.currentProgram!.scheduled.item.id,
              initial.scheduled.item.id,
            );
          }
        },
      );
    }

    test('same occurrence id with a changed end cannot reuse', () async {
      final f = _ContinuationFixture();
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      final initial = f.coordinator.currentProgram!;
      f.guide.endAdjustment = const Duration(seconds: 1);
      expect(await f.coordinator.activateFromGuide('channel-0'), isTrue);
      expect(f.lineup.playbackRequests, 2);
      expect(f.player.loads, hasLength(2));
      expect(f.coordinator.currentProgram!.id, initial.id);
      expect(
        f.coordinator.currentProgram!.scheduled.end,
        isNot(initial.scheduled.end),
      );
    });

    for (final change in ['content', 'schedule']) {
      test('$change retirement waits for cleanup and acquires anew', () async {
        final native = _BlockingStopEventPlayer();
        final f = _ContinuationFixture(player: native);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        if (change == 'content') {
          f.lineup.changeContentScope();
        } else {
          f.lineup.replaceChannels([
            for (final channel in f.lineup.channels)
              Channel(
                id: channel.id,
                number: channel.number,
                name: channel.name,
                source: channel.source,
                playbackMode: channel.playbackMode,
                anchor: channel.anchor.add(const Duration(seconds: 1)),
                shuffleSeed: channel.shuffleSeed,
              ),
          ]);
        }
        await native.stopStarted.future;
        final activation = f.coordinator.activateFromGuide('channel-0');
        await Future<void>.delayed(Duration.zero);
        expect(f.lineup.playbackRequests, 1);
        expect(f.player.loads, hasLength(1));
        native.releaseStop.complete();
        expect(await activation, isTrue);
        expect(f.lineup.playbackRequests, 2);
        expect(f.player.loads, hasLength(2));
      });
    }

    test('background and disposed admission stay inert', () async {
      final f = _ContinuationFixture(isTv: true);
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      await f.coordinator.setApplicationForeground(false);
      expect(await f.coordinator.activateFromGuide('channel-0'), isFalse);
      expect(f.lineup.playbackRequests, 1);
      expect(f.player.loads, hasLength(1));
      expect(f.player.stops, 1);
      f.coordinator.dispose();
      f.disposed = true;
      expect(await f.coordinator.activateFromGuide('channel-0'), isFalse);
      expect(f.lineup.playbackRequests, 1);
      expect(f.player.loads, hasLength(1));
    });

    test(
      'pending explicit stop finishes before the replacement load',
      () async {
        final native = _BlockingStopEventPlayer();
        final f = _ContinuationFixture(player: native);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        final stop = f.coordinator.stop();
        await native.stopStarted.future;
        final activation = f.coordinator.activateFromGuide('channel-0');
        await Future<void>.delayed(Duration.zero);
        expect(f.lineup.playbackRequests, 1);
        native.releaseStop.complete();
        await stop;
        expect(await activation, isTrue);
        expect(f.lineup.playbackRequests, 2);
        expect(f.player.loads, hasLength(2));
      },
    );

    test('in-flight initial load is superseded through normal tune', () async {
      final native = _BlockingEventPlayer();
      final f = _ContinuationFixture(player: native);
      addTearDown(f.close);
      final initial = f.coordinator.tune('channel-0');
      await native.firstLoadStarted.future;
      final activation = f.coordinator.activateFromGuide('channel-0');
      native.releaseFirstLoad.complete();
      expect(await initial, isFalse);
      expect(await activation, isTrue);
      expect(f.lineup.playbackRequests, 2);
      expect(f.player.loads, hasLength(2));
      expect(f.player.stops, 1);
    });

    test(
      'in-flight replacement is superseded rather than reusing old media',
      () async {
        final native = _BlockingSecondLoadPlayer();
        final f = _ContinuationFixture(player: native);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        final replacement = f.coordinator.tune('channel-b');
        await native.secondLoadStarted.future;
        final activation = f.coordinator.activateFromGuide('channel-0');
        native.releaseSecondLoad.complete();
        expect(await replacement, isFalse);
        expect(await activation, isTrue);
        expect(f.lineup.playbackRequests, 3);
        expect(f.player.loads, hasLength(3));
        expect(f.coordinator.currentChannel!.id, 'channel-0');
      },
    );

    test('authorization recovery cannot reuse the rejected session', () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        blockAuthorizationRecovery: true,
      );
      final f = _ContinuationFixture(lineupController: lineup);
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      f.player.emitError(
        generation: f.player.loadGenerations.last,
        recoverable: true,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await lineup.recoveryStarted.future;
      final activation = f.coordinator.activateFromGuide('channel-0');
      lineup.finishRecovery.complete();
      expect(await activation, isTrue);
      expect(lineup.playbackRequests, 2);
      expect(f.player.loads, hasLength(2));
      expect(f.player.stops, 1);
    });

    test(
      'pending multipart transition is replaced by current scheduled playback',
      () async {
        final native = _BlockingSecondLoadPlayer();
        final f = _ContinuationFixture(
          player: native,
          parts: _parts(
            first: const Duration(seconds: 60),
            second: const Duration(seconds: 60),
          ),
        );
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        f.endNaturally();
        await native.secondLoadStarted.future;
        final activation = f.coordinator.activateFromGuide('channel-0');
        native.releaseSecondLoad.complete();
        expect(await activation, isTrue);
        expect(f.lineup.playbackRequests, 2);
        expect(f.player.loads, hasLength(3));
        expect(f.player.stops, 1);
      },
    );

    test('expired sleep takes priority over same live occurrence', () async {
      final f = _ContinuationFixture();
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      f.coordinator.setSleepTimer(const Duration(seconds: 10));
      f.now = f.now.add(const Duration(seconds: 10));
      expect(await f.coordinator.activateFromGuide('channel-0'), isFalse);
      expect(f.lineup.playbackRequests, 1);
      expect(f.player.loads, hasLength(1));
      expect(f.player.stops, 1);
      expect(f.coordinator.status.state, PlayerState.stopped);
      expect(f.coordinator.sleepDeadline, isNull);
    });
  });

  group('scheduled live join freshness', () {
    for (final positionBeforeReady in [false, true]) {
      test(
        'production READY ${positionBeforeReady ? 'after' : 'before'} position observation',
        () async {
          const channel = MethodChannel('lineup/native_player');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          final calls = <MethodCall>[];
          int? id;
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'load') id = call.arguments['loadId'] as int;
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final lineup = _TestLineup();
          var now = lineup.channels.last.anchor.add(
            const Duration(seconds: 10),
          );
          final guide = GuideController(
            lineup: lineup,
            clock: () => now,
            loadSchedule: (channel) async => _schedule(channel),
          );
          final player = MethodChannelNativePlayer();
          await player.initialize();
          final c = PlayerCoordinator(
            player: player,
            lineup: lineup,
            guide: guide,
            clock: () => now,
          );
          addTearDown(lineup.dispose);
          addTearDown(guide.dispose);
          addTearDown(player.dispose);
          addTearDown(c.dispose);
          final tune = c.tune('channel-b');
          await pumpEventQueue();
          now = now.add(const Duration(seconds: 13));
          Future<void> position() => _nativeEvent({
            'type': 'property',
            'loadId': id,
            'name': 'time-pos',
            'value': 0,
          });
          if (positionBeforeReady) await position();
          await _nativeEvent({
            'type': 'state',
            'loadId': id,
            'state': 'playing',
          });
          expect(await tune, isTrue);
          final seeks = calls.where((call) => call.method == 'seek').toList();
          expect(seeks, hasLength(positionBeforeReady ? 1 : 0));
          if (positionBeforeReady) {
            expect(seeks.single.arguments['seconds'], 23.0);
            expect(seeks.single.arguments['mode'], 'keyframes');
          } else {
            // No native position was available at the readiness decision. It is
            // unproven, not zero lag; no deferred timer or post-commit chase.
            await position();
            expect(calls.where((call) => call.method == 'seek'), isEmpty);
          }
          expect(player.position, Duration.zero);
        },
      );
    }

    for (final sample in [
      (delay: 4999, observed: 30000, seek: false),
      (delay: 5000, observed: 30000, seek: true),
      (delay: 13000, observed: 43000, seek: false),
      (delay: 13000, observed: 50000, seek: false),
    ]) {
      test('forward observed lag ${sample.delay}/${sample.observed}', () async {
        final p = _BlockingEventPlayer();
        final f = _ContinuationFixture(player: p);
        addTearDown(f.close);
        f.now = f.now.add(const Duration(seconds: 30));
        final tune = f.coordinator.tune('channel-b');
        await p.firstLoadStarted.future;
        f.now = f.now.add(Duration(milliseconds: sample.delay));
        p.position = Duration(milliseconds: sample.observed);
        p.emitStatus(
          PlayerState.playing,
          generation: p.loadGenerations.last,
          positionUpdated: true,
        );
        await pumpEventQueue();
        p.releaseFirstLoad.complete();
        expect(await tune, isTrue);
        expect(
          p.seeks,
          sample.seek
              ? [Duration(milliseconds: 30000 + sample.delay)]
              : isEmpty,
        );
        expect(p.seekModes, sample.seek ? [SeekMode.keyframes] : isEmpty);
        // The fake accepts a seek without reporting a landing. Policy must not
        // fabricate an observed position or chase that unchanged observation.
        expect(f.coordinator.position, Duration(milliseconds: sample.observed));
      });
    }

    for (final intent in ['none', 'pause']) {
      test(
        '$intent while corrective seek is pending cannot repeat catchup',
        () async {
          final p = _BlockingLiveJoinSeekPlayer();
          final f = _ContinuationFixture(player: p);
          addTearDown(f.close);
          f.now = f.now.add(const Duration(seconds: 30));
          final tune = f.coordinator.tune('channel-b');
          await p.firstLoadStarted.future;
          f.now = f.now.add(const Duration(seconds: 13));
          p.position = const Duration(seconds: 30);
          p.emitStatus(
            PlayerState.playing,
            generation: p.loadGenerations.last,
            positionUpdated: true,
          );
          await pumpEventQueue();
          p.releaseFirstLoad.complete();
          await p.firstSeekStarted.future;
          expect(p.seeks, [const Duration(seconds: 43)]);
          f.now = f.now.add(const Duration(seconds: 10));
          final control = intent == 'pause' ? f.coordinator.pause() : null;
          p.releaseFirstSeek.complete();
          expect(await tune, isTrue);
          if (control != null) await control;
          expect(p.seeks, [const Duration(seconds: 43)]);
          expect(p.seekModes, [SeekMode.keyframes]);
          expect(p.plays, 0);
          expect(f.coordinator.position, const Duration(seconds: 30));
        },
      );
    }

    for (final duringCorrection in [false, true]) {
      test(
        'explicit cross-part seek wins during ${duringCorrection ? 'corrective seek' : 'initial readiness'}',
        () async {
          final p = _BlockingLiveJoinSeekPlayer();
          final f = _ContinuationFixture(
            player: p,
            parts: _parts(
              first: const Duration(seconds: 60),
              second: const Duration(seconds: 60),
            ),
          );
          addTearDown(f.close);
          f.now = f.now.add(const Duration(seconds: 30));
          bool? settled;
          final tune = f.coordinator.tune('channel-b').then((result) {
            settled = result;
            return result;
          });
          await p.firstLoadStarted.future;
          f.now = f.now.add(const Duration(seconds: 13));
          p.position = const Duration(seconds: 30);
          p.emitStatus(
            PlayerState.playing,
            generation: p.loadGenerations.last,
            positionUpdated: true,
          );
          await pumpEventQueue();
          if (duringCorrection) {
            p.releaseFirstLoad.complete();
            await p.firstSeekStarted.future;
          }
          final seek = f.coordinator.seekTo(const Duration(seconds: 90));
          if (!duringCorrection) {
            await p.firstSeekStarted.future;
            p.releaseFirstSeek.complete();
          }
          await seek;
          await pumpEventQueue();
          final resultBeforeObsoleteWorkReturns = settled;
          if (duringCorrection) {
            p.releaseFirstSeek.complete();
          } else {
            p.releaseFirstLoad.complete();
          }
          expect(await tune, isTrue);
          expect(resultBeforeObsoleteWorkReturns, isTrue);
          await pumpEventQueue();
          expect(p.loads.last.path, '/part-2.mkv');
          expect(p.seeks, [
            if (duringCorrection) const Duration(seconds: 43),
            const Duration(seconds: 30),
          ]);
          expect(p.seekModes.last, SeekMode.exact);
          expect(p.stops, 0);
          expect(f.coordinator.error, isNull);
          expect(f.coordinator.currentProgram!.scheduled.item.id, 'short-0');
        },
      );
    }

    for (final programBoundary in [false, true]) {
      test('reloads current ${programBoundary ? 'program' : 'part'}', () async {
        final p = _BlockingEventPlayer();
        final f = _ContinuationFixture(
          player: p,
          parts: _parts(
            first: const Duration(seconds: 60),
            second: const Duration(seconds: 60),
          ),
        );
        addTearDown(f.close);
        f.now = f.now.add(Duration(seconds: programBoundary ? 115 : 50));
        final tune = f.coordinator.tune('channel-b');
        await p.firstLoadStarted.future;
        p.position = Duration(seconds: programBoundary ? 55 : 50);
        p.emitStatus(
          PlayerState.playing,
          generation: p.loadGenerations.last,
          positionUpdated: true,
        );
        await pumpEventQueue();
        f.now = f.now.add(Duration(seconds: programBoundary ? 10 : 20));
        p.releaseFirstLoad.complete();
        expect(await tune, isTrue);
        expect(p.loads, hasLength(2));
        expect(
          p.loads.last.path,
          programBoundary ? '/part-1.mkv' : '/part-2.mkv',
        );
        expect(
          p.loadStartPositions.last,
          Duration(seconds: programBoundary ? 5 : 10),
        );
        expect(
          f.coordinator.currentProgram!.scheduled.item.id,
          programBoundary ? 'short-1' : 'short-0',
        );
        expect(p.seeks, isEmpty);
      });
    }

    test(
      'another preparation boundary fails instead of reloading forever',
      () async {
        final p = _BlockingJoinBoundaryPlayer();
        final f = _ContinuationFixture(player: p);
        addTearDown(f.close);
        f.now = f.now.add(const Duration(seconds: 115));
        final tune = f.coordinator.tune('channel-b');
        await p.firstLoadStarted.future;
        f.now = f.now.add(const Duration(seconds: 10));
        p.releaseFirstLoad.complete();
        await p.secondLoadStarted.future;
        f.now = f.now.add(const Duration(seconds: 120));
        p.releaseSecondLoad.complete();
        expect(await tune, isFalse);
        expect(p.loads, hasLength(2));
        expect(p.seeks, isEmpty);
        expect(
          f.coordinator.currentProgram?.scheduled.item.id,
          isNot('short-1'),
        );
      },
    );

    for (final intent in [
      'pause',
      'pause then resume',
      'play',
      'explicit seek',
    ]) {
      test('$intent during preparation preserves its join intent', () async {
        final p = _BlockingEventPlayer();
        final f = _ContinuationFixture(player: p);
        addTearDown(f.close);
        f.now = f.now.add(const Duration(seconds: 30));
        final tune = f.coordinator.tune('channel-b');
        await p.firstLoadStarted.future;
        f.now = f.now.add(const Duration(seconds: 13));
        p.position = const Duration(seconds: 30);
        p.emitStatus(
          PlayerState.playing,
          generation: p.loadGenerations.last,
          positionUpdated: true,
        );
        await pumpEventQueue();
        final control = intent == 'explicit seek'
            ? f.coordinator.seekTo(const Duration(seconds: 90))
            : intent == 'play'
            ? f.coordinator.play()
            : f.coordinator.pause();
        await pumpEventQueue();
        Future<void>? resume;
        if (intent == 'pause then resume') resume = f.coordinator.play();
        // Native may publish playing while the user's pause is still pending.
        p.emitStatus(
          PlayerState.playing,
          generation: p.loadGenerations.last,
          positionUpdated: true,
        );
        p.releaseFirstLoad.complete();
        expect(await tune, isTrue);
        await control;
        if (resume != null) await resume;
        expect(
          p.seeks,
          intent == 'explicit seek'
              ? [const Duration(seconds: 90)]
              : intent == 'play'
              ? [const Duration(seconds: 43)]
              : isEmpty,
        );
        expect(p.plays, ['pause then resume', 'play'].contains(intent) ? 1 : 0);
        if (intent == 'pause') {
          await f.coordinator.play();
          expect(p.seeks, isEmpty);
          expect(p.plays, 1);
        }
      });
    }

    for (final retire in ['tune', 'stop', 'sleep', 'dispose', 'scope']) {
      final sleep = retire == 'sleep';
      test(
        sleep
            ? 'sleep retires delayed join ownership'
            : '$retire while corrective seek is pending retires join ownership',
        () async {
          final p = _BlockingLiveJoinSeekPlayer();
          final f = _ContinuationFixture(player: p);
          addTearDown(f.close);
          f.now = f.now.add(const Duration(seconds: 30));
          final tune = f.coordinator.tune('channel-b');
          await p.firstLoadStarted.future;
          p.position = const Duration(seconds: 30);
          p.emitStatus(
            PlayerState.playing,
            generation: p.loadGenerations.last,
            positionUpdated: true,
          );
          await pumpEventQueue();
          if (!sleep) {
            f.now = f.now.add(const Duration(seconds: 13));
            p.releaseFirstLoad.complete();
            await p.firstSeekStarted.future;
          }
          Future<bool>? nextTune;
          Future<void>? stopping;
          switch (retire) {
            case 'tune':
              nextTune = f.coordinator.tune('channel-0');
            case 'stop':
              stopping = f.coordinator.stop();
            case 'sleep':
              f.coordinator.setSleepTimer(const Duration(seconds: 5));
            case 'dispose':
              f.coordinator.dispose();
              f.disposed = true;
            case 'scope':
              f.lineup.changeContentScope();
          }
          if (sleep) {
            f.now = f.now.add(const Duration(seconds: 13));
            p.releaseFirstLoad.complete();
          } else {
            p.releaseFirstSeek.complete();
          }
          expect(await tune, isFalse);
          if (stopping != null) await stopping;
          if (nextTune != null) expect(await nextTune, isTrue);
          expect(p.seeks, [if (!sleep) const Duration(seconds: 43)]);
          expect(p.plays, 0);
        },
      );
    }

    for (final explicit in [false, true]) {
      test(
        'authorization replacement retains ${explicit ? 'explicit' : 'live'} intent',
        () async {
          final p = _BlockingJoinBoundaryPlayer();
          final lineup = _TestLineup(
            recoverAuthorization: true,
            blockAuthorizationRecovery: true,
          );
          final f = _ContinuationFixture(player: p, lineupController: lineup);
          addTearDown(f.close);
          f.now = f.now.add(const Duration(seconds: 30));
          final tune = f.coordinator.tune('channel-b');
          await p.firstLoadStarted.future;
          p.emitError(
            generation: p.loadGenerations.last,
            failureCode: 'http_error',
            httpStatus: 401,
            recoverable: true,
          );
          await lineup.recoveryStarted.future;
          p.releaseFirstLoad.complete();
          lineup.finishRecovery.complete();
          await p.secondLoadStarted.future;
          f.now = f.now.add(const Duration(seconds: 13));
          p.position = const Duration(seconds: 30);
          p.emitStatus(
            PlayerState.playing,
            generation: p.loadGenerations.last,
            positionUpdated: true,
          );
          await pumpEventQueue();
          final seek = explicit
              ? f.coordinator.seekTo(const Duration(seconds: 90))
              : null;
          p.releaseSecondLoad.complete();
          expect(await tune, isTrue);
          if (seek != null) await seek;
          expect(p.loads, hasLength(2));
          expect(lineup.recoveryCalls, 1);
          expect(p.seeks, [Duration(seconds: explicit ? 90 : 43)]);
          expect(p.seekModes, [explicit ? SeekMode.exact : SeekMode.keyframes]);
        },
      );
    }
  });

  for (final pause in [true, false]) {
    for (final recover in [true, false]) {
      test(
        'readiness rejection belongs to load owner pause=$pause recover=$recover',
        () async {
          final player = _BlockingEventPlayer();
          final lineup = _TestLineup(
            recoverAuthorization: recover,
            blockAuthorizationRecovery: true,
          )..diagnostics.enabled = true;
          final f = _ContinuationFixture(
            player: player,
            lineupController: lineup,
          );
          addTearDown(f.close);
          final c = f.coordinator;
          final tune = c.tune('channel-0');
          await player.firstLoadStarted.future;
          final control = pause ? c.pause() : c.play();
          await pumpEventQueue();
          if (recover) {
            player.emitError(
              recoverable: true,
              generation: player.generation,
              failureCode: 'http_error',
              httpStatus: 401,
            );
            await lineup.recoveryStarted.future;
          }
          player.releaseFirstLoad.completeError(
            const PlayerUnavailable('load rejected'),
          );
          await control;
          if (recover) lineup.finishRecovery.complete();
          expect(await tune, recover);
          expect(player.pauseCalls, 0);
          expect(player.plays, 0);
          expect(player.loadStartPaused, [false, if (recover) pause]);
          expect(c.notice, isNull);
          final failures = lineup.diagnostics.entries.where(
            (e) => e.message == DiagnosticEvent.playbackRequestFailed.message,
          );
          expect(failures, hasLength(recover ? 0 : 1));
          expect(c.canRetry, !recover);
        },
      );
    }
  }

  group('handheld playback presentation', () {
    for (final sleep in [false, true]) {
      final panel = sleep ? 'Sleep' : 'Channels';

      void open(PlayerCoordinator c) {
        if (sleep) {
          c.showSleepTimer();
        } else {
          c.showMiniGuide();
          c.moveMiniGuide(1);
        }
      }

      void expectOpen(PlayerCoordinator c) {
        expect(c.sleepPickerOpen, sleep);
        expect(c.overlay, sleep ? PlayerOverlay.osd : PlayerOverlay.miniGuide);
        if (!sleep) expect(c.miniGuideChannelId, 'channel-b');
      }

      for (final pause in [false, true]) {
        final action = pause ? 'Pause' : 'Resume';
        test('pending $action preserves $panel', () async {
          final player = _BlockingEventPlayer();
          final f = _ContinuationFixture(player: player, isHandheld: true);
          addTearDown(f.close);
          final c = f.coordinator;
          final tune = c.tune('channel-0');
          await player.firstLoadStarted.future;
          final first = c.pause();
          final command = pause ? first : c.play();
          await pumpEventQueue();
          expect(player.pauseCalls + player.plays, 0);
          open(c);
          expectOpen(c);
          player.releaseFirstLoad.complete();
          await first;
          await command;
          expect(await tune, isTrue);
          expect(player.pauseCalls, pause ? 1 : 0);
          expect(player.plays, pause ? 0 : 1);
          expectOpen(c);
        });
      }

      test('pending seek preserves $panel', () async {
        final player = _BlockingControlPlayer();
        final f = _ContinuationFixture(player: player, isHandheld: true);
        addTearDown(f.close);
        final c = f.coordinator;
        expect(await c.tune('channel-0'), isTrue);
        const target = Duration(seconds: 30);
        final command = c.seekTo(target);
        await player.seekStarted.future;
        open(c);
        expectOpen(c);
        player.releaseSeek.complete();
        await command;
        expect(player.seeks, [target]);
        expectOpen(c);
      });
    }

    testWidgets('session seek preserves a later Sleep picker', (tester) async {
      final f = _SessionFixture(android: true);
      await f.setUp(resumeOnInactive: true, handheldControls: true);
      f.expectSession();
      f.expectSession();
      final c = f.coordinator;
      final tune = c.tune('one');
      await f.waitForNativeLoads(tester, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(await tune, isTrue);
      final seek = c.seekTo(const Duration(minutes: 40));
      c.showSleepTimer();
      await tester.pump(const Duration(milliseconds: 400));
      await f.waitForNativeLoads(tester, 2);
      await tester.pump(const Duration(seconds: 2));
      await seek;
      final keptSleep = c.sleepPickerOpen;
      await f.close(tester);
      expect(keptSleep, isTrue);
    });

    test('outside pause rejoin keeps a later Channels choice', () async {
      final player = _EventPlayer(sync: true);
      final f = _ContinuationFixture(player: player, isHandheld: true);
      addTearDown(f.close);
      final c = f.coordinator;
      expect(await c.tune('channel-0'), isTrue);
      player.emitStatus(PlayerState.paused, generation: player.generation);
      final rejoin = c.play();
      c.showMiniGuide();
      await rejoin;
      expect(player.loads, hasLength(2));
      expect(c.overlay, PlayerOverlay.miniGuide);
    });

    test('initial media readiness preserves Sleep', () async {
      final player = _BlockingEventPlayer();
      final f = _ContinuationFixture(player: player, isHandheld: true);
      addTearDown(f.close);
      final c = f.coordinator;
      final load = c.loadInitialMedia(Uri.parse('https://media.test/clip'));
      await player.firstLoadStarted.future;
      c.showSleepTimer();
      player.releaseFirstLoad.complete();
      await load;
      expect(c.sleepPickerOpen, isTrue);
    });

    test('a native Stop without a successor dismisses Channels', () async {
      final f = _ContinuationFixture(isHandheld: true);
      addTearDown(f.close);
      final c = f.coordinator;
      await c.loadInitialMedia(Uri.parse('https://media.test/clip'));
      c.showMiniGuide();
      f.player.emitStatus(PlayerState.stopped, generation: f.player.generation);
      await pumpEventQueue();
      expect(c.status.state, PlayerState.stopped);
      expect(c.overlay, PlayerOverlay.none);
    });

    test(
      'explicit Stop dismisses Channels even without a native event',
      () async {
        final f = _ContinuationFixture(isHandheld: true);
        addTearDown(f.close);
        final c = f.coordinator;
        expect(await c.tune('channel-0'), isTrue);
        c.showMiniGuide();
        await c.requestStop();
        expect(c.status.state, PlayerState.stopped);
        expect(c.overlay, PlayerOverlay.none);
      },
    );
  });

  group('handheld transient pauses', () {
    for (final reject in [false, true]) {
      test(
        'viewer Resume snapshots keep the viewer place reject=$reject',
        () async {
          const channel = MethodChannel('lineup/native_player');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          final starts = <bool>[];
          var plays = 0;
          int? id;
          Future<void> property(String name, Object value) => _nativeEvent({
            'type': 'property',
            'name': name,
            'value': value,
            'loadId': id,
          });
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'load') {
              id = call.arguments['loadId'] as int;
              final paused = call.arguments['startPaused'] as bool;
              starts.add(paused);
              await _nativeEvent({
                'type': 'state',
                'loadId': id,
                'state': 'playing',
                'paused': paused,
              });
            } else if (call.method == 'stop') {
              await _nativeEvent({
                'type': 'stopResult',
                'stopId': call.arguments['stopId'],
                'success': true,
              });
            } else if (call.method == 'play') {
              plays++;
              if (reject && plays == 1) {
                throw PlatformException(code: 'command_error');
              }
            }
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final lineup = _TestLineup(
            playbackParts: _parts(
              first: const Duration(minutes: 1),
              second: const Duration(minutes: 1),
            ),
          );
          final now = lineup.channels.first.anchor.add(
            const Duration(seconds: 10),
          );
          final guide = GuideController(
            lineup: lineup,
            clock: () => now,
            loadSchedule: (channel) async => _schedule(channel),
          );
          final player = MethodChannelNativePlayer();
          await player.initialize();
          final c = PlayerCoordinator(
            player: player,
            lineup: lineup,
            guide: guide,
            clock: () => now,
            resumeOnInactive: true,
          );
          addTearDown(lineup.dispose);
          addTearDown(guide.dispose);
          addTearDown(player.dispose);
          addTearDown(c.dispose);
          expect(await c.tune('channel-0'), isTrue);
          await c.pause();
          await property('pause', true);
          await c.togglePlayback();
          expect(plays, 1);
          if (reject) {
            expect(c.notice, isNotNull);
            await c.seekTo(const Duration(seconds: 75));
            expect(starts, [false, true]);
          }
          final snapshot = player.events.firstWhere((e) => e.positionUpdated);
          await property('time-pos', 15.0);
          expect((await snapshot).statusUpdated, isFalse);
          await property('duration', 60.0);
          expect(c.handheldPaused, isTrue);
          await c.togglePlayback();
          expect(plays, 2);
          expect(starts, reject ? [false, true] : [false]);
        },
      );
    }

    for (final replacing in [false, true]) {
      test(
        'paused first readiness rejoins live replacing=$replacing',
        () async {
          final player = _EventPlayer(sync: true);
          final f = _ContinuationFixture(
            player: player,
            isHandheld: true,
            parts: _parts(
              first: const Duration(minutes: 1),
              second: const Duration(minutes: 1),
            ),
          );
          addTearDown(f.close);
          final c = f.coordinator;
          expect(await c.tune('channel-0'), isTrue);
          if (replacing) {
            player.emitStatus(
              PlayerState.playing,
              generation: player.generation,
            );
            await c.seekTo(const Duration(seconds: 75));
          }
          expect(player.loadStartPaused.last, isFalse);
          player.emitStatus(PlayerState.loading, generation: player.generation);
          player.emitStatus(PlayerState.paused, generation: player.generation);
          expect(c.handheldPaused, isTrue);
          await c.seekTo(Duration(seconds: replacing ? 15 : 75));
          expect(player.loadStartPaused.last, isTrue);
          player.emitStatus(PlayerState.paused, generation: player.generation);
          f.now = f.now.add(const Duration(seconds: 145));
          await c.togglePlayback();
          expect(player.plays, 0);
          expect(f.lineup.lastPlaybackItemId, 'short-1');
          expect(player.loads, hasLength(replacing ? 4 : 3));
        },
      );
    }

    for (final playEarly in [true, false]) {
      test(
        'paused first readiness holds the schedule before commit playEarly=$playEarly',
        () async {
          final player = _BlockingEventPlayer();
          final f = _ContinuationFixture(player: player, isHandheld: true);
          addTearDown(f.close);
          final c = f.coordinator;
          final tune = c.tune('channel-0');
          await player.firstLoadStarted.future;
          f.now = f.now.add(const Duration(seconds: 145));
          player.emitStatus(PlayerState.paused, generation: player.generation);
          await Future<void>.delayed(Duration.zero);
          expect(c.handheldPaused, isTrue);
          final early = playEarly ? c.togglePlayback() : null;
          player.releaseFirstLoad.complete();
          await tune;
          if (early == null) {
            expect(player.loads, hasLength(1));
            await c.togglePlayback();
          } else {
            await early;
          }
          expect(f.lineup.lastPlaybackItemId, 'short-1');
          expect(player.plays, 0);
          expect(player.loads, hasLength(2));
        },
      );
    }

    test('deliberately paused readiness resumes in place', () async {
      final player = _EventPlayer(sync: true);
      final f = _ContinuationFixture(player: player, isHandheld: true);
      addTearDown(f.close);
      final c = f.coordinator;
      final tune = c.tune('channel-0');
      await c.pause();
      expect(await tune, isTrue);
      expect(player.loadStartPaused, [true]);
      player.emitStatus(PlayerState.loading, generation: player.generation);
      player.emitStatus(PlayerState.paused, generation: player.generation);
      await c.togglePlayback();
      expect(player.plays, 1);
      expect(player.loads, hasLength(1));
    });

    test(
      'standalone readiness follows observations without a channel rejoin',
      () async {
        final player = _EventPlayer(sync: true);
        final f = _ContinuationFixture(player: player, isHandheld: true);
        addTearDown(f.close);
        final c = f.coordinator;
        await c.loadInitialMedia(Uri.parse('file:///synthetic.mp4'));
        player.emitStatus(PlayerState.loading, generation: player.generation);
        player.emitStatus(PlayerState.paused, generation: player.generation);
        expect(c.handheldPaused, isTrue);
        await c.togglePlayback();
        expect(player.plays, 1);
        player.emitStatus(PlayerState.playing, generation: player.generation);
        await c.pause();
        player.emitStatus(PlayerState.playing, generation: player.generation);
        expect(c.handheldPaused, isFalse);
        expect(player.loads, hasLength(1));
      },
    );

    testWidgets('released session readiness can be an outside pause', (
      tester,
    ) async {
      final f = _SessionFixture(android: true);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await f.setUp(resumeOnInactive: true);
      f.expectSession();
      f.expectSession();
      final c = f.coordinator;
      final tune = c.tune('one');
      await f.waitForNativeLoads(tester, 1);
      const live = Duration(seconds: 1810);
      f.player.observe(
        live,
        state: PlayerState.paused,
        adjustment: Duration.zero,
      );
      await tester.pump();
      expect(await tune, isTrue);
      expect(c.handheldPaused, isFalse);
      expect(c.handheldPlaybackAction, isNull);
      f.player.observe(live, state: PlayerState.paused, snapshot: true);
      expect(c.handheldPlaybackAction, isNull);
      expect(f.player.plays, 1);
      f.player.observe(live, state: PlayerState.paused);
      expect(c.handheldPaused, isTrue);
      final play = c.togglePlayback();
      await f.waitForNativeLoads(tester, 2);
      f.player.observe(
        live,
        state: PlayerState.paused,
        adjustment: Duration.zero,
      );
      await tester.pump();
      await play;
      expect(f.player.plays, 2);
      await f.close(tester);
    });

    for (final outside in [false, true]) {
      testWidgets('internal display pause preserves outside=$outside', (
        tester,
      ) async {
        final player = _EventPlayer(sync: true);
        final f = _ContinuationFixture(
          player: player,
          isHandheld: true,
          parts: _parts(
            first: const Duration(minutes: 1),
            second: const Duration(minutes: 1),
          ),
        );
        addTearDown(f.close);
        final c = f.coordinator;
        await c.tune('channel-0');
        player.emitStatus(PlayerState.playing, generation: player.generation);
        if (outside) {
          player.emitStatus(PlayerState.paused, generation: player.generation);
        }
        player.emitFullscreen(true);
        await c.seekTo(const Duration(seconds: 75));
        expect(c.displayHoldActive, isTrue);
        player.emitStatus(PlayerState.paused, generation: player.generation);
        await tester.pump(const Duration(seconds: 7));
        expect(c.displayHoldActive, isFalse);
        expect(c.handheldPaused, outside);
        expect(player.plays, outside ? 0 : 1);
        if (outside) {
          player.emitStatus(PlayerState.playing, generation: player.generation);
          await c.play();
          expect(player.loads, hasLength(2));
        }
      });
    }

    for (final recovery in [false, true]) {
      for (final early in [false, true]) {
        test(
          'outside pause survives replacement recovery=$recovery early=$early',
          () async {
            final player = _BlockingSecondLoadPlayer();
            final f = _ContinuationFixture(
              player: player,
              isHandheld: true,
              recoverAuthorization: true,
              parts: _parts(
                first: const Duration(minutes: 1),
                second: const Duration(minutes: 1),
              ),
            );
            addTearDown(f.close);
            final c = f.coordinator;
            expect(await c.tune('channel-0'), isTrue);
            final gen = player.loadGenerations.single;
            player.emitStatus(PlayerState.playing, generation: gen);
            player.emitStatus(PlayerState.paused, generation: gen);
            await pumpEventQueue();
            Future<void>? seek;
            if (recovery) {
              player.emitError(
                generation: gen,
                recoverable: true,
                failureCode: 'http_error',
                httpStatus: 401,
              );
            } else {
              seek = c.seekTo(const Duration(seconds: 75));
            }
            await player.secondLoadStarted.future;
            expect(player.loadStartPaused, [false, true]);
            expect(c.playbackToggleWillPause, isFalse);
            if (!early) {
              player.releaseSecondLoad.complete();
              await seek;
              player.emitStatus(
                PlayerState.paused,
                generation: player.loadGenerations.last,
              );
              await pumpEventQueue();
            }
            f.now = f.now.add(const Duration(seconds: 145));
            final play = c.togglePlayback();
            if (early) player.releaseSecondLoad.complete();
            await play;
            await seek;
            await pumpEventQueue();
            expect(player.plays, 0);
            expect(player.loadStartPaused, [false, true, false]);
            expect(f.lineup.lastPlaybackItemId, 'short-1');
            expect(c.error, isNull);
          },
        );
      }
    }

    for (final early in [false, true]) {
      testWidgets('outside session pause through alignment early=$early', (
        tester,
      ) async {
        final f = _SessionFixture(android: true);
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await f.setUp(resumeOnInactive: true);
        for (var i = 0; i < 3; i++) {
          f.expectSession();
        }
        final c = f.coordinator;
        final tune = c.tune('one');
        await f.waitForNativeLoads(tester, 1);
        const live = Duration(seconds: 1810);
        f.player.observe(
          live,
          state: PlayerState.paused,
          adjustment: Duration.zero,
        );
        await tester.pump();
        expect(await tune, isTrue);
        f.player.observe(live);
        f.player.observe(live, state: PlayerState.paused);
        final seek = c.seekTo(const Duration(seconds: 45));
        await tester.pump(const Duration(milliseconds: 400));
        await f.waitForNativeLoads(tester, 2);
        expect(c.sessionAlignmentHeld, isTrue);
        expect(c.playbackToggleWillPause, isFalse);
        expect(c.handheldPaused, isTrue);
        if (!early) {
          f.player.observe(
            const Duration(seconds: 55),
            state: PlayerState.paused,
            adjustment: Duration.zero,
          );
          await tester.pump();
          await seek;
          expect(c.sessionAlignmentHeld, isFalse);
          expect(c.handheldPaused, isTrue);
          expect(f.player.plays, 1);
        }
        final play = c.play();
        await f.waitForNativeLoads(tester, 3);
        expect(f.starts.last['offset'], '1800');
        f.player.observe(
          live,
          state: PlayerState.paused,
          adjustment: Duration.zero,
        );
        await tester.pump();
        await Future.wait([seek, play]);
        expect(f.player.plays, 2);
        expect(f.player.loads, hasLength(3));
        await f.close(tester);
      });
    }
    testWidgets('alignment pause stays internal during a session replacement', (
      tester,
    ) async {
      final f = _SessionFixture(android: true);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await f.setUp(resumeOnInactive: true);
      f.expectSession();
      f.expectSession();
      final c = f.coordinator;
      final tune = c.tune('one');
      await f.waitForNativeLoads(tester, 1);
      const live = Duration(seconds: 1810);
      f.player.observe(
        live,
        state: PlayerState.paused,
        adjustment: Duration.zero,
      );
      await tester.pump();
      expect(await tune, isTrue);
      f.player.observe(live);
      final seek = c.seekTo(const Duration(seconds: 45));
      await tester.pump(const Duration(milliseconds: 400));
      await f.waitForNativeLoads(tester, 2);
      f.player.observe(
        const Duration(seconds: 55),
        state: PlayerState.paused,
        adjustment: Duration.zero,
      );
      expect(c.sessionAlignmentHeld, isTrue);
      expect(c.handheldPaused, isFalse);
      await tester.pump();
      await seek;
      expect(c.handheldPaused, isFalse);
      expect(f.player.plays, 2);
      await c.play();
      expect(f.player.plays, 3);
      expect(f.player.loads, hasLength(2));
      await f.close(tester);
    });

    for (final dvr in [false, true]) {
      test(
        'transient pause, then explicit Pause, then Play (DVR=$dvr)',
        () async {
          final player = _EventPlayer(sync: true);
          final fixture = _ContinuationFixture(
            player: player,
            isHandheld: true,
            lineupController: _TestLineup(
              scenario: LineupScenario(
                settings: LineupSettings(dvrControlsEnabled: dvr),
              ),
            ),
          );
          addTearDown(fixture.close);
          final coordinator = fixture.coordinator;
          expect(await coordinator.tune('channel-0'), isTrue);
          final generation = player.loadGenerations.single;
          player.emitStatus(PlayerState.playing, generation: generation);
          player.emitStatus(PlayerState.paused, generation: generation);
          await coordinator.pause();
          await coordinator.play();
          expect(player.loads, hasLength(1));
          expect(player.plays, 1);
        },
      );

      for (final userPause in [false, true]) {
        test('resume with DVR $dvr and user pause $userPause', () async {
          final player = _EventPlayer(sync: true);
          final fixture = _ContinuationFixture(
            player: player,
            isHandheld: true,
            lineupController: _TestLineup(
              scenario: LineupScenario(
                settings: LineupSettings(dvrControlsEnabled: dvr),
              ),
            ),
          );
          addTearDown(fixture.close);
          final coordinator = fixture.coordinator;
          expect(fixture.lineup.settings.dvrControlsEnabled, dvr);
          expect(await coordinator.tune('channel-0'), isTrue);
          final generation = player.loadGenerations.last;
          player.emitStatus(PlayerState.playing, generation: generation);
          if (userPause) await coordinator.pause();
          player.emitStatus(PlayerState.paused, generation: generation);
          fixture.now = fixture.now.add(const Duration(seconds: 145));
          await coordinator.togglePlayback();
          if (userPause) {
            expect(player.loads, hasLength(1));
            expect(player.plays, 1);
          } else {
            expect(player.loads, hasLength(2));
            expect(player.plays, 0);
            expect(fixture.lineup.lastPlaybackItemId, 'short-1');
            expect(player.loadStartPositions.last, const Duration(seconds: 25));
          }
        });
      }
    }

    test(
      'system bars only change fullscreen state on native observation',
      () async {
        final player = _PendingFullscreenPlayer()
          ..capabilities = const PlayerCapabilities(
            displayMatching: false,
            fullscreen: PlayerFullscreenMode.systemBars,
          );
        final lineup = _TestLineup();
        final guide = _ContinuationGuide(lineup: lineup, clock: DateTime.now);
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(() async {
          coordinator.dispose();
          guide.dispose();
          lineup.dispose();
          await player.dispose();
        });
        final enter = coordinator.toggleFullscreen();
        await player.started.future;
        player.reply.complete();
        await enter;
        expect(coordinator.fullscreen, isFalse);
        player.emitFullscreen(true);
        expect(coordinator.fullscreen, isTrue);
        expect(player.fullscreenValues, [true]);
      },
    );

    test('repeated fullscreen exit stays exited after observation', () async {
      final player = _PendingFullscreenPlayer()
        ..fullscreen = true
        ..capabilities = const PlayerCapabilities(
          displayMatching: false,
          fullscreen: PlayerFullscreenMode.systemBars,
        );
      final lineup = _TestLineup();
      final guide = _ContinuationGuide(lineup: lineup, clock: DateTime.now);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(() async {
        coordinator.dispose();
        guide.dispose();
        lineup.dispose();
        await player.dispose();
      });
      final first = coordinator.exitFullscreen();
      await player.started.future;
      final second = coordinator.exitFullscreen();
      player.emitFullscreen(false);
      player.reply.complete();
      await Future.wait([first, second]);
      expect(player.fullscreenValues, isNotEmpty);
      expect(player.fullscreenValues, everyElement(isFalse));
      expect(coordinator.fullscreen, isFalse);
    });

    test('fixed fullscreen capability suppresses a command', () async {
      final player = _EventPlayer()
        ..capabilities = const PlayerCapabilities.unavailable();
      final fixture = _ContinuationFixture(player: player);
      addTearDown(fixture.close);
      await fixture.coordinator.toggleFullscreen();
      await fixture.coordinator.exitFullscreen();
      expect(player.fullscreenValues, isEmpty);
    });
  });

  group('handheld visible without focus lifecycle', () {
    test('inactive playing is inert; paused to inactive retunes the current schedule once', () async {
      final f = _ContinuationFixture(isHandheld: true);
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(f.player.stops, 0);
      expect(f.player.loads, hasLength(1));
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.paused);
      await pumpEventQueue();
      expect(f.player.stops, 1);
      expect(f.player.loads, hasLength(1));
      expect(await f.coordinator.tune('channel-b'), isFalse);
      await f.lineup.setCurrentChannel('channel-b');
      f.now = f.now.add(const Duration(seconds: 310));
      // Framework synthesizes hidden on the way from paused to inactive.
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await pumpEventQueue();
      expect(f.player.loads, hasLength(1));
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(f.player.loads, hasLength(2));
      expect(f.coordinator.currentChannel?.id, 'channel-b');
      expect(f.lineup.lastPlaybackItemId, 'short-2');
      expect(f.player.loadStartPositions.last, const Duration(seconds: 70));
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(f.player.loads, hasLength(2));
    });

    for (final reason in ['idle', 'stop', 'sleep', 'scope', 'disposed']) {
      test('$reason cannot be revived by visible/inactive recovery', () async {
        final player = _EventPlayer()
          ..status = const PlayerStatus(
            state: PlayerState.idle,
            message: 'Idle',
          );
        final f = _ContinuationFixture(player: player, isHandheld: true);
        addTearDown(f.close);
        if (reason != 'idle') await f.coordinator.tune('channel-0');
        if (reason == 'sleep') {
          f.coordinator.setSleepTimer(const Duration(minutes: 1));
        }
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await f.coordinator.setApplicationForeground(false);
        if (reason == 'stop') await f.coordinator.stop();
        if (reason == 'sleep') f.now = f.now.add(const Duration(minutes: 2));
        if (reason == 'scope') f.lineup.changeContentScope();
        if (reason == 'disposed') {
          f.coordinator.dispose();
          f.disposed = true;
        }
        final loads = f.player.loads.length;
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await pumpEventQueue();
        expect(f.player.loads, hasLength(loads));
        if (reason != 'disposed') {
          expect(f.coordinator.hasPlaybackIntent, isFalse);
        }
      });
    }

    test('visible recovery waits for cleanup and a later hidden transition supersedes it', () async {
      final p = _PreemptibleLoadPlayer(blockStop: true);
      final f = _ContinuationFixture(player: p, isHandheld: true);
      addTearDown(f.close);
      addTearDown(() {
        if (!p.releaseStop.isCompleted) p.releaseStop.complete();
      });
      final initial = f.coordinator.tune('channel-0');
      await p.loadStarted.future;
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await p.stopStarted.future;
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(p.loads, hasLength(1));
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
      p.releaseStop.complete();
      await pumpEventQueue();
      expect(await initial, isFalse);
      expect(p.loads, hasLength(1));
      f.now = f.now.add(const Duration(seconds: 40));
      f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(p.loads, hasLength(2));
      expect(p.loadStartPositions.last, const Duration(seconds: 40));
    });

    test(
      'pending user stop cannot be recaptured during inactive recovery',
      () async {
        final p = _PreemptibleLoadPlayer(blockStop: true);
        final f = _ContinuationFixture(player: p, isHandheld: true);
        addTearDown(f.close);
        addTearDown(() {
          if (!p.releaseStop.isCompleted) p.releaseStop.complete();
        });
        final initial = f.coordinator.tune('channel-0');
        await p.loadStarted.future;
        final stopping = f.coordinator.stop();
        await p.stopStarted.future;
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        p.releaseStop.complete();
        await stopping;
        await pumpEventQueue();
        expect(await initial, isFalse);
        expect(p.loads, hasLength(1));
      },
    );

    test('TV remains suspended at inactive until resumed; desktop ignores lifecycle', () async {
      for (final tv in [true, false]) {
        final f = _ContinuationFixture(isTv: tv);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]) {
          f.coordinator.didChangeAppLifecycleState(state);
        }
        await pumpEventQueue();
        expect(f.player.loads, hasLength(1));
        expect(f.player.stops, tv ? 1 : 0);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue();
        expect(f.player.loads, hasLength(tv ? 2 : 1));
      }
    });
  });

  group('Android background lifecycle', () {
    test(
      'inactive is inert; background stops once and resumes current schedule',
      () async {
        final f = _ContinuationFixture(isTv: true);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        expect(f.player.stops, 0);
        await f.coordinator.setApplicationForeground(false);
        await f.coordinator.setApplicationForeground(false);
        expect(f.player.stops, 1);
        expect(await f.coordinator.tune('channel-b'), isFalse);
        await f.coordinator.play();
        expect(f.player.loads, hasLength(1));
        f.player.emitStatus(
          PlayerState.ended,
          generation: f.player.loadGenerations.first,
        );
        await Future<void>.delayed(Duration.zero);
        expect(f.player.loads, hasLength(1));
        await f.lineup.setCurrentChannel('channel-b');
        f.now = f.now.add(const Duration(seconds: 310));
        await f.coordinator.setApplicationForeground(true);
        expect(f.player.loads, hasLength(2));
        expect(f.coordinator.currentChannel?.id, 'channel-b');
        expect(f.lineup.lastPlaybackItemId, 'short-2');
        expect(f.player.loadStartPositions.last, const Duration(seconds: 70));
        await f.coordinator.setApplicationForeground(true);
        expect(f.player.loads, hasLength(2));
      },
    );

    test('desktop opt-out, untuned initial, intentional stop and disposal never revive', () async {
      final desktop = _ContinuationFixture();
      addTearDown(desktop.close);
      await desktop.coordinator.tune('channel-0');
      await desktop.coordinator.setApplicationForeground(false);
      await desktop.coordinator.setApplicationForeground(true);
      expect(desktop.player.stops, 0);
      expect(desktop.player.loads, hasLength(1));
      final idle = _EventPlayer()
        ..status = const PlayerStatus(state: PlayerState.idle, message: 'Idle');
      final f = _ContinuationFixture(player: idle, isTv: true);
      addTearDown(f.close);
      await f.coordinator.setApplicationForeground(false);
      await f.coordinator.setApplicationForeground(true);
      expect(f.player.loads, isEmpty);
      expect(f.player.stops, 0);
      await f.coordinator.tune('channel-0');
      await f.coordinator.setApplicationForeground(false);
      await f.coordinator.stop();
      await f.coordinator.setApplicationForeground(true);
      expect(f.player.loads, hasLength(1));
      await f.coordinator.setApplicationForeground(false);
      f.coordinator.dispose();
      f.disposed = true;
      await f.coordinator.setApplicationForeground(true);
      expect(f.player.loads, hasLength(1));
    });

    test('pending native load is canceled; late readiness cannot restart background playback', () async {
      final p = _PreemptibleLoadPlayer(blockStop: false);
      final f = _ContinuationFixture(player: p, isTv: true);
      addTearDown(f.close);
      final tuning = f.coordinator.tune('channel-0');
      await p.loadStarted.future;
      await f.coordinator.setApplicationForeground(false);
      expect(await tuning, isFalse);
      expect(p.loadSettled, isTrue);
      expect(p.loads, hasLength(1));
      f.now = f.now.add(const Duration(seconds: 20));
      await f.coordinator.setApplicationForeground(true);
      expect(p.loads, hasLength(2));
      expect(p.loadStartPositions.last, const Duration(seconds: 20));
    });

    test(
      'rapid pause/resume waits for owned stop and admits only the final tune',
      () async {
        final p = _PreemptibleLoadPlayer(blockStop: true);
        final f = _ContinuationFixture(player: p, isTv: true);
        addTearDown(f.close);
        addTearDown(() {
          if (!p.releaseStop.isCompleted) p.releaseStop.complete();
        });
        final first = f.coordinator.tune('channel-0');
        await p.loadStarted.future;
        final suspend = f.coordinator.setApplicationForeground(false);
        await p.stopStarted.future;
        final staleResume = f.coordinator.setApplicationForeground(true);
        final suspendAgain = f.coordinator.setApplicationForeground(false);
        f.now = f.now.add(const Duration(seconds: 40));
        final resume = f.coordinator.setApplicationForeground(true);
        p.releaseStop.complete();
        await Future.wait([suspend, staleResume, suspendAgain, resume]);
        expect(await first, isFalse);
        expect(p.loads, hasLength(2));
        expect(p.loadStartPositions.last, const Duration(seconds: 40));
      },
    );

    test(
      'late authorization recovery cannot load over a resumed scheduled tune',
      () async {
        final lineup = _TestLineup(
          recoverAuthorization: true,
          blockAuthorizationRecovery: true,
        );
        final f = _ContinuationFixture(lineupController: lineup, isTv: true);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        f.player.emitError(
          generation: f.player.loadGenerations.last,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await lineup.recoveryStarted.future;
        await f.coordinator.setApplicationForeground(false);
        await f.coordinator.setApplicationForeground(true);
        lineup.finishRecovery.complete();
        await Future<void>.delayed(Duration.zero);
        expect(f.player.loads, hasLength(2));
        expect(f.coordinator.hasPlaybackIntent, isTrue);
        expect(f.coordinator.error, isNull);
      },
    );

    test(
      'native background Stopped before hidden does not erase captured intent',
      () async {
        final f = _ContinuationFixture(isTv: true);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        f.player.emitStatus(
          PlayerState.stopped,
          generation: f.player.loadGenerations.last,
        );
        await Future<void>.delayed(Duration.zero);
        expect(f.coordinator.hasPlaybackIntent, isFalse);
        await f.coordinator.setApplicationForeground(false);
        f.now = f.now.add(const Duration(seconds: 30));
        await f.coordinator.setApplicationForeground(true);
        expect(f.player.loads, hasLength(2));
        expect(f.player.loadStartPositions.last, const Duration(seconds: 30));
      },
    );

    test(
      'non-recovering native error is terminal on TV lifecycle return',
      () async {
        final f = _ContinuationFixture(isTv: true);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        final loads = f.player.loads.length;
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        f.player.emitError(
          generation: f.player.loadGenerations.last,
          recoverable: false,
        );
        await pumpEventQueue(times: 4);
        expect(f.coordinator.overlay, PlayerOverlay.error);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
        await pumpEventQueue(times: 2);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue(times: 4);
        expect(f.player.loads, hasLength(loads));
        expect(f.coordinator.overlay, PlayerOverlay.error);
      },
    );

    test(
      'non-recovering native error is terminal on handheld lifecycle return',
      () async {
        final f = _ContinuationFixture(isHandheld: true);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        final loads = f.player.loads.length;
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        f.player.emitError(
          generation: f.player.loadGenerations.last,
          recoverable: false,
        );
        await pumpEventQueue(times: 4);
        expect(f.coordinator.overlay, PlayerOverlay.error);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
        await pumpEventQueue(times: 2);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await pumpEventQueue(times: 2);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue(times: 4);
        expect(f.player.loads, hasLength(loads));
        expect(f.coordinator.overlay, PlayerOverlay.error);
      },
    );

    test(
      'failed authorization recovery is terminal on TV lifecycle return',
      () async {
        final lineup = _TestLineup(
          recoverAuthorization: true,
          failAuthorizationRecovery: true,
        );
        final f = _ContinuationFixture(lineupController: lineup, isTv: true);
        addTearDown(f.close);
        await f.coordinator.tune('channel-0');
        final loads = f.player.loads.length;
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        f.player.emitError(
          generation: f.player.loadGenerations.last,
          recoverable: true,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await pumpEventQueue(times: 6);
        expect(f.coordinator.overlay, PlayerOverlay.error);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
        await pumpEventQueue(times: 2);
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue(times: 4);
        expect(f.player.loads, hasLength(loads));
        expect(f.coordinator.overlay, PlayerOverlay.error);
      },
    );

    test(
      'pending intentional stop cannot be recaptured as a resume intent',
      () async {
        final p = _PreemptibleLoadPlayer(blockStop: true);
        final f = _ContinuationFixture(player: p, isTv: true);
        addTearDown(f.close);
        addTearDown(() {
          if (!p.releaseStop.isCompleted) p.releaseStop.complete();
        });
        final initial = f.coordinator.tune('channel-0');
        await p.loadStarted.future;
        final stopping = f.coordinator.stop();
        await p.stopStarted.future;
        f.coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        final suspend = f.coordinator.setApplicationForeground(false);
        final resume = f.coordinator.setApplicationForeground(true);
        p.releaseStop.complete();
        await Future.wait([stopping, suspend, resume]);
        expect(await initial, isFalse);
        expect(p.loads, hasLength(1));
      },
    );

    test('expired absolute sleep deadline prevents resume', () async {
      final f = _ContinuationFixture(isTv: true);
      addTearDown(f.close);
      await f.coordinator.tune('channel-0');
      f.coordinator.setSleepTimer(const Duration(minutes: 1));
      await f.coordinator.setApplicationForeground(false);
      f.now = f.now.add(const Duration(minutes: 2));
      await f.coordinator.setApplicationForeground(true);
      expect(f.player.loads, hasLength(1));
      expect(f.coordinator.hasPlaybackIntent, isFalse);
      expect(f.coordinator.sleepDeadline, isNull);
    });
  });

  test(
    'disposal observes all three delayed native subscription cleanup failures',
    () async {
      final failures = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = failures.add;
      addTearDown(() => FlutterError.onError = previousErrorHandler);
      final lineup = _TestLineup();
      final guide = GuideController(lineup: lineup);
      final player = _CancellingPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.dispose();
      expect(player.eventStream.hasListener, isFalse);
      expect(player.displayStream.hasListener, isFalse);
      expect(player.fullscreenStream.hasListener, isFalse);
      expect(failures, isEmpty);
      for (final cancellation in [
        player.eventCancellation,
        player.displayCancellation,
        player.fullscreenCancellation,
      ]) {
        cancellation.completeError(
          StateError('https://private.test/media?X-Plex-Token=secret-sentinel'),
        );
        await Future<void>.delayed(Duration.zero);
      }
      expect(failures, hasLength(3));
      for (final failure in failures) {
        expect(failure.exception, isA<StateError>());
        expect(
          failure.exceptionAsString(),
          contains('subscription cleanup failed'),
        );
        expect(failure.toString(), isNot(contains('secret-sentinel')));
      }
      await player.eventStream.close();
      await player.displayStream.close();
      await player.fullscreenStream.close();
    },
  );

  for (final fullscreen in [false, true]) {
    for (final paused in [false, true]) {
      testWidgets(
        'multipart seek preserves intent: fullscreen=$fullscreen paused=$paused',
        (tester) async {
          final p = _DisplayPlayer();
          final f = _ContinuationFixture(
            player: p,
            parts: _parts(
              first: const Duration(seconds: 60),
              second: const Duration(seconds: 90),
            ),
          );
          addTearDown(f.close);
          if (fullscreen) await f.coordinator.toggleFullscreen();
          expect(await f.coordinator.tune('channel-b'), isTrue);
          if (paused) await f.coordinator.pause();

          for (final target in [70, 20]) {
            final plays = p.plays;
            await f.coordinator.seekTo(Duration(seconds: target));
            expect(
              p.loads.last.path,
              target == 70 ? '/part-2.mkv' : '/part-1.mkv',
            );
            expect(p.seeks.last, Duration(seconds: target == 70 ? 10 : 20));
            expect(p.loadStartPaused.last, paused || fullscreen);
            if (fullscreen) {
              expect(f.coordinator.displayHoldActive, isTrue);
              p.decode();
              p.report(DisplayMatchingOutcome.matched, wrote: true);
              f.now = f.now.add(const Duration(milliseconds: 1500));
              await tester.pump(const Duration(milliseconds: 1500));
              expect(f.coordinator.displayHoldActive, isFalse);
              expect(p.plays, plays + (paused ? 0 : 1));
            }
            expect(
              f.coordinator.status.state,
              paused ? PlayerState.paused : PlayerState.playing,
            );
          }
          if (fullscreen && paused) {
            final plays = p.plays;
            await f.coordinator.toggleFullscreen();
            await f.coordinator.toggleFullscreen();
            p.report(DisplayMatchingOutcome.pending);
            p.report(DisplayMatchingOutcome.matched);
            await tester.pump();
            expect(p.plays, plays);
            expect(f.coordinator.status.state, PlayerState.paused);
          }
          // A new tune joins live, even when the previous program was paused.
          expect(await f.coordinator.tune('channel-0'), isTrue);
          expect(p.loadStartPaused.last, fullscreen);
          if (fullscreen) {
            p.decode();
            p.report(DisplayMatchingOutcome.matched);
            await tester.pump();
          }
          expect(f.coordinator.status.state, PlayerState.playing);
          f.coordinator.dispose();
        },
      );
    }
  }

  for (final pauseLast in [false, true]) {
    testWidgets(
      'multipart display hold honors controls during replacement: pause=$pauseLast',
      (tester) async {
        final p = _BlockingDisplayPlayer();
        final f = _ContinuationFixture(
          player: p,
          parts: _parts(
            first: const Duration(seconds: 60),
            second: const Duration(seconds: 90),
          ),
        );
        addTearDown(f.close);
        await f.coordinator.toggleFullscreen();
        await f.coordinator.tune('channel-b');
        p.decode();
        p.report(DisplayMatchingOutcome.matched);
        await tester.pump();
        if (!pauseLast) await f.coordinator.pause();
        final replacement = f.coordinator.seekTo(const Duration(seconds: 70));
        await tester.pump();
        expect(p.secondLoadStarted.isCompleted, isTrue);
        expect(f.coordinator.displayHoldActive, isTrue);
        p.decode();
        // Repeated toggles use intent while observed state still reflects the
        // display hold. The final explicit control wins before readiness.
        final first = f.coordinator.togglePlayback();
        final second = f.coordinator.togglePlayback();
        final last = pauseLast ? f.coordinator.pause() : f.coordinator.play();
        p.releaseSecondLoad.complete();
        await tester.pump();
        await Future.wait([replacement, first, second, last]);
        final plays = p.plays;
        expect(
          f.coordinator.status.state,
          pauseLast ? PlayerState.paused : PlayerState.playing,
        );
        p.report(DisplayMatchingOutcome.matched, wrote: true);
        f.now = f.now.add(const Duration(seconds: 6));
        await tester.pump(const Duration(seconds: 6));
        expect(f.coordinator.displayHoldActive, isFalse);
        expect(p.plays, plays);
        expect(
          f.coordinator.status.state,
          pauseLast ? PlayerState.paused : PlayerState.playing,
        );
        // A subsequent replacement must also inherit the latest control.
        await f.coordinator.seekTo(const Duration(seconds: 20));
        p.decode();
        p.report(DisplayMatchingOutcome.matched);
        await tester.pump();
        expect(
          f.coordinator.status.state,
          pauseLast ? PlayerState.paused : PlayerState.playing,
        );
        f.coordinator.dispose();
      },
    );
  }

  for (final replacement in ['part', 'tune']) {
    test(
      'multipart pending pause cannot command a newer $replacement',
      () async {
        final p = _BlockingDisplayPlayer();
        final f = _ContinuationFixture(
          player: p,
          parts: _parts(
            first: const Duration(seconds: 60),
            second: const Duration(seconds: 90),
          ),
        );
        addTearDown(f.close);
        await f.coordinator.tune('channel-b');
        final seek = f.coordinator.seekTo(const Duration(seconds: 70));
        await p.secondLoadStarted.future;
        final pause = f.coordinator.pause();
        if (replacement == 'part') {
          await f.coordinator.seekTo(const Duration(seconds: 20));
          expect(p.loadStartPaused.last, isTrue);
        } else {
          expect(await f.coordinator.tune('channel-0'), isTrue);
          expect(p.loadStartPaused.last, isFalse);
        }
        p.releaseSecondLoad.complete();
        await Future.wait([seek, pause]);
        expect(p.pauses, 0);
        expect(
          f.coordinator.status.state,
          replacement == 'part' ? PlayerState.paused : PlayerState.playing,
        );
      },
    );
  }

  for (final pauseLast in [false, true]) {
    test(
      'multipart replacement applies latest control after native load dispatch: pause=$pauseLast',
      () async {
        const channel = MethodChannel('lineup/native_player');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        int? loadId;
        var nativePaused = false;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'load') {
            loadId = call.arguments['loadId'] as int;
            nativePaused = call.arguments['startPaused'] as bool;
          } else if (call.method == 'play' || call.method == 'pause') {
            nativePaused = call.method == 'pause';
            await _nativeEvent({
              'type': 'property',
              'loadId': loadId,
              'name': 'pause',
              'value': nativePaused,
            });
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final lineup = _TestLineup(
          playbackParts: _parts(
            first: const Duration(hours: 2),
            second: const Duration(hours: 1),
          ),
        );
        final now = lineup.channels.last.anchor;
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = MethodChannelNativePlayer();
        await player.initialize();
        final c = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
          clock: () => now,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(player.dispose);
        addTearDown(c.dispose);
        final tune = c.tune('channel-b');
        await pumpEventQueue();
        await _nativeEvent({
          'type': 'state',
          'loadId': loadId,
          'state': 'playing',
        });
        expect(await tune, isTrue);
        if (!pauseLast) await c.pause();
        calls.clear();
        final seek = c.seekTo(const Duration(hours: 2, minutes: 5));
        // Issue controls before the adapter has dispatched the replacement and
        // withhold readiness. Native load applies its captured startPaused flag.
        final first = pauseLast ? c.play() : c.pause();
        final last = pauseLast ? c.pause() : c.play();
        await pumpEventQueue();
        expect(calls.where((call) => call.method == 'load'), hasLength(1));
        await _nativeEvent({
          'type': 'property',
          'loadId': loadId,
          'name': 'pause',
          'value': nativePaused,
        });
        await _nativeEvent({
          'type': 'state',
          'loadId': loadId,
          'state': 'playing',
        });
        await Future.wait([seek, first, last]);
        expect(nativePaused, pauseLast);
        expect(
          c.status.state,
          pauseLast ? PlayerState.paused : PlayerState.playing,
        );
      },
    );
  }

  testWidgets(
    'display hold local load projects busy without changing overlay or status',
    (tester) async {
      final f = _ContinuationFixture(player: _DisplayPlayer());
      final p = f.player as _DisplayPlayer;
      addTearDown(f.close);
      await f.coordinator.toggleFullscreen();
      await f.coordinator.loadInitialMedia(
        Uri.parse('https://synthetic.test/local'),
      );
      expect(p.loadStartPaused, [true]);
      expect(f.coordinator.displayHoldActive, isTrue);
      expect(f.coordinator.status.state, PlayerState.paused);
      f.coordinator.showMiniGuide();
      final presentation = f.coordinator.overlayPresentationGeneration;
      p.decode();
      await tester.pump();
      p.report(DisplayMatchingOutcome.pending);
      await tester.pump();
      f.now = f.now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(f.coordinator.busyLabel, 'Starting playback…');
      p.report(DisplayMatchingOutcome.matched, wrote: true);
      await tester.pump();
      f.now = f.now.add(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(p.plays, 1);
      expect(f.coordinator.displayHoldActive, isFalse);
      expect(f.coordinator.overlay, PlayerOverlay.miniGuide);
      expect(f.coordinator.overlayPresentationGeneration, presentation);
      expect(
        f.coordinator.diagnosticPlaybackSnapshot.displayReport,
        p.displayReport,
      );
      f.coordinator.dispose();
    },
  );

  testWidgets('observed fullscreen session exit publishes exactly once', (
    tester,
  ) async {
    final f = _ContinuationFixture(player: _DisplayPlayer());
    final p = f.player as _DisplayPlayer;
    addTearDown(f.close);
    await f.coordinator.toggleFullscreen();
    await f.coordinator.loadInitialMedia(
      Uri.parse('https://synthetic.test/local'),
    );
    expect(f.coordinator.displayHoldActive, isTrue);
    var notifications = 0;
    f.coordinator.addListener(() => notifications++);

    // Isolate this publication from the later native playing observation.
    p.emitFullscreen(false);

    expect(notifications, 1);
    expect(f.coordinator.displayHoldActive, isFalse);
    expect(p.plays, 1);
    expect(f.coordinator.busyLabel, isNull);
    await tester.pump();
    f.coordinator.dispose();
  });

  test('listener-origin publication gets one further reconciliation round', () {
    final lineup = _TestLineup();
    final guide = GuideController(lineup: lineup);
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final observations = <PlayerOverlay>[];
    var depth = 0;
    var maxDepth = 0;
    coordinator.addListener(() {
      depth++;
      if (depth > maxDepth) maxDepth = depth;
      observations.add(coordinator.overlay);
      if (observations.length == 1) coordinator.showMiniGuide();
      depth--;
    });

    coordinator.showOsd();

    expect(observations, [PlayerOverlay.osd, PlayerOverlay.miniGuide]);
    expect(maxDepth, 1);
    expect(coordinator.overlay, PlayerOverlay.miniGuide);
  });

  for (final userPaused in [false, true]) {
    testWidgets('admission fallback preserves playback intent: $userPaused', (
      tester,
    ) async {
      final f = _ContinuationFixture(player: _DisplayPlayer());
      final p = f.player as _DisplayPlayer;
      addTearDown(f.close);
      await f.coordinator.toggleFullscreen();
      await f.coordinator.loadInitialMedia(
        Uri.parse('https://synthetic.test/local'),
      );
      p.decode();
      await tester.pump();
      f.coordinator.showMiniGuide();
      p.admissionUnavailable(revision: p.requests.last.revision - 1);
      await tester.pump();
      expect(f.coordinator.displayHoldActive, isTrue);
      expect(p.plays, 0);
      if (userPaused) await f.coordinator.pause();
      final overlay = f.coordinator.overlay;
      final presentation = f.coordinator.overlayPresentationGeneration;
      p.admissionUnavailable();
      await tester.pump();
      expect(f.coordinator.displayHoldActive, isFalse);
      expect(p.plays, userPaused ? 0 : 1);
      expect(f.coordinator.overlay, overlay);
      expect(f.coordinator.overlayPresentationGeneration, presentation);
      expect(f.coordinator.error, isNull);
      expect(
        f.coordinator.diagnosticPlaybackSnapshot.displayReport.reason,
        DisplayMatchingReason.guardianUnavailable,
      );
      p.admissionUnavailable();
      await tester.pump(const Duration(seconds: 6));
      expect(p.plays, userPaused ? 0 : 1);
      f.coordinator.dispose();
    });
  }

  for (final userPaused in [false, true]) {
    testWidgets(
      'keyframe landing before target preserves display hold and pause=$userPaused',
      (tester) async {
        final p = _DisplayPlayer();
        final f = _ContinuationFixture(player: p);
        addTearDown(f.close);
        f.now = f.now.add(const Duration(seconds: 30));
        await f.coordinator.toggleFullscreen();
        await f.coordinator.tune('channel-b');
        expect(p.seeks, isEmpty);
        expect(p.loadStartPositions, [const Duration(seconds: 30)]);
        expect(p.loadStartPaused, [true]);
        if (userPaused) await f.coordinator.pause();
        p.position = const Duration(seconds: 28);
        p.decode();
        await tester.pump();
        expect(f.coordinator.position, const Duration(seconds: 28));
        expect(f.coordinator.displayHoldActive, !userPaused);
        p.report(DisplayMatchingOutcome.matched);
        await tester.pump();
        expect(f.coordinator.displayHoldActive, isFalse);
        expect(p.plays, userPaused ? 0 : 1);
        f.coordinator.dispose();
      },
    );
  }

  testWidgets(
    'unknown transfer after a backward keyframe join retains the bounded readiness cap',
    (tester) async {
      final p = _DisplayPlayer();
      final f = _ContinuationFixture(player: p);
      addTearDown(f.close);
      f.now = f.now.add(const Duration(seconds: 30));
      await f.coordinator.toggleFullscreen();
      await f.coordinator.tune('channel-b');
      p.position = const Duration(seconds: 28);
      p.emitStatus(PlayerState.paused, generation: p.loadGenerations.last);
      f.now = f.now.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(f.coordinator.displayHoldActive, isTrue);
      f.now = f.now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(f.coordinator.displayHoldActive, isFalse);
      expect(p.plays, 1);
      f.coordinator.dispose();
    },
  );

  for (final finish in ['settle', 'failed', 'deadline', 'no video']) {
    testWidgets('readiness before track-list keeps display hold: $finish', (
      tester,
    ) async {
      final f = _ContinuationFixture(player: _DisplayPlayer(deferTracks: true));
      final p = f.player as _DisplayPlayer;
      addTearDown(f.close);
      await f.coordinator.toggleFullscreen();
      await f.coordinator.loadInitialMedia(
        Uri.parse('https://synthetic.test/local'),
      );
      expect(p.tracks, isEmpty);
      expect(f.coordinator.displayHoldActive, isTrue);
      expect(f.coordinator.channelTagWindowActive, isFalse);
      expect(p.plays, 0);
      if (finish == 'no video') {
        p.emitStatus(
          PlayerState.paused,
          generation: p.loadGenerations.last,
          tracksUpdated: true,
        );
        await tester.pump();
        expect(p.requests.last.desired, DisplayMatchingState.unknown);
      } else {
        p.decode();
        await tester.pump();
        expect(p.requests.last.desired, DisplayMatchingState.hdr);
        expect(f.coordinator.displayHoldActive, isTrue);
        expect(p.plays, 0);
        if (finish == 'settle') {
          p.report(DisplayMatchingOutcome.matched, wrote: true);
          await tester.pump();
          f.now = f.now.add(const Duration(milliseconds: 1499));
          await tester.pump(const Duration(milliseconds: 1499));
          expect(p.plays, 0);
          f.now = f.now.add(const Duration(milliseconds: 1));
          await tester.pump(const Duration(milliseconds: 1));
        } else if (finish == 'failed') {
          p.report(DisplayMatchingOutcome.failed);
          await tester.pump();
        } else {
          f.now = f.now.add(const Duration(seconds: 4));
          await tester.pump(const Duration(seconds: 4));
        }
      }
      expect(f.coordinator.displayHoldActive, isFalse);
      expect(f.coordinator.channelTagWindowActive, isTrue);
      expect(p.plays, 1);
      f.coordinator.dispose();
    });
  }

  for (final trigger in [
    'fullscreen',
    'native fullscreen',
    'Guide close',
    'Player destination',
    'setting',
  ]) {
    testWidgets('post-load $trigger pauses only for the new desired change', (
      tester,
    ) async {
      final f = _ContinuationFixture(player: _DisplayPlayer());
      final p = f.player as _DisplayPlayer;
      addTearDown(f.close);
      if (trigger == 'Guide close') f.coordinator.showFullGuide();
      if (trigger == 'Player destination') {
        f.coordinator.setPlayerDestinationVisible(false);
      }
      if (trigger == 'setting') {
        f.lineup.setSettings(
          f.lineup.settings.copyWith(matchDisplayHdr: false),
        );
      }
      if (trigger != 'fullscreen' && trigger != 'native fullscreen') {
        await f.coordinator.toggleFullscreen();
      }
      await f.coordinator.loadInitialMedia(
        Uri.parse('https://synthetic.test/local'),
      );
      expect(p.loadStartPaused, [false]);
      p.decode();
      await tester.pump();
      if (trigger == 'fullscreen') await f.coordinator.toggleFullscreen();
      if (trigger == 'native fullscreen') p.emitFullscreen(true);
      if (trigger == 'Guide close') f.coordinator.closeOverlay();
      if (trigger == 'Player destination') {
        f.coordinator.setPlayerDestinationVisible(true);
      }
      if (trigger == 'setting') {
        f.lineup.setSettings(f.lineup.settings.copyWith(matchDisplayHdr: true));
      }
      expect(p.pauses, 0);
      p.report(DisplayMatchingOutcome.pending);
      await tester.pump();
      expect(p.pauses, 1);
      p.report(DisplayMatchingOutcome.matched);
      await tester.pump();
      expect(p.plays, 1);
      f.coordinator.dispose();
    });
  }

  testWidgets('continuation holds preserve presentation and carry lateness', (
    tester,
  ) async {
    final f = _ContinuationFixture(player: _DisplayPlayer());
    final p = f.player as _DisplayPlayer;
    addTearDown(f.close);
    await f.coordinator.toggleFullscreen();
    await f.coordinator.tune('channel-b');
    p.decode();
    await tester.pump();
    p.report(DisplayMatchingOutcome.matched);
    await tester.pump();
    f.coordinator.showFullGuide();
    final presentation = f.coordinator.overlayPresentationGeneration;
    f.now = f.now.add(const Duration(seconds: 120));
    f.endNaturally();
    await tester.pump();
    expect(p.loadStartPaused, [true, true]);
    expect(f.coordinator.currentProgram!.scheduled.item.id, 'short-1');
    expect(f.coordinator.displayHoldActive, isTrue);
    expect(f.coordinator.overlay, PlayerOverlay.fullGuide);
    p.decode();
    await tester.pump();
    p.report(DisplayMatchingOutcome.matched, wrote: true);
    await tester.pump();
    f.now = f.now.add(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(f.coordinator.overlayPresentationGeneration, presentation);
    expect(p.plays, 2);
    f.now = f.now.add(const Duration(seconds: 118));
    f.endNaturally();
    await tester.pump();
    expect(f.coordinator.currentProgram!.scheduled.item.id, 'short-2');
    expect(p.seeks, isEmpty);
    expect(p.loadStartPaused, [true, true, true]);
    f.coordinator.dispose();
  });

  for (final path in [
    'part',
    'recovery',
    'audio',
    'Stop',
    'error',
    'scope',
    'sleep',
    'tune',
    'dispose',
  ]) {
    testWidgets('active display session $path path', (tester) async {
      final p = _DisplayPlayer(audioOnly: path == 'audio');
      final lineup = _TestLineup(
        recoverAuthorization: path == 'recovery',
        playbackParts: path == 'part'
            ? [
                LineupPlaybackPart(
                  uri: Uri.parse('https://synthetic.test/part1'),
                  duration: const Duration(hours: 2),
                ),
                LineupPlaybackPart(
                  uri: Uri.parse('https://synthetic.test/part2'),
                  duration: const Duration(hours: 2),
                ),
              ]
            : null,
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final c = PlayerCoordinator(player: p, lineup: lineup, guide: guide);
      addTearDown(c.dispose);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      addTearDown(p.close);
      await c.toggleFullscreen();
      await c.tune('channel-b');
      if (path == 'audio') {
        expect(p.loadStartPaused, [true]);
        expect(p.plays, 1);
        expect(c.displayHoldActive, isFalse);
        c.dispose();
        return;
      }
      if (path == 'Stop') await c.stop();
      if (path == 'sleep') {
        c.setSleepTimer(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      if (path == 'tune') await c.tune('channel-0');
      if (path == 'dispose') c.dispose();
      if (path == 'scope') lineup.changeContentScope();
      if (path == 'error') p.emitError(generation: p.loadGenerations.last);
      if (path == 'part') {
        p.decode();
        await tester.pump();
        p.report(DisplayMatchingOutcome.matched);
        await tester.pump();
        p.position = const Duration(hours: 2);
        p.duration = const Duration(hours: 2);
        p.emitStatus(PlayerState.ended, generation: p.loadGenerations.last);
      }
      if (path == 'recovery') {
        p.emitError(
          generation: p.loadGenerations.last,
          failureCode: 'http_error',
          httpStatus: 401,
        );
      }
      await tester.pump();
      if (path == 'part' || path == 'recovery' || path == 'tune') {
        expect(p.loadStartPaused, [true, true]);
        expect(c.displayHoldActive, isTrue);
        if (path == 'tune') expect(p.plays, 0);
      } else {
        expect(c.displayHoldActive, isFalse);
        expect(p.plays, 0);
        expect(p.requests.last.session, isFalse);
      }
      c.dispose();
    });
  }

  testWidgets(
    'authorization error cancels rejected hold while recovery waits',
    (tester) async {
      final p = _DisplayPlayer();
      final lineup = _TestLineup(
        recoverAuthorization: true,
        blockAuthorizationRecovery: true,
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final c = PlayerCoordinator(player: p, lineup: lineup, guide: guide);
      addTearDown(c.dispose);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(p.close);
      await c.toggleFullscreen();
      await c.tune('channel-b');
      p.decode();
      await tester.pump();
      p.emitError(
        generation: p.loadGenerations.last,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await tester.pump();
      expect(c.displayHoldActive, isFalse);
      await tester.pump(const Duration(seconds: 5));
      expect(p.plays, 0);
      expect(p.loads, hasLength(1));
      lineup.finishRecovery.complete();
      await tester.pump();
      expect(p.loadStartPaused, [true, true]);
      expect(c.displayHoldActive, isTrue);
      c.dispose();
    },
  );

  testWidgets('replacement error before readiness cancels its paused hold', (
    tester,
  ) async {
    final p = _DisplayPlayer(failReplacementBeforeReady: true);
    final lineup = _TestLineup(recoverAuthorization: true);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final c = PlayerCoordinator(player: p, lineup: lineup, guide: guide);
    addTearDown(c.dispose);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(p.close);
    await c.toggleFullscreen();
    await c.tune('channel-b');
    p.emitError(
      generation: p.loadGenerations.last,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await tester.pump();
    expect(p.loadStartPaused, [true, true]);
    expect(c.displayHoldActive, isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(p.plays, 0);
    expect(c.overlay, PlayerOverlay.error);
    c.dispose();
  });

  for (final action in ['Play', 'Pause']) {
    testWidgets('user $action during coordinator hold cancels automatic play', (
      tester,
    ) async {
      final f = _ContinuationFixture(player: _DisplayPlayer());
      final p = f.player as _DisplayPlayer;
      addTearDown(f.close);
      await f.coordinator.toggleFullscreen();
      await f.coordinator.loadInitialMedia(
        Uri.parse('https://synthetic.test/local'),
      );
      p.decode();
      await tester.pump();
      if (action == 'Play') {
        await f.coordinator.play();
      } else {
        await f.coordinator.pause();
      }
      p.report(DisplayMatchingOutcome.matched, wrote: true);
      f.now = f.now.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(f.coordinator.displayHoldActive, isFalse);
      expect(p.plays, action == 'Play' ? 1 : 0);
      f.coordinator.dispose();
    });
  }

  for (final firstReady in [PlayerState.ready, PlayerState.playing]) {
    for (final overlay in [
      PlayerOverlay.none,
      PlayerOverlay.osd,
      PlayerOverlay.fullGuide,
      PlayerOverlay.miniGuide,
      PlayerOverlay.nowPlaying,
    ]) {
      test(
        'automatic continuation preserves $overlay through first $firstReady',
        () async {
          final fixture = _ContinuationFixture(
            player: _ContinuationStatePlayer(firstReady),
          );
          addTearDown(fixture.close);
          await fixture.coordinator.tune('channel-b');
          await fixture.coordinator.toggleFullscreen();
          _showPresentation(fixture.coordinator, overlay);
          final presentation =
              fixture.coordinator.overlayPresentationGeneration;
          final observed = <PlayerOverlay>[];
          fixture.coordinator.addListener(
            () => observed.add(fixture.coordinator.overlay),
          );
          fixture.endNaturally();
          await pumpEventQueue(times: 8);
          expect(fixture.player.loads, hasLength(2));
          expect(observed, isNotEmpty);
          expect(observed.every((value) => value == overlay), isTrue);
          expect(fixture.coordinator.overlay, overlay);
          expect(
            fixture.coordinator.overlayPresentationGeneration,
            presentation,
          );
          expect(fixture.coordinator.fullscreen, isTrue);
          expect(fixture.player.fullscreenValues, [true]);
          expect(
            fixture.coordinator.currentProgram!.scheduled.item.id,
            'short-1',
          );
        },
      );
    }
  }

  for (final overlay in [PlayerOverlay.fullGuide, PlayerOverlay.miniGuide]) {
    for (final change in ['open', 'close']) {
      test(
        '$overlay $change during continuation survives readiness and commit',
        () async {
          final player = _BlockingSecondLoadPlayer();
          final fixture = _ContinuationFixture(player: player);
          addTearDown(fixture.close);
          await fixture.coordinator.tune('channel-b');
          await fixture.coordinator.toggleFullscreen();
          if (change == 'close') {
            _showPresentation(fixture.coordinator, overlay);
          }
          fixture.endNaturally();
          await player.secondLoadStarted.future;
          if (change == 'open') {
            _showPresentation(fixture.coordinator, overlay);
          } else {
            fixture.coordinator.closeOverlay();
          }
          final expected = change == 'open' ? overlay : PlayerOverlay.none;
          final presentation =
              fixture.coordinator.overlayPresentationGeneration;
          final observed = <PlayerOverlay>[];
          fixture.coordinator.addListener(
            () => observed.add(fixture.coordinator.overlay),
          );
          for (final state in [
            PlayerState.loading,
            PlayerState.paused,
            PlayerState.playing,
          ]) {
            player.emitStatus(state, generation: player.loadGenerations.last);
          }
          await pumpEventQueue(times: 5);
          player.releaseSecondLoad.complete();
          await pumpEventQueue(times: 8);
          expect(observed.every((value) => value == expected), isTrue);
          expect(fixture.coordinator.overlay, expected);
          expect(
            fixture.coordinator.overlayPresentationGeneration,
            presentation,
          );
          expect(fixture.coordinator.fullscreen, isTrue);
          expect(player.fullscreenValues, [true]);
        },
      );
    }
  }

  for (final firstReady in [PlayerState.ready, PlayerState.playing]) {
    for (final laterState in [PlayerState.loading, PlayerState.paused]) {
      test(
        'continued program resumes manual overlay handling after $firstReady for $laterState',
        () async {
          final manual = _ContinuationFixture();
          final continued = _ContinuationFixture();
          addTearDown(manual.close);
          addTearDown(continued.close);
          await manual.coordinator.tune('channel-b');
          await continued.coordinator.tune('channel-b');
          continued.coordinator.showMiniGuide();
          continued.endNaturally();
          await pumpEventQueue(times: 8);
          for (final fixture in [manual, continued]) {
            fixture.player.emitStatus(
              firstReady,
              generation: fixture.player.loadGenerations.last,
            );
          }
          await pumpEventQueue(times: 2);
          expect(continued.coordinator.overlay, PlayerOverlay.miniGuide);
          for (final fixture in [manual, continued]) {
            if (laterState == PlayerState.loading) {
              fixture.coordinator.showOsd();
            } else {
              fixture.coordinator.showMiniGuide();
            }
            fixture.player.emitStatus(
              laterState,
              generation: fixture.player.loadGenerations.last,
            );
          }
          await pumpEventQueue(times: 2);
          final expected = laterState == PlayerState.loading
              ? PlayerOverlay.none
              : PlayerOverlay.osd;
          expect(manual.coordinator.overlay, expected);
          expect(continued.coordinator.overlay, manual.coordinator.overlay);
        },
      );
    }
  }

  test('manual tune still presents OSD after a presentation-preserving continuation', () async {
    final fixture = _ContinuationFixture();
    addTearDown(fixture.close);
    await fixture.coordinator.tune('channel-b');
    fixture.coordinator.showMiniGuide();
    fixture.endNaturally();
    await pumpEventQueue(times: 8);
    expect(fixture.coordinator.overlay, PlayerOverlay.miniGuide);
    await fixture.coordinator.tune('channel-0');
    expect(fixture.coordinator.overlay, PlayerOverlay.osd);
    fixture.player.emitStatus(
      PlayerState.loading,
      generation: fixture.player.loadGenerations.last,
    );
    await pumpEventQueue(times: 2);
    expect(fixture.coordinator.overlay, PlayerOverlay.none);
    fixture.player.emitStatus(
      PlayerState.ready,
      generation: fixture.player.loadGenerations.last,
    );
    await pumpEventQueue(times: 2);
    expect(fixture.coordinator.overlay, PlayerOverlay.osd);
  });

  test(
    'continuation failure replaces an open Guide with the Retry overlay',
    () async {
      final fixture = _ContinuationFixture(player: _SecondLoadFailurePlayer());
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.coordinator.showFullGuide();
      fixture.endNaturally();
      await pumpEventQueue(times: 8);
      expect(fixture.coordinator.overlay, PlayerOverlay.error);
      expect(fixture.coordinator.canRetry, isTrue);
    },
  );

  for (final startSeconds in [10, 60, 90]) {
    test(
      'live join at $startSeconds seconds classifies EOF without position telemetry',
      () async {
        final fixture = _ContinuationFixture(
          parts: [
            LineupPlaybackPart(
              uri: Uri.parse('https://media.test/only.mkv'),
              duration: const Duration(seconds: 120),
            ),
          ],
        );
        addTearDown(fixture.close);
        fixture.now = fixture.now.add(Duration(seconds: startSeconds));
        await fixture.coordinator.tune('channel-b');
        expect(fixture.player.seeks, isEmpty);
        expect(
          fixture.player.loadStartPositions.first,
          Duration(seconds: startSeconds),
        );
        final loaded = fixture.coordinator.currentProgram!;
        fixture.player.position = Duration.zero;
        fixture.player.duration = const Duration(seconds: 60);
        fixture.player.emitStatus(
          PlayerState.ended,
          generation: fixture.player.loadGenerations.last,
        );
        await pumpEventQueue(times: 8);
        if (startSeconds >= 60) {
          expect(fixture.player.loads, hasLength(2));
          expect(fixture.coordinator.currentProgram!.id, isNot(loaded.id));
          expect(
            fixture.coordinator.currentProgram!.scheduled.item.id,
            'short-1',
          );
          expect(fixture.coordinator.error, isNull);
          expect(fixture.coordinator.hasPlaybackIntent, isTrue);
          expect(fixture.player.seeks, isEmpty);
          expect(
            fixture.player.loadStartPositions.first,
            Duration(seconds: startSeconds),
          );
        } else {
          expect(fixture.player.loads, hasLength(1));
          expect(fixture.coordinator.hasPlaybackIntent, isFalse);
          expect(
            fixture.coordinator.error,
            'Playback ended before the program finished.',
          );
          expect(fixture.coordinator.overlay, PlayerOverlay.error);
          expect(fixture.coordinator.canRetry, isTrue);
          expect(fixture.coordinator.status.failureCode, 'premature_end');
          expect(
            fixture.coordinator.failureCause,
            PlaybackFailureCause.prematureEnd,
          );
        }
      },
    );
  }

  test(
    'positive position after a backward seek replaces live join fallback',
    () async {
      final fixture = _ContinuationFixture();
      addTearDown(fixture.close);
      fixture.now = fixture.now.add(const Duration(seconds: 90));
      await fixture.coordinator.tune('channel-b');
      await fixture.coordinator.seekTo(const Duration(seconds: 10));
      fixture.player.position = const Duration(seconds: 10);
      fixture.player.duration = const Duration(seconds: 60);
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      fixture.player.position = Duration.zero;
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 8);
      expect(fixture.player.loads, hasLength(1));
      expect(
        fixture.coordinator.error,
        'Playback ended before the program finished.',
      );
      expect(fixture.coordinator.overlay, PlayerOverlay.error);
      expect(fixture.coordinator.canRetry, isTrue);
    },
  );

  for (final lateness in [-10, 0, 30, 31, 130]) {
    test('continuation at successor lateness $lateness seconds', () async {
      final fixture = _ContinuationFixture();
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      final ended = fixture.coordinator.currentProgram!;
      fixture.now = ended.scheduled.end.add(Duration(seconds: lateness));
      fixture.endNaturally();
      await pumpEventQueue(times: 8);
      final expected = lateness <= 30
          ? 'short-1'
          : lateness < 120
          ? 'short-1'
          : 'short-2';
      expect(fixture.lineup.lastPlaybackItemId, expected);
      expect(fixture.coordinator.currentProgram!.scheduled.item.id, expected);
      expect(fixture.coordinator.currentProgram!.id, isNot(ended.id));
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.player.loadStartPositions, [
        null,
        lateness <= 30 ? null : Duration(seconds: lateness % 120),
      ]);
    });
  }

  test(
    'loaded program and Up next stay with media across the Guide boundary',
    () async {
      final fixture = _ContinuationFixture();
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      final loaded = fixture.coordinator.currentProgram!;
      final successor = fixture.coordinator.nextProgram!;
      fixture.now = loaded.scheduled.end.add(const Duration(seconds: 10));
      expect(fixture.guide.currentProgram('channel-b')!.id, successor.id);
      expect(fixture.coordinator.currentProgram!.id, loaded.id);
      expect(fixture.coordinator.nextProgram!.id, successor.id);
      fixture.endNaturally();
      await pumpEventQueue(times: 8);
      expect(fixture.coordinator.currentProgram!.id, successor.id);
      expect(fixture.coordinator.nextProgram!.scheduled.item.id, 'short-2');
    },
  );

  testWidgets(
    'channel step keeps paused program and Up next across the Guide boundary',
    (tester) async {
      final fixture = _ContinuationFixture();
      addTearDown(fixture.close);
      final step = fixture.coordinator.nextChannel();
      await tester.pump(const Duration(milliseconds: 250));
      await step;
      await fixture.coordinator.pause();
      final loaded = fixture.coordinator.currentProgram!;
      final successor = fixture.coordinator.nextProgram!;
      fixture.now = loaded.scheduled.end.add(const Duration(seconds: 10));

      expect(fixture.guide.currentProgram('channel-b')!.id, successor.id);
      expect(fixture.coordinator.currentProgram!.id, loaded.id);
      expect(fixture.coordinator.nextProgram!.id, successor.id);
      fixture.coordinator.dispose();
    },
  );

  testWidgets(
    'pending channel step keeps resolved Up next while persistence crosses a boundary',
    (tester) async {
      final lineup = _BlockingLineup();
      final fixture = _ContinuationFixture(lineupController: lineup);
      addTearDown(fixture.close);
      final step = fixture.coordinator.nextChannel();
      await tester.pump(const Duration(milliseconds: 250));
      expect(lineup.persistenceStarted.isCompleted, isTrue);
      expect(fixture.coordinator.tuning, isTrue);
      await fixture.coordinator.pause();
      final loaded = fixture.coordinator.currentProgram!;
      final successor = fixture.coordinator.nextProgram!;
      fixture.now = loaded.scheduled.end.add(const Duration(seconds: 10));

      expect(fixture.guide.currentProgram('channel-b')!.id, successor.id);
      expect(fixture.coordinator.currentProgram!.id, loaded.id);
      expect(fixture.coordinator.nextProgram!.id, successor.id);
      lineup.releasePersistence.complete();
      await tester.pump();
      await step;
      expect(fixture.coordinator.tuning, isFalse);
      expect(fixture.coordinator.currentProgram!.id, loaded.id);
      expect(fixture.coordinator.nextProgram!.id, successor.id);
      fixture.coordinator.dispose();
    },
  );

  for (final outcome in ['success', 'superseded', 'failure']) {
    testWidgets(
      'direct tune presents its target before selection publication: $outcome',
      (tester) async {
        final store = _GatedSelectionStore(failSave: outcome == 'failure');
        final lineup = _TestLineup(
          count: 3,
          store: store,
          useRealCurrentChannelMutation: true,
        );
        final fixture = _ContinuationFixture(lineupController: lineup);
        addTearDown(fixture.close);
        expect(await fixture.coordinator.tune('channel-0'), isTrue);
        store.blockSave = true;

        final tune = fixture.coordinator.tune('channel-b');
        await tester.pump();
        expect(store.persistenceStarted.isCompleted, isTrue);
        // This is the real controller mutation: native B is ready, but the
        // selection stays A until the store finishes and publication follows.
        expect(fixture.player.loads, hasLength(2));
        fixture.player.emitStatus(
          PlayerState.playing,
          generation: fixture.player.loadGenerations.last,
        );
        await tester.pump();
        expect(fixture.coordinator.status.state, PlayerState.playing);
        expect(lineup.currentChannelId, 'channel-0');
        expect(fixture.coordinator.tuning, isTrue);
        expect(fixture.coordinator.currentChannel?.id, 'channel-b');
        final loaded = fixture.coordinator.currentProgram!;
        final successor = fixture.coordinator.nextProgram!;
        expect(loaded.channelId, 'channel-b');
        expect(successor.channelId, 'channel-b');
        fixture.coordinator.showMiniGuide();
        expect(fixture.coordinator.miniGuideChannelId, 'channel-b');

        Future<bool>? winner;
        if (outcome == 'superseded') {
          winner = fixture.coordinator.tune('channel-2');
          // C has not entered the serialized native queue. Its preview must
          // not inherit the still-resolving B program or committed A selection.
          expect(fixture.coordinator.currentChannel?.id, 'channel-2');
          expect(
            fixture.coordinator.currentProgram?.channelId,
            isNot('channel-b'),
          );
          expect(
            fixture.coordinator.nextProgram?.channelId,
            isNot('channel-b'),
          );
          fixture.coordinator.showMiniGuide();
          expect(fixture.coordinator.miniGuideChannelId, 'channel-2');
        } else if (outcome == 'success') {
          await fixture.coordinator.pause();
          fixture.now = loaded.scheduled.end.add(const Duration(seconds: 10));
          expect(fixture.guide.currentProgram('channel-b')!.id, successor.id);
          expect(fixture.coordinator.currentProgram!.id, loaded.id);
          expect(fixture.coordinator.nextProgram!.id, successor.id);
        }

        store.releasePersistence.complete();
        await tester.pump();
        expect(await tune, outcome == 'success');
        if (winner != null) expect(await winner, isTrue);
        expect(fixture.coordinator.tuning, isFalse);
        final target = outcome == 'superseded' ? 'channel-2' : 'channel-b';
        expect(
          lineup.currentChannelId,
          outcome == 'failure' ? 'channel-0' : target,
        );
        expect(fixture.coordinator.currentChannel?.id, target);
        expect(fixture.coordinator.currentProgram?.channelId, target);
        expect(fixture.coordinator.nextProgram?.channelId, target);
        fixture.coordinator.showMiniGuide();
        expect(fixture.coordinator.miniGuideChannelId, target);
        if (outcome == 'success') {
          expect(fixture.coordinator.currentProgram!.id, loaded.id);
          expect(fixture.coordinator.nextProgram!.id, successor.id);
        } else if (outcome == 'failure') {
          expect(fixture.coordinator.canRetry, isTrue);
          expect(fixture.coordinator.error, isNotNull);
          store.failSave = false;
          await fixture.coordinator.retry();
          expect(fixture.coordinator.error, isNull);
          expect(lineup.currentChannelId, 'channel-b');
        }
        fixture.coordinator.dispose();
      },
    );
  }

  testWidgets(
    'direct tune publishes coherent identity when retiring a display hold',
    (tester) async {
      final player = _DisplayPlayer();
      final fixture = _ContinuationFixture(player: player);
      addTearDown(fixture.close);
      await fixture.coordinator.toggleFullscreen();
      expect(await fixture.coordinator.tune('channel-0'), isTrue);
      expect(fixture.coordinator.displayHoldActive, isTrue);
      await fixture.guide.ensureCurrentProgram('channel-b');
      fixture.coordinator.showFullGuide();
      final observations =
          <(String?, String?, String?, bool, bool, String?, PlayerOverlay)>[];
      void observe() {
        observations.add((
          fixture.coordinator.currentChannel?.id,
          fixture.coordinator.currentProgram?.channelId,
          fixture.coordinator.nextProgram?.channelId,
          fixture.coordinator.tuning,
          fixture.coordinator.canRetry,
          fixture.coordinator.error,
          fixture.coordinator.overlay,
        ));
      }

      fixture.coordinator.addListener(observe);

      final tune = fixture.coordinator.tune('channel-b');
      // cancelLoad retires the old hold synchronously, before native stop/load
      // futures settle. Even that first listener sees the complete new request.
      expect(observations, isNotEmpty);
      expect(observations.first, (
        'channel-b',
        'channel-b',
        'channel-b',
        true,
        false,
        null,
        PlayerOverlay.osd,
      ));
      fixture.coordinator.removeListener(observe);
      await tester.pump();
      expect(await tune, isTrue);
      expect(fixture.coordinator.currentChannel?.id, 'channel-b');
      fixture.coordinator.dispose();
    },
  );

  test(
    'early media completion immediately loads the future successor',
    () async {
      final fixture = _ContinuationFixture();
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.now = fixture.now.add(const Duration(seconds: 60));
      fixture.endNaturally();
      await pumpEventQueue(times: 8);
      expect(fixture.lineup.lastPlaybackItemId, 'short-1');
      expect(fixture.player.seeks, isEmpty);
    },
  );

  for (final multipart in [false, true]) {
    for (final nativeDuration in [false, true]) {
      test(
        'premature end multipart=$multipart nativeDuration=$nativeDuration retries live',
        () async {
          final fixture = _ContinuationFixture(
            parts: multipart
                ? _parts(
                    first: const Duration(seconds: 120),
                    second: const Duration(seconds: 120),
                  )
                : [
                    LineupPlaybackPart(
                      uri: Uri.parse('https://media.test/only.mkv'),
                      duration: const Duration(seconds: 120),
                    ),
                  ],
          );
          fixture.lineup.diagnostics.enabled = true;
          addTearDown(fixture.close);
          await fixture.coordinator.tune('channel-b');
          fixture.player.position = const Duration(seconds: 20);
          fixture.player.duration = nativeDuration
              ? const Duration(seconds: 60)
              : Duration.zero;
          fixture.player.emitStatus(
            PlayerState.playing,
            generation: fixture.player.loadGenerations.last,
          );
          await pumpEventQueue(times: 2);
          fixture.player.position = Duration.zero;
          fixture.player.duration = Duration.zero;
          fixture.player.emitStatus(
            PlayerState.ended,
            generation: fixture.player.loadGenerations.last,
          );
          await pumpEventQueue(times: 8);
          expect(fixture.player.loads, hasLength(1));
          expect(fixture.coordinator.hasPlaybackIntent, isFalse);
          expect(
            fixture.coordinator.error,
            'Playback ended before the program finished.',
          );
          expect(fixture.coordinator.overlay, PlayerOverlay.error);
          expect(fixture.coordinator.canRetry, isTrue);
          expect(fixture.coordinator.status.failureCode, 'premature_end');
          expect(
            fixture.lineup.diagnostics.entries.single.context['code'],
            'premature_end',
          );
          fixture.now = fixture.now.add(const Duration(seconds: 160));
          await fixture.coordinator.retry();
          expect(fixture.lineup.lastPlaybackItemId, 'short-1');
          expect(
            fixture.player.loadStartPositions.last,
            const Duration(seconds: 40),
          );
        },
      );
    }
  }

  test(
    'zero terminal values retain native near-end facts and duration preference',
    () async {
      final fixture = _ContinuationFixture(
        parts: [
          LineupPlaybackPart(
            uri: Uri.parse('https://media.test/only.mkv'),
            duration: const Duration(seconds: 120),
          ),
        ],
      );
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.player.position = const Duration(seconds: 30);
      fixture.player.duration = const Duration(seconds: 60);
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 2);
      fixture.player.position = Duration.zero;
      fixture.player.duration = Duration.zero;
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 8);
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.coordinator.error, isNull);
    },
  );

  test(
    'unknown duration is natural and active stopped retires without advancing',
    () async {
      final fixture = _ContinuationFixture(parts: _parts());
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.player.duration = Duration.zero;
      fixture.player.position = Duration.zero;
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 5);
      expect(fixture.player.loads, hasLength(2));
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      fixture.player.emitStatus(
        PlayerState.stopped,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 5);
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.coordinator.hasPlaybackIntent, isFalse);
      expect(fixture.coordinator.error, isNull);
      fixture.now = fixture.now.add(const Duration(seconds: 130));
      expect(fixture.coordinator.currentProgram!.scheduled.item.id, 'short-1');
    },
  );

  test(
    'part progress resets and premature second part never continues',
    () async {
      final fixture = _ContinuationFixture(
        parts: _parts(
          first: const Duration(seconds: 120),
          second: const Duration(seconds: 120),
        ),
      );
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.player.position = const Duration(seconds: 120);
      fixture.player.duration = const Duration(seconds: 120);
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 5);
      expect(fixture.player.loads, hasLength(2));
      fixture.player.position = const Duration(seconds: 20);
      fixture.player.duration = Duration.zero;
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 8);
      expect(fixture.player.loads, hasLength(2));
      expect(
        fixture.coordinator.error,
        'Playback ended before the program finished.',
      );
      expect(fixture.coordinator.canRetry, isTrue);
    },
  );

  test('ended during replacing part load cannot advance', () async {
    final player = _BlockingSecondLoadPlayer();
    final fixture = _ContinuationFixture(
      player: player,
      parts: _parts(
        first: const Duration(seconds: 60),
        second: const Duration(seconds: 60),
      ),
    );
    addTearDown(fixture.close);
    await fixture.coordinator.tune('channel-b');
    final seek = fixture.coordinator.seekTo(const Duration(seconds: 65));
    await player.secondLoadStarted.future;
    fixture.endNaturally();
    await pumpEventQueue(times: 5);
    expect(player.loads, hasLength(2));
    player.releaseSecondLoad.complete();
    await seek;
    expect(fixture.coordinator.error, isNull);
    expect(fixture.coordinator.currentProgram!.scheduled.item.id, 'short-0');
    expect(player.seeks.last, const Duration(seconds: 5));
  });

  test(
    'incomplete multipart timing keeps interactive seeks in the active part',
    () async {
      final fixture = _ContinuationFixture(
        parts: [
          LineupPlaybackPart(
            uri: Uri.parse('https://media.test/part-1.mkv'),
            duration: const Duration(seconds: 60),
          ),
          LineupPlaybackPart(uri: Uri.parse('https://media.test/part-2.mkv')),
          LineupPlaybackPart(
            uri: Uri.parse('https://media.test/part-3.mkv'),
            duration: const Duration(seconds: 60),
          ),
        ],
      );
      addTearDown(fixture.close);

      await fixture.coordinator.tune('channel-b');
      fixture.endNaturally();
      await pumpEventQueue(times: 5);
      expect(fixture.player.loads, hasLength(2));

      fixture.player.position = const Duration(seconds: 10);
      fixture.player.duration = const Duration(seconds: 90);
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 2);
      expect(fixture.coordinator.position, const Duration(seconds: 10));
      expect(fixture.coordinator.duration, const Duration(seconds: 90));

      await fixture.coordinator.seekBy(const Duration(seconds: 30));
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.player.seeks.last, const Duration(seconds: 40));

      fixture.player.position = const Duration(seconds: 40);
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 2);
      await fixture.coordinator.seekBy(const Duration(seconds: -30));
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.player.seeks.last, const Duration(seconds: 10));

      await fixture.coordinator.seekTo(const Duration(seconds: 70));
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.player.seeks.last, const Duration(seconds: 70));

      fixture.player.position = const Duration(seconds: 90);
      fixture.player.duration = const Duration(seconds: 90);
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 5);
      expect(fixture.player.loads, hasLength(3));

      fixture.player.position = const Duration(seconds: 7);
      fixture.player.duration = const Duration(seconds: 60);
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 2);
      expect(fixture.coordinator.position, const Duration(seconds: 157));
      expect(fixture.coordinator.duration, const Duration(seconds: 210));
    },
  );

  test(
    'later multipart parts stay local when an earlier boundary is unknown',
    () async {
      final fixture = _ContinuationFixture(
        parts: [
          LineupPlaybackPart(uri: Uri.parse('https://media.test/part-1.mkv')),
          LineupPlaybackPart(
            uri: Uri.parse('https://media.test/part-2.mkv'),
            duration: const Duration(seconds: 90),
          ),
          LineupPlaybackPart(
            uri: Uri.parse('https://media.test/part-3.mkv'),
            duration: const Duration(seconds: 60),
          ),
        ],
      );
      addTearDown(fixture.close);

      await fixture.coordinator.tune('channel-b');
      fixture.player.position = Duration.zero;
      fixture.player.duration = Duration.zero;
      fixture.player.emitStatus(
        PlayerState.ended,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 5);
      expect(fixture.player.loads, hasLength(2));

      fixture.player.position = const Duration(seconds: 10);
      fixture.player.duration = const Duration(seconds: 90);
      fixture.player.emitStatus(
        PlayerState.playing,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 2);
      expect(fixture.coordinator.position, const Duration(seconds: 10));
      expect(fixture.coordinator.duration, const Duration(seconds: 90));

      await fixture.coordinator.seekBy(const Duration(seconds: 30));
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.player.seeks.last, const Duration(seconds: 40));
    },
  );

  test('complete multipart timing keeps aggregate seek coordinates', () async {
    final fixture = _ContinuationFixture(
      parts: _parts(
        first: const Duration(seconds: 60),
        second: const Duration(seconds: 90),
      ),
    );
    addTearDown(fixture.close);

    await fixture.coordinator.tune('channel-b');
    fixture.endNaturally();
    await pumpEventQueue(times: 5);
    fixture.player.position = const Duration(seconds: 10);
    fixture.player.duration = const Duration(seconds: 90);
    fixture.player.emitStatus(
      PlayerState.playing,
      generation: fixture.player.loadGenerations.last,
    );
    await pumpEventQueue(times: 2);

    expect(fixture.coordinator.position, const Duration(seconds: 70));
    expect(fixture.coordinator.duration, const Duration(seconds: 150));
    await fixture.coordinator.seekBy(const Duration(seconds: 30));
    expect(fixture.player.loads, hasLength(2));
    expect(fixture.player.seeks.last, const Duration(seconds: 40));

    await fixture.coordinator.seekTo(const Duration(seconds: 30));
    await pumpEventQueue(times: 2);
    expect(fixture.player.loads, hasLength(3));
    expect(fixture.player.loads.last.path, '/part-1.mkv');
    expect(fixture.player.seeks.last, const Duration(seconds: 30));
  });

  test(
    'incomplete multipart pending readiness keeps only the latest local target',
    () async {
      final player = _BlockingSecondLoadPlayer();
      final fixture = _ContinuationFixture(
        player: player,
        parts: _parts(first: const Duration(seconds: 60), second: null),
      );
      addTearDown(fixture.close);

      await fixture.coordinator.tune('channel-b');
      fixture.endNaturally();
      await player.secondLoadStarted.future;

      final first = fixture.coordinator.seekTo(const Duration(seconds: 20));
      final latest = fixture.coordinator.seekTo(const Duration(seconds: 40));
      player.releaseSecondLoad.complete();
      await Future.wait([first, latest]);

      expect(fixture.player.loads.map((uri) => uri.path), [
        '/part-1.mkv',
        '/part-2.mkv',
      ]);
      expect(fixture.player.seeks, [const Duration(seconds: 40)]);
    },
  );

  test(
    'incomplete multipart local targets survive authorization replacement',
    () async {
      final player = _BlockingFailingPartAuthorizationRetryPlayer(fail: false);
      final fixture = _ContinuationFixture(
        player: player,
        recoverAuthorization: true,
        parts: _parts(first: const Duration(seconds: 60), second: null),
      );
      addTearDown(fixture.close);

      await fixture.coordinator.tune('channel-b');
      fixture.endNaturally();
      await player.retryLoadStarted.future;

      final first = fixture.coordinator.seekTo(const Duration(seconds: 20));
      final latest = fixture.coordinator.seekTo(const Duration(seconds: 40));
      player.releaseRetryLoad.complete();
      await Future.wait([first, latest]);

      expect(fixture.player.loads.map((uri) => uri.path), [
        '/part-1.mkv',
        '/part-2.mkv',
        '/part-2.mkv',
      ]);
      expect(fixture.player.loadPlexTokens, [
        'test-token-1',
        'test-token-1',
        'test-token-2',
      ]);
      expect(fixture.player.seeks, [const Duration(seconds: 40)]);
      expect(fixture.player.seekModes, [SeekMode.exact]);
      expect(fixture.coordinator.error, isNull);

      await fixture.coordinator.seekTo(const Duration(seconds: 10));
      expect(fixture.player.loads, hasLength(3));
      expect(fixture.player.seeks, [
        const Duration(seconds: 40),
        const Duration(seconds: 10),
      ]);
    },
  );

  for (final action in ['tune', 'stop']) {
    test('incomplete multipart continuation is stale after $action', () async {
      final player = _BlockingSecondLoadPlayer();
      final fixture = _ContinuationFixture(
        player: player,
        parts: _parts(first: const Duration(seconds: 60), second: null),
      );
      addTearDown(fixture.close);

      await fixture.coordinator.tune('channel-b');
      fixture.endNaturally();
      await player.secondLoadStarted.future;
      final staleGeneration = player.loadGenerations.last;
      final replacement = action == 'tune'
          ? fixture.coordinator.tune('channel-0')
          : fixture.coordinator.stop();
      player.releaseSecondLoad.complete();
      await replacement;
      await pumpEventQueue(times: 8);

      player.emitStatus(PlayerState.ended, generation: staleGeneration);
      await pumpEventQueue(times: 2);
      expect(fixture.player.loads, hasLength(action == 'tune' ? 3 : 2));
      expect(fixture.coordinator.error, isNull);
      expect(fixture.coordinator.hasPlaybackIntent, action == 'tune');
      expect(
        fixture.lineup.currentChannelId,
        action == 'tune' ? 'channel-0' : 'channel-b',
      );
    });
  }

  test(
    'active final-part stopped retires loaded info without continuation',
    () async {
      final fixture = _ContinuationFixture();
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.player.emitStatus(
        PlayerState.stopped,
        generation: fixture.player.loadGenerations.last,
      );
      await pumpEventQueue(times: 5);
      fixture.now = fixture.now.add(const Duration(seconds: 130));
      expect(fixture.player.loads, hasLength(1));
      expect(fixture.coordinator.hasPlaybackIntent, isFalse);
      expect(fixture.coordinator.currentProgram!.scheduled.item.id, 'short-1');
      expect(fixture.coordinator.nextProgram!.scheduled.item.id, 'short-2');
      expect(fixture.coordinator.error, isNull);
    },
  );

  for (final action in ['tune', 'stop', 'content', 'dispose', 'sleep']) {
    test('$action supersedes a pending continuation load', () async {
      final player = _BlockingSecondLoadPlayer();
      final fixture = _ContinuationFixture(player: player);
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.endNaturally();
      await player.secondLoadStarted.future;
      expect(fixture.coordinator.currentProgram!.scheduled.item.id, 'short-1');
      Future<void>? pending;
      switch (action) {
        case 'tune':
          pending = fixture.coordinator.tune('channel-0');
        case 'stop':
          pending = fixture.coordinator.stop();
        case 'content':
          fixture.lineup.changeContentScope();
        case 'dispose':
          fixture.coordinator.dispose();
          fixture.disposed = true;
        case 'sleep':
          fixture.coordinator.setSleepTimer(const Duration(seconds: 1));
          fixture.now = fixture.now.add(const Duration(seconds: 2));
          pending = fixture.coordinator.checkSleepDeadline();
      }
      player.releaseSecondLoad.complete();
      await pending;
      await pumpEventQueue(times: 8);
      expect(fixture.coordinator.hasPlaybackIntent, action == 'tune');
      expect(fixture.coordinator.error, isNull);
      if (action == 'tune') {
        expect(fixture.lineup.currentChannelId, 'channel-0');
        expect(player.loads, hasLength(3));
      } else {
        expect(player.loads, hasLength(2));
      }
    });
  }

  test('expired sleep deadline wins at the boundary', () async {
    final fixture = _ContinuationFixture();
    addTearDown(fixture.close);
    await fixture.coordinator.tune('channel-b');
    fixture.coordinator.setSleepTimer(const Duration(seconds: 120));
    expect(fixture.coordinator.sleepRemaining, const Duration(seconds: 120));
    expect(
      fixture.coordinator.sleepDeadline,
      fixture.now.add(const Duration(seconds: 120)),
    );
    fixture.now = fixture.now.add(const Duration(seconds: 120));
    fixture.endNaturally();
    await pumpEventQueue(times: 8);
    expect(fixture.player.loads, hasLength(1));
    expect(fixture.coordinator.hasPlaybackIntent, isFalse);
    expect(fixture.coordinator.status.message, 'Playback stopped by timer');
  });

  test(
    'failed continuation does not retry until ordinary live Retry',
    () async {
      final fixture = _ContinuationFixture(player: _SecondLoadFailurePlayer());
      addTearDown(fixture.close);
      await fixture.coordinator.tune('channel-b');
      fixture.endNaturally();
      await pumpEventQueue(times: 10);
      expect(fixture.player.loads, hasLength(2));
      expect(fixture.coordinator.overlay, PlayerOverlay.error);
      expect(fixture.coordinator.canRetry, isTrue);
      await pumpEventQueue(times: 10);
      expect(fixture.player.loads, hasLength(2));
      fixture.now = fixture.now.add(const Duration(seconds: 160));
      await fixture.coordinator.retry();
      expect(fixture.player.loads, hasLength(3));
      expect(
        fixture.player.loadStartPositions.last,
        const Duration(seconds: 40),
      );
    },
  );

  for (final resolution in ['null', 'missing successor', 'same successor']) {
    test(
      'continuation resolution $resolution retires or falls back safely',
      () async {
        final fixture = _ContinuationFixture();
        addTearDown(fixture.close);
        await fixture.coordinator.tune('channel-b');
        fixture.guide.resolution = resolution;
        if (resolution == 'missing successor') {
          fixture.now = fixture.now.add(const Duration(seconds: 160));
        }
        fixture.endNaturally();
        await pumpEventQueue(times: 8);
        expect(fixture.coordinator.error, isNull);
        if (resolution == 'missing successor') {
          expect(fixture.player.loads, hasLength(2));
          expect(
            fixture.player.loadStartPositions.last,
            const Duration(seconds: 40),
          );
        } else {
          expect(fixture.player.loads, hasLength(1));
          expect(fixture.coordinator.hasPlaybackIntent, isFalse);
          expect(fixture.coordinator.canRetry, isFalse);
        }
      },
    );
  }

  testWidgets(
    'position publication is bucketed while seek and recovery stay exact',
    (tester) async {
      final lineup = _TestLineup(recoverAuthorization: true);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');
      final generation = player.loadGenerations.single;
      player.position = const Duration(minutes: 10);
      player.emitStatus(PlayerState.playing, generation: generation);
      await tester.pump();
      var notifications = 0;
      coordinator.addListener(() => notifications++);
      for (var frame = 1; frame <= 60; frame++) {
        player.position = Duration(milliseconds: 600000 + frame * 1000 ~/ 60);
        player.emitStatus(PlayerState.playing, generation: generation);
        await tester.pump();
      }
      expect(notifications, 4);
      player.position = const Duration(milliseconds: 601007);
      player.emitStatus(PlayerState.playing, generation: generation);
      await tester.pump();
      expect(notifications, 4);
      expect(coordinator.position, player.position);
      player.emitError(
        recoverable: true,
        generation: generation,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await tester.pump();
      await tester.pump();
      expect(lineup.recoveryCalls, 1);
      expect(
        player.loadStartPositions.last,
        const Duration(milliseconds: 601007),
      );
      expect(player.seeks, isEmpty);
      final replacement = player.loadGenerations.last;
      player.emitStatus(PlayerState.playing, generation: replacement);
      await tester.pump();
      await coordinator.seekBy(const Duration(seconds: 5));
      expect(player.seeks.last, const Duration(milliseconds: 606007));
      final beforeStatus = notifications;
      player.emitStatus(PlayerState.paused, generation: replacement);
      await tester.pump();
      expect(notifications, greaterThan(beforeStatus));
      final beforeTracks = notifications;
      player.tracks = const [
        PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
      ];
      player.emitStatus(PlayerState.paused, generation: replacement);
      await tester.pump();
      expect(notifications, beforeTracks + 1);
      final beforeTelemetry = notifications;
      player.telemetry = const PlayerTelemetry(videoCodec: 'h264');
      player.emitStatus(PlayerState.paused, generation: replacement);
      await tester.pump();
      expect(notifications, beforeTelemetry + 1);
      final beforeDuration = notifications;
      player.duration = const Duration(hours: 2);
      player.emitStatus(PlayerState.paused, generation: replacement);
      await tester.pump();
      expect(notifications, beforeDuration + 1);
      final beforeOverlay = notifications;
      coordinator.showMiniGuide();
      expect(notifications, beforeOverlay + 1);
      coordinator.dispose();
    },
  );

  for (final cancelEntry in [false, true]) {
    testWidgets(
      'number preview leaves capacity for a tune (cancel entry: $cancelEntry)',
      (tester) async {
        final lineup = _TestLineup(count: 12);
        final blockers = lineup.channels.skip(2).take(3).toList();
        final release = Completer<void>();
        final started = <int>[];
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async {
            started.add(channel.number);
            if (channel.number != 12) await release.future;
            return _schedule(channel);
          },
        );
        final player = _Player();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(player.dispose);
        addTearDown(coordinator.dispose);
        guide.requestChannels(blockers);
        expect(started, [3, 4, 5]);

        if (cancelEntry) {
          coordinator.appendChannelDigit('7');
          expect(coordinator.enteredChannel?.number, 7);
          coordinator.closeOverlay();
          expect(coordinator.enteredChannelNumber, isEmpty);
        } else {
          coordinator.appendChannelDigit('1');
          expect(coordinator.enteredChannel?.number, 1);
          coordinator.appendChannelDigit('2');
          expect(coordinator.enteredChannel?.number, 12);
        }
        expect(started, [3, 4, 5]);
        final tune = cancelEntry
            ? coordinator.tune('channel-11')
            : coordinator.commitChannelNumber();
        await tester.pump();
        expect(started, [3, 4, 5, 12]);
        expect(lineup.currentChannelId, 'channel-11');
        expect(player.loads, hasLength(1));
        await tune;

        release.complete();
        await tester.pump();
        expect(started, [3, 4, 5, 12]);
        coordinator.closeOverlay();
      },
    );
  }

  testWidgets(
    'cold number preview loads with spare capacity and cached facts survive pressure',
    (tester) async {
      final lineup = _TestLineup(count: 12);
      final first = lineup.channels.first;
      final release = Completer<void>();
      final started = <int>[];
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          started.add(channel.number);
          if (channel.id != first.id) await release.future;
          return _schedule(channel);
        },
      );
      final player = _Player();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(player.dispose);
      addTearDown(coordinator.dispose);
      guide.requestChannels(lineup.channels.skip(2).take(2));
      expect(guide.currentProgram(first.id), isNull);

      coordinator.appendChannelDigit('1');
      expect(started, [3, 4, 1]);
      await tester.pump();
      expect(coordinator.enteredChannel?.id, first.id);
      final program = guide.currentProgram(first.id);
      expect(program?.scheduled.item.title, 'Program 0');
      coordinator.closeOverlay();

      guide.requestChannels([lineup.channels[4]]);
      coordinator.appendChannelDigit('1');
      expect(
        guide.currentProgram(coordinator.enteredChannel!.id)?.id,
        program!.id,
      );
      expect(started, [3, 4, 1, 5]);
      coordinator.closeOverlay();
      release.complete();
      await tester.pump();
    },
  );

  testWidgets('number notices expire and newer input and tunes replace them', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    coordinator.appendChannelDigit('9');
    expect(coordinator.enteredChannelNumber, '9');
    expect(coordinator.enteredChannel?.name, 'Channel 1');
    await tester.pump(const Duration(milliseconds: 1999));
    expect(lineup.currentChannelId, 'channel-0');
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(lineup.currentChannelId, 'channel-b');
    coordinator.appendChannelDigit('7');
    await tester.pump(const Duration(seconds: 2));
    expect(coordinator.notice, 'Not in this lineup');
    expect(coordinator.error, isNull);
    expect(coordinator.status.state, PlayerState.playing);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(coordinator.notice, isNotNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect(coordinator.notice, isNull);
    coordinator.appendChannelDigit('7');
    await coordinator.commitChannelNumber();
    await tester.pump(const Duration(seconds: 1));
    coordinator.appendChannelDigit('9');
    expect(coordinator.notice, isNull);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(lineup.currentChannelId, 'channel-b');
    expect(coordinator.notice, isNull);
    coordinator.appendChannelDigit('9');
    await coordinator.tune('channel-0');
    await tester.pump(const Duration(seconds: 3));
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.channelNumber, isEmpty);
    coordinator.appendChannelDigit('9');
    coordinator.closeOverlay();
    await tester.pump(const Duration(seconds: 3));
    expect(lineup.currentChannelId, 'channel-0');
    coordinator.closeOverlay();
  });

  testWidgets(
    'busy labels wait two seconds and reject obsolete native and scope state',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(coordinator.dispose);
      addTearDown(player.close);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await coordinator.tune('channel-b');
      final generation = player.loadGenerations.last;
      player.emitStatus(PlayerState.loading, generation: generation);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1999));
      expect(coordinator.busyLabel, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(coordinator.busyLabel, 'Starting playback…');
      player.emitStatus(PlayerState.ready, generation: generation);
      await tester.pump();
      expect(coordinator.busyLabel, isNull);
      player.emitStatus(PlayerState.loading, generation: generation);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      player.emitStatus(PlayerState.playing, generation: generation);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(coordinator.busyLabel, isNull);
      player.emitStatus(PlayerState.loading, generation: generation);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(coordinator.busyLabel, 'Starting playback…');
      lineup.changeContentScope();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(coordinator.busyLabel, isNull);
      player.emitStatus(PlayerState.loading, generation: generation);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(coordinator.busyLabel, isNull);
      player.emitStatus(PlayerState.loading);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      var lateNotifications = 0;
      coordinator.addListener(() => lateNotifications++);
      coordinator.dispose();
      await tester.pump(const Duration(seconds: 3));
      expect(lateNotifications, 0);
    },
  );

  for (final delay in [
    const Duration(seconds: 1),
    const Duration(seconds: 3),
  ]) {
    testWidgets('loading stop publishes completion after ${delay.inSeconds}s', (
      tester,
    ) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _BlockingStopEventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(minutes: 1),
      );
      addTearDown(coordinator.dispose);
      addTearDown(player.close);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await coordinator.tune('channel-b');
      player.emitStatus(
        PlayerState.loading,
        generation: player.loadGenerations.last,
      );
      await tester.pump();

      final stop = coordinator.stop();
      await tester.pump();
      expect(player.stopStarted.isCompleted, isTrue);
      await tester.pump(delay);
      expect(coordinator.status.state, PlayerState.loading);
      expect(
        coordinator.busyLabel,
        delay.inSeconds < 2 ? isNull : 'Starting playback…',
      );
      final publications = <(PlayerState, String?)>[];
      coordinator.addListener(
        () =>
            publications.add((coordinator.status.state, coordinator.busyLabel)),
      );
      player.releaseStop.complete();
      await tester.pump();
      await stop;
      expect(coordinator.status.state, PlayerState.stopped);
      expect(coordinator.busyLabel, isNull);
      expect(publications, [(PlayerState.stopped, null)]);
      await tester.pump(const Duration(seconds: 3));
      expect(coordinator.busyLabel, isNull);
      expect(publications, [(PlayerState.stopped, null)]);
      coordinator.dispose();
    });
  }

  for (final supersededBy in ['disposal', 'tune']) {
    testWidgets('pending stop rejects final publication after $supersededBy', (
      tester,
    ) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _BlockingStopEventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(minutes: 1),
      );
      addTearDown(coordinator.dispose);
      addTearDown(player.close);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await coordinator.tune('channel-b');
      await guide.ensureCurrentProgram('channel-0');
      player.emitStatus(
        PlayerState.loading,
        generation: player.loadGenerations.last,
      );
      await tester.pump();
      final stop = coordinator.stop();
      await tester.pump();
      expect(player.stopStarted.isCompleted, isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(coordinator.busyLabel, 'Starting playback…');
      final publications = <PlayerState>[];
      coordinator.addListener(() => publications.add(coordinator.status.state));
      Future<bool>? replacement;
      if (supersededBy == 'disposal') {
        coordinator.dispose();
      } else {
        replacement = coordinator.tune('channel-0');
      }
      publications.clear();
      player.releaseStop.complete();
      await tester.pump();
      await stop;
      if (replacement != null) {
        expect(await replacement, isTrue);
        expect(lineup.currentChannelId, 'channel-0');
        expect(coordinator.status.state, PlayerState.playing);
        expect(publications, isNot(contains(PlayerState.stopped)));
      } else {
        expect(publications, isEmpty);
      }
      expect(coordinator.busyLabel, isNull);
      await tester.pump(const Duration(seconds: 3));
      expect(coordinator.busyLabel, isNull);
      coordinator.dispose();
    });
  }

  testWidgets(
    'control notices expire after six seconds without a blocking error',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final coordinator = PlayerCoordinator(
        player: _FailingControlPlayer(),
        lineup: lineup,
        guide: guide,
      );
      addTearDown(coordinator.dispose);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      await coordinator.pause();
      await tester.pump(const Duration(milliseconds: 5999));
      expect(coordinator.notice, isNotNull);
      expect(coordinator.error, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(coordinator.notice, isNull);
      await coordinator.pause();
      lineup.changeContentScope();
      await tester.pump(const Duration(seconds: 6));
      expect(coordinator.notice, isNull);
    },
  );

  for (final (code, httpStatus, cause) in [
    ('audio_decode_error', null, PlaybackFailureCause.unsupportedAudio),
    ('network_error', null, PlaybackFailureCause.serverUnreachable),
    ('http_error', 403, PlaybackFailureCause.authorization),
  ]) {
    test(
      'pending native load preserves the terminal $code cause after stop',
      () async {
        const channel = MethodChannel('lineup/native_player');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final initialLoad = Completer<int>();
        final replacementLoad = Completer<int>();
        final stop = Completer<int>();
        var stopCalls = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'load') {
            final load = initialLoad.isCompleted
                ? replacementLoad
                : initialLoad;
            load.complete(call.arguments['loadId'] as int);
          } else if (call.method == 'stop') {
            stopCalls++;
            if (!stop.isCompleted) {
              stop.complete(call.arguments['stopId'] as int);
            }
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final lineup = _TestLineup(recoverAuthorization: httpStatus != null)
          ..diagnostics.enabled = true;
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = MethodChannelNativePlayer();
        await player.initialize();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(player.dispose);
        addTearDown(coordinator.dispose);

        final tune = coordinator.tune('channel-b');
        var loadId = await initialLoad.future;
        if (httpStatus != null) {
          await _nativeEvent({
            'type': 'state',
            'loadId': loadId,
            'state': 'error',
            'failureCode': 'http_error',
            'httpStatus': 401,
          });
          loadId = await replacementLoad.future;
          expect(lineup.recoveryCalls, 1);
          expect(coordinator.error, isNull);
        }
        await _nativeEvent({
          'type': 'state',
          'loadId': loadId,
          'state': 'error',
          'failureCode': code,
          'httpStatus': ?httpStatus,
        });
        expect(coordinator.failureCause, cause);
        expect(coordinator.error, cause.message);
        await _nativeEvent({
          'type': 'stopResult',
          'stopId': await stop.future,
          'success': true,
        });

        expect(await tune, isFalse);
        expect(coordinator.failureCause, cause);
        expect(coordinator.error, cause.message);
        expect(coordinator.overlay, PlayerOverlay.error);
        expect(coordinator.canRetry, isTrue);
        expect(coordinator.hasPlaybackIntent, isFalse);
        expect(lineup.currentChannelId, 'channel-0');
        expect(stopCalls, 1);
        expect(lineup.recoveryCalls, httpStatus == null ? 0 : 1);

        lineup.changeContentScope();
        expect(coordinator.failureCause, isNull);
        expect(coordinator.error, isNull);
      },
    );
  }

  for (final failure in ['timeout', 'command_error', 'private-native-code']) {
    test(
      'native $failure retains cleanup through failed stop and logout',
      () async {
        const channel = MethodChannel('lineup/native_player');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final lineup = _LogoutLineup(failFirst: false)
          ..diagnostics.enabled = true;
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = MethodChannelNativePlayer(
          loadTimeout: failure == 'timeout' ? Duration.zero : null,
        );
        await player.initialize();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(player.dispose);
        addTearDown(coordinator.dispose);
        final tune = coordinator.tune('channel-b');
        while (!calls.any((call) => call.method == 'load')) {
          await Future<void>.delayed(Duration.zero);
        }
        final loadId = calls
            .firstWhere((call) => call.method == 'load')
            .arguments['loadId'];
        if (failure != 'timeout') {
          await _nativeEvent({
            'type': 'state',
            'loadId': loadId,
            'state': 'playing',
          });
          expect(await tune, isTrue);
          await _nativeEvent({
            'type': 'state',
            'loadId': loadId,
            'state': 'error',
            'failureCode': failure,
          });
        }
        if (failure != 'timeout') {
          await pumpEventQueue(times: 2);
          final category = failure == 'command_error'
              ? failure
              : 'native_error';
          expect(coordinator.status.failureCode, category);
          final report = _supportReport(lineup, coordinator);
          expect(report, contains('failureCode=$category'));
          expect(report, isNot(contains('private-native-code')));
        }
        while (!calls.any((call) => call.method == 'stop')) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        final firstStop = calls.last.arguments['stopId'];
        await _nativeEvent({
          'type': 'state',
          'loadId': loadId,
          'state': 'playing',
        });
        expect(coordinator.status.state, isNot(PlayerState.playing));
        await _nativeEvent({
          'type': 'stopResult',
          'stopId': firstStop,
          'success': false,
        });
        await tune;
        await pumpEventQueue(times: 2);
        expect(calls.where((call) => call.method == 'stop'), hasLength(1));
        final failedLogout = coordinator.logout();
        await pumpEventQueue(times: 2);
        final failedAuthorizationStop = calls
            .lastWhere((call) => call.method == 'stop')
            .arguments['stopId'];
        expect(lineup.logoutCalls, 0);
        await _nativeEvent({
          'type': 'stopResult',
          'stopId': failedAuthorizationStop,
          'success': false,
        });
        expect(await failedLogout, isFalse);
        expect(lineup.logoutCalls, 0);
        expect(await coordinator.tune('channel-b'), isFalse);
        final logout = coordinator.logout();
        await pumpEventQueue(times: 2);
        final stops = calls.where((call) => call.method == 'stop').toList();
        expect(stops, hasLength(3));
        final secondStop = stops.last.arguments['stopId'];
        expect(secondStop, isNot(firstStop));
        await _nativeEvent({
          'type': 'stopResult',
          'stopId': firstStop,
          'success': true,
        });
        await _nativeEvent({
          'type': 'stopResult',
          'stopId': secondStop,
          'success': true,
        });
        expect(await logout, isTrue);
        expect(coordinator.hasPlaybackIntent, isFalse);
        expect(player.status.state, PlayerState.stopped);
      },
    );
  }

  test(
    'native replacement waits for failure cleanup and ignores retired events',
    () async {
      const channel = MethodChannel('lineup/native_player');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = MethodChannelNativePlayer();
      await player.initialize();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(player.dispose);
      addTearDown(coordinator.dispose);
      final tune = coordinator.tune('channel-b');
      await pumpEventQueue(times: 2);
      final firstId = calls.last.arguments['loadId'];
      await _nativeEvent({
        'type': 'state',
        'loadId': firstId,
        'state': 'playing',
      });
      expect(await tune, isTrue);
      await _nativeEvent({
        'type': 'state',
        'loadId': firstId,
        'state': 'error',
        'failureCode': 'command_error',
      });
      final replacement = coordinator.tune('channel-0');
      await pumpEventQueue(times: 2);
      expect(calls.where((call) => call.method == 'stop'), hasLength(1));
      expect(calls.where((call) => call.method == 'load'), hasLength(1));
      final stopId = calls.last.arguments['stopId'];
      await _nativeEvent({
        'type': 'stopResult',
        'stopId': stopId,
        'success': true,
      });
      await pumpEventQueue(times: 2);
      final replacementId = calls.last.arguments['loadId'];
      expect(replacementId, isNot(firstId));
      await _nativeEvent({
        'type': 'state',
        'loadId': firstId,
        'state': 'error',
        'failureCode': 'command_error',
      });
      await _nativeEvent({
        'type': 'state',
        'loadId': replacementId,
        'state': 'playing',
      });
      expect(await replacement, isTrue);
      expect(calls.where((call) => call.method == 'stop'), hasLength(1));
      expect(coordinator.error, isNull);
    },
  );

  test(
    'Player tunes the current projection of retained manual content',
    () async {
      final lineup = _TestLineup(count: 1);
      final original = lineup.channels.single;
      lineup
        ..fixtureActor.publishInventory(
          media: [
            PlexMediaItem(
              id: 'current',
              title: 'Current title',
              type: 'movie',
              duration: const Duration(hours: 24),
              parts: [PlexMediaPart(path: '/current')],
            ),
          ],
        )
        ..fixtureActor.replaceChannels([
          Channel(
            id: original.id,
            number: original.number,
            name: original.name,
            source: const ManualSource([
              ChannelItem(
                id: 'current',
                title: 'Stored title',
                duration: Duration(hours: 24),
              ),
              ChannelItem(
                id: 'missing',
                title: 'Missing',
                duration: Duration(hours: 24),
              ),
            ]),
            playbackMode: PlaybackMode.sequential,
            anchor: DateTime.now().subtract(const Duration(hours: 1)),
            shuffleSeed: 1,
          ),
        ])
        ..fixtureActor.replaceConnection(
          PlexConnection(
            uri: Uri.parse('https://player.example:32400'),
            local: true,
            relay: false,
          ),
        );
      final guide = GuideController(lineup: lineup)..requestViewport(0, 1);
      final player = _Player();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      expect(await guide.ensureCurrentProgram(original.id), isNotNull);

      await coordinator.tune(original.id);

      expect(lineup.lastPlaybackItemId, 'current');
      expect(
        guide.currentProgram(original.id)?.scheduled.item.title,
        'Current title',
      );
    },
  );

  test(
    'tune dispatches load, wall-clock seek, and stable current identity',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      guide.requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _Player();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final tuned = await coordinator.tune('channel-b');

      expect(
        player.loads.single,
        Uri.parse('https://media.test/program?quality=original'),
      );
      expect(player.loadPlexTokens.single, 'test-token');
      expect(
        player.loadStartPositions.single,
        greaterThanOrEqualTo(Duration.zero),
      );
      expect(player.seeks, isEmpty);
      expect(lineup.currentChannelId, 'channel-b');
      expect(coordinator.overlay, PlayerOverlay.osd);
      expect(tuned, isTrue);
      expect(coordinator.watchingChannelId, 'channel-b');
      expect(coordinator.watchingProgram, same(coordinator.currentProgram));
      expect(coordinator.watchingProgram?.channelId, 'channel-b');
      await coordinator.stop();
      expect(coordinator.watchingChannelId, isNull);
      expect(coordinator.watchingProgram, isNull);
    },
  );

  test('missing Guide program reports tune failure', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (_) async => throw TimeoutException('missing'),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    expect(await coordinator.tune('channel-b'), isFalse);
    expect(coordinator.error, 'Playback could not start.');
  });

  test('native stop failure reports replacement tune failure', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _FailingStopPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    expect(await coordinator.tune('channel-b'), isTrue);
    expect(await coordinator.tune('channel-0'), isFalse);
    expect(lineup.currentChannelId, 'channel-b');
  });

  test('current-channel persistence failure reports tune failure', () async {
    final lineup = _FailingPersistenceLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    expect(await coordinator.tune('channel-b'), isFalse);
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  for (final (category, cause) in [
    ('offline', PlaybackFailureCause.serverUnreachable),
    ('network-unavailable', PlaybackFailureCause.serverUnreachable),
    ('server-unreachable', PlaybackFailureCause.serverUnreachable),
    ('network-timeout', PlaybackFailureCause.serverTimeout),
    ('auth-invalid', PlaybackFailureCause.authorization),
    ('unsupported', PlaybackFailureCause.unsupportedVideo),
    ('audio_decode_error', PlaybackFailureCause.unsupportedAudio),
    ('synthetic-private-code', PlaybackFailureCause.unknown),
  ]) {
    test(
      'safe playback cause for $category from request and native event',
      () async {
        final lineup = _FailingPersistenceLineup(
          failure: PlexException(category, 'Synthetic upstream error details'),
        );
        lineup.diagnostics.enabled = true;
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = _Player();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(player.dispose);
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);

        expect(await coordinator.tune('channel-b'), isFalse);
        expect(coordinator.failureCause, cause);
        expect(coordinator.error, cause.message);
        expect(
          lineup.diagnostics.entries.last.context['code'],
          category == 'synthetic-private-code' ? 'unexpected' : category,
        );

        await coordinator.loadInitialMedia(Uri.parse('lineup-test://media'));
        player.emit(
          PlayerStatus(
            state: PlayerState.error,
            message: 'Synthetic raw native message',
            failureCode: category,
          ),
        );
        await pumpEventQueue();
        expect(coordinator.failureCause, cause);
        expect(coordinator.error, cause.message);
      },
    );
  }

  for (final failure in <Object>[
    const FileSystemException('Synthetic save IO failure.'),
    const LineupScopeSuperseded(),
    const PlayerUnavailable('Synthetic native failure.'),
    const PlexException(
      'authorization-unavailable',
      'Authorization unavailable.',
    ),
    TimeoutException('Synthetic timeout.'),
    PlatformException(code: 'synthetic'),
  ]) {
    test(
      'expected tune failure does not report: ${failure.runtimeType}',
      () async {
        final reports = <FlutterErrorDetails>[];
        final previousHandler = FlutterError.onError;
        FlutterError.onError = reports.add;
        addTearDown(() => FlutterError.onError = previousHandler);
        final lineup = _FailingPersistenceLineup(failure: failure);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        )..requestViewport(0, 2);
        await Future<void>.delayed(Duration.zero);
        final player = _Player();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);

        expect(await coordinator.tune('channel-b'), isFalse);

        expect(reports, isEmpty);
        expect(coordinator.tuning, isFalse);
        expect(
          coordinator.error,
          failure is PlexException
              ? 'Plex needs you to sign in again.'
              : 'Playback could not start.',
        );
        expect(lineup.currentChannelId, 'channel-0');
        expect(player.stops, 1);
      },
    );
  }

  for (final operation in ['initial media', 'tune', 'recovery', 'seek']) {
    for (final privatePayload in [false, true]) {
      test(
        'unexpected $operation reports fixed data (private=$privatePayload)',
        () async {
          const sentinel = 'private-operation-token';
          final failure = privatePayload
              ? const FormatException(
                  'https://private.test/media?X-Plex-Token=$sentinel',
                )
              : StateError('Synthetic programming failure.');
          final reports = <FlutterErrorDetails>[];
          final previousHandler = FlutterError.onError;
          FlutterError.onError = reports.add;
          addTearDown(() => FlutterError.onError = previousHandler);
          final lineup = operation == 'tune'
              ? _FailingPersistenceLineup(failure: failure)
              : _TestLineup(
                  recoverAuthorization: operation == 'recovery',
                  failAuthorizationRecovery: operation == 'recovery',
                  authorizationRecoveryFailure: failure,
                );
          lineup.diagnostics.enabled = true;
          final guide = GuideController(
            lineup: lineup,
            loadSchedule: (channel) async => _schedule(channel),
          )..requestViewport(0, 2);
          await Future<void>.delayed(Duration.zero);
          final _Player player = switch (operation) {
            'initial media' => _LoadFailurePlayer(failure: failure),
            'seek' => _FailingSeekPlayer(failure),
            _ => _EventPlayer(),
          };
          if (player is _EventPlayer) addTearDown(player.close);
          final coordinator = PlayerCoordinator(
            player: player,
            lineup: lineup,
            guide: guide,
          );
          addTearDown(lineup.dispose);
          addTearDown(guide.dispose);
          addTearDown(coordinator.dispose);

          switch (operation) {
            case 'initial media':
              await coordinator.loadInitialMedia(
                Uri.parse('https://synthetic.test/local'),
              );
            case 'tune':
              expect(await coordinator.tune('channel-b'), isFalse);
            case 'recovery':
              expect(await coordinator.tune('channel-b'), isTrue);
              final events = player as _EventPlayer;
              events.emitError(
                recoverable: true,
                generation: events.loadGenerations.single,
                failureCode: 'http_error',
                httpStatus: 401,
              );
              await pumpEventQueue(times: 5);
            case 'seek':
              await coordinator.seekTo(const Duration(seconds: 5));
          }

          expect(reports, hasLength(1));
          final report = reports.single;
          expect(report.exception, isA<StateError>());
          expect(
            (report.exception as StateError).message,
            'Unexpected playback operation failure.',
          );
          expect(report.library, 'Lineup Desktop');
          expect(report.stack, isNull);
          expect(report.context.toString(), switch (operation) {
            'initial media' => 'while loading initial media',
            'tune' => 'while tuning a channel',
            'recovery' => 'while recovering playback authorization',
            _ => 'while seeking playback',
          });
          expect(lineup.diagnostics.entries.last.context['code'], 'unexpected');
          final evidence =
              '${report.toString()} ${_supportReport(lineup, coordinator)} '
              '${coordinator.error} ${coordinator.notice}';
          expect(evidence, isNot(contains(sentinel)));
          expect(evidence, isNot(contains('private.test')));
          expect(evidence, isNot(contains('Synthetic programming failure.')));
        },
      );
    }
  }

  for (final operation in [
    'cross seek load',
    'cross seek target',
    'part advance',
    'active recovery',
  ]) {
    for (final expected in [false, true]) {
      test(
        'active multipart failure reports once: $operation expected=$expected',
        () async {
          const sentinel = 'multipart-private-token';
          final Object failure = expected
              ? const PlayerUnavailable('Synthetic native load failure.')
              : StateError('https://private.test/media?X-Plex-Token=$sentinel');
          final reports = <FlutterErrorDetails>[];
          final previousHandler = FlutterError.onError;
          FlutterError.onError = reports.add;
          addTearDown(() => FlutterError.onError = previousHandler);
          final player = _SecondLoadFailurePlayer(
            failure: failure,
            failSeek: operation == 'cross seek target',
          );
          final f = _ContinuationFixture(
            parts: _parts(
              first: const Duration(seconds: 60),
              second: const Duration(seconds: 60),
            ),
            player: player,
            recoverAuthorization: operation == 'active recovery',
          );
          addTearDown(f.close);
          f.lineup.diagnostics.enabled = true;
          expect(await f.coordinator.tune('channel-b'), isTrue);

          if (operation.startsWith('cross seek')) {
            await f.coordinator.seekTo(const Duration(seconds: 70));
          } else if (operation == 'part advance') {
            f.endNaturally();
          } else {
            player.emitError(
              recoverable: true,
              generation: player.loadGenerations.single,
              failureCode: 'http_error',
              httpStatus: 401,
            );
          }
          await pumpEventQueue(times: 5);

          expect(reports, hasLength(expected ? 0 : 1));
          if (!expected) {
            final report = reports.single;
            expect(
              (report.exception as StateError).message,
              'Unexpected playback operation failure.',
            );
            expect(report.stack, isNull);
            expect(
              report.context.toString(),
              operation == 'active recovery'
                  ? 'while recovering playback authorization'
                  : 'while completing a playback part load',
            );
          }
          expect(f.coordinator.tuning, isFalse);
          expect(f.coordinator.overlay, PlayerOverlay.error);
          expect(f.coordinator.error, 'Playback could not start.');
          expect(player.stops, 1);
          expect(
            f.lineup.diagnostics.entries.last.context['code'],
            expected ? 'player_unavailable' : 'unexpected',
          );
          final evidence =
              '${reports.toString()} ${_supportReport(f.lineup, f.coordinator)} '
              '${f.coordinator.error} ${f.coordinator.notice}';
          expect(evidence, isNot(contains(sentinel)));
          expect(evidence, isNot(contains('private.test')));
        },
      );
    }
  }

  test('scope change stops playback and clears its intent', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final nativePlayer = _Player();
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    coordinator.showMiniGuide();
    coordinator.setSleepTimer(const Duration(minutes: 30));
    lineup.changeContentScope();
    await Future<void>.delayed(Duration.zero);

    expect(nativePlayer.stops, 1);
    expect(coordinator.hasPlaybackIntent, isFalse);
    expect(coordinator.overlay, PlayerOverlay.none);
    expect(coordinator.sleepDuration, isNull);
  });

  test(
    'native fullscreen snapshot and OS changes update state without a command',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(lineup: lineup);
      final player = _Player()..fullscreen = true;
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      expect(coordinator.fullscreen, isTrue);
      player.emitFullscreen(false);
      expect(coordinator.fullscreen, isFalse);
      player.emitFullscreen(true);
      expect(coordinator.fullscreen, isTrue);
      expect(player.fullscreenValues, isEmpty);
    },
  );

  for (final failure in [false, true]) {
    test(
      'native observation supersedes pending fullscreen ${failure ? 'failure' : 'success'}',
      () async {
        final lineup = _TestLineup();
        final guide = GuideController(lineup: lineup);
        final player = _PendingFullscreenPlayer();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);
        final toggle = coordinator.toggleFullscreen();
        await player.started.future;
        // Same as the starting value, but newer than the request's opposite intent.
        player.emitFullscreen(false);
        if (failure) {
          player.reply.completeError(
            const PlayerUnavailable('Native transition failed.'),
          );
        } else {
          player.reply.complete();
        }
        await toggle;
        expect(coordinator.fullscreen, isFalse);
        expect(coordinator.error, isNull);
        expect(coordinator.notice, isNull);
        expect(player.fullscreenValues, [true]);
      },
    );
  }

  test('queued toggle uses the intervening native state', () async {
    final lineup = _TestLineup();
    final guide = GuideController(lineup: lineup);
    final player = _PendingFullscreenPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final first = coordinator.toggleFullscreen();
    await player.started.future;
    final second = coordinator.toggleFullscreen();
    player.emitFullscreen(false);
    player.reply.complete();
    await Future.wait([first, second]);
    expect(player.fullscreenValues, [true, true]);
    expect(coordinator.fullscreen, isTrue);
    coordinator.dispose();
    player.emitFullscreen(true);
    expect(coordinator.fullscreen, isFalse);
  });

  test('slow fullscreen exit permits the next scope stop and stays quiet after disposal', () async {
    final lineup = _TestLineup()..diagnostics.enabled = true;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final nativePlayer = _BlockingFullscreenPlayer(blockOn: false);
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    await coordinator.toggleFullscreen();
    lineup.changeContentScope();
    await nativePlayer.fullscreenStarted.future;
    expect(nativePlayer.stops, 1);
    expect(await coordinator.tune('channel-b'), isTrue);
    lineup.changeContentScope();
    expect(nativePlayer.stops, 2);
    coordinator.dispose();
    nativePlayer.releaseFullscreen.complete();
    await Future<void>.delayed(Duration.zero);

    expect(lineup.diagnostics.entries, isEmpty);
  });

  test('pending fullscreen changes do not notify after disposal', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final nativePlayer = _BlockingFullscreenPlayer(blockOn: true);
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final fullscreen = coordinator.toggleFullscreen();
    await nativePlayer.fullscreenStarted.future;
    coordinator.dispose();
    nativePlayer.releaseFullscreen.complete();

    await fullscreen;
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.fullscreen, isFalse);
    expect(nativePlayer.fullscreenValues, [true, false]);
  });

  test(
    'rapid fullscreen toggles execute from committed native state',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final nativePlayer = _Player();
      final coordinator = PlayerCoordinator(
        player: nativePlayer,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await Future.wait([
        coordinator.toggleFullscreen(),
        coordinator.toggleFullscreen(),
      ]);

      expect(nativePlayer.fullscreenValues, [true, false]);
      expect(coordinator.fullscreen, isFalse);
    },
  );

  test('scope cleanup exits after a pending fullscreen enter', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final nativePlayer = _BlockingFullscreenPlayer(blockOn: true);
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    final enter = coordinator.toggleFullscreen();
    await nativePlayer.fullscreenStarted.future;
    lineup.changeContentScope();
    nativePlayer.releaseFullscreen.complete();
    await enter;
    await pumpEventQueue(times: 3);

    expect(nativePlayer.fullscreenValues, [true, false]);
    expect(coordinator.fullscreen, isFalse);
  });

  test('pending seek does not notify after disposal', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingControlPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final seek = coordinator.seekTo(const Duration(seconds: 1));
    await player.seekStarted.future;
    coordinator.dispose();
    player.releaseSeek.complete();

    await seek;
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  test('pending track selection does not notify after disposal', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingControlPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final select = coordinator.selectTrack(PlayerTrackType.audio, 1);
    await player.selectStarted.future;
    coordinator.dispose();
    player.releaseSelect.complete();

    await select;
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  test(
    'a track reversal still reports its command failure after observations',
    () async {
      final player = _BlockingControlPlayer();
      final f = _ContinuationFixture(player: player);
      addTearDown(f.close);
      void observe(int id) {
        player.tracks = [
          PlayerTrack(id: id, type: PlayerTrackType.audio, selected: true),
        ];
        player.emitStatus(PlayerState.playing, tracksUpdated: true);
      }

      observe(1);
      await pumpEventQueue();
      final first = f.coordinator.selectTrack(PlayerTrackType.audio, 2);
      final reversal = f.coordinator.selectTrack(PlayerTrackType.audio, 1);
      player.emitStatus(PlayerState.playing);
      await pumpEventQueue();
      expect(f.coordinator.pendingTrackId, 1);
      observe(2);
      observe(1);
      await pumpEventQueue();
      expect(f.coordinator.pendingTrackId, 1);
      player.releaseSelect.completeError(const PlayerUnavailable('Failed'));
      await Future.wait([first, reversal]);
      expect(f.coordinator.pendingTrackType, isNull);
      expect(f.coordinator.trackSelectionError, isNotNull);
    },
  );

  testWidgets(
    'an uncontested no-op ends immediately but a reversal waits for an observation',
    (tester) async {
      final f = _ContinuationFixture();
      addTearDown(f.close);
      f.player.tracks = const [
        PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
      ];
      f.player.emitStatus(PlayerState.playing, tracksUpdated: true);
      await tester.pump();
      await f.coordinator.selectTrack(PlayerTrackType.audio, 1);
      expect(f.coordinator.pendingTrackType, isNull);
      expect(f.coordinator.trackSelectionError, isNull);

      await f.coordinator.selectTrack(PlayerTrackType.audio, 2);
      await f.coordinator.selectTrack(PlayerTrackType.audio, 1);
      f.player.emitStatus(PlayerState.playing);
      await tester.pump(const Duration(seconds: 4));
      expect(f.coordinator.pendingTrackId, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(f.coordinator.pendingTrackType, isNull);
      expect(f.coordinator.trackSelectionError, isNull);
    },
  );

  test('rapid track intent waits for the latest native confirmation', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingControlPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(player.close);
    addTearDown(coordinator.dispose);

    final first = coordinator.selectTrack(PlayerTrackType.audio, 1);
    await player.selectStarted.future;
    final second = coordinator.selectTrack(PlayerTrackType.audio, 2);
    expect(coordinator.pendingTrackId, 2);
    player.releaseSelect.complete();
    await Future.wait([first, second]);
    expect(player.selectedTracks, [
      (PlayerTrackType.audio, 1),
      (PlayerTrackType.audio, 2),
    ]);

    player.tracks = const [
      PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
      PlayerTrack(id: 2, type: PlayerTrackType.audio, selected: false),
    ];
    player.emitStatus(PlayerState.playing, tracksUpdated: true);
    await pumpEventQueue();
    expect(coordinator.pendingTrackId, 2);

    player.tracks = const [
      PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: false),
      PlayerTrack(id: 2, type: PlayerTrackType.audio, selected: true),
    ];
    player.emitStatus(PlayerState.playing, tracksUpdated: true);
    await pumpEventQueue();
    expect(coordinator.pendingTrackType, isNull);
  });

  testWidgets('track selection fails when native confirmation never arrives', (
    tester,
  ) async {
    final lineup = _TestLineup()..diagnostics.enabled = true;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.selectTrack(PlayerTrackType.audio, 2);
    expect(coordinator.pendingTrackId, 2);

    await tester.pump(const Duration(seconds: 5));

    expect(coordinator.pendingTrackType, isNull);
    expect(coordinator.pendingTrackId, isNull);
    expect(
      coordinator.trackSelectionError,
      'Could not change this track. Try again.',
    );
    expect(lineup.diagnostics.entries.single.context, {
      'operation': 'audio_track',
      'code': 'wait_timeout',
    });
  });

  testWidgets('confirmed selection cancels its failure deadline', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(player.close);
    addTearDown(coordinator.dispose);

    await coordinator.selectTrack(PlayerTrackType.audio, 1);
    player.tracks = const [
      PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
    ];
    player.emitStatus(PlayerState.playing, tracksUpdated: true);
    await tester.pump();
    expect(coordinator.pendingTrackType, isNull);
    await tester.pump(const Duration(seconds: 5));

    expect(coordinator.pendingTrackType, isNull);
    expect(coordinator.trackSelectionError, isNull);
  });

  testWidgets('new track selection receives a fresh confirmation deadline', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.selectTrack(PlayerTrackType.audio, 1);
    await tester.pump(const Duration(seconds: 4));
    await coordinator.selectTrack(PlayerTrackType.audio, 2);
    await tester.pump(const Duration(seconds: 1));

    expect(coordinator.pendingTrackId, 2);
    expect(coordinator.trackSelectionError, isNull);

    await tester.pump(const Duration(seconds: 4));
    expect(coordinator.pendingTrackType, isNull);
    expect(
      coordinator.trackSelectionError,
      'Could not change this track. Try again.',
    );
  });

  test('unrelated control does not strand a pending track failure', () async {
    final lineup = _TestLineup()..diagnostics.enabled = true;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingFailingTrackPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final selection = coordinator.selectTrack(PlayerTrackType.audio, 2);
    await player.selectStarted.future;
    await coordinator.play();
    player.releaseSelect.complete();
    await selection;

    expect(coordinator.pendingTrackType, isNull);
    expect(coordinator.pendingTrackId, isNull);
    expect(
      coordinator.trackSelectionError,
      'Could not change this track. Try again.',
    );
    expect(player.plays, 1);
    expect(lineup.diagnostics.entries.single.context, {
      'operation': 'audio_track',
      'code': 'command_error',
    });
    final report = lineup.diagnostics.buildSupportReport(
      lineup.diagnostics.snapshot(
        reportTime: DateTime.utc(2026, 10, 12),
        timeZone: 'UTC',
        appVersion: '1',
        appBuild: '42@e83778169ea6e00217140981213425c3ecae5358',
        platform: 'windows',
        plexServerSelected: false,
        plexConnectionVerified: false,
        playback: coordinator.diagnosticPlaybackSnapshot,
      ),
    );
    expect(report, contains('operation=audio_track, code=command_error'));
  });

  for (final failure in const {
    'command_queue_full': 'command_queue_full',
    'safe-looking-private-sentinel': 'unexpected',
  }.entries) {
    test('native control ${failure.key} publishes safe notices', () async {
      final lineup = _TestLineup()..diagnostics.enabled = true;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _FailingControlPlayer(failureCode: failure.key);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.play();
      await coordinator.pause();
      await coordinator.seekTo(const Duration(seconds: 12));
      await coordinator.selectTrack(PlayerTrackType.audio, 2);
      await coordinator.toggleFullscreen();

      expect(
        coordinator.notice,
        'Playback controls are temporarily unavailable. Try again.',
      );
      expect(coordinator.error, isNull);
      expect(coordinator.overlay, isNot(PlayerOverlay.error));
      expect(coordinator.canRetry, isFalse);
      expect(lineup.diagnostics.entries.map((entry) => entry.context), [
        {'operation': 'play', 'code': failure.value},
        {'operation': 'pause', 'code': failure.value},
        {'operation': 'seek', 'code': failure.value},
        {'operation': 'audio_track', 'code': failure.value},
        {'operation': 'fullscreen', 'code': failure.value},
      ]);
    });
  }

  test('stale control failure cannot replace a scope reset', () async {
    final lineup = _TestLineup()..diagnostics.enabled = true;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingFailingControlPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final seek = coordinator.seekTo(const Duration(seconds: 12));
    await player.seekStarted.future;
    lineup.changeContentScope();
    player.releaseSeek.complete();
    await seek;
    await pumpEventQueue(times: 2);

    expect(coordinator.error, isNull);
    expect(coordinator.overlay, PlayerOverlay.none);
    expect(lineup.diagnostics.entries, isEmpty);
  });

  testWidgets('stale sleep completion preserves a replacement timer', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingStopPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.setSleepTimer(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 30));
    await player.stopStarted.future;

    coordinator.setSleepTimer(const Duration(minutes: 60));
    expect(coordinator.sleepDuration, const Duration(minutes: 60));
    player.releaseStop.complete();
    await tester.pump();

    expect(coordinator.sleepDuration, const Duration(minutes: 60));
    await tester.pump(const Duration(minutes: 60));
    await tester.pump();

    expect(player.stops, 2);
    expect(coordinator.sleepDuration, isNull);
  });

  testWidgets('stale sleep completion cannot dismiss a newer tune', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final scheduleStarted = Completer<void>();
    final releaseSchedule = Completer<void>();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        if (!scheduleStarted.isCompleted) scheduleStarted.complete();
        await releaseSchedule.future;
        return _schedule(channel);
      },
    );
    final player = _BlockingStopPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.setSleepTimer(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 30));
    await player.stopStarted.future;

    final tune = coordinator.tune('channel-b');
    expect(coordinator.overlay, PlayerOverlay.osd);
    player.releaseStop.complete();
    await scheduleStarted.future;
    await tester.pump();

    expect(coordinator.overlay, PlayerOverlay.osd);
    expect(coordinator.tuning, isTrue);
    expect(coordinator.error, isNull);

    releaseSchedule.complete();
    expect(await tune, isTrue);
    expect(lineup.currentChannelId, 'channel-b');
    coordinator.closeOverlay();
    await coordinator.stop();
  });

  testWidgets('sleep completion does not notify after disposal', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingStopPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.setSleepTimer(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 30));
    await player.stopStarted.future;

    coordinator.dispose();
    player.releaseStop.complete();
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('sleep stop failure is reported and clears the timer', (
    tester,
  ) async {
    final lineup = _TestLineup()..diagnostics.enabled = true;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()..failStop = true;
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(player.close);
    addTearDown(coordinator.dispose);

    coordinator.setSleepTimer(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 30));
    await tester.pump();

    expect(coordinator.sleepDuration, isNull);
    expect(coordinator.overlay, isNot(PlayerOverlay.error));
    expect(coordinator.error, isNull);
    expect(
      coordinator.notice,
      'Playback could not be stopped when the sleep timer expired.',
    );
    expect(
      lineup.diagnostics.entries.single.message,
      'Playback request failed',
    );
    expect(lineup.diagnostics.entries.single.context, {'code': 'unexpected'});
    expect(
      '${lineup.diagnostics.entries.single.message}'
      '${lineup.diagnostics.entries.single.context}',
      isNot(contains('opaque-secret-sentinel')),
    );
    await tester.pump(const Duration(seconds: 6));
    expect(coordinator.notice, isNull);
  });

  test('an expired deadline stops before a resume command can play', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.setSleepTimer(Duration.zero);
    await coordinator.play();

    expect(player.plays, 0);
    expect(player.stops, 1);
    expect(coordinator.sleepDuration, isNull);
    expect(coordinator.status.state, PlayerState.stopped);
    expect(coordinator.status.message, 'Playback stopped by timer');
  });

  testWidgets(
    'handheld sleep stop error survives channel deletion without Retry',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        controlsHandheldPresentation: true,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      expect(await coordinator.tune('channel-b'), isTrue);
      player.failStop = true;
      coordinator.setSleepTimer(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(coordinator.handheldPlaybackAction, HandheldPlaybackAction.retry);

      lineup.replaceChannels([
        for (final channel in lineup.channels)
          if (channel.id != 'channel-b') channel,
      ]);
      expect(coordinator.error, 'Playback could not be stopped.');
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(coordinator.canRetry, isFalse);
      expect(coordinator.handheldPlaybackAction, isNull);
      player.failStop = false;
      expect(await coordinator.tune('channel-0'), isTrue);
      expect(coordinator.error, isNull);
    },
  );

  group('handheld last channel', () {
    late DateTime now;
    late _TestLineup lineup;
    late _EventPlayer player;
    late PlayerCoordinator coordinator;

    setUp(() {
      now = DateTime.now();
      lineup = _TestLineup(count: 3);
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      player = _EventPlayer();
      coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        clock: () => now,
        suspendInBackground: true,
        resumeOnInactive: true,
        controlsHandheldPresentation: true,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
    });

    test('uses distinct successful tunes, never restored selection', () async {
      expect(lineup.currentChannelId, 'channel-0');
      expect(await coordinator.tune('channel-b'), isTrue);
      expect(coordinator.lastChannel, isNull);
      expect(await coordinator.tune('channel-2'), isTrue);
      expect(coordinator.lastChannel?.id, 'channel-b');
      expect(await coordinator.tune('channel-2'), isTrue);
      expect(await coordinator.tune('missing'), isFalse);
      expect(coordinator.lastChannel?.id, 'channel-b');
      expect(await coordinator.tune(coordinator.lastChannel!.id), isTrue);
      expect(coordinator.lastChannel?.id, 'channel-2');
    });

    test('rollover and background return keep the previous channel', () async {
      expect(await coordinator.tune('channel-b'), isTrue);
      expect(await coordinator.tune('channel-2'), isTrue);
      now = coordinator.currentProgram!.scheduled.end;
      player.position = player.duration;
      player.emitStatus(
        PlayerState.ended,
        generation: player.loadGenerations.last,
      );
      await pumpEventQueue();
      expect(player.loads, hasLength(3));
      expect(coordinator.currentProgram?.scheduled.start, now);
      expect(coordinator.lastChannel?.id, 'channel-b');
      await coordinator.setApplicationForeground(false);
      await coordinator.setApplicationForeground(true);
      expect(player.loads, hasLength(4));
      expect(coordinator.lastChannel?.id, 'channel-b');
    });

    test(
      'a tune superseded during its final notification never enters history',
      () async {
        expect(await coordinator.tune('channel-b'), isTrue);
        Future<bool>? winner;
        void replace() {
          if (coordinator.tuning || lineup.currentChannelId != 'channel-0') {
            return;
          }
          coordinator.removeListener(replace);
          winner = coordinator.tune('channel-2');
        }

        coordinator.addListener(replace);
        expect(await coordinator.tune('channel-0'), isFalse);
        expect(await winner, isTrue);
        expect(coordinator.lastChannel?.id, 'channel-b');
      },
    );

    test(
      'keeps recipe edits, resolves live metadata and forgets deleted ids',
      () async {
        expect(await coordinator.tune('channel-b'), isTrue);
        expect(await coordinator.tune('channel-2'), isTrue);
        lineup.replaceChannels([
          for (final channel in lineup.channels)
            Channel.fromJson({
              ...channel.toJson(),
              if (channel.id == 'channel-2') 'shuffleSeed': 99,
              if (channel.id == 'channel-b') 'name': 'Renamed',
            }),
        ]);
        expect(coordinator.lastChannel?.name, 'Renamed');
        final channels = lineup.channels;
        lineup.replaceChannels([
          for (final channel in channels)
            if (channel.id != 'channel-b') channel,
        ]);
        lineup.replaceChannels(channels);
        expect(coordinator.lastChannel, isNull);
        expect(await coordinator.tune('channel-0'), isTrue);
        expect(coordinator.lastChannel?.id, 'channel-2');
      },
    );

    for (final reason in ['content change', 'blocked authorization']) {
      test('forgets both ids on $reason', () async {
        expect(await coordinator.tune('channel-b'), isTrue);
        expect(await coordinator.tune('channel-2'), isTrue);
        expect(coordinator.lastChannel?.id, 'channel-b');
        if (reason == 'content change') {
          lineup.changeContentScope();
        } else {
          player.failStop = true;
          expect(await coordinator.logout(), isFalse);
          player.failStop = false;
          await coordinator.retry();
        }
        expect(coordinator.lastChannel, isNull);
        expect(await coordinator.tune('channel-0'), isTrue);
        expect(coordinator.lastChannel, isNull);
      });
    }
  });

  test('removing the active channel stops playback', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final nativePlayer = _Player();
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    lineup.replaceChannels(
      lineup.channels.where((channel) => channel.id != 'channel-b').toList(),
    );
    await Future<void>.delayed(Duration.zero);

    expect(nativePlayer.stops, 1);
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test(
    'reorder and renumber preserve unchanged active playback scope',
    () async {
      final lineup = _TestLineup(count: 3);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 3);
      await Future<void>.delayed(Duration.zero);
      final nativePlayer = _Player();
      final coordinator = PlayerCoordinator(
        player: nativePlayer,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune('channel-b');
      coordinator.showMiniGuide();
      coordinator.setSleepTimer(const Duration(minutes: 30));
      await coordinator.toggleFullscreen();
      final loads = nativePlayer.loads.length;
      final seeks = nativePlayer.seeks.length;
      final overlay = coordinator.overlay;

      await lineup.reorderChannels(
        expectedLineup: lineup.channels,
        orderedChannelIds: const ['channel-2', 'channel-0', 'channel-b'],
      );
      await lineup.reorderChannels(
        expectedLineup: lineup.channels,
        orderedChannelIds: const ['channel-b', 'channel-2', 'channel-0'],
      );
      await Future<void>.delayed(Duration.zero);

      expect(nativePlayer.stops, 0);
      expect(nativePlayer.loads, hasLength(loads));
      expect(nativePlayer.seeks, hasLength(seeks));
      expect(nativePlayer.fullscreenValues, [true]);
      expect(coordinator.fullscreen, isTrue);
      expect(coordinator.sleepDuration, const Duration(minutes: 30));
      expect(coordinator.overlay, overlay);
      expect(coordinator.hasPlaybackIntent, isTrue);
    },
  );

  test('active programming replacement stops playback', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final nativePlayer = _Player();
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    final active = lineup.channels.singleWhere(
      (channel) => channel.id == 'channel-b',
    );
    lineup.replaceChannels([
      for (final channel in lineup.channels)
        if (channel.id == active.id)
          Channel.fromJson({...active.toJson(), 'shuffleSeed': 99})
        else
          channel,
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(nativePlayer.stops, 1);
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test('coordinated logout leaves playback stopped after controller failure and retry', () async {
    final lineup = _LogoutLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final nativePlayer = _Player();
    final coordinator = PlayerCoordinator(
      player: nativePlayer,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    expect(await coordinator.logout(), isFalse);
    expect(nativePlayer.stops, 1);
    expect(coordinator.hasPlaybackIntent, isFalse);
    expect(await coordinator.logout(), isTrue);
    expect(nativePlayer.stops, 2);
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test(
    'one overlay owner enforces track back-stack and direct number tune',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      guide.requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final coordinator = PlayerCoordinator(
        player: _Player()
          ..tracks = const [
            PlayerTrack(id: 1, type: PlayerTrackType.subtitle, selected: false),
          ],
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.showOsd();
      coordinator.showTracks(PlayerTrackType.subtitle);
      expect(coordinator.overlay, PlayerOverlay.subtitleTracks);
      coordinator.closeOverlay();
      expect(coordinator.overlay, PlayerOverlay.osd);

      coordinator.appendChannelDigit('9');
      expect(coordinator.overlay, PlayerOverlay.channelNumber);
      await coordinator.commitChannelNumber();
      expect(lineup.currentChannelId, 'channel-b');
    },
  );

  testWidgets(
    'Now Playing is persistent, exclusive, and opens tracks directly',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await tester.pump();
      final coordinator = PlayerCoordinator(
        player: _Player()
          ..tracks = const [
            PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
          ],
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.showNowPlaying();
      expect(coordinator.overlay, PlayerOverlay.nowPlaying);
      await tester.pump(const Duration(minutes: 1));
      expect(coordinator.overlay, PlayerOverlay.nowPlaying);

      coordinator.showTracks(PlayerTrackType.audio);
      expect(coordinator.overlay, PlayerOverlay.audioTracks);
      coordinator.closeOverlay();
      expect(coordinator.overlay, PlayerOverlay.osd);

      lineup.clearCurrentChannel();
      coordinator.showNowPlaying();
      expect(coordinator.overlay, PlayerOverlay.osd);
      coordinator.closeOverlay();
    },
  );

  test('successful Media Stop replaces Now Playing with the OSD', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune(lineup.currentChannelId!);
    coordinator.showNowPlaying();
    await coordinator.requestStop();

    expect(player.stops, 1);
    expect(coordinator.overlay, PlayerOverlay.osd);
  });

  test(
    'Media Stop completion does not replace a superseding overlay',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _BlockingStopPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(() {
        if (!player.releaseStop.isCompleted) player.releaseStop.complete();
      });
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune(lineup.currentChannelId!);
      coordinator.showNowPlaying();
      final stop = coordinator.requestStop();
      await player.stopStarted.future;

      coordinator.showFullGuide();
      player.releaseStop.complete();
      await stop;

      expect(coordinator.overlay, PlayerOverlay.fullGuide);
    },
  );

  test('native telemetry updates do not dismiss Now Playing', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune(lineup.currentChannelId!);
    coordinator.showNowPlaying();
    player.emitStatus(
      PlayerState.paused,
      generation: player.loadGenerations.single,
    );
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.status.state, PlayerState.paused);
    expect(coordinator.overlay, PlayerOverlay.nowPlaying);
  });

  testWidgets('failed Media Stop keeps the untimed safe error surface', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await tester.pump();
    final player = _EventPlayer()..failStop = true;
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(milliseconds: 10),
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune(lineup.currentChannelId!);
    coordinator.showNowPlaying();
    await coordinator.requestStop();

    expect(coordinator.overlay, PlayerOverlay.error);
    expect(
      coordinator.error,
      'Playback could not be stopped. Retry or choose another channel.',
    );
    await tester.pump(const Duration(minutes: 1));
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  test(
    'mini Guide opens on the playing channel without tuning while browsing',
    () async {
      final lineup = _TestLineup(count: 8);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _Player();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      expect(await coordinator.tune('channel-0'), isTrue);

      coordinator.showMiniGuide();

      expect(coordinator.miniGuideChannelId, 'channel-0');
      expect(coordinator.miniGuideChannels.map((channel) => channel.id), [
        'channel-6',
        'channel-7',
        'channel-0',
        'channel-b',
        'channel-2',
      ]);
      coordinator.moveMiniGuide(1);
      expect(coordinator.miniGuideChannelId, 'channel-b');
      expect(coordinator.currentChannel?.id, 'channel-0');
      expect(coordinator.watchingChannelId, 'channel-0');
      expect(lineup.currentChannelId, 'channel-0');
      expect(lineup.playbackRequests, 1);
      expect(player.loads, hasLength(1));

      coordinator.showMiniGuide();
      expect(coordinator.miniGuideChannelId, 'channel-0');
    },
  );

  test(
    'mini Guide opens on the failed Retry target without committing it',
    () async {
      final lineup = _TestLineup(count: 8);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _SecondLoadFailurePlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      expect(await coordinator.tune('channel-0'), isTrue);
      expect(await coordinator.tune('channel-b'), isFalse);
      expect(coordinator.currentChannel?.id, 'channel-b');

      coordinator.showMiniGuide();

      expect(coordinator.miniGuideChannelId, 'channel-b');
      expect(coordinator.miniGuideChannels.map((channel) => channel.id), [
        'channel-7',
        'channel-0',
        'channel-b',
        'channel-2',
        'channel-3',
      ]);
      coordinator.moveMiniGuide(3);
      expect(coordinator.miniGuideChannelId, 'channel-4');
      expect(coordinator.currentChannel?.id, 'channel-b');
      expect(coordinator.watchingChannelId, isNull);
      expect(lineup.currentChannelId, 'channel-0');
      expect(lineup.playbackRequests, 2);
      expect(player.loads, hasLength(2));

      await coordinator.retry();
      expect(lineup.currentChannelId, 'channel-b');
      expect(lineup.lastPlaybackItemId, 'program-1');
    },
  );

  testWidgets('mini Guide opens on a pending channel step preview', (
    tester,
  ) async {
    final lineup = _TestLineup(count: 8);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final initial = coordinator.tune('channel-0');
    await tester.pump();
    expect(await initial, isTrue);
    final step = coordinator.nextChannel();
    expect(coordinator.currentChannel?.id, 'channel-b');

    coordinator.showMiniGuide();

    expect(coordinator.miniGuideChannelId, 'channel-b');
    coordinator.moveMiniGuide(2);
    expect(coordinator.miniGuideChannelId, 'channel-3');
    expect(coordinator.currentChannel?.id, 'channel-b');
    expect(lineup.currentChannelId, 'channel-0');
    expect(lineup.playbackRequests, 1);
    expect(player.loads, hasLength(1));

    await tester.pump(const Duration(milliseconds: 250));
    await step;
    expect(lineup.currentChannelId, 'channel-b');
    expect(lineup.lastPlaybackItemId, 'program-1');
    expect(player.loads, hasLength(2));
    coordinator.dispose();
  });

  for (final empty in [false, true]) {
    test('mini Guide falls back without a current channel: empty=$empty', () {
      final lineup = _TestLineup()..clearCurrentChannel();
      if (empty) lineup.replaceChannels([]);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _Player();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.showMiniGuide();

      expect(coordinator.miniGuideChannelId, empty ? null : 'channel-0');
      expect(coordinator.miniGuideChannelIndex, empty ? -1 : 0);
      coordinator.moveMiniGuide(1);
      expect(coordinator.miniGuideChannelId, empty ? null : 'channel-b');
      expect(lineup.currentChannelId, isNull);
      expect(lineup.playbackRequests, 0);
      expect(player.loads, isEmpty);
    });
  }

  test(
    'mini Guide pages by logical identity without mounting all channels',
    () async {
      final lineup = _TestLineup(count: 1000);
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          loads++;
          return _schedule(channel);
        },
      );
      final coordinator = PlayerCoordinator(
        player: _Player(),
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.showMiniGuide();
      coordinator.moveMiniGuide(500);
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.miniGuideChannelId, 'channel-500');
      expect(loads, greaterThanOrEqualTo(5));
      expect(guide.cachedRowCount, lessThanOrEqualTo(14));
    },
  );

  test('mini Guide preserves lineup order when every channel fits', () {
    for (var count = 1; count <= 5; count++) {
      final lineup = _TestLineup(count: count);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final coordinator = PlayerCoordinator(
        player: _Player(),
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.moveMiniGuide(count - 1);

      expect(
        coordinator.miniGuideChannels.map((channel) => channel.id),
        lineup.channels.map((channel) => channel.id),
      );
    }
  });

  test('larger mini Guides wrap around the centered selection', () {
    final lineup = _TestLineup(count: 6);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    expect(coordinator.miniGuideChannels.map((channel) => channel.id), [
      'channel-4',
      'channel-5',
      'channel-0',
      'channel-b',
      'channel-2',
    ]);
  });

  testWidgets('OSD timeout resets and rejects stale timers', (tester) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(seconds: 4),
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.showOsd();
    await tester.pump(const Duration(seconds: 3));
    coordinator.showOsd();
    await tester.pump(const Duration(seconds: 2));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(seconds: 3));
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  testWidgets('steady playing events do not postpone the OSD timeout', (
    tester,
  ) async {
    for (final timeout in [
      const Duration(seconds: 4),
      const Duration(seconds: 2),
    ]) {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer()
        ..status = const PlayerStatus(
          state: PlayerState.loading,
          message: 'Loading',
        );
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        overlayTimeout: timeout,
      );

      player.emitStatus(PlayerState.loading);
      await tester.pump();
      player.emitStatus(PlayerState.playing);
      await tester.pump();
      coordinator.showOsd();

      final eventCount = timeout.inMilliseconds ~/ 250 - 1;
      for (var index = 0; index < eventCount; index++) {
        player.position = Duration(milliseconds: index * 250);
        player.emitStatus(PlayerState.playing);
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.pump(const Duration(milliseconds: 249));
      expect(coordinator.overlay, PlayerOverlay.osd);
      await tester.pump(const Duration(milliseconds: 1));
      expect(coordinator.overlay, PlayerOverlay.none);
      coordinator.dispose();
      await player.close();
      guide.dispose();
      lineup.dispose();
    }
  });

  testWidgets('loading to playing arms the OSD hide timer', (tester) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()
      ..status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Loading',
      );
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(seconds: 1),
    );
    addTearDown(player.close);
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    player.emitStatus(PlayerState.loading);
    await tester.pump();
    coordinator.showOsd();
    player.position = const Duration(seconds: 1);
    player.emitStatus(PlayerState.playing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(milliseconds: 1));
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  testWidgets('playing, paused, and playing transitions re-arm the OSD timer', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()
      ..status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Loading',
      );
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(seconds: 1),
    );
    addTearDown(player.close);
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    player.emitStatus(PlayerState.loading);
    await tester.pump();
    coordinator.showOsd();
    player.position = const Duration(seconds: 1);
    player.emitStatus(PlayerState.playing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    player.position = const Duration(seconds: 2);
    player.emitStatus(PlayerState.paused);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(coordinator.overlay, PlayerOverlay.osd);

    player.position = const Duration(seconds: 3);
    player.emitStatus(PlayerState.playing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(milliseconds: 1));
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  testWidgets('repeated paused events do not postpone the OSD timeout', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()
      ..status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Loading',
      );
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(seconds: 1),
    );
    addTearDown(player.close);
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    player.emitStatus(PlayerState.loading);
    await tester.pump();
    coordinator.showOsd();
    player.position = const Duration(seconds: 1);
    player.emitStatus(PlayerState.paused);
    await tester.pump();
    for (var index = 0; index < 4; index++) {
      player.position = Duration(seconds: index + 2);
      player.emitStatus(PlayerState.paused);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(milliseconds: 100));
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  testWidgets('repeated paused events do not replace persistent overlays', (
    tester,
  ) async {
    final cases = <(PlayerOverlay, void Function(PlayerCoordinator))>[
      (
        PlayerOverlay.audioTracks,
        (coordinator) {
          coordinator.showTracks(PlayerTrackType.audio);
        },
      ),
      (
        PlayerOverlay.subtitleTracks,
        (coordinator) {
          coordinator.showTracks(PlayerTrackType.subtitle);
        },
      ),
      (
        PlayerOverlay.miniGuide,
        (coordinator) {
          coordinator.showMiniGuide();
        },
      ),
      (
        PlayerOverlay.channelNumber,
        (coordinator) {
          coordinator.appendChannelDigit('9');
        },
      ),
    ];

    for (final (expected, open) in cases) {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer()
        ..status = const PlayerStatus(
          state: PlayerState.loading,
          message: 'Loading',
        )
        ..tracks = const [
          PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
        ];
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(seconds: 1),
      );

      player.emitStatus(PlayerState.loading);
      await tester.pump();
      player.position = const Duration(seconds: 1);
      player.emitStatus(PlayerState.paused);
      await tester.pump();
      open(coordinator);
      expect(coordinator.overlay, expected);

      player.position = const Duration(seconds: 2);
      player.emitStatus(PlayerState.paused);
      await tester.pump();
      expect(coordinator.overlay, expected);

      coordinator.dispose();
      await player.close();
      guide.dispose();
      lineup.dispose();
    }
  });

  testWidgets(
    'pointer activity re-arms the OSD while playing during repeated events',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer()
        ..status = const PlayerStatus(
          state: PlayerState.loading,
          message: 'Loading',
        );
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(seconds: 1),
      );
      addTearDown(player.close);
      addTearDown(coordinator.dispose);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);

      player.emitStatus(PlayerState.loading);
      await tester.pump();
      coordinator.showOsd();
      player.position = const Duration(seconds: 1);
      player.emitStatus(PlayerState.playing);
      await tester.pump();
      for (var index = 0; index < 3; index++) {
        player.position = Duration(seconds: index + 2);
        player.emitStatus(PlayerState.playing);
        await tester.pump(const Duration(milliseconds: 250));
        if (index == 1) coordinator.handlePointerActivity();
      }
      await tester.pump(const Duration(milliseconds: 749));
      expect(coordinator.overlay, PlayerOverlay.osd);
      await tester.pump(const Duration(milliseconds: 1));
      expect(coordinator.overlay, PlayerOverlay.none);
      coordinator.dispose();
    },
  );

  testWidgets(
    'pointer activity re-arms the OSD while paused during repeated events',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer()
        ..status = const PlayerStatus(
          state: PlayerState.loading,
          message: 'Loading',
        );
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(seconds: 1),
      );
      addTearDown(player.close);
      addTearDown(coordinator.dispose);
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);

      player.emitStatus(PlayerState.loading);
      await tester.pump();
      coordinator.showOsd();
      player.position = const Duration(seconds: 1);
      player.emitStatus(PlayerState.paused);
      await tester.pump();
      for (var index = 0; index < 3; index++) {
        player.position = Duration(seconds: index + 2);
        player.emitStatus(PlayerState.paused);
        await tester.pump(const Duration(milliseconds: 250));
        if (index == 1) coordinator.handlePointerActivity();
      }
      await tester.pump(const Duration(milliseconds: 749));
      expect(coordinator.overlay, PlayerOverlay.osd);
      await tester.pump(const Duration(milliseconds: 1));
      expect(coordinator.overlay, PlayerOverlay.none);
      coordinator.dispose();
    },
  );

  testWidgets('pointer activity ends OSD focus suspension', (tester) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()
      ..status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Loading',
      );
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(seconds: 1),
    );
    addTearDown(player.close);
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    player.emitStatus(PlayerState.loading);
    await tester.pump();
    coordinator.showOsd();
    player.position = const Duration(seconds: 1);
    player.emitStatus(PlayerState.paused);
    await tester.pump();
    final generation = coordinator.overlayPresentationGeneration;
    coordinator.overlayFocusChanged(PlayerOverlay.osd, generation, true);
    coordinator.handlePointerActivity();
    await tester.pump(const Duration(seconds: 3, milliseconds: 1));
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  testWidgets('cursor hides with the OSD after three seconds of idle playing', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()
      ..status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Loading',
      );
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    player.emitStatus(PlayerState.loading);
    await tester.pump();
    player.position = const Duration(seconds: 1);
    player.emitStatus(PlayerState.playing);
    await tester.pump();
    coordinator.handlePointerActivity();
    await tester.pump(const Duration(seconds: 3, milliseconds: 999));
    expect(coordinator.overlay, PlayerOverlay.osd);
    expect(coordinator.cursorVisible, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(coordinator.overlay, PlayerOverlay.none);
    expect(coordinator.cursorVisible, isFalse);

    coordinator.handlePointerActivity();
    expect(coordinator.cursorVisible, isTrue);
    coordinator.dispose();
  });

  testWidgets('cursor stays visible while paused', (tester) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer()
      ..status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Loading',
      );
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    player.emitStatus(PlayerState.loading);
    await tester.pump();
    player.position = const Duration(seconds: 1);
    player.emitStatus(PlayerState.paused);
    await tester.pump();
    coordinator.handlePointerActivity();
    await tester.pump(const Duration(seconds: 4));
    expect(coordinator.overlay, PlayerOverlay.none);
    expect(coordinator.cursorVisible, isTrue);
  });

  testWidgets('OSD focus suspends timeout while Mini Guide never times out', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
      overlayTimeout: const Duration(seconds: 4),
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.showOsd();
    final osdGeneration = coordinator.overlayPresentationGeneration;
    coordinator.overlayFocusChanged(PlayerOverlay.osd, osdGeneration, true);
    await tester.pump(const Duration(seconds: 5));
    expect(coordinator.overlay, PlayerOverlay.osd);

    coordinator.overlayFocusChanged(PlayerOverlay.osd, osdGeneration, false);
    await tester.pump(const Duration(milliseconds: 3999));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(milliseconds: 2));
    expect(coordinator.overlay, PlayerOverlay.none);

    coordinator.showMiniGuide();
    final guideGeneration = coordinator.overlayPresentationGeneration;
    coordinator.overlayFocusChanged(
      PlayerOverlay.miniGuide,
      guideGeneration,
      true,
    );
    await tester.pump(const Duration(seconds: 9));
    expect(coordinator.overlay, PlayerOverlay.miniGuide);

    coordinator.overlayFocusChanged(
      PlayerOverlay.miniGuide,
      guideGeneration,
      false,
    );
    await tester.pump(const Duration(minutes: 5));
    expect(coordinator.overlay, PlayerOverlay.miniGuide);
  });

  testWidgets(
    'stale overlay focus callbacks cannot affect a new presentation',
    (tester) async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final coordinator = PlayerCoordinator(
        player: _Player(),
        lineup: lineup,
        guide: guide,
        overlayTimeout: const Duration(seconds: 1),
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      coordinator.showOsd();
      final staleGeneration = coordinator.overlayPresentationGeneration;
      coordinator.overlayFocusChanged(PlayerOverlay.osd, staleGeneration, true);
      coordinator.showMiniGuide();
      final guideGeneration = coordinator.overlayPresentationGeneration;
      coordinator.overlayFocusChanged(
        PlayerOverlay.miniGuide,
        guideGeneration,
        true,
      );
      coordinator.overlayFocusChanged(
        PlayerOverlay.osd,
        staleGeneration,
        false,
      );
      await tester.pump(const Duration(seconds: 9));
      expect(coordinator.overlay, PlayerOverlay.miniGuide);

      coordinator.closeOverlay();
      coordinator.showOsd();
      final reopenedGeneration = coordinator.overlayPresentationGeneration;
      coordinator.overlayFocusChanged(
        PlayerOverlay.osd,
        reopenedGeneration,
        true,
      );
      coordinator.overlayFocusChanged(
        PlayerOverlay.osd,
        staleGeneration,
        false,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(coordinator.overlay, PlayerOverlay.osd);
    },
  );

  testWidgets('OSD timeout reads the persisted setting consumer', (
    tester,
  ) async {
    final lineup = _TestLineup();
    lineup.fixtureActor.publishSettings(
      lineup.settings.copyWith(osdAutoHideSeconds: 2),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    coordinator.showOsd();
    await tester.pump(const Duration(milliseconds: 1999));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(milliseconds: 2));
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  testWidgets('paused events use an updated OSD auto-hide setting', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    player.emitStatus(PlayerState.paused);
    await tester.pump();
    expect(coordinator.overlay, PlayerOverlay.osd);

    await tester.pump(const Duration(seconds: 1));
    lineup.setSettings(lineup.settings.copyWith(osdAutoHideSeconds: 2));
    await tester.pump(const Duration(milliseconds: 1999));
    expect(coordinator.overlay, PlayerOverlay.osd);
    await tester.pump(const Duration(milliseconds: 2));

    expect(coordinator.overlay, PlayerOverlay.none);
  });

  test(
    'stale generated native events are rejected at the Dart owner',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _EventPlayer();
      addTearDown(player.close);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.loadInitialMedia(Uri.parse('lineup-test://generation'));
      final generation = player.loadGenerations.single!;

      player.emitStatus(PlayerState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.status.state, PlayerState.playing);

      player.emitStatus(PlayerState.paused, generation: generation + 1);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.status.state, PlayerState.playing);

      player.emitStatus(PlayerState.paused, generation: generation);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.status.state, PlayerState.paused);
      expect(coordinator.overlay, PlayerOverlay.osd);
    },
  );

  for (final stopped in [false, true]) {
    for (final toggles in [1, 2]) {
      testWidgets(
        'deferred channel step honors $toggles toggles with stop completed=$stopped',
        (tester) async {
          final lineup = _TestLineup(count: 4);
          final guide = GuideController(
            lineup: lineup,
            loadSchedule: (channel) async => _schedule(channel),
          );
          final player = _BlockingStopEventPlayer();
          final coordinator = PlayerCoordinator(
            player: player,
            lineup: lineup,
            guide: guide,
          );
          addTearDown(player.close);
          addTearDown(lineup.dispose);
          addTearDown(guide.dispose);
          addTearDown(coordinator.dispose);
          await coordinator.tune('channel-0');
          unawaited(coordinator.nextChannel());
          final step = coordinator.nextChannel();
          if (stopped) {
            player.releaseStop.complete();
            await tester.pump();
            // Match the transport's cleared generation after stop completion.
            player.emitStatus(PlayerState.stopped);
          }
          expect(coordinator.tuning, isTrue);
          expect(player.loads, hasLength(1));
          for (var index = 0; index < toggles; index++) {
            await coordinator.togglePlayback();
          }
          if (!stopped) player.releaseStop.complete();
          await tester.pump(const Duration(milliseconds: 250));
          await step;
          expect(player.loadStartPaused, [false, toggles.isOdd]);
          // No current load existed for an unscoped native control to address.
          expect(player.plays, 0);
          expect(player.pauseCalls, 0);
          coordinator.dispose();
        },
      );
    }
  }

  testWidgets('superseding a deferred step owns its new pause intent', (
    tester,
  ) async {
    final lineup = _TestLineup(count: 4);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer(sync: true);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-0');
    await coordinator.pause();
    player.emitStatus(
      PlayerState.paused,
      generation: player.loadGenerations.last,
    );
    final first = coordinator.nextChannel();
    await coordinator.togglePlayback();
    final second = coordinator.nextChannel();
    await first;
    await coordinator.togglePlayback();
    expect(player.pauseCalls, 1);
    expect(player.plays, 0);
    await tester.pump(const Duration(milliseconds: 250));
    await second;
    expect(player.loads, hasLength(2));
    expect(player.loadStartPaused.last, isTrue);
    expect(lineup.currentChannelId, 'channel-2');
    coordinator.dispose();
  });

  testWidgets('observed pause wins while a ready tune waits for persistence', (
    tester,
  ) async {
    final lineup = _BlockingLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _EventPlayer(sync: true);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final tune = coordinator.tune('channel-b');
    await tester.pump();
    expect(lineup.persistenceStarted.isCompleted, isTrue);
    expect(coordinator.tuning, isTrue);
    player.emitStatus(
      PlayerState.paused,
      generation: player.loadGenerations.last,
    );
    await coordinator.togglePlayback();
    expect(player.plays, 1);
    expect(player.pauseCalls, 0);
    lineup.releasePersistence.complete();
    await tester.pump();
    expect(await tune, isTrue);
    coordinator.dispose();
  });

  testWidgets('sleep expiry cancels a deferred play intent before dispatch', (
    tester,
  ) async {
    var now = DateTime.now();
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      clock: () => now,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-0');
    coordinator.setSleepTimer(const Duration(minutes: 1));
    unawaited(coordinator.nextChannel());
    final step = coordinator.nextChannel();
    await tester.pump();
    await coordinator.pause();
    now = now.add(const Duration(minutes: 1));
    await coordinator.play();
    await tester.pump(const Duration(milliseconds: 250));
    await step;
    expect(player.loads, hasLength(1));
    expect(player.plays, 0);
    expect(player.pauseCalls, 0);
    expect(coordinator.tuning, isFalse);
    expect(coordinator.sleepRemaining, isNull);
    expect(coordinator.status.state, PlayerState.stopped);
    coordinator.dispose();
  });

  testWidgets('single channel steps dispatch before the quiet interval', (
    tester,
  ) async {
    final lineup = _TestLineup(count: 4);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final first = coordinator.nextChannel();
    await tester.pump();
    await first;
    expect(player.loads, hasLength(1));
    expect(lineup.currentChannelId, 'channel-b');
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      player.loads,
      hasLength(1),
      reason: 'A single step has no trailing load',
    );
    final nextBurst = coordinator.nextChannel();
    await tester.pump();
    await nextBurst;
    expect(player.loads, hasLength(2));
    expect(lineup.currentChannelId, 'channel-2');
    coordinator.dispose();
  });

  testWidgets('30 channel steps dispatch the leading and final targets only', (
    tester,
  ) async {
    final lineup = _TestLineup(count: 40);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _Player();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final steps = <Future<void>>[];
    final published = <String?>[];
    coordinator.addListener(
      () => published.add(coordinator.currentChannel?.id),
    );

    for (var press = 1; press <= 30; press++) {
      steps.add(coordinator.nextChannel());
      expect(coordinator.currentChannel?.id, lineup.channels[press].id);
      expect(published.last, lineup.channels[press].id);
      expect(lineup.currentChannelId, press == 1 ? 'channel-0' : 'channel-b');
      await tester.pump(const Duration(milliseconds: 150));
      expect(player.loads, hasLength(1));
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future.wait(steps);

    expect(player.loads, hasLength(2));
    expect(lineup.playbackRequests, 2);
    expect(lineup.lastPlaybackItemId, 'program-30');
    expect(lineup.currentChannelId, 'channel-30');
    expect(coordinator.currentChannel?.id, 'channel-30');
    coordinator.dispose();
  });

  testWidgets(
    'channel steps accumulate from a pending direct tune and reject its late load',
    (tester) async {
      final lineup = _TestLineup(count: 6);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _ControlledPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final first = coordinator.tune('channel-b');
      await tester.pump();
      expect(player.firstLoadStarted.isCompleted, isTrue);
      final up = coordinator.nextChannel();
      expect(coordinator.currentChannel?.id, 'channel-2');
      await tester.pump(const Duration(milliseconds: 150));
      final down = coordinator.previousChannel();
      expect(coordinator.currentChannel?.id, 'channel-b');
      final finalStep = coordinator.previousChannel();
      expect(coordinator.currentChannel?.id, 'channel-0');
      player.releaseFirstLoad.complete();
      await tester.pump();
      expect(await first, isFalse);
      expect(lineup.currentChannelId, 'channel-0');
      expect(player.loads, hasLength(1));
      await tester.pump(const Duration(milliseconds: 250));
      await Future.wait([up, down, finalStep]);

      expect(player.loads, hasLength(2));
      expect(lineup.lastPlaybackItemId, 'program-0');
      expect(lineup.currentChannelId, 'channel-0');
      expect(coordinator.error, isNull);
      coordinator.dispose();
    },
  );

  for (final replacement in ['tune', 'step', 'stop']) {
    testWidgets(
      'reentrant $replacement owns the deferred channel step lifecycle',
      (tester) async {
        final lineup = _TestLineup(count: 6);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = _Player();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);
        Future<void>? newer;
        var replaced = false;
        coordinator.addListener(() {
          if (replaced) return;
          replaced = true;
          newer = switch (replacement) {
            'tune' => coordinator.tune('channel-3'),
            'step' => coordinator.nextChannel(),
            _ => coordinator.stop(),
          };
        });

        final outer = coordinator.nextChannel();
        await tester.pump(const Duration(milliseconds: 250));
        await Future.wait([outer, newer!]);
        expect(player.loads, hasLength(replacement == 'stop' ? 0 : 1));
        if (replacement != 'stop') {
          expect(
            lineup.currentChannelId,
            replacement == 'tune' ? 'channel-3' : 'channel-2',
          );
        }
        coordinator.dispose();
      },
    );
  }

  for (final action in ['tune', 'stop', 'scope', 'sleep', 'dispose']) {
    testWidgets('$action cancels a channel step before its deferred load', (
      tester,
    ) async {
      final lineup = _TestLineup(count: 6);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _Player();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      unawaited(coordinator.nextChannel());
      final step = coordinator.nextChannel();
      expect(coordinator.currentChannel?.id, 'channel-2');
      switch (action) {
        case 'tune':
          unawaited(coordinator.tune('channel-3'));
        case 'stop':
          unawaited(coordinator.stop());
        case 'scope':
          lineup.changeContentScope();
        case 'sleep':
          coordinator.setSleepTimer(Duration.zero);
        case 'dispose':
          coordinator.dispose();
      }
      await tester.pump(const Duration(seconds: 1));
      await step;
      expect(player.loads, hasLength(action == 'tune' ? 1 : 0));
      if (action == 'tune') {
        expect(lineup.lastPlaybackItemId, 'program-3');
        expect(coordinator.currentChannel?.id, 'channel-3');
      }
      coordinator.dispose();
    });
  }

  test('superseded tune cannot seek or replace the winning request', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _ControlledPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final first = coordinator.tune('channel-0');
    await player.firstLoadStarted.future;
    final second = coordinator.tune('channel-b');
    player.releaseFirstLoad.complete();
    final results = await Future.wait([first, second]);

    expect(lineup.currentChannelId, 'channel-b');
    expect(player.loads, hasLength(2));
    expect(player.seeks, isEmpty);
    expect(player.loadStartPositions, hasLength(2));
    expect(results, [isFalse, isTrue]);
    await coordinator.stop();
    expect(player.stops, 2);
  });

  test(
    'load generation follows dispatch when an intermediate tune is skipped',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _ControlledPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final first = coordinator.tune('channel-0');
      await player.firstLoadStarted.future;
      final skipped = coordinator.tune('channel-b');
      final winning = coordinator.tune('channel-0');
      player.releaseFirstLoad.complete();
      await Future.wait([first, skipped, winning]);

      expect(player.loads, hasLength(2));
      expect(player.loadGenerations, hasLength(2));
      expect(player.loadGenerations.every((value) => value != null), isTrue);
      expect(
        player.loadGenerations.last!,
        greaterThan(player.loadGenerations.first!),
      );
    },
  );

  test('channel deleted during load retains orphaned playback', () async {
    final lineup = _TestLineup(useRealCurrentChannelMutation: true);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _ControlledPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final tune = coordinator.tune('channel-b');
    await player.firstLoadStarted.future;
    lineup.replaceChannels([
      for (final channel in lineup.channels)
        if (channel.id != 'channel-b') channel,
    ]);
    player.releaseFirstLoad.complete();

    expect(await tune, isFalse);
    expect(coordinator.tuning, isFalse);
    expect(coordinator.error, isNull);
    expect(coordinator.currentChannel?.id, 'channel-0');
    expect(coordinator.currentProgram?.channelId, 'channel-b');
    expect(coordinator.watchingChannelId, isNull);
    expect(coordinator.hasPlaybackIntent, isTrue);
    expect(player.stops, 0);
    await coordinator.stop();
    expect(player.stops, 1);
  });

  test('stop cancels a pending tune and clears its request', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _ControlledPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final tune = coordinator.tune('channel-b');
    await player.firstLoadStarted.future;
    final stop = coordinator.stop();
    player.releaseFirstLoad.complete();
    await Future.wait([tune, stop]);

    expect(lineup.currentChannelId, 'channel-0');
    expect(player.stops, 1);
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test('replacement tune preempts a never-settling load before dispatching its load', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _PreemptibleLoadPlayer(blockStop: true);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final first = coordinator.tune('channel-0');
    await player.loadStarted.future;
    final replacement = coordinator.tune('channel-b');
    await player.stopStarted.future;
    await Future<void>.delayed(Duration.zero);

    expect(player.loadSettled, isTrue);
    expect(player.loads, hasLength(1));
    expect(player.calls, ['load', 'stop']);

    player.releaseStop.complete();
    await Future.wait([first, replacement]);
    expect(player.calls, ['load', 'stop', 'load']);
    expect(lineup.currentChannelId, 'channel-b');
  });

  testWidgets('native stop timeout releases a replacement retry', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await tester.pump();
    final player = _PreemptibleLoadPlayer(blockStop: true);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(() {
      if (!player.releaseStop.isCompleted) player.releaseStop.complete();
    });
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final first = coordinator.tune('channel-0');
    await player.loadStarted.future;
    final replacement = coordinator.tune('channel-b');
    await player.stopStarted.future;

    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    await Future.wait([first, replacement]);

    expect(player.calls, ['load', 'stop']);
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.canRetry, isTrue);

    final retry = coordinator.retry();
    await tester.pump();
    expect(player.calls, ['load', 'stop', 'stop']);
    player.releaseStop.complete();
    await tester.pump();
    await retry;
    expect(player.calls, ['load', 'stop', 'stop', 'load']);
    expect(lineup.currentChannelId, 'channel-b');
    coordinator.closeOverlay();
    await tester.pump();
  });

  test('explicit Stop preempts a never-settling load immediately', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _PreemptibleLoadPlayer(blockStop: true);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final tune = coordinator.tune('channel-b');
    await player.loadStarted.future;
    final stop = coordinator.stop();
    await player.stopStarted.future;
    await Future<void>.delayed(Duration.zero);

    expect(player.loadSettled, isTrue);
    expect(player.stops, 1);
    player.releaseStop.complete();
    await Future.wait([tune, stop]);
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test('content-scope invalidation preempts a never-settling load', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _PreemptibleLoadPlayer(blockStop: true);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final tune = coordinator.tune('channel-b');
    await player.loadStarted.future;
    lineup.changeContentScope();
    await player.stopStarted.future;
    await Future<void>.delayed(Duration.zero);

    expect(player.loadSettled, isTrue);
    player.releaseStop.complete();
    final tuned = await tune;
    await Future<void>.delayed(Duration.zero);
    expect(player.stops, 1);
    expect(coordinator.hasPlaybackIntent, isFalse);
    expect(tuned, isFalse);
  });

  test(
    'logout preempts a pending load before controller failure or success',
    () async {
      final lineup = _LogoutLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _PreemptibleLoadPlayer(blockStop: true);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final tune = coordinator.tune('channel-b');
      await player.loadStarted.future;
      final failedLogout = coordinator.logout();
      await player.stopStarted.future;
      await Future<void>.delayed(Duration.zero);
      expect(lineup.logoutCalls, 0);
      expect(player.loadSettled, isTrue);
      player.releaseStop.complete();
      expect(await failedLogout, isFalse);
      expect(coordinator.hasPlaybackIntent, isFalse);
      expect(await coordinator.logout(), isTrue);
      await tune;
      expect(player.stops, 2);
    },
  );

  test(
    'rapid replacement Stop and scope invalidation coalesce preemption',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _PreemptibleLoadPlayer(blockStop: true);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final first = coordinator.tune('channel-0');
      await player.loadStarted.future;
      final replacement = coordinator.tune('channel-b');
      final stop = coordinator.stop();
      lineup.changeContentScope();
      await player.stopStarted.future;
      await Future<void>.delayed(Duration.zero);

      expect(player.stops, 1);
      expect(player.loads, hasLength(1));
      player.releaseStop.complete();
      await Future.wait([first, replacement, stop]);
      await Future<void>.delayed(Duration.zero);
      expect(player.stops, 1);
      expect(player.loads, hasLength(1));
    },
  );

  test('replacement failure stops superseded media before settling', () async {
    final lineup = _TestLineup(failSecondPlaybackRequest: true);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _BlockingEventPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final first = coordinator.tune('channel-0');
    await player.firstLoadStarted.future;
    final replacement = coordinator.tune('channel-b');
    player.releaseFirstLoad.complete();
    await Future.wait([first, replacement]);
    player.emitStatus(
      PlayerState.stopped,
      generation: player.loadGenerations.single,
    );
    await Future<void>.delayed(Duration.zero);

    expect(player.loads, hasLength(1));
    expect(player.stops, 1);
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.status.state, PlayerState.stopped);
    expect(coordinator.hasPlaybackIntent, isFalse);
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  test('generated stopped event settles coordinator playback state', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    expect(coordinator.hasPlaybackIntent, isTrue);

    await coordinator.stop();
    player.emitStatus(
      PlayerState.stopped,
      generation: player.loadGenerations.single,
    );
    await Future<void>.delayed(Duration.zero);

    expect(player.stops, 1);
    expect(coordinator.status.state, PlayerState.stopped);
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test('terminal player errors settle and failed stops propagate', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.emitError(generation: player.loadGenerations.single);
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.overlay, PlayerOverlay.error);

    await coordinator.tune('channel-0');
    player.failStop = true;
    await expectLater(coordinator.stop(), throwsStateError);
    expect(player.stops, 2);
  });

  testWidgets('obsolete stop failure cannot replace the sleep stop result', (
    tester,
  ) async {
    final lineup = _TestLineup();
    final guideRelease = Completer<void>();
    final guide = _BlockingEnsureGuide(lineup: lineup, release: guideRelease);
    final player = _EventPlayer()..failStop = true;
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final tune = coordinator.tune('channel-0');
    await tester.pump();
    final stopping = coordinator.requestStop();
    await tester.pump();
    expect(player.stops, 1);

    player.failStop = false;
    coordinator.setSleepTimer(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(player.stops, 2);

    guideRelease.complete();
    await tester.pump();
    await Future.wait([tune, stopping]);

    expect(coordinator.error, isNull);
    expect(coordinator.overlay, isNot(PlayerOverlay.error));
    expect(coordinator.canRetry, isFalse);
    expect(coordinator.status.message, 'Playback stopped by timer');

    await tester.pump(const Duration(seconds: 4));
  });

  test('recoverable player errors retain the retry action', () async {
    final lineup = _TestLineup();
    lineup.diagnostics.enabled = true;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      message: 'opaque-secret-sentinel',
      audioCodec: 'truehd',
      failureCode: 'http_error',
      httpStatus: 401,
      videoCodec: 'hevc',
      videoOutput: 'gpu-next',
      hardwareDecoder: 'd3d11va',
    );
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.canRetry, isTrue);
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.status.failureCode, 'http_error');
    expect(coordinator.status.httpStatus, 401);
    expect(lineup.diagnostics.entries.single.message, 'Native playback failed');
    expect(lineup.diagnostics.entries.single.context, {
      'failureCode': 'http_error',
      'httpStatus': 401,
      'videoCodec': 'hevc',
      'audioCodec': 'truehd',
      'videoOutput': 'gpu-next',
      'hardwareDecoder': 'd3d11va',
    });
    expect(
      '${lineup.diagnostics.entries.single.message}'
      '${lineup.diagnostics.entries.single.context}',
      isNot(contains('opaque-secret-sentinel')),
    );
  });

  test(
    'synchronous native authorization failure loads one replacement',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        replacementRecoverable: true,
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _SynchronousAuthorizationPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune('channel-b');

      expect(player.loads, hasLength(2));
      expect(player.loadPlexTokens, ['test-token-1', 'test-token-2']);
      expect(lineup.recoveryCalls, 1);
      expect(coordinator.error, isNull);

      await coordinator.stop();
      expect(player.stops, 1);
    },
  );

  test(
    'missing playback session preserves its category in the report',
    () async {
      final lineup = _TestLineup(useRealPlaybackRequest: true)
        ..diagnostics.enabled = true;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final coordinator = PlayerCoordinator(
        player: _Player(),
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      expect(await coordinator.tune('channel-b'), isFalse);
      expect(
        lineup.diagnostics.entries.single.context['code'],
        'playback-unavailable',
      );
      expect(
        _supportReport(lineup, coordinator),
        contains('code=playback-unavailable'),
      );
    },
  );

  test('synchronous authorization recovery failure is terminal', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      throwAuthorizationRecoverySynchronously: true,
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await pumpEventQueue(times: 5);

    expect(lineup.recoveryCalls, 1);
    expect(player.loads, hasLength(1));
    expect(player.stops, 1);
    expect(coordinator.canRetry, isTrue);
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.error, 'Playback could not start.');
  });

  for (final (category, cause) in [
    (null, 'Playback could not start.'),
    ('authorization-unavailable', 'Plex needs you to sign in again.'),
    ('server-unreachable', "Lineup can’t reach your Plex server."),
  ]) {
    test(
      'failed authorization recovery is terminal (category=$category)',
      () async {
        final lineup = _TestLineup(
          recoverAuthorization: true,
          failAuthorizationRecovery: true,
          authorizationRecoveryFailure: category == null
              ? null
              : PlexException(category, 'Synthetic recovery failure.'),
        )..diagnostics.enabled = true;
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        )..requestViewport(0, 2);
        await Future<void>.delayed(Duration.zero);
        final player = _EventPlayer();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
          suspendInBackground: category != null,
          resumeOnInactive: category != null,
        );
        addTearDown(player.close);
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);

        await coordinator.tune('channel-b');
        if (category != null) {
          coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
        }
        player.emitError(
          recoverable: true,
          generation: player.loadGenerations.single,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await pumpEventQueue(times: 5);

        expect(lineup.recoveryCalls, 1);
        expect(player.loads, hasLength(1));
        expect(player.stops, 1);
        expect(coordinator.canRetry, isTrue);
        expect(coordinator.overlay, PlayerOverlay.error);
        expect(coordinator.error, cause);
        if (category != null) {
          expect(
            _supportReport(lineup, coordinator),
            contains('code=$category'),
          );
          final requests = lineup.playbackRequests;
          coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
          await pumpEventQueue();
          coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
          await pumpEventQueue();
          expect(lineup.playbackRequests, requests);
          expect(player.loads, hasLength(1));
        }
      },
    );
  }

  test(
    'a second native authorization failure is terminal without a loop',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        replacementRecoverable: true,
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _SynchronousAuthorizationPlayer(failures: 2);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune('channel-b');

      expect(player.loads, hasLength(2));
      expect(lineup.recoveryCalls, 1);
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(coordinator.status.failureCode, 'http_error');
      expect(coordinator.status.httpStatus, 401);
    },
  );

  test('replacement retry ceiling survives newer tune dispatch', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      replacementRecoverable: true,
    );
    final nextGuideStarted = Completer<void>();
    final releaseNextGuide = Completer<void>();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        if (channel.id == 'channel-0') {
          nextGuideStarted.complete();
          await releaseNextGuide.future;
        }
        return _schedule(channel);
      },
    );
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await pumpEventQueue(times: 5);

    final winningTune = coordinator.tune('channel-0');
    await nextGuideStarted.future;
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.last,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await Future<void>.delayed(Duration.zero);
    expect(lineup.recoveryCalls, 1);
    expect(player.loads, hasLength(2));

    releaseNextGuide.complete();
    await winningTune;
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.error, isNull);
    await coordinator.stop();
  });

  test('pending recovery ceiling survives tune dispatch', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      replacementRecoverable: true,
      blockAuthorizationRecovery: true,
    );
    final nextGuideStarted = Completer<void>();
    final releaseNextGuide = Completer<void>();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        if (channel.id == 'channel-0') {
          nextGuideStarted.complete();
          await releaseNextGuide.future;
        }
        return _schedule(channel);
      },
    );
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    final rejectedGeneration = player.loadGenerations.single;
    player.emitError(
      recoverable: true,
      generation: rejectedGeneration,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await lineup.recoveryStarted.future;

    final winningTune = coordinator.tune('channel-0');
    await nextGuideStarted.future;
    player.emitError(
      recoverable: true,
      generation: rejectedGeneration,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await Future<void>.delayed(Duration.zero);
    expect(lineup.recoveryCalls, 1);

    releaseNextGuide.complete();
    await winningTune;
    lineup.finishRecovery.complete();
    await pumpEventQueue(times: 5);

    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.error, isNull);
    expect(lineup.recoveryCalls, 1);
    await coordinator.stop();
  });

  test(
    'failed pre-load replacement retires prior recovery ownership',
    () async {
      final lineup = _TestLineup(
        failSecondPlaybackRequest: true,
        recoverAuthorization: true,
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _EventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune('channel-0');
      await coordinator.tune('channel-b');
      player.emitError(
        recoverable: true,
        generation: player.loadGenerations.single,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await pumpEventQueue(times: 5);

      expect(player.loads, hasLength(1));
      expect(lineup.recoveryCalls, 0);
      await coordinator.stop();
      expect(player.stops, 2);
    },
  );

  test(
    'non-authorization native failure never invokes token recovery',
    () async {
      final lineup = _TestLineup(recoverAuthorization: true);
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _SynchronousAuthorizationPlayer(
        failureCode: 'decoder_error',
        httpStatus: null,
      );
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune('channel-b');

      expect(player.loads, hasLength(1));
      expect(lineup.recoveryCalls, 0);
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(coordinator.status.failureCode, 'decoder_error');
    },
  );

  test(
    'tune supersession owns and drains pending authorization recovery',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        blockAuthorizationRecovery: true,
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _SynchronousAuthorizationPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final staleTune = coordinator.tune('channel-b');
      await lineup.recoveryStarted.future;
      final winningTune = coordinator.tune('channel-0');
      lineup.finishRecovery.complete();
      await Future.wait([staleTune, winningTune]);

      expect(player.loadPlexTokens, ['test-token-1', 'test-token-1']);
      expect(lineup.recoveryCalls, 1);
      expect(lineup.currentChannelId, 'channel-0');
      expect(coordinator.error, isNull);

      await coordinator.stop();
    },
  );

  test('superseded active recovery cannot fail the winning tune', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      blockAuthorizationRecovery: true,
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _BlockingSecondLoadPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await lineup.recoveryStarted.future;
    final winningTune = coordinator.tune('channel-0');
    await player.secondLoadStarted.future;
    lineup.finishRecovery.complete();
    await pumpEventQueue(times: 5);
    player.releaseSecondLoad.complete();
    await winningTune;

    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.error, isNull);
    expect(coordinator.overlay, isNot(PlayerOverlay.error));
    await coordinator.stop();
  });

  test('load side effects roll back when load later fails', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _LoadFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final tuned = await coordinator.tune('channel-b');

    expect(player.loads, hasLength(1));
    expect(player.stops, 1);
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(tuned, isFalse);
  });

  test('initial media is loaded once and exposes failures', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _LoadFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final media = Uri.parse('lineup-test://initial');
    await coordinator.loadInitialMedia(media);
    await coordinator.loadInitialMedia(media);

    expect(player.loads, [media]);
    expect(coordinator.error, 'Playback could not start.');
    expect(coordinator.error, isNot(contains('load failed after dispatch')));
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  for (final terminal in [PlayerState.ended, PlayerState.stopped]) {
    test(
      'standalone initial media $terminal clears its native scope',
      () async {
        final lineup = _TestLineup();
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = _EventPlayer();
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(player.close);
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);

        await coordinator.loadInitialMedia(Uri.parse('lineup-test://initial'));
        expect(coordinator.watchingChannelId, isNull);
        final generation = player.loadGenerations.single;
        player.emitStatus(terminal, generation: generation);
        await Future<void>.delayed(Duration.zero);
        player.emitStatus(PlayerState.playing, generation: generation);
        await Future<void>.delayed(Duration.zero);

        expect(coordinator.status.state, terminal);
        expect(coordinator.overlay, PlayerOverlay.none);
      },
    );
  }

  test('sleep picker is a sub-state of the OSD presentation', () {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    coordinator.showOsd();
    final generation = coordinator.overlayPresentationGeneration;
    coordinator.showSleepTimer();
    expect(coordinator.overlay, PlayerOverlay.osd);
    expect(coordinator.sleepPickerOpen, isTrue);
    expect(coordinator.overlayPresentationGeneration, generation);

    coordinator.closeOverlay();
    expect(coordinator.overlay, PlayerOverlay.osd);
    expect(coordinator.sleepPickerOpen, isFalse);
    expect(coordinator.overlayPresentationGeneration, generation);
  });

  test('returnToPicture closes a sleep picker or track drawer', () {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(coordinator.dispose);
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);

    coordinator.showSleepTimer();
    expect(coordinator.sleepPickerOpen, isTrue);
    coordinator.returnToPicture();
    expect(coordinator.sleepPickerOpen, isFalse);
    expect(coordinator.overlay, PlayerOverlay.none);

    coordinator.showTracks(PlayerTrackType.subtitle);
    expect(coordinator.overlay, PlayerOverlay.subtitleTracks);
    coordinator.returnToPicture();
    expect(coordinator.overlay, PlayerOverlay.none);
  });

  test('a tune supersedes a pending initial media load', () async {
    final lineup = _TestLineup();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _ControlledPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    final initial = coordinator.loadInitialMedia(
      Uri.parse('lineup-test://initial'),
    );
    await player.firstLoadStarted.future;
    await coordinator.tune('channel-b');
    player.releaseFirstLoad.complete();
    await initial;

    expect(lineup.currentChannelId, 'channel-b');
    expect(coordinator.error, isNull);
  });

  test(
    'terminal error during initial load cannot settle tune as successful',
    () async {
      final lineup = _TestLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _BlockingEventPlayer();
      addTearDown(player.close);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final tune = coordinator.tune('channel-b');
      await player.firstLoadStarted.future;
      player.emitError(generation: player.loadGenerations.single);
      await Future<void>.delayed(Duration.zero);
      player.releaseFirstLoad.complete();
      final tuned = await tune;

      expect(lineup.currentChannelId, 'channel-0');
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(tuned, isFalse);
    },
  );

  test(
    'terminal error during persistence restores the previous channel',
    () async {
      final lineup = _BlockingLineup();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _EventPlayer();
      addTearDown(player.close);
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final tune = coordinator.tune('channel-b');
      await lineup.persistenceStarted.future;
      player.emitError(generation: player.loadGenerations.single);
      await Future<void>.delayed(Duration.zero);
      lineup.releasePersistence.complete();
      final tuned = await tune;

      expect(lineup.currentChannelId, 'channel-0');
      expect(coordinator.overlay, PlayerOverlay.error);
      expect(tuned, isFalse);
    },
  );

  for (final outcome in [
    'success',
    'failure',
    'rollback failure',
    'newer tune',
    'newer scope',
  ]) {
    test('authorization recovery during persistence: $outcome', () async {
      final recoveryFails =
          outcome == 'failure' || outcome == 'rollback failure';
      final lineup = _BlockingLineup(
        recoverAuthorization: true,
        failAuthorizationRecovery: recoveryFails,
        failRollback: outcome == 'rollback failure',
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _EventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final tune = coordinator.tune('channel-b');
      await lineup.persistenceStarted.future;
      player.emitError(
        recoverable: true,
        generation: player.loadGenerations.single,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await pumpEventQueue(times: 10);
      expect(lineup.recoveryCalls, 1);
      final tuningBeforeSaveRelease = coordinator.tuning;
      if (!recoveryFails) {
        expect(player.loadPlexTokens, ['test-token-1', 'test-token-2']);
      }
      Future<bool>? winner;
      if (outcome == 'newer tune') winner = coordinator.tune('channel-0');
      if (outcome == 'newer scope') lineup.changeContentScope();
      lineup.releasePersistence.complete();
      final tuned = await tune;
      if (winner != null) expect(await winner, isTrue);
      await pumpEventQueue(times: 5);

      expect(coordinator.tuning, isFalse);
      if (outcome == 'success') {
        expect(tuned, isTrue);
        expect(lineup.currentChannelId, 'channel-b');
        expect(coordinator.error, isNull);
        expect(player.stops, 0);
        // The recovered load remains the active playback lifetime.
        await coordinator.seekTo(const Duration(minutes: 5));
        expect(player.loadPlexTokens.last, 'test-token-2');
      } else if (recoveryFails) {
        expect(tuningBeforeSaveRelease, isFalse);
        expect(tuned, isFalse);
        expect(
          lineup.currentChannelId,
          outcome == 'rollback failure' ? 'channel-b' : 'channel-0',
        );
        expect(coordinator.error, isNotNull);
        expect(coordinator.overlay, PlayerOverlay.error);
        expect(player.stops, 1);
      } else {
        expect(tuned, isFalse);
        expect(coordinator.error, isNull);
        if (outcome == 'newer tune') {
          expect(lineup.currentChannelId, 'channel-0');
          expect(player.loadPlexTokens.last, 'test-token-1');
        } else {
          // A retired tune must not roll back the new content scope.
          expect(lineup.currentChannelId, 'channel-b');
        }
      }
    });
  }

  for (final outcome in [
    'refresh fails',
    'replacement fails',
    'latest target',
  ]) {
    test('same-part seek during persistence recovery: $outcome', () async {
      final store = _GatedSelectionStore(failSave: false)..blockSave = true;
      final lineup = _TestLineup(
        store: store,
        useRealCurrentChannelMutation: true,
        recoverAuthorization: true,
        blockAuthorizationRecovery: true,
      );
      final player = _BlockingSecondLoadPlayer();
      final f = _ContinuationFixture(lineupController: lineup, player: player);
      addTearDown(f.close);
      final reports = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reports.add;
      addTearDown(() => FlutterError.onError = previous);
      final c = f.coordinator;
      final notices = <String>[];
      c.addListener(() {
        if (c.notice case final message?) notices.add(message);
      });

      final tune = c.tune('channel-b');
      await store.persistenceStarted.future;
      player.emitError(
        recoverable: true,
        generation: player.loadGenerations.single,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await lineup.recoveryStarted.future;
      const latest = Duration(seconds: 45);
      final success = outcome == 'latest target';
      final failure = StateError('Synthetic recovery failure');
      final seeks = <Future<void>>[];
      var completed = 0;
      Future<void> seek(Duration target) async {
        await c.seekTo(target);
        completed++;
      }

      if (outcome != 'replacement fails') {
        seeks.add(seek(const Duration(seconds: 20)));
        await pumpEventQueue();
        expect(completed, 0);
      }
      if (outcome == 'refresh fails') {
        lineup.finishRecovery.completeError(failure);
      } else {
        lineup.finishRecovery.complete();
        await player.secondLoadStarted.future;
        seeks.add(seek(latest));
        await pumpEventQueue();
        expect(completed, 0);
        expect(player.seeks, isEmpty);
        if (success) {
          player.releaseSecondLoad.complete();
        } else {
          player.releaseSecondLoad.completeError(failure);
        }
      }
      await Future.wait(seeks);
      await pumpEventQueue();
      store.releasePersistence.complete();
      expect(await tune, success);
      expect(lineup.recoveryCalls, 1);
      expect(player.seeks, [if (success) latest]);
      expect(player.seekModes, [if (success) SeekMode.exact]);
      expect(reports, hasLength(success ? 0 : 1));
      if (!success) {
        expect(
          reports.single.context.toString(),
          'while recovering playback authorization',
        );
        expect(c.canRetry, isTrue);
      }
      expect(notices, isEmpty);
    });
  }

  testWidgets(
    'same-part seek during persistence recovery: Plex session fallback fails',
    (tester) async {
      final f = _SessionFixture(android: false, local: true);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await f.setUp();
      f.store.blockSave = true;
      final tune = f.coordinator.tune('two');
      await tester.pump();
      expect(f.store.persistenceStarted.isCompleted, isTrue);
      expect(f.player.kinds, [LoadKind.direct]);

      f.expectSession();
      f.player.beforeLoadResult = () =>
          throw StateError('Synthetic fallback failure');
      final reports = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reports.add;
      try {
        f.player.observe(
          Duration.zero,
          state: PlayerState.error,
          failureCode: 'audio_decode_error',
        );
        // Join the Direct Play recovery before it opens the session part.
        final seek = f.coordinator.seekTo(const Duration(seconds: 45));
        await f.waitForNativeLoads(tester, 2);
        await seek;
        f.store.releasePersistence.complete();
        await tester.pump();
        expect(await tune, isFalse);
      } finally {
        FlutterError.onError = previous;
      }
      expect(f.player.kinds, [LoadKind.direct, LoadKind.plexSession]);
      expect(f.starts.single['offset'], '45');
      expect(reports, hasLength(1));
      expect(
        reports.single.context.toString(),
        'while recovering a Plex session',
      );
      expect(f.coordinator.canRetry, isTrue);
      expect(f.coordinator.notice, isNull);
      await f.close(tester);
    },
  );

  for (final supersede in [false, true]) {
    test(
      'refreshed replacement failure after exact seek supersede=$supersede',
      () async {
        final player = _RejectReplacementSeek();
        final f = _ContinuationFixture(
          player: player,
          recoverAuthorization: true,
          parts: _parts(
            first: const Duration(minutes: 1),
            second: const Duration(minutes: 1),
          ),
        );
        addTearDown(f.close);
        f.lineup.diagnostics.enabled = true;
        final c = f.coordinator;
        expect(await c.tune('channel-0'), isTrue);
        player.emitError(
          recoverable: true,
          generation: player.generation,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await player.secondLoadStarted.future;
        final seek = c.seekTo(const Duration(seconds: 75));
        await player.exact.future;
        expect(player.loadPlexTokens.last, 'test-token-2');
        if (supersede) expect(await c.tune('channel-b'), isTrue);
        player.releaseSecondLoad.complete();
        player.reject.complete();
        await seek;
        await pumpEventQueue();
        final reports = f.lineup.diagnostics.entries.where(
          (e) => e.message == DiagnosticEvent.playbackRequestFailed.message,
        );
        expect(c.notice, isNull);
        expect(reports, hasLength(supersede ? 0 : 1));
        expect(c.canRetry, !supersede);
        if (supersede) {
          expect(c.error, isNull);
          expect(c.currentChannel?.id, 'channel-b');
        } else {
          expect(reports.single.context['operation'], isNull);
          expect(c.watchingProgram, isNull);
          expect(c.error, isNotNull);
          expect(await c.activateFromGuide('channel-0'), isTrue);
          expect(player.loads, hasLength(4));
        }
      },
    );
  }

  test('cross-part seek takes over a pending authorization refresh', () async {
    final player = _BlockingSecondLoadPlayer();
    final f = _ContinuationFixture(
      player: player,
      recoverAuthorization: true,
      parts: _parts(
        first: const Duration(minutes: 1),
        second: const Duration(minutes: 1),
      ),
    );
    addTearDown(f.close);
    final c = f.coordinator;
    expect(await c.tune('channel-0'), isTrue);
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await player.secondLoadStarted.future;
    final seek = c.seekTo(const Duration(seconds: 75));
    player.releaseSecondLoad.complete();
    await seek;
    player.emitStatus(
      PlayerState.playing,
      generation: player.loadGenerations.last,
    );
    await pumpEventQueue();
    expect(player.seeks.last, const Duration(seconds: 15));
    expect(player.loadPlexTokens.last, 'test-token-2');
    expect(c.error, isNull);
    expect(await c.activateFromGuide('channel-0'), isTrue);
    expect(player.loads, hasLength(3));
  });

  group('chained active recovery', () {
    Future<_SessionFixture> start(WidgetTester tester) async {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final f = _SessionFixture(
        android: false,
        local: true,
        suspendInBackground: true,
      );
      await f.setUp();
      expect(await f.tune(tester), isTrue);
      expect(f.player.kinds, [LoadKind.direct]);
      return f;
    }

    // Reject the refreshed Direct Play load before its readiness settles.
    void triggerFallback(_SessionFixture f, {VoidCallback? onDecodeError}) {
      f.player.beforeLoadResult = () {
        f.player.beforeLoadResult = null;
        f.player.observe(
          Duration.zero,
          state: PlayerState.error,
          failureCode: 'audio_decode_error',
        );
        onDecodeError?.call();
      };
      f.player.observe(
        Duration.zero,
        state: PlayerState.error,
        failureCode: 'http_error',
        httpStatus: 401,
      );
    }

    Iterable<Object?> failures(_SessionFixture f) => f
        .lineup
        .diagnostics
        .entries
        .where(
          (entry) =>
              entry.message == DiagnosticEvent.playbackRequestFailed.message,
        )
        .map((entry) => entry.context['code']);

    for (final withSeek in [false, true]) {
      testWidgets('fallback rejection (waiting seek=$withSeek)', (
        tester,
      ) async {
        final f = await start(tester);
        f.expected.add('decision');
        f.decisionCode = 2002;
        final gate = f.holdDecision = Completer<void>();
        var seekCompleted = false;
        Future<void>? seek;
        triggerFallback(
          f,
          onDecodeError: () {
            if (withSeek) {
              seek = f.coordinator
                  .seekTo(const Duration(seconds: 45))
                  .whenComplete(() {
                    seekCompleted = true;
                  });
            }
          },
        );
        await tester.pump();
        expect(f.player.kinds, [LoadKind.direct, LoadKind.direct]);
        expect(f.decisions.single['directPlay'], '0');
        expect(seek != null, withSeek);
        expect(seekCompleted, isFalse);
        gate.complete();
        await tester.pump();
        await seek;
        expect(seekCompleted, withSeek);
        expect(failures(f), ['session-capacity']);
        expect(f.coordinator.notice, isNull);
        expect(f.coordinator.overlay, PlayerOverlay.error);
        f.expectFailure(PlaybackFailureCause.sessionCapacity);
        await f.close(tester);
      });
    }

    testWidgets(
      'unexpected fallback failure reports once through the outer recovery',
      (tester) async {
        final f = await start(tester);
        f.expectSession();
        final reports = <FlutterErrorDetails>[];
        final previous = FlutterError.onError;
        FlutterError.onError = reports.add;
        try {
          triggerFallback(
            f,
            onDecodeError: () {
              f.player.beforeLoadResult = () =>
                  throw StateError('Synthetic session failure');
            },
          );
          await f.waitForNativeLoads(tester, 3);
          await tester.pump();
        } finally {
          FlutterError.onError = previous;
        }
        expect(reports, hasLength(1));
        expect(
          reports.single.context.toString(),
          'while recovering playback authorization',
        );
        expect(failures(f), ['unexpected']);
        expect(f.coordinator.notice, isNull);
        expect(f.coordinator.canRetry, isTrue);
        await f.close(tester);
      },
    );

    testWidgets(
      'debounced session seek takes over a pending authorization refresh',
      (tester) async {
        final f = await start(tester);
        f.expectSession();
        f.expectSession();
        f.player.autoDesktopClock = false;
        triggerFallback(f);
        await f.waitForNativeLoads(tester, 3);
        expect(f.player.kinds.last, LoadKind.plexSession);
        final seek = f.coordinator.seekTo(const Duration(seconds: 45));
        f.player.autoDesktopClock = true;
        await tester.pump(const Duration(milliseconds: 399));
        expect(f.player.loads, hasLength(3));
        await tester.pump(const Duration(milliseconds: 1));
        await f.waitForNativeLoads(tester, 4);
        await seek;
        expect(f.starts.last['offset'], '45');
        f.player.observe(const Duration(seconds: 10), demuxerStartTime: 0);
        expect(f.coordinator.error, isNull);
        final activation = f.coordinator.activateFromGuide('one');
        await tester.pump();
        expect(await activation, isTrue);
        expect(f.player.loads, hasLength(4));
        await f.close(tester);
      },
    );

    for (final supersede in [false, true]) {
      testWidgets(
        'refreshed replacement failure in session supersede=$supersede',
        (tester) async {
          final f = await start(tester);
          final c = f.coordinator;
          f.expectSession();
          f.player.autoDesktopClock = false;
          triggerFallback(f);
          await f.waitForNativeLoads(tester, 3);
          f.expectSession();
          Future<bool>? newer;
          f.player.beforeLoadResult = () {
            f.player.beforeLoadResult = null;
            if (supersede) newer = c.tune('two');
            throw const PlayerUnavailable('Rejected session replacement');
          };
          final seek = c.seekTo(const Duration(seconds: 45));
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
          await seek;
          await tester.pump();
          expect(f.starts.last['offset'], '45');
          expect(c.notice, isNull);
          expect(failures(f), hasLength(supersede ? 0 : 1));
          expect(c.canRetry, !supersede);
          if (supersede) {
            expect(await newer, isTrue);
            expect(c.currentChannel?.id, 'two');
            expect(c.error, isNull);
          } else {
            expect(c.watchingProgram, isNull);
            expect(c.error, isNotNull);
            final activation = c.activateFromGuide('one');
            await tester.pump();
            expect(await activation, isTrue);
            expect(f.player.loads, hasLength(5));
          }
          await f.close(tester);
        },
      );
    }

    testWidgets('successful fallback updates the active request', (
      tester,
    ) async {
      final f = await start(tester);
      f.expectSession();
      triggerFallback(f);
      await f.waitForNativeLoads(tester, 3);
      await tester.pump();
      expect(f.player.kinds.last, LoadKind.plexSession);
      expect(f.player.plays, 1);
      expect(f.coordinator.notice, isNull);
      f.player.observe(const Duration(seconds: 10), demuxerStartTime: 0);
      expect(f.coordinator.watchingChannelId, 'one');
      expect(f.coordinator.error, isNull);
      expect(failures(f), isEmpty);
      // Guide reuse requires a settled recovery and matching active request.
      final activation = f.coordinator.activateFromGuide('one');
      await tester.pump();
      expect(await activation, isTrue);
      expect(f.player.loads, hasLength(3));
      await f.close(tester);
    });

    testWidgets('a pending fallback session can itself need a restart', (
      tester,
    ) async {
      final f = await start(tester);
      f.expectSession();
      f.expected.add('decision');
      triggerFallback(
        f,
        onDecodeError: () {
          f.player.beforeLoadResult = () {
            f.player.beforeLoadResult = null;
            f.decisionCode = 2001;
            f.player.observe(
              Duration.zero,
              state: PlayerState.error,
              failureCode: 'source_open_error',
            );
          };
        },
      );
      await f.waitForNativeLoads(tester, 3);
      await tester.pump();
      expect(f.player.kinds.last, LoadKind.plexSession);
      expect(f.stops, f.startIds);
      expect(f.decisions, hasLength(2));
      expect(failures(f), ['session-bandwidth']);
      expect(f.coordinator.notice, isNull);
      f.expectFailure(PlaybackFailureCause.sessionBandwidth);
      await f.close(tester);
    });

    testWidgets(
      'an unrelated recovery in the same tune supersedes a pending fallback',
      (tester) async {
        final f = await start(tester);
        f.expected.add('decision');
        final gate = f.holdDecision = Completer<void>();
        f.decisionCode = 2002;
        f.player.observe(
          Duration.zero,
          state: PlayerState.error,
          failureCode: 'audio_decode_error',
        );
        await tester.pump();
        expect(f.decisions, hasLength(1));

        // The viewer opens a new direct load, then that load needs its own refresh.
        final seek = f.coordinator.seekTo(const Duration(seconds: 45));
        await tester.pump(const Duration(milliseconds: 400));
        await seek;
        expect(f.player.kinds, [LoadKind.direct, LoadKind.direct]);
        f.player.observe(
          Duration.zero,
          state: PlayerState.error,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await f.waitForNativeLoads(tester, 3);
        gate.complete();
        await tester.pump();
        f.player.observe(const Duration(seconds: 45));
        expect(f.coordinator.watchingChannelId, 'one');
        expect(failures(f), isEmpty);
        expect(f.coordinator.error, isNull);
        expect(f.coordinator.notice, isNull);
        await f.close(tester);
      },
    );

    for (final action in ['tune', 'Stop', 'logout', 'background']) {
      testWidgets('late fallback rejection after $action is silent', (
        tester,
      ) async {
        final f = await start(tester);
        f.expected.add('decision');
        final gate = f.holdDecision = Completer<void>();
        f.decisionCode = 2002;
        triggerFallback(f);
        await tester.pump();
        expect(f.decisions, hasLength(1));
        final c = f.coordinator;
        final retire = switch (action) {
          'tune' => c.tune('two'),
          'Stop' => c.stop(),
          'logout' => c.logout(),
          _ => c.setApplicationForeground(false),
        };
        await tester.pump();
        gate.complete();
        await tester.pump();
        await retire;
        expect(failures(f), isEmpty);
        expect(c.notice, isNull);
        expect(c.failureCause, isNull);
        expect(c.canRetry, isFalse);
        if (action == 'tune') {
          expect(f.lineup.currentChannelId, 'two');
        } else {
          expect(c.hasPlaybackIntent, isFalse);
        }
        await f.close(tester);
      });
    }
  });

  for (final elapsed in [0, 2, 3, 119]) {
    test(
      'schedule join mode at $elapsed seconds preserves the two-second skip',
      () async {
        final f = _ContinuationFixture();
        addTearDown(f.close);
        f.now = f.now.add(Duration(seconds: elapsed));
        expect(await f.coordinator.tune('channel-b'), isTrue);
        expect(f.player.loadStartPositions, [
          elapsed <= 2 ? null : Duration(seconds: elapsed),
        ]);
        expect(f.player.seeks, isEmpty);
      },
    );
  }

  test(
    'native initial target ownership survives readiness position updates',
    () async {
      final player = _BlockingEventPlayer();
      final f = _ContinuationFixture(player: player);
      addTearDown(f.close);
      f.now = f.now.add(const Duration(seconds: 30));
      final tune = f.coordinator.tune('channel-b');
      await player.firstLoadStarted.future;
      player.position = const Duration(seconds: 28);
      player.emitStatus(
        PlayerState.playing,
        generation: player.loadGenerations.single,
      );
      await pumpEventQueue(times: 2);
      player.releaseFirstLoad.complete();
      expect(await tune, isTrue);
      expect(player.loadStartPositions, [const Duration(seconds: 30)]);
      expect(player.seeks, isEmpty);
      expect(f.coordinator.position, const Duration(seconds: 28));
    },
  );

  for (final elapsed in [60, 119]) {
    test(
      'initial join at part boundary/near end $elapsed preserves successor rollover',
      () async {
        final f = _ContinuationFixture(
          parts: _parts(
            first: const Duration(seconds: 60),
            second: const Duration(seconds: 60),
          ),
        );
        addTearDown(f.close);
        f.now = f.now.add(Duration(seconds: elapsed));
        expect(await f.coordinator.tune('channel-b'), isTrue);
        final original = f.coordinator.currentProgram!;
        expect(f.player.loads.single.path, '/part-2.mkv');
        expect(f.player.loadStartPositions, [Duration(seconds: elapsed - 60)]);
        expect(f.player.seeks, isEmpty);
        f.now = original.scheduled.end;
        f.endNaturally();
        await pumpEventQueue(times: 8);
        expect(f.coordinator.currentProgram!.id, isNot(original.id));
        expect(f.player.loads.last.path, '/part-1.mkv');
        expect(f.player.loadStartPositions.last, isNull);
        expect(f.coordinator.error, isNull);
      },
    );
  }

  for (final explicitSeekCompleted in [false, true]) {
    test(
      'ordinary recovery joins use keyframes after completed explicit seek=$explicitSeekCompleted',
      () async {
        final f = _ContinuationFixture(recoverAuthorization: true);
        addTearDown(f.close);
        f.now = f.now.add(const Duration(seconds: 30));
        expect(await f.coordinator.tune('channel-b'), isTrue);
        if (explicitSeekCompleted) {
          await f.coordinator.seekTo(const Duration(seconds: 20));
          expect(f.player.seekModes.last, SeekMode.exact);
        }
        f.player.emitError(
          recoverable: true,
          generation: f.player.loadGenerations.last,
          failureCode: 'http_error',
          httpStatus: 401,
        );
        await pumpEventQueue(times: 10);
        expect(f.player.loads, hasLength(2));
        expect(
          f.player.loadStartPositions.last,
          Duration(seconds: explicitSeekCompleted ? 20 : 30),
        );
        expect(
          f.player.seekModes,
          explicitSeekCompleted ? [SeekMode.exact] : isEmpty,
        );
        expect(f.coordinator.error, isNull);
      },
    );
  }

  for (final recover in [false, true]) {
    for (final seconds in [0, 20, 30]) {
      test(
        'explicit seek overrides pending join and its recovery exactly (recover=$recover, target=$seconds)',
        () async {
          final player = _BlockingEventPlayer();
          final f = _ContinuationFixture(
            player: player,
            recoverAuthorization: recover,
          );
          addTearDown(f.close);
          f.now = f.now.add(const Duration(seconds: 30));
          final tune = f.coordinator.tune('channel-b');
          await player.firstLoadStarted.future;
          expect(player.seeks, isEmpty);
          expect(player.loadStartPositions, [const Duration(seconds: 30)]);
          final seek = f.coordinator.seekTo(Duration(seconds: seconds));
          if (recover) {
            player.emitError(
              recoverable: true,
              generation: player.loadGenerations.last,
              failureCode: 'http_error',
              httpStatus: 401,
            );
            await pumpEventQueue(times: 10);
          }
          player.releaseFirstLoad.complete();
          expect(await tune, isTrue);
          await seek;
          expect(player.seeks, [Duration(seconds: seconds)]);
          if (recover) expect(player.loadStartPositions.last, isNull);
          expect(player.seekModes, [SeekMode.exact]);
          expect(player.loads, hasLength(recover ? 2 : 1));
          expect(f.coordinator.error, isNull);
        },
      );
    }
  }

  test('an older completed seek cannot change recovery mode of the latest pending seek', () async {
    final player = _OrderedSeekPlayer();
    final f = _ContinuationFixture(player: player, recoverAuthorization: true);
    addTearDown(f.close);
    await f.coordinator.tune('channel-b');
    final first = f.coordinator.seekTo(const Duration(seconds: 10));
    await player.started[0].future;
    final latest = f.coordinator.seekTo(const Duration(seconds: 20));
    await player.started[1].future;
    player.released[0].complete();
    await first;
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.last,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await pumpEventQueue(times: 10);
    expect(player.loads, hasLength(2));
    expect(player.seeks, [
      const Duration(seconds: 10),
      const Duration(seconds: 20),
      const Duration(seconds: 20),
    ]);
    expect(player.seekModes, [SeekMode.exact, SeekMode.exact, SeekMode.exact]);
    player.released[1].complete();
    await latest;
    expect(f.coordinator.error, isNull);
  });

  test('known schedule elapsed starts directly in the matching part', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(first: const Duration(minutes: 30)),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');

    expect(player.loads.single.path, '/part-2.mkv');
    expect(
      player.loadStartPositions.single,
      allOf(
        greaterThanOrEqualTo(const Duration(minutes: 29)),
        lessThanOrEqualTo(const Duration(minutes: 31)),
      ),
    );
  });

  test('initial known part target survives authorization recovery', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      playbackParts: _parts(first: const Duration(minutes: 30)),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _AsyncInitialAuthorizationPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');

    expect(player.loads.map((uri) => uri.path), ['/part-2.mkv', '/part-2.mkv']);
    expect(player.loadPlexTokens, ['test-token-1', 'test-token-2']);
    expect(player.seeks, isEmpty);
    expect(
      player.loadStartPositions.where(
        (value) =>
            value != null &&
            value >= const Duration(minutes: 29) &&
            value <= const Duration(minutes: 31),
      ),
      hasLength(2),
    );
    await coordinator.stop();
    expect(player.stops, 1);
  });

  test(
    'authorization during initial load settles the replacement tune',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        playbackParts: _parts(first: const Duration(minutes: 30)),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _BlockingEventPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      final tune = coordinator.tune('channel-b');
      await player.firstLoadStarted.future;
      final target = player.loadStartPositions.single;
      player.emitError(
        recoverable: true,
        generation: player.loadGenerations.single,
        failureCode: 'http_error',
        httpStatus: 401,
      );
      await pumpEventQueue(times: 5);
      expect(player.loads.map((uri) => uri.path), [
        '/part-2.mkv',
        '/part-2.mkv',
      ]);
      expect(player.loadPlexTokens, ['test-token-1', 'test-token-2']);
      expect(coordinator.tuning, isTrue);
      player.releaseFirstLoad.complete();

      expect(await tune, isTrue);
      expect(player.loadStartPositions, [target, target]);
      expect(player.seeks, isEmpty);
      expect(player.seekModes, isEmpty);
      expect(lineup.currentChannelId, 'channel-b');
      expect(coordinator.error, isNull);
      expect(lineup.recoveryCalls, 1);
    },
  );

  test(
    'the tune alone reports an initial failure with a pending same-part seek',
    () async {
      final player = _BlockingEventPlayer();
      final f = _ContinuationFixture(
        player: player,
        parts: _parts(
          first: const Duration(seconds: 60),
          second: const Duration(seconds: 60),
        ),
      );
      addTearDown(f.close);
      final reports = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reports.add;
      addTearDown(() => FlutterError.onError = previous);
      final tune = f.coordinator.tune('channel-b');
      await player.firstLoadStarted.future;
      final seek = f.coordinator.seekTo(const Duration(seconds: 20));
      player.releaseFirstLoad.completeError(StateError('initial load failed'));
      await seek;
      expect(await tune, isFalse);
      expect(player.loads, hasLength(1));
      expect(reports, hasLength(1));
      expect(
        reports.single.context.toString(),
        contains('while tuning a channel'),
      );
      expect(f.coordinator.notice, isNull);
      expect(f.coordinator.canRetry, isTrue);
    },
  );

  for (final secondSeek in [false, true]) {
    test(
      'the tune alone reports an adopted direct seek failure (secondSeek=$secondSeek)',
      () async {
        final player = _FailedAdoptedSeekPlayer();
        final f = _ContinuationFixture(
          player: player,
          parts: _parts(
            first: const Duration(seconds: 60),
            second: const Duration(seconds: 60),
          ),
        );
        addTearDown(f.close);
        final reports = <FlutterErrorDetails>[];
        final previous = FlutterError.onError;
        FlutterError.onError = reports.add;
        addTearDown(() => FlutterError.onError = previous);
        final tune = f.coordinator.tune('channel-b');
        await player.firstLoadStarted.future;
        final first = f.coordinator.seekTo(const Duration(seconds: 90));
        if (secondSeek) {
          await f.coordinator.seekTo(const Duration(seconds: 100));
        }
        await first;
        expect(await tune, isFalse);
        player.releaseFirstLoad.complete();
        await pumpEventQueue();
        expect(player.loads.last.path, '/part-2.mkv');
        expect(reports, hasLength(1));
        expect(
          reports.single.context.toString(),
          contains('while tuning a channel'),
        );
        expect(f.coordinator.notice, isNull);
        expect(f.coordinator.canRetry, isTrue);
      },
    );
  }

  test('explicit cross-part seek wins before any initial status', () async {
    final player = _BlockingEventPlayer();
    final f = _ContinuationFixture(
      player: player,
      parts: _parts(
        first: const Duration(seconds: 60),
        second: const Duration(seconds: 60),
      ),
    );
    addTearDown(f.close);
    f.now = f.now.add(const Duration(seconds: 30));
    bool? settled;
    final tune = f.coordinator
        .tune('channel-b')
        .then((result) => settled = result);
    await player.firstLoadStarted.future;
    await f.coordinator.seekTo(const Duration(seconds: 90));
    await pumpEventQueue();
    final beforeObsoleteLoadReturns = settled;
    player.releaseFirstLoad.complete();
    expect(await tune, isTrue);
    expect(beforeObsoleteLoadReturns, isTrue);
    await pumpEventQueue();
    expect(player.loads.last.path, '/part-2.mkv');
    expect(player.seeks, [const Duration(seconds: 30)]);
    expect(player.seekModes.single, SeekMode.exact);
    expect(player.stops, 0);
    expect(f.coordinator.error, isNull);
    expect(f.coordinator.currentProgram!.scheduled.item.id, 'short-0');
  });

  test('known cross-part seek loads a fresh native generation', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    await coordinator.seekTo(const Duration(hours: 2, minutes: 5));

    expect(player.loads.map((uri) => uri.path), ['/part-1.mkv', '/part-2.mkv']);
    expect(player.seeks.last, const Duration(minutes: 5));
    expect(player.seekModes.last, SeekMode.exact);
    expect(
      player.loadGenerations.last!,
      greaterThan(player.loadGenerations.first!),
    );
  });

  test(
    'unrelated controls do not supersede a pending cross-part seek',
    () async {
      final lineup = _TestLineup(
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _BlockingSecondLoadPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');

      final seek = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
      await player.secondLoadStarted.future;
      final pause = coordinator.pause();
      player.releaseSecondLoad.complete();
      await Future.wait([seek, pause]);

      expect(player.seeks.last, const Duration(minutes: 5));
      expect(player.seekModes.last, SeekMode.exact);
      expect(coordinator.error, isNull);
    },
  );

  test('known cross-part target survives authorization recovery', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _PartAuthorizationFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    await coordinator.seekTo(const Duration(hours: 2, minutes: 5));

    expect(player.loads.map((uri) => uri.path), [
      '/part-1.mkv',
      '/part-2.mkv',
      '/part-2.mkv',
    ]);
    expect(player.loadPlexTokens, [
      'test-token-1',
      'test-token-1',
      'test-token-2',
    ]);
    expect(
      player.seeks.where((value) => value == const Duration(minutes: 5)),
      hasLength(1),
    );
    await coordinator.stop();
  });

  test('cross-part authorization retry load failure is terminal', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _FailingPartAuthorizationRetryPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    await coordinator.seekTo(const Duration(hours: 2, minutes: 5));

    expect(player.loads.map((uri) => uri.path), [
      '/part-1.mkv',
      '/part-2.mkv',
      '/part-2.mkv',
    ]);
    expect(lineup.recoveryCalls, 1);
    expect(player.stops, 1);
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.error, isNotNull);
  });

  test(
    'same-tune cross seek supersedes a failing authorization retry load',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _BlockingFailingPartAuthorizationRetryPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');

      final staleSeek = coordinator.seekTo(
        const Duration(hours: 2, minutes: 5),
      );
      await player.retryLoadStarted.future;
      await coordinator.seekTo(const Duration(minutes: 30));
      player.releaseRetryLoad.complete();
      await staleSeek;

      expect(player.loads.map((uri) => uri.path), [
        '/part-1.mkv',
        '/part-2.mkv',
        '/part-2.mkv',
        '/part-1.mkv',
      ]);
      expect(player.seeks.last, const Duration(minutes: 30));
      expect(lineup.recoveryCalls, 1);
      expect(coordinator.error, isNull);
      expect(coordinator.overlay, isNot(PlayerOverlay.error));
    },
  );

  test('blocked successful cross seek is inert after tune dispatch', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final nextGuideStarted = Completer<void>();
    final releaseNextGuide = Completer<void>();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        if (channel.id == 'channel-0') {
          nextGuideStarted.complete();
          await releaseNextGuide.future;
        }
        return _schedule(channel);
      },
    );
    final player = _BlockingSecondLoadPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    final stale = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
    await player.secondLoadStarted.future;
    final winningTune = coordinator.tune('channel-0');
    await nextGuideStarted.future;
    coordinator.closeOverlay();
    player.releaseSecondLoad.complete();
    await stale;

    expect(player.seeks, isNot(contains(const Duration(minutes: 5))));
    expect(coordinator.overlay, PlayerOverlay.none);

    releaseNextGuide.complete();
    await winningTune;
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.error, isNull);
  });

  test('blocked recovery load is inert after a newer tune', () async {
    final lineup = _TestLineup(recoverAuthorization: true);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _BlockingSecondLoadPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    player.position = const Duration(minutes: 12);
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await player.secondLoadStarted.future;

    await coordinator.tune('channel-0');
    player.releaseSecondLoad.complete();
    await pumpEventQueue(times: 5);

    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.error, isNull);
    await coordinator.stop();
  });

  for (final operation in ['cross seek', 'part advance']) {
    test('$operation recovery cannot fail a newer tune', () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        blockAuthorizationRecovery: true,
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _PartAuthorizationFailurePlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');

      Future<void>? pending;
      if (operation == 'cross seek') {
        pending = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
      } else {
        player.position = player.duration;
        player.emitStatus(
          PlayerState.ended,
          generation: player.loadGenerations.single,
        );
      }
      await lineup.recoveryStarted.future;
      await coordinator.tune('channel-0');
      lineup.finishRecovery.complete();
      await pending;
      await pumpEventQueue(times: 5);

      expect(lineup.currentChannelId, 'channel-0');
      expect(coordinator.error, isNull);
      expect(coordinator.overlay, isNot(PlayerOverlay.error));
      await coordinator.stop();
    });
  }

  for (final operation in ['cross seek', 'part advance']) {
    test('stale $operation failure cannot mutate a newer load', () async {
      final reports = <FlutterErrorDetails>[];
      final previousHandler = FlutterError.onError;
      FlutterError.onError = reports.add;
      addTearDown(() => FlutterError.onError = previousHandler);
      final lineup = _TestLineup(
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _BlockingFailingSecondLoadPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');

      Future<void>? stale;
      if (operation == 'cross seek') {
        stale = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
      } else {
        player.position = player.duration;
        player.emitStatus(
          PlayerState.ended,
          generation: player.loadGenerations.single,
        );
      }
      await player.secondLoadStarted.future;
      await coordinator.seekTo(const Duration(hours: 1));
      player.releaseSecondLoad.complete();
      await stale;
      await Future<void>.delayed(Duration.zero);

      expect(player.loads.map((uri) => uri.path), [
        '/part-1.mkv',
        '/part-2.mkv',
        '/part-1.mkv',
      ]);
      expect(reports, isEmpty);
      expect(coordinator.error, isNull);
      expect(coordinator.overlay, isNot(PlayerOverlay.error));
      await coordinator.stop();
    });
  }

  test(
    'same-part seeks wait for readiness and apply only the latest target',
    () async {
      final lineup = _TestLineup(
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _BlockingSecondLoadPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');
      player.seeks.clear();
      final first = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
      await player.secondLoadStarted.future;
      final second = coordinator.seekTo(const Duration(hours: 2, minutes: 10));
      await pumpEventQueue(times: 2);
      expect(player.seeks, isEmpty);
      expect(player.loads, hasLength(2));
      player.releaseSecondLoad.complete();
      await Future.wait([first, second]);
      expect(player.seeks, [const Duration(minutes: 10)]);
      expect(coordinator.error, isNull);
    },
  );

  test(
    'latest same-part target survives pending authorization recovery',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        blockAuthorizationRecovery: true,
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      );
      final player = _SuccessfulPartAuthorizationPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');
      player.seeks.clear();
      final first = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
      await lineup.recoveryStarted.future;
      final second = coordinator.seekTo(const Duration(hours: 2, minutes: 10));
      await pumpEventQueue(times: 2);
      expect(player.seeks, isEmpty);
      lineup.finishRecovery.complete();
      await Future.wait([first, second]);
      expect(player.seeks, [const Duration(minutes: 10)]);
      expect(coordinator.error, isNull);
    },
  );

  for (final fail in [false, true]) {
    test(
      'latest target awaits authorization replacement load (fails: $fail)',
      () async {
        final lineup = _TestLineup(
          recoverAuthorization: true,
          playbackParts: _parts(
            first: const Duration(hours: 2),
            second: const Duration(hours: 1),
          ),
        );
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = _BlockingFailingPartAuthorizationRetryPlayer(fail: fail);
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(player.close);
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);
        await coordinator.tune('channel-b');
        player.seeks.clear();
        final first = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
        await player.retryLoadStarted.future;
        final second = coordinator.seekTo(
          const Duration(hours: 2, minutes: 10),
        );
        await pumpEventQueue(times: 2);
        expect(player.seeks, isEmpty);
        player.releaseRetryLoad.complete();
        await Future.wait([first, second]);
        expect(player.seeks, fail ? isEmpty : [const Duration(minutes: 10)]);
        expect(coordinator.error, fail ? isNotNull : isNull);
        expect(player.stops, fail ? 1 : 0);
      },
    );
  }

  test('latest target can return to zero during a pending part seek', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingFirstSeekPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    final first = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
    await player.firstSeekStarted.future;
    final latest = coordinator.seekTo(const Duration(hours: 2));
    player.releaseFirstSeek.complete();
    await Future.wait([first, latest]);

    expect(player.loads.map((uri) => uri.path), ['/part-1.mkv', '/part-2.mkv']);
    expect(player.seeks, [const Duration(minutes: 5), Duration.zero]);
    expect(coordinator.error, isNull);
  });

  test('same-part seek preserves its pending cross-part failure', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _BlockingFailingSecondLoadPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');

    final stale = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
    await player.secondLoadStarted.future;
    final latest = coordinator.seekTo(const Duration(hours: 2, minutes: 10));
    await Future<void>.delayed(Duration.zero);
    expect(player.seeks, isNot(contains(const Duration(minutes: 10))));
    player.releaseSecondLoad.complete();
    await Future.wait([stale, latest]);

    expect(player.seeks, isNot(contains(const Duration(minutes: 10))));
    expect(player.seeks, isNot(contains(const Duration(minutes: 5))));
    expect(player.stops, 1);
    expect(coordinator.error, isNotNull);
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  test('unknown boundaries stay on and report the current part', () async {
    final lineup = _TestLineup(playbackParts: _parts());
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    player
      ..position = const Duration(seconds: 7)
      ..duration = const Duration(seconds: 20)
      ..emitStatus(
        PlayerState.playing,
        generation: player.loadGenerations.single,
      );
    await Future<void>.delayed(Duration.zero);

    expect(player.loads.single.path, '/part-1.mkv');
    expect(player.seeks, isEmpty);
    expect(coordinator.position, const Duration(seconds: 7));
    expect(coordinator.duration, const Duration(seconds: 20));
  });

  test('completed native duration establishes aggregate projection', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(second: const Duration(hours: 1)),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    player.duration = const Duration(hours: 2);
    player.position = player.duration;
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.single,
    );
    await pumpEventQueue(times: 2);
    player
      ..position = const Duration(minutes: 5)
      ..duration = const Duration(hours: 1)
      ..tracks = const [
        PlayerTrack(
          id: 22,
          type: PlayerTrackType.audio,
          selected: true,
          codec: 'aac',
        ),
      ]
      ..emitStatus(
        PlayerState.playing,
        generation: player.loadGenerations.last,
      );
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.position, const Duration(hours: 2, minutes: 5));
    expect(coordinator.duration, const Duration(hours: 3));
    expect(coordinator.tracks.single.id, 22);
    await coordinator.seekBy(const Duration(minutes: 5));
    expect(player.seeks.last, const Duration(minutes: 10));
  });

  test('natural multipart completion advances once then continues', () async {
    final fixture = _ContinuationFixture(
      parts: _parts(
        first: const Duration(seconds: 60),
        second: const Duration(seconds: 60),
      ),
    );
    addTearDown(fixture.close);
    await fixture.coordinator.tune('channel-b');
    final generation = fixture.player.loadGenerations.single;
    fixture.player.position = const Duration(seconds: 60);
    fixture.player.duration = const Duration(seconds: 60);
    fixture.player.emitStatus(PlayerState.ended, generation: generation);
    fixture.player.emitStatus(PlayerState.ended, generation: generation);
    await pumpEventQueue(times: 5);
    expect(fixture.player.loads, hasLength(2));
    expect(fixture.player.loads.last.path, '/part-2.mkv');
    fixture.player.emitStatus(
      PlayerState.playing,
      generation: fixture.player.loadGenerations.last,
    );
    fixture.player.emitStatus(
      PlayerState.ended,
      generation: fixture.player.loadGenerations.last,
    );
    await pumpEventQueue(times: 5);
    expect(fixture.player.loads, hasLength(3));
    expect(fixture.coordinator.currentProgram!.scheduled.item.id, 'short-1');
    expect(fixture.coordinator.hasPlaybackIntent, isTrue);
  });

  test('explicit stop and stale completion never advance parts', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    final generation = player.loadGenerations.single;
    player.position = player.duration;
    player.emitStatus(PlayerState.ended, generation: generation! + 1);
    await Future<void>.delayed(Duration.zero);
    await coordinator.stop();
    player.emitStatus(PlayerState.stopped, generation: generation);
    await Future<void>.delayed(Duration.zero);

    expect(player.loads, hasLength(1));
    expect(coordinator.hasPlaybackIntent, isFalse);
  });

  test(
    'current stopped during cross-part replacement does not advance',
    () async {
      final lineup = _TestLineup(
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _BlockingSecondLoadPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);
      await coordinator.tune('channel-b');

      final seek = coordinator.seekTo(const Duration(hours: 2, minutes: 5));
      await player.secondLoadStarted.future;
      player.emitStatus(
        PlayerState.stopped,
        generation: player.loadGenerations.last,
      );
      await Future<void>.delayed(Duration.zero);
      player.releaseSecondLoad.complete();
      await seek;

      expect(player.loads, hasLength(2));
      expect(player.seeks.last, const Duration(minutes: 5));
      expect(coordinator.error, isNull);
    },
  );

  test('queued stopped after part load settlement is cleanup', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.position = player.duration;
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.single,
    );
    await pumpEventQueue(times: 2);
    final secondGeneration = player.loadGenerations.last;

    player.emitStatus(PlayerState.stopped, generation: secondGeneration);
    await Future<void>.delayed(Duration.zero);
    expect(player.loads, hasLength(2));

    player.position = player.duration;

    player.emitStatus(PlayerState.ended, generation: secondGeneration);
    await pumpEventQueue(times: 2);
    expect(player.loads, hasLength(3));
    expect(coordinator.hasPlaybackIntent, isTrue);
  });

  test('credential retry on part two reloads only that logical part', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      playbackParts: _parts(
        first: const Duration(minutes: 30),
        second: const Duration(hours: 2),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _EventPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    player.position = const Duration(minutes: 12);
    player.emitStatus(
      PlayerState.playing,
      generation: player.loadGenerations.single,
    );
    await Future<void>.delayed(Duration.zero);
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await pumpEventQueue(times: 5);

    expect(player.loads.map((uri) => uri.path), ['/part-2.mkv', '/part-2.mkv']);
    expect(player.loadPlexTokens, ['test-token-1', 'test-token-2']);
    expect(player.loadStartPositions.last, const Duration(minutes: 12));
    await coordinator.stop();
  });

  test(
    'synchronous part transition authorization failure replaces active request',
    () async {
      final lineup = _TestLineup(
        recoverAuthorization: true,
        playbackParts: _parts(
          first: const Duration(hours: 2),
          second: const Duration(hours: 1),
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 2);
      await Future<void>.delayed(Duration.zero);
      final player = _SuccessfulPartAuthorizationPlayer();
      final coordinator = PlayerCoordinator(
        player: player,
        lineup: lineup,
        guide: guide,
      );
      addTearDown(player.close);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);
      addTearDown(coordinator.dispose);

      await coordinator.tune('channel-b');
      player.position = player.duration;
      player.emitStatus(
        PlayerState.ended,
        generation: player.loadGenerations.single,
      );
      for (var index = 0; index < 10 && player.loads.length < 3; index++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(player.loads.map((uri) => uri.path), [
        '/part-1.mkv',
        '/part-2.mkv',
        '/part-2.mkv',
      ]);
      expect(player.loadPlexTokens, [
        'test-token-1',
        'test-token-1',
        'test-token-2',
      ]);
      expect(player.loadStartPositions.last, const Duration(minutes: 7));
      expect(lineup.recoveryCalls, 1);
      expect(coordinator.error, isNull);

      player.position = player.duration;
      player.emitStatus(
        PlayerState.playing,
        generation: player.loadGenerations.last,
      );
      player.emitStatus(
        PlayerState.ended,
        generation: player.loadGenerations.last,
      );
      await pumpEventQueue(times: 2);
      expect(player.loads, hasLength(4));
      expect(coordinator.hasPlaybackIntent, isTrue);
      await coordinator.stop();
    },
  );

  test('async no-throw part authorization recovery is awaited', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _SuccessfulPartAuthorizationPlayer(sync: false);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.position = player.duration;
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.single,
    );
    for (var index = 0; index < 10 && player.loads.length < 3; index++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(player.loadPlexTokens, [
      'test-token-1',
      'test-token-1',
      'test-token-2',
    ]);
    expect(player.loadStartPositions.last, const Duration(minutes: 7));
    await coordinator.stop();
  });

  test('part transition authorization recovery failure is terminal', () async {
    final lineup = _TestLineup(
      recoverAuthorization: true,
      failAuthorizationRecovery: true,
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _SuccessfulPartAuthorizationPlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-b');
    player.position = player.duration;
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.single,
    );
    await pumpEventQueue(times: 5);

    expect(lineup.recoveryCalls, 1);
    expect(player.loads, hasLength(2));
    expect(player.stops, 1);
    expect(coordinator.canRetry, isTrue);
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.error, 'Playback could not start.');
  });

  test('part transition failure stops and settles playback', () async {
    final reports = <FlutterErrorDetails>[];
    final previousHandler = FlutterError.onError;
    FlutterError.onError = reports.add;
    addTearDown(() => FlutterError.onError = previousHandler);
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _SecondLoadFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    player.position = player.duration;
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.single,
    );
    await pumpEventQueue(times: 2);

    expect(reports, hasLength(1));
    expect(
      (reports.single.exception as StateError).message,
      'Unexpected playback operation failure.',
    );
    expect(
      reports.single.context.toString(),
      'while completing a playback part load',
    );
    expect(player.loads, hasLength(2));
    expect(player.stops, 1);
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  test('superseded transition cleanup cannot publish a stale error', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _BlockingTransitionFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    await coordinator.tune('channel-b');
    player.position = player.duration;
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.single,
    );
    await player.stopStarted.future;

    final winningTune = coordinator.tune('channel-0');
    await Future<void>.delayed(Duration.zero);
    expect(player.loads, hasLength(2));
    player.releaseStop.complete();
    await winningTune;
    await pumpEventQueue(times: 5);

    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.error, isNull);
    expect(coordinator.canRetry, isFalse);
    expect(coordinator.overlay, isNot(PlayerOverlay.error));
    await coordinator.stop();
    expect(player.stops, 2);
  });

  for (final forward in [false, true]) {
    testWidgets(
      'channel step after a failed direct tune starts from the displayed Retry target: forward=$forward',
      (tester) async {
        final lineup = _TestLineup(count: 4);
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (channel) async => _schedule(channel),
        );
        final player = _SecondLoadFailurePlayer(
          failure: const PlayerUnavailable('Offline'),
        );
        addTearDown(player.close);
        final coordinator = PlayerCoordinator(
          player: player,
          lineup: lineup,
          guide: guide,
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        addTearDown(coordinator.dispose);
        final initial = coordinator.tune('channel-0');
        await tester.pump();
        expect(await initial, isTrue);
        final failed = coordinator.tune('channel-2');
        await tester.pump();
        expect(await failed, isFalse);
        expect(lineup.currentChannelId, 'channel-0');
        expect(coordinator.currentChannel?.id, 'channel-2');
        expect(coordinator.tuning, isFalse);
        expect(coordinator.overlay, PlayerOverlay.error);

        final step = forward
            ? coordinator.nextChannel()
            : coordinator.previousChannel();
        final target = forward ? 'channel-3' : 'channel-b';
        expect(coordinator.currentChannel?.id, target);
        await tester.pump(const Duration(milliseconds: 250));
        await step;
        expect(lineup.currentChannelId, target);
        expect(coordinator.currentChannel?.id, target);
        expect(lineup.lastPlaybackItemId, forward ? 'program-3' : 'program-1');
        coordinator.dispose();
      },
    );
  }

  test('superseding failure presents the latest requested channel and Retry tunes it', () async {
    final lineup = _TestLineup(count: 3, failSecondPlaybackRequest: true);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    final player = _BlockingEventPlayer();
    addTearDown(player.close);
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    final errorChannels = <String?>[];
    coordinator.addListener(() {
      if (coordinator.error != null) {
        errorChannels.add(coordinator.currentChannel?.id);
      }
    });

    final obsolete = coordinator.tune('channel-b');
    await player.firstLoadStarted.future;
    final newest = coordinator.tune('channel-2');
    player.emitError(
      recoverable: true,
      generation: player.loadGenerations.single,
    );
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.error, isNull);
    player.releaseFirstLoad.completeError(StateError('obsolete load failed'));
    expect(await Future.wait([obsolete, newest]), [isFalse, isFalse]);

    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.canRetry, isTrue);
    expect(errorChannels, isNotEmpty);
    expect(errorChannels, everyElement('channel-2'));
    expect(coordinator.currentChannel?.id, 'channel-2');
    expect(coordinator.currentProgram?.channelId, 'channel-2');
    expect(coordinator.nextProgram?.channelId, 'channel-2');

    await coordinator.retry();
    expect(lineup.lastPlaybackItemId, 'program-2');
    expect(lineup.currentChannelId, 'channel-2');
    expect(coordinator.currentChannel?.id, 'channel-2');
    expect(coordinator.error, isNull);
  });

  test('failed replacement preserves committed selection and presents Retry target', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _SecondLoadFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    expect(await coordinator.tune('channel-0'), isTrue);
    expect(await coordinator.tune('channel-b'), isFalse);

    expect(player.loads, hasLength(2));
    expect(player.stops, 2);
    expect(lineup.currentChannelId, 'channel-0');
    expect(coordinator.overlay, PlayerOverlay.error);
    expect(coordinator.currentChannel?.id, 'channel-b');
    expect(coordinator.currentProgram?.channelId, 'channel-b');
    await coordinator.retry();
    expect(lineup.currentChannelId, 'channel-b');
    expect(coordinator.currentChannel?.id, 'channel-b');
    expect(coordinator.error, isNull);
    await coordinator.stop();
    expect(player.stops, 3);
  });

  test('failed tune cleanup stopped cannot advance attempted media', () async {
    final lineup = _TestLineup(
      playbackParts: _parts(
        first: const Duration(hours: 2),
        second: const Duration(hours: 1),
      ),
    );
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    )..requestViewport(0, 2);
    await Future<void>.delayed(Duration.zero);
    final player = _QueuedStopSecondLoadFailurePlayer();
    final coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    addTearDown(player.close);
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);

    await coordinator.tune('channel-0');
    await coordinator.tune('channel-b');
    await Future<void>.delayed(Duration.zero);

    expect(player.loads, hasLength(2));
    expect(player.stops, 2);
    expect(coordinator.overlay, PlayerOverlay.error);
  });

  test('mini Guide reconciles deletion and reloads its visible rows', () async {
    final lineup = _TestLineup(count: 1000);
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
    );
    final coordinator = PlayerCoordinator(
      player: _Player(),
      lineup: lineup,
      guide: guide,
    );
    addTearDown(lineup.dispose);
    addTearDown(guide.dispose);
    addTearDown(coordinator.dispose);
    coordinator.showMiniGuide();
    coordinator.moveMiniGuide(500);
    await Future<void>.delayed(Duration.zero);
    final removed = coordinator.miniGuideChannelId;
    final before = loads;

    lineup.replaceChannels(
      lineup.channels.where((channel) => channel.id != removed).toList(),
    );
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.miniGuideChannelId, isNot(removed));
    expect(coordinator.miniGuideChannelIndex, 500);
    expect(loads, greaterThan(before));
  });
}

void _showPresentation(PlayerCoordinator coordinator, PlayerOverlay overlay) {
  switch (overlay) {
    case PlayerOverlay.none:
      coordinator.closeOverlay();
    case PlayerOverlay.osd:
      coordinator.showOsd();
    case PlayerOverlay.fullGuide:
      coordinator.showFullGuide();
    case PlayerOverlay.miniGuide:
      coordinator.showMiniGuide();
    case PlayerOverlay.nowPlaying:
      coordinator.showNowPlaying();
    default:
      throw ArgumentError.value(overlay);
  }
}

class _ContinuationStatePlayer extends _EventPlayer {
  _ContinuationStatePlayer(this.firstReady) : super(sync: true);

  final PlayerState firstReady;

  @override
  Future<void> stop() async {
    await super.stop();
    emitStatus(PlayerState.stopped);
  }

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length != 2) return;
    for (final state in [PlayerState.loading, PlayerState.paused, firstReady]) {
      emitStatus(state, generation: generation);
    }
  }
}

class _ContinuationFixture {
  _ContinuationFixture({
    List<LineupPlaybackPart>? parts,
    _EventPlayer? player,
    bool recoverAuthorization = false,
    bool isTv = false,
    bool isHandheld = false,
    _TestLineup? lineupController,
  }) : lineup =
           lineupController ??
           _TestLineup(
             playbackParts: parts,
             recoverAuthorization: recoverAuthorization,
           ),
       player = player ?? _EventPlayer() {
    lineup.replaceChannels([
      for (final channel in lineup.channels)
        Channel(
          id: channel.id,
          number: channel.number,
          name: channel.name,
          source: ManualSource([
            for (var i = 0; i < 3; i++)
              ChannelItem(
                id: 'short-$i',
                title: 'Short $i',
                duration: const Duration(seconds: 120),
              ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: now,
          shuffleSeed: 0,
        ),
    ]);
    guide = _ContinuationGuide(lineup: lineup, clock: () => now);
    coordinator = PlayerCoordinator(
      player: this.player,
      lineup: lineup,
      guide: guide,
      clock: () => now,
      suspendInBackground: isTv || isHandheld,
      resumeOnInactive: isHandheld,
      controlsHandheldPresentation: isHandheld,
    );
  }
  DateTime now = DateTime(2026, 10, 10, 12);
  final _TestLineup lineup;
  final _EventPlayer player;
  late final _ContinuationGuide guide;
  late final PlayerCoordinator coordinator;
  bool disposed = false;

  void endNaturally() {
    player.position = const Duration(seconds: 60);
    player.duration = const Duration(seconds: 60);
    player.emitStatus(
      PlayerState.ended,
      generation: player.loadGenerations.last,
    );
  }

  Future<void> close() async {
    if (!disposed) coordinator.dispose();
    guide.dispose();
    lineup.dispose();
    await player.close();
  }
}

class _ContinuationGuide extends GuideController {
  _ContinuationGuide({required super.lineup, required super.clock})
    : super(loadSchedule: (channel) async => _schedule(channel));
  String? resolution;
  Duration? endAdjustment;

  @override
  Future<GuideProgram?> ensureCurrentProgram(String channelId) async {
    if (resolution == 'null') return null;
    return super.ensureCurrentProgram(channelId);
  }

  @override
  GuideProgram? currentProgram(String channelId, [DateTime? at]) {
    if (at != null && resolution == 'missing successor') return null;
    if (at != null && resolution == 'same successor') {
      return super.currentProgram(channelId);
    }
    final program = super.currentProgram(channelId, at);
    if (program == null || endAdjustment == null) return program;
    final scheduled = program.scheduled;
    return GuideProgram(
      channelId: channelId,
      scheduled: ScheduledProgram(
        item: scheduled.item,
        start: scheduled.start,
        end: scheduled.end.add(endAdjustment!),
        elapsed: scheduled.elapsed,
        index: scheduled.index,
        loop: scheduled.loop,
      ),
    );
  }
}

class _BlockingEnsureGuide extends GuideController {
  _BlockingEnsureGuide({required super.lineup, required this.release})
    : super(loadSchedule: (channel) async => _schedule(channel));

  final Completer<void> release;

  @override
  Future<GuideProgram?> ensureCurrentProgram(String channelId) async {
    await release.future;
    return super.ensureCurrentProgram(channelId);
  }
}

ScheduleIndex _schedule(Channel channel) => buildSchedule(
  (channel.source as ManualSource).items,
  mode: channel.playbackMode,
  seed: channel.shuffleSeed,
);

List<LineupPlaybackPart> _parts({Duration? first, Duration? second}) => [
  LineupPlaybackPart(
    uri: Uri.parse('https://media.test/part-1.mkv'),
    duration: first,
  ),
  LineupPlaybackPart(
    uri: Uri.parse('https://media.test/part-2.mkv'),
    duration: second,
  ),
];

class _TestLineup extends LineupController {
  _TestLineup({
    LineupScenario? scenario,
    MemoryAppStore? store,
    int count = 2,
    this.failSecondPlaybackRequest = false,
    this.recoverAuthorization = false,
    this.replacementRecoverable = false,
    this.blockAuthorizationRecovery = false,
    this.throwAuthorizationRecoverySynchronously = false,
    this.failAuthorizationRecovery = false,
    this.authorizationRecoveryFailure,
    this.useRealPlaybackRequest = false,
    this.useRealCurrentChannelMutation = false,
    this.playbackParts,
  }) : super(
         store: store ?? MemoryAppStore(clientId: 'test'),
         credentials: MemoryCredentialStore(),
         plex: PlexClient(
           clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
         ),
         scenario: (scenario ?? const LineupScenario()).withDefaults(
           _defaults(count),
         ),
       );

  static LineupScenario _defaults(int count) {
    final initialChannels = List.generate(count, (index) {
      final id = index == 1 ? 'channel-b' : 'channel-$index';
      return Channel(
        id: id,
        number: index == 1 ? 9 : index + 1,
        name: 'Channel $index',
        source: ManualSource([
          ChannelItem(
            id: 'program-$index',
            title: 'Program $index',
            duration: const Duration(hours: 24),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.now().subtract(const Duration(hours: 1)),
        shuffleSeed: index,
      );
    });

    return LineupScenario(
      channels: initialChannels,
      currentChannelId: initialChannels.first.id,
      stage: SetupStage.ready,
    );
  }

  final bool failSecondPlaybackRequest;
  final bool recoverAuthorization;
  final bool replacementRecoverable;
  final bool blockAuthorizationRecovery;
  final bool throwAuthorizationRecoverySynchronously;
  final bool failAuthorizationRecovery;
  final Object? authorizationRecoveryFailure;
  final bool useRealPlaybackRequest;
  final bool useRealCurrentChannelMutation;
  final List<LineupPlaybackPart>? playbackParts;
  int playbackRequests = 0;
  String? lastPlaybackItemId;
  int recoveryCalls = 0;
  final recoveryStarted = Completer<void>();
  final finishRecovery = Completer<void>();
  int _testContentGeneration = 0;

  @override
  int get contentGeneration => _testContentGeneration;

  void changeContentScope() {
    _testContentGeneration++;
    notifyListeners();
  }

  void replaceChannels(List<Channel> value) {
    fixtureActor.replaceChannels(List.unmodifiable(value));
    notifyListeners();
  }

  void setSettings(LineupSettings value) {
    fixtureActor.publishSettings(value);
    notifyListeners();
  }

  void clearCurrentChannel() {
    fixtureActor.selectChannel(null);
    notifyListeners();
  }

  @override
  LineupPlaybackRequest playbackFor(String itemId) {
    playbackRequests++;
    lastPlaybackItemId = itemId;
    if (useRealPlaybackRequest) return super.playbackFor(itemId);
    if (failSecondPlaybackRequest && playbackRequests == 2) {
      throw StateError('Replacement playback request is unavailable.');
    }
    return _request(
      recoverAuthorization ? 'test-token-1' : 'test-token',
      recoverable: recoverAuthorization,
    );
  }

  LineupPlaybackRequest _request(String token, {bool recoverable = false}) {
    final parts =
        playbackParts ??
        [
          LineupPlaybackPart(
            uri: Uri.parse(
              'https://media.test/program?x-PLEX-token=must-not-leak&quality=original',
            ),
          ),
        ];
    Future<LineupPlaybackRequest> completeRecovery() async {
      if (blockAuthorizationRecovery) {
        recoveryStarted.complete();
        await finishRecovery.future;
      }
      return _request('test-token-2', recoverable: replacementRecoverable);
    }

    Future<LineupPlaybackRequest> recover() {
      recoveryCalls++;
      if (throwAuthorizationRecoverySynchronously) {
        throw StateError('authorization recovery failed synchronously');
      }
      if (failAuthorizationRecovery) {
        return Future.error(
          authorizationRecoveryFailure ??
              StateError('authorization recovery failed'),
        );
      }
      return completeRecovery();
    }

    return LineupPlaybackRequest.parts(
      parts,
      plexToken: token,
      authorizationRecovery: recoverable ? recover : null,
    );
  }

  @override
  Future<void> setCurrentChannel(String? id) async {
    if (useRealCurrentChannelMutation) return super.setCurrentChannel(id);
    fixtureActor.selectChannel(id);
    notifyListeners();
  }
}

class _LogoutLineup extends _TestLineup {
  _LogoutLineup({this.failFirst = true});
  final bool failFirst;
  var logoutCalls = 0;

  @override
  Future<bool> logout() async {
    logoutCalls++;
    if (failFirst && logoutCalls == 1) return false;
    changeContentScope();
    return true;
  }
}

class _FailingPersistenceLineup extends _TestLineup {
  _FailingPersistenceLineup({
    this.failure = const FileSystemException('persistence failed'),
  });

  final Object failure;

  @override
  Future<void> setCurrentChannel(String? id) async {
    if (id == 'channel-b') {
      Error.throwWithStackTrace(failure, StackTrace.current);
    }
    await super.setCurrentChannel(id);
  }
}

/// Gates the actual controller's save, before it publishes a new selection.
class _GatedSelectionStore extends MemoryAppStore {
  _GatedSelectionStore({required this.failSave, super.initial});

  bool blockSave = false;
  bool failSave;
  final persistenceStarted = Completer<void>();
  final releasePersistence = Completer<void>();

  @override
  Future<void> save(PersistedState value) async {
    if (blockSave) {
      if (!persistenceStarted.isCompleted) persistenceStarted.complete();
      await releasePersistence.future;
      if (failSave) throw const FileSystemException('Synthetic save failure.');
    }
    await super.save(value);
  }
}

class _BlockingLineup extends _TestLineup {
  _BlockingLineup({
    super.recoverAuthorization,
    super.failAuthorizationRecovery,
    this.failRollback = false,
  });

  final bool failRollback;
  final persistenceStarted = Completer<void>();
  final releasePersistence = Completer<void>();
  bool _blocked = false;

  @override
  Future<void> setCurrentChannel(String? id) async {
    if (failRollback && _blocked && id == 'channel-0') {
      throw const FileSystemException('Synthetic rollback failure.');
    }
    fixtureActor.selectChannel(id);
    notifyListeners();
    if (!_blocked) {
      _blocked = true;
      persistenceStarted.complete();
      await releasePersistence.future;
    }
  }
}

class _Player extends FakeNativePlayer {
  _Player()
    : super(
        capabilities: PlayerCapabilities.forHost(TargetPlatform.windows),
        initialStatus: const PlayerStatus(
          state: PlayerState.playing,
          message: 'Playing',
        ),
        position: const Duration(minutes: 10),
        duration: const Duration(hours: 1),
      );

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
    await super.load(
      media,
      plexToken: plexToken,
      generation: generation,
      startPaused: startPaused,
      startPosition: startPosition,
      kind: kind,
      sessionPlaylist: sessionPlaylist,
    );
    return afterLoad(generation);
  }

  Future<void> afterLoad(int? generation) async {}
}

class _CancellingPlayer extends _Player {
  final eventCancellation = Completer<void>();
  final displayCancellation = Completer<void>();
  final fullscreenCancellation = Completer<void>();
  late final fullscreenStream = StreamController<bool>(
    onCancel: () => fullscreenCancellation.future,
  );
  @override
  Stream<bool> get fullscreenChanges => fullscreenStream.stream;
  late final eventStream = StreamController<PlayerEvent>(
    onCancel: () => eventCancellation.future,
  );
  late final displayStream = StreamController<DisplayMatchingReport>(
    onCancel: () => displayCancellation.future,
  );

  @override
  Stream<PlayerEvent> get events => eventStream.stream;

  @override
  Stream<DisplayMatchingReport> get displayReports => displayStream.stream;
}

class _FailingStopPlayer extends _Player {
  @override
  Future<void> stop() async => throw StateError('native stop failed');
}

mixin _BlocksFirstLoad on _Player {
  final firstLoadStarted = Completer<void>();
  final releaseFirstLoad = Completer<void>();

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length == 1) {
      firstLoadStarted.complete();
      await releaseFirstLoad.future;
    } else {
      await super.afterLoad(generation);
    }
  }
}

class _ControlledPlayer extends _Player with _BlocksFirstLoad {}

class _PendingFullscreenPlayer extends _Player {
  final started = Completer<void>();
  final reply = Completer<void>();
  bool _first = true;
  @override
  Future<void> setFullscreen(bool value) async {
    if (!_first) return super.setFullscreen(value);
    _first = false;
    fullscreenValues.add(value);
    started.complete();
    await reply.future;
  }
}

class _BlockingFullscreenPlayer extends _Player {
  _BlockingFullscreenPlayer({required this.blockOn});

  final bool blockOn;
  final fullscreenStarted = Completer<void>();
  final releaseFullscreen = Completer<void>();

  @override
  Future<void> setFullscreen(bool fullscreen) async {
    await super.setFullscreen(fullscreen);
    if (fullscreen != blockOn) return;
    if (!fullscreenStarted.isCompleted) fullscreenStarted.complete();
    await releaseFullscreen.future;
  }
}

class _BlockingStopPlayer extends _Player {
  final stopStarted = Completer<void>();
  final releaseStop = Completer<void>();

  @override
  Future<void> stop() async {
    await super.stop();
    if (!stopStarted.isCompleted) stopStarted.complete();
    await releaseStop.future;
  }
}

class _BlockingStopEventPlayer extends _EventPlayer {
  _BlockingStopEventPlayer() : super(sync: true);
  final stopStarted = Completer<void>();
  final releaseStop = Completer<void>();

  @override
  Future<void> afterLoad(int? generation) async {
    emitStatus(PlayerState.playing, generation: generation);
  }

  @override
  Future<void> stop() async {
    await super.stop();
    if (!stopStarted.isCompleted) stopStarted.complete();
    await releaseStop.future;
  }
}

class _PreemptibleLoadPlayer extends _EventPlayer {
  _PreemptibleLoadPlayer({required this.blockStop});

  final bool blockStop;
  final loadStarted = Completer<void>();
  final stopStarted = Completer<void>();
  final releaseStop = Completer<void>();
  final calls = <String>[];
  Completer<void>? _pendingLoad;
  bool loadSettled = false;

  @override
  Future<void> afterLoad(int? generation) async {
    calls.add('load');
    if (loads.length != 1) return;
    final pending = _pendingLoad = Completer<void>();
    loadStarted.complete();
    try {
      await pending.future;
    } finally {
      loadSettled = true;
    }
  }

  @override
  Future<void> stop() async {
    await super.stop();
    calls.add('stop');
    final pending = _pendingLoad;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(const PlayerUnavailable('Load stopped.'));
    }
    if (!stopStarted.isCompleted) stopStarted.complete();
    if (blockStop) await releaseStop.future;
  }
}

class _LoadFailurePlayer extends _Player {
  _LoadFailurePlayer({Object? failure})
    : failure = failure ?? StateError('load failed after dispatch');

  final Object failure;

  @override
  Future<void> afterLoad(int? generation) async {
    Error.throwWithStackTrace(failure, StackTrace.current);
  }
}

class _EventPlayer extends _Player {
  _EventPlayer({bool sync = false})
    : _events = StreamController<PlayerEvent>.broadcast(sync: sync);

  final StreamController<PlayerEvent> _events;
  bool failStop = false;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  void emitError({
    bool recoverable = false,
    int? generation,
    String message = 'Failed',
    String? audioCodec,
    String? failureCode,
    int? httpStatus,
    String? videoCodec,
    String? videoOutput,
    String? hardwareDecoder,
  }) {
    _events.add(
      PlayerEvent(
        status: PlayerStatus(
          state: PlayerState.error,
          message: message,
          recoverable: recoverable,
          failureCode: failureCode,
          httpStatus: httpStatus,
        ),
        position: Duration.zero,
        duration: Duration.zero,
        telemetry: PlayerTelemetry(
          videoCodec: videoCodec,
          videoOutput: videoOutput,
          hardwareDecoder: hardwareDecoder,
        ),
        tracks: audioCodec == null
            ? const []
            : [
                PlayerTrack(
                  id: 1,
                  type: PlayerTrackType.audio,
                  selected: true,
                  codec: audioCodec,
                ),
              ],
        generation: generation,
      ),
    );
  }

  void emitStatus(
    PlayerState state, {
    int? generation,
    bool tracksUpdated = false,
    bool positionUpdated = false,
  }) {
    _events.add(
      PlayerEvent(
        status: PlayerStatus(state: state, message: state.name),
        position: position,
        duration: duration,
        telemetry: telemetry,
        tracks: tracks,
        generation: generation,
        tracksUpdated: tracksUpdated,
        positionUpdated: positionUpdated,
      ),
    );
  }

  @override
  Future<void> stop() async {
    await super.stop();
    if (failStop) throw StateError('opaque-secret-sentinel');
  }

  Future<void> close() => _events.close();
}

class _SecondLoadFailurePlayer extends _EventPlayer {
  _SecondLoadFailurePlayer({Object? failure, this.failSeek = false})
    : failure = failure ?? StateError('part transition failed');

  final Object failure;
  final bool failSeek;

  @override
  Future<void> seek(Duration position, {SeekMode mode = SeekMode.exact}) async {
    if (failSeek && loads.length == 2) {
      Error.throwWithStackTrace(failure, StackTrace.current);
    }
    await super.seek(position, mode: mode);
  }

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length == 2 && !failSeek) {
      Error.throwWithStackTrace(failure, StackTrace.current);
    }
  }
}

class _RejectReplacementSeek extends _BlockingSecondLoadPlayer {
  final exact = Completer<void>();
  final reject = Completer<void>();
  @override
  Future<void> seek(Duration position, {SeekMode mode = SeekMode.exact}) async {
    if (loads.length == 3 && mode == SeekMode.exact) {
      exact.complete();
      await reject.future;
      throw const PlayerUnavailable('Rejected exact seek');
    }
    return super.seek(position, mode: mode);
  }
}

class _BlockingSecondLoadPlayer extends _EventPlayer {
  @override
  Future<void> seek(Duration position, {SeekMode mode = SeekMode.exact}) async {
    if (secondLoadStarted.isCompleted && !releaseSecondLoad.isCompleted) {
      throw StateError('Destination part is not ready.');
    }
    await super.seek(position, mode: mode);
  }

  final secondLoadStarted = Completer<void>();
  final releaseSecondLoad = Completer<void>();

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length != 2) return;
    secondLoadStarted.complete();
    await releaseSecondLoad.future;
  }
}

class _BlockingFailingSecondLoadPlayer extends _EventPlayer {
  final secondLoadStarted = Completer<void>();
  final releaseSecondLoad = Completer<void>();

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length != 2) return;
    secondLoadStarted.complete();
    await releaseSecondLoad.future;
    throw StateError('stale load failed');
  }
}

class _SynchronousAuthorizationPlayer extends _EventPlayer {
  _SynchronousAuthorizationPlayer({
    this.failures = 1,
    this.failureCode = 'http_error',
    this.httpStatus = 401,
  }) : super(sync: true);

  final int failures;
  final String failureCode;
  final int? httpStatus;

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length > failures) return;
    emitError(
      recoverable: true,
      generation: generation,
      failureCode: failureCode,
      httpStatus: httpStatus,
    );
    throw StateError('native load failed');
  }
}

class _AsyncInitialAuthorizationPlayer extends _EventPlayer {
  _AsyncInitialAuthorizationPlayer() : super(sync: false);

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length != 1) return;
    emitError(
      recoverable: true,
      generation: generation,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    await Future<void>.delayed(Duration.zero);
  }
}

class _SuccessfulPartAuthorizationPlayer extends _EventPlayer {
  _SuccessfulPartAuthorizationPlayer({super.sync = true});

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length != 2) return;
    position = const Duration(minutes: 7);
    _events.add(
      PlayerEvent(
        status: const PlayerStatus(
          state: PlayerState.error,
          message: 'Unauthorized',
          recoverable: true,
          failureCode: 'http_error',
          httpStatus: 401,
        ),
        position: position,
        duration: duration,
        telemetry: telemetry,
        tracks: tracks,
        generation: generation,
      ),
    );
  }
}

class _PartAuthorizationFailurePlayer extends _EventPlayer {
  _PartAuthorizationFailurePlayer() : super(sync: true);

  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length != 2) return;
    emitError(
      recoverable: true,
      generation: generation,
      failureCode: 'http_error',
      httpStatus: 401,
    );
    throw StateError('native load rejected');
  }
}

class _FailingPartAuthorizationRetryPlayer
    extends _PartAuthorizationFailurePlayer {
  @override
  Future<void> afterLoad(int? generation) async {
    await super.afterLoad(generation);
    if (loads.length == 3) throw StateError('authorization retry failed');
  }
}

class _BlockingFailingPartAuthorizationRetryPlayer
    extends _PartAuthorizationFailurePlayer {
  _BlockingFailingPartAuthorizationRetryPlayer({this.fail = true});
  final bool fail;
  final retryLoadStarted = Completer<void>();
  final releaseRetryLoad = Completer<void>();

  @override
  Future<void> afterLoad(int? generation) async {
    await super.afterLoad(generation);
    if (loads.length != 3) return;
    retryLoadStarted.complete();
    await releaseRetryLoad.future;
    if (fail) throw StateError('authorization retry failed');
  }
}

class _BlockingTransitionFailurePlayer extends _SecondLoadFailurePlayer {
  final stopStarted = Completer<void>();
  final releaseStop = Completer<void>();

  @override
  Future<void> stop() async {
    await super.stop();
    if (!stopStarted.isCompleted) stopStarted.complete();
    await releaseStop.future;
  }
}

class _QueuedStopSecondLoadFailurePlayer extends _SecondLoadFailurePlayer {
  @override
  Future<void> stop() async {
    await super.stop();
    scheduleMicrotask(
      () => emitStatus(PlayerState.stopped, generation: loadGenerations.last),
    );
  }
}

class _FailedAdoptedSeekPlayer extends _BlockingEventPlayer {
  @override
  Future<void> afterLoad(int? generation) async {
    if (loads.length == 2) throw StateError('replacement failed');
    await super.afterLoad(generation);
  }
}

class _BlockingEventPlayer extends _EventPlayer with _BlocksFirstLoad {}

class _OrderedSeekPlayer extends _EventPlayer {
  final started = [Completer<void>(), Completer<void>()];
  final released = [Completer<void>(), Completer<void>()];

  @override
  Future<void> seek(Duration value, {SeekMode mode = SeekMode.exact}) async {
    final index = seeks.length;
    await super.seek(value, mode: mode);
    if (index < started.length) {
      started[index].complete();
      await released[index].future;
    }
  }
}

class _BlockingControlPlayer extends _EventPlayer {
  final seekStarted = Completer<void>();
  final releaseSeek = Completer<void>();
  final selectStarted = Completer<void>();
  final releaseSelect = Completer<void>();

  @override
  Future<void> seek(Duration value, {SeekMode mode = SeekMode.exact}) async {
    seeks.add(value);
    seekModes.add(mode);
    if (!seekStarted.isCompleted) seekStarted.complete();
    await releaseSeek.future;
  }

  @override
  Future<void> selectTrack(PlayerTrackType type, int? id) async {
    selectedTracks.add((type, id));
    if (!selectStarted.isCompleted) selectStarted.complete();
    await releaseSelect.future;
  }
}

class _FailingSeekPlayer extends _Player {
  _FailingSeekPlayer(this.failure);

  final Object failure;

  @override
  Future<void> seek(Duration position, {SeekMode mode = SeekMode.exact}) async {
    Error.throwWithStackTrace(failure, StackTrace.current);
  }
}

class _FailingControlPlayer extends _Player {
  _FailingControlPlayer({String failureCode = 'command_queue_full'})
    : _failure = PlayerUnavailable(
        'opaque native control detail',
        failureCode: failureCode,
      );

  final PlayerUnavailable _failure;

  @override
  Future<void> play() async => throw _failure;

  @override
  Future<void> pause() async => throw _failure;

  @override
  Future<void> seek(Duration value, {SeekMode mode = SeekMode.exact}) async =>
      throw _failure;

  @override
  Future<void> selectTrack(PlayerTrackType type, int? id) async =>
      throw _failure;

  @override
  Future<void> setFullscreen(bool fullscreen) async => throw _failure;
}

class _BlockingFailingControlPlayer extends _Player {
  final seekStarted = Completer<void>();
  final releaseSeek = Completer<void>();

  @override
  Future<void> seek(Duration value, {SeekMode mode = SeekMode.exact}) async {
    seekStarted.complete();
    await releaseSeek.future;
    throw const PlayerUnavailable(
      'opaque stale detail',
      failureCode: 'command_error',
    );
  }
}

class _BlockingFailingTrackPlayer extends _Player {
  final selectStarted = Completer<void>();
  final releaseSelect = Completer<void>();

  @override
  Future<void> selectTrack(PlayerTrackType type, int? id) async {
    selectedTracks.add((type, id));
    selectStarted.complete();
    await releaseSelect.future;
    throw const PlayerUnavailable(
      'opaque stale detail',
      failureCode: 'command_error',
    );
  }
}

class _BlockingFirstSeekPlayer extends _EventPlayer {
  final firstSeekStarted = Completer<void>();
  final releaseFirstSeek = Completer<void>();

  @override
  Future<void> seek(Duration value, {SeekMode mode = SeekMode.exact}) async {
    seeks.add(value);
    seekModes.add(mode);
    if (seeks.length != 1) return;
    firstSeekStarted.complete();
    await releaseFirstSeek.future;
  }
}

String _supportReport(LineupController lineup, PlayerCoordinator coordinator) =>
    lineup.diagnostics.buildSupportReport(
      lineup.diagnostics.snapshot(
        reportTime: DateTime.utc(2026, 10, 12),
        timeZone: 'UTC',
        appVersion: '1',
        appBuild: '1',
        platform: 'windows',
        plexServerSelected: false,
        plexConnectionVerified: false,
        playback: coordinator.diagnosticPlaybackSnapshot,
      ),
    );

Future<void> _nativeEvent(Map<String, Object?> event) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'lineup/native_player',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('event', event),
          ),
          null,
        );

class _DisplayPlayer extends _EventPlayer {
  _DisplayPlayer({
    this.audioOnly = false,
    this.failReplacementBeforeReady = false,
    this.deferTracks = false,
  }) : super(sync: true);
  final bool audioOnly;
  final bool deferTracks;
  final bool failReplacementBeforeReady;
  final requests = <DisplayMatchingRequest>[];
  final _reports = StreamController<DisplayMatchingReport>.broadcast(
    sync: true,
  );
  DisplayMatchingReport _report = const DisplayMatchingReport.initial();
  int pauses = 0;
  @override
  DisplayMatchingReport get displayReport => _report;
  @override
  Stream<DisplayMatchingReport> get displayReports => _reports.stream;
  @override
  Future<void> setDisplayMatching(DisplayMatchingRequest request) async {
    requests.add(request);
  }

  @override
  Future<void> afterLoad(int? generation) async {
    if (failReplacementBeforeReady && loads.length == 2) {
      emitError(generation: generation, failureCode: 'mpv_error');
      throw const PlayerUnavailable('Synthetic replacement error');
    }
    position = Duration.zero;
    telemetry = const PlayerTelemetry();
    tracks = (audioOnly || deferTracks)
        ? const []
        : const [
            PlayerTrack(id: 1, type: PlayerTrackType.video, selected: true),
          ];
    emitStatus(PlayerState.loading, generation: generation);
    emitStatus(
      loadStartPaused.last ? PlayerState.paused : PlayerState.playing,
      generation: generation,
      tracksUpdated: !deferTracks,
    );
  }

  void decode() {
    telemetry = const PlayerTelemetry(
      gamma: 'pq',
      targetGamma: 'pq',
      targetPrimaries: 'bt.2020',
      targetPixelFormat: 'rgb10a2',
    );
    emitStatus(
      loadStartPaused.last ? PlayerState.paused : PlayerState.playing,
      generation: loadGenerations.last,
    );
  }

  void report(DisplayMatchingOutcome outcome, {bool wrote = false}) {
    _report = DisplayMatchingReport(
      revision: requests.last.revision,
      session: DisplayMatchingSessionState.active,
      observed: outcome == DisplayMatchingOutcome.matched
          ? DisplayMatchingState.hdr
          : DisplayMatchingState.sdr,
      outcome: outcome,
      wrote: wrote,
      owned: wrote,
      reason: null,
      route: DisplayMatchingRoute.advancedColor,
      activeColorMode: null,
    );
    _reports.add(_report);
  }

  void admissionUnavailable({int? revision}) {
    _report = DisplayMatchingReport.unavailable(
      revision: revision ?? requests.last.revision,
      reason: DisplayMatchingReason.guardianUnavailable,
    );
    _reports.add(_report);
  }

  @override
  Future<void> pause() async {
    pauses++;
    emitStatus(PlayerState.paused, generation: loadGenerations.last);
  }

  @override
  Future<void> play() async {
    await super.play();
    emitStatus(PlayerState.playing, generation: loadGenerations.last);
  }

  @override
  Future<void> close() async {
    await _reports.close();
    await super.close();
  }
}

/// Native has applied the load command, but has not signalled readiness yet.
class _BlockingDisplayPlayer extends _DisplayPlayer {
  final secondLoadStarted = Completer<void>();
  final releaseSecondLoad = Completer<void>();

  @override
  Future<void> afterLoad(int? generation) async {
    await super.afterLoad(generation);
    if (loads.length != 2) return;
    secondLoadStarted.complete();
    await releaseSecondLoad.future;
  }
}

class _BlockingJoinBoundaryPlayer extends _BlockingSecondLoadPlayer
    with _BlocksFirstLoad {}

class _BlockingLiveJoinSeekPlayer extends _BlockingFirstSeekPlayer
    with _BlocksFirstLoad {}

class _SubtitlePlayer extends _EventPlayer {
  Completer<void>? pending;
  Object? rejection;
  @override
  Future<void> setSubtitlePresentation({
    required double scale,
    required double imageRaise,
    required bool lineupDrawsStyled,
  }) {
    unawaited(
      super.setSubtitlePresentation(
        scale: scale,
        imageRaise: imageRaise,
        lineupDrawsStyled: lineupDrawsStyled,
      ),
    );
    if (rejection case final error?) return Future.error(error);
    return pending?.future ?? Future.value();
  }
}

class _AuthorizationLineup extends _TestLineup {
  _AuthorizationLineup({
    super.recoverAuthorization,
    super.blockAuthorizationRecovery,
  });
  final mutations = <String>[];
  Completer<void>? mutationGate;

  Future<void> _mutate(String action) async {
    mutations.add(action);
    await mutationGate?.future;
    changeContentScope();
  }

  @override
  Future<bool> selectProfile(PlexHomeUser user, {String? pin}) async {
    await _mutate('profile');
    return true;
  }

  @override
  Future<void> selectServer(PlexServer selected) async {
    await _mutate('server');
    fixtureActor.serverSelected(selected);
    notifyListeners();
  }

  @override
  Future<bool> logout() async {
    await _mutate('logout');
    return true;
  }
}

class _AuthorizationStopPlayer extends _Player {
  final stopResults = <Completer<void>>[];
  bool failFullscreen = false;

  @override
  Future<void> stop() {
    stops++;
    final result = Completer<void>();
    stopResults.add(result);
    return result.future;
  }

  @override
  Future<void> setFullscreen(bool fullscreen) async {
    if (failFullscreen) {
      throw const PlayerUnavailable('Synthetic window failure.');
    }
    await super.setFullscreen(fullscreen);
  }
}

class _AuthorizationDuringPresentationPlayer extends _Player {
  VoidCallback? onPresentation;

  @override
  Future<void> setSubtitlePresentation({
    required double scale,
    required double imageRaise,
    required bool lineupDrawsStyled,
  }) async {
    onPresentation?.call();
    await super.setSubtitlePresentation(
      scale: scale,
      imageRaise: imageRaise,
      lineupDrawsStyled: lineupDrawsStyled,
    );
  }
}

class _SessionFixture {
  _SessionFixture({
    required this.android,
    this.local = false,
    this.eligible = false,
    this.multipart = false,
    this.suspendInBackground = false,
    this.selectedSubtitle = false,
    this.secondServer = false,
    this.secondProfile = false,
    this.listingShape = false,
  });

  static const _base = '/video/:/transcode/universal';
  static const variant = '$_base/session/fixture/base/index.m3u8';
  static const playlist = '#EXTM3U\n#EXT-X-ENDLIST\n';
  static const partDuration = Duration(minutes: 60);
  static const mediaEnd = Duration(minutes: 60);
  final bool android;
  final bool local;
  final bool eligible;
  final bool multipart;
  final bool suspendInBackground;
  final startIds = <String>[];
  final stops = <String>[];
  final starts = <Map<String, String>>[];
  final decisions = <Map<String, String>>[];
  final pings = <String>[];
  final expected = <String>[];
  final active = <String>{};
  final bool selectedSubtitle;
  final bool secondServer;
  final bool secondProfile;
  final bool listingShape;
  final metadata = <String>[];
  bool allowPendingStartOverlap = false;
  int decisionCode = 1001;
  int decisionStatus = 200;
  int startStatus = 200;
  int variantStatus = 200;
  String playlistText = playlist;
  Completer<void>? holdDecision;
  Completer<void>? holdStart;
  Completer<void>? holdPmsStop;
  late final LineupController lineup;
  late final PlayerCoordinator coordinator;
  late final GuideController guide;
  final store = _GatedSelectionStore(
    failSave: false,
    initial: const PersistedState(
      profileId: 'owner',
      selectedServerByProfile: {'owner': 'server'},
    ),
  );
  final player = _SessionNative();
  final anchor = DateTime(2026, 11, 7, 12);
  late DateTime now = anchor.add(const Duration(minutes: 30));

  Future<void> setUp({
    TargetPlatform desktopPlatform = TargetPlatform.macOS,
    bool resumeOnInactive = false,
    bool handheldControls = false,
  }) async {
    debugDefaultTargetPlatformOverride = android
        ? TargetPlatform.android
        : desktopPlatform;
    if (desktopPlatform == TargetPlatform.windows) {
      player.capabilities = const PlayerCapabilities(
        displayMatching: true,
        fullscreen: PlayerFullscreenMode.window,
      );
    }
    lineup = LineupController(
      store: store,
      credentials: MemoryCredentialStore(accountToken: 'fixture-account'),
      plex: PlexClient(
        clientIdentifier: 'lineup-session-fixture-abcdef',
        httpClient: MockClient(_respond),
      ),
    );
    await lineup.initialize();
    expect(lineup.server?.id, 'server');
    lineup.diagnostics.enabled = true;
    final inventory = [
      for (final id in ['one', 'two', 'three', 'four', 'five'])
        if (listingShape)
          parseMediaItem(_listingRow(id))
        else
          PlexMediaItem(
            id: id,
            title: id,
            type: 'movie',
            duration: multipart && id == 'one'
                ? partDuration * 2
                : partDuration,
            container: 'mp4',
            parts: [
              for (
                var part = 0;
                part < (multipart && id == 'one' ? 2 : 1);
                part++
              )
                PlexMediaPart(
                  path: '/library/parts/$id/$part.mp4',
                  duration: partDuration,
                  streams: [
                    const PlexMediaStream(
                      streamType: 1,
                      codec: 'h264',
                      profile: 'high',
                      bitDepth: 8,
                      level: 40,
                      width: 1920,
                      height: 1080,
                    ),
                    PlexMediaStream(
                      streamType: 2,
                      codec: eligible ? 'aac' : 'truehd',
                      selected: true,
                    ),
                    if (selectedSubtitle)
                      const PlexMediaStream(
                        streamType: 3,
                        codec: 'pgs',
                        selected: true,
                      ),
                  ],
                ),
            ],
          ),
    ];
    lineup.fixtureActor.publishInventory(media: inventory);
    lineup.fixtureActor.replaceChannels([
      for (var i = 0; i < inventory.length; i++)
        Channel(
          id: inventory[i].id,
          number: i + 1,
          name: 'Fixture ${i + 1}',
          source: ManualSource([
            for (final item in i == 0 ? inventory.take(2) : [inventory[i]])
              ChannelItem(
                id: item.id,
                title: item.title,
                duration: item.duration,
              ),
          ]),
          playbackMode: PlaybackMode.sequential,
          anchor: anchor,
          shuffleSeed: 1,
        ),
    ]);
    guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
      clock: () => now,
      suspendInBackground: suspendInBackground,
      resumeOnInactive: resumeOnInactive,
      controlsHandheldPresentation: handheldControls,
    );
  }

  void expectFailure(PlaybackFailureCause cause) {
    expect(coordinator.failureCause, cause);
    expect(coordinator.error, cause.message);
    expect(coordinator.canRetry, isTrue);
    expect(coordinator.failedChannelId, 'one');
    // Only the attached failed program is repaired on returning to the Guide.
    final failed = guide.currentProgram('one')!;
    guide.focusProgram(failed);
    now = failed.scheduled.end;
    expect(guide.isInspecting(failed), isTrue);
    coordinator.showFullGuide();
    expect(guide.isInspecting(guide.currentProgram('one')!), isTrue);
  }

  void expectSession({bool stop = true}) {
    expected.addAll([
      'decision',
      'start.m3u8',
      if (!android) 'variant',
      if (stop) 'stop',
    ]);
  }

  Future<bool> tune(WidgetTester tester, [String channel = 'one']) async {
    final result = coordinator.tune(channel);
    await tester.pump();
    await tester.pump();
    return result;
  }

  Future<void> waitForNativeLoads(WidgetTester tester, int count) async {
    for (var frame = 0; frame < 4 && player.loads.length < count; frame++) {
      await tester.pump();
    }
    expect(player.loads, hasLength(count));
  }

  Future<void> close(WidgetTester tester) async {
    final stopped = coordinator.stop();
    await tester.pump();
    await stopped;
    expect(expected, isEmpty);
    expect(active, isEmpty);
    coordinator.dispose();
    guide.dispose();
    lineup.dispose();
    await player.dispose();
    debugDefaultTargetPlatformOverride = null;
  }

  Map<String, Object?> _listingRow(String id, {bool includeStreams = false}) =>
      {
        'ratingKey': id,
        'title': id,
        'type': 'movie',
        'duration': partDuration.inMilliseconds,
        'Media': [
          {
            'container': 'mp4',
            'videoCodec': 'h264',
            'audioCodec': 'aac',
            'Part': [
              {
                'id': 'part-$id',
                'key': '/library/parts/$id/0.mp4',
                'duration': partDuration.inMilliseconds,
                if (includeStreams)
                  'Stream': [
                    {
                      'streamType': 1,
                      'codec': 'h264',
                      'profile': 'high',
                      'bitDepth': 8,
                      'level': 40,
                      'width': 1920,
                      'height': 1080,
                    },
                    {'streamType': 2, 'codec': 'truehd', 'default': true},
                    {'streamType': 2, 'codec': 'aac', 'selected': true},
                    {'streamType': 3, 'codec': 'pgs', 'selected': true},
                  ],
              },
            ],
          },
        ],
      };

  Future<http.Response> _respond(http.Request request) async {
    final path = request.url.path;
    if (secondProfile && path == '/api/v2/home/users/other-profile/switch') {
      expectSync(request.method, 'POST');
      expectSync(request.headers['x-plex-token'], 'fixture-account');
      return _response({'authToken': 'fixture-other-profile'});
    }
    expectSync(request.method, 'GET');
    if (listingShape && path.startsWith('/library/metadata/')) {
      final id = request.url.pathSegments.last;
      expectSync(request.followRedirects, isFalse);
      expectSync(request.headers['x-plex-token'], 'fixture-pms');
      expectSync(request.url.hasQuery, isFalse);
      metadata.add(id);
      return _response({
        'MediaContainer': {
          'Metadata': [_listingRow(id, includeStreams: true)],
        },
      });
    }
    if (path.startsWith('$_base/')) {
      final step = path == variant ? 'variant' : request.url.pathSegments.last;
      if (listingShape && android && step == 'decision') {
        decisions.add(request.url.queryParameters);
        return _response({
          'MediaContainer': {
            'generalDecisionCode': 1000,
            'directPlayDecisionCode': 1000,
          },
        });
      }
      expectSync(
        expected,
        isNotEmpty,
        reason: 'Unexpected session request $step',
      );
      expectSync(expected.removeAt(0), step);
      expectSync(request.followRedirects, isFalse);
      expectSync(request.headers['x-plex-token'], 'fixture-pms');
      expectSync(
        request.url.queryParametersAll.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-plex-token')),
      );
      final query = request.url.queryParameters;
      final session = query['session'];
      switch (step) {
        case 'decision':
          decisions.add(query);
          if (holdDecision case final gate?) await gate.future;
          if (decisionStatus != 200) return http.Response('', decisionStatus);
          expectSync(isPlexSessionId(session!), isTrue);
          expectSync(request.headers['x-plex-session-identifier'], session);
          return _response({
            'MediaContainer': {
              'generalDecisionCode': decisionCode,
              'directPlayDecisionCode': decisionCode == 1000 ? 1000 : 3000,
            },
          });
        case 'start.m3u8':
          starts.add(query);
          expectSync(query['directPlay'], '0');
          expectSync(isPlexSessionId(session!), isTrue);
          expectSync(request.headers['x-plex-session-identifier'], session);
          if (!allowPendingStartOverlap) expectSync(active, isEmpty);
          expectSync(startIds, isNot(contains(session)));
          startIds.add(session);
          active.add(session);
          await holdStart?.future;
          return http.Response(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=4000000\n$variant\n',
            startStatus,
          );
        case 'variant':
          return http.Response(playlistText, variantStatus);
        case 'stop':
          stops.add(session!);
          expectSync(active.remove(session), isTrue);
          await holdPmsStop?.future;
          return http.Response('', 200);
        case 'ping':
          expectSync(active, contains(session));
          pings.add(session!);
          return http.Response('', 200);
        default:
          fail('Unexpected fixture session route');
      }
    }
    return _response(switch (path) {
      '/users/account.json' => {
        'user': {'id': 'owner', 'username': 'Owner'},
      },
      '/api/v2/home/users' => {
        'User': [
          {'id': 'owner', 'title': 'Owner', 'protected': false},
          if (secondProfile)
            {
              'id': 'other-profile',
              'title': 'Other profile',
              'protected': false,
            },
        ],
      },
      '/api/v2/resources' => [
        {
          'name': 'Server',
          'clientIdentifier': 'server',
          'provides': 'server',
          'accessToken': 'fixture-pms',
          'connections': [
            {'uri': 'https://fixture.invalid:32400', 'local': local},
          ],
        },
        if (secondServer)
          {
            'name': 'Other server',
            'clientIdentifier': 'other-server',
            'provides': 'server',
            'accessToken': 'fixture-other',
            'connections': [
              {'uri': 'https://other.invalid:32400', 'local': true},
            ],
          },
      ],
      '/identity' => {
        'MediaContainer': {
          'machineIdentifier': request.url.host == 'other.invalid'
              ? 'other-server'
              : 'server',
        },
      },
      '/library/sections' => {
        'MediaContainer': {
          'Directory': [
            {'key': 'movies', 'title': 'Movies', 'type': 'movie'},
          ],
        },
      },
      _ => fail('Unexpected fixture bootstrap request $path'),
    });
  }

  static http.Response _response(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );
}

class _SessionNative extends FakeNativePlayer
    implements SessionAlignmentPlayer, BackgroundPlaybackPlayer {
  @override
  final ValueNotifier<bool> backgroundPlayback = ValueNotifier(false);
  final _sessionEvents = StreamController<PlayerEvent>.broadcast(sync: true);
  final kinds = <LoadKind>[];
  final playlists = <NativeSessionPlaylist?>[];
  final alignments = <Duration>[];
  Completer<SessionSeekLanding?>? landing;
  Completer<void>? holdExit;

  @override
  Future<void> setFullscreen(bool fullscreen) async {
    await super.setFullscreen(fullscreen);
    if (!fullscreen) await holdExit?.future;
  }

  bool autoDesktopClock = true;
  Completer<void>? holdStop;
  bool failStop = false;
  void Function()? beforeLoadResult;

  @override
  Stream<PlayerEvent> get events => _sessionEvents.stream;

  bool unknownCapabilities = false;
  List<String> containers = const ['mp4', 'mkv'];

  @override
  Future<MediaCapabilities> mediaCapabilities() async => unknownCapabilities
      ? MediaCapabilities.unknown
      : MediaCapabilities.fromWire({
          'videoDecoders': [
            {
              'codec': 'h264',
              'profiles': ['baseline', 'main', 'high', 'high 4:2:2'],
              'maxLevel': '5.1',
              'maxWidth': 1920,
              'maxHeight': 1080,
              'hdr': <String>[],
              'dolbyVisionProfiles': <int>[],
            },
          ],
          'audioDecoders': ['aac'],
          'audioPassthrough': <String>[],
          'containers': containers,
        });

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
    kinds.add(kind);
    playlists.add(sessionPlaylist);
    await super.load(
      media,
      plexToken: plexToken,
      generation: generation,
      startPaused: startPaused,
      startPosition: startPosition,
      kind: kind,
      sessionPlaylist: sessionPlaylist,
    );
    beforeLoadResult?.call();
    if (autoDesktopClock &&
        sessionPlaylist != null &&
        beforeLoadResult == null) {
      observe(
        const Duration(seconds: 10),
        state: PlayerState.paused,
        demuxerStartTime: sessionPlaylist.offsetMicroseconds / 1000000,
      );
    }
  }

  void observe(
    Duration position, {
    PlayerState state = PlayerState.playing,
    double? demuxerStartTime,
    String? gamma,
    Duration? adjustment,
    String? failureCode,
    int? httpStatus,
    int? fromGeneration,
    bool snapshot = false,
  }) {
    _sessionEvents.add(
      PlayerEvent(
        status: PlayerStatus(
          state: state,
          message: state.name,
          recoverable: state == PlayerState.error,
          failureCode: failureCode ?? 'native_error',
          httpStatus: httpStatus,
        ),
        position: position,
        duration: _SessionFixture.partDuration,
        telemetry: PlayerTelemetry(
          demuxerStartTime: demuxerStartTime,
          gamma: gamma,
        ),
        tracks: const [],
        positionUpdated: true,
        sessionAdjustment: adjustment,
        statusUpdated: !snapshot,
        generation: fromGeneration ?? generation,
      ),
    );
  }

  @override
  Future<SessionSeekLanding?> alignSession(Duration position) {
    alignments.add(position);
    return (landing = Completer<SessionSeekLanding?>()).future;
  }

  @override
  Future<void> stop() async {
    await super.stop();
    await holdStop?.future;
    if (failStop) throw const PlayerUnavailable('Fixture stop failed.');
  }

  @override
  Future<void> dispose() async {
    await _sessionEvents.close();
    await super.dispose();
  }
}
