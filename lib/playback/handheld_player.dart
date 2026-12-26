part of 'player_view.dart';

class _HandheldPortraitPlayer extends StatelessWidget {
  const _HandheldPortraitPlayer({
    required this.controller,
    required this.trackDisplays,
    required this.controls,
    required this.onMore,
    required this.surface,
    required this.miniGuide,
    required this.scrollStorage,
    required this.onMinimize,
  });

  final PlayerCoordinator controller;
  final PlayerTrackDisplayCache trackDisplays;
  final Map<_PlayerControl, FocusNode> controls;
  final void Function(Channel, GuideProgram) onMore;
  final PlayerSurface surface;
  final Widget? miniGuide;
  final PageStorageBucket scrollStorage;
  final VoidCallback onMinimize;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final insets = LineupCanvas.contentInsets(context);
    final channel = controller.currentChannel;
    final program = controller.watchingProgram ?? controller.currentProgram;
    final action = controller.handheldPlaybackAction;
    final paused = action == HandheldPlaybackAction.resume;
    final label = action?.label;
    final now = controller.guide.now;
    final channels = controller.lineup.channels;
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
          excluding: sheet || info || miniGuide != null,
          child: ExcludeFocus(
            excluding: sheet || info || miniGuide != null,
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
                    child: PageStorage(
                      bucket: scrollStorage,
                      child: ListView.custom(
                        key: const PageStorageKey('handheld-player-content'),
                        scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                        padding: EdgeInsets.fromLTRB(
                          insets.left,
                          18,
                          insets.right,
                          24 + insets.bottom,
                        ),
                        childrenDelegate: _PortraitPlayerRows(
                          childCount: channels.length + 1,
                          onLayout: (first, last) {
                            if (last == 0) return;
                            // Row zero is the program detail header.
                            final visible = channels.getRange(
                              math.max(0, first - 1),
                              last,
                            );
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (context.mounted &&
                                  identical(
                                    channels,
                                    controller.lineup.channels,
                                  )) {
                                controller.guide.requestChannels(visible);
                              }
                            });
                          },
                          (context, index) {
                            if (index != 0) {
                              final row = channels[index - 1];
                              return _HandheldPlayerChannelRow(
                                channel: row,
                                program: controller.guide.currentProgram(
                                  row.id,
                                  now,
                                ),
                                now: now,
                                watching:
                                    controller.watchingChannelId == row.id,
                                onTune: () =>
                                    unawaited(controller.tune(row.id)),
                              );
                            }
                            return _PortraitDetails(
                              controller: controller,
                              trackDisplays: trackDisplays,
                              controls: controls,
                              onMore: onMore,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ?miniGuide,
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
      onPressed: go,
      icon: Icon(icon, size: 28),
    );
  }
}

/// Reports the visible range because the portrait list lays out no cache area.
class _PortraitPlayerRows extends SliverChildBuilderDelegate {
  _PortraitPlayerRows(
    super.builder, {
    required int super.childCount,
    required this.onLayout,
  });

  final void Function(int first, int last) onLayout;

  @override
  void didFinishLayout(int firstIndex, int lastIndex) {
    onLayout(firstIndex, lastIndex);
  }
}

class _PortraitVideoAction extends StatelessWidget {
  const _PortraitVideoAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(56),
      foregroundColor: LineupTheme.of(context).primaryText,
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 32),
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
      onPressed: () => unawaited(controller.tune(channel.id)),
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
    required this.trackDisplays,
    required this.controls,
    required this.onMore,
  });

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
                                remainingLabel(remaining),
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
          _tiles(context, large),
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
          Text(
            'CHANNELS',
            style: LineupTypography.small.copyWith(
              color: roles.mutedText,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _tiles(BuildContext context, bool large) {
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
    final tiles = [
      _tile(
        context,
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
        _statusLabel(status) ?? 'On air',
        action == null ? null : controller.activateHandheldPlayback,
        filled:
            action == HandheldPlaybackAction.play ||
            action == HandheldPlaybackAction.retry,
      ),
      _trackTile(context, PlayerTrackType.subtitle),
      _trackTile(context, PlayerTrackType.audio),
      _tile(
        context,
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
          if (i > 0) const SizedBox(width: 8),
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

  Widget _trackTile(BuildContext context, PlayerTrackType type) {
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
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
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
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LineupTypography.small.copyWith(
              fontSize: 13,
              letterSpacing: 0,
              color: filled ? color : roles.secondaryText,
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
        if (buttonWidth + scaler.scale(16) * 12 > width) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HandheldWordText(summary, style: style, maxLines: 2),
              more,
            ],
          );
        }
        // Reserve the button only on the second line. The first line can use
        // the full width, even when More needs a taller touch target.
        final painter = TextPainter(
          text: TextSpan(text: summary, style: style),
          textDirection: direction,
          textScaler: scaler,
          maxLines: 2,
        )..layout(maxWidth: width);
        final end = painter.getLineBoundary(const TextPosition(offset: 0)).end;
        final lineHeight = painter.preferredLineHeight;
        painter.dispose();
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

class _HandheldPlayerChannelRow extends StatelessWidget {
  const _HandheldPlayerChannelRow({
    required this.channel,
    required this.program,
    required this.now,
    required this.watching,
    required this.onTune,
  });

  final Channel channel;
  final GuideProgram? program;
  final DateTime now;
  final bool watching;
  final VoidCallback onTune;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final item = program?.scheduled.item;
    final numberWidth = math.max(
      76.0,
      MediaQuery.textScalerOf(context).scale(44),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Material(
        color: watching ? roles.selectedSurface : roles.elevatedSurface,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: watching ? null : onTune,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 76),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: numberWidth,
                    color: watching ? roles.tunedSurface : roles.primarySurface,
                    alignment: Alignment.center,
                    child: Text(
                      '${channel.number}',
                      style: LineupTypography.title(
                        26,
                        90,
                      ).copyWith(color: roles.primaryText),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox.shrink(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item == null
                                    ? channel.name
                                    : programTitle(item),
                                semanticsLabel: item == null
                                    ? null
                                    : programSemanticTitle(item),
                                style: LineupTypography.control.copyWith(
                                  fontSize: 17,
                                  color: roles.primaryText,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    if (watching)
                                      TextSpan(
                                        text: '● Watching · ',
                                        style: TextStyle(
                                          color: roles.liveAccent,
                                        ),
                                      ),
                                    TextSpan(
                                      text: [
                                        channel.name,
                                        if (program case final program?)
                                          remainingLabel(
                                            program.scheduled.end.difference(
                                              now,
                                            ),
                                          ),
                                      ].join(' · '),
                                    ),
                                  ],
                                ),
                                style: LineupTypography.body.copyWith(
                                  fontSize: 15,
                                  color: roles.secondaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (program case final program?)
                          _HandheldProgramProgress(program: program, now: now)
                        else
                          const SizedBox.shrink(),
                      ],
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
}

class _HandheldProgramProgress extends StatelessWidget {
  const _HandheldProgramProgress({required this.program, required this.now});

  final GuideProgram program;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final scheduled = program.scheduled;
    final duration = scheduled.end.difference(scheduled.start).inMilliseconds;
    final elapsed = now.difference(scheduled.start).inMilliseconds;
    return SizedBox(
      height: 3,
      child: FractionallySizedBox(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: duration <= 0 ? 0 : (elapsed / duration).clamp(0, 1),
        child: ColoredBox(color: LineupTheme.of(context).progressFill),
      ),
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

class _HandheldPlayerPicker extends StatelessWidget {
  const _HandheldPlayerPicker({
    this.restoreSleepFocus,
    required this.controller,
    required this.trackDisplays,
  });

  final PlayerCoordinator controller;
  final PlayerTrackDisplayCache trackDisplays;
  final VoidCallback? restoreSleepFocus;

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
    final displays = trackDisplays.forTracks(controller.tracks);
    final tracks = controller.tracks.where((track) => track.type == type);
    final insets = LineupCanvas.contentInsets(context);
    final title = sleep
        ? 'Sleep timer'
        : subtitles
        ? 'Subtitles'
        : 'Audio';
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
          child: FractionallySizedBox(
            widthFactor: 1,
            heightFactor: .62,
            child: Material(
              key: const Key('handheld-player-sheet'),
              color: roles.primarySurface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              clipBehavior: Clip.antiAlias,
              child: _pickerFocus(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        24 + insets.left,
                        12,
                        12 + insets.right,
                        8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: HandheldWordText(
                              title,
                              style: LineupTypography.title(
                                26,
                                90,
                              ).copyWith(color: roles.primaryText),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(54, 54),
                            ),
                            autofocus: true,
                            onPressed: dismiss,
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ),
                    if (controller.trackSelectionError case final error?
                        when !sleep)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                          12 + insets.left,
                          0,
                          12 + insets.right,
                          24 + insets.bottom,
                        ),
                        children: sleep
                            ? [
                                for (final (label, duration) in _sleepChoices)
                                  _option(
                                    roles,
                                    title: label,
                                    selected:
                                        duration == controller.sleepDuration,
                                    onTap: () {
                                      controller.setSleepTimer(duration);
                                      restoreSleepFocus?.call();
                                    },
                                  ),
                              ]
                            : [
                                if (subtitles)
                                  _option(
                                    roles,
                                    title: 'Off',
                                    selected: !tracks.any(
                                      (track) => track.selected,
                                    ),
                                    onTap: () => unawaited(
                                      controller.selectTrack(type, null),
                                    ),
                                  ),
                                for (final track in tracks)
                                  _option(
                                    roles,
                                    title: displays
                                        .displayFor(track)
                                        .primaryText,
                                    detail: displays
                                        .displayFor(track)
                                        .secondaryFacts
                                        .join(' · '),
                                    selected: track.selected,
                                    onTap: () => unawaited(
                                      controller.selectTrack(type, track.id),
                                    ),
                                  ),
                              ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _option(
    LineupThemeRoles roles, {
    required String title,
    String? detail,
    required bool selected,
    required VoidCallback onTap,
  }) => ListTile(
    minTileHeight: 64,
    selected: selected,
    selectedColor: roles.primaryText,
    selectedTileColor: roles.selectedSurface,
    title: Text(title),
    subtitle: detail == null || detail.isEmpty
        ? null
        : Text(
            detail,
            style: LineupTypography.body.copyWith(
              fontSize: 15,
              color: roles.secondaryText,
            ),
          ),
    trailing: selected ? const Icon(Icons.check) : null,
    onTap: onTap,
  );
}
