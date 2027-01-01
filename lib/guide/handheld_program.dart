import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../channels/channel.dart';
import '../channels/channel_artwork.dart';
import '../playback/player_coordinator.dart';
import '../settings/lineup_settings.dart';
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/handheld_sheet.dart' show HandheldSheetHandle;
import '../ui/lineup_canvas.dart';
import '../ui/media_badges.dart';
import '../ui/program_text.dart';
import '../ui/resolved_text_style.dart';
import '../ui/schedule_wall_time.dart';
import '../ui/text_measure.dart';
import 'artwork_band_color.dart';
import 'guide_controller.dart';
import 'guide_program_facts.dart';

/// Keep every part of a remaining time together when a facts line wraps.
String handheldRemainingLabel(Duration remaining) =>
    remainingLabel(remaining).replaceAll(' ', '\u00a0');

double guideLabelWidth(BuildContext context, TextStyle style, String label) =>
    TextMeasure.size(
      text: label,
      style: resolvedTextStyle(context, style),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    ).width;

class HandheldProgramPoster extends StatefulWidget {
  const HandheldProgramPoster({
    required this.controller,
    required this.program,
    super.key,
  });
  final GuideController controller;
  final GuideProgram program;

  @override
  State<HandheldProgramPoster> createState() => _HandheldProgramPosterState();
}

class _HandheldProgramPosterState extends State<HandheldProgramPoster> {
  Object? _identity;
  Future<Uint8List?>? _poster;

  @override
  Widget build(BuildContext context) {
    final item = widget.program.scheduled.item;
    final identity = (
      widget.controller,
      widget.controller.lineup.contentGeneration,
      item.id,
      posterPath(item),
    );
    if (_identity != identity) {
      _identity = identity;
      _poster = widget.controller.artworkFor(widget.program);
    }
    return _GuidePoster(key: ValueKey(identity), poster: _poster!);
  }
}

class _GuidePoster extends StatelessWidget {
  const _GuidePoster({required this.poster, super.key});
  final Future<Uint8List?> poster;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: FutureBuilder<Uint8List?>(
      future: poster,
      builder: (context, snapshot) => switch (snapshot.data) {
        final bytes? => Image.memory(
          bytes,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (context, _, _) => _fallback(context),
        ),
        null => _fallback(context),
      },
    ),
  );

  Widget _fallback(BuildContext context) =>
      ColoredBox(color: LineupTheme.of(context).elevatedSurface);
}

Future<Color?> _handheldBandColor(
  GuideController controller,
  GuideProgram program, {
  Future<Uint8List?>? poster,
}) async {
  final key = controller.artworkBandColorKey(program);
  if (key == null) return null;
  final cached = controller.artworkBandColors.lookup(key);
  if (cached != null) return cached.color;
  final bytes = await (poster ?? controller.artworkFor(program));
  if (bytes == null) return null;
  final color = await ArtworkBandColor.sample(bytes);
  controller.artworkBandColors.store(key, color);
  return color;
}

class HandheldNowStrip extends StatefulWidget {
  const HandheldNowStrip({
    required this.controller,
    this.clock,
    this.actions,
    this.failure,

    required this.channel,
    required this.program,
    super.key,
  });

  final ValueNotifier<DateTime>? clock;
  final Widget? actions;
  final String? failure;
  final GuideController controller;
  final Channel? channel;
  static double thumbnailLeading(BoxConstraints box) =>
      box.hasBoundedHeight && !box.hasTightHeight ? box.minHeight * 16 / 9 : 0;
  final GuideProgram? program;

  static const inset = 20.0;
  static final thumbnailStyle = LineupTypography.title(24, 90);
  static final channelStyle = LineupTypography.small.copyWith(
    fontSize: 15,
    height: 1.2,
  );
  static final titleStyle = LineupTypography.title(26, 90, height: 1.1);

  // The Player centers its labels in the same height the Guide reserves
  // for both labels and the progress line.
  static double heightOf(BuildContext context) {
    double line(TextStyle style) => measureIdentityText(
      context,
      TextMeasure.size,
      'Ag',
      style,
      double.infinity,
      lines: 1,
    ).height;
    return math.max(
      math.max(64, LineupCanvas.minimumTouchExtentOf(context)),
      line(channelStyle) + line(titleStyle) + 28,
    );
  }

  // The thumbnail follows the original 14/24 typography, measured at
  // full width before the picture takes its share. Its height is independent
  // of the fixed one-line strip and the Player controls.
  double thumbnailHeight(BuildContext context, double width) {
    double height(String text, TextStyle style) => measureIdentityText(
      context,
      TextMeasure.size,
      text,
      style,
      math.max(0, width - 2 * inset),
    ).height;
    return 24 +
        height(channelLabel, LineupTypography.small) +
        4 +
        height(title, thumbnailStyle) +
        (program == null ? 0 : 12);
  }

  String get channelLabel =>
      channel == null ? '' : '${channel!.number} · ${channel!.name}';
  String get title => program == null
      ? 'Nothing playing'
      : programTitle(program!.scheduled.item);

  double thumbnailLabelWidth(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(10) <= 12.4) return 0;
    return math.max(
      guideLabelWidth(context, LineupTypography.small, channelLabel),
      guideLabelWidth(context, thumbnailStyle, title),
    );
  }

  @override
  State<HandheldNowStrip> createState() => _HandheldNowStripState();
}

class _HandheldNowStripState extends State<HandheldNowStrip> {
  Object? _posterIdentity;
  Object? _backdropIdentity;
  Future<Color?>? _color;
  Future<Uint8List?>? _backdrop;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final program = widget.program;
    final item = program?.scheduled.item;
    final settings = controller.lineup.settings;
    final mode = settings.guideInfoBackgroundMode;
    final roles = LineupTheme.of(context);
    final generation = controller.lineup.contentGeneration;
    final posterIdentity = (
      mode,
      controller,
      generation,
      item?.id,
      item == null ? null : posterPath(item),
    );
    if (_posterIdentity != posterIdentity) {
      _posterIdentity = posterIdentity;
      _color = program == null || mode != GuideInfoBackgroundMode.bleed
          ? null
          : _handheldBandColor(controller, program);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final physicalRatio = LineupCanvas.physicalPixelRatioOf(context);
        final bucket = CoverResizeImage.bucket;
        // Full and compact layouts share this image. Measuring the strip at
        // both widths must not oscillate between two artwork requests.
        final width =
            (MediaQuery.sizeOf(context).width * physicalRatio / bucket).ceil() *
            bucket;
        final height = (180 * physicalRatio / bucket).ceil() * bucket;
        final identity = (
          controller,
          generation,
          mode,
          item?.id,
          item?.backdrop,
          width,
          height,
        );
        if (_backdropIdentity != identity) {
          _backdropIdentity = identity;
          _backdrop = program == null || mode != GuideInfoBackgroundMode.artwork
              ? null
              : controller.backdropFor(program, width: width, height: height);
        }
        final compact = widget.clock != null && constraints.hasBoundedHeight;
        final reflow = compact && !constraints.hasTightHeight;
        final trailing = constraints.maxWidth - constraints.minWidth;
        final failure = widget.failure;
        final actions = widget.actions;
        final labels = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HandheldWordText(
              widget.channelLabel,
              maxLines: failure == null ? 1 : 3,
              style:
                  (compact
                          ? LineupTypography.small
                          : HandheldNowStrip.channelStyle)
                      .copyWith(color: roles.secondaryText),
            ),
            if (compact || failure != null) const SizedBox(height: 4),
            if (failure != null)
              HandheldWordText(
                failure,
                style: LineupTypography.body.copyWith(color: roles.primaryText),
              )
            else
              HandheldWordText(
                widget.title,
                maxLines: reflow ? 2 : 1,
                semanticsLabel: item == null
                    ? null
                    : programSemanticTitle(item),
                style:
                    (compact
                            ? HandheldNowStrip.thumbnailStyle
                            : HandheldNowStrip.titleStyle)
                        .copyWith(color: roles.primaryText),
              ),
            if (program != null && widget.clock != null) ...[
              const SizedBox(height: 8),
              ValueListenableBuilder<DateTime>(
                valueListenable: widget.clock!,
                builder: (context, now, _) => LinearProgressIndicator(
                  key: const Key('guide-program-progress'),
                  minHeight: 4,
                  value: guideElapsedFraction(program, now),
                  color: roles.progressFill,
                ),
              ),
            ],
          ],
        );
        return FutureBuilder<Color?>(
          future: _color,
          builder: (context, tint) {
            final color = tint.connectionState == ConnectionState.done
                ? tint.data
                : null;
            final fill = mode == GuideInfoBackgroundMode.bleed && color != null
                ? Color.alphaBlend(
                    color.withValues(alpha: .45),
                    roles.primarySurface,
                  )
                : roles.primarySurface;
            return AnimatedContainer(
              key: widget.clock == null
                  ? null
                  : const Key('handheld-guide-now-strip'),
              color: fill,
              duration: settings.reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 400),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (_backdrop != null)
                    Positioned.fill(
                      child: FutureBuilder<Uint8List?>(
                        future: _backdrop,
                        builder: (context, artwork) =>
                            artwork.connectionState != ConnectionState.done ||
                                artwork.data == null
                            ? const SizedBox.shrink()
                            : Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.memory(
                                    artwork.data!,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    excludeFromSemantics: true,
                                    errorBuilder: (_, _, _) =>
                                        const SizedBox.shrink(),
                                  ),
                                  ColoredBox(
                                    color: roles.deepBackground.withValues(
                                      alpha: .68,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  if (compact)
                    SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        HandheldNowStrip.thumbnailLeading(constraints) +
                            HandheldNowStrip.inset,
                        4,
                        math.max(HandheldNowStrip.inset, trailing),
                        4,
                      ),
                      child: labels,
                    )
                  else
                    Container(
                      height: failure == null
                          ? HandheldNowStrip.heightOf(context)
                          : null,
                      width: double.infinity,
                      padding: failure == null
                          ? EdgeInsets.only(
                              left: HandheldNowStrip.inset,
                              right: actions == null
                                  ? HandheldNowStrip.inset
                                  : 10,
                            )
                          : const EdgeInsets.symmetric(
                              horizontal: HandheldNowStrip.inset,
                              vertical: 12,
                            ),
                      child: Row(
                        children: [
                          Expanded(child: labels),
                          if (actions != null) ...[
                            SizedBox(width: failure == null ? 8 : 12),
                            actions,
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

double guideElapsedFraction(GuideProgram program, DateTime now) {
  final scheduled = program.scheduled;
  final elapsed = now.difference(scheduled.start).inMicroseconds;
  final duration = scheduled.end.difference(scheduled.start).inMicroseconds;
  return duration <= 0 ? 0 : (elapsed / duration).clamp(0.0, 1.0);
}

// Only Guide supplies a Watch policy. Player opens an independent inspection,
// without selecting or focusing anything in Guide.
Future<void> showHandheldPlayerProgram(
  BuildContext context,
  PlayerCoordinator player,
  Channel channel,
  GuideProgram program,
) async {
  final clock = _PlayerSheetClock(player);
  await showHandheldProgram(
    context,
    player.guide,
    channel,
    program,
    clock: clock,
    active: () => !clock.expired,
  );
}

// A Navigator can be disposed with the sheet still open. Its pop future is
// not a lifecycle signal. Follow the mounted ListenableBuilder instead.
class _PlayerSheetClock extends ChangeNotifier {
  _PlayerSheetClock(this.player) : generation = player.lineup.contentGeneration;

  final PlayerCoordinator player;
  final int generation;
  Timer? _clock;
  bool expired = false;

  bool get _scopeChanged =>
      player.authorizationTransitionPending ||
      player.authorizationTransitionError != null ||
      player.lineup.contentGeneration != generation;

  void _checkScope() {
    if (!expired && _scopeChanged) {
      expired = true;
      notifyListeners();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      expired = expired || _scopeChanged;
      player.addListener(_checkScope);
      player.lineup.addListener(_checkScope);
      _clock = Timer.periodic(
        const Duration(seconds: 30),
        (_) => notifyListeners(),
      );
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _clock?.cancel();
      player.removeListener(_checkScope);
      player.lineup.removeListener(_checkScope);
    }
  }
}

Future<bool> showHandheldProgram(
  BuildContext context,
  GuideController controller,
  Channel channel,
  GuideProgram program, {
  required Listenable clock,
  required bool Function() active,
  bool Function()? canWatch,
}) async {
  final generation = controller.lineup.contentGeneration;
  // Reprogramming a channel can keep its ID and content generation. Never
  // append that replacement schedule to an airing from the original one.
  final revision = channelScheduleRevision(channel, generation);
  bool sameSchedule() {
    final current = controller.lineup.channels
        .where((c) => c.id == channel.id)
        .firstOrNull;
    return current != null &&
        channelScheduleRevision(current, controller.lineup.contentGeneration) ==
            revision;
  }

  final poster = controller.artworkFor(program);
  final color = _handheldBandColor(controller, program, poster: poster);
  final sheetChanges = Listenable.merge([controller, clock]);

  Future<Object?>? closingTransition;
  final watch = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (context) {
      final route = ModalRoute.of(context);
      if (canWatch == null) closingTransition = route?.completed;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .9,
        ),
        child: ListenableBuilder(
          listenable: sheetChanges,
          builder: (context, _) {
            if (!active()) {
              // The sheet can be covered by another route. Retire only this
              // inspection, even if authorization changed before first paint.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (route != null && route.isActive) {
                  route.navigator?.removeRoute(route);
                }
              });
              return const SizedBox.shrink();
            }
            return _HandheldProgramSheet(
              showWatch: canWatch != null,
              cast: canWatch == null
                  ? controller.castFor(program).cast
                  : const [],
              channel: channel,
              program: program,
              now: controller.now,
              poster: poster,
              color: color,
              later: sameSchedule()
                  ? controller.laterPrograms(program)
                  : const [],
              onWatch: canWatch == null || !canWatch()
                  ? null
                  : () {
                      if (!canWatch()) return;
                      if (route == null || !route.isCurrent) return;
                      closingTransition = route.completed;
                      Navigator.of(context).pop(true);
                    },
            );
          },
        ),
      );
    },
  );

  // Tuning replaces Guide. The reversing sheet can still rebuild for Android
  // metrics changes and must finish before Guide disposes its clock.
  if (closingTransition != null) await closingTransition;
  return watch == true;
}

/// "10:05–10:51 PM · 34m left", on as many lines as it needs. The range breaks
/// at its dash only when it doesn't fit one line without the dot.
class _AiringFacts extends StatelessWidget {
  const _AiringFacts({
    required this.range,
    required this.duration,
    required this.style,
  });

  final String range;
  final String duration;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      bool fits(String text) =>
          guideLabelWidth(context, style, text) <= box.maxWidth;
      final facts = '$range · $duration';
      final closed = tieFactDots('$range ·');
      return Text(
        !fits(closed) && fits(range)
            ? '$range\n${tieCounts(duration, fits: fits)}'
            : tieFactDots(tieCounts(facts, fits: fits)),
        semanticsLabel: facts,
        style: style,
      );
    },
  );
}

class _HandheldProgramSheet extends StatelessWidget {
  const _HandheldProgramSheet({
    required this.channel,
    required this.program,
    required this.now,
    required this.poster,
    required this.color,
    required this.later,
    required this.cast,
    required this.showWatch,
    required this.onWatch,
  });

  final Channel channel;
  final GuideProgram program;
  final DateTime now;
  final Future<Uint8List?> poster;
  final Future<Color?> color;
  final List<GuideProgram> later;
  final List<ChannelCastMember> cast;
  final bool showWatch;
  final VoidCallback? onWatch;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final item = program.scheduled.item;
    final current = program.isCurrentAt(now);
    final start = program.scheduled.start;
    final end = program.scheduled.end;
    // Allow a break at the dash, keeping each period with its time and
    // the separator with the duration.
    final range = programTimeRange(
      context,
      start,
      end,
    ).replaceAll(' ', '\u00a0');
    final duration = current
        ? handheldRemainingLabel(end.difference(now))
        : durationLabel(end.difference(start));
    final episode = [
      ?guideEpisodeCode(context, item),
      if (item.showTitle != null) item.title,
    ].join(' · ');
    final badges = mediaBadges(item, surface: MediaBadgeSurface.guide);
    final secondary = LineupTypography.body.copyWith(
      color: roles.secondaryText,
    );
    void close() => Navigator.of(context).pop();
    final minimum = LineupCanvas.minimumTouchExtentOf(context);
    final buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.square(math.max(56, minimum))),
      visualDensity: VisualDensity.standard,
    );
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: FutureBuilder<Color?>(
        future: color,
        builder: (context, tint) => DecoratedBox(
          key: const Key('handheld-program-sheet'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                if (tint.data case final color?)
                  Color.alphaBlend(
                    color.withValues(alpha: .5),
                    roles.primarySurface,
                  )
                else
                  roles.primarySurface,
                roles.primarySurface,
              ],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Center(
                          child: Container(
                            width: 44,
                            height: 5,
                            decoration: BoxDecoration(
                              color: HandheldSheetHandle.colorOf(context),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 104,
                              child: AspectRatio(
                                aspectRatio: 2 / 3,
                                child: _GuidePoster(poster: poster),
                              ),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  HandheldWordText(
                                    '${channel.number} · ${channel.name}',
                                    style: LineupTypography.small.copyWith(
                                      color: roles.secondaryText,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Semantics(
                                    header: true,
                                    child: HandheldWordText(
                                      programTitle(item),
                                      style: LineupTypography.title(
                                        30,
                                        90,
                                      ).copyWith(color: roles.primaryText),
                                    ),
                                  ),
                                  if (episode.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    HandheldWordText(episode, style: secondary),
                                  ],
                                  const SizedBox(height: 6),
                                  _AiringFacts(
                                    range: range,
                                    duration: duration,
                                    style: secondary,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (badges.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final badge in badges)
                                GuideMediaBadge(label: badge),
                            ],
                          ),
                        ],
                        if (item.summary?.trim().isNotEmpty == true) ...[
                          const SizedBox(height: 14),
                          HandheldWordText(
                            item.summary!,
                            style: LineupTypography.body.copyWith(
                              height: 1.4,
                              color: roles.primaryText,
                            ),
                          ),
                        ],
                        if (cast.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          Semantics(
                            header: true,
                            child: Text(
                              'Cast',
                              style: LineupTypography.control.copyWith(
                                color: roles.primaryText,
                              ),
                            ),
                          ),
                          for (final member in cast) ...[
                            const SizedBox(height: 10),
                            HandheldWordText(
                              member.name,
                              style: LineupTypography.body.copyWith(
                                color: roles.primaryText,
                              ),
                            ),
                            if (member.role case final role?)
                              HandheldWordText(role, style: secondary),
                          ],
                        ],
                        if (later.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          Semantics(
                            header: true,
                            child: Text(
                              'Later on this channel',
                              style: LineupTypography.control.copyWith(
                                color: roles.primaryText,
                              ),
                            ),
                          ),
                          _laterListings(secondary),
                        ],
                        if (showWatch && program.scheduled.start.isAfter(now))
                          Padding(
                            padding: const EdgeInsets.only(top: 20),
                            child: HandheldWordText(
                              'Airs at ${ScheduleWallTime(program.scheduled.start).timeLabel(context)}. Watching tunes channel ${channel.number} now.',
                              style: LineupTypography.body.copyWith(
                                fontSize: 15,
                                color: roles.mutedText,
                              ),
                            ),
                          )
                        else
                          const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
                  child: Row(
                    children: [
                      if (showWatch) ...[
                        Expanded(
                          child: FilledButton.icon(
                            key: const Key('handheld-program-watch'),
                            style: buttonStyle,
                            onPressed: onWatch,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text('Watch channel ${channel.number}'),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ] else
                        const Spacer(),
                      OutlinedButton(
                        style: buttonStyle,
                        onPressed: close,
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _laterListings(TextStyle style) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final times = [
        for (final entry in later)
          ScheduleWallTime(entry.scheduled.start).timeLabel(context),
      ];
      final timeWidth = times
          .map((time) => guideLabelWidth(context, style, time))
          .reduce(math.max)
          .ceilToDouble();
      final titleWidth = box.maxWidth - timeWidth - gap;
      // Reflow the entire list before a column would force a title word to
      // shrink. Keep continuation lines under their own title in either mode.
      final stacked = later.any(
        (entry) => programTitle(entry.scheduled.item)
            .split(RegExp(r'\s+'))
            .any((word) => guideLabelWidth(context, style, word) > titleWidth),
      );

      Widget listing(int index) {
        final item = later[index].scheduled.item;
        final time = Text(times[index], style: style, maxLines: 1);
        final title = HandheldWordText(programTitle(item), style: style);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            container: true,
            excludeSemantics: true,
            label: '${times[index]}  ${programSemanticTitle(item)}',
            child: stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [time, title],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: timeWidth, child: time),
                      const SizedBox(width: gap),
                      Expanded(child: title),
                    ],
                  ),
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < later.length; index++) listing(index),
        ],
      );
    },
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
    return Semantics(
      key: const Key('handheld-guide-failure'),
      liveRegion: true,
      child: HandheldNowStrip(
        controller: controller.guide,
        channel: channel,
        program: null,
        failure: controller.error ?? controller.status.message,
        actions: controller.handheldPlaybackAction == null
            ? null
            : FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: Size.square(
                    math.max(56, LineupCanvas.minimumTouchExtentOf(context)),
                  ),
                ),
                onPressed: controller.recoverHandheldPlayback,
                child: Text(controller.canRetry ? 'Retry' : 'Play'),
              ),
      ),
    );
  }
}
