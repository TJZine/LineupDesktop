import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/devices/device_link.dart';
import 'package:lineup_desktop/devices/device_pairings.dart';
import 'package:lineup_desktop/devices/lineup_receiver.dart';
import 'package:lineup_desktop/devices/lineup_sender.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/persistence/lineup_backup.dart';
import 'package:lineup_desktop/playback/native_player.dart';

import '../support/lineup_backup_fixture.dart';
import '../support/memory_secret.dart';
import '../support/synthetic_device.dart';
import '../support/wire.dart';

/// Two whole Lineups, each with its own storage, talking over real sockets.
void main() {
  late Directory directory;
  late SyntheticDevice computer;
  late SyntheticDevice tv;
  late DevicePairings computerPairings;
  late DevicePairings tvPairings;
  late LineupSender sender;
  late LineupReceiver receiver;
  late Wire wire;
  late bool tvIsEditing;

  setUp(() async {
    tvIsEditing = false;
    TestWidgetsFlutterBinding.ensureInitialized();
    directory = await Directory.systemTemp.createTemp('lineup-continue');
    computer = SyntheticDevice(Directory('${directory.path}/computer'));
    computerPairings = DevicePairings(MemorySecret());
    tvPairings = DevicePairings(MemorySecret());
    sender = LineupSender(computerPairings);
  });

  Future<void> startTv(SyntheticDevice device, List<Channel> channels) async {
    tv = device;
    await tv.start(channels: channels);
    receiver = LineupReceiver(
      lineup: tv.lineup,
      player: tv.coordinator,
      pairings: tvPairings,
      name: () async => 'Living room',
      watch: tv.coordinator.tune,
      port: 0,
      answerLimit: const Duration(milliseconds: 400),
      isEditing: () => tvIsEditing,
    );
    await receiver.setOpen(true);
    await receiver.setPairingOpen(true);
    wire = await Wire.to(receiver.boundPort!);
    void yes() => receiver.prompt?.answer(true);
    receiver.addListener(yes);
    await sender.pair(
      name: 'Laptop',
      address: wire.address,
      confirm: (_, _) async => true,
    );
    // The TV saves last, after the computer already has the pairing.
    while ((await tvPairings.all()).isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    receiver.removeListener(yes);
    await receiver.setPairingOpen(false);
  }

  Future<void> start({
    List<Channel>? computerChannels,
    List<Channel>? tvChannels,
    String tvServer = 'server-1',
  }) async {
    await computer.start(channels: computerChannels ?? backupChannels);
    await startTv(
      SyntheticDevice(Directory('${directory.path}/tv'), serverId: tvServer),
      tvChannels ?? backupChannels,
    );
  }

  tearDown(() async {
    receiver.dispose();
    await wire.close();
    computer.dispose();
    tv.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await directory.delete(recursive: true);
  });

  String lineupOn(SyntheticDevice device) =>
      lineupFingerprint(device.lineup.lineupBackup()!.lineup);

  Future<String> savedOn(SyntheticDevice device) async => lineupFingerprint(
    (await FileAppStore(device.directory).load()).state.lineupFor(device.scope),
  );

  Future<ContinueOutcome> continueOn(
    String channelId, {
    bool? replaceItsChanges,
    void Function(ContinueStep step)? onStep,
  }) async {
    final [pairing] = await computerPairings.all();
    final program = (await computer.guide.ensureCurrentProgram(channelId))!;
    return sender.continueOn(
      pairing,
      backup: computer.lineup.lineupBackup()!,
      channel: computer.lineup.channels.firstWhere(
        (channel) => channel.id == channelId,
      ),
      programId: program.scheduled.item.id,
      programStart: program.scheduled.start,
      at: DateTime.now(),
      replaceItsChanges: () async =>
          replaceItsChanges ?? (throw StateError('was not expected to ask')),
      onStep: onStep,
    );
  }

  Future<void> expectSameProgram(String channelId) async {
    final here = (await computer.guide.ensureCurrentProgram(channelId))!;
    final there = tv.coordinator.watchingProgram!;
    expect(tv.coordinator.watchingChannelId, channelId);
    expect(there.scheduled.item.id, here.scheduled.item.id);
    expect(there.scheduled.start, here.scheduled.start);
  }

  group('a TV with the same lineup', () {
    test('just tunes, for every kind of channel', () async {
      await start();
      final scans = tv.plex.scans;
      for (final channel in backupChannels) {
        expect(await continueOn(channel.id), ContinueOutcome.playing);
        await expectSameProgram(channel.id);
        await tv.coordinator.stop();
        tv.player.emit(
          const PlayerStatus(state: PlayerState.stopped, message: 'Stopped'),
        );
        await Future<void>.delayed(Duration.zero);
      }
      expect(tv.plex.scans, scans);
      expect(await tv.lineup.copies!.list(tv.scope), isEmpty);
      expect(receiver.replacedBy, isNull);
    });

    test('tunes without asking about differences in other channels', () async {
      await start(tvChannels: backupChannels.take(3).toList());
      final before = lineupOn(tv);
      expect(await continueOn('channel-2'), ContinueOutcome.playing);
      expect(lineupOn(tv), before);
    });

    test('has nothing to do when it already plays that channel', () async {
      await start();
      await continueOn('channel-1');
      final loads = tv.player.loads.length;
      expect(await continueOn('channel-1'), ContinueOutcome.playing);
      expect(tv.player.loads, hasLength(loads));
    });
  });

  group('a TV with another lineup', () {
    final own = [
      backupChannels.first.copyWith(name: 'Only on the TV', number: 40),
    ];

    test('asks first, keeps a copy, and undo brings it back', () async {
      await start(tvChannels: own);
      final before = lineupOn(tv);
      final steps = <ContinueStep>[];
      expect(
        await continueOn(
          'channel-5',
          replaceItsChanges: true,
          onStep: steps.add,
        ),
        ContinueOutcome.playing,
      );
      expect(steps, [ContinueStep.readingLibraries]);
      await expectSameProgram('channel-5');
      expect(lineupOn(tv), lineupOn(computer));
      expect(await savedOn(tv), lineupOn(computer));
      expect(receiver.replacedBy, 'Laptop');

      expect(await receiver.undo(), isTrue);
      expect(receiver.replacedBy, isNull);
      expect(lineupOn(tv), before);
      expect(await savedOn(tv), before);
    });

    test('keeps it when the person on the computer says no', () async {
      await start(tvChannels: own);
      final before = lineupOn(tv);
      expect(
        await continueOn('channel-5', replaceItsChanges: false),
        ContinueOutcome.keptItsLineup,
      );
      expect(lineupOn(tv), before);
      expect(await tv.lineup.copies!.list(tv.scope), isEmpty);
    });

    test('is only asked about changes that were made on the TV', () async {
      await start(tvChannels: own);
      await continueOn('channel-5', replaceItsChanges: true);
      await tv.coordinator.stop();
      tv.player.emit(
        const PlayerStatus(state: PlayerState.stopped, message: 'Stopped'),
      );
      // Changed on the computer only: nothing of the TV's own is lost.
      final channel = computer.lineup.channels[4];
      await computer.lineup.saveChannel(
        Channel.fromJson(channel.toJson()..['playbackMode'] = 'shuffle'),
        expectedBase: channel,
      );
      expect(await continueOn('channel-5'), ContinueOutcome.playing);
      await expectSameProgram('channel-5');

      await tv.lineup.setFavorite('channel-1', true);
      final again = computer.lineup.channels[4];
      await computer.lineup.saveChannel(
        Channel.fromJson(again.toJson()..['playbackMode'] = 'sequential'),
        expectedBase: again,
      );
      final before = lineupOn(tv);
      final asked = continueOn('channel-5', replaceItsChanges: false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      receiver.prompt?.answer(true);
      expect(await asked, ContinueOutcome.keptItsLineup);
      expect(lineupOn(tv), before);
    });

    test('is not replaced when no copy can be kept', () async {
      await start(tvChannels: own);
      final before = lineupOn(tv);
      File('${tv.directory.path}/backups').writeAsStringSync('in the way');
      expect(
        await continueOn('channel-5', replaceItsChanges: true),
        ContinueOutcome.couldNotReplace,
      );
      expect(lineupOn(tv), before);
      expect(tv.lineup.stage.name, 'ready');
    });

    test('ends up with the old lineup or the new one if cut off', () async {
      await start(tvChannels: own);
      final before = lineupOn(tv);
      final after = lineupOn(computer);
      wire.cutAfter = null;
      // Handshake, request, partway into the lineup, and just before its end.
      final size = encodeLineupBackup(computer.lineup.lineupBackup()!).length;
      for (final cut in [50, 90, 700, 3000, size, size + 500]) {
        wire.cutAfter = cut;
        try {
          await continueOn('channel-5', replaceItsChanges: true);
        } on LinkException {
          // The computer notices, and goes on playing.
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(await savedOn(tv), lineupOn(tv));
        expect(lineupOn(tv), anyOf(before, after), reason: 'cut at $cut');
        if (cut <= size) expect(lineupOn(tv), before, reason: 'cut at $cut');
      }
      wire.cutAfter = null;
      expect(
        await continueOn('channel-5', replaceItsChanges: true),
        ContinueOutcome.playing,
      );
      expect(lineupOn(tv), after);
    });
  });

  group('a TV that is already playing', () {
    setUp(() async {
      await start();
      expect(await tv.coordinator.tune('channel-1'), isTrue);
      while (tv.coordinator.watchingChannelId == null) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    });

    for (final (name, answer) in [('a no', false), ('no answer', null)]) {
      test('keeps playing after $name', () async {
        String? asked;
        receiver.addListener(() {
          final prompt = receiver.prompt;
          if (prompt == null) return;
          asked = '${prompt.computer}: ${prompt.channel}';
          if (answer != null) prompt.answer(answer);
        });
        final steps = <ContinueStep>[];
        expect(
          await continueOn('channel-2', onStep: steps.add),
          ContinueOutcome.declined,
        );
        expect(asked, 'Laptop: 2, Shuffled shows');
        expect(steps, [ContinueStep.askingTv]);
        expect(receiver.prompt, isNull);
        expect(tv.coordinator.watchingChannelId, 'channel-1');
      });
    }

    test('switches after a yes', () async {
      receiver.addListener(() => receiver.prompt?.answer(true));
      expect(await continueOn('channel-2'), ContinueOutcome.playing);
      await expectSameProgram('channel-2');
    });

    test('deals with one computer at a time', () async {
      final first = continueOn('channel-2');
      while (receiver.prompt == null) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final other = LineupSender(computerPairings);
      final [pairing] = await computerPairings.all();
      expect((await other.look(pairing, computer.scope)).watching, 'Movies');
      expect(await continueOn('channel-3'), ContinueOutcome.busy);
      expect(await first, ContinueOutcome.declined);
    });

    test('leaving Lineup on the TV answers no', () async {
      final attempt = continueOn('channel-2');
      while (receiver.prompt == null) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await receiver.setOpen(false);
      expect(await attempt, ContinueOutcome.declined);
    });
  });

  test('someone changing channels on the TV is asked first', () async {
    await start(tvChannels: backupChannels.take(2).toList());
    tvIsEditing = true;
    final before = lineupOn(tv);
    expect(await continueOn('channel-5'), ContinueOutcome.declined);
    expect(lineupOn(tv), before);
  });

  test('an old library list on the TV is read again first', () async {
    await start();
    // The TV read its libraries before one movie was added.
    final complete = tv.plex.media;
    tv.plex.media = complete.skip(1).toList();
    expect(await tv.coordinator.reloadLineup(), isTrue);
    tv.plex.media = complete;
    final scans = tv.plex.scans;
    final steps = <ContinueStep>[];
    expect(
      await continueOn('channel-1', onStep: steps.add),
      ContinueOutcome.playing,
    );
    expect(steps, [ContinueStep.readingLibraries]);
    expect(tv.plex.scans, greaterThan(scans));
    await expectSameProgram('channel-1');
  });

  test('a TV that is left while it reads does not start playing', () async {
    await start();
    tv.plex.media = tv.plex.media.skip(1).toList();
    expect(await tv.coordinator.reloadLineup(), isTrue);
    final gate = Completer<void>();
    tv.plex.scanGate = gate.future;
    final outcome = continueOn(
      'channel-1',
      onStep: (_) async {
        await receiver.setOpen(false);
        gate.complete();
      },
    );
    expect(await outcome, ContinueOutcome.declined);
    expect(tv.player.loads, isEmpty);
  });

  test('a TV that still finds other programs says so', () async {
    await start();
    tv.plex.media = tv.plex.media.skip(1).toList();
    expect(await tv.coordinator.reloadLineup(), isTrue);
    expect(await continueOn('channel-1'), ContinueOutcome.playingOtherProgram);
  });

  test('another server on the TV changes nothing there', () async {
    await start(tvServer: 'server-2');
    final before = lineupOn(tv);
    final [pairing] = await computerPairings.all();
    expect(
      (await sender.look(pairing, computer.scope)).state,
      TvState.otherLineup,
    );
    expect(await continueOn('channel-1'), ContinueOutcome.otherLineup);
    expect(lineupOn(tv), before);
    expect(tv.player.loads, isEmpty);
  });

  test('a TV that is still being set up says it is not ready', () async {
    await start(tvChannels: const []);
    final [pairing] = await computerPairings.all();
    expect(
      (await sender.look(pairing, computer.scope)).state,
      TvState.notReady,
    );
    expect(await continueOn('channel-1'), ContinueOutcome.notReady);
  });

  test('a TV that cannot show the picture says so', () async {
    await start();
    tv.player.showsPicture = false;
    final attempt = continueOn('channel-1');
    while (tv.player.loads.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    tv.player.emit(
      const PlayerStatus(state: PlayerState.error, message: 'No picture'),
    );
    expect(await attempt, ContinueOutcome.couldNotPlay);
  });

  group('strangers', () {
    test('a forgotten computer is refused', () async {
      await start();
      await receiver.setPairingOpen(true);
      await receiver.forget((await tvPairings.all()).single);
      await expectLater(
        continueOn('channel-1'),
        throwsA(
          isA<LinkException>().having(
            (error) => error.problem,
            'problem',
            LinkProblem.notPaired,
          ),
        ),
      );
      expect(tv.player.loads, isEmpty);
    });

    test('nothing listens without a paired computer or the page', () async {
      await start();
      expect(receiver.boundPort, isNotNull);
      await receiver.forget((await tvPairings.all()).single);
      expect(receiver.boundPort, isNull);
      await receiver.setPairingOpen(true);
      expect(receiver.boundPort, isNotNull);
      await receiver.setOpen(false);
      expect(receiver.boundPort, isNull);
    });

    test('pairing needs the page to be open', () async {
      await start();
      await expectLater(
        LineupSender(DevicePairings(MemorySecret())).pair(
          name: 'Stranger',
          address: wire.address,
          confirm: (_, _) async => true,
        ),
        throwsA(
          isA<LinkException>().having(
            (error) => error.problem,
            'problem',
            LinkProblem.notPairing,
          ),
        ),
      );
      expect(receiver.prompt, isNull);
      expect(await tvPairings.all(), hasLength(1));
    });

    test('a recorded hand-off played back does nothing', () async {
      await start();
      expect(await continueOn('channel-1'), ContinueOutcome.playing);
      final recording = wire.toTv.toBytes();
      await tv.coordinator.tune('channel-2');
      final loads = tv.player.loads.length;
      final before = lineupOn(tv);
      // The TV hangs up on it, which the fold below waits for.
      // ignore: close_sinks
      final replay = await Socket.connect('127.0.0.1', receiver.boundPort!);
      final answer = replay.fold<int>(
        0,
        (total, bytes) => total + bytes.length,
      );
      replay.add(recording);
      // One accepting byte and the TV's half of a handshake, never more.
      expect(await answer, 1 + 2 + 48);
      expect(tv.player.loads, hasLength(loads));
      expect(receiver.prompt, isNull);
      expect(lineupOn(tv), before);
    });

    test('silent connections cannot pile up', () async {
      await start();
      final sockets = [
        for (var index = 0; index < 5; index++)
          await Socket.connect('127.0.0.1', receiver.boundPort!),
      ];
      // The fifth is turned away at once. The others have five seconds.
      await sockets.last.drain<void>().timeout(const Duration(seconds: 1));
      for (final socket in sockets) {
        socket.destroy();
      }
    });
  });

  test('neither device ever says its Plex sign-in, name or artwork', () async {
    await start(
      tvChannels: [backupChannels.first.copyWith(name: 'Own', number: 40)],
    );
    // Each side in turn talks to a listener that knows the key, and so sees
    // everything that is said, not only what crosses the network.
    final said = <String>[];
    final [paired] = await computerPairings.all();
    // Closed by the tear-down below.
    // ignore: close_sinks
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    server.listen((socket) async {
      final link = await DeviceLink.accept(socket, admit: (_) => paired);
      const wait = Duration(seconds: 2);
      said.add(jsonEncode(await link.receive(wait)));
      await link.send({'step': 'lineup', 'ownChanges': false});
      said.add(
        utf8.decode(await link.receiveBytes(maxLineupBackupBytes, wait)),
      );
      await link.send({'step': 'done', 'outcome': 'playing'});
    });
    await computerPairings.save(paired.at('127.0.0.1:${server.port}'));
    expect(await continueOn('channel-5'), ContinueOutcome.playing);
    expect(said, hasLength(2));

    final [host, port] = wire.address.split(':');
    for (final request in [
      {'type': 'status'},
      {'type': 'continue', ...jsonDecode(said.first) as Map<String, Object?>},
    ]) {
      final link = await DeviceLink.open(
        host,
        port: int.parse(port),
        pairing: paired,
      );
      await link.send(request);
      while (true) {
        final Map<String, Object?> answer;
        try {
          answer = await link.receive(const Duration(seconds: 2));
        } on LinkException {
          break;
        }
        said.add(jsonEncode(answer));
        if (answer['step'] == 'lineup') {
          await link.sendBytes(utf8.encode(said[1]));
        }
      }
    }
    expect(said.last, contains('playing'));
    expect(said.length, greaterThanOrEqualTo(6));
    for (final private in [
      syntheticPlexToken,
      'http',
      'plex.invalid',
      'dropped',
      'lineup-desktop-test',
      'Owner',
    ]) {
      expect(said.join('\n'), isNot(contains(private)));
    }
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      expect(file.readAsStringSync(), isNot(contains(syntheticPlexToken)));
    }
  });
}
