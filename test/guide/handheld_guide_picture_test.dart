import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/guide/video_icon.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/native_video_surface.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/handheld_text.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/icon_shadow.dart';
import '../support/material_tooltip.dart';
import '../support/ui_fixture.dart';

void main() {
  setUpAll(loadPinnedTestFonts);

  final picture = find.byKey(const Key('guide-picture-in-picture'));
  final strip = find.byKey(const Key('handheld-guide-now-strip'));
  final surface = find.byKey(const Key('video-surface'));
  const shrink = 'Shrink picture';
  const enlarge = 'Enlarge picture';

  testWidgets('The full strip keeps two single lines with complete speech', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(412, 915) * 2;
    addTearDown(tester.view.reset);
    const series = 'A long running detective story about the north shore';
    const name = 'Drama and mystery from around the world';
    final channel = Channel(
      id: 'drama',
      name: name,
      number: 2,
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime.utc(2026, 1, 15),
      shuffleSeed: 1,
      source: const ManualSource([
        ChannelItem(
          id: 'episode',
          title: 'The journey',
          showTitle: series,
          duration: Duration(hours: 1),
        ),
      ]),
    );
    final shell = _Shell(tester, onOpen: () {});
    await shell.showGuide(channel: channel);
    expect(materialTooltip(shrink), findsOneWidget);
    final lines = tester.widgetList<HandheldWordText>(
      find.descendant(of: strip, matching: find.byType(HandheldWordText)),
    );
    expect(lines.map((line) => line.maxLines), [1, 1]);
    expect(lines.map((line) => line.style!.fontSize), [15, 26]);
    expect(
      find.bySemanticsLabel(
        '2 · $name, $series, The journey. Open full player.',
      ),
      findsOneWidget,
    );
    await shell.leaveGuide();
  });

  testWidgets(
    'shell reports changed bounds without clearing or reloading video',
    (tester) async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(720, 1600);
      addTearDown(tester.view.reset);
      final player = FixturePlayer.preloaded()
        ..emit(
          const PlayerStatus(state: PlayerState.ready, message: 'Synthetic'),
        );
      final fixture = UiFixture(
        player: player,
        profile: const DeviceProfile(
          host: TargetPlatform.android,
          formFactor: FormFactor.handheld,
        ),
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [syntheticGuideChannel()],
        ),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      final native = find.byType(NativeVideoSurface);
      final original = tester.renderObject(native);
      final loads = player.loads.length;
      for (final button in [shrink, enlarge]) {
        player.videoRects.clear();
        await tester.tap(materialTooltip(button));
        await tester.pump();
        expect(player.loads, hasLength(loads));
        expect(tester.renderObject(native), same(original));
        final rect = player.videoRects.single;
        expect(rect.width, greaterThan(0));
        expect(rect.height, greaterThan(0));
        expect(
          Rect.fromLTWH(rect.left, rect.top, rect.width, rect.height),
          Rect.fromPoints(
            tester.getTopLeft(picture),
            tester.getBottomRight(picture),
          ),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'A large thumbnail makes room only when the labels would truncate',
    (tester) async {
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final shell = _Shell(tester, onOpen: () {});
      const title = "That '70s Rota";
      final channel = Channel(
        id: 'drama',
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026, 1, 15),
        shuffleSeed: 1,
        number: 2,
        name: 'Drama',
        source: const ManualSource([
          ChannelItem(id: 'show', title: title, duration: Duration(hours: 1)),
        ]),
      );
      tester.view.physicalSize = const Size(360, 800) * 2;
      await shell.showGuide(channel: channel, tabBarHeight: 78);
      final original = tester.renderObject(surface);
      await tester.tap(materialTooltip(shrink));
      await tester.pump();
      final progress = find.byKey(const Key('guide-program-progress'));
      final button = materialTooltip(enlarge);
      expectHandheldTarget(tester, button, touch: true);
      expect(
        tester.getTopRight(progress).dx,
        lessThanOrEqualTo(tester.getTopLeft(button).dx + .01),
      );
      expect(
        tester.getBottomLeft(progress).dy,
        lessThanOrEqualTo(tester.getBottomLeft(strip).dy + .01),
      );
      for (final label in ['2 · Drama', title]) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: strip,
            matching: find.text(label, findRichText: true),
          ),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: label);
      }
      final thumb = tester.getRect(picture);
      expect(thumb.width, closeTo(120, .001));
      expect(thumb.size.aspectRatio, closeTo(16 / 9, .001));
      expect(thumb.center.dy, closeTo(tester.getCenter(strip).dy, .001));
      expect(thumb.height, lessThan(tester.getRect(strip).height));

      tester.view.physicalSize = const Size(690, 840) * 2;
      await tester.pumpAndSettle();
      expect(tester.renderObject(surface), same(original));
      expect(button, findsNothing);
      expect(materialTooltip(shrink), findsNothing);
      expect(tester.getSize(picture).height, tester.getSize(strip).height);
      expect(
        tester.getTopRight(picture).dx,
        closeTo(tester.getTopLeft(strip).dx, .001),
      );
      await shell.leaveGuide();
    },
  );

  testWidgets(
    'Native video follows the large thumbnail through Player rotation and back',
    (tester) async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(360, 800) * 2;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final player = FixturePlayer.preloaded()
        ..emit(
          const PlayerStatus(state: PlayerState.playing, message: 'Ready'),
        );
      final channel = syntheticGuideChannel();
      final fixture = UiFixture(
        player: player,
        profile: const DeviceProfile(
          host: TargetPlatform.android,
          formFactor: FormFactor.handheld,
        ),
        scenario: LineupScenario(
          stage: SetupStage.ready,
          currentChannelId: channel.id,
          channels: [channel],
          settings: const LineupSettings(reduceMotion: true),
        ),
      );
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      final native = find.byType(NativeVideoSurface);
      final loads = player.loads.length;
      player.videoRects.clear();
      Future<Rect> checkBounds() async {
        await tester.pumpAndSettle();
        expect(native, findsOneWidget);
        expect(player.videoRects, isNotEmpty);
        final rect = player.videoRects.last;
        final displayed = Rect.fromPoints(
          tester.getTopLeft(native),
          tester.getBottomRight(native),
        );
        expect(
          Rect.fromLTWH(rect.left, rect.top, rect.width, rect.height),
          displayed,
        );
        expect(
          player.videoRects.every((rect) => rect.width > 0 && rect.height > 0),
          isTrue,
        );
        expect(player.loads, hasLength(loads));
        return displayed;
      }

      await tester.tap(materialTooltip(shrink));
      final shrunk = await checkBounds();
      await tester.tap(picture);
      expect((await checkBounds()).width, greaterThan(shrunk.width));
      expect(find.byType(PlayerView), findsOneWidget);
      tester.view.physicalSize = const Size(915, 412) * 2;
      expect((await checkBounds()).width, greaterThan(360));
      tester.view.physicalSize = const Size(360, 800) * 2;
      await checkBounds();
      await tester.binding.handlePopRoute();
      expect(await checkBounds(), shrunk);
      expect(materialTooltip(enlarge), findsOneWidget);
      expect(shrunk.width, closeTo(120, .001));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final theme in LineupThemeName.values) {
    testWidgets('Shrink picture stays visible over a bright scene, $theme', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(412, 915) * 2;
      addTearDown(tester.view.reset);
      var opens = 0;
      final shell = _Shell(tester, onOpen: () => opens++);
      await shell.showGuide(theme: theme);
      final button = materialTooltip(shrink);
      final icon = videoIconOf(tester, button);
      expect(icon.icon.overVideo, isTrue);
      for (final header in ['Channel filter', 'Search channels']) {
        expect(
          videoIconOf(tester, materialTooltip(header)).icon.overVideo,
          isFalse,
        );
      }
      final center = tester.getCenter(button);
      final bounds = tester.getRect(picture);
      final room = [
        center.dy - bounds.top,
        bounds.right - center.dx,
      ].reduce(math.min);

      // Beside the button the picture still gets the tap.
      await tester.tapAt(center + const Offset(0, 27));
      await tester.pump();
      expect(opens, 1);
      final focus = Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(VideoIcon)),
        ),
      )..requestFocus();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        videoIconOf(tester, materialTooltip(enlarge)).icon.overVideo,
        isFalse,
      );
      expect(focus.hasPrimaryFocus, isTrue);
      await shell.leaveGuide();

      final drawn = await measureOverWhite(tester, icon);
      expect(drawn.contrast, greaterThanOrEqualTo(3));
      // The shadow ends inside the picture. The canvas is drawn at .9.
      expect(drawn.reach, greaterThan(2));
      expect((icon.icon.size / 2 + drawn.reach) * .9, lessThan(room));
    });
  }

  for (final banner in [true, false]) {
    testWidgets(
      'measured picture controls and strip in one frame, banner=$banner',
      (tester) async {
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        void resize(Size size) => tester.view.physicalSize = size * 2;
        const phone = Size(360, 800);
        const short = Size(800, 360);
        resize(phone);
        var opens = 0;
        final shell = _Shell(tester, onOpen: () => opens++);
        await shell.showGuide(banner: banner);
        final original = tester.renderObject(surface);

        void check(String? visible) {
          expect(tester.renderObject(surface), same(original));
          expect(
            strip,
            banner || visible != shrink ? findsOneWidget : findsNothing,
          );
          for (final name in [shrink, enlarge]) {
            final action = materialTooltip(name);
            if (name == visible) {
              expectHandheldTarget(tester, action, touch: true);
              expect(tester.getSize(action), const Size.square(56));
              final node = find.semantics
                  .byPredicate((node) => node.label == name)
                  .evaluate()
                  .single;
              expect(
                node.getSemanticsData().hasAction(SemanticsAction.tap),
                isTrue,
              );
            } else {
              expect(action, findsNothing);
              expect(find.bySemanticsLabel(name), findsNothing);
            }
          }
        }

        check(shrink);
        expect(tester.getSize(picture).width, closeTo(400, .01));
        if (banner) {
          await tester.tap(strip);
          expect(opens, 1);
        }
        await tester.tap(materialTooltip(shrink));
        await tester.pump();
        check(enlarge);
        final button = materialTooltip(enlarge);
        expect(tester.getTopRight(strip).dx, tester.getTopRight(button).dx);
        final progress = find.byKey(const Key('guide-program-progress'));
        expect(
          tester.getTopRight(progress).dx,
          lessThanOrEqualTo(tester.getTopLeft(button).dx + .01),
        );
        expect(
          tester.getBottomLeft(progress).dy,
          lessThanOrEqualTo(tester.getBottomLeft(strip).dy + .01),
        );
        expect(tester.getSize(picture).width, lessThan(400));
        expect(tester.getSize(picture).aspectRatio, closeTo(16 / 9, .001));
        await tester.tap(picture);
        await tester.tap(strip);
        expect(opens, banner ? 3 : 2);

        resize(short);
        await tester.pump();
        check(null);
        resize(phone);
        await tester.pump();
        check(enlarge);
        await tester.tap(materialTooltip(enlarge));
        await tester.pump();
        check(shrink);
        expect(opens, banner ? 3 : 2);
        resize(short);
        await tester.pump();
        check(null);

        // Exactly enough room for the full picture and two rows without
        // the strip. With the strip enabled this same window must force compact.
        resize(const Size(800, 780));
        await tester.pump();
        check(banner ? null : shrink);
        expect(
          tester.getSize(picture).width * .9,
          banner ? lessThan(800) : closeTo(800, .01),
        );
        await shell.leaveGuide();
      },
    );
  }

  testWidgets(
    'picture choice lasts through a Guide exit and lineup replacement only within its session',
    (tester) async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(824, 1830);
      addTearDown(tester.view.reset);
      final shell = _Shell(tester, onOpen: () {});
      await shell.showGuide();
      await tester.tap(materialTooltip(shrink));
      await tester.pumpAndSettle();
      await shell.leaveGuide();
      await shell.showGuide(banner: false);
      expect(materialTooltip(enlarge), findsOneWidget);
      await shell.leaveGuide();
      await tester.pumpWidget(const SizedBox.shrink());
      await shell.showGuide();
      expect(materialTooltip(shrink), findsOneWidget);
      await shell.leaveGuide();
    },
  );
}

class _Shell {
  _Shell(this.tester, {required this.onOpen});

  final WidgetTester tester;
  final VoidCallback onOpen;
  late FixtureController lineup;
  late GuideController guide;

  Future<void> showGuide({
    LineupThemeName theme = LineupThemeName.emberSteel,
    bool banner = true,
    Channel? channel,
    double tabBarHeight = 0,
  }) async {
    channel ??= syntheticGuideChannel();
    lineup = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [channel],
        settings: LineupSettings(nowWatchingBanner: banner, reduceMotion: true),
      ),
    );
    guide = GuideController(
      lineup: lineup,
      clock: () => DateTime(2026, 1, 15, 9),
      loadSchedule: (channel) async =>
          buildChannelSchedule(channel, (channel.source as ManualSource).items),
    );
    await _mount(
      Padding(
        padding: EdgeInsets.only(bottom: tabBarHeight),
        child: GuideView(
          controller: guide,
          watchingChannelId: channel.id,
          watchingProgram: await guide.ensureCurrentProgram(channel.id),
          pictureInPicture: const ColoredBox(
            key: Key('video-surface'),
            color: Colors.blue,
          ),
          onOpenPlayer: onOpen,
          onClose: (_, _) {},
          onTune: (_) async {},
        ),
      ),
      theme,
    );
  }

  Future<void> leaveGuide() async {
    await _mount(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  }

  Future<void> _mount(
    Widget home, [
    LineupThemeName theme = LineupThemeName.emberSteel,
  ]) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(theme),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const AndroidFontScale(2)),
          child: DeviceProfileScope(
            profile: const DeviceProfile(
              host: TargetPlatform.android,
              formFactor: FormFactor.handheld,
            ),
            child: LineupCanvas(child: child!),
          ),
        ),
        home: home,
      ),
    );
    await tester.pumpAndSettle();
  }
}
