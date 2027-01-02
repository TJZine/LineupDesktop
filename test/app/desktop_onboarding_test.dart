import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_shell.dart';
import 'package:lineup_desktop/app/lineup_restore_view.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/schedule_worker.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/onboarding_view.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';

import '../support/golden_test_support.dart';
import '../support/ui_fixture.dart';

void main() {
  for (final action in ['profile', 'pin', 'server', 'logout']) {
    testWidgets(
      'shell $action waits for stop and retries from a current choice',
      (tester) async {
        const targetProfile = PlexHomeUser(
          id: 'target',
          name: 'Target',
          protected: false,
        );
        const protectedProfile = PlexHomeUser(
          id: 'protected',
          name: 'Protected',
          protected: true,
        );
        const targetServer = PlexServer(
          id: 'target',
          name: 'Target server',
          connections: [],
        );
        final controller = _AuthorizationController(
          scenario: LineupScenario(
            stage: action == 'server'
                ? SetupStage.servers
                : SetupStage.profiles,
            account: const PlexAccount(id: 'owner', name: 'Owner', email: ''),
            profile: const PlexHomeUser(
              id: 'owner',
              name: 'Owner',
              protected: false,
            ),
            profiles: const [targetProfile, protectedProfile],
            servers: const [targetServer],
          ),
        );
        final player = _AuthorizationGatePlayer();
        addTearDown(controller.dispose);
        addTearDown(player.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: LineupCanvas.builder,
            home: LineupShell(
              controller: controller,
              player: player,
              profile: desktopProfile,
              initialMediaPath: 'https://example.invalid/synthetic.mp4',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(player.loads, hasLength(1));
        Future<void> choose() async {
          switch (action) {
            case 'profile':
              await tester.tap(
                find.byKey(const ValueKey('profile-card-target')),
              );
            case 'pin':
              if (find
                  .byKey(const Key('profile-pin-sheet'))
                  .evaluate()
                  .isEmpty) {
                await tester.tap(
                  find.byKey(const ValueKey('profile-card-protected')),
                );
                await tester.pumpAndSettle();
              }
              for (final key in [
                LogicalKeyboardKey.digit1,
                LogicalKeyboardKey.digit2,
                LogicalKeyboardKey.digit3,
                LogicalKeyboardKey.digit4,
              ]) {
                await tester.sendKeyEvent(key);
              }
            case 'server':
              await tester.tap(
                find.widgetWithText(
                  OutlinedButton,
                  player.stopResults.isEmpty ? 'Connect' : 'Retry',
                ),
              );
            case 'logout':
              await tester.tap(find.text('Sign out'));
          }
          await tester.pump();
        }

        await choose();
        expect(player.stopResults, hasLength(1));
        expect(controller.selections, isEmpty);
        expect(controller.busy, isFalse);
        final onboarding = tester.widget<UpstreamOnboardingView>(
          find.byType(UpstreamOnboardingView),
        );
        expect(onboarding.authorizationTransitionPending, isTrue);
        expect(
          tester
              .state<UpstreamOnboardingViewState>(
                find.byType(UpstreamOnboardingView),
              )
              .handleBack(),
          isTrue,
        );
        player.stopResults.single.completeError(
          const PlayerUnavailable('Synthetic stop failure.'),
        );
        await tester.pumpAndSettle();
        expect(controller.selections, isEmpty);
        expect(
          find.textContaining('Playback could not be stopped'),
          findsWidgets,
        );
        if (action == 'logout') {
          final retry = find.widgetWithText(
            TextButton,
            'Retry stopping playback',
          );
          expect(find.text('You are still signed in.'), findsOneWidget);
          await tester.tap(retry);
          await tester.pump();
          expect(player.stopResults, hasLength(2));
          expect(controller.selections, isEmpty);
          expect(find.text('You are still signed in.'), findsNothing);
          expect(tester.widget<TextButton>(retry).onPressed, isNull);
          player.stopResults.last.complete();
          await tester.pumpAndSettle();
          expect(find.text('Could not sign out'), findsNothing);
          expect(controller.selections, isEmpty);
        }
        if (action == 'pin') {
          expect(
            find.bySemanticsLabel('0 of 4 digits entered'),
            findsOneWidget,
          );
        }
        await choose();
        expect(player.stopResults, hasLength(action == 'logout' ? 3 : 2));
        expect(controller.selections, isEmpty);
        player.stopResults.last.complete();
        await tester.pumpAndSettle();
        expect(controller.selections, [
          action == 'pin'
              ? 'profile:1234'
              : action == 'profile'
              ? 'profile:'
              : action,
        ]);
        expect(player.loads, hasLength(1));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final picker in ['server', 'profile']) {
    testWidgets('TV can cancel a slow $picker selection after native stop', (
      tester,
    ) async {
      final selectingServer = picker == 'server';
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _ProfileRecoveryStore('none')
        ..state = PersistedState(
          settings: const LineupSettings(reduceMotion: true),
          profileId: 'owner',
          selectedServerByProfile: const {'owner': 'server'},
          selectedLibraryIdsByProfileServer: const {
            'owner': {
              'server': ['movies'],
            },
          },
          channelsByProfileServer: {
            'owner': {
              'server': [
                Channel(
                  id: 'saved',
                  number: 1,
                  name: 'Saved channel',
                  source: const LibrarySource(
                    libraryId: 'movies',
                    libraryType: PlexLibraryType.movie,
                  ),
                  playbackMode: PlaybackMode.sequential,
                  anchor: DateTime.utc(2026),
                  shuffleSeed: 1,
                ),
              ],
            },
          },
          currentChannelByProfileServer: const {
            'owner': {'server': 'saved'},
          },
        );
      final plex = _SlowAuthorizationPlex();
      final credentials = MemoryCredentialStore(
        accountToken: 'synthetic-account',
      );
      final controller = LineupController(
        store: store,
        credentials: credentials,
        plex: plex,
        scheduleWorkerFactory: _InlineScheduleWorker.new,
      );
      final player = _AuthorizationGatePlayer();
      addTearDown(controller.dispose);
      addTearDown(player.dispose);
      await controller.initialize();
      expect(controller.stage, SetupStage.ready);
      final before = store.state;
      final saveCalls = store.saveCalls;
      if (selectingServer) {
        controller.showServers();
      } else {
        controller.showProfiles();
      }
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: LineupShell(
            controller: controller,
            player: player,
            profile: tvProfile,
            guideClock: () => DateTime.utc(2026, 1, 1, 0, 0, 5),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (selectingServer) {
        await tester.tap(find.widgetWithText(OutlinedButton, 'Connect'));
      } else {
        await tester.tap(find.byKey(const ValueKey('profile-card-guest')));
      }
      await tester.pump();
      final cancel = find.widgetWithText(TextButton, 'Back');
      final view = find.byType(UpstreamOnboardingView);
      expect(
        tester.widget<UpstreamOnboardingView>(view).authorizationStopPending,
        isTrue,
      );
      expect(tester.widget<TextButton>(cancel).onPressed, isNull);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(UpstreamOnboardingView), findsOneWidget);
      expect(plex.gatedRequestStarted, isFalse);

      player.stopResults.single.complete();
      await tester.pumpAndSettle();
      expect(plex.gatedRequestStarted, isTrue);
      expect(controller.busy, isTrue);
      final onboarding = tester.widget<UpstreamOnboardingView>(view);
      expect(onboarding.authorizationStopPending, isFalse);
      expect(onboarding.authorizationTransitionPending, isTrue);
      final button = tester.widget<TextButton>(cancel);
      expect(button.onPressed, isNotNull);
      expect(button.focusNode?.hasPrimaryFocus, isTrue);

      if (selectingServer) {
        await tester.tap(cancel);
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.ready);
      expect(controller.busy, isFalse);
      expect(plex.gate.isCompleted, isFalse);

      final guide = tester.widget<GuideView>(find.byType(GuideView));
      final tune = guide.onTune('saved');
      await tester.pump();
      expect(plex.gate.isCompleted, isFalse);
      expect(player.loads, hasLength(1));
      expect(player.loads.last.path, '/synthetic/movie');
      player.emit(
        const PlayerStatus(state: PlayerState.playing, message: 'Playing'),
      );
      await tester.pumpAndSettle();
      await tune;

      plex.gate.complete();
      await tester.pumpAndSettle();
      expect(controller.server?.id, 'server');
      expect(controller.profile?.id, 'owner');
      expect(store.state, same(before));
      expect(store.saveCalls, saveCalls);
      expect(await credentials.readProfileToken('guest'), isNull);
      expect(player.loads, hasLength(1));
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

  for (final picker in ['profiles', 'servers']) {
    for (final fail in [false, true]) {
      testWidgets('NAV-I2 cancellable $picker real save fail=$fail', (
        tester,
      ) async {
        final store = _ProfileRecoveryStore('picker')
          ..state = PersistedState(
            profileId: 'owner',
            selectedServerByProfile: const {'owner': 'server'},
            selectedLibraryIdsByProfileServer: const {
              'owner': {
                'server': ['movies'],
              },
            },
            channelsByProfileServer: {
              'owner': {
                'server': [
                  Channel(
                    id: 'saved',
                    number: 1,
                    name: 'Saved channel',
                    source: const LibrarySource(
                      libraryId: 'movies',
                      libraryType: PlexLibraryType.movie,
                    ),
                    playbackMode: PlaybackMode.sequential,
                    anchor: DateTime.utc(2026),
                    shuffleSeed: 1,
                  ),
                ],
              },
            },
          );
        final before = store.state.toJson();
        final plex = _PickerBoundaryPlex();
        final controller = LineupController(
          store: store,
          credentials: MemoryCredentialStore(accountToken: 'synthetic-account'),
          plex: plex,
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        expect(controller.stage, SetupStage.ready);
        if (picker == 'profiles') {
          controller.showProfiles();
          expect(controller.profileSelectionCanCancel, isTrue);
          expect(controller.profileSelectionOriginStage, SetupStage.ready);
        } else {
          controller.showServers();
          expect(controller.serverSelectionCanCancel, isTrue);
        }
        await tester.pumpWidget(
          DeviceProfileScope(
            profile: tvProfile,
            child: MaterialApp(
              builder: LineupCanvas.builder,
              theme: LineupTheme.forName(
                LineupThemeName.emberSteel,
                formFactor: profileFor(true).formFactor,
              ),
              home: UpstreamOnboardingView(
                controller: controller,
                onSelectProfile: controller.selectProfile,
                onSelectServer: (server) async {
                  await controller.selectServer(server);
                  return controller.error == null;
                },
                onLogout: () async {},
                openBrowser: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final state = tester.state<UpstreamOnboardingViewState>(
          find.byType(UpstreamOnboardingView),
        );
        store.holdPickerSave = true;
        final saves = store.saveCalls;
        final selection = picker == 'profiles'
            ? controller
                  .selectProfile(controller.profiles.last)
                  .then<void>((_) {})
            : controller.selectServer(controller.servers.single);
        await store.pickerSaveStarted.future;
        await tester.pump();
        expect(find.byKey(const Key('profile-pin-sheet')), findsNothing);
        expect(controller.busy, isTrue);
        expect(
          picker == 'profiles'
              ? controller.profileSelectionCanCancel
              : controller.serverSelectionCanCancel,
          isFalse,
        );
        expect(state.handleBack(), isTrue);
        expect(state.handleBack(), isTrue);
        expect(
          controller.stage,
          picker == 'profiles' ? SetupStage.profiles : SetupStage.servers,
        );
        expect(store.saveCalls, saves + 1);
        expect(store.state.toJson(), before);
        if (fail) {
          store.gate.completeError(StateError('synthetic picker save failure'));
        } else {
          store.gate.complete();
        }
        await selection;
        await tester.pumpAndSettle();
        expect(store.saveCalls, saves + 1);
        expect(controller.busy, isFalse);
        expect(controller.canSwitchServer, isTrue);
        if (fail) {
          expect(store.state.toJson(), before);
          expect(controller.profile?.id, 'owner');
          expect(controller.server?.id, 'server');
          expect(
            picker == 'profiles'
                ? controller.profileSelectionCanCancel
                : controller.serverSelectionCanCancel,
            isTrue,
          );
          if (picker == 'profiles') {
            expect(controller.profileSelectionOriginStage, SetupStage.ready);
          }
          expect(state.handleBack(), isTrue);
          await tester.pumpAndSettle();
          expect(controller.stage, SetupStage.ready);
        } else {
          expect(controller.error, isNull);
          expect(
            controller.stage,
            picker == 'profiles' ? SetupStage.servers : SetupStage.ready,
          );
          expect(controller.profileSelectionCanCancel, isFalse);
          expect(controller.serverSelectionCanCancel, isFalse);
          expect(
            store.state.profileId,
            picker == 'profiles' ? 'guest' : 'owner',
          );
        }
      });
    }
  }
  for (final failure in [
    'connection',
    'libraries',
    'server save',
    'server save success',
    'discovery',
    'wrong PIN',
    'profile save',
    'none',
    'saved success',
    'restore',
  ]) {
    testWidgets('real shell protected profile recovery: $failure', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final saved = ![
        'none',
        'wrong PIN',
        'profile save',
        'discovery',
      ].contains(failure);
      final store = _ProfileRecoveryStore(failure)
        ..state = PersistedState(
          settings: const LineupSettings(reduceMotion: true),
          selectedServerByProfile: saved
              ? const {'protected': 'server'}
              : const {},
          selectedLibraryIdsByProfileServer: failure == 'restore'
              ? const {
                  'protected': {
                    'server': ['movies'],
                  },
                }
              : const {},
          channelsByProfileServer: failure == 'restore'
              ? {
                  'protected': {
                    'server': [
                      Channel(
                        id: 'saved',
                        number: 1,
                        name: 'Saved channel',
                        source: const LibrarySource(
                          libraryId: 'movies',
                          libraryType: PlexLibraryType.movie,
                        ),
                        playbackMode: PlaybackMode.sequential,
                        anchor: DateTime.utc(2026),
                        shuffleSeed: 1,
                      ),
                    ],
                  },
                }
              : const {},
        );
      final plex = _ProfileRecoveryPlex(failure);
      final controller = LineupController(
        store: store,
        credentials: MemoryCredentialStore(accountToken: 'synthetic-account'),
        plex: plex,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.stage, SetupStage.profiles);
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: LineupShell(
            controller: controller,
            player: FixturePlayer(),
            profile: desktopProfile,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile-card-protected')));
      await tester.pumpAndSettle();
      for (final key in [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
      ]) {
        await tester.sendKeyEvent(key);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(plex.submittedPins, ['1234']);
      if ([
        'connection',
        'libraries',
        'server save',
        'discovery',
      ].contains(failure)) {
        expect(controller.profile?.id, 'protected');
        expect(store.state.profileId, 'protected');
        expect(controller.busy, isTrue);
        final pendingStage = failure == 'discovery'
            ? SetupStage.profiles
            : SetupStage.servers;
        expect(controller.stage, pendingStage);
        expect(find.byKey(const Key('profile-pin-sheet')), findsNothing);
        if (failure == 'server save') {
          expect(store.serverSaveStarted, isTrue);
          final state = tester.state<UpstreamOnboardingViewState>(
            find.byType(UpstreamOnboardingView),
          );
          expect(state.handleBack(), isTrue);
          expect(controller.stage, SetupStage.servers);
          store.gate.completeError(StateError('synthetic save failure'));
        } else {
          expect(plex.gatedRequestStarted, isTrue);
          final state = tester.state<UpstreamOnboardingViewState>(
            find.byType(UpstreamOnboardingView),
          );
          expect(state.handleBack(), isTrue);
          expect(controller.stage, pendingStage);
          plex.gate.completeError(
            const PlexException(
              'server-unreachable',
              'Synthetic server unavailable.',
            ),
          );
        }
        await tester.pumpAndSettle();
        expect(controller.busy, isFalse);
        expect(controller.error, isNotNull);
        expect(controller.stage, SetupStage.servers);
        expect(controller.server, isNull);
        expect(store.state.profileId, 'protected');
        expect(find.byKey(const Key('profile-pin-sheet')), findsNothing);
        if (failure != 'discovery') {
          expect(find.text('Synthetic server'), findsWidgets);
        }
        expect(find.text('Refresh servers'), findsOneWidget);
      } else if (failure == 'server save success') {
        expect(controller.stage, SetupStage.servers);
        expect(controller.busy, isTrue);
        expect(store.serverSaveStarted, isTrue);
        final state = tester.state<UpstreamOnboardingViewState>(
          find.byType(UpstreamOnboardingView),
        );
        expect(state.handleBack(), isTrue);
        expect(controller.stage, SetupStage.servers);
        store.gate.complete();
        await tester.pumpAndSettle();
        expect(controller.busy, isFalse);
        expect(controller.error, isNull);
        expect(controller.stage, SetupStage.channelSetup);
      } else if (['wrong PIN', 'profile save'].contains(failure)) {
        if (failure == 'profile save') {
          expect(store.profileSaveStarted, isTrue);
          expect(controller.busy, isTrue);
          final state = tester.state<UpstreamOnboardingViewState>(
            find.byType(UpstreamOnboardingView),
          );
          expect(state.handleBack(), isTrue);
          expect(controller.stage, SetupStage.profiles);
          store.gate.completeError(StateError('synthetic profile failure'));
        }
        await tester.pumpAndSettle();
        expect(controller.profile, isNull);
        expect(store.state.profileId, isNull);
        expect(controller.stage, SetupStage.profiles);
        expect(controller.busy, isFalse);
        expect(controller.error, isNotNull);
        expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('profile-card-protected')),
          findsOneWidget,
        );
      } else if (failure == 'restore') {
        expect(controller.server?.id, 'server');
        expect(store.state.profileId, 'protected');
        expect(controller.restoringSavedLineup, isTrue);
        expect(find.byType(LineupRestoreView), findsOneWidget);
        expect(find.byType(UpstreamOnboardingView), findsNothing);
        plex.scanGate.complete(const PlexLibraryScan(items: []));
        await tester.pumpAndSettle();
        expect(controller.busy, isFalse);
        expect(find.byKey(const Key('profile-pin-sheet')), findsNothing);
      } else {
        await tester.pumpAndSettle();
        expect(store.state.profileId, 'protected');
        expect(controller.busy, isFalse);
        expect(controller.error, isNull);
        expect(find.byKey(const Key('profile-pin-sheet')), findsNothing);
        expect(controller.stage, SetupStage.channelSetup);
        expect(find.byType(UpstreamOnboardingView), findsNothing);
        expect(find.text('Choose libraries'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('single-profile server picker exposes quiet Sign out', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.servers,
        profiles: const [
          PlexHomeUser(id: 'one', name: 'One', protected: false),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: LineupCanvas.builder,
        home: UpstreamOnboardingView(
          controller: controller,
          onSelectProfile: controller.selectProfile,
          onSelectServer: (server) async {
            await controller.selectServer(server);
            return controller.error == null;
          },
          onLogout: () async {},
          onRequestLogout: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No servers found'), findsOneWidget);
    expect(find.text('Refresh servers'), findsOneWidget);
    final signOut = find.widgetWithText(TextButton, 'Sign out');
    expect(signOut, findsOneWidget);
    expect(tester.widget<TextButton>(signOut).onPressed, isNotNull);
    controller.fixtureActor.present(LineupPresentation(busy: true));
    controller.notifyListeners();
    await tester.pump();
    expect(tester.widget<TextButton>(signOut).onPressed, isNull);
    controller.fixtureActor.present(LineupPresentation(busy: false));
    controller.notifyListeners();
    await tester.pump();
    expect(tester.widget<TextButton>(signOut).onPressed, isNotNull);
    expect(find.text('Switch profile'), findsNothing);
  });

  testWidgets(
    'onboarding reflows at the two floor-constrained desktop windows',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final window in const [Size(1280, 720), Size(1366, 768)]) {
        tester.view.physicalSize = window;
        for (final stage in [
          SetupStage.welcome,
          SetupStage.linking,
          SetupStage.profiles,
          SetupStage.servers,
        ]) {
          final controller = FixtureController(
            scenario: LineupScenario(
              settings: const LineupSettings(reduceMotion: true),
              stage: stage,
              profiles: const [
                PlexHomeUser(
                  id: 'guest',
                  name: 'Synthetic guest profile',
                  protected: false,
                ),
              ],
              servers: const [
                PlexServer(
                  id: 'server',
                  name: 'Synthetic local server',
                  connections: [],
                ),
              ],
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              builder: LineupCanvas.builder,
              home: UpstreamOnboardingView(
                controller: controller,
                onSelectProfile: controller.selectProfile,
                onSelectServer: (server) async {
                  await controller.selectServer(server);
                  return controller.error == null;
                },
                onLogout: () async {},
                openBrowser: () async {},
              ),
            ),
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('onboarding-content')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull, reason: '$window $stage');
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      }
    },
  );

  testWidgets('first-run focused tasks use a centred 1040 canvas column', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(3440, 1440);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final stage in [
      SetupStage.linking,
      SetupStage.profiles,
      SetupStage.servers,
      SetupStage.welcome,
    ]) {
      final controller = FixtureController(
        scenario: LineupScenario(stage: stage),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: LineupCanvas.builder,
          home: UpstreamOnboardingView(
            controller: controller,
            onSelectProfile: controller.selectProfile,
            onSelectServer: (server) async {
              await controller.selectServer(server);
              return controller.error == null;
            },
            onLogout: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (stage == SetupStage.welcome) {
        expect(find.byType(LineupTopBar), findsNothing);
      } else {
        final column = find.byKey(const ValueKey('onboarding-content'));
        expect(tester.getSize(column).width, 1040);
        expect(tester.getRect(column).center.dx, closeTo(1720, .001));
        expect(find.byType(LineupTopBar), findsOneWidget);
        expect(find.byTooltip('Open Lineup menu'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  Future<void> show(
    WidgetTester tester,
    LineupController controller, {
    Future<void> Function()? browser,
    Future<void> Function()? requestLogout,
    bool accountOrigin = false,
    bool isTv = false,
    DeviceProfile? profile,
    double textScale = 1,
    LineupThemeName themeName = LineupThemeName.emberSteel,
  }) async {
    final device = profile ?? profileFor(isTv);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: DeviceProfileScope(
            profile: device,
            child: LineupCanvas(
              reduceMotion: controller.settings.reduceMotion,
              child: child!,
            ),
          ),
        ),
        theme: LineupTheme.forName(
          themeName,
          largeFocusIndicators: controller.settings.largeFocusIndicators,
          formFactor: device.formFactor,
        ),
        home: UpstreamOnboardingView(
          controller: controller,
          onSelectProfile: controller.selectProfile,
          onSelectServer: (server) async {
            await controller.selectServer(server);
            return controller.error == null;
          },
          onLogout: () async {},
          openBrowser: browser ?? () async {},
          onRequestLogout: requestLogout,
          accountOrigin: accountOrigin,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  for (final stage in [
    SetupStage.profiles,
    SetupStage.servers,
    SetupStage.welcome,
  ]) {
    for (final withError in [true, false]) {
      testWidgets(
        'credential recovery appears only within the $stage error surface '
        '${withError ? 'with' : 'without'} another error',
        (tester) async {
          const error = 'Synthetic selection failure';
          const notice = 'Synthetic credential recovery notice';
          final controller = _AuthorizationController(
            scenario: LineupScenario(
              stage: stage,
              error: withError ? error : null,
            ),
            profileCredentialRecoveryNotice: notice,
          );
          addTearDown(controller.dispose);
          await show(tester, controller);
          final shown = stage != SetupStage.welcome;
          final text = withError ? '$error\n$notice' : notice;
          expect(find.text(text), shown ? findsOneWidget : findsNothing);
          expect(
            find.textContaining(notice),
            shown ? findsOneWidget : findsNothing,
          );
          if (shown) {
            final semantics = tester.widget<Semantics>(
              find.ancestor(
                of: find.text(text),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      widget.properties.liveRegion == true,
                ),
              ),
            );
            expect(semantics.properties.liveRegion, isTrue);
          }
        },
      );
    }
  }

  testWidgets('credential recovery appears alone on the PIN surface', (
    tester,
  ) async {
    const notice = 'Synthetic credential recovery notice';
    final controller = _AuthorizationController(
      scenario: const LineupScenario(
        stage: SetupStage.profiles,
        profiles: [
          PlexHomeUser(id: 'protected', name: 'Protected', protected: true),
        ],
      ),
      profileCredentialRecoveryNotice: notice,
    );
    addTearDown(controller.dispose);
    await show(tester, controller);
    expect(find.text(notice), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile-card-protected')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    final status = tester.widget<Semantics>(
      find.byKey(const Key('profile-pin-error')),
    );
    expect(status.properties.liveRegion, isTrue);
    expect(status.properties.label, notice);
  });

  testWidgets(
    'NAV-I2 onboarding roots are side-effect-free and pickers cancel',
    (tester) async {
      final root = FixtureController(
        scenario: const LineupScenario(stage: SetupStage.profiles),
      );
      addTearDown(root.dispose);
      await show(tester, root, isTv: true);
      final rootState = tester.state<UpstreamOnboardingViewState>(
        find.byType(UpstreamOnboardingView),
      );
      expect(rootState.handleBack(), isFalse);
      expect(root.stage, SetupStage.profiles);

      await tester.pumpWidget(const SizedBox.shrink());
      final cancellable = _ServerController(
        scenario: const LineupScenario(
          stage: SetupStage.servers,
          server: PlexServer(id: 'server', name: 'Server', connections: []),
          servers: [PlexServer(id: 'server', name: 'Server', connections: [])],
          profiles: [
            PlexHomeUser(id: 'profile', name: 'Profile', protected: false),
          ],
          serverSelectionOrigin: SetupStage.ready,
        ),
      );
      addTearDown(cancellable.dispose);
      await show(tester, cancellable, isTv: true);
      final state = tester.state<UpstreamOnboardingViewState>(
        find.byType(UpstreamOnboardingView),
      );
      expect(state.handleBack(), isTrue);
      expect(cancellable.stage, SetupStage.ready);
      expect(cancellable.serverSelectionCanCancel, isFalse);
    },
  );

  testWidgets('TV PIN Back reveals the invoking profile in a scrolling grid', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.75;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = _AuthorizationController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profiles: [
          for (var index = 0; index < 15; index++)
            PlexHomeUser(
              id: 'viewer-$index',
              name: 'Viewer ${index + 1}',
              protected: index == 14,
            ),
        ],
      ),
    );
    await tester.pumpWidget(
      UiFixture(controller: controller, profile: tvProfile).build(),
    );
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(TextButton, 'Viewer 15');
    final focus = tester.widget<TextButton>(tile).focusNode!;
    final scrollView = find
        .ancestor(of: tile, matching: find.byType(SingleChildScrollView))
        .first;
    final ring = find.byKey(const ValueKey('tv-profile-focus-ring'));
    for (var row = 0; row < 7; row++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(focus.hasPrimaryFocus, isTrue);
    expect(
      tester.getRect(scrollView).intersect(tester.getRect(ring)),
      tester.getRect(ring),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(tile).focusNode!.hasPrimaryFocus, isTrue);
    expect(
      tester.getRect(scrollView).intersect(tester.getRect(ring)),
      tester.getRect(ring),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('NAV-I2 submitting PIN Back is claimed by the PIN owner', (
    tester,
  ) async {
    final controller = _PinController(
      scenario: const LineupScenario(
        stage: SetupStage.profiles,
        profiles: [
          PlexHomeUser(id: 'profile', name: 'Protected', protected: true),
        ],
      ),
    )..submitGate = Completer<void>();
    addTearDown(controller.dispose);
    await show(tester, controller, isTv: true);
    await tester.tap(find.byKey(const ValueKey('profile-card-profile')));
    await tester.pump();
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pump();
    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    final state = tester.state<UpstreamOnboardingViewState>(
      find.byType(UpstreamOnboardingView),
    );
    expect(state.handleBack(), isTrue);
    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    controller.submitGate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('TV opens a protected profile with focus on PIN digit 1', (
    tester,
  ) async {
    final controller = _AuthorizationController(
      scenario: const LineupScenario(
        stage: SetupStage.profiles,
        profiles: [
          PlexHomeUser(
            id: 'protected',
            name: 'Protected viewer',
            protected: true,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      UiFixture(controller: controller, profile: tvProfile).build(),
    );
    await tester.pumpAndSettle();
    final profile = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Protected viewer'),
    );
    expect(profile.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Profile PIN digit 1',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpad4);
    await tester.pumpAndSettle();

    expect(controller.selections, ['profile:1234']);
  });

  testWidgets('TV PIN keypad takes focus from persistent onboarding controls', (
    tester,
  ) async {
    final controller = _AuthorizationController(
      scenario: const LineupScenario(
        stage: SetupStage.profiles,
        profiles: [
          PlexHomeUser(
            id: 'protected',
            name: 'Protected viewer',
            protected: true,
          ),
          PlexHomeUser(id: 'open', name: 'Open viewer', protected: false),
        ],
      ),
    );
    await tester.pumpWidget(
      UiFixture(controller: controller, profile: tvProfile).build(),
    );
    await tester.pumpAndSettle();

    final settings = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Settings'),
    );
    settings.focusNode!.requestFocus();
    await tester.pump();
    expect(settings.focusNode!.hasPrimaryFocus, isTrue);

    await tester.tap(find.widgetWithText(TextButton, 'Protected viewer'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Profile PIN digit 1',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final progress = tester.widget<Semantics>(
      find.byKey(const Key('profile-pin-progress')),
    );
    expect(progress.properties.label, '1 of 4 digits entered');

    // No arrow stops on the keypad as a whole, which would show no focus.
    final keypad = tester
        .widget<Focus>(find.byKey(const Key('profile-pin-keyboard-owner')))
        .focusNode!;
    for (final route in [
      [LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp],
      [LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight],
    ]) {
      final digit = tester.widget<Focus>(
        find
            .descendant(
              of: find.byKey(const Key('profile-pin-sheet')),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Focus &&
                    widget.focusNode?.debugLabel == 'Profile PIN digit 1',
              ),
            )
            .first,
      );
      digit.focusNode!.requestFocus();
      await tester.pump();
      for (final key in [
        ...route,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(keypad.hasPrimaryFocus, isFalse, reason: '$route, $key');
      }
    }
  });

  testWidgets('NAV-I2 desktop picker ignores non-Back navigation keys', (
    tester,
  ) async {
    final cases = [
      (
        stage: SetupStage.profiles,
        scenario: const LineupScenario(
          stage: SetupStage.profiles,
          profiles: [
            PlexHomeUser(id: 'profile', name: 'Profile', protected: false),
          ],
          profileSelectionOrigin: SetupStage.ready,
        ),
      ),
      (
        stage: SetupStage.servers,
        scenario: const LineupScenario(
          stage: SetupStage.servers,
          servers: [PlexServer(id: 'server', name: 'Server', connections: [])],
          serverSelectionOrigin: SetupStage.ready,
        ),
      ),
    ];

    for (final testCase in cases) {
      final controller = FixtureController(scenario: testCase.scenario);
      addTearDown(controller.dispose);
      await show(tester, controller);
      final navigation = tester
          .widgetList<Focus>(find.byType(Focus))
          .firstWhere(
            (focus) => focus.focusNode?.debugLabel == 'Onboarding navigation',
          )
          .focusNode!;
      navigation.requestFocus();
      await tester.pump();

      for (final key in [
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.keyX,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
      expect(controller.stage, testCase.stage);
      expect(
        testCase.stage == SetupStage.profiles
            ? controller.profileSelectionCanCancel
            : controller.serverSelectionCanCancel,
        isTrue,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.stage, SetupStage.ready);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('NAV-I2 Back retries failed secure linking cancellation', (
    tester,
  ) async {
    final plex = _BackLinkPlex();
    final controller = LineupController(
      store: MemoryAppStore(),
      credentials: MemoryCredentialStore(accountToken: 'account-token'),
      plex: plex,
      pinPollInterval: const Duration(hours: 1),
    );
    addTearDown(controller.dispose);
    await controller.startLinking();
    final browser = Completer<void>();
    await show(tester, controller, browser: () => browser.future);
    await tester.tap(find.text('Open browser'));
    await tester.pump();

    final state = tester.state<UpstreamOnboardingViewState>(
      find.byType(UpstreamOnboardingView),
    );
    plex.cancelGate = Completer<void>();
    expect(state.handleBack(), isTrue);
    expect(state.handleBack(), isTrue);
    await plex.cancelStarted.future;
    expect(plex.cancelCalls, 1);
    browser.complete();
    plex.cancelGate!.complete();
    await tester.pumpAndSettle();
    expect(controller.stage, SetupStage.linking);
    expect(controller.secureCancellationRequired, isTrue);

    plex.failCancellation = false;
    expect(state.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(plex.cancelCalls, 2);
    expect(controller.stage, SetupStage.welcome);
  });

  testWidgets(
    'injected TV capability controls onboarding traversal on desktop',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final controller = FixtureController(
        scenario: const LineupScenario(stage: SetupStage.welcome),
      );
      addTearDown(controller.dispose);

      try {
        await show(tester, controller, isTv: true);

        final navigation = tester
            .widgetList<Focus>(find.byType(Focus))
            .firstWhere(
              (focus) => focus.focusNode?.debugLabel == 'Onboarding navigation',
            );
        expect(navigation.skipTraversal, isTrue);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  for (final themeName in LineupThemeName.values) {
    for (final tv in [false, true]) {
      testWidgets(
        'Current badge follows actual profile focus: $themeName TV=$tv',
        (tester) async {
          const active = PlexHomeUser(
            id: 'active',
            name: 'Active viewer',
            protected: true,
            admin: true,
            restricted: true,
          );
          const other = PlexHomeUser(
            id: 'other',
            name: 'Other viewer',
            protected: false,
          );
          final controller = FixtureController(
            scenario: const LineupScenario(
              stage: SetupStage.profiles,
              profile: active,
              profiles: [active, other],
            ),
          );
          final strategy = FocusManager.instance.highlightStrategy;
          try {
            FocusManager.instance.highlightStrategy =
                FocusHighlightStrategy.alwaysTouch;
            await show(tester, controller, isTv: tv, themeName: themeName);
            final activeButton = find.widgetWithText(
              TextButton,
              'Active viewer',
            );
            final otherButton = find.widgetWithText(TextButton, 'Other viewer');
            final node = tester.widget<TextButton>(activeButton).focusNode!;
            final otherNode = tester.widget<TextButton>(otherButton).focusNode!;
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            otherNode.requestFocus();
            await tester.pumpAndSettle();
            final current = find.text('Current');
            final element = tester.element(current);
            final base = LineupTheme.of(element);
            Color ink(String label) => tester
                .widget<RichText>(
                  find.descendant(
                    of: find.text(label),
                    matching: find.byType(RichText),
                  ),
                )
                .text
                .style!
                .color!;
            expect(ink('Current'), base.progressFill);
            node.requestFocus();
            await tester.pumpAndSettle();
            expect(node.hasPrimaryFocus, isTrue);
            expect(
              FocusManager.instance.highlightMode,
              FocusHighlightMode.touch,
            );
            final focused = LineupTheme.of(tester.element(current));
            expect(ink('Current'), base.progressFill);
            expect(ink('Admin'), focused.secondaryText);
            expect(ink('Restricted'), focused.secondaryText);
            expect(tester.element(current), same(element));
            otherNode.requestFocus();
            await tester.pumpAndSettle();
            expect(ink('Current'), base.progressFill);
            expect(tester.element(current), same(element));
            expect(
              tester.widget<TextButton>(activeButton).focusNode,
              same(node),
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            controller.dispose();
            FocusManager.instance.highlightStrategy = strategy;
          }
        },
      );
    }
  }

  testWidgets('returning profiles expose active selection and a Back action', (
    tester,
  ) async {
    const active = PlexHomeUser(
      id: 'active',
      name: 'Active viewer',
      protected: false,
    );
    const other = PlexHomeUser(
      id: 'other',
      name: 'Other viewer',
      protected: false,
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profile: active,
        profiles: const [active, other],
        profileSelectionOrigin: SetupStage.ready,
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);
    for (final (name, selected) in [
      ('Active viewer', true),
      ('Other viewer', false),
    ]) {
      final node = tester.getSemantics(find.widgetWithText(TextButton, name));
      expect(
        node.getSemanticsData().flagsCollection.isSelected,
        selected ? ui.Tristate.isTrue : ui.Tristate.isFalse,
      );
    }
    expect(find.widgetWithText(TextButton, 'Back'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Cancel'), findsNothing);
    final avatars = find.byType(LineupProfileAvatar);
    expect(
      tester.getTopLeft(avatars.first).dy,
      tester.getTopLeft(avatars.last).dy,
    );
  }, semanticsEnabled: true);

  const tvFocusColors = {
    LineupThemeName.emberSteel: Color(0xFFE9DCC3),
    LineupThemeName.slatePine: Color(0xFFD3DECF),
    LineupThemeName.swiss: Color(0xFFC6EEDB),
    LineupThemeName.directv: Color(0xFFFFCC00),
  };
  for (final (theme, largeFocus, reduceMotion) in [
    for (final theme in tvFocusColors.keys) ...[
      (theme, false, false),
      (theme, true, false),
    ],
    (LineupThemeName.emberSteel, false, true),
  ]) {
    testWidgets(
      'TV profile ring follows ${theme.name} and reserves space (large=$largeFocus, reduced=$reduceMotion)',
      (tester) async {
        final controller = FixtureController(
          scenario: LineupScenario(
            stage: SetupStage.profiles,
            settings: LineupSettings(
              theme: theme,
              largeFocusIndicators: largeFocus,
              reduceMotion: reduceMotion,
            ),
            profiles: const [
              PlexHomeUser(id: 'one', name: 'First viewer', protected: false),
              PlexHomeUser(id: 'two', name: 'Second viewer', protected: false),
            ],
          ),
        );
        addTearDown(controller.dispose);

        await show(tester, controller, isTv: true, themeName: theme);
        await tester.pumpAndSettle();
        final firstName = find.text('First viewer');
        final secondName = find.text('Second viewer');
        final firstOrigin = tester.getTopLeft(firstName);
        final secondOrigin = tester.getTopLeft(secondName);
        final ring = find.byKey(const ValueKey('tv-profile-focus-ring'));
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: ring,
                        matching: find.byType(DecoratedBox),
                      ),
                    )
                    .decoration
                as BoxDecoration;
        final roles = LineupTheme.of(tester.element(firstName));
        final stroke = largeFocus ? 5.0 : 3.0;
        expect(decoration.color, roles.deepBackground);
        expect(decoration.border!.top.width, stroke);
        expect(roles.focusedSurface, tvFocusColors[theme]);
        expect(decoration.border!.top.color, tvFocusColors[theme]);
        final avatarSize = reduceMotion ? 120.0 : 120 * 1.08;
        expect(
          tester.getSize(ring).width,
          closeTo(avatarSize + 8 + 2 * stroke, .001),
        );
        expect(
          (firstOrigin.dy - tester.getBottomLeft(ring).dy) /
              LineupCanvas.scaleOf(tester.element(firstName)),
          greaterThanOrEqualTo(16 - .001),
        );
        expect(tester.widget<Text>(firstName).style!.color, roles.primaryText);
        expect(
          tester.widget<Text>(secondName).style!.color,
          roles.secondaryText.withValues(alpha: .8),
        );
        expect(
          tester.getSize(find.byType(LineupProfileAvatar).first).width,
          120,
        );
        final avatarTransform = find
            .ancestor(
              of: find.byType(LineupProfileAvatar).first,
              matching: find.byType(Transform),
            )
            .first;
        expect(
          tester.widget<Transform>(avatarTransform).transform.entry(0, 0),
          closeTo(reduceMotion ? 1 : 1.08, .001),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(firstName), firstOrigin);
        expect(tester.getTopLeft(secondName), secondOrigin);
        expect(tester.widget<Text>(secondName).style!.color, roles.primaryText);
        expect(
          tester.widget<Text>(firstName).style!.color,
          roles.secondaryText.withValues(alpha: .8),
        );
      },
    );
  }

  testWidgets('profile card clamp accepts a sub-pixel width constraint', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profiles: const [
          PlexHomeUser(id: 'profile', name: 'Profile', protected: false),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: LineupCanvas.builder,
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 0.5,
            child: UpstreamOnboardingView(
              controller: controller,
              onSelectProfile: controller.selectProfile,
              onSelectServer: (server) async {
                await controller.selectServer(server);
                return controller.error == null;
              },
              onLogout: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final errors = <Object>[];
    Object? error = tester.takeException();
    while (error != null) {
      errors.add(error);
      error = tester.takeException();
    }
    expect(
      errors,
      everyElement(
        isA<FlutterError>().having(
          (error) => error.toString(),
          'message',
          contains('overflowed'),
        ),
      ),
    );
  });

  testWidgets(
    'Android transfers remote focus from welcome to PIN actions',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = LineupController(
        store: MemoryAppStore(),
        credentials: MemoryCredentialStore(),
        plex: _PinPollingPlex(
          PlexPin(
            id: 71,
            code: 'REMOTE',
            expiresAt: DateTime.now().add(const Duration(minutes: 4)),
          ),
        ),
      );
      addTearDown(controller.dispose);
      var browserCalls = 0;
      await show(
        tester,
        controller,
        browser: () async {
          browserCalls++;
          throw StateError('No browser on this synthetic TV.');
        },
        isTv: true,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(controller.stage, SetupStage.linking);
      expect(find.text('REMOTE'), findsOneWidget);
      final browser = find.widgetWithText(FilledButton, 'Open on this TV');
      expect(tester.widget<FilledButton>(browser).focusNode!.hasFocus, isTrue);
      expect(find.text('Copy code'), findsNothing);
      expect(
        find.bySemanticsLabel(
          'Open plex.tv/link in a browser on this TV, if available.',
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(browserCalls, 1);
      expect(find.textContaining('Couldn’t open your browser'), findsOneWidget);
      expect(find.text('REMOTE'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(find.text('Copy code'), findsNothing);
      await controller.cancelLinking();
    },
    semanticsEnabled: true,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('explicit browser failure retains complete code and QR', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.linking,
        activePin: PlexPin(
          id: 7,
          code: 'ABCDEF',
          expiresAt: DateTime.now().add(const Duration(minutes: 4)),
        ),
      ),
    );
    addTearDown(controller.dispose);
    var calls = 0;
    await show(
      tester,
      controller,
      browser: () async {
        calls++;
        throw StateError('Synthetic launcher failure');
      },
    );
    expect(calls, 0);
    expect(find.text('ABCDEF'), findsOneWidget);
    await tester.tap(find.text('Open browser'));
    await tester.pump();
    expect(calls, 1);
    expect(find.textContaining('Couldn’t open your browser'), findsOneWidget);
    expect(find.text('ABCDEF'), findsOneWidget);
    expect(controller.activePin?.id, 7);
    expect(controller.stage, SetupStage.linking);
  });

  testWidgets('late launcher completion cannot write into another attempt', (
    tester,
  ) async {
    final pending = Completer<void>();
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.linking,
        activePin: PlexPin(
          id: 1,
          code: 'FIRST',
          expiresAt: DateTime.now().add(const Duration(minutes: 4)),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller, browser: () => pending.future);
    await tester.tap(find.text('Open browser'));
    controller.fixtureActor.present(
      LineupPresentation(
        pin: (
          PlexPin(
            id: 2,
            code: 'SECOND',
            expiresAt: DateTime.now().add(const Duration(minutes: 4)),
          ),
        ),
      ),
    );
    pending.completeError(StateError('Obsolete launcher failure'));
    await tester.pump();
    expect(find.textContaining('Couldn’t open your browser'), findsNothing);
    expect(find.text('SECOND'), findsOneWidget);
  });

  testWidgets(
    'a new linking attempt can launch while the old browser call is pending',
    (tester) async {
      final first = Completer<void>();
      final second = Completer<void>();
      final controller = FixtureController(
        scenario: LineupScenario(
          stage: SetupStage.linking,
          activePin: PlexPin(
            id: 1,
            code: 'FIRST',
            expiresAt: DateTime.now().add(const Duration(minutes: 4)),
          ),
        ),
      );
      addTearDown(controller.dispose);
      var calls = 0;
      await show(
        tester,
        controller,
        browser: () => ++calls == 1 ? first.future : second.future,
      );
      await tester.tap(find.text('Open browser'));
      controller.fixtureActor.present(
        LineupPresentation(
          pin: (
            PlexPin(
              id: 2,
              code: 'SECOND',
              expiresAt: DateTime.now().add(const Duration(minutes: 4)),
            ),
          ),
        ),
      );
      controller.notifyListeners();
      await tester.pump();
      await tester.tap(find.text('Open browser'));
      expect(calls, 2);
      first.complete();
      await tester.pump();
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Open browser'),
      );
      expect(button.onPressed, isNull);
      second.complete();
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Open browser'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets('expired code cannot launch and is replaced only explicitly', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.linking,
        activePin: PlexPin(
          id: 1,
          code: 'EXPIRED',
          expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);
    expect(find.text('Open browser'), findsNothing);
    expect(find.text('Get a new code'), findsOneWidget);
    expect(controller.activePin?.id, 1);
  });

  testWidgets('expired code has no status when renewal is blocked', (
    tester,
  ) async {
    final controller = _RenewalUnavailableController(
      scenario: LineupScenario(
        stage: SetupStage.linking,
        activePin: PlexPin(
          id: 1,
          code: 'EXPIRED',
          expiresAt: DateTime.utc(2026, 10, 15),
        ),
      ),
      clock: () => DateTime.utc(2026, 10, 16),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);

    final renew = find.widgetWithText(FilledButton, 'Get a new code');
    expect(tester.widget<FilledButton>(renew).onPressed, isNull);
    expect(find.text('Sign-in unavailable'), findsNothing);
    expect(find.byKey(const ValueKey('linking-status-dot')), findsNothing);
  });

  for (final (label, offset, expired) in [
    ('before', const Duration(seconds: -1), false),
    ('exactly at', Duration.zero, true),
    ('after', const Duration(seconds: 1), true),
  ]) {
    testWidgets('PIN clock $label expiration uses one boundary', (
      tester,
    ) async {
      final expiresAt = DateTime.utc(2026, 10, 15, 12);
      final now = expiresAt.add(offset);
      final controller = LineupController(
        store: MemoryAppStore(),
        credentials: MemoryCredentialStore(),
        plex: PlexClient(
          clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
          httpClient: testPlexHttpClient(),
        ),
        clock: () => now,
        scenario: LineupScenario(
          stage: SetupStage.linking,
          activePin: PlexPin(id: 9, code: 'CLOCK', expiresAt: expiresAt),
        ),
      );
      addTearDown(controller.dispose);

      expect(controller.pinExpired, expired);
      expect(controller.pinUsable, !expired);
      expect(controller.pinRemaining, expiresAt.difference(now));
      await show(tester, controller);

      if (expired) {
        expect(
          find.text('That code expired before sign-in finished.'),
          findsOneWidget,
        );
        expect(find.text('Get a new code'), findsOneWidget);
        expect(find.text('Open browser'), findsNothing);
      } else {
        expect(find.text('Open browser'), findsOneWidget);
        expect(find.text('Get a new code'), findsNothing);
      }
    });
  }

  testWidgets('PIN polling expires at the exact injected clock boundary', (
    tester,
  ) async {
    final expiresAt = DateTime.utc(2026, 10, 15, 12);
    final plex = _PinPollingPlex(
      PlexPin(id: 10, code: 'POLL', expiresAt: expiresAt),
    );
    final controller = LineupController(
      store: MemoryAppStore(),
      credentials: MemoryCredentialStore(),
      plex: plex,
      clock: () => expiresAt,
      pinPollInterval: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.startLinking();
    await tester.pump(const Duration(milliseconds: 1));

    expect(plex.pollCalls, 0);
    expect(plex.cancelPinCalls, 0);
    expect(controller.activePin, isNull);
    expect(controller.error, 'The Plex link code expired. Request a new code.');
    await show(tester, controller);
    expect(
      find.text('That code expired before sign-in finished.'),
      findsOneWidget,
    );
    expect(find.text('Code expired'), findsOneWidget);
    expect(find.text('Get a new code'), findsOneWidget);
    expect(find.text('Lineup could not complete that request.'), findsNothing);
    expect(find.text('Unavailable'), findsNothing);
    expect(plex.cancelPinCalls, 0);
  });

  testWidgets('real PIN expiry state is cleared by retry, cancel, and logout', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 10, 15, 12);
    final first = PlexPin(
      id: 11,
      code: 'FIRST',
      expiresAt: now.add(const Duration(seconds: 1)),
    );
    final second = PlexPin(
      id: 12,
      code: 'SECOND',
      expiresAt: now.add(const Duration(hours: 1)),
    );
    final third = PlexPin(
      id: 13,
      code: 'THIRD',
      expiresAt: now.add(const Duration(hours: 2)),
    );
    final fourth = PlexPin(
      id: 14,
      code: 'FOURTH',
      expiresAt: now.add(const Duration(hours: 3)),
    );
    final fifth = PlexPin(
      id: 15,
      code: 'FIFTH',
      expiresAt: now.add(const Duration(hours: 4)),
    );
    final sixth = PlexPin(
      id: 16,
      code: 'SIXTH',
      expiresAt: now.add(const Duration(hours: 5)),
    );
    final plex = _QueuedPinPlex([first, second, third, fourth, fifth, sixth]);
    final controller = LineupController(
      store: MemoryAppStore(),
      credentials: MemoryCredentialStore(),
      plex: plex,
      clock: () => now,
      pinPollInterval: const Duration(milliseconds: 10),
    );
    addTearDown(controller.dispose);

    Future<void> expire(PlexPin pin) async {
      now = pin.expiresAt;
      await tester.pump(const Duration(milliseconds: 11));
      expect(controller.activePin, isNull);
      expect(controller.pinExpired, isTrue);
    }

    await controller.startLinking();
    await tester.pump();
    await expire(first);
    await show(tester, controller);
    expect(controller.pinExpired, isTrue);
    expect(
      find.text('That code expired before sign-in finished.'),
      findsOneWidget,
    );
    expect(find.text('Code expired'), findsOneWidget);

    await tester.ensureVisible(find.text('Get a new code'));
    await tester.pump();
    await tester.tap(find.text('Get a new code'));
    await tester.pump();
    expect(controller.activePin?.id, second.id);
    expect(controller.pinUsable, isTrue);
    expect(controller.pinExpired, isFalse);
    expect(
      find.text('That code expired before sign-in finished.'),
      findsNothing,
    );
    expect(find.text('Code expired'), findsNothing);
    expect(find.text('SECOND'), findsOneWidget);

    await controller.startLinking();
    await tester.pump();
    expect(controller.activePin?.id, third.id);
    await expire(third);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.stage, SetupStage.welcome);
    expect(controller.pinExpired, isFalse);

    await controller.startLinking();
    await tester.pump();
    expect(controller.activePin?.id, fourth.id);
    await expire(fourth);
    expect(controller.pinExpired, isTrue);

    expect(await controller.logout(), isTrue);
    expect(controller.pinExpired, isFalse);

    await controller.startLinking();
    await tester.pump();
    expect(controller.activePin?.id, fifth.id);
    await expire(fifth);
    plex.failNextCreate = true;
    await controller.startLinking();
    await tester.pump();
    expect(controller.activePin, isNull);
    expect(controller.pinExpired, isFalse);

    await controller.startLinking();
    await tester.pump();
    expect(controller.activePin?.id, sixth.id);
    expect(controller.pinExpired, isFalse);

    plex.failNextPoll = true;
    await tester.pump(const Duration(milliseconds: 11));
    await tester.pumpAndSettle();
    expect(controller.activePin, isNull);
    expect(controller.pinExpired, isFalse);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(
      find.text('That code expired before sign-in finished.'),
      findsNothing,
    );
    await controller.cancelLinking();
  });

  testWidgets('U server status precedes its button and footer spans list', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = _ServerController(
      scenario: const LineupScenario(
        stage: SetupStage.servers,
        servers: [
          PlexServer(
            id: 'one',
            name: 'Synthetic server',
            owned: true,
            connections: [],
          ),
        ],
      ),
    )..unreachable = 'one';
    addTearDown(controller.dispose);
    await show(tester, controller, requestLogout: () async {});
    await tester.pumpAndSettle();
    final status = tester.getRect(find.text('Unreachable'));
    final action = tester.getRect(find.widgetWithText(OutlinedButton, 'Retry'));
    expect(status.right, lessThan(action.left));
    expect(status.center.dy, closeTo(action.center.dy, .1));
    expect(
      tester.widget<Text>(find.text('Unreachable')).style?.color,
      Theme.of(tester.element(find.text('Unreachable'))).colorScheme.error,
    );
    expect(
      tester.getTopLeft(find.text('Refresh servers')).dx,
      lessThan(tester.getTopLeft(find.text('Sign out')).dx),
    );
    expect(find.text('Yours'), findsOneWidget);
  });

  testWidgets('slow relay status and Continue fit at narrow width and 2×', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(640, 560)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final connection = PlexConnection(
      uri: Uri.parse('https://example.invalid'),
      local: false,
      relay: true,
      latency: const Duration(milliseconds: 1200),
    );
    final server = PlexServer(
      id: 'relay',
      name: 'Synthetic server',
      owned: true,
      connections: [connection],
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.servers,
        server: server,
        connection: connection,
        servers: [server],
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller, textScale: 2);
    await tester.pumpAndSettle();

    final status = find.text('Relay · Limited · Very slow · 1200 ms');
    final action = find.widgetWithText(FilledButton, 'Continue');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    final card = find
        .ancestor(
          of: find.text('Yours'),
          matching: find.byType(GestureDetector),
        )
        .first;
    final cardRect = tester.getRect(card);
    final statusRect = tester.getRect(status);
    final actionRect = tester.getRect(action);
    expect(statusRect.left, greaterThanOrEqualTo(cardRect.left));
    expect(statusRect.right, lessThan(actionRect.left));
    expect(actionRect.right, lessThanOrEqualTo(cardRect.right));
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(action);
    await tester.pump();
    expect(controller.stage, SetupStage.channelSetup);
  });

  for (final (size, tv, textScale) in [
    (const Size(1280, 720), false, 1.0),
    (const Size(1920, 1080), false, 1.0),
    (const Size(1920, 1080), false, 1.5),
    (const Size(1920, 1080), true, 1.0),
    (const Size(1920, 1080), true, 1.3),
  ]) {
    for (final state in ['fresh', 'near expiry', 'expired', 'failed']) {
      testWidgets(
        'Sign-in panels and actions $state TV=$tv $size ×$textScale',
        (tester) async {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final now = DateTime.utc(2026, 10, 15, 12);
          final controller = FixtureController(
            clock: () => now,
            scenario: LineupScenario(
              stage: SetupStage.linking,
              settings: const LineupSettings(reduceMotion: true),
              activePin: PlexPin(
                id: 1,
                code: 'ABCD',
                expiresAt: now.add(
                  Duration(
                    seconds: state == 'expired'
                        ? -1
                        : state == 'near expiry'
                        ? 15
                        : 240,
                  ),
                ),
              ),
              error: state == 'failed' ? 'Synthetic safe Plex failure.' : null,
            ),
          );
          addTearDown(controller.dispose);
          await show(tester, controller, isTv: tv, textScale: textScale);
          await tester.pumpAndSettle();
          expect(
            find.text(
              'Use whichever is easier. Lineup continues by itself once you have signed in.',
            ),
            findsOneWidget,
          );
          expect(find.text('With your phone'), findsOneWidget);
          expect(find.text('On another device'), findsOneWidget);
          expect(find.text('or'), findsNothing);
          final phone = tester.getRect(
            find.byKey(const ValueKey('linking-phone-panel')),
          );
          final device = tester.getRect(
            find.byKey(const ValueKey('linking-device-panel')),
          );
          expect(phone.width, closeTo(device.width, .1));
          expect(phone.height, closeTo(device.height, .1));
          expect(phone.right, lessThan(device.left));
          expect(phone.top, closeTo(device.top, .1));

          final viewport = tester.getRect(find.byType(SingleChildScrollView));
          void expectOnScreen(Finder finder) {
            expect(finder, findsOneWidget);
            final rect = tester.getRect(finder);
            expect(rect.left, greaterThanOrEqualTo(viewport.left));
            expect(rect.top, greaterThanOrEqualTo(viewport.top));
            expect(rect.right, lessThanOrEqualTo(viewport.right));
            expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
          }

          expectOnScreen(find.widgetWithText(TextButton, 'Cancel'));
          if (state == 'fresh' || state == 'near expiry') {
            expectOnScreen(
              find.widgetWithText(
                FilledButton,
                tv ? 'Open on this TV' : 'Open browser',
              ),
            );
            final time = state == 'fresh' ? '4:00' : '0:15';
            expectOnScreen(
              find.text('Waiting for sign-in · the code expires in $time'),
            );
            expect(find.text('Copy code'), tv ? findsNothing : findsOneWidget);
            expect(find.text('Scan with your camera'), findsOneWidget);
            if (tv) {
              expect(
                FocusManager.instance.primaryFocus?.debugLabel,
                'Retry secure cancellation',
              );
            }
          } else {
            expectOnScreen(find.widgetWithText(FilledButton, 'Get a new code'));
            // Nothing is happening, so the footer says nothing.
            final footer = find.byKey(const ValueKey('linking-footer'));
            expect(
              tester
                  .widgetList<Text>(
                    find.descendant(of: footer, matching: find.byType(Text)),
                  )
                  .map((text) => text.data),
              ['Cancel'],
            );
            expect(
              find.byKey(const ValueKey('linking-status-dot')),
              findsNothing,
            );
            if (state == 'expired') {
              expect(find.text('Code expired'), findsOneWidget);
            }
            expect(
              find.textContaining(
                RegExp('(new|fresh) code'),
                findRichText: true,
              ),
              findsOneWidget,
              reason: 'the button alone',
            );
            expect(
              find.text(
                state == 'expired'
                    ? 'That code expired before sign-in finished.'
                    : 'Synthetic safe Plex failure.',
              ),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final size in const [
    Size(360, 640),
    Size(360, 800),
    Size(412, 915),
    Size(800, 360),
    Size(800, 1280),
  ]) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      testWidgets('the sign-in page stays put when polling drops the code at '
          '$size, text $textScale', (tester) async {
        final phone = size.shortestSide < 600;
        await tester.runAsync(loadPinnedTestFonts);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        tester.view.display
          ..devicePixelRatio = 1
          ..size = size;
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.reset);
        for (final (code, expires) in [
          // Narrow letters leave room for Copy code beside them where wide
          // ones don't.
          for (final code in ['IIII', 'MWQ8', 'WWWW'])
            for (final expires in [true, false]) (code, expires),
        ]) {
          var now = DateTime.utc(2026, 10, 15, 12);
          final plex = _SwitchedPollPlex(
            PlexPin(
              id: 10,
              code: code,
              expiresAt: now.add(const Duration(minutes: 4)),
            ),
          );
          final controller = LineupController(
            store: MemoryAppStore(),
            credentials: MemoryCredentialStore(),
            plex: plex,
            clock: () => now,
            pinPollInterval: const Duration(seconds: 1),
          );
          await controller.startLinking();
          await show(
            tester,
            controller,
            profile: const DeviceProfile(
              host: TargetPlatform.android,
              formFactor: FormFactor.handheld,
            ),
            textScale: textScale,
          );
          await tester.pump();
          Map<String, Offset> places() => {
            'title': tester.getTopLeft(find.text('Sign in to Plex')),
            'slot': tester.getCenter(
              find.byKey(const ValueKey('linking-code-slot')),
            ),
            'button': tester.getTopLeft(
              find.byWidgetPredicate((widget) => widget is FilledButton),
            ),
            'Cancel': tester.getTopLeft(find.text('Cancel')),
          };
          void expectPlaces(Map<String, Offset> before) {
            for (final MapEntry(:key, :value) in places().entries) {
              expect(
                (value - before[key]!).distance,
                lessThan(.01),
                reason: '$code $key',
              );
            }
          }

          final dot = find.byKey(const ValueKey('linking-status-dot'));
          expect(dot, findsOneWidget);
          final working = places();
          expect(
            find.textContaining('Copy code'),
            findsNWidgets(phone ? 2 : 1),
          );
          if (expires) {
            now = now.add(const Duration(minutes: 5));
          } else {
            plex.failure = 'offline';
          }
          await tester.pump(const Duration(seconds: 2));
          await tester.pump();

          expect(controller.activePin, isNull);
          final problem = find.text(
            expires
                ? 'That code expired before sign-in finished.'
                : 'Lineup could not connect to Plex. Check your connection.',
          );
          expect(problem, findsOneWidget);
          expect(find.text('Get a new code'), findsOneWidget);
          expect(find.textContaining('Waiting for'), findsNothing);
          expect(find.text('Sign-in unavailable'), findsNothing);
          expect(dot, findsNothing);
          expect(find.textContaining('Copy code'), findsNothing);
          // The code that keeps the space is neither seen nor spoken.
          expect(find.text(code), findsNothing);
          expect(find.bySemanticsLabel(RegExp('Plex link code')), findsNothing);
          expectPlaces(working);
          if (phone) {
            expect(
              tester.getCenter(problem).dy,
              closeTo(working['slot']!.dy, .01),
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      });
    }
  }

  for (final (device, size) in const [
    ('phone', Size(412, 915)),
    ('narrow tablet', Size(800, 1280)),
    ('wide tablet', Size(1280, 800)),
    ('desktop', Size(1280, 800)),
    ('TV', Size(1920, 1080)),
  ]) {
    for (final dropped in [false, true]) {
      final handheld = device != 'desktop' && device != 'TV';
      testWidgets('$device ${handheld ? 'keeps' : 'clears'} the problem while '
          'secure cancellation is retried, code dropped: $dropped', (
        tester,
      ) async {
        await tester.runAsync(loadPinnedTestFonts);
        final now = DateTime.utc(2026, 10, 15, 12);
        final plex = _SwitchedPollPlex(
          PlexPin(
            id: 10,
            code: 'POLL',
            expiresAt: now.add(const Duration(minutes: 4)),
          ),
        );
        final credentials = _HeldCredentialStore();
        final controller = LineupController(
          store: MemoryAppStore(),
          credentials: credentials,
          plex: plex,
          clock: () => now,
          pinPollInterval: const Duration(seconds: 1),
        );
        addTearDown(controller.dispose);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        tester.view.display
          ..devicePixelRatio = 1
          ..size = size;
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.reset);
        await controller.startLinking();
        await show(
          tester,
          controller,
          isTv: device == 'TV',
          profile: handheld
              ? const DeviceProfile(
                  host: TargetPlatform.android,
                  formFactor: FormFactor.handheld,
                )
              : null,
        );
        if (dropped) {
          plex.failure = 'offline';
          await tester.pump(const Duration(seconds: 2));
          await tester.pump();
        }
        expect(controller.activePin, dropped ? isNull : isNotNull);
        const problem =
            'Lineup could not securely cancel sign-in. Check system credential storage and try again.';
        const retry = 'Retry secure cancellation';
        Future<Completer<void>> tap(String label) async {
          final result = credentials.clearing = Completer();
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump();
          expect(controller.busy, isTrue);
          return result;
        }

        // Android announces a live region when it is new or its label changes.
        ({int id, bool live}) announcement() {
          final node = tester.getSemantics(find.text(problem));
          expect(node.label, problem);
          return (
            id: node.id,
            live: node.getSemanticsData().flagsCollection.isLiveRegion,
          );
        }

        void expectNoCode() {
          expect(find.text('POLL'), findsNothing);
          expect(find.bySemanticsLabel(RegExp('Plex link code')), findsNothing);
        }

        (await tap('Cancel')).completeError(StateError('Synthetic failure'));
        await tester.pump();
        await tester.pump();
        expect(find.text(problem), findsOneWidget);
        if (handheld) expect(announcement().live, isTrue);
        expectNoCode();
        for (final succeeds in [false, true]) {
          await tester.ensureVisible(find.text(retry));
          await tester.pump();
          final button = tester.getTopLeft(find.text(retry));
          final place = tester.getRect(find.text(problem));
          final before = handheld ? announcement() : null;
          final result = await tap(retry);
          if (handheld) {
            expect(find.text(problem), findsOneWidget);
            expect(announcement(), before);
            expect(find.text('Connecting to Plex…'), findsNothing);
            expect(tester.getTopLeft(find.text(retry)), button);
            expect(
              tester
                  .widget<FilledButton>(
                    find.widgetWithText(FilledButton, retry),
                  )
                  .onPressed,
              isNull,
            );
            expect(find.text('Cancel'), findsNothing);
            expectNoCode();
          } else {
            expect(find.text(problem), findsNothing);
            expect(
              find.text('Connecting to Plex…'),
              dropped ? findsOneWidget : findsNothing,
            );
          }
          if (succeeds) break;
          result.completeError(StateError('Synthetic failure'));
          await tester.pump();
          await tester.pump();
          expect(find.text(problem), findsOneWidget);
          if (handheld) {
            // The same words in a new node, so they are spoken once more.
            expect(announcement().live, isTrue);
            expect(announcement().id, isNot(before!.id));
            expect(tester.getRect(find.text(problem)), place);
            final again = announcement();
            await tester.pump(const Duration(seconds: 2));
            expect(announcement(), again);
          }
        }
        credentials.clearing!.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.stage, SetupStage.welcome);
        expect(find.text(problem), findsNothing);
      });
    }
  }

  for (final tv in [false, true]) {
    testWidgets(
      '${tv ? 'TV' : 'desktop'} sign-in failures leave renewal to the button',
      (tester) async {
        for (final (failure, problem) in [
          (
            'network-timeout',
            'Plex did not respond in time. Check your connection.',
          ),
          (
            'offline',
            'Lineup could not connect to Plex. Check your connection.',
          ),
          (
            'rate-limited',
            'Plex is receiving too many requests. Wait a moment.',
          ),
          ('access-denied', 'Plex did not accept this sign-in.'),
          (
            'parse-error',
            'Plex returned an unavailable or malformed response.',
          ),
          ('mystery', 'Lineup could not complete Plex sign-in.'),
        ]) {
          final now = DateTime.utc(2026, 10, 15, 12);
          final controller = LineupController(
            store: MemoryAppStore(),
            credentials: MemoryCredentialStore(),
            plex: _FailedPollPlex(
              PlexPin(
                id: 10,
                code: 'POLL',
                expiresAt: now.add(const Duration(minutes: 4)),
              ),
              failure,
            ),
            clock: () => now,
            pinPollInterval: Duration.zero,
          );
          await controller.startLinking();
          await tester.pump(const Duration(milliseconds: 1));
          await show(tester, controller, isTv: tv);
          await tester.pump();

          // The shared message carries the advice; the page leaves it out.
          expect(controller.error, contains('equest a new code'));
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('linking-message-slot')),
              matching: find.text(problem),
            ),
            findsOneWidget,
            reason: failure,
          );
          expect(
            find.textContaining(RegExp('(new|fresh) code'), findRichText: true),
            findsOneWidget,
          );
          expect(find.text('Get a new code'), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      },
    );
  }

  testWidgets('linking slots stay aligned across code and failure states', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(640, 560)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.linking,
        activePin: PlexPin(
          id: 1,
          code: 'ACTIVE',
          expiresAt: DateTime.now().add(const Duration(minutes: 4)),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller, textScale: 1.75);

    Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
    final phone = rect('linking-phone-panel');
    final device = rect('linking-device-panel');
    expect(phone.left, closeTo(device.left, .1));
    expect(phone.bottom, lessThan(device.top));

    final qr = find.byKey(const ValueKey('linking-qr-slot'));
    Color? qrColor() =>
        (tester
                    .widget<Container>(
                      find
                          .descendant(of: qr, matching: find.byType(Container))
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .color;
    final subdued = LineupTheme.of(tester.element(qr)).elevatedSurface;
    expect(qrColor(), const Color(0xFFF3E8D2));
    final codeState = [
      rect('linking-code-slot'),
      rect('linking-action-slot'),
      rect('linking-qr-slot'),
      rect('linking-footer'),
    ];

    controller
      ..fixtureActor.present(
        LineupPresentation(
          pin: (
            PlexPin(
              id: 2,
              code: 'EXPIRED',
              expiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
            ),
          ),
        ),
      )
      ..fixtureActor.present(LineupPresentation(error: (null,)));
    controller.notifyListeners();
    await tester.pump();
    expect(qrColor(), subdued);
    final expiredState = [
      rect('linking-code-slot'),
      rect('linking-action-slot'),
      rect('linking-qr-slot'),
      rect('linking-footer'),
    ];

    controller
      ..fixtureActor.present(
        LineupPresentation(
          pin: (
            PlexPin(
              id: 3,
              code: 'FAILED',
              expiresAt: DateTime.now().add(const Duration(minutes: 4)),
            ),
          ),
        ),
      )
      ..fixtureActor.present(
        LineupPresentation(error: ('Synthetic safe Plex failure.',)),
      );
    controller.notifyListeners();
    await tester.pump();
    expect(qrColor(), subdued);
    final retry = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Get a new code'),
    );
    expect(retry.focusNode!.hasPrimaryFocus, isTrue);
    final failureState = [
      rect('linking-code-slot'),
      rect('linking-action-slot'),
      rect('linking-qr-slot'),
      rect('linking-footer'),
    ];

    for (var index = 0; index < codeState.length; index++) {
      expect(
        expiredState[index],
        codeState[index],
        reason: 'expired slot $index',
      );
      expect(
        failureState[index],
        codeState[index],
        reason: 'failure slot $index',
      );
    }
    expect(find.text('or'), findsNothing);
    expect(
      find.text('That code expired before sign-in finished.'),
      findsNothing,
    );
    expect(find.text('Synthetic safe Plex failure.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PIN fourth digit submits; empty Backspace retains dialog', (
    tester,
  ) async {
    final controller = _PinController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profiles: const [
          PlexHomeUser(id: 'profile', name: 'Test Profile', protected: true),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);
    await tester.tap(find.byKey(const ValueKey('profile-card-profile')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pump();
    expect(controller.submitted, ['1234']);
    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    expect(find.bySemanticsLabel('0 of 4 digits entered'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(find.byKey(const Key('profile-pin-sheet')), findsOneWidget);
    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    expect(find.bySemanticsLabel('0 of 4 digits entered'), findsOneWidget);
    expect(controller.submitted, ['1234']);
  });

  testWidgets('unexpected PIN submission failure restores focus and retry', (
    tester,
  ) async {
    final controller = _PinController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profiles: const [
          PlexHomeUser(id: 'profile', name: 'Test Profile', protected: true),
        ],
      ),
    )..throwOnSubmit = true;
    addTearDown(controller.dispose);
    await show(tester, controller);
    await tester.tap(find.byKey(const ValueKey('profile-card-profile')));
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pumpAndSettle();
    expect(controller.submitted, ['1234']);
    expect(tester.takeException(), isNull);
    expect(
      find.text('The profile could not be selected. Try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('private failure'), findsNothing);
    expect(find.textContaining('1234'), findsNothing);
    expect(find.bySemanticsLabel('Checking PIN'), findsNothing);
    expect(find.bySemanticsLabel('0 of 4 digits entered'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Profile PIN digit 1',
    );

    controller.throwOnSubmit = false;
    for (final key in [
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit1,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pumpAndSettle();
    expect(controller.submitted, ['1234', '4321']);
    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV moves focus to the first server when discovery settles', (
    tester,
  ) async {
    final plex = _ProfileRecoveryPlex('discovery', includeSecondServer: true);
    final controller = LineupController(
      store: MemoryAppStore(),
      credentials: MemoryCredentialStore(accountToken: 'synthetic-account'),
      plex: plex,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.stage, SetupStage.profiles);
    await tester.pumpWidget(
      DeviceProfileScope(
        profile: tvProfile,
        child: MaterialApp(
          builder: LineupCanvas.builder,
          home: LineupShell(
            controller: controller,
            player: FixturePlayer(),
            profile: tvProfile,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final owner = find.widgetWithText(TextButton, 'Owner');
    expect(tester.widget<TextButton>(owner).focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(plex.gatedRequestStarted, isTrue);
    expect(find.text('Choose a server'), findsNothing);
    expect(find.text('Connect'), findsNothing);

    plex.gate.complete();
    await tester.pumpAndSettle();
    expect(
      Focus.of(tester.element(find.text('Connect').first)).hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(controller.server?.id, 'server');
    expect(find.text('Choose libraries'), findsOneWidget);
  });

  for (final isTv in [false, true]) {
    testWidgets('server rows expose one full hit target (TV=$isTv)', (
      tester,
    ) async {
      final controller = _ServerController(
        scenario: const LineupScenario(
          stage: SetupStage.servers,
          servers: [
            PlexServer(
              id: 'mine',
              name: 'Media room',
              owned: true,
              connections: [],
            ),
            PlexServer(
              id: 'shared',
              name: 'Archive',
              owned: false,
              connections: [],
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await show(tester, controller, isTv: isTv);
      await tester.pumpAndSettle();
      expect(find.text('Yours'), findsOneWidget);
      expect(find.text('Shared with you'), findsOneWidget);
      expect(find.text('Not measured yet'), findsNothing);
      expect(find.text('Unreachable'), findsNothing);
      final firstAction = find.widgetWithText(OutlinedButton, 'Connect').first;
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: firstAction, matching: find.text('Connect')),
          ),
        ).hasPrimaryFocus,
        isTrue,
      );

      controller.selectionFailure =
          'No reachable connection was found for this server.';
      await tester.tap(find.text('Media room'));
      await tester.pumpAndSettle();
      expect(controller.selectCalls, 1);
      expect(find.text('Unreachable'), findsNothing);
      expect(find.text(controller.selectionFailure!), findsOneWidget);
      controller.selectionFailure = 'Server selection failed.';
      await tester.tap(find.text('Shared with you'));
      await tester.pumpAndSettle();
      expect(controller.selectCalls, 2);
      expect(find.text('Unreachable'), findsNothing);
    });
  }

  testWidgets('server action semantics follow pending and error state', (
    tester,
  ) async {
    const server = PlexServer(
      id: 'server',
      name: 'Test server',
      connections: [],
    );
    final controller = _ServerController(
      scenario: LineupScenario(
        stage: SetupStage.servers,
        servers: const [server],
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);

    // Being first in the list does not promote a server's action.
    expect(find.byType(FilledButton), findsNothing);
    expect(
      tester
          .getSemantics(find.widgetWithText(OutlinedButton, 'Connect'))
          .getSemanticsData()
          .label,
      'Connect to Test server',
    );

    final pending = Completer<void>();
    controller.pendingSelection = pending;
    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(
      tester
          .getSemantics(find.widgetWithText(OutlinedButton, 'Connecting…'))
          .getSemanticsData()
          .label,
      'Connecting…',
    );

    pending.complete();
    await tester.pump();
    controller.failSelection = true;
    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(
      tester
          .getSemantics(find.widgetWithText(OutlinedButton, 'Retry'))
          .getSemanticsData()
          .label,
      'Retry',
    );
  }, semanticsEnabled: true);

  testWidgets('TV Refresh servers leaves Back unfocused while busy', (
    tester,
  ) async {
    final plex = _SlowAuthorizationPlex();
    final controller = LineupController(
      store: MemoryAppStore()
        ..state = const PersistedState(
          profileId: 'owner',
          selectedServerByProfile: {'owner': 'server'},
        ),
      credentials: MemoryCredentialStore(accountToken: 'synthetic-account'),
      plex: plex,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.showServers();
    await show(tester, controller, isTv: true);
    final back = find.widgetWithText(TextButton, 'Back');
    final backFocus = tester.widget<TextButton>(back).focusNode!;
    expect(backFocus.hasFocus, isFalse);
    final gate = plex.refreshGate = Completer<void>();
    final refresh = find.text('Refresh servers');
    final refreshFocus = Focus.of(tester.element(refresh));
    refreshFocus.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(controller.busy, isTrue);
    expect(refreshFocus.hasPrimaryFocus, isTrue);
    expect(backFocus.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(controller.stage, SetupStage.servers);
    expect(controller.busy, isTrue);
    gate.complete();
    await tester.pumpAndSettle();
    expect(controller.busy, isFalse);
    expect(refreshFocus.hasPrimaryFocus, isTrue);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('refresh and profile switch clear stale server errors', (
    tester,
  ) async {
    const server = PlexServer(
      id: 'server',
      name: 'Test server',
      connections: [],
    );
    final controller = _ServerController(
      scenario: LineupScenario(
        stage: SetupStage.servers,
        servers: const [server],
        profiles: const [
          PlexHomeUser(id: 'one', name: 'One', protected: false),
          PlexHomeUser(id: 'two', name: 'Two', protected: false),
        ],
      ),
    )..failSelection = true;
    addTearDown(controller.dispose);
    await show(tester, controller);

    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(find.text('Server selection failed.'), findsOneWidget);

    await tester.tap(find.text('Refresh servers'));
    await tester.pump();
    expect(find.text('Fresh discovery failed.'), findsOneWidget);
    expect(find.text('Server selection failed.'), findsNothing);

    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.tap(find.text('Switch profile'));
    await tester.pump();
    controller.showServers();
    await tester.pump();
    expect(find.text('Server selection failed.'), findsNothing);
  });

  testWidgets('Settings Account can switch to another server from its row', (
    tester,
  ) async {
    const current = PlexServer(
      id: 'current',
      name: 'Media room',
      owned: true,
      connections: [],
    );
    const alternate = PlexServer(
      id: 'alternate',
      name: 'Archive',
      owned: false,
      connections: [],
    );
    final controller = _AuthorizationController(
      scenario: const LineupScenario(
        stage: SetupStage.ready,
        account: PlexAccount(id: 'owner', name: 'Owner', email: ''),
        server: current,
        servers: [current, alternate],
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Settings');
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Switch server'));
    await tester.tap(find.text('Switch server'));
    await tester.pumpAndSettle();
    expect(controller.stage, SetupStage.servers);
    expect(controller.server?.id, current.id);
    expect(find.text('‹ Settings · Account'), findsOneWidget);

    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(controller.selections, ['server']);
    expect(controller.server?.id, alternate.id);
    expect(controller.stage, SetupStage.channelSetup);
  });

  testWidgets('current server Continue returns without selecting again', (
    tester,
  ) async {
    final current = PlexServer(
      id: 'current',
      name: 'Current server',
      connections: const [],
    );
    final other = PlexServer(
      id: 'other',
      name: 'Other server',
      connections: [
        PlexConnection(
          uri: Uri.parse('https://other.invalid'),
          local: false,
          relay: false,
          latency: Duration(milliseconds: 126),
        ),
      ],
    );
    final controller = _ServerController(
      scenario: LineupScenario(
        stage: SetupStage.servers,
        servers: [current, other],
        server: current,
        connection: PlexConnection(
          uri: Uri.parse('https://current.invalid'),
          local: true,
          relay: false,
        ),
        serverSelectionOrigin: SetupStage.ready,
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller, accountOrigin: true);

    expect(find.widgetWithText(FilledButton, 'Continue'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Connect'), findsOneWidget);
    expect(
      tester.getSize(find.widgetWithText(FilledButton, 'Continue')).height,
      56,
    );
    expect(
      tester
          .getSize(
            find.descendant(
              of: find.widgetWithText(OutlinedButton, 'Connect'),
              matching: find.byType(Material),
            ),
          )
          .height,
      56,
    );
    expect(
      tester.getSize(find.widgetWithText(OutlinedButton, 'Connect')).height,
      tester.getSize(find.widgetWithText(FilledButton, 'Continue')).height,
    );
    expect(find.byType(LineupCompactControls), findsNothing);
    expect(find.text('‹ Settings · Account'), findsOneWidget);
    expect(find.text('Not measured yet'), findsNothing);
    expect(find.text('Direct remote · 126 ms'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pump();
    expect(controller.selectCalls, 0);
    expect(controller.stage, SetupStage.ready);
  });

  testWidgets('first-run current Continue enters setup without reconnecting', (
    tester,
  ) async {
    final current = PlexServer(
      id: 'current',
      name: 'Current server',
      connections: const [],
    );
    final controller = _ServerController(
      scenario: LineupScenario(
        stage: SetupStage.servers,
        servers: [current],
        server: current,
        connection: PlexConnection(
          uri: Uri.parse('https://current.invalid'),
          local: true,
          relay: false,
          latency: const Duration(milliseconds: 126),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);

    expect(find.widgetWithText(FilledButton, 'Continue'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pump();
    expect(controller.stage, SetupStage.channelSetup);
    expect(controller.selectCalls, 0);
  });

  for (final origin in [
    (
      name: 'ready Account',
      stage: SetupStage.ready,
      restoring: false,
      canCancelSetup: false,
      accountOrigin: true,
    ),
    (
      name: 'first setup Libraries',
      stage: SetupStage.channelSetup,
      restoring: false,
      canCancelSetup: false,
      accountOrigin: false,
    ),
    (
      name: 'regeneration Libraries',
      stage: SetupStage.channelSetup,
      restoring: false,
      canCancelSetup: true,
      accountOrigin: false,
    ),
    (
      name: 'saved-lineup Restore',
      stage: SetupStage.channelSetup,
      restoring: true,
      canCancelSetup: false,
      accountOrigin: false,
    ),
  ]) {
    testWidgets(
      'nested profile picker Back and Escape preserve ${origin.name} origin',
      (tester) async {
        const server = PlexServer(
          id: 'server',
          name: 'Server',
          connections: [],
        );
        const profile = PlexHomeUser(
          id: 'profile',
          name: 'Profile',
          protected: false,
        );
        final controller = _ServerController(
          scenario: LineupScenario(
            stage: origin.stage,
            server: server,
            connection: PlexConnection(
              uri: Uri.parse('https://server.invalid'),
              local: true,
              relay: false,
            ),
            servers: const [server],
            profiles: const [profile],
            restoringSavedLineup: origin.restoring,
            channelSetupCanCancel: origin.canCancelSetup,
          ),
        );
        addTearDown(controller.dispose);

        controller.showServers();
        controller.showProfiles();
        await show(tester, controller, accountOrigin: origin.accountOrigin);
        await tester.pumpAndSettle();

        expect(find.text('Back'), findsAtLeastNWidgets(1));
        expect(find.text('‹ Settings · Account'), findsNothing);
        await tester.tap(find.widgetWithText(TextButton, 'Back').last);
        await tester.pumpAndSettle();
        expect(controller.stage, SetupStage.servers);
        expect(controller.serverSelectionCanCancel, isTrue);
        expect(
          find.text(origin.accountOrigin ? '‹ Settings · Account' : 'Back'),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(controller.stage, origin.stage);
        expect(controller.serverSelectionCanCancel, isFalse);

        controller
          ..fixtureActor.serverSelected(server)
          ..fixtureActor.present(LineupPresentation(stage: origin.stage))
          ..fixtureActor.present(
            LineupPresentation(restoring: origin.restoring),
          )
          ..fixtureActor.present(
            LineupPresentation(canCancelSetup: origin.canCancelSetup),
          );
        controller.showServers();
        controller.showProfiles();
        await tester.pumpAndSettle();
        expect(find.text('Back'), findsAtLeastNWidgets(1));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(controller.stage, SetupStage.servers);
        expect(controller.serverSelectionCanCancel, isTrue);
        await tester.tap(
          find
              .widgetWithText(
                TextButton,
                origin.accountOrigin ? '‹ Settings · Account' : 'Back',
              )
              .last,
        );
        await tester.pumpAndSettle();
        expect(controller.stage, origin.stage);
        expect(controller.serverSelectionCanCancel, isFalse);
      },
    );
  }

  testWidgets(
    'nested protected PIN returns to Profiles without discarding Servers origin',
    (tester) async {
      const server = PlexServer(id: 'server', name: 'Server', connections: []);
      const profile = PlexHomeUser(
        id: 'profile',
        name: 'Protected profile',
        protected: true,
      );
      final controller = _ServerController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          server: server,
          connection: PlexConnection(
            uri: Uri.parse('https://server.invalid'),
            local: true,
            relay: false,
          ),
          servers: const [server],
          profiles: const [profile],
        ),
      );
      addTearDown(controller.dispose);

      controller.showServers();
      controller.showProfiles();
      await show(tester, controller, accountOrigin: true);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('profile-card-profile')));
      await tester.pump();
      expect(find.text('‹ Profiles'), findsOneWidget);
      expect(find.text('‹ Settings · Account'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.stage, SetupStage.profiles);
      expect(
        find.byKey(const ValueKey('profile-card-profile')),
        findsOneWidget,
      );
      expect(find.text('Back'), findsOneWidget);

      await tester.tap(find.text('Back'));
      await tester.pump();
      expect(controller.stage, SetupStage.servers);
      expect(controller.serverSelectionCanCancel, isTrue);
      expect(find.text('‹ Settings · Account'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.stage, SetupStage.ready);
      expect(controller.serverSelectionCanCancel, isFalse);
    },
  );

  testWidgets(
    'nested origin remains cancellable when its server is unavailable',
    (tester) async {
      final controller = _ServerController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          server: const PlexServer(
            id: 'server',
            name: 'Server',
            connections: [],
          ),
          servers: const [
            PlexServer(id: 'server', name: 'Server', connections: []),
          ],
          profiles: const [
            PlexHomeUser(id: 'profile', name: 'Profile', protected: false),
          ],
        ),
      );
      addTearDown(controller.dispose);

      controller.showServers();
      controller.fixtureActor.serverSelected(null);
      controller.showProfiles();
      await show(tester, controller, accountOrigin: true);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Back'));
      await tester.pump();
      expect(controller.stage, SetupStage.servers);
      expect(controller.serverSelectionCanCancel, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.stage, SetupStage.ready);
    },
  );

  testWidgets('initial profile selection remains uncancellable', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profiles: const [
          PlexHomeUser(id: 'profile', name: 'Profile', protected: false),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await show(tester, controller);
    await tester.pumpAndSettle();

    expect(find.text('Back'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(controller.stage, SetupStage.profiles);

    expect(controller.profileSelectionCanCancel, isFalse);
  });

  testWidgets(
    'initial server picker Switch profile returns to Servers but Servers stays uncancellable',
    (tester) async {
      final controller = FixtureController(
        scenario: LineupScenario(
          stage: SetupStage.servers,
          server: null,
          serverSelectionOrigin: null,
          profiles: const [
            PlexHomeUser(id: 'one', name: 'One', protected: false),
            PlexHomeUser(id: 'two', name: 'Two', protected: false),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await show(tester, controller);
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(OutlinedButton, 'Switch profile'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(OutlinedButton, 'Switch profile'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, 'Back'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Back'));
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.servers);
      expect(controller.serverSelectionCanCancel, isFalse);
      expect(find.widgetWithText(TextButton, 'Back'), findsNothing);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Switch profile'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.servers);
      expect(controller.serverSelectionCanCancel, isFalse);
      expect(find.widgetWithText(TextButton, 'Back'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.stage, SetupStage.servers);
    },
  );

  testWidgets(
    'pending and failed current selections keep one label and do not reconnect on Continue',
    (tester) async {
      final current = PlexServer(
        id: 'current',
        name: 'Current server',
        connections: const [],
      );
      final other = PlexServer(
        id: 'other',
        name: 'Other server',
        connections: const [],
      );
      final controller = _ServerController(
        scenario: LineupScenario(
          stage: SetupStage.servers,
          servers: [current, other],
          server: current,
        ),
      )..promoteSelection = true;
      addTearDown(controller.dispose);
      await show(tester, controller);

      final pending = Completer<void>();
      controller.pendingSelection = pending;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Connect'));
      await tester.pump();
      final pendingButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Connecting…'),
      );
      expect(pendingButton.onPressed, isNull);
      expect(
        tester
            .getSemantics(find.widgetWithText(FilledButton, 'Connecting…'))
            .getSemanticsData()
            .label,
        'Connecting…',
      );

      pending.complete();
      await tester.pumpAndSettle();
      controller.failSelection = true;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Connect'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilledButton, 'Continue'), findsOneWidget);
      expect(
        tester
            .getSemantics(find.widgetWithText(FilledButton, 'Continue'))
            .getSemanticsData()
            .label,
        'Continue',
      );
      final calls = controller.selectCalls;
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pump();
      expect(controller.selectCalls, calls);
    },
    semanticsEnabled: true,
  );

  test(
    'continue current server rejects busy, missing, and incorrect stages',
    () {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      final current = PlexServer(
        id: 'current',
        name: 'Current server',
        connections: const [],
      );
      controller.fixtureActor.serverSelected(current);
      expect(controller.continueCurrentServer(), isFalse);

      controller
        ..fixtureActor.present(LineupPresentation(stage: SetupStage.servers))
        ..fixtureActor.present(LineupPresentation(busy: true));
      expect(controller.continueCurrentServer(), isFalse);

      controller
        ..fixtureActor.serverSelected(null)
        ..fixtureActor.present(LineupPresentation(busy: false));
      expect(controller.continueCurrentServer(), isFalse);
    },
  );

  for (final tv in [false, true]) {
    testWidgets('account-origin PIN Back returns to '
        '${tv ? "Profiles on TV" : "Account on desktop"}', (tester) async {
      final controller = _PinController(
        scenario: LineupScenario(
          stage: SetupStage.profiles,
          server: const PlexServer(
            id: 'server',
            name: 'Server',
            connections: [],
          ),
          profileSelectionOrigin: SetupStage.ready,
          profiles: const [
            PlexHomeUser(
              id: 'profile',
              name: 'Protected profile',
              protected: true,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await show(tester, controller, accountOrigin: true, isTv: tv);
      await tester.tap(find.byKey(const ValueKey('profile-card-profile')));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(
        find.text(tv ? '‹ Profiles' : '‹ Settings · Account'),
        findsOneWidget,
      );
      expect(
        find.text(tv ? '‹ Settings · Account' : '‹ Profiles'),
        findsNothing,
      );
      await tester.sendKeyEvent(
        tv ? LogicalKeyboardKey.goBack : LogicalKeyboardKey.escape,
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-pin-sheet')), findsNothing);
      expect(controller.stage, tv ? SetupStage.profiles : SetupStage.ready);
      if (tv) {
        expect(
          find.byKey(const ValueKey('profile-card-profile')),
          findsOneWidget,
        );
      }
    });
  }
}

class _RenewalUnavailableController extends FixtureController {
  _RenewalUnavailableController({super.scenario, super.clock});

  @override
  bool get canRenewPin => false;
}

class _BackLinkPlex extends PlexClient {
  _BackLinkPlex()
    : super(
        clientIdentifier: 'lineup-desktop-link-boundary-client',
        httpClient: testPlexHttpClient(),
      );

  final pin = PlexPin(
    id: 17,
    code: 'BOUNDARY',
    expiresAt: DateTime.now().add(const Duration(minutes: 4)),
  );
  final cancelStarted = Completer<void>();
  Completer<void>? cancelGate;
  bool failCancellation = true;
  int cancelCalls = 0;

  @override
  Future<PlexPin> createPin() async => pin;

  @override
  Future<void> cancelPin(PlexPin value) async {
    cancelCalls++;
    if (!cancelStarted.isCompleted) cancelStarted.complete();
    final gate = cancelGate;
    if (gate != null) await gate.future;
    if (failCancellation) {
      throw const PlexException(
        'server-unreachable',
        'Synthetic cancellation failure.',
      );
    }
  }
}

class _PinController extends FixtureController {
  _PinController({super.scenario});

  final submitted = <String>[];
  bool throwOnSubmit = false;
  Completer<void>? submitGate;

  @override
  Future<bool> selectProfile(PlexHomeUser user, {String? pin}) async {
    submitted.add(pin ?? '');
    if (submitGate != null) await submitGate!.future;
    if (throwOnSubmit) throw StateError('private failure: $pin');
    fixtureActor.present(
      LineupPresentation(error: ('Incorrect PIN. Try again.',)),
    );
    return false;
  }
}

class _ServerController extends FixtureController {
  _ServerController({super.scenario});
  String? unreachable;
  @override
  String? get unreachableServerId => unreachable ?? super.unreachableServerId;

  Completer<void>? pendingSelection;
  bool failSelection = false;
  String? selectionFailure;
  bool promoteSelection = false;
  int selectCalls = 0;

  @override
  Future<void> selectServer(PlexServer server) async {
    selectCalls++;
    if (promoteSelection) {
      fixtureActor.serverSelected(server);
      notifyListeners();
    }
    final pending = pendingSelection;
    if (pending != null) {
      await pending.future;
      pendingSelection = null;
    }
    if (failSelection || selectionFailure != null) {
      fixtureActor.present(
        LineupPresentation(
          error: (selectionFailure ?? 'Server selection failed.',),
        ),
      );
      notifyListeners();
    }
  }

  @override
  Future<void> refreshServers() async {
    fixtureActor.present(
      LineupPresentation(error: ('Fresh discovery failed.',)),
    );
    notifyListeners();
  }
}

class _PinPollingPlex extends PlexClient {
  _PinPollingPlex(this.pin)
    : super(
        clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
        httpClient: testPlexHttpClient(),
      );

  final PlexPin pin;
  int pollCalls = 0;
  int cancelPinCalls = 0;

  @override
  Future<PlexPin> createPin() async => pin;

  @override
  Future<String?> pollPin(PlexPin pin) async {
    pollCalls++;
    throw const PlexException('poll-failed', 'Synthetic poll control failure');
  }

  @override
  Future<void> cancelPin(PlexPin pin) async {
    cancelPinCalls++;
  }
}

class _SwitchedPollPlex extends _PinPollingPlex {
  _SwitchedPollPlex(super.pin);

  String? failure;

  @override
  Future<String?> pollPin(PlexPin pin) async => failure == null
      ? null
      : throw PlexException(failure!, 'Synthetic poll failure');
}

class _HeldCredentialStore extends MemoryCredentialStore {
  Completer<void>? clearing;

  @override
  Future<void> clear() => clearing?.future ?? super.clear();
}

class _FailedPollPlex extends _PinPollingPlex {
  _FailedPollPlex(super.pin, this.code);

  final String code;

  @override
  Future<String?> pollPin(PlexPin pin) async =>
      throw PlexException(code, 'Synthetic poll failure');
}

class _QueuedPinPlex extends PlexClient {
  _QueuedPinPlex(this._pins)
    : super(
        clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
        httpClient: testPlexHttpClient(),
      );

  final List<PlexPin> _pins;
  bool failNextCreate = false;
  bool failNextPoll = false;

  @override
  Future<PlexPin> createPin() async {
    if (failNextCreate) {
      failNextCreate = false;
      throw const PlexException('create-failed', 'Synthetic create failure');
    }
    return _pins.removeAt(0);
  }

  @override
  Future<String?> pollPin(PlexPin pin) {
    if (failNextPoll) {
      failNextPoll = false;
      throw const PlexException(
        'network-unavailable',
        'Synthetic poll failure',
      );
    }
    return Completer<String?>().future;
  }

  @override
  Future<void> cancelPin(PlexPin pin) async {}
}

class _ProfileRecoveryStore extends MemoryAppStore {
  _ProfileRecoveryStore(this.failure);
  final String failure;
  final gate = Completer<void>();
  bool serverSaveStarted = false;
  bool profileSaveStarted = false;
  bool holdPickerSave = false;
  final pickerSaveStarted = Completer<void>();
  int saveCalls = 0;
  @override
  Future<void> save(PersistedState value) async {
    saveCalls++;
    if (holdPickerSave) {
      holdPickerSave = false;
      pickerSaveStarted.complete();
      await gate.future;
    }
    if (failure == 'profile save') {
      profileSaveStarted = true;
      await gate.future;
    }
    if (failure == 'server save' &&
        value.selectedServerByProfile['protected'] != null &&
        state.profileId == 'protected') {
      serverSaveStarted = true;
      await gate.future;
    }
    if (failure == 'server save success' &&
        value.selectedServerByProfile['protected'] != null &&
        state.profileId == 'protected') {
      serverSaveStarted = true;
      await gate.future;
    }
    await super.save(value);
  }
}

class _PickerBoundaryPlex extends _ProfileRecoveryPlex {
  _PickerBoundaryPlex() : super('none', allowMoviePlayback: true);

  @override
  Future<List<PlexHomeUser>> homeUsers(String token) async => const [
    PlexHomeUser(id: 'owner', name: 'Owner', protected: false),
    PlexHomeUser(id: 'guest', name: 'Guest', protected: false),
  ];

  @override
  Future<PlexLibraryScan> scanLibrary(
    Uri server,
    String token,
    String libraryId,
    PlexLibraryType libraryType, {
    required bool Function() isCurrent,
    required void Function(PlexLibraryPageProgress) onProgress,
    void Function(PlexLibraryScanPhase)? onPhase,
    Future<void>? cancelled,
  }) async => PlexLibraryScan(
    items: [
      PlexMediaItem(
        id: 'movie',
        title: 'Movie',
        type: 'movie',
        libraryId: 'movies',
        duration: const Duration(minutes: 30),
        parts: [PlexMediaPart(path: '/synthetic/movie')],
      ),
    ],
  );
}

class _SlowAuthorizationPlex extends _PickerBoundaryPlex {
  Completer<void>? refreshGate;

  @override
  Future<List<PlexServerAccess>> discoverServers(String token) async {
    await refreshGate?.future;
    return [
      ...await super.discoverServers(token),
      PlexServerAccess(
        server: const PlexServer(
          id: 'alternate',
          name: 'Alternate server',
          connections: [],
        ),
        token: 'synthetic-alternate-access',
      ),
    ];
  }

  @override
  Future<PlexConnection> selectConnection(
    PlexServer server,
    String token,
  ) async {
    if (server.id == 'alternate') {
      gatedRequestStarted = true;
      await gate.future;
    }
    return super.selectConnection(server, token);
  }

  @override
  Future<String> switchHomeUser(String token, String id, String? pin) async {
    if (id == 'guest') {
      gatedRequestStarted = true;
      await gate.future;
    }
    return super.switchHomeUser(token, id, pin);
  }
}

class _InlineScheduleWorker extends ScheduleWorker {
  _InlineScheduleWorker(super.media, super.playlists);

  @override
  Future<ScheduleIndex> build(Channel channel) async => buildChannelSchedule(
    channel,
    resolveContent(channel.source, media, playlists),
  );
}

class _ProfileRecoveryPlex extends PlexClient {
  _ProfileRecoveryPlex(
    this.failure, {
    this.includeSecondServer = false,
    bool allowMoviePlayback = false,
  }) : super(
         clientIdentifier: 'synthetic-client',
         httpClient: testPlexHttpClient(
           allowDirectPlayDecision: allowMoviePlayback,
           unavailablePlaybackDetails: {if (allowMoviePlayback) 'movie'},
         ),
       );
  final String failure;
  final bool includeSecondServer;
  final gate = Completer<void>();
  final scanGate = Completer<PlexLibraryScan>();
  final submittedPins = <String?>[];
  bool gatedRequestStarted = false;
  @override
  Future<PlexAccount> account(String token) async => const PlexAccount(
    id: 'owner',
    name: 'Owner',
    email: 'synthetic@example.invalid',
  );
  @override
  Future<List<PlexHomeUser>> homeUsers(String token) async => const [
    PlexHomeUser(id: 'owner', name: 'Owner', protected: false),
    PlexHomeUser(id: 'protected', name: 'Protected', protected: true),
  ];
  @override
  Future<String> switchHomeUser(String token, String id, String? pin) async {
    submittedPins.add(pin);
    if (failure == 'wrong PIN') {
      throw const PlexException('pin-invalid', 'Incorrect PIN. Try again.');
    }
    return 'synthetic-profile';
  }

  Future<void> _waitAt(String boundary) async {
    if (failure != boundary) return;
    gatedRequestStarted = true;
    await gate.future;
  }

  @override
  Future<List<PlexServerAccess>> discoverServers(String token) async {
    await _waitAt('discovery');
    return [
      PlexServerAccess(
        server: const PlexServer(
          id: 'server',
          name: 'Synthetic server',
          connections: [],
        ),
        token: 'synthetic-pms',
      ),
      if (includeSecondServer)
        PlexServerAccess(
          server: const PlexServer(
            id: 'archive',
            name: 'Archive',
            connections: [],
          ),
          token: 'synthetic-archive',
        ),
    ];
  }

  @override
  Future<PlexConnection> selectConnection(
    PlexServer server,
    String token,
  ) async {
    await _waitAt('connection');
    return PlexConnection(
      uri: Uri.parse('https://synthetic.invalid'),
      local: true,
      relay: false,
    );
  }

  @override
  Future<List<PlexLibrary>> libraries(Uri server, String token) async {
    await _waitAt('libraries');
    return const [
      PlexLibrary(id: 'movies', title: 'Movies', type: PlexLibraryType.movie),
    ];
  }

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
  }) => scanGate.future;
  @override
  Future<PlexPlaylistCatalog> playlists(
    Uri server,
    String token, {
    required bool Function() isCurrent,
    Future<void>? cancelled,
    void Function(PlexPlaylistProgress)? onProgress,
  }) async => const PlexPlaylistCatalog(playlists: [], failedIds: {});
}

class _AuthorizationController extends FixtureController {
  _AuthorizationController({
    super.scenario,
    this.profileCredentialRecoveryNotice,
  });
  @override
  final String? profileCredentialRecoveryNotice;
  final selections = <String>[];

  @override
  Future<bool> selectProfile(PlexHomeUser user, {String? pin}) async {
    selections.add('profile:${pin ?? ''}');
    fixtureActor.profileSelected(user);
    return true;
  }

  @override
  Future<void> selectServer(PlexServer server) async {
    selections.add('server');
    fixtureActor.serverSelected(server);
    fixtureActor.present(LineupPresentation(stage: SetupStage.channelSetup));
    notifyListeners();
  }

  @override
  Future<bool> logout() {
    selections.add('logout');
    return super.logout();
  }
}

class _AuthorizationGatePlayer extends FixturePlayer {
  final stopResults = <Completer<void>>[];

  @override
  Future<void> stop() {
    stops++;
    final result = Completer<void>();
    stopResults.add(result);
    return result.future;
  }
}
