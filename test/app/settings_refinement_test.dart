import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/settings_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/settings/subtitle_style.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

import '../support/golden_test_support.dart';
import '../support/ui_fixture.dart';

Future<void> show(
  WidgetTester tester,
  FixtureController controller, {
  Size size = const Size(1920, 1080),
  bool tv = false,
  SettingsCategory category = SettingsCategory.appearance,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(
        controller.settings.theme,
        formFactor: profileFor(tv).formFactor,
      ),
      builder: (context, child) => DeviceProfileScope(
        profile: profileFor(tv),
        child: LineupCanvas(child: child!),
      ),
      home: Scaffold(
        body: SettingsView(controller: controller, category: category),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(1920, 1080), const Size(960, 720)]) {
    testWidgets('swatches select and wrap at $size', (tester) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await show(tester, controller, size: size);
      final first = find.byKey(const ValueKey('settings-theme-emberSteel'));
      final last = find.byKey(const ValueKey('settings-theme-swiss'));
      expect(
        find.byKey(const ValueKey('settings-field-Theme')),
        findsOneWidget,
      );
      final buttons = find.byWidgetPredicate(
        (w) =>
            w is OutlinedButton && w.key.toString().contains('settings-theme-'),
      );
      expect(buttons, findsNWidgets(4));
      final rects = buttons
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .toList();
      expect(rects[0].top == rects[3].top, size.width == 1920);
      await tester.ensureVisible(last);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(controller.settings.theme, LineupThemeName.swiss);
      final preview = tester.widget<Container>(
        find.byKey(const ValueKey('settings-theme-preview-swiss')),
      );
      expect((preview.decoration as BoxDecoration).border!.top.width, 3);
      expect(first, findsOneWidget);
    });
  }
  testWidgets('TV rail enters first swatch before and after category rebuild', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    await show(tester, controller, tv: true);
    final first = find.byKey(const ValueKey('settings-theme-emberSteel'));
    final appearance = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Appearance').first)
        .focusNode!;
    expect(appearance.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      tester.widget<OutlinedButton>(first).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final second = find.byKey(const ValueKey('settings-theme-slatePine'));
    expect(
      tester.widget<OutlinedButton>(second).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.settings.theme, LineupThemeName.slatePine);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(
      tester.widget<OutlinedButton>(first).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(appearance.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    // Enter Appearance before its dwell timer fires: entry owns the rebuild
    // and must wait for the recreated swatches to attach their focus nodes.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      tester.widget<OutlinedButton>(first).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    expect(controller.settings.theme, LineupThemeName.slatePine);
    expect(tester.takeException(), isNull);
  });
  for (final config in [
    (size: const Size(1280, 720), tv: false, columns: false),
    (size: const Size(1512, 945), tv: false, columns: true),
    (size: const Size(1920, 1080), tv: true, columns: true),
  ]) {
    testWidgets('subtitle pages fit and restore focus at $config', (
      tester,
    ) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await show(
        tester,
        controller,
        size: config.size,
        tv: config.tv,
        category: SettingsCategory.subtitles,
      );
      final rows = find.byKey(const ValueKey('subtitle-rows'));
      final preview = find.byKey(const ValueKey('subtitle-preview'));
      expect(tester.getSize(preview).aspectRatio, closeTo(16 / 9, .01));
      expect(
        tester.getRect(preview).left >= tester.getRect(rows).right,
        config.columns,
      );
      final customise = find.byKey(
        const ValueKey('subtitle-field-subtitleCustomise'),
      );
      await tester.ensureVisible(customise);
      await tester.pumpAndSettle();
      final position = find.byKey(
        const ValueKey('subtitle-field-subtitlePosition'),
      );
      final row = tester.getRect(customise);
      final field = tester.getRect(position);
      final chevron = find.descendant(
        of: customise,
        matching: find.byIcon(Icons.chevron_right),
      );
      expect(row.right, greaterThanOrEqualTo(field.right));
      expect(tester.getRect(chevron).right, closeTo(field.right, .1));
      expect(
        tester.getRect(find.text('Customize')).left,
        lessThan(row.center.dx),
      );
      if (config.tv) {
        expect(
          tester.getRect(find.text('Customize')).left,
          closeTo(tester.getRect(find.text('Position')).left, .1),
        );
      }
      await tester.tapAt(Offset(row.left + 16, row.center.dy));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subtitle-field-subtitlePreset')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('subtitle-field-subtitleTextColor')),
        findsOneWidget,
      );
      expect(preview, findsOneWidget);
      if (!config.columns) {
        await tester.drag(rows, const Offset(0, 1600));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(preview).top,
          closeTo(tester.getRect(rows).top, .1),
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subtitle-field-subtitlePreset')),
        findsOneWidget,
      );
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'subtitleCustomise',
      );
      final viewport = tester.getRect(rows);
      final restored = tester.getRect(customise);
      expect(restored.top, greaterThanOrEqualTo(viewport.top - .1));
      expect(restored.bottom, lessThanOrEqualTo(viewport.bottom + .1));
      if (config.tv) {
        final helper = find.text(
          'Text, edges, background and window · 10 options',
        );
        final roles = LineupTheme.of(tester.element(find.byType(SettingsView)));
        expect(
          tester.widget<Text>(helper).style?.color,
          roles.focusSecondaryText,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('TV device subtitle style enters an enabled Customise control', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: const LineupScenario(
        settings: LineupSettings(
          subtitleStyle: SubtitleStyle(useDeviceStyle: true),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await show(
      tester,
      controller,
      tv: true,
      category: SettingsCategory.subtitles,
    );
    final rail = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Subtitles').first)
        .focusNode!;
    expect(rail.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final customise = find.byKey(
      const ValueKey('subtitle-field-subtitleCustomise'),
    );
    final invoke = tester.widget<TextButton>(customise).focusNode!;
    for (var i = 0; i < 5 && !invoke.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(invoke.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final bold = tester.widget<Switch>(
      find.byKey(const ValueKey('subtitle-field-subtitleBold')),
    );
    expect(bold.onChanged, isNotNull);
    expect(bold.focusNode!.hasPrimaryFocus, isTrue);
    final color = find.descendant(
      of: find.byKey(const ValueKey('subtitle-field-subtitleTextColor')),
      matching: find.byType(DropdownButton<SubtitleColor>),
    );
    expect(
      tester.widget<DropdownButton<SubtitleColor>>(color).onChanged,
      isNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(rail.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(bold.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextButton>(customise).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    expect(
      find.byKey(const ValueKey('subtitle-field-subtitlePreset')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('subtitle-field-subtitleBold')),
      findsNothing,
    );
    expect(
      controller.settings.subtitleStyle,
      const SubtitleStyle(useDeviceStyle: true),
    );
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final category in SettingsCategory.values.where(
    (c) => c != SettingsCategory.subtitles,
  )) {
    testWidgets('content width capped in ${category.name}', (tester) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await show(tester, controller, category: category);
      expect(
        tester.getSize(find.byKey(const Key('settings-content-column'))).width,
        lessThanOrEqualTo(1040),
      );
    });
  }

  for (final (:size, :scale, :tv, :swatch) in [
    (size: const Size(1920, 1080), scale: 1.0, tv: true, swatch: 0),
    (size: const Size(1920, 1080), scale: 1.3, tv: true, swatch: 0),
    (size: const Size(1280, 720), scale: 1.3, tv: false, swatch: 0),
    (size: const Size(1280, 720), scale: 1.5, tv: false, swatch: 2),
    (size: const Size(960, 720), scale: 1.0, tv: false, swatch: 3),
  ]) {
    testWidgets(
      'Down from swatch $swatch visits every row at $size, text $scale, TV $tv',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = FixtureController();
        addTearDown(controller.dispose);
        await show(tester, controller, size: size, tv: tv);
        final theme = tester
            .widget<OutlinedButton>(
              find.byKey(
                ValueKey(
                  'settings-theme-${LineupThemeName.values[swatch].name}',
                ),
              ),
            )
            .focusNode!;
        theme.requestFocus();
        await tester.pumpAndSettle();
        final rows = [
          find.byKey(
            const ValueKey('settings-field-Guide information background'),
          ),
          find.byType(Switch),
          find.byKey(const ValueKey('settings-field-Player overlays')),
        ];
        bool focused(Finder control) => tester
            .getRect(control)
            .contains(FocusManager.instance.primaryFocus!.rect.center);
        for (final row in rows) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(focused(row), isTrue);
        }
        for (final row in rows.reversed.skip(1)) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          expect(focused(row), isTrue);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(theme.hasPrimaryFocus, isTrue);
      },
    );
  }
}
