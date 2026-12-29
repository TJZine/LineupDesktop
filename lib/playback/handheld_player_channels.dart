part of 'player_view.dart';

/// A Player visit can start in either composition. Remember only the entry
/// point, never a snapshot of the lineup.
class _PortraitSession {
  _PortraitSession(Channel? entry) : id = entry?.id, number = entry?.number;

  final String? id;
  final int? number;
  double offset = 0;
  double stackedOffset = 0;
  final leftScroll = PageStorageBucket();
  _PortraitListLayout? layout;
  final channels = GlobalKey<_PortraitChannelListState>();

  // One list per lineup, so the layout can tell a changed lineup by identity.
  List<Channel>? _source;
  List<Channel> _ordered = const [];

  List<Channel> order(List<Channel> source) {
    if (!identical(source, _source)) {
      _source = source;
      _ordered = _order(source);
    }
    return _ordered;
  }

  List<Channel> _order(List<Channel> source) {
    final anchor = number;
    if (anchor == null) return source;
    var start = source.indexWhere((channel) => channel.id == id);
    if (start < 0) {
      start = source.indexWhere((channel) => channel.number > anchor);
    }
    if (start <= 0) return source;
    return [...source.skip(start), ...source.take(start)];
  }
}

typedef _PortraitListMetrics = ({
  double row,
  double trailing,
  bool split,
  List<Channel> channels,
});
typedef _PortraitListLayout = ({double leading, _PortraitListMetrics metrics});

class _PortraitChannelList extends StatefulWidget {
  _PortraitChannelList({
    required this.session,
    required this.fallbackFocus,
    required this.controller,
    required this.details,
    required this.split,
  }) : super(key: session.channels);

  final _PortraitSession session;
  final FocusNode fallbackFocus;
  final PlayerCoordinator controller;
  final Widget details;
  final bool split;

  @override
  State<_PortraitChannelList> createState() => _PortraitChannelListState();
}

class _PortraitChannelListState extends State<_PortraitChannelList> {
  late final _scroll = ScrollController(
    keepScrollOffset: false,
    initialScrollOffset: widget.session.offset,
    onDetach: (position) => widget.session.offset = position.pixels,
  );

  final _focus = FocusNode(
    debugLabel: 'Portrait player content',
    canRequestFocus: false,
    skipTraversal: true,
  );
  (Size, bool, double)? _shape;

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Where [node] sits in the viewport that scrolls it, or null out of sight.
  static Rect? _visibleRect(FocusNode node) {
    final context = node.context;
    if (context == null || !context.mounted) return null;
    final box = context.findRenderObject();
    final view = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox || view is! RenderBox) return null;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(view),
      Offset.zero & box.size,
    );
    // A row kept alive outside the list has an empty transform.
    if (rect.isEmpty || !(Offset.zero & view.size).contains(rect.center)) {
      return null;
    }
    return rect;
  }

  /// [node] when the person can see it, otherwise a visible row. The scroll
  /// position belongs to the channels, so focus moves and the list does not.
  FocusNode focusFor(FocusNode node) {
    if (_visibleRect(node) != null) return node;
    final view = context.size!.height;
    FocusNode? row;
    var best = double.infinity;
    for (final candidate in _focus.descendants) {
      if (!candidate.canRequestFocus ||
          candidate.context
                  ?.findAncestorWidgetOfExactType<
                    _HandheldPlayerChannelRow
                  >() ==
              null) {
        continue;
      }
      final rect = _visibleRect(candidate);
      if (rect == null) continue;
      // Prefer the first row that is not cut off.
      final whole = rect.top >= 0 && rect.bottom <= view;
      final order = rect.top + (whole ? 0 : view * 2);
      if (order < best) {
        best = order;
        row = candidate;
      }
    }
    return row ?? widget.fallbackFocus;
  }

  void _keepFocusVisible() {
    if (!mounted || !_focus.hasFocus) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return;
    final target = focusFor(primary);
    if (target != primary) target.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final insets = LineupCanvas.contentInsets(context);
    final controller = widget.controller;
    final rowExtent = _HandheldPlayerChannelRow.extent(context, panel: false);
    final split = widget.split;
    final left = split ? 0.0 : insets.left;
    final trailing = 24 + insets.bottom;
    final ordered = widget.session.order(controller.lineup.channels);
    final shape = (LineupCanvas.windowSizeOf(context), split, rowExtent);
    if (_shape != null && _shape != shape) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _keepFocusVisible());
    }
    _shape = shape;
    final channels = CustomScrollView(
      key: const PageStorageKey('handheld-player-content'),
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      slivers: [
        _PlayerDetailsSliver(
          session: widget.session,
          metrics: (
            row: rowExtent,
            trailing: trailing,
            split: split,
            channels: ordered,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(left, 18, insets.right, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!split) widget.details,
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'CHANNELS',
                    style: LineupTypography.small.copyWith(
                      color: LineupTheme.of(context).mutedText,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(left, 0, insets.right, trailing),
          sliver: _playerChannelRows(
            controller: controller,
            channels: ordered,
            extent: rowExtent,
            panel: false,
          ),
        ),
      ],
    );
    // Keep the channel viewport mounted while details change scroll owners.
    final columns = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (split)
          Expanded(
            flex: 45,
            child: PageStorage(
              bucket: widget.session.leftScroll,
              child: SingleChildScrollView(
                primary: false,
                key: const PageStorageKey('handheld-player-details'),
                padding: EdgeInsets.fromLTRB(insets.left, 18, 0, trailing),
                child: widget.details,
              ),
            ),
          ),
        Expanded(
          key: const Key('portrait-channels'),
          flex: 55,
          child: channels,
        ),
      ],
    );
    return Focus(focusNode: _focus, includeSemantics: false, child: columns);
  }
}

class _PlayerDetailsSliver extends SingleChildRenderObjectWidget {
  const _PlayerDetailsSliver({
    required this.session,
    required this.metrics,
    required super.child,
  });

  final _PortraitSession session;
  final _PortraitListMetrics metrics;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPlayerDetails(session, metrics);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPlayerDetails renderObject,
  ) {
    renderObject.metrics = metrics;
  }
}

class _RenderPlayerDetails extends RenderSliverToBoxAdapter {
  _RenderPlayerDetails(this.session, this._metrics);

  final _PortraitSession session;
  _PortraitListMetrics _metrics;
  set metrics(_PortraitListMetrics value) {
    if (_metrics == value) return;
    _metrics = value;
    markNeedsLayout();
  }

  /// The row that takes the place of [index] once the lineup has changed: the
  /// same channel, or the nearest one after it that is still there.
  static int _successor(List<Channel> before, int index, List<Channel> after) {
    if (identical(before, after)) return index;
    final positions = {
      for (final (index, channel) in after.indexed) channel.id: index,
    };
    for (final channel in before.skip(index)) {
      if (positions[channel.id] case final position?) return position;
    }
    for (final channel in before.take(index).toList().reversed) {
      if (positions[channel.id] case final position?) return position;
    }
    return 0;
  }

  @override
  void performLayout() {
    super.performLayout();
    final previous = session.layout;
    final leading = geometry!.scrollExtent;
    final after = _metrics;
    final layout = (leading: leading, metrics: after);
    session.layout = layout;
    if (previous == null || previous == layout) return;
    final before = previous.metrics;
    final offset = constraints.scrollOffset;
    final double target;
    if (offset < previous.leading) {
      if (before.split == after.split) return;
      // A partially visible details block belongs to the stacked viewport.
      // The right column starts at its heading until a row takes precedence.
      if (after.split) session.stackedOffset = offset;
      target = after.split ? 0 : math.min(session.stackedOffset, leading);
    } else {
      if (before.channels.isEmpty) return;
      final intoList = offset - previous.leading;
      final first = math.min(
        (intoList / before.row).floor(),
        before.channels.length - 1,
      );
      final clipped = intoList - first * before.row;
      final nextClip = clipped < after.row ? clipped : after.row - 1;
      target =
          leading +
          _successor(before.channels, first, after.channels) * after.row +
          nextClip;
    }
    // The viewport accepts a corrected offset as it is, so it has to be in
    // range already. Otherwise the first frame shows the end overscrolled.
    final end =
        leading +
        after.channels.length * after.row +
        after.trailing -
        constraints.viewportMainAxisExtent;
    final correction = target.clamp(0, math.max(0, end)) - offset;
    if (correction != 0) {
      geometry = SliverGeometry(scrollOffsetCorrection: correction.toDouble());
    }
  }
}

Key _rowKey(Channel channel) => ValueKey('handheld-channel-${channel.id}');

Widget _playerChannelRows({
  required PlayerCoordinator controller,
  required List<Channel> channels,
  required double extent,
  required bool panel,
  String? selectedId,
}) {
  final source = controller.lineup.channels;
  final rows = SliverFixedExtentList.builder(
    itemExtent: extent,
    itemCount: channels.length,
    // Keeps a row, and the focus in it, when the lineup changes around it.
    findChildIndexCallback: (key) {
      final index = channels.indexWhere((channel) => _rowKey(channel) == key);
      return index < 0 ? null : index;
    },
    itemBuilder: (_, index) {
      final channel = channels[index];
      return _HandheldPlayerChannelRow(
        key: _rowKey(channel),
        channel: channel,
        controller: controller,
        panel: panel,
        selected: channel.id == selectedId,
      );
    },
  );
  // A focused row can stay alive far outside the viewport. Bound schedule
  // requests by the sliver's paint interval, independent of retained children.
  return SliverLayoutBuilder(
    builder: (context, constraints) {
      final offset = constraints.scrollOffset;
      final paint = constraints.remainingPaintExtent;
      final first = (offset / extent).floor();
      final end = math.min(channels.length, ((offset + paint) / extent).ceil());
      if (paint > 0 && first < end) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted ||
              !identical(source, controller.lineup.channels) ||
              (panel && controller.overlay != PlayerOverlay.miniGuide)) {
            return;
          }
          controller.guide.requestChannels(channels.getRange(first, end));
        });
      }
      return rows;
    },
  );
}

bool _canActivatePlayerChannel(
  PlayerCoordinator controller,
  Channel channel, {
  required bool panel,
}) {
  if (!controller.canTuneHandheld) return false;
  if (channel.id != controller.currentChannel?.id) return true;
  if (controller.tuning) return false;
  return switch (controller.handheldPlaybackAction) {
    HandheldPlaybackAction.pause => panel,
    HandheldPlaybackAction.resume ||
    HandheldPlaybackAction.play ||
    HandheldPlaybackAction.retry => true,
    null => false,
  };
}

void _activatePlayerChannel(
  PlayerCoordinator controller,
  Channel channel, {
  required bool panel,
}) {
  if (!_canActivatePlayerChannel(controller, channel, panel: panel)) return;
  if (panel) controller.closeOverlay();
  if (channel.id != controller.currentChannel?.id) {
    unawaited(controller.tune(channel.id));
  } else if (controller.handheldPlaybackAction !=
      HandheldPlaybackAction.pause) {
    unawaited(controller.activateHandheldPlayback());
  }
}

class _HandheldPlayerChannelRow extends StatelessWidget {
  const _HandheldPlayerChannelRow({
    required this.controller,
    required this.channel,
    required this.panel,
    required this.selected,
    required super.key,
  });

  final PlayerCoordinator controller;
  final Channel channel;
  final bool panel;
  final bool selected;

  static const _titleSize = 17.0;
  static const _factsSize = 15.0;
  static const _lineHeight = 1.3;

  static double extent(BuildContext context, {required bool panel}) {
    final scale = MediaQuery.textScalerOf(context);
    final lines = scale.scale(_titleSize) + scale.scale(_factsSize);
    return math.max(panel ? 76 : 84, (lines * _lineHeight).ceilToDouble() + 22);
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final now = controller.guide.now;
    final program = controller.guide.currentProgram(channel.id, now);
    final item = program?.scheduled.item;
    final watching =
        program != null && controller.watchingProgram?.id == program.id;
    final tuned = controller.currentChannel?.id == channel.id;
    final time = program == null
        ? null
        : remainingLabel(program.scheduled.end.difference(now));
    final enabled = _canActivatePlayerChannel(
      controller,
      channel,
      panel: panel,
    );
    void activate() =>
        _activatePlayerChannel(controller, channel, panel: panel);
    final numberWidth = panel ? 60.0 : 76.0;
    final posterSize = panel ? const Size(36, 54) : const Size(40, 60);

    return Padding(
      padding: panel
          ? const EdgeInsets.symmetric(horizontal: 8, vertical: 3)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Semantics(
        button: true,
        enabled: enabled,
        selected: selected || (!panel && tuned),
        excludeSemantics: true,
        onTap: enabled ? activate : null,
        label: [
          '${channel.number}, ${channel.name}',
          if (item != null) programSemanticTitle(item),
          if (watching) 'Watching',
          ?time,
        ].join(', '),
        child: Material(
          color: tuned
              ? roles.selectedSurface
              : panel
              ? Colors.transparent
              : roles.elevatedSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: selected && !tuned
                ? BorderSide(color: roles.focusBorder, width: 2)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            canRequestFocus: !panel,
            onTap: enabled ? activate : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  children: [
                    Container(
                      width: numberWidth,
                      height: double.infinity,
                      color: panel
                          ? null
                          : tuned
                          ? roles.tunedSurface
                          : roles.primarySurface,
                      alignment: Alignment.center,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${channel.number}',
                          style: LineupTypography.title(
                            panel ? 24 : 26,
                            90,
                          ).copyWith(color: roles.primaryText),
                        ),
                      ),
                    ),
                    if (!panel) const SizedBox(width: 10),
                    SizedBox.fromSize(
                      size: posterSize,
                      child: program == null
                          ? null
                          : HandheldProgramPoster(
                              controller: controller.guide,
                              program: program,
                            ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item == null ? channel.name : programTitle(item),
                              style: LineupTypography.control.copyWith(
                                fontSize: _titleSize,
                                height: _lineHeight,
                                color: roles.primaryText,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (time != null)
                              _facts(context, roles, time, watching),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (program != null)
                  Positioned(
                    left: panel
                        ? numberWidth
                        : numberWidth + 10 + posterSize.width,
                    right: panel ? 8 : 0,
                    bottom: 0,
                    child: SizedBox(
                      height: 3,
                      child: FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: guideElapsedFraction(program, now),
                        child: ColoredBox(color: roles.progressFill),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Paint the ellipsis and the time as one run. A flexible ellipsized Text
  // can leave unused width between its last glyph and the suffix.
  String? _nameThatFits(double available, double Function(String) width) {
    if (width(channel.name) <= available) return channel.name;
    if (available < width('M…')) return null;

    final characters = channel.name.characters;
    var low = 0;
    var high = characters.length;
    String? best;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      final candidate = '${characters.take(mid).toString().trimRight()}…';
      if (width(candidate) <= available) {
        low = mid;
        best = candidate;
      } else {
        high = mid - 1;
      }
    }
    return best;
  }

  Widget _facts(
    BuildContext context,
    LineupThemeRoles roles,
    String time,
    bool watching,
  ) {
    final style = LineupTypography.body.copyWith(
      fontSize: _factsSize,
      height: _lineHeight,
      color: roles.secondaryText,
    );
    final live = style.copyWith(color: roles.liveAccent);
    return LayoutBuilder(
      builder: (context, bounds) {
        double width(String text) => guideLabelWidth(context, style, text);
        final prefix = watching ? '● Watching · ' : '';
        final suffix = ' · $time';
        final free = bounds.maxWidth - width('$prefix$suffix') - 2;
        final name = _nameThatFits(free, width);
        if (name != null) {
          return Text.rich(
            TextSpan(
              children: [
                if (watching) TextSpan(text: prefix, style: live),
                TextSpan(text: '$name$suffix'),
              ],
            ),
            style: style,
            maxLines: 1,
            softWrap: false,
          );
        }
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                if (watching) TextSpan(text: '● ', style: live),
                TextSpan(text: time),
              ],
            ),
            style: style,
            softWrap: false,
          ),
        );
      },
    );
  }
}
