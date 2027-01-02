import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/diagnostics_view.dart';
import 'package:lineup_desktop/app/lineup_app.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/settings_view.dart';
import 'package:lineup_desktop/licenses/licenses_view.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/settings/subtitle_style.dart';
import 'package:lineup_desktop/ui/handheld_management.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/ui_fixture.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);
const _settingsTab = ValueKey('handheld-tab-settings');
const _profileAvatar = ValueKey('profile-card-taylor');
const _overwideProfileName =
    'Multiplatformregistrationmultiplatformregistrationmultiplatformregistration';
const _protectedOverwideProfileName =
    'Protectedprofileprotectedprofileprotectedprofile';

void main() {
  setUpAll(loadPinnedTestFonts);
  for (final (scale, below) in [(1.0, true), (2.0, true), (1.0, false)]) {
    _h4Test('servers keep button words whole at $scale, below $below', (
      tester,
    ) async {
      _window(
        tester,
        below ? const Size(360, 800) : const Size(690, 840),
        1,
        scale,
      );
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(
            stage: SetupStage.servers,
            profiles: [
              PlexHomeUser(id: 'one', name: 'One', protected: false),
              PlexHomeUser(id: 'two', name: 'Two', protected: false),
            ],
            servers: [
              PlexServer(id: 'a', name: 'Living Room', connections: []),
            ],
          ),
        ),
      );
      final refresh = find.text('Refresh servers');
      final change = find.text('Switch profile');
      final out = find.text('Sign out');
      await tester.ensureVisible(out);
      await tester.pumpAndSettle();
      for (final label in [refresh, change]) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: label, matching: find.byType(RichText)),
        );
        expectHandheldWords([paragraph]);
        if (scale == 1) {
          expect(
            paragraph
                .getBoxesForSelection(
                  TextSelection(
                    baseOffset: 0,
                    extentOffset: paragraph.text.toPlainText().length,
                  ),
                )
                .map((box) => box.top)
                .toSet(),
            hasLength(1),
          );
        }
      }
      expect(
        tester.getTopLeft(out).dy,
        below
            ? greaterThan(tester.getBottomLeft(change).dy)
            : closeTo(tester.getTopLeft(change).dy, 1),
      );
    });
  }

  for (final size in const [
    Size(800, 360),
    Size(915, 412),
    // Split screen, upright.
    Size(360, 420),
    Size(360, 520),
    Size(412, 460),
  ]) {
    _h4Test('Welcome shows its button without scrolling at $size', (
      tester,
    ) async {
      _window(tester, size, 1, 1);
      if (size.width < size.height) {
        const bars = FakeViewPadding(top: 28, bottom: 24);
        tester.view
          ..padding = bars
          ..viewPadding = bars;
      }
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.welcome),
        ),
      );
      final page = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('onboarding-content')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (final part in [
        find.text('Your Plex library, scheduled like television'),
        find.textContaining('Link Plex once'),
        find.ancestor(
          of: find.text('Sign in to Plex'),
          matching: find.bySubtype<FilledButton>(),
        ),
      ]) {
        final rect = tester.getRect(part);
        expect(rect.top, greaterThanOrEqualTo(page.top));
        expect(rect.bottom, lessThanOrEqualTo(page.bottom));
      }
    });
  }

  for (final size in const [Size(360, 800), Size(360, 640), Size(960, 600)]) {
    _h4Test('Welcome keeps its large logo at $size', (tester) async {
      _window(tester, size, 1, 1);
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.welcome),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('onboarding-content')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
    });
  }

  for (final (size, scale) in const [
    (Size(360, 800), 1.0),
    (Size(360, 800), 2.0),
    (Size(800, 360), 1.0),
    (Size(800, 1280), 1.0),
    (Size(1280, 800), 1.0),
  ]) {
    _h4Test('a code that no longer works is one problem and one button at $size, '
        'text $scale', (tester) async {
      _window(tester, size, 1, scale);
      final now = DateTime.utc(2026);
      final slots = <String, Rect>{};
      const failures = {
        'Plex did not respond in time. Check your connection and request a new code.':
            'Plex did not respond in time. Check your connection.',
        'Lineup could not complete Plex sign-in. Request a new code and try again.':
            'Lineup could not complete Plex sign-in.',
      };
      for (final (state, error, dropped) in [
        ('ready', null, false),
        ('expired', 'The Plex link code expired. Request a new code.', false),
        // The controller drops the code after a failure.
        for (final error in failures.keys)
          for (final dropped in [false, true]) ('failed', error, dropped),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(
          tester,
          UiFixture(
            profile: _handheld,
            controller: FixtureController(
              clock: () => now,
              scenario: LineupScenario(
                stage: SetupStage.linking,
                activePin: dropped
                    ? null
                    : PlexPin(
                        id: 1,
                        code: 'ABCD',
                        expiresAt: now.add(
                          Duration(minutes: state == 'expired' ? -1 : 4),
                        ),
                      ),
                error: error,
              ),
            ),
          ),
        );
        for (final name in ['code', 'action']) {
          final slot = tester.getRect(
            find.byKey(ValueKey('linking-$name-slot')),
          );
          // Large text may need more lines for a problem than for a code.
          if (state == 'ready' || scale > 1) {
            slots[name] = slot;
            continue;
          }
          expect(slot.top, closeTo(slots[name]!.top, .01), reason: name);
          expect(slot.height, closeTo(slots[name]!.height, .01), reason: name);
        }
        if (state == 'ready') {
          expect(find.text('Get a new code'), findsNothing);
          continue;
        }
        final problem = state == 'expired'
            ? 'That code expired before sign-in finished.'
            : failures[error]!;
        expect(find.text(problem), findsOneWidget);
        if (size.shortestSide < 600 && scale == 1) {
          // On phones it stands in the middle of the space the code leaves.
          final text = tester.getRect(find.text(problem));
          expect(text.center.dy, closeTo(slots['code']!.center.dy, 1));
          expect(slots['code']!.height, greaterThan(text.height + 20));
        }
        expect(find.text('Get a new code'), findsOneWidget);
        expect(find.textContaining('Request a'), findsNothing);
        expect(find.textContaining('request a'), findsNothing);
        expect(find.textContaining('to continue signing in'), findsNothing);
        expect(find.textContaining('Copy code'), findsNothing);
        expect(find.text('Sign-in unavailable'), findsNothing);
        expect(find.byKey(const ValueKey('linking-status-dot')), findsNothing);
        expect(find.text('Cancel'), findsOneWidget);
        final spoken = find.semantics
            .byPredicate(
              (node) => node.getSemanticsData().flagsCollection.isLiveRegion,
            )
            .evaluate();
        expect(spoken, hasLength(1));
        expect(spoken.single.label, problem);
      }
    });
  }

  for (final size in const [Size(800, 1280), Size(1280, 800)]) {
    for (final expired in [false, true]) {
      _h4Test(
        'the QR placeholder keeps its words whole at $size expired=$expired',
        (tester) async {
          _window(tester, size, 1, 2);
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(boldText: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          final now = DateTime.utc(2026);
          await _pump(
            tester,
            UiFixture(
              profile: _handheld,
              controller: FixtureController(
                clock: () => now,
                scenario: LineupScenario(
                  stage: SetupStage.linking,
                  activePin: PlexPin(
                    id: 1,
                    code: 'ABCD',
                    expiresAt: now.add(Duration(minutes: expired ? -1 : 4)),
                  ),
                  error: expired ? null : 'Plex did not accept this sign-in. Request a new code and try again.',
                ),
              ),
            ),
          );
          _checkParagraphWords(
            tester,
            find.byKey(const ValueKey('linking-qr-slot')),
          );
        },
      );
    }
  }

  for (final scale in [1.0, 2.0]) {
    _h4Test('the tablet link button has room for its label at $scale', (
      tester,
    ) async {
      _window(tester, const Size(800, 1280), 1, scale);
      final now = DateTime.utc(2026);
      Rect slot() =>
          tester.getRect(find.byKey(const ValueKey('linking-action-slot')));
      final slots = <Rect>[];
      for (final (state, label) in [
        ('ready', 'Open browser'),
        ('expired', 'Get a new code'),
        ('failed', 'Get a new code'),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(
          tester,
          UiFixture(
            profile: _handheld,
            controller: FixtureController(
              clock: () => now,
              scenario: LineupScenario(
                stage: SetupStage.linking,
                activePin: PlexPin(
                  id: 1,
                  code: 'ABCD',
                  expiresAt: now.add(
                    Duration(minutes: state == 'expired' ? -1 : 4),
                  ),
                ),
                error: state == 'failed' ? 'Sign-in unavailable' : null,
              ),
            ),
          ),
        );
        final button = tester.getRect(
          find
              .ancestor(
                of: find.text(label),
                matching: find.bySubtype<FilledButton>(),
              )
              .first,
        );
        final text = tester.getRect(find.text(label));
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ),
        );
        expect(
          paragraph.size.height,
          greaterThanOrEqualTo(
            paragraph.getMaxIntrinsicHeight(paragraph.size.width) - .01,
          ),
          reason: 'the label is clipped',
        );
        expect(text.top - button.top, greaterThanOrEqualTo(8 * .9 - .01));
        expect(button.bottom - text.bottom, greaterThanOrEqualTo(8 * .9 - .01));
        expect(slot().height, closeTo(button.height, .01));
        slots.add(slot());
      }
      if (scale == 1) {
        expect(slots.first.height, closeTo(56 * .9, .01));
        for (final other in slots.skip(1)) {
          expect(other.top, closeTo(slots.first.top, .01));
          expect(other.height, closeTo(slots.first.height, .01));
        }
      }
    });
  }

  _h4Test('a save error and the row lines keep the text edges', (tester) async {
    _window(tester, const Size(360, 800), 1, 1);
    await _pump(
      tester,
      UiFixture(profile: _handheld, controller: _FailingSettings()),
    );
    await _openSettings(tester);
    await _tap(tester, find.text('Appearance'));
    final title = find.text('Use title artwork', findRichText: true).first;
    await _tap(tester, title);
    final error = find.textContaining('The previous value was restored');
    await tester.ensureVisible(error);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(error).dx,
      closeTo(tester.getTopLeft(title).dx, .5),
    );
    Rect line(Finder label) => tester.getRect(
      find
          .ancestor(
            of: label,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  switch (w.decoration) {
                    BoxDecoration(border: Border(:final bottom)) =>
                      bottom.width > 0 && bottom.style == BorderStyle.solid,
                    _ => false,
                  },
            ),
          )
          .first,
    );
    final toggle = line(title);
    final field = line(
      find.text('Guide information background', findRichText: true).first,
    );
    expect(tester.getTopLeft(error).dy - toggle.bottom, closeTo(8 * .9, .1));
    expect(toggle.left, closeTo(field.left, .1));
    expect(toggle.right, closeTo(field.right, .1));
  });

  _h4Test('touch to keyboard paints the choice and switch focus ring', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 1, 1);
    final f = UiFixture(
      profile: _handheld,
      scenario: const LineupScenario(
        stage: SetupStage.ready,
        settings: LineupSettings(largeFocusIndicators: true),
      ),
    );
    await _pump(tester, f);
    await _openSettings(tester);
    await _tap(tester, find.text('Playback'));
    Finder rings() => find.byWidgetPredicate(
      (w) => switch (w) {
        Container(
          foregroundDecoration: BoxDecoration(
            border: Border(top: BorderSide(width: > 0)),
          ),
        ) =>
          true,
        _ => false,
      },
    );
    final field = find.byKey(
      const Key('settings-field-Player controls auto-hide'),
    );
    final label = find.text('Additional playback controls', findRichText: true);
    void checkAlignment() {
      final left = tester.getTopLeft(field).dx;
      final description = find.text(
        'Allow seeking and stopping, including from media keys.',
        findRichText: true,
      );
      expect(tester.getTopLeft(label).dx, closeTo(left, .1));
      expect(tester.getTopLeft(description).dx, closeTo(left, .1));
      final slot = find
          .ancestor(of: find.byType(Switch), matching: find.byType(SizedBox))
          .first;
      expect(
        tester.getTopRight(slot).dx,
        closeTo(tester.getTopRight(field).dx, .1),
      );
    }

    checkAlignment();
    await _tap(tester, field);
    expect(rings(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: rings(),
        matching: find.text('6 seconds', findRichText: true),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: rings(), matching: find.byType(Switch)),
      findsOneWidget,
    );
    checkAlignment();
    final ring = find.ancestor(of: label, matching: rings()).first;
    final viewport = find
        .ancestor(of: ring, matching: find.byType(Viewport))
        .first;
    expect(
      tester.getTopLeft(ring).dx,
      greaterThanOrEqualTo(tester.getTopLeft(viewport).dx - .1),
    );
    expect(
      tester.getTopRight(ring).dx,
      lessThanOrEqualTo(tester.getTopRight(viewport).dx + .1),
    );
    final border =
        (tester.widget<Container>(ring).foregroundDecoration! as BoxDecoration)
            .border!;
    expect(
      tester.getTopLeft(label).dx - tester.getTopLeft(ring).dx,
      greaterThan(
        border.dimensions.horizontal /
            2 *
            LineupCanvas.scaleOf(tester.element(label)),
      ),
    );
    final node = _oneTappableNode(
      tester,
      RegExp('Additional playback controls'),
    );
    final saves = f.controller.fixtureStore.savedStates;
    final initialSaves = saves.length;
    bool value() => f.controller.settings.dvrControlsEnabled;
    expect(value(), isFalse);
    node.owner!.performAction(node.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(value(), isTrue);
    expect(saves, hasLength(initialSaves + 1));
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      Focus.of(tester.element(label)).requestFocus();
      await tester.pumpAndSettle();
      final before = value();
      final beforeSaves = saves.length;
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(value(), !before);
      expect(saves, hasLength(beforeSaves + 1));
    }
  });

  _h4Test('Customize keeps a usable field beside playback in short landscape', (
    tester,
  ) async {
    _window(tester, const Size(800, 360), 1, 2);
    tester.view.padding = const FakeViewPadding(left: 28, right: 28);
    tester.view.viewPadding = tester.view.padding;
    final f = UiFixture(
      profile: _handheld,
      scenario: const LineupScenario(stage: SetupStage.ready),
    );
    addTearDown(f.controller.dispose);
    await tester.pumpWidget(
      LineupBootstrap(
        player: f.player,
        controller: f.controller,
        profile: _handheld,
        initialMediaPath: '/synthetic.mp4',
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    f.player.emit(
      const PlayerStatus(state: PlayerState.playing, message: 'Playing'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('handheld-mini-player')), findsOneWidget);
    await _tap(tester, find.text('Subtitles').first);
    await _tap(tester, find.text('Customize'));
    final viewport = find.byKey(const ValueKey('subtitle-rows'));
    expect(
      tester.getBottomLeft(viewport).dy - tester.getTopLeft(viewport).dy,
      greaterThanOrEqualTo(48),
    );
    final field = find.byKey(
      const ValueKey('subtitle-field-subtitleTextColor'),
    );
    final label = find.text('Color', findRichText: true).first;
    expect(
      tester.getTopLeft(label).dy,
      greaterThanOrEqualTo(tester.getTopLeft(viewport).dy),
    );
    expect(field.hitTestable(), findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text('Text Color'), findsOneWidget);
  });

  _h4Test('Playback keeps auto-hide on one line at 360 and Android 2.0', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 1, 1);
    final f = UiFixture(
      profile: _handheld,
      scenario: const LineupScenario(stage: SetupStage.ready),
    );
    addTearDown(f.controller.dispose);
    await tester.pumpWidget(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const AndroidFontScale(2)),
          child: f.build(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openSettings(tester);
    await _tap(tester, find.text('Playback'));
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (w) =>
            w is RichText &&
            w.text.toPlainText().startsWith('Player controls auto'),
      ),
    );
    final text = paragraph.text.toPlainText();
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(
        baseOffset: text.indexOf('auto'),
        extentOffset: text.length,
      ),
    );
    expect(boxes.map((b) => b.top).toSet(), hasLength(1));
  });

  for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
    _h4Test('choice route owns held ${key.debugName} until release', (
      tester,
    ) async {
      _window(tester, const Size(412, 915), 1, 1);
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _openSettings(tester);
      await _tap(tester, find.text('Subtitles'));
      final field = find.byKey(const ValueKey('subtitle-field-subtitleSize'));
      await _tap(tester, field);
      const down = LogicalKeyboardKey.arrowDown;
      await tester.sendKeyDownEvent(down);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(down);
      await tester.sendKeyUpEvent(down);
      await tester.pumpAndSettle();
      expect(
        Focus.of(tester.element(find.text('150%', findRichText: true)))
            .hasFocus,
        isTrue,
      );
      await tester.sendKeyDownEvent(key);
      try {
        await tester.pumpAndSettle();
        expect(find.text('150%'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'subtitleSize');
        await tester.sendKeyRepeatEvent(key);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check), findsNothing);
      } finally {
        await tester.sendKeyUpEvent(key);
      }
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  }

  _h4Test(
    'system Back closes Customize after its choice even with focus elsewhere',
    (tester) async {
      _window(tester, const Size(412, 915), 1, 1);
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _openSettings(tester);
      await _tap(tester, find.text('Subtitles'));
      await _tap(tester, find.text('Customize'));
      await _tap(
        tester,
        find.byKey(const ValueKey('subtitle-field-subtitleTextColor')),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subtitle-customise-back')),
        findsOneWidget,
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Customize'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'subtitleCustomise',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsOneWidget);
    },
  );

  _h4Test('Theme retains focus across pending saves until navigation', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 1, 1);
    final store = _PendingStore();
    await _pump(
      tester,
      UiFixture(
        profile: _handheld,
        controller: FixtureController(
          store: store,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      ),
    );
    await _openSettings(tester);
    await _tap(tester, find.text('Appearance'));
    final theme = find.byType(HandheldSelectField<LineupThemeName>);
    for (final (choice, move, failSave) in [
      ('Slate & Pine', false, false),
      ('Mint Noir', false, true),
      ('Satellite Blue', true, false),
    ]) {
      await _tap(tester, theme);
      await _tap(tester, find.text(choice, findRichText: true));
      final focus = tester
          .widget<InkWell>(
            find.descendant(of: theme, matching: find.byType(InkWell)),
          )
          .focusNode!;
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsNothing);
      if (move) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isFalse);
      }
      final owner = FocusManager.instance.primaryFocus;
      if (failSave) {
        store.pending.last.completeError(StateError('failure'));
      } else {
        store.pending.last.complete();
      }
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, owner);
    }
  });

  for (final size in const [Size(360, 800), Size(800, 360), Size(1280, 800)]) {
    _h4Test('Customize has a usable Back button at $size', (tester) async {
      _window(tester, size, 1, 1);
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _openSettings(tester);
      await _tap(tester, find.text('Subtitles').first);
      await _tap(tester, find.text('Customize'));
      final back = find.byKey(const ValueKey('subtitle-customise-back'));
      expectHandheldTarget(tester, back, touch: true);
      final row = find.byKey(const ValueKey('subtitle-row-subtitleTextColor'));
      final viewport = find.byKey(const ValueKey('subtitle-rows'));
      expect(
        tester.getTopLeft(row).dy,
        greaterThanOrEqualTo(tester.getTopLeft(viewport).dy - .01),
      );
      expect(
        tester.getBottomLeft(row).dy,
        lessThanOrEqualTo(tester.getBottomLeft(viewport).dy + .01),
      );
      await _tap(tester, back);
      expect(find.text('Customize'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'subtitleCustomise',
      );
    });
    _h4Test('handheld controls save once and disable during save at $size', (
      tester,
    ) async {
      _window(tester, size, 1, 1);
      final store = _PendingStore();
      final fixture = UiFixture(
        profile: _handheld,
        controller: FixtureController(
          store: store,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _pump(tester, fixture);
      await _openSettings(tester);
      if (SettingsView.usesCategoryPages(
        tester.element(find.byType(SettingsView)),
        _handheld,
      )) {
        final label = tester.widget<Text>(find.text('Appearance')).style!;
        final description = tester
            .widget<Text>(find.text('Choose the atmosphere of your lineup.'))
            .style!;
        expect((label.fontSize, label.fontWeight), (18, FontWeight.w600));
        expect(
          (description.fontSize, description.fontWeight),
          (15, FontWeight.w400),
        );
        await _tap(tester, find.text('Appearance'));
      }
      final theme = find.byType(HandheldSelectField<LineupThemeName>);
      await _tap(tester, theme);
      await _tap(tester, find.text('Slate & Pine', findRichText: true));
      expect(
        tester.widget<HandheldSelectField<LineupThemeName>>(theme).onChanged,
        isNull,
      );
      store.pending.single.complete();
      await tester.pumpAndSettle();
      expect(fixture.controller.settings.theme, LineupThemeName.slatePine);
      final title = find.text('Use title artwork', findRichText: true);
      final toggle = find.byType(Switch);
      expect(
        tester.getTopLeft(title).dx,
        closeTo(tester.getTopLeft(theme).dx, .1),
      );
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      expect(
        tester.getTopRight(title).dx,
        lessThan(tester.getTopLeft(toggle).dx),
      );
      final node = _oneTappableNode(
        tester,
        RegExp('Use title artwork.*Use available Plex', dotAll: true),
      );
      final original = tester.widget<Switch>(toggle).value;
      expect(
        node.getSemanticsData().flagsCollection.isToggled,
        original ? Tristate.isTrue : Tristate.isFalse,
      );
      await _tap(tester, title);
      expect(tester.widget<Switch>(toggle).value, !original);
      await tester.tap(toggle, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(store.pending, hasLength(2));
      store.pending.last.completeError(StateError('save failed'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, original);
      await _tap(
        tester,
        find.text('Could not save. The previous value was restored.'),
      );
      expect(store.pending, hasLength(2));
    });
  }
  _h4Test(
    'handheld subtitle Custom is not a preset, edits replay after rollback',
    (tester) async {
      _window(tester, const Size(412, 915), 1, 1);
      final store = _PendingStore();
      final fixture = UiFixture(
        profile: _handheld,
        controller: FixtureController(
          store: store,
          scenario: const LineupScenario(
            stage: SetupStage.ready,
            settings: LineupSettings(
              subtitleStyle: SubtitleStyle(textColor: SubtitleColor.red),
            ),
          ),
        ),
      );
      await _pump(tester, fixture);
      await _openSettings(tester);
      await _tap(tester, find.text('Subtitles'));
      Finder field(String name) =>
          find.byKey(ValueKey('subtitle-field-subtitle$name'));
      await _tap(tester, field('Preset'));
      expect(find.text('Custom', findRichText: true), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, field('Size'));
      await _tap(tester, find.text('150%', findRichText: true));
      await _tap(tester, field('Position'));
      await _tap(tester, find.text('Higher', findRichText: true));
      store.pending.single.completeError(StateError('failure'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Higher'), findsOneWidget);
      store.pending.last.complete();
      await tester.pumpAndSettle();
      expect(
        fixture.controller.settings.subtitleStyle.position,
        SubtitlePosition.higher,
      );
      final toggle = find.text(
        'Use device subtitle settings',
        findRichText: true,
      );
      expect(
        tester.getTopLeft(toggle).dx,
        closeTo(tester.getTopLeft(field('Size')).dx, .1),
      );
      expect(
        tester.getTopLeft(find.text('Customize', skipOffstage: false)).dx,
        closeTo(tester.getTopLeft(field('Size')).dx, .1),
      );
      await _tap(tester, toggle);
      expect(
        tester
            .getSemantics(field('Size'))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isFalse,
      );
      store.pending.last.complete();
      await tester.pumpAndSettle();
    },
  );

  for (final (window, display, hasHours) in const [
    (Size(360, 800), Size(360, 800), false),
    (Size(915, 412), Size(915, 412), false),
    (Size(360, 800), Size(600, 960), true),
    (Size(800, 1280), Size(800, 1280), true),
  ]) {
    _h4Test('Guide settings for a $window window on a $display display', (
      tester,
    ) async {
      _window(tester, window, 2, 2);
      tester.view.display.size = display * 2;
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _openSettings(tester);
      await _tap(
        tester,
        find
            .descendant(
              of: find.byType(SettingsView),
              matching: find.text('Guide'),
            )
            .first,
      );
      expect(
        find.text('Visible hours', findRichText: true),
        hasHours ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(
          'Choose how much of the schedule appears at once. This applies when the Guide is wide; a narrower Guide uses a fixed scale.',
          findRichText: true,
        ),
        hasHours ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Show channel sources', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.text('Show now playing in Guide', findRichText: true),
        findsOneWidget,
      );
      for (var index = 0; index < 2; index++) {
        final toggle = find.byType(Switch).at(index);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        final center = tester.getCenter(toggle);
        final original = tester.widget<Switch>(toggle).value;
        await tester.tapAt(center + const Offset(0, 23.8));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, !original);
        await tester.tapAt(center - const Offset(0, 23.8));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, original);
      }
    });
  }
  for (final back in [false, true]) {
    _h4Test(
      'pending cleanup blocks both copy actions and browser, Back=$back',
      (tester) async {
        _window(tester, const Size(360, 800), 1, 1);
        final controller = _CancellingLink();
        final clipboard = Completer<void>();
        final messenger = tester.binding.defaultBinaryMessenger;
        var opened = 0;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') await clipboard.future;
          return null;
        });
        const channel = MethodChannel('lineup/platform');
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'openPlexLink') opened++;
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await _pump(
          tester,
          UiFixture(profile: _handheld, controller: controller),
        );
        await tester.tap(find.text('Copy code and open Plex'));
        await tester.pump();
        if (back) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.text('Cancel'));
        }
        await tester.pumpAndSettle();
        expect(controller.cleanup.started, isTrue);
        expect(controller.activePin, isNotNull);
        clipboard.complete();
        await tester.pumpAndSettle();
        expect(opened, 0);
        for (final label in ['Copy code', 'Copy code and open Plex']) {
          final action = find.ancestor(
            of: find.text(label),
            matching: find.bySubtype<ButtonStyleButton>(),
          );
          expect(tester.widget<ButtonStyleButton>(action).onPressed, isNull);
        }
        controller.cleanup.gate.complete();
        await tester.pumpAndSettle();
        expect(opened, 0);
      },
    );
  }
  for (final outcome in [
    'success',
    'copy failure',
    'both fail',
    'end after failures',
    'cancel',
    'renew',
    'expire',
    'error',
    'unmount',
  ]) {
    _h4Test('phone locks and rechecks the PIN across copy: $outcome', (
      tester,
    ) async {
      _window(tester, const Size(360, 800), 2, 2);
      var now = DateTime.utc(2026, 1, 1);
      final expires = now.add(const Duration(minutes: 4));
      final controller = FixtureController(
        clock: () => now,
        scenario: LineupScenario(
          stage: SetupStage.linking,
          activePin: PlexPin(id: 7, code: 'ABCD', expiresAt: expires),
        ),
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      final bothFail =
          outcome == 'both fail' || outcome == 'end after failures';
      final copyFailed = outcome == 'copy failure' || bothFail;
      final pending = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          calls.add('copy');
          expect(call.arguments, {'text': 'ABCD'});
          await pending.future;
          if (copyFailed) {
            throw PlatformException(code: 'unavailable');
          }
        }
        return null;
      });
      const channel = MethodChannel('lineup/platform');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openPlexLink') {
          expect(call.arguments, isNull);
          calls.add('open');
          return !bothFail;
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _pump(
        tester,
        UiFixture(profile: _handheld, controller: controller),
      );
      final copy = find.widgetWithText(OutlinedButton, 'Copy code');
      expect(tester.getRect(copy).height, greaterThanOrEqualTo(47.99));
      final button = find.ancestor(
        of: find.text('Copy code and open Plex'),
        matching: find.bySubtype<FilledButton>(),
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final label = tester.getRect(find.text('Copy code and open Plex'));
      final slot = tester.getRect(
        find.byKey(const ValueKey('linking-action-slot')),
      );
      expect(slot.height, greaterThan(56 * .9));
      expect(label.bottom, lessThanOrEqualTo(slot.bottom + .01));
      final unit = LineupCanvas.scaleOf(tester.element(button));
      expect(
        tester.getRect(button).top - tester.getRect(copy).bottom,
        greaterThanOrEqualTo(12 * unit - .01),
      );
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      expect(calls, ['copy']);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      switch (outcome) {
        case 'cancel':
          await _tap(tester, find.text('Cancel'));
        case 'renew':
          controller.fixtureActor.present(
            LineupPresentation(
              pin: (PlexPin(id: 8, code: 'EFGH', expiresAt: expires),),
            ),
          );
        case 'expire':
          now = expires.add(const Duration(seconds: 1));
        case 'error':
          controller.fixtureActor.present(
            const LineupPresentation(error: ('Sign-in unavailable',)),
          );
        case 'unmount':
          await tester.pumpWidget(const SizedBox.shrink());
      }
      pending.complete();
      await tester.pumpAndSettle();
      final valid = outcome == 'success' || copyFailed;
      expect(calls, valid ? ['copy', 'open'] : ['copy']);
      if (outcome == 'error') {
        expect(
          tester.getRect(find.byType(FilledButton)).top -
              tester
                  .getRect(find.byKey(const ValueKey('linking-message-slot')))
                  .bottom,
          greaterThanOrEqualTo(12 * unit - .01),
        );
        _checkParagraphWords(
          tester,
          find
              .descendant(
                of: find.byKey(const ValueKey('linking-footer')),
                matching: find.byType(Text),
              )
              .first,
        );
      }
      if (copyFailed) {
        expect(
          find.text('Couldn’t copy the code. Enter the code shown here.'),
          findsOneWidget,
        );
        expect(find.text('Code copied'), findsNothing);
        if (outcome == 'end after failures') {
          controller.fixtureActor.present(
            const LineupPresentation(stage: SetupStage.welcome, pin: (null,)),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('Couldn’t copy'), findsNothing);
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          expect(find.textContaining("Couldn't open"), findsNothing);
        }
        if (outcome == 'both fail') {
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          expect(
            find.textContaining("Couldn't open your browser."),
            findsOneWidget,
          );
        }
      }
    });
  }
  for (final (window, display) in const [
    (Size(412, 915), Size(412, 915)),
    (Size(412, 915), Size(800, 1280)),
    (Size(1280, 800), Size(412, 915)),
  ]) {
    _h4Test('browser failure follows QR visibility on $display in $window', (
      tester,
    ) async {
      _window(tester, window, 1, 1);
      tester.view.display.size = display;
      const channel = MethodChannel('lineup/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: LineupScenario(
            stage: SetupStage.linking,
            activePin: PlexPin(
              id: 7,
              code: 'ABCD',
              expiresAt: DateTime.now().add(const Duration(minutes: 4)),
            ),
          ),
        ),
      );
      final phone = display.shortestSide < 600;
      expect(find.byType(QrImageView), phone ? findsNothing : findsOneWidget);
      await _tap(
        tester,
        find.text(phone ? 'Copy code and open Plex' : 'Open browser'),
      );
      expect(
        find.text(
          phone
              ? "Couldn't open your browser. Copy the code, then visit plex.tv/link on any device."
              : 'Couldn’t open your browser. Scan the QR code or visit plex.tv/link and enter the code.',
        ),
        findsOneWidget,
      );
    });
  }
  for (final (size, dpr) in const [
    (Size(412, 915), 2.625),
    (Size(360, 800), 3.0),
    (Size(800, 1280), 2.0),
    (Size(600, 960), 2.0),
    (Size(690, 840), 2.6),
    (Size(960, 600), 2.0),
    (Size(1280, 800), 2.0),
  ]) {
    for (final textScale in [1.0, 1.3, 2.0]) {
      _h4Test('handheld H4 controls at $size @$dpr text $textScale', (
        tester,
      ) async {
        // The initial Guide has its own separately audited text matrix.
        final startSize = size.width < 412 ? Size(412, size.height) : size;
        _window(tester, startSize, dpr, 1);
        final fixture = UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.ready),
        );
        await _pump(tester, fixture);
        await _openSettings(tester);
        tester.view.physicalSize = size * dpr;
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        await tester.pumpAndSettle();
        final settings = find.byType(SettingsView);
        final settingsContext = tester.element(settings);
        final list = MediaQuery.sizeOf(settingsContext).width < 900;
        final playback = find
            .descendant(of: settings, matching: find.text('Playback'))
            .first;
        if (list) {
          await tester.ensureVisible(playback);
          await tester.pumpAndSettle();
          _oneTappableNode(tester, RegExp(r'Playback'));
          final row = find
              .ancestor(of: playback, matching: find.byType(TextButton))
              .first;
          expect(tester.getSize(row).height, greaterThanOrEqualTo(84));
          _wordsStayOnOneLine(tester, 'Playback');
          expect(find.text('‹ Back to Guide'), findsNothing);
        }
        await _tap(tester, playback);
        expect(
          find.text('Additional playback controls', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.text(
            'Allow seeking and stopping, including from media keys.',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(find.text('Match display HDR in fullscreen'), findsNothing);
        if (list) {
          final back = find.byTooltip('Back to Settings');
          _oneTappableNode(tester, RegExp(r'^Back to Settings$'));
          await _tap(tester, back);
        }
        await _tap(tester, find.text('Subtitles').first);
        expect(find.byKey(const ValueKey('subtitle-rows')), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (list) {
          await _tap(tester, find.byTooltip('Back to Settings'));
        }
        await _tap(tester, find.text('Support').first);
        final openDiagnostics = find.text('Open Diagnostics');
        if (list) {
          tester.view.viewInsets = FakeViewPadding(bottom: 300 * dpr);
          await tester.pumpAndSettle();
          await tester.ensureVisible(openDiagnostics);
          await tester.pumpAndSettle();
          expect(openDiagnostics.hitTestable(), findsOneWidget);
          expect(
            tester.getCenter(openDiagnostics).dy,
            lessThan(size.height - 300),
          );
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
        }
        await _tap(tester, openDiagnostics);
        final diagnostics = find.byType(DiagnosticsView);
        if (handheldStacked(tester.element(diagnostics))) {
          _oneTappableNode(tester, RegExp(r'^Settings · Support$'));
          _oneTappableNode(tester, RegExp(r'^Copy redacted report$'));
        }
        await _tap(tester, find.text('Copy redacted report'));
        expect(find.text('Report copied'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Open Licenses'));
        expect(find.byType(LicensesView), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(LicensesView), findsNothing);
        expect(find.text('Open Licenses'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      _h4Test('profile grid and link display facts at $size text $textScale', (
        tester,
      ) async {
        _window(tester, size, dpr, textScale);
        final linking = UiFixture(
          profile: _handheld,
          scenario: LineupScenario(
            stage: SetupStage.linking,
            activePin: PlexPin(
              id: 7,
              code: 'ABCD',
              expiresAt: DateTime.now().add(const Duration(minutes: 4)),
            ),
          ),
        );
        await _pump(tester, linking);
        expect(
          find.byType(QrImageView),
          size.shortestSide < 600 ? findsNothing : findsOneWidget,
        );
        expect(
          find.text('Scan with your camera'),
          size.shortestSide < 600 ? findsNothing : findsOneWidget,
        );
        final browser = find.text(
          size.shortestSide < 600 ? 'Copy code and open Plex' : 'Open browser',
        );
        await tester.ensureVisible(browser);
        await tester.pumpAndSettle();
        expect(browser.hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        final controller = _PinController();
        final profiles = UiFixture(profile: _handheld, controller: controller);
        await _pump(tester, profiles);
        final first = tester.getRect(find.byKey(_profileAvatar));
        final second = tester.getRect(
          find.byKey(const ValueKey('profile-card-guest')),
        );
        final third = tester.getRect(
          find.byKey(const ValueKey('profile-card-family')),
        );
        expect(first.top, second.top);
        if (size.width < 600) {
          expect(third.top, greaterThan(first.top));
        } else {
          expect(third.top, first.top);
        }
        expect(
          tester.getSize(find.byType(LineupProfileAvatar).first).width *
              LineupCanvas.scaleOf(tester.element(find.byKey(_profileAvatar))),
          closeTo(88, .001),
        );
        _wordsStayOnOneLine(
          tester,
          'A deliberately long synthetic profile name',
        );
        _wordsStayOnOneLine(tester, "Who’s watching?");
        final card = find.byKey(_profileAvatar);
        final badges = find.descendant(
          of: card,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data == 'Restricted' || widget.data == 'Current'),
          ),
        );
        expect(badges, findsNWidgets(2));
        final cardRect = tester.getRect(card);
        for (final badge in badges.evaluate()) {
          final scale = MediaQuery.textScalerOf(badge);
          expect(scale.scale(14), closeTo(14 * math.min(textScale, 1.3), .01));
          expect(
            cardRect.contains(tester.getCenter(find.byWidget(badge.widget))),
            isTrue,
          );
        }
        _oneTappableNode(tester, RegExp(r'Taylor'));
        await _tap(tester, find.text('Taylor'));
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        expect(controller.pinAttempts, isEmpty);
        for (final digit in ['1', '2', '3', '4']) {
          await _tap(tester, find.text(digit).last);
          if (digit != '4') expect(controller.pinAttempts, isEmpty);
        }
        expect(controller.pinAttempts, ['1234']);
        expect(tester.takeException(), isNull);
      });
    }
  }

  _h4Test('hardware Backspace retains failed PIN feedback at zero digits', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 1, 1);
    final controller = _PinController();
    await _pump(tester, UiFixture(profile: _handheld, controller: controller));
    await _tap(tester, find.text('Taylor'));
    for (final digit in ['1', '2', '3', '4']) {
      await _tap(tester, find.text(digit).last);
    }
    final feedback = find.text('Incorrect PIN. Try again.');
    final progress = find.byKey(const ValueKey('profile-pin-progress'));
    expect(feedback, findsOneWidget);
    expect(
      tester.widget<Semantics>(progress).properties.label,
      '0 of 4 digits entered',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(feedback, findsOneWidget);
    expect(
      tester.widget<Semantics>(progress).properties.label,
      '0 of 4 digits entered',
    );
    expect(controller.pinAttempts, ['1234']);
  });

  _h4Test('a profile word wider than the unscaled line ellipsizes intact', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 1, 2);
    await _pump(
      tester,
      UiFixture(profile: _handheld, controller: _PinController()),
    );
    final card = find.byKey(const ValueKey('profile-card-overwide'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    final richText = find.descendant(
      of: card,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.textAlign == TextAlign.center &&
            widget.text.toPlainText().contains(
              _overwideProfileName.substring(0, 1),
            ),
      ),
    );
    expect(richText, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(richText);
    final visual = paragraph.text.toPlainText(includeSemanticsLabels: false);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: visual.length),
    );
    expect(boxes.map((box) => box.top).toSet(), hasLength(1));
    expect(visual, endsWith('…'));
    expect(visual, isNot(_overwideProfileName));
    expect(
      find.semantics
          .byAction(SemanticsAction.tap)
          .evaluate()
          .map((node) => node.getSemanticsData().label)
          .any((label) => label.contains(_overwideProfileName)),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  _h4Test('the protected profile PIN title also fits its long name', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 1, 1);
    await _pump(
      tester,
      UiFixture(profile: _handheld, controller: _PinController()),
    );
    await _tap(
      tester,
      find.byKey(const ValueKey('profile-card-protected-overwide')),
    );
    final sheet = find.byKey(const Key('profile-pin-sheet'));
    final title = find.descendant(
      of: sheet,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('Protectedprofile'),
      ),
    );
    expect(title, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(title);
    final visual = paragraph.text.toPlainText(includeSemanticsLabels: false);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: visual.length),
    );
    expect(boxes.map((box) => box.top).toSet(), hasLength(1));
    expect(visual, endsWith('…'));
    expect(
      find.descendant(
        of: sheet,
        matching: find.bySemanticsLabel(_protectedOverwideProfileName),
      ),
      findsOneWidget,
    );
  });

  _h4Test('Settings tab restores the last list or category page', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 1, 1);
    await _pump(
      tester,
      UiFixture(
        profile: _handheld,
        scenario: const LineupScenario(stage: SetupStage.ready),
      ),
    );
    await _openSettings(tester);
    Future<void> roundTrip() async {
      await _tap(tester, find.byKey(const ValueKey('handheld-tab-guide')));
      expect(find.byType(SettingsView), findsNothing);
      await _openSettings(tester);
    }

    await _tap(tester, find.text('Playback'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await roundTrip();
    expect(find.text('Playback'), findsOneWidget);
    expect(
      find.text('Additional playback controls', findRichText: true),
      findsNothing,
    );

    await _tap(tester, find.text('Appearance'));
    await roundTrip();
    expect(find.byTooltip('Back to Settings'), findsOneWidget);
    expect(find.text('Theme', findRichText: true), findsOneWidget);
    await _tap(tester, find.byTooltip('Back to Settings'));
    await roundTrip();
    expect(find.text('Playback'), findsOneWidget);
    expect(find.text('Theme', findRichText: true), findsNothing);

    await _tap(tester, find.text('Support').first);
    await _tap(tester, find.text('Open Diagnostics'));
    await _tap(tester, find.byTooltip('Settings · Support'));
    expect(find.byTooltip('Back to Settings'), findsOneWidget);
    expect(find.text('Open Diagnostics'), findsOneWidget);
  });

  _h4Test(
    'category and list top survive the width flip, then Back returns to Guide',
    (tester) async {
      _window(tester, const Size(412, 915), 1, 1);
      await _pump(
        tester,
        UiFixture(
          profile: _handheld,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _openSettings(tester);
      final view = find.byType(SettingsView);
      final appearance = find
          .descendant(of: view, matching: find.text('Appearance'))
          .first;
      final top = tester.getTopLeft(appearance);
      for (final open in [false, true]) {
        if (open) await _tap(tester, find.text('Playback'));
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(412, 915);
        await tester.pumpAndSettle();
        if (open) {
          expect(
            find.text('Additional playback controls', findRichText: true),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        expect(tester.getTopLeft(appearance), top);
      }

      await _tap(tester, find.text('Playback'));
      // This window keeps the bottom tabs but Settings uses its rail.
      tester.view.physicalSize = const Size(820, 900);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back to Settings'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(view, findsNothing);
    },
  );

  _h4Test('Diagnostics keeps the wide Player parent across a portrait resize', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 1, 1);
    final fixture = UiFixture(
      profile: _handheld,
      scenario: const LineupScenario(stage: SetupStage.ready),
    );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(
      LineupBootstrap(
        player: fixture.player,
        controller: fixture.controller,
        profile: _handheld,
        initialMediaPath: '/synthetic.mp4',
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(PlayerView), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    tester.view.physicalSize = const Size(412, 915);
    await tester.pump();
    await tester.tap(find.text('Support').first);
    await tester.pump();
    await tester.tap(find.text('Open Diagnostics'));
    await tester.pump();
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(DiagnosticsView), findsNothing);
    expect(find.byType(SettingsView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(PlayerView), findsOneWidget);
  });

  _h4Test('phone QR gate uses display dimensions in a short tablet pane', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2, 1);
    tester.view.display.size = const Size(1600, 2560);
    await _pump(
      tester,
      UiFixture(
        profile: _handheld,
        scenario: LineupScenario(
          stage: SetupStage.linking,
          activePin: PlexPin(
            id: 7,
            code: 'ABCD',
            expiresAt: DateTime.now().add(const Duration(minutes: 4)),
          ),
        ),
      ),
    );
    expect(find.byType(QrImageView), findsOneWidget);
  });

  for (final (host, form, displayMatching, hasLicenses, hasSettings) in const [
    (TargetPlatform.windows, FormFactor.desktop, true, false, false),
    (TargetPlatform.macOS, FormFactor.desktop, false, true, true),
    (TargetPlatform.android, FormFactor.tv, false, true, true),
    (TargetPlatform.android, FormFactor.handheld, false, true, true),
  ]) {
    _h4Test('H4 shell row gates for $host $form', (tester) async {
      _window(tester, const Size(1280, 800), 1, 1, host: host);
      final profile = DeviceProfile(host: host, formFactor: form);
      final player = FixturePlayer()
        ..capabilities = displayMatching
            ? PlayerCapabilities.forHost(TargetPlatform.windows)
            : const PlayerCapabilities.unavailable();
      await _pump(
        tester,
        UiFixture(
          profile: profile,
          player: player,
          scenario: const LineupScenario(stage: SetupStage.welcome),
        ),
      );
      expect(
        find.text('Settings'),
        hasSettings ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(
        tester,
        UiFixture(
          profile: profile,
          player: FixturePlayer()..capabilities = player.capabilities,
          scenario: const LineupScenario(stage: SetupStage.ready),
        ),
      );
      await _openSettings(tester);
      await _tap(tester, find.text('Playback').first);
      expect(
        find.text('Match display HDR in fullscreen'),
        displayMatching ? findsOneWidget : findsNothing,
      );
      await _tap(tester, find.text('Support').first);
      expect(
        find.text('Open Licenses'),
        hasLicenses ? findsOneWidget : findsNothing,
      );
    });
  }
}

class _PinController extends FixtureController {
  _PinController()
    : super(
        scenario: const LineupScenario(
          stage: SetupStage.profiles,
          profile: PlexHomeUser(
            id: 'taylor',
            name: 'Taylor',
            protected: true,
            restricted: true,
          ),
          profiles: [
            PlexHomeUser(
              id: 'taylor',
              name: 'Taylor',
              protected: true,
              restricted: true,
            ),
            PlexHomeUser(id: 'guest', name: 'Guest', protected: false),
            PlexHomeUser(id: 'family', name: 'Family', protected: false),
            PlexHomeUser(
              id: 'overwide',
              name: _overwideProfileName,
              protected: false,
            ),
            PlexHomeUser(
              id: 'protected-overwide',
              name: _protectedOverwideProfileName,
              protected: true,
            ),
            PlexHomeUser(
              id: 'long',
              name: 'A deliberately long synthetic profile name',
              protected: false,
            ),
          ],
        ),
      );

  final pinAttempts = <String?>[];

  @override
  Future<bool> selectProfile(PlexHomeUser selected, {String? pin}) async {
    pinAttempts.add(pin);
    return false;
  }
}

void _window(
  WidgetTester tester,
  Size size,
  double dpr,
  double scale, {
  TargetPlatform host = TargetPlatform.android,
}) {
  debugDefaultTargetPlatformOverride = host;
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = size * dpr;
  tester.view.display
    ..devicePixelRatio = dpr
    ..size = size * dpr;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    tester.view.reset();
    tester.view.display.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

void _h4Test(String name, WidgetTesterCallback body) {
  testWidgets(name, semanticsEnabled: true, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

class _FailingSettings extends FixtureController {
  _FailingSettings()
    : super(scenario: const LineupScenario(stage: SetupStage.ready));

  @override
  Future<void> updateSettings(
    LineupSettings Function(LineupSettings) change,
  ) async => throw StateError('failure');
}

Future<void> _pump(WidgetTester tester, UiFixture fixture) async {
  addTearDown(fixture.controller.dispose);
  await tester.pumpWidget(fixture.build());
  await tester.pumpAndSettle();
}

Future<void> _openSettings(WidgetTester tester) async {
  final tab = find.byKey(_settingsTab);
  if (tab.evaluate().isNotEmpty) {
    await _tap(tester, tab);
    return;
  }
  await _tap(tester, find.byTooltip('Open Lineup menu').first);
  await _tap(tester, find.text('Settings').last);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

SemanticsNode _oneTappableNode(WidgetTester tester, RegExp label) {
  final nodes = find.semantics
      .byAction(SemanticsAction.tap)
      .evaluate()
      .where(
        (node) =>
            !node.isInvisible &&
            !node.isMergedIntoParent &&
            (label.hasMatch(node.getSemanticsData().label) ||
                label.hasMatch(node.getSemanticsData().tooltip)),
      );
  expect(
    nodes,
    hasLength(1),
    reason:
        '$label among ${find.semantics.byAction(SemanticsAction.tap).evaluate().map((node) => (node.label, node.getSemanticsData().tooltip, node.isInvisible, node.isMergedIntoParent)).toList()}',
  );
  final node = nodes.single;
  var rect = node.rect;
  for (
    SemanticsNode? current = node;
    current != null;
    current = current.parent
  ) {
    if (current.transform case final transform?) {
      rect = MatrixUtils.transformRect(transform, rect);
    }
  }
  final shortest =
      math.min(rect.width, rect.height) / tester.view.devicePixelRatio;
  expect(shortest, greaterThanOrEqualTo(48 - .001), reason: '$label');
  return node;
}

void _wordsStayOnOneLine(WidgetTester tester, String text) {
  final plain = find.text(text);
  if (plain.evaluate().isNotEmpty) {
    _checkParagraphWords(tester, plain.first);
    return;
  }
  final wrapped = find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == text,
  );
  expect(wrapped, findsOneWidget);
  final words = text.split(RegExp(r'\s+'));
  for (final word in words) {
    final child = find.descendant(of: wrapped, matching: find.text(word));
    expect(child, findsOneWidget);
    _checkParagraphWords(tester, child);
  }
}

void _checkParagraphWords(WidgetTester tester, Finder text) {
  final richText = find
      .descendant(of: text, matching: find.byType(RichText))
      .first;
  final paragraph = tester.renderObject<RenderParagraph>(richText);
  final plainText = paragraph.text.toPlainText(includeSemanticsLabels: false);
  for (final word in RegExp(r'\S+').allMatches(plainText)) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: word.start, extentOffset: word.end),
    );
    expect(
      boxes.map((box) => box.top).toSet(),
      hasLength(1),
      reason: word.group(0),
    );
    expect(
      boxes.every(
        (box) => box.left >= -1 && box.right <= paragraph.size.width + 1,
      ),
      isTrue,
      reason: word.group(0),
    );
  }
}

class _PendingStore extends MemoryAppStore {
  final pending = <Completer<void>>[];
  @override
  Future<void> save(value) async {
    final gate = Completer<void>();
    pending.add(gate);
    await gate.future;
    await super.save(value);
  }
}

class _HeldCleanup extends MemoryCredentialStore {
  final gate = Completer<void>();
  bool started = false;
  @override
  Future<void> clear() {
    started = true;
    return gate.future;
  }
}

class _CancellingLink extends FixtureController {
  _CancellingLink()
    : super(
        scenario: LineupScenario(
          stage: SetupStage.linking,
          activePin: PlexPin(
            id: 1,
            code: 'ABCD',
            expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          ),
        ),
      );
  final cleanup = _HeldCleanup();
  @override
  MemoryCredentialStore get credentials => cleanup;
}
