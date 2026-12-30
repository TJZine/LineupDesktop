import 'dart:ui' show Tristate, SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lineup_desktop/platform/device_profile.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/handheld_management.dart';

void main() {
  final field = find.byType(HandheldSelectField<int>);
  final sheet = find.byType(HandheldChoiceSheet<int>);
  late FocusNode focus;
  late List<int> saved;
  setUp(() {
    focus = FocusNode();
    saved = [];
  });
  tearDown(() => focus.dispose());
  Widget view({
    int? value,
    bool enabled = true,
    bool present = true,
    LineupThemeName theme = LineupThemeName.emberSteel,
  }) => DeviceProfileScope(
    profile: const DeviceProfile(
      host: TargetPlatform.android,
      formFactor: FormFactor.handheld,
    ),
    child: MaterialApp(
      theme: LineupTheme.forName(theme, formFactor: FormFactor.handheld),
      home: Scaffold(
        body: present
            ? HandheldSelectField<int>(
                label: 'Style',
                value: value,
                fallbackText: 'Custom',
                focusNode: focus,
                choices: [
                  const HandheldChoice(
                    value: 0,
                    label: 'Unavailable',
                    enabled: false,
                  ),
                  const HandheldChoice(
                    value: 1,
                    label: 'First',
                    labelWidget: Text('Rendered'),
                  ),
                  const HandheldChoice(
                    value: 2,
                    label: 'Disabled',
                    enabled: false,
                  ),
                  for (var i = 3; i <= 30; i++)
                    HandheldChoice(value: i, label: 'Option $i'),
                ],
                onChanged: enabled ? saved.add : null,
              )
            : null,
      ),
    ),
  );

  testWidgets('a focused Satellite Blue choice paints no ink over its label', (
    tester,
  ) async {
    await tester.pumpWidget(view(theme: LineupThemeName.directv));
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final row = tester.element(find.text('Option 3', findRichText: true));
    expect(Focus.of(row).hasFocus, isTrue);
    final ink = Theme.of(row).focusColor;
    expect(ink.a, 1);
    expect(Material.of(row) as RenderObject, isNot(paints..rect(color: ink)));
  });

  testWidgets('disabled choices are skipped by touch, semantics and keys', (
    tester,
  ) async {
    await tester.pumpWidget(view());
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNothing);
    final disabled = tester.getSemantics(
      find.text('Disabled', findRichText: true),
    );
    expect(
      disabled.getSemanticsData().flagsCollection.isEnabled,
      Tristate.isFalse,
    );
    expect(disabled.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    await tester.tap(
      find.text('Disabled', findRichText: true),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('Rendered')).label, 'First');
    expect(Focus.of(tester.element(find.text('Rendered'))).hasFocus, isTrue);
    for (final (key, target) in [
      (LogicalKeyboardKey.arrowDown, 'Option 3'),
      (LogicalKeyboardKey.arrowUp, 'Rendered'),
      (LogicalKeyboardKey.tab, 'Option 3'),
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(
        Focus.of(tester.element(find.text(target, findRichText: true)))
            .hasFocus,
        isTrue,
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(saved, [3]);
    expect(focus.hasPrimaryFocus, isTrue);
    expect(tester.getSemantics(field).label, 'Style, Custom');
  });

  testWidgets(
    'selected choice is visible, Escape and Back restore field focus',
    (tester) async {
      await tester.pumpWidget(view(value: 30));
      for (final key in [
        LogicalKeyboardKey.escape,
        null,
        LogicalKeyboardKey.space,
      ]) {
        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check).hitTestable(), findsOneWidget);
        if (key == null) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.sendKeyEvent(key);
        }
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(focus.hasPrimaryFocus, isTrue);
      }
      expect(saved, [30]);
    },
  );

  testWidgets(
    'stale selection is ignored after disabling or removing the field',
    (tester) async {
      for (final present in [true, false]) {
        await tester.pumpWidget(view(value: 1));
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.pumpWidget(view(present: present, enabled: false));
        await tester.tap(find.text('Option 3', findRichText: true));
        await tester.pumpAndSettle();
        expect(saved, isEmpty);
      }
    },
  );
}
