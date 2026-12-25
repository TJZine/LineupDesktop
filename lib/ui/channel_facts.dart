import '../channels/channel.dart';
import '../plex/plex_models.dart';

String channelRhythmLabel(PlaybackMode mode, int? blockSize) => switch (mode) {
  PlaybackMode.sequential => 'In order',
  PlaybackMode.shuffle => 'Shuffle',
  PlaybackMode.block => 'Mini-marathons of ${blockSize ?? 3}',
};

/// The Guide uses just the source. The full line also describes programming.
({String source, String line}) handheldChannelFacts(
  Channel channel, {
  required Iterable<PlexLibrary> libraries,
  required Iterable<PlexPlaylist> playlists,
}) {
  final names = <String>[];
  final filters = <String>{};
  var newestFirst = false;
  var unwatchedOnly = false;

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
          final name = canonicalFilterIdentity(entry.key, channel.name);
          for (final value in entry.value) {
            if (canonicalFilterIdentity(entry.key, value) != name) {
              filters.add(value);
            }
          }
        }
        newestFirst |= source.order == LibraryOrder.addedDescending;
        unwatchedOnly |= !source.includeWatched;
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
  final source = names.join(' + ');
  final line = [
    source,
    ...filters,
    if (newestFirst) 'Newest first',
    if (unwatchedOnly) 'Unwatched only',
    channelRhythmLabel(channel.playbackMode, channel.blockSize),
    if (channel.builderKey == null) 'Custom',
  ].join(' · ');
  return (source: source, line: line);
}
