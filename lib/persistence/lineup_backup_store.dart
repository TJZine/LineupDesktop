import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app_store.dart';
import 'lineup_backup.dart';

const _maxCopies = 5;

/// Why a copy was kept. A copy from a newer Lineup may give another reason.
enum LineupCopyReason {
  /// A lineup from another device was about to replace this one.
  receive,

  /// The person was about to go back to an earlier lineup.
  undo,
}

class LineupCopy {
  const LineupCopy._(this._file, this.createdAt, this.reason, this.backup);

  final File _file;
  final DateTime createdAt;

  /// Null when this version of Lineup doesn't know the reason.
  final LineupCopyReason? reason;

  /// Null when the copy is damaged or was made by a newer Lineup.
  final LineupBackup? backup;
}

/// Copies of lineups that were about to be replaced, kept on this device.
class LineupBackupStore {
  LineupBackupStore(this.directory, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Directory directory;
  final DateTime Function() _clock;
  Future<void> _writes = Future.value();

  static final _name = RegExp(
    r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(\d{3})Z-(\d{3})-([a-z]+)\.json$',
  );

  /// Keeps [backup] and returns its copy. Returns null for a lineup with no
  /// channels, which is nothing to go back to. Throws when it can't be written:
  /// the caller must not replace a lineup that has no copy.
  Future<LineupCopy?> keep(LineupBackup backup, LineupCopyReason reason) {
    final next = _writes.then((_) => _keep(backup, reason));
    _writes = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<LineupCopy?> _keep(
    LineupBackup backup,
    LineupCopyReason reason,
  ) async {
    if (backup.lineup.channels.isEmpty) return null;
    final copies = await list(backup.scope);
    final newest = copies.firstOrNull;
    if (newest?.backup case final saved?
        when lineupFingerprint(saved.lineup) ==
            lineupFingerprint(backup.lineup)) {
      return newest;
    }
    final folder = _folder(backup.scope);
    await folder.create(recursive: true);
    final createdAt = _clock().toUtc();
    final file = await _unusedFile(folder, createdAt, reason);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsBytes(encodeLineupBackup(backup), flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    // Unreadable copies stay for a newer Lineup or a person to look at.
    for (final old
        in copies.where((copy) => copy.backup != null).skip(_maxCopies - 1)) {
      try {
        await old._file.delete();
      } on FileSystemException {
        // One copy too many does no harm. The new copy is already safe.
      }
    }
    return LineupCopy._(file, createdAt, reason, backup);
  }

  /// Copies for one profile and server, newest first.
  Future<List<LineupCopy>> list(LineupScope scope) async {
    final folder = _folder(scope);
    if (!await folder.exists()) return const [];
    final files = <String, File>{
      await for (final entry in folder.list(followLinks: false))
        if (entry is File) entry.uri.pathSegments.last: entry,
    };
    final names = files.keys.where(_name.hasMatch).toList()
      ..sort((a, b) => b.compareTo(a));
    return [for (final name in names) await _read(files[name]!, name, scope)];
  }

  Future<LineupCopy> _read(File file, String name, LineupScope scope) async {
    final parts = _name.firstMatch(name)!;
    int part(int index) => int.parse(parts[index]!);
    LineupBackup? backup;
    try {
      // The decoder checks the size again, but only after reading the file.
      if (await file.length() <= maxLineupBackupBytes) {
        backup = decodeLineupBackup(await file.readAsBytes());
        if (backup.scope.profileKey != scope.profileKey ||
            backup.scope.serverId != scope.serverId) {
          backup = null;
        }
      }
    } on LineupBackupException {
      // One damaged copy must not hide the others.
    } on FileSystemException {
      // The same goes for one that can't be opened.
    }
    return LineupCopy._(
      file,
      DateTime.utc(
        part(1),
        part(2),
        part(3),
        part(4),
        part(5),
        part(6),
        part(7),
      ),
      LineupCopyReason.values.asNameMap()[parts[9]],
      backup,
    );
  }

  Future<File> _unusedFile(
    Directory folder,
    DateTime createdAt,
    LineupCopyReason reason,
  ) async {
    final stamp = createdAt.toIso8601String().replaceAll(RegExp('[-:.]'), '');
    // Keeps milliseconds only, so names sort the same with or without the
    // microseconds that some platforms report.
    final time = '${stamp.substring(0, 18)}Z';
    final used = {
      await for (final entry in folder.list(followLinks: false))
        entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty),
    };
    for (var sequence = 0; ; sequence++) {
      final prefix = '$time-${'$sequence'.padLeft(3, '0')}-';
      if (used.any((name) => name.startsWith(prefix))) continue;
      return File('${folder.path}/$prefix${reason.name}.json');
    }
  }

  // Hashing the JSON list keeps profile and server IDs out of the path, and
  // keeps pairs apart that would match if simply joined.
  Directory _folder(LineupScope scope) {
    final key = jsonEncode([scope.profileKey, scope.serverId]);
    return Directory('${directory.path}/${sha256.convert(utf8.encode(key))}');
  }
}
