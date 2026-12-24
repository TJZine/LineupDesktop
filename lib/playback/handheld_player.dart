part of 'player_view.dart';

class _HandheldPortraitPlayer extends StatelessWidget {
  const _HandheldPortraitPlayer({
    required this.controller,
    required this.trackDisplays,
    required this.surface,
    required this.miniGuide,
    required this.scrollStorage,
    required this.onMinimize,
  });

  final PlayerCoordinator controller;
  final PlayerTrackDisplayCache trackDisplays;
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
    final item = program?.scheduled.item;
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
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (channel != null)
                                    Text(
                                      '${channel.number} · ${channel.name}',
                                      style: LineupTypography.small.copyWith(
                                        color: roles.secondaryText,
                                      ),
                                    ),
                                  const SizedBox(height: 6),
                                  HandheldWordText(
                                    item == null
                                        ? 'Nothing playing'
                                        : programTitle(item),
                                    style: LineupTypography.title(
                                      30,
                                      90,
                                    ).copyWith(color: roles.primaryText),
                                  ),
                                  if (item != null)
                                    _HandheldPlayerEpisodeFacts(item: item),
                                  if (program != null)
                                    _HandheldPlayerTiming(
                                      controller: controller,
                                      program: program,
                                      now: now,
                                    ),
                                  if (stopped && action != null) ...[
                                    const SizedBox(height: 16),
                                    _HandheldRecoveryButton(
                                      controller: controller,
                                    ),
                                  ],
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      _trackChip(PlayerTrackType.subtitle),
                                      _trackChip(PlayerTrackType.audio),
                                      _chip(
                                        Icons.bedtime_outlined,
                                        switch (controller.sleepRemaining) {
                                          final remaining? =>
                                            'Sleep · ${durationLabel(remaining)}',
                                          null => 'Sleep',
                                        },
                                        controller.showSleepTimer,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 26),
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

  Widget _trackChip(PlayerTrackType type) {
    final subtitle = type == PlayerTrackType.subtitle;
    final name = subtitle ? 'Subtitles' : 'Audio';
    final tracks = controller.tracks;
    final selected = tracks
        .where((t) => t.type == type && t.selected)
        .firstOrNull;
    final detail = selected == null
        ? (subtitle ? 'Off' : 'Default')
        : trackDisplays.forTracks(tracks).displayFor(selected).compactText;
    return _chip(
      subtitle ? Icons.subtitles_outlined : Icons.audiotrack,
      detail == null ? name : '$name · $detail',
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

  Widget _chip(IconData icon, String label, VoidCallback? onPressed) =>
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)),
        onPressed: onPressed,
        icon: Icon(icon, size: 22),
        label: Text(label),
      );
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

class _HandheldPlayerEpisodeFacts extends StatelessWidget {
  const _HandheldPlayerEpisodeFacts({required this.item});

  final ChannelItem item;

  @override
  Widget build(BuildContext context) {
    final facts = _osdEpisodeFacts(item, handheld: true);
    if (facts == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        facts,
        style: LineupTypography.body.copyWith(
          color: LineupTheme.of(context).secondaryText,
        ),
      ),
    );
  }
}

class _HandheldPlayerTiming extends StatelessWidget {
  const _HandheldPlayerTiming({
    required this.controller,
    required this.program,
    required this.now,
  });

  final PlayerCoordinator controller;
  final GuideProgram program;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final scheduled = program.scheduled;
    final next = controller.nextProgram?.scheduled.item;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        [
          programTimeRange(context, scheduled.start, scheduled.end),
          remainingLabel(
            controller.duration > Duration.zero
                ? controller.duration - controller.position
                : scheduled.end.difference(now),
          ),
          if (next != null) 'Up next ${programTitle(next)}',
        ].join(' · '),
        style: LineupTypography.body.copyWith(
          fontSize: 16,
          color: LineupTheme.of(context).mutedText,
        ),
      ),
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
  const _HandheldRecoveryButton({
    required this.controller,
    this.compact = false,
  });
  final bool compact;
  final PlayerCoordinator controller;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
          : null,
      minimumSize: Size.square(
        math.max(56, LineupCanvas.minimumTouchExtentOf(context)),
      ),
    ),
    onPressed: controller.recoverHandheldPlayback,
    child: Text(controller.canRetry ? 'Retry' : 'Play'),
  );
}

class HandheldGuideFailureStrip extends StatelessWidget {
  const HandheldGuideFailureStrip({
    required this.controller,
    required this.channel,
    super.key,
  });
  final PlayerCoordinator controller;
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Semantics(
      key: const Key('handheld-guide-failure'),
      liveRegion: true,
      child: Container(
        color: roles.primarySurface,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HandheldWordText(
                    '${channel.number} · ${channel.name}',
                    maxLines: 3,
                    style: LineupTypography.small.copyWith(
                      color: roles.secondaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  HandheldWordText(
                    controller.error ?? controller.status.message,
                    style: LineupTypography.body.copyWith(
                      color: roles.primaryText,
                    ),
                  ),
                ],
              ),
            ),
            if (controller.handheldRecoveryChannel != null) ...[
              const SizedBox(width: 12),
              _HandheldRecoveryButton(controller: controller, compact: true),
            ],
          ],
        ),
      ),
    );
  }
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
              child: FocusScope(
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
                            autofocus: restoreSleepFocus != null,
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
