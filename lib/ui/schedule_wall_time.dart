import 'package:material_ui/material_ui.dart';

extension type ScheduleWallTime._(DateTime _local) {
  ScheduleWallTime(DateTime instant) : this._(instant.toLocal());

  String relativeDay(DateTime now) {
    final today = now.toLocal();
    if (DateUtils.isSameDay(today, _local)) return 'Today';
    if (DateUtils.isSameDay(
      DateTime(today.year, today.month, today.day + 1),
      _local,
    )) {
      return 'Tomorrow';
    }
    return const [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ][_local.weekday - 1];
  }

  bool get isMidnight => _local.hour == 0 && _local.minute == 0;

  String get markerLabel {
    final hour = _local.hour % 12;
    return '${hour == 0 ? 12 : hour}:${_local.minute.toString().padLeft(2, '0')}';
  }

  String timeLabel(BuildContext context) => MaterialLocalizations.of(context)
      .formatTimeOfDay(
        TimeOfDay.fromDateTime(_local),
        alwaysUse24HourFormat: false,
      );

  String dateLabel(BuildContext context) =>
      MaterialLocalizations.of(context).formatMediumDate(_local);

  String headerLabel(BuildContext context) =>
      '${dateLabel(context)}  ·  ${timeLabel(context)}';
}
