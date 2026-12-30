import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/settings_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/playback/device_captions.dart';
import 'package:lineup_desktop/playback/subtitle_appearance_source.dart';
import 'package:lineup_desktop/playback/subtitle_layer.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/settings/subtitle_style.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';

import '../support/golden_test_support.dart';
import '../support/ui_fixture.dart';

Finder subtitleRow(String name) => name == 'subtitleCustomise'
    ? field('Customise')
    : find.byKey(ValueKey('subtitle-row-$name'));

Finder field(String name) =>
    find.byKey(ValueKey('subtitle-field-subtitle$name'));

Future<void> showSettings(
  WidgetTester tester,
  FixtureController controller, {
  Size size = const Size(1920, 1080),
  bool tv = false,
  double text = 1,
  SubtitleAppearanceSource? source,
  KeyEventResult Function(FocusNode, KeyEvent)? parentOnKeyEvent,
}) async {
  debugDefaultTargetPlatformOverride ??= TargetPlatform.macOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(
        controller.settings.theme,
        largeFocusIndicators: controller.settings.largeFocusIndicators,
        formFactor: profileFor(tv).formFactor,
      ),
      builder: (context, child) {
        final content = DeviceProfileScope(
          profile: profileFor(tv),
          child: LineupCanvas(child: child!),
        );
        return parentOnKeyEvent == null
            ? content
            : Focus(
                canRequestFocus: false,
                onKeyEvent: parentOnKeyEvent,
                child: content,
              );
      },
      home: Scaffold(
        body: SettingsView(
          controller: controller,
          category: SettingsCategory.subtitles,
          subtitleAppearance: source,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pumpFontNotifications(WidgetTester tester) async {
  // FontLoader notifies flutter/system on the engine's event loop. Let it
  // deliver the message, then paint the scheduled text layout before teardown.
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
}

Future<void> reveal(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    final customise = field('Customise');
    if (customise.evaluate().isNotEmpty) {
      await tester.ensureVisible(customise);
      await tester.tap(customise);
    } else {
      await tester.tap(find.byKey(const ValueKey('subtitle-customise-back')));
    }
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }
  final scroll = find
      .descendant(
        of: find.byKey(const ValueKey('subtitle-rows')),
        matching: find.byType(Scrollable),
      )
      .first;
  final state = tester.state<ScrollableState>(scroll);
  if (target.evaluate().isEmpty) {
    state.position.jumpTo(0);
    await tester.pumpAndSettle();
    for (var i = 0; i < 100 && target.evaluate().isEmpty; i++) {
      state.position.jumpTo(
        (state.position.pixels + 180).clamp(0, state.position.maxScrollExtent),
      );
      await tester.pumpAndSettle();
    }
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

DropdownButton<T> dropdown<T>(WidgetTester tester, String name) =>
    tester.widget<DropdownButton<T>>(
      find.descendant(
        of: field(name),
        matching: find.byType(DropdownButton<T>),
      ),
    );

SubtitleAppearance preview(WidgetTester tester) =>
    tester.widget<SubtitleLayer>(find.byType(SubtitleLayer)).appearance.value;

void subtitleTest(
  String description,
  WidgetTesterCallback body, {
  bool semanticsEnabled = false,
}) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }, semanticsEnabled: semanticsEnabled);
}

void main() {
  setUpAll(loadPinnedTestFonts);

  for (final config in [
    for (final theme in LineupThemeName.values)
      for (final large in [false, true]) (theme: theme, large: large, tv: true),
    (theme: LineupThemeName.emberSteel, large: false, tv: false),
  ]) {
    subtitleTest('subtitle row ink follows focus ${config.theme.name} '
        'tv=${config.tv} large=${config.large}', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final controller = FixtureController(
        scenario: LineupScenario(
          settings: LineupSettings(
            theme: config.theme,
            largeFocusIndicators: config.large,
          ),
        ),
      );
      addTearDown(controller.dispose);
      await showSettings(tester, controller, tv: config.tv);
      final roles = LineupTheme.of(tester.element(find.byType(SettingsView)));
      final rail = tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Subtitles').first,
          )
          .focusNode!;
      Color paintedText(Finder text) => tester
          .renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          )
          .text
          .style!
          .color!;
      double contrast(Color a, Color b) {
        final first = a.computeLuminance();
        final second = b.computeLuminance();
        return (first > second)
            ? (first + .05) / (second + .05)
            : (second + .05) / (first + .05);
      }

      for (final (name, label, helper) in [
        (
          'Device',
          'Use device subtitle settings',
          'Uses the caption style from Android settings. Position and Bold stay here.',
        ),
        ('Size', 'Size', null),
        ('Bold', 'Bold', null),
        (
          'Styled',
          'Apply my style to styled subtitles',
          'ASS/SSA dialogue uses your style. Signs and author positioning are dropped.',
        ),
      ]) {
        await reveal(tester, field(name));
        rail.requestFocus();
        await tester.pumpAndSettle();
        final row = find.byKey(ValueKey('subtitle-row-subtitle$name'));
        final labelText = find.descendant(of: row, matching: find.text(label));
        final helperText = helper == null
            ? null
            : find.descendant(of: row, matching: find.text(helper));
        expect(paintedText(labelText), roles.primaryText);
        if (helperText != null) {
          expect(paintedText(helperText), roles.secondaryText);
        }
        final size = tester.getSize(row);
        final node = name == 'Size'
            ? dropdown<SubtitleSize>(tester, name).focusNode!
            : tester.widget<Switch>(field(name)).focusNode!;
        node.requestFocus();
        await tester.pumpAndSettle();
        expect(node.hasFocus, isTrue);
        expect(tester.getSize(row), size);
        final fill = find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).color ==
                    roles.focusedSurface,
          ),
        );
        expect(fill, config.tv ? findsOneWidget : findsNothing);
        expect(
          paintedText(labelText),
          config.tv ? roles.onFocus : roles.primaryText,
        );
        if (helperText != null) {
          expect(
            paintedText(helperText),
            config.tv ? roles.focusSecondaryText : roles.secondaryText,
          );
        }
        if (config.tv) {
          final background =
              (tester.widget<Container>(fill).decoration! as BoxDecoration)
                  .color!;
          expect(
            contrast(paintedText(labelText), background),
            greaterThanOrEqualTo(4.5),
          );
          if (helperText != null) {
            expect(
              contrast(paintedText(helperText), background),
              greaterThanOrEqualTo(4.5),
            );
          }
        }
        rail.requestFocus();
        await tester.pumpAndSettle();
        expect(rail.hasFocus, isTrue);
        expect(paintedText(labelText), roles.primaryText);
        if (helperText != null) {
          expect(paintedText(helperText), roles.secondaryText);
        }
        expect(fill, findsNothing);
      }
    });
  }

  subtitleTest(
    'repeated choices keep focus, deduplicate, and compose with reset in action order',
    (tester) async {
      final store = _QueuedStore();
      final controller = FixtureController(store: store);
      addTearDown(controller.dispose);
      await showSettings(tester, controller);
      final size = dropdown<SubtitleSize>(tester, 'Size');
      size.focusNode!.requestFocus();
      await tester.pump();
      size.onChanged!(SubtitleSize.p150);
      size.onChanged!(SubtitleSize.p150);
      await tester.pump();
      expect(dropdown<SubtitleSize>(tester, 'Size').onChanged, isNotNull);
      expect(size.focusNode!.hasFocus, isTrue);
      expect(preview(tester).scale, 1.5);
      dropdown<SubtitleSize>(tester, 'Size').onChanged!(SubtitleSize.p200);
      dropdown<SubtitlePosition>(tester, 'Position').onChanged!(
        SubtitlePosition.higher,
      );
      await reveal(tester, field('Reset'));
      tester.widget<OutlinedButton>(field('Reset')).onPressed!();
      await reveal(tester, field('Position'));
      dropdown<SubtitlePosition>(tester, 'Position').onChanged!(
        SubtitlePosition.highest,
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Saving…'), findsWidgets);
      expect(preview(tester).scale, 1);
      expect(preview(tester).raise, .15);
      for (var i = 0; i < 5; i++) {
        expect(store.calls, i + 1);
        store.finish();
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(store.calls, 5);
      expect(
        controller.settings.subtitleStyle,
        const SubtitleStyle(position: SubtitlePosition.highest),
      );
    },
  );

  subtitleTest(
    'failed earlier save restores committed field and retains later pending preview',
    (tester) async {
      final store = _QueuedStore();
      final controller = FixtureController(store: store);
      addTearDown(controller.dispose);
      await showSettings(tester, controller);
      dropdown<SubtitleSize>(tester, 'Size').onChanged!(SubtitleSize.p150);
      dropdown<SubtitlePosition>(tester, 'Position').onChanged!(
        SubtitlePosition.higher,
      );
      await tester.pump();
      store.finish(fail: true);
      await tester.pumpAndSettle();
      expect(preview(tester).scale, 1);
      expect(preview(tester).raise, .1);
      expect(
        find.text('Could not save. The previous value was restored.'),
        findsOneWidget,
      );
      store.finish();
      await tester.pumpAndSettle();
      expect(
        controller.settings.subtitleStyle.position,
        SubtitlePosition.higher,
      );
    },
  );

  subtitleTest(
    'device mode disables look fields, composes pending raw snapshot and Reset preserves it',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final store = _QueuedStore();
      final controller = FixtureController(
        store: store,
        scenario: const LineupScenario(
          settings: LineupSettings(
            subtitleStyle: SubtitleStyle(useDeviceStyle: true, bold: true),
          ),
        ),
      );
      addTearDown(controller.dispose);
      final client = DeviceCaptionsClient(platform: TargetPlatform.android);
      client.value = const DeviceCaptions(
        enabled: false,
        fontScale: 1.5,
        foreground: 0xffffff00,
        typeface: SubtitleFont.serif,
      );
      final source = SubtitleAppearanceSource(
        lineup: controller,
        deviceCaptions: client,
        platform: TargetPlatform.android,
      );
      addTearDown(source.dispose);
      await showSettings(tester, controller, source: source);
      expect(find.textContaining('Captions are off there'), findsOneWidget);
      expect(preview(tester).scale, 1.5);
      for (final name in [
        'Preset',
        'Size',
        'TextColor',
        'TextOpacity',
        'Font',
        'Edge',
        'EdgeColor',
        'BackgroundOpacity',
        'BackgroundColor',
        'WindowOpacity',
        'WindowColor',
      ]) {
        await reveal(tester, field(name));
        final button = find.descendant(
          of: field(name),
          matching: find.byWidgetPredicate((w) => w is DropdownButton),
        );
        expect(
          (tester.widget(button) as dynamic).onChanged,
          isNull,
          reason: name,
        );
      }
      await reveal(tester, field('Position'));
      dropdown<SubtitlePosition>(tester, 'Position').onChanged!(
        SubtitlePosition.highest,
      );
      await tester.pump();
      expect(preview(tester).raise, .15);
      expect(preview(tester).bold, isTrue);
      await reveal(tester, field('Reset'));
      tester.widget<OutlinedButton>(field('Reset')).onPressed!();
      await tester.pump();
      expect(preview(tester).bold, isFalse);
      store.finish();
      await tester.pump();
      store.finish();
      await tester.pumpAndSettle();
      expect(
        controller.settings.subtitleStyle,
        const SubtitleStyle(useDeviceStyle: true),
      );
      expect(tester.widget<OutlinedButton>(field('Reset')).onPressed, isNull);
      await pumpFontNotifications(tester);
    },
  );

  subtitleTest(
    'box and edge dependencies expose disabled semantics with group names',
    (tester) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);

      await showSettings(tester, controller);
      for (final name in ['BackgroundColor', 'WindowColor']) {
        await reveal(tester, field(name));
        final data = tester.getSemantics(field(name)).getSemanticsData();
        expect(
          data.label,
          contains(
            name == 'BackgroundColor' ? 'Background Color' : 'Window Color',
          ),
        );
        expect(data.flagsCollection.isEnabled, Tristate.isFalse);
      }
      await reveal(tester, field('Edge'));
      dropdown<SubtitleEdge>(tester, 'Edge').onChanged!(SubtitleEdge.none);
      await tester.pumpAndSettle();
      expect(dropdown<SubtitleColor>(tester, 'EdgeColor').onChanged, isNull);
      expect(
        tester.getSemantics(field('Edge')).getSemanticsData().label,
        contains('Edge Style'),
      );
      await reveal(tester, field('BackgroundOpacity'));
      dropdown<SubtitleBoxOpacity>(tester, 'BackgroundOpacity').onChanged!(
        SubtitleBoxOpacity.full,
      );
      await tester.pumpAndSettle();
      expect(
        dropdown<SubtitleColor>(tester, 'BackgroundColor').onChanged,
        isNotNull,
      );
    },
    semanticsEnabled: true,
  );

  subtitleTest(
    'TV Custom opens at Standard; Back cancels and Left returns to rail',
    (tester) async {
      final controller = FixtureController(
        scenario: const LineupScenario(
          settings: LineupSettings(
            subtitleStyle: SubtitleStyle(textColor: SubtitleColor.cyan),
          ),
        ),
      );
      addTearDown(controller.dispose);
      await showSettings(
        tester,
        controller,
        tv: true,
        size: const Size(960, 540),
      );
      expect(find.text('Use device subtitle settings'), findsNothing);
      final trigger = dropdown<SubtitlePreset>(tester, 'Preset');
      trigger.focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<InkWell>(),
        isNotNull,
      );
      expect(controller.settings.subtitleStyle.textColor, SubtitleColor.cyan);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(trigger.focusNode!.hasFocus, isTrue);
      expect(controller.settings.subtitleStyle.textColor, SubtitleColor.cyan);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.settings.subtitleStyle.preset, SubtitlePreset.standard);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(trigger.focusNode!.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(trigger.focusNode!.hasFocus, isTrue);
    },
  );

  subtitleTest(
    'device fallback and failed refresh retain displayed composition',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final controller = FixtureController(
        scenario: const LineupScenario(
          settings: LineupSettings(
            subtitleStyle: SubtitleStyle(
              useDeviceStyle: true,
              size: SubtitleSize.p200,
            ),
          ),
        ),
      );
      addTearDown(controller.dispose);
      final client = DeviceCaptionsClient(platform: TargetPlatform.android);
      final source = SubtitleAppearanceSource(
        lineup: controller,
        deviceCaptions: client,
        platform: TargetPlatform.android,
      );
      addTearDown(source.dispose);
      await showSettings(tester, controller, source: source);
      expect(preview(tester).scale, 2);
      expect(find.textContaining('Captions are off there'), findsNothing);
      client.value = const DeviceCaptions(enabled: false, fontScale: 1.5);
      await tester.pumpAndSettle();
      expect(preview(tester).scale, 1.5);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('lineup/device_captions'),
            (call) async => throw PlatformException(code: 'synthetic'),
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('lineup/device_captions'),
              null,
            ),
      );
      await client.read();
      await tester.pumpAndSettle();
      expect(preview(tester).scale, 1.5);
      expect(find.textContaining('Captions are off there'), findsOneWidget);
    },
  );

  subtitleTest(
    'later same-field choice survives failure and clears stale feedback',
    (tester) async {
      final store = _QueuedStore();
      final controller = FixtureController(store: store);
      addTearDown(controller.dispose);
      await showSettings(tester, controller);
      dropdown<SubtitleSize>(tester, 'Size').onChanged!(SubtitleSize.p150);
      dropdown<SubtitleSize>(tester, 'Size').onChanged!(SubtitleSize.p200);
      await tester.pump();
      store.finish(fail: true);
      await tester.pumpAndSettle();
      expect(preview(tester).scale, 2);
      store.finish();
      await tester.pumpAndSettle();
      expect(controller.settings.subtitleStyle.size, SubtitleSize.p200);
      expect(find.textContaining('Could not save.'), findsNothing);
    },
  );

  for (final tv in [false, true]) {
    subtitleTest('Customize clears the fade on entry and Back, TV=$tv', (
      tester,
    ) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await showSettings(
        tester,
        controller,
        tv: tv,
        size: const Size(1024, 600),
        text: 1.3,
      );
      final viewport = find.byKey(const ValueKey('subtitle-rows'));
      final button = field('Customise');
      final focus = tester.widget<TextButton>(button).focusNode!;
      void expectClear() {
        final bounds = tester.getRect(viewport);
        final scale = bounds.height / tester.getSize(viewport).height;
        expect(focus.hasPrimaryFocus, isTrue);
        expect(
          tester.getRect(button).top,
          greaterThanOrEqualTo(bounds.top - .1),
        );
        expect(
          tester.getRect(button).bottom,
          lessThanOrEqualTo(bounds.bottom - 40 * scale + .1),
        );
      }

      dropdown<SubtitlePosition>(tester, 'Position').focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(
        tv ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.tab,
      );
      await tester.pumpAndSettle();
      expectClear();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subtitle-customise-back')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expectClear();
    });
  }

  subtitleTest('720p desktop shows two whole rows below a complete preview', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    await showSettings(tester, controller, size: const Size(1280, 720));
    final rows = find.byKey(const ValueKey('subtitle-rows'));
    void expectEntry(List<String> names) {
      final viewport = tester.getRect(rows);
      final scale = viewport.height / tester.getSize(rows).height;
      final picture = tester.getRect(
        find.byKey(const ValueKey('subtitle-preview')),
      );
      expect(picture.top, greaterThanOrEqualTo(viewport.top - .1));
      for (final name in names) {
        final row = tester.getRect(subtitleRow(name));
        expect(row.top, greaterThan(picture.bottom));
        expect(
          row.bottom,
          lessThanOrEqualTo(viewport.bottom - 40 * scale + .1),
          reason: '$name clears the fade',
        );
      }
    }

    expectEntry(['subtitlePreset', 'subtitleSize']);
    await reveal(tester, field('TextColor'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(field('Customise'));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'subtitleTextColor');
    expectEntry(['subtitleTextColor', 'subtitleTextOpacity']);
  });

  subtitleTest('the capped preview keeps the whole 16:9 picture', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    for (final (size, text) in [
      (const Size(1280, 720), 1.0),
      (const Size(1280, 720), 1.3),
      (const Size(1024, 600), 1.3),
    ]) {
      await showSettings(tester, controller, size: size, text: text);
      for (final page in ['Subtitles', 'Customize']) {
        final frame = tester.getRect(
          find.byKey(const ValueKey('subtitle-preview')),
        );
        final picture = tester.getRect(find.byType(SubtitleLayer));
        final reason = '$page $size $text';
        expect(
          picture.width / picture.height,
          closeTo(16 / 9, .001),
          reason: reason,
        );
        expect(picture.top, greaterThan(frame.top), reason: reason);
        expect(picture.bottom, lessThan(frame.bottom), reason: reason);
        if (page == 'Subtitles') await reveal(tester, field('TextColor'));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  for (final tv in [false, true]) {
    subtitleTest('Customize is its own page with a named way back, TV=$tv', (
      tester,
    ) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await showSettings(tester, controller, tv: tv);
      final page = find.byKey(const Key('settings-detail-pane'));
      Finder onPage(String text) =>
          find.descendant(of: page, matching: find.text(text));
      Color? ink(String text) => tester
          .renderObject<RenderParagraph>(
            find.descendant(of: onPage(text), matching: find.byType(RichText)),
          )
          .text
          .style
          ?.color;
      expect(ink('Customize'), ink('Position'));

      await tester.ensureVisible(field('Customise'));
      await tester.tap(field('Customise'));
      await tester.pumpAndSettle();
      expect(onPage('Subtitles'), findsNothing);
      expect(onPage('Text, edges, background and window.'), findsOneWidget);
      expect(onPage('Text color'), findsOneWidget);
      final back = tester.getRect(onPage('‹ Subtitles'));
      final title = tester.getRect(onPage('Customize'));
      expect(back.bottom, lessThan(title.top));
      if (!tv) expect(back.left, closeTo(title.left, .1));
      await reveal(tester, field('EdgeColor'));
      expect(onPage('Edge color'), findsOneWidget);

      await tester.tap(onPage('‹ Subtitles'));
      await tester.pumpAndSettle();
      expect(onPage('Subtitles'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus!.debugLabel,
        'subtitleCustomise',
      );
    });
  }

  subtitleTest('TV traversal skips disabled controls and follows one column', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    await showSettings(
      tester,
      controller,
      tv: true,
      size: const Size(960, 540),
    );
    final rail = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Subtitles').first)
        .focusNode!;
    rail.requestFocus();
    await tester.pumpAndSettle();
    expect(rail.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitlePreset');
    final preset = dropdown<SubtitlePreset>(tester, 'Preset').focusNode!;
    preset.requestFocus();
    await tester.pumpAndSettle();
    const expected = [
      'subtitlePreset',
      'subtitleSize',
      'subtitlePosition',
      'subtitleCustomise',
      'subtitleStyled',
    ];
    const customize = [
      'subtitleTextColor',
      'subtitleTextOpacity',
      'subtitleFont',
      'subtitleBold',
      'subtitleEdge',
      'subtitleEdgeColor',
      'subtitleBackgroundOpacity',
      'subtitleWindowOpacity',
    ];
    bool focusedIn(Finder finder) {
      final target = tester.element(finder);
      final primary = FocusManager.instance.primaryFocus?.context as Element?;
      var inside = identical(target, primary);
      primary?.visitAncestorElements((element) {
        inside |= identical(element, target);
        return !inside;
      });
      return inside;
    }

    void expectFocused(String name) {
      expect(focusedIn(subtitleRow(name)), isTrue, reason: 'focused row $name');
      final viewport = tester.getRect(
        find.byKey(const ValueKey('subtitle-rows')),
      );
      final row = tester.getRect(subtitleRow(name));
      expect(row.top, greaterThanOrEqualTo(viewport.top - .1), reason: name);
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom + .1), reason: name);
    }

    Future<void> traverse(
      Iterable<String> names,
      LogicalKeyboardKey key,
    ) async {
      for (final name in names) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, name);
        expectFocused(name);
      }
    }

    expectFocused('subtitlePreset');
    await traverse(expected.skip(1).take(3), LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'subtitleTextColor');
    expectFocused('subtitleTextColor');
    await traverse(customize.skip(1), LogicalKeyboardKey.arrowDown);
    await traverse(customize.reversed.skip(1), LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'subtitleCustomise');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitleStyled');
    expectFocused('subtitleStyled');
    await traverse(['subtitleStyled'], LogicalKeyboardKey.arrowDown);
    await traverse(expected.reversed.skip(1), LogicalKeyboardKey.arrowUp);

    for (final key in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitlePreset');
    expectFocused('subtitlePreset');
    final ancestorFocuses = tester
        .widgetList<Focus>(
          find.ancestor(
            of: find.byKey(const ValueKey('subtitle-row-subtitlePreset')),
            matching: find.byType(Focus),
          ),
        )
        .where((focus) => focus.onKeyEvent != null)
        .toList();
    final columnFocus = ancestorFocuses.first;
    expect(
      columnFocus.onKeyEvent!(
        FocusManager.instance.primaryFocus!,
        const KeyRepeatEvent(
          physicalKey: PhysicalKeyboardKey.arrowUp,
          logicalKey: LogicalKeyboardKey.arrowUp,
          timeStamp: Duration.zero,
        ),
      ),
      KeyEventResult.handled,
    );
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitlePreset');
    expect(
      columnFocus.onKeyEvent!(
        FocusManager.instance.primaryFocus!,
        const KeyRepeatEvent(
          physicalKey: PhysicalKeyboardKey.arrowDown,
          logicalKey: LogicalKeyboardKey.arrowDown,
          timeStamp: Duration.zero,
        ),
      ),
      KeyEventResult.handled,
    );
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitleSize');
    expectFocused('subtitleSize');
  });

  subtitleTest(
    'TV subtitle traversal keeps complete rows visible at text scale 2',
    (tester) async {
      final controller = FixtureController(
        scenario: const LineupScenario(
          settings: LineupSettings(largeFocusIndicators: true),
        ),
      );
      addTearDown(controller.dispose);
      await showSettings(
        tester,
        controller,
        tv: true,
        size: const Size(960, 540),
        text: 2,
      );
      final rail = tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Subtitles').first,
          )
          .focusNode!;
      dropdown<SubtitlePreset>(tester, 'Preset').focusNode!.requestFocus();
      await tester.pumpAndSettle();
      const expected = [
        'subtitlePreset',
        'subtitleSize',
        'subtitlePosition',
        'subtitleCustomise',
        'subtitleTextColor',
        'subtitleTextOpacity',
        'subtitleFont',
        'subtitleBold',
        'subtitleEdge',
        'subtitleEdgeColor',
        'subtitleBackgroundOpacity',
        'subtitleWindowOpacity',
        'subtitleStyled',
      ];
      void checkVisible(String name) {
        final viewport = tester.getRect(
          find.byKey(const ValueKey('subtitle-rows')),
        );
        final row = tester.getRect(subtitleRow(name));
        expect(row.top, greaterThanOrEqualTo(viewport.top - .1), reason: name);
        expect(
          row.bottom,
          lessThanOrEqualTo(viewport.bottom + .1),
          reason: name,
        );
      }

      checkVisible('subtitlePreset');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitlePreset');
      checkVisible('subtitlePreset');
      for (final name in expected.skip(1)) {
        if (name == 'subtitleStyled') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          checkVisible('subtitleCustomise');
        }
        await tester.sendKeyEvent(
          name == 'subtitleTextColor'
              ? LogicalKeyboardKey.enter
              : LogicalKeyboardKey.arrowDown,
        );
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, name);
        checkVisible(name);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(rail.hasFocus, isTrue);
    },
  );

  subtitleTest('TV subtitle traversal handles repeats at both ends', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: const LineupScenario(
        settings: LineupSettings(subtitleStyle: SubtitleStyle(bold: true)),
      ),
    );
    addTearDown(controller.dispose);
    await showSettings(
      tester,
      controller,
      tv: true,
      size: const Size(960, 540),
    );
    final preset = dropdown<SubtitlePreset>(tester, 'Preset').focusNode!;
    preset.requestFocus();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Reset to standard'),
          )
          .onPressed,
      isNotNull,
    );
    final reset = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Reset to standard'),
    );
    reset.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitleReset');
    final columnFocus = tester
        .widgetList<Focus>(
          find.ancestor(
            of: find.byKey(const ValueKey('subtitle-row-subtitleReset')),
            matching: find.byType(Focus),
          ),
        )
        .where((focus) => focus.onKeyEvent != null)
        .first;
    final node = FocusManager.instance.primaryFocus!;
    expect(
      columnFocus.onKeyEvent!(
        node,
        const KeyRepeatEvent(
          physicalKey: PhysicalKeyboardKey.arrowDown,
          logicalKey: LogicalKeyboardKey.arrowDown,
          timeStamp: Duration.zero,
        ),
      ),
      KeyEventResult.handled,
    );
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitleReset');
  });

  subtitleTest('TV subtitle traversal uses Android device-style order', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final controller = FixtureController(
      scenario: const LineupScenario(
        settings: LineupSettings(
          subtitleStyle: SubtitleStyle(useDeviceStyle: true),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await showSettings(
      tester,
      controller,
      tv: true,
      size: const Size(960, 540),
    );
    final device = find.byKey(const ValueKey('subtitle-field-subtitleDevice'));
    tester.widget<Switch>(device).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    const expected = [
      'subtitleDevice',
      'subtitlePosition',
      'subtitleCustomise',
      'subtitleBold',
      'subtitleStyled',
    ];
    for (final name in expected) {
      expect(FocusManager.instance.primaryFocus?.debugLabel, name);
      if (name != expected.last) {
        if (name == 'subtitleBold') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyEvent(
          name == 'subtitleCustomise'
              ? LogicalKeyboardKey.enter
              : LogicalKeyboardKey.arrowDown,
        );
        await tester.pumpAndSettle();
      }
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitleStyled');
  });

  subtitleTest('subtitle column leaves arrows to ordinary traversal off TV', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    var sawArrow = false;
    await showSettings(
      tester,
      controller,
      tv: false,
      parentOnKeyEvent: (_, event) {
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          sawArrow = true;
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    dropdown<SubtitlePreset>(tester, 'Preset').focusNode!.requestFocus();
    await tester.pumpAndSettle();
    final before = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(sawArrow, isTrue);
    expect(FocusManager.instance.primaryFocus, same(before));
  });

  subtitleTest(
    'TV subtitle dropdown keeps arrow movement inside its open menu',
    (tester) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await showSettings(tester, controller, tv: true);
      final preset = dropdown<SubtitlePreset>(tester, 'Preset');
      preset.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.tap(field('Preset'));
      await tester.pumpAndSettle();
      expect(find.text('Drop shadow', skipOffstage: false), findsWidgets);
      bool isRowFocus(FocusNode? node) =>
          node?.debugLabel?.startsWith('subtitle') == true;
      final before = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final afterDown = FocusManager.instance.primaryFocus;
      expect(afterDown, isNot(same(before)));
      expect(isRowFocus(afterDown), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final afterUp = FocusManager.instance.primaryFocus;
      expect(afterUp, same(before));
      expect(isRowFocus(afterUp), isRowFocus(before));
      expect(find.text('Standard', skipOffstage: false), findsWidgets);
    },
  );

  subtitleTest(
    'largest handheld focus context includes growing saving and error feedback',
    (tester) async {
      final store = _QueuedStore();
      final controller = FixtureController(
        store: store,
        scenario: const LineupScenario(
          settings: LineupSettings(largeFocusIndicators: true),
        ),
      );
      addTearDown(controller.dispose);
      await showSettings(
        tester,
        controller,
        size: const Size(412, 915),
        text: 2,
      );
      await reveal(tester, field('Styled'));
      final toggle = tester.widget<Switch>(field('Styled'));
      toggle.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      toggle.onChanged!(true);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('subtitle-row-subtitleStyled'));
      final viewport = find.byKey(const ValueKey('subtitle-rows'));
      expect(
        tester.getRect(row).top,
        greaterThanOrEqualTo(tester.getRect(viewport).top - .1),
        reason:
            'saving row=${tester.getRect(row)} viewport=${tester.getRect(viewport)}',
      );
      store.finish(fail: true);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(row).top,
        greaterThanOrEqualTo(tester.getRect(viewport).top - .1),
        reason:
            'error row=${tester.getRect(row)} viewport=${tester.getRect(viewport)}',
      );
      expect(
        tester.getRect(row).bottom,
        lessThanOrEqualTo(tester.getRect(viewport).bottom + .1),
      );
    },
  );

  subtitleTest(
    'Font menu uses production families and opening menus never changes preview',
    (tester) async {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await showSettings(
        tester,
        controller,
        tv: true,
        size: const Size(960, 540),
      );
      for (final name in ['Size', 'TextColor', 'Font']) {
        await reveal(tester, field(name));
        await tester.tap(field(name));
        await tester.pumpAndSettle();
        if (name == 'Font') {
          for (
            var attempt = 0;
            attempt < 100 &&
                SubtitleFont.values.any(
                  (f) => !SubtitleFonts.shared.isReady(f),
                );
            attempt++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          for (final font in SubtitleFont.values) {
            expect(SubtitleFonts.shared.isReady(font), isTrue);
          }
          await tester.pumpAndSettle();
          for (final font in SubtitleFont.values) {
            final text = tester.widget<Text>(find.text(font.label).last);
            expect(text.style?.fontFamily, font.fontFamily);
          }
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(preview(tester).scale, 1);
        expect(preview(tester).font, SubtitleFont.standard);
        expect(preview(tester).textColor, 0xffffffff);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(controller.settings.subtitleStyle, const SubtitleStyle());
      }
      await pumpFontNotifications(tester);
    },
  );

  subtitleTest(
    'Settings suppresses underlying cues and remote keys send no transport',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final controller = FixtureController(
        scenario: const LineupScenario(
          stage: SetupStage.ready,
          settings: LineupSettings(reduceMotion: true),
        ),
      );
      addTearDown(controller.dispose);
      final player = FixturePlayer.preloaded();
      player.emit(
        const PlayerStatus(state: PlayerState.playing, message: 'Playing'),
      );
      final fixture = UiFixture(
        controller: controller,
        player: player,
        profile: tvProfile,
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Settings');
      final category = find.widgetWithText(TextButton, 'Subtitles').first;
      await tester.tap(category);
      await tester.pumpAndSettle();
      // The sole layer belongs to the Settings preview, with no Player cue layer.
      expect(find.byType(SubtitleLayer), findsOneWidget);
      final before = (
        player.plays,
        player.pauseCalls,
        player.stops,
        player.seeks.length,
      );
      for (final key in [
        LogicalKeyboardKey.mediaPlayPause,
        LogicalKeyboardKey.mediaPlay,
        LogicalKeyboardKey.mediaPause,
        LogicalKeyboardKey.mediaStop,
        LogicalKeyboardKey.mediaFastForward,
        LogicalKeyboardKey.mediaRewind,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowLeft,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
      expect((
        player.plays,
        player.pauseCalls,
        player.stops,
        player.seeks.length,
      ), before);
    },
  );

  for (final config in [
    (size: const Size(1920, 1080), text: 1.0, tv: false),
    (size: const Size(1280, 720), text: 1.0, tv: false),
    (size: const Size(1260, 720), text: 1.0, tv: false),
    (size: const Size(1262, 720), text: 1.0, tv: false),
    (size: const Size(721, 720), text: 1.0, tv: false),
    (size: const Size(412, 877), text: 1.0, tv: false),
    (size: const Size(1920, 1080), text: 2.0, tv: false),
    (size: const Size(412, 877), text: 2.0, tv: false),
    (size: const Size(960, 540), text: 1.0, tv: true),
    (size: const Size(960, 540), text: 1.15, tv: true),
    (size: const Size(960, 540), text: 1.3, tv: true),
    (size: const Size(960, 540), text: 2.0, tv: true),
  ]) {
    subtitleTest('16:9 preview and focused complete rows at $config', (
      tester,
    ) async {
      final controller = FixtureController(
        scenario: const LineupScenario(
          settings: LineupSettings(largeFocusIndicators: true),
        ),
      );
      addTearDown(controller.dispose);
      await showSettings(
        tester,
        controller,
        size: config.size,
        text: config.text,
        tv: config.tv,
      );
      final layer = tester.getSize(find.byType(SubtitleLayer));
      expect(layer.width / layer.height, closeTo(16 / 9, .01));
      await reveal(tester, field('Size'));
      dropdown<SubtitleSize>(tester, 'Size').focusNode!.requestFocus();
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('subtitle-row-subtitleSize'));
      final viewport = find.byKey(const ValueKey('subtitle-rows'));
      final rowRect = tester.getRect(row);
      final viewportRect = tester.getRect(viewport);
      expect(rowRect.top, greaterThanOrEqualTo(viewportRect.top - .1));
      expect(rowRect.bottom, lessThanOrEqualTo(viewportRect.bottom + .1));
      await reveal(tester, field('Styled'));
      tester.widget<Switch>(field('Styled')).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      final tallRow = tester.getRect(
        find.byKey(const ValueKey('subtitle-row-subtitleStyled')),
      );
      expect(
        tallRow.top,
        greaterThanOrEqualTo(tester.getRect(viewport).top - .1),
        reason:
            'row=$tallRow viewport=${tester.getRect(viewport)} crop=${tester.getSize(find.byKey(const ValueKey("subtitle-preview")))}',
      );
      expect(
        tallRow.bottom,
        lessThanOrEqualTo(tester.getRect(viewport).bottom + .1),
      );
      await reveal(tester, field('Font'));
      dropdown<SubtitleFont>(tester, 'Font').onChanged!(SubtitleFont.monoSans);
      await tester.pumpAndSettle();
      dropdown<SubtitleFont>(tester, 'Font').focusNode!.requestFocus();
      await tester.pumpAndSettle();
      final text = find.descendant(
        of: field('Font'),
        matching: find.text('Monospaced sans'),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      final textRect = tester.getRect(text);
      final fieldRect = tester.getRect(field('Font'));
      expect(textRect.top, greaterThanOrEqualTo(fieldRect.top - .1));
      expect(textRect.bottom, lessThanOrEqualTo(fieldRect.bottom + .1));
      expect(tester.takeException(), isNull);
    });
  }

  subtitleTest(
    'TV subtitle dropdown uses the page theme when its trigger is focused',
    (tester) async {
      final focusManager = FocusManager.instance;
      final highlight = focusManager.highlightStrategy;
      focusManager.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => focusManager.highlightStrategy = highlight);
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await showSettings(tester, controller, tv: true);
      final focus = dropdown<SubtitlePreset>(tester, 'Preset').focusNode!;
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
      final pageRoles = LineupTheme.of(tester.element(find.byType(Scaffold)));
      final popupColor = dropdown<SubtitlePreset>(
        tester,
        'Preset',
      ).dropdownColor;
      expect(popupColor, pageRoles.elevatedSurface);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final option = tester.element(find.text('Drop shadow'));
      expect(Focus.of(option).hasFocus, isFalse);
      expect(LineupTheme.of(option).primaryText, pageRoles.primaryText);

      final focusedRow = find.byWidgetPredicate(
        (widget) => widget is LineupRowSurface && widget.focused,
      );
      expect(Focus.of(tester.element(focusedRow)).hasPrimaryFocus, isTrue);
      final surface = tester.widget<Container>(
        find
            .descendant(
              of: focusedRow,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Container && widget.foregroundDecoration != null,
              ),
            )
            .first,
      );
      final focusColor = (surface.decoration! as BoxDecoration).color;
      expect(focusColor, pageRoles.focusedSurface);
      expect(focusColor, isNot(popupColor));
    },
  );
}

class _QueuedStore extends MemoryAppStore {
  final _pending = <Completer<void>>[];
  int calls = 0;
  @override
  Future<void> save(value) async {
    calls++;
    final pending = Completer<void>();
    _pending.add(pending);
    await pending.future;
    await super.save(value);
  }

  void finish({bool fail = false}) {
    final pending = _pending.removeAt(0);
    if (fail) {
      pending.completeError(StateError('synthetic persistence failure'));
    } else {
      pending.complete();
    }
  }
}
