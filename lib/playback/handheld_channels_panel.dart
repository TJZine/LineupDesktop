part of 'player_view.dart';

class _HandheldChannelsPanel extends StatefulWidget {
  const _HandheldChannelsPanel({
    required this.navigation,
    required this.controller,
    required this.openGuide,
  });

  final int navigation;
  final PlayerCoordinator controller;
  final VoidCallback openGuide;

  @override
  State<_HandheldChannelsPanel> createState() => _HandheldChannelsPanelState();
}

class _HandheldChannelsPanelState extends State<_HandheldChannelsPanel> {
  ScrollController? _scroll;
  (int, int)? _selection;
  ({double extent, double viewport})? _geometry;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final insets = LineupCanvas.contentInsets(context);
    final color = _overlayColor(context, controller);
    final target = LineupCanvas.minimumTouchExtentOf(context);
    final width = math.min(
      400.0,
      MediaQuery.sizeOf(context).width - insets.horizontal,
    );
    final feather = math.min(
      55.0,
      MediaQuery.sizeOf(context).width - width - insets.right,
    );
    final panelWidth = width + insets.right + feather;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        key: const Key('handheld-channels-panel'),
        width: panelWidth,
        padding: EdgeInsets.fromLTRB(
          feather,
          insets.top,
          insets.right,
          insets.bottom,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [color.withValues(alpha: 0), color, color],
            stops: [0, feather / panelWidth, 1],
          ),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          // Only the picture outside the panel dismisses it.
          onTap: () {},
          child: Column(
            children: [
              Shortcuts(
                shortcuts: const <ShortcutActivator, Intent>{
                  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.numpadEnter):
                      ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
                },
                child: SizedBox(
                  height: 60,
                  child: Row(
                    children: [
                      const SizedBox(width: 12),
                      Expanded(
                        child: HandheldWordText(
                          'Channels',
                          maxLines: 1,
                          style: LineupTypography.title(24, 90).copyWith(
                            color: LineupTheme.of(context).primaryText,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: Size.square(target),
                        ),
                        onPressed: widget.openGuide,
                        child: const Text('Full Guide'),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        style: IconButton.styleFrom(
                          minimumSize: Size.square(target),
                        ),
                        onPressed: controller.closeOverlay,
                        icon: const Icon(Icons.close, size: 22),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(child: LayoutBuilder(builder: _list)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(BuildContext context, BoxConstraints constraints) {
    final controller = widget.controller;
    final channels = controller.lineup.channels;
    final index = controller.miniGuideChannelIndex;
    final extent = _HandheldPlayerChannelRow.extent(context, panel: true);
    final maxOffset = math.max(
      0.0,
      channels.length * extent - constraints.maxHeight,
    );
    final scroll = _scroll ??= ScrollController(
      initialScrollOffset: ((index - 1) * extent).clamp(0.0, maxOffset),
      keepScrollOffset: false,
    );
    // The keyboard cursor wraps. A swipe can browse freely without changing
    // that cursor or being pulled back by schedule and clock updates.
    final selection = (index, widget.navigation);
    final previous = _geometry;
    final geometry = (extent: extent, viewport: constraints.maxHeight);
    final moved = _selection != selection;
    final keepVisible =
        previous != null &&
        previous != geometry &&
        scroll.hasClients &&
        (index + 1) * previous.extent > scroll.offset &&
        index * previous.extent < scroll.offset + previous.viewport;
    if (_selection != null && (moved || keepVisible) && index >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !scroll.hasClients ||
            _selection != selection ||
            _geometry != geometry) {
          return;
        }
        final position = scroll.position;
        // jumpTo cancels an active drag or fling. Only explicit cursor
        // movement should take over from a viewer scrolling the list.
        if (!moved && position.isScrollingNotifier.value) return;
        final top = index * extent;
        final bottom = top + extent;
        if (top < position.pixels) {
          scroll.jumpTo(top);
        } else if (bottom > position.pixels + position.viewportDimension) {
          scroll.jumpTo(bottom - position.viewportDimension);
        }
      });
    }
    _selection = selection;
    _geometry = geometry;
    return CustomScrollView(
      key: const Key('handheld-channels-list'),
      controller: scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      slivers: [
        _playerChannelRows(
          controller: controller,
          channels: channels,
          extent: extent,
          panel: true,
          selectedId: controller.miniGuideChannelId,
        ),
      ],
    );
  }
}
