import 'dart:async';

import '../support/device_profile_test_support.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ShaderMaskLayer;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_scroll_edge_fade.dart';

Color? _ink(WidgetTester tester, String label) => tester
    .widget<RichText>(
      find.descendant(
        of: find.text(label).first,
        matching: find.byType(RichText),
      ),
    )
    .text
    .style
    ?.color;

Future<void> _mount(
  WidgetTester tester,
  Widget child, {
  required bool tv,
  required TargetPlatform platform,
}) async {
  await tester.pumpWidget(
    DeviceProfileScope(
      profile: profileFor(tv),
      child: MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(tv).formFactor,
        ).copyWith(platform: platform),
        builder: LineupCanvas.builder,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    autofocus: true,
                    onPressed: () {},
                    child: const Text('Start'),
                  ),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (tv, key) in [
    (false, LogicalKeyboardKey.tab),
    (true, LogicalKeyboardKey.arrowDown),
  ]) {
    testWidgets('focus traversal clears the scroll edge on tv=$tv', (
      tester,
    ) async {
      const fadeHeight = 28.0;
      const viewportKey = Key('viewport');
      final destination = FocusNode();
      addTearDown(destination.dispose);
      await tester.pumpWidget(
        DeviceProfileScope(
          profile: profileFor(tv),
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: LineupFocusScope(child: child!),
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  height: 120,
                  width: 260,
                  child: LineupScrollEdgeFade.overlay(
                    height: fadeHeight,
                    color: Colors.black,
                    child: ListView(
                      key: viewportKey,
                      children: [
                        for (var i = 0; i < 3; i++)
                          LineupFocusReveal(
                            child: SizedBox(
                              height: 48,
                              child: TextButton(
                                autofocus: i == 0,
                                focusNode: i == 1 ? destination : null,
                                onPressed: () {},
                                child: Text('Row $i'),
                              ),
                            ),
                          ),
                        const SizedBox(height: fadeHeight),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final viewport = find.byKey(viewportKey);
      final secondRow = find.widgetWithText(TextButton, 'Row 1');
      expect(
        tester.getBottomLeft(secondRow).dy,
        greaterThan(tester.getBottomLeft(viewport).dy - fadeHeight),
      );
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump();
      expect(destination.hasFocus, isTrue);
      expect(
        tester.getBottomLeft(secondRow).dy,
        lessThanOrEqualTo(tester.getBottomLeft(viewport).dy - fadeHeight),
      );
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.widgetWithText(TextButton, 'Row 2')).dy,
        closeTo(tester.getBottomLeft(viewport).dy - fadeHeight, .01),
      );
    });
  }

  for (final tv in [false, true]) {
    testWidgets(
      'resizing clears retained focus without undoing a manual scroll TV=$tv',
      (tester) async {
        final (:height, :scroll, :target) = await _pumpResizeEdgeList(
          tester,
          tv: tv,
        );
        height.value = 216;
        await tester.pumpAndSettle();
        expect(target.hasPrimaryFocus, isTrue);
        expect(scroll.offset, closeTo(16, .01));

        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        expect(target.hasPrimaryFocus, isTrue);
      },
    );
    testWidgets('resizing leaves hidden pointer-era focus alone TV=$tv', (
      tester,
    ) async {
      final (:height, :scroll, :target) = await _pumpResizeEdgeList(
        tester,
        tv: tv,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(1, 1));
      await mouse.moveTo(const Offset(2, 2));
      await tester.pumpAndSettle();
      // Small enough that the focused control itself meets the fade.
      height.value = 170;
      await tester.pumpAndSettle();
      expect(target.hasPrimaryFocus, isTrue);
      expect(scroll.offset, 0);
    });
    testWidgets('resizing never redirects a scroll already in motion TV=$tv', (
      tester,
    ) async {
      final (:height, :scroll, :target) = await _pumpResizeEdgeList(
        tester,
        tv: tv,
      );
      scroll.jumpTo(8);
      await tester.pump();
      unawaited(
        scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.linear,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      height.value = 216;
      await tester.pumpAndSettle();
      expect(target.hasPrimaryFocus, isTrue);
      expect(scroll.offset, 0);
    });
  }
  for (final mask in [false, true]) {
    testWidgets(
      'scroll edge shows only for more content and preserves input (mask=$mask)',
      (tester) async {
        final controller = ScrollController();
        final highContrast = ValueNotifier(false);
        addTearDown(controller.dispose);
        addTearDown(highContrast.dispose);
        const viewportKey = Key('viewport');
        var presses = 0;
        final list = SingleChildScrollView(
          key: viewportKey,
          controller: controller,
          child: Column(
            children: [
              const SizedBox(height: 70),
              SizedBox(
                height: 40,
                child: TextButton(
                  onPressed: () => presses++,
                  child: const Text('Faded action'),
                ),
              ),
              const SizedBox(height: 110),
            ],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => ValueListenableBuilder(
              valueListenable: highContrast,
              child: child,
              builder: (context, enabled, content) => MediaQuery(
                data: MediaQuery.of(context).copyWith(highContrast: enabled),
                child: content!,
              ),
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 260,
                  height: 100,
                  child: mask
                      ? LineupScrollEdgeFade.mask(height: 28, child: list)
                      : LineupScrollEdgeFade.overlay(
                          height: 28,
                          color: Colors.black,
                          child: list,
                        ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        bool hasFade() => mask
            ? tester.layers.whereType<ShaderMaskLayer>().any(
                (layer) => layer.blendMode == BlendMode.dstIn,
              )
            : find
                  .descendant(
                    of: find.byType(LineupScrollEdgeFade),
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is IgnorePointer &&
                          widget.child is ExcludeSemantics,
                    ),
                  )
                  .evaluate()
                  .isNotEmpty;
        final viewport = find.byKey(viewportKey);
        final element = tester.element(viewport);
        expect(hasFade(), isTrue);
        expect(find.bySemanticsLabel('Faded action'), findsOneWidget);
        await tester.tapAt(
          tester.getBottomLeft(viewport) + const Offset(130, -8),
        );
        expect(presses, 1);

        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(hasFade(), isFalse);
        expect(tester.element(viewport), same(element));

        controller.jumpTo(0);
        await tester.pumpAndSettle();
        expect(hasFade(), isTrue);
        highContrast.value = true;
        await tester.pumpAndSettle();
        expect(hasFade(), isFalse);
        expect(tester.element(viewport), same(element));
        expect(find.bySemanticsLabel('Faded action'), findsOneWidget);
      },
      semanticsEnabled: true,
    );
  }

  for (final (tier, tv) in [
    (LineupButtonTier.primary, true),
    (LineupButtonTier.text, true),
    (LineupButtonTier.secondary, true),
    (LineupButtonTier.primary, false),
  ]) {
    testWidgets('button keeps resolved text and icon ink: $tier tv=$tv', (
      tester,
    ) async {
      final node = FocusNode();
      final enabled = ValueNotifier(true);
      addTearDown(node.dispose);
      addTearDown(enabled.dispose);
      const label = 'Action';
      const icon = Icons.add;
      const child = Row(
        mainAxisSize: MainAxisSize.min,
        children: [Text(label), Icon(icon)],
      );
      await _mount(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (context, isEnabled, _) {
            final VoidCallback? press = isEnabled ? () {} : null;
            return switch (tier) {
              LineupButtonTier.primary => FilledButton(
                focusNode: node,
                onPressed: press,
                child: child,
              ),
              LineupButtonTier.secondary => OutlinedButton(
                focusNode: node,
                onPressed: press,
                child: child,
              ),
              _ => TextButton(focusNode: node, onPressed: press, child: child),
            };
          },
        ),
        tv: tv,
        platform: tv ? TargetPlatform.android : TargetPlatform.windows,
      );
      final element = tester.element(find.text(label));
      final roles = LineupTheme.of(element);
      void expectInk(Color color) {
        expect(_ink(tester, label), color, reason: 'plain text ink');
        expect(
          _inkAt(tester, find.byIcon(icon)),
          color,
          reason: 'plain icon ink',
        );
        expect(tester.element(find.text(label)), same(element));
      }

      final resting = switch (tier) {
        LineupButtonTier.primary => roles.onFocus,
        LineupButtonTier.secondary => roles.primaryText,
        _ => roles.secondaryText,
      };
      expect(node.hasFocus, isFalse);
      expectInk(resting);
      node.requestFocus();
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expectInk(roles.onFocus);
      node.unfocus();
      await tester.pumpAndSettle();
      expect(node.hasFocus, isFalse);
      expectInk(resting);
      enabled.value = false;
      await tester.pumpAndSettle();
      expectInk(
        (tier == LineupButtonTier.primary
                ? roles.progressFill
                : roles.secondaryText)
            .withValues(alpha: .45),
      );
    });
  }

  for (final tv in [true, false]) {
    for (final selected in [true, false]) {
      testWidgets('tab scoped ink tv=$tv selected=$selected', (tester) async {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        addTearDown(
          () => FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.automatic,
        );
        await _mount(
          tester,
          LineupTab(
            label: 'Browse',
            count: 12,
            selected: selected,
            onPressed: () {},
          ),
          tv: tv,
          platform: tv ? TargetPlatform.android : TargetPlatform.windows,
        );
        final text = find.text('Browse · 12');
        final element = tester.element(text);
        List<Color?> colors() =>
            (tester.widget<Text>(text).textSpan! as TextSpan).children!
                .cast<TextSpan>()
                .map((span) => span.style?.color)
                .toList();
        final base = colors();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(Focus.of(tester.element(text)).hasFocus, isTrue);
        final focusedRoles = LineupTheme.of(tester.element(text));
        expect(
          colors(),
          tv
              ? [
                  selected
                      ? focusedRoles.onFocus
                      : focusedRoles.focusSecondaryText,
                  focusedRoles.focusMutedText,
                ]
              : base,
        );
        expect(tester.element(text), same(element));
        final border =
            (tester
                            .widget<DecoratedBox>(
                              find
                                  .descendant(
                                    of: find.byType(LineupTab),
                                    matching: find.byType(DecoratedBox),
                                  )
                                  .first,
                            )
                            .decoration
                        as BoxDecoration)
                    .border!
                as Border;
        expect(
          border.bottom.color,
          selected
              ? LineupTheme.of(tester.element(find.byType(LineupTab)))
                    .progressFill
              : Colors.transparent,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(colors(), base);
      });
    }
    testWidgets('top bar scoped ink and stable large clearance tv=$tv', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      final node = FocusNode();
      addTearDown(node.dispose);
      final large = ValueNotifier(false);
      addTearDown(large.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<bool>(
          valueListenable: large,
          builder: (_, enabled, _) => MaterialApp(
            theme:
                LineupTheme.forName(
                  LineupThemeName.emberSteel,
                  formFactor: profileFor(tv).formFactor,
                  largeFocusIndicators: enabled,
                ).copyWith(
                  platform: tv
                      ? TargetPlatform.android
                      : TargetPlatform.windows,
                ),
            builder: LineupCanvas.builder,
            home: Scaffold(
              body: Column(
                children: [
                  TextButton(
                    autofocus: true,
                    onPressed: () {},
                    child: const Text('Start'),
                  ),
                  LineupTopBar(menuFocusNode: node, onOpenMenu: (_, _) {}),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final word = tester.element(find.text('LINEUP'));
      final icon = tester.element(find.byIcon(Icons.menu));
      final image = tester.element(find.byType(Image));
      final base = _ink(tester, 'LINEUP');
      final defaultLeft = tester.getTopLeft(find.byType(Image)).dx;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(_ink(tester, 'LINEUP'), tv ? const Color(0xFF090806) : base);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.menu)).color,
        tv ? const Color(0xFF090806) : base,
      );
      large.value = true;
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(tester.element(find.text('LINEUP')), same(word));
      expect(tester.element(find.byIcon(Icons.menu)), same(icon));
      expect(tester.element(find.byType(Image)), same(image));
      // Compact padding includes the Large frame clearance in both modes.
      expect(tester.getTopLeft(find.byType(Image)).dx - defaultLeft, 0);
      large.value = false;
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_ink(tester, 'LINEUP'), base);
      expect(tester.getTopLeft(find.byType(Image)).dx, defaultLeft);
    });
  }
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    final tv = platform == TargetPlatform.android;
    testWidgets('$platform toggle focus follows D-pad, not touch highlight', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      final node = FocusNode();
      addTearDown(node.dispose);
      final value = ValueNotifier(true);
      addTearDown(value.dispose);
      await _mount(
        tester,
        LineupToggleSurface(
          child: ValueListenableBuilder<bool>(
            valueListenable: value,
            builder: (_, checked, _) => SwitchListTile(
              focusNode: node,
              value: checked,
              title: const Text('Artwork'),
              subtitle: const Text('Show title artwork'),
              onChanged: (checked) => value.value = checked,
            ),
          ),
        ),
        tv: tv,
        platform: platform,
      );
      final before = tester.element(find.byType(SwitchListTile));
      final base = _ink(tester, 'Artwork');
      final baseSupport = _ink(tester, 'Show title artwork');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
      expect(_ink(tester, 'Artwork'), tv ? const Color(0xFF090806) : base);
      expect(
        _ink(tester, 'Show title artwork'),
        tv ? const Color(0xFF090806) : baseSupport,
      );
      expect(tester.element(find.byType(SwitchListTile)), same(before));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(value.value, isFalse);
      expect(node.hasFocus, isTrue);
      expect(_ink(tester, 'Artwork'), tv ? const Color(0xFF090806) : base);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isFalse);
      expect(_ink(tester, 'Artwork'), base);
      if (!tv) expect(find.byType(LineupRowSurface), findsNothing);
    });

    testWidgets('$platform form dropdown focus and popup ink are independent', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      final node = FocusNode();
      addTearDown(node.dispose);
      await _mount(
        tester,
        Builder(
          builder: (context) => lineupDropdownField<int>(
            context: context,
            focusNode: node,
            initialValue: 1,
            items: const [
              DropdownMenuItem(value: 1, child: Text('First')),
              DropdownMenuItem(value: 2, child: Text('Second')),
            ],
            onChanged: (_) {},
          ),
        ),
        tv: tv,
        platform: platform,
      );
      final field = tester.element(find.byType(DropdownButtonFormField<int>));
      final baseSurface = LineupTheme.of(field).elevatedSurface;
      final base = _ink(tester, 'First');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(_ink(tester, 'First'), tv ? const Color(0xFF090806) : base);
      expect(
        tester
            .widget<DropdownButton<int>>(find.byType(DropdownButton<int>))
            .dropdownColor,
        baseSurface,
      );
      expect(
        tester.element(find.byType(DropdownButtonFormField<int>)),
        same(field),
      );
      if (tv) {
        final decorator = tester.widget<InputDecorator>(
          find.byType(InputDecorator),
        );
        expect(decorator.isFocused, isTrue);
        expect(decorator.decoration.fillColor, const Color(0xFFE9DCC3));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final second = find.text('Second').hitTestable();
      expect(second, findsOneWidget);
      if (tv) {
        expect(_inkAt(tester, second), const Color(0xFF090806));
        final first = find.text('First').hitTestable();
        expect(_inkAt(tester, first), const Color(0xFFF3E8D2));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
    });
  }

  testWidgets(
    'TV Material and ListTile defaults carry focus ink without losing selection',
    (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      const marker = Icon(Icons.check, color: Color(0xFFE1AD52));
      await _mount(
        tester,
        LineupRowSurface(
          selected: true,
          child: ListTile(
            focusNode: node,
            title: const Text('Preset'),
            subtitle: const Text('Details'),
            trailing: marker,
            onTap: () {},
          ),
        ),
        tv: true,
        platform: TargetPlatform.android,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(_ink(tester, 'Preset'), const Color(0xFF090806));
      expect(_ink(tester, 'Details'), const Color(0xFF090806));
      expect(tester.widget<Icon>(find.byIcon(Icons.check)).color, marker.color);
      expect(
        tester.widget<LineupRowSurface>(find.byType(LineupRowSurface)).selected,
        isTrue,
      );
    },
  );

  for (final checkbox in [false, true]) {
    testWidgets(
      'TV ${checkbox ? 'checkbox' : 'switch'} disabled control is skipped',
      (tester) async {
        final node = FocusNode();
        addTearDown(node.dispose);
        await _mount(
          tester,
          LineupToggleSurface(
            child: checkbox
                ? CheckboxListTile(
                    focusNode: node,
                    value: true,
                    onChanged: null,
                    title: const Text('Disabled'),
                  )
                : SwitchListTile(
                    focusNode: node,
                    value: true,
                    onChanged: null,
                    title: const Text('Disabled'),
                  ),
          ),
          tv: true,
          platform: TargetPlatform.android,
        );
        final base = _ink(tester, 'Disabled');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(node.hasFocus, isFalse);
        expect(_ink(tester, 'Disabled'), base);
      },
    );
  }

  testWidgets('TV checkbox checked state is independent of actual focus', (
    tester,
  ) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    final node = FocusNode();
    addTearDown(node.dispose);
    await _mount(
      tester,
      LineupToggleSurface(
        child: CheckboxListTile(
          focusNode: node,
          value: false,
          onChanged: (_) {},
          title: const Text('Consent'),
        ),
      ),
      tv: true,
      platform: TargetPlatform.android,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
    expect(_ink(tester, 'Consent'), const Color(0xFF090806));
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
  });
}

Color? _inkAt(WidgetTester tester, Finder finder) => tester
    .widget<RichText>(
      find.descendant(of: finder, matching: find.byType(RichText)),
    )
    .text
    .style
    ?.color;

Future<
  ({ValueNotifier<double> height, ScrollController scroll, FocusNode target})
>
_pumpResizeEdgeList(WidgetTester tester, {required bool tv}) async {
  final height = ValueNotifier(240.0);
  final scroll = ScrollController();
  final target = FocusNode();
  addTearDown(height.dispose);
  addTearDown(scroll.dispose);
  addTearDown(target.dispose);
  await tester.pumpWidget(
    DeviceProfileScope(
      profile: profileFor(tv),
      child: MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(tv).formFactor,
        ),
        builder: (context, child) => LineupFocusScope(child: child!),
        home: Scaffold(
          body: Center(
            child: ValueListenableBuilder(
              valueListenable: height,
              builder: (_, value, child) =>
                  SizedBox(height: value, width: 300, child: child),
              child: LineupScrollEdgeFade.mask(
                height: 40,
                child: ListView(
                  controller: scroll,
                  children: [
                    for (var i = 0; i < 5; i++)
                      if (tv)
                        LineupToggleSurface(
                          child: SizedBox(
                            height: 96,
                            child: Center(
                              child: Switch(
                                autofocus: i == 0,
                                focusNode: i == 1 ? target : null,
                                value: false,
                                onChanged: (_) {},
                              ),
                            ),
                          ),
                        )
                      else
                        LineupFocusReveal(
                          child: SizedBox(
                            height: 96,
                            child: TextButton(
                              autofocus: i == 0,
                              focusNode: i == 1 ? target : null,
                              onPressed: () {},
                              child: Text('Row $i'),
                            ),
                          ),
                        ),
                    const SizedBox(height: 40),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(
    tv ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.tab,
  );
  await tester.pumpAndSettle();
  expect(target.hasPrimaryFocus, isTrue);
  expect(scroll.offset, 0);
  return (height: height, scroll: scroll, target: target);
}
