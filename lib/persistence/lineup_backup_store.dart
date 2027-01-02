import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app_store.dart';
import 'lineup_backup.dart';

const _maxCopies = 5;

/// Copies of lineups that were about to be replaced, kept on this device.
class LineupBackupStore {
  LineupBackupStore(this.directory);

  final Directory directory;
  Future<void> _writes = Future.value();

  /// The time it was made, then a number for copies made at the same time.
  static final _name = RegExp(r'^\d{8}T\d{9}Z-\d{3}\.json$');

  /// Keeps [backup], unless it has no channels or is the same as the newest
  /// copy. Throws when it can't be written: the caller must not replace a
  /// lineup that has no copy.
  Future<void> keep(LineupBackup backup) {
    final next = _writes.then((_) => _keep(backup));
    _writes = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _keep(LineupBackup backup) async {
    if (backup.lineup.channels.isEmpty) return;
    final copies = await _read(backup.scope);
    if (copies.firstOrNull case (_, final newest)?
        when lineupFingerprint(newest.lineup) ==
            lineupFingerprint(backup.lineup)) {
      return;
    }
    final folder = _folder(backup.scope);
    await folder.create(recursive: true);
    final file = await _unusedFile(folder, backup.createdAt);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsBytes(encodeLineupBackup(backup), flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    for (final (old, _) in copies.skip(_maxCopies - 1)) {
      try {
        await old.delete();
      } on FileSystemException {
        // One copy too many does no harm. The new copy is already safe.
      }
    }
  }

  /// Copies for one profile and server, newest first.
  Future<List<LineupBackup>> list(LineupScope scope) async => [
    for (final (_, backup) in await _read(scope)) backup,
  ];

  /// Leaves out what this version can't read, and so never deletes it either.
  Future<List<(File, LineupBackup)>> _read(LineupScope scope) async {
    final folder = _folder(scope);
    if (!await folder.exists()) return const [];
    final files = [
      await for (final entry in folder.list(followLinks: false))
        if (entry is File && _name.hasMatch(entry.uri.pathSegments.last)) entry,
    ]..sort((a, b) => b.path.compareTo(a.path));
    final copies = <(File, LineupBackup)>[];
    for (final file in files) {
      try {
        // The decoder checks the size again, but only after reading the file.
        if (await file.length() > maxLineupBackupBytes) continue;
        final backup = decodeLineupBackup(await file.readAsBytes());
        if (backup.scope.profileKey == scope.profileKey &&
            backup.scope.serverId == scope.serverId) {
          copies.add((file, backup));
        }
      } on LineupBackupException {
        // Damaged, or from a newer Lineup. It must not hide the others.
      } on FileSystemException {
        // The same goes for one that can't be opened.
      }
    }
    return copies;
  }

  Future<File> _unusedFile(Directory folder, DateTime createdAt) async {
    final stamp = createdAt.toIso8601String().replaceAll(RegExp('[-:.]'), '');
    // Keeps milliseconds only, so names sort the same with or without the
    // microseconds that some platforms report.
    final time = '${stamp.substring(0, 18)}Z';
    for (var number = 0; ; number++) {
      final file = File(
        '${folder.path}/$time-${'$number'.padLeft(3, '0')}.json',
      );
      if (!await file.exists()) return file;
    }
  }

  // Hashing the JSON list keeps profile and server IDs out of the path, and
  // keeps pairs apart that would match if simply joined.
  Directory _folder(LineupScope scope) {
    final key = jsonEncode([scope.profileKey, scope.serverId]);
    return Directory('${directory.path}/${sha256.convert(utf8.encode(key))}');
  }
}
