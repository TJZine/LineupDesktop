import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/plex/plex_models.dart';

import '../support/ui_fixture.dart';

const _firstRunProfileCases = [
  (label: 'zero profiles', profiles: <PlexHomeUser>[]),
  (
    label: 'one profile',
    profiles: [PlexHomeUser(id: 'one', name: 'One', protected: false)],
  ),
];

void main() {
  const routeChords = [
    (LogicalKeyboardKey.digit1, 'Guide'),
    (LogicalKeyboardKey.digit2, 'Channels'),
    (LogicalKeyboardKey.digit3, 'Settings'),
    (LogicalKeyboardKey.digit4, 'Diagnostics'),
    (LogicalKeyboardKey.digit5, 'Player'),
    (LogicalKeyboardKey.keyG, 'Guide'),
    (LogicalKeyboardKey.keyP, 'Player'),
    (LogicalKeyboardKey.comma, 'Settings'),
  ];

  for (final origin in ['Guide', 'Player']) {
    for (final (key, destination) in routeChords) {
      testWidgets('Ctrl+$key reaches $destination from $origin', (
        tester,
      ) async {
        final fixture = UiFixture(
          player: FixturePlayer()
            ..emit(
              const PlayerStatus(state: PlayerState.ready, message: 'Ready'),
            ),
          scenario: LineupScenario(stage: SetupStage.ready),
        );
        await tester.pumpWidget(fixture.build());
        await tester.pumpAndSettle();
        if (origin == 'Player') await _routeShortcut(tester, 4);

        await _routeChord(tester, key);
        _expectDestination(destination);
      });
    }
  }

  testWidgets('Android ignores desktop native app-menu navigation', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: const LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await _sendAppMenu(tester, 'openSettings');
    _expectDestination('Guide');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  desktopTest('native app menu openSettings opens Settings when ready', (
    tester,
  ) async {
    final fixture = UiFixture(
      player: FixturePlayer()
        ..emit(const PlayerStatus(state: PlayerState.ready, message: 'Ready')),
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    _expectDestination('Guide');

    await _sendAppMenu(tester, 'openSettings');
    _expectDestination('Settings');
  });

  desktopTest('native app menu openSettings is ignored before setup is ready', (
    tester,
  ) async {
    const active = PlexHomeUser(id: 'a', name: 'Active', protected: false);
    const other = PlexHomeUser(id: 'b', name: 'Other', protected: false);
    // A cancellable picker is the one non-ready state where _select would
    // otherwise cancel the picker and navigate.
    final fixture = UiFixture(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profile: active,
        profiles: const [active, other],
        profileSelectionOrigin: SetupStage.ready,
      ),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    expect(fixture.controller.stage, SetupStage.profiles);
    expect(fixture.controller.profileSelectionCanCancel, isTrue);

    await _sendAppMenu(tester, 'openSettings');
    expect(fixture.controller.stage, SetupStage.profiles);
    expect(find.byKey(const Key('settings-app-menu')), findsNothing);
  });

  desktopTest('native app menu openSettings does not act under a dialog', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          Channel(
            id: 'one',
            number: 1,
            name: 'One',
            source: ManualSource([
              ChannelItem(
                id: 'one-program',
                title: 'One program',
                duration: const Duration(minutes: 30),
              ),
            ]),
            playbackMode: PlaybackMode.sequential,
            anchor: DateTime.utc(2026),
            shuffleSeed: 1,
            builderKey: 'generated:one',
          ),
        ],
      ),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await _routeShortcut(tester, 1);
    _expectDestination('Channels');
    final actions = find.byTooltip('Actions for One');
    await tester.ensureVisible(actions);
    await tester.tap(actions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete…'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel'), findsOneWidget);

    await _sendAppMenu(tester, 'openSettings');
    expect(find.text('Cancel'), findsOneWidget);
    _expectDestination('Channels');
    expect(find.byKey(const Key('settings-app-menu')), findsNothing);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel'), findsNothing);
    _expectDestination('Channels');
  });

  desktopTest('native app menu openSettings closes an open Lineup menu', (
    tester,
  ) async {
    final fixture = UiFixture(
      player: FixturePlayer()
        ..emit(const PlayerStatus(state: PlayerState.ready, message: 'Ready')),
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open Lineup menu'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);

    await _sendAppMenu(tester, 'openSettings');
    expect(find.byKey(const Key('immersive-app-menu')), findsNothing);
    _expectDestination('Settings');
  });

  testWidgets(
    'route chords from a focused Studio field retain the leave guard',
    (tester) async {
      final fixture = UiFixture(
        player: FixturePlayer()
          ..emit(
            const PlayerStatus(state: PlayerState.ready, message: 'Ready'),
          ),
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            for (final number in [1, 2])
              Channel(
                id: 'reorder-$number',
                number: number,
                name: 'Channel $number',
                source: ManualSource([
                  ChannelItem(
                    id: 'program-$number',
                    title: 'Program $number',
                    duration: const Duration(minutes: 30),
                  ),
                ]),
                playbackMode: PlaybackMode.sequential,
                anchor: DateTime.utc(2026),
                shuffleSeed: 1,
              ),
          ],
        ),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();

      for (final (key, destination) in routeChords) {
        await _routeShortcut(tester, 1);
        await tester.tap(find.text('Add a custom channel'));
        await tester.pumpAndSettle();
        final name = find.byKey(const Key('studio-name'));
        await tester.enterText(name, 'Retained draft');
        await _routeChord(tester, key);
        expect(find.text('Discard changes?'), findsOneWidget);
        expect(
          find.widgetWithText(LineupDestructiveButton, 'Discard changes'),
          findsOneWidget,
        );
        expect(
          Focus.of(tester.element(find.text('Keep editing'))).hasPrimaryFocus,
          isTrue,
        );
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(name).controller!.text,
          'Retained draft',
        );

        await tester.tap(name);
        await _routeChord(tester, key);
        expect(find.text('Discard changes?'), findsOneWidget);
        await tester.tap(find.text('Discard changes'));
        await tester.pumpAndSettle();
        expect(name, findsNothing);
        _expectDestination(destination);
      }

      await _routeShortcut(tester, 1);
      await tester.tap(find.text('Reorder channels'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move Channel 2 up'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save order'),
            )
            .onPressed,
        isNotNull,
      );
      await openDestination(tester, 'Settings');
      expect(
        find.text('Your unsaved channel order will be lost.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      _expectDestination('Channels');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save order'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      _expectDestination('Settings');

      await _routeShortcut(tester, 1);
      await tester.tap(find.text('Reorder channels'));
      await tester.pumpAndSettle();
      await openDestination(tester, 'Settings');
      expect(find.text('Discard changes?'), findsNothing);
      _expectDestination('Settings');
    },
  );

  testWidgets('focused Guide search keeps local keys and passes route chords', (
    tester,
  ) async {
    final fixture = UiFixture(
      player: FixturePlayer()
        ..emit(const PlayerStatus(state: PlayerState.ready, message: 'Ready')),
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [syntheticGuideChannel()],
      ),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('guide-channel-search'));
    await tester.tap(search);
    for (final key in [
      LogicalKeyboardKey.keyG,
      LogicalKeyboardKey.keyP,
      LogicalKeyboardKey.digit5,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      _expectDestination('Guide');
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    }
    await _routeChord(tester, LogicalKeyboardKey.keyP);
    _expectDestination('Player');
  });

  testWidgets('empty Guide Set up channels enters existing cancellable setup', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    expect(find.text('No channels yet'), findsOneWidget);
    await tester.tap(find.text('Set up channels'));
    await tester.pumpAndSettle();
    expect(fixture.controller.stage, SetupStage.channelSetup);
    expect(fixture.controller.channelSetupCanCancel, isTrue);
  });

  testWidgets('ready-state updates keep the open Lineup menu and focus', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open Lineup menu'));
    await tester.pumpAndSettle();
    final menu = find.byKey(const Key('immersive-app-menu'));
    final menuElement = tester.element(menu);
    final focus = FocusManager.instance.primaryFocus;
    fixture.controller.notifyListeners();
    await tester.pump();
    expect(tester.element(menu), same(menuElement));
    expect(FocusManager.instance.primaryFocus, same(focus));
  });

  for (final window in const [Size(1920, 1080), Size(3840, 2160)]) {
    testWidgets('menu anchor follows its canvas invoker at $window', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = window * 1.5;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final fixture = UiFixture(
        scenario: LineupScenario(stage: SetupStage.ready),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      final invoker = find.byKey(const Key('guide-app-menu'));
      Rect drawn(Finder finder) {
        final box = tester.renderObject<RenderBox>(finder);
        return MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
      }

      final anchor = drawn(invoker);
      await tester.tap(invoker);
      await tester.pumpAndSettle();
      final menu = drawn(find.byKey(const Key('immersive-app-menu')));
      final scale = window.height / 1080;
      expect(menu.top, closeTo(anchor.bottom + 8 * scale, .001));
      expect(
        menu.left,
        closeTo(
          (anchor.right - menu.width).clamp(
            16 * scale,
            window.width - menu.width - 16 * scale,
          ),
          .001,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Guide Lineup menu',
      );
    });
  }

  testWidgets('Lineup menu is bounded, traps focus, and restores its invoker', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 420);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();

    final invoker = find.byKey(const Key('guide-app-menu'));
    await tester.tap(invoker);
    await tester.pumpAndSettle();

    final menu = find.byKey(const Key('immersive-app-menu'));
    final box = tester.renderObject<RenderBox>(menu);
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    expect(rect.left, greaterThanOrEqualTo(16 * .8));
    expect(rect.top, greaterThanOrEqualTo(16 * .8));
    expect(rect.right, lessThanOrEqualTo(800 - 16 * .8));
    expect(rect.bottom, lessThanOrEqualTo(420 - 16 * .8 + .001));
    expect(find.text('Choose a channel in Guide'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Player'), findsNothing);
    expect(find.byKey(const Key('app-menu-now-playing')), findsNothing);

    for (var index = 0; index < 8; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<Card>()
            ?.key,
        const Key('immersive-app-menu'),
      );
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide Lineup menu');
  });

  testWidgets(
    'menu order, same-route dismissal, and outside click are stable',
    (tester) async {
      final fixture = UiFixture(
        scenario: LineupScenario(stage: SetupStage.ready),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide-app-menu')));
      await tester.pumpAndSettle();

      final tops = [
        for (final label in ['Guide', 'Manage channels', 'Settings'])
          tester.getTopLeft(find.text(label).last).dy,
        tester.getTopLeft(find.byKey(const Key('app-menu-account'))).dy,
      ];
      expect(tops, orderedEquals([...tops]..sort()));

      await tester.tap(find.text('Guide').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('immersive-app-menu')), findsNothing);

      await tester.tap(find.byKey(const Key('guide-app-menu')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('immersive-app-menu')), findsNothing);
      expect(find.byKey(const Key('classic-guide')), findsOneWidget);
    },
  );

  testWidgets('Settings retains category and returns to its origin', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();

    await openDestination(tester, 'Settings');
    await tester.tap(find.widgetWithText(TextButton, 'Playback'));
    await tester.pumpAndSettle();
    expect(find.text('Player controls auto-hide'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('classic-guide')), findsOneWidget);

    await openDestination(tester, 'Settings');
    expect(find.text('Player controls auto-hide'), findsOneWidget);
  });

  for (final expireInSettings in [false, true]) {
    for (final useEscape in [false, true]) {
      desktopTest(
        'Settings ${useEscape ? "Escape" : "Back"} returns to Guide '
        'after sleep expiry ${expireInSettings ? "in Settings" : "in Player"}',
        (tester) async {
          final nativePlayer = FixturePlayer()
            ..emit(
              const PlayerStatus(state: PlayerState.ready, message: 'Ready'),
            );
          final fixture = UiFixture(
            player: nativePlayer,
            scenario: LineupScenario(stage: SetupStage.ready),
          );
          await tester.pumpWidget(fixture.build());
          await tester.pumpAndSettle();
          await _routeShortcut(tester, 4);
          final player = tester
              .widget<PlayerView>(find.byType(PlayerView))
              .controller;
          player.setSleepTimer(const Duration(seconds: 5));

          if (expireInSettings) {
            await _sendAppMenu(tester, 'openSettings');
            expect(find.text('‹ Back to Player'), findsOneWidget);
          }
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          expect(nativePlayer.stops, 1);
          expect(player.status.message, 'Playback stopped by timer');
          if (!expireInSettings) {
            await _sendAppMenu(tester, 'openSettings');
          }
          expect(find.byType(PlayerSurface), findsNothing);
          expect(find.text('‹ Back to Guide'), findsOneWidget);

          if (useEscape) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.tap(find.text('‹ Back to Guide'));
          }
          await tester.pumpAndSettle();
          _expectDestination('Guide');
          expect(find.byKey(const Key('settings-app-menu')), findsNothing);
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide');

          await _sendAppMenu(tester, 'openSettings');
          expect(find.text('‹ Back to Guide'), findsOneWidget);
        },
      );
    }
  }

  for (final invocation in [
    'Lineup menu',
    'Escape',
    'root-focus semantics Lineup menu',
  ]) {
    testWidgets('Guide $invocation opens the menu on the first '
        'action after sleep expiry', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final nativePlayer = FixturePlayer()
          ..emit(
            const PlayerStatus(state: PlayerState.ready, message: 'Ready'),
          );
        final fixture = UiFixture(
          player: nativePlayer,
          scenario: LineupScenario(stage: SetupStage.ready),
        );
        await tester.pumpWidget(fixture.build());
        await tester.pumpAndSettle();
        await _routeShortcut(tester, 4);
        final player = tester
            .widget<PlayerView>(find.byType(PlayerView))
            .controller;
        player.setSleepTimer(const Duration(seconds: 5));
        await _routeShortcut(tester, 0);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Guide');

        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(nativePlayer.stops, 1);
        expect(player.status.message, 'Playback stopped by timer');
        expect(find.byType(PlayerSurface), findsNothing);
        expect(find.byKey(const Key('guide-back-to-player')), findsNothing);
        final loads = List<Uri>.of(nativePlayer.loads);

        if (invocation == 'Escape') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else if (invocation == 'root-focus semantics Lineup menu') {
          FocusManager.instance.rootScope.requestScopeFocus();
          FocusManager.instance.applyFocusChangesIfNeeded();
          expect(
            FocusManager.instance.primaryFocus,
            FocusManager.instance.rootScope,
          );
          expect(FocusManager.instance.primaryFocus!.context, isNull);
          final close = tester.getSemantics(
            find.byKey(const Key('guide-app-menu')),
          );
          expect(
            close.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          close.owner!.performAction(close.id, SemanticsAction.tap);
        } else {
          await tester.tap(find.byTooltip('Open Lineup menu'));
        }
        await tester.pumpAndSettle();

        final menu = find.byKey(const Key('immersive-app-menu'));
        expect(menu, findsOneWidget);
        _expectDestination('Guide');
        expect(find.byType(PlayerView), findsNothing);
        expect(nativePlayer.loads, orderedEquals(loads));
        expect(find.widgetWithText(TextButton, 'Player'), findsNothing);
        expect(find.byKey(const Key('app-menu-now-playing')), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<Card>()
              ?.key,
          const Key('immersive-app-menu'),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        _expectDestination('Channels');
        expect(menu, findsNothing);
        expect(nativePlayer.loads, orderedEquals(loads));
      } finally {
        semantics.dispose();
      }
    });
  }

  {
    testWidgets('Guide Escape uses live playback before rebuild', (
      tester,
    ) async {
      final nativePlayer = FixturePlayer()
        ..emit(const PlayerStatus(state: PlayerState.ready, message: 'Ready'));
      final fixture = UiFixture(
        player: nativePlayer,
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [syntheticGuideChannel()],
        ),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await _routeShortcut(tester, 4);
      final player = tester
          .widget<PlayerView>(find.byType(PlayerView))
          .controller;
      await _routeShortcut(tester, 0);
      expect(find.byType(PlayerSurface), findsOneWidget);
      final loads = List<Uri>.of(nativePlayer.loads);

      await player.stop();
      expect(player.hasPlaybackIntent, isFalse);
      expect(player.error, isNull);
      // Deliberately do not pump: this Guide callback was built while playback
      // was still available, but the routing decision must read current facts.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
      _expectDestination('Guide');
      expect(find.widgetWithText(TextButton, 'Player'), findsNothing);
      expect(find.byKey(const Key('app-menu-now-playing')), findsNothing);
      expect(nativePlayer.loads, orderedEquals(loads));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final (index, name) in [(0, 'Guide'), (1, 'Channels'), (4, 'Player')]) {
    testWidgets('Settings keeps $name origin through Diagnostics and menu', (
      tester,
    ) async {
      final back = find.text(
        '‹ Back to ${name == 'Channels' ? 'Manage channels' : name}',
      );
      final fixture = UiFixture(
        player: FixturePlayer()
          ..emit(
            const PlayerStatus(state: PlayerState.ready, message: 'Ready'),
          ),
        scenario: LineupScenario(stage: SetupStage.ready),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      if (index != 0) await _routeShortcut(tester, index);
      await _routeShortcut(tester, 2);
      expect(back, findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Support'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();
      expect(find.text('‹ Settings · Support'), findsOneWidget);
      await openDestination(tester, 'Settings');
      expect(back, findsOneWidget);
      await tester.ensureVisible(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('‹ Settings · Support'));
      await tester.pumpAndSettle();
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.text('‹ Settings · Support'), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, name);
    });
  }

  testWidgets(
    'Channels menu and shortcut leave Studio through the dirty guard',
    (tester) async {
      final fixture = UiFixture(
        scenario: LineupScenario(stage: SetupStage.ready),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await tester.tap(find.text('Add a custom channel'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('studio-name')),
        'Draft name',
      );
      await openDestination(tester, 'Channels');
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-name')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('immersive-app-menu')), findsNothing);
      await _routeShortcut(tester, 1);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio-name')), findsNothing);
      expect(find.text('Add a custom channel'), findsOneWidget);
    },
  );

  testWidgets('Diagnostics shortcut Back returns through Support to Channels', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await _routeShortcut(tester, 1);
    await _routeShortcut(tester, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('‹ Back to Manage channels'), findsOneWidget);
    expect(find.text('Open Diagnostics'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('channels-app-menu')), findsOneWidget);
  });

  testWidgets('condensed bar keeps an accessible menu and first-run lockup', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(640, 480);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    expect(find.text('LINEUP'), findsNothing);
    expect(find.byIcon(Icons.menu), findsOneWidget);
    await tester.tap(find.byKey(const Key('guide-app-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    final onboarding = UiFixture(
      scenario: LineupScenario(stage: SetupStage.servers),
    );
    await tester.pumpWidget(onboarding.build());
    await tester.pumpAndSettle();
    expect(find.byType(LineupTopBar), findsOneWidget);
    expect(find.byIcon(Icons.menu), findsNothing);
    expect(find.byTooltip('Open Lineup menu'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide workspace caps content while its bar keeps the corner', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(3440, 1440);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    final content = tester.getRect(
      find.byKey(const ValueKey('lineup-page-content')),
    );
    expect(content.width, closeTo(1824 * 4 / 3, .001));
    // getSize reports canvas units; getRect/positions include root scaling.
    final bar = tester.getSize(find.byKey(const ValueKey('lineup-top-bar')));
    expect(bar.height, 80);
    expect(bar.width, closeTo(2580, .001));
    expect(
      tester.getTopLeft(find.byKey(const Key('channels-app-menu'))).dx,
      48 * 4 / 3,
    );
    expect(content.center.dx, closeTo(1720, .001));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Account menu wraps names and uses measured status without a heading',
    (tester) async {
      final fixture = UiFixture(
        scenario: LineupScenario(
          profile: const PlexHomeUser(
            id: 'guest',
            name: 'A long synthetic profile name',
            protected: false,
          ),
          server: const PlexServer(
            id: 'server',
            name: 'A long synthetic server name',
            connections: [],
          ),
          connection: PlexConnection(
            uri: Uri.parse('https://synthetic.invalid'),
            local: true,
            relay: false,
            latency: const Duration(milliseconds: 126),
          ),
        ).withDefaults(LineupScenario(stage: SetupStage.ready)),
      );
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide-app-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Lineup'), findsNothing);
      expect(find.text('Account'), findsNothing);
      expect(find.byTooltip('Close Lineup menu'), findsNothing);
      expect(find.byType(LineupProfileAvatar), findsOneWidget);
      expect(find.text('Direct local · 126 ms'), findsNothing);
      expect(find.text('A long synthetic profile name'), findsOneWidget);
      await tester.tap(find.byKey(const Key('app-menu-account')));
      await tester.pumpAndSettle();
      expect(find.text('Plex Home profile'), findsOneWidget);
      expect(find.text('Direct local · 126 ms'), findsOneWidget);
    },
  );

  testWidgets('Account sign out confirms first and reports owner failure', (
    tester,
  ) async {
    final controller = _LogoutController(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('guide-app-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('app-menu-account')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sign out of Plex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out of Plex'));
    await tester.pumpAndSettle();

    expect(controller.logoutCalls, 0);
    expect(find.text('Sign out of Plex?'), findsOneWidget);
    expect(Focus.of(tester.element(find.text('Cancel'))).hasFocus, isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.logoutCalls, 0);

    await tester.drag(find.byType(ListView).last, const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sign out of Plex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out of Plex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out').last);
    await tester.pumpAndSettle();
    expect(controller.logoutCalls, 1);
    expect(find.text('Could not sign out'), findsOneWidget);
    expect(find.text('Credential cleanup failed.'), findsOneWidget);
  });

  testWidgets('first-run server Sign out can cancel and return to Welcome', (
    tester,
  ) async {
    for (final testCase in _firstRunProfileCases) {
      final controller = _FirstRunLogoutController(
        failFirst: true,
        scenario: LineupScenario(
          stage: SetupStage.servers,
          profiles: testCase.profiles,
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();

      expect(find.text('No servers found'), findsOneWidget);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(find.text('Sign out of Plex?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.servers, reason: testCase.label);
      expect(controller.logoutCalls, 0, reason: testCase.label);

      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(LineupDestructiveButton, 'Sign out'),
      );
      await tester.pumpAndSettle();
      expect(controller.logoutCalls, 1, reason: testCase.label);
      expect(find.text('Could not sign out'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.servers, reason: testCase.label);

      controller.failFirst = false;
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(LineupDestructiveButton, 'Sign out'),
      );
      await tester.pumpAndSettle();
      expect(controller.logoutCalls, 2, reason: testCase.label);
      expect(controller.stage, SetupStage.welcome, reason: testCase.label);
      expect(find.text('Sign in to Plex'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('no-library setup Sign out keeps failed cleanup retryable', (
    tester,
  ) async {
    for (final testCase in _firstRunProfileCases) {
      final controller = _FirstRunLogoutController(
        failFirst: true,
        scenario: LineupScenario(
          stage: SetupStage.channelSetup,
          profiles: testCase.profiles,
          server: const PlexServer(
            id: 'server',
            name: 'Synthetic server',
            connections: [],
          ),
          libraries: const [],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();

      expect(
        find.text('No movie or show libraries found'),
        findsOneWidget,
        reason: testCase.label,
      );
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(find.text('Sign out of Plex?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.channelSetup, reason: testCase.label);
      expect(controller.logoutCalls, 0, reason: testCase.label);

      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(LineupDestructiveButton, 'Sign out'),
      );
      await tester.pumpAndSettle();
      expect(controller.logoutCalls, 1, reason: testCase.label);
      expect(find.text('Could not sign out'), findsOneWidget);
      expect(find.text('Credential cleanup failed.'), findsWidgets);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(controller.stage, SetupStage.channelSetup, reason: testCase.label);

      controller.failFirst = false;
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(LineupDestructiveButton, 'Sign out'),
      );
      await tester.pumpAndSettle();
      expect(controller.logoutCalls, 2, reason: testCase.label);
      expect(controller.stage, SetupStage.welcome, reason: testCase.label);
      expect(find.text('Sign in to Plex'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Player route remains unavailable until playback exists', (
    tester,
  ) async {
    final player = FixturePlayer();
    final fixture = UiFixture(
      player: player,
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('classic-guide')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    final readyPlayer = FixturePlayer()
      ..emit(const PlayerStatus(state: PlayerState.ready, message: 'Ready'));
    final readyFixture = UiFixture(
      player: readyPlayer,
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(readyFixture.build());
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Player');
  });

  testWidgets('Backspace remains editing in an empty text field', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await tester.tap(find.text('Add a custom channel'));
    await tester.pumpAndSettle();

    final name = find.byKey(const Key('studio-name'));
    await tester.enterText(name, '');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(name, findsOneWidget);
    expect(find.text('Discard changes?'), findsNothing);
  });
}

class _LogoutController extends FixtureController {
  _LogoutController({super.scenario});

  int logoutCalls = 0;

  @override
  Future<bool> logout() async {
    logoutCalls++;
    fixtureActor.present(
      LineupPresentation(error: ('Credential cleanup failed.',)),
    );
    return false;
  }
}

class _FirstRunLogoutController extends FixtureController {
  _FirstRunLogoutController({super.scenario, this.failFirst = false});

  bool failFirst;
  int logoutCalls = 0;

  @override
  Future<bool> logout() async {
    logoutCalls++;
    if (failFirst && logoutCalls == 1) {
      fixtureActor.present(
        LineupPresentation(error: ('Credential cleanup failed.',)),
      );
      notifyListeners();
      return false;
    }
    return super.logout();
  }
}

Future<void> _routeShortcut(WidgetTester tester, int index) async {
  const keys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
  ];
  await _routeChord(tester, keys[index]);
}

Future<void> _routeChord(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void _expectDestination(String destination) {
  final finder = switch (destination) {
    'Guide' => find.byKey(const Key('classic-guide')),
    'Channels' => find.byKey(const Key('channels-app-menu')),
    'Settings' => find.byKey(const Key('settings-app-menu')),
    'Diagnostics' => find.byKey(const Key('diagnostics-app-menu')),
    'Player' => find.byType(PlayerView),
    _ => throw ArgumentError.value(destination),
  };
  expect(finder, findsOneWidget);
}

Future<void> _sendAppMenu(WidgetTester tester, String method) async {
  const codec = StandardMethodCodec();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'lineup/app_menu',
    codec.encodeMethodCall(MethodCall(method)),
    (_) {},
  );
  await tester.pumpAndSettle();
}

void desktopTest(String name, WidgetTesterCallback body) {
  testWidgets(
    name,
    body,
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
