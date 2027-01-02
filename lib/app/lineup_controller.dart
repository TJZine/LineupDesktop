import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../channels/channel.dart';
import '../channels/channel_builder.dart';
import '../channels/content_resolver.dart';
import '../channels/scheduler.dart';
import '../channels/schedule_worker.dart';
import '../diagnostics/diagnostics.dart';
import '../app_version.dart';
import '../persistence/app_store.dart';
import '../persistence/lineup_backup.dart';
import '../persistence/lineup_backup_store.dart';
import '../playback/native_player.dart' show NativeSessionPlaylist;
import '../playback/plex_part_load.dart';
import '../plex/plex_client.dart';
import '../plex/plex_models.dart';
import '../plex/plex_scan_budget.dart';
import '../plex/plex_transcode.dart';
import '../settings/lineup_settings.dart';

part 'library_scan_state.dart';
part 'lineup_scenario.dart';

enum SetupStage { welcome, linking, profiles, servers, channelSetup, ready }

enum FirstLibrariesOrigin { profiles, signIn }

// Startup can open the first Libraries step without a Back destination.
enum _FirstLibrariesEntry { startup, profiles, signIn }

/// The current server selection exhausted the available connection routes.
@immutable
final class _ServerProbeFailure extends PlexException {
  _ServerProbeFailure(
    this.serverId,
    this._operation,
    this._scope,
    PlexException cause,
  ) : super(cause.code, cause.message);

  final String serverId;
  final int _operation;
  final int _scope;
}

enum ChannelPlanApplyResult { applied, stale }

@immutable
class _PickerOrigin {
  const _PickerOrigin({
    required this.stage,
    this.restoring = false,
    this.canCancelSetup = false,
    this.fromFirstLibraries = false,
  });

  final SetupStage stage;
  final bool restoring;
  final bool canCancelSetup;
  final bool fromFirstLibraries;
}

@immutable
class _ServerSelection {
  const _ServerSelection({
    required this.state,
    required this.access,
    required this.connection,
    required this.libraries,
    required this.lineup,
  });
  final PersistedState state;
  final PlexServerAccess access;
  final PlexConnection connection;
  final List<PlexLibrary> libraries;
  final ScopedLineup lineup;
}

@immutable
class _ProfileSelection {
  const _ProfileSelection({
    required this.state,
    required this.profile,
    required this.token,
  });
  final PersistedState state;
  final PlexHomeUser profile;
  final String token;
}

final class LineupScopeSuperseded implements Exception {
  const LineupScopeSuperseded();
}

class ChannelStateConflictException extends FormatException {
  const ChannelStateConflictException()
    : super('The lineup changed. Review the current channels and try again.');
}

class ChannelScheduleChangedException extends FormatException {
  const ChannelScheduleChangedException()
    : super('The schedule changed. Wait for the preview to verify it again.');
}

Iterable<String> _playlistIds(ContentSource source) sync* {
  if (source case PlaylistSource(:final playlistId)) {
    yield playlistId;
  } else if (source case MixedSource(:final sources)) {
    for (final nested in sources) {
      yield* _playlistIds(nested);
    }
  }
}

class LineupPlaybackRequest {
  LineupPlaybackRequest.parts(
    List<LineupPlaybackPart> parts, {
    this.plexToken,
    this.authorizationRecovery,
    this.openPart,
  }) : assert(parts.isNotEmpty),
       parts = List.unmodifiable(parts);

  final List<LineupPlaybackPart> parts;
  final String? plexToken;
  final OpenPlexPart? openPart;
  final Future<LineupPlaybackRequest> Function()? authorizationRecovery;

  static Uri _withoutPlexToken(Uri uri) {
    final query = Map<String, List<String>>.fromEntries(
      uri.queryParametersAll.entries.where(
        (entry) => entry.key.toLowerCase() != 'x-plex-token',
      ),
    );
    if (query.length == uri.queryParametersAll.length) return uri;
    return query.isEmpty
        ? Uri(
            scheme: uri.scheme,
            userInfo: uri.userInfo,
            host: uri.hasAuthority ? uri.host : null,
            port: uri.hasPort ? uri.port : null,
            path: uri.path,
            fragment: uri.hasFragment ? uri.fragment : null,
          )
        : uri.replace(queryParameters: query);
  }
}

class LineupPlaybackPart {
  LineupPlaybackPart({required Uri uri, this.duration})
    : assert(duration == null || duration > Duration.zero),
      uri = LineupPlaybackRequest._withoutPlexToken(uri);

  final Uri uri;
  final Duration? duration;
}

class LineupController extends ChangeNotifier {
  LineupController({
    required this.store,
    required this.credentials,
    required this.plex,
    Diagnostics? diagnostics,
    this.pinPollInterval = const Duration(seconds: 1),
    ScheduleWorkerFactory? scheduleWorkerFactory,
    DateTime Function()? scheduleClock,
    DateTime Function()? clock,
    this.copies,
    LineupScenario? scenario,
  }) : diagnostics = diagnostics ?? Diagnostics(),
       _scheduleWorkerFactory = scheduleWorkerFactory ?? ScheduleWorker.new,
       _scheduleClock = scheduleClock ?? DateTime.now,
       _clock = clock ?? DateTime.now,
       _ownsDiagnostics = diagnostics == null {
    if (scenario != null) _installScenario(scenario);
  }

  @visibleForTesting
  LineupFixtureActor get fixtureActor => LineupFixtureActor._(this);

  void _installScenario(LineupScenario scenario) {
    final channelValues = scenario.channels ?? const <Channel>[];
    final libraryIds = {
      for (final library in scenario.libraries ?? const <PlexLibrary>[])
        library.id,
    };
    if (scenario.currentChannelId != null &&
        !channelValues.any(
          (channel) => channel.id == scenario.currentChannelId,
        )) {
      throw ArgumentError('Current channel must belong to the lineup');
    }
    if (!libraryIds.containsAll(scenario.selectedLibraryIds ?? const {})) {
      throw ArgumentError('Selected libraries must belong to the inventory');
    }
    if (scenario.profileSelectionOrigin != null &&
            scenario.stage != SetupStage.profiles ||
        scenario.serverSelectionOrigin != null &&
            scenario.stage != SetupStage.servers) {
      throw ArgumentError('Picker origin requires its picker');
    }
    if (!libraryIds.containsAll(
      (scenario.scanFacts ?? const <String, LibraryScanFact>{}).keys,
    )) {
      throw ArgumentError('Scan rows must belong to the inventory');
    }
    _settings = scenario.settings ?? const LineupSettings();
    diagnostics.enabled = _settings.diagnosticsEnabled;
    _publishLineup(
      ScopedLineup(
        libraryIds: scenario.selectedLibraryIds ?? const {},
        channels: channelValues,
        currentChannelId: scenario.currentChannelId,
      ),
    );
    _account = scenario.account;
    _profile = scenario.profile;
    _publishProfiles = scenario.profiles ?? const [];
    _publishServers = scenario.servers ?? const [];
    _publishServer = scenario.server;
    _connection = scenario.connection;
    _publishLibraries = scenario.libraries ?? const [];
    _publishAvailableMedia = scenario.availableMedia ?? const [];
    _publishAvailablePlaylists = scenario.availablePlaylists ?? const [];
    _activePin = scenario.activePin;
    _stage = scenario.stage ?? SetupStage.welcome;
    _busy = scenario.busy ?? false;
    _channelSetupCanCancel = scenario.channelSetupCanCancel ?? false;
    _profileSelectionCanCancel = scenario.profileSelectionOrigin != null;
    _serverSelectionCanCancel = scenario.serverSelectionOrigin != null;
    _profilePickerOrigin = scenario.profileSelectionOrigin == null
        ? null
        : _PickerOrigin(stage: scenario.profileSelectionOrigin!);
    _serverPickerOrigin = scenario.serverSelectionOrigin == null
        ? null
        : _PickerOrigin(stage: scenario.serverSelectionOrigin!);
    _restoringSavedLineup = scenario.restoringSavedLineup ?? false;
    _secureCancellationRequired = scenario.secureCancellationRequired ?? false;
    _error = scenario.error;
    _startupRecoveryNotice = scenario.startupRecoveryNotice;
    if (_server != null ||
        _availableMedia.isNotEmpty ||
        _availablePlaylists.isNotEmpty) {
      _contentGeneration = 1;
    }
    _scan.installScenario(
      scenario.scanFacts ?? const {},
      scenario.libraryScanStatus ?? LibraryScanStatus.idle,
      _mutationScope,
      _profile?.id,
      _server?.id,
    );
  }

  final AppStore store;
  final CredentialStore credentials;
  final PlexClient plex;

  /// Null where a lineup is never replaced as a whole.
  final LineupBackupStore? copies;
  final Diagnostics diagnostics;
  final bool _ownsDiagnostics;
  @visibleForTesting
  final Duration pinPollInterval;

  LineupSettings _settings = const LineupSettings();
  LineupSettings get settings => _settings;
  ScopedLineup _lineup = ScopedLineup.empty;
  List<Channel> get channels => _lineup.channels;
  ChannelOrder get channelOrder => _lineup.channelOrder;
  String? get currentChannelId => _lineup.currentChannelId;
  PlexAccount? _account;
  PlexAccount? get account => _account;
  PlexHomeUser? _profile;
  PlexHomeUser? get profile => _profile;
  List<PlexHomeUser> _profiles = const [];
  List<PlexHomeUser> get profiles => _profiles;
  set _publishProfiles(List<PlexHomeUser> value) =>
      _profiles = List.unmodifiable(value);
  List<PlexServer> _servers = const [];
  List<PlexServer> get servers => _servers;
  set _publishServers(List<PlexServer> value) => _servers = List.unmodifiable(
    value.map((server) => server.immutableCopy()),
  );
  PlexServer? _server;
  PlexServer? get server => _server;
  set _publishServer(PlexServer? value) => _server = value?.immutableCopy();
  PlexConnection? _connection;
  PlexConnection? get connection => _connection;
  List<PlexLibrary> _libraries = const [];
  List<PlexLibrary> get libraries => _libraries;
  set _publishLibraries(List<PlexLibrary> value) =>
      _libraries = List.unmodifiable(value);
  Set<String> get selectedLibraryIds => _lineup.libraryIds;
  List<PlexMediaItem> _availableMedia = const [];
  List<PlexMediaItem> get availableMedia => _availableMedia;
  set _publishAvailableMedia(List<PlexMediaItem> value) => _availableMedia =
      List.unmodifiable(value.map((item) => item.immutableCopy()));
  List<PlexPlaylist> _availablePlaylists = const [];
  List<PlexPlaylist> get availablePlaylists => _availablePlaylists;
  set _publishAvailablePlaylists(List<PlexPlaylist> value) =>
      _availablePlaylists = List.unmodifiable(
        value.map((playlist) => playlist.immutableCopy()),
      );
  bool _writingAccountToken = false;
  bool get canRenewPin => !_writingAccountToken;
  PlexPin? _activePin;
  bool _pinExpiredDuringPoll = false;
  PlexPin? get activePin => _activePin;
  bool get pinExpired =>
      _pinExpiredDuringPoll ||
      (_activePin != null && _isPinExpired(_activePin!));
  bool get pinUsable =>
      _activePin != null && !pinExpired && !_secureCancellationRequired;
  Duration get pinRemaining =>
      _activePin?.expiresAt.difference(_clock()) ?? Duration.zero;

  bool _isPinExpired(PlexPin pin) => !_clock().isBefore(pin.expiresAt);

  SetupStage _stage = SetupStage.welcome;
  SetupStage get stage => _stage;
  bool _busy = false;
  bool get busy => _busy;
  bool _channelSetupCanCancel = false;
  bool get channelSetupCanCancel => _channelSetupCanCancel;
  bool _profileSelectionCanCancel = false;
  bool get profileSelectionCanCancel => _profileSelectionCanCancel;
  bool _serverSelectionCanCancel = false;
  bool get serverSelectionCanCancel => _serverSelectionCanCancel;
  bool _setupStateCommitInProgress = false;

  /// Discovery and scans can be cancelled; a started state commit cannot.
  bool get canSwitchServer => !_setupStateCommitInProgress;

  /// The immediate stage to which a cancellable profile picker returns.
  SetupStage? get profileSelectionOriginStage => _profilePickerOrigin?.stage;

  bool _restoringSavedLineup = false;
  bool get restoringSavedLineup => _restoringSavedLineup;
  _PickerOrigin? _profilePickerOrigin;
  _PickerOrigin? _serverPickerOrigin;
  _FirstLibrariesEntry? _firstLibrariesEntry;
  bool get _onFirstLibraries =>
      stage == SetupStage.channelSetup &&
      !restoringSavedLineup &&
      _firstLibrariesEntry != null;

  FirstLibrariesOrigin? get firstLibrariesOrigin => !_onFirstLibraries
      ? null
      : switch (_firstLibrariesEntry) {
          _FirstLibrariesEntry.profiles => FirstLibrariesOrigin.profiles,
          _FirstLibrariesEntry.signIn => FirstLibrariesOrigin.signIn,
          _ => null,
        };

  String? _firstLibrariesBackError;
  String? get firstLibrariesBackError =>
      firstLibrariesOrigin == FirstLibrariesOrigin.profiles
      ? _firstLibrariesBackError
      : null;

  _ServerProbeFailure? _serverProbeFailure;
  String? get unreachableServerId => _serverProbeFailure?.serverId;

  bool _secureCancellationRequired = false;
  bool get secureCancellationRequired => _secureCancellationRequired;
  final _LibraryScanState _scan = _LibraryScanState();
  LibraryScanStatus get libraryScanStatus => _scan.currentStatus;

  /// How the last refresh went, also when a failed or cancelled one left the
  /// previous inventory and its [libraryScanStatus] in place.
  LibraryScanStatus get libraryRefreshStatus =>
      _scan.refreshStatus(selectedLibraryIds);

  /// How the last refresh went for [source]. Libraries can be read completely
  /// while a playlist or collection the source needs could not be.
  LibraryScanStatus sourceRefreshStatus(ContentSource source) =>
      switch (libraryRefreshStatus) {
        final status &&
            (LibraryScanStatus.scanning ||
                LibraryScanStatus.cancelled ||
                LibraryScanStatus.transientFailure) =>
          status,
        _ when _sourceDiscoveryFailed(source) =>
          LibraryScanStatus.transientFailure,
        final status => status,
      };

  bool _sourceDiscoveryFailed(ContentSource source) => switch (source) {
    LibrarySource() => _collectionDiscoveryFailed(source),
    PlaylistSource(:final playlistId) => failedPlaylistIds.contains(playlistId),
    MixedSource(:final sources) => sources.any(_sourceDiscoveryFailed),
    ManualSource() => false,
  };

  bool _collectionDiscoveryFailed(LibrarySource source) {
    final titles = source.filters[LibraryFilter.collection] ?? const [];
    return titles.isNotEmpty &&
        (unavailableCollectionLibraryIds.contains(source.libraryId) ||
            titles.any(
              (title) =>
                  failedCollectionTitles[source.libraryId]?.contains(title) ??
                  false,
            ));
  }

  int get libraryScanCompletedPages => _scan.completedPages;
  int get libraryScanCompletedItems => _scan.completedItems;
  int? get libraryScanTotalItems => _scan.totalItems;
  PlexPlaylistProgress? get playlistScanProgress => _scan.playlistProgress;
  String? _error;
  static const _profileCredentialRecoveryMessage =
      'Lineup could not restore a profile credential. Retry the profile selection or sign out to clear stored credentials.';
  final _unrestoredProfileCredentials = <String>{};
  String? get error => _error ?? _serverProbeFailure?.message;
  String? get profileCredentialRecoveryNotice =>
      _unrestoredProfileCredentials.isEmpty
      ? null
      : _profileCredentialRecoveryMessage;
  String? get libraryScanLimitError => switch (_scan.failure) {
    PlexScanLimitException(:final message) when _error == message => message,
    _ => null,
  };
  int _epoch = 0;
  Completer<void>? _selectionPreparation;
  int _authorizationScope = 0;
  int _mutationScope = 0;
  int _mutationEligibility = 0;
  _ControllerPlexSession? _livePlexSession;
  final _issuedPlexSessions = <_ControllerPlexSession>{};
  final _playbackDetails = <String, PlexMediaItem>{};
  Future<PlexConnection>? _playbackRefresh;
  int? _playbackRefreshScope;
  Set<String> get _unavailableCollectionLibraryIds =>
      _scan.collectionDiscoveryFailures.keys.toSet();
  bool get playlistCatalogUnavailable => _scan.catalogUnavailable;
  Set<String> get failedPlaylistIds => _scan.failedPlaylistIds;

  /// Absence is meaningful only after every dependency was scanned completely.
  bool isGeneratedSourceConfirmedGone(Channel channel) {
    if (channel.builderKey == null ||
        _scan.discoveryObsolete ||
        _scan.currentStatus == LibraryScanStatus.scanning ||
        _scan.currentStatus == LibraryScanStatus.cancelled ||
        !_sourceDiscoveryComplete(channel.source)) {
      return false;
    }
    final pending = _scan.readiness;
    if (pending != null &&
        resolveContent(
          channel.source,
          pending.media,
          pending.playlists,
        ).isNotEmpty) {
      return false;
    }
    final inventory = playableInventory;
    return resolveContent(
      channel.source,
      inventory.media,
      inventory.playlists,
    ).isEmpty;
  }

  bool _sourceDiscoveryComplete(ContentSource source) => switch (source) {
    LibrarySource(:final libraryId) =>
      selectedLibraryIds.contains(libraryId) &&
          const {
            LibraryScanStatus.complete,
            LibraryScanStatus.empty,
            LibraryScanStatus.unsupported,
          }.contains(libraryScanFacts[libraryId]?.status) &&
          !_collectionDiscoveryFailed(source),
    PlaylistSource(:final playlistId) =>
      !playlistCatalogUnavailable &&
          !failedPlaylistIds.contains(playlistId) &&
          libraryScanStatus != LibraryScanStatus.scanning &&
          libraryScanStatus != LibraryScanStatus.cancelled,
    MixedSource(:final sources) =>
      sources.isNotEmpty && sources.every(_sourceDiscoveryComplete),
    ManualSource() => false,
  };

  Map<String, Set<String>> get failedCollectionTitles =>
      _scan.failedCollectionTitles;
  Set<String> get unavailableCollectionLibraryIds =>
      Set.unmodifiable(collectionDiscoveryFailures.keys);
  Map<String, PlexCollectionFailure> get collectionDiscoveryFailures =>
      _scan.collectionDiscoveryFailures;

  /// Scale exhaustion requires a changed inventory before another scan helps.
  String? collectionScaleRecovery(Set<String> libraryIds) =>
      _collectionScaleRecovery(
        collectionDiscoveryFailures,
        libraryIds
            .where(
              (id) => !const {
                LibraryScanStatus.scanning,
                LibraryScanStatus.idle,
              }.contains(libraryScanFacts[id]?.status),
            )
            .toSet(),
      );

  String? _collectionScaleRecovery(
    Map<String, PlexCollectionFailure> failures,
    Set<String> libraryIds,
  ) {
    final reasons = libraryIds.map((id) => failures[id]).toSet();
    final limits = [
      if (reasons.contains(PlexCollectionFailure.listingLimitExceeded))
        '${PlexClient.maximumLibraryCollections} collection listing records per listing',
      if (reasons.contains(PlexCollectionFailure.memberLimitExceeded))
        '${PlexClient.maximumLibraryCollectionMembers} collection member occurrences per library scan (including repeats and replacement reads)',
      if (reasons.contains(PlexCollectionFailure.pagingLimitExceeded))
        '${PlexClient.maximumLibraryMetadataPages} pages per collection listing or member stream',
    ];
    if (limits.isEmpty) return null;
    return 'Collection discovery exceeds the supported limit of ${limits.join(' or ')}. '
        'Reduce the collection inventory in Plex before rescanning. Saved channels are preserved.';
  }

  /// Items take precedence while any library is paging (or waiting to page).
  PlexLibraryScanPhase get libraryScanPhase => _scan.phase;

  Set<String> get libraryScanReadyIds => _scan.readyIds(_mutationScope);

  /// Item readiness is retained independently of required-source availability.
  /// Use the same facts as the commit guards when offering a ready subset.
  Set<String> get libraryScanCommittableIds {
    if (libraryScanStatus == LibraryScanStatus.scanning ||
        _requiredPlaylistIds().any(failedPlaylistIds.contains) ||
        (playlistCatalogUnavailable && _requiredPlaylistIds().isNotEmpty)) {
      return const {};
    }
    final blocked = _unavailableRequiredCollectionIds(
      failedCollectionTitles,
      unavailableCollectionLibraryIds,
    );
    return Set.unmodifiable(libraryScanReadyIds.difference(blocked));
  }

  Set<String> get libraryScanRetryIds => _scan.retryIds;
  String? get savedServerId =>
      _persisted.selectedServerByProfile[profile?.id ?? account?.id];
  String? _accountToken;
  String? _profileToken;
  Map<String, PlexServerAccess> _serverAccess = const {};
  String? _pmsToken;
  String? _serverTargetId;
  int? _serverTargetOperation;
  Future<PlexConnection>? _pmsRefresh;
  int? _pmsRefreshOperation;
  String? _pmsRefreshServerId;
  PlexScanBudget? _pmsRefreshBudget;
  PersistedState _persisted = PersistedState.empty;
  Timer? _pinTimer;
  int? _busyOperation;
  ScheduleWorker? _scheduleWorker;
  Uri? _playableEndpoint;
  List<PlexMediaItem>? _playableSourceMedia;
  List<PlexPlaylist>? _playableSourcePlaylists;
  List<PlexMediaItem> _playableMedia = const [];
  List<PlexPlaylist> _playablePlaylists = const [];
  Map<String, PlexMediaItem> _playableById = const {};
  final ScheduleWorkerFactory _scheduleWorkerFactory;
  final DateTime Function() _scheduleClock;
  final DateTime Function() _clock;
  Future<void> _credentialOperations = Future.value();
  Future<void> _stateOperations = Future.value();
  Future<bool>? _logoutFuture;
  int _contentGeneration = 0;
  int _nextChannelRevision = 0;
  final Map<String, int> _channelRevisions = {};
  bool _disposed = false;

  String? _startupRecoveryNotice;
  String? get startupRecoveryNotice => _startupRecoveryNotice;

  int get contentGeneration => _contentGeneration;

  int channelRevision(String id) => _channelRevisions[id] ?? 0;

  ({
    List<PlexMediaItem> media,
    List<PlexPlaylist> playlists,
    Map<String, PlexMediaItem> byId,
  })
  get playableInventory {
    _ensurePlayableInventory();
    return (
      media: _playableMedia,
      playlists: _playablePlaylists,
      byId: _playableById,
    );
  }

  Map<String, LibraryScanFact> get libraryScanFacts => _scan.facts;

  Future<void> initialize() async {
    _retireScope();
    final operation = _invalidateOperation();
    final loadResult = await store.load();
    if (!_isCurrent(operation)) return;
    _persisted = loadResult.state;
    _startupRecoveryNotice = loadResult.recoveredCorruptState
        ? 'Saved app data was corrupt and has been reset.'
        : null;
    _settings = _persisted.settings;
    diagnostics.enabled = settings.diagnosticsEnabled;
    _publishEmptyLineup();
    _resetSetupDiscovery();
    final token = await credentials.readAccountToken();
    if (!_isCurrent(operation)) return;
    if (token == null) {
      _stage = SetupStage.welcome;
      notifyListeners();
      return;
    }
    await _run(
      () async {
        final restoredAccount = await plex.account(token);
        if (operation != _epoch) return;
        _account = restoredAccount;
        _accountToken = token;
        final homeUsers = await plex.homeUsers(token);
        if (!_isCurrent(operation)) return;
        _publishProfiles = homeUsers;
        if (settings.profilePickerOnStartup && profiles.length > 1) {
          _stage = SetupStage.profiles;
          return;
        }
        final profileId = _persisted.profileId;
        if (profileId != null) {
          final restoredProfile = profiles
              .where((candidate) => candidate.id == profileId)
              .firstOrNull;
          if (restoredProfile != null) {
            final profileToken = restoredProfile.id == restoredAccount.id
                ? token
                : await credentials.readProfileToken(profileId);
            if (operation != _epoch) return;
            if (profileToken == null) {
              _stage = SetupStage.profiles;
              return;
            }
            _profile = restoredProfile;
            _profileToken = profileToken;
          }
        }
        if (profile == null &&
            (profiles.length > 1 ||
                profiles.any((user) => user.id != restoredAccount.id))) {
          _stage = SetupStage.profiles;
          return;
        }
        await _discover(operation, entry: _FirstLibrariesEntry.startup);
      },
      operation: operation,
      fallbackStage: SetupStage.welcome,
    );
  }

  void dismissStartupRecoveryNotice() {
    if (startupRecoveryNotice == null) return;
    _startupRecoveryNotice = null;
    notifyListeners();
  }

  Future<void> startLinking() async {
    if (secureCancellationRequired) {
      await cancelLinking();
      return;
    }
    if (!canRenewPin) return;
    _pinExpiredDuringPoll = false;
    _retireScope();
    final operation = _invalidateOperation();
    _pinTimer?.cancel();
    await _run(
      () async {
        late final PlexPin pin;
        try {
          pin = await plex.createPin();
        } catch (exception) {
          final code = _linkFailureCode(exception);
          throw PlexException(code, _linkFailureMessage(code));
        }
        if (operation != _epoch) return;
        _activePin = pin;
        _stage = SetupStage.linking;
        notifyListeners();
        _schedulePinPoll(operation, pin);
      },
      operation: operation,
      fallbackStage: SetupStage.welcome,
    );
  }

  Future<bool> cancelLinking() async {
    final pin = activePin;
    final operation = _invalidateOperation();
    _pinTimer?.cancel();
    _busyOperation = null;
    _busy = true;
    _error = null;
    _pinExpiredDuringPoll = false;
    notifyListeners();
    Object? cleanupFailure;
    Object? pinFailure;
    try {
      await _clearCredentials();
    } catch (exception) {
      cleanupFailure = exception;
      diagnostics.add(DiagnosticEvent.credentialCleanupFailed, {
        'code': 'credential-cleanup-failed',
      });
    }
    if (pin != null) {
      try {
        await plex.cancelPin(pin);
      } catch (exception) {
        if (exception is! PlexException ||
            exception.code != 'resource-not-found') {
          pinFailure = exception;
          diagnostics.add(DiagnosticEvent.pinCancellationFailed, {
            'code': _linkFailureCode(exception),
          });
        }
      }
    }
    if (!_isCurrent(operation)) return false;
    _busy = false;
    if (cleanupFailure != null || pinFailure != null) {
      _secureCancellationRequired = true;
      _error = cleanupFailure != null
          ? 'Lineup could not securely cancel sign-in. Check system credential storage and try again.'
          : 'Lineup could not cancel sign-in with Plex. Try again.';
      notifyListeners();
      return false;
    }
    _activePin = null;
    _secureCancellationRequired = false;
    _stage = SetupStage.welcome;
    notifyListeners();
    return true;
  }

  void _schedulePinPoll(int operation, PlexPin pin) {
    _pinTimer?.cancel();
    _pinTimer = Timer(pinPollInterval, () async {
      await _pollPin(operation, pin);
      if (operation == _epoch &&
          activePin?.id == pin.id &&
          !secureCancellationRequired) {
        _schedulePinPoll(operation, pin);
      }
    });
  }

  Future<void> _pollPin(int operation, PlexPin pin) async {
    if (busy || operation != _epoch) return;
    if (_isPinExpired(pin)) {
      _pinTimer?.cancel();
      _pinExpiredDuringPoll = true;
      _activePin = null;
      _error = 'The Plex link code expired. Request a new code.';
      notifyListeners();
      return;
    }
    try {
      final token = await plex.pollPin(pin);
      if (token == null || operation != _epoch) return;
      _pinTimer?.cancel();
      final validated = await plex.account(token);
      if (operation != _epoch) return;
      final homeUsers = await plex.homeUsers(token);
      if (operation != _epoch) return;
      // Renewal has no cleanup step. Cancel and logout can still queue a clear.
      final write = _credentialOperations.then((_) async {
        if (_isCurrent(operation)) await credentials.writeAccountToken(token);
      });
      _credentialOperations = write.catchError((_) {});
      _writingAccountToken = true;
      notifyListeners();
      try {
        await write;
      } catch (_) {
        if (operation != _epoch) return;
        _secureCancellationRequired = true;
        _error = 'Lineup could not confirm secure credential storage. Retry secure cancellation before signing in again.';
        diagnostics.add(DiagnosticEvent.credentialWriteFailed, {
          'code': 'credential-write-failed',
        });
      } finally {
        _writingAccountToken = false;
      }
      if (!_isCurrent(operation)) return;
      if (_secureCancellationRequired) {
        notifyListeners();
        return;
      }
      _clearProfileRuntime();
      _account = validated;
      _accountToken = token;
      _publishProfiles = homeUsers;
      _activePin = null;
      if (profiles.length > 1) {
        _stage = SetupStage.profiles;
      } else if (profiles.length == 1) {
        await selectProfile(profiles.single);
      } else {
        _profileToken = token;
        await _run(
          () => _discover(operation, entry: _FirstLibrariesEntry.signIn),
          operation: operation,
          fallbackStage: SetupStage.servers,
        );
      }
      notifyListeners();
    } catch (exception) {
      if (operation != _epoch) return;
      _pinTimer?.cancel();
      _activePin = null;
      final code = _linkFailureCode(exception);
      _error = _linkFailureMessage(code);
      diagnostics.add(DiagnosticEvent.pinPollFailed, {'code': code});
      notifyListeners();
      try {
        await plex.cancelPin(pin);
      } catch (cancelException) {
        if (operation != _epoch) return;
        diagnostics.add(DiagnosticEvent.pinCancellationFailed, {
          'code': _linkFailureCode(cancelException),
        });
      }
    }
  }

  static String _linkFailureCode(Object exception) {
    final code = exception is PlexException ? exception.code : 'unexpected';
    if (code == 'network-timeout') return 'network-timeout';
    if (const {
      'network-unavailable',
      'server-unreachable',
      'offline',
    }.contains(code)) {
      return 'network-unavailable';
    }
    if (code == 'rate-limited') return 'rate-limited';
    if (const {'auth-invalid', 'access-denied'}.contains(code)) {
      return 'auth-denied';
    }
    if (const {'parse-error', 'resource-not-found'}.contains(code)) {
      return 'response-unavailable';
    }
    return 'unexpected';
  }

  static const _otherLinkFailure = (
    message: 'Lineup could not complete Plex sign-in. Request a new code and try again.',
    problem: 'Lineup could not complete Plex sign-in.',
  );
  static const _linkFailures = {
    'network-timeout': (
      message: 'Plex did not respond in time. Check your connection and request a new code.',
      problem: 'Plex did not respond in time. Check your connection.',
    ),
    'network-unavailable': (
      message: 'Lineup could not connect to Plex. Check your connection and request a new code.',
      problem: 'Lineup could not connect to Plex. Check your connection.',
    ),
    'rate-limited': (
      message: 'Plex is receiving too many requests. Wait a moment, then request a new code.',
      problem: 'Plex is receiving too many requests. Wait a moment.',
    ),
    'auth-denied': (
      message:
          'Plex did not accept this sign-in. Request a new code and try again.',
      problem: 'Plex did not accept this sign-in.',
    ),
    'response-unavailable': (
      message: 'Plex returned an unavailable or malformed response. Request a new code and try again.',
      problem: 'Plex returned an unavailable or malformed response.',
    ),
  };

  static String _linkFailureMessage(String code) =>
      (_linkFailures[code] ?? _otherLinkFailure).message;

  /// [error] without its advice to request a new code, for a page whose button
  /// already offers one.
  String? get linkProblem =>
      _linkFailures.values
          .followedBy(const [_otherLinkFailure])
          .where((failure) => failure.message == error)
          .firstOrNull
          ?.problem ??
      error;

  /// Returns whether the profile was durably accepted, independently of any
  /// subsequent server discovery or saved-server reconnect outcome.
  Future<bool> selectProfile(PlexHomeUser selected, {String? pin}) async {
    final entryStage = stage;
    final fromFirstLibraries =
        _profilePickerOrigin?.stage == SetupStage.servers &&
        _serverPickerOrigin?.fromFirstLibraries == true;
    final entry = switch (entryStage) {
      SetupStage.linking => _FirstLibrariesEntry.signIn,
      SetupStage.profiles
          when fromFirstLibraries ||
              (_profilePickerOrigin?.stage != SetupStage.ready &&
                  server == null) =>
        _FirstLibrariesEntry.profiles,
      _ => null,
    };
    final savedId = _persisted.selectedServerByProfile[selected.id];
    final firstRun = entry != null && savedId == null;
    final operation = _invalidateOperation();
    _invalidatePmsRefresh();
    _clearServerTarget();
    _pinTimer?.cancel();
    var accepted = false;
    var restoreCancellation = false;
    await _runSelection(
      () async {
        final accountToken = _accountToken;
        if (accountToken == null) {
          throw const PlexException('auth-required', 'Link Plex first.');
        }
        final token = profiles.length == 1 && selected.id == account?.id
            ? accountToken
            : await plex.switchHomeUser(accountToken, selected.id, pin);
        if (!_isCurrent(operation)) return;
        await _queueStateOperation(operation, () async {
          restoreCancellation = profileSelectionCanCancel;
          accepted = await _commitProfileSelection(
            operation,
            selected,
            token,
            nextStage: firstRun ? entryStage : SetupStage.servers,
          );
        });
      },
      operation: operation,
      fallbackStage: SetupStage.profiles,
    );
    // Restore the picker action after the credential transaction has settled.
    if (!accepted &&
        _isCurrent(operation) &&
        restoreCancellation &&
        !profileSelectionCanCancel) {
      _profileSelectionCanCancel = true;
      notifyListeners();
    }
    if (accepted && _isCurrent(operation)) {
      await _run(
        () => _discover(operation, entry: entry),
        operation: operation,
        fallbackStage: SetupStage.servers,
      );
    }
    return accepted;
  }

  // Called inside the state queue. Keep credential serialization through the
  // save and any compensation, without enqueueing another state operation.
  Future<bool> _commitProfileSelection(
    int operation,
    PlexHomeUser selected,
    String token, {
    required SetupStage nextStage,
  }) {
    final transaction = _credentialOperations.then((_) async {
      if (!_isCurrent(operation)) return false;
      final previous = await credentials.readProfileToken(selected.id);
      if (!_isCurrent(operation)) return false;
      // Close cancellation before the first durable write. The transaction
      // must finish or compensate once it can affect secure storage.
      _selectionPreparation = null;
      _profileSelectionCanCancel = false;
      notifyListeners();
      if (!_isCurrent(operation)) return false;
      var committed = false;
      try {
        // A throwing backend may already have changed the key.
        await credentials.writeProfileToken(selected.id, token);
        if (!_isCurrent(operation)) throw const LineupScopeSuperseded();
        final selection = _ProfileSelection(
          state: _persisted.withSettings(settings).withProfile(selected.id),
          profile: selected,
          token: token,
        );
        await _persistState(selection.state);
        committed = true;
        _unrestoredProfileCredentials.remove(selected.id);
        if (_disposed) return false;
        _publishProfileSelection(selection);
        _stage = nextStage;
        notifyListeners();
        return true;
      } catch (_) {
        if (!committed) {
          try {
            if (previous == null) {
              await credentials.deleteProfileToken(selected.id);
            } else {
              await credentials.writeProfileToken(selected.id, previous);
            }
          } catch (_) {
            // Record while still holding the credential queue, so successful
            // logout cleanup or a later same-key commit can resolve this notice.
            _unrestoredProfileCredentials.add(selected.id);
            if (!_disposed) {
              diagnostics.add(DiagnosticEvent.credentialCleanupFailed, {
                'code': 'credential-cleanup-failed',
              });
            }
            throw const _ProfileCredentialCompensationFailed();
          }
        }
        rethrow;
      }
    });
    _credentialOperations = transaction.then<void>((_) {}, onError: (_, _) {});
    return transaction;
  }

  void _publishProfileSelection(_ProfileSelection selection) {
    _persisted = selection.state;
    _clearProfileRuntime();
    _profile = selection.profile;
    _profileToken = selection.token;
  }

  Future<void> _discover(
    int operation, {
    bool reconnectSaved = true,
    _FirstLibrariesEntry? entry,
  }) async {
    final token = _profileToken ?? _accountToken;
    if (token == null) return;
    final profileId = profile?.id ?? account?.id;
    final savedId = savedServerId;
    final firstRun = entry != null && savedId == null;
    if (firstRun || (entry != null && entry != _FirstLibrariesEntry.startup)) {
      final savedLineup = profileId == null || savedId == null
          ? ScopedLineup.empty
          : _persisted.lineupFor(
              LineupScope(profileKey: profileId, serverId: savedId),
            );
      if (savedLineup.libraryIds.isEmpty && savedLineup.channels.isEmpty) {
        _firstLibrariesEntry = entry;
      }
    }
    final discovered = await plex.discoverServers(token);
    if (!_isCurrent(operation)) return;
    final activeAccess = reconnectSaved ? null : _serverAccess[server?.id];
    _serverAccess = {for (final access in discovered) access.server.id: access};
    if (activeAccess != null) {
      _serverAccess.putIfAbsent(activeAccess.server.id, () => activeAccess);
    }
    _publishServers = List.unmodifiable(
      discovered.map((access) => access.server),
    );
    if (firstRun && server == null && servers.length == 1) {
      await selectServer(servers.single);
      return;
    }
    _stage = SetupStage.servers;
    if (!reconnectSaved) return;
    final saved = servers
        .where((candidate) => candidate.id == savedId)
        .firstOrNull;
    if (saved != null) {
      await selectServer(saved);
    } else if (savedId != null) {
      if (server != null) _clearServerRuntime();
      _error = 'Plex server authorization is unavailable.';
    } else if (server != null) {
      _clearServerRuntime();
      _serverSelectionCanCancel = false;
    }
  }

  Future<void> refreshServers() async {
    final operation = _invalidateOperation();
    _invalidatePmsRefresh();
    _clearServerTarget();
    await _run(
      () => _discover(operation, reconnectSaved: false),
      operation: operation,
      fallbackStage: SetupStage.servers,
    );
  }

  void _clearServerTarget() {
    _serverTargetId = null;
    _serverTargetOperation = null;
  }

  Future<void> selectServer(PlexServer selected) async {
    final operation = _invalidateOperation();
    _invalidatePmsRefresh();
    _serverTargetId = selected.id;
    _serverTargetOperation = operation;
    final authorizationScope = _authorizationScope;

    Future<PlexConnection> probe(PlexServer server, String token) async {
      try {
        return await plex.selectConnection(server, token);
      } on PlexException catch (exception) {
        if (exception.code == 'server-unreachable') {
          throw _ServerProbeFailure(
            server.id,
            operation,
            authorizationScope,
            exception,
          );
        }
        rethrow;
      }
    }

    await _runSelection(
      () async {
        final selectedConnection = await _withPmsAuthorization(
          operation,
          selected.id,
          (token, refreshedConnection) => refreshedConnection != null
              ? Future.value(refreshedConnection)
              : probe(_serverAccess[selected.id]!.server, token),
          recoveryProbe: probe,
        );
        if (!_isCurrent(operation)) return;
        var workingConnection = selectedConnection;
        final loadedLibraries = await _withPmsAuthorization(
          operation,
          selected.id,
          (token, refreshedConnection) {
            workingConnection = refreshedConnection ?? workingConnection;
            return plex.libraries(workingConnection.uri, token);
          },
          connectionOverride: selectedConnection,
        );
        if (!_isCurrent(operation)) return;
        await _queueStateOperation(operation, () async {
          if (!_isCurrent(operation)) return;
          final access = _serverAccess[selected.id]!;
          final profileKey = profile?.id ?? account?.id;
          final scope = profileKey == null
              ? null
              : LineupScope(profileKey: profileKey, serverId: selected.id);
          final saved = scope == null
              ? ScopedLineup.empty
              : _persisted.lineupFor(scope);
          final availableIds = loadedLibraries
              .map((library) => library.id)
              .toSet();
          final lineup = saved.withLibraryIds(
            saved.libraryIds.intersection(availableIds),
          );
          final base = _persisted
              .withProfile(profile?.id)
              .withSettings(settings);
          final selection = _ServerSelection(
            state: scope == null ? base : base.withLineup(scope, lineup),
            access: access,
            connection: workingConnection,
            libraries: loadedLibraries,
            lineup: lineup,
          );
          final oldCanCancel = serverSelectionCanCancel;
          _selectionPreparation = null;
          _serverSelectionCanCancel = false;
          notifyListeners();
          if (!_isCurrent(operation)) return;
          try {
            await _persistState(selection.state);
          } catch (_) {
            _serverSelectionCanCancel = oldCanCancel;
            rethrow;
          }
          if (_disposed) return;
          _publishServerSelection(selection, operation);
          notifyListeners();
        });
        if (!_isCurrent(operation)) return;
        if (selectedLibraryIds.isNotEmpty && channels.isNotEmpty) {
          final loaded = await _loadLibraries(operation, selectedLibraryIds);
          if (operation != _epoch) return;
          _scan.restoreStatus(loaded.status);
          _requireAvailablePlaylists(loaded.failedPlaylistIds);
          _requireAvailableCollections(loaded);
          _publishAvailableMedia = loaded.media;
          _publishAvailablePlaylists = loaded.playlists;
          await _migrateLegacySchedules(operation);
          if (!_isCurrent(operation)) return;
          _scan.stage(loaded, _mutationScope);
          _restoringSavedLineup = false;
          _stage = libraryScanStatus == LibraryScanStatus.complete
              ? SetupStage.ready
              : SetupStage.channelSetup;
        }
        _serverSelectionCanCancel = false;
      },
      operation: operation,
      fallbackStage: SetupStage.servers,
      scanLimitFallbackStage: SetupStage.channelSetup,
    );
    if (_isCurrent(operation)) _restoringSavedLineup = false;
    if (_serverTargetId == selected.id && _serverTargetOperation == operation) {
      _clearServerTarget();
    }
  }

  void _publishServerSelection(_ServerSelection selection, int operation) {
    final access = selection.access;
    final committedAccess = _serverAccess[access.server.id] ?? access;
    _serverAccess = {..._serverAccess, access.server.id: committedAccess};
    _persisted = selection.state;
    _retireScope();
    _serverPickerOrigin = null;
    _publishServer = access.server;
    _connection = selection.connection;
    _pmsToken = committedAccess.token;
    _publishLibraries = selection.libraries;
    _clearInventory();
    _publishLineup(selection.lineup);
    _stage = SetupStage.channelSetup;
    _channelSetupCanCancel = false;
    final entry = _firstLibrariesEntry;
    _resetSetupDiscovery();
    if (_isCurrent(operation) &&
        selection.lineup.libraryIds.isEmpty &&
        selection.lineup.channels.isEmpty) {
      _firstLibrariesEntry = entry;
    }
    // A started successful save still publishes, but obsolete requests cannot
    // create restore work they will never execute.
    _restoringSavedLineup =
        _isCurrent(operation) &&
        selection.lineup.libraryIds.isNotEmpty &&
        selection.lineup.channels.isNotEmpty;
    _contentGeneration++;
  }

  Future<bool> scanLibraries(Set<String> ids, {bool retryFailedOnly = false}) =>
      _scanLibraries(ids, retryFailedOnly: retryFailedOnly);

  /// Retry failed rows within the complete selected inventory. Completed
  /// results and unrequested failures remain staged for the same scan scope.
  Future<bool> retryLibraryScan(Set<String> ids, Set<String> retryIds) =>
      _scanLibraries(ids, retryLibraryIds: retryIds);

  Future<bool> _scanLibraries(
    Set<String> ids, {
    bool retryFailedOnly = false,
    Set<String>? retryLibraryIds,
  }) async {
    if (libraryScanStatus == LibraryScanStatus.scanning) cancelLibraryScan();
    final operation = _invalidateOperation();
    _scan.beginRefresh(retry: retryFailedOnly || retryLibraryIds != null);
    return _run(
      () async {
        final allowed = libraries.map((library) => library.id).toSet();
        if (ids.isEmpty ||
            !allowed.containsAll(ids) ||
            (retryLibraryIds != null &&
                (retryLibraryIds.isEmpty ||
                    !ids.containsAll(retryLibraryIds)))) {
          _scan.finishRefresh(_mutationScope, failed: true);
          throw const PlexException(
            'invalid-library',
            'Select one or more libraries from the current server.',
          );
        }
        _LibraryScanResult result;
        try {
          result = await _loadLibraries(
            operation,
            ids,
            retryFailedOnly: retryFailedOnly,
            retryLibraryIds: retryLibraryIds,
            settleFailures: true,
          );
        } catch (_) {
          if (_isCurrent(operation)) {
            _scan.interruptRefresh(_mutationScope);
          }
          rethrow;
        }
        if (!_isCurrent(operation)) return;
        _scan.stage(result, _mutationScope);
        _scan.finishRefresh(
          _mutationScope,
          failed: result.status == LibraryScanStatus.transientFailure,
        );
        if (_scan.failure case final failure?) {
          _error = failure is PlexException
              ? failure.message
              : 'Lineup could not complete that request.';
          diagnostics.add(DiagnosticEvent.operationFailed, {
            'code': failure is PlexException ? failure.code : 'unexpected',
          });
        }
      },
      operation: operation,
      fallbackStage: SetupStage.channelSetup,
    );
  }

  Future<bool> commitLibraryScan(Set<String> readyIds) =>
      _commitScannedLibraries(readyIds);

  Future<bool> _commitScannedLibraries(Set<String> ids) async {
    final operation = _epoch;
    final scope = _mutationScope;
    final candidate = _scan.candidateFor(
      ids,
      scope,
      libraries.map((library) => library.id),
    );
    if (candidate == null || !libraryScanReadyIds.containsAll(ids)) {
      return false;
    }
    var committed = false;
    await _run(
      () => _queueStateOperation(operation, () async {
        if (!_scan.isCurrent(candidate, _mutationScope)) return;
        _requireAvailablePlaylists(candidate.evidence.failedPlaylistIds);
        _requireAvailableCollections(
          candidate.evidence,
          libraryIds: candidate.libraryIds,
        );
        final previous = channels;
        final lineup = ScopedLineup(
          libraryIds: candidate.libraryIds,
          channels: _migratedLegacyChannels(candidate),
          channelOrder: channelOrder,
          currentChannelId: currentChannelId,
        );
        await _commitLineup(lineup);
        if (!_isCurrentMutationScope(scope)) return;
        _publishAvailableMedia = candidate.media;
        _publishAvailablePlaylists = candidate.playlists;
        _publishLineup(lineup);
        _recordChannelChanges(previous);
        _scan.didCommit(candidate);
        _firstLibrariesEntry = null;
        committed = true;
        _contentGeneration++;
        notifyListeners();
      }),
      operation: operation,
      fallbackStage: SetupStage.channelSetup,
    );
    return committed && _isCurrent(operation);
  }

  Future<void> _scanRetirement = Future<void>.value();

  Future<_LibraryScanResult> _loadLibraries(
    int operation,
    Set<String> ids, {
    bool retryFailedOnly = false,
    Set<String>? retryLibraryIds,
    bool settleFailures = false,
  }) async {
    final previous = _scanRetirement;
    final retired = Completer<void>();
    _scanRetirement = retired.future;
    try {
      // Cancelled IO and its workers must retire before another budget starts.
      await previous;
      if (!_isCurrent(operation)) {
        throw const PlexException('cancelled', 'Library scan cancelled.');
      }
      final cancelled = _scan.startIo();
      PlexScanBudget? attempt;
      try {
        return await plex.runScan((budget) {
          attempt = budget;
          return _loadLibrariesInBudget(
            operation,
            ids,
            budget,
            retryFailedOnly: retryFailedOnly,
            retryLibraryIds: retryLibraryIds,
            settleFailures: settleFailures,
          );
        }, cancelled: cancelled.future);
      } on PlexException catch (exception) {
        if (exception.code == 'cancelled') attempt = null;
        if (exception is PlexScanLimitException && _isCurrent(operation)) {
          _scan.failAttempt(_mutationScope);
          _scan.failure = exception;
        }
        rethrow;
      } finally {
        _scan.finishIo(cancelled);
        if (attempt case final budget? when diagnostics.enabled) {
          final usage = budget.usage;
          diagnostics.add(DiagnosticEvent.libraryScanBudgetUsage, {
            'bytes': usage.bytes,
            'entries': usage.entries,
            'requests': usage.requests,
            'elapsedMs': usage.elapsedMs,
          });
        }
      }
    } finally {
      retired.complete();
    }
  }

  Future<_LibraryScanResult> _loadLibrariesInBudget(
    int operation,
    Set<String> ids,
    PlexScanBudget budget, {
    bool retryFailedOnly = false,
    Set<String>? retryLibraryIds,
    bool settleFailures = false,
  }) async {
    final selectedServer = server;
    if (selectedServer == null || connection == null) {
      throw const PlexException('server-unreachable', 'Select a server first.');
    }
    final retainedIds = _scan.prepare(
      ids,
      (profileId: profile?.id ?? account?.id, serverId: selectedServer.id),
      _mutationScope,
      retryFailedOnly: retryFailedOnly,
      retryLibraryIds: retryLibraryIds,
    );
    try {
      _scan.chargeReusedRows(budget, retainedIds);
      notifyListeners();
      final selected = libraries
          .where((library) => ids.contains(library.id))
          .toList(growable: false);
      var nextLibrary = 0;
      Object? firstFailure;
      StackTrace? firstFailureStack;
      Future<void> loadNext() async {
        while (_isCurrent(operation) && budget.isActive) {
          final index = nextLibrary++;
          if (index >= selected.length) return;
          final library = selected[index];
          if (retainedIds.contains(library.id)) {
            continue;
          }
          _scan.startLibrary(library.id);
          notifyListeners();
          try {
            final scanned = await _withPmsAuthorization(
              operation,
              selectedServer.id,
              (token, refreshedConnection) => plex.scanLibrary(
                (refreshedConnection ?? connection!).uri,
                token,
                library.id,
                library.type,
                isCurrent: () => _isCurrent(operation) && budget.isActive,
                cancelled: budget.stopped,
                onPhase: (phase) {
                  if (!_isCurrent(operation) || !budget.isActive) return;
                  _scan.setPhase(library.id, phase);
                  notifyListeners();
                },
                onProgress: (progress) {
                  if (!_isCurrent(operation) || !budget.isActive) return;
                  _scan.reportProgress(library.id, progress);
                  notifyListeners();
                },
              ),
            );
            if (!_isCurrent(operation)) return;
            budget.check();
            final items = scanned.items;
            if (scanned.timing case final timing?) {
              diagnostics.add(DiagnosticEvent.libraryScanTiming, {
                'scanPath': settleFailures ? 'setup' : 'launch',
                'libraryType': library.type.name,
                'itemsMs': timing.items.inMilliseconds,
                'collectionsMs': timing.collections.inMilliseconds,
                'showGenresMs': timing.showGenres.inMilliseconds,
                'items': items.length,
                'collections': timing.collectionTitles,
                'members': timing.collectionMembers,
                'shows': timing.shows,
              });
            }
            _scan.completeLibrary(library.id, scanned);
            notifyListeners();
          } catch (exception, stack) {
            if (!_isCurrent(operation)) return;
            if (exception is PlexScanLimitException) {
              firstFailure = exception;
              firstFailureStack = stack;
              budget.cancel();
              return;
            }
            if (!budget.isActive) return;
            _scan.failLibrary(library.id);
            firstFailure ??= exception;
            firstFailureStack ??= stack;
            notifyListeners();
          }
        }
      }

      await Future.wait(
        List.generate(selected.length.clamp(0, 4), (_) => loadNext()),
      );
      if (_isCurrent(operation)) budget.check();
      if (_isCurrent(operation)) _scan.failure = firstFailure;
      if (firstFailure != null && !settleFailures) {
        Error.throwWithStackTrace(firstFailure!, firstFailureStack!);
      }
      if (!_isCurrent(operation)) {
        return (
          failedCollectionTitles: const <String, Set<String>>{},
          collectionDiscoveryFailures: const <String, PlexCollectionFailure>{},
          failedPlaylistIds: const <String>{},
          media: const <PlexMediaItem>[],
          playlists: const <PlexPlaylist>[],
          status: LibraryScanStatus.cancelled,
        );
      }
      _scan.chargeFailedRetryRows(budget, retainedIds);
      final items = _scan.inventoryFor(selected.map((library) => library.id));
      _scan.playlistProgress = const PlexPlaylistProgress();
      notifyListeners();
      PlexPlaylistCatalog catalog;
      var catalogUnavailable = false;
      try {
        catalog = await _withPmsAuthorization(
          operation,
          selectedServer.id,
          (token, refreshedConnection) => plex.playlists(
            (refreshedConnection ?? connection!).uri,
            token,
            isCurrent: () => _isCurrent(operation),
            cancelled: budget.stopped,
            onProgress: (progress) {
              if (!_isCurrent(operation)) return;
              _scan.playlistProgress = progress;
              notifyListeners();
            },
          ),
        );
      } on PlexException catch (exception) {
        if (!_isCurrent(operation) ||
            exception is PlexScanLimitException ||
            exception.code == 'cancelled' ||
            _isPmsAuthorizationError(exception)) {
          rethrow;
        }
        catalogUnavailable = true;
        diagnostics.add(DiagnosticEvent.playlistDiscoveryUnavailable, {
          'code': exception.code,
        });
        if (_requiredPlaylistIds().isNotEmpty) {
          throw const PlexException(
            'playlist-unavailable',
            'A playlist used by this lineup could not be loaded. Retry setup.',
          );
        }
        catalog = const PlexPlaylistCatalog(playlists: [], failedIds: {});
      }
      if (!_isCurrent(operation)) {
        return (
          failedCollectionTitles: const <String, Set<String>>{},
          collectionDiscoveryFailures: const <String, PlexCollectionFailure>{},
          failedPlaylistIds: const <String>{},
          media: const <PlexMediaItem>[],
          playlists: const <PlexPlaylist>[],
          status: LibraryScanStatus.cancelled,
        );
      }
      budget.check();
      _scan.playlistProgress = null;
      _scan.completeCatalog(catalog, unavailable: catalogUnavailable);
      if (catalog.failedIds.isNotEmpty) {
        diagnostics.add(DiagnosticEvent.somePlaylistsCouldNotBeLoaded, {
          'count': catalog.failedIds.length,
        });
      }
      final failedTitleCount = ids.fold<int>(
        0,
        (count, id) => count + (_scan.failedCollectionTitles[id]?.length ?? 0),
      );
      final unavailableCount = _unavailableCollectionLibraryIds
          .intersection(ids)
          .length;
      if (failedTitleCount > 0) {
        diagnostics.add(DiagnosticEvent.someCollectionsCouldNotBeLoaded, {
          'count': failedTitleCount,
        });
      }
      if (unavailableCount > 0) {
        diagnostics.add(DiagnosticEvent.collectionDiscoveryUnavailable, {
          'count': unavailableCount,
        });
      }
      final playable = items.where((item) => item.isPlayable).toList();
      return _scan.result(playable, catalog.playlists);
    } catch (_) {
      if (_isCurrent(operation)) {
        _scan.restoreStatus(LibraryScanStatus.transientFailure);
        notifyListeners();
      }
      rethrow;
    }
  }

  void cancelLibraryScan() {
    if (libraryScanStatus != LibraryScanStatus.scanning) return;
    _invalidateOperation();
    _busyOperation = null;
    _busy = false;
    _error = null;
    _scan.cancel(_mutationScope);
    notifyListeners();
  }

  Set<String> _unavailableRequiredCollectionIds(
    Map<String, Set<String>> failedTitles,
    Set<String> unavailableIds,
  ) {
    Iterable<LibrarySource> librarySources(ContentSource source) sync* {
      if (source is LibrarySource) {
        yield source;
      } else if (source is MixedSource) {
        for (final nested in source.sources) {
          yield* librarySources(nested);
        }
      }
    }

    return {
      for (final source in channels.expand(
        (channel) => librarySources(channel.source),
      ))
        if (source.filters[LibraryFilter.collection] case final titles?)
          if (titles.isNotEmpty &&
              (unavailableIds.contains(source.libraryId) ||
                  titles.any(
                    (title) =>
                        failedTitles[source.libraryId]?.contains(title) ??
                        false,
                  )))
            source.libraryId,
    };
  }

  void _requireAvailableCollections(
    _LibraryScanResult scan, {
    Set<String>? libraryIds,
  }) {
    final blocked = _unavailableRequiredCollectionIds(
      scan.failedCollectionTitles,
      scan.collectionDiscoveryFailures.keys.toSet(),
    );
    if (libraryIds != null) blocked.retainAll(libraryIds);
    if (blocked.isNotEmpty) {
      final recovery = _collectionScaleRecovery(
        scan.collectionDiscoveryFailures,
        blocked,
      );
      throw PlexException(
        recovery == null
            ? 'collection-unavailable'
            : 'collection-scale-exceeded',
        recovery ?? 'A collection used by this lineup could not be loaded. Retry setup.',
      );
    }
  }

  void _requireAvailablePlaylists(Set<String> failedIds) {
    final required = _requiredPlaylistIds();
    if (failedIds.any(required.contains)) {
      throw const PlexException(
        'playlist-unavailable',
        'A playlist used by this lineup could not be loaded. Retry setup.',
      );
    }
  }

  Set<String> _requiredPlaylistIds() =>
      channels.expand((channel) => _playlistIds(channel.source)).toSet();

  /// The account remains linked. A profile must be selected again through
  /// its normal authorization flow, including a fresh PIN when required.
  Future<void> backToFirstRunProfiles() async {
    final profileId = profile?.id;
    if (firstLibrariesOrigin != FirstLibrariesOrigin.profiles ||
        profileId == null ||
        busy ||
        !canSwitchServer) {
      return;
    }
    final operation = _invalidateOperation();
    await _run(
      () => _queueStateOperation(operation, () async {
        if (!_isCurrent(operation)) return;
        final next = _persisted
            .withProfile(null)
            .withoutSelectedServer(profileId);
        try {
          await _persistState(next);
        } catch (_) {
          if (_isCurrent(operation)) {
            _firstLibrariesBackError =
                'Could not return to profiles. Try Back again.';
          }
          return;
        }
        if (_disposed) return;
        // Once the save commits, publish its matching scope even if another
        // operation arrived during the write. Later writes use this snapshot.
        _persisted = next;
        _clearProfileRuntime();
        _error = null;
        _stage = SetupStage.profiles;
      }),
      operation: operation,
      fallbackStage: SetupStage.channelSetup,
      clearError: false,
    );
  }

  Future<void> enterChannelSetup() async {
    _firstLibrariesEntry = null;
    _channelSetupCanCancel = stage == SetupStage.ready;
    _stage = SetupStage.channelSetup;
    notifyListeners();
  }

  void cancelChannelSetup() {
    if (!canSwitchServer) return;
    if (channelSetupCanCancel) {
      cancelLibraryScan();
      _channelSetupCanCancel = false;
      _error = null;
      _stage = SetupStage.ready;
      notifyListeners();
    }
  }

  void showProfiles() {
    _profilePickerOrigin = switch (stage) {
      SetupStage.ready => const _PickerOrigin(stage: SetupStage.ready),
      SetupStage.servers => const _PickerOrigin(stage: SetupStage.servers),
      _ => null,
    };
    _profileSelectionCanCancel = _profilePickerOrigin != null;
    _stage = SetupStage.profiles;
    _error = null;
    _serverProbeFailure = null;
    notifyListeners();
  }

  void cancelProfileSelection() => _cancelProfileSelection();

  void _cancelProfileSelection() {
    if (!profileSelectionCanCancel) return;
    if (busy) {
      _invalidateOperation();
      _invalidatePmsRefresh();
      _clearServerTarget();
      _busyOperation = null;
      _busy = false;
    }
    _profileSelectionCanCancel = false;
    final origin = _profilePickerOrigin;
    _profilePickerOrigin = null;
    _error = null;
    _stage =
        origin?.stage ??
        (stage == SetupStage.servers ? SetupStage.servers : SetupStage.ready);
    notifyListeners();
  }

  /// Opens the server picker while preserving its exact return destination.
  void showServers() {
    if (!canSwitchServer) return;
    if (stage != SetupStage.servers) {
      _serverPickerOrigin = server == null
          ? null
          : _PickerOrigin(
              stage: stage,
              restoring: restoringSavedLineup,
              canCancelSetup: channelSetupCanCancel,
              fromFirstLibraries: _onFirstLibraries,
            );
    }
    cancelLibraryScan();
    _invalidateOperation();
    _busyOperation = null;
    _busy = false;
    _serverSelectionCanCancel = _serverPickerOrigin != null;
    _stage = SetupStage.servers;
    _error = null;
    notifyListeners();
  }

  void cancelServerSelection() {
    if (!canSwitchServer || !serverSelectionCanCancel) return;
    if (busy) {
      _invalidateOperation();
      _invalidatePmsRefresh();
      _clearServerTarget();
      _busyOperation = null;
      _busy = false;
    }
    _serverSelectionCanCancel = false;
    _error = null;
    _serverProbeFailure = null;
    final origin = _serverPickerOrigin;
    _serverPickerOrigin = null;
    _channelSetupCanCancel = origin?.canCancelSetup ?? false;
    _stage = origin?.stage ?? SetupStage.ready;
    if (origin?.restoring == true && server != null) {
      unawaited(selectServer(server!));
    } else {
      notifyListeners();
    }
  }

  bool continueCurrentServer() {
    if (stage != SetupStage.servers || busy || server == null) {
      return false;
    }

    if (serverSelectionCanCancel) {
      cancelServerSelection();
      return true;
    }

    _serverSelectionCanCancel = false;
    _channelSetupCanCancel = false;
    _clearServerTarget();
    _error = null;
    _serverProbeFailure = null;
    _stage = SetupStage.channelSetup;
    notifyListeners();
    return true;
  }

  Future<void> clearSavedServer() async {
    final operation = _invalidateOperation();
    await _run(
      () => _queueStateOperation(operation, () async {
        final profileId = profile?.id ?? account?.id;
        if (profileId == null) return;
        final next = _persistedFromRuntime().withoutSelectedServer(profileId);
        await _persistState(next);
        if (_disposed) return;
        _persisted = next;
        _clearServerRuntime();
        _serverSelectionCanCancel = false;
        _stage = SetupStage.servers;
      }),
      operation: operation,
      fallbackStage: SetupStage.servers,
    );
  }

  Future<ChannelPlanApplyResult> applyReviewedChannelPlan(
    List<Channel> planned, {
    required ChannelBuildMode mode,
    required List<Channel> expectedBase,
    Set<String> removeChannelIds = const {},
    ChannelOrder? channelOrder,
    Map<String, int> reviewedNumbers = const {},
  }) async {
    final operation = _mutationScope;
    final expected = expectedBase
        .map((channel) => channel.immutableCopy().toJson())
        .toList();
    final plan = List<Channel>.unmodifiable(
      planned.map((channel) => channel.immutableCopy()),
    );
    final removals = Set<String>.unmodifiable(removeChannelIds);
    final numbers = Map<String, int>.unmodifiable(reviewedNumbers);
    var result = ChannelPlanApplyResult.stale;
    await _queueScopeOperation(operation, () async {
      if (!canonicalChannelValueEquals(
        channels.map((channel) => channel.toJson()).toList(),
        expected,
      )) {
        return;
      }
      if (plan.any((channel) => channel.builderKey == null)) {
        throw const FormatException(
          'Generated channel plans require builder ownership',
        );
      }
      if (removals.isNotEmpty) {
        final unmatched = channels.where(
          (channel) =>
              !plan.any((planned) => planned.builderKey == channel.builderKey),
        );
        final eligible = unmatched
            .where(isGeneratedSourceConfirmedGone)
            .map((channel) => channel.id)
            .toSet();
        if (mode != ChannelBuildMode.merge || !eligible.containsAll(removals)) {
          throw const FormatException(
            'Only confirmed missing generated sources can be removed',
          );
        }
      }
      var next = composeChannelPlan(
        existing: channels
            .where((channel) => !removals.contains(channel.id))
            .toList(),
        planned: plan,
        mode: mode,
      );
      if (numbers.isNotEmpty) {
        final generatedIds = {
          for (final channel in next)
            if (channel.builderKey != null) channel.id,
        };
        if (mode != ChannelBuildMode.merge ||
            numbers.length != generatedIds.length ||
            !generatedIds.containsAll(numbers.keys)) {
          throw const FormatException(
            'Reviewed numbers must match the generated roster',
          );
        }
        next = [
          for (final channel in next)
            if (numbers[channel.id] case final int number
                when number != channel.number)
              channel.copyWith(number: number)
            else
              channel,
        ]..sort((a, b) => a.number.compareTo(b.number));
      }
      if (channels.isEmpty && next.isEmpty) {
        throw const FormatException(
          'Choose at least one channel for your first lineup',
        );
      }
      validateChannels(next);
      final validatedSources = <String>{};
      for (final channel in plan) {
        _validateResolvedSource(
          channel.source,
          requirePlayableManual: true,
          validatedSources: validatedSources,
        );
        final content = resolveContent(
          channel.source,
          _playableMedia,
          _playablePlaylists,
        );
        if (!content.any(
          (item) => scheduleIncludesItem(
            item,
            mode: channel.playbackMode,
            includeSpecials: channel.includeSpecials,
            scheduleVersion: channel.scheduleVersion,
          ),
        )) {
          throw const FormatException('Channel source has no playable content');
        }
      }
      await _commitChannelList(next, operation, order: channelOrder);
      if (_isCurrentMutationScope(operation)) {
        result = ChannelPlanApplyResult.applied;
      }
    });
    return result;
  }

  Future<void> setFavorite(String channelId, bool favorite) async {
    final operation = _mutationScope;
    await _queueScopeOperation(operation, () async {
      final channel = channels
          .where((value) => value.id == channelId)
          .firstOrNull;
      if (channel == null) throw const ChannelStateConflictException();
      if (channel.favorite == favorite) return;
      await _commitChannelList([
        for (final current in channels)
          if (current.id == channelId)
            current.copyWith(favorite: favorite)
          else
            current,
      ], operation);
    });
  }

  Future<void> deleteChannels({required List<Channel> expectedChannels}) async {
    final operation = _mutationScope;
    final expected = {
      for (final channel in expectedChannels)
        channel.id: channel.immutableCopy().toJson(),
    };
    if (expected.isEmpty || expected.length != expectedChannels.length) {
      throw const FormatException('Select distinct channels to delete');
    }
    await _queueScopeOperation(operation, () async {
      final current = {for (final channel in channels) channel.id: channel};
      for (final entry in expected.entries) {
        if (current[entry.key] == null ||
            !canonicalChannelValueEquals(
              current[entry.key]!.toJson(),
              entry.value,
            )) {
          throw const ChannelStateConflictException();
        }
      }
      await _commitChannelList(
        channels.where((channel) => !expected.containsKey(channel.id)).toList(),
        operation,
      );
    });
  }

  Future<void> reorderChannels({
    required List<Channel> expectedLineup,
    required List<String> orderedChannelIds,
  }) async {
    final operation = _mutationScope;
    final expected = expectedLineup
        .map((channel) => channel.immutableCopy().toJson())
        .toList();
    final order = List<String>.of(orderedChannelIds);
    await _queueScopeOperation(operation, () async {
      if (!canonicalChannelValueEquals(
        channels.map((channel) => channel.toJson()).toList(),
        expected,
      )) {
        throw const ChannelStateConflictException();
      }
      final byId = {for (final channel in channels) channel.id: channel};
      if (order.length != byId.length ||
          order.toSet().length != byId.length ||
          !byId.keys.toSet().containsAll(order)) {
        throw const FormatException(
          'Reorder must contain every channel exactly once',
        );
      }
      final numbers = channels.map((channel) => channel.number).toList()
        ..sort();
      final next = [
        for (var i = 0; i < order.length; i++)
          byId[order[i]]!.copyWith(number: numbers[i]),
      ];
      validateChannels(next);
      await _commitChannelList(next, operation);
    });
  }

  /// The lineup as it can be copied or sent, or null without a server.
  LineupBackup? lineupBackup() {
    final profileKey = profile?.id ?? account?.id;
    final selected = server;
    if (profileKey == null || selected == null) return null;
    return LineupBackup(
      createdAt: _clock(),
      appVersion: lineupVersion,
      platform: defaultTargetPlatform.name.toLowerCase(),
      scope: LineupScope(profileKey: profileKey, serverId: selected.id),
      serverName: selected.name,
      lineup: _lineup,
    );
  }

  /// Puts [next] in place of the whole lineup, in one write, after keeping a
  /// copy of the old one. Without a copy nothing is replaced.
  ///
  /// [expected] is the [lineupFingerprint] of the lineup being given up, so a
  /// change made in the meantime is never lost unseen. The libraries still
  /// have to be read for the new lineup: use [PlayerCoordinator.replaceLineup].
  Future<void> replaceLineup(
    LineupBackup next, {
    required String expected,
  }) async {
    final operation = _mutationScope;
    await _queueScopeOperation(operation, () async {
      final current = lineupBackup();
      if (current == null ||
          next.scope.profileKey != current.scope.profileKey ||
          next.scope.serverId != current.scope.serverId) {
        throw const LineupScopeSuperseded();
      }
      if (lineupFingerprint(current.lineup) != expected) {
        throw const ChannelStateConflictException();
      }
      if (next.lineup.channels.isEmpty) {
        throw const FormatException('A lineup needs at least one channel');
      }
      await copies!.keep(current);
      if (!_isCurrentMutationScope(operation)) {
        throw const LineupScopeSuperseded();
      }
      await _commitChannelList(
        next.lineup.channels,
        operation,
        order: next.lineup.channelOrder,
        libraryIds: next.lineup.libraryIds,
      );
    });
  }

  /// The newest copy that differs from the lineup in use, for Undo. After an
  /// undo that is the lineup the undo replaced.
  Future<LineupBackup?> previousLineup() async {
    final current = lineupBackup();
    final saved = copies;
    if (current == null || saved == null) return null;
    final fingerprint = lineupFingerprint(current.lineup);
    for (final copy in await saved.list(current.scope)) {
      if (lineupFingerprint(copy.lineup) != fingerprint) return copy;
    }
    return null;
  }

  Future<void> _commitChannelList(
    List<Channel> next,
    int operation, {
    String? initialCurrentId,
    ChannelOrder? order,
    Set<String>? libraryIds,
  }) async {
    next = List.unmodifiable(next.map((channel) => channel.immutableCopy()));
    final previous = channels;
    final oldCurrent = currentChannelId ?? initialCurrentId;
    final oldIndex = previous.indexWhere((channel) => channel.id == oldCurrent);
    final nextCurrent = next.any((channel) => channel.id == oldCurrent)
        ? oldCurrent
        : next.isEmpty
        ? null
        : next[oldIndex.clamp(0, next.length - 1)].id;
    final lineup = ScopedLineup(
      libraryIds: libraryIds ?? selectedLibraryIds,
      channels: next,
      currentChannelId: nextCurrent,
      channelOrder: order ?? channelOrder,
    );
    await _commitLineup(lineup);
    if (!_isCurrentMutationScope(operation)) {
      throw const LineupScopeSuperseded();
    }
    _publishChannelCommit(lineup, previous);
  }

  void _publishChannelCommit(ScopedLineup lineup, List<Channel> previous) {
    _publishLineup(lineup);
    _recordChannelChanges(previous);
    notifyListeners();
  }

  void completeChannelSetup() {
    if (stage != SetupStage.channelSetup) return;
    _firstLibrariesEntry = null;
    _channelSetupCanCancel = false;
    _error = null;
    _stage = SetupStage.ready;
    notifyListeners();
  }

  Future<Channel> saveChannel(
    Channel channel, {
    required Channel? expectedBase,
    String? verifiedNewScheduleRevision,
  }) async {
    channel = channel.immutableCopy();
    final expected = expectedBase?.immutableCopy().toJson();
    final operation = _mutationScope;
    Channel? committed;
    await _queueScopeOperation(operation, () async {
      final current = channels
          .where((candidate) => candidate.id == channel.id)
          .firstOrNull;
      if (verifiedNewScheduleRevision != null &&
          (expectedBase != null ||
              current != null ||
              channel.builderKey != null)) {
        throw ArgumentError(
          'A verified schedule revision requires a new custom channel.',
        );
      }
      if (expectedBase == null) {
        if (current != null) {
          throw const FormatException('Channel already exists');
        }
      } else if (current == null ||
          !canonicalChannelValueEquals(current.toJson(), expected)) {
        throw const ChannelStateConflictException();
      }
      if (verifiedNewScheduleRevision != null &&
          verifiedNewScheduleRevision !=
              channelScheduleRevision(channel, contentGeneration)) {
        throw const ChannelScheduleChangedException();
      }
      channel.validate(channels);
      _validateResolvedSource(channel.source);
      final savedChannel = _channelForSave(
        channel,
        current,
        verifiedNewTiming: verifiedNewScheduleRevision != null,
      );
      final next = [...channels];
      final index = next.indexWhere(
        (candidate) => candidate.id == savedChannel.id,
      );
      if (index < 0) {
        next.add(savedChannel);
      } else {
        next[index] = savedChannel;
      }
      next.sort((a, b) => a.number.compareTo(b.number));
      await _commitChannelList(
        next,
        operation,
        initialCurrentId: savedChannel.id,
      );
      if (_isCurrentMutationScope(operation)) committed = savedChannel;
    });
    if (committed == null) {
      throw const LineupScopeSuperseded();
    }
    return committed!;
  }

  void _validateResolvedSource(
    ContentSource source, {
    bool requirePlayableManual = false,
    Set<String>? validatedSources,
  }) {
    final sourceKey = canonicalSourceIdentity(source);
    if (validatedSources?.contains(sourceKey) ?? false) return;
    _ensurePlayableInventory();
    switch (source) {
      case LibrarySource():
      case PlaylistSource():
        if (resolveContent(
          source,
          _playableMedia,
          _playablePlaylists,
        ).isEmpty) {
          throw const FormatException('Channel source has no playable content');
        }
      case ManualSource():
        if (requirePlayableManual &&
            resolveContent(
              source,
              _playableMedia,
              _playablePlaylists,
            ).isEmpty) {
          throw const FormatException('Channel source has no playable content');
        }
      case MixedSource(:final sources):
        for (final child in sources) {
          _validateResolvedSource(
            child,
            requirePlayableManual: requirePlayableManual,
            validatedSources: validatedSources,
          );
        }
    }
    validatedSources?.add(sourceKey);
  }

  Future<ScheduleIndex> loadScheduleFor(Channel channel) {
    if (_disposed) {
      return Future.error(StateError('Schedule worker is disposed'));
    }
    _ensurePlayableInventory();
    if (!identical(_scheduleWorker?.media, _playableMedia) ||
        !identical(_scheduleWorker?.playlists, _playablePlaylists)) {
      _retireScheduleWorker();
    }
    final worker = _scheduleWorker ??= _scheduleWorkerFactory(
      _playableMedia,
      _playablePlaylists,
    );
    return worker.build(channel);
  }

  Channel _channelForSave(
    Channel incoming,
    Channel? current, {
    required bool verifiedNewTiming,
  }) {
    final match = current?.compareProgramming(
      source: incoming.source,
      mode: incoming.playbackMode,
      blockSize: incoming.blockSize,
      includeSpecials: incoming.includeSpecials,
    );
    final retained = match == ChannelProgrammingMatch.schedule ? current : null;
    final inventory = playableInventory;
    final libraryIds = channelSourceLibraryIds(incoming.source);
    final playlistItems = <String, Iterable<ChannelItem>>{};
    final scannedById = {for (final item in inventory.media) item.id: item};
    final resolvedItems = <String, ChannelItem>{};
    var hasPlaylist = false;
    var playlistProvenanceIncomplete = false;
    void collectLibraries(ContentSource source) {
      switch (source) {
        case LibrarySource():
          break;
        case ManualSource(:final items):
          for (final item in items) {
            if (inventory.byId[item.id] case final media?) {
              if (media.libraryId case final id?) libraryIds.add(id);
              resolvedItems.putIfAbsent(item.id, () => channelItemFor(media));
            }
          }
        case PlaylistSource(:final playlistId):
          hasPlaylist = true;
          final items = inventory.playlists
              .where((playlist) => playlist.id == playlistId)
              .expand((playlist) => playlist.items)
              .where((item) => item.isPlayable);
          playlistItems[playlistId] = items.map(channelItemFor);
          final membership = playlistLibraryMembership(items, scannedById);
          playlistProvenanceIncomplete |=
              membership.incomplete || items.isEmpty;
          libraryIds.addAll(membership.ids);
        case MixedSource(:final sources):
          sources.forEach(collectLibraries);
      }
    }

    collectLibraries(incoming.source);
    final currentTitles = {
      for (final library in libraries)
        if (libraryIds.contains(library.id)) library.id: library.title,
    };
    final sourceLibraries = hasPlaylist
        ? playlistSourceLibraries(
            currentIds: libraryIds,
            currentTitles: currentTitles,
            savedTitles: match == ChannelProgrammingMatch.differentSource
                ? const {}
                : current?.sourceLibraries ?? const {},
          )
        : {...?retained?.sourceLibraries, ...currentTitles};
    final saved = Channel(
      id: incoming.id,
      number: incoming.number,
      name: incoming.name,
      source: incoming.source,
      playbackMode: incoming.playbackMode,
      anchor: retained?.anchor ?? incoming.anchor,
      shuffleSeed: retained?.shuffleSeed ?? incoming.shuffleSeed,
      blockSize: incoming.blockSize,
      builderKey: incoming.builderKey,
      includeSpecials: incoming.includeSpecials,
      scheduleVersion: retained?.scheduleVersion ?? incoming.scheduleVersion,
      scheduleTransition: retained?.scheduleTransition,
      favorite: current?.favorite ?? false,
      kind: switch (channelKindFor(
        incoming.source,
        playlists: playlistItems,
        resolvedItems: resolvedItems,
      )) {
        ChannelKind.unknown when retained != null => retained.kind,
        final kind => kind,
      },
      sourceLibraries: sourceLibraries,
      sourceLibrariesIncomplete:
          hasPlaylist &&
          (playlistProvenanceIncomplete ||
              !libraryIds.every(sourceLibraries.containsKey)),
    );
    if (current != null || saved.builderKey != null || verifiedNewTiming) {
      return saved;
    }
    return saved.copyWith(
      anchor: staggeredChannelAnchor(
        channel: saved,
        content: resolveContent(
          incoming.source,
          inventory.media,
          inventory.playlists,
        ),
        createdAt: _scheduleClock(),
      ),
    );
  }

  List<Channel> _migratedLegacyChannels([_ScanCommitCandidate? candidate]) {
    if (!channels.any((channel) => channel.scheduleVersion == 1)) {
      return channels;
    }
    final now = _scheduleClock().toUtc();
    final resolved = candidate == null
        ? playableInventory
        : _buildPlayableInventory(candidate.media, candidate.playlists);
    return List.unmodifiable([
      for (final channel in channels)
        if (channel.scheduleVersion != 1)
          channel
        else
          _tryMigrateLegacySchedule(
            channel,
            now,
            resolved.media,
            resolved.playlists,
          ),
    ]);
  }

  Channel _tryMigrateLegacySchedule(
    Channel channel,
    DateTime now,
    List<PlexMediaItem> media,
    List<PlexPlaylist> playlists,
  ) {
    try {
      final content = resolveContent(channel.source, media, playlists);
      return migrateLegacySchedule(channel, content, now);
    } on ScheduleBuildException {
      return channel;
    } on FormatException {
      return channel;
    }
  }

  Future<void> _migrateLegacySchedules(int operation) async {
    final scope = _mutationScope;
    await _queueStateOperation(operation, () async {
      final old = channels;
      final migrated = _migratedLegacyChannels();
      if (Iterable<int>.generate(old.length)
          .every((index) => identical(old[index], migrated[index]))) {
        return;
      }
      final lineup = ScopedLineup(
        libraryIds: selectedLibraryIds,
        channels: migrated,
        channelOrder: channelOrder,
        currentChannelId: currentChannelId,
      );
      await _commitLineup(lineup);
      if (_isCurrentMutationScope(scope)) {
        _publishLineup(lineup);
        _recordChannelChanges(old);
      }
    });
  }

  LineupPlaybackRequest playbackFor(String itemId) {
    final endpoint = connection?.uri;
    final token = _pmsToken;
    final serverId = server?.id;
    final item = _playbackItem(itemId);
    if (endpoint == null || token == null || serverId == null || item == null) {
      throw const PlexException(
        'playback-unavailable',
        'This program is not available from the current Plex session.',
      );
    }
    return _playbackRequest(
      item,
      endpoint,
      token,
      serverId,
      _authorizationScope,
    );
  }

  PlexMediaItem? _playbackItem(String itemId) {
    _ensurePlayableInventory();
    return _playableById[itemId];
  }

  ({
    List<PlexMediaItem> media,
    List<PlexPlaylist> playlists,
    Map<String, PlexMediaItem> byId,
  })
  _buildPlayableInventory(
    List<PlexMediaItem> media,
    List<PlexPlaylist> playlists,
  ) {
    final endpoint = connection?.uri;
    if (endpoint == null) {
      return (media: const [], playlists: const [], byId: const {});
    }
    bool eligible(PlexMediaItem item) {
      if (!item.isPlayable) return false;
      try {
        plex.playbackDescriptor(server: endpoint, item: item);
        return true;
      } on PlexException {
        return false;
      }
    }

    final nextMedia = List<PlexMediaItem>.unmodifiable(media.where(eligible));
    final nextPlaylists = List<PlexPlaylist>.unmodifiable([
      for (final playlist in playlists)
        PlexPlaylist(
          id: playlist.id,
          title: playlist.title,
          items: List.unmodifiable(playlist.items.where(eligible)),
        ),
    ]);
    final nextById = playableMediaById(nextMedia, nextPlaylists);
    return (media: nextMedia, playlists: nextPlaylists, byId: nextById);
  }

  void _retireScheduleWorker() {
    _scheduleWorker?.dispose();
    _scheduleWorker = null;
  }

  void _clearInventory() {
    _retireScheduleWorker();
    _availableMedia = const [];
    _availablePlaylists = const [];
    _ensurePlayableInventory();
  }

  void _ensurePlayableInventory() {
    final endpoint = connection?.uri;
    if (_playableEndpoint == endpoint &&
        identical(_playableSourceMedia, availableMedia) &&
        identical(_playableSourcePlaylists, availablePlaylists)) {
      return;
    }
    final inventory = _buildPlayableInventory(
      availableMedia,
      availablePlaylists,
    );
    _playableMedia = inventory.media;
    _playablePlaylists = inventory.playlists;
    _playableById = inventory.byId;
    _playableSourceMedia = availableMedia;
    _playableSourcePlaylists = availablePlaylists;
    _playableEndpoint = endpoint;
  }

  LineupPlaybackRequest _playbackRequest(
    PlexMediaItem item,
    Uri endpoint,
    String token,
    String serverId,
    int operation,
  ) {
    final descriptor = plex.playbackDescriptor(server: endpoint, item: item);
    diagnostics.add(DiagnosticEvent.plexPlaybackSelected, {
      'container': item.container,
      'videoCodec': item.videoCodec,
      'audioCodec': item.audioCodec,
      'dynamicRange': item.dynamicRange.name,
    });
    final selectedConnection = connection!;
    return LineupPlaybackRequest.parts(
      [
        for (final part in descriptor)
          LineupPlaybackPart(uri: part.uri, duration: part.duration),
      ],
      plexToken: token,
      openPart:
          (
            partIndex,
            position,
            cancellation, {
            required desktop,
            required mediaCapabilities,
            required mode,
            required restarts,
          }) => _openPlaybackPart(
            item: item,
            partIndex: partIndex,
            position: position ?? Duration.zero,
            initialConnection: selectedConnection,
            serverId: serverId,
            scope: operation,
            desktop: desktop,
            mediaCapabilities: mediaCapabilities,
            cancellation: cancellation,
            mode: mode,
            restarts: restarts,
          ),
      authorizationRecovery: () async {
        await _refreshPlaybackAccess(operation, serverId);
        if (!_isCurrentAuthorizationScope(operation) ||
            server?.id != serverId) {
          throw const PlexException(
            'playback-unavailable',
            'This program is not available from the current Plex session.',
          );
        }
        final refreshedEndpoint = connection?.uri;
        final refreshedToken = _pmsToken;
        if (refreshedEndpoint == null || refreshedToken == null) {
          throw const PlexException(
            'authorization-unavailable',
            'Plex server authorization is unavailable.',
          );
        }
        return _playbackRequest(
          item,
          refreshedEndpoint,
          refreshedToken,
          serverId,
          operation,
        );
      },
    );
  }

  // TD-1's approved interim ceiling is Original for both Home and Remote.
  static const _playbackCeiling = 'original';

  Future<PartLoad> _openPlaybackPart({
    required PlexMediaItem item,
    required int partIndex,
    required Duration position,
    required PlexConnection initialConnection,
    required String serverId,
    required int scope,
    required bool desktop,
    required Future<MediaCapabilities> Function() mediaCapabilities,
    required PlaybackCancellation cancellation,
    required PlexPartMode mode,
    required int restarts,
  }) async {
    bool current() =>
        !cancellation.isCancelled &&
        _isCurrentAuthorizationScope(scope) &&
        server?.id == serverId &&
        _logoutFuture == null;
    void checkCurrent() {
      if (!current()) throw const LineupScopeSuperseded();
    }

    checkCurrent();
    final capabilities = desktop
        ? MediaCapabilities.desktop
        : await mediaCapabilities();
    checkCurrent();
    final profile = buildProfile(capabilities, desktop: desktop);
    var route = connection ?? initialConnection;
    Future<T> authorize<T>(Future<T> Function(String, PlexConnection) action) =>
        _withPmsAuthorization(
          _epoch,
          serverId,
          (token, refreshed) {
            checkCurrent();
            route = refreshed ?? route;
            return action(token, route);
          },
          connectionOverride: route,
          playbackScope: scope,
          isCurrent: current,
        );

    final part = item.parts[partIndex];
    var streams = part.streams;
    var container = item.container;
    Future<void> fillStreams() async {
      if (streams.isNotEmpty) return;
      try {
        final details =
            _playbackDetails[item.id] ??
            await authorize<PlexMediaItem>(
              (token, route) => plex.itemPlaybackDetails(
                route.uri,
                token,
                item.id,
                cancelled: cancellation.cancelled,
              ),
            );
        checkCurrent();
        _playbackDetails[item.id] = details;
        final matchingPart = details.parts
            .where(
              (candidate) => part.id != null
                  ? candidate.id == part.id
                  : candidate.path == part.path,
            )
            .firstOrNull;
        if (matchingPart != null) {
          streams = matchingPart.streams;
          container = details.container ?? container;
        }
      } on PlexException catch (error) {
        checkCurrent();
        if (error.isAuthorizationFailure) rethrow;
        // The decision and Direct Play paths still work without detail.
      }
    }

    if (!desktop && capabilities.known && streams.isEmpty) {
      await fillStreams();
      checkCurrent();
    }
    final video = streams.where((stream) => stream.streamType == 1).firstOrNull;
    final audio = streams.where((stream) => stream.streamType == 2);
    final selectedAudio =
        audio.where((stream) => stream.selected).firstOrNull ??
        audio.where((stream) => stream.isDefault).firstOrNull ??
        audio.firstOrNull;
    PlexMediaStream? selectedSubtitle() => streams
        .where((stream) => stream.streamType == 3 && stream.selected)
        .firstOrNull;
    final eligible = profile.eligible(
      PlexMediaFacts(
        container: container?.toLowerCase(),
        videoCodec: video?.codec,
        videoProfile: video?.profile,
        bitDepth: video?.bitDepth,
        width: video?.width,
        height: video?.height,
        maxLevel: video?.level?.toString(),
        dolbyVisionProfile: video?.doviProfile,
        audioCodec: selectedAudio?.codec,
      ),
    );
    final forceSession = mode != PlexPartMode.automatic;
    final local = plexConnectionKind(route) == PlexConnectionKind.directLocal;
    final reason = switch (mode) {
      PlexPartMode.reactiveFallback => 'decodeFailure',
      PlexPartMode.restartSession => 'sessionRestart',
      PlexPartMode.automatic =>
        local
            ? eligible
                  ? 'eligible'
                  : 'capability'
            : 'remote',
    };

    DirectPartLoad direct() {
      final token = _pmsToken;
      if (token == null) {
        throw const PlexException(
          'authorization-unavailable',
          'Plex server authorization is unavailable.',
        );
      }
      final parts = plex.playbackDescriptor(server: route.uri, item: item);
      return DirectPartLoad(parts[partIndex].uri, token);
    }

    void record(
      PlexPlaybackMethod method, {
      PlexDecision? decision,
      String? fallbackReason,
    }) {
      final subtitle = selectedSubtitle();
      final output = decision?.streams
          .where((stream) => stream.streamType == 1)
          .firstOrNull;
      diagnostics.add(DiagnosticEvent.plexPlaybackDecision, {
        'method': method.name,
        'reason': fallbackReason ?? reason,
        'ceiling': _playbackCeiling,
        'connectionClass': plexConnectionKind(route).name,
        'sessionRestarts': restarts,
        if (mode == PlexPartMode.reactiveFallback) 'fallback': 'reactive',
        'generalDecisionCode': decision?.generalDecisionCode,
        'directPlayDecisionCode': decision?.directPlayDecisionCode,
        'transcodeDecisionCode': decision?.transcodeDecisionCode,
        'generalDecisionText': decision?.generalDecisionText,
        'directPlayDecisionText': decision?.directPlayDecisionText,
        'transcodeDecisionText': decision?.transcodeDecisionText,
        'outputVideoCodec': output?.codec,
        if (output?.width != null && output?.height != null)
          'outputResolution': '${output!.width}x${output.height}',
        'targetBitrateKbps': output?.bitrate,
        'hdrOutput': output?.colorTrc,
        if (subtitle != null && method != PlexPlaybackMethod.directPlay)
          'sessionSubtitles':
              const {'pgs', 'vobsub', 'dvbsub'}.contains(subtitle.codec)
              ? 'imageBurnRequested'
              : 'textBurnRequested',
      });
    }

    if (!capabilities.known) {
      record(
        PlexPlaybackMethod.directPlay,
        fallbackReason: 'capabilitiesUnknown',
      );
      return direct();
    }
    if (!forceSession && local && eligible) {
      record(PlexPlaybackMethod.directPlay);
      return direct();
    }

    if (desktop && forceSession) await fillStreams();
    var id = _newPlexSessionId();
    PlexSessionRequest request({required bool session}) => PlexSessionRequest(
      ratingKey: item.id,
      sessionId: id,
      profile: profile,
      partIndex: partIndex,
      offset: position,
      location: plexConnectionKind(route) == PlexConnectionKind.directLocal
          ? PlexTranscodeLocation.lan
          : PlexTranscodeLocation.wan,
      subtitles: !session || selectedSubtitle() == null
          ? PlexSessionSubtitles.none
          : PlexSessionSubtitles.burn,
    );

    final PlexDecision decision;
    try {
      decision = await authorize(
        (token, route) => plex.transcodeDecision(
          route.uri,
          request(session: forceSession),
          token,
          directPlay: !forceSession,
          cancelled: cancellation.cancelled,
        ),
      );
    } on PlexException catch (error) {
      checkCurrent();
      if (error.isAuthorizationFailure) rethrow;
      record(
        PlexPlaybackMethod.directPlay,
        fallbackReason: 'decisionUnavailable',
      );
      return direct();
    }
    checkCurrent();
    final directPlay = decision.directPlayDecisionCode == 1000;
    final sessionAccepted = decision.generalDecisionCode == 1001 && !directPlay;
    final target = profile.transcodeTarget;
    final targetSupported =
        target != null &&
        !decision.streams.any(
          (stream) =>
              stream.streamType == 1 &&
              stream.codec != null &&
              !target.videoCodecs.contains(stream.codec!.toLowerCase()),
        );
    if (desktop && !forceSession && sessionAccepted && targetSupported) {
      await fillStreams();
    }
    record(decision.method, decision: decision);
    if (!forceSession && directPlay) return direct();
    if (!sessionAccepted) {
      throw _sessionDecisionError(decision.generalDecisionCode);
    }
    if (!targetSupported) {
      throw const PlexException(
        'session-unsupported',
        "This server can’t convert this program for this device.",
      );
    }

    try {
      // Only PMS session admission waits for retirement. Cleanup continues
      // after the admission deadline, including an abandoned HTTP start.
      await _livePlexSession?.admission;
      checkCurrent();
      return await authorize((token, route) async {
        checkCurrent();
        final session = _ControllerPlexSession(
          plex: plex,
          endpoint: route.uri,
          token: token,
          profile: profile,
          id: id,
          diagnostics: diagnostics,
          reopen: (position, cancellation, {required restarts}) =>
              _openPlaybackPart(
                item: item,
                partIndex: partIndex,
                position: position,
                initialConnection: initialConnection,
                serverId: serverId,
                scope: scope,
                desktop: desktop,
                mediaCapabilities: mediaCapabilities,
                cancellation: cancellation,
                mode: PlexPartMode.restartSession,
                restarts: restarts,
              ),
        );
        _livePlexSession = session;
        _issuedPlexSessions.add(session);
        unawaited(
          cancellation.cancelled.then((_) => session.limitAdmissionWait()),
        );
        try {
          // Leave this request running to a bounded response if retired. PMS
          // may have allocated the issued ID before returning the master.
          final started = await plex.startTranscodeSession(
            route.uri,
            request(session: true),
            token,
          );
          checkCurrent();
          final offset = Duration(seconds: position.inSeconds);
          final playlist = desktop
              ? NativeSessionPlaylist(
                  text: await plex.fetchTranscodePlaylist(
                    route.uri,
                    started,
                    token,
                    profile: profile,
                    cancelled: cancellation.cancelled,
                  ),
                  offsetMicroseconds: offset.inMicroseconds,
                )
              : null;
          checkCurrent();
          session.keepAlive();
          return SessionPartLoad(
            uri: started.variant,
            method: decision.method,
            handle: session,
            offset: offset,
            playlist: playlist,
          );
        } catch (_) {
          final stopping = session.stop();
          if (current()) {
            await session.admission;
          } else {
            unawaited(stopping);
          }
          id = _newPlexSessionId();
          rethrow;
        } finally {
          unawaited(
            session.stopped.then((_) {
              _issuedPlexSessions.remove(session);
              if (identical(_livePlexSession, session)) _livePlexSession = null;
            }),
          );
        }
      });
    } on PlexException catch (error) {
      if (const {
        'server-unreachable',
        'access-denied',
        'resource-not-found',
      }.contains(error.code)) {
        throw _sessionDecisionError(null);
      }
      rethrow;
    }
  }

  static final _sessionRandom = Random.secure();

  static String _newPlexSessionId() {
    final bytes = List.generate(16, (_) => _sessionRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static PlexException _sessionDecisionError(int? code) => switch (code) {
    2000 || 2003 => const PlexException(
      'session-unsupported',
      "This server can’t convert this program for this device.",
    ),
    2001 => const PlexException(
      'session-bandwidth',
      'Not enough bandwidth to stream at this quality.',
    ),
    2002 => const PlexException(
      'session-capacity',
      "The Plex server’s stream limit has been reached.",
    ),
    _ => const PlexException(
      'session-unavailable',
      "The Plex server can’t convert this program right now.",
    ),
  };

  Future<List<PlexCastMember>?> castForItem(
    String itemId, {
    Future<void>? cancelled,
  }) async {
    final serverId = server?.id;
    final selectedConnection = connection;
    if (serverId == null || selectedConnection == null || itemId.isEmpty) {
      return null;
    }
    final scope = _authorizationScope;
    final abort = Completer<void>();
    var finished = false;
    if (cancelled != null) {
      unawaited(
        cancelled.then((_) {
          if (!finished && !abort.isCompleted) abort.complete();
        }),
      );
    }
    bool current() =>
        !abort.isCompleted &&
        _isCurrentAuthorizationScope(scope) &&
        server?.id == serverId &&
        _logoutFuture == null;
    try {
      final request = _withPmsAuthorization(_epoch, serverId, (
        token,
        refreshedConnection,
      ) {
        if (!current()) {
          throw const PlexException(
            'authorization-unavailable',
            'Cast session ended.',
          );
        }
        return plex.itemCast(
          (refreshedConnection ?? selectedConnection).uri,
          token,
          itemId,
          cancelled: abort.future,
        );
      });
      // A shared refresh may serve other callers. Release this caller promptly
      // on retirement, and let current() prevent its retry after refresh.
      final cast = await Future.any<List<PlexCastMember>?>([
        request,
        abort.future.then((_) => null),
      ]);
      return current() ? cast : null;
    } catch (_) {
      if (!current()) return null;
      rethrow;
    } finally {
      finished = true;
    }
  }

  /// Program artwork transcoded by the selected server to cover [width] x
  /// [height] physical pixels. Unsized program artwork and cast portraits use
  /// [artworkForPath].
  Future<Uint8List?> programArtworkForPath(
    Uri path, {
    required int width,
    required int height,
  }) async {
    final serverId = server?.id;
    if (serverId == null || connection == null || path.toString().isEmpty) {
      return null;
    }
    return _withPmsAuthorization(
      _epoch,
      serverId,
      (token, refreshedConnection) => plex.artwork(
        (refreshedConnection ?? connection!).uri,
        token,
        path,
        width: width,
        height: height,
      ),
    );
  }

  Future<Uint8List?> artworkForPath(Uri path, {int? width, int? height}) async {
    final serverId = server?.id;
    final selectedConnection = connection;
    if (serverId == null ||
        selectedConnection == null ||
        path.toString().isEmpty) {
      return null;
    }
    final portrait = width != null || height != null;
    if (!portrait) {
      return _withPmsAuthorization(
        _epoch,
        serverId,
        (token, refreshedConnection) =>
            plex.artwork((refreshedConnection ?? connection!).uri, token, path),
      );
    }
    final scope = _authorizationScope;
    bool current() =>
        _isCurrentAuthorizationScope(scope) &&
        server?.id == serverId &&
        _logoutFuture == null;
    try {
      final bytes = await _withPmsAuthorization(_epoch, serverId, (
        token,
        refreshedConnection,
      ) {
        if (!current()) {
          return Future<Uint8List>.error(
            const PlexException(
              'authorization-unavailable',
              'Artwork session ended.',
            ),
          );
        }
        final endpoint = (refreshedConnection ?? selectedConnection).uri;
        return plex.castPortraitArtwork(
          endpoint,
          token,
          path,
          width: width ?? 0,
          height: height ?? 0,
        );
      });
      return current() ? bytes : null;
    } catch (error) {
      if (!current()) return null;
      final source = canonicalPlexCastPortrait(path) == null
          ? 'invalid'
          : path.isAbsolute
          ? (path.scheme == 'https' ? 'https' : 'http')
          : 'pms';
      final failure = error is PlexException
          ? switch (error.code) {
              'auth-invalid' ||
              'access-denied' ||
              'authorization-unavailable' => 'authorization',
              'network-timeout' => 'timeout',
              'artwork-too-large' => 'size',
              'artwork-unavailable' => 'unavailable',
              _ => 'transport',
            }
          : 'transport';
      diagnostics.add(DiagnosticEvent.castPortraitUnavailable, {
        'code': 'portrait_$source',
        'failureCode': failure,
        'count': 1,
      });
      return null;
    }
  }

  Future<void> setCurrentChannel(String? id) async {
    final operation = _mutationScope;
    await _queueScopeOperation(operation, () async {
      if (id == currentChannelId ||
          (id != null && !channels.any((channel) => channel.id == id))) {
        return;
      }
      await _commitLineup(_lineup.withCurrentChannel(id));
      if (!_isCurrentMutationScope(operation)) {
        throw const LineupScopeSuperseded();
      }
      _publishCurrentChannel(id);
    });
  }

  Future<void> updateSettings(
    LineupSettings Function(LineupSettings committed) change,
  ) async {
    await _queueGlobalStateOperation(() async {
      final proposed = change(settings);
      await _commitSettings(proposed);
      if (_disposed) return;
      _publishSettingsCommit(proposed);
    });
  }

  void _publishSettingsCommit(LineupSettings proposed) {
    _settings = proposed;
    diagnostics.enabled = proposed.diagnosticsEnabled;
    notifyListeners();
  }

  void _publishCurrentChannel(String? id) {
    _publishLineup(_lineup.withCurrentChannel(id));
    notifyListeners();
  }

  void _recordChannelChanges(List<Channel> previous) {
    final previousById = {for (final channel in previous) channel.id: channel};
    final liveIds = channels.map((channel) => channel.id).toSet();
    _channelRevisions.removeWhere((id, _) => !liveIds.contains(id));
    for (final channel in channels) {
      final old = previousById[channel.id];
      if (!identical(old, channel) &&
          (old == null ||
              !canonicalChannelValueEquals(old.toJson(), channel.toJson()))) {
        _channelRevisions[channel.id] = ++_nextChannelRevision;
      }
    }
  }

  Future<bool> logout() {
    final active = _logoutFuture;
    if (active != null) return active;
    final next = Future<bool>.microtask(_performLogout)
        .whenComplete(_finishLogout);
    _logoutFuture = next;
    return next;
  }

  Future<bool> _performLogout() async {
    _retireAuthorizationScope();
    _mutationEligibility++;
    _invalidateOperation();
    final stateBeforeLogout = _stateOperations;
    final releaseStateOperations = Completer<void>();
    _stateOperations = stateBeforeLogout.then(
      (_) => releaseStateOperations.future,
    );
    _invalidatePmsRefresh();
    _clearServerTarget();
    _pinTimer?.cancel();
    _busyOperation = null;
    _busy = true;
    notifyListeners();
    try {
      // Earlier state work may own a profile credential transaction. Let it
      // commit or compensate before enqueueing the logout clear.
      await stateBeforeLogout;
      try {
        await _clearCredentials();
      } catch (exception) {
        if (_disposed) return false;
        _error = 'Lineup could not securely sign out. Check system credential storage and try again.';
        diagnostics.add(DiagnosticEvent.credentialCleanupFailed, {
          'code': exception is PlexException ? exception.code : 'unexpected',
        });
        return false;
      }
      if (_disposed) return false;
      _invalidateOperation();
      _mutationScope++;
      _account = null;
      _profile = null;
      _publishProfiles = const [];
      _publishServers = const [];
      _publishServer = null;
      _connection = null;
      _publishLibraries = const [];
      _clearInventory();
      _publishEmptyLineup();
      _channelSetupCanCancel = false;
      _profileSelectionCanCancel = false;
      _serverSelectionCanCancel = false;
      _accountToken = null;
      _profileToken = null;
      _serverAccess = const {};
      _pmsToken = null;
      _clearServerTarget();
      _invalidatePmsRefresh();
      _secureCancellationRequired = false;
      _resetSetupDiscovery();
      _contentGeneration++;
      _stage = SetupStage.welcome;
      _pinExpiredDuringPoll = false;
      _error = null;
      return true;
    } finally {
      releaseStateOperations.complete();
    }
  }

  void _finishLogout() {
    _logoutFuture = null;
    if (_disposed) return;
    _busy = false;
    notifyListeners();
  }

  void _publishEmptyLineup() => _publishLineup(ScopedLineup.empty);

  void _publishLineup(ScopedLineup lineup) => _lineup = lineup;

  PersistedState _persistedFromRuntime({
    ScopedLineup? lineup,
    LineupSettings? settings,
  }) {
    final base = _persisted
        .withProfile(profile?.id)
        .withSettings(settings ?? this.settings);
    final profileKey = profile?.id ?? account?.id;
    final serverId = server?.id;
    if (profileKey == null || serverId == null) return base;
    return base.withLineup(
      LineupScope(profileKey: profileKey, serverId: serverId),
      lineup ?? _lineup,
    );
  }

  Future<void> _commitLineup(ScopedLineup lineup) =>
      _commitPersistedState(_persistedFromRuntime(lineup: lineup));

  Future<void> _commitSettings(LineupSettings settings) =>
      _commitPersistedState(_persistedFromRuntime(settings: settings));

  Future<void> _commitPersistedState(PersistedState next) async {
    await _persistState(next);
    if (!_disposed) _persisted = next;
  }

  Future<void> _persistState(PersistedState state) async {
    try {
      await store.save(state);
    } catch (_) {
      diagnostics.add(DiagnosticEvent.stateSaveFailed, {
        'code': 'write-failed',
      });
      rethrow;
    }
  }

  Future<void> _queueStateOperation(
    int operation,
    Future<void> Function() body,
  ) {
    final queued = _stateOperations.then((_) async {
      if (!_isCurrent(operation)) return;
      _setupStateCommitInProgress = true;
      notifyListeners();
      try {
        await body();
      } finally {
        _setupStateCommitInProgress = false;
        notifyListeners();
      }
    });
    _stateOperations = queued.then<void>((_) {}, onError: (_, _) {});
    return queued;
  }

  Future<void> _queueScopeOperation(int scope, Future<void> Function() body) {
    final eligibility = _mutationEligibility;
    return _queueGlobalStateOperation(() async {
      if (!_isCurrentMutationScope(scope) ||
          eligibility != _mutationEligibility ||
          _logoutFuture != null) {
        throw const LineupScopeSuperseded();
      }
      await body();
    });
  }

  void _beginFixtureIdentityChange() {
    if (_disposed ||
        _busyOperation != null ||
        _scan._cancelled != null ||
        _setupStateCommitInProgress ||
        _logoutFuture != null ||
        (_pinTimer?.isActive ?? false)) {
      throw StateError(
        'Use real session commands while controller work is active',
      );
    }
    _invalidateOperation();
    _invalidatePmsRefresh();
    _clearServerTarget();
    _scan.reset();
  }

  void _retireScope() {
    _mutationScope++;
    _mutationEligibility++;
    _playbackDetails.clear();
    _retireAuthorizationScope();
  }

  /// Retires playback-only refresh work without signing out or changing the
  /// selected session. Existing requests cannot recover over a background stop.
  void cancelPlaybackAuthorization() {
    _retireAuthorizationScope();
    if (_serverProbeFailure == null) return;
    _serverProbeFailure = null;
    notifyListeners();
  }

  void _retireAuthorizationScope() {
    _authorizationScope++;
    _playbackRefresh = null;
    _playbackRefreshScope = null;
  }

  bool _isCurrentMutationScope(int scope) =>
      !_disposed && scope == _mutationScope;

  bool _isCurrentAuthorizationScope(int scope) =>
      !_disposed && scope == _authorizationScope;

  Future<void> _queueGlobalStateOperation(Future<void> Function() body) {
    final queued = _stateOperations.then((_) async {
      if (_disposed) throw StateError('Controller was disposed');
      await body();
    });
    _stateOperations = queued.then<void>((_) {}, onError: (_, _) {});
    return queued;
  }

  Future<void> _clearCredentials() {
    final next = _credentialOperations.then((_) async {
      await credentials.clear();
      _unrestoredProfileCredentials.clear();
    });
    _credentialOperations = next.catchError((_) {});
    return next;
  }

  void _clearProfileRuntime() {
    _clearServerRuntime();
    _publishServers = const [];
    _serverAccess = const {};
    _serverSelectionCanCancel = false;
    _profile = null;
    _profileToken = null;
  }

  void _clearServerRuntime() {
    _retireScope();
    _publishServer = null;
    _connection = null;
    _pmsToken = null;
    _clearServerTarget();
    _invalidatePmsRefresh();
    _publishLibraries = const [];
    _publishEmptyLineup();
    _clearInventory();
    _resetSetupDiscovery();
    _contentGeneration++;
  }

  void _resetSetupDiscovery() {
    _restoringSavedLineup = false;
    _profilePickerOrigin = null;
    _serverPickerOrigin = null;
    _firstLibrariesEntry = null;
    _firstLibrariesBackError = null;
    _scan.reset();
  }

  Future<T> _withPmsAuthorization<T>(
    int operation,
    String serverId,
    Future<T> Function(String token, PlexConnection? connection) request, {
    PlexConnection? connectionOverride,
    Future<PlexConnection> Function(PlexServer, String)? recoveryProbe,
    int? playbackScope,
    bool Function()? isCurrent,
  }) async {
    PlexScanBudget.current?.check();
    final access = _serverAccess[serverId];
    if (access == null || access.token.isEmpty) {
      throw const PlexException(
        'authorization-unavailable',
        'Plex server authorization is unavailable.',
      );
    }
    PlexServerAccess retryAccess;
    PlexConnection retryConnection;
    try {
      return await request(access.token, connectionOverride);
    } on PlexException catch (exception) {
      PlexScanBudget.current?.check();
      if (!_isPmsAuthorizationError(exception) || isCurrent?.call() == false) {
        rethrow;
      }
      final currentAccess = _serverAccess[serverId];
      final currentConnection = server?.id == serverId ? connection : null;
      if (!identical(currentAccess, access) &&
          currentAccess != null &&
          currentConnection != null) {
        retryAccess = currentAccess;
        retryConnection = currentConnection;
      } else {
        retryConnection = playbackScope != null
            ? await _refreshPlaybackAccess(playbackScope, serverId)
            : recoveryProbe == null
            ? await _refreshPmsAccess(operation, serverId)
            : await _performPmsRefresh(
                operation,
                serverId,
                probe: recoveryProbe,
              );
        final refreshed = _serverAccess[serverId];
        if (refreshed == null) {
          throw const PlexException(
            'authorization-unavailable',
            'Plex server authorization is unavailable.',
          );
        }
        retryAccess = refreshed;
      }
      if (!(isCurrent?.call() ?? _isCurrentPmsTarget(operation, serverId))) {
        throw const PlexException(
          'authorization-unavailable',
          'Plex server authorization is unavailable.',
        );
      }
    }
    PlexScanBudget.current?.check();
    return request(retryAccess.token, retryConnection);
  }

  void _invalidatePmsRefresh() {
    _pmsRefresh = null;
    _pmsRefreshOperation = null;
    _pmsRefreshServerId = null;
    _pmsRefreshBudget = null;
  }

  Future<PlexConnection> _refreshPlaybackAccess(int scope, String serverId) {
    bool current() =>
        _isCurrentAuthorizationScope(scope) &&
        server?.id == serverId &&
        _logoutFuture == null;
    if (!current()) {
      throw const PlexException(
        'authorization-unavailable',
        'Plex server authorization is unavailable.',
      );
    }
    final active = _playbackRefresh;
    if (active != null && _playbackRefreshScope == scope) return active;
    final refresh = _performPmsRefresh(
      _epoch,
      serverId,
      isCurrent: current,
      forPlayback: true,
    );
    _playbackRefresh = refresh;
    _playbackRefreshScope = scope;
    return refresh.whenComplete(() {
      if (identical(_playbackRefresh, refresh)) {
        _playbackRefresh = null;
        _playbackRefreshScope = null;
      }
    });
  }

  Future<PlexConnection> _refreshPmsAccess(int operation, String serverId) {
    final active = _pmsRefresh;
    if (active != null &&
        _pmsRefreshOperation == operation &&
        _pmsRefreshServerId == serverId &&
        identical(_pmsRefreshBudget, PlexScanBudget.current)) {
      return active;
    }
    final refresh = _performPmsRefresh(operation, serverId);
    _pmsRefresh = refresh;
    _pmsRefreshOperation = operation;
    _pmsRefreshServerId = serverId;
    // A scan cannot borrow uncharged recovery from artwork/cast work, and
    // unrelated callers must not inherit a scan's deadline or fatal failure.
    _pmsRefreshBudget = PlexScanBudget.current;
    return refresh.whenComplete(() {
      if (identical(_pmsRefresh, refresh)) {
        _invalidatePmsRefresh();
      }
    });
  }

  Future<PlexConnection> _performPmsRefresh(
    int operation,
    String serverId, {
    bool Function()? isCurrent,
    bool forPlayback = false,
    Future<PlexConnection> Function(PlexServer, String)? probe,
  }) async {
    final profileToken = _profileToken ?? _accountToken;
    if (profileToken == null) {
      throw const PlexException('auth-required', 'Link Plex first.');
    }
    final discovered = await plex.discoverServers(profileToken);
    final refreshed = discovered
        .where((access) => access.server.id == serverId)
        .firstOrNull;
    if (refreshed == null) {
      throw const PlexException(
        'authorization-unavailable',
        'Plex server authorization is unavailable.',
      );
    }
    if (!(isCurrent?.call() ?? _isCurrentPmsTarget(operation, serverId)) ||
        (_profileToken ?? _accountToken) != profileToken) {
      throw const PlexException(
        'authorization-unavailable',
        'Plex server authorization is unavailable.',
      );
    }
    final selectedConnection = await (probe ?? plex.selectConnection)(
      refreshed.server,
      refreshed.token,
    );
    if (!(isCurrent?.call() ?? _isCurrentPmsTarget(operation, serverId)) ||
        (_profileToken ?? _accountToken) != profileToken) {
      throw const PlexException(
        'authorization-unavailable',
        'Plex server authorization is unavailable.',
      );
    }
    PlexScanBudget.current?.check();
    _serverAccess = {for (final access in discovered) access.server.id: access};
    _publishServers = List.unmodifiable(
      discovered.map((access) => access.server),
    );
    if (forPlayback || _serverTargetId != serverId) {
      _pmsToken = refreshed.token;
      _connection = selectedConnection;
    }
    return selectedConnection;
  }

  Future<bool> _run(
    Future<void> Function() body, {
    required int operation,
    required SetupStage fallbackStage,
    SetupStage? scanLimitFallbackStage,
    bool clearError = true,
  }) async {
    if (!_isCurrent(operation)) return false;
    _busyOperation = operation;
    _busy = true;
    if (clearError) _error = null;
    notifyListeners();
    try {
      await body();
      return _isCurrent(operation);
    } catch (exception) {
      if (!_isCurrent(operation)) {
        if (exception is _ProfileCredentialCompensationFailed) {
          notifyListeners();
        }
        return false;
      }
      if (exception is _ServerProbeFailure) {
        if (_isCurrentPmsTarget(exception._operation, exception.serverId) &&
            _isCurrentAuthorizationScope(exception._scope)) {
          _serverProbeFailure = exception;
        } else {
          _error = 'Lineup could not complete that request.';
        }
      } else {
        _error = exception is PlexException
            ? exception.message
            : 'Lineup could not complete that request.';
      }
      _restoringSavedLineup = false;
      _stage = exception is PlexScanLimitException
          ? scanLimitFallbackStage ?? fallbackStage
          : fallbackStage;
      diagnostics.add(DiagnosticEvent.operationFailed, {
        'code': exception is PlexException ? exception.code : 'unexpected',
        if (exception is PlexScanLimitException) 'limit': exception.limit,
      });
      return false;
    } finally {
      if (!_disposed && _busyOperation == operation) {
        _busyOperation = null;
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _runSelection(
    Future<void> Function() body, {
    required int operation,
    required SetupStage fallbackStage,
    SetupStage? scanLimitFallbackStage,
  }) async {
    final preparation = Completer<void>();
    _selectionPreparation = preparation;
    try {
      await _run(
        () => Future.any<void>([
          preparation.future,
          if (_isCurrent(operation)) body(),
        ]),
        operation: operation,
        fallbackStage: fallbackStage,
        scanLimitFallbackStage: scanLimitFallbackStage,
      );
    } finally {
      if (identical(_selectionPreparation, preparation)) {
        _selectionPreparation = null;
      }
    }
  }

  int _invalidateOperation() {
    final operation = ++_epoch;
    _serverProbeFailure = null;
    _firstLibrariesBackError = null;
    _selectionPreparation?.complete();
    _selectionPreparation = null;
    _restoringSavedLineup = false;
    _scan.cancelIo();
    return operation;
  }

  bool _isCurrent(int operation) => !_disposed && operation == _epoch;

  bool _isCurrentPmsTarget(int operation, String serverId) =>
      _isCurrent(operation) &&
      (_serverTargetId == null
          ? server?.id == serverId
          : _serverTargetId == serverId);

  static bool _isPmsAuthorizationError(PlexException exception) =>
      exception.isAuthorizationFailure;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _invalidateOperation();
    _pinTimer?.cancel();
    _busyOperation = null;
    _busy = false;
    _retireScheduleWorker();
    _serverAccess = const {};
    _pmsToken = null;
    _clearServerTarget();
    _invalidatePmsRefresh();
    final pin = activePin;
    if (_issuedPlexSessions.isNotEmpty) {
      unawaited(
        Future.wait(_issuedPlexSessions.map((session) => session.stopped))
            .then((_) async {
              if (pin != null) await plex.cancelPin(pin).onError((_, _) {});
              plex.close();
            }),
      );
    } else if (pin == null) {
      plex.close();
    } else {
      unawaited(
        plex.cancelPin(pin).onError((_, _) {}).whenComplete(plex.close),
      );
    }
    if (_ownsDiagnostics) diagnostics.dispose();
    super.dispose();
  }
}

final class _ProfileCredentialCompensationFailed implements Exception {
  const _ProfileCredentialCompensationFailed();
}

final class _ControllerPlexSession implements PlexSessionHandle {
  _ControllerPlexSession({
    required this.plex,
    required this.endpoint,
    required this.token,
    required this.profile,
    required this.id,
    required this.diagnostics,
    required this.reopen,
  });

  final PlexClient plex;
  final Uri endpoint;
  final String token;
  final PlexProfile profile;
  final String id;
  final Diagnostics diagnostics;
  final Future<PartLoad> Function(
    Duration position,
    PlaybackCancellation cancellation, {
    required int restarts,
  })
  reopen;
  final _stopped = Completer<void>();
  final _admission = Completer<void>();
  Timer? _admissionDeadline;
  Timer? _heartbeat;
  bool _stopping = false;
  Future<void> get stopped => _stopped.future;
  Future<void> get admission => _admission.future;

  void limitAdmissionWait() {
    if (_admission.isCompleted) return;
    _admissionDeadline ??= Timer(const Duration(seconds: 2), _releaseAdmission);
  }

  void _releaseAdmission() {
    _admissionDeadline?.cancel();
    if (!_admission.isCompleted) _admission.complete();
  }

  @override
  Future<PartLoad> restartAt(
    Duration position,
    PlaybackCancellation cancellation, {
    required int restarts,
  }) => reopen(position, cancellation, restarts: restarts);

  void keepAlive() {
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) async {
      try {
        await plex.pingTranscodeSession(endpoint, id, token, profile: profile);
      } on PlexException catch (error) {
        if (!_stopping) {
          diagnostics.add(DiagnosticEvent.playbackRequestFailed, {
            'operation': 'session_ping',
            'code': error.code,
          });
        }
      }
    });
  }

  @override
  Future<void> stop({Future<void>? nativeStop}) {
    if (_stopping) return stopped;
    _stopping = true;
    limitAdmissionWait();
    _heartbeat?.cancel();
    unawaited(() async {
      try {
        await nativeStop;
      } catch (_) {
        // The native deadline does not revoke PMS cleanup authority.
      }
      try {
        await plex.stopTranscodeSession(
          endpoint,
          id,
          token,
          profile: profile,
          budget: plex.requestTimeout,
          onFailure: (code) => diagnostics.add(
            DiagnosticEvent.playbackRequestFailed,
            {'operation': 'session_stop', 'code': code},
          ),
        );
      } finally {
        _releaseAdmission();
        _stopped.complete();
      }
    }());
    return stopped;
  }
}
