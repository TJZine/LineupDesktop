import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/ui/channel_facts.dart';

Channel _channel(
  ContentSource source, {
  String name = 'Drama',
  PlaybackMode mode = PlaybackMode.shuffle,
  bool custom = false,
}) => Channel(
  id: 'one',
  number: 1,
  name: name,
  source: source,
  playbackMode: mode,
  blockSize: mode == PlaybackMode.block ? 4 : null,
  anchor: DateTime.utc(2026),
  shuffleSeed: 1,
  builderKey: custom ? null : 'drama',
  sourceLibraries: const {'tv': 'Series', 'archive': 'Classics'},
);

void main() {
  const tv = LibrarySource(
    libraryId: 'tv',
    libraryType: PlexLibraryType.show,
    filters: {
      LibraryFilter.genre: ['Drama'],
    },
  );
  const libraries = [
    PlexLibrary(id: 'tv', title: 'TV Shows', type: PlexLibraryType.show),
  ];
  const playlists = [PlexPlaylist(id: '42', title: 'Movie Night', items: [])];

  ({String source, String line}) facts(Channel channel) =>
      handheldChannelFacts(channel, libraries: libraries, playlists: playlists);

  test('Guide source is separate from playback and generated facts', () {
    expect(facts(_channel(tv)), (
      source: 'TV Shows',
      line: 'TV Shows · Shuffle',
    ));
  });

  test(
    'mixed facts preserve order, omit repeated values and use retained names',
    () {
      final result = facts(
        _channel(
          const MixedSource(
            sources: [
              LibrarySource(
                libraryId: 'tv',
                libraryType: PlexLibraryType.show,
                filters: {
                  LibraryFilter.genre: ['Comedy'],
                },
              ),
              LibrarySource(
                libraryId: 'archive',
                libraryType: PlexLibraryType.movie,
                filters: {
                  LibraryFilter.genre: ['Comedy', 'Drama', 'Family'],
                  LibraryFilter.collection: ['Staff picks'],
                },
                includeWatched: false,
                order: LibraryOrder.addedDescending,
              ),
            ],
          ),
          mode: PlaybackMode.block,
          custom: true,
        ),
      );
      expect(result.source, 'TV Shows + Classics');
      expect(
        result.line,
        'TV Shows + Classics · Comedy · Family · Staff picks · Newest first · Unwatched only · Mini-marathons of 4 · Custom',
      );
    },
  );

  test('generated person channels omit their canonical filter identity', () {
    final result = facts(
      _channel(
        const LibrarySource(
          libraryId: 'tv',
          libraryType: PlexLibraryType.show,
          filters: {
            LibraryFilter.actor: ['taylor sample'],
          },
        ),
        name: 'Taylor Sample',
      ),
    );
    expect(result.line, 'TV Shows · Shuffle');
  });

  test('playlists and picked programs have their own source labels', () {
    const item = ChannelItem(
      id: '1',
      title: 'Film',
      duration: Duration(hours: 2),
    );
    for (final (source, label) in [
      (const PlaylistSource('42'), 'Movie Night'),
      (const ManualSource([item]), '1 picked program'),
      (ManualSource(List.filled(12, item)), '12 picked programs'),
    ]) {
      expect(
        facts(_channel(source, mode: PlaybackMode.sequential, custom: true)),
        (source: label, line: '$label · In order · Custom'),
      );
    }
  });
}
