import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/ui/program_text.dart';
import 'package:material_ui/material_ui.dart';

ChannelItem _item(String title, {String? show}) => ChannelItem(
  id: 'item',
  title: title,
  showTitle: show,
  duration: const Duration(minutes: 30),
);

void main() {
  test('an episode goes by its series and announces both names', () {
    final episode = _item('Off Ramp', show: 'The Leftovers');
    expect(programTitle(episode), 'The Leftovers');
    expect(programSemanticTitle(episode), 'The Leftovers, Off Ramp');

    for (final film in [_item('Breakwater'), _item('Breakwater', show: ' ')]) {
      expect(programTitle(film), 'Breakwater');
      expect(programSemanticTitle(film), 'Breakwater');
    }
    expect(programSemanticTitle(_item('Rota', show: 'Rota')), 'Rota');
  });

  test('durations round up unless they describe elapsed time', () {
    const second = Duration(seconds: 1);
    for (final (value, up, down) in [
      (Duration.zero, '0m', '0m'),
      (-second, '0m', '0m'),
      (second, '1m', '0m'),
      (const Duration(minutes: 42), '42m', '42m'),
      (const Duration(minutes: 59) + second, '1h', '59m'),
      (const Duration(hours: 2), '2h', '2h'),
      (const Duration(hours: 2, minutes: 13), '2h 13m', '2h 13m'),
    ]) {
      expect(durationLabel(value), up);
      expect(durationLabel(value, roundUp: false), down);
    }
    expect(remainingLabel(const Duration(minutes: 114)), '1h 54m left');
  });

  testWidgets('a time range names a shared period once', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      ),
    );
    String range(DateTime start, Duration length) =>
        programTimeRange(context, start, start.add(length));
    expect(
      range(DateTime(2026, 12, 22, 22, 56), const Duration(minutes: 46)),
      '10:56–11:42 PM',
    );
    expect(
      range(DateTime(2026, 12, 22, 23, 36), const Duration(minutes: 128)),
      '11:36 PM–1:44 AM',
    );
  });
}
