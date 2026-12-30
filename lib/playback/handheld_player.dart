part of 'player_view.dart';

class _HandheldPortraitPlayer extends StatelessWidget {
  const _HandheldPortraitPlayer({
    required this.controller,
    required this.trackDisplays,
    required this.controls,
    required this.onMore,
    required this.surface,
    required this.session,
    required this.fallbackFocus,
    required this.onMinimize,
  });

  final PlayerCoordinator controller;
  final PlayerTrackDisplayCache trackDisplays;
  final Map<_PlayerControl, FocusNode> controls;
  final void Function(Channel, GuideProgram) onMore;
  final PlayerSurface surface;
  final _PortraitSession session;
  final FocusNode fallbackFocus;
  final VoidCallback onMinimize;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final insets = LineupCanvas.contentInsets(context);
    final window = LineupCanvas.windowSizeOf(context);
    final split =
        window.width >= 600 &&
        window.height < 1.4 * window.width &&
        MediaQuery.textScalerOf(context).scale(10) <= 13;
    final channel = controller.currentChannel;
    final program = controller.watchingProgram ?? controller.currentProgram;
    final action = controller.handheldPlaybackAction;
    final paused = action == HandheldPlaybackAction.resume;
    final label = action?.label;
    final stopped = controller.showStoppedVideo;
    final sheet =
        controller.sleepPickerOpen ||
        controller.overlay == PlayerOverlay.audioTracks ||
        controller.overlay == PlayerOverlay.subtitleTracks;
    final info =
        controller.overlay == PlayerOverlay.programInfo && program != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: sheet || info,
          child: ExcludeFocus(
            excluding: sheet || info,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColoredBox(
                  color: roles.deepBackground,
                  child: SizedBox(height: insets.top),
                ),
                AspectRatio(
                  key: const Key('handheld-player-video'),
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      surface,
                      if (!stopped) ...[
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: controller.overlay == PlayerOverlay.osd
                              ? controller.closeOverlay
                              : controller.showOsd,
                        ),
                        if (program != null)
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: _OsdProgress(
                              controller: controller,
                              detailsExpanded: false,
                              part: _OsdProgressPart.portrait,
                            ),
                          ),
                        if (paused ||
                            (action == HandheldPlaybackAction.pause &&
                                controller.overlay == PlayerOverlay.osd))
                          Center(
                            child: IconButton.filled(
                              tooltip: label,
                              style: IconButton.styleFrom(
                                minimumSize: Size.square(
                                  math.max(
                                    72,
                                    LineupCanvas.minimumTouchExtentOf(context),
                                  ),
                                ),
                                backgroundColor: roles.primaryText,
                                foregroundColor: roles.deepBackground,
                              ),
                              onPressed: controller.activateHandheldPlayback,
                              iconSize: 40,
                              icon: Icon(
                                paused
                                    ? Icons.play_arrow_rounded
                                    : Icons.pause_rounded,
                                semanticLabel: label,
                              ),
                            ),
                          ),
                      ],
                      Positioned(
                        top: 4,
                        left: math.max(4, insets.left),
                        child: _PortraitVideoAction(
                          key: const Key('handheld-player-minimize'),
                          label: 'Minimize to Guide',
                          pictureRoom: stopped
                              ? null
                              : EdgeInsets.fromLTRB(
                                  math.max(4, insets.left),
                                  4,
                                  VideoIconShade.open,
                                  VideoIconShade.open,
                                ),
                          icon: Icons.keyboard_arrow_down,
                          onPressed: onMinimize,
                        ),
                      ),
                      if (controller.canToggleFullscreen)
                        Positioned(
                          right: math.max(4, insets.right),
                          bottom: 6,
                          child: _PortraitVideoAction(
                            label: 'Full screen',
                            // Below it, the shade stops at the progress line.
                            pictureRoom: stopped
                                ? null
                                : EdgeInsets.fromLTRB(
                                    VideoIconShade.open,
                                    VideoIconShade.open,
                                    math.max(4, insets.right),
                                    2,
                                  ),
                            icon: Icons.fullscreen,
                            onPressed: () =>
                                unawaited(controller.toggleFullscreen()),
                          ),
                        ),
                    ],
                  ),
                ),
                HandheldNowStrip(
                  key: const Key('handheld-player-strip'),
                  controller: controller.guide,
                  channel: channel,
                  program: program,
                  actions: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_largePortraitText(context) &&
                          controller.lastChannel != null) ...[
                        _LastChannelButton(controller: controller),
                        const SizedBox(width: 8),
                      ],
                      _step(
                        context,
                        'Channel down',
                        Icons.keyboard_arrow_down_rounded,
                        controller.previousChannel,
                      ),
                      const SizedBox(width: 6),
                      _step(
                        context,
                        'Channel up',
                        Icons.keyboard_arrow_up_rounded,
                        controller.nextChannel,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ColoredBox(
                    color: roles.deepBackground,
                    child: _PortraitChannelList(
                      session: session,
                      fallbackFocus: fallbackFocus,
                      split: split,
                      controller: controller,
                      details: _PortraitDetails(
                        split: split,
                        controller: controller,
                        trackDisplays: trackDisplays,
                        controls: controls,
                        onMore: onMore,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (controller.overlay == PlayerOverlay.channelNumber)
          _ChannelNumber(controller: controller),
        if (sheet)
          _HandheldPlayerPicker(
            controller: controller,
            trackDisplays: trackDisplays,
          ),
        if (info) _NowPlayingInfo(controller: controller, program: program),
      ],
    );
  }

  Widget _step(
    BuildContext context,
    String label,
    IconData icon,
    Future<void> Function() go,
  ) {
    final roles = LineupTheme.of(context);
    return IconButton(
      tooltip: label,
      style: IconButton.styleFrom(
        fixedSize: Size.square(
          math.max(56, LineupCanvas.minimumTouchExtentOf(context)),
        ),
        side: BorderSide(color: roles.mutedText.withValues(alpha: .35)),
        foregroundColor: roles.primaryText,
      ),
      onPressed: controller.canTuneHandheld ? go : null,
      icon: Icon(icon, size: 28),
    );
  }
}

class _PortraitVideoAction extends StatelessWidget {
  const _PortraitVideoAction({
    required this.label,
    required this.icon,
    required this.pictureRoom,
    required this.onPressed,
    super.key,
  });

  final String label;
  final IconData icon;
  final EdgeInsets? pictureRoom;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => VideoIconShade(
    room: pictureRoom,
    child: IconButton(
      tooltip: label,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(56),
        foregroundColor: LineupTheme.of(context).primaryText,
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 32),
    ),
  );
}

bool _largePortraitText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) >= 13;

class _LastChannelButton extends StatelessWidget {
  const _LastChannelButton({required this.controller});
  final PlayerCoordinator controller;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final channel = controller.lastChannel!;
    final extent = math.max(56.0, LineupCanvas.minimumTouchExtentOf(context));
    return OutlinedButton(
      key: const Key('handheld-player-last'),
      style: OutlinedButton.styleFrom(
        minimumSize: Size.square(extent),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: roles.primaryText,
        side: BorderSide(color: roles.mutedText.withValues(alpha: .35)),
      ),
      onPressed: controller.canTuneHandheld
          ? () => unawaited(controller.tune(channel.id))
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.undo_rounded, size: 20),
          const SizedBox(width: 6),
          Text(
            '${channel.number}',
            semanticsLabel:
                'Back to channel ${channel.number}, ${channel.name}',
            style: LineupTypography.control.copyWith(fontSize: 17),
          ),
        ],
      ),
    );
  }
}

class _PortraitDetails extends StatelessWidget {
  const _PortraitDetails({
    required this.controller,
    required this.split,
    required this.trackDisplays,
    required this.controls,
    required this.onMore,
  });

  final bool split;
  final PlayerCoordinator controller;
  final PlayerTrackDisplayCache trackDisplays;
  final Map<_PlayerControl, FocusNode> controls;
  final void Function(Channel, GuideProgram) onMore;

  @override
  Widget build(BuildContext context) {
    final program = controller.watchingProgram ?? controller.currentProgram;
    final channel = controller.currentChannel;
    final large = _largePortraitText(context);
    final showLast = large && controller.lastChannel != null;
    final roles = LineupTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (program != null || showLast)
            Row(
              children: [
                Expanded(
                  child: program == null
                      ? const SizedBox.shrink()
                      : ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) {
                            final remaining =
                                controller.duration > Duration.zero
                                ? controller.duration - controller.position
                                : program.scheduled.end.difference(
                                    controller.guide.now,
                                  );
                            return HandheldWordText(
                              [
                                ?_osdEpisodeFacts(
                                  program.scheduled.item,
                                  handheld: true,
                                ),
                                handheldRemainingLabel(remaining),
                              ].join(' · '),
                              style: LineupTypography.body.copyWith(
                                fontSize: 16,
                                color: roles.secondaryText,
                              ),
                            );
                          },
                        ),
                ),
                if (showLast) ...[
                  const SizedBox(width: 8),
                  _LastChannelButton(controller: controller),
                ],
              ],
            ),
          if (program != null && channel != null) ...[
            const SizedBox(height: 8),
            _PortraitSynopsis(
              item: program.scheduled.item,
              onMore: () => onMore(channel, program),
              focusNode: controls[_PlayerControl.moreInfo]!,
            ),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) =>
                _tiles(context, split || large, constraints.maxWidth),
          ),
          if (controller.nextProgram case final next?) ...[
            const SizedBox(height: 14),
            Row(
              key: const Key('handheld-player-next'),
              children: [
                Text(
                  'Next',
                  style: LineupTypography.small.copyWith(
                    fontSize: 15,
                    color: roles.mutedText,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  ScheduleWallTime(next.scheduled.start).timeLabel(context),
                  style: LineupTypography.body.copyWith(
                    fontSize: 16,
                    color: roles.secondaryText,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    programTitle(next.scheduled.item),
                    semanticsLabel: programSemanticTitle(next.scheduled.item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LineupTypography.body.copyWith(
                      fontSize: 16,
                      color: roles.primaryText,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  static final _valueStyle = LineupTypography.small.copyWith(
    fontSize: 13,
    letterSpacing: 0,
  );
  static const _tilePadding = EdgeInsets.symmetric(horizontal: 2, vertical: 9);
  static const _tileGap = 8.0;

  Widget _tiles(BuildContext context, bool large, double width) {
    final action = controller.handheldPlaybackAction;
    final state = controller.presentedState;
    final label =
        action?.label ?? (controller.showStoppedVideo ? 'Play' : 'Pause');
    final status = switch (action) {
      HandheldPlaybackAction.resume => PlayerState.paused,
      _ when controller.error != null => PlayerState.error,
      _ when controller.tuning => PlayerState.loading,
      _
          when controller.showStoppedVideo &&
              state != PlayerState.error &&
              state != PlayerState.unsupported =>
        PlayerState.stopped,
      _ => state,
    };
    // A narrow tile can need both words of Playback error on separate
    // lines. Give all four values the same room, even across the two rows.
    final columns = large ? 2 : 4;
    final tileWidth = (width - (columns - 1) * _tileGap) / columns;
    final statusText = _statusLabel(status) ?? 'On air';
    final valueHeight = TextMeasure.size(
      text: statusText,
      style: _valueStyle,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxWidth: math.max(0, tileWidth - _tilePadding.horizontal),
      maxLines: 2,
    ).height;
    final tiles = [
      _tile(
        context,
        valueHeight,
        _PlayerControl.playback,
        switch (action) {
          HandheldPlaybackAction.retry => Icons.replay_rounded,
          HandheldPlaybackAction.play ||
          HandheldPlaybackAction.resume => Icons.play_arrow_rounded,
          _ =>
            controller.showStoppedVideo
                ? Icons.play_arrow_rounded
                : Icons.pause_rounded,
        },
        label,
        statusText,
        action == null ? null : controller.activateHandheldPlayback,
        filled:
            action == HandheldPlaybackAction.play ||
            action == HandheldPlaybackAction.retry,
      ),
      _trackTile(context, valueHeight, PlayerTrackType.subtitle),
      _trackTile(context, valueHeight, PlayerTrackType.audio),
      _tile(
        context,
        valueHeight,
        _PlayerControl.sleep,
        Icons.bedtime_outlined,
        'Sleep',
        switch (controller.sleepRemaining) {
          final remaining? => durationLabel(remaining),
          null => 'Off',
        },
        controller.showSleepTimer,
      ),
    ];
    Widget line(Iterable<Widget> tiles) => Row(
      children: [
        for (final (i, tile) in tiles.indexed) ...[
          if (i > 0) const SizedBox(width: _tileGap),
          Expanded(child: tile),
        ],
      ],
    );
    if (!large) return line(tiles);
    return Column(
      children: [
        line(tiles.take(2)),
        const SizedBox(height: 8),
        line(tiles.skip(2)),
      ],
    );
  }

  Widget _trackTile(
    BuildContext context,
    double valueHeight,
    PlayerTrackType type,
  ) {
    final subtitle = type == PlayerTrackType.subtitle;
    final tracks = controller.tracks;
    final selected = tracks
        .where((t) => t.type == type && t.selected)
        .firstOrNull;
    final detail = selected == null
        ? (subtitle ? 'Off' : 'Default')
        : trackDisplays.forTracks(tracks).displayFor(selected).compactText ??
              'On';
    return _tile(
      context,
      valueHeight,
      _trackControl(type),
      subtitle ? Icons.subtitles_outlined : Icons.audiotrack,
      subtitle ? 'Subtitles' : 'Audio',
      detail,
      !controller.showStoppedVideo && tracks.any((track) => track.type == type)
          ? () {
              if (controller.overlay != PlayerOverlay.nowPlaying &&
                  controller.overlay != PlayerOverlay.osd &&
                  controller.overlay != PlayerOverlay.none) {
                controller.showOsd();
              }
              controller.showTracks(type);
            }
          : null,
    );
  }

  Widget _tile(
    BuildContext context,
    double valueHeight,
    _PlayerControl control,
    IconData icon,
    String label,
    String value,
    VoidCallback? onPressed, {
    bool filled = false,
  }) {
    final roles = LineupTheme.of(context);
    final color = filled ? roles.deepBackground : roles.primaryText;
    final key = Key('handheld-player-${control.name}');
    final style = TextButton.styleFrom(
      minimumSize: Size.square(LineupCanvas.minimumTouchExtentOf(context)),
      backgroundColor: filled ? roles.primaryText : roles.elevatedSurface,
      disabledBackgroundColor: roles.elevatedSurface,
      disabledForegroundColor: roles.mutedText,
      foregroundColor: color,
      padding: _tilePadding,
    );
    final child = Semantics(
      label: label,
      value: value,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 24),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LineupTypography.control.copyWith(fontSize: 14),
          ),
          SizedBox(
            height: valueHeight,
            child: Text(
              value,
              maxLines: control == _PlayerControl.playback ? 2 : 1,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: _valueStyle.copyWith(
                color: filled
                    ? color
                    : onPressed == null && control != _PlayerControl.playback
                    ? roles.mutedText
                    : roles.secondaryText,
              ),
            ),
          ),
        ],
      ),
    );
    if (filled) {
      return FilledButton(
        key: key,
        style: style,
        focusNode: controls[control],
        onPressed: onPressed,
        child: child,
      );
    }
    return TextButton(
      key: key,
      style: style,
      focusNode: controls[control],
      onPressed: onPressed,
      child: child,
    );
  }
}

class _PortraitSynopsis extends StatelessWidget {
  const _PortraitSynopsis({
    required this.item,
    required this.onMore,
    required this.focusNode,
  });
  final ChannelItem item;
  final VoidCallback onMore;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final extent = LineupCanvas.minimumTouchExtentOf(context);
    final style = LineupTypography.body.copyWith(
      fontSize: 16,
      height: 1.35,
      color: roles.primaryText,
    );
    final moreStyle = style.copyWith(
      color: roles.progressFill,
      fontWeight: FontWeight.w600,
    );
    final more = TextButton(
      key: const Key('handheld-player-more'),
      style: TextButton.styleFrom(
        minimumSize: Size.square(extent),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
      ),
      focusNode: focusNode,
      onPressed: onMore,
      child: Text(
        'More',
        semanticsLabel: 'More about ${programSemanticTitle(item)}',
        style: moreStyle,
      ),
    );
    final summary = item.summary?.trim();
    if (summary == null || summary.isEmpty) return more;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        final width = constraints.maxWidth;
        final buttonWidth = math.max(
          extent,
          TextMeasure.size(
            text: 'More',
            style: moreStyle,
            textScaler: scaler,
            textDirection: direction,
          ).width,
        );
        // Reserve the button only on the second line. The first line can use
        // the full width, even when More needs a taller touch target.
        final painter = TextPainter(
          text: TextSpan(
            text: summary,
            style: resolvedTextStyle(context, style),
          ),
          textDirection: direction,
          textScaler: scaler,
          maxLines: 2,
        )..layout(maxWidth: math.max(0, width - 1));
        final end = painter.getLineBoundary(const TextPosition(offset: 0)).end;
        final lineHeight = painter.preferredLineHeight;
        painter.dispose();
        // Keep at least twelve em of room for inline copy. Let
        // HandheldWordText handle any break inside a single word.
        final splitsWord = RegExp(r'\S+')
            .allMatches(summary)
            .any((word) => word.start < end && end < word.end);
        if (splitsWord || buttonWidth + scaler.scale(16) * 12 > width) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HandheldWordText(summary, style: style, maxLines: 2),
              more,
            ],
          );
        }
        final first = summary.substring(0, end).trimRight();
        final second = summary.substring(end).trimLeft();
        return Stack(
          alignment: Alignment.bottomLeft,
          children: [
            if (second.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(bottom: (extent + lineHeight) / 2),
                child: ExcludeSemantics(
                  child: Text(
                    first,
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            Row(
              children: [
                Flexible(
                  child: Text(
                    second.isEmpty ? first : second,
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    semanticsLabel: summary,
                  ),
                ),
                const SizedBox(width: 8),
                more,
              ],
            ),
          ],
        );
      },
    );
  }
}

class _HandheldRecoveryButton extends StatelessWidget {
  const _HandheldRecoveryButton({required this.controller});

  final PlayerCoordinator controller;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      minimumSize: Size.square(
        math.max(56, LineupCanvas.minimumTouchExtentOf(context)),
      ),
    ),
    onPressed: controller.recoverHandheldPlayback,
    child: Text(controller.canRetry ? 'Retry' : 'Play'),
  );
}

class _HandheldStoppedVideo extends StatelessWidget {
  const _HandheldStoppedVideo({required this.controller});

  final PlayerCoordinator controller;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return ColoredBox(
      color: roles.primarySurface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(60, 12, 60, 12),
          child: Semantics(
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HandheldWordText(
                  _stoppedTitle(controller),
                  textAlign: TextAlign.center,
                  style: LineupTypography.title(
                    26,
                    90,
                  ).copyWith(color: roles.primaryText),
                ),
                if (controller.error != null ||
                    controller.status.state == PlayerState.unsupported ||
                    controller.status.state == PlayerState.error) ...[
                  const SizedBox(height: 6),
                  HandheldWordText(
                    controller.error ?? controller.status.message,
                    textAlign: TextAlign.center,
                    style: LineupTypography.body.copyWith(
                      fontSize: 16,
                      color: roles.secondaryText,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HandheldPlayerPicker extends StatefulWidget {
  const _HandheldPlayerPicker({
    this.restoreSleepFocus,
    required this.controller,
    required this.trackDisplays,
  });

  final PlayerCoordinator controller;
  final PlayerTrackDisplayCache trackDisplays;
  final VoidCallback? restoreSleepFocus;

  @override
  State<_HandheldPlayerPicker> createState() => _HandheldPlayerPickerState();
}

class _HandheldPlayerPickerState extends State<_HandheldPlayerPicker> {
  // The header keeps its focus and drag when it moves into the scroll view.
  final _header = GlobalKey();
  late String? _error = widget.controller.trackSelectionError;

  PlayerCoordinator get controller => widget.controller;
  VoidCallback? get restoreSleepFocus => widget.restoreSleepFocus;

  (Size, TextScaler)? _geometry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final geometry = (
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context),
    );
    if (_geometry != null && _geometry != geometry) _revealFocused();
    _geometry = geometry;
  }

  @override
  void didUpdateWidget(_HandheldPlayerPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final error = controller.trackSelectionError;
    if (error == _error) return;
    _error = error;
    _revealFocused();
  }

  // An error, a fold or larger text moves the rows around. Keep the focused
  // one in view.
  void _revealFocused() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (!mounted ||
          focused == null ||
          !focused.mounted ||
          focused.findAncestorWidgetOfExactType<LineupRowSurface>() == null ||
          focused.findAncestorStateOfType<_HandheldPlayerPickerState>() !=
              this) {
        return;
      }
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(focused, alignmentPolicy: policy);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final sleep = controller.sleepPickerOpen;
    void dismiss() {
      controller.closeOverlay();
      restoreSleepFocus?.call();
    }

    final subtitles = controller.overlay == PlayerOverlay.subtitleTracks;
    final type = subtitles ? PlayerTrackType.subtitle : PlayerTrackType.audio;
    final displays = widget.trackDisplays.forTracks(controller.tracks);
    final tracks = controller.tracks
        .where((track) => track.type == type)
        .toList();
    final insets = LineupCanvas.contentInsets(context);
    final title = sleep
        ? 'Sleep timer'
        : subtitles
        ? 'Subtitles'
        : 'Audio';
    Widget buildOption(int option) {
      if (sleep) {
        final (label, duration) = _sleepChoices[option];
        return _option(
          key: ValueKey(duration),
          label: label,
          selected: duration == controller.sleepDuration,
          onTap: () {
            controller.setSleepTimer(duration);
            restoreSleepFocus?.call();
          },
        );
      }
      if (subtitles && option == 0) {
        return _option(
          key: ValueKey((type, null)),
          label: 'Off',
          semanticsLabel: 'Select subtitle track: Off.',
          selected: !tracks.any((t) => t.selected),
          onTap: () => unawaited(controller.selectTrack(type, null)),
        );
      }
      final track = tracks[option - (subtitles ? 1 : 0)];
      final display = displays.displayFor(track);
      return _option(
        key: ValueKey((type, track.id)),
        label: display.primaryText,
        semanticsLabel: display.semanticsText,
        detail: display.secondaryFacts.isEmpty
            ? null
            : display.secondaryFacts.join(' · '),
        selected: track.selected,
        onTap: () => unawaited(controller.selectTrack(type, track.id)),
      );
    }

    int? findOption(Key key) {
      if (key is ValueKey<Duration?>) {
        final index = _sleepChoices.indexWhere((c) => c.$2 == key.value);
        return index < 0 ? null : index;
      }
      if (key case ValueKey<(PlayerTrackType, int?)>(value: (_, final id))) {
        if (id == null) return 0;
        final index = tracks.indexWhere((track) => track.id == id);
        return index < 0 ? null : index + (subtitles ? 1 : 0);
      }
      return null;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        ModalBarrier(
          color: roles.scrim.withValues(alpha: .55),
          dismissible: true,
          onDismiss: dismiss,
          semanticsLabel: 'Close $title',
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final cap = bounds.maxHeight * .62;
              final error = sleep ? null : controller.trackSelectionError;
              final errorStyle = LineupTypography.body.copyWith(
                color: Theme.of(context).colorScheme.error,
              );
              final errorHeight = error == null
                  ? 0.0
                  : TextMeasure.size(
                      text: error,
                      style: errorStyle,
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                      maxWidth: math.max(
                        1,
                        bounds.maxWidth -
                            insets.horizontal -
                            2 * handheldSheetInset,
                      ),
                    ).height;
              final doneExtent = math.max(
                54.0,
                LineupCanvas.minimumTouchExtentOf(context),
              );
              final header = HandheldSheetHeader(
                key: _header,
                title: title,
                onDragDown: dismiss,
                trailing: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size.square(doneExtent),
                    padding: const EdgeInsets.symmetric(
                      horizontal: HandheldSheetHeader.trailingInset,
                    ),
                  ),
                  autofocus: true,
                  onPressed: dismiss,
                  child: const Text('Done'),
                ),
              );
              final message = error == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: handheldSheetInset,
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: HandheldWordText(error, style: errorStyle),
                      ),
                    );
              final headerHeight =
                  HandheldSheetHeader.handleHeight +
                  doneExtent +
                  HandheldSheetHeader.bottomPadding +
                  errorHeight;
              final scrollHeader =
                  cap - insets.bottom <
                  headerHeight + HandheldSheetRow.minimumHeight;
              final count = sleep
                  ? _sleepChoices.length
                  : tracks.length + (subtitles ? 1 : 0);
              final list = CustomScrollView(
                shrinkWrap: true,
                primary: false,
                slivers: [
                  if (scrollHeader) SliverToBoxAdapter(child: header),
                  // An error can arrive while the header is scrolled away.
                  // Rows pass behind it, so its surface has to be opaque.
                  if (scrollHeader && message != null)
                    PinnedHeaderSliver(
                      child: ColoredBox(
                        color: roles.elevatedSurface.withValues(alpha: 1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: message,
                        ),
                      ),
                    ),
                  SliverPadding(
                    key: const ValueKey('options'),
                    padding: const EdgeInsets.only(bottom: 12),
                    sliver: SliverList.builder(
                      itemCount: count,
                      findChildIndexCallback: findOption,
                      itemBuilder: (_, index) => buildOption(index),
                    ),
                  ),
                ],
              );
              return ConstrainedBox(
                constraints: BoxConstraints(maxHeight: cap),
                child: Material(
                  key: const Key('handheld-player-sheet'),
                  color: roles.elevatedSurface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(20),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _pickerFocus(
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: insets.left,
                        right: insets.right,
                        bottom: insets.bottom,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!scrollHeader) ...[header, ?message],
                          Flexible(child: list),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _option({
    required Key key,
    required String label,
    String? semanticsLabel,
    String? detail,
    required bool selected,
    required VoidCallback onTap,
  }) => Semantics(
    key: key,
    enabled: true,
    label: semanticsLabel ?? label,
    selected: selected,
    button: true,
    onTap: onTap,
    excludeSemantics: true,
    child: LineupRowSurface(
      selected: false,
      child: InkWell(
        onTap: onTap,
        // The row surface paints the focus. Ink would sit behind the label.
        focusColor: Colors.transparent,
        excludeFromSemantics: true,
        child: HandheldSheetRow(
          label: label,
          detail: detail,
          selected: selected,
        ),
      ),
    ),
  );
}
