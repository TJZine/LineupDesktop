part of 'player_view.dart';

/// A Player visit can start in either composition. Remember only the entry
/// point, never a snapshot of the lineup.
class _PortraitSession {
  _PortraitSession(Channel? entry) : id = entry?.id, number = entry?.number;

  final String? id;
  final int? number;
  double offset = 0;
  double? detailsHeight;

  List<Channel> order(List<Channel> source) {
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

class _PortraitChannelList extends StatefulWidget {
  const _PortraitChannelList({
    required this.session,
    required this.controller,
    required this.details,
  });

  final _PortraitSession session;
  final PlayerCoordinator controller;
  final Widget details;

  @override
  State<_PortraitChannelList> createState() => _PortraitChannelListState();
}

class _PortraitChannelListState extends State<_PortraitChannelList> {
  late final _scroll = ScrollController(
    keepScrollOffset: false,
    initialScrollOffset: widget.session.offset,
    onDetach: (position) => widget.session.offset = position.pixels,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final insets = LineupCanvas.contentInsets(context);
    final controller = widget.controller;
    return CustomScrollView(
      key: const PageStorageKey('handheld-player-content'),
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      slivers: [
        _PlayerDetailsSliver(
          session: widget.session,
          child: Padding(
            padding: EdgeInsets.fromLTRB(insets.left, 18, insets.right, 0),
            child: widget.details,
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            insets.left,
            0,
            insets.right,
            24 + insets.bottom,
          ),
          sliver: _playerChannelRows(
            controller: controller,
            channels: widget.session.order(controller.lineup.channels),
            extent: _HandheldPlayerChannelRow.extent(context, panel: false),
            panel: false,
          ),
        ),
      ],
    );
  }
}

class _PlayerDetailsSliver extends SingleChildRenderObjectWidget {
  const _PlayerDetailsSliver({required this.session, required super.child});

  final _PortraitSession session;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPlayerDetails(session);
}

class _RenderPlayerDetails extends RenderSliverToBoxAdapter {
  _RenderPlayerDetails(this.session);

  final _PortraitSession session;

  @override
  void performLayout() {
    super.performLayout();
    final before = session.detailsHeight;
    final after = geometry!.scrollExtent;
    session.detailsHeight = after;
    // Keep the viewport anchored to the list as soon as the details have
    // scrolled away. Correct during layout so no displaced frame is painted.
    if (before != null &&
        before != after &&
        constraints.scrollOffset >= before) {
      geometry = SliverGeometry(scrollOffsetCorrection: after - before);
    }
  }
}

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
    itemBuilder: (_, index) {
      final channel = channels[index];
      return _HandheldPlayerChannelRow(
        key: ValueKey('handheld-channel-${channel.id}'),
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
