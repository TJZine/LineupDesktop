part of 'guide_view.dart';

class _HandheldGuideTimeline extends StatelessWidget {
  const _HandheldGuideTimeline({
    required this.controller,
    required this.clock,
    required this.timelineStart,
    required this.viewportKey,
    required this.horizontal,
    required this.onTimelineStartChanged,
    required this.railWidth,
    required this.phone,
    required this.rowHeight,
    required this.rulerHeight,
    required this.scroll,
    required this.watchingChannelId,
    required this.watchingProgram,
    required this.allFailed,
    required this.retryFocus,
    required this.clearSearchFocus,
    required this.searchQuery,
    required this.onClearSearch,
    required this.onTune,
    required this.onProgramTap,
    required this.onProgramDetails,
  });

  final GuideController controller;
  final ValueNotifier<DateTime> clock;
  final DateTime? timelineStart;
  final GlobalKey<_GuideTimeViewportState> viewportKey;
  final ScrollController horizontal;
  final ValueChanged<DateTime?> onTimelineStartChanged;
  final double railWidth;
  final bool phone;
  final double rowHeight;
  final double rulerHeight;
  final ScrollController scroll;
  final String? watchingChannelId;
  final GuideProgram? watchingProgram;
  final bool allFailed;
  final FocusNode retryFocus;
  final FocusNode clearSearchFocus;
  final String searchQuery;
  final VoidCallback? onClearSearch;
  final Future<void> Function(String) onTune;
  final void Function(Channel, GuideProgram) onProgramTap;
  final void Function(Channel, GuideProgram) onProgramDetails;

  static const _tileGap = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final visibleRulerHeight = math.min(rulerHeight, box.maxHeight);
      final timelineLeft = railWidth + _tileGap;
      final width = math.max(0.0, box.maxWidth - timelineLeft);
      final perMinute = phone ? width * .55 / 30 : width / 75;
      final column = math.min(width, phone ? width * .62 : 260.0);
      final channels = controller.channels;
      if (width <= 0) return const SizedBox.shrink();
      return ValueListenableBuilder<DateTime>(
        valueListenable: clock,
        builder: (context, now, _) => _GuideTimeViewport(
          key: viewportKey,
          now: now,
          savedTime: timelineStart,
          onChanged: onTimelineStartChanged,
          horizontal: horizontal,
          width: width,
          column: column,
          perMinute: perMinute,
          builder: (geometry) => Stack(
            children: [
              Column(
                children: [
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: _HandheldGuideRuler(
                      geometry: geometry,
                      timelineLeft: timelineLeft,
                      height: visibleRulerHeight,
                    ),
                  ),
                  Expanded(
                    child: channels.isEmpty
                        ? _HandheldGuideNoMatches(
                            controller: controller,
                            searchQuery: searchQuery,
                            onClearSearch: onClearSearch,
                            focusNode: clearSearchFocus,
                          )
                        : MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.3,
                            child: ExcludeSemantics(
                              excluding: allFailed,
                              child: ExcludeFocus(
                                excluding: allFailed,
                                child: LayoutBuilder(
                                  builder: (context, viewport) =>
                                      ListView.builder(
                                        key: const Key('guide-schedule-list'),
                                        controller: scroll,
                                        // Rows stop whole. This lets the last one, too.
                                        padding: EdgeInsets.only(
                                          bottom: GuideLayoutPolicy.endSpace(
                                            viewport.maxHeight,
                                            rowHeight,
                                          ),
                                        ),
                                        itemCount: channels.length,
                                        findChildIndexCallback: (key) =>
                                            key is ValueKey<String>
                                            ? controller.visibleChannelIndex(
                                                key.value,
                                              )
                                            : null,
                                        itemExtent: rowHeight,
                                        physics: _GuideRowScrollPhysics(
                                          rowHeight: rowHeight,
                                        ),
                                        itemBuilder: (context, index) {
                                          final channel = channels[index];
                                          return _HandheldGuideRow(
                                            key: ValueKey(channel.id),
                                            controller: controller,
                                            channel: channel,
                                            railWidth: railWidth,
                                            tileGap: _tileGap,
                                            geometry: geometry,
                                            now: now,
                                            tuned:
                                                channel.id == watchingChannelId,
                                            quiet: allFailed,
                                            watchingProgram: watchingProgram,
                                            onTune: () =>
                                                unawaited(onTune(channel.id)),
                                            onProgramTap: (program) =>
                                                onProgramTap(channel, program),
                                            onProgramDetails: (program) =>
                                                onProgramDetails(
                                                  channel,
                                                  program,
                                                ),
                                          );
                                        },
                                      ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
              if (channels.isNotEmpty && !allFailed)
                _HandheldNowLine(
                  geometry: geometry,
                  timelineLeft: timelineLeft,
                  rulerHeight: visibleRulerHeight,
                ),
              if (allFailed)
                Positioned.fill(
                  top: visibleRulerHeight,
                  child: ColoredBox(
                    color: LineupTheme.of(context).deepBackground,
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "Schedules couldn’t load",
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            LineupTouchTarget(
                              onPressed: controller.retryFailedRows,
                              child: OutlinedButton(
                                focusNode: retryFocus,
                                onPressed: controller.retryFailedRows,
                                child: const Text('Retry'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Pixel zero is a fixed instant for the life of this viewport. Rolling the
/// bounds instead of jumping the position keeps an active drag or ballistic
/// simulation in the same coordinate system. Only absolute times are saved.
class _GuideTimeViewport extends StatefulWidget {
  const _GuideTimeViewport({
    super.key,
    required this.now,
    required this.savedTime,
    required this.onChanged,
    required this.horizontal,
    required this.width,
    required this.column,
    required this.perMinute,
    required this.builder,
  });

  final DateTime now;
  final DateTime? savedTime;
  final ValueChanged<DateTime?> onChanged;
  final ScrollController horizontal;
  final double width;
  final double column;
  final double perMinute;
  final Widget Function(_HandheldTimelineGeometry) builder;

  @override
  State<_GuideTimeViewport> createState() => _GuideTimeViewportState();
}

class _GuideTimeViewportState extends State<_GuideTimeViewport> {
  late final DateTime _origin = widget.now;
  _HandheldTimelineGeometry? _geometry;

  @override
  void dispose() {
    _geometry?.offset.removeListener(_remember);
    super.dispose();
  }

  void _remember() {
    final geometry = _geometry!;
    widget.onChanged(geometry.atRest ? null : geometry.anchor);
  }

  @override
  Widget build(BuildContext context) => Scrollable(
    key: const Key('handheld-guide-scroll'),
    controller: widget.horizontal,
    axisDirection: AxisDirection.right,
    physics: const ClampingScrollPhysics(),
    viewportBuilder: (context, offset) => LayoutBuilder(
      builder: (context, box) {
        final previous = _geometry;
        final geometry = _HandheldTimelineGeometry(
          offset: offset,
          origin: _origin,
          now: widget.now,
          perMinute: widget.perMinute,
          column: widget.column,
          width: widget.width,
        );
        final saved = previous == null
            ? widget.savedTime
            : previous.atRest
            ? null
            : previous.anchor;
        final min = geometry.minimum;
        final max =
            min +
            geometry.column +
            _guideMinutes(GuideController.portraitHorizon) *
                geometry.perMinute -
            geometry.width;
        offset.applyViewportDimension(geometry.width);
        final target = saved == null
            ? min
            : geometry.pixelsFor(saved).clamp(min, max);
        if ((offset.pixels - target).abs() >
                _HandheldTimelineGeometry.restTolerance ||
            offset.pixels < min ||
            offset.pixels > max) {
          offset.correctBy(target - offset.pixels);
        }
        if (!offset.applyContentDimensions(min, max)) {
          offset.applyContentDimensions(min, max);
        }
        if (previous?.offset != offset) {
          previous?.offset.removeListener(_remember);
          offset.addListener(_remember);
        }
        _geometry = geometry;
        _remember();
        return widget.builder(geometry);
      },
    ),
  );
}

class _HandheldTimelineGeometry {
  const _HandheldTimelineGeometry({
    required this.offset,
    required this.origin,
    required this.now,
    required this.perMinute,
    required this.column,
    required this.width,
  });
  final ViewportOffset offset;
  final DateTime origin;
  final DateTime now;
  final double perMinute;
  final double column;
  final double width;

  // Clamping a drag to a rolling, fractional minimum can leave rounding error.
  // Resolve that once for the ruler, program positions and saved time.
  static const restTolerance = .00001;

  double pixelsFor(DateTime instant) =>
      _guideMinutes(instant.difference(origin)) * perMinute;
  double get minimum => pixelsFor(now);
  bool get atRest => offset.pixels - minimum <= restTolerance;
  double get _pixels => atRest ? minimum : offset.pixels;
  double get scroll => _pixels - minimum;
  double get nowEdge => column - scroll;

  DateTime _timeAt(double pixels) => origin.add(
    Duration(
      microseconds: (pixels * Duration.microsecondsPerMinute / perMinute)
          .round(),
    ),
  );
  DateTime get anchor => _timeAt(_pixels);
  DateTime get first => nowEdge >= 0 ? now : _timeAt(_pixels - column);
  DateTime get through => _timeAt(_pixels - column + width);
  double x(DateTime instant) =>
      instant.isAfter(now) ? column + pixelsFor(instant) - _pixels : -scroll;
}

double _guideMinutes(Duration value) =>
    value.inMicroseconds / Duration.microsecondsPerMinute;

class _HandheldGuideRuler extends StatelessWidget {
  const _HandheldGuideRuler({
    required this.geometry,
    required this.timelineLeft,
    required this.height,
  });
  final _HandheldTimelineGeometry geometry;
  final double timelineLeft;
  final double height;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: geometry.offset,
    builder: (context, _) {
      final roles = LineupTheme.of(context);
      final style = LineupTypography.small.copyWith(color: roles.mutedText);
      final clock = ScheduleWallTime(geometry.now).timeLabel(context);
      final ticks = <Widget>[];
      var nextLeft = 0.0;
      final first = geometry.first;
      for (
        var tick = GuideController.halfHourAt(first);
        tick.isBefore(geometry.through);
        tick = tick.add(const Duration(minutes: 30))
      ) {
        if (tick.isBefore(first) || !tick.isAfter(geometry.now)) continue;
        final left = geometry.x(tick) + 4;
        if (left < nextLeft) continue;
        final wall = ScheduleWallTime(tick);
        var label = wall.timeLabel(context);
        var right = left + guideLabelWidth(context, style, label);
        // Keep one complete time reference. At the right edge, the clock
        // or a previous tick can already supply the period.
        if (right > geometry.width && (geometry.atRest || ticks.isNotEmpty)) {
          label = wall.markerLabel;
          right = left + guideLabelWidth(context, style, label);
        }
        if (right > geometry.width) continue;
        ticks.add(
          Positioned(
            left: left,
            top: 0,
            bottom: 0,
            child: Center(child: Text(label, style: style)),
          ),
        );
        nextLeft = right + 8;
      }
      if (geometry.atRest) {
        ticks.add(
          Positioned(
            left: 8,
            width: math.max(0, geometry.column - 14),
            top: 0,
            bottom: 0,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Text(
                      'On now',
                      style: style.copyWith(
                        color: roles.liveAccent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      clock,
                      style: style.copyWith(color: roles.secondaryText),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      } else if (ticks.isEmpty) {
        // Align the clock to the wider side of the line. Once the line has
        // left the screen, the left edge is the visible time reference.
        final edge = geometry.nowEdge;
        final before = edge > geometry.width / 2;
        final label = edge < 0
            ? ScheduleWallTime(first).timeLabel(context)
            : clock;
        ticks.add(
          Positioned(
            left: before ? null : math.max(0, edge) + 4,
            right: before ? geometry.width - edge + 4 : null,
            top: 0,
            bottom: 0,
            child: Center(child: Text(label, style: style)),
          ),
        );
      }
      return SizedBox(
        key: const Key('handheld-guide-ruler'),
        height: height,
        child: Row(
          children: [
            SizedBox(
              width: timelineLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(
                  child: HandheldWordText(
                    ScheduleWallTime(first).relativeDay(geometry.now),
                    style: style,
                    maxLines: 1,
                  ),
                ),
              ),
            ),
            Expanded(child: Stack(children: ticks)),
          ],
        ),
      );
    },
  );
}

class _HandheldNowLine extends StatelessWidget {
  const _HandheldNowLine({
    required this.geometry,
    required this.timelineLeft,
    required this.rulerHeight,
  });
  final _HandheldTimelineGeometry geometry;
  final double timelineLeft;
  final double rulerHeight;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: geometry.offset,
    builder: (context, _) {
      final x = geometry.nowEdge;
      if (x < 0 || x >= geometry.width) return const SizedBox.shrink();
      return Positioned(
        left: timelineLeft + x,
        top: 0,
        bottom: geometry.atRest ? 0 : null,
        height: geometry.atRest ? null : rulerHeight,
        child: Semantics(
          label: 'Current time',
          child: IgnorePointer(
            child: ColoredBox(
              color: LineupTheme.of(context).liveAccent,
              child: SizedBox(
                key: const Key('guide-now-line'),
                width: math.min(2, geometry.width - x),
              ),
            ),
          ),
        ),
      );
    },
  );
}

int _firstProgramAfter(List<GuideProgram> programs, DateTime instant) {
  var low = 0;
  var high = programs.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (programs[mid].scheduled.end.isAfter(instant)) {
      high = mid;
    } else {
      low = mid + 1;
    }
  }
  return low;
}

class _HandheldGuideRow extends StatelessWidget {
  const _HandheldGuideRow({
    super.key,
    required this.controller,
    required this.channel,
    required this.railWidth,
    required this.tileGap,
    required this.geometry,
    required this.now,
    required this.tuned,
    required this.watchingProgram,
    required this.quiet,
    required this.onTune,
    required this.onProgramTap,
    required this.onProgramDetails,
  });

  final GuideController controller;
  final Channel channel;
  final double railWidth;
  final double tileGap;
  final _HandheldTimelineGeometry geometry;
  final DateTime now;
  final bool tuned;
  final bool quiet;
  final GuideProgram? watchingProgram;
  final VoidCallback onTune;
  final ValueChanged<GuideProgram> onProgramTap;
  final ValueChanged<GuideProgram> onProgramDetails;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final row = controller.row(channel.id);
    final lineup = controller.lineup;
    final source = lineup.settings.guideShowChannelSources
        ? handheldChannelFacts(
            channel,
            libraries: lineup.libraries,
            playlists: lineup.availablePlaylists,
          ).source
        : null;
    final channelLabel = 'Channel ${channel.number}, ${channel.name}.';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: railWidth,
            child: _HandheldGuideAction(
              channel: channel,
              key: ValueKey('handheld-guide-channel-${channel.id}'),
              label: source == null
                  ? '$channelLabel Watch.'
                  : '$channelLabel $source. Watch.',
              onTap: onTune,
              color: tuned ? roles.tunedSurface : roles.elevatedSurface,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '${channel.number}',
                      style: LineupTypography.title(
                        26,
                        90,
                      ).copyWith(color: roles.primaryText),
                    ),
                    HandheldWordText(
                      channel.name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: LineupTypography.small.copyWith(
                        fontSize: 13.5,
                        height: 1.15,
                        letterSpacing: 0,
                        color: tuned ? roles.primaryText : roles.secondaryText,
                      ),
                    ),
                    if (source != null)
                      HandheldWordText(
                        source,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        style: LineupTypography.small.copyWith(
                          fontSize: 12,
                          height: 1.15,
                          letterSpacing: 0,
                          color: roles.mutedText,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(width: tileGap),
          Expanded(
            child: switch (row.state) {
              _ when quiet => const SizedBox.shrink(),
              GuideLoadState.ready => _lane(),
              _ => _rowStatus(
                context,
                failed: row.state == GuideLoadState.error,
              ),
            },
          ),
        ],
      ),
    );
  }

  // Only positions and clipped ends change during horizontal motion. Reuse
  // the previous frame's visible cards, releasing them as they leave. Any
  // row rebuild (clock, lineup, playback or layout) starts with fresh inputs.
  Widget _lane() {
    var visible = <GuideProgram, _HandheldGuideCard>{};
    return ListenableBuilder(
      listenable: geometry.offset,
      builder: (context, _) {
        final previous = visible;
        visible = {};
        return _programs(context, previous, visible);
      },
    );
  }

  Widget _programs(
    BuildContext context,
    Map<GuideProgram, _HandheldGuideCard> previous,
    Map<GuideProgram, _HandheldGuideCard> visible,
  ) {
    final first = geometry.first;
    final through = geometry.through;
    final programs = controller.portraitPrograms(
      channel.id,
      through,
      from: first,
      now: now,
    );
    if (programs.isEmpty) {
      return _rowStatus(
        context,
        failed: controller.portraitFailedAt(channel.id, first),
        onRetry: () => controller.retryPortrait(channel.id),
      );
    }
    final cards = <Widget>[];
    for (
      var i = _firstProgramAfter(programs, first);
      i < programs.length;
      i++
    ) {
      final program = programs[i];
      final start = geometry.x(program.scheduled.start);
      if (start >= geometry.width) break;
      final end = geometry.x(program.scheduled.end);
      final left = math.max(0.0, start);
      final right = math.min(geometry.width, end);
      if (right <= left) continue;
      // Intersect the painted gaps with the viewport too. The touch
      // interval still extends to the neighboring card.
      final insets = EdgeInsets.only(
        left: (3.0 + math.min(0.0, start)).clamp(0.0, (right - left) / 4),
        right: (3.0 + math.min(0.0, geometry.width - end)).clamp(
          0.0,
          (right - left) / 4,
        ),
      );
      final current = program.isCurrentAt(now);
      final trackWidth = current
          ? math.max(0.0, geometry.nowEdge - insets.left)
          : 0.0;
      final old = previous[program];
      final card =
          old != null && old.insets == insets && old.trackWidth == trackWidth
          ? old
          : _HandheldGuideCard(
              controller: controller,
              channel: channel,
              program: program,
              now: now,
              tuned: tuned,
              watching: current && tuned && watchingProgram?.id == program.id,
              insets: insets,
              column: geometry.column,
              trackWidth: trackWidth,
              onTap: () => onProgramTap(program),
              onDetails: () => onProgramDetails(program),
            );
      visible[program] = card;
      cards.add(
        Positioned(
          key: ValueKey(program.id),
          left: left,
          width: right - left,
          top: 0,
          bottom: 0,
          child: card,
        ),
      );
    }
    if (programs.last.scheduled.end.isBefore(through)) {
      cards.add(
        Positioned(
          left: geometry.x(programs.last.scheduled.end),
          top: 0,
          bottom: 0,
          right: 0,
          child: _rowStatus(
            context,
            failed: controller.portraitFailedAt(
              channel.id,
              programs.last.scheduled.end,
            ),
            onRetry: () => controller.retryPortrait(channel.id),
            partial: true,
          ),
        ),
      );
    }
    return Stack(fit: StackFit.expand, children: cards);
  }

  Widget _rowStatus(
    BuildContext context, {
    required bool failed,
    VoidCallback? onRetry,
    bool partial = false,
  }) {
    final retry = onRetry ?? () => controller.retry(channel.id);
    final extent = LineupCanvas.minimumTouchExtentOf(context);
    final label = failed ? 'Schedule unavailable' : 'Loading schedule…';
    final status = Padding(
      padding: EdgeInsets.symmetric(horizontal: partial ? 8 : 10),
      child: HandheldWordText(
        label,
        maxLines: 3,
        style: LineupTypography.body.copyWith(fontSize: 15, height: 1.15),
      ),
    );
    final button = TextButton(
      style: TextButton.styleFrom(
        minimumSize: Size.square(extent),
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: retry,
      child: const Text('Retry'),
    );
    return ColoredBox(
      color: LineupTheme.of(context).primarySurface,
      child: partial
          ? LayoutBuilder(
              builder: (context, box) {
                if (!failed) return Center(child: status);
                if (box.maxWidth < extent || box.maxHeight < extent) {
                  return Semantics(
                    container: true,
                    label: label,
                    child: const SizedBox.expand(),
                  );
                }
                if (box.maxWidth < 120) {
                  return Semantics(
                    container: true,
                    button: true,
                    label: '$label. Retry',
                    onTap: retry,
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: retry,
                      child: Center(
                        child: Icon(
                          Icons.refresh,
                          size: math.min(24, box.maxWidth),
                        ),
                      ),
                    ),
                  );
                }
                return Row(
                  children: [
                    Expanded(child: status),
                    button,
                  ],
                );
              },
            )
          : Row(
              children: [
                SizedBox(width: geometry.column, child: status),
                if (failed) Expanded(child: Center(child: button)),
              ],
            ),
    );
  }
}

class _HandheldGuideAction extends StatefulWidget {
  const _HandheldGuideAction({
    required this.label,
    required this.onTap,
    required this.child,
    this.channel,
    this.program,
    this.onLongPress,
    this.color,
    super.key,
  });
  final Channel? channel;
  final GuideProgram? program;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;
  final Color? color;

  @override
  State<_HandheldGuideAction> createState() => _HandheldGuideActionState();
}

class _HandheldGuideActionState extends State<_HandheldGuideAction> {
  late final _GuideCellFocus? cell = widget.channel == null
      ? null
      : _GuideCellFocus(this);

  @override
  void dispose() {
    cell?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final focused = cell?.hasPrimaryFocus == true;
    final ring = LineupFocusScope.visible(context, focused);
    return Semantics(
      container: true,
      button: true,
      label: widget.label,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      excludeSemantics: true,
      child: Material(
        type: widget.color == null
            ? MaterialType.transparency
            : MaterialType.canvas,
        color: widget.color,
        borderRadius: widget.color == null ? null : BorderRadius.circular(8),
        child: InkWell(
          focusNode: cell,
          onFocusChange: cell == null
              ? null
              : (_) {
                  if (mounted) setState(() {});
                },
          excludeFromSemantics: true,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: ring
                  ? Border.all(
                      color: roles.focusBorder,
                      width: roles.focusBorderWidth,
                    )
                  : null,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _HandheldGuideCard extends StatelessWidget {
  const _HandheldGuideCard({
    required this.controller,
    required this.channel,
    required this.program,
    required this.now,
    required this.tuned,
    required this.watching,
    required this.insets,
    required this.trackWidth,
    required this.column,
    required this.onTap,
    required this.onDetails,
  });
  final GuideController controller;
  final Channel channel;
  final GuideProgram program;
  final DateTime now;
  final bool tuned;
  final bool watching;
  final EdgeInsets insets;
  final double trackWidth;
  final double column;
  final VoidCallback onTap;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final item = program.scheduled.item;
    final current = program.isCurrentAt(now);
    final start = ScheduleWallTime(program.scheduled.start);
    final time = current
        ? remainingLabel(program.scheduled.end.difference(now))
        : start.timeLabel(context);
    final state = current
        ? "On now, ${watching ? 'Watching, ' : ''}$time. Watch."
        : 'Starts $time. Details.';
    final surface = current
        ? tuned
              ? roles.selectedSurface
              : roles.elevatedSurface
        : roles.primarySurface;
    return _HandheldGuideAction(
      channel: channel,
      program: program,
      label: '${programSemanticTitle(item)}, channel ${channel.number}. $state',
      onTap: onTap,
      onLongPress: onDetails,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth - insets.horizontal;
          final content = current ? math.min(column, width) : width;
          return Padding(
            padding: insets,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ColoredBox(
                color: surface,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (content >= 44)
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: content,
                        child: _content(context, content, current, time),
                      ),
                    if (trackWidth > 0)
                      Positioned(
                        left: 0,
                        width: math.min(trackWidth, width),
                        bottom: 0,
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          value: guideElapsedFraction(program, now),
                          color: roles.progressFill,
                          backgroundColor: roles.primaryText.withValues(
                            alpha: .12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _content(
    BuildContext context,
    double width,
    bool current,
    String time,
  ) {
    final roles = LineupTheme.of(context);
    final item = program.scheduled.item;
    final compact = width < 84;
    final poster =
        current &&
        width >= 150 &&
        MediaQuery.textScalerOf(context).scale(10) <= 12.4 &&
        posterPath(item) != null;
    final style = LineupTypography.body.copyWith(
      height: 1.18,
      fontSize: width < 60 ? 13 : 15,
      color: roles.secondaryText,
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 3 : 8, vertical: 6),
      child: Row(
        children: [
          if (poster) ...[
            AspectRatio(
              aspectRatio: 2 / 3,
              child: HandheldProgramPoster(
                controller: controller,
                program: program,
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final timing = _timing(
                  context,
                  box.maxWidth,
                  style,
                  time,
                  current: current,
                  compact: compact,
                );
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!timing.twoLines && (current || !compact)) ...[
                      HandheldWordText(
                        programTitle(item),
                        maxLines: current && width >= 150 ? 2 : 1,
                        style: LineupTypography.control.copyWith(
                          height: 1.15,
                          fontSize: 17,
                          color: roles.primaryText,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    timing.label,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  ({Widget label, bool twoLines}) _timing(
    BuildContext context,
    double width,
    TextStyle style,
    String time, {
    required bool current,
    required bool compact,
  }) {
    final desired = math.max(
      12.0,
      MediaQuery.textScalerOf(context).scale(style.fontSize!),
    );
    final resolved = resolvedTextStyle(context, style);
    double measure(String text, double size) => TextMeasure.size(
      text: text,
      style: resolved.copyWith(fontSize: size),
      textDirection: Directionality.of(context),
      textScaler: TextScaler.noScaling,
    ).width;

    ({Widget label, bool twoLines}) render(
      String text,
      double size, {
      bool twoLines = false,
    }) => (
      label: Text(
        text,
        style: style.copyWith(fontSize: size),
        textScaler: TextScaler.noScaling,
        maxLines: twoLines ? 2 : 1,
        softWrap: false,
      ),
      twoLines: twoLines,
    );
    // Prefer the original font size. Test the actual twelve-unit face
    // before dropping information or making room for a second line.
    if (watching) {
      final full = '● Watching · $time';
      if (measure(full, desired) <= width) return render(full, desired);
    }
    if (!current) {
      if (!compact) {
        if (measure(time, desired) <= width) return render(time, desired);
        if (measure(time, 12) <= width) return render(time, 12);
      }
      final marker = ScheduleWallTime(program.scheduled.start).markerLabel;
      return render(marker, measure(marker, desired) <= width ? desired : 12);
    }
    final duration = durationLabel(program.scheduled.end.difference(now));
    for (final label in [
      if (watching) '● $time',
      time,
      if (watching) '● $duration',
      duration,
    ]) {
      if (measure(label, desired) <= width) return render(label, desired);
      if (measure(label, 12) <= width) return render(label, 12);
    }
    final split = duration.replaceFirst(' ', '\n');
    final label = watching && measure('● $split', 12) <= width
        ? '● $split'
        : split;
    return render(
      label,
      measure(label, desired) <= width ? desired : 12,
      twoLines: true,
    );
  }
}
