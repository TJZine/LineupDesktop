import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channels_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/diagnostics_view.dart';
import 'package:lineup_desktop/app/handheld_navigation.dart';
import 'package:lineup_desktop/app/navigation_shortcuts.dart';
import 'package:lineup_desktop/app/settings_view.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/licenses/licenses_view.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/native_video_surface.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/playback/subtitle_layer.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/handheld_text.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';

import '../support/golden_test_support.dart';
import '../support/ui_fixture.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);
final _now = DateTime.utc(2026, 1, 15, 3, 17);

void main() {
  const platform = MethodChannel('lineup/platform');
  var backgrounded = 0;
  setUp(() {
    backgrounded = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
          if (call.method == 'moveTaskToBack') backgrounded++;
          return true;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, null);
  });

  void navigationTest(String name, WidgetTesterCallback body) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await body(tester);
      } finally {
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  Future<void> tab(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(ValueKey('handheld-tab-$name')));
    await tester.pumpAndSettle();
  }

  for (final size in const [Size(915, 412), Size(1280, 800)]) {
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      for (final toGuide in [false, true]) {
        navigationTest(
          'held ${key.debugName} from ${toGuide ? "Full Guide" : "Guide grid"} at $size activates once',
          (tester) async {
            tester.view
              ..devicePixelRatio = 1
              ..physicalSize = size;
            addTearDown(tester.view.reset);
            final lineup = _TwoChannelController();
            addTearDown(lineup.dispose);
            final app = UiFixture(
              profile: _handheld,
              controller: lineup,
              guideClock: () => _now,
            );
            await tester.pumpWidget(app.build());
            await tester.pumpAndSettle();
            final player = find.byType(PlayerView);
            Future<void> focus(String text) async {
              final button = Focus.of(tester.element(find.text(text)));
              button.requestFocus();
              await tester.pumpAndSettle();
              expect(button.hasPrimaryFocus, isTrue);
            }

            Future<void> settle() async {
              await tester.pump();
              if (app.player.status.state == PlayerState.loading) {
                app.player.emit(
                  const PlayerStatus(
                    state: PlayerState.playing,
                    message: 'Playing',
                  ),
                );
              }
              await tester.pumpAndSettle();
            }

            if (toGuide) {
              await tester.sendKeyEvent(key);
              await settle();
              tester.widget<PlayerView>(player).controller.showMiniGuide();
              await settle();
              await focus('Full Guide');
            }
            await tester.sendKeyDownEvent(key);
            try {
              await settle();
              expect(app.player.loads, hasLength(1));
              if (toGuide) {
                expect(player, findsNothing);
              } else {
                // Move focus while the original grid activation is still held.
                await focus('Channels');
              }
              await tester.sendKeyRepeatEvent(key);
              await settle();
              expect(app.player.loads, hasLength(1));
              if (toGuide) {
                expect(player, findsNothing);
              } else {
                expect(find.text('Full Guide'), findsNothing);
              }
            } finally {
              await tester.sendKeyUpEvent(key);
            }
            // A distinct press must still activate the destination control.
            await tester.sendKeyEvent(key);
            await settle();
            expect(player, findsOneWidget);
            expect(app.player.loads, hasLength(toGuide ? 2 : 1));
            if (!toGuide) expect(find.text('Full Guide'), findsOneWidget);
          },
        );
      }
    }
  }

  navigationTest(
    'Guide picture and strip preserve the paused output through rotation',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
      final lineup = _TwoChannelController();
      addTearDown(lineup.dispose);
      final app = UiFixture(
        profile: _handheld,
        controller: lineup,
        guideClock: () => _now,
      );
      final player = app.player;
      await tester.pumpWidget(app.build());
      await tester.pumpAndSettle();
      final live = find.bySemanticsLabel(RegExp(r'^Program A, channel 1'));
      await tester.tap(live);
      await tester.pump();
      final c = tester.widget<PlayerView>(find.byType(PlayerView)).controller;
      player.emit(
        const PlayerStatus(state: PlayerState.playing, message: 'Playing'),
      );
      await tester.pumpAndSettle();
      await c.pause();
      player.emit(
        const PlayerStatus(state: PlayerState.paused, message: 'Paused'),
      );
      final cues = SubtitleCues([
        SubtitleCue(
          align: 2,
          lines: [
            [const SubtitleSegment(text: 'Caption')],
          ],
        ),
      ]);
      player.emitSubtitleCues(cues);
      await tester.pumpAndSettle();
      final plays = player.plays;
      player.videoRects.clear();
      Future<void> check() async {
        await tester.pumpAndSettle();
        expect(find.byType(NativeVideoSurface), findsOneWidget);
        expect(player.loads, hasLength(1));
        expect(player.stops, 0);
        expect(player.plays, plays);
        expect(c.handheldPaused, isTrue);
        expect(player.subtitleCues.value, same(cues));
        expect(player.videoRects, isNotEmpty);
        expect(
          player.videoRects.every(
            (r) => r.width > 0 && r.height > 0 && r.showSubtitles,
          ),
          isTrue,
        );
      }

      for (final key in [
        'guide-picture-in-picture',
        'handheld-guide-now-strip',
      ]) {
        await tester.binding.handlePopRoute();
        await check();
        final native = find.byType(NativeVideoSurface);
        final size = tester.getSize(native);
        final stripHeight = tester
            .getSize(find.byKey(const Key('handheld-guide-now-strip')))
            .height;
        await tester.tap(find.byKey(Key(key)));
        await check();
        expect(tester.getSize(native), size);
        expect(
          tester.getSize(find.byKey(const Key('handheld-player-strip'))).height,
          stripHeight,
        );
        tester.view.physicalSize = const Size(915, 412);
        await check();
        tester.view.physicalSize = const Size(412, 915);
        await check();
      }
      await tester.binding.handlePopRoute();
      await check();
      await tester.tap(live);
      await tester.pump();
      expect(player.loads, hasLength(2));
    },
  );

  for (final (fromGuide, action) in [
    (false, 'Retry'),
    (false, 'Play'),
    (true, 'Retry'),
    (true, 'Play'),
    (true, 'Tune A'),
  ]) {
    navigationTest(
      'unsaved failed B from ${fromGuide ? 'Guide' : 'Player'}: $action',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(412, 915);
        addTearDown(tester.view.reset);
        final controller = _TwoChannelController();
        addTearDown(controller.dispose);
        final player = _RejectSecondLoad(recoverable: action != 'Play');
        final app = UiFixture(
          profile: _handheld,
          controller: controller,
          player: player,
          guideClock: () => _now,
        );
        await tester.pumpWidget(app.build());
        await tester.pumpAndSettle();
        final channelA = find.byKey(const ValueKey('handheld-guide-channel-A'));
        await tester.tap(channelA);
        await tester.pumpAndSettle();
        final c = tester.widget<PlayerView>(find.byType(PlayerView)).controller;
        expect(c.watchingChannelId, 'A');
        final saves = controller.fixtureStore.savedStates.length;
        expect(await c.tune('B'), isFalse);
        await tester.pumpAndSettle();
        expect(controller.currentChannelId, 'A');
        expect(controller.fixtureStore.savedStates, hasLength(saves));
        expect(c.failedChannelId, 'B');
        expect(find.text('2 · Channel B'), findsOneWidget);
        expect(find.text('1 · Channel A'), findsNothing);

        final strip = find.byKey(const Key('handheld-guide-failure'));
        if (fromGuide) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: strip,
              matching: find.text(tieFactDots('2 · Channel B')),
            ),
            findsOneWidget,
          );
        }
        final direct = action == 'Tune A';
        await tester.tap(
          direct ? channelA : find.widgetWithText(FilledButton, action),
        );
        await tester.pumpAndSettle();
        expect(player.loads.map((uri) => uri.path), [
          '/item-A',
          '/item-B',
          direct ? '/item-A' : '/item-B',
        ]);
        expect(controller.currentChannelId, direct ? 'A' : 'B');
        expect(c.failedChannelId, isNull);
        if (direct) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(channelA, findsOneWidget);
        }
        expect(strip, findsNothing);
      },
    );
  }

  for (final (size, playing) in const [
    (Size(360, 800), false),
    (Size(412, 915), true),
    (Size(690, 840), false),
    (Size(800, 1280), false),
  ]) {
    navigationTest(
      'page titles share one line and pages run to the bottom bars at $size${playing ? ' while playing' : ''}',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size
          ..padding = const FakeViewPadding(top: 32, bottom: 24)
          ..viewPadding = const FakeViewPadding(top: 32, bottom: 24);
        addTearDown(tester.view.reset);
        await tester.runAsync(loadPinnedTestFonts);
        final fixture = playing
            ? _ready()
            : UiFixture(
                profile: _handheld,
                controller: _TwoChannelController(),
                guideClock: () => _now,
              );
        await tester.pumpWidget(fixture.build());
        await tester.pumpAndSettle();
        final canvas = size.width / .9;
        final column = canvas > 876 ? (canvas - 876) / 2 : 0.0;
        final tabs = find.byKey(const Key('handheld-tab-bar'));
        final mini = find.byType(HandheldMiniPlayer);
        double? line;
        void check(String page, {required bool root, Finder? body}) {
          final text = find.descendant(
            of: find.byKey(const ValueKey('handheld-page-bar-title')),
            matching: find.byType(RichText),
          );
          expect(text, findsOneWidget, reason: page);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final painter = TextPainter(
            text: paragraph.text,
            textDirection: paragraph.textDirection,
            textScaler: paragraph.textScaler,
          )..layout(maxWidth: paragraph.size.width);
          final at = paragraph.localToGlobal(
            Offset(0, painter.computeLineMetrics().first.baseline),
          );
          painter.dispose();
          expect(
            at.dx,
            closeTo((column + (root ? 64 : 60)) * .9, .1),
            reason: page,
          );
          expect(at.dy, closeTo(line ??= at.dy, .1), reason: page);
          if (body == null) return;
          final edge = tester
              .getTopLeft(mini.evaluate().isEmpty ? tabs : mini)
              .dy;
          expect(
            tester.getBottomLeft(body).dy,
            closeTo(edge, .1),
            reason: page,
          );
        }

        Finder scrolls(Type type) => find.descendant(
          of: find.byType(type),
          matching: find.byType(Scrollable),
        );
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        check('Guide', root: true);
        await tab(tester, 'channels');
        expect(mini, playing ? findsOneWidget : findsNothing);
        final directory = find.byKey(
          const PageStorageKey('channels-directory'),
        );
        check('Channels', root: true, body: directory);
        for (final (menu, title) in [
          ('Select channels', 'Selection'),
          ('Reorder channels', 'Reorder'),
        ]) {
          await tap(find.byTooltip('More channel actions'));
          await tap(find.text(menu).last);
          check(title, root: false);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        await tap(
          find.byKey(ValueKey('channel-row-${playing ? 'channel' : 'A'}')),
        );
        check(
          'Studio',
          root: false,
          body: find.byKey(const Key('studio-scroll')),
        );
        await tap(find.byKey(const Key('studio-schedule-row')));
        check(
          'Schedule',
          root: false,
          body: find.byKey(const Key('studio-schedule-page')),
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tab(tester, 'settings');
        check('Settings', root: true);
        await tap(find.text('Support'));
        check('Support', root: false, body: scrolls(SettingsView).first);
        await tap(find.text('Open Diagnostics'));
        check('Diagnostics', root: false, body: scrolls(DiagnosticsView).first);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('Open Licenses'));
        check('Licenses', root: false, body: scrolls(LicensesView).first);
        expect(tester.takeException(), isNull);
      },
    );
  }

  // 800x1280 exercises the approved tablet bar without attributing existing
  // phone Channels/UI-B overflows to the new navigation foundation.
  navigationTest(
    'portrait tablet tabs, mini player and surface transfer add no history or reload',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(800, 1280);
      addTearDown(tester.view.reset);
      final fixture = _ready();
      final elsewhere = FocusNode(debugLabel: 'Unrelated Back focus');
      addTearDown(elsewhere.dispose);
      await tester.pumpWidget(
        Focus(focusNode: elsewhere, child: fixture.build()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(HandheldTabBar), findsOneWidget);
      expect(find.byTooltip('Open Lineup menu'), findsNothing);
      expect(find.byType(HandheldMiniPlayer), findsNothing);
      expect(find.byType(NativeVideoSurface), findsOneWidget);
      final loads = fixture.player.loads.length;
      final selection = fixture.controller.currentChannelId;
      final rectStart = fixture.player.videoRects.length;

      await tab(tester, 'channels');
      expect(find.byType(ChannelsView), findsOneWidget);
      expect(find.byType(HandheldMiniPlayer), findsOneWidget);
      expect(find.byType(NativeVideoSurface), findsOneWidget);
      expect(find.byTooltip('Open Lineup menu'), findsNothing);
      final thumbnail = tester.getRect(
        find.descendant(
          of: find.byType(HandheldMiniPlayer),
          matching: find.byType(NativeVideoSurface),
        ),
      );
      expect(thumbnail.width / thumbnail.height, closeTo(16 / 9, .001));
      final cues = SubtitleCues([
        SubtitleCue(
          align: 2,
          lines: [
            [const SubtitleSegment(text: 'Live cue')],
          ],
        ),
      ]);
      fixture.player.emitSubtitleCues(cues);
      await tester.pumpAndSettle();
      final liveCaptions = find.descendant(
        of: find.byType(HandheldMiniPlayer),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is SubtitlePainter,
        ),
      );
      expect(liveCaptions, findsOneWidget);
      expect(fixture.player.videoRects.last.showSubtitles, isTrue);
      await tab(tester, 'settings');
      expect(find.byType(SettingsView), findsOneWidget);
      expect(find.byType(HandheldMiniPlayer), findsOneWidget);
      expect(find.byType(NativeVideoSurface), findsOneWidget);
      expect(liveCaptions, findsNothing);
      expect(fixture.player.videoRects.last.showSubtitles, isFalse);
      expect(fixture.player.subtitleCues.value, same(cues));
      expect(find.text('‹ Back to Channels'), findsNothing);
      await tester.tap(find.byKey(const Key('handheld-mini-playback')));
      await tester.pumpAndSettle();
      expect(fixture.player.pauseCalls, 1);
      await tester.tap(find.byKey(const Key('handheld-mini-open')));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerView), findsOneWidget);
      expect(fixture.player.videoRects.last.showSubtitles, isTrue);
      expect(find.byType(HandheldTabBar), findsNothing);
      expect(find.byType(HandheldMiniPlayer), findsNothing);
      expect(find.byType(NativeVideoSurface), findsOneWidget);
      elsewhere.requestFocus();
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(HandheldTabBar), findsOneWidget);
      expect(find.byType(HandheldMiniPlayer), findsNothing);
      await tab(tester, 'channels');
      await tab(tester, 'settings');
      elsewhere.requestFocus();
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsView), findsNothing);
      expect(find.byType(ChannelsView), findsNothing);
      expect(backgrounded, 0);
      expect(fixture.controller.currentChannelId, selection);
      expect(fixture.player.loads.length, loads);
      expect(fixture.player.stops, 0);
      final transfers = fixture.player.videoRects.skip(rectStart).toList();
      expect(transfers, isNotEmpty);
      expect(
        transfers.every((rect) => rect.width > 0 && rect.height > 0),
        isTrue,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(backgrounded, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  navigationTest(
    'portrait tabs and mini player hide while the keyboard is open',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(800, 1280);
      addTearDown(tester.view.reset);
      final fixture = _ready();
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await tab(tester, 'channels');
      expect(find.byType(HandheldTabBar), findsOneWidget);
      expect(find.byType(HandheldMiniPlayer), findsOneWidget);

      // TestFlutterView.viewInsets is expressed in physical pixels; at this
      // 1x test scale, this is the required 300 dp keyboard inset.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(find.byType(HandheldTabBar), findsNothing);
      expect(find.byType(HandheldMiniPlayer), findsNothing);

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(find.byType(HandheldTabBar), findsOneWidget);
      expect(find.byType(HandheldMiniPlayer), findsOneWidget);
    },
  );

  for (final (size, keyboard) in const [
    (Size(915, 412), 240.0),
    (Size(960, 600), 300.0),
    (Size(1280, 800), 350.0),
    (Size(412, 915), 300.0),
  ]) {
    navigationTest('the Guide in the shell loses the keyboard once at $size', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final fixture = _ready();
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      if (find.byType(HandheldTabBar).evaluate().isNotEmpty) {
        await tab(tester, 'guide');
      }
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      final list = tester.getRect(find.byKey(const Key('guide-schedule-list')));
      expect(list.height, greaterThanOrEqualTo(47.9));
      expect(list.bottom, closeTo(size.height - keyboard, 1));
    });
  }

  navigationTest(
    'resize keeps the Settings element and selection while transferring its output',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(800, 1280);
      addTearDown(tester.view.reset);
      final fixture = _ready();
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await tab(tester, 'settings');
      final state = tester.state(find.byType(SettingsView));
      final loads = fixture.player.loads.length;
      final rectStart = fixture.player.videoRects.length;
      for (final size in [
        const Size(1280, 800),
        const Size(960, 600),
        const Size(800, 1280),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(SettingsView)), same(state));
        expect(find.byType(NativeVideoSurface), findsOneWidget);
        final aperture = tester.getRect(find.byType(NativeVideoSurface));
        final published = fixture.player.videoRects.last;
        expect(published.left, closeTo(aperture.left, .001));
        expect(published.top, closeTo(aperture.top, .001));
        expect(published.width, closeTo(aperture.width, .001));
        expect(published.height, closeTo(aperture.height, .001));
        expect(
          find.byType(HandheldTabBar),
          size.height > size.width ? findsOneWidget : findsNothing,
        );
        expect(fixture.player.loads.length, loads);
        expect(fixture.player.stops, 0);
      }
      final transfers = fixture.player.videoRects.skip(rectStart).toList();
      expect(transfers, isNotEmpty);
      expect(
        transfers.every((rect) => rect.width > 0 && rect.height > 0),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  navigationTest(
    'mini progress follows only watched playback without rebuilding the row',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      var now = _now;
      final lineup = _TwoChannelController();
      final native = FixturePlayer();
      final guide = GuideController(lineup: lineup, clock: () => now);
      final player = PlayerCoordinator(
        player: native,
        lineup: lineup,
        guide: guide,
        clock: () => now,
      );
      addTearDown(() async {
        player.dispose();
        guide.dispose();
        await native.dispose();
        lineup.dispose();
      });
      await tester.pumpWidget(
        DeviceProfileScope(
          profile: _handheld,
          child: MaterialApp(
            builder: LineupCanvas.builder,
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: HandheldMiniPlayer(
                  controller: player,
                  onOpenPlayer: () {},
                ),
              ),
            ),
          ),
        ),
      );
      final line = find.byKey(const Key('handheld-mini-progress'));
      Future<void> report(
        PlayerState state,
        int seconds, {
        int duration = 100,
      }) async {
        native.emit(
          PlayerStatus(state: state, message: state.name),
          position: Duration(seconds: seconds),
          duration: Duration(seconds: duration),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      await report(PlayerState.playing, 25);
      expect(line, findsNothing);
      await player.tune('A');
      await report(PlayerState.loading, 25);
      expect(line, findsNothing);
      await report(PlayerState.playing, 0, duration: 0);
      expect(line, findsNothing);
      await report(PlayerState.playing, 25);
      await tester.pumpAndSettle();
      final row = tester.getRect(find.byKey(const Key('handheld-mini-player')));
      final video = tester.getRect(find.byType(NativeVideoSurface));
      void check(double fraction) {
        final rect = tester.getRect(line);
        expect(rect.left, closeTo(video.right, .01));
        expect(rect.top, closeTo(row.top, .01));
        expect(rect.height, closeTo(1.8, .01));
        expect(rect.width, closeTo((row.right - video.right) * fraction, .01));
      }

      check(.25);
      var builds = 0;
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget.key == const Key('handheld-mini-open')) builds++;
        previous?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);
      await report(PlayerState.playing, 50);
      check(.5);
      await report(PlayerState.playing, 99);
      check(.99);
      expect(builds, 0);
      await report(PlayerState.paused, 99);
      expect(builds, isPositive);
      final watched = player.watchingProgram!.id;
      now = now.add(const Duration(hours: 25));
      await tester.pump(const Duration(minutes: 1));
      // The schedule has moved on and the row has to look at it again.
      builds = 0;
      expect(guide.currentProgram('A')!.id, isNot(watched));
      lineup.fixtureActor.publishSettings(
        const LineupSettings(reduceMotion: true, preferClearLogos: false),
      );
      await tester.pump();
      expect(builds, isPositive);
      expect(player.watchingProgram!.id, watched);
      check(.99);

      // From playing straight to stopped, with the last position still known.
      await report(PlayerState.playing, 40);
      check(.4);
      await player.stop();
      await tester.pump();
      expect(player.duration, greaterThan(Duration.zero));
      expect(line, findsNothing);

      // A new channel shows nothing until its own timing arrives.
      await player.tune('A');
      await report(PlayerState.playing, 80);
      check(.8);
      await player.tune('B');
      await tester.pump();
      expect(line, findsNothing);
      await report(PlayerState.loading, 0, duration: 0);
      expect(line, findsNothing);
      await report(PlayerState.playing, 0, duration: 0);
      expect(line, findsNothing);
      await report(PlayerState.playing, 10);
      check(.1);
      await report(PlayerState.error, 99);
      expect(line, findsNothing);
    },
  );

  for (final scale in [1.0, 1.3, 2.0]) {
    navigationTest(
      'phone mini player keeps one 16:9 output and accessible separate actions at text $scale',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(360, 800);
        addTearDown(tester.view.reset);
        final fixture = _ready();
        final guide = GuideController(
          lineup: fixture.controller,
          clock: () => _now,
        );
        final player = PlayerCoordinator(
          player: fixture.player,
          lineup: fixture.controller,
          guide: guide,
          clock: () => _now,
        );
        var opened = 0;
        await tester.pumpWidget(
          DeviceProfileScope(
            profile: _handheld,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: LineupCanvas(child: child!),
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: HandheldMiniPlayer(
                    controller: player,
                    onOpenPlayer: () => opened++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final mini = tester.getRect(
          find.byKey(const Key('handheld-mini-player')),
        );
        expect(mini.height, closeTo(76 * scale.clamp(1, 1.3) * .9, .001));
        final output = tester.getRect(find.byType(NativeVideoSurface));
        expect(output.width / output.height, closeTo(16 / 9, .001));
        final open = find.byKey(const Key('handheld-mini-open'));
        final pause = find.byKey(const Key('handheld-mini-playback'));
        for (final target in [
          open,
          find
              .ancestor(of: pause, matching: find.byType(LineupTouchTarget))
              .first,
        ]) {
          final rect = tester.getRect(target);
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
        }
        await tester.tap(pause);
        await tester.pumpAndSettle();
        expect(fixture.player.pauseCalls, 1);
        expect(opened, 0);
        await tester.tap(open);
        expect(opened, 1);
        expect(find.byType(NativeVideoSurface), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        player.dispose();
        guide.dispose();
        await fixture.player.dispose();
        fixture.controller.dispose();
      },
    );
  }

  for (final size in [const Size(360, 800), const Size(800, 1280)]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      navigationTest(
        'tabs grow locally with safe bottom and 48dp targets at $size text $scale',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.reset);
          ShellDestination? selected;
          await tester.pumpWidget(
            DeviceProfileScope(
              profile: _handheld,
              child: MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    padding: const EdgeInsets.only(bottom: 24),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: LineupCanvas(child: child!),
                ),
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: HandheldTabBar(
                      destination: ShellDestination.guide,
                      onSelect: (value) => selected = value,
                    ),
                  ),
                ),
              ),
            ),
          );
          final bar = tester.getRect(find.byKey(const Key('handheld-tab-bar')));
          expect(bar.height, closeTo(78 * scale.clamp(1, 1.3) * .9, .001));
          expect(bar.bottom, closeTo(size.height - 24, .001));
          for (final name in ['guide', 'channels', 'settings']) {
            final target = find.byKey(ValueKey('handheld-tab-$name'));
            final rect = tester.getRect(target);
            expect(rect.width, greaterThanOrEqualTo(48));
            expect(rect.height, greaterThanOrEqualTo(48));
            await tester.tap(target);
          }
          expect(selected, ShellDestination.settings);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

UiFixture _ready() => UiFixture(
  profile: _handheld,
  player: FixturePlayer.preloaded()
    ..emit(const PlayerStatus(state: PlayerState.playing, message: 'Ready')),
  guideClock: () => _now,
  scenario: LineupScenario(
    stage: SetupStage.ready,
    settings: const LineupSettings(reduceMotion: true),
    currentChannelId: 'channel',
    channels: [
      Channel(
        id: 'channel',
        number: 7,
        name: 'Channel',
        source: const ManualSource([
          ChannelItem(
            id: 'program',
            title: 'Program',
            duration: Duration(hours: 24),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: _now.subtract(const Duration(hours: 1)),
        shuffleSeed: 1,
      ),
    ],
  ),
);

class _TwoChannelController extends FixtureController {
  _TwoChannelController()
    : super(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          settings: const LineupSettings(reduceMotion: true),
          currentChannelId: 'A',
          channels: [
            for (final (number, id) in [(1, 'A'), (2, 'B')])
              Channel(
                id: id,
                number: number,
                name: 'Channel $id',
                source: ManualSource([
                  ChannelItem(
                    id: 'item-$id',
                    title: 'Program $id',
                    duration: const Duration(hours: 24),
                  ),
                ]),
                playbackMode: PlaybackMode.sequential,
                anchor: _now,
                shuffleSeed: number,
              ),
          ],
        ),
      );

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async => buildSchedule(
    (channel.source as ManualSource).items,
    mode: channel.playbackMode,
    seed: channel.shuffleSeed,
  );

  @override
  LineupPlaybackRequest playbackFor(String itemId) =>
      LineupPlaybackRequest.parts([
        LineupPlaybackPart(uri: Uri.parse('test://media/$itemId')),
      ]);
}

class _RejectSecondLoad extends FixturePlayer {
  _RejectSecondLoad({required this.recoverable});
  final bool recoverable;

  @override
  Future<void> load(
    Uri media, {
    String? plexToken,
    int? generation,
    bool startPaused = false,
    Duration? startPosition,
    LoadKind kind = LoadKind.direct,
    NativeSessionPlaylist? sessionPlaylist,
  }) async {
    await super.load(
      media,
      plexToken: plexToken,
      generation: generation,
      startPaused: startPaused,
      startPosition: startPosition,
      kind: kind,
      sessionPlaylist: sessionPlaylist,
    );
    if (loads.length == 2) {
      emit(
        PlayerStatus(
          state: PlayerState.error,
          message: 'Unavailable',
          failureCode: 'network_error',
          recoverable: recoverable,
        ),
      );
    } else {
      emit(const PlayerStatus(state: PlayerState.playing, message: 'Playing'));
    }
  }
}
