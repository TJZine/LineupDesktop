import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/persistence/lineup_backup.dart';
import 'package:lineup_desktop/persistence/lineup_backup_store.dart';

import '../support/lineup_backup_fixture.dart';

void main() {
  late Directory directory;
  late DateTime now;
  late LineupBackupStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('lineup-copies');
    now = DateTime.utc(2026, 12, 29, 6);
    store = LineupBackupStore(directory, clock: () => now);
  });
  tearDown(() => directory.delete(recursive: true));

  LineupBackup numbered(int number, {LineupScope scope = backupScope}) =>
      backupOf([
        backupChannels.first.copyWith(name: 'Lineup $number'),
      ], scope: scope);

  Future<LineupCopy?> keep(int number, {LineupScope scope = backupScope}) {
    now = now.add(const Duration(minutes: 1));
    return store.keep(numbered(number, scope: scope), LineupCopyReason.receive);
  }

  Future<List<String?>> names([LineupScope scope = backupScope]) async => [
    for (final copy in await store.list(scope))
      copy.backup?.lineup.channels.first.name,
  ];

  Directory folder() => directory.listSync().whereType<Directory>().single;

  test('a lineup with no channels adds no copy', () async {
    expect(
      await store.keep(backupOf(const []), LineupCopyReason.receive),
      isNull,
    );
    expect(await store.list(backupScope), isEmpty);
    expect(directory.listSync(), isEmpty);
  });

  test('five are kept, newest first, and the oldest goes first', () async {
    for (var number = 1; number <= 7; number++) {
      await keep(number);
    }
    expect(await names(), [
      'Lineup 7',
      'Lineup 6',
      'Lineup 5',
      'Lineup 4',
      'Lineup 3',
    ]);
    final newest = (await store.list(backupScope)).first;
    expect(newest.createdAt, now);
    expect(newest.reason, LineupCopyReason.receive);
  });

  test('the same lineup twice in a row is one copy', () async {
    final first = await keep(1);
    final again = await keep(1);
    expect(again!.createdAt, first!.createdAt);
    expect(await names(), ['Lineup 1']);
    await keep(2);
    await keep(1);
    expect(await names(), ['Lineup 1', 'Lineup 2', 'Lineup 1']);
  });

  test('two copies in the same millisecond both survive, in order', () async {
    await store.keep(numbered(1), LineupCopyReason.undo);
    now = now.add(const Duration(microseconds: 400));
    await store.keep(numbered(2), LineupCopyReason.receive);
    expect(await names(), ['Lineup 2', 'Lineup 1']);
  });

  test('a clock that went back never costs the copy just made', () async {
    for (var number = 1; number <= 5; number++) {
      await keep(number);
    }
    now = DateTime.utc(2020);
    await keep(6);
    expect(await names(), contains('Lineup 6'));
    expect(await names(), hasLength(5));
  });

  for (final failsWhenRenaming in [false, true]) {
    final step = failsWhenRenaming ? 'rename' : 'write';
    test(
      'a failed $step keeps the earlier copies, and the next works',
      () async {
        await keep(1);
        final failed = IOOverrides.runZoned(
          () => store.keep(numbered(2), LineupCopyReason.receive),
          createFile: (path) => _FailingFile(
            Zone.root.run(() => File(path)),
            failsWhenRenaming: failsWhenRenaming,
          ),
        );
        final next = keep(3);
        await expectLater(failed, throwsA(isA<FileSystemException>()));
        await next;
        expect(await names(), ['Lineup 3', 'Lineup 1']);
        expect(folder().listSync(), hasLength(2));
      },
    );
  }

  test(
    'files it cannot use stay, and never hide or push out the others',
    () async {
      await keep(1);
      void write(String name, List<int> bytes) =>
          File('${folder().path}/$name').writeAsBytesSync(bytes);
      write('20270101T000000000Z-000-receive.json', utf8.encode('damaged'));
      write(
        '20270102T000000000Z-000-receive.json',
        utf8.encode('{"format":"lineup-backup","version":2}'),
      );
      write(
        '20260101T000000000Z-000-delete.json',
        encodeLineupBackup(numbered(9)),
      );
      write('20270103T000000000Z-000-receive.json.tmp', utf8.encode('partial'));
      write('notes.txt', utf8.encode('mine'));
      expect(await names(), [null, null, 'Lineup 1', 'Lineup 9']);
      expect((await store.list(backupScope)).last.reason, isNull);
      for (var number = 2; number <= 6; number++) {
        await keep(number);
      }
      expect(await names(), [
        null,
        null,
        'Lineup 6',
        'Lineup 5',
        'Lineup 4',
        'Lineup 3',
        'Lineup 2',
      ]);
      expect(File('${folder().path}/notes.txt').existsSync(), isTrue);
      expect(
        File('${folder().path}/20270103T000000000Z-000-receive.json.tmp')
            .existsSync(),
        isTrue,
      );
    },
  );

  test('profiles and servers never see each other’s copies', () async {
    const one = LineupScope(profileKey: 'ab', serverId: 'c');
    const two = LineupScope(profileKey: 'a', serverId: 'bc');
    await keep(1, scope: one);
    await keep(2, scope: two);
    expect(await names(one), ['Lineup 1']);
    expect(await names(two), ['Lineup 2']);
    for (final entry in directory.listSync(recursive: true)) {
      expect(
        entry.path.substring(directory.path.length),
        matches(RegExp(r'^/[0-9a-f]{64}(/\d{8}T\d{9}Z-000-receive\.json)?$')),
      );
    }
  });

  test('overlapping calls finish in the order they were made', () async {
    await Future.wait([
      for (var number = 1; number <= 4; number++) keep(number),
    ]);
    expect(await names(), ['Lineup 4', 'Lineup 3', 'Lineup 2', 'Lineup 1']);
  });
}

class _FailingFile implements File {
  _FailingFile(this.file, {required this.failsWhenRenaming});

  final File file;
  final bool failsWhenRenaming;

  @override
  String get path => file.path;

  @override
  Future<bool> exists() => file.exists();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => file.delete();

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await file.writeAsBytes(bytes, flush: flush);
    if (!failsWhenRenaming) throw const FileSystemException('disk full');
    return this;
  }

  @override
  Future<File> rename(String newPath) =>
      throw const FileSystemException('cannot rename');

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
