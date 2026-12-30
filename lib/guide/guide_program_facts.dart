import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../channels/channel.dart';
import '../platform/device_profile.dart';
import '../ui/app_theme.dart';
import '../ui/resolved_text_style.dart';
import '../ui/text_measure.dart';

// Match Text's ambient accessibility overrides when budgeting the desktop
// identity. A larger font weight or wider spacing can add a whole line.
T measureIdentityText<T>(
  BuildContext context,
  TextMeasure<T> metric,
  String text,
  TextStyle style,
  double width, {
  int? lines,
}) => metric(
  text: text,
  style: resolvedTextStyle(context, style),
  textDirection: Directionality.of(context),
  textScaler: MediaQuery.textScalerOf(context),
  maxWidth: width,
  maxLines: lines,
  ellipsis: lines == null ? null : '…',
);

class GuideMediaBadge extends StatelessWidget {
  const GuideMediaBadge({required this.label, super.key});
  final String label;

  static TextStyle styleOf(BuildContext context) => Theme.of(context)
      .textTheme
      .labelMedium!
      .copyWith(
        fontSize: Theme.of(context).textTheme.labelMedium?.fontSize ?? 18,
      );

  static const spacing = 6.0;
  static const runSpacing = 4.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 10, vertical: 4);

  static double wrapHeight(
    BuildContext context,
    List<String> labels,
    double width,
  ) {
    final style = GuideMediaBadge.styleOf(context);
    var height = 0.0;
    var runWidth = 0.0;
    var runHeight = 0.0;
    for (final label in labels) {
      final size = measureIdentityText(
        context,
        TextMeasure.size,
        label,
        style,
        math.max(0, width - _padding.horizontal),
      );
      final badgeWidth = size.width + _padding.horizontal;
      if (runWidth > 0 && runWidth + spacing + badgeWidth > width) {
        height += runHeight + runSpacing;
        runWidth = 0;
        runHeight = 0;
      }
      runWidth += (runWidth == 0 ? 0 : spacing) + badgeWidth;
      runHeight = math.max(runHeight, size.height + _padding.vertical);
    }
    return height + runHeight;
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: roles.elevatedSurface.withValues(alpha: .82),
        border: Border.all(color: roles.subtleBorder),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: _padding,
        child: Text(
          label,
          style: GuideMediaBadge.styleOf(context),
          maxLines: DeviceProfile.of(context).isTv ? 1 : null,
          overflow: DeviceProfile.of(context).isTv
              ? TextOverflow.ellipsis
              : null,
        ),
      ),
    );
  }
}

String? guideEpisodeCode(BuildContext context, ChannelItem item) {
  final season = item.seasonNumber;
  final episode = item.episodeNumber;
  if (season == null || episode == null) return null;
  if (DeviceProfile.of(context).isHandheld) return 'S$season E$episode';
  return 'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';
}
