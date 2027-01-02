import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_focus.dart';
import 'package:material_ui/material_ui.dart';

import '../support/device_profile_test_support.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);

/// A held activation key belongs to the control it was pressed on until it is
/// released.
void main() {
  late FocusNode first, second;
  late int firstPresses, secondPresses;
  late VoidCallback onFirst;

  setUp(() {
    first = FocusNode();
    second = FocusNode();
    firstPresses = secondPresses = 0;
    onFirst = () {};
  });
  tearDown(() {
    first.dispose();
    second.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    DeviceProfile profile = tvProfile,
    bool showFirst = true,
    Widget? extra,
  }) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => DeviceProfileScope(
        profile: profile,
        child: LineupFocusScope(child: child!),
      ),
      home: Scaffold(
        body: Column(
          children: [
            if (showFirst)
              TextButton(
                key: const Key('first'),
                focusNode: first,
                onPressed: () {
                  firstPresses++;
                  onFirst();
                },
                child: const Text('First'),
              ),
            TextButton(
              key: const Key('second'),
              focusNode: second,
              onPressed: () => secondPresses++,
              child: const Text('Second'),
            ),
            ?extra,
          ],
        ),
      ),
    ),
  );

  Future<void> repeat(WidgetTester tester, LogicalKeyboardKey key) async {
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(key);
      await tester.pump();
    }
  }

  for (final profile in [tvProfile, desktopProfile, _handheld]) {
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.gameButtonA,
    ]) {
      testWidgets('a held ${key.keyLabel} never acts on the next control, '
          '${profile.formFactor.name}', (tester) async {
        await pump(tester, profile: profile);
        onFirst = second.requestFocus;
        first.requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(key);
        await tester.pump();
        expect(second.hasPrimaryFocus, isTrue);
        await repeat(tester, key);
        await tester.sendKeyUpEvent(key);
        expect((firstPresses, secondPresses), (1, 0));
        await tester.sendKeyEvent(key);
        expect((firstPresses, secondPresses), (1, 1));
      });
    }

    testWidgets('repeats on the same control act, ${profile.formFactor.name}', (
      tester,
    ) async {
      await pump(tester, profile: profile);
      first.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await repeat(tester, LogicalKeyboardKey.enter);
      expect(firstPresses, 4);
      // Unless the button has ended the press.
      onFirst = () => LineupFocusScope.endHeldPress(first.context!);
      await repeat(tester, LogicalKeyboardKey.enter);
      expect(firstPresses, 5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(firstPresses, 6);
    });
  }

  testWidgets('a control that goes away keeps its press', (tester) async {
    await pump(tester);
    first.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await pump(tester, showFirst: false);
    second.requestFocus();
    await tester.pump();
    await repeat(tester, LogicalKeyboardKey.select);
    expect(secondPresses, 0);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(secondPresses, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a key pressed before the app was there works as before', (
    tester,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await pump(tester);
    second.requestFocus();
    await tester.pump();
    await repeat(tester, LogicalKeyboardKey.enter);
    expect(secondPresses, 3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  });

  testWidgets('arrows and keys held in a text field pass', (tester) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    await pump(tester, extra: TextField(focusNode: field));
    first.requestFocus();
    await tester.pump();
    // Held arrows go on moving the focus.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(second.hasPrimaryFocus, isTrue);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(field.hasPrimaryFocus, isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    // Unhandled, so the platform types it.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space), isFalse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
  });
}
