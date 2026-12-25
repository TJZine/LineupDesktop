import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/guide/guide_view.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/handheld_text.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/text_measure.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/ui_fixture.dart';

const _width = 360 / .9 - 108;
const _column = _width * .62;
const _perMinute = _width * .55 / 30;
final _start = DateTime(2026, 1, 15, 9);
const _title = 'Into the Night';
const _shows = [
  ChannelItem(
    id: 'feature',
    title: _title,
    duration: Duration(minutes: 178),
    showThumb: '/library/metadata/synthetic/thumb',
  ),
  ChannelItem(id: 'next', title: 'Night shift', duration: Duration(hours: 1)),
];

Future<void> _mount(
  WidgetTester t, {
  DateTime Function()? clock,
  bool watched = true,
  double scale = 1,
  double? wordSpacing,
}) async {
  t.view
    ..devicePixelRatio = 3
    ..physicalSize = const Size(360, 800) * 3;
  addTearDown(t.view.reset);
  final channel = Channel(
    id: 'one',
    number: 1,
    name: 'Night',
    source: const ManualSource(_shows),
    playbackMode: PlaybackMode.sequential,
    anchor: _start,
    shuffleSeed: 0,
  );
  final lineup = FixtureController(
    scenario: LineupScenario(stage: SetupStage.ready, channels: [channel]),
  );
  final guide = GuideController(
    lineup: lineup,
    clock: clock ?? () => _start.add(const Duration(hours: 1)),
    loadSchedule: (c) async => buildChannelSchedule(c, _shows),
  );
  final current = await guide.ensureCurrentProgram('one');
  await t.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(LineupThemeName.emberSteel),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: AndroidFontScale(scale))
            .applyTextStyleOverrides(
              lineHeightScaleFactorOverride: null,
              letterSpacingOverride: null,
              wordSpacingOverride: wordSpacing,
              paragraphSpacingOverride: null,
            ),
        child: DeviceProfileScope(
          profile: const DeviceProfile(
            host: TargetPlatform.android,
            formFactor: FormFactor.handheld,
          ),
          child: LineupCanvas(child: child!),
        ),
      ),
      home: GuideView(
        controller: guide,
        watchingChannelId: watched ? 'one' : null,
        watchingProgram: watched ? current : null,
        onClose: (_, _) {},
        onTune: (_) async {},
      ),
    ),
  );
  await t.pumpAndSettle();
  addTearDown(guide.dispose);
  addTearDown(lineup.dispose);
}

Finder _card(String title) =>
    find.bySemanticsLabel(RegExp('^$title, channel 1\\.'));
Finder _inside(Finder card, Type type) =>
    find.descendant(of: card, matching: find.byType(type));
Future<void> _jump(WidgetTester t, double x) async {
  t
      .state<ScrollableState>(find.byKey(const Key('handheld-guide-scroll')))
      .position
      .jumpTo(x);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadPinnedTestFonts);
  testWidgets(
    'A one-pixel swipe keeps title lines and poster, then only the track recedes',
    (t) async {
      await _mount(t);
      final card = _card(_title);
      final track = _inside(card, LinearProgressIndicator);
      final poster = _inside(card, AspectRatio);
      final title = _inside(card, HandheldWordText);
      final posterSize = t.getSize(poster);
      final titleSize = t.getSize(title);
      final left = t.getTopLeft(poster).dx;
      for (final pixels in [
        0.0,
        1.0,
        12 * _perMinute,
        _column,
        40 * _perMinute,
      ]) {
        await _jump(t, pixels);
        expect(t.getSize(title).height, closeTo(titleSize.height, .01));
        expect(t.getSize(title).width, closeTo(titleSize.width, 3.01));
        expect(t.getSize(poster), posterSize);
        expect(
          t.getTopLeft(poster).dx,
          closeTo(left - pixels.clamp(0, 3) * .9, .01),
        );
        if (pixels < _column) {
          expect(
            t.widget<LinearProgressIndicator>(track).value,
            closeTo(60 / 178, .001),
          );
          expect(
            t.getSize(track).width,
            closeTo(_column - pixels.clamp(3, double.infinity), .01),
          );
          expect(t.getSize(track).height, 3);
        } else {
          expect(track, findsNothing);
        }
      }
    },
  );
  testWidgets(
    'A paused picture does not mark its airing before or after its slot',
    (t) async {
      var now = _start.add(const Duration(hours: 1));
      await _mount(t, clock: () => now);
      final card = _card(_title);
      expect(t.getSemantics(card).label, contains('Watching, 1h 58m left'));
      final dot = find.textContaining('●');
      expect(dot, findsOneWidget);
      now = _start.subtract(const Duration(minutes: 1));
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(t.getSemantics(card).label, contains('Starts 9:00 AM. Details.'));
      expect(dot, findsNothing);
      now = _start.add(const Duration(minutes: 178));
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(card, findsNothing);
      expect(
        t.getSemantics(_card('Night shift')).label,
        contains('On now, 1h left'),
      );
      expect(dot, findsNothing);
    },
  );
  for (final watched in [true, false]) {
    testWidgets(
      'Painted current card widths keep the duration legible, watched=$watched',
      (t) async {
        await _mount(t, watched: watched);
        final card = _card(_title);
        for (final width in [43, 44, 59, 60, 83, 84, 149, 150]) {
          await _jump(t, _column + 118 * _perMinute - width - 3);
          expect(t.getSize(card).width, closeTo(width + 3, .01));
          expect(
            t.getSemantics(card).label,
            contains(watched ? 'Watching, 1h 58m left' : 'On now, 1h 58m left'),
          );
          expect(
            _inside(card, AspectRatio),
            width >= 150 ? findsOneWidget : findsNothing,
          );
          _checkTime(t, card, width, watched: watched);
        }
      },
    );
  }
  testWidgets(
    'A later card abbreviates when the period cannot fit at the text floor',
    (t) async {
      await _mount(t, scale: 2, wordSpacing: 20);
      final card = _card('Night shift');
      await _jump(t, _column + 118 * _perMinute - (_width - 84 - 3));
      expect(
        find.descendant(of: card, matching: find.text('11:58')),
        findsOneWidget,
      );
      expect(t.getSemantics(card).label, contains('Starts 11:58 AM.'));
    },
  );
  testWidgets(
    'Painted later card widths keep the marker time legible at large text',
    (t) async {
      await _mount(t, scale: 2);
      final card = _card('Night shift');
      for (final width in [43, 44, 59, 60, 83, 84, 149, 150]) {
        await _jump(t, _column + 118 * _perMinute - (_width - width - 3));
        expect(t.getSize(card).width, closeTo(width + 3, .01));
        expect(t.getSemantics(card).label, contains('Starts 11:58 AM.'));
        _checkTime(t, card, width, later: true);
      }
    },
  );
}

void _checkTime(
  WidgetTester t,
  Finder card,
  int width, {
  bool watched = false,
  bool later = false,
}) {
  final title = _inside(card, HandheldWordText);
  final timing = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (w) =>
          w is RichText && RegExp(r'58m|11:58').hasMatch(w.text.toPlainText()),
    ),
  );
  if (width < 44) {
    expect(_inside(card, RichText), findsNothing);
    return;
  }
  final text = t.renderObject<RenderParagraph>(timing);
  final content = text.text.toPlainText().replaceAll('\n', ' ');
  final painted =
      text.getTransformTo(t.renderObject(card)).entry(1, 1) *
      text.textScaler.scale(text.text.style!.fontSize!);
  expect(painted, greaterThanOrEqualTo(11.999), reason: '$width cu, $content');
  expect(text.didExceedMaxLines, isFalse);
  if (later) {
    expect(title, width >= 84 ? findsOneWidget : findsNothing);
    expect(content, width < 84 ? '11:58' : '11:58 AM');
  } else {
    expect(content, contains('1h 58m'));
    final dotted = '● ${text.text.toPlainText().replaceFirst('● ', '')}';
    final dotFits =
        TextMeasure.size(
          text: dotted,
          style: text.text.style!.copyWith(fontSize: 12),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
        ).width <=
        t.getSize(_inside(card, Column)).width;
    expect(
      content.contains('●'),
      watched && dotFits,
      reason: '$width cu, $content',
    );
    if (width >= 149) expect(content, contains('left'));
    if (width == 44) {
      expect(title, findsNothing);
      expect(content, isNot(contains('left')));
      expect(text.text.toPlainText(), contains('1h\n58m'));
    } else {
      expect(title, findsOneWidget);
    }
  }
}
