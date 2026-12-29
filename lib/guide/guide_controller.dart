import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../app/lineup_controller.dart';
import '../channels/channel.dart';
import '../channels/channel_filter.dart';
import '../channels/channel_artwork.dart';
import '../channels/scheduler.dart';
import '../diagnostics/diagnostics.dart';
import '../settings/lineup_settings.dart';
import '../plex/plex_models.dart';
import 'artwork_band_color.dart';
import 'cast_view.dart';

typedef GuideScheduleLoader = Future<ScheduleIndex> Function(Channel channel);

abstract final class GuideGeometry {
  static ({double left, double width}) programRect({
    required DateTime windowStart,
    required DateTime windowEnd,
    required DateTime programStart,
    required DateTime programEnd,
    required double viewportWidth,
  }) {
    final total = windowEnd.difference(windowStart).inMicroseconds;
    if (total <= 0 || viewportWidth <= 0) return (left: 0, width: 0);
    final left =
        (viewportWidth *
                programStart.difference(windowStart).inMicroseconds /
                total)
            .clamp(0.0, viewportWidth)
            .toDouble();
    final right =
        (viewportWidth *
                programEnd.difference(windowStart).inMicroseconds /
                total)
            .clamp(0.0, viewportWidth)
            .toDouble();
    return (left: left, width: (right - left).clamp(0.0, viewportWidth));
  }

  static ({int first, int count}) visibleRows({
    required double scrollOffset,
    required double viewportHeight,
    required double rowHeight,
    required int totalRows,
  }) {
    if (totalRows <= 0 || rowHeight <= 0 || viewportHeight <= 0) {
      return (first: 0, count: 0);
    }
    final first = (scrollOffset / rowHeight).floor().clamp(0, totalRows - 1);
    final count = (viewportHeight / rowHeight).floor().clamp(
      1,
      totalRows - first,
    );
    return (first: first, count: count);
  }
}

typedef GuideCursor = ({String? channelId, String? programId});

enum GuideLoadState { loading, retrying, ready, error }

enum GuideArtworkKind { poster, backdrop, clearLogo }

@immutable
class GuideProgram {
  const GuideProgram({required this.channelId, required this.scheduled});

  final String channelId;
  final ScheduledProgram scheduled;

  String get id =>
      '$channelId:${scheduled.item.id}:${scheduled.start.microsecondsSinceEpoch}';
  bool isCurrentAt(DateTime now) =>
      !now.isBefore(scheduled.start) && now.isBefore(scheduled.end);
}

@immutable
class GuideRowData {
  const GuideRowData({
    required this.state,
    this.programs = const [],
    this.error,
  });

  final GuideLoadState state;
  final List<GuideProgram> programs;
  final Object? error;
}

class GuideController extends ChangeNotifier {
  static const maximumCachedCastEntries = 16;
  static const castFailureRetryInterval = Duration(seconds: 60);
  final LinkedHashMap<String, _CastEntry> _cast = LinkedHashMap();
  final Queue<_CastEntry> _pendingCast = Queue();
  int _activeCastLoads = 0;

  // Encoded bytes for about four focused programs (poster, backdrop, logo).
  // Backdrops arrive server-resized to their slot, so a 1344x756 Guide
  // backdrop is a few hundred KB rather than a multi-MB 4K original; posters
  // and logos stay original (posters feed the colour sample, logos keep
  // their alpha). Every entry remains bounded at 4 MiB by PlexClient.
  static const maximumCachedArtworkEntries = 12;
  static const maximumConcurrentArtworkLoads = 4;

  GuideController({
    required this.lineup,
    GuideScheduleLoader? loadSchedule,
    DateTime Function()? clock,
    this.maximumCachedRows = 64,
    this.maximumConcurrentLoads = 4,
    this.scheduleLoadTimeout = const Duration(seconds: 15),
    this.currentProgramWaitTimeout = const Duration(seconds: 15),
  }) : _loadSchedule = loadSchedule ?? lineup.loadScheduleFor,
       _clock = clock ?? DateTime.now {
    _channels = lineup.channels;
    _contentGeneration = lineup.contentGeneration;
    _replaceChannelFilterModel();
    _updateVisibleChannels();
    _settings = lineup.settings;
    _windowStart = _initialWindowStart;
    _focusTime = _clock();
    _focusedChannelId = _channels.firstOrNull?.id;
    lineup.addListener(_reconcileLineup);
  }

  final LineupController lineup;
  final GuideScheduleLoader _loadSchedule;
  final DateTime Function() _clock;
  final int maximumCachedRows;
  final int maximumConcurrentLoads;
  final Duration scheduleLoadTimeout;
  final Duration currentProgramWaitTimeout;
  final LinkedHashMap<String, GuideRowData> _rows = LinkedHashMap();
  final LinkedHashMap<String, _GuideSchedule> _schedules = LinkedHashMap();
  final LinkedHashMap<String, _ArtworkRequest> _artwork = LinkedHashMap();
  final Set<String> _failedChannelIds = {};
  final Set<String> _retryingChannelIds = {};
  final Map<String, int> _loadingGenerationByChannel = {};
  final Queue<Channel> _pendingExplicit = Queue();
  final Set<String> _explicitQueuedIds = {};
  final Queue<Channel> _pendingViewport = Queue();
  final Set<String> _viewportQueuedIds = {};
  final Queue<_ArtworkRequest> _pendingArtwork = Queue();
  final Set<Completer<void>> _rowWaiters = {};
  final Set<_GuideLoadDeadline> _loadDeadlines = {};
  List<Channel> _channels = const [];
  Map<String, Channel> _channelById = const {};
  List<Channel> _visibleChannels = const [];
  Map<String, int> _visibleIndexById = const {};
  late ChannelFilter _channelFilter;
  late List<ChannelFilterEntry> _channelFilterEntries;
  ChannelFilterKey _channelFilterKey = ChannelFilter.all;
  bool _filterFallbackNoticePending = false;
  LineupSettings _settings = const LineupSettings();
  late DateTime _windowStart;
  late DateTime _focusTime;
  String? _focusedChannelId;
  String? _focusedProgramId;
  bool _followingLive = true;
  bool _inspectionActive = false;
  GuideProgram? _inspectedProgram;
  ({String channelId, DateTime time})? _pendingProgramFocus;
  ({String channelId, String programId})? _selected;
  String _searchQuery = '';
  ({String channelId, String? programId})? _preservedFocused;
  int _generation = 0;
  late int _contentGeneration;
  int _activeLoads = 0;
  int _activeArtworkLoads = 0;
  bool _disposed = false;
  bool _projectionNotificationScheduled = false;
  int? _projectionNotificationGeneration;
  int? _projectionNotificationContentGeneration;
  double _verticalRowPosition = 0;

  final _focus = _GuideFocusSignal();
  final _selection = ValueNotifier<GuideCursor>((
    channelId: null,
    programId: null,
  ));
  Listenable get focus => _focus;
  ValueListenable<GuideCursor> get selection => _selection;

  void _publishCursor() {
    // Explicit focus refreshes details against the current presentation clock,
    // even when the virtual cursor stays on the same program.
    _focus.publish();
    _selection.value = (
      channelId: _selected?.channelId,
      programId: _selected?.programId,
    );
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    _publishCursor();
    super.notifyListeners();
  }

  List<Channel> get channels => _visibleChannels;

  Channel? successorOf(String channelId) {
    final lineupOrder = lineup.channels;
    if (!identical(_channels, lineupOrder)) {
      // A lineup publication can reach callers before Guide has reconciled it.
      if (lineupOrder.isEmpty) return null;
      final index = lineupOrder.indexWhere((row) => row.id == channelId);
      final next = lineupOrder[(index + 1) % lineupOrder.length];
      return next.id == channelId ? null : next;
    }
    final visible = channels;
    if (visible.isEmpty) return null;
    final index = _visibleIndexById[channelId];
    if (index != null) {
      return visible.length == 1 ? null : visible[(index + 1) % visible.length];
    }
    // Keep the failed channel's position when a newly applied filter hides it.
    final originalIndex = _channels.indexWhere((row) => row.id == channelId);
    if (originalIndex < 0) return visible.first;
    for (final channel in _channels.skip(originalIndex + 1)) {
      if (_visibleIndexById.containsKey(channel.id)) return channel;
    }
    return visible.first;
  }

  DateTime get windowStart => _windowStart;
  DateTime get windowEnd =>
      _windowStart.add(Duration(hours: _settings.guideHours));
  DateTime get focusTime => _focusTime;
  DateTime get now => _clock();
  String? get focusedChannelId => _focusedChannelId;
  String? get focusedProgramId => _focusedProgramId;
  String? get selectedChannelId => _selected?.channelId;
  String? get selectedProgramId => _selected?.programId;
  ChannelFilterKey get channelFilterKey => _channelFilterKey;
  List<ChannelFilterEntry> get channelFilterEntries => _channelFilterEntries;
  ChannelFilterEntry get selectedChannelFilter => _channelFilterEntries
      .firstWhere((entry) => entry.key == _channelFilterKey);
  bool get filterFallbackNoticePending => _filterFallbackNoticePending;

  /// Keep the notice until the Guide is displayed, including filter changes
  /// made while Manage channels owns the route.
  void acknowledgeFilterFallbackNotice() {
    _filterFallbackNoticePending = false;
  }

  String get searchQuery => _searchQuery;
  int get guideHours => _settings.guideHours;
  bool get followingLive => _followingLive;
  bool get nowOffScreen {
    final current = now;
    return current.isBefore(windowStart) || !current.isBefore(windowEnd);
  }

  bool get canBrowseEarlier => _windowStart.isAfter(_liveBoundary);
  int get cachedRowCount => _rows.length;
  int get activeLoadCount => _activeLoads;
  int get scheduleGeneration => _generation;
  double verticalOffsetFor(double rowHeight) =>
      rowHeight.isFinite && rowHeight > 0
      ? _verticalRowPosition * rowHeight
      : 0;
  int? visibleChannelIndex(String channelId) => _visibleIndexById[channelId];
  int get focusedChannelIndex =>
      _visibleIndexById[_focusedChannelId] ??
      (_visibleChannels.isEmpty ? -1 : 0);
  Channel? get focusedChannel => _channelById[_focusedChannelId];

  GuideRowData row(String channelId) =>
      _rows[channelId] ??
      GuideRowData(
        state: _retryingChannelIds.contains(channelId)
            ? GuideLoadState.retrying
            : _failedChannelIds.contains(channelId)
            ? GuideLoadState.error
            : GuideLoadState.loading,
      );

  GuideProgram? get selectedProgram {
    final selected = _selected;
    final id = selected?.programId;
    final channelId = selected?.channelId;
    if (id == null || channelId == null) return null;
    return row(channelId).programs
        .where((program) => program.id == id)
        .firstOrNull;
  }

  GuideProgram? get focusedProgram {
    final id = _focusedProgramId;
    final channelId = _focusedChannelId;
    if (id == null || channelId == null) return null;
    final visible = row(channelId).programs
        .where((program) => program.id == id)
        .firstOrNull;
    if (visible != null) return visible;
    final inspected = _inspectedProgram;
    return inspected?.id == id && inspected?.channelId == channelId
        ? inspected
        : null;
  }

  static const portraitHorizon = Duration(hours: 24);
  static const _portraitReadAhead = Duration(hours: 1);
  static const _portraitMargin = Duration(minutes: 5);

  static DateTime halfHourAt(DateTime instant) =>
      _floorHalfHour(instant.toLocal());

  int _portraitProjectionCount = 0;
  @visibleForTesting
  int get debugPortraitProjectionCount => _portraitProjectionCount;

  /// The portrait viewport owns its horizon independently of the desktop
  /// window. Search this sorted view for the visible cards; it can include
  /// programs on either side and grows in place as the viewer scrolls.
  List<GuideProgram> portraitPrograms(
    String channelId,
    DateTime through, {
    DateTime? from,
    DateTime? now,
  }) {
    final entry = _schedules[channelId];
    final channel = _channelById[channelId];
    if (_disposed || entry == null || channel == null) return const [];
    final live = now ?? _clock();
    final horizon = live.add(portraitHorizon);
    final left = from == null || from.isBefore(live) ? live : from;
    // Projection failures belong to this index and only its missing suffix.
    // Don't reattempt that suffix on every pixel of a drag.
    final failure = entry.portraitFailure;
    final limit = failure != null && failure.isBefore(horizon)
        ? failure
        : horizon;
    final right = through.isAfter(limit) ? limit : through;
    if (!left.isBefore(right)) return const [];

    final programs = entry.portrait;
    final seek =
        programs.isEmpty ||
        left.isBefore(programs.first.scheduled.start) ||
        left.isAfter(programs.last.scheduled.end);
    final end = seek ? null : programs.last.scheduled.end;
    final margin = entry.prefetch ? _portraitMargin : Duration.zero;
    if (end != null &&
        (!end.isBefore(limit) || !end.isBefore(right.add(margin)))) {
      return entry.view;
    }

    ScheduleWindowResult? window;
    if (entry.prefetch) {
      final ahead = right.add(_portraitReadAhead);
      final target = ahead.isAfter(limit) ? limit : ahead;
      final behind = left.subtract(margin);
      final start = end ?? (behind.isBefore(live) ? live : behind);
      ScheduleWindowResult project(DateTime start) {
        _portraitProjectionCount++;
        return scheduleWindowResult(start, target, channel.anchor, entry.index);
      }

      try {
        window = project(start);
        if (window.truncated && !window.lastProjectedEnd!.isAfter(left)) {
          window = project(left);
        }
      } on ScheduleBuildException {
        entry.prefetch = false;
        window = null;
      }
    }

    final additions = window?.programs ?? <ScheduledProgram>[];
    var truncated = window?.truncated ?? false;
    if (window == null) {
      // Retry just the uncovered visible range. Resolve one airing at a
      // time so even a partially valid result keeps its usable prefix.
      var cursor = end ?? left;
      if (!cursor.isBefore(right)) return entry.view;
      _portraitProjectionCount++;
      try {
        while (cursor.isBefore(right) &&
            additions.length < scheduleWindowLimit) {
          final airing = programAt(cursor, channel.anchor, entry.index);
          additions.add(airing);
          cursor = airing.end;
        }
        truncated = cursor.isBefore(right);
      } on ScheduleBuildException {
        entry.portraitFailure = cursor;
        if (additions.isEmpty) return seek ? const [] : entry.view;
      }
    }

    // Commit a seek only after the new interval has yielded usable cards.
    if (seek) programs.clear();
    while (programs.isNotEmpty && !programs.first.scheduled.end.isAfter(live)) {
      programs.removeFirst();
    }
    for (final scheduled in additions) {
      programs.add(GuideProgram(channelId: channelId, scheduled: scheduled));
    }
    if (truncated && programs.last.scheduled.end.isBefore(right)) {
      _scheduleProjectionNotification();
    }
    return entry.view;
  }

  bool portraitFailedAt(String channelId, DateTime instant) {
    final entry = _schedules[channelId];
    if (entry == null || entry.retryingPortrait) return false;
    final boundary = entry.portraitFailure;
    return boundary != null && !instant.isBefore(boundary);
  }

  void retryPortrait(String channelId) {
    final entry = _schedules[channelId];
    final channel = _channelById[channelId];
    if (_disposed ||
        channel == null ||
        entry == null ||
        entry.portraitFailure == null ||
        entry.retryingPortrait) {
      return;
    }
    entry.retryingPortrait = true;
    if (_explicitQueuedIds.add(channelId)) _pendingExplicit.addFirst(channel);
    _pump();
    notifyListeners();
  }

  Future<void> _reloadPortrait(Channel channel, _GuideSchedule entry) async {
    try {
      final schedule = await _loadScheduleWithTimeout(channel);
      if (_disposed || !identical(_schedules[channel.id], entry)) return;
      // A deterministic failure needs a fresh index to recover. Validate
      // the missing boundary before replacing the usable cached index.
      programAt(entry.portraitFailure!, channel.anchor, schedule);
      final row = _projectWindow(channel, schedule);
      _putSchedule(channel.id, _GuideSchedule(schedule));
      _putRow(channel.id, row);
      _reconcilePortraitInspection(channel, schedule);
      _updateFocusAndSelection(channel.id);
    } catch (_) {
      // Keep the old index, desktop row and visible cards on a failed retry.
    } finally {
      entry.retryingPortrait = false;
      _activeLoads--;
      if (!_disposed) {
        _pump();
        notifyListeners();
      }
    }
  }

  void _reconcilePortraitInspection(Channel channel, ScheduleIndex schedule) {
    final inspected = _inspectedProgram;
    if (inspected == null || inspected.channelId != channel.id) return;
    // A portrait inspection can be hours beyond the projected desktop row.
    try {
      final recovered = GuideProgram(
        channelId: channel.id,
        scheduled: programAt(
          inspected.scheduled.start,
          channel.anchor,
          schedule,
        ),
      );
      if (recovered.id == inspected.id) {
        _inspectedProgram = recovered;
        return;
      }
    } on ScheduleBuildException {
      // A missing airing need not invalidate the recovered visible range.
    }
    _inspectedProgram = null;
    if (isInspecting(inspected)) {
      _inspectionActive = false;
      if (_followingLive) _focusTime = _clock();
    }
  }

  /// Resolve successors from the inspected airing, even beyond both Guide
  /// windows. An evicted index uses the normal, generation-checked load queue.
  List<GuideProgram> laterPrograms(GuideProgram program) {
    final id = program.channelId;
    final channel = _channelById[id];
    if (_disposed || channel == null) return const [];
    final schedule = _schedules[id]?.index;
    if (schedule == null) {
      final generation = _generation;
      scheduleMicrotask(() {
        if (generation == _generation && !_schedules.containsKey(id)) {
          _request(channel, prioritize: true);
        }
      });
      return const [];
    }
    final result = <GuideProgram>[];
    var start = program.scheduled.end;
    try {
      for (var i = 0; i < 5; i++) {
        final scheduled = programAt(start, channel.anchor, schedule);
        result.add(GuideProgram(channelId: id, scheduled: scheduled));
        start = scheduled.end;
      }
    } on ScheduleBuildException {
      // The next airing may exceed the representable date range. The earlier
      // entries and the currently visible schedule remain usable.
    }
    return result;
  }

  GuideProgram? currentProgram(String channelId, [DateTime? at]) {
    final now = at ?? _clock();
    final schedule = _schedules[channelId]?.index;
    final channel = _channelById[channelId];
    if (schedule != null && channel != null) {
      try {
        final scheduled = programAt(now, channel.anchor, schedule);
        return GuideProgram(channelId: channelId, scheduled: scheduled);
      } on ScheduleBuildException catch (error) {
        _failProjection(channelId, error);
        return null;
      }
    }
    return row(channelId).programs
        .where((program) => program.isCurrentAt(now))
        .firstOrNull;
  }

  GuideProgram? nextProgram(String channelId, [DateTime? at]) {
    final current = currentProgram(channelId, at);
    final schedule = _schedules[channelId]?.index;
    final channel = _channelById[channelId];
    if (current == null || schedule == null || channel == null) return null;
    try {
      final scheduled = programAt(
        current.scheduled.end,
        channel.anchor,
        schedule,
      );
      return GuideProgram(channelId: channelId, scheduled: scheduled);
    } on ScheduleBuildException catch (error) {
      _failProjection(channelId, error);
      return null;
    }
  }

  Future<GuideProgram?> ensureCurrentProgram(String channelId) async {
    if (_disposed) return null;
    final channel = _channelById[channelId];
    if (channel == null) return null;
    if (_schedules.containsKey(channelId)) return currentProgram(channelId);
    final existing = _rows[channelId];
    if (existing?.state == GuideLoadState.error) _rows.remove(channelId);
    _failedChannelIds.remove(channelId);
    final generation = _generation;
    _request(channel, prioritize: true);
    final completer = Completer<void>();
    _rowWaiters.add(completer);
    void changed() {
      final value = row(channelId);
      if (_schedules.containsKey(channelId) ||
          !_isLoadInProgress(value.state)) {
        if (!completer.isCompleted) completer.complete();
      } else if (generation != _generation ||
          !_channelById.containsKey(channelId)) {
        if (!completer.isCompleted) completer.complete();
      }
    }

    addListener(changed);
    changed();
    try {
      await completer.future.timeout(currentProgramWaitTimeout);
    } on TimeoutException {
      lineup.diagnostics.add(DiagnosticEvent.guideCurrentProgramWaitTimedOut, {
        'code': 'wait_timeout',
      });
      return null;
    } finally {
      _rowWaiters.remove(completer);
      removeListener(changed);
    }
    return currentProgram(channelId);
  }

  /// Called only by a visible cast surface. Scheduling and activation do no IO.
  CastView castFor(GuideProgram program) {
    final item = program.scheduled.item;
    final fallback = CastView(item.cast);
    if (_disposed) return fallback;
    var entry = _cast.remove(item.id);
    if (entry != null) {
      _cast[item.id] = entry;
      if (entry.failedAt == null ||
          _clock().difference(entry.failedAt!) < castFailureRetryInterval) {
        return entry.view ?? fallback;
      }
      _cast.remove(item.id);
      entry.retire();
    }
    if (_cast.length >= maximumCachedCastEntries) {
      final evictable = _cast.entries
          .where((entry) => entry.value.complete)
          .firstOrNull;
      // Keep pending entries pinned so repeated builds cannot duplicate IO.
      if (evictable == null) return fallback;
      _cast.remove(evictable.key)?.retire();
    }
    entry = _CastEntry(item, _generation);
    _cast[item.id] = entry;
    _pendingCast.add(entry);
    // Do not notify diagnostics or start authorization while a widget builds.
    scheduleMicrotask(_pumpCast);
    return fallback;
  }

  /// The enrichment [castFor] currently shows for [program], read without
  /// admitting a load or refreshing its cache position. A visible cast surface
  /// compares its identity to learn when the shown cast has changed.
  CastView? loadedCastFor(GuideProgram program) =>
      _disposed ? null : _cast[program.scheduled.item.id]?.view;

  void _pumpCast() {
    if (_disposed) return;
    while (_activeCastLoads < 2 && _pendingCast.isNotEmpty) {
      final entry = _pendingCast.removeFirst();
      if (!identical(_cast[entry.item.id], entry)) continue;
      _activeCastLoads++;
      unawaited(_loadCast(entry));
    }
  }

  Future<void> _loadCast(_CastEntry entry) async {
    bool current() =>
        !_disposed &&
        entry.generation == _generation &&
        identical(_cast[entry.item.id], entry);
    void diagnostic(String outcome, [String? failure]) {
      lineup.diagnostics.add(DiagnosticEvent.castEnrichment, {
        'castOutcome': outcome,
        'castFailure': ?failure,
      });
    }

    try {
      diagnostic('requested');
      final detail = await lineup.castForItem(
        entry.item.id,
        cancelled: entry.abort.future,
      );
      if (!current()) return;
      if (detail == null) {
        // Retired or unavailable authorization is not a successful empty cast.
        // Keep the fallback and space later surface-driven admission without
        // recording a terminal outcome for the retired result.
        entry.failedAt = _clock();
        return;
      }
      final merged = mergeCast(entry.item.cast, detail);
      final before = entry.item.cast;
      final after = merged.cast;
      final richer =
          before.length != after.length ||
          Iterable<int>.generate(before.length).any(
            (i) =>
                before[i].name != after[i].name ||
                before[i].role != after[i].role ||
                before[i].portrait != after[i].portrait,
          );
      entry.view = richer ? merged : CastView(before);
      diagnostic(richer ? 'enriched' : 'noRicherData');
    } catch (error) {
      if (!current()) return;
      entry.failedAt = _clock();
      final failure = error is PlexException
          ? switch (error.code) {
              'auth-required' ||
              'auth-invalid' ||
              'access-denied' ||
              'authorization-unavailable' => 'auth',
              'network-timeout' => 'timeout',
              'cast-detail-invalid' || 'parse-error' => 'shape',
              _ => 'transport',
            }
          : 'transport';
      diagnostic('failed', failure);
    } finally {
      entry.complete = true;
      _activeCastLoads--;
      if (current()) notifyListeners();
      _pumpCast();
    }
  }

  /// Theme-independent Guide band colors sampled from posters, keyed by
  /// [artworkBandColorKey].
  final artworkBandColors = ArtworkBandColorCache();

  /// Identifies the poster [artworkFor] loads for [program] within the current
  /// content generation, or null when the program has no poster.
  String? artworkBandColorKey(GuideProgram program) {
    final path = posterPath(program.scheduled.item);
    if (path == null || path.toString().isEmpty) return null;
    return '${lineup.contentGeneration}|$path';
  }

  Future<Uint8List?> artworkFor(
    GuideProgram program, [
    GuideArtworkKind kind = GuideArtworkKind.poster,
  ]) {
    if (_disposed) return Future.value();
    final item = program.scheduled.item;
    final path = switch (kind) {
      GuideArtworkKind.poster => posterPath(item),
      GuideArtworkKind.backdrop => item.backdrop,
      GuideArtworkKind.clearLogo => item.clearLogo,
    };
    if (path == null || path.toString().isEmpty) return Future.value();
    return _artworkForPath(path, '${item.id}|${kind.name}|$path');
  }

  /// The program backdrop transcoded by the server to cover [width] x
  /// [height] physical pixels. Each size is a distinct cache entry.
  Future<Uint8List?> backdropFor(
    GuideProgram program, {
    required int width,
    required int height,
  }) {
    if (_disposed) return Future.value();
    final item = program.scheduled.item;
    final path = item.backdrop;
    if (path == null || path.toString().isEmpty) return Future.value();
    return _artworkForPath(
      path,
      '${item.id}|${GuideArtworkKind.backdrop.name}|${width}x$height|$path',
      width: width,
      height: height,
      transcode: true,
    );
  }

  Future<Uint8List?> artworkForPath(Uri path, {int? width, int? height}) {
    if (_disposed || path.toString().isEmpty) return Future.value();
    final key = width == null && height == null
        ? 'path|$path'
        : 'path|${width}x$height|$path';
    return _artworkForPath(path, key, width: width, height: height);
  }

  Future<Uint8List?> _artworkForPath(
    Uri path,
    String key, {
    int? width,
    int? height,
    bool transcode = false,
  }) {
    final existing = _artwork.remove(key);
    if (existing != null) {
      _artwork[key] = existing;
      return existing.completer.future;
    }
    final completer = Completer<Uint8List?>();
    final request = _ArtworkRequest(
      key,
      path,
      completer,
      _generation,
      width: width,
      height: height,
      transcode: transcode,
    );
    _artwork[key] = request;
    _pendingArtwork.add(request);
    while (_artwork.length > maximumCachedArtworkEntries) {
      final evicted = _artwork.keys.first;
      _artwork.remove(evicted);
      _pendingArtwork.removeWhere((request) {
        if (request.key != evicted) return false;
        if (!request.completer.isCompleted) request.completer.complete(null);
        return true;
      });
    }
    _pumpArtwork();
    return completer.future;
  }

  void _pumpArtwork() {
    if (_disposed) return;
    while (_activeArtworkLoads < maximumConcurrentArtworkLoads &&
        _pendingArtwork.isNotEmpty) {
      final request = _pendingArtwork.removeFirst();
      if (!identical(_artwork[request.key], request)) {
        if (!request.completer.isCompleted) request.completer.complete(null);
        continue;
      }
      _activeArtworkLoads++;
      unawaited(_loadArtwork(request));
    }
  }

  Future<void> _loadArtwork(_ArtworkRequest request) async {
    try {
      Uint8List? value;
      try {
        value = request.transcode
            ? await lineup.programArtworkForPath(
                request.path,
                width: request.width!,
                height: request.height!,
              )
            : await lineup.artworkForPath(
                request.path,
                width: request.width,
                height: request.height,
              );
      } catch (_) {
        value = null;
      }
      final cached = identical(_artwork[request.key], request);
      final current = request.generation == _generation && cached;
      if (!current && cached) _artwork.remove(request.key);
      if (!request.completer.isCompleted) {
        request.completer.complete(current ? value : null);
      }
    } finally {
      _activeArtworkLoads--;
      if (!_disposed) _pumpArtwork();
    }
  }

  /// Cached viewport results can be evicted by explicit offscreen work without
  /// changing the channel snapshot or schedule generation.
  bool needsViewportRefresh(int firstIndex, int visibleCount) {
    if (_disposed) return false;
    final first = firstIndex.clamp(0, channels.length);
    final last = (firstIndex + visibleCount).clamp(first, channels.length);
    for (var index = first; index < last; index++) {
      final id = channels[index].id;
      if (!_rows.containsKey(id) &&
          !_failedChannelIds.contains(id) &&
          !_retryingChannelIds.contains(id) &&
          _loadingGenerationByChannel[id] != _generation &&
          !_explicitQueuedIds.contains(id) &&
          !_viewportQueuedIds.contains(id)) {
        return true;
      }
    }
    return false;
  }

  void requestViewport(int firstIndex, int visibleCount) {
    final visible = channels;
    _pendingViewport.clear();
    _viewportQueuedIds.clear();
    if (visible.isEmpty) return;
    final first = firstIndex.clamp(0, visible.length);
    final last = (firstIndex + visibleCount).clamp(first, visible.length);
    final start = (first - 3).clamp(0, visible.length);
    final end = (last + 6).clamp(0, visible.length);
    for (var index = first; index < last; index++) {
      _request(visible[index], viewport: true, pump: false);
    }
    for (var index = last; index < end; index++) {
      _request(visible[index], viewport: true, pump: false);
    }
    for (var index = first - 1; index >= start; index--) {
      _request(visible[index], viewport: true, pump: false);
    }
    _pump();
  }

  void requestChannels(Iterable<Channel> channels) {
    for (final channel in channels) {
      _request(channel);
    }
  }

  /// Directory batches can be partial. A subsequent Guide viewport replaces
  /// their queued rows, while committed tunes retain explicit priority.
  void requestDirectoryRows(Iterable<Channel> channels) {
    for (final channel in channels) {
      _request(channel, viewport: true);
    }
  }

  /// A number-entry preview may start immediately with one slot left for a tune.
  void requestChannelNumberPreview(Channel channel) {
    if (_activeLoads >= maximumConcurrentLoads - 1 ||
        _pendingExplicit.isNotEmpty ||
        _pendingViewport.isNotEmpty) {
      return;
    }
    _request(channel);
  }

  Future<void> retry(String channelId) async {
    if (_disposed || !_failedChannelIds.contains(channelId)) return;
    final channel = _channelById[channelId];
    if (channel == null) return;
    _failedChannelIds.remove(channelId);
    _retryingChannelIds.add(channelId);
    _putRow(channelId, const GuideRowData(state: GuideLoadState.retrying));
    notifyListeners();
    _request(channel, prioritize: true, retrying: true);
  }

  /// Retries the authoritative failed rows, including filtered and offscreen rows.
  void retryFailedRows() {
    if (_disposed) return;
    final failed = _failedChannelIds
        .map((id) => _channelById[id])
        .nonNulls
        .toList();
    for (final channel in failed) {
      _failedChannelIds.remove(channel.id);
      _retryingChannelIds.add(channel.id);
      _putRow(channel.id, const GuideRowData(state: GuideLoadState.retrying));
      _request(channel, retrying: true, pump: false);
    }
    if (failed.isEmpty) return;
    notifyListeners();
    _pump();
  }

  void focusProgram(GuideProgram program, {bool retainOutsideWindow = false}) {
    _focusedChannelId = program.channelId;
    _focusedProgramId = program.id;
    _focusTime = _programFocusTime(program);
    _retainInspection(retainOutsideWindow ? program : null);
    _publishCursor();
  }

  void selectProgram(GuideProgram program) {
    _focusedChannelId = program.channelId;
    _focusedProgramId = program.id;
    _selected = (channelId: program.channelId, programId: program.id);
    _focusTime = _programFocusTime(program);
    _retainInspection();
    _publishCursor();
  }

  GuideProgram? selectFocusedProgram() {
    final program = focusedProgram;
    if (program != null) selectProgram(program);
    return program;
  }

  void rememberVerticalOffset(double value, double rowHeight) {
    if (value.isFinite && value >= 0 && rowHeight.isFinite && rowHeight > 0) {
      _verticalRowPosition = value / rowHeight;
    }
  }

  void moveVertical(int offset) {
    final visible = channels;
    if (visible.isEmpty) return;
    final current = focusedChannelIndex;
    final target = ((current < 0 ? 0 : current) + offset).clamp(
      0,
      visible.length - 1,
    );
    final programIntent =
        _focusedProgramId != null || _pendingProgramFocus != null;
    _pendingProgramFocus = null;
    _focusedChannelId = visible[target].id;
    if (_followingLive && !_inspectionActive) _focusTime = _clock();
    _selectAtFocusTime();
    if (_inspectionActive) {
      if (!programIntent) _focusedProgramId = null;
      _inspectedProgram = focusedProgram;
      if (programIntent && _focusedProgramId == null) {
        _pendingProgramFocus = (
          channelId: _focusedChannelId!,
          time: _focusTime,
        );
      }
    }
    _publishCursor();
  }

  void page(int offset, int visibleRows) {
    if (channels.isEmpty) return;
    moveVertical(offset * visibleRows.clamp(1, channels.length));
  }

  void moveHorizontal(int offset) {
    if (offset == 0) return;
    _inspectionActive = false;
    _inspectedProgram = null;
    _pendingProgramFocus = null;
    final programs = _focusedChannelId == null
        ? const <GuideProgram>[]
        : row(_focusedChannelId!).programs;
    final current = programs.indexWhere(
      (program) => program.id == _focusedProgramId,
    );
    if (offset > 0 && current == -1 && programs.isNotEmpty) {
      _focusedProgramId = programs.first.id;
      _retainInspection();
      _publishCursor();
      return;
    }
    if (offset < 0 && !canBrowseEarlier && current <= 0) {
      _focusedProgramId = null;
      _retainInspection();
      _publishCursor();
      return;
    }
    if (current >= 0 &&
        current + offset >= 0 &&
        current + offset < programs.length) {
      final selected = programs[current + offset];
      _focusedProgramId = selected.id;
      _focusTime = _programFocusTime(selected);
      if (_focusTime.isBefore(_windowStart) ||
          !_focusTime.isBefore(windowEnd)) {
        _shiftWindow(offset);
      }
    } else {
      _focusTime = _focusTime.add(Duration(minutes: 30 * offset));
      _shiftWindow(offset);
      final latest = windowEnd.isAfter(_windowStart)
          ? windowEnd.subtract(const Duration(microseconds: 1))
          : _windowStart;
      if (_focusTime.isBefore(_windowStart)) {
        _focusTime = _windowStart;
      } else if (_focusTime.isAfter(latest)) {
        _focusTime = latest;
      }
      _selectAtFocusTime();
    }
    _retainInspection();
    _publishCursor();
  }

  bool isInspecting(GuideProgram program) =>
      _focusedChannelId == program.channelId && _focusedProgramId == program.id;

  bool repairFailedTuneInspection(GuideProgram failed) {
    final now = _clock();
    if (!isInspecting(failed) || now.isBefore(failed.scheduled.end)) {
      return false;
    }
    final current = currentProgram(failed.channelId, now);
    if (current == null) return false;
    playToNow();
    focusProgram(current);
    return true;
  }

  void playToNow() {
    _followingLive = true;
    _inspectionActive = false;
    _inspectedProgram = null;
    _pendingProgramFocus = null;
    final now = _clock();
    _focusTime = now;
    _windowStart = _floorHalfHour(now);
    _reloadRows();
  }

  /// Refresh from the existing presentation clock; only transitions reproject.
  void refreshForPresentation() {
    if (_disposed || !_followingLive) return;
    final current = _clock();
    final target = _floorHalfHour(current);
    if (!_inspectionActive) _focusTime = current;
    if (target != _windowStart) {
      _windowStart = target;
      _reloadRows(preserveErrors: true);
    } else if (!_inspectionActive) {
      final previous = _focusedProgramId;
      _selectAtFocusTime();
      if (previous != _focusedProgramId) _publishCursor();
    }
  }

  void _retainInspection([GuideProgram? program]) {
    _pendingProgramFocus = null;
    _inspectionActive = true;
    _inspectedProgram = program ?? focusedProgram;
  }

  void moveWindow(int halfHours) {
    if (halfHours == 0) return;
    final next = _windowStart.add(Duration(minutes: halfHours * 30));
    final target = next.isBefore(_liveBoundary) ? _liveBoundary : next;
    if (target == _windowStart) {
      if (halfHours < 0) {
        _focusedProgramId = null;
        _publishCursor();
      }
      return;
    }
    _pendingProgramFocus = null;
    _followingLive = false;
    _windowStart = target;
    _reloadRows();
  }

  void setSearchQuery(String value) {
    final query = value.trim().toLowerCase();
    if (_searchQuery == query) return;
    _rememberInspection();
    _searchQuery = query;
    _applyFilters();
    _finishFilterSessionIfInactive();
    notifyListeners();
  }

  Future<bool> setGuideHours(int hours) async {
    if (!LineupSettings.guideHoursOptions.contains(hours) ||
        hours == guideHours) {
      return true;
    }
    try {
      await lineup.updateSettings(
        (current) => current.copyWith(guideHours: hours),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void setChannelFilter(ChannelFilterKey filter) {
    if (!_channelFilterEntries.any((entry) => entry.key == filter)) {
      filter = ChannelFilter.all;
      _filterFallbackNoticePending = true;
    } else if (_channelFilterKey == filter) {
      return;
    }
    _rememberInspection();
    _channelFilterKey = filter;
    _applyFilters();
    _finishFilterSessionIfInactive();
    notifyListeners();
  }

  void _shiftWindow(int direction) {
    moveWindow(direction);
  }

  void _selectAtFocusTime() {
    final channelId = _focusedChannelId;
    if (channelId == null) return;
    final programs = row(channelId).programs;
    var match = programs
        .where(
          (program) =>
              !_focusTime.isBefore(program.scheduled.start) &&
              _focusTime.isBefore(program.scheduled.end),
        )
        .firstOrNull;
    if (match == null && programs.isNotEmpty) {
      match = programs.reduce((nearest, candidate) {
        final nearestDistance = _distanceFrom(_focusTime, nearest);
        final candidateDistance = _distanceFrom(_focusTime, candidate);
        return candidateDistance < nearestDistance ? candidate : nearest;
      });
    }
    _focusedProgramId = match?.id;
  }

  DateTime _programFocusTime(GuideProgram program) {
    if (!_focusTime.isBefore(program.scheduled.start) &&
        _focusTime.isBefore(program.scheduled.end)) {
      return _focusTime;
    }
    final current = _clock();
    if (!current.isBefore(program.scheduled.start) &&
        current.isBefore(program.scheduled.end)) {
      return current;
    }
    return program.scheduled.start.add(
      Duration(
        microseconds:
            program.scheduled.end
                .difference(program.scheduled.start)
                .inMicroseconds ~/
            2,
      ),
    );
  }

  void _request(
    Channel channel, {
    bool viewport = false,
    bool prioritize = false,
    bool retrying = false,
    bool pump = true,
  }) {
    if (_disposed || !_channelById.containsKey(channel.id)) return;
    if (_loadingGenerationByChannel[channel.id] == _generation) return;
    if (!retrying &&
        (_rows.containsKey(channel.id) ||
            _failedChannelIds.contains(channel.id))) {
      return;
    }
    final cachedSchedule = _schedules[channel.id];
    if (cachedSchedule != null) {
      _putSchedule(channel.id, cachedSchedule);
      _putRow(channel.id, _projectedRow(channel, cachedSchedule.index));
      _updateFocusAndSelection(channel.id);
      notifyListeners();
      return;
    }
    if (viewport) {
      if (_explicitQueuedIds.contains(channel.id) ||
          !_viewportQueuedIds.add(channel.id)) {
        return;
      }
      _pendingViewport.add(channel);
    } else {
      if (_viewportQueuedIds.remove(channel.id)) {
        _pendingViewport.removeWhere((queued) => queued.id == channel.id);
      }
      if (!_explicitQueuedIds.add(channel.id)) {
        if (prioritize) {
          _pendingExplicit.removeWhere((queued) => queued.id == channel.id);
          _pendingExplicit.addFirst(channel);
        }
        return;
      }
      if (prioritize) {
        _pendingExplicit.addFirst(channel);
      } else {
        _pendingExplicit.add(channel);
      }
    }
    if (pump) _pump();
  }

  void _pump() {
    if (_disposed) return;
    while (_activeLoads < maximumConcurrentLoads &&
        (_pendingExplicit.isNotEmpty || _pendingViewport.isNotEmpty)) {
      final explicit = _pendingExplicit.isNotEmpty;
      final channel = explicit
          ? _pendingExplicit.removeFirst()
          : _pendingViewport.removeFirst();
      if (explicit) {
        _explicitQueuedIds.remove(channel.id);
      } else {
        _viewportQueuedIds.remove(channel.id);
      }
      final generation = _generation;
      _activeLoads++;
      final entry = _schedules[channel.id];
      if (entry != null && entry.retryingPortrait) {
        unawaited(_reloadPortrait(channel, entry));
        continue;
      }
      _loadingGenerationByChannel[channel.id] = generation;
      _putRow(
        channel.id,
        GuideRowData(
          state: _retryingChannelIds.contains(channel.id)
              ? GuideLoadState.retrying
              : GuideLoadState.loading,
        ),
      );
      final cachedSchedule = _schedules.remove(channel.id);
      final loading = cachedSchedule == null
          ? _loadScheduleWithTimeout(channel)
          : Future<ScheduleIndex>.value(cachedSchedule.index);
      if (cachedSchedule != null) _schedules[channel.id] = cachedSchedule;
      unawaited(_loadRow(channel, generation, loading));
    }
  }

  Future<void> _loadRow(
    Channel channel,
    int generation,
    Future<ScheduleIndex> loading,
  ) async {
    try {
      final schedule = await loading;
      if (_disposed ||
          generation != _generation ||
          !_channelById.containsKey(channel.id)) {
        return;
      }
      _loadingGenerationByChannel.remove(channel.id);
      _failedChannelIds.remove(channel.id);
      _retryingChannelIds.remove(channel.id);
      _putSchedule(channel.id, _GuideSchedule(schedule));
      _putRow(channel.id, _projectedRow(channel, schedule));
      _updateFocusAndSelection(channel.id);
    } catch (error) {
      if (_disposed ||
          generation != _generation ||
          !_channelById.containsKey(channel.id)) {
        return;
      }
      _loadingGenerationByChannel.remove(channel.id);
      _retryingChannelIds.remove(channel.id);
      _schedules.remove(channel.id);
      _failedChannelIds.add(channel.id);
      if (error is TimeoutException) {
        lineup.diagnostics.add(DiagnosticEvent.guideScheduleLoadTimedOut, {
          'code': 'timeout',
        });
      }
      _putRow(
        channel.id,
        GuideRowData(state: GuideLoadState.error, error: error),
      );
    } finally {
      _activeLoads--;
      if (!_disposed) {
        _pump();
        notifyListeners();
      }
    }
  }

  Future<ScheduleIndex> _loadScheduleWithTimeout(Channel channel) {
    final result = Completer<ScheduleIndex>();
    late final _GuideLoadDeadline deadline;
    final timeout = Timer(scheduleLoadTimeout, () {
      _loadDeadlines.remove(deadline);
      if (!result.isCompleted) {
        result.completeError(TimeoutException('Guide schedule load timed out'));
      }
    });
    deadline = _GuideLoadDeadline(timeout, result);
    _loadDeadlines.add(deadline);
    void releaseDeadline() {
      timeout.cancel();
      _loadDeadlines.remove(deadline);
    }

    unawaited(_forwardScheduleResult(channel, result));
    return result.future.whenComplete(releaseDeadline);
  }

  Future<void> _forwardScheduleResult(
    Channel channel,
    Completer<ScheduleIndex> result,
  ) async {
    try {
      final schedule = await _loadSchedule(channel);
      if (!result.isCompleted) result.complete(schedule);
    } catch (error, stackTrace) {
      if (!result.isCompleted) result.completeError(error, stackTrace);
    }
  }

  void _putRow(String id, GuideRowData value) {
    _rows.remove(id);
    _rows[id] = value;
    while (_rows.length > maximumCachedRows) {
      final evicted = _rows.keys.firstWhere(
        (id) => !_isLoadInProgress(_rows[id]!.state),
        orElse: () => _rows.keys.first,
      );
      _rows.remove(evicted);
    }
  }

  void _putSchedule(String id, _GuideSchedule value) {
    _schedules.remove(id);
    _schedules[id] = value;
    while (_schedules.length > maximumCachedRows) {
      final evicted = _schedules.keys.first;
      _schedules.remove(evicted);
      // A ready projection needs its index to resolve time outside the window.
      if (_rows[evicted]?.state == GuideLoadState.ready) _rows.remove(evicted);
    }
  }

  void _failProjection(
    String channelId,
    Object error, {
    bool scheduleNotification = true,
  }) {
    _schedules.remove(channelId);
    _retryingChannelIds.remove(channelId);
    _failedChannelIds.add(channelId);
    _putRow(channelId, GuideRowData(state: GuideLoadState.error, error: error));
    if (scheduleNotification) _scheduleProjectionNotification();
  }

  void _scheduleProjectionNotification() {
    if (_disposed) return;
    final generation = _generation;
    final contentGeneration = _contentGeneration;
    if (_projectionNotificationScheduled &&
        _projectionNotificationGeneration == generation &&
        _projectionNotificationContentGeneration == contentGeneration) {
      return;
    }
    _projectionNotificationScheduled = true;
    _projectionNotificationGeneration = generation;
    _projectionNotificationContentGeneration = contentGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_projectionNotificationGeneration == generation &&
          _projectionNotificationContentGeneration == contentGeneration) {
        _projectionNotificationScheduled = false;
      }
      if (_disposed ||
          generation != _generation ||
          contentGeneration != _contentGeneration) {
        return;
      }
      notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // A retry must be able to validate the current window without evicting
  // the working index or publishing a failed row.
  GuideRowData _projectWindow(Channel channel, ScheduleIndex schedule) =>
      GuideRowData(
        state: GuideLoadState.ready,
        programs:
            scheduleWindow(_windowStart, windowEnd, channel.anchor, schedule)
                .map(
                  (scheduled) =>
                      GuideProgram(channelId: channel.id, scheduled: scheduled),
                )
                .toList(growable: false),
      );

  GuideRowData _projectedRow(Channel channel, ScheduleIndex schedule) {
    try {
      return _projectWindow(channel, schedule);
    } on ScheduleBuildException catch (error) {
      _failProjection(channel.id, error, scheduleNotification: false);
      return GuideRowData(state: GuideLoadState.error, error: error);
    }
  }

  void _updateFocusAndSelection(String channelId) {
    final pending = _pendingProgramFocus;
    if (pending?.channelId == channelId && _focusedChannelId == channelId) {
      final program = currentProgram(channelId, pending!.time);
      if (program != null) {
        _focusTime = pending.time;
        _focusedProgramId = program.id;
        _inspectedProgram = program;
        _pendingProgramFocus = null;
      }
    }
    if (_focusedChannelId == channelId && !_inspectionActive) {
      _selectAtFocusTime();
    }
    final selected = _selected;
    if (selected?.channelId != channelId) return;
    final selectedId = selected?.programId;
    if (selectedId == null ||
        !row(channelId).programs.any((program) => program.id == selectedId)) {
      _selected = null;
    }
  }

  void _reprojectCachedRows({bool preserveErrors = false}) {
    final retained = _rows.entries
        .where(
          (entry) =>
              (_isLoadInProgress(entry.value.state) ||
                  (preserveErrors &&
                      entry.value.state == GuideLoadState.error)) &&
              _channelById.containsKey(entry.key),
        )
        .toList(growable: false);
    _rows.clear();
    for (final entry in retained) {
      _rows[entry.key] = entry.value;
    }
    for (final entry in _schedules.entries.toList(growable: false)) {
      final channel = _channelById[entry.key];
      if (channel != null) {
        _rows[entry.key] = _projectedRow(channel, entry.value.index);
      }
    }
    while (_rows.length > maximumCachedRows) {
      final evicted = _rows.keys.firstWhere(
        (id) => !_isLoadInProgress(_rows[id]!.state),
        orElse: () => _rows.keys.first,
      );
      _rows.remove(evicted);
    }
    for (final entry in _schedules.entries.toList(growable: false)) {
      if (_rows.containsKey(entry.key)) _updateFocusAndSelection(entry.key);
    }
  }

  void _reloadRows({bool clearSchedules = false, bool preserveErrors = false}) {
    if (clearSchedules) {
      _inspectionActive = false;
      _inspectedProgram = null;
      _pendingProgramFocus = null;
      _failedChannelIds.clear();
      _retryingChannelIds.clear();
      _loadingGenerationByChannel.clear();
      if (_followingLive) _focusTime = _clock();
      _generation++;
      _pendingExplicit.clear();
      _explicitQueuedIds.clear();
      _pendingViewport.clear();
      _viewportQueuedIds.clear();
      _rows.clear();
      _schedules.clear();
    } else {
      _reprojectCachedRows(preserveErrors: preserveErrors);
    }
    if (clearSchedules) {
      _artwork.clear();
      for (final entry in _cast.values) {
        entry.retire();
      }
      _cast.clear();
      _pendingCast.clear();
    }
    if (clearSchedules) {
      for (final request in _pendingArtwork) {
        if (!request.completer.isCompleted) request.completer.complete(null);
      }
      _pendingArtwork.clear();
    }
    notifyListeners();
  }

  void _reconcileLineup() {
    final old = _channels;
    final focusedIndex = focusedChannelIndex;
    final next = lineup.channels;
    final contentChanged = _contentGeneration != lineup.contentGeneration;
    _contentGeneration = lineup.contentGeneration;
    final lineupChanged =
        contentChanged ||
        (!identical(old, next) && !_listEqualsBy(old, next, _channelEquals));
    final settingsChanged = _settings.guideHours != lineup.settings.guideHours;
    _channels = next;
    _settings = lineup.settings;
    if (contentChanged) {
      _channelFilterKey = ChannelFilter.all;
      _filterFallbackNoticePending = false;
      _searchQuery = '';
      _preservedFocused = null;
      _focusedProgramId = null;
      _selected = null;
    }
    if (lineupChanged) {
      _replaceChannelFilterModel();
      if (!_channelFilterEntries.any(
        (entry) => entry.key == _channelFilterKey,
      )) {
        _channelFilterKey = ChannelFilter.all;
        _filterFallbackNoticePending = true;
        _applyFilters();
        _finishFilterSessionIfInactive();
      } else {
        _updateVisibleChannels();
      }
      if (!_visibleIndexById.containsKey(_focusedChannelId)) {
        if (_visibleChannels.isEmpty) {
          _focusedChannelId = null;
        } else {
          final fallback = focusedIndex < 0
              ? 0
              : focusedIndex.clamp(0, _visibleChannels.length - 1);
          _focusedChannelId = _visibleChannels[fallback].id;
        }
        _focusedProgramId = null;
      }
      if (!_visibleIndexById.containsKey(_selected?.channelId)) {
        _selected = null;
      }
      final schedulesChanged = contentChanged || !_sameSchedulesById(old, next);
      final rowOrderChanged = !_listEqualsBy(
        old,
        next,
        (a, b) => a.id == b.id && a.number == b.number && a.name == b.name,
      );
      if (schedulesChanged || rowOrderChanged || settingsChanged) {
        _reloadRows(clearSchedules: schedulesChanged);
      } else {
        notifyListeners();
      }
    } else if (settingsChanged) {
      _reloadRows();
    } else {
      notifyListeners();
    }
  }

  void _replaceChannelFilterModel() {
    _channelById = {for (final channel in _channels) channel.id: channel};
    _channelFilter = ChannelFilter(_channels);
    _channelFilterEntries = _channelFilter.entries;
  }

  void _updateVisibleChannels() {
    final matching = _channelFilter.channelsFor(_channelFilterKey);
    final query = _searchQuery;
    _visibleChannels = query.isEmpty
        ? matching
        : matching
              .where(
                (channel) =>
                    channel.name.toLowerCase().contains(query) ||
                    '${channel.number}'.contains(query),
              )
              .toList(growable: false);
    _visibleIndexById = {
      for (var index = 0; index < _visibleChannels.length; index++)
        _visibleChannels[index].id: index,
    };
  }

  DateTime get _initialWindowStart => _liveBoundary;
  DateTime get _liveBoundary => _floorHalfHour(_clock());

  void _rememberInspection() {
    final channelId = _focusedChannelId;
    if (channelId == null || _preservedFocused != null) return;
    _preservedFocused = (channelId: channelId, programId: _focusedProgramId);
  }

  void _finishFilterSessionIfInactive() {
    if (_channelFilterKey != ChannelFilter.all || _searchQuery.isNotEmpty) {
      return;
    }
    _preservedFocused = null;
  }

  void _applyFilters() {
    _pendingProgramFocus = null;
    _updateVisibleChannels();
    if (_visibleChannels.isEmpty) {
      _focusedChannelId = null;
      _focusedProgramId = null;
      _selected = null;
      return;
    }
    if (_visibleIndexById.containsKey(_focusedChannelId)) {
      if (!_visibleIndexById.containsKey(_selected?.channelId)) {
        _selected = null;
      }
      return;
    }
    final preserved = _preservedFocused;
    if (preserved != null &&
        _visibleIndexById.containsKey(preserved.channelId)) {
      _focusedChannelId = preserved.channelId;
      _focusedProgramId = preserved.programId;
      _preservedFocused = null;
    } else {
      _focusedChannelId = _visibleChannels.first.id;
      _focusedProgramId = null;
    }
    _inspectionActive =
        _inspectedProgram?.id == _focusedProgramId &&
        _inspectedProgram?.channelId == _focusedChannelId;
    if (!_inspectionActive) _selectAtFocusTime();
    if (!_visibleIndexById.containsKey(_selected?.channelId)) {
      _selected = null;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final entry in _cast.values) {
      entry.retire();
    }
    _cast.clear();
    _pendingCast.clear();
    _pendingProgramFocus = null;
    _failedChannelIds.clear();
    _retryingChannelIds.clear();
    _loadingGenerationByChannel.clear();
    lineup.removeListener(_reconcileLineup);
    _generation++;
    _pendingExplicit.clear();
    _explicitQueuedIds.clear();
    _pendingViewport.clear();
    _viewportQueuedIds.clear();
    for (final deadline in _loadDeadlines) {
      deadline.timer.cancel();
      if (!deadline.result.isCompleted) {
        deadline.result.completeError(StateError('Guide disposed'));
      }
    }
    _loadDeadlines.clear();
    for (final request in _pendingArtwork) {
      if (!request.completer.isCompleted) request.completer.complete(null);
    }
    _pendingArtwork.clear();
    _artwork.clear();
    for (final waiter in _rowWaiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
    _rowWaiters.clear();
    _focus.dispose();
    _selection.dispose();
    super.dispose();
  }
}

// The projection shares the index's lifetime, including eviction, retry and
// generation changes. ListQueue provides constant-time indexing through the
// unmodifiable view and retires expired airings without copying the horizon.
class _GuideSchedule {
  _GuideSchedule(this.index);

  final ScheduleIndex index;
  bool prefetch = true;
  DateTime? portraitFailure;
  bool retryingPortrait = false;
  late final portrait = ListQueue<GuideProgram>();
  late final view = UnmodifiableListView(portrait);
}

class _GuideLoadDeadline {
  const _GuideLoadDeadline(this.timer, this.result);

  final Timer timer;
  final Completer<ScheduleIndex> result;
}

class _ArtworkRequest {
  const _ArtworkRequest(
    this.key,
    this.path,
    this.completer,
    this.generation, {
    this.width,
    this.height,
    this.transcode = false,
  });

  final String key;
  final Uri path;
  final Completer<Uint8List?> completer;
  final int generation;
  final int? width;
  final int? height;

  /// Program artwork resized by the server rather than a cast portrait.
  final bool transcode;
}

bool _channelEquals(Channel left, Channel right) =>
    identical(left, right) ||
    left.id == right.id &&
        left.number == right.number &&
        left.name == right.name &&
        left.builderKey == right.builderKey &&
        left.kind == right.kind &&
        left.favorite == right.favorite &&
        left.sourceLibrariesIncomplete == right.sourceLibrariesIncomplete &&
        canonicalChannelValueEquals(
          left.sourceLibraries,
          right.sourceLibraries,
        ) &&
        canonicalScheduleIdentity(left) == canonicalScheduleIdentity(right);

bool _isLoadInProgress(GuideLoadState state) => switch (state) {
  GuideLoadState.loading || GuideLoadState.retrying => true,
  GuideLoadState.ready || GuideLoadState.error => false,
};

bool _sameSchedulesById(List<Channel> left, List<Channel> right) {
  if (left.length != right.length) return false;
  final byId = {for (final channel in left) channel.id: channel};
  return right.every((channel) {
    final previous = byId[channel.id];
    return identical(previous, channel) ||
        (previous != null &&
            canonicalScheduleIdentity(previous) ==
                canonicalScheduleIdentity(channel));
  });
}

bool _listEqualsBy<T>(List<T> left, List<T> right, bool Function(T, T) equals) {
  if (identical(left, right)) return true;
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (!equals(left[index], right[index])) return false;
  }
  return true;
}

DateTime _floorHalfHour(DateTime value) {
  // Subtract elapsed time from the actual instant, retaining the timezone and
  // the identity of either repeated local hour during a fall-back transition.
  return value.subtract(
    Duration(
      minutes: value.minute % 30,
      seconds: value.second,
      milliseconds: value.millisecond,
      microseconds: value.microsecond,
    ),
  );
}

int _distanceFrom(DateTime time, GuideProgram program) {
  if (time.isBefore(program.scheduled.start)) {
    return program.scheduled.start.difference(time).inMicroseconds;
  }
  return time.difference(program.scheduled.end).inMicroseconds;
}

class _CastEntry {
  _CastEntry(this.item, this.generation);

  final ChannelItem item;
  final int generation;
  final abort = Completer<void>();

  void retire() {
    if (!abort.isCompleted) abort.complete();
  }

  CastView? view;
  DateTime? failedAt;
  bool complete = false;
}

class _GuideFocusSignal extends ChangeNotifier {
  void publish() => notifyListeners();
}
