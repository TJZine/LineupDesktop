import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/native_video_surface.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/material_tooltip.dart';
import '../support/ui_fixture.dart';

void main() {
  setUpAll(loadPinnedTestFonts);

  final picture = find.byKey(const Key('guide-picture-in-picture'));
  final strip = find.byKey(const Key('handheld-guide-now-strip'));
  final surface = find.byKey(const Key('video-surface'));
  const shrink = 'Shrink picture';
  const enlarge = 'Enlarge picture';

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

  Future<void> showGuide({bool banner = true}) async {
    final channel = syntheticGuideChannel();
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
      GuideView(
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
    );
  }

  Future<void> leaveGuide() async {
    await _mount(const SizedBox.shrink());
    guide.dispose();
    lineup.dispose();
  }

  Future<void> _mount(Widget home) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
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
