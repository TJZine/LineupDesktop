import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

import '../app/lineup_controller.dart';
import '../channels/channel.dart';
import '../diagnostics/diagnostics.dart';
import '../guide/guide_controller.dart';
import '../plex/plex_models.dart';
import '../plex/plex_transcode.dart';
import 'native_player.dart';
import 'plex_part_load.dart';
import 'plex_session_clock.dart';
import 'display_matching.dart';
import 'subtitle_appearance_source.dart';

enum PlayerOverlay {
  none,
  osd,
  nowPlaying,
  programInfo,
  miniGuide,
  fullGuide,
  audioTracks,
  subtitleTracks,
  channelNumber,
  error,
}

enum HandheldPlaybackAction {
  pause('Pause'),
  resume('Resume'),
  play('Play'),
  retry('Retry');

  const HandheldPlaybackAction(this.label);
  final String label;
}

enum PlaybackFailureCause {
  serverUnreachable("Lineup can’t reach your Plex server."),
  serverTimeout('Your Plex server took too long to respond.'),
  authorization('Plex needs you to sign in again.'),
  unsupportedVideo("This video can’t play on this device."),
  unsupportedAudio("This video’s audio can’t play on this device."),
  prematureEnd('Playback ended before the program finished.'),
  sessionUnsupported('This server can’t convert this program for this device.'),
  sessionBandwidth('Not enough bandwidth to stream at this quality.'),
  sessionCapacity('The Plex server’s stream limit has been reached.'),
  sessionUnavailable('The Plex server can’t convert this program right now.'),
  sessionChildUnauthorized(
    'Lineup can’t stream converted video on this connection.',
  ),
  unknown('Playback could not start.');

  const PlaybackFailureCause(this.message);

  final String message;

  String messageFor({required bool hasStartedPlayback}) =>
      this == unknown && hasStartedPlayback
      ? 'Playback was interrupted.'
      : message;
}

bool _observedPlaybackStart(PlayerState state) => switch (state) {
  PlayerState.playing || PlayerState.paused => true,
  _ => false,
};

class PlayerCoordinator extends ChangeNotifier with WidgetsBindingObserver {
  static const _catchUpTolerance = Duration(seconds: 30);
  static const _prematureEndTolerance = Duration(seconds: 30);
  static const _nativeStopTimeout = Duration(seconds: 10);
  static const _trackConfirmationTimeout = Duration(seconds: 5);

  PlayerCoordinator({
    required this.player,
    required this.lineup,
    required this.guide,
    this.overlayTimeout,
    this.suspendInBackground = false,
    this.resumeOnInactive = false,
    this.controlsHandheldPresentation = false,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    subtitleAppearance = SubtitleAppearanceSource(lineup: lineup);
    _releaseSubtitleAppearance = subtitleAppearance.retain();
    _subtitleScale = subtitleAppearance.value.scale;
    subtitleAppearance.addListener(_subtitleAppearanceChanged);
    _indexChannels();
    _status = player.status;
    _hasStartedPlayback = _observedPlaybackStart(_status.state);
    _position = player.position;
    _duration = player.duration;
    _telemetry = player.telemetry;
    _tracks = player.tracks;
    _contentGeneration = lineup.contentGeneration;
    _osdAutoHideSeconds = lineup.settings.osdAutoHideSeconds;
    _displayMatching = DisplayMatching(
      player: player,
      clock: _clock,
      changed: notifyListeners,
      canResume: () => !sessionAlignmentHeld && !_outsidePaused,
    );
    _displaySubscription = player.displayReports.listen(
      _displayMatching.receive,
    );
    _fullscreen = player.fullscreen;
    _fullscreenSubscription = player.fullscreenChanges.listen(
      _observeFullscreen,
    );
    player.subtitleCues.addListener(_receiveSubtitleCues);
    _subscription = player.events.listen(_event);
    lineup.addListener(_lineupChanged);
    guide.addListener(_guideChanged);
    guide.focus.addListener(_guideFocusChanged);
    if (suspendInBackground) {
      WidgetsBinding.instance.addObserver(this);
      _backgroundPlayback?.addListener(_backgroundPlaybackChanged);
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.hidden ||
          lifecycle == AppLifecycleState.paused) {
        unawaited(setApplicationForeground(false));
      }
    }
    notifyListeners();
  }

  late final SubtitleAppearanceSource subtitleAppearance;
  late final VoidCallback _releaseSubtitleAppearance;
  late double _subtitleScale;

  void _subtitleAppearanceChanged() {
    final scale = subtitleAppearance.value.scale;
    if (_disposed || scale == _subtitleScale) return;
    _subtitleScale = scale;
    _sendSubtitlePresentation();
  }

  final _subtitleCues = ValueNotifier<SubtitleCues>(const SubtitleCues.empty());
  ValueListenable<SubtitleCues> get subtitleCues => _subtitleCues;
  ({double scale, double imageRaise, bool lineupDrawsStyled})?
  _sentPresentation;
  Object? _presentationOperation;
  bool _subtitleCuesSuppressed = false;
  int _subtitleSelectionGeneration = 0;

  void _receiveSubtitleCues() {
    if (!_disposed && !_subtitleCuesSuppressed) {
      _subtitleCues.value = player.subtitleCues.value;
    }
  }

  void _clearSubtitleCues() {
    if (!_subtitleCues.value.isEmpty) {
      _subtitleCues.value = const SubtitleCues.empty();
    }
  }

  void _sendSubtitlePresentation({bool beforeLoad = false}) {
    if (_disposed) return;
    final style = lineup.settings.subtitleStyle;
    final next = (
      scale: subtitleAppearance.value.scale,
      imageRaise: style.position.raise,
      lineupDrawsStyled: style.styleStyledSubtitles,
    );
    if (next == _sentPresentation ||
        (!beforeLoad && _presentationOperation != null)) {
      return;
    }
    // A new load must enqueue its current presentation immediately, even if
    // an older settings call is still awaiting acceptance. Only commit pushes
    // wait for the previous call, so a stalled presentation cannot delay load.
    final operation = Object();
    _presentationOperation = operation;
    _sentPresentation = next;
    unawaited(
      Future<void>.sync(
        () => player.setSubtitlePresentation(
          scale: next.scale,
          imageRaise: next.imageRaise,
          lineupDrawsStyled: next.lineupDrawsStyled,
        ),
      ).then(
        (_) {
          if (_disposed || !identical(_presentationOperation, operation)) {
            return;
          }
          _presentationOperation = null;
          _sendSubtitlePresentation();
        },
        onError: (Object error) {
          if (_disposed) return;
          final ownsOperation = identical(_presentationOperation, operation);
          if (ownsOperation) {
            _presentationOperation = null;
            _sentPresentation = null;
          }
          final current = lineup.settings.subtitleStyle;
          final changed =
              next !=
              (
                scale: subtitleAppearance.value.scale,
                imageRaise: current.position.raise,
                lineupDrawsStyled: current.styleStyledSubtitles,
              );
          final code = switch (error) {
            PlayerUnavailable(:final failureCode)
                when const {
                  'invalid_argument',
                  'not_initialized',
                  'native_command_error',
                }.contains(failureCode) =>
              failureCode,
            MissingPluginException() => 'missing_plugin',
            _ => 'native_command_error',
          };
          lineup.diagnostics.add(DiagnosticEvent.subtitlePresentationRejected, {
            'subtitleError': code,
          });
          // Retry a newer committed value now; retry this value only on a later commit/load.
          if (ownsOperation && changed) _sendSubtitlePresentation();
        },
      ),
    );
  }

  late final DisplayMatching _displayMatching;
  StreamSubscription<DisplayMatchingReport>? _displaySubscription;
  StreamSubscription<bool>? _fullscreenSubscription;
  int _fullscreenObservationRevision = 0;
  bool _playerDestinationVisible = true;
  bool get displayHoldActive => _displayMatching.holdActive;
  DisplayMatchingReport get displayReport => _displayMatching.report;
  void setPlayerDestinationVisible(bool value) {
    if (_playerDestinationVisible == value) return;
    _playerDestinationVisible = value;
    if (!value) _handheldFullscreenRequested = false;
    notifyListeners();
  }

  final NativePlayer player;
  final LineupController lineup;
  final GuideController guide;
  final Duration? overlayTimeout;
  final bool suspendInBackground;

  /// Handheld windows can become visible in split-screen without input focus.
  /// TV keeps its existing resumed-only recovery; desktop remains opted out.
  final bool resumeOnInactive;
  final bool controlsHandheldPresentation;
  bool _backgroundSuspended = false;
  // Null means no captured intent; false keeps an explicit/untuned stop from
  // being recaptured as play while native stop acknowledgement is pending.
  bool? _resumeAfterBackground;
  final DateTime Function() _clock;
  GuideProgram? _resolvingProgram;
  late PlayerStatus _status;
  late Duration _position;
  late Duration _duration;
  late PlayerTelemetry _telemetry;
  late List<PlayerTrack> _tracks;
  StreamSubscription<PlayerEvent>? _subscription;
  Timer? _overlayTimer;
  Timer? _sleepTimer;
  Timer? _numberTimer;
  Timer? _cursorTimer;
  Timer? _noticeTimer;
  Timer? _busyTimer;
  Timer? _channelStepTimer;
  Timer? _channelStepWindowTimer;
  Timer? _channelTagTimer;
  int? _channelTagTuneGeneration;
  Completer<bool>? _channelStepCompletion;
  String? _channelStepTargetId;
  String? _notice;
  String? _busyLabel;
  (int, bool, PlayerState)? _busyIdentity;

  int _overlayEpoch = 0;
  int _overlayPresentationGeneration = 0;
  bool _overlayFocusSuspended = false;
  VoidCallback? _releaseSeekDrag;
  int _sleepEpoch = 0;
  PlayerOverlay _overlay = PlayerOverlay.none;
  String _channelNumber = '';
  String? _miniGuideChannelId;
  int? _miniGuideWindowStart;
  PlaybackFailureCause? _failureCause;
  GuideProgram? _failedGuideProgram;
  String? _operationError;
  bool _hasStartedPlayback = false;

  String? get _error =>
      _failureCause?.messageFor(hasStartedPlayback: _hasStartedPlayback) ??
      _operationError;
  set _error(String? message) {
    _failureCause = null;
    _failedGuideProgram = null;
    _operationError = message;
  }

  void _setFailureCause(PlaybackFailureCause cause, {GuideProgram? program}) {
    _failedGuideProgram = program;
    _failureCause = cause;
    _operationError = null;
  }

  bool _fullscreen = false;
  bool _handheldFullscreenRequested = false;
  bool _cursorVisible = true;
  bool _cursorIdle = false;
  bool _tuning = false;
  bool _canRetry = false;
  Duration? _sleepDuration;
  DateTime? _sleepDeadline;
  bool _sleepPickerOpen = false;
  _TrackConfirmation _trackConfirmation = _TrackConfirmation();
  int _tuneGeneration = 0;
  int? _terminalNativeFailureTune;
  int? _continuationGeneration;
  bool get _preservePresentation => _continuationGeneration == _tuneGeneration;
  // Playback progress may update controls under these pickers, but only
  // viewer actions and terminal outcomes should replace the presentation.
  bool get _handheldPickerOpen =>
      controlsHandheldPresentation &&
      (_overlay == PlayerOverlay.miniGuide || _sleepPickerOpen);
  int _controlGeneration = 0;
  int _playbackIntentRevision = 0;
  // A pause retires pending live-join correction even if Play follows.
  int _pauseIntentRevision = 0;
  bool _userPaused = false;
  // An outside pause belongs to the tune, including its replacement loads.
  // Unlike a viewer pause, Play must rejoin the live schedule.
  bool _outsidePaused = false;
  bool get _pauseRequested => _userPaused || _outsidePaused;
  int _seekGeneration = 0;
  int? _pendingExplicitSeekGeneration;
  _SessionSeek? _sessionSeek;
  final Map<String, DateTime> _reactiveFallbackOccurrences = {};
  int _fullscreenEpoch = 0;
  int _nativeLoadGeneration = 0;
  _TuneLoad? _preparingTuneLoad;
  _PlaybackLoad? _activeLoad;
  int? get _activeLoadGeneration => _activeLoad?.generation;
  // During sign-in the rejected load still owns the generation, but
  // commands must wait for its replacement to consume the viewer intent.
  bool get _awaitingRecovery =>
      resumeOnInactive &&
      _activeLoad != null &&
      identical(_loadRecovery?.rejected, _activeLoad);
  bool get _awaitingDispatch =>
      (_tuning && _activeLoad == null) || _awaitingRecovery;
  int get _activePartIndex => _activeLoad?.partIndex ?? 0;
  final Map<int, Duration> _partDurations = {};
  int? _advancingGeneration;
  // Tunes run serially: a losing tune can clean up only its own load or
  // the pending stop, never a newer tune's load.
  Future<void> _tuneOperations = Future.value();
  Future<void>? _nativeStopOperation;
  bool _nativeCleanupRequired = false;
  bool _authorizationTransitionPending = false;
  bool _authorizationStopUnconfirmed = false;
  String? _authorizationTransitionError;

  bool get authorizationTransitionPending => _authorizationTransitionPending;
  bool get authorizationStopPending =>
      _authorizationTransitionPending && _authorizationStopUnconfirmed;
  String? get authorizationTransitionError => _authorizationTransitionError;
  bool get _authorizationPlaybackBlocked =>
      _authorizationTransitionPending || _authorizationStopUnconfirmed;
  Future<void> _fullscreenOperations = Future.value();
  bool _scopeStopPending = false;
  bool _disposed = false;
  bool _publishing = false;
  bool _republish = false;
  bool _initialMediaRequested = false;
  _ActiveProgram? _active;
  _LoadRecovery? _loadRecovery;
  String? _retryChannelId;
  List<Channel> _indexedChannels = const [];
  late int _contentGeneration;
  late int _osdAutoHideSeconds;
  Map<String, int> _channelIndexById = const {};
  Map<int, Channel> _channelByNumber = const {};

  bool get sessionAlignmentHeld {
    final load = _activeLoad;
    return load != null && load.sessionClock != null && !load.alignmentReleased;
  }

  PlayerStatus get status => sessionAlignmentHeld
      ? const PlayerStatus(
          state: PlayerState.loading,
          message: 'Preparing playback',
        )
      : _status;

  /// The action offered by the transport button and keyboard playback toggle.
  /// Before a load exists (or while it is pending/held), controls toggle intent;
  /// a ready load uses observed playback even while selection is being saved.
  bool get playbackToggleWillPause =>
      displayHoldActive || _awaitingDispatch || _activeLoad?.pending == true
      ? !_pauseRequested
      : !_outsidePaused && _status.state == PlayerState.playing;

  /// During preparation, native pause can be an internal hold. Show only
  /// user intent then, and an observed pause once playback has settled.
  bool get handheldPaused {
    if (_outsidePaused) return true;
    if (_awaitingDispatch ||
        _activeLoad?.pending == true ||
        _displayMatching.suppressingPlaybackTransition) {
      return _userPaused;
    }
    return _status.state == PlayerState.paused;
  }

  bool get showStoppedVideo {
    final state = status.state;
    final hasError = error != null;
    final preparing =
        !hasError &&
        (displayHoldActive || state == PlayerState.loading || tuning);
    final unavailable =
        hasError ||
        state == PlayerState.error ||
        state == PlayerState.unsupported;
    final stopped =
        !hasPlaybackIntent &&
        const {
          PlayerState.stopped,
          PlayerState.idle,
          PlayerState.ended,
        }.contains(state);
    return !preparing && (unavailable || stopped);
  }

  // A retired engine may still report its last state while stop is pending.
  // Only a new tune or a replacement can take intent during native cleanup.
  bool get _retiringPlayback =>
      _nativeStopOperation != null && !_tuning && _activeLoad == null;

  // A new channel may supersede an in-flight tune or pending cleanup.
  // The transport controls have stricter requirements on the current load.
  bool get canTuneHandheld =>
      !_disposed &&
      !_authorizationPlaybackBlocked &&
      !_backgroundSuspended &&
      status.state != PlayerState.unsupported &&
      _indexedChannels.isNotEmpty;

  bool get canSeekHandheld =>
      !_disposed &&
      !_authorizationPlaybackBlocked &&
      !_backgroundSuspended &&
      !_retiringPlayback &&
      !_awaitingDispatch &&
      !showStoppedVideo &&
      hasPlaybackIntent;

  Object? get handheldSeekIdentity =>
      canSeekHandheld &&
          lineup.settings.dvrControlsEnabled &&
          _duration > Duration.zero
      ? (this, _activeLoadGeneration)
      : null;

  HandheldPlaybackAction? get handheldPlaybackAction {
    if (_disposed ||
        _authorizationPlaybackBlocked ||
        _backgroundSuspended ||
        _retiringPlayback) {
      return null;
    }
    if (showStoppedVideo) {
      if (handheldRecoveryChannel == null) return null;
      return canRetry
          ? HandheldPlaybackAction.retry
          : HandheldPlaybackAction.play;
    }
    if (handheldPaused) return HandheldPlaybackAction.resume;
    if (playbackToggleWillPause) return HandheldPlaybackAction.pause;
    return null;
  }

  // A dedicated Pause can turn an interruption into a viewer pause.
  bool get canPauseHandheld => switch (handheldPlaybackAction) {
    HandheldPlaybackAction.pause => true,
    HandheldPlaybackAction.resume => _outsidePaused,
    _ => false,
  };

  Future<void> activateHandheldPlayback() async {
    switch (handheldPlaybackAction) {
      case HandheldPlaybackAction.play || HandheldPlaybackAction.retry:
        await recoverHandheldPlayback();
      case HandheldPlaybackAction.pause:
        await pause();
      case HandheldPlaybackAction.resume:
        await play();
      case null:
        return;
    }
  }

  bool get _keepPausedOsd => controlsHandheldPresentation && handheldPaused;

  Duration get position => _position;
  Duration get duration => _duration;
  PlayerTelemetry get telemetry => _telemetry;
  PlaybackDiagnosticSnapshot get diagnosticPlaybackSnapshot =>
      PlaybackDiagnosticSnapshot(
        state: status.state,
        method: switch (_activeLoad?.part?.method) {
          PlexPlaybackMethod.directPlay => DiagnosticPlaybackMethod.directPlay,
          PlexPlaybackMethod.directStream =>
            DiagnosticPlaybackMethod.directStream,
          PlexPlaybackMethod.transcode => DiagnosticPlaybackMethod.transcode,
          null => DiagnosticPlaybackMethod.unknown,
        },
        displayReport: displayReport,
        receivedTelemetry:
            _activeLoadGeneration != null &&
                const {
                  PlayerState.ready,
                  PlayerState.playing,
                  PlayerState.paused,
                  PlayerState.error,
                }.contains(_status.state)
            ? _telemetry
            : null,
      );
  List<PlayerTrack> get tracks => _tracks;
  PlayerOverlay get overlay => _overlay;

  /// A tune gets one channel-tag window, starting with observed playback.
  bool get channelTagWindowActive => _channelTagTimer?.isActive ?? false;
  int get overlayPresentationGeneration => _overlayPresentationGeneration;
  String get channelNumber => _channelNumber;
  String? get miniGuideChannelId =>
      _miniGuideChannelId ??
      lineup.currentChannelId ??
      lineup.channels.firstOrNull?.id;
  int get miniGuideChannelIndex =>
      _channelIndexById[miniGuideChannelId] ??
      (_indexedChannels.isEmpty ? -1 : 0);
  List<Channel> get miniGuideChannels {
    final channels = _indexedChannels;
    final selected = miniGuideChannelIndex;
    if (channels.isEmpty || selected < 0) return const [];
    final count = channels.length.clamp(0, 5);
    final start = channels.length <= 5
        ? 0
        : _miniGuideWindowStart ??
              (selected - 2 + channels.length) % channels.length;
    return List.generate(
      count,
      (offset) => channels[(start + offset) % channels.length],
      growable: false,
    );
  }

  String? get notice => _notice;
  String? get busyLabel => _busyLabel;
  String get enteredChannelNumber => _channelNumber;

  Channel? get enteredChannel => _channelByNumber[int.tryParse(_channelNumber)];

  PlaybackFailureCause? get failureCause => _failureCause;
  String? get failedChannelId =>
      _failureCause == null || _authorizationPlaybackBlocked
      ? null
      : _retryChannelId;
  bool get hasStartedPlayback => _hasStartedPlayback;
  String? get error => _error;
  bool get fullscreen => _fullscreen;
  bool get handheldFullscreenRequested => _handheldFullscreenRequested;
  bool get fullscreenControlActive =>
      _usesHandheldPresentation ? handheldFullscreenRequested : fullscreen;
  bool get _usesHandheldPresentation =>
      controlsHandheldPresentation &&
      player.capabilities.fullscreen == PlayerFullscreenMode.systemBars;
  bool get canToggleFullscreen =>
      player.capabilities.fullscreen != PlayerFullscreenMode.fixed;
  bool get cursorVisible => _cursorVisible;
  bool get tuning => _tuning;
  bool get canRetry => _canRetry;

  // A failed tune need not be the persisted selection. Never offer the
  // previous channel in its place, or turn authorization cleanup into Play.
  Channel? get handheldRecoveryChannel {
    if (_authorizationPlaybackBlocked ||
        _backgroundSuspended ||
        _tuning ||
        status.state == PlayerState.unsupported ||
        failureCause == PlaybackFailureCause.authorization ||
        failureCause == PlaybackFailureCause.sessionChildUnauthorized) {
      return null;
    }
    if (_error == null) {
      return status.state == PlayerState.error ? null : currentChannel;
    }
    if (_failureCause == null && _retryChannelId == null) return currentChannel;
    final index = _channelIndexById[_retryChannelId];
    return index == null ? null : _indexedChannels[index];
  }

  Future<void> recoverHandheldPlayback() async {
    final channel = handheldRecoveryChannel;
    if (channel == null) return;
    if (canRetry) {
      await retry();
    } else {
      await tune(channel.id);
    }
  }

  bool get hasPlaybackIntent =>
      _tuning ||
      _activeLoad != null ||
      _active != null ||
      switch (_status.state) {
        PlayerState.loading ||
        PlayerState.ready ||
        PlayerState.playing ||
        PlayerState.paused => true,
        _ => false,
      };
  Duration? get sleepDuration => _sleepDuration;
  DateTime? get sleepDeadline => _sleepDeadline;
  bool get sleepPickerOpen => _sleepPickerOpen;
  Duration? get sleepRemaining {
    final deadline = _sleepDeadline;
    if (deadline == null) return null;
    final remaining = deadline.difference(_clock());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  PlayerTrackType? get pendingTrackType => _trackConfirmation.type;
  int? get pendingTrackId => _trackConfirmation.id;
  String? get trackSelectionError => _trackConfirmation.error;
  // Tuning and failed tunes retain the committed selection until persistence
  // succeeds. Present the requested channel throughout both phases.
  String? get _requestedPresentationChannelId =>
      _channelStepTargetId ??
      (_tuning || _error != null ? _retryChannelId : null);

  // The persisted selection may predate this session. Only completed tunes
  // enter history, and channel metadata is always read from the live lineup.
  ({String latest, String? previous})? _tuneHistory;

  Channel? get lastChannel {
    final index = _channelIndexById[_tuneHistory?.previous];
    return index == null ? null : _indexedChannels[index];
  }

  Channel? get currentChannel {
    final index =
        _channelIndexById[_requestedPresentationChannelId ??
            lineup.currentChannelId];
    return index == null ? null : _indexedChannels[index];
  }

  /// The active channel is watching only after tuning settles into a live
  /// playback state. A deleted/orphaned active program has no visible channel.
  String? get watchingChannelId =>
      !tuning &&
          error == null &&
          const {PlayerState.playing, PlayerState.paused}.contains(status.state)
      ? _active?.channel?.id
      : null;

  /// The program behind [watchingChannelId]. Paused past its scheduled end, it
  /// stays the picture's program while the channel's schedule moves on.
  GuideProgram? get watchingProgram =>
      watchingChannelId == null ? null : _active?.program;

  /// A display hold presents loading while preserving the native state used
  /// for playback intent, including the ability to pause during preparation.
  PlayerState get presentedState =>
      displayHoldActive ? PlayerState.loading : status.state;

  GuideProgram? get _representedProgram {
    final target = _requestedPresentationChannelId;
    if (target != null) {
      // An unresolved preview must not inherit the retired channel's media.
      final resolving = _resolvingProgram;
      return resolving?.channelId == target ? resolving : null;
    }
    return _resolvingProgram ?? _active?.program;
  }

  GuideProgram? get currentProgram {
    final id = _requestedPresentationChannelId ?? lineup.currentChannelId;
    return _representedProgram ??
        (id == null ? null : guide.currentProgram(id));
  }

  GuideProgram? get nextProgram {
    final id = _requestedPresentationChannelId ?? lineup.currentChannelId;
    final represented = _representedProgram;
    if (represented != null) {
      return guide.currentProgram(
        represented.channelId,
        represented.scheduled.end,
      );
    }
    return id == null ? null : guide.nextProgram(id);
  }

  void _showNotice(
    String message, {
    Duration duration = const Duration(seconds: 6),
  }) {
    _noticeTimer?.cancel();
    _notice = message;
    _noticeTimer = Timer(duration, () {
      if (_disposed) return;
      _notice = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void _clearTransientStatus() {
    _numberTimer?.cancel();
    _numberTimer = null;
    _channelNumber = '';
    _noticeTimer?.cancel();
    _notice = null;
    _reconcileBusy(clear: true);
  }

  /// Reconciles display and busy state before publishing. Reconciliation-origin
  /// requests join that publication; listener-origin requests get another round.
  /// Late callbacks and further rounds after disposal are ignored.
  @override
  void notifyListeners() {
    if (_disposed) return;
    if (_publishing) {
      _republish = true;
      return;
    }
    _publishing = true;
    try {
      do {
        if (_disposed) break;
        _reconcile();
        if (_disposed) break;
        _republish = false;
        super.notifyListeners();
      } while (!_disposed && _republish);
    } finally {
      _publishing = false;
    }
  }

  void _reconcile() {
    _updateDisplaySession();
    _reconcileBusy();
  }

  void _reconcileBusy({bool clear = false}) {
    if (clear) {
      _busyTimer?.cancel();
      _busyTimer = null;
      _busyLabel = null;
      _busyIdentity = null;
      return;
    }
    final busy =
        !_scopeStopPending &&
        _error == null &&
        (displayHoldActive || _tuning || _status.state == PlayerState.loading);
    final identity = busy
        ? displayHoldActive
              ? (
                  _activeLoadGeneration ?? _tuneGeneration,
                  false,
                  PlayerState.loading,
                )
              : (_tuneGeneration, _tuning, _status.state)
        : null;
    if (_busyIdentity != identity) {
      _busyTimer?.cancel();
      _busyLabel = null;
      _busyIdentity = identity;
      if (identity != null) {
        _busyTimer = Timer(const Duration(seconds: 2), () {
          if (_disposed || _busyIdentity != identity) return;
          _busyLabel = 'Starting playback…';
          notifyListeners();
        });
      }
    }
  }

  void _updateDisplaySession() {
    _displayMatching.updateSession(
      displayMatchingSession(
        active: _displayMatching.session,
        enabled: lineup.settings.matchDisplayHdr,
        // Hiding Android system bars is not a display mode transition.
        fullscreen: _fullscreen && !_usesHandheldPresentation,
        intent:
            hasPlaybackIntent &&
            !_scopeStopPending &&
            (_nativeStopOperation == null || _tuning),
        playerVisible: _playerDestinationVisible,
        fullGuide: _overlay == PlayerOverlay.fullGuide,
        error: _error != null || _overlay == PlayerOverlay.error,
      ),
      userPaused: _pauseRequested,
    );
  }

  Object get _eventVisibleFacts => (
    (
      _status.state,
      _status.message,
      _status.recoverable,
      _status.failureCode,
      _status.httpStatus,
    ),
    _position.inMicroseconds ~/
        const Duration(milliseconds: 250).inMicroseconds,
    _duration,
    (
      _telemetry.videoOutput,
      _telemetry.hardwareDecoder,
      _telemetry.videoCodec,
      _telemetry.videoFormat,
      _telemetry.width,
      _telemetry.height,
      _telemetry.pixelFormat,
      _telemetry.hardwarePixelFormat,
      _telemetry.primaries,
      _telemetry.gamma,
      _telemetry.colorMatrix,
      _telemetry.signalPeak,
      _telemetry.targetGamma,
      _telemetry.targetPrimaries,
      _telemetry.targetPixelFormat,
    ),
    _tracks,
    _hasStartedPlayback,
    _overlay,
    _overlayPresentationGeneration,
    channelTagWindowActive,
    _error,
    _trackConfirmation.type,
    _trackConfirmation.id,
  );

  void _event(PlayerEvent event) {
    if (_disposed || _backgroundSuspended) return;
    if (event.generation != _activeLoadGeneration || _awaitingRecovery) return;
    final load = _activeLoad;
    if (_observedPlaybackStart(event.status.state)) _hasStartedPlayback = true;
    final sessionClock = load?.sessionClock;
    final terminal = const {
      PlayerState.error,
      PlayerState.ended,
      PlayerState.stopped,
      PlayerState.idle,
      PlayerState.unsupported,
    }.contains(event.status.state);
    final partPosition =
        sessionClock?.observe(event, active: !terminal) ?? event.position;
    if (sessionClock != null && event.positionUpdated) {
      if (sessionClock.mapped) load!.lastMappedPosition = partPosition;
      _recordSessionAlignment(sessionClock);
    }
    if (terminal &&
        (event.status.state == PlayerState.error || load?.replacing != true)) {
      _displayMatching.cancelLoad();
    }
    if (!terminal && event.positionUpdated) {
      load?.observedPosition = partPosition;
    }
    if (partPosition > Duration.zero) {
      load?.lastPositivePosition = partPosition;
    }
    if (sessionClock == null && event.duration > Duration.zero) {
      load?.lastPositiveDuration = event.duration;
    }
    final previousFacts = _eventVisibleFacts;
    final previousState = _status.state;
    final holdTransition = _displayMatching.suppressTransition(
      event.status.state,
    );
    // After alignment release a property update can still carry the
    // internal pause. Only a new status observation ends that gap.
    final stalePause =
        resumeOnInactive &&
        !event.statusUpdated &&
        event.status.state == PlayerState.paused &&
        previousState == PlayerState.ready;
    if (!stalePause) {
      _status = event.status.state == PlayerState.error
          ? PlayerStatus(
              state: PlayerState.error,
              message: 'Playback error',
              recoverable: event.status.recoverable,
              failureCode: event.status.failureCode,
              httpStatus: event.status.httpStatus,
            )
          : event.status;
    }
    if (resumeOnInactive &&
        load != null &&
        event.statusUpdated &&
        !sessionAlignmentHeld) {
      if (!holdTransition && event.status.state == PlayerState.paused) {
        if (!_userPaused &&
            (load.dispatchedToPlay || previousState == PlayerState.playing)) {
          _outsidePaused = true;
        }
        load.dispatchedToPlay = false;
      } else if (event.status.state == PlayerState.playing &&
          !displayHoldActive) {
        load.dispatchedToPlay = false;
        _outsidePaused = false;
      }
    }
    if (load != null &&
        (event.status.state != PlayerState.error ||
            event.position > Duration.zero ||
            load.resumePosition == Duration.zero)) {
      load.resumePosition =
          sessionClock?.seekBase(alignmentHeld: false) ?? partPosition;
    }
    final playback = _activeLoad?.request ?? _active?.request;
    if (playback != null &&
        _activePartIndex < playback.parts.length &&
        _usesAggregateCoordinates(playback)) {
      final offset = _partOffset(_activePartIndex)!;
      _position = offset + partPosition;
      _duration = _partDurations.values.fold(Duration.zero, (a, b) => a + b);
    } else {
      _position = partPosition;
      _duration = sessionClock == null
          ? event.duration
          : playback?.parts[load!.partIndex].duration ?? Duration.zero;
    }
    if (event.tracksUpdated) {
      _subtitleCuesSuppressed = !event.tracks.any(
        (t) => t.type == PlayerTrackType.subtitle && t.selected,
      );
    }
    if (const {
      PlayerState.error,
      PlayerState.ended,
      PlayerState.stopped,
    }.contains(event.status.state)) {
      _subtitleCuesSuppressed = true;
    }
    if (_subtitleCuesSuppressed) {
      _clearSubtitleCues();
    } else if (event.tracksUpdated) {
      // The transport may have reconciled a cue before this track snapshot was
      // emitted. Re-read its current value rather than waiting for another cue.
      _receiveSubtitleCues();
    }
    _telemetry = event.telemetry;
    _tracks = event.tracks;
    if (event.generation case final generation? when !terminal) {
      _displayMatching.observe(generation, event.telemetry, partPosition);
      if (event.tracksUpdated) {
        _displayMatching.tracksUpdated(
          generation,
          noVideo: !event.tracks.any(
            (track) => track.type == PlayerTrackType.video && track.selected,
          ),
        );
      }
    }
    if (const {
      PlayerState.idle,
      PlayerState.ended,
      PlayerState.stopped,
      PlayerState.unsupported,
    }.contains(event.status.state)) {
      _telemetry = const PlayerTelemetry();
      _tracks = const [];
    }
    if (event.tracksUpdated && _trackConfirmation.type != null) {
      _trackConfirmation.observed = _trackConfirmation.matches(_tracks);
      // Only a successful command can enter the confirmation wait.
      if (_trackConfirmation.observed && _trackConfirmation.timer != null) {
        _clearTrackSelection();
      }
    }
    if (_activeLoad?.replacing == true &&
        const {
          PlayerState.ready,
          PlayerState.playing,
          PlayerState.paused,
        }.contains(event.status.state)) {
      _activeLoad?.replacing = false;
    }
    if (!terminal && (sessionAlignmentHeld || stalePause)) {
      if (previousFacts != _eventVisibleFacts) notifyListeners();
      return;
    }
    if (event.status.state == PlayerState.error) {
      if (load != null && playback != null) {
        final unauthorized = _isAuthorizationFailure(event.status);
        final session = load.session != null;
        final reactive =
            !session &&
            const {
              'video_decode_error',
              'audio_decode_error',
              'container_error',
            }.contains(event.status.failureCode) &&
            event.status.httpStatus == null &&
            playback.openPart != null;
        if (_loadRecoveryFor(playback, load.generation) != null) {
          return;
        }
        if (session && load.sessionRestarts == 0) {
          _status = const PlayerStatus(
            state: PlayerState.loading,
            message: 'Preparing playback',
          );
          _startLoadRecovery(
            load,
            playback,
            Future.value(playback),
            mode: PlexPartMode.restartSession,
            sessionRestarts: 1,
          );
          return;
        }
        if (reactive && _claimReactiveFallback()) {
          _startLoadRecovery(
            load,
            playback,
            Future.value(playback),
            mode: PlexPartMode.reactiveFallback,
          );
          return;
        }
        if (!session && unauthorized && !load.authorizationRetried) {
          if (playback.authorizationRecovery case final recover?) {
            _startLoadRecovery(load, playback, Future.sync(recover));
            return;
          }
        }
        if (session && unauthorized) {
          final failure = PlayerUnavailable(
            PlaybackFailureCause.sessionChildUnauthorized.message,
            failureCode: 'session-child-unauthorized',
          );
          load.policyFailure = failure;
          _status = PlayerStatus(
            state: PlayerState.error,
            message: 'Playback error',
            recoverable: true,
            failureCode: failure.failureCode,
          );
          if (load.pending) {
            load.cancellation.cancel();
            return;
          }
          unawaited(_failTransition(failure, load.tuneGeneration));
          return;
        }
      }
      _displayMatching.cancelLoad();
      final audioCodec = event.tracks
          .where(
            (track) => track.type == PlayerTrackType.audio && track.selected,
          )
          .firstOrNull
          ?.codec;
      lineup.diagnostics.add(DiagnosticEvent.nativePlaybackFailed, {
        'failureCode': event.status.failureCode,
        'httpStatus': event.status.httpStatus,
        'videoCodec': event.telemetry.videoCodec,
        'audioCodec': audioCodec,
        'videoOutput': event.telemetry.videoOutput,
        'hardwareDecoder': event.telemetry.hardwareDecoder,
      });
      // The terminal event owns the outcome even if stop rejects the pending
      // load and its tune continuation runs after the native load is retired.
      if (load != null) _terminalNativeFailureTune = load.tuneGeneration;
      final failedProgram = _resolvingProgram ?? _active?.program;
      _resumeAfterBackground = false;
      unawaited(_stopQuietly());
      _invalidateLoadRecovery();
      _setFailureCause(
        _causeForFailureCategory(
          Diagnostics.failureCategory(event.status.failureCode ?? ''),
          authorizationRejected: _isAuthorizationFailure(event.status),
        ),
        program: failedProgram,
      );
      _tuning = false;
      _canRetry = event.status.recoverable && _retryChannelId != null;
      _releaseActive();
      _setOverlay(PlayerOverlay.error, timed: false);
    } else {
      switch (event.status.state) {
        case PlayerState.loading:
          if (_preservePresentation ||
              _handheldPickerOpen ||
              _releaseSeekDrag != null) {
            break;
          }
          _cancelOverlayTimer();
          if (_overlay == PlayerOverlay.osd) {
            _presentOverlay(PlayerOverlay.none);
          }
          break;
        case PlayerState.ready:
        case PlayerState.paused:
          if (holdTransition || _handheldPickerOpen) break;
          if (!_preservePresentation &&
              event.status.state != previousState &&
              _overlay != PlayerOverlay.nowPlaying &&
              _overlay != PlayerOverlay.programInfo) {
            _setOverlay(PlayerOverlay.osd);
          }
          break;
        case PlayerState.playing:
          if (!displayHoldActive &&
              load != null &&
              _ownsLoad(load) &&
              _channelTagTuneGeneration == _tuneGeneration) {
            _channelTagTuneGeneration = null;
            _channelTagTimer = Timer(const Duration(seconds: 4), () {
              _channelTagTimer = null;
              if (!_disposed) notifyListeners();
            });
          }
          if (holdTransition) break;
          if (!_preservePresentation &&
              previousState != PlayerState.playing &&
              _overlay == PlayerOverlay.osd) {
            _scheduleOverlayHide(_overlay);
          }
          break;
        case PlayerState.ended:
        case PlayerState.stopped:
          final generation = _activeLoadGeneration;
          final request = _active?.request;
          if (request == null && playback == null) {
            _activeLoad = null;
            final predecessorStop =
                event.status.state == PlayerState.stopped &&
                _tuning &&
                _nativeStopOperation != null;
            if (_preservePresentation ||
                (predecessorStop && _handheldPickerOpen)) {
              break;
            }
            _cancelOverlayTimer();
            if (_overlay != PlayerOverlay.error) {
              _presentOverlay(PlayerOverlay.none);
            }
            break;
          }
          if (event.status.state == PlayerState.stopped &&
              _activeLoad?.replacing == true) {
            _activeLoad?.replacing = false;
            break;
          }
          if (_activeLoad?.replacing == true) break;
          if (event.status.state == PlayerState.stopped) {
            _retireEndedPlayback();
            break;
          }
          if (load == null) break;
          final knownDuration =
              load.lastPositiveDuration ??
              (playback == null
                  ? null
                  : playback.parts[load.partIndex].duration);
          final position = load.lastPositivePosition > Duration.zero
              ? load.lastPositivePosition
              : load.startTarget ?? Duration.zero;
          final target = load.target ?? Duration.zero;
          final observedProgress = sessionClock == null
              ? (position > target ? position : target)
              : sessionClock.mapped
              ? load.lastMappedPosition
              : null;
          if (knownDuration != null &&
              observedProgress != null &&
              observedProgress < knownDuration - _prematureEndTolerance) {
            unawaited(_failPrematureEnd(load.tuneGeneration));
            break;
          }
          if (generation != null &&
              request != null &&
              _advancingGeneration != generation) {
            _advancingGeneration = generation;
            if (_partDurations[_activePartIndex] == null &&
                load.lastPositiveDuration != null) {
              _partDurations[_activePartIndex] = load.lastPositiveDuration!;
            }
            unawaited(_advancePart(request, generation));
          }
          break;
        case PlayerState.idle:
        case PlayerState.unsupported:
          _cancelOverlayTimer();
          break;
        case PlayerState.error:
          break;
      }
    }
    if (_preservePresentation &&
        load != null &&
        (event.status.state == PlayerState.ready ||
            event.status.state == PlayerState.playing)) {
      _continuationGeneration = null;
    }
    if (!_disposed && previousFacts != _eventVisibleFacts) notifyListeners();
  }

  ValueListenable<bool>? get _backgroundPlayback => switch (player) {
    final BackgroundPlaybackPlayer player => player.backgroundPlayback,
    _ => null,
  };

  /// Closing Picture in Picture while away is leaving the app.
  void _backgroundPlaybackChanged() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      didChangeAppLifecycleState(state!);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!suspendInBackground || _disposed) return;
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (_backgroundPlayback?.value ?? false) {
          // The viewer can still play or pause from outside the app, so the
          // intent is read again if this ends.
          _resumeAfterBackground = null;
        } else {
          unawaited(setApplicationForeground(false));
        }
      case AppLifecycleState.resumed:
        unawaited(setApplicationForeground(true));
      case AppLifecycleState.inactive:
        // Observe intent without stopping: native onStop can publish Stopped
        // before Flutter's hidden/paused message reaches this coordinator.
        if (_backgroundSuspended && resumeOnInactive) {
          // Flutter's inactive is visible, including a nonfocused split-screen
          // pane. Reuse the owned stop/tune queue and current schedule policy.
          unawaited(setApplicationForeground(true));
        } else if (!_backgroundSuspended) {
          _resumeAfterBackground ??= hasPlaybackIntent;
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> setApplicationForeground(bool foreground) async {
    if (!suspendInBackground || _disposed) return;
    if (foreground) {
      if (!_backgroundSuspended) {
        if (_resumeAfterBackground == true) _resumeAfterBackground = null;
        return;
      }
      _backgroundSuspended = false;
      final resume = _resumeAfterBackground == true;
      final deadline = _sleepDeadline;
      if (deadline != null && _clock().isBefore(deadline)) {
        final epoch = _sleepEpoch;
        _sleepTimer = Timer(
          deadline.difference(_clock()),
          () => _expireSleepTimer(epoch),
        );
      }
      final channelId = lineup.currentChannelId;
      if (resume && channelId != null) {
        await _tune(channelId);
      } else if (controlsHandheldPresentation) {
        // No foreground tune will publish the restored admission state.
        notifyListeners();
      }
      return;
    }
    if (_backgroundSuspended) return;
    _resumeAfterBackground ??= hasPlaybackIntent;
    _backgroundSuspended = true; // Retire admission before any async cleanup.
    lineup.cancelPlaybackAuthorization();
    _clearTransientStatus();
    _cancelOverlayTimer();
    _cursorTimer?.cancel();
    _cursorTimer = null;
    try {
      await _stop(forBackground: true);
    } catch (error) {
      if (!_disposed) {
        _recordPlaybackFailure(error, operation: 'lifecycle_stop');
        _error = controlsHandheldPresentation
            ? 'Playback could not be stopped.'
            : 'Playback could not be stopped. Retry or choose another channel.';
        notifyListeners();
      }
    }
  }

  Future<bool> tune(String channelId) => _tune(channelId);

  /// Opens an already playing Guide channel without disturbing its session.
  /// Eligibility is decided synchronously: no stale identity can survive an
  /// await between checking ownership and returning control to the shell.
  Future<bool> activateFromGuide(String channelId) {
    final active = _active;
    final load = _activeLoad;
    final now = _clock();
    if (active != null &&
        load != null &&
        _ownsLoad(load) &&
        !_tuning &&
        _error == null &&
        !_scopeStopPending &&
        _nativeStopOperation == null &&
        _loadRecovery == null &&
        _advancingGeneration == null &&
        !load.pending &&
        !load.replacing &&
        !displayHoldActive &&
        identical(load.request, active.request) &&
        _contentGeneration == lineup.contentGeneration &&
        active.channel?.id == channelId &&
        watchingChannelId == channelId &&
        (_sleepDeadline == null || now.isBefore(_sleepDeadline!))) {
      final current = guide.currentProgram(channelId, now);
      if (current != null &&
          active.program.isCurrentAt(now) &&
          current.id == active.program.id &&
          current.scheduled.end == active.program.scheduled.end) {
        return Future.value(true);
      }
    }
    return _tune(channelId);
  }

  int _nextTuneGeneration({bool announceChannel = false}) {
    _outsidePaused = false;
    _cancelSessionSeek();
    _channelTagTimer?.cancel();
    _channelTagTimer = null;
    final generation = ++_tuneGeneration;
    // Natural program/part continuation preserves presentation. Explicit
    // retunes (including Retry and foreground resume) announce the channel.
    _channelTagTuneGeneration = announceChannel ? generation : null;
    return generation;
  }

  void _resetHandheldTiming() {
    if (!controlsHandheldPresentation) return;
    _position = Duration.zero;
    _duration = Duration.zero;
  }

  Future<bool> _tune(
    String channelId, {
    GuideProgram? endedProgram,
    bool channelStep = false,
    bool fromResume = false,
  }) {
    if (_disposed) return Future.value(false);
    if (_authorizationPlaybackBlocked) {
      if (_restoreAuthorizationStopError()) notifyListeners();
      return Future.value(false);
    }
    if (_backgroundSuspended) return Future.value(false);
    _resumeAfterBackground = null;
    final continuingStep = channelStep && _channelStepWindowTimer != null;
    _cancelPendingChannelStep(clearTarget: !channelStep);
    if (channelStep) {
      _channelStepTargetId = channelId;
      _channelStepWindowTimer?.cancel();
      _channelStepWindowTimer = Timer(const Duration(milliseconds: 250), () {
        _channelStepWindowTimer = null;
      });
    }
    final deadline = _sleepDeadline;
    if (deadline != null && !_clock().isBefore(deadline)) {
      return _expireSleepTimer(_sleepEpoch).then((_) => false);
    }
    _userPaused = false;
    if (endedProgram == null) _clearTransientStatus();
    _resolvingProgram = null;
    final generation = _nextTuneGeneration(
      announceChannel: endedProgram == null,
    );
    _resetHandheldTiming();
    _continuationGeneration = endedProgram == null ? null : generation;
    if (endedProgram == null) _hasStartedPlayback = false;
    ++_controlGeneration;
    _invalidateLoadRecovery();
    _tuning = true;
    _canRetry = false;
    _error = null;
    _retryChannelId = channelId;
    if (endedProgram == null && !(fromResume && _handheldPickerOpen)) {
      _cancelOverlayTimer();
      _presentOverlay(PlayerOverlay.osd);
    }
    // Retiring a display hold can synchronously notify listeners. Publish a
    // coherent new tune identity and presentation before starting that stop.
    final nativeStop = _beginNativeStop();
    if (_disposed || generation != _tuneGeneration) {
      return Future.value(false);
    }
    notifyListeners();
    if (_disposed || generation != _tuneGeneration) {
      return Future.value(false);
    }
    final joinSeekGeneration = _seekGeneration;
    final joinPauseRevision = _pauseIntentRevision;
    Future<bool> dispatch() {
      final operation = _tuneOperations.then(
        (_) => _performTune(
          channelId,
          generation,
          nativeStop,
          endedProgram,
          joinSeekGeneration,
          joinPauseRevision,
        ),
      );
      _tuneOperations = operation.then<void>((_) {}).catchError((_) {});
      return operation;
    }

    if (!channelStep || !continuingStep) return dispatch();
    // The leading step enters the queue immediately. Further steps publish and
    // supersede intent, then enqueue the final target after a quiet interval.
    final completion = _channelStepCompletion = Completer<bool>();
    _channelStepTimer = Timer(const Duration(milliseconds: 250), () {
      _channelStepTimer = null;
      _channelStepCompletion = null;
      completion.complete(dispatch());
    });
    return completion.future;
  }

  Future<void> loadInitialMedia(Uri media) async {
    if (_disposed ||
        _backgroundSuspended ||
        _authorizationPlaybackBlocked ||
        _initialMediaRequested) {
      return;
    }
    _initialMediaRequested = true;
    _resumeAfterBackground = null;
    _userPaused = false;
    if (await _expireSleepIfNeeded()) return;
    _clearTransientStatus();
    final generation = _nextTuneGeneration(announceChannel: true);
    _hasStartedPlayback = false;
    _error = null;
    ++_controlGeneration;
    try {
      final load = _startLoad(media);
      await load.readiness;
      if (resumeOnInactive && _ownsLoad(load)) load.pending = false;
      if (!_disposed && generation == _tuneGeneration) {
        _publishPlaybackControls();
      }
    } catch (error) {
      if (_disposed || generation != _tuneGeneration) return;
      await _stopQuietly();
      if (_disposed ||
          generation != _tuneGeneration ||
          generation == _terminalNativeFailureTune) {
        return;
      }
      _reportUnexpectedPlaybackFailure(error, 'while loading initial media');
      _recordPlaybackFailure(error);
      _setFailureCause(_failureCauseFor(error));
      _canRetry = false;
      _setOverlay(PlayerOverlay.error, timed: false);
    }
  }

  Future<bool> _performTune(
    String channelId,
    int generation,
    Future<void>? nativeStop,
    GuideProgram? endedProgram,
    int joinSeekGeneration,
    int joinPauseRevision,
  ) async {
    if (generation != _tuneGeneration) return false;
    if (nativeStop != null) {
      try {
        await nativeStop;
        _status = const PlayerStatus(
          state: PlayerState.stopped,
          message: 'Stopped',
        );
      } catch (error) {
        if (generation != _tuneGeneration) return false;
        _tuning = false;
        _canRetry = true;
        _recordPlaybackFailure(error);
        _setFailureCause(_failureCauseFor(error));
        _setOverlay(PlayerOverlay.error, timed: false);
        return false;
      }
    }
    if (generation != _tuneGeneration) return false;
    var program = await guide.ensureCurrentProgram(channelId);
    if (generation != _tuneGeneration) return false;
    if (program == null) {
      if (endedProgram != null) {
        _tuning = false;
        _retireEndedPlayback();
        return false;
      }
      _tuning = false;
      _canRetry = true;
      _setFailureCause(PlaybackFailureCause.unknown);
      _setOverlay(PlayerOverlay.error, timed: false);
      return false;
    }
    var fromBeginning = false;
    if (endedProgram != null) {
      final successor = guide.currentProgram(
        channelId,
        endedProgram.scheduled.end,
      );
      if (successor != null &&
          successor.id != endedProgram.id &&
          _clock().difference(successor.scheduled.start) <= _catchUpTolerance) {
        program = successor;
        fromBeginning = true;
      }
      if (program.id == endedProgram.id) {
        _tuning = false;
        _retireEndedPlayback();
        return false;
      }
    }
    _resolvingProgram = program;
    LineupPlaybackRequest? request;
    LineupPlaybackRequest? replaced;
    _ActiveProgram? active;
    final contentGeneration = lineup.contentGeneration;
    bool ownsTune() =>
        !_disposed &&
        generation == _tuneGeneration &&
        contentGeneration == lineup.contentGeneration;
    final previousChannelId = lineup.currentChannelId;
    final tuneLoad = _preparingTuneLoad = _TuneLoad(generation);
    Future<bool> fail(Object error) async {
      if (!ownsTune()) return false;
      _resumeAfterBackground = false;
      _invalidateLoadRecovery();
      if (active != null && identical(_active, active)) _releaseActive();
      if (request != null) _releaseActive(ifRequest: request);
      if (replaced != null) _releaseActive(ifRequest: replaced);
      if (request != null) await _stopQuietly();
      if (!ownsTune() || generation == _terminalNativeFailureTune) {
        return false;
      }
      _tuning = false;
      _canRetry = true;
      _recordPlaybackFailure(error);
      _setFailureCause(_failureCauseFor(error), program: program);
      _setOverlay(PlayerOverlay.error, timed: false);
      return false;
    }

    try {
      request = lineup.playbackFor(program.scheduled.item.id);
      replaced = _active?.request;
      final elapsed = _clock().difference(program.scheduled.start);
      request = await _loadPlayback(
        tuneLoad,
        request,
        initialPosition: fromBeginning ? null : elapsed,
        allowShortDirectJoin: true,
      );
      if (endedProgram == null) {
        final joined = await _reconcileLiveJoin(
          channelId,
          program,
          request,
          tuneLoad,
          eligible: () =>
              ownsTune() &&
              joinSeekGeneration == _seekGeneration &&
              joinPauseRevision == _pauseIntentRevision &&
              !_pauseRequested,
        );
        program = joined.$1;
        request = joined.$2;
      }
      // A seek can replace the load in the gap between preparation and commit.
      // Keep the schedule context, and settle the latest explicit operation.
      while (ownsTune()) {
        final replacement = tuneLoad.replacement;
        if (replacement == null) break;
        request = await tuneLoad.waitFor(replacement);
        if (identical(replacement, tuneLoad.replacement)) break;
      }
      _preparingTuneLoad = null;
      if (!ownsTune()) return false;
      _invalidateLoadRecovery();
      if (replaced != null) _releaseActive(ifRequest: replaced);
      active = _commitActive(request!, program, channelId);
      await lineup.setCurrentChannel(channelId);
      if (!ownsTune()) {
        if (identical(_active, active)) _releaseActive();
        if (_supersededByTune) await _stopQuietly();
        return false;
      }
      // Authorization recovery replaces the request within this session. A
      // released session instead means that playback failed during the save.
      if (!identical(_active, active)) {
        _tuning = false;
        if (lineup.currentChannelId == channelId &&
            previousChannelId != channelId) {
          await lineup.setCurrentChannel(previousChannelId);
        }
        await _stopQuietly();
        if (ownsTune()) notifyListeners();
        return false;
      }
      _tuning = false;
      _channelStepTargetId = null;
      _canRetry = false;
      _error = null;
      if (endedProgram == null) {
        _publishPlaybackControls();
      } else {
        notifyListeners();
      }
      // The notification above can synchronously supersede this tune.
      final succeeded =
          !_disposed &&
          generation == _tuneGeneration &&
          identical(_active, active) &&
          _active?.channel?.id == channelId &&
          lineup.currentChannelId == channelId &&
          !_tuning &&
          _error == null;
      if (succeeded &&
          controlsHandheldPresentation &&
          channelId != _tuneHistory?.latest) {
        _tuneHistory = (latest: channelId, previous: _tuneHistory?.latest);
        notifyListeners();
      }
      return succeeded;
    } on LineupScopeSuperseded catch (error) {
      return await fail(error);
    } on _PlaybackSuperseded catch (error) {
      return await fail(error);
    } catch (error) {
      if (ownsTune() && generation != _terminalNativeFailureTune) {
        _reportUnexpectedPlaybackFailure(error, 'while tuning a channel');
      }
      return await fail(error);
    } finally {
      if (identical(_preparingTuneLoad, tuneLoad)) _preparingTuneLoad = null;
      if (generation == _tuneGeneration) _resolvingProgram = null;
    }
  }

  /// Reconcile only a scheduled live join, never an explicit playback target.
  /// One boundary reload and the existing single authorization retry per load
  /// bound this work; observed landing remains the native player's responsibility.
  Future<(GuideProgram, LineupPlaybackRequest)> _reconcileLiveJoin(
    String channelId,
    GuideProgram program,
    LineupPlaybackRequest request,
    _TuneLoad tuneLoad, {
    required bool Function() eligible,
  }) async {
    var replacedBoundary = false;
    // Two scheduled identities, each with at most one authorization replacement,
    // and one decision plus one post-seek check per load.
    for (var attempt = 0; attempt < 8; attempt++) {
      if (await _expireSleepIfNeeded()) throw const _PlaybackSuperseded();
      if (!eligible()) {
        _debugLiveJoin(null, false);
        return (program, request);
      }
      final load = _activeLoad;
      if (load == null || !_ownsLoad(load)) throw const _PlaybackSuperseded();
      // The session has already admitted its media. Natural EOF owns rollover,
      // including when session preparation crossed the Guide boundary.
      if (load.session != null) return (program, request);
      final now = _clock();
      final current = guide.currentProgram(channelId, now);
      if (current == null) {
        // A deleted channel retains its already admitted orphaned playback.
        _debugLiveJoin(null, false);
        return (program, request);
      }
      final elapsed = now.difference(current.scheduled.start);
      final part = current.id == program.id
          ? _partForPosition(request, elapsed)
          : null;
      if (current.id != program.id ||
          (part != null && part.$1 != load.partIndex)) {
        _debugLiveJoin(null, false);
        if (replacedBoundary) {
          throw const PlayerUnavailable(
            'The scheduled join changed during preparation.',
          );
        }
        replacedBoundary = true;
        if (current.id != program.id) {
          program = current;
          _resolvingProgram = current;
          _resetHandheldTiming();
          request = await _loadPlayback(
            tuneLoad,
            lineup.playbackFor(current.scheduled.item.id),
            initialPosition: elapsed,
          );
        } else {
          request = await tuneLoad.waitFor(
            _loadPartAtPosition(
              request,
              part!.$1,
              part.$2,
              seekMode: SeekMode.keyframes,
            ),
          );
        }
        continue;
      }
      final observed = load.observedPosition;
      final lag = part == null || observed == null ? null : part.$2 - observed;
      final correct =
          lag != null &&
          lag >= const Duration(seconds: 5) &&
          !load.liveJoinCorrected;
      if (!correct) {
        _debugLiveJoin(lag?.inMilliseconds, false);
        return (program, request);
      }
      load.target = part!.$2;
      load.seekMode = SeekMode.keyframes;
      load.pending = true;
      final operation = _completePartLoad(
        load,
        scheduledTarget: () {
          // Readiness completion yields once more. Refresh at command dispatch so
          // a pause/explicit seek or schedule boundary in that gap still wins.
          if (!eligible() ||
              load.liveJoinCorrected ||
              (_sleepDeadline != null && !_clock().isBefore(_sleepDeadline!))) {
            _debugLiveJoin(null, false);
            return null;
          }
          final dispatchTime = _clock();
          final current = guide.currentProgram(channelId, dispatchTime);
          final destination = current?.id == program.id
              ? _partForPosition(
                  request,
                  dispatchTime.difference(program.scheduled.start),
                )
              : null;
          final observed = load.observedPosition;
          final lag =
              destination != null &&
                  destination.$1 == load.partIndex &&
                  observed != null
              ? destination.$2 - observed
              : null;
          final issue = lag != null && lag >= const Duration(seconds: 5);
          _debugLiveJoin(lag?.inMilliseconds, issue);
          if (!issue) return null;
          load.liveJoinCorrected = true;
          return destination!.$2;
        },
      );
      load.operation = operation;
      request = await tuneLoad.waitFor(operation);
      // Authorization replacement has its own observed landing and load identity.
      // Recheck program/part ownership before commit, without repeating this seek.
    }
    throw const PlayerUnavailable('The scheduled join did not settle.');
  }

  static void _debugLiveJoin(int? lagMs, bool seekIssued) {
    if (kDebugMode) {
      debugPrint(
        'live_join lagMs=${lagMs ?? 0} observed=${lagMs == null ? 0 : 1} seekIssued=${seekIssued ? 1 : 0}',
      );
    }
  }

  bool get _supersededByTune => _tuning || _disposed || _backgroundSuspended;

  _ActiveProgram _commitActive(
    LineupPlaybackRequest request,
    GuideProgram program,
    String channelId,
  ) => _active = _ActiveProgram(
    request: request,
    program: program,
    channel: lineup.channels
        .where((channel) => channel.id == channelId)
        .firstOrNull,
  );

  void _releaseActive({LineupPlaybackRequest? ifRequest}) {
    if (ifRequest == null || identical(_active?.request, ifRequest)) {
      _active = null;
    }
  }

  void _replaceActiveRequest(LineupPlaybackRequest request) {
    _active?.request = request;
  }

  void _refreshActiveChannel(Channel channel) {
    _active?.channel = channel;
  }

  Future<void> retry() async {
    if (_authorizationTransitionPending) return;
    if (_authorizationStopUnconfirmed) {
      // A retry only settles cleanup. A profile/PIN/server choice must be
      // submitted again by its current owner after this succeeds.
      await _transitionAuthorization(() async => true);
      return;
    }
    final id = _retryChannelId ?? currentChannel?.id;
    if (id != null) await tune(id);
  }

  _PlaybackLoad _startLoad(
    Uri media, {
    LineupPlaybackRequest? request,
    _LoadRecovery? recovery,
    int partIndex = 0,
    Duration? target,
    Duration? sessionTarget,
    SeekMode seekMode = SeekMode.exact,
    bool authorizationRetried = false,
    PlexPartMode mode = PlexPartMode.automatic,
    int sessionRestarts = 0,
  }) {
    if (_disposed || _backgroundSuspended || _authorizationPlaybackBlocked) {
      throw const _PlaybackSuperseded();
    }
    final previous = _activeLoad;
    final replacing = previous != null;
    final nativeStop = previous?.session != null
        ? _beginNativeStop(preserveProgram: true)
        : _nativeStopOperation;
    if (nativeStop != null && request?.openPart == null) {
      throw const PlayerUnavailable('Playback stop is still pending.');
    }
    previous?.cancellation.cancel();
    final load = _PlaybackLoad(
      generation: ++_nativeLoadGeneration,
      tuneGeneration: _tuneGeneration,
      request: request,
      partIndex: partIndex,
      target: target,
      sessionTarget: sessionTarget ?? target,
      seekMode: seekMode,
      replacing: replacing,
      sessionRestarts: sessionRestarts,
      authorizationRetried: authorizationRetried,
    );
    _activeLoad = load;
    // A synchronous native error can start another recovery during dispatch.
    recovery?.replacement = load;
    final open = request?.openPart;
    final restart =
        mode == PlexPartMode.restartSession && previous?.partIndex == partIndex
        ? previous?.session?.handle
        : null;
    load.readiness = open == null
        ? _dispatchNativeLoad(load, DirectPartLoad(media, request?.plexToken))
        : _openPart(load, open, nativeStop, mode, restart);
    unawaited(
      load.readiness.then(
        (_) {
          if (!_ownsLoad(load)) return;
          _displayMatching.ready(load.generation);
          if (displayHoldActive) notifyListeners();
        },
        onError: (Object _) {
          if (_ownsLoad(load)) _displayMatching.cancelLoad();
        },
      ),
    );
    return load;
  }

  Future<void> _openPart(
    _PlaybackLoad load,
    OpenPlexPart open,
    Future<void>? nativeStop,
    PlexPartMode mode,
    PlexSessionHandle? restart,
  ) async {
    await nativeStop;
    if (!_ownsLoad(load)) throw const _PlaybackSuperseded();
    final desktop = usesDesktopPlayback(defaultTargetPlatform);
    final requested = load.target ?? load.sessionTarget;
    final opening =
        (restart == null
                ? open(
                    load.partIndex,
                    requested,
                    load.cancellation,
                    desktop: desktop,
                    mediaCapabilities: player.mediaCapabilities,
                    mode: mode,
                    restarts: load.sessionRestarts,
                  )
                : restart.restartAt(
                    requested ?? Duration.zero,
                    load.cancellation,
                    restarts: load.sessionRestarts,
                  ))
            .then<PartLoad?>((part) {
              if (_ownsLoad(load)) return part;
              if (part is SessionPartLoad) unawaited(part.handle.stop());
              return null;
            });
    final part = await Future.any([
      opening,
      load.cancellation.cancelled.then<PartLoad?>((_) => null),
    ]);
    if (part == null || !_ownsLoad(load)) {
      if (part is SessionPartLoad) unawaited(part.handle.stop());
      throw const _PlaybackSuperseded();
    }
    if (part is SessionPartLoad) {
      load.sessionClock = PlexSessionClock(
        desktop: desktop,
        requested: requested ?? Duration.zero,
        offset: part.offset,
      );
      notifyListeners();
      // Submit the cover before the backend can render the initial frame.
      final scheduler = SchedulerBinding.instance;
      if (scheduler.framesEnabled) {
        await Future.any([scheduler.endOfFrame, load.cancellation.cancelled])
            .timeout(const Duration(milliseconds: 250), onTimeout: () {});
      }
    }
    if (!_ownsLoad(load)) {
      if (part is SessionPartLoad) unawaited(part.handle.stop());
      throw const _PlaybackSuperseded();
    }
    await _dispatchNativeLoad(load, part);
    if (!_ownsLoad(load)) return;
    final clock = load.sessionClock;
    if (clock == null) return;
    if (load.policyFailure != null) return;
    await clock.align(player, load.cancellation.cancelled);
    if (!_ownsLoad(load) || load.policyFailure != null) return;
    _recordSessionAlignment(clock);
    load.alignmentReleased = true;
    if (!_pauseRequested && !_displayMatching.takeOverPause()) {
      if (_status.state == PlayerState.paused) {
        _status = const PlayerStatus(
          state: PlayerState.ready,
          message: 'Ready',
        );
      }
      load.dispatchedToPlay = true;
      await player.play();
    }
    if (_ownsLoad(load)) notifyListeners();
  }

  Future<void> _dispatchNativeLoad(_PlaybackLoad load, PartLoad part) {
    load.part = part;
    _displayMatching.cancelLoad();
    _updateDisplaySession();
    final startPaused = _displayMatching.beginLoad(
      load.generation,
      load.startTarget,
      userPaused: _pauseRequested,
    );
    if (!_ownsLoad(load)) {
      return Future<void>.error(const _PlaybackSuperseded());
    }
    _telemetry = const PlayerTelemetry();
    _tracks = const [];
    _clearTrackSelection();
    _clearSubtitleCues();
    _subtitleCuesSuppressed = false;
    _sendSubtitlePresentation(beforeLoad: true);
    // Display/presentation updates above can synchronously publish a newer
    // authorization transition before the native load is dispatched.
    if (!_ownsLoad(load)) {
      return Future<void>.error(const _PlaybackSuperseded());
    }
    _nativeCleanupRequired = true;
    load.nativeDispatched = true;
    load.dispatchedToPlay = !startPaused && !sessionAlignmentHeld;
    final session = load.session;
    return Future<void>.sync(
      () => player.load(
        part.uri,
        plexToken: part is DirectPartLoad ? part.token : null,
        generation: load.generation,
        startPaused: !load.dispatchedToPlay,
        startPosition: session == null ? load.nativeStartPosition : null,
        kind: session == null ? LoadKind.direct : LoadKind.plexSession,
        sessionPlaylist: session?.playlist,
      ),
    );
  }

  void _recordSessionAlignment(PlexSessionClock clock) {
    if (!clock.loggedEstimate && clock.basis == 'estimated') {
      clock.loggedEstimate = true;
      lineup.diagnostics.add(DiagnosticEvent.plexSessionAlignment, {
        'positionBasis': 'estimated',
      });
    }
    final outcome = clock.outcome;
    final lead = clock.lead;
    if (outcome == null) return;
    if (clock.loggedAlignment) {
      if (!clock.loggedLead && lead != null) {
        clock.loggedLead = true;
        lineup.diagnostics.add(DiagnosticEvent.plexSessionAlignment, {
          'positionBasis': 'mapped',
          'leadMs': lead.inMilliseconds,
        });
      }
      return;
    }
    clock.loggedAlignment = true;
    clock.loggedLead = lead != null;
    lineup.diagnostics.add(DiagnosticEvent.plexSessionAlignment, {
      'positionBasis': clock.basis,
      'alignmentOutcome': outcome.name,
      'leadMs': lead?.inMilliseconds,
      'landingMs': clock.landingMs,
      'landingErrorMs': clock.landingError?.inMilliseconds,
    });
  }

  Future<LineupPlaybackRequest> _loadPlayback(
    _TuneLoad tuneLoad,
    LineupPlaybackRequest request, {
    Duration? initialPosition,
    bool allowShortDirectJoin = false,
  }) async {
    _partDurations
      ..clear()
      ..addEntries([
        for (var index = 0; index < request.parts.length; index++)
          if (request.parts[index].duration case final duration?)
            MapEntry(index, duration),
      ]);
    final target = initialPosition == null
        ? null
        : _partForPosition(request, initialPosition);
    final shortDirectJoin =
        allowShortDirectJoin &&
        target?.$1 == 0 &&
        initialPosition! <= const Duration(seconds: 2);
    return tuneLoad.waitFor(
      _loadPartAtPosition(
        request,
        target?.$1 ?? 0,
        shortDirectJoin ? null : target?.$2,
        sessionTarget: target?.$2,
        seekMode: SeekMode.keyframes,
      ),
    );
  }

  Future<LineupPlaybackRequest?> _loadPartAtPosition(
    LineupPlaybackRequest request,
    int partIndex,
    Duration? position, {
    Duration? sessionTarget,
    SeekMode seekMode = SeekMode.exact,
    bool authorizationRetried = false,
    _LoadRecovery? recovery,
    _SessionSeek? sessionSeek,
    PlexPartMode mode = PlexPartMode.automatic,
    int sessionRestarts = 0,
  }) {
    if (recovery == null) _invalidateLoadRecovery();
    final previous = _activeLoad;
    final seek = recovery == null ? sessionSeek : _sessionSeek;
    final load = _startLoad(
      request.parts[partIndex].uri,
      request: request,
      recovery: recovery,
      partIndex: partIndex,
      target: position,
      sessionTarget: sessionTarget,
      seekMode: seekMode,
      authorizationRetried: authorizationRetried,
      mode: mode,
      sessionRestarts: sessionRestarts,
    );
    // A recovery can replace the load while the seek is still pending.
    // Transfer only the current intent owned by the load being replaced.
    if (seek != null &&
        identical(_sessionSeek, seek) &&
        identical(seek.load, previous) &&
        _ownsLoad(load)) {
      seek.load = load;
    }
    final operation = _completePartLoad(load);
    load.operation = operation;
    return operation;
  }

  bool _ownsLoad(_PlaybackLoad load) =>
      !_disposed &&
      !_backgroundSuspended &&
      !_authorizationPlaybackBlocked &&
      load.tuneGeneration == _tuneGeneration &&
      identical(_activeLoad, load);

  Future<LineupPlaybackRequest?> _completePartLoad(
    _PlaybackLoad load, {
    Duration? Function()? scheduledTarget,
  }) async {
    try {
      Object? failure;
      StackTrace? failureStack;
      try {
        await load.readiness;
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
      }
      final recovery = load.recovery;
      if (recovery != null) {
        return await _completeLoadRecovery(recovery);
      }
      if (!_ownsLoad(load)) return null;
      if (load.policyFailure case final policyFailure?) throw policyFailure;
      if (failure != null) {
        Error.throwWithStackTrace(failure, failureStack!);
      }
      while (load.target != null && load.session == null) {
        var target = load.target!;
        final mode = load.seekMode;
        var scheduledCorrection = false;
        if (mode == SeekMode.keyframes && scheduledTarget != null) {
          final refreshed = scheduledTarget();
          if (refreshed == null) {
            if (load.target == target && load.seekMode == mode) {
              load.target = null;
            }
            break;
          }
          target = refreshed;
          load.target = target;
          scheduledCorrection = true;
        }
        // The initial join belongs to native load options. Readiness/status
        // can overwrite resumePosition; it must not decide seek ownership.
        // Exact overrides still dispatch even at the same numeric target.
        if (scheduledCorrection ||
            mode == SeekMode.exact ||
            target != load.nativeStartPosition) {
          try {
            await player.seek(target, mode: mode);
          } catch (_) {
            if (load.recovery case final recovery?) {
              return await _completeLoadRecovery(recovery);
            }
            rethrow;
          }
        }
        if (load.recovery case final recovery?) {
          return await _completeLoadRecovery(recovery);
        }
        if (!_ownsLoad(load)) return null;
        // Command acceptance is resume intent, not an observed landing.
        load.resumePosition = target;
        if (load.target == target && load.seekMode == mode) load.target = null;
      }
      if (load.session != null) load.target = null;
      return load.request;
    } catch (error) {
      final recovery = load.recovery;
      final ownsFailure = recovery == null
          ? _ownsLoad(load)
          : _ownsRecoveryChain(recovery);
      if (!ownsFailure) return null;
      // Replacement failures propagate to the original recovery, even when
      // the replacement reused the active request for a session restart.
      final root = _loadRecovery?.root;
      if (root != null && !identical(root.rejected, load)) rethrow;
      if (identical(_active?.request, load.request)) {
        _reportUnexpectedPlaybackFailure(
          error,
          'while completing a playback part load',
        );
        await _failTransition(error, load.tuneGeneration);
        return null;
      }
      rethrow;
    } finally {
      load.pending = false;
      if (_pendingExplicitSeekGeneration != _seekGeneration) {
        load.seekMode = SeekMode.keyframes;
      }
    }
  }

  bool _claimReactiveFallback() {
    final program = _resolvingProgram ?? _active?.program;
    if (program == null) return false;
    final now = _clock();
    final occurrence = program.id;
    _reactiveFallbackOccurrences.removeWhere(
      (id, end) => id != occurrence && end.isBefore(now),
    );
    if (_reactiveFallbackOccurrences.containsKey(occurrence)) return false;
    _reactiveFallbackOccurrences[occurrence] = program.scheduled.end;
    return true;
  }

  void _startLoadRecovery(
    _PlaybackLoad load,
    LineupPlaybackRequest request,
    Future<LineupPlaybackRequest> replacement, {
    PlexPartMode mode = PlexPartMode.automatic,
    int sessionRestarts = 0,
  }) {
    if (resumeOnInactive && _status.state == PlayerState.error) {
      _status = const PlayerStatus(
        state: PlayerState.loading,
        message: 'Preparing playback',
      );
    }
    final current = _loadRecovery;
    final recovery = _LoadRecovery(
      load,
      mode,
      parent: load.pending && identical(current?.replacement, load)
          ? current
          : null,
    );
    _loadRecovery = recovery;
    load.recovery = recovery;
    recovery.result = _recoverLoad(
      recovery,
      identical(recovery.root, recovery) &&
          identical(request, _active?.request),
      load.target ?? load.resumePosition,
      replacement,
      sessionRestarts: sessionRestarts,
    );
    if (load.pending) {
      // Recovery can fail before readiness settles. Observe it now;
      // _completePartLoad still awaits and handles the same result.
      recovery.result.ignore();
    } else {
      unawaited(_settleActiveLoadRecovery(recovery));
    }
    if (_awaitingRecovery || mode == PlexPartMode.restartSession) {
      notifyListeners();
    }
  }

  Future<LineupPlaybackRequest> _completeLoadRecovery(
    _LoadRecovery recovery,
  ) async {
    final next = await recovery.result;
    if (!_disposed && recovery.rejected.tuneGeneration == _tuneGeneration) {
      _clearLoadRecovery(recovery);
    }
    return next;
  }

  Future<LineupPlaybackRequest> _recoverLoad(
    _LoadRecovery recovery,
    bool wasActive,
    Duration localPosition,
    Future<LineupPlaybackRequest> replacement, {
    required int sessionRestarts,
  }) async {
    final rejected = recovery.rejected;
    final next = await replacement;
    if (!_ownsLoad(rejected) ||
        !identical(_loadRecovery, recovery) ||
        (wasActive && !identical(_active?.request, rejected.request))) {
      throw const _PlaybackSuperseded();
    }
    final loaded = await _loadPartAtPosition(
      next,
      rejected.partIndex.clamp(0, next.parts.length - 1),
      rejected.target ?? localPosition,
      seekMode: rejected.target != null ? rejected.seekMode : recovery.seekMode,
      authorizationRetried: true,
      recovery: recovery,
      mode: recovery.mode,
      sessionRestarts: sessionRestarts,
    );
    if (loaded == null ||
        !_ownsRecoveryChain(recovery) ||
        (wasActive && !identical(_active?.request, rejected.request))) {
      throw const _PlaybackSuperseded();
    }
    if (wasActive) _replaceActiveRequest(loaded);
    return loaded;
  }

  static bool _isAuthorizationFailure(PlayerStatus status) =>
      status.failureCode == 'http_error' &&
      (status.httpStatus == 401 || status.httpStatus == 403);

  Future<LineupPlaybackRequest>? _loadRecoveryFor(
    LineupPlaybackRequest request,
    int generation,
  ) {
    final recovery = _loadRecovery;
    return recovery != null &&
            identical(request, recovery.rejected.request) &&
            generation == recovery.rejected.generation
        ? recovery.result
        : null;
  }

  void _clearLoadRecovery(_LoadRecovery recovery) {
    if (identical(_loadRecovery?.root, recovery)) {
      _invalidateLoadRecovery();
    }
  }

  void _invalidateLoadRecovery() {
    _loadRecovery = null;
  }

  Future<void> _settleActiveLoadRecovery(_LoadRecovery recovery) async {
    Future<void> fail(Object error) async {
      if (!_ownsLoadRecoveryFailure(recovery)) return;
      await _failTransition(error, recovery.rejected.tuneGeneration);
    }

    try {
      await recovery.result;
      _clearLoadRecovery(recovery);
      if (!_disposed) notifyListeners();
    } on _PlaybackSuperseded catch (error) {
      await fail(error);
    } catch (error) {
      if (_ownsLoadRecoveryFailure(recovery)) {
        _reportUnexpectedPlaybackFailure(
          error,
          recovery.mode == PlexPartMode.automatic
              ? 'while recovering playback authorization'
              : 'while recovering a Plex session',
        );
      }
      await fail(error);
    }
  }

  bool _ownsRecoveryChain(_LoadRecovery recovery) {
    final current = _loadRecovery;
    return current != null &&
        identical(current.root, recovery.root) &&
        _ownsLoad(current.replacement ?? current.rejected);
  }

  bool _ownsLoadRecoveryFailure(_LoadRecovery recovery) =>
      identical(_active?.request, recovery.rejected.request) &&
      _ownsRecoveryChain(recovery);

  bool _usesAggregateCoordinates(LineupPlaybackRequest request) =>
      request.parts.length == _partDurations.length &&
      request.parts.asMap().keys.every(_partDurations.containsKey);

  Duration? _partOffset(int partIndex) {
    var offset = Duration.zero;
    for (var index = 0; index < partIndex; index++) {
      final duration = _partDurations[index];
      if (duration == null) return null;
      offset += duration;
    }
    return offset;
  }

  (int, Duration)? _partForPosition(
    LineupPlaybackRequest request,
    Duration position,
  ) {
    var remaining = position < Duration.zero ? Duration.zero : position;
    for (var index = 0; index < request.parts.length; index++) {
      final duration = _partDurations[index];
      if (index == request.parts.length - 1) {
        return (
          index,
          duration != null && remaining > duration ? duration : remaining,
        );
      }
      if (duration == null) return null;
      if (remaining < duration) return (index, remaining);
      remaining -= duration;
    }
    return null;
  }

  (int, Duration)? _interactivePartForPosition(
    LineupPlaybackRequest request,
    Duration position,
  ) {
    if (_usesAggregateCoordinates(request)) {
      return _partForPosition(request, position);
    }
    final load = _activeLoad;
    if (load == null ||
        load.request == null ||
        load.tuneGeneration != _tuneGeneration) {
      return null;
    }
    return (
      load.partIndex,
      position < Duration.zero ? Duration.zero : position,
    );
  }

  Future<void> _advancePart(
    LineupPlaybackRequest request,
    int completedGeneration,
  ) async {
    final tuneGeneration = _tuneGeneration;
    if (_disposed ||
        !identical(_active?.request, request) ||
        _activeLoadGeneration != completedGeneration) {
      if (_advancingGeneration == completedGeneration) {
        _advancingGeneration = null;
      }
      return;
    }
    if (_activePartIndex == request.parts.length - 1) {
      final ended = _active?.program;
      final channelId = _active?.channel?.id;
      if (ended != null && channelId != null) {
        await _tune(channelId, endedProgram: ended);
      } else {
        _retireEndedPlayback();
      }
      return;
    }
    await _loadPartAtPosition(
      request,
      _activePartIndex + 1,
      null,
      seekMode: _activeLoad?.seekMode ?? SeekMode.keyframes,
    );
    if (_advancingGeneration == completedGeneration) {
      _advancingGeneration = null;
    }
    if (!_disposed && tuneGeneration == _tuneGeneration) notifyListeners();
  }

  void _retireEndedPlayback() {
    if (_activeLoad?.session != null) {
      unawaited(_stopQuietly());
    } else {
      _retirePlaybackIntent();
    }
    _cancelOverlayTimer();
    if (_overlay != PlayerOverlay.error) _presentOverlay(PlayerOverlay.none);
    notifyListeners();
  }

  Future<void> _failPrematureEnd(int generation) {
    _status = const PlayerStatus(
      state: PlayerState.error,
      message: 'Playback error',
      recoverable: true,
      failureCode: 'premature_end',
    );
    return _failTransition(
      const PlayerUnavailable('Premature end', failureCode: 'premature_end'),
      generation,
    );
  }

  Future<void> _failTransition(Object error, int tuneGeneration) async {
    if (_disposed || tuneGeneration != _tuneGeneration) return;
    _resumeAfterBackground = false;
    final failedProgram = _resolvingProgram ?? _active?.program;
    final nativeStop = _beginNativeStop();
    _invalidateLoadRecovery();
    if (nativeStop != null) {
      try {
        await nativeStop;
      } catch (_) {}
    }
    if (_disposed || tuneGeneration != _tuneGeneration) return;
    _tuning = false;
    _recordPlaybackFailure(error);
    _setFailureCause(_failureCauseFor(error), program: failedProgram);
    _canRetry = true;
    _setOverlay(PlayerOverlay.error, timed: false);
  }

  Future<void> previousChannel() => _tuneOffset(-1);
  Future<void> nextChannel() => _tuneOffset(1);

  Future<void> _tuneOffset(int offset) async {
    final channels = _indexedChannels;
    if (channels.isEmpty) return;
    if (_disposed) return;
    final target =
        _requestedPresentationChannelId ??
        (_tuning ? _retryChannelId : null) ??
        lineup.currentChannelId;
    final index = _channelIndexById[target] ?? 0;
    final next = (index + offset) % channels.length;
    await _tune(channels[next].id, channelStep: true);
  }

  void _cancelPendingChannelStep({bool clearTarget = true}) {
    _channelStepTimer?.cancel();
    _channelStepTimer = null;
    _channelStepCompletion?.complete(false);
    _channelStepCompletion = null;
    if (clearTarget) {
      _channelStepTargetId = null;
      _channelStepWindowTimer?.cancel();
      _channelStepWindowTimer = null;
    }
  }

  Future<void> togglePlayback() {
    return playbackToggleWillPause ? pause() : play();
  }

  Future<void> play() => _setPlaybackPaused(false);

  Future<void> pause() => _setPlaybackPaused(true);

  // Only a confirmed viewer or timer stop replaces the failure slate.
  // Background cleanup and authorization fences retain their own outcomes.
  void _clearStoppedFailure() {
    if (!controlsHandheldPresentation || _authorizationPlaybackBlocked) return;
    _error = null;
    _retryChannelId = null;
    if (_overlay == PlayerOverlay.error) _presentOverlay(PlayerOverlay.none);
  }

  Future<void> stop() => _stop();

  Future<void> _stop({bool forBackground = false}) async {
    final keepIdle =
        forBackground &&
        _status.state == PlayerState.idle &&
        !hasPlaybackIntent;
    _subtitleCuesSuppressed = true;
    _clearSubtitleCues();
    if (!forBackground) _resumeAfterBackground = false;
    _cancelPendingChannelStep();
    if (forBackground) {
      // Keep the absolute sleep deadline: returning after expiry cannot revive
      // playback, and a non-expired timer is rearmed on foreground return.
      _sleepTimer?.cancel();
      _sleepTimer = null;
    } else {
      _clearSleepTimer();
    }
    final generation = _nextTuneGeneration();
    ++_controlGeneration;
    _tuning = false;
    _canRetry = false;
    _invalidateLoadRecovery();
    final session = _activeLoad?.session;
    final nativeStop = _beginNativeStop(
      force: !forBackground || hasPlaybackIntent,
    );
    if (_overlay == PlayerOverlay.programInfo ||
        (!forBackground && _handheldPickerOpen)) {
      _cancelOverlayTimer();
      _presentOverlay(PlayerOverlay.none);
    }
    if (!_disposed) notifyListeners();
    final operation = _tuneOperations.then((_) async {
      if (nativeStop != null) {
        try {
          await nativeStop;
        } catch (_) {
          if (_disposed || generation != _tuneGeneration) return;
          rethrow;
        }
      }
      if (_disposed || generation != _tuneGeneration) return;
      if (!forBackground) _clearStoppedFailure();
      if (!keepIdle) {
        _status = const PlayerStatus(
          state: PlayerState.stopped,
          message: 'Stopped',
        );
      }
      notifyListeners();
    });
    _tuneOperations = operation.catchError((_) {});
    try {
      await operation;
    } finally {
      await session?.handle.stop();
    }
  }

  Future<void> requestStop() async {
    final replaceNowPlaying = _overlay == PlayerOverlay.nowPlaying;
    final nowPlayingGeneration = _overlayPresentationGeneration;
    try {
      await stop();
      if (!_disposed &&
          replaceNowPlaying &&
          _overlay == PlayerOverlay.nowPlaying &&
          _overlayPresentationGeneration == nowPlayingGeneration) {
        _publishPlaybackControls();
      }
    } catch (error) {
      if (_disposed) return;
      _reportStopFailure(error);
    }
  }

  void _reportStopFailure(Object error) {
    _recordPlaybackFailure(error);
    if (controlsHandheldPresentation && _authorizationPlaybackBlocked) {
      _restoreAuthorizationStopError();
      notifyListeners();
      return;
    }
    _setStopFailure();
    _setOverlay(PlayerOverlay.error, timed: false);
  }

  void _setStopFailure() {
    _canRetry =
        _retryChannelId != null &&
        (!controlsHandheldPresentation ||
            _channelIndexById.containsKey(_retryChannelId));
    _error = controlsHandheldPresentation && !_canRetry
        ? 'Playback could not be stopped.'
        : 'Playback could not be stopped. Retry or choose another channel.';
  }

  Future<bool> logout() => _transitionAuthorization(lineup.logout);

  Future<bool> selectProfile(PlexHomeUser profile, {String? pin}) =>
      _transitionAuthorization(() => lineup.selectProfile(profile, pin: pin));

  Future<bool> selectServer(PlexServer server) =>
      _transitionAuthorization(() async {
        await lineup.selectServer(server);
        return lineup.server?.id == server.id && lineup.error == null;
      });

  Future<bool> _transitionAuthorization(Future<bool> Function() mutate) async {
    if (_disposed || _authorizationTransitionPending) return false;
    // Retire every playback entry point synchronously, before stop or UI
    // notifications can reenter. Failed stop keeps this admission fence closed.
    _authorizationTransitionPending = true;
    _tuneHistory = null;
    _authorizationStopUnconfirmed = true;
    _authorizationTransitionError = null;
    _subtitleCuesSuppressed = true;
    _clearSubtitleCues();
    _resumeAfterBackground = false;
    _nextTuneGeneration();
    ++_controlGeneration;
    ++_seekGeneration;
    _tuning = false;
    _canRetry = false;
    _invalidateLoadRecovery();
    _resetScopeState();
    final nativeStop = _beginNativeStop(force: true)!;
    // Presentation cleanup cannot establish or invalidate media cessation.
    _queueFullscreenReset();
    notifyListeners();
    try {
      try {
        await nativeStop;
      } catch (error) {
        if (_disposed) return false;
        _recordPlaybackFailure(error, operation: 'authorization_stop');
        _authorizationTransitionError = 'Playback could not be stopped. Retry or exit Lineup before continuing.';
        _restoreAuthorizationStopError();
        return false;
      }
      if (_disposed) return false;
      _authorizationStopUnconfirmed = false;
      _status = const PlayerStatus(
        state: PlayerState.stopped,
        message: 'Stopped',
      );
      _telemetry = const PlayerTelemetry();
      _tracks = const [];
      notifyListeners();
      if (_disposed) return false;
      return await mutate();
    } finally {
      _authorizationTransitionPending = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> seekBy(Duration offset) {
    final seek = _sessionSeek;
    final load = _activeLoad;
    var base = _position;
    if (load != null && _ownsLoad(load)) {
      final clock = load.sessionClock;
      if (seek != null && identical(seek.load, load)) {
        base = seek.position;
      } else if (clock != null) {
        base = clock.seekBase(alignmentHeld: sessionAlignmentHeld);
        final playback = load.request;
        if (playback != null && _usesAggregateCoordinates(playback)) {
          base += _partOffset(load.partIndex)!;
        }
      }
    }
    final requested = base + offset;
    final target = requested < Duration.zero
        ? Duration.zero
        : _duration > Duration.zero && requested > _duration
        ? _duration
        : requested;
    return seekTo(target);
  }

  // A replacement seek retires the recovery chain. Transfer only the
  // request already installed on its owned load, before dispatch can fail.
  void _adoptRecoveredRequestForSeek(_PlaybackLoad load) {
    final recovery = _loadRecovery;
    final request = load.request;
    final active = _active;
    if (recovery == null ||
        request == null ||
        active == null ||
        _preparingTuneLoad != null ||
        !identical(active.request, recovery.root.rejected.request) ||
        recovery.root.rejected.tuneGeneration != load.tuneGeneration ||
        !identical(recovery.replacement ?? recovery.rejected, load) ||
        !_ownsLoad(load)) {
      return;
    }
    active.request = request;
  }

  Future<void> seekTo(Duration position) async {
    if (_authorizationPlaybackBlocked) return;
    final seekGeneration = ++_seekGeneration;
    _pendingExplicitSeekGeneration = seekGeneration;
    final tuneGeneration = _tuneGeneration;
    final load = _activeLoad;
    final playback =
        load != null && load.pending && load.tuneGeneration == tuneGeneration
        ? load.request ?? _active?.request
        : _active?.request;
    final target = playback == null
        ? null
        : _interactivePartForPosition(playback, position);
    void fail(Object error) {
      if (_ownsSeek(seekGeneration, tuneGeneration)) {
        _publishControlFailure('seek', error);
      }
      return;
    }

    try {
      if (playback != null && target != null && load != null) {
        if (load.session != null ||
            (load.part == null && playback.openPart != null)) {
          await _queueSessionSeek(playback, target, position, load);
          return;
        }
        load.seekMode = SeekMode.exact;
        if (target.$1 != load.partIndex) {
          _adoptRecoveredRequestForSeek(load);
          var operation = _loadPartAtPosition(playback, target.$1, target.$2);
          final tuneLoad = _preparingTuneLoad;
          if (tuneLoad != null &&
              tuneLoad.generation == tuneGeneration &&
              _ownsSeek(seekGeneration, tuneGeneration)) {
            operation = tuneLoad.adopt(operation);
          }
          if (await operation == null) return;
        } else if (load.pending || _loadRecovery != null) {
          load.target = target.$2;
          final operation = load.pending
              ? load.operation
              : _loadRecovery?.result;
          if (operation != null) {
            final ownedByTuneOrRecovery =
                _preparingTuneLoad?.generation == load.tuneGeneration ||
                load.recovery != null ||
                identical(_loadRecovery?.replacement, load);
            final completion = ownedByTuneOrRecovery
                ? _observeLoadForSeek(operation)
                : operation;
            if (await completion == null) return;
          }
        } else {
          load.target = target.$2;
          await player.seek(target.$2);
        }
      } else {
        await player.seek(target?.$2 ?? position);
      }
    } on _PlaybackSuperseded catch (error) {
      fail(error);
      return;
    } catch (error) {
      if (_ownsSeek(seekGeneration, tuneGeneration)) {
        _reportUnexpectedPlaybackFailure(error, 'while seeking playback');
      }
      fail(error);
      return;
    } finally {
      if (_pendingExplicitSeekGeneration == seekGeneration) {
        _pendingExplicitSeekGeneration = null;
        final current = _activeLoad;
        if (_ownsSeek(seekGeneration, tuneGeneration) &&
            current != null &&
            !current.pending) {
          current.seekMode = SeekMode.keyframes;
          if (identical(current, load)) current.target = null;
        }
      }
    }
    if (!_ownsSeek(seekGeneration, tuneGeneration)) return;
    if (load != null && _ownsLoad(load)) {
      load.resumePosition = target?.$2 ?? position;
    }
    _publishPlaybackControls();
  }

  Future<void> _queueSessionSeek(
    LineupPlaybackRequest request,
    (int, Duration) target,
    Duration programPosition,
    _PlaybackLoad load,
  ) {
    _cancelSessionSeek();
    final seek = _sessionSeek = _SessionSeek(programPosition, load);
    seek.debounce = Timer(const Duration(milliseconds: 400), () async {
      seek.debounce = null;
      try {
        final current = seek.load;
        if (!_ownsLoad(current)) return;
        _adoptRecoveredRequestForSeek(current);
        var operation = _loadPartAtPosition(
          current.request ?? request,
          target.$1,
          target.$2,
          sessionSeek: seek,
          mode: current.session == null
              ? PlexPartMode.automatic
              : PlexPartMode.restartSession,
        );
        final tune = _preparingTuneLoad;
        if (tune?.generation == current.tuneGeneration) {
          operation = tune!.adopt(operation);
        }
        if (await operation != null &&
            identical(_sessionSeek, seek) &&
            current.tuneGeneration == _tuneGeneration) {
          _sessionSeek = null;
          _publishPlaybackControls();
        }
      } catch (error, stack) {
        seek.completion.completeError(error, stack);
      } finally {
        if (identical(_sessionSeek, seek)) _sessionSeek = null;
        if (!seek.completion.isCompleted) seek.completion.complete();
      }
    });
    return seek.completion.future;
  }

  void _cancelSessionSeek() {
    final seek = _sessionSeek;
    _sessionSeek = null;
    if (seek?.debounce case final timer?) {
      timer.cancel();
      seek!.completion.complete();
    }
  }

  Future<void> selectTrack(PlayerTrackType type, int? id) async {
    final subtitleSelection = type == PlayerTrackType.subtitle
        ? ++_subtitleSelectionGeneration
        : null;
    if (subtitleSelection != null) {
      _subtitleCuesSuppressed =
          id == null ||
          !_tracks.any((t) => t.type == PlayerTrackType.subtitle && t.selected);
      _clearSubtitleCues();
    }
    final tuneGeneration = _tuneGeneration;
    final loadGeneration = _activeLoadGeneration;
    final selection = _TrackConfirmation(type: type, id: id);
    // A genuine no-op may never emit a track update. During a reversal the
    // same cached snapshot predates the intervening request.
    selection.observed =
        _trackConfirmation.type == null && selection.matches(_tracks);
    _trackConfirmation.timer?.cancel();
    _trackConfirmation = selection;
    bool ownsSelection() =>
        !_disposed &&
        identical(_trackConfirmation, selection) &&
        tuneGeneration == _tuneGeneration &&
        loadGeneration == _activeLoadGeneration;
    notifyListeners();
    try {
      await player.selectTrack(type, id);
      if (!ownsSelection()) return;
      if (selection.observed) {
        _clearTrackSelection();
        notifyListeners();
        return;
      }
      selection.timer = Timer(_trackConfirmationTimeout, () {
        if (!ownsSelection()) return;
        // A coalesced reversal can leave the selection unchanged without
        // confirming it. End the wait quietly if the snapshot still matches.
        if (selection.matches(_tracks)) {
          _clearTrackSelection();
          notifyListeners();
          return;
        }
        _clearTrackSelection(error: 'Could not change this track. Try again.');
        _recordPlaybackFailure(
          const PlayerUnavailable(
            'Track selection confirmation timed out.',
            failureCode: 'wait_timeout',
          ),
          operation: type == PlayerTrackType.audio
              ? 'audio_track'
              : 'subtitle_track',
        );
        notifyListeners();
      });
    } catch (error) {
      if (subtitleSelection != null &&
          subtitleSelection == _subtitleSelectionGeneration &&
          !_disposed &&
          tuneGeneration == _tuneGeneration &&
          loadGeneration == _activeLoadGeneration &&
          !const {
            PlayerState.error,
            PlayerState.ended,
            PlayerState.stopped,
          }.contains(_status.state)) {
        _subtitleCuesSuppressed = !_tracks.any(
          (t) => t.type == PlayerTrackType.subtitle && t.selected,
        );
        _receiveSubtitleCues();
      }

      if (ownsSelection()) {
        _clearTrackSelection(error: 'Could not change this track. Try again.');
        _recordPlaybackFailure(
          error,
          operation: type == PlayerTrackType.audio
              ? 'audio_track'
              : 'subtitle_track',
        );
        notifyListeners();
      }
    }
  }

  void _clearTrackSelection({String? error}) {
    _trackConfirmation.timer?.cancel();
    _trackConfirmation = _TrackConfirmation(error: error);
  }

  void _observeFullscreen(bool observed) {
    if (_disposed) return;
    // Even an unchanged observation can supersede a pending opposite request.
    ++_fullscreenObservationRevision;
    if (_fullscreen == observed) return;
    _fullscreen = observed;
    notifyListeners();
  }

  Future<void> toggleFullscreen() => _queueFullscreen();

  Future<void> exitFullscreen() => _queueFullscreen(exitOnly: true);

  Future<void> _queueFullscreen({bool exitOnly = false}) {
    final mode = player.capabilities.fullscreen;
    if (mode == PlayerFullscreenMode.fixed) return Future.value();
    if (_usesHandheldPresentation) {
      final next = !exitOnly && !_handheldFullscreenRequested;
      if (_handheldFullscreenRequested != next) {
        _handheldFullscreenRequested = next;
        notifyListeners();
      }
      return Future.value();
    }
    final controlGeneration = ++_controlGeneration;
    final tuneGeneration = _tuneGeneration;
    final epoch = _fullscreenEpoch;
    final operation = _fullscreenOperations.then((_) async {
      if (_disposed || epoch != _fullscreenEpoch) return;
      if (exitOnly && !_fullscreen) return;
      final next = exitOnly ? false : !_fullscreen;
      final observation = _fullscreenObservationRevision;
      try {
        await player.setFullscreen(next);
      } catch (error) {
        if (epoch == _fullscreenEpoch &&
            observation == _fullscreenObservationRevision &&
            _ownsPlaybackControl(controlGeneration, tuneGeneration)) {
          _publishControlFailure('fullscreen', error);
        }
        return;
      }
      if (_disposed ||
          mode == PlayerFullscreenMode.systemBars ||
          epoch != _fullscreenEpoch ||
          observation != _fullscreenObservationRevision) {
        return;
      }
      _fullscreen = next;
      notifyListeners();
    });
    _fullscreenOperations = operation.catchError((_) {});
    return operation;
  }

  Future<void> _setPlaybackPaused(bool paused) async {
    if (_authorizationPlaybackBlocked) return;
    if (_disposed || _backgroundSuspended) return;
    final intentRevision = ++_playbackIntentRevision;
    final controlGeneration = ++_controlGeneration;
    final tuneGeneration = _tuneGeneration;
    final load = _activeLoad;
    final awaitingDispatch = _awaitingDispatch;
    final awaitingPart = load != null && load.part == null;
    final wasUserPaused = _userPaused;
    final wasOutsidePaused = _outsidePaused;
    _userPaused = paused;
    if (paused) {
      _outsidePaused = false;
      ++_pauseIntentRevision;
      _displayMatching.userPause();
    } else {
      _displayMatching.userPlay();
    }
    bool current() =>
        !_disposed &&
        intentRevision == _playbackIntentRevision &&
        tuneGeneration == _tuneGeneration &&
        identical(load, _activeLoad);
    if (resumeOnInactive && (awaitingDispatch || load?.pending == true)) {
      notifyListeners();
    }
    if (!paused && await _expireSleepIfNeeded()) return;
    if (!current()) return;
    if (!paused && _outsidePaused) {
      _outsidePaused = false;
      final channelId = _tuning ? _retryChannelId : _active?.channel?.id;
      if (channelId != null) {
        await _tune(channelId, fromResume: true);
        return;
      }
    }
    if (!awaitingPart && sessionAlignmentHeld) return;
    // Until a part is chosen, dispatch and session alignment consume the
    // latest intent. Waiting here could replay it over a display hold.
    if (!awaitingDispatch && !awaitingPart) {
      // Load applies its captured pause flag on the native worker. A control
      // must follow it, and only the latest intent may survive this wait.
      if (load != null) {
        try {
          await load.readiness;
        } catch (_) {
          // The tune or recovery owns load failure. No control was sent.
          return;
        }
      }
      if (!current() || _awaitingRecovery) return;
      try {
        await (paused ? player.pause() : player.play());
      } catch (error) {
        if (current() &&
            _ownsPlaybackControl(controlGeneration, tuneGeneration)) {
          if (resumeOnInactive) {
            _userPaused = wasUserPaused;
            _outsidePaused = wasOutsidePaused;
          }
          _publishControlFailure(paused ? 'pause' : 'play', error);
        }
        return;
      }
    }
    if (current() && _ownsPlaybackControl(controlGeneration, tuneGeneration)) {
      if (_overlay != PlayerOverlay.programInfo) _publishPlaybackControls();
    }
  }

  bool _ownsPlaybackControl(int controlGeneration, int tuneGeneration) =>
      !_disposed &&
      !_backgroundSuspended &&
      controlGeneration == _controlGeneration &&
      tuneGeneration == _tuneGeneration;

  bool _ownsSeek(int seekGeneration, int tuneGeneration) =>
      !_disposed &&
      !_backgroundSuspended &&
      seekGeneration == _seekGeneration &&
      tuneGeneration == _tuneGeneration;

  void _publishControlFailure(String operation, Object error) {
    _recordPlaybackFailure(error, operation: operation);
    _showNotice('Playback controls are temporarily unavailable. Try again.');
  }

  // Owning a completed playback command does not confer ownership of
  // the viewer's current picker. Still publish the updated player state.
  void _publishPlaybackControls() {
    if (_handheldPickerOpen) {
      notifyListeners();
    } else {
      showOsd();
    }
  }

  void showOsd() {
    _sleepPickerOpen = false;
    _setOverlay(PlayerOverlay.osd);
  }

  void showNowPlaying() {
    if (currentProgram == null) return;
    _setOverlay(PlayerOverlay.nowPlaying, timed: false);
  }

  void showProgramInfo() {
    if (_overlay != PlayerOverlay.nowPlaying || currentProgram == null) return;
    _setOverlay(PlayerOverlay.programInfo, timed: false);
  }

  void showMiniGuide() {
    _miniGuideChannelId = currentChannel?.id ?? lineup.channels.firstOrNull?.id;
    if (!controlsHandheldPresentation) {
      final selected = miniGuideChannelIndex;
      _miniGuideWindowStart = _indexedChannels.length <= 5 || selected < 0
          ? 0
          : (selected - 2 + _indexedChannels.length) % _indexedChannels.length;
      _requestMiniGuideRows();
    }
    _setOverlay(PlayerOverlay.miniGuide, timed: false);
  }

  void showFullGuide() {
    if (_failedGuideProgram case final failed?) {
      if (!guide.isInspecting(failed) ||
          guide.repairFailedTuneInspection(failed)) {
        _failedGuideProgram = null;
      }
    }
    final selected = miniGuideChannelId;
    if (_overlay == PlayerOverlay.miniGuide && selected != null) {
      final target = guide.channels.indexWhere(
        (channel) => channel.id == selected,
      );
      if (target >= 0) guide.moveVertical(target - guide.focusedChannelIndex);
    }
    _setOverlay(PlayerOverlay.fullGuide, timed: false);
  }

  void showSleepTimer() {
    if (_overlay != PlayerOverlay.osd) {
      _setOverlay(PlayerOverlay.osd, timed: false);
    } else {
      _cancelOverlayTimer();
    }
    _sleepPickerOpen = true;
    notifyListeners();
  }

  void showTracks(PlayerTrackType type) {
    if (_overlay != PlayerOverlay.none &&
        _overlay != PlayerOverlay.osd &&
        _overlay != PlayerOverlay.nowPlaying) {
      return;
    }
    if (type != PlayerTrackType.subtitle &&
        !_tracks.any((track) => track.type == type)) {
      return;
    }
    _setOverlay(
      type == PlayerTrackType.audio
          ? PlayerOverlay.audioTracks
          : PlayerOverlay.subtitleTracks,
      timed: false,
    );
  }

  void moveMiniGuide(int offset) {
    final channels = _indexedChannels;
    if (channels.isEmpty) return;
    final index = _channelIndexById[miniGuideChannelId] ?? 0;
    final raw = (index < 0 ? 0 : index) + offset;
    final next = ((raw % channels.length) + channels.length) % channels.length;
    _miniGuideChannelId = channels[next].id;
    if (!controlsHandheldPresentation) {
      if (!miniGuideChannels.any(
        (channel) => channel.id == _miniGuideChannelId,
      )) {
        _miniGuideWindowStart = (next - 2 + channels.length) % channels.length;
      }
      _requestMiniGuideRows();
    }
    _setOverlay(PlayerOverlay.miniGuide, timed: false);
  }

  void focusMiniGuideChannel(String channelId) {
    if (!_channelIndexById.containsKey(channelId)) return;
    _miniGuideChannelId = channelId;
    if (!controlsHandheldPresentation) _requestMiniGuideRows();
    _setOverlay(PlayerOverlay.miniGuide, timed: false);
  }

  Future<void> tuneMiniGuideSelection() async {
    final id = miniGuideChannelId;
    if (id != null) await tune(id);
  }

  void closeOverlay() {
    if (_overlay == PlayerOverlay.programInfo) {
      currentProgram == null ? showOsd() : showNowPlaying();
      return;
    }
    if (_overlay == PlayerOverlay.channelNumber) {
      _numberTimer?.cancel();
      _numberTimer = null;
      _channelNumber = '';
    }
    if (_sleepPickerOpen) {
      closeSleepPicker();
      return;
    }
    if (_overlay == PlayerOverlay.audioTracks ||
        _overlay == PlayerOverlay.subtitleTracks) {
      showOsd();
      return;
    }
    _cancelOverlayTimer();
    _presentOverlay(PlayerOverlay.none);
    notifyListeners();
  }

  /// Closes the current overlay and any parent overlay to show the picture.
  void returnToPicture() {
    closeSleepPicker();
    // Closing a reader normally returns to its parent overlay.
    switch (overlay) {
      case PlayerOverlay.programInfo ||
          PlayerOverlay.audioTracks ||
          PlayerOverlay.subtitleTracks:
        closeOverlay();
      default:
        break;
    }
    if (overlay != PlayerOverlay.none) closeOverlay();
  }

  /// Dismiss the sleep picker before another OSD action runs.
  ///
  /// The picker is a sub-state of the OSD, so dismissing it must not create a
  /// new overlay presentation. Its normal OSD timeout resumes after the
  /// action, while focus-driven suspension remains authoritative.
  void closeSleepPicker() {
    if (!_sleepPickerOpen) return;
    _sleepPickerOpen = false;
    if (_overlay == PlayerOverlay.osd) {
      _scheduleOverlayHide(PlayerOverlay.osd);
    }
    notifyListeners();
  }

  // Keep the immersive lane mounted across timeout and replacement loading.
  // A retiring lane cannot restart the timer for a newer gesture or panel.
  VoidCallback? holdOsdForSeek() {
    if (_overlay != PlayerOverlay.osd) return null;
    _cancelOverlayTimer();
    void release() {
      if (_disposed || !identical(_releaseSeekDrag, release)) return;
      _releaseSeekDrag = null;
      _scheduleOverlayHide(PlayerOverlay.osd);
    }

    return _releaseSeekDrag = release;
  }

  void overlayFocusChanged(
    PlayerOverlay overlay,
    int presentationGeneration,
    bool focused,
  ) {
    if (_overlay != overlay ||
        _overlayPresentationGeneration != presentationGeneration ||
        overlay != PlayerOverlay.osd) {
      return;
    }
    if (focused) {
      _overlayFocusSuspended = true;
      _cancelOverlayTimer();
      return;
    }
    if (!_overlayFocusSuspended) return;
    _overlayFocusSuspended = false;
    _scheduleOverlayHide(overlay);
  }

  void appendChannelDigit(String digit) {
    if (!RegExp(r'^\d$').hasMatch(digit)) return;
    _channelNumber = '$_channelNumber$digit';
    if (_channelNumber.length > 4) _channelNumber = digit;
    _noticeTimer?.cancel();
    _notice = null;
    _numberTimer?.cancel();
    final channel = enteredChannel;
    if (channel != null) guide.requestChannelNumberPreview(channel);
    _setOverlay(PlayerOverlay.channelNumber, timed: false);
    _numberTimer = Timer(const Duration(seconds: 2), commitChannelNumber);
  }

  Future<void> commitChannelNumber() async {
    _numberTimer?.cancel();
    final number = int.tryParse(_channelNumber);
    _channelNumber = '';
    final channel = _channelByNumber[number];
    if (channel == null) {
      closeOverlay();
      _showNotice('Not in this lineup', duration: const Duration(seconds: 3));
      return;
    }
    await tune(channel.id);
  }

  void setSleepTimer(Duration? duration) {
    final epoch = ++_sleepEpoch;
    _sleepTimer?.cancel();
    _sleepDuration = duration;
    _sleepDeadline = duration == null ? null : _clock().add(duration);
    if (duration != null) {
      _sleepTimer = Timer(duration, () => _expireSleepTimer(epoch));
    }
    showOsd();
  }

  Future<bool> _expireSleepIfNeeded() async {
    final deadline = _sleepDeadline;
    if (deadline == null || _clock().isBefore(deadline)) return false;
    await _expireSleepTimer(_sleepEpoch);
    return true;
  }

  Future<void> checkSleepDeadline() async {
    await _expireSleepIfNeeded();
  }

  Future<void> _expireSleepTimer(int epoch) async {
    if (_disposed || epoch != _sleepEpoch) return;
    _resumeAfterBackground = false;
    _cancelPendingChannelStep();
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDuration = null;
    _sleepDeadline = null;
    final tuneGeneration = _nextTuneGeneration();
    ++_controlGeneration;
    _tuning = false;
    _canRetry = false;
    _invalidateLoadRecovery();
    final nativeStop = _beginNativeStop(force: true)!;
    try {
      await nativeStop;
    } catch (error) {
      if (_disposed ||
          epoch != _sleepEpoch ||
          tuneGeneration != _tuneGeneration) {
        return;
      }
      if (controlsHandheldPresentation) {
        _reportStopFailure(error);
        return;
      }
      _recordPlaybackFailure(error);
      _showNotice(
        'Playback could not be stopped when the sleep timer expired.',
      );
      return;
    }
    if (_disposed ||
        epoch != _sleepEpoch ||
        tuneGeneration != _tuneGeneration) {
      return;
    }
    _releaseActive();
    _telemetry = const PlayerTelemetry();
    _tracks = const [];
    _clearStoppedFailure();
    _status = const PlayerStatus(
      state: PlayerState.stopped,
      message: 'Playback stopped by timer',
    );
    _presentOverlay(PlayerOverlay.none);
    notifyListeners();
  }

  void _clearSleepTimer() {
    ++_sleepEpoch;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDuration = null;
    _sleepDeadline = null;
  }

  void showCursor() {
    _cursorTimer?.cancel();
    _cursorIdle = false;
    if (!_cursorVisible) {
      _cursorVisible = true;
      notifyListeners();
    }
    _cursorTimer = Timer(const Duration(seconds: 3), () {
      _cursorIdle = true;
      if (_status.state == PlayerState.playing &&
          _overlay == PlayerOverlay.none) {
        _cursorVisible = false;
        notifyListeners();
      }
    });
  }

  void handlePointerActivity() {
    showCursor();
    if (_overlay == PlayerOverlay.none) {
      showOsd();
    } else if (_overlay == PlayerOverlay.osd) {
      _overlayFocusSuspended = false;
      _scheduleOverlayHide(PlayerOverlay.osd);
    }
  }

  void _setOverlay(
    PlayerOverlay value, {
    bool timed = true,
    Duration? timeout,
  }) {
    _cancelOverlayTimer();
    if (_overlay != value) _presentOverlay(value);
    notifyListeners();
    if (timed) {
      _scheduleOverlayHide(value, timeout: timeout);
    }
  }

  void _scheduleOverlayHide(PlayerOverlay value, {Duration? timeout}) {
    _overlayTimer?.cancel();
    _overlayTimer = null;
    if (value == PlayerOverlay.osd && _keepPausedOsd) {
      return;
    }
    if ((_overlayFocusSuspended ||
            _sleepPickerOpen ||
            _releaseSeekDrag != null) &&
        _overlay == value) {
      return;
    }
    final epoch = ++_overlayEpoch;
    _overlayTimer = Timer(
      timeout ??
          overlayTimeout ??
          Duration(seconds: lineup.settings.osdAutoHideSeconds),
      () {
        if (_disposed || epoch != _overlayEpoch || _overlay != value) return;
        _overlayTimer = null;
        if (value == PlayerOverlay.osd && _keepPausedOsd) return;
        _presentOverlay(PlayerOverlay.none);
        if (_status.state == PlayerState.playing && _cursorIdle) {
          _cursorVisible = false;
        }
        notifyListeners();
      },
    );
  }

  void _presentOverlay(PlayerOverlay value) {
    _overlayPresentationGeneration++;
    _releaseSeekDrag = null;
    _overlayFocusSuspended = false;
    _sleepPickerOpen = false;
    _overlay = value;
  }

  void _cancelOverlayTimer() {
    _overlayEpoch++;
    _overlayTimer?.cancel();
    _overlayTimer = null;
  }

  void _lineupChanged() {
    if (_disposed) return;
    _sendSubtitlePresentation();
    final activeChannel = _active?.channel;
    final replacement = activeChannel == null
        ? null
        : lineup.channels
              .where((channel) => channel.id == activeChannel.id)
              .firstOrNull;
    final activeChannelChanged =
        activeChannel != null &&
        (replacement == null ||
            canonicalScheduleIdentity(replacement) !=
                canonicalScheduleIdentity(activeChannel));
    if (activeChannel != null && replacement != null && !activeChannelChanged) {
      _refreshActiveChannel(replacement);
    }
    final contentChanged = _contentGeneration != lineup.contentGeneration;
    if (contentChanged || activeChannelChanged) {
      // A captured handheld visibility intent belongs to the old content
      // scope, not whichever account/source is published while hidden.
      if (resumeOnInactive) _resumeAfterBackground = false;
      if (contentChanged) {
        _tuneHistory = null;
        _contentGeneration = lineup.contentGeneration;
      }
      ++_controlGeneration;
      ++_seekGeneration;
      _queueFullscreenReset();
      final stopPlayback = _active != null || _tuning || _nativeCleanupRequired;
      if (stopPlayback) {
        _nextTuneGeneration();
        _tuning = false;
        _canRetry = false;
        _invalidateLoadRecovery();
      }
      _resetScopeState();
      if (stopPlayback && !_scopeStopPending) _stopForScopeChange();
    }
    if (_osdAutoHideSeconds != lineup.settings.osdAutoHideSeconds) {
      _osdAutoHideSeconds = lineup.settings.osdAutoHideSeconds;
      if (overlayTimeout == null && _overlay == PlayerOverlay.osd) {
        _scheduleOverlayHide(_overlay);
      }
    }
    final previousMiniIndex = miniGuideChannelIndex;
    if (!identical(_indexedChannels, lineup.channels)) _indexChannels();
    if (!_channelIndexById.containsKey(_miniGuideChannelId)) {
      if (_indexedChannels.isEmpty) {
        _miniGuideChannelId = null;
      } else {
        final fallback = previousMiniIndex < 0
            ? 0
            : previousMiniIndex.clamp(0, _indexedChannels.length - 1);
        _miniGuideChannelId = _indexedChannels[fallback].id;
      }
    }
    if (!_authorizationPlaybackBlocked && currentChannel == null) {
      if (controlsHandheldPresentation) {
        // A failed stop outlives the channel. Keep its original target so
        // the lineup's replacement selection cannot become a recovery action.
        if (_operationError != null) _setStopFailure();
      } else if (lineup.channels.isNotEmpty) {
        _error = null;
      }
    }
    if (_overlay == PlayerOverlay.miniGuide && !controlsHandheldPresentation) {
      _requestMiniGuideRows();
    }
    notifyListeners();
  }

  void _guideFocusChanged() {
    if (_failedGuideProgram case final failed?
        when !guide.isInspecting(failed)) {
      _failedGuideProgram = null;
    }
  }

  void _guideChanged() {
    if (_overlay == PlayerOverlay.programInfo && currentProgram == null) {
      showOsd();
    } else if (_overlay == PlayerOverlay.nowPlaying && currentProgram == null) {
      closeOverlay();
    } else if (_overlay == PlayerOverlay.miniGuide ||
        _overlay == PlayerOverlay.osd ||
        _overlay == PlayerOverlay.nowPlaying ||
        _overlay == PlayerOverlay.programInfo ||
        _overlay == PlayerOverlay.channelNumber) {
      notifyListeners();
    }
  }

  void _stopForScopeChange() {
    // Serialize only media cleanup with tunes. A fullscreen exit can still
    // be pending when a new tune needs its own stop.
    _scopeStopPending = true;
    final nativeStop = _beginNativeStop(force: true)!;
    _tuneOperations = _tuneOperations.then((_) async {
      try {
        await nativeStop;
        if (!_disposed) {
          _status = const PlayerStatus(
            state: PlayerState.stopped,
            message: 'Stopped',
          );
        }
      } catch (error) {
        if (!_disposed) {
          _recordPlaybackFailure(error, operation: 'scope_cleanup');
        }
      } finally {
        _scopeStopPending = false;
      }
    });
  }

  void _queueFullscreenReset() {
    ++_fullscreenEpoch;
    _handheldFullscreenRequested = false;
    if (_usesHandheldPresentation) return;
    _fullscreen = false;
    _fullscreenOperations = _fullscreenOperations
        .then((_) => player.setFullscreen(false))
        .catchError((Object error) {
          if (!_disposed) {
            _recordPlaybackFailure(error, operation: 'fullscreen');
          }
        });
  }

  void _resetScopeState() {
    _cancelPendingChannelStep();
    _clearTransientStatus();
    _cancelOverlayTimer();
    _clearSleepTimer();
    _cursorTimer?.cancel();
    _cursorTimer = null;
    _cursorVisible = true;
    _cursorIdle = false;
    _presentOverlay(PlayerOverlay.none);
    _miniGuideChannelId = null;
    _miniGuideWindowStart = null;
    _retryChannelId = null;
    _hasStartedPlayback = false;
    _releaseActive();
    _error = null;
    _restoreAuthorizationStopError();
  }

  bool _restoreAuthorizationStopError() {
    final error = _authorizationTransitionError;
    if (!_authorizationStopUnconfirmed || error == null) return false;
    if (_error == error && _canRetry && _overlay == PlayerOverlay.error) {
      return false;
    }
    _error = error;
    _canRetry = true;
    _cancelOverlayTimer();
    if (_overlay != PlayerOverlay.error) _presentOverlay(PlayerOverlay.error);
    return true;
  }

  void _requestMiniGuideRows() {
    guide.requestChannels(miniGuideChannels);
  }

  Future<void> _stopQuietly() async {
    final stop = _beginNativeStop();
    if (stop == null) return;
    try {
      await stop;
    } catch (_) {}
  }

  Future<void>? _beginNativeStop({
    bool force = false,
    bool preserveProgram = false,
  }) {
    final pending = _nativeStopOperation;
    final retiring = _activeLoad;
    final session = retiring?.session;
    final issuedNativeSession = session != null && retiring!.nativeDispatched;
    retiring?.cancellation.cancel();
    if (session != null && !issuedNativeSession) {
      unawaited(session.handle.stop());
    }
    if (preserveProgram) {
      _activeLoad = null;
      _displayMatching.cancelLoad();
    } else if (retiring != null || force || _nativeCleanupRequired) {
      // A replacement can be waiting on its predecessor's native stop.
      _retirePlaybackIntent();
    }
    if (pending == null && !force && !_nativeCleanupRequired) return null;
    final operation = pending ?? _dispatchNativeStop();
    if (issuedNativeSession) {
      unawaited(session.handle.stop(nativeStop: operation));
    }
    return operation;
  }

  Future<void> _dispatchNativeStop() {
    final generation = _tuneGeneration;
    _nativeCleanupRequired = true;
    late final Future<void> operation;
    operation = Future<void>.sync(player.stop)
        .timeout(
          _nativeStopTimeout,
          onTimeout: () => throw const PlayerUnavailable(
            'Native playback did not stop in time.',
            failureCode: 'stop_timeout',
          ),
        )
        .then((_) {
          _nativeCleanupRequired = false;
        })
        .whenComplete(() {
          if (!identical(_nativeStopOperation, operation)) return;
          _nativeStopOperation = null;
          // A terminal failure paints before cleanup settles. Native Stopped
          // arrives while recovery is still blocked, or never on rejection.
          if (controlsHandheldPresentation &&
              !_disposed &&
              generation == _tuneGeneration &&
              generation == _terminalNativeFailureTune &&
              handheldPlaybackAction != null) {
            notifyListeners();
          }
        });
    unawaited(operation.catchError((_) {}));
    _nativeStopOperation = operation;
    return operation;
  }

  void _retirePlaybackIntent() {
    _outsidePaused = false;
    _activeLoad?.cancellation.cancel();
    _activeLoad = null;
    _displayMatching.cancelLoad();
    _clearTrackSelection();
    _resolvingProgram = null;
    _advancingGeneration = null;
    _releaseActive();
  }

  void _reportUnexpectedPlaybackFailure(Object error, String context) {
    switch (error) {
      case PlayerUnavailable() ||
          PlexException() ||
          LineupScopeSuperseded() ||
          _PlaybackSuperseded() ||
          TimeoutException() ||
          PlatformException() ||
          FileSystemException():
        return;
      default:
        // Caught values and stacks may contain media URLs or credentials. The
        // report is deliberately new, fixed data, just like cleanup reporting.
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: StateError('Unexpected playback operation failure.'),
            library: 'Lineup Desktop',
            context: ErrorDescription(context),
          ),
        );
    }
  }

  void _recordPlaybackFailure(Object error, {String operation = 'request'}) {
    final code = _playbackFailureCategory(error) ?? 'unexpected';
    lineup.diagnostics.add(DiagnosticEvent.playbackRequestFailed, {
      if (operation != 'request') 'operation': operation,
      'code': code,
    });
  }

  static String? _playbackFailureCategory(Object error) =>
      Diagnostics.failureCategory(switch (error) {
        PlexException(:final code) => code,
        PlayerUnavailable(:final failureCode) => failureCode,
        _ => 'unexpected',
      });

  static PlaybackFailureCause _failureCauseFor(Object error) =>
      _causeForFailureCategory(_playbackFailureCategory(error));

  static PlaybackFailureCause _causeForFailureCategory(
    String? category, {
    bool authorizationRejected = false,
  }) => authorizationRejected
      ? PlaybackFailureCause.authorization
      : switch (category) {
          'offline' ||
          'network-unavailable' ||
          'server-unreachable' ||
          'network_error' => PlaybackFailureCause.serverUnreachable,
          'network-timeout' => PlaybackFailureCause.serverTimeout,
          'auth-denied' ||
          'auth-required' ||
          'auth-invalid' ||
          'access-denied' ||
          'authorization-unavailable' => PlaybackFailureCause.authorization,
          'unsupported' ||
          'video_decode_error' => PlaybackFailureCause.unsupportedVideo,
          'audio_decode_error' => PlaybackFailureCause.unsupportedAudio,
          'premature_end' => PlaybackFailureCause.prematureEnd,
          'session-unsupported' => PlaybackFailureCause.sessionUnsupported,
          'session-bandwidth' => PlaybackFailureCause.sessionBandwidth,
          'session-capacity' => PlaybackFailureCause.sessionCapacity,
          'session-unavailable' => PlaybackFailureCause.sessionUnavailable,
          'session-child-unauthorized' =>
            PlaybackFailureCause.sessionChildUnauthorized,
          _ => PlaybackFailureCause.unknown,
        };

  void _indexChannels() {
    _indexedChannels = lineup.channels;
    _channelIndexById = {
      for (var index = 0; index < _indexedChannels.length; index++)
        _indexedChannels[index].id: index,
    };
    if (_tuneHistory case final history?) {
      final previous = lastChannel?.id;
      if (_channelIndexById.containsKey(history.latest)) {
        _tuneHistory = (latest: history.latest, previous: previous);
      } else {
        _tuneHistory = previous == null
            ? null
            : (latest: previous, previous: null);
      }
    }
    _channelByNumber = {
      for (final channel in _indexedChannels) channel.number: channel,
    };
  }

  @override
  void dispose() {
    _cancelPendingChannelStep();
    _clearTransientStatus();
    if (_disposed) return;
    _queueFullscreenReset();
    if (_activeLoad?.session != null) {
      unawaited(_beginNativeStop());
    } else {
      _activeLoad?.cancellation.cancel();
    }
    _disposed = true;
    subtitleAppearance.removeListener(_subtitleAppearanceChanged);
    _releaseSubtitleAppearance();
    subtitleAppearance.dispose();
    player.subtitleCues.removeListener(_receiveSubtitleCues);
    _clearSubtitleCues();
    if (suspendInBackground) {
      WidgetsBinding.instance.removeObserver(this);
      _backgroundPlayback?.removeListener(_backgroundPlaybackChanged);
    }
    _resumeAfterBackground = false;
    _displayMatching.dispose();
    unawaited(_cancelPlayerSubscription(_displaySubscription));
    _displaySubscription = null;
    unawaited(_cancelPlayerSubscription(_fullscreenSubscription));
    _fullscreenSubscription = null;
    _nextTuneGeneration();
    ++_controlGeneration;
    ++_sleepEpoch;
    _activeLoad = null;
    _tuning = false;
    lineup.removeListener(_lineupChanged);
    guide.removeListener(_guideChanged);
    guide.focus.removeListener(_guideFocusChanged);
    unawaited(_cancelPlayerSubscription(_subscription));
    _subscription = null;
    _cancelOverlayTimer();
    _sleepTimer?.cancel();
    _cursorTimer?.cancel();
    _clearTrackSelection();
    _releaseActive();
    _resolvingProgram = null;
    super.dispose();
  }

  Future<void> _cancelPlayerSubscription(
    StreamSubscription<Object?>? subscription,
  ) async {
    try {
      await subscription?.cancel();
    } catch (_) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('Native player subscription cleanup failed.'),
          library: 'Lineup Desktop',
          context: ErrorDescription('while cancelling native player events'),
        ),
      );
    }
  }
}

final class _PlaybackSuperseded implements Exception {
  const _PlaybackSuperseded();
}

// Authorization refresh and channel metadata updates retain this session identity.
final class _ActiveProgram {
  _ActiveProgram({
    required this.request,
    required this.channel,
    required this.program,
  });

  LineupPlaybackRequest request;
  Channel? channel;
  final GuideProgram program;
}

final class _TrackConfirmation {
  _TrackConfirmation({this.type, this.id, this.error});

  final PlayerTrackType? type;
  final int? id;
  final String? error;
  Timer? timer;
  bool observed = false;

  bool matches(List<PlayerTrack> tracks) =>
      type == PlayerTrackType.subtitle && id == null
      ? !tracks.any((track) => track.type == type && track.selected)
      : tracks.any(
          (track) => track.type == type && track.id == id && track.selected,
        );
}

// A seek joining a tune or recovery waits for its result, but only the
// owner reports failure. Null also prevents the seek publishing success.
Future<LineupPlaybackRequest?> _observeLoadForSeek(
  Future<LineupPlaybackRequest?> operation,
) => operation.onError<Object>((_, _) => null);

/// The scheduled tune still owns the program when an explicit cross-part seek
/// takes over its native load. The old readiness or seek may still be pending.
class _TuneLoad {
  _TuneLoad(this.generation);

  final int generation;
  Future<LineupPlaybackRequest?>? replacement;
  Completer<void> _changed = Completer<void>();

  Future<LineupPlaybackRequest?> adopt(
    Future<LineupPlaybackRequest?> operation,
  ) {
    replacement = operation;
    _changed.complete();
    _changed = Completer<void>();
    return _observeLoadForSeek(operation);
  }

  Future<LineupPlaybackRequest> waitFor(
    Future<LineupPlaybackRequest?> scheduled,
  ) async {
    while (true) {
      final current = replacement;
      try {
        final request = await Future.any([
          current ?? scheduled,
          _changed.future.then<LineupPlaybackRequest?>((_) => null),
        ]);
        if (!identical(current, replacement)) continue;
        if (request == null) throw const _PlaybackSuperseded();
        return request;
      } catch (_) {
        if (identical(current, replacement)) rethrow;
      }
    }
  }
}

class _PlaybackLoad {
  _PlaybackLoad({
    required this.generation,
    required this.tuneGeneration,
    required this.request,
    required this.partIndex,
    required this.target,
    required this.sessionTarget,
    required this.seekMode,
    required this.replacing,
    required this.authorizationRetried,
    required this.sessionRestarts,
  }) : startTarget = target,
       nativeStartPosition = seekMode == SeekMode.keyframes ? target : null;

  final int generation;
  final int tuneGeneration;
  final LineupPlaybackRequest? request;
  final int partIndex;
  final bool authorizationRetried;
  final int sessionRestarts;
  final cancellation = PlaybackCancellation();
  PartLoad? part;
  PlexSessionClock? sessionClock;
  SessionPartLoad? get session =>
      part is SessionPartLoad ? part as SessionPartLoad : null;
  Duration? lastMappedPosition;
  bool alignmentReleased = false;
  bool nativeDispatched = false;
  PlayerUnavailable? policyFailure;
  final Duration? startTarget;
  final Duration? sessionTarget;
  // Immutable record of the initial target passed to NativePlayer.load.
  final Duration? nativeStartPosition;
  Duration? observedPosition;
  Duration lastPositivePosition = Duration.zero;
  Duration? lastPositiveDuration;
  Duration? target;
  SeekMode seekMode;
  // Resume intent until actual telemetry supersedes it; never used as a
  // landing observation. Native restart diagnostics read libmpv directly.
  Duration resumePosition = Duration.zero;
  bool replacing;
  // Native readiness can already be paused before the first playing event.
  // Alignment dispatches paused and only requests play at release.
  bool dispatchedToPlay = false;
  bool pending = true;
  bool liveJoinCorrected = false;
  late final Future<void> readiness;
  Future<LineupPlaybackRequest?>? operation;
  _LoadRecovery? recovery;
}

class _SessionSeek {
  _SessionSeek(this.position, this.load);

  final Duration position;
  _PlaybackLoad load;
  Timer? debounce;
  final completion = Completer<void>();
}

class _LoadRecovery {
  _LoadRecovery(this.rejected, this.mode, {required _LoadRecovery? parent})
    : seekMode = rejected.seekMode {
    root = parent?.root ?? this;
  }

  // Only a pending replacement inherits the original recovery's ownership.
  late final _LoadRecovery root;
  final _PlaybackLoad rejected;
  final PlexPartMode mode;
  final SeekMode seekMode;
  _PlaybackLoad? replacement;
  late final Future<LineupPlaybackRequest> result;
}
