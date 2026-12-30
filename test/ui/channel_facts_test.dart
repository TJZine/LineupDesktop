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

  HandheldChannelFacts facts(Channel channel) =>
      handheldChannelFacts(channel, libraries: libraries, playlists: playlists);

  test('the Source column names the recipe and its libraries', () {
    String label(
      ContentSource source, {
      bool custom = false,
      bool saved = true,
    }) => channelSourceColumnLabel(
      Channel(
        id: 'one',
        number: 1,
        name: 'Drama',
        source: source,
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: 1,
        builderKey: custom ? null : 'drama',
        sourceLibraries: saved ? const {'tv': 'Series'} : const {},
      ),
      libraries,
    );
    expect(label(tv), 'Genre · Series');
    expect(label(tv, saved: false), 'Genre · TV Shows');
    expect(
      label(const MixedSource(sources: [tv]), saved: false),
      'Genre · TV Shows',
    );
    expect(
      label(const MixedSource(sources: [tv]), custom: true, saved: false),
      'Mixed sources · TV Shows',
    );
    expect(
      label(const ManualSource([]), custom: true, saved: false),
      'Hand-picked',
    );
  });

  test('Guide source is separate from playback and generated facts', () {
    expect(facts(_channel(tv)).source, 'TV Shows');
    expect(facts(_channel(tv)).line, 'TV Shows · Shuffle');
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
                  LibraryFilter.genre: [' comedy ', ' DRAMA', 'Family'],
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
        'TV Shows + Classics · Comedy · Family · Staff picks · Mini-marathons of 4 · Custom',
      );
    },
  );

  test(
    'mixed parts keep distinct titles, playlist fallback and unanimous rules',
    () {
      const library = LibrarySource(
        libraryId: 'tv',
        libraryType: PlexLibraryType.show,
        includeWatched: false,
        order: LibraryOrder.addedDescending,
      );
      final result = facts(
        _channel(
          const MixedSource(
            sources: [
              library,
              PlaylistSource('42'),
              ManualSource([]),
              library,
              PlaylistSource('lost'),
            ],
          ),
        ),
      );
      expect(
        result.line,
        'TV Shows + Movie Night + 0 picked programs + lost · Newest first · Unwatched only · Shuffle',
      );
    },
  );

  test('resolve people before comparing across filters and shortening', () {
    final result = handheldChannelFacts(
      _channel(
        const LibrarySource(
          libraryId: 'tv',
          libraryType: PlexLibraryType.show,
          filters: {
            LibraryFilter.actor: ['alex', 'taylor'],
            LibraryFilter.director: [' ALEX SAMPLE '],
          },
          includeWatched: false,
          order: LibraryOrder.addedDescending,
        ),
        name: 'Taylor Sample',
      ),
      libraries: libraries,
      playlists: playlists,
      resolveLabel: (library, filter, value) =>
          switch ((library, filter, value)) {
            ('tv', LibraryFilter.actor, 'alex') => 'Alex Sample',
            ('tv', LibraryFilter.actor, 'taylor') => 'Taylor Sample',
            _ => value,
          },
    );
    expect(
      result.line,
      'TV Shows · Alex Sample · Newest first · Unwatched only · Shuffle',
    );
    expect(
      result.fit((s) => s.length < 55),
      'TV Shows · Newest first · Unwatched only · Shuffle…',
    );
    expect(
      result.fit((s) => s.length < 40),
      'TV Shows · Newest first · Shuffle…',
    );
    expect(result.fit((s) => s.length < 20), 'TV Shows · Shuffle…');
  });

  test(
    'one trailing ellipsis keeps source longest, then playback and Custom',
    () {
      final result = facts(
        _channel(
          const LibrarySource(
            libraryId: 'tv',
            libraryType: PlexLibraryType.show,
            filters: {
              LibraryFilter.genre: ['Comedy', 'Family'],
            },
            includeWatched: false,
          ),
          custom: true,
        ),
      );
      for (final expected in [
        'TV Shows · Comedy · Unwatched only · Shuffle · Custom…',
        'TV Shows · Unwatched only · Shuffle · Custom…',
        'TV Shows · Shuffle · Custom…',
        'TV Shows · Shuffle…',
        'TV Shows…',
        'TV Sh…',
      ]) {
        expect(result.fit((s) => s.length <= expected.length), expected);
      }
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
      final result = facts(
        _channel(source, mode: PlaybackMode.sequential, custom: true),
      );
      expect(result.source, label);
      expect(result.line, '$label · In order · Custom');
    }
  });
}
