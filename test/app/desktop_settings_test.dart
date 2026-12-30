import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/settings_view.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show SemanticsAction, SemanticsRole, Tristate;

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        debugDefaultTargetPlatformOverride,
        defaultTargetPlatform;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';

import '../support/golden_test_support.dart';
import '../support/ui_fixture.dart';

const _longProfileName =
    'A deliberately long Plex Home profile name for the desktop settings acceptance fixture';
const _longAccountName =
    'A deliberately long signed-in Plex account name for the desktop settings acceptance fixture';
const _longServerName =
    'A deliberately long Plex Media Server name for the desktop settings acceptance fixture';

void main() {
  testWidgets('pending authorization transition disables Account actions', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        profiles: const [
          PlexHomeUser(id: 'owner', name: 'Owner', protected: false),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: LineupCanvas.builder,
        home: Scaffold(
          body: SettingsView(
            controller: controller,
            category: SettingsCategory.account,
            authorizationTransitionPending: true,
            onSwitchProfile: () => fail('Profile action must be disabled.'),
            onSwitchServer: () => fail('Server action must be disabled.'),
            onSignOut: () async => fail('Sign-out action must be disabled.'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Switch profile',
      'Switch server',
      'Sign out of Plex',
    ]) {
      final button = find.widgetWithText(OutlinedButton, label);
      expect(button, findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    }
  });

  testWidgets(
    'Player overlays uses descriptive choices and optimistic persistence',
    (tester) async {
      final store = _DelayedSettingsStore();
      final controller = FixtureController(store: store);
      addTearDown(controller.dispose);
      await _showSettings(tester, controller);
      final field = find.byType(DropdownButton<OverlayTransparency>);
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      expect(
        tester.widget<DropdownButton<OverlayTransparency>>(field).value,
        OverlayTransparency.standard,
      );
      expect(
        find.text(
          'How much of the picture shows through Player controls and panels. More transparent can be harder to read on bright scenes.',
        ),
        findsOneWidget,
      );
      store.failNext = true;
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reduce transparency').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<DropdownButton<OverlayTransparency>>(field).value,
        OverlayTransparency.standard,
      );
      expect(
        controller.settings.overlayTransparency,
        OverlayTransparency.standard,
      );
      expect(
        store.state.settings.overlayTransparency,
        OverlayTransparency.standard,
      );
      expect(
        find.text('Could not save. The previous value was restored.'),
        findsOneWidget,
      );
      expect(store.saveCount, 1);

      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(find.text('Most solid, easiest to read'), findsOneWidget);
      await tester.tap(find.text('Reduce transparency').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<DropdownButton<OverlayTransparency>>(field).value,
        OverlayTransparency.reduced,
      );
      expect(
        controller.settings.overlayTransparency,
        OverlayTransparency.standard,
      );
      expect(find.text('Most solid, easiest to read'), findsNothing);
      store.pending.completeError(StateError('synthetic save failure'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<DropdownButton<OverlayTransparency>>(field).value,
        OverlayTransparency.standard,
      );
      store.pending = Completer<void>();
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text('More transparent').last);
      await tester.pump();
      store.pending.complete();
      await tester.pumpAndSettle();
      expect(
        controller.settings.overlayTransparency,
        OverlayTransparency.moreTransparent,
      );
      expect(
        store.state.settings.overlayTransparency,
        OverlayTransparency.moreTransparent,
      );
    },
  );

  testWidgets('Guide source switch uses optimistic save and failure rollback', (
    tester,
  ) async {
    final store = _DelayedSettingsStore();
    final controller = FixtureController(store: store);
    addTearDown(controller.dispose);
    await _showSettings(tester, controller);
    await _openCategory(tester, SettingsCategory.guide);
    final toggle = find.byType(Switch).first;
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(
      find.text(
        "Show where each channel’s programs come from under its name in the Guide.",
      ),
      findsOneWidget,
    );
    await tester.tap(toggle);
    await tester.pump();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(tester.widget<Switch>(toggle).onChanged, isNull);
    expect(controller.settings.guideShowChannelSources, isFalse);
    store.pending.completeError(StateError('synthetic save failure'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
    store.pending = Completer<void>();
    await tester.tap(toggle);
    await tester.pump();
    store.pending.complete();
    await tester.pumpAndSettle();
    expect(controller.settings.guideShowChannelSources, isTrue);
    expect(store.state.settings.guideShowChannelSources, isTrue);
  });

  testWidgets('fullscreen HDR switch follows Pause and seek controls', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await _showSettings(tester, controller);
      await _openCategory(tester, SettingsCategory.playback);

      final title = find.text('Match display HDR in fullscreen');
      final toggle = find.byType(Switch).last;
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(
        find.text(
          'Switch Windows HDR on for HDR programs and off for SDR programs while fullscreen, then restore your display setting.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<Switch>(toggle).value, isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(controller.settings.matchDisplayHdr, isFalse);
      expect(tester.widget<Switch>(toggle).value, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('fullscreen HDR switch follows display matching capability', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    try {
      for (final (platform, tv, displayMatching) in [
        (TargetPlatform.macOS, false, false),
        (TargetPlatform.android, true, false),
        (TargetPlatform.android, false, false),
        (TargetPlatform.windows, false, true),
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        await _showSettings(
          tester,
          controller,
          isTv: tv,
          displayMatching: displayMatching,
        );
        await _openCategory(tester, SettingsCategory.playback);
        expect(
          find.text('Match display HDR in fullscreen'),
          displayMatching ? findsOneWidget : findsNothing,
        );
        expect(find.text('Pause and seek controls'), findsOneWidget);
        expect(controller.settings.matchDisplayHdr, isTrue);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Settings categories and theme control remain accessible', (
    tester,
  ) async {
    final controller = FixtureController(
      scenario: LineupScenario(
        account: const PlexAccount(
          id: 'account',
          name: _longAccountName,
          email: 'synthetic@example.invalid',
        ),
        profile: const PlexHomeUser(
          id: 'profile',
          name: _longProfileName,
          protected: false,
        ),
        server: PlexServer(
          id: 'server',
          name: _longServerName,
          owned: true,
          connections: [
            PlexConnection(
              uri: Uri.parse('https://synthetic.invalid:32400'),
              local: false,
              relay: false,
            ),
          ],
        ),
        connection: PlexConnection(
          uri: Uri.parse('https://synthetic.invalid:32400'),
          local: false,
          relay: false,
        ),
      ),
    );
    addTearDown(controller.dispose);

    await _showSettings(tester, controller);
    final themeButton = find.byKey(const ValueKey('settings-theme-emberSteel'));
    await tester.ensureVisible(themeButton);
    expect(tester.widget<OutlinedButton>(themeButton).onPressed, isNotNull);
    expect(
      tester
          .getSemantics(themeButton)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
    expect(
      tester.getSemantics(themeButton).getSemanticsData().label,
      contains('Ember & Steel'),
    );

    for (final category in SettingsCategory.values.skip(1)) {
      final categoryButton = find.widgetWithText(
        TextButton,
        _categoryLabel(category),
      );
      await tester.ensureVisible(categoryButton);
      await tester.tap(categoryButton);
      await tester.pumpAndSettle();
      final contentFinder = find.text(_categoryContent(category));
      await tester.ensureVisible(contentFinder);
      expect(contentFinder, findsOneWidget);
      if (category == SettingsCategory.account) {
        expect(find.byType(LineupProfileAvatar), findsOneWidget);
        expect(find.text(_longProfileName), findsOneWidget);
        expect(find.textContaining(_longAccountName), findsOneWidget);
        expect(find.textContaining(_longServerName), findsOneWidget);
      }
    }
    expect(tester.takeException(), isNull);
  }, semanticsEnabled: true);

  testWidgets('Settings switches expose names, state, and activation', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);

    await _showSettings(tester, controller);
    await _openCategory(tester, SettingsCategory.accessibility);

    final reduceMotion = find.byType(Switch).first;
    var semantics = tester.getSemantics(reduceMotion).getSemanticsData();
    expect(semantics.label, contains('Reduce motion'));
    expect(semantics.flagsCollection.isToggled, Tristate.isFalse);
    expect(semantics.flagsCollection.isEnabled, Tristate.isTrue);
    expect(semantics.hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(reduceMotion);
    await tester.pumpAndSettle();
    expect(controller.settings.reduceMotion, isTrue);
    semantics = tester.getSemantics(reduceMotion).getSemanticsData();
    expect(semantics.flagsCollection.isToggled, Tristate.isTrue);

    await _openCategory(tester, SettingsCategory.support);
    final diagnostics = find.byType(Switch).first;
    semantics = tester.getSemantics(diagnostics).getSemanticsData();
    expect(semantics.label, contains('Record redacted diagnostics'));
    expect(semantics.flagsCollection.isToggled, Tristate.isFalse);
    expect(semantics.flagsCollection.isEnabled, Tristate.isTrue);
    expect(semantics.hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(diagnostics);
    await tester.pumpAndSettle();
    expect(controller.settings.diagnosticsEnabled, isTrue);
    semantics = tester.getSemantics(diagnostics).getSemanticsData();
    expect(semantics.flagsCollection.isToggled, Tristate.isTrue);
  }, semanticsEnabled: true);

  testWidgets('settings controls share one right edge across categories', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = FixtureController(
      scenario: LineupScenario(
        account: const PlexAccount(
          id: 'account',
          name: _longAccountName,
          email: 'synthetic@example.invalid',
        ),
        profile: const PlexHomeUser(
          id: 'profile',
          name: _longProfileName,
          protected: false,
        ),
        server: const PlexServer(
          id: 'server',
          name: _longServerName,
          connections: [],
        ),
      ),
    );
    addTearDown(controller.dispose);

    await _showSettings(tester, controller);
    final dropdown = find.byKey(
      const ValueKey('settings-field-Guide information background'),
    );
    await tester.ensureVisible(dropdown);
    final dropdownRight = tester.getRect(dropdown).right;

    final appearanceSwitch = find.byType(Switch).first;
    await tester.ensureVisible(appearanceSwitch);
    expect(tester.getRect(appearanceSwitch).right, closeTo(dropdownRight, 0.1));

    await _openCategory(tester, SettingsCategory.account);
    final profileButton = find.widgetWithText(OutlinedButton, 'Switch profile');
    await tester.ensureVisible(profileButton);
    expect(tester.getRect(profileButton).right, closeTo(dropdownRight, 0.1));
  });

  testWidgets(
    'visible hours menu keeps all choices and readable descriptions',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 720)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = FixtureController();
      addTearDown(controller.dispose);

      await _showSettings(tester, controller);
      await _openCategory(tester, SettingsCategory.guide);
      final field = find.byKey(const ValueKey('settings-field-Visible hours'));
      await tester.ensureVisible(field);
      expect(find.text('Detailed (2 hours)'), findsOneWidget);
      expect(
        find.text('Choose how much of the schedule appears at once.'),
        findsOneWidget,
      );
      await tester.tap(field);
      await tester.pumpAndSettle();

      expect(find.text('Detailed (2 hours)'), findsNWidgets(2));
      expect(find.text('More room for titles'), findsOneWidget);
      expect(find.text('Wide (3 hours)'), findsOneWidget);
      expect(find.text('Balanced view'), findsOneWidget);
      expect(find.text('Extended (4 hours)'), findsOneWidget);
      expect(find.text('See further ahead'), findsOneWidget);
      expect(
        find.descendant(of: field, matching: find.text('More room for titles')),
        findsNothing,
      );
      final selectedRow = find.ancestor(
        of: find.text('More room for titles'),
        matching: find.byType(LineupDropdownMenuRow),
      );
      final highlight = find.descendant(
        of: selectedRow,
        matching: find.byType(LineupRowSurface),
      );
      expect(tester.widget<LineupRowSurface>(highlight).selected, isTrue);
      final menu = find.ancestor(
        of: selectedRow,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.role == SemanticsRole.menu,
        ),
      );
      expect(
        tester.getRect(highlight).left,
        closeTo(tester.getRect(menu).left, .01),
      );
      expect(
        tester.getRect(highlight).right,
        closeTo(tester.getRect(menu).right, .01),
      );

      expect(find.text('Saved setting'), findsNothing);
    },
  );

  for (final (:size, :scale, :tv, :stacked) in [
    (size: const Size(1280, 720), scale: 1.0, tv: false, stacked: false),
    (size: const Size(1280, 720), scale: 1.5, tv: false, stacked: true),
    (size: const Size(1920, 1080), scale: 1.0, tv: true, stacked: false),
    (size: const Size(1920, 1080), scale: 1.3, tv: true, stacked: false),
    (size: const Size(520, 600), scale: 3.0, tv: false, stacked: true),
  ]) {
    testWidgets(
      'dropdown rows fit their widest choice at $size, text $scale, TV $tv',
      (tester) async {
        await tester.runAsync(loadPinnedTestFonts);
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = FixtureController();
        addTearDown(controller.dispose);
        await _showSettings(tester, controller, isTv: tv);
        await _openCategory(tester, SettingsCategory.guide);

        final field = find.byKey(
          const ValueKey('settings-field-Visible hours'),
        );
        final row = find
            .ancestor(of: field, matching: find.byType(LineupFocusReveal))
            .first;
        final width = tester.getSize(field).width;
        var widest = 0.0;
        var available = 0.0;
        for (final label in [
          'Detailed (2 hours)',
          'Wide (3 hours)',
          'Extended (4 hours)',
        ]) {
          final value = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: field,
              matching: find.text(label, skipOffstage: false),
              skipOffstage: false,
            ),
          );
          widest = math.max(
            widest,
            value.getMaxIntrinsicWidth(double.infinity),
          );
          available = value.constraints.maxWidth;
          // The value never wraps, so a short row ellipsizes it instead.
          expect(value.maxLines, 1);
          expect(value.overflow, TextOverflow.ellipsis);
        }
        if (size.width == 520) {
          // Even the full row is too narrow, so the value ellipsizes.
          expect(width, closeTo(tester.getSize(row).width, .1));
          expect(available, lessThan(widest));
        } else {
          expect(available, greaterThanOrEqualTo(widest));
          expect(width, closeTo(280 * scale, .1));
        }

        final title = tester.getRect(find.text('Visible hours'));
        final toggle = tester.getRect(find.byType(Switch).first);
        if (stacked) {
          expect(tester.getRect(field).left, closeTo(title.left, .1));
          expect(toggle.left, closeTo(title.left, .1));
          expect(toggle.top, greaterThan(tester.getRect(field).bottom));
        } else {
          expect(tester.getRect(field).left, greaterThan(title.right));
          expect(toggle.right, closeTo(tester.getRect(field).right, .1));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'TV Settings dropdown uses the page theme when its trigger is focused',
    (tester) async {
      final focusManager = FocusManager.instance;
      final highlight = focusManager.highlightStrategy;
      focusManager.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => focusManager.highlightStrategy = highlight);
      final controller = FixtureController();
      addTearDown(controller.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(960, 540);
      addTearDown(tester.view.reset);
      await _showSettings(tester, controller, isTv: true);
      final trigger = find.byType(DropdownButton<OverlayTransparency>);
      await tester.ensureVisible(trigger);
      final focus = Focus.of(
        tester.element(
          find.descendant(of: trigger, matching: find.byType(InputDecorator)),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
      final pageRoles = LineupTheme.of(tester.element(find.byType(Scaffold)));
      final popupColor = tester
          .widget<DropdownButton<OverlayTransparency>>(trigger)
          .dropdownColor;
      expect(popupColor, pageRoles.elevatedSurface);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final option = tester.element(find.text('Most solid, easiest to read'));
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

Future<void> _showSettings(
  WidgetTester tester,
  FixtureController controller, {
  bool isTv = false,
  bool? displayMatching,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => DeviceProfileScope(
        profile: profileFor(isTv),
        child: LineupCanvas(child: child ?? const SizedBox.shrink()),
      ),
      theme: LineupTheme.forName(
        LineupThemeName.emberSteel,
        largeFocusIndicators: false,
        formFactor: profileFor(isTv).formFactor,
      ),
      home: RepaintBoundary(
        key: const Key('desktop-settings-render'),
        child: Scaffold(
          body: SettingsView(
            controller: controller,
            displayMatching:
                displayMatching ??
                (!isTv && defaultTargetPlatform == TargetPlatform.windows),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openCategory(
  WidgetTester tester,
  SettingsCategory category,
) async {
  final button = find.widgetWithText(TextButton, _categoryLabel(category));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

String _categoryLabel(SettingsCategory category) => switch (category) {
  SettingsCategory.appearance => 'Appearance',
  SettingsCategory.guide => 'Guide',
  SettingsCategory.playback => 'Playback',
  SettingsCategory.subtitles => 'Subtitles',
  SettingsCategory.accessibility => 'Accessibility',
  SettingsCategory.account => 'Account',
  SettingsCategory.support => 'Support',
};

String _categoryContent(SettingsCategory category) => switch (category) {
  SettingsCategory.appearance => 'Use title artwork',
  SettingsCategory.guide => 'Show now playing in Guide',
  SettingsCategory.playback => 'Pause and seek controls',
  SettingsCategory.subtitles => 'How subtitles look over the picture.',
  SettingsCategory.accessibility => 'Large focus indicators',
  SettingsCategory.account => 'Signed-in Plex account',
  SettingsCategory.support => 'Diagnostics',
};

class _DelayedSettingsStore extends MemoryAppStore {
  Completer<void> pending = Completer<void>();
  bool failNext = false;
  int saveCount = 0;

  @override
  Future<void> save(value) async {
    saveCount++;
    if (failNext) {
      failNext = false;
      throw StateError('synthetic save failure');
    }
    await pending.future;
    await super.save(value);
  }
}
