import 'dart:typed_data';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../channels/channel.dart';
import '../channels/scheduler.dart';
import '../guide/guide_controller.dart';
import '../ui/app_theme.dart';
import '../ui/handheld_management.dart';
import '../ui/lineup_scroll_edge_fade.dart';
import '../ui/program_text.dart';
import '../ui/resolved_text_style.dart';
import '../ui/text_measure.dart';
import '../ui/schedule_wall_time.dart';
import '../ui/app_ui.dart';
import 'lineup_controller.dart';
import 'air_check_verification.dart';
export 'air_check_verification.dart'
    show ChannelAirCheckValidity, channelAirCheckDebounce;

typedef _LocalTimeZone = ({String name, Duration offset});

_LocalTimeZone _localTimeZoneAt(DateTime instant) {
  final local = instant.toLocal();
  return (name: local.timeZoneName, offset: local.timeZoneOffset);
}

typedef _TimeLabelInputs = ({
  ScheduleWindowResult window,
  Locale? locale,
  _LocalTimeZone firstZone,
  _LocalTimeZone lastZone,
});

class _ScheduleTimeLabels {
  _ScheduleTimeLabels(this.inputs, this.formatter);

  final _TimeLabelInputs inputs;
  final MaterialLocalizations formatter;
  final _formatted = <DateTime, String>{};
  int? _firstVisible;
  Set<String> _visibleStarts = const {};

  String at(DateTime instant, BuildContext context) => _formatted.putIfAbsent(
    instant,
    () => ScheduleWallTime(instant).timeLabel(context),
  );

  Set<String> visibleStartsFrom(int first, BuildContext context) {
    if (_firstVisible != first) {
      _firstVisible = first;
      _visibleStarts = {
        for (final program in inputs.window.programs.skip(first))
          at(program.start, context),
      };
    }
    return _visibleStarts;
  }
}

typedef _TimeColumnInputs = ({
  TextStyle onNowStyle,
  TextStyle startStyle,
  TextScaler scaler,
  TextDirection direction,
  Locale? locale,
  bool bold,
  double? letterSpacing,
  double? wordSpacing,
});

class ChannelAirCheck extends StatefulWidget {
  const ChannelAirCheck({
    required this.controller,
    required this.channel,
    required this.clock,
    required this.compact,
    required this.inclusionReason,
    required this.verification,
    required this.hasUnsavedChanges,
    this.viewportHeight,
    this.openSchedule,
    this.rowFocus,
    this.closeSchedule,
    this.canSave = true,
    this.sourceIssue,
    this.sourceIssueExplained = false,
    this.playableById,
    super.key,
  });

  final LineupController controller;
  final Channel channel;
  final double? viewportHeight;
  final VoidCallback? openSchedule;
  final FocusNode? rowFocus;
  final VoidCallback? closeSchedule;
  final DateTime Function() clock;
  final bool compact;
  final String inclusionReason;
  final String? sourceIssue;
  final bool sourceIssueExplained;
  final Map<String, Object?>? playableById;
  final AirCheckVerification verification;
  final bool hasUnsavedChanges;
  final bool canSave;

  @override
  State<ChannelAirCheck> createState() => _ChannelAirCheckState();
}

class _ChannelAirCheckState extends State<ChannelAirCheck> {
  static const _borderWidth = 1.0;
  static const _scheduleFadeHeight = 28.0;
  static const _timeColumnTrailing = 12.0;
  static const _onNow = 'ON NOW';
  static final _timeLabelStyle = LineupTypography.control.copyWith(
    inherit: false,
    fontWeight: FontWeight.w400,
  );
  static final _onNowStyle = _timeLabelStyle.copyWith(
    fontWeight: FontWeight.w600,
  );
  _ScheduleTimeLabels? _scheduleTimeLabels;
  _TimeColumnInputs? _timeColumnInputs;
  Set<String> _measuredTimeLabels = const {};
  double _timeColumnWidth = 0;
  String? _selectedId;
  bool _selectionFollowsNow = true;
  bool _synopsisExpanded = false;
  final _scheduleScroll = ScrollController();
  final _backToNowFocus = FocusNode(debugLabel: 'Air Check Back to now');
  final _synopsisFocus = FocusNode(debugLabel: 'Air Check synopsis');
  final _pageBackFocus = FocusNode(debugLabel: 'Schedule page Back');
  final _laterFocus = FocusNode(
    debugLabel: 'Later programs',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _firstRowFocus = FocusNode(
    debugLabel: 'Air Check first program',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _retryFocus = FocusNode(debugLabel: 'Air Check retry');
  final _selectionAnchor = GlobalKey();
  final _headerAnchor = GlobalKey();
  final _firstRowAnchor = GlobalKey();
  final _emptyAnchor = GlobalKey();
  final _recoveryAnchor = GlobalKey();
  final _footerAnchor = GlobalKey();
  double? _panelHeight;
  double? _minimumUsefulHeight;
  double? _measuredWidth;
  TextScaler? _measuredTextScaler;
  bool _measureScheduled = false;

  void _measureAvailableHeight() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final outer = Scrollable.maybeOf(context);
      final panel = context.findRenderObject();
      final viewport = outer?.context.findRenderObject();
      if (outer == null || panel is! RenderBox || viewport is! RenderBox) {
        return;
      }
      // Measure in the outer scrollable's canvas coordinates. Including its
      // offset makes the allocation independent of ordinary page scrolling.
      final contentTop =
          panel.localToGlobal(Offset.zero, ancestor: viewport).dy +
          outer.position.pixels;
      final viewportHeight =
          widget.viewportHeight ?? outer.position.viewportDimension;
      final remaining = viewportHeight - contentTop;
      final scaler = MediaQuery.textScalerOf(context);
      if (_measuredWidth != panel.size.width || _measuredTextScaler != scaler) {
        _minimumUsefulHeight = null;
        _measuredWidth = panel.size.width;
        _measuredTextScaler = scaler;
      }
      double? extent(GlobalKey key) {
        final box = key.currentContext?.findRenderObject();
        return box is RenderBox && box.hasSize ? box.size.height : null;
      }

      final header = extent(_headerAnchor);
      final program = extent(_firstRowAnchor);
      final empty = extent(_emptyAnchor);
      final recovery = extent(_recoveryAnchor);
      final footer = extent(_footerAnchor);
      final padding = 2 * ((widget.compact ? 14.0 : 20.0) + _borderWidth);
      final body = _preview == null ? empty ?? recovery ?? 0 : program;
      if (header != null &&
          body != null &&
          (_preview == null || footer != null)) {
        final usableBody = body > (recovery ?? 0) ? body : recovery ?? 0;
        _minimumUsefulHeight =
            padding +
            header +
            usableBody +
            (footer ?? 0) +
            (_preview == null ? 0 : 8);
      }
      // Small positive space is no more useful than a preview below the fold.
      // Keep the existing columns and let the outer editor scroll reveal one
      // usable, locally bounded viewport instead of crushing its fixed footer.
      final minimum = _minimumUsefulHeight;
      final fixedHeight = padding + (footer == null ? 0 : footer + 8);
      final height = footer != null && fixedHeight >= viewportHeight
          // The footer alone fills the viewport. Keep room for the schedule
          // and let the editor scroll to reveal the whole panel.
          ? viewportHeight + footer + 8
          : minimum != null && remaining >= minimum && remaining > fixedHeight
          ? remaining.clamp(0.0, viewportHeight)
          : viewportHeight;
      if (_panelHeight == null || (_panelHeight! - height).abs() > .1) {
        setState(() => _panelHeight = height);
      }
    });
  }

  void _revealInspectedProgram({required bool moveFocus}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scheduleScroll.hasClients) return;
      _scheduleScroll.jumpTo(0);
      final outer = Scrollable.maybeOf(context);
      final panel = context.findRenderObject();
      final viewport = outer?.context.findRenderObject();
      if (outer == null || panel is! RenderBox || viewport is! RenderBox) {
        return;
      }
      final contentTop =
          panel.localToGlobal(Offset.zero, ancestor: viewport).dy +
          outer.position.pixels;
      outer.position.jumpTo(
        contentTop.clamp(
          outer.position.minScrollExtent,
          outer.position.maxScrollExtent,
        ),
      );
      if (moveFocus && LineupFocusScope.visible(context)) {
        _focusInPanel();
      } else {
        _revealScheduleChild(_selectionAnchor.currentContext);
      }
    });
  }

  /// Moves focus to Back to now, else to the first row, else to a retry link,
  /// and brings it into view.
  void _focusInPanel() {
    final (node, target) = _backToNowFocus.parent != null
        ? (_backToNowFocus, _backToNowFocus.context)
        : _firstRowFocus.parent != null
        ? (
            _firstRowFocus.traversalDescendants.firstOrNull,
            _firstRowAnchor.currentContext,
          )
        : (
            _retryFocus.parent != null ? _retryFocus : null,
            _retryFocus.context,
          );
    if (node == null || target == null) return;
    node.requestFocus();
    _revealScheduleChild(target);
    // The editor around the panel scrolls too.
    target.findRenderObject()?.showOnScreen();
  }

  void _revealScheduleChild(BuildContext? childContext) {
    if (childContext == null) return;
    final child = childContext.findRenderObject();
    if (child is! RenderBox || !child.hasSize) return;
    final viewport = RenderAbstractViewport.maybeOf(child);
    if (viewport == null) return;
    final position = _scheduleScroll.position;
    final bottom =
        child.size.height + LineupScrollEdgeFade.clearanceOf(childContext);
    final topEdge = bottom > position.viewportDimension;
    final target = viewport
        .getOffsetToReveal(
          child,
          topEdge ? 0 : 1,
          rect: Rect.fromLTRB(0, 0, child.size.width, bottom),
          axis: Axis.vertical,
        )
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target > position.pixels) position.jumpTo(target);
  }

  void _backToNow(GuideProgram current) {
    setState(() {
      _selectedId = current.id;
      _selectionFollowsNow = true;
      _synopsisExpanded = false;
    });
    _scheduleScroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scheduleScroll.hasClients) return;
      _revealScheduleChild(_firstRowAnchor.currentContext);
    });
  }

  /// Back to now goes when it is used, but also when its program comes on. Focus
  /// must not be left on something out of sight.
  void _keepFocusWithoutBackToNow() {
    if (!_backToNowFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _backToNowFocus.parent != null) return;
      if (LineupFocusScope.visible(context)) {
        _scheduleScroll.jumpTo(0);
        _pageBackFocus.requestFocus();
      } else {
        // After touch the page must not scroll. It takes the focus itself, as
        // when it opened.
        Focus.of(context, createDependency: false).requestFocus();
      }
    });
  }

  /// The panel's rule for the same: the focus goes to the first row.
  void _keepPanelFocusWithoutBackToNow() {
    if (!_backToNowFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _backToNowFocus.parent != null ||
          !_scheduleScroll.hasClients ||
          !LineupFocusScope.visible(context)) {
        return;
      }
      _scheduleScroll.jumpTo(0);
      _focusInPanel();
    });
  }

  AirCheckPreview? get _preview => widget.verification.result.preview;
  Object? get _error => widget.verification.result.error;
  bool get _comparisonFailed => widget.verification.comparisonFailed;
  bool get _stale => widget.verification.stale;
  int get _futureHours => widget.verification.futureHours;
  void retry() => widget.verification.retry();

  TextStyle _airCheckButtonTextStyle({Color? color, FontWeight? fontWeight}) {
    final base =
        Theme.of(context).outlinedButtonTheme.style?.textStyle
            ?.resolve(const {}) ??
        Theme.of(context).textTheme.labelLarge ??
        const TextStyle(fontSize: 14);
    return base.copyWith(
      fontSize: (base.fontSize ?? 14),
      color: color,
      fontWeight: fontWeight,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.verification.addListener(_verificationChanged);
    if (_preview case final preview?) {
      _preserveSelection(preview, widget.clock());
    }
  }

  @override
  void didUpdateWidget(ChannelAirCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.verification != widget.verification) {
      oldWidget.verification.removeListener(_verificationChanged);
      widget.verification.addListener(_verificationChanged);
    }
  }

  void _verificationChanged() {
    if (!mounted) return;
    setState(() {
      if (_preview case final preview?) {
        _preserveSelection(preview, widget.clock());
      }
    });
  }

  @override
  void dispose() {
    widget.verification.removeListener(_verificationChanged);
    _scheduleScroll.dispose();
    _backToNowFocus.dispose();
    _synopsisFocus.dispose();
    _pageBackFocus.dispose();
    _laterFocus.dispose();
    _firstRowFocus.dispose();
    _retryFocus.dispose();
    super.dispose();
  }

  // Projected programs are consecutive and their end times are ordered.
  int _firstVisibleProgram(List<ScheduledProgram> programs, DateTime now) {
    var low = 0;
    var high = programs.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (programs[middle].end.isAfter(now)) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return low;
  }

  Iterable<GuideProgram> _visiblePrograms(
    AirCheckPreview preview,
    DateTime now,
  ) {
    final programs = preview.window.programs;
    return programs
        .skip(_firstVisibleProgram(programs, now))
        .map(AirCheckPreview.guideProgram);
  }

  void _preserveSelection(AirCheckPreview preview, DateTime now) {
    final visible = _visiblePrograms(preview, now);
    final current = visible
        .where((program) => program.isCurrentAt(now))
        .firstOrNull;
    final selectedStillPresent = visible.any(
      (program) => program.id == _selectedId,
    );
    if (_selectionFollowsNow || !selectedStillPresent) {
      _selectedId = current?.id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final now = widget.clock();
    final error = _error;
    final roles = LineupTheme.of(context);
    if (widget.openSchedule case final open?) {
      return _summaryRow(open);
    }
    if (widget.closeSchedule case final close?) {
      return _schedulePage(close, preview, now);
    }
    final fadeColor = Color.alphaBlend(
      roles.primarySurface,
      Theme.of(context).scaffoldBackgroundColor,
    );
    _measureAvailableHeight();
    _keepPanelFocusWithoutBackToNow();
    return Semantics(
      key: const Key('channel-air-check'),
      container: true,
      label:
          'Schedule preview for channel ${widget.channel.number} ${widget.channel.name}',
      child: SizedBox(
        height:
            _panelHeight ??
            widget.viewportHeight ??
            MediaQuery.sizeOf(context).height,
        child: Container(
          decoration: BoxDecoration(
            color: LineupTheme.of(context).primarySurface,
            border: Border.all(
              color: LineupTheme.of(context).subtleBorder,
              width: _borderWidth,
            ),
            borderRadius: BorderRadius.circular(
              LineupTheme.of(context).panelRadius,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: EdgeInsets.all(widget.compact ? 14 : 20),
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LineupScrollEdgeFade.overlay(
                      height: _scheduleFadeHeight,
                      color: fadeColor,
                      child: CustomScrollView(
                        key: const Key('air-check-schedule-list'),
                        controller: _scheduleScroll,
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                KeyedSubtree(
                                  key: _headerAnchor,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _monitorHeader(now),
                                      const SizedBox(height: 10),
                                      if (preview != null) ...[
                                        if (error != null)
                                          FactsText(
                                            'Previous schedule · ${preview.sourceLabel}',
                                            style: TextStyle(
                                              color: LineupTheme.of(context)
                                                  .secondaryText,
                                            ),
                                          ),
                                        FactsText(
                                          _facts(preview),
                                          style: TextStyle(
                                            color: roles.secondaryText,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                      ],
                                    ],
                                  ),
                                ),
                                if (preview == null && error == null)
                                  KeyedSubtree(
                                    key: _emptyAnchor,
                                    child: _emptyRibbon(
                                      Semantics(
                                        liveRegion: true,
                                        label: 'Calculating schedule',
                                        child: Text(
                                          'Calculating schedule…',
                                          key: const Key('air-check-loading'),
                                          style: LineupTypography.tvLabelStyle(
                                            context,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (preview != null) ...[
                                  if (_hasNonCurrentSelection(preview, now))
                                    _selection(preview, now),
                                  const SizedBox(height: 8),
                                ],
                                if (_comparisonFailed ||
                                    (error != null &&
                                        (!widget.sourceIssueExplained ||
                                            _retryableError)))
                                  KeyedSubtree(
                                    key: _recoveryAnchor,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (_comparisonFailed)
                                          _comparisonErrorView(),
                                        if (error != null &&
                                            (!widget.sourceIssueExplained ||
                                                _retryableError))
                                          _errorView(error),
                                      ],
                                    ),
                                  ),
                                if (preview != null && preview.window.truncated)
                                  _truncation(preview),
                                if (_retainedCount case final count
                                    when count > 0)
                                  _retained(count),
                                if (widget.canSave &&
                                    widget.verification.changesOnNow)
                                  _warning(),
                              ],
                            ),
                          ),
                          if (preview != null)
                            SliverOpacity(
                              key: const Key('air-check-schedule-content'),
                              opacity: _stale ? .5 : 1,
                              sliver: Focus(
                                focusNode: _laterFocus,
                                includeSemantics: false,
                                child: _verticalSchedule(preview, now),
                              ),
                            ),
                          if (!MediaQuery.highContrastOf(context))
                            const SliverToBoxAdapter(
                              child: SizedBox(height: _scheduleFadeHeight),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (preview != null)
                    ConstrainedBox(
                      // Keep the footer reachable until the panel can use its
                      // measured height, even if it wraps beyond the viewport.
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight,
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        padding: const EdgeInsets.only(top: 8),
                        child: KeyedSubtree(
                          key: _footerAnchor,
                          child: _footer(preview),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _truncation(AirCheckPreview preview) => Text(
    'Preview truncated at ${ScheduleWallTime(preview.window.lastProjectedEnd!).timeLabel(context)}; this is the last projected program end.',
    style: TextStyle(color: LineupTheme.of(context).secondaryText),
  );
  int get _retainedCount => _unavailableCount(
    widget.channel.source,
    widget.playableById ?? widget.controller.playableInventory.byId,
  );
  Widget _retained(int count) => Text(
    '$count unavailable hand-picked ${count == 1 ? 'item is' : 'items are'} retained but off air until available or removed.',
    style: TextStyle(color: LineupTheme.of(context).secondaryText),
  );
  Widget _through(AirCheckPreview preview) => Text(
    'Schedule through ${ScheduleWallTime(preview.window.lastProjectedEnd ?? preview.windowEnd).timeLabel(context)}',
    style: TextStyle(color: LineupTheme.of(context).secondaryText),
  );
  Widget _extend() => LineupInlineLink(
    horizontalPadding: _edgePadding,
    onPressed: _stale ? null : widget.verification.extendHorizon,
    child: Text(
      'Show next 6 hours',
      style: LineupTypography.tvLabelStyle(context),
    ),
  );
  Widget _stateNote() => Text(
    _stale
        ? 'Updating…'
        : widget.hasUnsavedChanges
        ? 'Updates as you edit'
        : 'Matches the saved channel',
    key: const Key('air-check-state-note'),
    style: TextStyle(color: LineupTheme.of(context).mutedText),
  );

  double? get _edgePadding =>
      widget.closeSchedule == null ? null : handheldGutter;

  /// Puts a link's label on the page's left edge. Its padding and focus shape
  /// reach into the gutter.
  Widget _edgeLink(Widget link) => widget.closeSchedule == null
      ? Align(alignment: Alignment.centerLeft, child: link)
      : Align(
          alignment: Alignment.centerLeft,
          child: Transform.translate(
            offset: const Offset(-handheldGutter, 0),
            child: link,
          ),
        );

  Widget _schedulePage(
    VoidCallback close,
    AirCheckPreview? preview,
    DateTime now,
  ) {
    _keepFocusWithoutBackToNow();
    Widget section(List<Widget> children) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: handheldGutter,
          vertical: 12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: children,
        ),
      ),
    );
    return HandheldPageWidth(
      child: CustomScrollView(
        controller: _scheduleScroll,
        key: const Key('studio-schedule-page'),
        slivers: [
          SliverToBoxAdapter(
            child: HandheldPageBar(
              title: 'Schedule preview',
              subtitle: widget.channel.name,
              onBack: close,
              backFocusNode: _pageBackFocus,
              backTooltip: 'Back to Studio',
            ),
          ),
          section([
            if (preview == null && _error == null)
              const Text('Calculating schedule…'),
            if (preview != null && _stale)
              FactsText(
                _error == null
                    ? 'Updating…'
                    : 'Previous schedule · ${preview.sourceLabel}',
              ),
            if (_error case final error?) _errorView(error),
            // Without a preview there is nothing to compare.
            if (_comparisonFailed && _error == null) _comparisonErrorView(),
            if (_retryableError || _comparisonFailed)
              _edgeLink(
                LineupInlineLink(
                  horizontalPadding: _edgePadding,
                  onPressed: retry,
                  child: Text(
                    _retryableError ? 'Retry preview' : 'Retry comparison',
                  ),
                ),
              ),
            if (_retainedCount case final count when count > 0)
              _retained(count),
            if (widget.canSave && widget.verification.changesOnNow) _warning(),
            if (preview != null) _selection(preview, now),
          ]),
          if (preview != null) ...[
            SliverPadding(
              padding: EdgeInsets.zero,
              sliver: SliverOpacity(
                opacity: _stale ? .5 : 1,
                sliver: Focus(
                  focusNode: _laterFocus,
                  includeSemantics: false,
                  child: _laterPrograms(preview, now),
                ),
              ),
            ),
            section([
              if (preview.window.truncated) _truncation(preview),
              _through(preview),
              if (_error == null && !_comparisonFailed) _stateNote(),
              if (_futureHours < 24) _edgeLink(_extend()),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _laterPrograms(AirCheckPreview preview, DateTime now) {
    final programs = preview.window.programs;
    var first = _firstVisibleProgram(programs, now);
    if (first < programs.length && !programs[first].start.isAfter(now)) first++;
    final labels = _timeLabelsFor(preview);
    return SliverList.separated(
      itemCount: programs.length - first,
      separatorBuilder: (context, _) => Divider(
        height: 1,
        indent: handheldGutter,
        endIndent: handheldGutter,
        color: LineupTheme.of(context).subtleBorder,
      ),
      itemBuilder: (context, index) {
        final i = first + index;
        final airing = programs[i];
        final program = AirCheckPreview.guideProgram(airing);
        final start = labels.at(airing.start, context);
        final date = _dateContext(airing.start);
        void inspect() {
          // The page jumps to its top, away from any focused program.
          final moveFocus = _laterFocus.hasFocus;
          setState(() {
            _selectedId = program.id;
            _selectionFollowsNow = false;
            _synopsisExpanded = false;
          });
          _scheduleScroll.jumpTo(0);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_scheduleScroll.hasClients) return;
            if (!moveFocus) {
              _revealScheduleChild(_selectionAnchor.currentContext);
            } else if (_backToNowFocus.parent != null) {
              _backToNowFocus.requestFocus();
              _revealScheduleChild(_backToNowFocus.context);
            } else {
              // The program came on just now: there is no link back to it.
              _pageBackFocus.requestFocus();
            }
          });
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (date != _dateContext(i == 0 ? now : programs[i - 1].start))
              Semantics(
                header: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    handheldGutter,
                    16,
                    handheldGutter,
                    4,
                  ),
                  child: Text(date, style: LineupTypography.control),
                ),
              ),
            Semantics(
              button: true,
              excludeSemantics: true,
              onTap: inspect,
              label: '$start, ${programSemanticTitle(airing.item)}',
              child: LineupNavigationRow(
                key: ValueKey('air-check-program-${program.id}'),
                selected: program.id == _selectedId,
                onPressed: inspect,
                contentInset: handheldGutter,
                child: Row(
                  children: [
                    Text(
                      start,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 15,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        programTitle(airing.item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          color: LineupTheme.of(context).primaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  bool _hasNonCurrentSelection(AirCheckPreview preview, DateTime now) =>
      _visiblePrograms(preview, now).any(
        (program) => program.id == _selectedId && !program.isCurrentAt(now),
      );

  Widget _footer(AirCheckPreview preview) {
    return Wrap(
      key: const Key('air-check-footer'),
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [_through(preview), if (_futureHours < 24) _extend()],
        ),
        if (_error == null && !_comparisonFailed) _stateNote(),
      ],
    );
  }

  Widget _monitorHeader(DateTime now) {
    final roles = LineupTheme.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            Semantics(
              header: true,
              label: 'Schedule preview',
              child: Text(
                'Schedule preview',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: (widget.compact ? 16 : 24),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (_retryableError || _comparisonFailed)
              LineupFocusReveal(
                child: LineupInlineLink(
                  horizontalPadding: _edgePadding,
                  focusNode: _retryFocus,
                  onPressed: retry,
                  child: Text(
                    _retryableError ? 'Retry preview' : 'Retry comparison',
                  ),
                ),
              ),
          ],
        ),
        FactsText(
          '${_weekday(now.toLocal().weekday)} · ${ScheduleWallTime(now).timeLabel(context)}',
          style: TextStyle(
            color: roles.secondaryText,
            fontWeight: FontWeight.w400,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _emptyRibbon(Widget child) => Container(
    constraints: BoxConstraints(minHeight: (widget.compact ? 76 : 104)),
    alignment: Alignment.centerLeft,
    padding: EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: LineupTheme.of(context).elevatedSurface,
      border: Border.all(color: LineupTheme.of(context).subtleBorder),
      borderRadius: BorderRadius.circular(LineupTheme.of(context).panelRadius),
    ),
    child: child,
  );

  String _facts(AirCheckPreview preview) => _factList(preview).join(' · ');

  List<String> _factList(AirCheckPreview preview) => [
    'Ch ${preview.channel.number}',
    '${preview.schedule.items.length} playable',
    if (preview.schedule.loopDuration > Duration.zero)
      '${durationLabel(preview.schedule.loopDuration)} cycle',
    _rhythm(preview.channel.playbackMode, preview.channel.blockSize),
  ];

  _ScheduleTimeLabels _timeLabelsFor(AirCheckPreview preview) {
    final window = preview.window;
    final formatter = MaterialLocalizations.of(context);
    final inputs = (
      window: window,
      locale: Localizations.maybeLocaleOf(context),
      // The two ends cover local UTC offsets on both sides of a transition
      // during the projected schedule.
      firstZone: _localTimeZoneAt(
        window.programs.firstOrNull?.start ?? preview.windowStart,
      ),
      lastZone: _localTimeZoneAt(window.lastProjectedEnd ?? preview.windowEnd),
    );
    final cached = _scheduleTimeLabels;
    if (cached != null &&
        cached.inputs == inputs &&
        identical(cached.formatter, formatter)) {
      return cached;
    }
    return _scheduleTimeLabels = _ScheduleTimeLabels(inputs, formatter);
  }

  double _measureTimeColumn(Set<String> labels) {
    final inputs = (
      onNowStyle: _onNowStyle,
      startStyle: _timeLabelStyle,
      scaler: MediaQuery.textScalerOf(context),
      direction: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
      bold: MediaQuery.boldTextOf(context),
      letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
      wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    );
    if (_timeColumnInputs == inputs && setEquals(_measuredTimeLabels, labels)) {
      return _timeColumnWidth;
    }

    double measure(String label, TextStyle style) => TextMeasure.size(
      text: label,
      style: style.copyWith(
        fontWeight: inputs.bold ? FontWeight.bold : null,
        letterSpacing: inputs.letterSpacing,
        wordSpacing: inputs.wordSpacing,
      ),
      textDirection: inputs.direction,
      textScaler: inputs.scaler,
      locale: inputs.locale,
      maxLines: 1,
    ).width;
    var widest = measure(_onNow, inputs.onNowStyle);
    for (final label in labels) {
      final width = measure(label, inputs.startStyle);
      if (width > widest) widest = width;
    }
    _timeColumnInputs = inputs;
    _measuredTimeLabels = labels;
    _timeColumnWidth = widest.ceilToDouble() + _timeColumnTrailing;
    return _timeColumnWidth;
  }

  Widget _verticalSchedule(AirCheckPreview preview, DateTime now) {
    final programs = preview.window.programs;
    final first = _firstVisibleProgram(programs, now);
    final labels = _timeLabelsFor(preview);
    final timeColumnWidth = _measureTimeColumn(
      labels.visibleStartsFrom(first, context),
    );
    return SliverList.separated(
      itemCount: programs.length - first,
      separatorBuilder: (_, _) =>
          Divider(height: 1, color: LineupTheme.of(context).subtleBorder),
      itemBuilder: (context, index) {
        final scheduled = programs[first + index];
        final program = AirCheckPreview.guideProgram(scheduled);
        final current = program.isCurrentAt(now);
        final startLabel = labels.at(scheduled.start, context);
        final endLabel = labels.at(scheduled.end, context);
        final selected = program.id == _selectedId;
        void activate() {
          // The panel jumps to its top, away from any focused row.
          final moveFocus = _laterFocus.hasFocus;
          setState(() {
            _selectedId = program.id;
            _selectionFollowsNow = false;
            _synopsisExpanded = false;
          });
          // The detail lives above this lazy list; reveal it when inspected.
          _scheduleScroll.jumpTo(0);
          _revealInspectedProgram(moveFocus: moveFocus);
        }

        final row = LineupFocusReveal(
          child: Semantics(
            button: true,
            excludeSemantics: true,
            label:
                'Channel ${preview.channel.number} ${preview.channel.name}, ${program.scheduled.item.title}, $startLabel to $endLabel, ${current ? 'current' : 'upcoming'}',
            onTap: activate,
            child: LineupNavigationRow(
              selected: selected || current,
              key: ValueKey('air-check-program-${program.id}'),
              onPressed: activate,
              child: Builder(
                builder: (context) {
                  final roles = LineupTheme.of(context);
                  final focused =
                      DeviceProfile.of(context).isTv &&
                      Focus.of(context).hasFocus &&
                      LineupFocusScope.visible(context);
                  final timeStyle = current ? _onNowStyle : _timeLabelStyle;
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: (widget.compact ? 10 : 14),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: timeColumnWidth,
                          child: Padding(
                            padding: EdgeInsetsDirectional.only(
                              end: _timeColumnTrailing,
                            ),
                            child: Text(
                              current ? _onNow : startLabel,
                              maxLines: 1,
                              softWrap: false,
                              style: timeStyle.copyWith(
                                color: current
                                    ? (focused
                                          ? roles.primaryText
                                          : roles.liveAccent)
                                    : roles.secondaryText,
                              ),
                            ),
                          ),
                        ),
                        StudioProgramArtwork(
                          controller: widget.controller,
                          path:
                              program.scheduled.item.poster ??
                              _artworkPath(program.scheduled.item),
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                program.scheduled.item.title,
                                style: TextStyle(
                                  fontSize: (widget.compact ? 14 : 20),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              FactsText(
                                [
                                  if (program.scheduled.item.showTitle
                                      case final title? when title.isNotEmpty)
                                    title,
                                  if (program.scheduled.item.seasonNumber !=
                                          null ||
                                      program.scheduled.item.episodeNumber !=
                                          null)
                                    'S${program.scheduled.item.seasonNumber ?? '—'} E${program.scheduled.item.episodeNumber ?? '—'}',
                                  joinTimeLabels(startLabel, endLabel),
                                ].join(' · '),
                                style: _airCheckButtonTextStyle(
                                  color: roles.mutedText,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                              if (current)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: LinearProgressIndicator(
                                    value:
                                        now
                                            .difference(program.scheduled.start)
                                            .inMilliseconds /
                                        program.scheduled.end
                                            .difference(program.scheduled.start)
                                            .inMilliseconds,
                                    minHeight: 2,
                                    color: roles.progressFill,
                                    backgroundColor: roles.subtleBorder,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
        return KeyedSubtree(
          key: index == 0 ? _firstRowAnchor : null,
          child: index == 0
              ? Focus(
                  focusNode: _firstRowFocus,
                  includeSemantics: false,
                  child: row,
                )
              : row,
        );
      },
    );
  }

  String _dateContext(DateTime value) {
    final local = value.toLocal();
    final now = widget.clock().toLocal();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return 'Today';
    }
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (local.year == tomorrow.year &&
        local.month == tomorrow.month &&
        local.day == tomorrow.day) {
      return 'Tomorrow';
    }
    return '${local.month}/${local.day}';
  }

  static const _synopsisLines = 3;

  Widget _selection(AirCheckPreview preview, DateTime now) {
    final visible = _visiblePrograms(preview, now);
    final current = visible
        .where((program) => program.isCurrentAt(now))
        .firstOrNull;
    final page = widget.closeSchedule != null;
    // Between the end of a program and the next tick the page shows what is
    // on now; its list leaves that program out.
    final selected =
        visible.where((program) => program.id == _selectedId).firstOrNull ??
        (page ? current : null);
    if (selected == null) return const SizedBox.shrink();
    final item = selected.scheduled.item;
    final summary = item.summary?.trim();
    final showTitle = item.showTitle?.trim();
    final episode = [
      if (item.seasonNumber != null && item.episodeNumber != null)
        'S${item.seasonNumber} E${item.episodeNumber}',
      if (showTitle?.isNotEmpty == true && item.title != showTitle) item.title,
    ].join(' · ');
    final onNow = selected.isCurrentAt(now);
    final temporal = page && onNow
        ? _onNow
        : _temporal(selected, now).toUpperCase();
    final synopsisLink = LineupFocusReveal(
      child: LineupInlineLink(
        horizontalPadding: _edgePadding,
        focusNode: _synopsisFocus,
        onPressed: () {
          // The same button now does the opposite, which a key still held down
          // would do next.
          LineupFocusScope.endHeldPress(context);
          setState(() => _synopsisExpanded = !_synopsisExpanded);
          if (_synopsisFocus.context case final context?) {
            LineupFocusReveal.revealFocusedRowAfterLayout(context);
          }
        },
        child: Text(
          _synopsisExpanded ? 'Show less' : 'Read more',
          style: LineupTypography.tvLabelStyle(context),
        ),
      ),
    );
    final details = Column(
      key: const Key('air-check-selection'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FactsText(
          '$temporal · ${_dateContext(selected.scheduled.start)} · ${programTimeRange(context, selected.scheduled.start, selected.scheduled.end)}',
          style: TextStyle(
            color: LineupTheme.of(context).secondaryText,
            fontSize: !widget.compact
                ? 16
                : DeviceProfile.of(context).isHandheld
                ? 13.5
                : 11,
            fontWeight: FontWeight.w500,
            letterSpacing: .7,
          ),
        ),
        SizedBox(height: 6),
        if (page)
          Row(
            children: [
              if (_artworkPath(item) case final path?) ...[
                StudioProgramArtwork(
                  controller: widget.controller,
                  path: path,
                  width: 96,
                  height: 72,
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: HandheldWordText(
                  programTitle(item),
                  style: LineupTypography.title(
                    26,
                    90,
                  ).copyWith(color: LineupTheme.of(context).primaryText),
                ),
              ),
            ],
          )
        else
          Text(
            showTitle?.isNotEmpty == true ? showTitle! : item.title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: (widget.compact ? 16 : 28),
              fontWeight: FontWeight.w600,
            ),
          ),
        if (page) const SizedBox(height: 6),
        if (episode.isNotEmpty) FactsText(episode),
        SizedBox(height: 6),
        FactsText(
          [
            if (selected.scheduled.end.isAfter(selected.scheduled.start))
              durationLabel(
                selected.scheduled.end.difference(selected.scheduled.start),
              ),
            // The Programming heading already names a generated channel's recipe.
            if (DeviceProfile.of(context).isHandheld ||
                widget.channel.builderKey == null)
              preview.sourceLabel,
          ].join(' · '),
          style: TextStyle(color: LineupTheme.of(context).secondaryText),
        ),
        if (page && onNow)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: LinearProgressIndicator(
              value:
                  now.difference(selected.scheduled.start).inMilliseconds /
                  selected.scheduled.end
                      .difference(selected.scheduled.start)
                      .inMilliseconds,
              minHeight: 3,
              color: LineupTheme.of(context).progressFill,
              backgroundColor: LineupTheme.of(context).subtleBorder,
            ),
          ),
        if (summary?.isNotEmpty == true) ...[
          SizedBox(height: page && !onNow ? 10 : 4),
          if (DeviceProfile.of(context).isHandheld)
            LayoutBuilder(
              builder: (context, constraints) {
                final cut = TextMeasure.exceedsMaxLines(
                  text: summary!,
                  style: resolvedTextStyle(context, null),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  locale: Localizations.maybeLocaleOf(context),
                  maxLines: _synopsisLines,
                  maxWidth: constraints.maxWidth,
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      summary,
                      maxLines: _synopsisExpanded ? null : _synopsisLines,
                      overflow: _synopsisExpanded
                          ? null
                          : TextOverflow.ellipsis,
                    ),
                    if (cut) page ? _edgeLink(synopsisLink) : synopsisLink,
                  ],
                );
              },
            )
          else ...[
            Text(summary!, maxLines: _synopsisExpanded ? null : _synopsisLines),
            synopsisLink,
          ],
        ],
        if (current != null && current.id != selected.id)
          _edgeLink(
            LineupFocusReveal(
              child: LineupInlineLink(
                horizontalPadding: _edgePadding,
                focusNode: _backToNowFocus,
                onPressed: () => _backToNow(current),
                child: const Text('Back to now'),
              ),
            ),
          ),
      ],
    );
    final artwork = _artworkPath(selected.scheduled.item);
    if (page || artwork == null) {
      return KeyedSubtree(key: _selectionAnchor, child: details);
    }
    return KeyedSubtree(
      key: _selectionAnchor,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: (widget.compact ? 96 : 144),
            height: (widget.compact ? 72 : 108),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                LineupTheme.of(context).panelRadius,
              ),
              child: StudioProgramArtwork(
                controller: widget.controller,
                path: artwork,
                width: widget.compact ? 96 : 144,
                height: widget.compact ? 72 : 108,
              ),
            ),
          ),
          SizedBox(width: 12),
          Expanded(child: details),
        ],
      ),
    );
  }

  Uri? _artworkPath(ChannelItem item) =>
      item.backdrop ??
      item.poster ??
      switch (item.showThumb) {
        final path? when path.isNotEmpty => Uri.tryParse(path),
        _ => null,
      };

  String _errorMessage(Object error) => switch (error) {
    _
        when widget.verification.result.validity ==
            ChannelAirCheckValidity.retainedOffAir =>
      'No retained hand-picked programs are currently available. They remain saved and explicitly off air.',
    AirCheckSourceIssue(:final message) => message,
    ScheduleBuildException(reason: ScheduleFailureReason.unsupportedSource) => 'This source uses an unsupported filter. Replace it with supported programming.',
    ScheduleBuildException(reason: ScheduleFailureReason.noContent) =>
      'This source has no playable programs. Choose available programming.',
    _ => 'Couldn’t verify this schedule preview. Retry before saving.',
  };
  Widget _errorView(Object error) {
    if (widget.sourceIssueExplained &&
        !_retryableError &&
        widget.closeSchedule == null) {
      return const SizedBox.shrink();
    }
    return Semantics(liveRegion: true, child: Text(_errorMessage(error)));
  }

  bool get _retryableError =>
      _error != null &&
      _error is! AirCheckSourceIssue &&
      !(_error is ScheduleBuildException &&
          ((_error as ScheduleBuildException).reason ==
                  ScheduleFailureReason.noContent ||
              (_error as ScheduleBuildException).reason ==
                  ScheduleFailureReason.unsupportedSource));

  static const _comparisonMessage =
      'Couldn’t compare this schedule preview with the saved schedule. Retry before saving.';

  Widget _comparisonErrorView() =>
      Semantics(liveRegion: true, child: const Text(_comparisonMessage));

  Widget _warning() => Text(
    'Saving these programming changes may change what is on now',
    key: const Key('air-check-on-now-warning'),
    style: TextStyle(color: LineupTheme.of(context).secondaryText),
  );

  /// One entry, or the schedule's facts.
  List<String> get _summary {
    if (widget.sourceIssue case final issue?) return [issue];
    if (widget.verification.result.validity ==
        ChannelAirCheckValidity.retainedOffAir) {
      return ['Off air'];
    }
    if (_error case final error?) return [_errorMessage(error)];
    if (_comparisonFailed) return [_comparisonMessage];
    if (_stale) return ['Updating…'];
    final preview = _preview;
    return preview == null ? ['Calculating schedule…'] : _factList(preview);
  }

  Widget _summaryRow(VoidCallback open) {
    final roles = LineupTheme.of(context);
    final summary = _summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          excludeSemantics: true,
          onTap: open,
          label: 'Schedule preview, ${summary.join(' · ')}',
          child: HandheldGutterBleed(
            child: LineupNavigationRow(
              key: const Key('studio-schedule-row'),
              selected: false,
              focusNode: widget.rowFocus,
              onPressed: open,
              contentInset: handheldGutter,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        HandheldWordText(
                          'Schedule preview',
                          style: TextStyle(
                            color: roles.primaryText,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        _summaryText(
                          summary,
                          TextStyle(color: roles.secondaryText, fontSize: 15),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
        ),
        if (widget.canSave && widget.verification.changesOnNow) _warning(),
      ],
    );
  }

  /// The facts on one line, or wrapped between them where they don't fit. Only
  /// a fact wider than the line wraps between its words. A message stays cut.
  Widget _summaryText(List<String> summary, TextStyle style) => LayoutBuilder(
    builder: (context, constraints) {
      bool fits(String text) =>
          TextMeasure.size(
            text: text,
            style: resolvedTextStyle(context, style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
          ).width <=
          constraints.maxWidth;
      final line = summary.join(' · ');
      if (summary.length == 1 || fits(line)) {
        return Text(
          line,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      }
      return HandheldWordText(
        [
          for (final fact in summary)
            (fits(fact) ? fact.replaceAll(' ', '\u00a0') : fact)
            // A line can otherwise end after the hyphen.
            .replaceAll('-', '-\u2060'),
        ].join(' · '),
        style: style,
      );
    },
  );

  int _unavailableCount(
    ContentSource source,
    Map<String, Object?> playableById,
  ) => switch (source) {
    ManualSource(:final items) =>
      items.where((item) => !playableById.containsKey(item.id)).length,
    MixedSource(:final sources) => sources.fold(
      0,
      (count, source) => count + _unavailableCount(source, playableById),
    ),
    LibrarySource() || PlaylistSource() => 0,
  };
}

class StudioProgramArtwork extends StatefulWidget {
  const StudioProgramArtwork({
    required this.controller,
    this.path,
    this.width = 44,
    this.height = 64,
    super.key,
  });

  final LineupController controller;
  final Uri? path;
  final double width;
  final double height;

  @override
  State<StudioProgramArtwork> createState() => _StudioProgramArtworkState();
}

class _StudioProgramArtworkState extends State<StudioProgramArtwork> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(StudioProgramArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.path != widget.path ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height) {
      _future = _load();
    }
  }

  Future<Uint8List?> _load() {
    final path = widget.path;
    return path == null
        ? Future.value(null)
        : widget.controller.programArtworkForPath(
            path,
            width: (widget.width * 3).ceil(),
            height: (widget.height * 3).ceil(),
          );
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.height,
    child: FutureBuilder<Uint8List?>(
      key: ObjectKey(_future),
      future: _future,
      builder: (context, snapshot) {
        final placeholder = ColoredBox(
          color: LineupTheme.of(context).elevatedSurface,
        );
        final bytes = snapshot.data;
        return bytes == null
            ? placeholder
            : Image.memory(
                bytes,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder,
              );
      },
    ),
  );
}

String _temporal(GuideProgram program, DateTime now) => program.isCurrentAt(now)
    ? 'current'
    : !program.scheduled.end.isAfter(now)
    ? 'past'
    : 'future';

String _weekday(int weekday) =>
    const ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'][weekday - 1];

String _rhythm(PlaybackMode mode, int? blockSize) => switch (mode) {
  PlaybackMode.sequential => 'In order',
  PlaybackMode.shuffle => 'Shuffle',
  PlaybackMode.block => 'Mini-marathons of ${blockSize ?? 3}',
};
