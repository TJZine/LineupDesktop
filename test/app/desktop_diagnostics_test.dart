import 'dart:async';

import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/diagnostics_view.dart';
import 'package:lineup_desktop/diagnostics/diagnostics.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';

import '../support/ui_fixture.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    FixtureController controller, {
    bool isTv = false,
    bool largeFocus = false,
    LineupThemeName theme = LineupThemeName.emberSteel,
    VoidCallback? onRecordingSettings,
    PlayerState playbackState = PlayerState.stopped,
    PlayerTelemetry? telemetry,
    DiagnosticPlaybackMethod method = DiagnosticPlaybackMethod.unknown,
  }) async {
    await tester.pumpWidget(
      DeviceProfileScope(
        profile: profileFor(isTv),
        child: MaterialApp(
          builder: LineupCanvas.builder,
          theme: LineupTheme.forName(
            theme,
            largeFocusIndicators: largeFocus,
            formFactor: profileFor(isTv).formFactor,
          ),
          home: RepaintBoundary(
            key: const Key('diagnostic-render'),
            child: Scaffold(
              body: DiagnosticsView(
                controller: controller,
                playback: PlaybackDiagnosticSnapshot(
                  state: playbackState,
                  receivedTelemetry: telemetry,
                  method: method,
                ),
                onRecordingSettings: onRecordingSettings ?? () {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  void expectPlatformFact(
    WidgetTester tester,
    String displayValue, {
    bool isTv = false,
  }) {
    final platformFact = find.byKey(
      const ValueKey('diagnostics-technical-fact-Platform'),
    );
    final text = tester
        .widgetList<Text>(
          find.descendant(of: platformFact, matching: find.byType(Text)),
        )
        .toList();
    expect(text.map((widget) => widget.data), ['Platform', displayValue]);
    expect(text[0].style?.fontSize, isTv ? LineupTypography.tvTextFloor : 14);
    expect(text[1].style?.fontSize, isTv ? 22 : 18);
  }

  for (final gamma in ['pq', 'hlg', 'bt.1886', null]) {
    testWidgets(
      'diagnostic cards format reported picture $gamma and unknown method',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = FixtureController();
        addTearDown(controller.dispose);
        await show(
          tester,
          controller,
          playbackState: PlayerState.playing,
          telemetry: PlayerTelemetry(
            width: 3840,
            height: 2160,
            videoCodec: 'hevc',
            hardwareDecoder: 'videotoolbox',
            gamma: gamma,
            primaries: 'bt.2020',
            signalPeak: 1.23456,
          ),
        );
        await tester.pumpAndSettle();
        final playbackText = find.descendant(
          of: find.byKey(const ValueKey('diagnostics-summary-Playback')),
          matching: find.byType(Text),
        );
        expect(tester.widgetList<Text>(playbackText).map((text) => text.data), [
          'Playback',
          'Playing',
        ]);
        expect(
          find.text(
            gamma == null
                ? 'Unknown'
                : (gamma == 'pq' || gamma == 'hlg')
                ? 'HDR'
                : 'SDR',
          ),
          findsOneWidget,
        );
        expect(find.text('3840 × 2160'), findsOneWidget);
        final cards = [
          for (final title in ['Playback', 'Video', 'Picture', 'Plex'])
            tester.getRect(find.byKey(ValueKey('diagnostics-summary-$title'))),
        ];
        expect(cards.map((r) => r.top).toSet(), hasLength(1));
        expect(cards.map((r) => r.height).toSet(), hasLength(1));
        await tester.tap(find.text('Technical details'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('diagnostics-technical-fact-Primaries'),
            ),
            matching: find.text('BT.2020'),
          ),
          findsOneWidget,
        );
        expect(find.text('1.23'), findsOneWidget);
        if (gamma == 'pq') expect(find.text('PQ'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }
  testWidgets('known method is a separate supporting line', (tester) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    await show(
      tester,
      controller,
      playbackState: PlayerState.playing,
      method: DiagnosticPlaybackMethod.directPlay,
    );
    await tester.pumpAndSettle();
    expect(find.text('Playing'), findsOneWidget);
    expect(find.text('Direct Play'), findsOneWidget);
  });
  for (final tv in [false, true]) {
    testWidgets('Diagnostics notices use the reading size (TV: $tv)', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await show(tester, controller, isTv: tv);
      await tester.pumpAndSettle();

      for (final label in [
        'This session only · Up to 250 recent events retained',
        'Reports exclude credentials, URLs and private paths. Review before sharing.',
      ]) {
        final notice = find.text(label);
        await tester.scrollUntilVisible(
          notice,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.widget<Text>(notice).style?.fontSize, tv ? 20 : 14);
      }
    });
  }

  for (final large in [false, true]) {
    testWidgets(
      'TV technical header uses actual focus ink and header-only frame (large $large)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final previous = FocusManager.instance.highlightStrategy;
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 2;
        try {
          final controller = FixtureController();
          addTearDown(controller.dispose);
          await show(tester, controller, isTv: true, largeFocus: large);
          await tester.pumpAndSettle();
          final technical = find.byKey(
            const PageStorageKey('diagnostic-technical-details'),
          );
          final originalState = tester.state(technical);
          final title = find.text('Technical details');
          final tile = find.descendant(
            of: technical,
            matching: find.byType(ListTile),
          );
          final rect = tester.getRect(tile);
          final roles = LineupTheme.of(tester.element(technical));
          Future<void> key(LogicalKeyboardKey key) async {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }

          await key(LogicalKeyboardKey.arrowDown);
          await key(LogicalKeyboardKey.arrowDown);
          final focusedTheme = ListTileTheme.of(tester.element(tile));
          expect(focusedTheme.tileColor, roles.focusedSurface);
          expect(
            tester.widget<ExpansionTile>(technical).statesController!.value,
            contains(WidgetState.focused),
          );
          expect(tester.widget<Text>(title).style?.color, roles.onFocus);
          final arrow = find.descendant(
            of: tile,
            matching: find.byIcon(Icons.expand_more),
          );
          expect(IconTheme.of(tester.element(arrow)).color, roles.onFocus);
          expect(focusedTheme.shape != null, large);
          if (large) expect(focusedTheme.shape!.dimensions, EdgeInsets.zero);
          expect(tester.getRect(tile), rect);
          await key(LogicalKeyboardKey.select);
          expect(tester.state(technical), same(originalState));
          expect(
            tester.widget<ExpansionTile>(technical).controller!.isExpanded,
            isTrue,
          );
          expect(tester.getRect(tile), rect);
          final body = find.text('Video decoder');
          expect(
            LineupTheme.of(tester.element(body)).primaryText,
            roles.primaryText,
          );
          expect(
            Theme.of(tester.element(body)).textTheme.bodyMedium?.color,
            Theme.of(tester.element(technical)).textTheme.bodyMedium?.color,
          );
          expect(find.text('HDR output'), findsNothing);
          expect(find.text('Renderer output'), findsNothing);
          expect(find.text('Windows display'), findsNothing);
          expect(find.text('HDR matching'), findsNothing);
          expect(find.textContaining('reported by Windows'), findsNothing);
          await key(LogicalKeyboardKey.arrowUp);
          expect(
            tester.widget<ExpansionTile>(technical).controller!.isExpanded,
            isTrue,
          );
          expect(tester.state(technical), same(originalState));
          expect(
            ListTileTheme.of(tester.element(tile)).tileColor,
            isNot(roles.focusedSurface),
          );
          expect(tester.widget<Text>(title).style?.color, roles.primaryText);
          expect(ListTileTheme.of(tester.element(tile)).shape, isNull);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          tester.view.reset();
          FocusManager.instance.highlightStrategy = previous;
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets('Copy redacted report keeps TV focus during and after copying', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final controller = FixtureController();
    addTearDown(controller.dispose);
    final clipboard = Completer<void>();
    var calls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          calls++;
          await clipboard.future;
        }
        return null;
      },
    );
    await show(tester, controller, isTv: true);
    final copy = Focus.of(tester.element(find.text('Copy redacted report')));
    copy.requestFocus();
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.select, platform: 'android');
      await tester.pumpAndSettle();
      expect(copy.hasPrimaryFocus, isTrue);
    }
    expect(calls, 1);
    clipboard.complete();
    await tester.pumpAndSettle();
    expect(find.text('Report copied'), findsOneWidget);
    expect(copy.hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'TV arrows read the full technical panel and reach recording settings',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      try {
        final controller = FixtureController();
        addTearDown(controller.dispose);
        var recordingCalls = 0;
        await show(
          tester,
          controller,
          isTv: true,
          playbackState: PlayerState.playing,
          onRecordingSettings: () => recordingCalls++,
        );
        await tester.pumpAndSettle();
        Future<void> key(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key, platform: 'android');
          await tester.pumpAndSettle();
        }

        bool focusedIn(Finder finder) {
          final target = tester.element(finder);
          final primary =
              FocusManager.instance.primaryFocus?.context as Element?;
          var inside = identical(target, primary);
          primary?.visitAncestorElements((e) {
            inside |= identical(e, target);
            return !inside;
          });
          return inside;
        }

        final copy = find.widgetWithText(FilledButton, 'Copy redacted report');
        final technical = find.byKey(
          const PageStorageKey('diagnostic-technical-details'),
        );
        final recording = find.byKey(
          const Key('diagnostics-recording-settings-message'),
        );
        // Enter through normal remote traversal, with no pointer or requestFocus.
        await key(LogicalKeyboardKey.arrowDown);
        expect(focusedIn(copy), isTrue);
        await key(LogicalKeyboardKey.arrowDown);
        expect(focusedIn(technical), isTrue);
        await key(LogicalKeyboardKey.select);
        final list = tester.widget<ListView>(find.byType(ListView));
        final scroll = list.controller!;
        final start = scroll.offset;
        await key(LogicalKeyboardKey.arrowDown);
        expect(scroll.offset, greaterThan(start));
        final viewport = tester.getRect(find.byType(ListView));
        var sawLowerDetails = false;
        var sawEvents = false;
        for (var i = 0; i < 60; i++) {
          for (final pair in [
            (
              find.byKey(
                const ValueKey('diagnostics-technical-fact-Renderer output'),
              ),
              true,
            ),
            (find.text('Recent events'), false),
          ]) {
            if (pair.$1.evaluate().isNotEmpty) {
              final rect = tester.getRect(pair.$1);
              final visible =
                  rect.top >= viewport.top && rect.bottom <= viewport.bottom;
              if (pair.$2) {
                sawLowerDetails |= visible;
              } else {
                sawEvents |= visible;
              }
            }
          }
          if (scroll.offset >= scroll.position.maxScrollExtent) break;
          await key(LogicalKeyboardKey.arrowDown);
        }
        expect(sawLowerDetails, isTrue);
        expect(sawEvents, isTrue);
        expect(focusedIn(technical), isTrue);
        await key(LogicalKeyboardKey.arrowDown);
        expect(focusedIn(recording), isTrue);
        await key(LogicalKeyboardKey.select);
        expect(recordingCalls, 1);
        await key(LogicalKeyboardKey.arrowUp);
        expect(focusedIn(technical), isTrue);
        // Reverse reading while the existing expanded toggle retains ownership.
        for (var i = 0; i < 60 && scroll.offset > 0; i++) {
          await key(LogicalKeyboardKey.arrowUp);
        }
        expect(scroll.offset, 0);
        await key(LogicalKeyboardKey.arrowUp);
        expect(focusedIn(copy), isTrue);
        // Select still collapses the panel; ordinary traversal then reaches the
        // interactive control below it without swallowing its activation.
        await key(LogicalKeyboardKey.arrowDown);
        await key(LogicalKeyboardKey.select);
        await key(LogicalKeyboardKey.arrowDown);
        expect(focusedIn(recording), isTrue);
        await key(LogicalKeyboardKey.select);
        expect(recordingCalls, 2);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  for (final (tv, scale) in [(true, 1.0), (true, 1.3), (false, 2.0)]) {
    testWidgets(
      'recording-off settings action fits and activates TV=$tv scale=$scale',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = FixtureController();
        addTearDown(controller.dispose);
        var calls = 0;
        await show(
          tester,
          controller,
          isTv: tv,
          onRecordingSettings: () => calls++,
        );
        await tester.pumpAndSettle();
        final inline = find.byKey(
          const Key('diagnostics-recording-settings-message'),
        );
        final header = find.byKey(
          const Key('diagnostics-recording-settings-header'),
        );
        final offState = find.byKey(const Key('diagnostics-recording-off'));
        bool focused(Finder button) => Focus.of(
          tester.element(
            find.descendant(
              of: button,
              matching: find.text('Recording settings'),
            ),
          ),
        ).hasPrimaryFocus;

        if (tv) {
          final label = find.descendant(
            of: inline,
            matching: find.text('Recording settings'),
          );
          final paragraph = find.descendant(
            of: label,
            matching: find.byType(RichText),
          );
          expect(tester.widget<RichText>(paragraph).text.style?.fontSize, 20);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(
            Focus.of(tester.element(find.text('Copy redacted report')))
                .hasPrimaryFocus,
            isTrue,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(focused(inline), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          await tester.ensureVisible(inline);
          await tester.pumpAndSettle();
          await tester.tap(inline);
        }
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(header, findsNothing);
        final stateBounds = tester.getRect(offState);
        for (final content in [
          find.text('Diagnostic recording is off'),
          find.text('Turn on recording, then reproduce the issue.'),
          inline,
        ]) {
          final bounds = tester.getRect(content);
          expect(bounds.top, greaterThanOrEqualTo(stateBounds.top));
          expect(bounds.bottom, lessThanOrEqualTo(stateBounds.bottom));
        }
        expect(inline.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final tv in [true, false]) {
    testWidgets(
      'one recording settings button follows recording and keeps focus TV=$tv',
      (tester) async {
        // Short enough that the page scrolls between the two places.
        tester.view
          ..physicalSize = tv ? const Size(1920, 1080) : const Size(1280, 480)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = FixtureController();
        addTearDown(controller.dispose);
        await show(tester, controller, isTv: tv);
        await tester.pumpAndSettle();
        final header = find.byKey(
          const Key('diagnostics-recording-settings-header'),
        );
        final message = find.byKey(
          const Key('diagnostics-recording-settings-message'),
          skipOffstage: false,
        );
        FocusNode focusOf(Finder place) => tester
            .widget<TextButton>(
              find.descendant(
                of: place,
                matching: find.byType(TextButton, skipOffstage: false),
                skipOffstage: false,
              ),
            )
            .focusNode!;
        void focusedOn(Finder button) {
          expect(button.hitTestable(), findsOneWidget);
          expect(FocusManager.instance.primaryFocus, same(focusOf(button)));
        }

        expect(header, findsNothing);
        expect(find.text('Recording off'), findsOneWidget);
        focusOf(message).requestFocus();
        await tester.ensureVisible(message);
        await tester.pumpAndSettle();
        focusedOn(message);

        controller.diagnostics.enabled = true;
        await tester.pumpAndSettle();
        expect(message, findsNothing);
        expect(find.text('Recording on'), findsOneWidget);
        focusedOn(header);

        controller.diagnostics.enabled = false;
        await tester.pumpAndSettle();
        expect(header, findsNothing);
        focusedOn(message);

        // Focus somewhere else stays there.
        final copy = Focus.of(
          tester.element(
            find.text('Copy redacted report', skipOffstage: false),
          ),
        );
        copy.requestFocus();
        await tester.pumpAndSettle();
        controller.diagnostics.enabled = true;
        await tester.pumpAndSettle();
        expect(copy.hasPrimaryFocus, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final theme in LineupThemeName.values) {
    testWidgets('the recording settings button that takes over the focus on TV '
        'is filled at once, ${theme.label}', (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = FixtureController();
      addTearDown(controller.dispose);
      await show(tester, controller, isTv: true, theme: theme);
      await tester.pumpAndSettle();
      final message = find.byKey(
        const Key('diagnostics-recording-settings-message'),
        skipOffstage: false,
      );
      final header = find.byKey(
        const Key('diagnostics-recording-settings-header'),
      );
      // Inside the button, left of its words and of its round corner.
      Future<Color> paintedBeside(Finder button) async {
        final page = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const Key('diagnostic-render')),
        );
        final rect = tester.getRect(button);
        final point = page.globalToLocal(rect.centerLeft + const Offset(4, 0));
        return (await tester.runAsync(() async {
          final image = await page.toImage();
          final pixels = (await image.toByteData())!;
          final i = (point.dy.floor() * image.width + point.dx.floor()) * 4;
          image.dispose();
          return Color.fromARGB(
            255,
            pixels.getUint8(i),
            pixels.getUint8(i + 1),
            pixels.getUint8(i + 2),
          );
        }))!;
      }

      final fill = LineupTheme.of(tester.element(message)).focusedSurface;
      Focus.of(
        tester.element(find.text('Recording settings', skipOffstage: false)),
      ).requestFocus();
      await tester.pumpAndSettle();
      expect(await paintedBeside(message), fill);
      for (final (recording, button) in [(true, header), (false, message)]) {
        controller.diagnostics.enabled = recording;
        // The frame of the change and the one after it, no animation.
        await tester.pump();
        await tester.pump();
        expect(await paintedBeside(button), fill, reason: 'at once');
        await tester.pumpAndSettle();
        expect(await paintedBeside(button), fill, reason: 'at rest');
      }
    });
  }

  testWidgets('diagnostics exposes its report and technical details', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await show(tester, controller);
      await tester.pumpAndSettle();
      expect(find.text('Recording off'), findsOneWidget);
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    expect(find.text('Copy redacted report'), findsOneWidget);
    expect(
      find.text('Nothing is playing. Start a channel to see playback details.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('diagnostics-summary-Playback')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    expectPlatformFact(tester, 'Windows');
    for (final row in ['Windows display', 'HDR matching', 'Renderer output']) {
      expect(find.text(row), findsOneWidget);
    }
    expect(
      find.text(
        "Display state is reported by Windows; it does not verify the TV's picture.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('macOS technical details report HDR output as OS-managed', (
    tester,
  ) async {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await show(tester, controller);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('HDR output'), findsOneWidget);
      expectPlatformFact(tester, 'macOS');
      expect(find.text('Managed by macOS'), findsOneWidget);
      expect(find.text('Renderer output'), findsOneWidget);
      expect(find.text('Windows display'), findsNothing);
      expect(find.text('HDR matching'), findsNothing);
      expect(
        find.text(
          'macOS manages HDR output; Lineup does not change display modes.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('reported by Windows'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'Android technical details show reported facts and the Plex route',
    (tester) async {
      final controller = FixtureController(
        scenario: LineupScenario(
          connection: PlexConnection(
            uri: Uri.parse('https://synthetic.invalid'),
            local: true,
            relay: false,
            latency: const Duration(milliseconds: 46),
          ),
        ),
      );
      addTearDown(controller.dispose);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await show(tester, controller, isTv: true);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Technical details'));
        await tester.pumpAndSettle();
        for (final label in [
          'Windows display',
          'HDR matching',
          'HDR output',
          'Renderer output',
          'Pixel format',
          'Color matrix',
          'Reported signal peak',
        ]) {
          expect(find.text(label), findsNothing);
        }
        expect(find.textContaining('reported by Windows'), findsNothing);
        expect(
          find.byKey(const ValueKey('diagnostics-technical-fact-Video output')),
          findsNothing,
        );
        expectPlatformFact(tester, 'Android', isTv: true);
        expect(find.text('Video decoder'), findsOneWidget);
        expect(find.text('Transfer'), findsOneWidget);
        expect(find.text('Primaries'), findsOneWidget);
        expect(find.text('Plex connection'), findsOneWidget);
        expect(find.text('Direct local · 46 ms'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'copy failure retains context and retry produces an allowlisted snapshot',
    (tester) async {
      final controller = FixtureController(
        scenario: LineupScenario(
          server: const PlexServer(
            id: 'synthetic',
            name: 'Private Server Sentinel',
            connections: [],
          ),
        ),
      );
      addTearDown(controller.dispose);
      controller.diagnostics.enabled = true;
      controller.diagnostics.add(DiagnosticEvent.pinCancellationFailed, {
        'code': 'auth-denied',
      });
      controller.diagnostics.add(DiagnosticEvent.playbackRequestFailed, {
        'operation': 'audio_track',
        'code': 'command_error',
      });
      controller.diagnostics.add(DiagnosticEvent.nativePlaybackFailed, {
        'failureCode': 'safe-looking-private-sentinel',
      });
      controller.diagnostics.add(
        DiagnosticEvent.someCollectionsCouldNotBeLoaded,
        {'count': 2},
      );
      controller.diagnostics.add(DiagnosticEvent.castPortraitUnavailable, {
        'code': 'portrait_https',
        'failureCode': 'unavailable',
        'count': 1,
      });
      controller.diagnostics.add(DiagnosticEvent.castPortraitUnavailable, {
        'code': 'portrait_unknown_secret',
        'failureCode': 'private-failure',
        'count': 1,
        'server': 'https://private.example/secret?X-Plex-Token=token-secret',
        'path': '/Users/private/title.mkv',
        'title': 'Private Title Sentinel',
      });
      var failures = true;
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            if (failures) throw PlatformException(code: 'unavailable');
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await show(tester, controller);
      await tester.tap(find.text('Copy redacted report'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t copy the report. Try again.'), findsOneWidget);
      expect(find.text('Diagnostics'), findsWidgets);
      failures = false;
      await tester.tap(find.text('Copy redacted report'));
      await tester.pumpAndSettle();
      expect(find.text('Report copied'), findsOneWidget);
      expect(copied, contains('Playback state: stopped'));
      expect(copied, contains('Playback method: Unknown'));
      expect(
        copied,
        contains('plex-auth: PIN cancellation failed (code=auth-denied)'),
      );
      expect(copied, contains('operation=audio_track, code=command_error'));
      expect(copied, isNot(contains('safe-looking-private-sentinel')));
      expect(
        copied,
        contains(
          'plex-library: Some collections could not be loaded (count=2)',
        ),
      );
      expect(
        copied,
        contains(
          'plex: Cast portrait unavailable (code=portrait_https, '
          'failureCode=unavailable, count=1)',
        ),
      );
      expect(copied, isNot(contains('portrait_unknown_secret')));
      expect(copied, isNot(contains('private-failure')));
      expect(copied, isNot(contains('private.example')));
      expect(copied, isNot(contains('Private Title Sentinel')));
      expect(copied, isNot(contains(controller.server!.name)));
    },
  );

  testWidgets(
    'arriving events preserve an expanded event until explicitly refreshed',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = FixtureController();
      addTearDown(controller.dispose);
      controller.diagnostics.enabled = true;
      controller.diagnostics.add(DiagnosticEvent.operationFailed, {
        'code': 'unexpected',
      });
      final semantics = tester.ensureSemantics();

      await show(tester, controller);
      final time = controller.diagnostics.entries.single.time.toLocal();
      final timestamp = [
        time.hour,
        time.minute,
        time.second,
      ].map((part) => part.toString().padLeft(2, '0')).join(':');
      expect(find.text(timestamp), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp('${RegExp.escape(timestamp)}.*Application: Operation failed'),
        ),
        findsOneWidget,
      );
      expect(find.text('Application'), findsOneWidget);
      expect(find.text('Recording on'), findsOneWidget);
      semantics.dispose();
      await tester.tap(find.text('Operation failed'));
      await tester.pumpAndSettle();
      expect(find.text('Code: unexpected', findRichText: true), findsOneWidget);
      final oldPosition = tester.getTopLeft(find.text('Operation failed'));
      final reservedSlot = tester.getRect(
        find.byKey(const ValueKey('diagnostics-new-events-slot')),
      );
      controller.diagnostics.add(DiagnosticEvent.pinCancellationFailed);
      await tester.pumpAndSettle();
      expect(find.text('1 new event'), findsOneWidget);
      expect(
        tester.getRect(
          find.byKey(const ValueKey('diagnostics-new-events-slot')),
        ),
        reservedSlot,
      );
      expect(find.text('Code: unexpected', findRichText: true), findsOneWidget);
      expect(tester.getTopLeft(find.text('Operation failed')), oldPosition);
      expect(find.text('PIN cancellation failed'), findsNothing);
      await tester.tap(find.text('1 new event'));
      await tester.pumpAndSettle();
      expect(find.text('PIN cancellation failed'), findsOneWidget);
      controller.diagnostics.enabled = false;
      await tester.pumpAndSettle();
      expect(find.text('Operation failed'), findsNothing);
      expect(find.text('Diagnostic recording is off'), findsOneWidget);
    },
  );

  for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
    testWidgets(
      'new event count does not move the expanded reader at ${size.width}x${size.height} with enlarged text',
      (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final controller = FixtureController();
        addTearDown(controller.dispose);
        controller.diagnostics.enabled = true;
        controller.diagnostics.add(DiagnosticEvent.operationFailed, {
          'code': 'unexpected',
        });
        await show(tester, controller);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Operation failed'));
        await tester.tap(find.text('Operation failed'));
        await tester.pumpAndSettle();

        final readerPosition = tester.getTopLeft(
          find.text('Code: unexpected', findRichText: true),
        );
        final slotFinder = find.byKey(
          const ValueKey('diagnostics-new-events-slot'),
        );
        final initialSlot = tester.getRect(slotFinder);
        expect(initialSlot.height, greaterThan(0));

        for (var count = 1; count <= 10; count++) {
          controller.diagnostics.add(DiagnosticEvent.pinCancellationFailed);
          await tester.pumpAndSettle();
          expect(
            find.text('$count new ${count == 1 ? 'event' : 'events'}'),
            findsOneWidget,
          );
          expect(tester.getRect(slotFinder), initialSlot);
          expect(
            tester.getTopLeft(
              find.text('Code: unexpected', findRichText: true),
            ),
            readerPosition,
          );
        }
      },
    );
  }

  testWidgets(
    'technical details reuse the summary grid and shared fact columns',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = FixtureController();
      addTearDown(controller.dispose);
      controller.diagnostics.enabled = true;
      controller.diagnostics.add(DiagnosticEvent.guideScheduleLoadTimedOut);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await show(tester, controller, playbackState: PlayerState.playing);
        await tester.tap(find.text('Technical details'));
        await tester.pumpAndSettle();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }

      final summaryPlayback = tester.getRect(
        find.byKey(const ValueKey('diagnostics-summary-Playback')),
      );
      final summaryVideo = tester.getRect(
        find.byKey(const ValueKey('diagnostics-summary-Video')),
      );
      final summarySignal = tester.getRect(
        find.byKey(const ValueKey('diagnostics-summary-Picture')),
      );
      final application = tester.getRect(
        find.byKey(const ValueKey('diagnostics-technical-Application')),
      );
      final videoOutput = tester.getRect(
        find.byKey(const ValueKey('diagnostics-technical-Video output')),
      );
      final mediaSignal = tester.getRect(
        find.byKey(const ValueKey('diagnostics-technical-Media signal')),
      );

      expect(application.left, closeTo(summaryPlayback.left, 0.1));
      expect(videoOutput.left, closeTo(summaryVideo.left, 0.1));
      expect(mediaSignal.left, closeTo(summarySignal.left, 0.1));
      expect(
        tester
            .getRect(
              find.byKey(const ValueKey('diagnostics-technical-fact-Transfer')),
            )
            .width,
        closeTo(
          tester
              .getRect(
                find.byKey(
                  const ValueKey('diagnostics-technical-fact-Pixel format'),
                ),
              )
              .width,
          0.1,
        ),
      );
      expect(
        tester
            .getRect(
              find.byKey(const ValueKey('diagnostics-technical-fact-Transfer')),
            )
            .left,
        closeTo(
          tester
              .getRect(
                find.byKey(
                  const ValueKey('diagnostics-technical-fact-Pixel format'),
                ),
              )
              .left,
          0.1,
        ),
      );

      final technicalTile = tester.getRect(
        find.byKey(const PageStorageKey('diagnostic-technical-details')),
      );
      final event = controller.diagnostics.entries.single;
      await tester.ensureVisible(find.byKey(ObjectKey(event)));
      expect(
        tester.getRect(find.byKey(ObjectKey(event))).right,
        closeTo(technicalTile.right, 0.1),
      );
    },
  );

  for (final isTv in [false, true]) {
    for (final (width, scale) in [(1280.0, 1.0), (1280.0, 1.5), (620.0, 1.3)]) {
      testWidgets(
        '${isTv ? 'TV' : 'desktop'} event details line up with their message at $width text $scale',
        (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final controller = FixtureController();
          addTearDown(controller.dispose);
          controller.diagnostics.enabled = true;
          controller.diagnostics.add(DiagnosticEvent.operationFailed, {
            'code': 'unexpected',
          });
          await show(tester, controller, isTv: isTv);
          expect(find.text('1 event · newest first'), findsOneWidget);
          final message = find.text('Operation failed');
          await tester.ensureVisible(message);
          await tester.pumpAndSettle();
          await tester.tap(message);
          await tester.pumpAndSettle();
          expect(
            tester
                .getTopLeft(find.text('Code: unexpected', findRichText: true))
                .dx,
            closeTo(tester.getTopLeft(message).dx, .1),
          );
        },
      );
    }
  }

  for (final theme in LineupThemeName.values) {
    for (final large in [false, true]) {
      testWidgets(
        'TV fills a focused event, collapsed and expanded, in ${theme.label} '
        '(large $large)',
        (tester) async {
          final previous = FocusManager.instance.highlightStrategy;
          FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.alwaysTouch;
          addTearDown(() => FocusManager.instance.highlightStrategy = previous);
          tester.view
            ..physicalSize = const Size(1920, 1080)
            ..devicePixelRatio = 2;
          addTearDown(tester.view.reset);
          final controller = FixtureController();
          addTearDown(controller.dispose);
          controller.diagnostics.enabled = true;
          controller.diagnostics.add(DiagnosticEvent.operationFailed, {
            'code': 'unexpected',
          });
          await show(
            tester,
            controller,
            isTv: true,
            largeFocus: large,
            theme: theme,
          );
          final message = find.text('Operation failed');
          final tile = find.ancestor(
            of: message,
            matching: find.byType(ListTile),
          );
          final area = find.descendant(of: tile, matching: find.byType(Text));
          final roles = LineupTheme.of(
            tester.element(find.byType(DiagnosticsView)),
          );
          final place = tester.getRect(message);
          void expectFocused(bool focused) {
            final tileTheme = ListTileTheme.of(tester.element(tile));
            expect(
              tileTheme.tileColor,
              focused ? roles.focusedSurface : isNot(roles.focusedSurface),
            );
            if (focused) {
              const box = Rect.fromLTWH(0, 0, 100, 64);
              expect(
                tileTheme.shape!
                    .getOuterPath(box, textDirection: TextDirection.ltr)
                    .getBounds(),
                const Rect.fromLTRB(-12, 0, 112, 64),
              );
              for (final text in area.evaluate()) {
                expect(
                  (text.widget as Text).style!.color,
                  isIn([roles.onFocus, roles.focusSecondaryText]),
                );
              }
              expect(
                IconTheme.of(
                  tester.element(
                    find.descendant(
                      of: tile,
                      matching: find.byIcon(Icons.expand_more),
                    ),
                  ),
                ).color,
                roles.onFocus,
              );
            } else {
              expect(tileTheme.shape, isNull);
              expect(tester.widget<Text>(message).style!.color, isNull);
            }
          }

          expectFocused(false);
          for (var i = 0; i < 10; i++) {
            if (Focus.of(tester.element(message)).hasPrimaryFocus) break;
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.pumpAndSettle();
          }
          expect(Focus.of(tester.element(message)).hasPrimaryFocus, isTrue);
          expectFocused(true);
          expect(tester.getRect(message).left, place.left);
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pumpAndSettle();
          final details = find.text('Code: unexpected', findRichText: true);
          expect(details, findsOneWidget);
          expectFocused(true);
          expect(
            LineupTheme.of(tester.element(details)).primaryText,
            roles.primaryText,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          expectFocused(false);
        },
      );
    }
  }
}
