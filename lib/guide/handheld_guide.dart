part of 'guide_view.dart';

class _HandheldGuideHeader extends StatelessWidget {
  const _HandheldGuideHeader({
    required this.onNow,
    required this.onFilter,
    required this.onSearch,
    required this.filterLabel,
    required this.query,
  });

  final VoidCallback onNow;
  final VoidCallback onFilter;
  final VoidCallback onSearch;
  final String? filterLabel;
  final String query;

  @override
  Widget build(BuildContext context) {
    final extent = math.max(54.0, LineupCanvas.minimumTouchExtentOf(context));
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 8, 10),
        child: Row(
          children: [
            Image.asset('assets/branding/lineup-logo-mark.png', height: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Guide',
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: LineupTypography.title(
                  30,
                  92,
                ).copyWith(color: LineupTheme.of(context).primaryText),
              ),
            ),
            LineupTouchTarget(
              onPressed: onNow,
              child: TextButton(
                key: const Key('handheld-guide-now'),
                onPressed: onNow,
                child: const Text('Now'),
              ),
            ),
            _headerIcon(
              extent,
              'Channel filter',
              Icons.tune,
              onFilter,
              filterLabel,
            ),
            _headerIcon(
              extent,
              'Search channels',
              Icons.search,
              onSearch,
              query.isEmpty ? null : query,
            ),
          ],
        ),
      ),
    );
  }

  Widget _headerIcon(
    double extent,
    String label,
    IconData icon,
    VoidCallback onPressed,
    String? value,
  ) => _HandheldGuideIcon(
    extent: extent,
    label: value == null ? label : '$label: $value',
    active: value != null,
    icon: icon,
    onPressed: onPressed,
  );
}

class _HandheldGuideIcon extends StatelessWidget {
  const _HandheldGuideIcon({
    required this.extent,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.active = false,
  });

  final double extent;
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: IconButton(
      constraints: BoxConstraints.tightFor(
        width: active ? 64 : extent,
        height: extent,
      ),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        minimumSize: Size.square(extent),
        visualDensity: VisualDensity.standard,
      ),
      onPressed: onPressed,
      icon: active
          ? Container(
              key: const Key('handheld-guide-active-pill'),
              width: 64,
              height: 32,
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: LineupTheme.of(context).selectedSurface,
                shape: const StadiumBorder(),
              ),
              child: Icon(icon, size: 26, semanticLabel: label),
            )
          : Icon(icon, size: 26, semanticLabel: label),
    ),
  );
}

Future<void> _openHandheldChannelFilter(
  BuildContext context,
  GuideController controller,
) async {
  final result = await showHandheldChoiceSheet<ChannelFilterKey>(
    context,
    title: 'Channel filter',
    selected: controller.channelFilterKey,
    choices: [
      for (final entry in controller.channelFilterEntries)
        HandheldChoice(value: entry.key, label: entry.label),
    ],
  );
  if (context.mounted && result != null) controller.setChannelFilter(result);
}

Future<void> _openHandheldChannelSearch(
  BuildContext context,
  TextEditingController controller,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: false,
  backgroundColor: LineupTheme.of(context).elevatedSurface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  builder: (context) {
    void close() => Navigator.of(context).pop();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _GuideSearchDragHandle(),
              Semantics(
                header: true,
                child: Text(
                  'Search channels',
                  style: LineupTypography.title(
                    24,
                    90,
                  ).copyWith(color: LineupTheme.of(context).primaryText),
                ),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) => TextField(
                  key: const Key('guide-channel-search'),
                  controller: controller,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => close(),
                  decoration: InputDecoration(
                    hintText: 'Channel name or number',
                    constraints: BoxConstraints(
                      minHeight: LineupCanvas.minimumTouchExtentOf(context),
                    ),
                    suffixIcon: value.text.isEmpty
                        ? null
                        : _HandheldGuideIcon(
                            extent: LineupCanvas.minimumTouchExtentOf(context),
                            label: 'Clear search',
                            icon: Icons.close,
                            onPressed: controller.clear,
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: LineupTouchTarget(
                  onPressed: close,
                  child: TextButton(
                    onPressed: close,
                    child: const Text('Done'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  },
);

class _GuideSearchDragHandle extends StatelessWidget {
  const _GuideSearchDragHandle();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Center(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color:
              Theme.of(context).bottomSheetTheme.dragHandleColor ??
              Theme.of(context).colorScheme.onSurfaceVariant,
          shape: const StadiumBorder(),
        ),
        child: const SizedBox(width: 32, height: 4),
      ),
    ),
  );
}

const _handheldTimelineStorageKey = 'handheld-guide-timeline-start';

extension _PortraitGuideLayout on _GuideViewState {
  void _setHandheldTimelineStart(DateTime? start) {
    if (_handheldTimelineStart == start) return;
    _handheldTimelineStart = start;
    PageStorage.maybeOf(context)?.writeState(context, (
      widget.controller,
      widget.controller.scheduleGeneration,
      start,
    ), identifier: _handheldTimelineStorageKey);
  }

  void _returnToNow() {
    if (_handheldHorizontal.hasClients) {
      _handheldHorizontal.jumpTo(_handheldHorizontal.position.minScrollExtent);
    }
    _setHandheldTimelineStart(null);
    widget.controller.playToNow();
  }

  Widget _buildHandheldGuide(BuildContext context, bool compositionChanged) {
    final controller = widget.controller;
    final generation = controller.scheduleGeneration;
    final channels = controller.channels;
    final phone = LineupCanvas.windowSizeOf(context).shortestSide < 600;
    final rowScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    final sourceHeight = controller.lineup.settings.guideShowChannelSources
        ? 18
        : 0;
    final rowHeight = ((phone ? 84 : 80) + sourceHeight) * rowScale;
    final scroll = _scrollFor(
      rowHeight,
      compositionChanged: compositionChanged,
    );
    final watchingChannel = controller.lineup.channels
        .where((channel) => channel.id == widget.watchingChannelId)
        .firstOrNull;
    final picture = widget.pictureInPicture;
    final openPlayer = widget.onOpenPlayer;
    final filter = controller.selectedChannelFilter;
    final rulerHeight = 32 * rowScale;
    return _handheldGuideFrame(
      showBanner: controller.lineup.settings.nowWatchingBanner,
      reservedScheduleHeight: rulerHeight + 2 * rowHeight,
      rulerHeight: rulerHeight,
      header: ColoredBox(
        color: LineupTheme.of(context).deepBackground,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchController,
              builder: (context, value, _) => _HandheldGuideHeader(
                onNow: _returnToNow,
                onFilter: () => _openHandheldChannelFilter(context, controller),
                onSearch: () =>
                    _openHandheldChannelSearch(context, _searchController),
                filterLabel: filter.key == ChannelFilter.all
                    ? null
                    : filter.label,
                query: controller.searchQuery.isEmpty ? '' : value.text.trim(),
              ),
            ),
            ?widget.handheldFailureStrip,
          ],
        ),
      ),
      picture: picture == null || openPlayer == null
          ? null
          : _HandheldGuideAction(
              key: const Key('guide-picture-in-picture'),
              label: 'Now playing picture in picture. Open full player.',
              onTap: openPlayer,
              child: picture,
            ),
      strip: picture == null || openPlayer == null
          ? null
          : _HandheldNowStrip(
              clock: _presentationClock,
              controller: controller,
              channel: watchingChannel,
              program: widget.watchingProgram,
              onOpenPlayer: openPlayer,
            ),
      schedule: ColoredBox(
        color: LineupTheme.of(context).deepBackground,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final rows = GuideGeometry.visibleRows(
              scrollOffset: scroll.hasClients ? scroll.offset : 0,
              viewportHeight: constraints.maxHeight - rulerHeight,
              rowHeight: rowHeight,
              totalRows: channels.length,
            );
            _visibleRows = rows.count;
            _scheduleViewportRequest();
            _allVisibleFailed =
                channels.isNotEmpty &&
                channels.every(
                  (channel) =>
                      controller.row(channel.id).state == GuideLoadState.error,
                );
            return _HandheldGuideTimeline(
              viewportKey: _timeViewport,
              controller: controller,
              clock: _presentationClock,
              timelineStart: _handheldTimelineStart,
              horizontal: _handheldHorizontal,
              watchingProgram: widget.watchingProgram,
              onTimelineStartChanged: (time) {
                if (generation == controller.scheduleGeneration) {
                  _setHandheldTimelineStart(time);
                  _checkPortraitFocus();
                }
              },
              railWidth: phone ? 100 : 120,
              phone: phone,
              rowHeight: rowHeight,
              rulerHeight: rulerHeight,
              scroll: scroll,
              watchingChannelId: widget.watchingChannelId,
              allFailed: _allVisibleFailed,
              retryFocus: _retryFocus,
              clearSearchFocus: _clearResultsSearchFocus,
              searchQuery: _searchController.text.trim(),
              onClearSearch: _clearSearchAction,
              onTune: widget.onTune,
              onProgramTap: (channel, program) =>
                  _handleHandheldProgramTap(context, channel, program),
              onProgramDetails: (channel, program) =>
                  unawaited(_showHandheldProgram(context, channel, program)),
            );
          },
        ),
      ),
    );
  }

  void _handleHandheldProgramTap(
    BuildContext context,
    Channel channel,
    GuideProgram program,
  ) {
    final controller = widget.controller;
    final now = controller.now;
    if (program.isCurrentAt(now) &&
        controller.currentProgram(channel.id, now)?.id == program.id) {
      controller.selectProgram(program);
      unawaited(widget.onTune(channel.id));
    } else {
      unawaited(_showHandheldProgram(context, channel, program));
    }
  }

  Future<void> _showHandheldProgram(
    BuildContext context,
    Channel channel,
    GuideProgram program,
  ) async {
    final controller = widget.controller;
    controller.focusProgram(program, retainOutsideWindow: true);
    final generation = controller.lineup.contentGeneration;
    // Reprogramming a channel can keep its ID and content generation. Never
    // append that replacement schedule to an airing from the original one.
    final revision = channelScheduleRevision(channel, generation);
    bool sameSchedule() {
      final current = controller.lineup.channels
          .where((c) => c.id == channel.id)
          .firstOrNull;
      return current != null &&
          channelScheduleRevision(
                current,
                controller.lineup.contentGeneration,
              ) ==
              revision;
    }

    final poster = controller.artworkFor(program);
    final color = _handheldBandColor(controller, program, poster: poster);
    final sheetChanges = Listenable.merge([controller, _presentationClock]);

    GuideProgram? airingToWatch() {
      if (!mounted ||
          !identical(widget.controller, controller) ||
          generation != controller.lineup.contentGeneration) {
        return null;
      }
      final now = controller.now;
      if (!program.scheduled.end.isAfter(now)) return null;
      final airing = controller.currentProgram(channel.id, now);
      return airing?.isCurrentAt(now) == true ? airing : null;
    }

    final invoker = FocusManager.instance.primaryFocus;
    Future<Object?>? closingTransition;
    final watch = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) {
        if (!mounted || !identical(widget.controller, controller)) {
          return const SizedBox.shrink();
        }
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .9,
          ),
          child: ListenableBuilder(
            listenable: sheetChanges,
            builder: (context, _) => _HandheldProgramSheet(
              channel: channel,
              program: program,
              now: controller.now,
              poster: poster,
              color: color,
              later: sameSchedule()
                  ? controller.laterPrograms(program)
                  : const [],
              onWatch: airingToWatch() == null
                  ? null
                  : () {
                      if (airingToWatch() == null) return;
                      final route = ModalRoute.of(context);
                      if (route == null || !route.isCurrent) return;
                      closingTransition = route.completed;
                      Navigator.of(context).pop(true);
                    },
            ),
          ),
        );
      },
    );
    final transition = closingTransition;
    if (watch != true || transition == null) {
      // Flutter restores the previous control when the invoking card
      // expires under the sheet. Only restore the grid on our own route.
      if (mounted &&
          invoker is _GuideCellFocus &&
          !invoker.owner.mounted &&
          _timeViewport.currentState != null &&
          ModalRoute.isCurrentOf(this.context) == true) {
        (_allVisibleFailed ? _retryFocus : _grid).requestFocus();
      }
      return;
    }
    // Tuning replaces Guide. The reversing sheet can still rebuild for Android
    // metrics changes and must finish before Guide disposes its clock.
    await transition;
    final airing = airingToWatch();
    if (airing == null) return;
    controller.selectProgram(airing);
    await widget.onTune(channel.id);
  }
}

// The route owns this viewing choice for the session, independent of Guide
// mounts and lineup generations. Only the frame needs to rebuild on a tap.
Widget _handheldGuideFrame({
  required bool showBanner,
  required double reservedScheduleHeight,
  required double rulerHeight,
  required Widget header,
  required Widget? picture,
  required _HandheldNowStrip? strip,
  required Widget schedule,
}) => StatefulBuilder(
  builder: (context, update) {
    const storageKey = 'handheld-guide-picture-shrunk';
    final storage = PageStorage.maybeOf(context);
    final shrunk = storage?.readState(context, identifier: storageKey) == true;
    final extent = math.max(56.0, LineupCanvas.minimumTouchExtentOf(context));
    return _HandheldGuideFrame(
      layout: (
        reservedScheduleHeight: reservedScheduleHeight,
        rulerHeight: rulerHeight,
        showBanner: showBanner,
        shrunk: shrunk,
        buttonExtent: extent,
        stripLabelWidth: strip?.thumbnailLabelWidth(context) ?? 0,
      ),
      children: [
        header,
        if (picture != null && strip != null) ...[
          picture,
          // A zero-sized slot builds no controls, even for keyboard focus
          // or semantics. Both slots reflect this layout pass immediately.
          LayoutBuilder(
            builder: (_, box) =>
                box.maxHeight == 0 ? const SizedBox.shrink() : strip,
          ),
          LayoutBuilder(
            builder: (_, box) => box.maxWidth == 0
                ? const SizedBox.shrink()
                : _HandheldGuideIcon(
                    extent: extent,
                    label: shrunk ? 'Enlarge picture' : 'Shrink picture',
                    icon: shrunk
                        ? Icons.open_in_full_rounded
                        : Icons.close_fullscreen_rounded,
                    onPressed: () => update(() {
                      storage?.writeState(
                        context,
                        !shrunk,
                        identifier: storageKey,
                      );
                    }),
                  ),
          ),
        ],
        schedule,
      ],
    );
  },
);

typedef _PictureLayout = ({
  double reservedScheduleHeight,
  double rulerHeight,
  bool showBanner,
  bool shrunk,
  double buttonExtent,
  double stripLabelWidth,
});

class _HandheldGuideFrame extends MultiChildRenderObjectWidget {
  const _HandheldGuideFrame({required this.layout, required super.children});

  final _PictureLayout layout;

  @override
  _HandheldGuideFrameRender createRenderObject(BuildContext context) =>
      _HandheldGuideFrameRender(layout);

  @override
  void updateRenderObject(
    BuildContext context,
    _HandheldGuideFrameRender renderObject,
  ) {
    renderObject.update(layout);
  }
}

class _HandheldGuideFrameParentData extends ContainerBoxParentData<RenderBox> {}

class _HandheldGuideFrameRender extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HandheldGuideFrameParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _HandheldGuideFrameParentData
        > {
  _HandheldGuideFrameRender(this._pictureLayout);

  _PictureLayout _pictureLayout;

  void update(_PictureLayout layout) {
    if (_pictureLayout == layout) return;
    _pictureLayout = layout;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HandheldGuideFrameParentData) {
      child.parentData = _HandheldGuideFrameParentData();
    }
  }

  void _place(RenderBox child, double left, double top) {
    (child.parentData! as _HandheldGuideFrameParentData).offset = Offset(
      left,
      top,
    );
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final header = firstChild!;
    final schedule = lastChild!;
    final width = size.width;
    final widthOnly = BoxConstraints.tightFor(width: width);
    header.layout(widthOnly, parentUsesSize: true);
    _place(header, 0, 0);
    var top = header.size.height;
    if (childAfter(header) != schedule) {
      // Measure the real header and strip before allocating the picture.
      // The picture stays the same render child as its rectangle changes.
      final layout = _pictureLayout;
      final picture = childAfter(header)!;
      final strip = childAfter(picture)!;
      final button = childAfter(strip)!;
      final fullHeight = width / _guidePictureAspectRatio;
      final remaining =
          size.height - top - layout.reservedScheduleHeight - fullHeight;
      final measureStrip = layout.showBanner || layout.shrunk || remaining < 0;
      final hidden = BoxConstraints.tight(Size.zero);
      strip.layout(measureStrip ? widthOnly : hidden, parentUsesSize: true);
      final stripHeight = strip.size.height;
      final forced = remaining < (layout.showBanner ? stripHeight : 0);
      final extent = forced ? 0.0 : layout.buttonExtent;
      button.layout(BoxConstraints.tight(Size.square(extent)));
      if (!forced && !layout.shrunk) {
        picture.layout(
          BoxConstraints.tightFor(width: width, height: fullHeight),
        );
        _place(picture, 0, top);
        _place(strip, 0, top + fullHeight);
        _place(button, width - extent - 4, top + 4);
        top += fullHeight + stripHeight;
      } else {
        // The two-row threshold selects the thumbnail. Once compact, keep
        // the strip's natural height whenever the window can show the ruler.
        final available = math.max(0.0, size.height - top - layout.rulerHeight);
        final compactHeight = math.min(
          stripHeight,
          math.min(available, width / (2 * _guidePictureAspectRatio)),
        );
        final ordinaryWidth = compactHeight * _guidePictureAspectRatio;
        final trailing = math.max(_HandheldNowStrip.inset, extent);
        final textWidth =
            width - ordinaryWidth - _HandheldNowStrip.inset - trailing;
        final reflow =
            layout.stripLabelWidth > textWidth && available > compactHeight;
        final pictureWidth = reflow
            ? math.min(ordinaryWidth, width / 3)
            : ordinaryWidth;
        final pictureHeight = pictureWidth / _guidePictureAspectRatio;
        // When the text needs more room, the strip runs behind the centered
        // thumbnail and measures its own height above the picture minimum.
        final stripLeft = reflow ? 0.0 : pictureWidth;
        final stripWidth = width - stripLeft;
        strip.layout(
          BoxConstraints(
            minWidth: math.max(0, stripWidth - extent),
            maxWidth: stripWidth,
            minHeight: pictureHeight,
            maxHeight: reflow ? available : pictureHeight,
          ),
          parentUsesSize: true,
        );
        final height = strip.size.height;
        picture.layout(
          BoxConstraints.tightFor(width: pictureWidth, height: pictureHeight),
        );
        _place(picture, 0, top + (height - pictureHeight) / 2);
        _place(strip, stripLeft, top);
        _place(button, width - extent, top + (height - extent) / 2);
        top += height;
      }
    }
    schedule.layout(
      BoxConstraints.tightFor(
        width: width,
        height: math.max(0, size.height - top),
      ),
    );
    _place(schedule, 0, top);
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
