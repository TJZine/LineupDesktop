import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueListenable, defaultTargetPlatform, setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../app/navigation_shortcuts.dart';
import '../channels/channel.dart';
import '../channels/channel_artwork.dart';
import '../channels/channel_filter.dart';
import '../ui/media_badges.dart';
import '../settings/lineup_settings.dart';
import '../ui/app_theme.dart';
import '../ui/schedule_wall_time.dart';
import '../ui/app_ui.dart';
import '../ui/channel_facts.dart' show handheldChannelFacts;
import '../ui/channel_identity.dart';
import '../ui/handheld_management.dart';
import '../ui/handheld_list_room.dart';
import '../ui/handheld_sheet.dart' show HandheldSheetHandle;
import '../ui/lineup_canvas.dart';
import '../ui/program_text.dart';
import '../ui/resolved_text_style.dart';
import '../ui/text_measure.dart';
import 'artwork_band_color.dart';
import 'focused_ticker.dart';
import 'guide_controller.dart';
import 'guide_playback_placeholder.dart';
import 'guide_program_facts.dart';
import 'handheld_program.dart';
import 'video_icon.dart';

part 'handheld_guide.dart';
part 'handheld_guide_empty.dart';
part 'handheld_guide_focus.dart';
part 'handheld_guide_timeline.dart';

const _guideNoMatchesMessage =
    'No matching channels\nTry another channel name or number.';
const _guideTimelineGutter = 1.0;
const _guideControlRowGap = 6.0;
const _guideEdgeContentInset = 12.0;
const _guideWatchingGap = 20.0;
const _guideWatchingDateGap = 8.0;
const _guideDateMinWidth = 1100.0;
// Cap the scaled TV base before applying the measured number-column adjustment.
// With the reference two-digit column at 130% text, the result is about 350 px.
const _guideTvRailBaseCap = 332.0;
const _guidePictureAspectRatio = 16 / 9;
const _guideReferencePictureHeight = 324.0;
const _guideSynopsisWidthFloor = 400.0;
const _guideDesktopRowFloor = 92.8;
const _guideExtraRowMinimum = 96.0;

/// A width and height in physical pixels.
typedef _PixelSize = ({int width, int height});

class GuideLayoutPolicy {
  const GuideLayoutPolicy._({
    required this.compact,
    required this.timeHeaderHeight,
    required this.padding,
    required this.channelRailWidth,
    required this.showcaseHeight,
    required this.pictureWidth,
    required this.rowHeight,
    required this.rowCount,
    required this.compactLogo,
    required this.minimumIdentityWidth,
  });

  factory GuideLayoutPolicy.forSize(
    Size size, {
    required bool hasPicture,
    double textScale = 1,
    double? numberColumnWidth,
    bool isTv = false,
    double? timeHeaderHeight,
    double? tvControlsHeight,
    double? handheldControlsHeight,
    double tvRowFloor = 0,
    double tvInformationHeight = 0,
    double tvIdentityWidth = 0,
    Size tvPictureMinimum = Size.zero,
    bool mergedBar = false,
  }) {
    final width = size.width.isFinite
        ? size.width.clamp(0.0, 10000.0).toDouble()
        : 0.0;
    final height = size.height.isFinite
        ? size.height.clamp(0.0, 10000.0).toDouble()
        : 0.0;
    final compact = width < LineupLayout.expandedNavigation;
    final padding = horizontalPadding(size);
    const minimumRows = 5;
    final chromeHeight =
        (mergedBar ? 72 : toolbarHeight(size, textScale: textScale)) +
        (mergedBar
            ? 10
            : 10 +
                  (handheldControlsHeight ??
                      tvControlsHeight ??
                      controlsHeight(size, textScale: textScale))) +
        (timeHeaderHeight ?? 38 * textScale);
    final minimumRowHeight = math.max(58 * textScale, tvRowFloor);
    final available = math.max(0.0, height - chromeHeight);
    final pictureControlHeight = controlHeight(size, textScale: textScale);
    final pictureControlsHeight =
        handheldControlsHeight ??
        (controlsWrapForWidth(math.max(0.0, width - 40), textScale: textScale)
            ? pictureControlHeight * 2
            : math.max(56.0, pictureControlHeight));
    final pictureAvailable = math.max(
      0.0,
      height -
          20 -
          (mergedBar ? 72 : toolbarHeight(size, textScale: textScale)) -
          (mergedBar ? 10 : 10 + pictureControlsHeight) -
          (timeHeaderHeight ?? 38 * textScale),
    );
    const pictureRoundingAllowance = 0.005;
    final compactPictureHeight =
        pictureAvailable * 0.3 + pictureRoundingAllowance;
    final referencePictureHeight =
        height - 1080 + _guideReferencePictureHeight + pictureRoundingAllowance;
    final pictureAllocation = math.max(
      0.0,
      math.min(
        math.max(compactPictureHeight, referencePictureHeight),
        pictureAvailable - minimumRowHeight * minimumRows,
      ),
    );
    const showcaseHeightAdjustment = 0.01;
    var showcaseHeight = tvControlsHeight == null
        ? math.max(0.0, pictureAllocation - showcaseHeightAdjustment)
        : math.min(
            math.max(
              height - 1080 + _guideReferencePictureHeight,
              math.max(tvInformationHeight, tvPictureMinimum.height),
            ),
            math.max(0.0, available - minimumRowHeight * minimumRows),
          );
    final widthBudget = math.max(0.0, width - 360 - 12 - 40);
    var rowCount = minimumRows;
    var pictureHeight = showcaseHeight;
    if (tvControlsHeight == null && hasPicture) {
      // Today's visible picture: the band capped at the 324 cu reference.
      final todayPicture = math.min(
        showcaseHeight,
        _guideReferencePictureHeight,
      );
      final todayRow = math.max(
        minimumRowHeight,
        (available - showcaseHeight) / minimumRows,
      );
      // Use the approved study estimate: the bundled row styles measure 44 cu
      // at 100%, outside the handoff tolerance for the 52.7 cu estimate.
      final rowFloor = math.max(_guideDesktopRowFloor, 52.7 * textScale + 16.8);
      final target = width * 0.40 / _guidePictureAspectRatio;
      final rowLimitedBand =
          available - minimumRows * math.min(rowFloor, todayRow);
      final widthLimitedBand =
          math.min(widthBudget, width * 0.5) / _guidePictureAspectRatio;
      // Never smaller than today's visible picture; the 50 % width cap only
      // limits growth (narrow windows keep today's picture).
      final todayVisible = math.min(
        todayPicture,
        widthBudget / _guidePictureAspectRatio,
      );
      showcaseHeight = math.max(
        todayVisible,
        math.min(widthLimitedBand, math.min(target, rowLimitedBand)),
      );
      pictureHeight = showcaseHeight;
      rowCount = math.max(
        minimumRows,
        ((available - showcaseHeight) /
                math.max(_guideExtraRowMinimum, rowFloor))
            .floor(),
      );
    } else if (tvControlsHeight == null) {
      pictureHeight = math.min(_guideReferencePictureHeight, pictureAllocation);
    }
    if (tvControlsHeight != null) {
      rowCount = ((available - showcaseHeight) / minimumRowHeight)
          .floor()
          .clamp(5, 6);
    }
    final rowHeight = math.max(
      minimumRowHeight,
      (available - showcaseHeight) / rowCount,
    );
    final pictureWidth = tvControlsHeight == null
        ? (hasPicture
              ? math.min(pictureHeight * 16 / 9, widthBudget)
              : pictureHeight * 16 / 9)
        : math.max(
            tvPictureMinimum.width,
            math.min(
              pictureHeight * 16 / 9,
              math.min(
                width * .32,
                width -
                    12 -
                    40 -
                    32 -
                    tvIdentityWidth -
                    _guideSynopsisWidthFloor * textScale,
              ),
            ),
          );
    final baseRailWidth =
        (width >= 1800
            ? 300
            : width >= 1100
            ? 208
            : 176) *
        textScale.clamp(1, 1.5);
    final previousNumberWidth = baseRailWidth < 180 ? 40 : 48;
    final railGrowth = numberColumnWidth == null
        ? 0.0
        : numberColumnWidth + 14 * textScale - previousNumberWidth;
    return GuideLayoutPolicy._(
      compact: compact,
      timeHeaderHeight: timeHeaderHeight ?? 38 * textScale,
      padding: padding,
      // Preserve the real number allocation, including wider channel numbers.
      channelRailWidth:
          (isTv
              ? math.min(baseRailWidth, _guideTvRailBaseCap)
              : baseRailWidth) +
          railGrowth,
      showcaseHeight: showcaseHeight,
      pictureWidth: pictureWidth,
      rowHeight: rowHeight,
      rowCount: rowCount,
      compactLogo: showcaseHeight < 180 * textScale,
      minimumIdentityWidth: tvControlsHeight == null ? 0 : tvIdentityWidth,
    );
  }

  double timelineWidthFor(double viewportWidth) =>
      viewportWidth - channelRailWidth - _guideTimelineGutter;

  static double toolbarHeight(Size size, {double textScale = 1}) => 80;

  static double horizontalPadding(Size size) => 0;

  static double availableWidth(Size size) =>
      (size.width - horizontalPadding(size) * 2).clamp(0.0, double.infinity);

  static double controlHeight(Size size, {double textScale = 1}) {
    final fontSize = 18.0;
    final enlargedContent = fontSize * textScale * 1.4 + 16;
    return math.max(48, enlargedContent);
  }

  static bool controlsWrapForWidth(
    double availableWidth, {
    double textScale = 1,
  }) => availableWidth < 1000 * textScale;

  static bool controlsWrap(Size size, {double textScale = 1}) {
    return controlsWrapForWidth(
      availableWidth(size) - _guideEdgeContentInset * 2,
      textScale: textScale,
    );
  }

  static double controlsHeight(Size size, {double textScale = 1}) {
    final height = controlHeight(size, textScale: textScale);
    return controlsWrap(size, textScale: textScale)
        ? height * 2
        : math.max(56, height);
  }

  /// Whole-row offsets, including the trailing edge of the viewport.
  static double snapRowOffset(
    double offset,
    double rowHeight,
    double maxOffset,
  ) {
    if (rowHeight <= 0) return 0;
    final lastRow = ((maxOffset + 0.000001) / rowHeight).floor();
    return (offset / rowHeight).round().clamp(0, lastRow) * rowHeight;
  }

  /// Room below the last row that lets a list of whole rows end with it in
  /// full view. None where the rows fit exactly or not even one fits.
  static double endSpace(double viewport, double rowHeight) {
    final whole = ((viewport + 0.000001) / rowHeight).floor();
    return whole == 0 ? 0 : math.max(0, viewport - whole * rowHeight);
  }

  final bool compact;
  final double timeHeaderHeight;
  final double padding;
  final double channelRailWidth;
  final double showcaseHeight;
  final double pictureWidth;
  final double rowHeight;
  final int rowCount;
  final bool compactLogo;
  final double minimumIdentityWidth;
}

class _GuideRowScrollController extends ScrollController {
  _GuideRowScrollController({
    required this.rowHeight,
    super.initialScrollOffset,
  });

  final double Function() rowHeight;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _GuideRowScrollPosition(
    rowHeight: rowHeight,
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    oldPosition: oldPosition,
  );
}

class _GuideRowScrollPosition extends ScrollPositionWithSingleContext {
  _GuideRowScrollPosition({
    required this.rowHeight,
    required super.physics,
    required super.context,
    required super.initialPixels,
    super.oldPosition,
  });

  final double Function() rowHeight;

  @override
  void jumpTo(double value) => super.jumpTo(
    GuideLayoutPolicy.snapRowOffset(value, rowHeight(), maxScrollExtent),
  );

  @override
  void pointerScroll(double delta) {
    if (delta == 0) return;
    final rows = math.max(1, (delta.abs() / rowHeight()).round());
    super.pointerScroll(delta.sign * rows * rowHeight());
  }
}

class _GuideRowScrollPhysics extends ScrollPhysics {
  const _GuideRowScrollPhysics({required this.rowHeight, super.parent});

  final double rowHeight;

  @override
  _GuideRowScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _GuideRowScrollPhysics(
        rowHeight: rowHeight,
        parent: buildParent(ancestor),
      );

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final direction = velocity.abs() > tolerance.velocity
        ? velocity.sign * rowHeight / 2
        : 0.0;
    final target = GuideLayoutPolicy.snapRowOffset(
      position.pixels + direction,
      rowHeight,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 0.000001) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }
}

class _GuideViewportDemand {
  const _GuideViewportDemand({
    required this.first,
    required this.count,
    required this.channels,
    required this.contentGeneration,
    required this.scheduleGeneration,
  });

  final int first;
  final int count;
  final List<Channel> channels;
  final int contentGeneration;
  final int scheduleGeneration;

  bool matches(_GuideViewportDemand other) =>
      first == other.first &&
      count == other.count &&
      identical(channels, other.channels) &&
      contentGeneration == other.contentGeneration &&
      scheduleGeneration == other.scheduleGeneration;
}

class GuideView extends StatefulWidget {
  const GuideView({
    required this.controller,
    required this.onClose,
    required this.onTune,
    this.onOpenMenu,
    this.onBack,
    this.onSetUpChannels,
    this.setupFocusNode,
    this.showIdleArtwork = false,
    this.pictureInPicture,
    this.handheldFailureStrip,
    this.onOpenPlayer,
    this.playbackMessage,
    this.watchingChannelId,
    this.watchingProgram,
    this.focusNode,
    super.key,
  });

  final GuideController controller;
  final LineupMenuCallback onClose;
  final bool Function()? onBack;
  final Future<void> Function(String channelId) onTune;
  final LineupMenuCallback? onOpenMenu;
  final Widget? pictureInPicture;
  final Widget? handheldFailureStrip;
  final VoidCallback? onSetUpChannels;
  final FocusNode? setupFocusNode;
  final bool showIdleArtwork;
  final VoidCallback? onOpenPlayer;
  final String? playbackMessage;
  final String? watchingChannelId;
  final GuideProgram? watchingProgram;
  final FocusNode? focusNode;

  @override
  State<GuideView> createState() => _GuideViewState();
}

class _GuideViewState extends State<GuideView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _retryFocus = FocusNode(debugLabel: 'Guide retry all schedules');
  final _internalSetupFocus = FocusNode(debugLabel: 'Guide set up channels');
  FocusNode get _setupFocus => widget.setupFocusNode ?? _internalSetupFocus;
  bool get _empty => widget.controller.lineup.channels.isEmpty;
  bool _allVisibleFailed = false;
  final _menuFocus = FocusNode(debugLabel: 'Guide Lineup menu');
  final _guideFocus = FocusNode(debugLabel: 'Guide grid');
  // The grid's node also holds the top bar, so a control of the rows is found
  // by the scope around them.
  final _rowsFocus = FocusNode(
    debugLabel: 'Guide rows',
    canRequestFocus: false,
    skipTraversal: true,
  );
  // On TV the inspected cell has the focus fill only while the grid has the
  // focus. Everywhere else this stays true.
  final _gridFocused = ValueNotifier(true);

  void _syncGridFocus() {
    if (!mounted) return;
    _gridFocused.value =
        !DeviceProfile.of(context).isTv ||
        (widget.focusNode ?? _guideFocus).hasPrimaryFocus ||
        _rowsFocus.hasFocus;
    _leaveEmptyGrid();
  }

  /// A search without a match leaves nothing in the grid to stand on, and the
  /// small picture has no focus look. On TV neither is a stop then.
  bool get _onlyClearSearch =>
      DeviceProfile.of(context).isTv && _canClearSearchFromResults;

  // The shell and the picture's recovery hand the focus to the grid.
  void _leaveEmptyGrid() {
    if ((widget.focusNode ?? _guideFocus).hasPrimaryFocus && _onlyClearSearch) {
      _clearResultsSearchFocus.requestFocus();
    }
  }

  final _channelFilterFocus = FocusNode(debugLabel: 'Guide channel filter');
  final _searchFocus = FocusNode(debugLabel: 'Guide channel search');
  final _searchButtonFocus = FocusNode(debugLabel: 'Guide search channels');
  // The editor moves between the toolbar and schedule when the window resizes.
  final _searchEditorKey = GlobalKey(debugLabel: 'Guide search editor');
  bool _searchExpanded = false;
  bool _mergedBar = false;
  bool get _showSearchEditor =>
      _searchExpanded || widget.controller.searchQuery.isNotEmpty;

  void _openSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _searchFocusChanged() {
    final hasFocus = _searchFocus.hasFocus;
    if (hasFocus == _searchExpanded) return;
    if (!hasFocus &&
        widget.controller.searchQuery.isEmpty &&
        _searchController.text.isNotEmpty) {
      _searchController.clear();
    }
    setState(() => _searchExpanded = hasFocus);
  }

  // TooltipVisibility replaces each tooltip's child when the menu opens.
  // Keep these invokers alive so closing the menu can restore exact focus.
  final _closeFocus = FocusNode(debugLabel: 'Back to player');
  final _earlierFocus = FocusNode(debugLabel: 'Guide earlier');
  final _nowFocus = FocusNode(debugLabel: 'Guide now');
  final _laterFocus = FocusNode(debugLabel: 'Guide later');
  final _hoursFocus = FocusNode(debugLabel: 'Guide hours picker');
  final _clearSearchFocus = FocusNode(debugLabel: 'Guide clear search');
  final _clearResultsSearchFocus = FocusNode(
    debugLabel: 'Guide clear search in results',
  );
  final _removeChannelFilterFocus = FocusNode(
    debugLabel: 'Guide remove channel filter',
  );
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  bool _filterNoticeScheduled = false;
  final _scheduleKey = GlobalKey(debugLabel: 'Guide schedule');
  final _pictureKey = GlobalKey(debugLabel: 'Guide picture recovery');
  final _searchController = TextEditingController();
  final _timeViewport = GlobalKey<_GuideTimeViewportState>();
  DateTime? _handheldTimelineStart;
  final _handheldHorizontal = ScrollController(keepScrollOffset: false);
  late int _timelineGeneration;
  bool _restoredHandheldTimeline = false;
  bool? _lastPortraitComposition;
  late String _observedSearchQuery;
  late int _searchContentGeneration;
  bool _publishingSearchEdit = false;
  late final AnimationController _activityPulse;
  ScrollController? _scroll;
  Timer? _clockTimer;
  late final ValueNotifier<DateTime> _presentationClock;
  int _visibleRows = 8;
  double? _effectiveRowHeight;
  bool _rowHeightAdjustmentScheduled = false;
  bool _revealScheduled = false;
  bool _viewportRequestScheduled = false;
  _GuideViewportDemand? _lastViewportDemand;
  String? _lastFocusedChannelId;
  String? _lastNowLabel;

  ({
    Size size,
    TextScaler scaler,
    TextDirection direction,
    TextTheme theme,
    TextStyle? retryTextStyle,
    Size retryMinimum,
    EdgeInsets retryPadding,
    bool logos,
  })?
  _tvMetricsKey;
  _TvGuideSchema? _tvSchema;

  Set<int> _railNumbers = {};
  ({TextScaler scaler, TextDirection direction, TextStyle style})?
  _railMetricsKey;
  double _numberColumnWidth = 0;

  double _measureNumberColumn(BuildContext context) {
    final numbers = widget.controller.lineup.channels
        .map((c) => c.number)
        .toSet();
    final key = (
      scaler: MediaQuery.textScalerOf(context),
      direction: Directionality.of(context),
      style: DefaultTextStyle.of(context).style.copyWith(
        fontFamily: 'Inter',
        fontSize: 28,
        fontWeight: FontWeight.w500,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
      ),
    );
    if (!setEquals(numbers, _railNumbers) || key != _railMetricsKey) {
      _railNumbers = numbers;
      _railMetricsKey = key;
      final largest = numbers.fold<int>(99, math.max);
      _numberColumnWidth = TextPainter.computeWidth(
        text: TextSpan(text: '$largest', style: key.style),
        textScaler: key.scaler,
        textDirection: key.direction,
        maxLines: 1,
      ).ceilToDouble();
    }
    return _numberColumnWidth;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastFocusedChannelId = widget.controller.focusedChannelId;
    _timelineGeneration = widget.controller.scheduleGeneration;
    _presentationClock = ValueNotifier(widget.controller.now);
    _searchController.text = widget.controller.searchQuery;
    _observedSearchQuery = widget.controller.searchQuery;
    _scheduleFilterFallbackNotice();
    _searchContentGeneration = widget.controller.lineup.contentGeneration;
    _searchController.addListener(_searchChanged);
    _searchFocus.addListener(_searchFocusChanged);
    _activityPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    widget.controller.refreshForPresentation();
    widget.controller.addListener(_changed);
    widget.controller.focus.addListener(_focusChanged);
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _refreshClock();
    });
    _scheduleViewportRequest();
    FocusManager.instance.addListener(_syncGridFocus);
    // The grid usually takes the focus as it opens. Look after that, so the
    // cell doesn't start without its fill.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(_syncGridFocus),
    );
  }

  @override
  void didUpdateWidget(covariant GuideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_showBackToPlayer && _closeFocus.hasFocus) {
      final target = widget.onOpenMenu != null
          ? _menuFocus
          : widget.focusNode ?? _guideFocus;
      target.requestFocus();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredHandheldTimeline || !DeviceProfile.of(context).isHandheld) {
      return;
    }
    _restoredHandheldTimeline = true;
    final stored = PageStorage.maybeOf(context)
        ?.readState(context, identifier: _handheldTimelineStorageKey);
    if (stored
        case (
          final GuideController controller,
          final int generation,
          final DateTime? start,
        )
        when identical(controller, widget.controller) &&
            generation == widget.controller.scheduleGeneration) {
      _handheldTimelineStart = start;
    }
  }

  void _refreshClock() {
    if (!mounted) return;
    widget.controller.refreshForPresentation();
    _presentationClock.value = widget.controller.now;
    _focusChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_syncGridFocus);
    _gridFocused.dispose();
    _rowsFocus.dispose();
    _retryFocus.dispose();
    _internalSetupFocus.dispose();
    _menuFocus.dispose();
    _guideFocus.dispose();
    _channelFilterFocus.dispose();
    _searchFocus.removeListener(_searchFocusChanged);
    _searchFocus.dispose();
    _searchButtonFocus.dispose();
    _closeFocus.dispose();
    _earlierFocus.dispose();
    _nowFocus.dispose();
    _laterFocus.dispose();
    _hoursFocus.dispose();
    _clearSearchFocus.dispose();
    _clearResultsSearchFocus.dispose();
    _removeChannelFilterFocus.dispose();
    _searchController
      ..removeListener(_searchChanged)
      ..dispose();
    _activityPulse.dispose();
    widget.controller.removeListener(_changed);
    widget.controller.focus.removeListener(_focusChanged);
    _clockTimer?.cancel();
    _presentationClock.dispose();
    _handheldHorizontal.dispose();
    _scroll
      ?..removeListener(_scrolled)
      ..dispose();
    super.dispose();
  }

  void _searchChanged() {
    _publishingSearchEdit = true;
    try {
      widget.controller.setSearchQuery(_searchController.text);
    } finally {
      _publishingSearchEdit = false;
    }
  }

  bool get _canClearSearchFromResults =>
      widget.controller.channels.isEmpty &&
      widget.controller.searchQuery.isNotEmpty;

  VoidCallback? get _clearSearchAction =>
      _canClearSearchFromResults ? _clearSearchFromNoMatches : null;

  void _clearSearchFromNoMatches() {
    _searchController.clear();
    final guide = widget.controller;
    if (guide.channels.isEmpty) {
      _openSearch();
      return;
    }
    if (guide.focusedChannelIndex > 0) {
      guide.moveVertical(-guide.focusedChannelIndex);
    }
    (widget.focusNode ?? _guideFocus).requestFocus();
  }

  KeyEventResult _searchKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        (_mergedBar && event.logicalKey == LogicalKeyboardKey.goBack)) {
      if (_mergedBar && widget.controller.searchQuery.isEmpty) {
        _searchController.clear();
        setState(() => _searchExpanded = false);
        _searchButtonFocus.requestFocus();
        return KeyEventResult.handled;
      }
      if (_searchController.text.isNotEmpty) {
        _searchController.clear();
      } else {
        (widget.focusNode ?? _guideFocus).requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (widget.controller.channels.isNotEmpty) {
        (widget.focusNode ?? _guideFocus).requestFocus();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  double _keyboardInset = 0;

  /// The remembered position. On TV, which passes its [viewport], it gives way
  /// by as few rows as bring the cursor's row whole into view.
  double _openingOffset(double rowHeight, double? viewport) {
    var first = (widget.controller.verticalOffsetFor(rowHeight) / rowHeight)
        .round();
    final cursor = widget.controller.focusedChannelIndex;
    if (viewport == null) return first * rowHeight;
    if (cursor >= 0) {
      final whole = math.max(1, ((viewport + 0.000001) / rowHeight).floor());
      first = math.min(cursor, math.max(first, cursor - whole + 1));
    }
    // Channels may have been removed while the Guide was closed. Start the
    // list and its first schedule request at the same legal offset.
    final end = widget.controller.channels.length * rowHeight - viewport;
    return math.min(first * rowHeight, math.max(0.0, end));
  }

  ScrollController _scrollFor(
    double rowHeight, {
    bool compositionChanged = false,
    double? tvViewport,
  }) {
    final existing = _scroll;
    if (existing == null) {
      _effectiveRowHeight = rowHeight;
      final created = _GuideRowScrollController(
        rowHeight: () => _effectiveRowHeight!,
        initialScrollOffset: _openingOffset(rowHeight, tvViewport),
      )..addListener(_scrolled);
      _scroll = created;
      return created;
    }

    final inset = View.of(context).viewInsets.bottom;
    final keyboardMoved =
        DeviceProfile.of(context).isHandheld && inset != _keyboardInset;
    _keyboardInset = inset;
    final previousRowHeight = _effectiveRowHeight;
    if (previousRowHeight == null ||
        (previousRowHeight == rowHeight && !compositionChanged)) {
      _effectiveRowHeight = rowHeight;
      return existing;
    }

    var focusWasVisible = false;
    if (!_rowHeightAdjustmentScheduled && existing.hasClients) {
      widget.controller.rememberVerticalOffset(
        existing.offset,
        previousRowHeight,
      );
      focusWasVisible = _focusedRowVisible(existing.offset, previousRowHeight);
    }
    _effectiveRowHeight = rowHeight;
    if (!_rowHeightAdjustmentScheduled) {
      _rowHeightAdjustmentScheduled = true;
      final handheldRowPosition = DeviceProfile.of(context).isHandheld
          ? widget.controller.verticalOffsetFor(1)
          : null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _rowHeightAdjustmentScheduled = false;
        final currentRowHeight = _effectiveRowHeight;
        if (!mounted || currentRowHeight == null || !existing.hasClients) {
          return;
        }
        final maxOffset = existing.position.maxScrollExtent;
        var offset =
            (handheldRowPosition == null
                    ? widget.controller.verticalOffsetFor(currentRowHeight)
                    : handheldRowPosition * currentRowHeight)
                .clamp(0.0, maxOffset);
        // A row-count drop can push a visible focused row past the last
        // visible row; scroll only as far as that row needs. The keyboard
        // hides rows only for a while, so the first row stays first.
        if (!keyboardMoved &&
            focusWasVisible &&
            !_focusedRowVisible(offset, currentRowHeight)) {
          final index = widget.controller.focusedChannelIndex;
          offset = ((index - _visibleRows + 1) * currentRowHeight).clamp(
            0.0,
            maxOffset,
          );
        }
        existing.jumpTo(offset);
        if (_timeViewport.currentState != null) _checkPortraitFocus();
        _scheduleViewportRequest();
      });
    }
    return existing;
  }

  bool _focusedRowVisible(double offset, double rowHeight) {
    final index = widget.controller.focusedChannelIndex;
    if (index < 0) return false;
    final first = ((offset + 0.000001) / rowHeight).floor();
    return index >= first && index < first + _visibleRows;
  }

  void _scheduleFilterFallbackNotice() {
    if (_filterNoticeScheduled ||
        !widget.controller.filterFallbackNoticePending) {
      return;
    }
    _filterNoticeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _filterNoticeScheduled = false;
      if (!mounted || !widget.controller.filterFallbackNoticePending) return;
      final messenger = _messengerKey.currentState;
      if (messenger == null) return;
      widget.controller.acknowledgeFilterFallbackNotice();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('Filter no longer available. Showing All channels.'),
        ),
      );
    });
  }

  void _changed() {
    if (!mounted) return;
    _scheduleFilterFallbackNotice();
    if (widget.controller.channelFilterKey == ChannelFilter.all &&
        _removeChannelFilterFocus.hasFocus) {
      _channelFilterFocus.requestFocus();
    }
    if (_timelineGeneration != widget.controller.scheduleGeneration) {
      _timelineGeneration = widget.controller.scheduleGeneration;
      _handheldTimelineStart = null;
      // Retire just the horizontal activity. The row list owns independent
      // scroll state and must stay mounted through a programming change.
      if (_handheldHorizontal.hasClients) {
        _handheldHorizontal.jumpTo(
          _handheldHorizontal.position.minScrollExtent,
        );
      }
    }
    final searchQuery = widget.controller.searchQuery;
    final contentGeneration = widget.controller.lineup.contentGeneration;
    final externalSearchChange =
        !_publishingSearchEdit &&
        (searchQuery != _observedSearchQuery ||
            contentGeneration != _searchContentGeneration);
    _observedSearchQuery = searchQuery;
    _searchContentGeneration = contentGeneration;
    if (externalSearchChange) {
      _searchController.value = TextEditingValue(
        text: searchQuery,
        selection: TextSelection.collapsed(offset: searchQuery.length),
      );
    }
    _syncActivityPulse();
    setState(() {});
    _focusChanged();
    _leaveEmptyGrid();
  }

  void _focusChanged() {
    if (!mounted) return;
    final nowLabel = _guideNowLabel(widget.controller);
    if (_lastNowLabel != null && _lastNowLabel != nowLabel) {
      // The control's width can change at a window boundary. Recompute its
      // layout only for that clock transition, not every focus notification.
      setState(() {});
    }
    _lastNowLabel = nowLabel;
    final focusedChannelId = widget.controller.focusedChannelId;
    final revealFocus = focusedChannelId != _lastFocusedChannelId;
    _lastFocusedChannelId = focusedChannelId;
    if (!revealFocus) return;
    // Reconciliation publishes the replacement selection before _changed
    // receives the new schedule. Portrait navigation reveals its own rows.
    if (_timeViewport.currentState != null &&
        _timelineGeneration != widget.controller.scheduleGeneration) {
      return;
    }
    if (_revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      final scroll = _scroll;
      final rowHeight = _effectiveRowHeight;
      if (!mounted ||
          scroll == null ||
          !scroll.hasClients ||
          rowHeight == null) {
        return;
      }
      final index = widget.controller.focusedChannelIndex;
      if (index < 0) return;
      if (!_focusedRowVisible(scroll.offset, rowHeight)) {
        final target = (index * rowHeight).clamp(
          0.0,
          scroll.position.maxScrollExtent,
        );
        scroll.jumpTo(target);
      }
      _scheduleViewportRequest();
    });
  }

  void _syncActivityPulse() {
    final active =
        !widget.controller.lineup.settings.reduceMotion &&
        widget.controller.activeLoadCount > 0;
    if (active && !_activityPulse.isAnimating) {
      _activityPulse.repeat();
    } else if (!active && _activityPulse.isAnimating) {
      _activityPulse
        ..stop()
        ..value = 0.5;
    }
  }

  void _scrolled() {
    if (mounted && _timeViewport.currentState != null) _checkPortraitFocus();
    if (mounted) setState(() {});
    _scheduleViewportRequest();
  }

  void _scheduleViewportRequest() {
    if (!mounted || _viewportRequestScheduled) return;
    _viewportRequestScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportRequestScheduled = false;
      if (mounted) _requestViewport();
    });
  }

  void _requestViewport() {
    final scroll = _scroll;
    final rowHeight = _effectiveRowHeight;
    if (!mounted ||
        scroll == null ||
        rowHeight == null ||
        _rowHeightAdjustmentScheduled) {
      return;
    }
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    final row = ((offset + 0.000001) / rowHeight).floor();
    final first = DeviceProfile.of(context).isHandheld ? math.max(0, row) : row;
    if (scroll.hasClients) {
      widget.controller.rememberVerticalOffset(scroll.offset, rowHeight);
    }
    final demand = _GuideViewportDemand(
      first: first,
      count: _visibleRows,
      channels: widget.controller.channels,
      contentGeneration: widget.controller.lineup.contentGeneration,
      scheduleGeneration: widget.controller.scheduleGeneration,
    );
    if ((_lastViewportDemand?.matches(demand) ?? false) &&
        !widget.controller.needsViewportRefresh(first, _visibleRows)) {
      return;
    }
    _lastViewportDemand = demand;
    widget.controller.requestViewport(first, _visibleRows);
    _syncActivityPulse();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final rawKey = event.logicalKey;
    final key =
        tvRemoteKeyAlias(rawKey, enabled: DeviceProfile.of(context).isTv) ??
        rawKey;
    final keyboard = HardwareKeyboard.instance;
    final commandModified =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed;
    // Let macOS redispatch Control-Command-F to the native fullscreen menu.
    final nativeFullscreenChord =
        defaultTargetPlatform == TargetPlatform.macOS &&
        keyboard.isControlPressed &&
        keyboard.isMetaPressed;
    if (key == LogicalKeyboardKey.keyF &&
        commandModifier(keyboard) &&
        !nativeFullscreenChord &&
        !_empty) {
      if (LineupCanvas.usesPortraitCompositionOf(context)) {
        unawaited(_openHandheldChannelSearch(context, _searchController));
      } else {
        _openSearch();
      }
      return KeyEventResult.handled;
    }
    final isAndroidTvMenu =
        DeviceProfile.of(context).isTv &&
        rawKey == LogicalKeyboardKey.contextMenu;
    if (key == LogicalKeyboardKey.keyI &&
        isAndroidTvMenu &&
        widget.onOpenMenu != null) {
      final invokerContext = _menuFocus.context ?? context;
      widget.onOpenMenu!(
        invokerContext,
        _setupFocus.hasPrimaryFocus ? _setupFocus : _menuFocus,
      );
      return KeyEventResult.handled;
    }
    if (_searchFocus.hasFocus && !commandModified) {
      return KeyEventResult.ignored;
    }
    final contextualBack =
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.goBack;
    if (contextualBack && widget.onBack != null) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      return widget.onBack!() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.goBack ||
        (key == LogicalKeyboardKey.keyG && !commandModified) ||
        key == LogicalKeyboardKey.f2) {
      final primary = FocusManager.instance.primaryFocus;
      final invoker =
          primary != null &&
              primary.parent != null &&
              primary.context?.mounted == true &&
              primary.canRequestFocus
          ? primary
          : node;
      widget.onClose(invoker.context ?? context, invoker);
      return KeyEventResult.handled;
    }
    if (_empty &&
        DeviceProfile.of(context).isTv &&
        _setupFocus.hasPrimaryFocus &&
        key == LogicalKeyboardKey.arrowUp &&
        _menuFocus.context?.mounted == true) {
      _menuFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp &&
        DeviceProfile.of(context).isTv &&
        _canClearSearchFromResults &&
        (_clearResultsSearchFocus.hasPrimaryFocus || node.hasPrimaryFocus)) {
      _searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (_timeViewport.currentState != null) {
      return _portraitKey(event, commandModified);
    }
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    return _gridKey(node, event);
  }

  KeyEventResult _gridKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final isTv = DeviceProfile.of(context).isTv;
    final key =
        tvRemoteKeyAlias(event.logicalKey, enabled: isTv) ?? event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final commandModified =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (isTv && widget.controller.focusedChannelIndex == 0) {
        _focusNearestToolbarControl();
      } else {
        widget.controller.moveVertical(-1);
      }
    } else if (key == LogicalKeyboardKey.arrowDown) {
      if (_canClearSearchFromResults) {
        _clearResultsSearchFocus.requestFocus();
      } else {
        widget.controller.moveVertical(1);
      }
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      widget.controller.moveHorizontal(-1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      if (_allVisibleFailed) {
        _retryFocus.requestFocus();
      } else if (widget.controller.lineup.channels.isEmpty) {
        _setupFocus.requestFocus();
      } else {
        widget.controller.moveHorizontal(1);
      }
    } else if (key == LogicalKeyboardKey.pageUp) {
      widget.controller.page(-1, _visibleRows);
    } else if (key == LogicalKeyboardKey.pageDown) {
      widget.controller.page(1, _visibleRows);
    } else if (key == LogicalKeyboardKey.mediaPlay ||
        (key == LogicalKeyboardKey.keyP && !commandModified) ||
        key == LogicalKeyboardKey.home) {
      _returnToNow();
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.select) {
      if (isTv && event is KeyRepeatEvent) return KeyEventResult.handled;
      final selected = widget.controller.selectFocusedProgram();
      if (selected?.isCurrentAt(widget.controller.now) == true) {
        unawaited(widget.onTune(selected!.channelId));
      } else if (isTv && selected == null && !_allVisibleFailed) {
        final channelId = widget.controller.focusedChannelId;
        if (channelId != null &&
            widget.controller.row(channelId).state == GuideLoadState.error) {
          unawaited(widget.controller.retry(channelId));
        }
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  List<FocusNode> _toolbarFocusOrder() => _empty
      ? [_menuFocus]
      : [
          if (_mergedBar) _menuFocus,
          _channelFilterFocus,
          if (widget.controller.channelFilterKey != ChannelFilter.all)
            _removeChannelFilterFocus,
          if (!_mergedBar || _showSearchEditor) ...[
            _searchFocus,
            if (_searchController.text.isNotEmpty) _clearSearchFocus,
          ],
          if (!_mergedBar || !_showSearchEditor) ...[
            _earlierFocus,
            _nowFocus,
            _laterFocus,
            _hoursFocus,
          ],
          if (_mergedBar && !_showSearchEditor) _searchButtonFocus,
          if (!_mergedBar) _menuFocus,
          if (_showBackToPlayer) _closeFocus,
        ];

  void _focusNearestToolbarControl() {
    Rect? programRect;
    Rect? timelineRect;
    final programId = widget.controller.focusedProgramId;
    final programKey = programId == null ? null : ValueKey(programId);
    final timelineKey = ValueKey(
      'guide-timeline-${widget.controller.focusedChannelId}',
    );
    // Search only the mounted viewport, on demand. Cells retain their stable
    // keys and parents as inspection moves between programs and channels.
    void measure(Element element) {
      if ((programKey != null && element.widget.key == programKey) ||
          element.widget.key == timelineKey) {
        final box = element.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          final rect = Rect.fromPoints(
            box.localToGlobal(Offset.zero),
            box.localToGlobal(box.size.bottomRight(Offset.zero)),
          );
          if (programKey != null && element.widget.key == programKey) {
            programRect = rect;
          }
          if (element.widget.key == timelineKey) timelineRect = rect;
        }
      }
      if (programRect == null || timelineRect == null) {
        element.visitChildElements(measure);
      }
    }

    (_scheduleKey.currentContext as Element?)?.visitChildElements(measure);
    final visibleProgramRect = programRect != null && timelineRect != null
        ? programRect!.intersect(timelineRect!)
        : null;
    final targetX = visibleProgramRect != null && !visibleProgramRect.isEmpty
        ? visibleProgramRect.center.dx
        : programRect?.center.dx ??
              (timelineRect?.left ?? 0) + (timelineRect?.width ?? 0) / 2;
    final nodes = _toolbarFocusOrder();
    FocusNode? nearest;
    var nearestDistance = double.infinity;
    for (final node in nodes) {
      if (!node.canRequestFocus) continue;
      final renderObject = node.context?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) continue;
      final center = renderObject.localToGlobal(
        renderObject.size.center(Offset.zero),
      );
      final distance = (center.dx - targetX).abs();
      if (distance < nearestDistance) {
        nearest = node;
        nearestDistance = distance;
      }
    }
    (nearest ?? _searchFocus).requestFocus();
  }

  // Recovery is supplied by the shell. Discover only the existing typed
  // placeholder's enabled action buttons; do not infer actions from copy or
  // include arbitrary video-surface descendants in this TV wrap shortcut.
  List<FocusNode> _pictureRecoveryActions() {
    final actions = <FocusNode>[];
    void findButtonFocus(Element element) {
      final child = element.widget;
      if (child is Focus) {
        FocusNode? focus;
        element.visitChildElements(
          (child) => focus ??= Focus.maybeOf(child, createDependency: false),
        );
        if (focus?.canRequestFocus == true) {
          final picture = _pictureKey.currentContext?.findRenderObject();
          final action = focus!.context?.findRenderObject();
          if (picture is RenderBox &&
              action is RenderBox &&
              picture.hasSize &&
              action.hasSize &&
              !action.size.isEmpty) {
            final visible = Offset.zero & picture.size;
            final bounds = MatrixUtils.transformRect(
              action.getTransformTo(picture),
              Offset.zero & action.size,
            );
            final shown = visible.intersect(bounds);
            if (shown.width >= bounds.width - .1 &&
                shown.height >= bounds.height - .1) {
              actions.add(focus!);
            }
          }
          return;
        }
      }
      element.visitChildElements(findButtonFocus);
    }

    void findActions(Element element, GuidePlaybackPlaceholder placeholder) {
      final child = element.widget;
      if (child is TextButton &&
          child.onPressed != null &&
          (child.onPressed == placeholder.onRetry ||
              child.onPressed == placeholder.onNextChannel)) {
        element.visitChildElements(findButtonFocus);
        return;
      }
      element.visitChildElements((child) => findActions(child, placeholder));
    }

    void findPlaceholder(Element element) {
      final child = element.widget;
      if (child is GuidePlaybackPlaceholder) {
        if (child.unavailable) {
          element.visitChildElements((element) => findActions(element, child));
        }
        return;
      }
      element.visitChildElements(findPlaceholder);
    }

    (_pictureKey.currentContext as Element?)?.visitChildElements(
      findPlaceholder,
    );
    return actions;
  }

  KeyEventResult _pictureRecoveryKey(FocusNode node, KeyEvent event) {
    if (!_mergedBar ||
        !DeviceProfile.of(context).isTv ||
        ModalRoute.of(context)?.isCurrent == false ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final actions = _pictureRecoveryActions();
    final index = actions.indexWhere((action) => action.hasPrimaryFocus);
    if (index < 0) return KeyEventResult.ignored;
    final key =
        tvRemoteKeyAlias(event.logicalKey, enabled: true) ?? event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      _channelFilterFocus.requestFocus();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      (widget.focusNode ?? _guideFocus).requestFocus();
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final next = (index + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1))
          .clamp(0, actions.length - 1);
      actions[next].requestFocus();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _toolbarKey(FocusNode node, KeyEvent event) {
    if (!DeviceProfile.of(context).isTv && !_mergedBar) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // Desktop's field owns its primary editing focus; TV has a separate
    // navigation node, whose existing bar/IME handling stays below.
    if (!DeviceProfile.of(context).isTv && _searchFocus.hasFocus) {
      return KeyEventResult.ignored;
    }
    final key =
        tvRemoteKeyAlias(
          event.logicalKey,
          enabled: DeviceProfile.of(context).isTv,
        ) ??
        event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp &&
        _mergedBar &&
        DeviceProfile.of(context).isTv &&
        _channelFilterFocus.hasPrimaryFocus &&
        ModalRoute.of(context)?.isCurrent != false) {
      final actions = _pictureRecoveryActions();
      if (actions.isNotEmpty) {
        actions.first.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_empty && widget.onSetUpChannels == null) {
        return KeyEventResult.ignored;
      }
      final target = _empty
          ? _setupFocus
          : _canClearSearchFromResults
          ? _clearResultsSearchFocus
          : widget.focusNode ?? _guideFocus;
      target.requestFocus();
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null ||
        (_searchFocus.hasFocus && !_searchFocus.hasPrimaryFocus)) {
      return KeyEventResult.ignored;
    }
    final nodes = _toolbarFocusOrder();
    final index = nodes.indexWhere((candidate) => candidate.hasPrimaryFocus);
    if (index < 0) return KeyEventResult.ignored;
    final delta = key == LogicalKeyboardKey.arrowLeft ? -1 : 1;
    var next = index + delta;
    while (next >= 0 && next < nodes.length && !nodes[next].canRequestFocus) {
      next += delta;
    }
    if (next < 0 || next >= nodes.length) return KeyEventResult.handled;
    nodes[next].requestFocus();
    return KeyEventResult.handled;
  }

  bool get _showBackToPlayer =>
      !DeviceProfile.of(context).isTv && widget.watchingChannelId != null;

  Widget _toolbar({Widget? controls}) => _Toolbar(
    controls: controls,
    controller: widget.controller,
    clock: _presentationClock,
    showBackToPlayer: _showBackToPlayer,
    watchingChannelId: widget.watchingChannelId,
    watchingProgram: widget.watchingProgram,
    onClose: widget.onClose,
    onOpenMenu: widget.onOpenMenu,
    menuFocus: _menuFocus,
    closeFocus: _closeFocus,
    onKeyEvent: _toolbarKey,
  );

  Widget _showcase(GuideLayoutPolicy policy) => SizedBox(
    height: policy.showcaseHeight,
    child: ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller.focus,
        widget.controller.selection,
        _presentationClock,
      ]),
      builder: (context, _) => _GuideShowcase(
        controller: widget.controller,
        picture: widget.pictureInPicture == null
            ? null
            : Focus(
                key: _pictureKey,
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _pictureRecoveryKey,
                child: widget.pictureInPicture!,
              ),
        showIdleArtwork: widget.showIdleArtwork,
        pictureWidth: policy.pictureWidth,
        compactLogo: policy.compactLogo,
        minimumIdentityWidth: policy.minimumIdentityWidth,
        playbackMessage: widget.playbackMessage,
        onOpenPlayer: widget.onOpenPlayer,
        pictureTakesFocus: !_onlyClearSearch,
      ),
    ),
  );

  // The controls row already starts at the rail's leading content inset.
  // Keep both picker edges inside the matching rail content bounds.
  double _filterPickerWidth(GuideLayoutPolicy policy) =>
      policy.channelRailWidth - _guideEdgeContentInset * 2;

  Widget _controls(
    GuideLayoutPolicy policy, {
    bool merged = false,
    bool searchOnly = false,
  }) => _GuideControls(
    key: const Key('guide-control-content'),
    controller: widget.controller,
    pickerWidth: _filterPickerWidth(policy),
    onNow: _returnToNow,
    searchController: _searchController,
    searchEditorKey: _searchEditorKey,
    channelFilterFocus: _channelFilterFocus,
    searchFocus: _searchFocus,
    earlierFocus: _earlierFocus,
    nowFocus: _nowFocus,
    laterFocus: _laterFocus,
    hoursFocus: _hoursFocus,
    clearSearchFocus: _clearSearchFocus,
    removeChannelFilterFocus: _removeChannelFilterFocus,
    onSearchKey: _searchKey,
    onKeyEvent: _toolbarKey,
    merged: merged,
    searchOnly: searchOnly,
    searchExpanded: _showSearchEditor,
    searchButtonFocus: _searchButtonFocus,
    onOpenSearch: _openSearch,
  );

  bool _barFits(BuildContext context, double width, GuideLayoutPolicy policy) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final theme = Theme.of(context);
    double text(String value, TextStyle style) =>
        _textWidth(value, style, scaler, direction);
    final button = theme.textButtonTheme.style!;
    final padding = button.padding!.resolve({})!.resolve(direction);
    final minimum = button.minimumSize!.resolve({})!;
    final metrics = _GuideControlsMetrics.resolve(
      context,
      widget.controller,
      DeviceProfile.of(context).isHandheld
          ? width - _guideEdgeContentInset * 2
          : width,
      _filterPickerWidth(policy),
    );
    final lockup =
        30 +
        14 +
        text(
          'LINEUP',
          const TextStyle(fontFamily: 'Arimo', fontSize: 22, letterSpacing: 3),
        ) +
        (widget.onOpenMenu == null
            ? 0
            : 36 + (DeviceProfile.of(context).isTv ? 40 : 0));
    final date = ScheduleWallTime(widget.controller.now).headerLabel(context);
    final dateWidth = text(
      date,
      theme.textTheme.bodyMedium!.copyWith(fontSize: 18),
    );
    final target = math.max(48.0, LineupTouchTarget.headerExtentOf(context));
    final closeWidth = _showBackToPlayer
        ? 8 +
              math.max(
                minimum.width,
                text('Back to player', button.textStyle!.resolve({})!) +
                    padding.horizontal,
              )
        : 0;
    final label = widget.controller.selectedChannelFilter;
    final labelWidth = label.key == ChannelFilter.all
        ? 0.0
        : text(
                label.label,
                theme.textTheme.bodyMedium!.copyWith(fontSize: 16),
              ) +
              target +
              8;
    final controlsWidth =
        _filterPickerWidth(policy) +
        8 +
        labelWidth +
        math.max(340.0, metrics.navigationWidth + 8 + target);
    final trailingGap =
        widget.watchingChannelId != null &&
            widget.controller.lineup.settings.nowWatchingBanner &&
            MediaQuery.sizeOf(context).width >= _guideDateMinWidth
        ? _guideWatchingGap + _guideWatchingDateGap
        : 24.0;
    final requiredWidth =
        lockup + 20 + controlsWidth + trailingGap + dateWidth + closeWidth + 24;
    return metrics.height <= 72 && requiredWidth <= width;
  }

  OutlinedButton _retrySchedules() => OutlinedButton(
    focusNode: _retryFocus,
    onPressed: () {
      widget.controller.retryFailedRows();
      (widget.focusNode ?? _guideFocus).requestFocus();
    },
    child: const Text('Retry'),
  );

  /// On TV the grid owns the arrows of every control in its rows. A failed
  /// row's Retry has no cell of its own to pass them on.
  KeyEventResult _rowsKey(FocusNode node, KeyEvent event) {
    if (!DeviceProfile.of(context).isTv ||
        widget.controller.channels.isEmpty ||
        event is KeyUpEvent ||
        !_arrowKeys.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    final row = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<_GuideRow>();
    final index = row == null
        ? null
        : widget.controller.visibleChannelIndex(row.channel.id);
    if (index != null && index != widget.controller.focusedChannelIndex) {
      widget.controller.moveVertical(
        index - widget.controller.focusedChannelIndex,
      );
    }
    (widget.focusNode ?? _guideFocus).requestFocus();
    return _gridKey(node, event);
  }

  static final _arrowKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  // Arrow keys leave Retry for the rows beside it.
  Widget _retryInSchedule(Widget retry) => Focus(
    onKeyEvent: (node, event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      final step = switch (event.logicalKey) {
        LogicalKeyboardKey.arrowLeft => 0,
        LogicalKeyboardKey.arrowUp => -1,
        LogicalKeyboardKey.arrowDown => 1,
        _ => null,
      };
      if (step == null || event is! KeyDownEvent) {
        // The rest of the arrows stay in the grid on TV, held ones included.
        return DeviceProfile.of(context).isTv &&
                _arrowKeys.contains(event.logicalKey)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      (widget.focusNode ?? _guideFocus).requestFocus();
      if (step != 0) widget.controller.moveVertical(step);
      return KeyEventResult.handled;
    },
    child: retry,
  );

  Widget _inlineScheduleFailure() => Align(
    alignment: Alignment.topCenter,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: Semantics(
            header: true,
            child: const Text("Schedules couldn’t load"),
          ),
        ),
        const SizedBox(width: 12),
        _retryInSchedule(LineupTouchTarget.button(_retrySchedules())),
      ],
    ),
  );

  Widget _schedule(
    GuideLayoutPolicy policy,
    List<Channel> channels, {
    required bool compositionChanged,
    double? searchHeight,
    bool pinRuler = true,
  }) {
    final pinnedRulerHeight = pinRuler ? policy.timeHeaderHeight : 0.0;
    // On TV the opening position needs the height of the rows' viewport.
    if (_scroll != null || !DeviceProfile.of(context).isTv) {
      _scrollFor(policy.rowHeight, compositionChanged: compositionChanged);
    }
    final sourceRowFloor = DeviceProfile.of(context).isTv
        ? 78.0
        : _guideDesktopRowFloor;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final showProvenance =
        policy.rowHeight + 0.000001 >= sourceRowFloor * textScale;
    // The larger channel number and label keep their pre-L40 threshold; only
    // the source line moved to the L40 row floor.
    final largeRail = policy.rowHeight + 0.000001 >= 78 * textScale;
    return Column(
      key: _scheduleKey,
      children: [
        if (searchHeight != null)
          SizedBox(
            height: searchHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: _guideEdgeContentInset,
              ),
              child: _controls(policy, searchOnly: true),
            ),
          )
        else if (!_mergedBar)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _guideEdgeContentInset,
            ),
            child: _controls(policy),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scroll =
                  _scroll ??
                  _scrollFor(
                    policy.rowHeight,
                    tvViewport: constraints.maxHeight - pinnedRulerHeight,
                  );
              // Before the first layout the list has no position yet. On TV it
              // can open anywhere.
              final offset = scroll.hasClients
                  ? scroll.offset
                  : DeviceProfile.of(context).isTv
                  ? scroll.initialScrollOffset
                  : 0.0;
              final visible = GuideGeometry.visibleRows(
                // Dividing a whole-row offset can land just below its row.
                scrollOffset: offset + 0.000001,
                viewportHeight:
                    constraints.maxHeight - pinnedRulerHeight + 0.000001,
                rowHeight: policy.rowHeight,
                totalRows: channels.length,
              );
              _visibleRows = visible.count;
              final lastVisible =
                  ((offset + constraints.maxHeight - pinnedRulerHeight) /
                          policy.rowHeight)
                      .ceil()
                      .clamp(0, channels.length);
              _allVisibleFailed =
                  lastVisible > visible.first &&
                  channels
                      .skip(visible.first)
                      .take(lastVisible - visible.first)
                      .every(
                        (channel) =>
                            widget.controller.row(channel.id).state ==
                            GuideLoadState.error,
                      );
              // In a shallow handheld grid an overlay would cover the only
              // results. Keep the same retry-all action in the rows instead.
              final inlineFailure =
                  _allVisibleFailed &&
                  DeviceProfile.of(context).isHandheld &&
                  (searchHeight != null ||
                      constraints.maxHeight - pinnedRulerHeight <
                          2 * policy.rowHeight);
              // Without a program there is nothing to time, so the ruler makes
              // room where Retry doesn't fit under it. It gives up one row at
              // most: a second one could hold programs that did load.
              final retryHeight =
                  math.max(
                    56,
                    GuideLayoutPolicy.controlHeight(
                      constraints.biggest,
                      textScale: textScale,
                    ),
                  ) +
                  4;
              final showRuler =
                  pinRuler &&
                  !(inlineFailure &&
                      constraints.maxHeight - pinnedRulerHeight < retryHeight);
              final rulerHeight = showRuler
                  ? policy.timeHeaderHeight
                  : pinRuler
                  ? math.max(0.0, constraints.maxHeight - policy.rowHeight)
                  : 0.0;
              Widget? replacement(int index) {
                if (!_allVisibleFailed) return null;
                if (inlineFailure && index == visible.first) {
                  return _inlineScheduleFailure();
                }
                return const SizedBox.expand();
              }

              _scheduleViewportRequest();
              final timelineWidth = policy.timelineWidthFor(
                constraints.maxWidth,
              );
              Widget row(BuildContext context, int index) => _GuideRow(
                channel: channels[index],
                numberColumnWidth: _numberColumnWidth,
                watchingChannelId: widget.watchingChannelId,
                controller: widget.controller,
                clock: _presentationClock,
                railWidth: policy.channelRailWidth,
                replacement: replacement(index),
                showProvenance: showProvenance,
                largeRail: largeRail,
                onTune: widget.onTune,
                activityPulse: _activityPulse,
                gridFocused: _gridFocused,
                onGridKey: _gridKey,
              );
              final ruler = ListenableBuilder(
                listenable: Listenable.merge([
                  widget.controller.focus,
                  _presentationClock,
                ]),
                builder: (context, _) => _TimeHeader(
                  controller: widget.controller,
                  railWidth: policy.channelRailWidth,
                  height: policy.timeHeaderHeight,
                ),
              );
              final empty = Center(
                child: _GuideNoMatches(
                  onClearSearch: _clearSearchAction,
                  focusNode: _clearResultsSearchFocus,
                ),
              );
              Widget rows([double end = 0]) => ListView.builder(
                key: const Key('guide-schedule-list'),
                controller: scroll,
                physics: _GuideRowScrollPhysics(rowHeight: policy.rowHeight),
                padding: EdgeInsets.only(bottom: end),
                itemExtent: policy.rowHeight,
                itemCount: channels.length,
                itemBuilder: row,
              );
              final roster = channels.isEmpty
                  ? empty
                  : DeviceProfile.of(context).isHandheld
                  // Rows stop whole. This lets the last one, too.
                  ? LayoutBuilder(
                      builder: (context, viewport) => rows(
                        GuideLayoutPolicy.endSpace(
                          viewport.maxHeight,
                          policy.rowHeight,
                        ),
                      ),
                    )
                  : rows();
              return Stack(
                children: [
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      widget.controller.focus,
                      _presentationClock,
                    ]),
                    builder: (context, _) {
                      final now = widget.controller.now;
                      final fraction =
                          now
                              .difference(widget.controller.windowStart)
                              .inMicroseconds /
                          widget.controller.windowEnd
                              .difference(widget.controller.windowStart)
                              .inMicroseconds;
                      if (inlineFailure ||
                          channels.isEmpty ||
                          !(fraction >= 0 && fraction < 1)) {
                        return const SizedBox.shrink();
                      }
                      return Positioned(
                        left:
                            policy.channelRailWidth +
                            _guideTimelineGutter +
                            timelineWidth * fraction,
                        top: rulerHeight / 2,
                        bottom: 0,
                        child: Semantics(
                          container: true,
                          label: 'Current time',
                          child: IgnorePointer(
                            child: Container(
                              key: const Key('guide-now-line'),
                              width: 2,
                              color: LineupTheme.of(context).liveAccent,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  Column(
                    children: [
                      if (showRuler) ruler else SizedBox(height: rulerHeight),
                      Expanded(
                        child: Focus(
                          focusNode: _rowsFocus,
                          onKeyEvent: _rowsKey,
                          includeSemantics: false,
                          child: roster,
                        ),
                      ),
                    ],
                  ),
                  if (_allVisibleFailed && !inlineFailure)
                    Positioned(
                      left: policy.channelRailWidth + _guideTimelineGutter,
                      right: 0,
                      top: rulerHeight,
                      bottom: 0,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                "Schedules couldn’t load",
                                style: Theme.of(context).textTheme.titleLarge,
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _retryInSchedule(_retrySchedules()),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final channels = widget.controller.channels;
    _lastNowLabel = _guideNowLabel(widget.controller);
    final roles = LineupTheme.of(context);
    return ScaffoldMessenger(
      key: _messengerKey,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Focus(
          focusNode: widget.focusNode ?? _guideFocus,
          autofocus: !_empty || !DeviceProfile.of(context).isTv,
          skipTraversal: _onlyClearSearch,
          onKeyEvent: _key,
          child: Material(
            key: const Key('classic-guide'),
            color: Colors.transparent,
            child: LayoutBuilder(
              builder: (context, outer) {
                final isTv = DeviceProfile.of(context).isTv;
                if (_empty) {
                  _mergedBar = false;
                  return _ClassicGuideSurface(
                    color: roles.deepBackground,
                    showcaseHeight: 0,
                    toolbar: _toolbar(),
                    showcase: null,
                    body: LineupEmptyState(
                      title: 'No channels yet',
                      message: 'Set up your channels to start watching.',
                      action: FilledButton(
                        focusNode: _setupFocus,
                        autofocus: isTv,
                        onPressed: widget.onSetUpChannels,
                        child: Text(
                          'Set up channels',
                          style: LineupTypography.tvLabelStyle(context),
                        ),
                      ),
                    ),
                  );
                }
                final portrait = LineupCanvas.usesPortraitCompositionOf(
                  context,
                );
                final changed =
                    _lastPortraitComposition != null &&
                    _lastPortraitComposition != portrait;
                _lastPortraitComposition = portrait;
                if (portrait) {
                  return _buildHandheldGuide(context, changed);
                }
                final numberWidth = _measureNumberColumn(context);
                var policy = GuideLayoutPolicy.forSize(
                  outer.biggest,
                  hasPicture: widget.pictureInPicture != null,
                  numberColumnWidth: numberWidth,
                  isTv: isTv,
                  textScale: MediaQuery.textScalerOf(context).scale(1),
                  timeHeaderHeight: _TimeHeader.requiredHeight(
                    context,
                    widget.controller,
                  ),
                );
                if (isTv) {
                  final theme = Theme.of(context);
                  final direction = Directionality.of(context);
                  final retry = theme.textButtonTheme.style!;
                  final key = (
                    size: outer.biggest,
                    scaler: MediaQuery.textScalerOf(context),
                    direction: direction,
                    theme: theme.textTheme,
                    retryTextStyle: retry.textStyle!.resolve({}),
                    retryMinimum: retry.minimumSize!.resolve({})!,
                    retryPadding: retry.padding!
                        .resolve({})!
                        .resolve(direction),
                    logos: widget.controller.lineup.settings.preferClearLogos,
                  );
                  if (_tvMetricsKey != key) {
                    _tvMetricsKey = key;
                    _tvSchema = _TvGuideSchema.measure(
                      context,
                      reserveLogo: key.logos,
                    );
                  }
                  final controls = _GuideControlsMetrics.resolve(
                    context,
                    widget.controller,
                    outer.maxWidth - _guideEdgeContentInset * 2,
                    _filterPickerWidth(policy),
                  );
                  policy = GuideLayoutPolicy.forSize(
                    outer.biggest,
                    hasPicture: widget.pictureInPicture != null,
                    numberColumnWidth: numberWidth,
                    isTv: isTv,
                    textScale: key.scaler.scale(1),
                    timeHeaderHeight: policy.timeHeaderHeight,
                    tvControlsHeight: controls.height,
                    tvRowFloor: _tvSchema!.rowFloor,
                    tvInformationHeight: _tvSchema!.informationHeight,
                    tvIdentityWidth: _tvSchema!.identityWidth,
                    tvPictureMinimum: _tvSchema!.pictureMinimum,
                  );
                }
                _mergedBar = _barFits(context, outer.maxWidth, policy);
                final handheld = DeviceProfile.of(context).isHandheld;
                if (_mergedBar || handheld) {
                  policy = GuideLayoutPolicy.forSize(
                    outer.biggest,
                    hasPicture: widget.pictureInPicture != null,
                    numberColumnWidth: numberWidth,
                    isTv: isTv,
                    textScale: MediaQuery.textScalerOf(context).scale(1),
                    timeHeaderHeight: policy.timeHeaderHeight,
                    tvControlsHeight: isTv ? 0 : null,
                    tvRowFloor: isTv ? _tvSchema!.rowFloor : 0,
                    tvInformationHeight: isTv
                        ? _tvSchema!.informationHeight
                        : 0,
                    tvIdentityWidth: isTv ? _tvSchema!.identityWidth : 0,
                    tvPictureMinimum: isTv
                        ? _tvSchema!.pictureMinimum
                        : Size.zero,
                    mergedBar: _mergedBar,
                    handheldControlsHeight: handheld && !_mergedBar
                        ? _GuideControlsMetrics.resolve(
                            context,
                            widget.controller,
                            outer.maxWidth - _guideEdgeContentInset * 2,
                            _filterPickerWidth(policy),
                          ).height
                        : null,
                  );
                }
                var failureStrip = widget.handheldFailureStrip;
                if (handheld) {
                  final controlsHeight = _mergedBar
                      ? 72.0
                      : GuideLayoutPolicy.toolbarHeight(outer.biggest) +
                            _GuideControlsMetrics.resolve(
                              context,
                              widget.controller,
                              outer.maxWidth - _guideEdgeContentInset * 2,
                              _filterPickerWidth(policy),
                            ).height;
                  final minimum = LineupCanvas.minimumTouchExtentOf(context);
                  final stripBudget =
                      outer.maxHeight -
                      controlsHeight -
                      10 -
                      policy.timeHeaderHeight -
                      policy.showcaseHeight -
                      minimum;
                  final typing = View.of(context).viewInsets.bottom > 0;
                  final stripMinimum = failureStrip == null
                      ? 0.0
                      : HandheldNowStrip.heightOf(context);
                  if (typing && stripBudget < stripMinimum) {
                    // Keep the editor and the same roster mounted. With the
                    // keyboard up only the time ruler competes for row space.
                    final room = HandheldListRoom.resolve(
                      context,
                      availableHeight: outer.maxHeight,
                      searchHeight: math.max(
                        LineupTouchTarget.headerExtentOf(context),
                        GuideLayoutPolicy.controlHeight(
                          outer.biggest,
                          textScale: MediaQuery.textScalerOf(context).scale(1),
                        ),
                      ),
                      chipsHeight: policy.timeHeaderHeight,
                    );
                    return ColoredBox(
                      color: roles.deepBackground,
                      child: _schedule(
                        policy,
                        channels,
                        compositionChanged: changed,
                        pinRuler: room.pinChips,
                        searchHeight: room.searchHeight,
                      ),
                    );
                  }
                  if (failureStrip != null) {
                    // Failure text has no line cap. Let it take its natural
                    // height up to the space available above a usable grid.
                    failureStrip = ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: math.max(minimum, stripBudget),
                      ),
                      child: SingleChildScrollView(child: failureStrip),
                    );
                  }
                }
                final schedule = _schedule(
                  policy,
                  channels,
                  compositionChanged: changed,
                );
                final theme = Theme.of(context);
                return DefaultTextStyle(
                  style: theme.textTheme.bodyMedium!,
                  child: _ClassicGuideSurface(
                    color: roles.deepBackground,
                    failureStrip: failureStrip,
                    showcaseHeight: policy.showcaseHeight,
                    toolbar: _toolbar(
                      controls: _mergedBar
                          ? _controls(policy, merged: true)
                          : null,
                    ),
                    showcase: _showcase(policy),
                    body: schedule,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ClassicGuideSurface extends StatelessWidget {
  const _ClassicGuideSurface({
    required this.color,
    required this.showcaseHeight,
    this.failureStrip,
    required this.toolbar,
    required this.showcase,
    required this.body,
  });

  final Color color;
  final double showcaseHeight;
  final Widget? failureStrip;
  final Widget toolbar;
  final Widget? showcase;
  final Widget body;

  // Overlap opaque neighbors across fractional 16:9 edges so rasterization
  // cannot leave an alpha seam outside the PlayerSurface aperture.
  static const _paintOverlap = 2.0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ColoredBox(
          color: color,
          child: Column(
            children: [
              toolbar,
              ?failureStrip,
              const SizedBox(width: double.infinity, height: 2),
            ],
          ),
        ),
        if (showcase != null)
          SizedBox(
            key: const Key('guide-information-area'),
            height: showcaseHeight,
            child: OverflowBox(
              alignment: Alignment.center,
              minHeight: showcaseHeight + _paintOverlap,
              maxHeight: showcaseHeight + _paintOverlap,
              child: SizedBox(
                height: showcaseHeight + _paintOverlap,
                child: showcase!,
              ),
            ),
          ),
        Expanded(
          child: ColoredBox(
            color: color,
            child: Padding(
              padding: EdgeInsets.only(top: showcase == null ? 0 : 8),
              child: body,
            ),
          ),
        ),
      ],
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.controller,
    required this.clock,
    required this.watchingChannelId,
    required this.watchingProgram,
    required this.showBackToPlayer,
    required this.onClose,
    required this.onOpenMenu,
    required this.menuFocus,
    required this.closeFocus,
    required this.onKeyEvent,
    this.controls,
  });
  final Widget? controls;
  final GuideController controller;
  final Listenable clock;
  final String? watchingChannelId;
  final GuideProgram? watchingProgram;
  final bool showBackToPlayer;
  final LineupMenuCallback onClose;
  final LineupMenuCallback? onOpenMenu;
  final FocusNode menuFocus;
  final FocusNode closeFocus;
  final FocusOnKeyEventCallback onKeyEvent;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final roles = LineupTheme.of(context);
    final tunedChannel = controller.lineup.channels
        .where((channel) => channel.id == watchingChannelId)
        .firstOrNull;
    final showPlaying =
        tunedChannel != null && controller.lineup.settings.nowWatchingBanner;
    String watchingLabel(String Function(ChannelItem) title) => [
      '${tunedChannel!.number}  ${tunedChannel.name}',
      if (watchingProgram case final program?) title(program.scheduled.item),
    ].join(' · ');
    final showDate =
        size.width >= _guideDateMinWidth &&
        controller.lineup.channels.isNotEmpty;
    final supportingStyle = TextStyle(
      fontSize: 18.0,
      color: roles.secondaryText,
    );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: onKeyEvent,
      child: LineupTopBar(
        height: controls == null ? 80 : 72,
        inset: _guideEdgeContentInset,
        menuKey: const Key('guide-app-menu'),
        menuFocusNode: menuFocus,
        onOpenMenu: onOpenMenu,
        trailing: Row(
          children: [
            ?controls,
            if (showPlaying) ...[
              const SizedBox(width: _guideWatchingGap),
              Expanded(
                child: Semantics(
                  label: watchingLabel(programSemanticTitle),
                  excludeSemantics: true,
                  child: Text(
                    watchingLabel(programTitle),
                    key: const Key('guide-now-playing-context'),
                    maxLines: 1,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: supportingStyle,
                  ),
                ),
              ),
            ] else
              const Spacer(),
            if (showDate && showPlaying)
              const SizedBox(width: _guideWatchingDateGap),
            if (showDate)
              ListenableBuilder(
                listenable: Listenable.merge([controller.focus, clock]),
                builder: (context, _) {
                  return Text(
                    ScheduleWallTime(controller.now).headerLabel(context),
                    key: const Key('guide-current-date-time'),
                    maxLines: 1,
                    style: supportingStyle.copyWith(color: roles.mutedText),
                  );
                },
              ),
            if (showBackToPlayer) ...[
              const SizedBox(width: 8),
              Builder(
                builder: (invokerContext) => LineupTouchTarget.button(
                  TextButton(
                    key: const Key('guide-back-to-player'),
                    focusNode: closeFocus,
                    onPressed: () => onClose(invokerContext, closeFocus),
                    child: const Text('Back to player'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Every input [_GuideControlsMetrics.measure] reads, so a focus-only rebuild
/// reuses the previous measurement instead of laying out its text again.
typedef _GuideControlsKey = ({
  TextTheme textTheme,
  TextButtonThemeData textButtonTheme,
  IconButtonThemeData iconButtonTheme,
  TextDirection direction,
  Size size,
  TextScaler scaler,
  TextStyle controlStyle,
  String nowLabel,
  String? channelFilterLabel,
  double width,
  double pickerWidth,
  double touchExtent,
});

@visibleForTesting
int debugGuideControlsMeasureCount = 0;

/// Measured fixed controls and label text determine both wrapping and its
/// vertical budget. Desktop retains its established layout policy.
class _GuideControlsMetrics {
  const _GuideControlsMetrics(this.wrap, this.height, this.navigationWidth);
  final double navigationWidth;
  final bool wrap;
  final double height;

  // The Guide policy and the controls row measure the same inputs each
  // build; one remembered result serves both until an input changes.
  static _GuideControlsKey? _lastKey;
  static _GuideControlsMetrics? _last;

  static _GuideControlsMetrics resolve(
    BuildContext context,
    GuideController controller,
    double width,
    double pickerWidth,
  ) {
    final key = _keyFor(context, controller, width, pickerWidth);
    if (key != _lastKey) {
      _last = _GuideControlsMetrics.measure(context, key);
      _lastKey = key;
    }
    return _last!;
  }

  static _GuideControlsKey _keyFor(
    BuildContext context,
    GuideController controller,
    double width,
    double pickerWidth,
  ) {
    final theme = Theme.of(context);
    final selected = controller.selectedChannelFilter;
    return (
      textTheme: theme.textTheme,
      textButtonTheme: theme.textButtonTheme,
      iconButtonTheme: theme.iconButtonTheme,
      direction: Directionality.of(context),
      size: MediaQuery.sizeOf(context),
      scaler: MediaQuery.textScalerOf(context),
      controlStyle: _GuideControls.controlStyle(context),
      nowLabel: _guideNowLabel(controller),
      channelFilterLabel: selected.key == ChannelFilter.all
          ? null
          : selected.label,
      width: width,
      pickerWidth: pickerWidth,
      touchExtent: LineupTouchTarget.headerExtentOf(context),
    );
  }

  factory _GuideControlsMetrics.measure(
    BuildContext context,
    _GuideControlsKey key,
  ) {
    debugGuideControlsMeasureCount++;
    final theme = Theme.of(context);
    final direction = key.direction;
    final width = key.width;
    final pickerWidth = key.pickerWidth;
    final controlHeight = GuideLayoutPolicy.controlHeight(
      key.size,
      textScale: key.scaler.scale(1),
    );
    final style = key.controlStyle;
    final button = theme.textButtonTheme.style!;
    final buttonStyle = button.textStyle!.resolve({})!;
    final buttonPadding = button.padding!.resolve({})!.resolve(direction);
    final minimum = button.minimumSize!.resolve({})!;
    final now = Size(
      _textWidth(
        key.nowLabel,
        buttonStyle,
        MediaQuery.textScalerOf(context),
        direction,
      ),
      _textHeight(buttonStyle, MediaQuery.textScalerOf(context), direction),
    );
    final iconStyle = theme.iconButtonTheme.style;
    final iconPadding =
        iconStyle?.padding?.resolve({})?.resolve(direction) ??
        const EdgeInsets.all(8);
    final iconMinimum =
        iconStyle?.minimumSize?.resolve({}) ?? const Size(48, 48);
    final target = math.max(48.0, key.touchExtent);
    final iconWidth = math.max(
      target,
      math.max(iconMinimum.width, 24 + iconPadding.horizontal),
    );
    final iconHeight = math.max(
      target,
      math.max(iconMinimum.height, 24 + iconPadding.vertical),
    );
    final hours = [
      for (final value in LineupSettings.guideHoursOptions)
        _guideMeasuredText(context, '$value hours', style),
    ];
    final hoursWidth =
        hours.map((s) => s.width).reduce(math.max) +
        24 +
        LineupDropdownBox.contentPadding(compact: true).horizontal +
        2 * LineupDropdownBox.borderWidth;
    final navigationWidth =
        iconWidth * 2 +
        math.max(
          math.max(key.touchExtent, minimum.width),
          now.width + buttonPadding.horizontal,
        ) +
        8 +
        hoursWidth;
    final navigationHeight = math.max(
      controlHeight,
      math.max(
        iconHeight,
        math.max(minimum.height, now.height + buttonPadding.vertical),
      ),
    );
    final label = key.channelFilterLabel;
    final labelStyle = theme.textTheme.bodyMedium!.copyWith(fontSize: 16);
    final remaining = width - pickerWidth - 8 - 340 - 8 - navigationWidth;
    final handheld = key.touchExtent > 0;
    var wrap =
        remaining < 0 ||
        (handheld &&
            GuideLayoutPolicy.controlsWrapForWidth(
              width,
              textScale: key.scaler.scale(1),
            ));
    if (!wrap && label != null) {
      final clipped = TextMeasure.exceedsMaxLines(
        text: label,
        style: labelStyle,
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: direction,
        maxLines: handheld ? 1 : 2,
        ellipsis: '…',
        maxWidth: math.max(0.0, remaining - iconWidth),
      );
      wrap = remaining <= iconWidth || clipped;
    }
    final labelTextWidth = math.max(
      0.0,
      (wrap ? width - pickerWidth - 8 : remaining) - iconWidth,
    );
    final labelHeight = label == null
        ? 0.0
        : math.max(
            iconHeight,
            _guideMeasuredText(
              context,
              label,
              labelStyle,
              width: labelTextWidth,
              maxLines: 2,
            ).height,
          );
    return _GuideControlsMetrics(
      wrap,
      wrap
          ? math.max(math.max(key.touchExtent, controlHeight), labelHeight) +
                (handheld ? _guideControlRowGap : 0) +
                navigationHeight
          : math.max(navigationHeight, labelHeight),
      navigationWidth,
    );
  }
}

String _guideNowLabel(GuideController controller) {
  final future = controller.now.isBefore(controller.windowStart);
  return future
      ? '← Now'
      : !controller.now.isBefore(controller.windowEnd)
      ? 'Now →'
      : 'Now';
}

class _GuideControls extends StatelessWidget {
  const _GuideControls({
    super.key,
    required this.controller,
    required this.onNow,
    required this.pickerWidth,
    required this.searchController,
    required this.searchEditorKey,
    required this.channelFilterFocus,
    required this.searchFocus,
    required this.earlierFocus,
    required this.nowFocus,
    required this.laterFocus,
    required this.hoursFocus,
    required this.clearSearchFocus,
    required this.removeChannelFilterFocus,
    required this.onSearchKey,
    required this.onKeyEvent,
    this.merged = false,
    this.searchOnly = false,
    this.searchExpanded = false,
    this.searchButtonFocus,
    this.onOpenSearch,
  });
  final bool merged;
  final bool searchOnly;
  final bool searchExpanded;
  final FocusNode? searchButtonFocus;
  final VoidCallback? onOpenSearch;

  final GuideController controller;
  final VoidCallback onNow;
  final double pickerWidth;
  final TextEditingController searchController;
  final GlobalKey searchEditorKey;
  final FocusNode channelFilterFocus;
  final FocusNode searchFocus;
  final FocusNode earlierFocus;
  final FocusNode nowFocus;
  final FocusNode laterFocus;
  final FocusNode hoursFocus;
  final FocusNode clearSearchFocus;
  final FocusNode removeChannelFilterFocus;
  final FocusOnKeyEventCallback onSearchKey;
  final FocusOnKeyEventCallback onKeyEvent;

  Future<void> _saveHours(BuildContext context, int hours) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final saved = await controller.setGuideHours(hours);
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    if (saved) return;
    final roles = LineupTheme.of(context);
    final restoredHours = controller.guideHours;
    final unit = restoredHours == 1 ? 'hour' : 'hours';
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: roles.elevatedSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(roles.panelRadius),
          side: BorderSide(color: roles.defaultBorder),
        ),
        behavior: SnackBarBehavior.floating,
        content: Semantics(
          liveRegion: true,
          child: Text(
            "Couldn’t change visible hours. Still showing $restoredHours $unit.",
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(color: roles.primaryText),
          ),
        ),
        action: SnackBarAction(
          label: 'Retry',
          textColor: roles.primaryText,
          onPressed: () => unawaited(_saveHours(context, hours)),
        ),
      ),
    );
  }

  static TextStyle controlStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!
          .copyWith(fontSize: 18, color: LineupTheme.of(context).secondaryText);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);

    final controlStyle = _GuideControls.controlStyle(context);
    final controlHeight = GuideLayoutPolicy.controlHeight(
      size,
      textScale: textScale,
    );
    final enlargedControls = textScale > 1;
    final roles = LineupTheme.of(context);
    final menuTheme = DeviceProfile.of(context).isTv ? Theme.of(context) : null;
    final entries = controller.channelFilterEntries;
    final selected = controller.selectedChannelFilter;
    final activeLabel = selected.key == ChannelFilter.all
        ? null
        : selected.label;
    Widget menuItemContent(Widget child) => child;
    final pickerLabel = activeLabel == null ? selected.label : 'Channel filter';
    final touch = LineupTouchTarget.headerExtentOf(context);
    final pickerBox = SizedBox(
      width: pickerWidth,
      height: controlHeight,
      child: DropdownButtonHideUnderline(
        child: LineupDropdownBox(
          compact: true,
          enabled: true,
          child: menuTheme != null
              ? _TvChannelFilterPicker(
                  controller: controller,
                  focusNode: channelFilterFocus,
                  theme: menuTheme,
                  surfaceColor: roles.elevatedSurface,
                  label: pickerLabel,
                )
              : DropdownButton<ChannelFilterKey>(
                  key: const Key('guide-channel-filter'),
                  focusNode: channelFilterFocus,
                  style: controlStyle,
                  isExpanded: true,
                  isDense: enlargedControls,
                  padding: EdgeInsets.symmetric(
                    horizontal: _guideEdgeContentInset,
                  ),
                  iconSize: 24,
                  itemHeight: null,
                  menuWidth: math.max(260.0, pickerWidth),
                  value: selected.key,
                  selectedItemBuilder: (context) => [
                    for (final entry in entries)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          entry.key == ChannelFilter.all
                              ? entry.label
                              : 'Channel filter',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  items: lineupMenuItems(
                    [
                      for (final entry in entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: _channelFilterOptionLabel(entry),
                        ),
                    ],
                    selected.key,
                    minimumHeight: touch,
                  ),
                  onChanged: (filter) {
                    if (filter != null) controller.setChannelFilter(filter);
                  },
                  dropdownColor: roles.elevatedSurface,
                ),
        ),
      ),
    );
    final handheld = DeviceProfile.of(context).isHandheld;
    final picker = LineupTouchTarget.dropdown(
      key: handheld ? GlobalObjectKey(channelFilterFocus) : null,
      focusNode: channelFilterFocus,
      child: pickerBox,
    );
    final label = activeLabel == null
        ? const SizedBox.shrink()
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: handheld
                    ? HandheldWordText(
                        activeLabel,
                        key: const Key('guide-active-channel-filter-label'),
                        maxLines: merged ? 1 : 2,
                        style: TextStyle(fontSize: 16, color: roles.mutedText),
                      )
                    : Text(
                        activeLabel,
                        key: const Key('guide-active-channel-filter-label'),
                        maxLines: merged ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, color: roles.mutedText),
                      ),
              ),
              LineupTouchTarget.icon(
                IconButton(
                  tooltip: 'Remove channel filter',
                  focusNode: removeChannelFilterFocus,
                  onPressed: () =>
                      controller.setChannelFilter(ChannelFilter.all),
                  iconSize: 17,
                  icon: const Icon(
                    Icons.close,
                    semanticLabel: 'Remove channel filter',
                  ),
                ),
              ),
            ],
          );
    final searchStyle = controlStyle.copyWith(height: 1);
    final searchLineHeight = _textHeight(
      searchStyle,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    final searchVerticalPadding = math.max(
      0.0,
      (controlHeight - searchLineHeight) / 2,
    );
    Widget search(double width) => SizedBox(
      key: searchEditorKey,
      width: width,
      height: math.max(touch, controlHeight),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: searchController,
        builder: (context, value, child) {
          final field = Focus(
            onKeyEvent: onSearchKey,
            child: LineupTextFieldActivation(
              focusNode: searchFocus,
              finishEditingOnEscape: false,
              builder: (fieldContext, fieldFocus, finishEditing) => TextField(
                onEditingComplete: finishEditing,
                key: const Key('guide-channel-search'),
                style: searchStyle.copyWith(
                  color: LineupTheme.of(fieldContext).primaryText,
                ),
                textAlignVertical: TextAlignVertical.center,
                controller: searchController,
                focusNode: fieldFocus,
                decoration: InputDecoration(
                  hintText: 'Search channels',
                  hintStyle: searchStyle.copyWith(
                    color: LineupTheme.of(fieldContext).mutedText,
                  ),
                  isDense: true,
                  constraints: BoxConstraints.tightFor(height: controlHeight),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: searchVerticalPadding,
                  ),
                  filled: handheld ? false : null,
                  enabledBorder: handheld ? InputBorder.none : null,
                  focusedBorder: handheld ? InputBorder.none : null,
                  // TV and desktop reserve the existing overlay slot.
                  suffixIcon: !handheld && value.text.isNotEmpty
                      ? const SizedBox.shrink()
                      : null,
                ),
              ),
            ),
          );
          final clear = IconButton(
            tooltip: 'Clear search',
            focusNode: clearSearchFocus,
            onPressed: () {
              searchController.clear();
              searchFocus.requestFocus();
            },
            icon: Icon(Icons.close, size: 17, semanticLabel: 'Clear search'),
          );
          return TextFieldTapRegion(
            child: handheld
                ? Stack(
                    alignment: Alignment.center,
                    children: [
                      // Only the decoration spans the two targets. The editor and
                      // clear button each own their full, disjoint hit area.
                      IgnorePointer(
                        child: ListenableBuilder(
                          listenable: searchFocus,
                          builder: (context, _) => InputDecorator(
                            expands: true,
                            isFocused: searchFocus.hasFocus,
                            decoration: InputDecoration(
                              constraints: BoxConstraints.tightFor(
                                height: controlHeight,
                              ),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: LineupTouchTarget.search(
                              focusNode: searchFocus,
                              child: field,
                            ),
                          ),
                          if (value.text.isNotEmpty)
                            LineupTouchTarget.icon(clear),
                        ],
                      ),
                    ],
                  )
                : Stack(
                    children: [
                      field,
                      if (value.text.isNotEmpty)
                        PositionedDirectional(
                          end: 0,
                          top: 0,
                          bottom: 0,
                          width: Theme.of(context).visualDensity
                              .effectiveConstraints(
                                const BoxConstraints(
                                  minWidth: kMinInteractiveDimension,
                                ),
                              )
                              .minWidth,
                          child: clear,
                        ),
                    ],
                  ),
          );
        },
      ),
    );
    final now = controller.now;
    final windowInFuture = now.isBefore(controller.windowStart);
    final returnToLive = windowInFuture || !now.isBefore(controller.windowEnd);
    final nowLabel = returnToLive
        ? windowInFuture
              ? '← Now'
              : 'Now →'
        : 'Now';
    final navigation = Row(
      key: handheld ? GlobalObjectKey(hoursFocus) : null,
      mainAxisSize: MainAxisSize.min,
      children: [
        LineupTouchTarget.icon(
          IconButton(
            key: const Key('guide-earlier'),
            focusNode: earlierFocus,
            tooltip: 'Earlier by 30 minutes',
            onPressed: controller.canBrowseEarlier
                ? () => controller.moveWindow(-1)
                : null,
            iconSize: 24,
            icon: const Icon(
              Icons.chevron_left,
              semanticLabel: 'Earlier by 30 minutes',
            ),
          ),
        ),
        // Give this tooltip its own origin. Merging sibling portal identifiers
        // into one ancestor can leave the overlay outside accessibility traversal.
        Semantics(
          container: true,
          explicitChildNodes: true,
          child: Tooltip(
            message: returnToLive ? 'Return to live' : 'Now',
            excludeFromSemantics: true,
            child: LineupTouchTarget.button(
              TextButton(
                key: const Key('guide-now'),
                focusNode: nowFocus,
                style: returnToLive
                    ? LineupTheme.buttonStyle(
                        roles,
                        LineupButtonTier.secondary,
                      ).copyWith(
                        shape: WidgetStatePropertyAll(
                          RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      )
                    : null,
                onPressed: onNow,
                child: Text(
                  nowLabel,
                  semanticsLabel: returnToLive ? 'Return to live' : null,
                ),
              ),
            ),
          ),
        ),
        LineupTouchTarget.icon(
          IconButton(
            key: const Key('guide-later'),
            focusNode: laterFocus,
            tooltip: 'Later by 30 minutes',
            onPressed: () => controller.moveWindow(1),
            iconSize: 24,
            icon: const Icon(
              Icons.chevron_right,
              semanticLabel: 'Later by 30 minutes',
            ),
          ),
        ),
        SizedBox(width: 8),
        LineupTouchTarget.dropdown(
          focusNode: hoursFocus,
          child: DropdownButtonHideUnderline(
            child: LineupDropdownBox(
              insetFocusRing: handheld,
              compact: true,
              enabled: true,
              child: Builder(
                builder: (context) => DropdownButton<int>(
                  key: const Key('guide-hours'),
                  focusNode: hoursFocus,
                  style: DeviceProfile.of(context).isTv
                      ? controlStyle.copyWith(
                          color: LineupTheme.of(context).primaryText,
                        )
                      : controlStyle,
                  iconEnabledColor: DeviceProfile.of(context).isTv
                      ? LineupTheme.of(context).secondaryText
                      : null,
                  isDense: enlargedControls,
                  iconSize: 24,
                  itemHeight: enlargedControls || handheld
                      ? null
                      : controlHeight,
                  padding: null,
                  value:
                      LineupSettings.guideHoursOptions.contains(
                        controller.guideHours,
                      )
                      ? controller.guideHours
                      : null,
                  hint: const Text('Hours'),
                  selectedItemBuilder: (context) => [
                    for (final hours in LineupSettings.guideHoursOptions)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: handheld && !enlargedControls
                            ? SizedBox(
                                height: controlHeight,
                                child: Center(
                                  widthFactor: 1,
                                  child: Text('$hours hours'),
                                ),
                              )
                            : Text('$hours hours'),
                      ),
                  ],
                  items: lineupMenuItems(
                    [
                      for (final hours in LineupSettings.guideHoursOptions)
                        DropdownMenuItem(
                          value: hours,
                          child: menuItemContent(Text('$hours hours')),
                        ),
                    ],
                    LineupSettings.guideHoursOptions.contains(
                          controller.guideHours,
                        )
                        ? controller.guideHours
                        : null,
                    menuTheme: menuTheme,
                    minimumHeight: touch,
                  ),
                  onChanged: (hours) {
                    if (hours != null) unawaited(_saveHours(context, hours));
                  },
                  dropdownColor: roles.elevatedSurface,
                ),
              ),
            ),
          ),
        ),
      ],
    );
    if (searchOnly) {
      return Column(
        children: [
          Expanded(child: search(double.infinity)),
          // An inset can arrive after a popup opens. Disposing the button
          // would discard its route before the user can make a selection.
          if (ModalRoute.isCurrentOf(context) == false)
            Offstage(
              child: ExcludeFocus(
                child: Column(children: [picker, navigation]),
              ),
            ),
        ],
      );
    }
    if (merged) {
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: onKeyEvent,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            picker,
            const SizedBox(width: 8),
            if (activeLabel != null) ...[label, const SizedBox(width: 8)],
            if (searchExpanded)
              search(340)
            else ...[
              navigation,
              const SizedBox(width: 8),
              LineupTouchTarget.icon(
                IconButton(
                  key: const Key('guide-search-button'),
                  focusNode: searchButtonFocus,
                  tooltip: 'Search channels',
                  onPressed: onOpenSearch,
                  icon: const Icon(
                    Icons.search,
                    semanticLabel: 'Search channels',
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: onKeyEvent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final measured = DeviceProfile.of(context).isTv || handheld
              ? _GuideControlsMetrics.resolve(
                  context,
                  controller,
                  constraints.maxWidth,
                  pickerWidth,
                )
              : null;
          if (measured?.wrap ??
              GuideLayoutPolicy.controlsWrapForWidth(
                constraints.maxWidth,
                textScale: textScale,
              )) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    picker,
                    SizedBox(width: 8),
                    Expanded(child: label),
                  ],
                ),
                if (handheld) const SizedBox(height: _guideControlRowGap),
                Row(
                  children: [
                    Expanded(child: search(double.infinity)),
                    SizedBox(width: 8),
                    navigation,
                  ],
                ),
              ],
            );
          }
          return ConstrainedBox(
            constraints: BoxConstraints(
              minHeight:
                  measured?.height ??
                  GuideLayoutPolicy.controlsHeight(size, textScale: textScale),
            ),
            child: Row(
              children: [
                picker,
                SizedBox(width: 8),
                Expanded(child: label),
                search(340.0),
                SizedBox(width: 8),
                navigation,
              ],
            ),
          );
        },
      ),
    );
  }
}

Widget _channelFilterOptionLabel(ChannelFilterEntry entry) => Row(
  children: [
    Expanded(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final style = DefaultTextStyle.of(context).style;
          final scaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          final overwideWord = entry.label
              .split(RegExp(r'\s+'))
              .any(
                (word) =>
                    _textWidth(word, style, scaler, direction) >
                    constraints.maxWidth,
              );
          return Text(
            entry.label,
            maxLines: overwideWord ? 1 : 2,
            softWrap: !overwideWord,
            overflow: TextOverflow.ellipsis,
          );
        },
      ),
    ),
    const SizedBox(width: 8),
    Text('${entry.count}'),
  ],
);

class _TvChannelFilterPicker extends StatelessWidget {
  const _TvChannelFilterPicker({
    required this.controller,
    required this.focusNode,
    required this.theme,
    required this.surfaceColor,
    required this.label,
  });

  final GuideController controller;
  final FocusNode focusNode;
  final ThemeData theme;
  final Color surfaceColor;
  final String label;

  Future<void> _open(BuildContext context) async {
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final anchor = context.findRenderObject()! as RenderBox;
    final bounds =
        anchor.localToGlobal(Offset.zero, ancestor: overlay) & anchor.size;
    final filter = await showMenu<ChannelFilterKey>(
      context: context,
      position: RelativeRect.fromSize(bounds, overlay.size),
      initialValue: controller.channelFilterKey,
      constraints: BoxConstraints.tightFor(
        width: math.max(260.0, bounds.width),
      ),
      color: surfaceColor,
      requestFocus: true,
      items: [
        for (final entry in controller.channelFilterEntries)
          _TvChannelFilterEntry(
            entry: entry,
            selected: entry.key == controller.channelFilterKey,
            theme: theme,
          ),
      ],
    );
    if (!context.mounted || filter == null) return;
    controller.setChannelFilter(filter);
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Semantics(
      container: true,
      button: true,
      label: 'Channel filter',
      value: controller.selectedChannelFilter.label,
      child: InkWell(
        key: const Key('guide-channel-filter'),
        focusNode: focusNode,
        onTap: () => unawaited(_open(context)),
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _guideEdgeContentInset,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: _GuideControls.controlStyle(context)
                        .copyWith(color: roles.primaryText),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconTheme.merge(
                  data: IconThemeData(color: roles.secondaryText),
                  child: const Icon(Icons.arrow_drop_down, size: 24),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A popup row owns the remote keys while its menu route is on top.
class _TvChannelFilterEntry extends PopupMenuEntry<ChannelFilterKey> {
  const _TvChannelFilterEntry({
    required this.entry,
    required this.selected,
    required this.theme,
  });

  final ChannelFilterEntry entry;
  final bool selected;
  final ThemeData theme;

  @override
  double get height => kMinInteractiveDimension;

  @override
  bool represents(ChannelFilterKey? value) => value == entry.key;

  @override
  State<_TvChannelFilterEntry> createState() => _TvChannelFilterEntryState();
}

class _TvChannelFilterEntryState extends State<_TvChannelFilterEntry> {
  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.of(context);
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        final key = event.logicalKey;
        if (key != LogicalKeyboardKey.arrowRight &&
            key != LogicalKeyboardKey.escape &&
            key != LogicalKeyboardKey.goBack &&
            key != LogicalKeyboardKey.backspace) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent) navigator.pop();
        return KeyEventResult.handled;
      },
      child: Theme(
        data: widget.theme,
        child: Semantics(
          role: ui.SemanticsRole.menuItem,
          selected: widget.selected,
          child: InkWell(
            autofocus: widget.selected,
            onTap: () => navigator.pop(widget.entry.key),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: widget.height),
              child: Builder(
                builder: (context) {
                  final focused = LineupFocusScope.visible(
                    context,
                    Focus.of(context).hasFocus,
                  );
                  return LineupDropdownMenuRow(
                    selected: widget.selected,
                    child: Builder(
                      // Below the row: its focus fill replaces the theme roles.
                      builder: (context) => DefaultTextStyle(
                        style: _GuideControls.controlStyle(context).copyWith(
                          color: focused
                              ? LineupTheme.of(context).primaryText
                              : null,
                        ),
                        child: _channelFilterOptionLabel(widget.entry),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideShowcase extends StatefulWidget {
  const _GuideShowcase({
    required this.controller,
    required this.picture,
    required this.showIdleArtwork,
    required this.pictureWidth,
    required this.compactLogo,
    required this.minimumIdentityWidth,
    required this.playbackMessage,
    required this.onOpenPlayer,
    required this.pictureTakesFocus,
  });

  final GuideController controller;
  final Widget? picture;
  final bool showIdleArtwork;
  final double pictureWidth;
  final bool compactLogo;
  final double minimumIdentityWidth;
  final String? playbackMessage;
  final VoidCallback? onOpenPlayer;
  final bool pictureTakesFocus;

  @override
  State<_GuideShowcase> createState() => _GuideShowcaseState();
}

class _GuideShowcaseState extends State<_GuideShowcase> {
  String? _artworkProgramId;
  Uint8List? _backdrop;
  Uint8List? _clearLogo;
  Color? _dynamicColor;
  int _artworkToken = 0;

  /// Transcoded backdrop size requested for the current program, in physical
  /// pixels, or null when no backdrop is shown. Grows only, so a shrinking
  /// window keeps its sharper copy and decode resizes it down.
  _PixelSize? _backdropSize;

  @override
  void dispose() {
    _artworkToken++;
    super.dispose();
  }

  /// The physical-pixel box a backdrop must cover to fill both the idle
  /// picture and the information area, matching the Row laid out in [build].
  _PixelSize _backdropNeed(BuildContext context, BoxConstraints constraints) {
    final height = constraints.maxHeight;
    final hasPicture = widget.showIdleArtwork || widget.picture != null;
    final picture = hasPicture
        ? applyBoxFit(
            BoxFit.contain,
            const Size(_guidePictureAspectRatio, 1),
            Size(widget.pictureWidth, height),
          ).destination
        : Size.zero;
    final bleed = DeviceProfile.of(context).isTv
        ? LineupCanvas.fullSafeInsetsOf(context)
        : EdgeInsets.zero;
    final details =
        constraints.maxWidth -
        (hasPicture ? widget.pictureWidth + 12 : -bleed.left) +
        bleed.right;
    final ratio = LineupCanvas.physicalPixelRatioOf(context);
    int physical(double extent) {
      final pixels = (extent * ratio).ceil();
      final bucket = CoverResizeImage.bucket;
      return math.max(bucket, (pixels / bucket).ceil() * bucket);
    }

    return (
      width: physical(math.max(details, picture.width)),
      height: physical(math.max(height, picture.height)),
    );
  }

  void _ensureArtwork(GuideProgram? program, _PixelSize backdropNeed) {
    final settings = widget.controller.lineup.settings;
    final item = program?.scheduled.item;
    final artworkKey = program == null
        ? null
        : '${program.id}|${widget.controller.lineup.contentGeneration}|${item?.showThumb}|${item?.poster}|${item?.backdrop}|${item?.clearLogo}|${settings.guideInfoBackgroundMode.name}|${settings.preferClearLogos}|${widget.showIdleArtwork}';
    if (artworkKey == _artworkProgramId) {
      if (program != null) _growBackdrop(program, backdropNeed);
      return;
    }
    _artworkProgramId = artworkKey;
    _backdrop = null;
    _clearLogo = null;
    _backdropSize = null;
    final token = ++_artworkToken;
    if (program == null) {
      _dynamicColor = null;
      return;
    }
    if (settings.guideInfoBackgroundMode == GuideInfoBackgroundMode.artwork ||
        widget.showIdleArtwork) {
      _backdropSize = backdropNeed;
    }
    // Only Artwork colors paints the sample. A cached sample applies at once.
    // Otherwise the previous color stays until the new poster is sampled;
    // without a poster the theme color shows.
    final sampling =
        settings.guideInfoBackgroundMode == GuideInfoBackgroundMode.bleed;
    final colorKey = sampling
        ? widget.controller.artworkBandColorKey(program)
        : null;
    final cached = colorKey == null
        ? null
        : widget.controller.artworkBandColors.lookup(colorKey);
    if (colorKey == null || cached != null) _dynamicColor = cached?.color;
    unawaited(
      _loadArtwork(
        program,
        token,
        _backdropSize,
        colorKey: cached == null ? colorKey : null,
      ),
    );
  }

  void _growBackdrop(GuideProgram program, _PixelSize need) {
    final current = _backdropSize;
    if (current == null ||
        (need.width <= current.width && need.height <= current.height)) {
      return;
    }
    final size = (
      width: math.max(need.width, current.width),
      height: math.max(need.height, current.height),
    );
    _backdropSize = size;
    final token = _artworkToken;
    unawaited(
      widget.controller
          .backdropFor(program, width: size.width, height: size.height)
          .then((bytes) {
            if (!mounted ||
                token != _artworkToken ||
                _backdropSize != size ||
                bytes == null) {
              return;
            }
            setState(() => _backdrop = bytes);
          }),
    );
  }

  /// Loads the backdrop and logo, and samples the poster's band color into
  /// the controller's cache under [colorKey] when one is given.
  Future<void> _loadArtwork(
    GuideProgram program,
    int token,
    _PixelSize? backdropSize, {
    required String? colorKey,
  }) async {
    final controller = widget.controller;
    final settings = controller.lineup.settings;
    final artwork = await Future.wait([
      if (colorKey != null)
        controller.artworkFor(program)
      else
        Future<Uint8List?>.value(),
      if (backdropSize != null)
        controller.backdropFor(
          program,
          width: backdropSize.width,
          height: backdropSize.height,
        )
      else
        Future<Uint8List?>.value(),
      if (settings.preferClearLogos)
        controller.artworkFor(program, GuideArtworkKind.clearLogo)
      else
        Future<Uint8List?>.value(),
    ]);
    if (!mounted || token != _artworkToken) return;
    final poster = artwork[0];
    setState(() {
      // A resize may have already displayed a larger backdrop while this
      // batch was waiting for the poster or logo. Keep it, but allow the
      // initial image to fill an empty slot if the larger request failed.
      if (_backdrop == null || _backdropSize == backdropSize) {
        _backdrop = artwork[1];
      }
      _clearLogo = artwork[2];
      if (colorKey != null && poster == null) _dynamicColor = null;
    });
    if (colorKey == null || poster == null) return;
    final color = await ArtworkBandColor.sample(poster);
    controller.artworkBandColors.store(colorKey, color);
    if (!mounted || token != _artworkToken) return;
    setState(() => _dynamicColor = color);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _build);

  Widget _build(BuildContext context, BoxConstraints constraints) {
    final controller = widget.controller;
    final channel = controller.focusedChannel;
    final focusedProgram = controller.focusedProgram;
    final selectedProgram = controller.selectedProgram;
    final program =
        focusedProgram ??
        (channel != null &&
                controller.row(channel.id).state == GuideLoadState.ready &&
                selectedProgram?.channelId == channel.id
            ? selectedProgram
            : null);
    _ensureArtwork(program, _backdropNeed(context, constraints));
    final idlePicture =
        widget.showIdleArtwork && _backdrop != null && channel != null;
    final picture = widget.showIdleArtwork
        ? AnimatedSwitcher(
            duration: controller.lineup.settings.reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 400),
            child: idlePicture
                ? KeyedSubtree(
                    key: ValueKey(_artworkProgramId),
                    child: LayoutBuilder(
                      builder: (context, slot) => Image(
                        // AnimatedSwitcher loosens the slot, but the
                        // frameBuilder's expanding Stack paints the image
                        // at the full picture size.
                        image: CoverResizeImage.forSlot(
                          context,
                          _backdrop!,
                          BoxConstraints.tight(slot.biggest),
                        ),
                        key: const Key('guide-idle-backdrop'),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) =>
                            widget.picture ?? const SizedBox.shrink(),
                        frameBuilder: (context, image, frame, synchronous) =>
                            Stack(
                              key: const Key('guide-idle-artwork'),
                              fit: StackFit.expand,
                              children: [
                                image,
                                const DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: [.45, 1],
                                      colors: [
                                        Colors.transparent,
                                        Colors.black87,
                                      ],
                                    ),
                                  ),
                                ),
                                const PositionedDirectional(
                                  start: 24,
                                  end: 24,
                                  bottom: 24,
                                  child: Text(
                                    'Select to watch',
                                    key: Key('guide-idle-caption'),
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                              ],
                            ),
                      ),
                    ),
                  )
                : KeyedSubtree(
                    key: const ValueKey('idle-picture-fallback'),
                    child: widget.picture ?? const SizedBox.shrink(),
                  ),
          )
        : widget.picture;
    final pictureRadius = const BorderRadiusDirectional.only(
      topEnd: Radius.circular(12),
      bottomEnd: Radius.circular(12),
    ).resolve(Directionality.of(context));
    final pictureFrame = Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(borderRadius: pictureRadius, child: picture),
        IgnorePointer(
          child: CustomPaint(
            key: const Key('guide-picture-corner-mask'),
            painter: _CornerMaskPainter(
              color: LineupTheme.of(context).deepBackground,
              borderRadius: pictureRadius,
            ),
          ),
        ),
      ],
    );
    final pictureContent = widget.onOpenPlayer == null
        ? pictureFrame
        : Semantics(
            button: true,
            label: 'Now playing picture in picture. Open full player.',
            onTap: widget.onOpenPlayer,
            child: InkWell(
              excludeFromSemantics: true,
              canRequestFocus: widget.pictureTakesFocus,
              onTap: widget.onOpenPlayer,
              borderRadius: pictureRadius,
              child: pictureFrame,
            ),
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (picture != null) ...[
          SizedBox(
            width: widget.pictureWidth,
            child: CustomPaint(
              painter: DeviceProfile.of(context).isTv
                  ? _PictureSurroundPainter(
                      color: LineupTheme.of(context).deepBackground,
                    )
                  : null,
              child: Align(
                alignment: DeviceProfile.of(context).isTv
                    ? Alignment.topLeft
                    : Alignment.center,
                child: AspectRatio(
                  key: const Key('guide-picture-in-picture'),
                  aspectRatio: _guidePictureAspectRatio,
                  child: pictureContent,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 12,
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: 13,
              maxWidth: 13,
              child: ColoredBox(color: LineupTheme.of(context).deepBackground),
            ),
          ),
        ],
        Expanded(
          child: ColoredBox(
            color: LineupTheme.of(context).deepBackground,
            child: _Details(
              controller: controller,
              program: program,
              backdrop: _backdrop,
              clearLogo: _clearLogo,
              dynamicColor: _dynamicColor,
              bleedLeft: picture == null,
              compactLogo: widget.compactLogo,
              minimumIdentityWidth: widget.minimumIdentityWidth,
              playbackMessage: widget.playbackMessage,
            ),
          ),
        ),
      ],
    );
  }
}

/// Paint the unused TV picture column without closing the native video hole.
/// The top-aligned contain fit matches Align + AspectRatio above.
class _PictureSurroundPainter extends CustomPainter {
  const _PictureSurroundPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pictureSize = applyBoxFit(
      BoxFit.contain,
      const Size(_guidePictureAspectRatio, 1),
      size,
    ).destination;
    final aperture = Alignment.topLeft.inscribe(
      pictureSize,
      Offset.zero & size,
    );
    final surround = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(aperture);
    canvas.drawPath(surround, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PictureSurroundPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _CornerMaskPainter extends CustomPainter {
  const _CornerMaskPainter({required this.color, required this.borderRadius});

  final Color color;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(borderRadius.toRRect(Offset.zero & size));
    canvas.drawPath(mask, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CornerMaskPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.borderRadius != borderRadius;
}

class _TimeHeader extends StatelessWidget {
  const _TimeHeader({
    required this.controller,
    required this.railWidth,
    required this.height,
  });
  final double height;
  static const _markerVerticalPadding = 2.0;

  static double requiredHeight(
    BuildContext context,
    GuideController controller,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    final minimum = 38 * scaler.scale(1);
    final hasMidnight = List.generate(
      controller.guideHours * 2,
      (index) => ScheduleWallTime(
        controller.windowStart.add(Duration(minutes: 30 * index)),
      ),
    ).any((tick) => tick.isMidnight);
    if (!hasMidnight) return minimum;
    final theme = Theme.of(context);
    final timeStyle = theme.textTheme.bodyMedium!;
    final dateStyle = timeStyle.merge(theme.textTheme.labelSmall);
    final direction = Directionality.of(context);
    final markerStyle = timeStyle.copyWith(fontWeight: FontWeight.w600);
    final markerHeight =
        _textHeight(markerStyle, scaler, direction) +
        2 * _markerVerticalPadding;
    return math.max(
      minimum,
      math.max(markerHeight, _textHeight(timeStyle, scaler, direction)) +
          _textHeight(dateStyle, scaler, direction),
    );
  }

  final GuideController controller;
  final double railWidth;

  @override
  Widget build(BuildContext context) {
    final slots = controller.guideHours * 2;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final headerHeight = height;
    if (slots <= 0) return SizedBox(height: headerHeight);
    return SizedBox(
      height: headerHeight,
      child: Row(
        children: [
          SizedBox(
            width: railWidth,
            child: Padding(
              padding: EdgeInsets.only(left: _guideEdgeContentInset),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  ScheduleWallTime(controller.windowStart).dateLabel(context),
                  key: const Key('guide-window-date'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          const SizedBox(width: _guideTimelineGutter),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                if (!width.isFinite || width < 2) {
                  return const SizedBox.shrink();
                }
                final slotWidth = width / slots;
                final stride = (68 * textScale / slotWidth).ceil().clamp(
                  1,
                  slots,
                );
                final now = controller.now;
                final fraction =
                    now.difference(controller.windowStart).inMicroseconds /
                    controller.windowEnd
                        .difference(controller.windowStart)
                        .inMicroseconds;
                final showMarker =
                    controller.channels.isNotEmpty &&
                    fraction >= 0 &&
                    fraction < 1;
                final markerLabel = ScheduleWallTime(now).markerLabel;
                final style = DefaultTextStyle.of(context).style;
                final roles = LineupTheme.of(context);
                final markerStyle = style.copyWith(
                  fontWeight: FontWeight.w600,
                  color: roles.onFocus,
                );
                final markerWidth =
                    _textWidth(
                      markerLabel,
                      markerStyle,
                      MediaQuery.textScalerOf(context),
                      Directionality.of(context),
                    ) +
                    16;
                final markerLeft = width * fraction + 1 - markerWidth / 2;
                final markerRight = markerLeft + markerWidth;
                final scaler = MediaQuery.textScalerOf(context);
                final direction = Directionality.of(context);
                final tickBorder = Border(
                  left: BorderSide(color: roles.subtleBorder),
                );
                const labelPadding = EdgeInsets.only(left: 12);
                final labelInset =
                    tickBorder.dimensions.resolve(direction).left +
                    labelPadding.left;
                final labelRoom = slotWidth - labelInset;
                final dateStyle = Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: roles.progressFill);
                ScheduleWallTime tickAt(int index) => ScheduleWallTime(
                  controller.windowStart.add(Duration(minutes: 30 * index)),
                );
                bool overlapsMarker(
                  int index,
                  String label,
                  TextStyle labelStyle,
                ) {
                  final left = index * slotWidth + labelInset;
                  if (!showMarker || labelRoom <= 0 || left >= markerRight) {
                    return false;
                  }
                  final labelWidth = math.min(
                    labelRoom,
                    _textWidth(label, labelStyle, scaler, direction),
                  );
                  return left + labelWidth > markerLeft;
                }

                var midnightCollision = false;
                if (showMarker) {
                  for (var index = 0; index < slots; index += stride) {
                    final tick = tickAt(index);
                    if (tick.isMidnight &&
                        (overlapsMarker(
                              index,
                              tick.timeLabel(context),
                              style,
                            ) ||
                            overlapsMarker(
                              index,
                              tick.dateLabel(context),
                              style.merge(dateStyle),
                            ))) {
                      midnightCollision = true;
                      break;
                    }
                  }
                }
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Row(
                      children: [
                        for (var index = 0; index < slots; index++)
                          Expanded(
                            child: Container(
                              alignment: Alignment.centerLeft,
                              decoration: BoxDecoration(border: tickBorder),
                              child: index % stride == 0
                                  ? Builder(
                                      builder: (context) {
                                        final tick = tickAt(index);
                                        final label = tick.timeLabel(context);
                                        final midnight = tick.isMidnight;
                                        final hideTime = overlapsMarker(
                                          index,
                                          label,
                                          style,
                                        );
                                        if (hideTime && !midnight) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding: labelPadding,
                                          child: Column(
                                            mainAxisAlignment:
                                                midnight && midnightCollision
                                                ? MainAxisAlignment.end
                                                : MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              if (!hideTime)
                                                Text(
                                                  label,
                                                  key: ValueKey(
                                                    'guide-time-label-$index',
                                                  ),
                                                  overflow: TextOverflow.clip,
                                                  maxLines: 1,
                                                ),
                                              if (midnight)
                                                Text(
                                                  tick.dateLabel(context),
                                                  key: const Key(
                                                    'guide-midnight-date',
                                                  ),
                                                  maxLines: 1,
                                                  style: dateStyle,
                                                ),
                                            ],
                                          ),
                                        );
                                      },
                                    )
                                  : null,
                            ),
                          ),
                      ],
                    ),
                    if (showMarker)
                      Positioned(
                        left: markerLeft,
                        top: 0,
                        bottom: 0,
                        width: markerWidth,
                        child: Align(
                          alignment: midnightCollision
                              ? Alignment.topCenter
                              : Alignment.center,
                          child: Container(
                            key: const Key('guide-now-marker'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: _markerVerticalPadding,
                            ),
                            decoration: BoxDecoration(
                              color: LineupTheme.of(context).liveAccent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              markerLabel,
                              maxLines: 1,
                              style: markerStyle,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Rebuild only the cursor-dependent surface whose selected facts changed.
class _GuideCursorBuilder extends StatefulWidget {
  const _GuideCursorBuilder({
    required this.controller,
    required this.select,
    required this.builder,
    required this.gridFocused,
    this.child,
    this.clock,
    super.key,
  });
  final GuideController controller;
  final Listenable gridFocused;
  final Listenable? clock;
  final Object Function() select;
  final Widget Function(BuildContext, Widget?) builder;
  final Widget? child;
  @override
  State<_GuideCursorBuilder> createState() => _GuideCursorBuilderState();
}

class _GuideCursorBuilderState extends State<_GuideCursorBuilder> {
  late Object _value;
  @override
  void initState() {
    super.initState();
    _value = widget.select();
    widget.controller.focus.addListener(_changed);
    widget.controller.selection.addListener(_changed);
    widget.gridFocused.addListener(_changed);
    widget.clock?.addListener(_changed);
  }

  @override
  void didUpdateWidget(_GuideCursorBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.focus.removeListener(_changed);
      oldWidget.controller.selection.removeListener(_changed);
      widget.controller.focus.addListener(_changed);
      widget.controller.selection.addListener(_changed);
    }
    if (oldWidget.gridFocused != widget.gridFocused) {
      oldWidget.gridFocused.removeListener(_changed);
      widget.gridFocused.addListener(_changed);
    }
    if (oldWidget.clock != widget.clock) {
      oldWidget.clock?.removeListener(_changed);
      widget.clock?.addListener(_changed);
    }
    _value = widget.select();
  }

  void _changed() {
    final next = widget.select();
    if (_value == next) return;
    setState(() => _value = next);
  }

  @override
  void dispose() {
    widget.controller.focus.removeListener(_changed);
    widget.controller.selection.removeListener(_changed);
    widget.gridFocused.removeListener(_changed);
    widget.clock?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.child);
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({
    required this.channel,
    required this.controller,
    required this.clock,
    required this.watchingChannelId,
    required this.railWidth,
    required this.numberColumnWidth,
    required this.showProvenance,
    required this.largeRail,
    required this.replacement,
    required this.onTune,
    required this.activityPulse,
    required this.gridFocused,
    required this.onGridKey,
  });
  final Channel channel;
  final GuideController controller;
  final Listenable clock;
  final String? watchingChannelId;
  final double railWidth;
  final double numberColumnWidth;
  final bool showProvenance;
  final bool largeRail;
  final Widget? replacement;
  final Future<void> Function(String channelId) onTune;
  final Animation<double> activityPulse;
  final ValueListenable<bool> gridFocused;
  final FocusOnKeyEventCallback onGridKey;

  @override
  Widget build(BuildContext context) => _GuideCursorBuilder(
    key: ValueKey('guide-row-cursor-${channel.id}'),
    controller: controller,
    gridFocused: gridFocused,
    select: () => (
      channel.id == controller.focusedChannelId,
      // As _build asks: a program that failed to load leaves its id behind.
      channel.id == controller.focusedChannelId &&
          controller.focusedProgram == null,
      channel.id == controller.focusedChannelId &&
          controller.focusedProgram == null &&
          gridFocused.value,
      channel.id == controller.selectedChannelId,
    ),
    child:
        replacement ??
        _Programs(
          channel: channel,
          data: controller.row(channel.id),
          controller: controller,
          clock: clock,
          onTune: onTune,
          activityPulse: activityPulse,
          gridFocused: gridFocused,
          onGridKey: onGridKey,
        ),
    builder: (context, programs) => _build(context, programs!),
  );

  Widget _build(BuildContext context, Widget programs) {
    final roles = LineupTheme.of(context);
    final focusedChannel = channel.id == controller.focusedChannelId;
    final cursorRail = focusedChannel && controller.focusedProgram == null;
    final focusChannelRail = cursorRail && gridFocused.value;
    final selectedChannel = channel.id == controller.selectedChannelId;
    final tunedChannel = watchingChannelId == channel.id;
    final showSource =
        showProvenance && controller.lineup.settings.guideShowChannelSources;
    final provenance = showSource && !tunedChannel
        ? _channelProvenance(controller, channel)
        : null;
    final focusFill = roles.focusedText == roles.onFocus
        ? roles.focusedSurface
        : Color.alphaBlend(
            roles.focusBorder.withValues(alpha: 0.24),
            roles.primarySurface,
          );
    void focusCurrentProgram() {
      final current = controller.currentProgram(channel.id);
      if (current != null) {
        controller.focusProgram(current);
      } else {
        final index = controller.channels.indexWhere(
          (row) => row.id == channel.id,
        );
        if (index >= 0) {
          controller.moveVertical(index - controller.focusedChannelIndex);
        }
      }
    }

    final libraryTag = ChannelIdentity.libraryTagFor(
      channel,
      controller.lineup.channels,
    );
    final identityLabel = ChannelIdentity.label(
      channel,
      libraryTag: libraryTag,
    );
    final supportLabel = switch ((
      tunedChannel,
      provenance,
      libraryTag,
      channel.source,
    )) {
      (true, _, _, _) => 'now watching',
      (false, String(), String(), LibrarySource(:final libraryType)) =>
        _librarySourceTypeLabel(libraryType),
      _ => provenance,
    };
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Semantics(
            container: true,
            button: true,
            label: [identityLabel, ?supportLabel].join(', '),
            selected: selectedChannel,
            focused: focusedChannel,
            onTap: focusCurrentProgram,
            child: Focus(
              canRequestFocus: false,
              onKeyEvent: onGridKey,
              child: InkWell(
                excludeFromSemantics: true,
                onFocusChange: (focused) {
                  if (focused) focusCurrentProgram();
                },
                onTap: focusCurrentProgram,
                child: AnimatedContainer(
                  duration: controller.lineup.settings.reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 90),
                  width: railWidth,
                  padding: EdgeInsets.symmetric(
                    horizontal: _guideEdgeContentInset,
                  ),
                  decoration: BoxDecoration(
                    color: focusChannelRail
                        ? focusFill
                        : cursorRail
                        ? roles.elevatedSurface
                        : roles.primarySurface,
                    border: Border(
                      bottom: BorderSide(
                        color: LineupTheme.of(context).subtleBorder,
                      ),
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final numberStyle = TextStyle(
                        color: focusChannelRail
                            ? roles.focusedText
                            : roles.secondaryText,
                        fontSize: largeRail ? 28 : 22,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      );
                      final nameStyle = DefaultTextStyle.of(context).style
                          .copyWith(
                            fontSize: 18,
                            color: focusChannelRail
                                ? roles.focusedText
                                : roles.primaryText,
                            fontWeight: FontWeight.w500,
                          );
                      final scaler = MediaQuery.textScalerOf(context);
                      final direction = Directionality.of(context);
                      final lineHeight = _textHeight(
                        nameStyle,
                        scaler,
                        direction,
                      );
                      final supportStyle = DefaultTextStyle.of(context).style
                          .copyWith(
                            fontSize: largeRail ? 16 : 14,
                            color:
                                focusChannelRail &&
                                    DeviceProfile.of(context).isTv
                                ? roles.focusMutedText
                                : roles.mutedText,
                          );
                      final supportHeight = _textHeight(
                        supportStyle,
                        scaler,
                        direction,
                      );
                      final showSupport = tunedChannel || showSource;
                      final availableLines =
                          ((constraints.maxHeight -
                                      (showSupport ? supportHeight : 0)) /
                                  lineHeight)
                              .floor()
                              .clamp(1, 2);
                      final watchingColor =
                          focusChannelRail && DeviceProfile.of(context).isTv
                          ? roles.focusSecondaryText
                          : roles.secondaryText;
                      const watchingIconSize = 14.0;
                      const watchingIconGap = 4.0;
                      final secondary = tunedChannel
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.play_arrow_rounded,
                                  size: watchingIconSize,
                                  color: watchingColor,
                                ),
                                const SizedBox(width: watchingIconGap),
                                Flexible(
                                  child: Text(
                                    'Watching',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: supportStyle.copyWith(
                                      color: watchingColor,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : provenance != null
                          ? Text(
                              provenance,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: supportStyle,
                            )
                          : null;
                      return Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ChannelIdentity(
                          channel: channel,
                          libraryTag: libraryTag,
                          nameStyle: nameStyle,
                          numberStyle: numberStyle,
                          numberWidth: numberColumnWidth,
                          numberAlignment: TextAlign.right,
                          supportStyle: supportStyle,
                          showSemantics: false,
                          maxLines: availableLines,
                          allowTagBelow:
                              constraints.maxHeight >=
                              lineHeight + supportHeight,
                          secondary: secondary,
                          secondaryWidth: tunedChannel
                              ? watchingIconSize +
                                    watchingIconGap +
                                    _textWidth(
                                      'Watching',
                                      resolvedTextStyle(context, supportStyle),
                                      scaler,
                                      direction,
                                    ).ceilToDouble()
                              : null,
                          showNameTooltip: true,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: _guideTimelineGutter),
          Expanded(child: programs),
        ],
      ),
    );
  }
}

class _Programs extends StatelessWidget {
  const _Programs({
    required this.channel,
    required this.data,
    required this.controller,
    required this.clock,
    required this.onTune,
    required this.activityPulse,
    required this.gridFocused,
    required this.onGridKey,
  });
  final Channel channel;
  final GuideRowData data;
  final GuideController controller;
  final Listenable clock;
  final Future<void> Function(String channelId) onTune;
  final Animation<double> activityPulse;
  final ValueListenable<bool> gridFocused;
  final FocusOnKeyEventCallback onGridKey;

  @override
  Widget build(BuildContext context) {
    if (data.state == GuideLoadState.loading ||
        data.state == GuideLoadState.retrying) {
      return _ScheduleStatus(
        label: data.state == GuideLoadState.retrying
            ? 'Retrying…'
            : 'Loading schedule…',
        pulse: activityPulse,
        reduceMotion: controller.lineup.settings.reduceMotion,
      );
    }
    if (data.state == GuideLoadState.error) {
      return Semantics(
        label: 'Schedule failed to load',
        button: true,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('Schedule unavailable ·'),
            SizedBox(width: 8),
            LineupInlineLink(
              onPressed: () => controller.retry(channel.id),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (data.programs.isEmpty) {
      return const Center(
        child: Text('No programs scheduled in this time range'),
      );
    }
    return Focus(
      canRequestFocus: false,
      onKeyEvent: onGridKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return ClipRect(
            key: ValueKey('guide-timeline-${channel.id}'),
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final program in data.programs)
                  _programCell(program, constraints.maxWidth),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 14,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            LineupTheme.of(context).deepBackground
                                .withValues(alpha: 0.7),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 14,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.transparent,
                            LineupTheme.of(context).deepBackground
                                .withValues(alpha: 0.7),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _programCell(GuideProgram program, double viewportWidth) {
    final rect = GuideGeometry.programRect(
      windowStart: controller.windowStart,
      windowEnd: controller.windowEnd,
      programStart: program.scheduled.start,
      programEnd: program.scheduled.end,
      viewportWidth: viewportWidth,
    );
    return _GuideCursorBuilder(
      key: ValueKey(program.id),
      controller: controller,
      gridFocused: gridFocused,
      clock: clock,
      select: () => (
        program.id == controller.focusedProgramId,
        program.id == controller.focusedProgramId && gridFocused.value,
        program.id == controller.selectedProgramId,
        program.isCurrentAt(controller.now),
        !program.scheduled.end.isAfter(controller.now),
      ),
      child: _ProgramNowLine(
        controller: controller,
        clock: clock,
        program: program,
        viewportWidth: viewportWidth,
        cellLeft: rect.left,
        cellWidth: rect.width,
      ),
      builder: (context, nowLine) {
        final now = controller.now;
        final current = program.isCurrentAt(now);
        return _ProgramCell(
          program: program,
          inspected: program.id == controller.focusedProgramId,
          focused:
              program.id == controller.focusedProgramId && gridFocused.value,
          selected: program.id == controller.selectedProgramId,
          current: current,
          nowLine: nowLine!,
          past: !program.scheduled.end.isAfter(now),
          left: rect.left,
          width: rect.width,
          onFocus: () => controller.focusProgram(program),
          onActivate: () {
            if (!program.isCurrentAt(controller.now)) {
              controller.focusProgram(program);
              return;
            }
            controller.selectProgram(program);
            unawaited(onTune(channel.id));
          },
          reduceMotion: controller.lineup.settings.reduceMotion,
        );
      },
    );
  }
}

class _ProgramNowLine extends StatelessWidget {
  const _ProgramNowLine({
    required this.controller,
    required this.clock,
    required this.program,
    required this.viewportWidth,
    required this.cellLeft,
    required this.cellWidth,
  });
  final GuideController controller;
  final Listenable clock;
  final GuideProgram program;
  final double viewportWidth;
  final double cellLeft;
  final double cellWidth;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller.focus, clock]),
    builder: (context, _) {
      final now = controller.now;
      final x =
          viewportWidth *
              now.difference(controller.windowStart).inMicroseconds /
              controller.windowEnd
                  .difference(controller.windowStart)
                  .inMicroseconds -
          cellLeft;
      if (!program.isCurrentAt(now) || !(x >= 0 && x < cellWidth)) {
        return const SizedBox.shrink();
      }
      return Positioned(
        // The cell's one-pixel border is inside its timeline geometry.
        left: x - 1,
        top: 0,
        bottom: 0,
        child: IgnorePointer(
          child: ColoredBox(
            key: const Key('guide-cell-now-line'),
            color: LineupTheme.of(context).liveAccent,
            child: const SizedBox(width: 2),
          ),
        ),
      );
    },
  );
}

class _ScheduleStatus extends StatelessWidget {
  const _ScheduleStatus({
    required this.label,
    required this.pulse,
    required this.reduceMotion,
  });

  final String label;
  final Animation<double> pulse;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: reduceMotion
                ? const AlwaysStoppedAnimation(0.7)
                : TweenSequence<double>([
                    TweenSequenceItem(
                      tween: Tween(begin: 0.45, end: 0.82),
                      weight: 50,
                    ),
                    TweenSequenceItem(
                      tween: Tween(begin: 0.82, end: 0.45),
                      weight: 50,
                    ),
                  ]).animate(pulse),
            child: Container(
              key: const Key('guide-schedule-activity-dot'),
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: LineupTheme.of(context).progressFill,
                shape: BoxShape.circle,
              ),
            ),
          ),
          SizedBox(width: 9),
          Text(label),
        ],
      ),
    ),
  );
}

class _ProgramCell extends StatefulWidget {
  const _ProgramCell({
    required this.program,
    required this.inspected,
    required this.focused,
    required this.selected,
    required this.current,
    required this.past,
    required this.left,
    required this.width,
    required this.onFocus,
    required this.reduceMotion,
    required this.onActivate,
    required this.nowLine,
  });
  final GuideProgram program;

  /// The grid's cursor is here. [focused] also needs the grid to have the
  /// focus, and only then the cell has the focus fill.
  final bool inspected;
  final bool focused;
  final bool selected;
  final bool current;
  final bool past;
  final double left;
  final double width;
  final VoidCallback onFocus;
  final bool reduceMotion;
  final VoidCallback onActivate;
  final Widget nowLine;

  @override
  State<_ProgramCell> createState() => _ProgramCellState();
}

class _ProgramCellState extends State<_ProgramCell> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final filledFocus = widget.focused && roles.focusedText == roles.onFocus;
    final focusFill = filledFocus
        ? roles.focusedSurface
        : Color.alphaBlend(
            roles.focusBorder.withValues(alpha: 0.24),
            roles.primarySurface,
          );
    final fill = widget.focused
        ? focusFill
        : _hovered || widget.selected || widget.inspected
        ? roles.elevatedSurface
        : widget.past
        ? roles.primarySurface.withValues(alpha: 0.56)
        : roles.primarySurface.withValues(alpha: 0.55);
    final border = Border.all(color: Colors.transparent, width: 1);

    final handheld = DeviceProfile.of(context).isHandheld;
    final program = widget.program.scheduled;
    final startLabel = ScheduleWallTime(program.start).timeLabel(context);
    final endLabel = ScheduleWallTime(program.end).timeLabel(context);

    return Positioned(
      left: widget.left,
      width: widget.width,
      top: 0,
      bottom: 0,
      child: Padding(
        padding: EdgeInsets.zero,
        child: Semantics(
          button: true,
          selected: widget.selected,
          focused: widget.inspected,
          onTap: widget.onActivate,
          onLongPress: handheld ? widget.onFocus : null,
          label:
              '${programSemanticTitle(program.item)}, $startLabel to $endLabel${widget.current
                  ? ', currently airing'
                  : widget.past
                  ? ', ended'
                  : ', upcoming'}',
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: InkWell(
              excludeFromSemantics: true,
              onTap: handheld ? widget.onActivate : widget.onFocus,
              onFocusChange: (focused) {
                if (focused) widget.onFocus();
              },
              onLongPress: handheld ? widget.onFocus : null,
              onDoubleTap: handheld ? null : widget.onActivate,
              child: AnimatedContainer(
                duration: widget.reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 90),

                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  color: fill,
                  border: border,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: 1,
                      child: ColoredBox(color: roles.subtleBorder),
                    ),
                    widget.nowLine,
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      child: _ProgramCellContent(
                        program: widget.program,
                        focused: widget.focused,
                        filledFocus: filledFocus,
                        current: widget.current,
                        past: widget.past,
                        reduceMotion: widget.reduceMotion,
                        backingColor: Color.alphaBlend(
                          fill,
                          roles.deepBackground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgramCellContent extends StatelessWidget {
  const _ProgramCellContent({
    required this.program,
    required this.focused,
    required this.filledFocus,
    required this.current,
    required this.past,
    required this.reduceMotion,
    required this.backingColor,
  });

  final Color backingColor;
  final GuideProgram program;
  final bool focused;
  final bool filledFocus;
  final bool current;
  final bool past;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final item = program.scheduled.item;
    final episodeCode = guideEpisodeCode(context, item);
    final primaryTitle = programTitle(item);
    final episodeTitle = item.title != primaryTitle ? item.title : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        final roles = LineupTheme.of(context);
        // Resolved once, so every width and height below matches the paint.
        final titleStyle = resolvedTextStyle(
          context,
          _GuideStyles.rowTitle.copyWith(
            color: focused
                ? roles.focusedText
                : past
                ? roles.mutedText
                : null,
          ),
        );
        final secondaryStyle = resolvedTextStyle(
          context,
          _GuideStyles.rowSecondary(context).copyWith(
            color: filledFocus
                ? roles.focusMutedText
                : focused
                ? roles.secondaryText
                : roles.mutedText,
          ),
        );
        final tagStyle = resolvedTextStyle(
          context,
          Theme.of(context).textTheme.labelSmall!.copyWith(
            height: 1.1,
            fontSize: DeviceProfile.of(context).isTv
                ? LineupTypography.tvTextFloor
                : 14,
            color: filledFocus ? roles.focusSecondaryText : roles.secondaryText,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
          ),
        );
        if (constraints.maxWidth <
            _textWidth(
              primaryTitle.characters.take(4).toString(),
              titleStyle,
              scaler,
              direction,
            )) {
          return const SizedBox.shrink();
        }
        final time = programTimeRange(
          context,
          program.scheduled.start,
          program.scheduled.end,
        );
        final titleWidth = _textWidth(
          primaryTitle,
          titleStyle,
          scaler,
          direction,
        );
        final tagWidth = episodeCode == null
            ? 0.0
            : _textWidth(episodeCode, tagStyle, scaler, direction);
        final showEpisode =
            episodeCode != null &&
            titleWidth + tagWidth + gap <= constraints.maxWidth;
        final subtitleWidth = episodeTitle == null
            ? 0.0
            : _textWidth(episodeTitle, secondaryStyle, scaler, direction);
        final timeStyle = secondaryStyle.copyWith(
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        );
        final timeWidth = _textWidth(time, timeStyle, scaler, direction);
        final separatorWidth = _textWidth(
          ' · ',
          secondaryStyle,
          scaler,
          direction,
        );
        final showTime = episodeTitle == null
            ? timeWidth <= constraints.maxWidth
            : subtitleWidth + separatorWidth + timeWidth <=
                  constraints.maxWidth;
        final showBottom =
            constraints.maxHeight >=
            _textHeight(titleStyle, scaler, direction) +
                _textHeight(secondaryStyle, scaler, direction);
        // The opaque backing extends six pixels either side of the visible
        // line, masking both now-line layers without changing text alignment.
        Widget backed(double width, Widget child) => Transform.translate(
          offset: const Offset(-6, 0),
          child: AnimatedContainer(
            key: const Key('guide-cell-text-backing'),
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 90),
            color: backingColor,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SizedBox(width: width, child: child),
          ),
        );
        final firstWidth = math.min(
          constraints.maxWidth,
          titleWidth + (showEpisode ? gap + tagWidth : 0),
        );
        final secondWidth = math.min(
          constraints.maxWidth,
          episodeTitle == null
              ? timeWidth
              : subtitleWidth + (showTime ? separatorWidth + timeWidth : 0),
        );
        return OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: constraints.maxWidth + 12,
          maxWidth: constraints.maxWidth + 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              backed(
                firstWidth,
                Row(
                  children: [
                    SizedBox(
                      width: showEpisode ? titleWidth : firstWidth,
                      child: FocusedTicker(
                        text: primaryTitle,
                        focused: focused,
                        reduceMotion: reduceMotion,
                        style: titleStyle,
                      ),
                    ),
                    if (showEpisode) ...[
                      const SizedBox(width: gap),
                      Text(episodeCode, style: tagStyle),
                    ],
                  ],
                ),
              ),
              if (showBottom && (episodeTitle != null || showTime))
                backed(
                  secondWidth,
                  Row(
                    children: [
                      if (episodeTitle != null)
                        SizedBox(
                          width: showTime ? subtitleWidth : secondWidth,
                          child: FocusedTicker(
                            text: episodeTitle,
                            focused: focused,
                            reduceMotion: reduceMotion,
                            style: secondaryStyle,
                          ),
                        ),
                      if (episodeTitle != null && showTime)
                        Text(' · ', style: secondaryStyle),
                      if (showTime) Text(time, maxLines: 1, style: timeStyle),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

enum _GuideTextMetricKind { height, width }

typedef _GuideTextMetricKey = ({
  _GuideTextMetricKind kind,
  String text,
  TextStyle? style,
  TextScaler scaler,
  TextDirection direction,
});

// Entries survive Guide route disposal. Repeated unconstrained measurements
// were a measured entry cost; retain only scalar results, never painters/context.
final _guideTextMetrics = _GuideTextMetrics();

class _GuideTextMetrics {
  _GuideTextMetrics() {
    PaintingBinding.instance.systemFonts.addListener(_entries.clear);
  }

  static const maximumEntries = 512;
  final _entries = <_GuideTextMetricKey, double>{};

  double measure(_GuideTextMetricKey key, double Function() calculate) {
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached;
    }
    final result = calculate();
    debugGuideTextMeasureCount++;
    _entries[key] = result;
    if (_entries.length > maximumEntries) _entries.remove(_entries.keys.first);
    return result;
  }
}

@visibleForTesting
int debugGuideTextMeasureCount = 0;

@visibleForTesting
int get debugGuideTextCacheEntryCount => _guideTextMetrics._entries.length;

@visibleForTesting
void debugResetGuideTextMetrics() {
  _guideTextMetrics._entries.clear();
  debugGuideTextMeasureCount = 0;
}

@visibleForTesting
double debugMeasureGuideTextWidth(String text) => _textWidth(
  text,
  const TextStyle(fontSize: 18),
  TextScaler.noScaling,
  TextDirection.ltr,
);

double _textHeight(
  TextStyle? style,
  TextScaler scaler,
  TextDirection direction, {
  bool roundUp = true,
}) {
  final height = _guideTextMetrics.measure(
    (
      kind: _GuideTextMetricKind.height,
      text: 'Ag',
      style: style,
      scaler: scaler,
      direction: direction,
    ),
    () {
      return TextMeasure.size(
        text: 'Ag',
        style: style,
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      ).height;
    },
  );
  return roundUp ? height.ceilToDouble() : height;
}

double _textWidth(
  String text,
  TextStyle? style,
  TextScaler scaler,
  TextDirection direction,
) => _guideTextMetrics.measure(
  (
    kind: _GuideTextMetricKind.width,
    text: text,
    style: style,
    scaler: scaler,
    direction: direction,
  ),
  () => TextPainter.computeWidth(
    text: TextSpan(text: text, style: style),
    textDirection: direction,
    textScaler: scaler,
    maxLines: 1,
  ),
);

Size _guideMeasuredText(
  BuildContext context,
  String text,
  TextStyle style, {
  double width = double.infinity,
  int? maxLines,
}) {
  return TextMeasure.size(
    text: text,
    style: style,
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
    maxLines: maxLines,
    maxWidth: width,
  );
}

abstract final class _GuideStyles {
  static final title = LineupTypography.programTitle;
  static final rowTitle = LineupTypography.guideTitle;
  static const channel = TextStyle(
    fontSize: 16,
    height: 1.2,
    fontWeight: FontWeight.w500,
  );
  static const episode = TextStyle(fontSize: 22, height: 1.2);
  static final metadata = LineupTypography.body.copyWith(height: 1.2);
  static TextStyle rowSecondary(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall!
          .copyWith(height: 1.1, fontSize: 19);
}

abstract final class _GuideInformationLayout {
  static bool dense({required double height, required bool enlarged}) =>
      height < 270 || enlarged;

  static int identityFlex({
    required double height,
    required bool compactLogo,
    required bool enlarged,
  }) => height < 220
      ? 6
      : compactLogo || dense(height: height, enlarged: enlarged)
      ? 5
      : 4;
}

/// Reserve every supported information field, even when the inspected program
/// omits it. Moving the cursor must never resize the grid or native PiP.
class _TvGuideSchema {
  const _TvGuideSchema(
    this.informationHeight,
    this.rowFloor,
    this.identityWidth,
    this.pictureMinimum,
  );
  final Size pictureMinimum;
  final double informationHeight;
  final double rowFloor;
  final double identityWidth;

  factory _TvGuideSchema.measure(
    BuildContext context, {
    required bool reserveLogo,
  }) {
    final inherited = Theme.of(context).textTheme.bodyMedium!;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double line(TextStyle style) =>
        _textHeight(inherited.merge(style), scaler, direction);
    final enlarged = scaler.scale(1) > 1;
    // Both desktop responsive compositions retain their original gaps. Reserve
    // the larger normal composition; enlarged text uses the existing dense one.
    final gap = enlarged ? 4.0 : 10.0;
    final titleHeight = math.max(
      line(_GuideStyles.title),
      reserveLogo ? 64.0 : 0.0,
    );
    final badgeHeight = line(GuideMediaBadge.styleOf(context)) + 8;
    final metadataHeight = line(_GuideStyles.metadata);
    final identity =
        line(_GuideStyles.channel) +
        titleHeight +
        line(_GuideStyles.episode) +
        metadataHeight +
        badgeHeight +
        gap * 4;
    // Airtime moved out of the identity. Its row and leading gap are
    // reserved here alongside the existing bar and optional message.
    final timing = gap + metadataHeight + gap + 4;
    final message = metadataHeight;
    // A finite display budget for the five badge roles, independent of the
    // inspected program. Include the wider supported catalog codes; raw values
    // outside this budget retain their text/semantics but ellipsize on TV.
    final badgeWidth =
        [
              ['TV-Y7-FV', 'TV-MA', 'NC-17'],
              ['1080P', '2160P'],
              ['DOLBY VISION'],
              ['TRUEHD', 'DTS-HD'],
              ['STEREO', 'MONO', '7.1'],
            ]
            .map(
              (labels) => labels
                  .map(
                    (label) =>
                        (_textWidth(
                                  label,
                                  inherited.merge(
                                    GuideMediaBadge.styleOf(context),
                                  ),
                                  scaler,
                                  direction,
                                ) +
                                20)
                            .ceilToDouble(),
                  )
                  .reduce(math.max),
            )
            .reduce((a, b) => a + b) +
        6 * 4;
    return _TvGuideSchema(
      (identity + timing + message + 28).ceilToDouble(),
      line(_GuideStyles.rowTitle) +
          line(_GuideStyles.rowSecondary(context)) +
          18,
      badgeWidth.ceilToDouble(),
      GuidePlaybackPlaceholder.minimumSize(context),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.controller,
    required this.program,
    required this.backdrop,
    required this.clearLogo,
    required this.dynamicColor,
    required this.compactLogo,
    required this.minimumIdentityWidth,
    required this.playbackMessage,
    required this.bleedLeft,
  });
  final GuideProgram? program;
  final Uint8List? backdrop;
  final Uint8List? clearLogo;
  final Color? dynamicColor;
  final GuideController controller;
  final bool compactLogo;
  final double minimumIdentityWidth;
  final bool bleedLeft;
  final String? playbackMessage;

  @override
  Widget build(BuildContext context) {
    final channel = controller.focusedChannel;
    final roles = LineupTheme.of(context);
    final settings = controller.lineup.settings;
    final backgroundMode = settings.guideInfoBackgroundMode;
    final backgroundGradient = switch (backgroundMode) {
      GuideInfoBackgroundMode.bleed => RadialGradient(
        center: const Alignment(0.52, -0.02),
        radius: 1.7,
        // Without an artwork color the same gradient stays untinted, so
        // AnimatedContainer lerps between the two without a type change.
        colors: [
          dynamicColor == null
              ? roles.primarySurface
              : Color.alphaBlend(
                  dynamicColor!.withValues(alpha: 0.65),
                  roles.primarySurface,
                ),
          roles.primarySurface,
          roles.deepBackground,
        ],
        stops: const [0, 0.62, 1],
      ),
      GuideInfoBackgroundMode.themeDefault => LinearGradient(
        colors: [roles.primarySurface, roles.deepBackground],
      ),
      GuideInfoBackgroundMode.artwork => LinearGradient(
        colors: [roles.primarySurface, roles.deepBackground],
      ),
    };
    final background = ClipRect(
      child: AnimatedContainer(
        key: const Key('guide-info-dynamic-background'),
        duration: controller.lineup.settings.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 400),
        decoration: BoxDecoration(gradient: backgroundGradient),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (backgroundMode == GuideInfoBackgroundMode.artwork &&
                backdrop != null) ...[
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, slot) => Image(
                    image: CoverResizeImage.forSlot(context, backdrop!, slot),
                    key: const Key('guide-info-backdrop'),
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        roles.deepBackground.withValues(alpha: 0.94),
                        roles.deepBackground.withValues(alpha: 0.56),
                        roles.deepBackground.withValues(alpha: 0.72),
                      ],
                      stops: const [0, 0.6, 1],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    final margin = DeviceProfile.of(context).isTv
        ? LineupCanvas.fullSafeInsetsOf(context)
        : EdgeInsets.zero;
    // Only paint bleeds beyond the route's safe content. Keep the information
    // text and the native PiP aperture at their existing geometry.
    return Stack(
      key: const Key('guide-information-details'),
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Positioned(
          left: bleedLeft ? -margin.left : 0,
          right: -margin.right,
          top: 0,
          bottom: 0,
          child: background,
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 20.0, vertical: 14.0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: program == null
                        ? _GuideDetailsPlaceholder(
                            controller: controller,
                            channel: channel,
                            playbackMessage: playbackMessage,
                          )
                        : _ProgramDetails(
                            program: program!,
                            channel: channel,
                            reserveLogo:
                                settings.preferClearLogos &&
                                program!.scheduled.item.clearLogo != null,
                            clearLogo: settings.preferClearLogos
                                ? clearLogo
                                : null,
                            compactLogo: compactLogo,
                            minimumIdentityWidth: minimumIdentityWidth,
                            playbackMessage: playbackMessage,
                            now: controller.now,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GuideNoMatches extends StatelessWidget {
  const _GuideNoMatches({required this.onClearSearch, required this.focusNode});

  final VoidCallback? onClearSearch;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(_guideNoMatchesMessage, textAlign: TextAlign.center),
        if (onClearSearch != null) ...[
          const SizedBox(height: 8),
          TextButton(
            key: const Key('guide-clear-search-results'),
            focusNode: focusNode,
            onPressed: onClearSearch,
            child: Text(
              'Clear search',
              style: LineupTypography.tvLabelStyle(context),
            ),
          ),
        ],
      ],
    ),
  );
}

class _GuideDetailsPlaceholder extends StatelessWidget {
  const _GuideDetailsPlaceholder({
    required this.controller,
    required this.channel,
    required this.playbackMessage,
  });

  final GuideController controller;
  final Channel? channel;
  final String? playbackMessage;

  @override
  Widget build(BuildContext context) {
    if (controller.channels.isEmpty && controller.lineup.channels.isNotEmpty) {
      // The schedule area carries the message and its action.
      return const SizedBox.shrink();
    }
    final inspected = channel;
    if (inspected == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: controller.lineup.channels.isEmpty
            ? const SizedBox.shrink()
            : Text(playbackMessage ?? 'Move to a program for details.'),
      );
    }
    final data = controller.row(inspected.id);
    final status = switch (data.state) {
      GuideLoadState.loading => 'Loading schedule…',
      GuideLoadState.retrying => 'Retrying…',
      GuideLoadState.error => 'Schedule unavailable',
      GuideLoadState.ready => 'No programs scheduled in this time range',
    };
    final roles = LineupTheme.of(context);
    final identity = '${inspected.number}  ${inspected.name}';
    final identityStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: roles.progressFill, fontWeight: FontWeight.w600);
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(identity, style: identityStyle),
        const SizedBox(height: 8),
        Text(status),
      ],
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: DeviceProfile.of(context).isTv
          ? details
          : SingleChildScrollView(primary: false, child: details),
    );
  }
}

typedef _EpisodeLayout = ({
  String episode,
  TextStyle style,
  int lines,
  String facts,
});

class _ProgramDetails extends StatelessWidget {
  const _ProgramDetails({
    required this.program,
    required this.channel,
    required this.clearLogo,
    required this.reserveLogo,
    required this.compactLogo,
    required this.minimumIdentityWidth,
    required this.playbackMessage,
    required this.now,
  });
  final GuideProgram program;
  final Channel? channel;
  final Uint8List? clearLogo;
  final bool reserveLogo;
  final bool compactLogo;
  final double minimumIdentityWidth;
  final String? playbackMessage;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final item = program.scheduled.item;
    final roles = LineupTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final enlarged = scaler.scale(1) > 1;
    final isTv = DeviceProfile.of(context).isTv;
    final direction = Directionality.of(context);
    final inherited = DefaultTextStyle.of(context).style;
    double line(TextStyle style) =>
        _textHeight(inherited.merge(style), scaler, direction, roundUp: false);
    final handheld = DeviceProfile.of(context).isHandheld;
    final metadataSeparator = enlarged || handheld ? '\u00a0· ' : ' · ';
    // Spoken facts keep ordinary spaces.
    String? spoken(String facts) =>
        handheld ? facts.replaceAll('\u00a0· ', ' · ') : null;
    final hasSynopsis = item.summary?.trim().isNotEmpty == true;
    final duration = program.scheduled.end.difference(program.scheduled.start);
    final elapsed = Duration(
      milliseconds: now
          .difference(program.scheduled.start)
          .inMilliseconds
          .clamp(0, math.max(0, duration.inMilliseconds)),
    );
    final remaining = duration - elapsed;
    final current = program.isCurrentAt(now);
    final past = !now.isBefore(program.scheduled.end);
    final metadataStyle = _GuideStyles.metadata.copyWith(
      color: roles.secondaryText,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    final bodyStyle = LineupTypography.body.copyWith(
      height: 1.3,
      color: roles.secondaryText,
    );
    // Secondary rather than muted: the line sits over the artwork band.
    final channelStyle = _GuideStyles.channel.copyWith(
      color: roles.secondaryText,
    );
    final airing = programTimeRange(
      context,
      program.scheduled.start,
      program.scheduled.end,
    );
    final timeLine = [
      airing,
      if (current)
        remainingLabel(remaining)
      else if (!past)
        durationLabel(item.duration),
    ].join(metadataSeparator);
    final facts = [
      if (item.year != null) '${item.year}',
      ...item.genres.take(3),
    ];
    final factsLine = facts.join(metadataSeparator);
    final channelLabel = channel == null
        ? ''
        : '${channel!.number}  ${channel!.name}';
    final eyebrow = Text(
      channelLabel,
      key: const Key('guide-info-channel'),
      style: channelStyle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final title = programTitle(item);
    final badges = mediaBadges(item, surface: MediaBadgeSurface.guide);
    return LayoutBuilder(
      builder: (context, box) {
        final dense = _GuideInformationLayout.dense(
          height: box.maxHeight,
          enlarged: enlarged,
        );
        final mergeFacts = dense && !enlarged;
        // Merged facts share the same row budget at every density.
        final singleTimingLine = isTv || mergeFacts;
        final gap = dense ? 4.0 : 10.0;
        final unscaledLogoSlot = dense ? 42.0 : 64.0;
        final contentScale = isTv || dense
            ? 1.0
            : (box.maxHeight / 296).clamp(1.0, 1.4);
        final logoSlot = unscaledLogoSlot * contentScale;
        final baseTitleStyle = _GuideStyles.title.copyWith(
          color: roles.primaryText,
        );
        final scaledTitleStyle = baseTitleStyle.copyWith(
          fontSize: 54 * contentScale,
        );
        final episodeStyle = _GuideStyles.episode.copyWith(
          color: roles.secondaryText,
          fontSize: 22 * contentScale,
        );
        final synopsisStyle = bodyStyle.copyWith(
          fontSize: isTv
              ? LineupTypography.tvTextFloor
              : 18 * (1 + (contentScale - 1) / 2),
        );
        final identityFlex = _GuideInformationLayout.identityFlex(
          height: box.maxHeight,
          compactLogo: compactLogo,
          enlarged: enlarged,
        );
        final rowWidth = math.max(0.0, box.maxWidth - 32);
        final synopsisMeasure = 34 * scaler.scale(synopsisStyle.fontSize!);
        final identityWidth = hasSynopsis
            ? math
                  .max(
                    minimumIdentityWidth,
                    math.max(
                      rowWidth *
                          math.max(
                            identityFlex / 10,
                            contentScale > 1 ? .5 : 0,
                          ),
                      rowWidth - synopsisMeasure,
                    ),
                  )
                  .clamp(0.0, rowWidth)
            : box.maxWidth;
        final titleStyle =
            contentScale > 1 &&
                _textWidth(
                      title,
                      inherited.merge(scaledTitleStyle),
                      scaler,
                      direction,
                    ) >
                    identityWidth
            ? baseTitleStyle
            : scaledTitleStyle;
        final fallbackTitle = Text(
          title,
          key: const Key('guide-clear-logo-fallback'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: titleStyle,
        );
        final eyebrowToTitle = line(channelStyle) + gap;
        final titleHeight = math.max(line(scaledTitleStyle), logoSlot);
        final minimumIdentityHeight = eyebrowToTitle + titleHeight;
        final metadataHeight = line(metadataStyle);
        final badgeHeight = line(GuideMediaBadge.styleOf(context)) + 8;
        final reservedIdentity =
            minimumIdentityHeight +
            gap +
            line(episodeStyle) +
            (mergeFacts ? 0 : gap + metadataHeight) +
            gap +
            badgeHeight;
        final timingReserve = gap + metadataHeight + gap + 4;
        final messageReserve = playbackMessage == null ? 0 : metadataHeight;
        final centerOffset = math.max(
          0.0,
          (box.maxHeight - timingReserve - messageReserve - reservedIdentity) /
              2,
        );
        final airtime = mergeFacts && factsLine.isNotEmpty
            ? '$timeLine${handheld ? metadataSeparator : ' · '}$factsLine'
            : timeLine;
        final airtimeHeight = singleTimingLine
            ? metadataHeight
            : _guideMeasuredText(
                context,
                airtime,
                inherited.merge(metadataStyle),
                width: box.maxWidth,
              ).height;
        // Keep at least the eyebrow and title in view when timing is pinned.
        // A shorter band scrolls the full details, including wrapped airtime.
        final actualTimingHeight =
            timingReserve - metadataHeight + airtimeHeight + messageReserve;
        final scrollDetails =
            !isTv && box.maxHeight < minimumIdentityHeight + actualTimingHeight;
        final adaptEpisode = !isTv && !mergeFacts && !scrollDetails;
        final movie = adaptEpisode && item.mediaKind == ChannelMediaKind.movie;
        final episodeCode = movie ? null : guideEpisodeCode(context, item);
        final episodeTitle = movie || item.title.trim() == title.trim()
            ? ''
            : item.title.trim();
        final inline = (
          episode: [
            ?episodeCode,
            if (!adaptEpisode && item.showTitle?.trim().isNotEmpty == true)
              item.title
            else if (episodeTitle.isNotEmpty)
              episodeTitle,
          ].join(' · '),
          style: episodeStyle,
          lines: 1,
          facts: factsLine,
        );

        _EpisodeLayout desktopEpisode(double viewportHeight) {
          if (inline.episode.isEmpty) return inline;
          final standaloneFacts = [
            if (episodeCode != null)
              'S${item.seasonNumber}\u00a0E${item.episodeNumber}',
            ...facts.where((fact) => fact.trim().isNotEmpty),
          ].join(metadataSeparator);

          double height(String text, TextStyle style, {int? lines}) =>
              measureIdentityText(
                context,
                TextMeasure.size,
                text,
                style,
                identityWidth,
                lines: lines,
              ).height;

          // Keep the original episode slot in reservedIdentity. Only the
          // rendered text steps down, never the selected program's origin.
          var style = episodeStyle;
          var overflows = false;
          if (episodeTitle.isNotEmpty) {
            for (var size = 22; size >= 18; size--) {
              style = episodeStyle.copyWith(fontSize: size * contentScale);
              overflows = measureIdentityText(
                context,
                TextMeasure.exceedsMaxLines,
                episodeTitle,
                style,
                identityWidth,
                lines: 1,
              );
              if (!overflows) break;
            }
          }

          // The viewport already excludes centering and the pinned footer.
          late final fixedHeight =
              height(channelLabel, channelStyle, lines: 1) +
              gap +
              (badges.isEmpty
                  ? 0.0
                  : gap +
                        GuideMediaBadge.wrapHeight(
                          context,
                          badges,
                          identityWidth,
                        ));
          late final fallbackTitleHeight = height(title, titleStyle, lines: 1);

          double rowHeight(String text, TextStyle style, {int? lines}) =>
              text.isEmpty ? 0 : gap + height(text, style, lines: lines);
          late final newFactsHeight = rowHeight(standaloneFacts, metadataStyle);
          late final oldFactsHeight = rowHeight(factsLine, metadataStyle);
          late final relocatedHeight =
              fixedHeight +
              rowHeight(episodeTitle, style, lines: 1) +
              newFactsHeight;
          late final inlineHeight =
              fixedHeight +
              rowHeight(inline.episode, episodeStyle, lines: 1) +
              oldFactsHeight;
          double scrollExtent(double titleHeight, double otherRowsHeight) =>
              math.max(0.0, titleHeight + otherRowsHeight - viewportHeight);
          bool addsScrollExtent(double titleHeight) =>
              scrollExtent(titleHeight, relocatedHeight) >
              scrollExtent(titleHeight, inlineHeight);

          // Keep the same arrangement before and after the artwork resolves
          // if moving the code adds scrolling to either representation.
          if (episodeCode != null &&
              newFactsHeight > oldFactsHeight &&
              (addsScrollExtent(fallbackTitleHeight) ||
                  reserveLogo && addsScrollExtent(logoSlot))) {
            return inline;
          }

          // Add a second line only if it fits with either representation.
          final wrap =
              overflows &&
              fixedHeight +
                      math.max(
                        fallbackTitleHeight,
                        reserveLogo ? logoSlot : 0.0,
                      ) +
                      newFactsHeight +
                      rowHeight(episodeTitle, style, lines: 2) <=
                  viewportHeight;
          return (
            episode: episodeTitle,
            style: style,
            lines: wrap ? 2 : 1,
            facts: standaloneFacts,
          );
        }

        Widget identity(_EpisodeLayout layout) => Column(
          key: const Key('guide-program-identity'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            eyebrow,
            SizedBox(height: gap),
            if (clearLogo != null)
              ClearLogoImage(
                clearLogo!,
                imageKey: const Key('guide-clear-logo'),
                fallback: fallbackTitle,
                semanticLabel: '$title logo',
                maximumSize: Size(logoSlot * 12, logoSlot * 2),
                maximumVisibleHeight: logoSlot,
                minimumVisibleSize: Size(96, unscaledLogoSlot * .4),
                reserveVisibleSlot: true,
                fitVisibleContent: isTv,
              )
            else
              fallbackTitle,
            if (layout.episode.isNotEmpty) ...[
              SizedBox(height: gap),
              Text(
                layout.episode,
                key: const Key('guide-info-episode'),
                maxLines: layout.lines,
                overflow: TextOverflow.ellipsis,
                style: layout.style,
              ),
            ],
            if (!mergeFacts && layout.facts.isNotEmpty) ...[
              SizedBox(height: gap),
              Text(
                layout.facts,
                semanticsLabel: spoken(layout.facts),
                key: const Key('guide-info-genres'),
                maxLines: isTv ? 1 : null,
                overflow: isTv ? TextOverflow.ellipsis : null,
                style: metadataStyle,
              ),
            ],
            if (badges.isNotEmpty) ...[
              SizedBox(height: gap),
              if (isTv)
                Row(
                  key: const Key('guide-program-badges'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < badges.length; index++) ...[
                      if (index > 0) const SizedBox(width: 6),
                      Flexible(
                        flex:
                            (_textWidth(
                                      badges[index],
                                      DefaultTextStyle.of(context).style.merge(
                                        GuideMediaBadge.styleOf(context),
                                      ),
                                      scaler,
                                      Directionality.of(context),
                                    ) +
                                    20)
                                .ceil(),
                        child: GuideMediaBadge(label: badges[index]),
                      ),
                    ],
                  ],
                )
              else
                Wrap(
                  key: const Key('guide-program-badges'),
                  spacing: GuideMediaBadge.spacing,
                  runSpacing: GuideMediaBadge.runSpacing,
                  children: [
                    for (final badge in badges) GuideMediaBadge(label: badge),
                  ],
                ),
            ],
          ],
        );
        Widget readingOrder(double order, Widget child) => Semantics(
          container: true,
          sortKey: OrdinalSortKey(order),
          child: child,
        );
        final introduction = Padding(
          padding: EdgeInsets.only(top: scrollDetails ? 0 : centerOffset),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              readingOrder(
                0,
                SizedBox(
                  width: identityWidth,
                  child: isTv || scrollDetails
                      ? identity(inline)
                      : LayoutBuilder(
                          builder: (context, viewport) => SingleChildScrollView(
                            child: identity(
                              adaptEpisode
                                  ? desktopEpisode(viewport.maxHeight)
                                  : inline,
                            ),
                          ),
                        ),
                ),
              ),
              if (hasSynopsis && rowWidth > identityWidth) ...[
                const SizedBox(width: 32),
                Expanded(
                  child: readingOrder(
                    1,
                    Padding(
                      padding: EdgeInsets.only(top: eyebrowToTitle),
                      child: LayoutBuilder(
                        builder: (context, synopsisBox) => Text(
                          item.summary!,
                          key: const Key('guide-program-synopsis'),
                          maxLines: math.max(
                            1,
                            (math.min(synopsisBox.maxHeight, box.maxHeight) /
                                    line(synopsisStyle))
                                .floor(),
                          ),
                          overflow: TextOverflow.ellipsis,
                          style: synopsisStyle,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
        final details = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scrollDetails) introduction else Expanded(child: introduction),
            SizedBox(height: gap),
            readingOrder(
              2,
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (playbackMessage != null)
                    Text(
                      playbackMessage!,
                      key: const Key('guide-playback-message'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metadataStyle,
                    ),
                  Text(
                    airtime,
                    semanticsLabel: spoken(airtime),
                    key: const Key('guide-program-meta'),
                    maxLines: singleTimingLine ? 1 : null,
                    overflow: singleTimingLine ? TextOverflow.ellipsis : null,
                    style: metadataStyle,
                  ),
                  SizedBox(height: gap),
                  if (current)
                    Semantics(
                      label:
                          '${durationLabel(elapsed, roundUp: false)} elapsed, ${durationLabel(remaining)} remaining',
                      child: LinearProgressIndicator(
                        key: const Key('guide-program-progress'),
                        value: duration.inMilliseconds <= 0
                            ? 0
                            : elapsed.inMilliseconds / duration.inMilliseconds,
                        minHeight: 4,
                      ),
                    )
                  else
                    const SizedBox(height: 4),
                ],
              ),
            ),
          ],
        );
        return Semantics(
          container: true,
          explicitChildNodes: true,
          child: scrollDetails
              ? SingleChildScrollView(
                  key: const Key('guide-program-details-scroll'),
                  primary: false,
                  child: details,
                )
              : details,
        );
      },
    );
  }
}

String _libraryName(GuideController controller, String id) =>
    controller.lineup.libraries
        .where((library) => library.id == id)
        .map((library) => library.title)
        .firstOrNull ??
    id;

String _channelProvenance(
  GuideController controller,
  Channel channel,
) => switch (channel.source) {
  LibrarySource(:final libraryId, :final libraryType) =>
    '${channel.libraryTitle ?? _libraryName(controller, libraryId)} · ${_librarySourceTypeLabel(libraryType)}',
  PlaylistSource() => 'Playlist',
  ManualSource() => 'Manual lineup',
  MixedSource() => 'Mixed sources',
};

String _librarySourceTypeLabel(PlexLibraryType libraryType) =>
    libraryType == PlexLibraryType.movie ? 'Movies' : 'Shows';
