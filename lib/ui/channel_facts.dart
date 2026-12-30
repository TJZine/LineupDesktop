import 'package:flutter/widgets.dart' show StringCharacters;

import '../channels/channel.dart';
import '../plex/plex_models.dart';

String channelRhythmLabel(PlaybackMode mode, int? blockSize) => switch (mode) {
  PlaybackMode.sequential => 'In order',
  PlaybackMode.shuffle => 'Shuffle',
  PlaybackMode.block => 'Mini-marathons of ${blockSize ?? 3}',
};

/// The Guide uses just the source. The full line also describes programming.
HandheldChannelFacts handheldChannelFacts(
  Channel channel, {
  required Iterable<PlexLibrary> libraries,
  required Iterable<PlexPlaylist> playlists,
  String Function(String libraryId, LibraryFilter filter, String value)?
  resolveLabel,
}) {
  final names = <String>{};
  final seen = {'', channel.name.trim().toLowerCase()};
  final filters = <String>[];
  var hasLibrary = false;
  var newestFirst = true;
  var unwatchedOnly = true;

  void collect(ContentSource source) {
    switch (source) {
      case LibrarySource(:final libraryId):
        names.add(
          libraries
                  .where((library) => library.id == libraryId)
                  .firstOrNull
                  ?.title ??
              channel.sourceLibraries[libraryId] ??
              libraryId,
        );
        for (final entry in source.filters.entries) {
          for (final value in entry.value) {
            final label =
                (resolveLabel?.call(libraryId, entry.key, value) ?? value)
                    .trim();
            if (seen.add(label.toLowerCase())) filters.add(label);
          }
        }
        hasLibrary = true;
        newestFirst &= source.order == LibraryOrder.addedDescending;
        unwatchedOnly &= !source.includeWatched;
      case PlaylistSource(:final playlistId):
        names.add(
          playlists
                  .where((playlist) => playlist.id == playlistId)
                  .firstOrNull
                  ?.title ??
              playlistId,
        );
      case ManualSource(:final items):
        names.add(
          '${items.length} picked ${items.length == 1 ? 'program' : 'programs'}',
        );
      case MixedSource(:final sources):
        sources.forEach(collect);
    }
  }

  collect(channel.source);
  return HandheldChannelFacts._(
    names.join(' + '),
    filters,
    [
      if (hasLibrary && newestFirst) 'Newest first',
      if (hasLibrary && unwatchedOnly) 'Unwatched only',
    ],
    [
      channelRhythmLabel(channel.playbackMode, channel.blockSize),
      if (channel.builderKey == null) 'Custom',
    ],
  );
}

class HandheldChannelFacts {
  HandheldChannelFacts._(
    this.source,
    this._filters,
    this._qualifiers,
    this._playback,
  );

  final String source;
  final List<String> _filters;
  final List<String> _qualifiers;
  final List<String> _playback;

  String get line =>
      [source, ..._filters, ..._qualifiers, ..._playback].join(' · ');

  /// Preserve the source that distinguishes similarly named channels.
  String fit(bool Function(String) fits) {
    if (fits(line)) return line;
    String? longestPrefix(int length, String Function(int) candidate) {
      var low = -1;
      var high = length;
      while (low < high) {
        final mid = (low + high + 1) ~/ 2;
        if (fits(candidate(mid))) {
          low = mid;
        } else {
          high = mid - 1;
        }
      }
      return low < 0 ? null : candidate(low);
    }

    String shortened(List<String> parts) => "${parts.join(' · ')}…";
    final characters = source.characters;
    return longestPrefix(
          _filters.length - 1,
          (i) => shortened([
            source,
            ..._filters.take(i),
            ..._qualifiers,
            ..._playback,
          ]),
        ) ??
        longestPrefix(
          _qualifiers.length - 1,
          (i) => shortened([source, ..._qualifiers.take(i), ..._playback]),
        ) ??
        longestPrefix(
          _playback.length - 1,
          (i) => shortened([source, ..._playback.take(i)]),
        ) ??
        longestPrefix(
          characters.length - 1,
          (i) => '${characters.take(i).toString().trimRight()}…',
        ) ??
        '…';
  }
}
