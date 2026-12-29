import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../channels/channel.dart';
import 'app_store.dart';

const maxLineupBackupBytes = 16 * 1024 * 1024;
const _maxBackupChannels = 1000;
const _format = 'lineup-backup';
const _version = 1;

/// One lineup, for one Plex profile on one server, in the form that is copied
/// before a lineup is replaced and sent to another device.
///
/// It holds what decides which program is on, and nothing that grants access
/// or describes a person: [lineup] is always trimmed and never carries the
/// channel being watched.
class LineupBackup {
  LineupBackup({
    required DateTime createdAt,
    required this.appVersion,
    required this.platform,
    required this.scope,
    required this.serverName,
    required ScopedLineup lineup,
  }) : createdAt = createdAt.toUtc(),
       lineup = ScopedLineup(
         libraryIds: lineup.libraryIds,
         channels: lineup.channels.map(trimmedChannel).toList(),
         currentChannelId: null,
         channelOrder: lineup.channelOrder,
       );

  final DateTime createdAt;
  final String appVersion;
  final String platform;
  final LineupScope scope;
  final String serverName;
  final ScopedLineup lineup;
}

enum LineupBackupProblem { notABackup, newerVersion, damaged, tooBig }

/// Deliberately holds no detail: a [FormatException] can quote its source.
class LineupBackupException implements Exception {
  const LineupBackupException(this.problem);

  final LineupBackupProblem problem;

  @override
  String toString() => 'LineupBackupException(${problem.name})';
}

List<int> encodeLineupBackup(LineupBackup backup) => utf8.encode(
  jsonEncode({
    'format': _format,
    'version': _version,
    'createdAt': backup.createdAt.toIso8601String(),
    'app': {'version': backup.appVersion, 'platform': backup.platform},
    'server': {'id': backup.scope.serverId, 'name': backup.serverName},
    'profileKey': backup.scope.profileKey,
    'lineup': _lineupJson(backup.lineup),
  }),
);

/// Throws [LineupBackupException] and nothing else.
LineupBackup decodeLineupBackup(List<int> bytes) {
  if (bytes.length > maxLineupBackupBytes) {
    throw const LineupBackupException(LineupBackupProblem.tooBig);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } catch (_) {
    throw const LineupBackupException(LineupBackupProblem.notABackup);
  }
  if (decoded is! Map || decoded['format'] != _format) {
    throw const LineupBackupException(LineupBackupProblem.notABackup);
  }
  // A newer format may have changed every other field.
  if (decoded['version'] case final int version when version > _version) {
    throw const LineupBackupException(LineupBackupProblem.newerVersion);
  }
  try {
    return _backupFromJson(decoded);
  } catch (_) {
    // Also reached by a StackOverflowError from absurdly nested sources.
    throw const LineupBackupException(LineupBackupProblem.damaged);
  }
}

LineupBackup _backupFromJson(Object? value) {
  final json = _fields(value, const {
    'format',
    'version',
    'createdAt',
    'app',
    'server',
    'profileKey',
    'lineup',
  });
  final app = _fields(json['app'], const {'version', 'platform'});
  final server = _fields(json['server'], const {'id', 'name'});
  final lineup = _fields(json['lineup'], const {
    'libraryIds',
    'channelOrder',
    'channels',
  });
  final createdAt = DateTime.parse(_text(json['createdAt']));
  final libraryIds = (lineup['libraryIds'] as List).map(_text).toList();
  final channels = lineup['channels'] as List;
  if (json['version'] != _version ||
      !createdAt.isUtc ||
      libraryIds.toSet().length != libraryIds.length ||
      channels.length > _maxBackupChannels) {
    throw const FormatException();
  }
  final decoded = channels.map(Channel.fromJson).toList();
  validateChannels(decoded);
  return LineupBackup(
    createdAt: createdAt,
    appVersion: _text(app['version']),
    platform: _text(app['platform']),
    scope: LineupScope(
      profileKey: _text(json['profileKey']),
      serverId: _text(server['id']),
    ),
    serverName: server['name'] as String,
    lineup: ScopedLineup(
      libraryIds: libraryIds.toSet(),
      channels: decoded,
      currentChannelId: null,
      channelOrder: ChannelOrder.values.byName(_text(lineup['channelOrder'])),
    ),
  );
}

Map<String, Object?> _fields(Object? value, Set<String> names) {
  final json = Map<String, Object?>.from(value as Map);
  if (json.length != names.length || !names.every(json.containsKey)) {
    throw const FormatException();
  }
  return json;
}

String _text(Object? value) =>
    value is String && value.isNotEmpty ? value : throw const FormatException();

/// Equal lineups give equal text: neither library order nor map order counts.
Map<String, Object?> _lineupJson(ScopedLineup lineup) => {
  'libraryIds': lineup.libraryIds.toList()..sort(),
  'channelOrder': lineup.channelOrder.name,
  'channels': [for (final channel in lineup.channels) channel.toJson()],
};

/// Keeps every channel field, and only what a stored program needs to be found
/// again and to hold its place in the schedule. The resolver reads the rest
/// from the library by ID.
Channel trimmedChannel(Channel channel) => Channel(
  id: channel.id,
  number: channel.number,
  name: channel.name,
  source: _trimmedSource(channel.source),
  playbackMode: channel.playbackMode,
  anchor: channel.anchor,
  shuffleSeed: channel.shuffleSeed,
  blockSize: channel.blockSize,
  builderKey: channel.builderKey,
  includeSpecials: channel.includeSpecials,
  scheduleVersion: channel.scheduleVersion,
  // Kept after its boundary has passed: the schedule still counts from it.
  scheduleTransition: switch (channel.scheduleTransition) {
    null => null,
    final transition => ScheduleTransition(
      boundary: transition.boundary,
      legacyCycleItems: transition.legacyCycleItems.map(_trimmedItem).toList(),
    ),
  },
  kind: channel.kind,
  sourceLibraries: {
    for (final id in channel.sourceLibraries.keys.toList()..sort())
      id: channel.sourceLibraries[id]!,
  },
  sourceLibrariesIncomplete: channel.sourceLibrariesIncomplete,
  favorite: channel.favorite,
);

ContentSource _trimmedSource(ContentSource source) => switch (source) {
  LibrarySource() || PlaylistSource() => source,
  ManualSource(:final items) => ManualSource(items.map(_trimmedItem).toList()),
  MixedSource(:final sources, :final interleave) => MixedSource(
    sources: sources.map(_trimmedSource).toList(),
    interleave: interleave,
  ),
};

ChannelItem _trimmedItem(ChannelItem item) => ChannelItem(
  id: item.id,
  title: item.title,
  duration: item.duration,
  showTitle: item.showTitle,
  year: item.year,
  seasonNumber: item.seasonNumber,
  episodeNumber: item.episodeNumber,
  mediaKind: item.mediaKind,
  seriesId: item.seriesId,
);

/// Two devices holding a channel with the same ID and fingerprint play the same
/// programs at the same times, as long as both have read the same libraries.
String scheduleFingerprint(Channel channel) =>
    _digest(canonicalScheduleIdentity(trimmedChannel(channel)));

/// Tells a device whether its lineup changed since it last received one.
String lineupFingerprint(ScopedLineup lineup) => _digest(
  jsonEncode(
    _lineupJson(
      ScopedLineup(
        libraryIds: lineup.libraryIds,
        channels: lineup.channels.map(trimmedChannel).toList(),
        currentChannelId: null,
        channelOrder: lineup.channelOrder,
      ),
    ),
  ),
);

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();
