import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/guide/focused_ticker.dart';

import '../support/text_painter_lifetime.dart';

void main() {
  testWidgets('fits without overflow and keeps ellipsis presentation static', (
    tester,
  ) async {
    await expectTextPaintersReleased(tester, () async {
      await tester.pumpWidget(
        const _Harness(
          child: FocusedTicker(text: 'Short program', focused: true),
        ),
      );

      final textFinder = find.text('Short program');
      final text = tester.widget<Text>(textFinder);
      final initialPosition = tester.getTopLeft(textFinder);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
      expect(tester.getTopLeft(textFinder), initialPosition);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('focused overflow moves after the initial pause', (tester) async {
    await tester.pumpWidget(
      const _Harness(
        child: FocusedTicker(
          text: 'A very long focused program title that must move',
          focused: true,
        ),
      ),
    );
    await tester.pump();
    final textFinder = find.text(
      'A very long focused program title that must move',
    );
    final initialX = tester.getTopLeft(textFinder).dx;

    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.getTopLeft(textFinder).dx, initialX);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(textFinder).dx, lessThan(initialX));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduce motion keeps overflowing text static', (tester) async {
    await tester.pumpWidget(
      const _Harness(
        child: FocusedTicker(
          text: 'A very long focused program title that must stay still',
          focused: true,
          reduceMotion: true,
        ),
      ),
    );
    final textFinder = find.text(
      'A very long focused program title that must stay still',
    );
    final initialX = tester.getTopLeft(textFinder).dx;
    await tester.pump(const Duration(seconds: 3));

    final text = tester.widget<Text>(textFinder);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(tester.getTopLeft(textFinder).dx, initialX);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged rebuild does not restart an active reveal', (
    tester,
  ) async {
    final ticker = FocusedTicker(
      key: ValueKey('ticker'),
      text: 'A very long title whose reveal survives ordinary rebuilds',
      focused: true,
    );
    await tester.pumpWidget(_Harness(child: ticker));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
    final finder = find.text(ticker.text);
    final before = tester.getTopLeft(finder).dx;

    await tester.pumpWidget(
      _Harness(
        child: FocusedTicker(
          key: const ValueKey('ticker'),
          text: ticker.text,
          focused: ticker.focused,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.getTopLeft(finder).dx, lessThan(before));
  });

  testWidgets('RTL overflow travels toward the exposed leading text', (
    tester,
  ) async {
    const text = 'عنوان طويل جدًا يجب أن يتحرك ليكشف النص بالكامل';
    await tester.pumpWidget(
      const _Harness(
        direction: TextDirection.rtl,
        child: FocusedTicker(text: text, focused: true),
      ),
    );
    await tester.pump();
    final initialX = tester.getTopLeft(find.text(text)).dx;
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(find.text(text)).dx, greaterThan(initialX));
  });

  testWidgets('deactivation resets and stops obsolete motion', (tester) async {
    const text = 'A very long title that stops when its surface is inactive';
    await tester.pumpWidget(
      const _Harness(child: FocusedTicker(text: text, focused: true)),
    );
    await tester.pump();
    final initialX = tester.getTopLeft(find.text(text)).dx;
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(find.text(text)).dx, lessThan(initialX));

    await tester.pumpWidget(
      const _Harness(
        child: FocusedTicker(text: text, focused: true, active: false),
      ),
    );
    final resetX = tester.getTopLeft(find.text(text)).dx;
    expect(resetX, initialX);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.getTopLeft(find.text(text)).dx, resetX);
  });

  testWidgets('overflow is measured with the inherited style', (tester) async {
    await tester.pumpWidget(
      const _Harness(
        child: DefaultTextStyle(
          style: TextStyle(fontSize: 14, letterSpacing: 20),
          child: SizedBox(
            width: 140,
            child: FocusedTicker(
              text: 'Seven77',
              focused: true,
              style: TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
    final start = tester.getTopLeft(find.text('Seven77')).dx;
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(find.text('Seven77')).dx, lessThan(start));
  });

  testWidgets('text measurement is reused until text or style changes', (
    tester,
  ) async {
    const text = 'A very long focused program title that must move';
    Widget ticker({
      String value = text,
      bool focused = false,
      double width = 140,
      TextStyle? style,
    }) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: width,
          child: FocusedTicker(text: value, focused: focused, style: style),
        ),
      ),
    );

    await tester.pumpWidget(ticker());
    final measured = debugFocusedTickerMeasureCount;
    await tester.pumpWidget(ticker(focused: true));
    await tester.pumpWidget(ticker(focused: true, width: 120));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(debugFocusedTickerMeasureCount, measured);
    final x = tester.getTopLeft(find.text(text)).dx;
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(find.text(text)).dx, lessThan(x));

    await tester.pumpWidget(ticker(value: 'Another title', focused: true));
    expect(debugFocusedTickerMeasureCount, measured + 1);
    await tester.pumpWidget(
      ticker(
        value: 'Another title',
        focused: true,
        style: const TextStyle(fontSize: 30),
      ),
    );
    expect(debugFocusedTickerMeasureCount, measured + 2);
  });
}

class _Harness extends StatelessWidget {
  const _Harness({required this.child, this.direction = TextDirection.ltr});

  final Widget child;
  final TextDirection direction;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: Center(child: SizedBox(width: 140, child: child)),
    ),
  );
}
