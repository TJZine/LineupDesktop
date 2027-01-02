import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_app.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/devices/device_pairings.dart';
import 'package:lineup_desktop/devices/lineup_receiver.dart';
import 'package:lineup_desktop/devices/lineup_sender.dart';
import 'package:lineup_desktop/persistence/lineup_backup.dart';
import 'package:material_ui/material_ui.dart';

import '../support/device_profile_test_support.dart';
import '../support/golden_test_support.dart';
import '../support/lineup_backup_fixture.dart';
import '../support/memory_secret.dart';
import '../support/synthetic_device.dart';

/// Set to a folder to save a picture of every step:
/// `LINEUP_PICTURES=/tmp/pictures flutter test test/devices/continue_on_screens_test.dart`
final _pictures = Platform.environment['LINEUP_PICTURES'];
const _app = Key('continue-on-app');

/// The real app on one side and a Lineup without screens on the other, over
/// real sockets.
void main() {
  late Directory directory;
  late SyntheticDevice near;
  late SyntheticDevice far;
  late DevicePairings nearPairings;
  late DevicePairings farPairings;
  late LineupController controller;

  setUpAll(loadPinnedTestFonts);

  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (var round = 0; round < rounds; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> picture(WidgetTester tester, String name) async {
    if (_pictures == null) return;
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pump(const Duration(milliseconds: 400));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_app),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await Directory(_pictures!).create(recursive: true);
      await File('$_pictures/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  Future<void> until(
    WidgetTester tester,
    bool Function() condition, {
    required String what,
  }) async {
    for (var round = 0; round < 120; round++) {
      if (condition()) {
        await settle(tester, 6);
        return;
      }
      await settle(tester, 1);
    }
    await picture(tester, 'timed-out');
    fail('Timed out waiting for $what.');
  }

  Future<void> start(
    WidgetTester tester, {
    required DeviceProfile profile,
    required List<Channel> nearChannels,
    required List<Channel> farChannels,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = profile.isTv
          ? const Size(1920, 1080)
          : const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('lineup-screens');
      near = SyntheticDevice(Directory('${directory.path}/near'));
      far = SyntheticDevice(Directory('${directory.path}/far'));
      nearPairings = DevicePairings(MemorySecret());
      farPairings = DevicePairings(MemorySecret());
      controller = await near.createController(channels: nearChannels);
      await far.start(channels: farChannels);
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: _app,
        child: LineupBootstrap(
          player: near.player,
          controller: controller,
          profile: profile,
          pairings: nearPairings,
        ),
      ),
    );
    await until(
      tester,
      () => controller.stage == SetupStage.ready,
      what: 'the app',
    );
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester, 4);
    await tester.runAsync(() async {
      far.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await directory.delete(recursive: true);
    });
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester, 3);
  }

  Future<void> openMore(WidgetTester tester) async {
    await press(tester, LogicalKeyboardKey.keyI);
    await tester.tap(find.byKey(const Key('player-app-menu')));
    await settle(tester);
  }

  String? focusedLabel() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    final texts = find
        .descendant(
          of: find.byElementPredicate((element) => element == context),
          matching: find.byType(Text),
        )
        .evaluate();
    return texts.isEmpty ? null : (texts.first.widget as Text).data;
  }

  testWidgets('the TV pairs, asks before it switches, and can undo', (
    tester,
  ) async {
    await start(
      tester,
      profile: tvProfile,
      nearChannels: [
        backupChannels[1],
        backupChannels.first.copyWith(name: 'Only on the TV', number: 40),
      ],
      farChannels: backupChannels,
    );
    final own = lineupFingerprint(controller.lineupBackup()!.lineup);
    final sender = LineupSender(farPairings);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(tester);
    await tester.tap(find.byKey(const Key('app-menu-account')));
    await settle(tester);
    await picture(tester, 'tv-1-settings');
    await tester.tap(find.text('Add a computer'));
    await settle(tester);
    expect(find.byKey(const Key('add-computer')), findsOneWidget);
    expect(focusedLabel(), 'Done');
    await picture(tester, 'tv-2-add-a-computer');

    String? shown;
    DevicePairing? paired;
    await tester.runAsync(() async {
      sender
          .pair(
            name: 'Study laptop',
            address: '127.0.0.1',
            confirm: (code, _) async {
              shown = code;
              return true;
            },
          )
          .then((pairing) => paired = pairing)
          .ignore();
    });
    await until(
      tester,
      () => find.byKey(const Key('pairing-code')).evaluate().isNotEmpty,
      what: 'the code',
    );
    expect(
      find.text('${shown!.substring(0, 3)} ${shown!.substring(3)}'),
      findsOneWidget,
    );
    // A press by accident must never let a computer in.
    expect(focusedLabel(), 'No');
    await picture(tester, 'tv-3-code');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), 'Yes, it matches');
    await press(tester, LogicalKeyboardKey.enter);
    await until(tester, () => paired != null, what: 'pairing');
    expect(find.text('Study laptop'), findsOneWidget);
    await picture(tester, 'tv-4-computer-added');

    Future<void> send(
      String channelId,
      void Function(Object result) done, {
      bool replace = true,
    }) async {
      await tester.runAsync(() async {
        final program = (await far.guide.ensureCurrentProgram(channelId))!
            .scheduled;
        sender
            .continueOn(
              paired!,
              backup: far.lineup.lineupBackup()!,
              channel: far.lineup.channels.firstWhere(
                (channel) => channel.id == channelId,
              ),
              programId: program.item.id,
              programStart: program.start,
              at: DateTime.now(),
              replaceItsChanges: () async => replace,
            )
            .then<void>(done, onError: done)
            .ignore();
      });
    }

    // The open page gives way to the picture.
    Object? result;
    await send('channel-5', (value) => result = value);
    await until(tester, () => result != null, what: 'the channel');
    expect(result, ContinueOutcome.playing);
    await until(
      tester,
      () => find.byKey(const Key('continue-replaced')).evaluate().isNotEmpty,
      what: 'the message',
    );
    expect(find.byKey(const Key('add-computer')), findsNothing);
    expect(controller.channels, hasLength(7));
    expect(focusedLabel(), 'Keep it');
    await picture(tester, 'tv-5-replaced');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    await until(
      tester,
      () => controller.channels.length == 2,
      what: 'the undo',
    );
    expect(lineupFingerprint(controller.lineupBackup()!.lineup), own);

    // Matching this time, so nothing is replaced and there is no message.
    result = null;
    await send('channel-2', (value) => result = value);
    await until(tester, () => result != null, what: 'the channel');
    expect(result, ContinueOutcome.playing);
    expect(find.byKey(const Key('continue-replaced')), findsNothing);

    result = null;
    await send('channel-1', (value) => result = value, replace: false);
    await until(
      tester,
      () =>
          find.byKey(const Key('continue-switch-prompt')).evaluate().isNotEmpty,
      what: 'the question',
    );
    expect(find.text('Switch to 1, Movies?'), findsOneWidget);
    expect(focusedLabel(), 'Keep watching');
    await picture(tester, 'tv-6-already-playing');
    await press(tester, LogicalKeyboardKey.enter);
    await until(tester, () => result != null, what: 'the answer');
    expect(result, ContinueOutcome.declined);
    expect(find.byKey(const Key('continue-switch-prompt')), findsNothing);
    await finish(tester);
  });

  testWidgets('the computer adds a TV, moves the channel and stops', (
    tester,
  ) async {
    late LineupReceiver receiver;
    await start(
      tester,
      profile: desktopProfile,
      nearChannels: backupChannels,
      farChannels: [
        backupChannels[1].copyWith(name: 'Only on the TV', number: 40),
      ],
    );
    await tester.runAsync(() async {
      receiver = LineupReceiver(
        lineup: far.lineup,
        player: far.coordinator,
        pairings: farPairings,
        name: () async => 'Living room',
        watch: far.coordinator.tune,
        port: 0,
      );
      receiver.addListener(() => receiver.prompt?.answer(true));
      await receiver.setOpen(true);
      await receiver.setPairingOpen(true);
    });

    // Nothing to continue yet.
    await tester.tap(find.byTooltip('Open Lineup menu'));
    await settle(tester);
    expect(find.byKey(const Key('app-menu-continue-on')), findsNothing);
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    await until(
      tester,
      () => near.player.loads.isNotEmpty,
      what: 'a channel here',
    );
    await settle(tester);
    await openMore(tester);
    await picture(tester, 'computer-1-more-menu');
    await tester.tap(find.byKey(const Key('app-menu-continue-on')));
    await settle(tester);
    expect(find.text('Add a TV'), findsOneWidget);
    await picture(tester, 'computer-2-add-a-tv');
    await tester.enterText(
      find.byKey(const Key('continue-address')),
      '127.0.0.1:${receiver.boundPort}',
    );
    await tester.tap(find.text('Find the TV'));
    await until(
      tester,
      () => find.byKey(const Key('pairing-code')).evaluate().isNotEmpty,
      what: 'the code',
    );
    await picture(tester, 'computer-3-code');
    await tester.tap(find.text('Yes, it matches'));
    await until(
      tester,
      () => find.text('Ready').evaluate().isNotEmpty,
      what: 'the TV in the list',
    );
    await picture(tester, 'computer-4-pick-a-tv');

    await tester.tap(find.text('Living room'));
    await until(
      tester,
      () => find.byKey(const Key('continue-replace')).evaluate().isNotEmpty,
      what: 'the question',
    );
    await picture(tester, 'computer-5-replace');
    await tester.tap(find.text('Keep it'));
    await until(
      tester,
      () => find.text('Ready').evaluate().isNotEmpty,
      what: 'the list again',
    );
    expect(far.lineup.channels, hasLength(1));
    final stops = near.player.stops;

    await tester.tap(find.text('Living room'));
    await until(
      tester,
      () => find.byKey(const Key('continue-replace')).evaluate().isNotEmpty,
      what: 'the question',
    );
    expect(near.player.stops, stops);
    await tester.tap(find.text('Replace'));
    await until(
      tester,
      () => find.byKey(const Key('continue-on')).evaluate().isEmpty,
      what: 'the TV to play',
    );
    expect(far.lineup.channels, hasLength(7));
    expect(far.coordinator.watchingChannelId, controller.currentChannelId);
    expect(near.player.stops, greaterThan(stops));

    await tester.runAsync(() async => receiver.dispose());
    await finish(tester);
  });

  testWidgets('a TV that went away leaves the computer playing', (
    tester,
  ) async {
    await start(
      tester,
      profile: desktopProfile,
      nearChannels: backupChannels,
      farChannels: const [],
    );
    await tester.runAsync(
      () => nearPairings.save(
        DevicePairing(
          id: List.filled(pairingIdLength, 1),
          key: List.filled(32, 2),
          device: 'gone',
          name: 'Bedroom',
          address: '127.0.0.1:1',
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await until(
      tester,
      () => near.player.loads.isNotEmpty,
      what: 'a channel here',
    );
    await settle(tester);
    final stops = near.player.stops;
    await openMore(tester);
    await tester.tap(find.byKey(const Key('app-menu-continue-on')));
    await until(
      tester,
      () => find.text('Lineup isn’t open there.').evaluate().isNotEmpty,
      what: 'the answer',
    );
    await picture(tester, 'computer-6-not-open');
    await tester.tap(find.text('Bedroom'));
    await settle(tester);
    expect(find.byKey(const Key('continue-on')), findsOneWidget);
    await tester.tap(find.text('Close').hitTestable());
    await settle(tester);
    expect(near.player.stops, stops);
    await finish(tester);
  });
}
