import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/persistence/lineup_backup.dart';
import 'package:lineup_desktop/plex/plex_models.dart';

const backupScope = LineupScope(profileKey: 'profile-1', serverId: 'server-1');
final backupAnchor = DateTime.utc(2026, 3, 1, 7, 15);
final backupBoundary = DateTime.utc(2026, 12, 20, 9);

LineupBackup backupOf(
  List<Channel> channels, {
  LineupScope scope = backupScope,
  Set<String> libraryIds = const {'1', '2'},
  ChannelOrder order = ChannelOrder.mixed,
  DateTime? createdAt,
}) => LineupBackup(
  createdAt: createdAt ?? DateTime.utc(2026, 12, 29, 6),
  appVersion: '0.2.0',
  platform: 'windows',
  scope: scope,
  serverName: 'Den',
  lineup: ScopedLineup(
    libraryIds: libraryIds,
    channels: channels,
    currentChannelId: channels.firstOrNull?.id,
    channelOrder: order,
  ),
);

PlexMediaItem _movie(int index) => PlexMediaItem(
  id: 'movie-$index',
  title: 'Movie $index',
  type: 'movie',
  duration: Duration(minutes: 80 + index * 7 % 50, seconds: index),
  libraryId: '1',
  year: 1980 + index,
  genres: [index.isEven ? 'Drama' : 'Comedy'],
  addedAt: DateTime.utc(2025, 1, 1 + index),
  parts: [
    PlexMediaPart(
      path: '/library/parts/$index',
      duration: Duration(minutes: 80 + index * 7 % 50, seconds: index),
    ),
  ],
);

PlexMediaItem _episode(int show, int episode) => PlexMediaItem(
  id: 'episode-$show-$episode',
  title: 'Episode $episode',
  type: 'episode',
  duration: Duration(minutes: 21 + show * 3, seconds: episode * 5),
  libraryId: '2',
  grandparentTitle: 'Show $show',
  grandparentRatingKey: 'show-$show',
  seasonNumber: episode ~/ 6,
  episodeNumber: episode % 6 + 1,
  parts: [
    PlexMediaPart(
      path: '/library/parts/$show-$episode',
      duration: Duration(minutes: 21 + show * 3, seconds: episode * 5),
    ),
  ],
);

/// One made-up inventory, as two devices reading the same libraries see it.
final backupMedia = [
  for (var index = 0; index < 24; index++) _movie(index),
  for (var show = 0; show < 4; show++)
    for (var episode = 0; episode < 15; episode++) _episode(show, episode),
];
final backupPlaylists = [
  PlexPlaylist(
    id: 'playlist-1',
    title: 'Friday',
    items: [backupMedia[5], backupMedia[30], backupMedia[9]],
  ),
];

/// Every field filled, each with text that is easy to look for afterwards.
ChannelItem detailedItem(String id) => ChannelItem(
  id: id,
  title: 'kept title $id',
  duration: const Duration(minutes: 42),
  showTitle: 'kept show',
  year: 1999,
  seasonNumber: 3,
  episodeNumber: 4,
  mediaKind: ChannelMediaKind.episode,
  seriesId: 'kept-series',
  summary: 'dropped summary',
  contentRating: 'dropped rating',
  genres: const ['dropped genre'],
  showThumb: '/library/metadata/1/thumb/dropped-thumb',
  poster: Uri.parse('/library/metadata/1/poster/dropped-poster'),
  backdrop: Uri.parse('/library/metadata/1/art/dropped-backdrop'),
  clearLogo: Uri.parse('/library/metadata/1/logo/dropped-logo'),
  resolution: 'dropped-resolution',
  videoCodec: 'dropped-video',
  audioCodec: 'dropped-audio',
  audioChannels: 987654,
  dynamicRange: 'dropped-range',
  cast: [
    ChannelCastMember(
      name: 'dropped actor',
      role: 'dropped role',
      portrait: Uri.parse(
        'https://images.example/photo?url=https%3A%2F%2Fplex.example%2Fa%3FX-Plex-Token%3Ddropped-token',
      ),
    ),
  ],
);

final _manual = ManualSource([
  for (final id in ['movie-3', 'episode-1-2', 'movie-8', 'episode-2-0'])
    detailedItem(id),
]);
const _movies = LibrarySource(
  libraryId: '1',
  libraryType: PlexLibraryType.movie,
  filters: {
    LibraryFilter.genre: ['Drama', 'Comedy'],
  },
  order: LibraryOrder.title,
);
const _shows = LibrarySource(libraryId: '2', libraryType: PlexLibraryType.show);

Channel _channel(
  int number,
  String name,
  ContentSource source,
  PlaybackMode mode, {
  ScheduleTransition? transition,
}) => Channel(
  id: 'channel-$number',
  number: number,
  name: name,
  source: source,
  playbackMode: mode,
  anchor: backupAnchor.add(Duration(minutes: number * 13)),
  shuffleSeed: 7000 + number,
  blockSize: mode == PlaybackMode.block ? 2 : null,
  includeSpecials: mode == PlaybackMode.block,
  builderKey: number.isEven ? 'builder-$number' : null,
  kind: ChannelKind.both,
  sourceLibraries: const {'2': 'Shows', '1': 'Movies'},
  sourceLibrariesIncomplete: number == 4,
  favorite: number == 3,
  scheduleTransition: transition,
);

/// Every kind of source, every playback mode, and a schedule transition.
final backupChannels = [
  _channel(1, 'Movies', _movies, PlaybackMode.sequential),
  _channel(2, 'Shuffled shows', _shows, PlaybackMode.shuffle),
  _channel(3, 'Blocks', _shows, PlaybackMode.block),
  _channel(
    4,
    'Friday',
    const PlaylistSource('playlist-1'),
    PlaybackMode.shuffle,
  ),
  _channel(5, 'Hand picked', _manual, PlaybackMode.sequential),
  _channel(
    6,
    'Mixed',
    MixedSource(sources: [_movies, _manual], interleave: true),
    PlaybackMode.shuffle,
  ),
  _channel(
    7,
    'Older schedule',
    _movies,
    PlaybackMode.shuffle,
    transition: ScheduleTransition(
      boundary: backupBoundary,
      legacyCycleItems: [detailedItem('movie-1'), detailedItem('movie-2')],
    ),
  ),
];
