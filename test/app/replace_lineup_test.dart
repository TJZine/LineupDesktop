import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/persistence/lineup_backup.dart';
import 'package:lineup_desktop/persistence/lineup_backup_store.dart';

import '../support/lineup_backup_fixture.dart';
import '../support/synthetic_device.dart';

void main() {
  late Directory directory;
  late SyntheticDevice device;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    directory = await Directory.systemTemp.createTemp('lineup-replace');
    device = SyntheticDevice(directory);
  });
  tearDown(() async {
    device.dispose();
    // Work that a test left running may still hold a file for a moment.
    await Future<void>.delayed(Duration.zero);
    await directory.delete(recursive: true);
  });

  final own = backupChannels.take(2).toList();
  LineupBackup incoming({LineupScope? scope, Set<String>? libraryIds}) =>
      backupOf(
        backupChannels.skip(2).toList(),
        scope: scope ?? device.scope,
        libraryIds: libraryIds ?? {'1', '2'},
        order: ChannelOrder.grouped,
      );
  String current() => lineupFingerprint(device.lineup.lineupBackup()!.lineup);
  Future<String> saved() async => lineupFingerprint(
    (await FileAppStore(directory).load()).state.lineupFor(device.scope),
  );
  Future<bool> replace(
    LineupBackup next, {
    LineupCopyReason reason = LineupCopyReason.receive,
  }) => device.coordinator.replaceLineup(
    next,
    expected: current(),
    reason: reason,
  );

  test(
    'the new lineup is saved, loaded and ready, with the old one copied',
    () async {
      await device.start(channels: own);
      final before = current();
      final scans = device.plex.scans;
      expect(await replace(incoming()), isTrue);
      final after = lineupFingerprint(incoming().lineup);
      expect(current(), after);
      expect(await saved(), after);
      expect(device.lineup.stage, SetupStage.ready);
      expect(device.lineup.channelOrder, ChannelOrder.grouped);
      expect(device.plex.scans, scans + 2);
      final copies = await device.lineup.copies!.list(device.scope);
      expect(copies.single.reason, LineupCopyReason.receive);
      expect(lineupFingerprint(copies.single.backup!.lineup), before);
      expect(await device.coordinator.tune('channel-5'), isTrue);
    },
  );

  test('a channel that is playing can disappear', () async {
    await device.start(channels: own);
    expect(await device.coordinator.tune('channel-1'), isTrue);
    expect(await replace(incoming()), isTrue);
    expect(device.coordinator.watchingChannelId, isNull);
    expect(device.coordinator.error, isNull);
    expect(await device.coordinator.tune('channel-3'), isTrue);
  });

  test(
    'undo brings back what was there, and undoing that goes forward',
    () async {
      await device.start(channels: own);
      final before = current();
      expect(await device.lineup.previousLineup(), isNull);
      await replace(incoming());
      final after = current();
      await replace(
        (await device.lineup.previousLineup())!.backup!,
        reason: LineupCopyReason.undo,
      );
      expect(current(), before);
      expect(await saved(), before);
      expect(device.lineup.stage, SetupStage.ready);
      final forward = await device.lineup.previousLineup();
      expect(forward!.reason, LineupCopyReason.undo);
      expect(lineupFingerprint(forward.backup!.lineup), after);
    },
  );

  group('nothing is replaced', () {
    Future<void> expectRefused(
      Future<void> Function() attempt,
      Matcher error,
    ) async {
      await device.start(channels: own);
      expect(await device.coordinator.tune('channel-1'), isTrue);
      final before = current();
      await expectLater(attempt(), throwsA(error));
      expect(current(), before);
      expect(await saved(), before);
      expect(device.lineup.stage, SetupStage.ready);
      expect(device.coordinator.watchingChannelId, 'channel-1');
    }

    test(
      'without a copy',
      () => expectRefused(() {
        // The copies folder can't be made while a file has its name.
        File('${directory.path}/backups').writeAsStringSync('in the way');
        return replace(incoming());
      }, isA<FileSystemException>()),
    );

    test(
      'when the new lineup cannot be saved',
      () => expectRefused(() async {
        final state = File('${directory.path}/state.json');
        final bytes = state.readAsBytesSync();
        state.deleteSync();
        final blocked = Directory(state.path)..createSync();
        File('${blocked.path}/file').createSync();
        try {
          await replace(incoming());
        } finally {
          blocked.deleteSync(recursive: true);
          state.writeAsBytesSync(bytes);
        }
      }, isA<FileSystemException>()),
    );

    test(
      'when it changed since it was compared',
      () => expectRefused(
        () => device.coordinator.replaceLineup(
          incoming(),
          expected: 'an older lineup',
          reason: LineupCopyReason.receive,
        ),
        isA<ChannelStateConflictException>(),
      ),
    );

    test(
      'for another profile or server',
      () => expectRefused(
        () => replace(
          incoming(
            scope: const LineupScope(profileKey: 'child', serverId: 'server-1'),
          ),
        ),
        isA<LineupScopeSuperseded>(),
      ),
    );

    test(
      'by a lineup with no channels',
      () => expectRefused(
        () => replace(backupOf(const [], scope: device.scope)),
        isA<FormatException>(),
      ),
    );
  });

  test('stopping while the libraries are read leaves the new lineup', () async {
    await device.start(channels: own);
    device.plex.scanGate = Completer<void>().future;
    unawaited(replace(incoming()));
    while (!device.lineup.restoringSavedLineup) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final after = lineupFingerprint(incoming().lineup);
    expect(await saved(), after);
    final restarted = SyntheticDevice(directory);
    addTearDown(restarted.dispose);
    await restarted.start();
    expect(restarted.lineup.stage, SetupStage.ready);
    expect(restarted.lineup.channels, hasLength(5));
  });

  test('a change made while waiting its turn is not lost', () async {
    await device.start(channels: own);
    final expected = current();
    final renamed = device.lineup.saveChannel(
      device.lineup.channels.first.copyWith(name: 'Renamed here'),
      expectedBase: device.lineup.channels.first,
    );
    await expectLater(
      device.coordinator.replaceLineup(
        incoming(),
        expected: expected,
        reason: LineupCopyReason.receive,
      ),
      throwsA(isA<ChannelStateConflictException>()),
    );
    await renamed;
    expect(device.lineup.channels.first.name, 'Renamed here');
  });
}
