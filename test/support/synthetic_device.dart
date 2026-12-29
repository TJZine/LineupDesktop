import 'dart:async';
import 'dart:io';

import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/persistence/lineup_backup_store.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/plex/plex_models.dart';

import 'lineup_backup_fixture.dart';
import 'test_doubles.dart';

const syntheticPlexToken = 'synthetic-plex-sign-in';

/// A whole Lineup without its screens: the real controller, storage, Guide and
/// Player policy over a made-up library and a player that shows nothing.
class SyntheticDevice {
  SyntheticDevice(this.directory, {String serverId = 'server-1'})
    : plex = SyntheticPlex(serverId);

  final Directory directory;
  final SyntheticPlex plex;
  final player = SyntheticPlayer();
  late final LineupController lineup;
  late final GuideController guide;
  late final PlayerCoordinator coordinator;

  LineupScope get scope =>
      LineupScope(profileKey: 'owner', serverId: plex.server.id);

  Future<void> start({List<Channel> channels = const []}) async {
    lineup = await createController(channels: channels);
    guide = GuideController(lineup: lineup);
    coordinator = PlayerCoordinator(
      player: player,
      lineup: lineup,
      guide: guide,
    );
    await lineup.initialize();
  }

  /// Only the controller, for an app that makes the rest itself.
  Future<LineupController> createController({
    List<Channel> channels = const [],
  }) async {
    final store = FileAppStore(directory);
    if (channels.isNotEmpty) {
      await store.save(
        const PersistedState(profileId: 'owner').withLineup(
          scope,
          ScopedLineup(
            libraryIds: const {'1', '2'},
            channels: channels,
            currentChannelId: channels.first.id,
          ),
        ),
      );
    }
    return LineupController(
      store: store,
      credentials: MemoryCredentialStore(accountToken: syntheticPlexToken),
      plex: plex,
      copies: LineupBackupStore(Directory('${directory.path}/backups')),
    );
  }

  void dispose() {
    coordinator.dispose();
    guide.dispose();
    lineup.dispose();
    unawaited(player.dispose());
  }
}

class SyntheticPlex extends PlexClient {
  SyntheticPlex(String serverId)
    : server = PlexServer(
        id: serverId,
        name: 'Den',
        owned: true,
        connections: [
          PlexConnection(
            uri: Uri.parse('https://plex.invalid:32400'),
            local: true,
            relay: false,
          ),
        ],
      ),
      super(
        clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
        httpClient: testPlexHttpClient(
          allowDirectPlayDecision: true,
          unavailablePlaybackDetails: {for (final item in backupMedia) item.id},
        ),
      );

  final PlexServer server;

  /// What a library read finds. Change it to make a device's list out of date.
  List<PlexMediaItem> media = backupMedia;
  int scans = 0;

  /// Holds every library read until it completes.
  Future<void>? scanGate;

  @override
  Future<PlexAccount> account(String token) async =>
      const PlexAccount(id: 'owner', name: 'Owner', email: '');

  @override
  Future<List<PlexHomeUser>> homeUsers(String accountToken) async => const [
    PlexHomeUser(id: 'owner', name: 'Owner', protected: false),
  ];

  @override
  Future<List<PlexServerAccess>> discoverServers(String token) async => [
    PlexServerAccess(server: server, token: syntheticPlexToken),
  ];

  @override
  Future<PlexConnection> selectConnection(
    PlexServer server,
    String token,
  ) async => server.connections.single;

  @override
  Future<List<PlexLibrary>> libraries(Uri server, String token) async => const [
    PlexLibrary(id: '1', title: 'Movies', type: PlexLibraryType.movie),
    PlexLibrary(id: '2', title: 'Shows', type: PlexLibraryType.show),
  ];

  @override
  Future<PlexLibraryScan> scanLibrary(
    Uri server,
    String token,
    String libraryId,
    PlexLibraryType libraryType, {
    required bool Function() isCurrent,
    required void Function(PlexLibraryPageProgress progress) onProgress,
    void Function(PlexLibraryScanPhase phase)? onPhase,
    Future<void>? cancelled,
  }) async {
    scans++;
    await scanGate;
    return PlexLibraryScan(
      items: media.where((item) => item.libraryId == libraryId).toList(),
    );
  }

  @override
  Future<PlexPlaylistCatalog> playlists(
    Uri server,
    String token, {
    required bool Function() isCurrent,
    Future<void>? cancelled,
    void Function(PlexPlaylistProgress progress)? onProgress,
  }) async => PlexPlaylistCatalog(playlists: backupPlaylists, failedIds: {});

  @override
  void close() {}
}

class SyntheticPlayer extends FakeNativePlayer {
  /// False for a player that accepts a program and never shows it.
  bool showsPicture = true;

  @override
  Future<void> load(
    Uri media, {
    String? plexToken,
    int? generation,
    bool startPaused = false,
    Duration? startPosition,
    LoadKind kind = LoadKind.direct,
    NativeSessionPlaylist? sessionPlaylist,
  }) async {
    await super.load(
      media,
      plexToken: plexToken,
      generation: generation,
      startPaused: startPaused,
      startPosition: startPosition,
      kind: kind,
      sessionPlaylist: sessionPlaylist,
    );
    if (showsPicture) {
      scheduleMicrotask(
        () => emit(
          const PlayerStatus(state: PlayerState.playing, message: 'Playing'),
          eventGeneration: generation,
        ),
      );
    }
  }
}
