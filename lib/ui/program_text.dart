import 'package:material_ui/material_ui.dart';

import '../channels/channel.dart';
import 'schedule_wall_time.dart';

/// The one-line name of a program: an episode goes by its series.
String programTitle(ChannelItem item) {
  final series = item.showTitle?.trim();
  return series == null || series.isEmpty ? item.title : series;
}

/// Both names for assistive technology, where a slot shows only the series.
String programSemanticTitle(ChannelItem item) {
  final name = programTitle(item);
  final title = item.title.trim();
  return title.isEmpty || title == name.trim() ? name : '$name, $title';
}

/// "10:56–11:42 PM", or "11:36 PM–1:44 AM" when the period changes.
String programTimeRange(BuildContext context, DateTime start, DateTime end) =>
    joinTimeLabels(
      ScheduleWallTime(start).timeLabel(context),
      ScheduleWallTime(end).timeLabel(context),
    );

/// [programTimeRange] for a caller that already holds both time labels.
String joinTimeLabels(String from, String to) {
  final period = RegExp(r'\s(AM|PM)$').firstMatch(to)?.group(0);
  return period != null && from.endsWith(period)
      ? '${from.substring(0, from.length - period.length)}–$to'
      : '$from–$to';
}

/// "42m", "2h" or "2h 13m". Partial minutes round up, so a program still on
/// never reads "0m left"; pass [roundUp] false for elapsed time.
String durationLabel(Duration duration, {bool roundUp = true}) {
  final value = duration.isNegative ? Duration.zero : duration;
  final total =
      value.inMinutes +
      (roundUp && value.inMicroseconds % Duration.microsecondsPerMinute > 0
          ? 1
          : 0);
  final hours = total ~/ 60;
  final minutes = total % 60;
  if (hours == 0) return '${minutes}m';
  return minutes == 0 ? '${hours}h' : '${hours}h ${minutes}m';
}

String remainingLabel(Duration remaining) => '${durationLabel(remaining)} left';
