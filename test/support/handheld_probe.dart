import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:lineup_desktop/ui/text_measure.dart';

/// Reveals a control before auditing its transformed reach and center hit.
Future<void> expectHandheldReachable(
  WidgetTester tester,
  Finder control, {
  bool touch = false,
}) async {
  expect(control, findsOneWidget);
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  expectHandheldTarget(tester, control, touch: touch);
}

/// Audits the current painted target without moving its scrollable.
void expectHandheldTarget(
  WidgetTester tester,
  Finder control, {
  bool touch = false,
}) {
  expect(control, findsOneWidget);
  final box = tester.renderObject<RenderBox>(control);
  final bounds = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
  if (touch) {
    expect(bounds.width, greaterThanOrEqualTo(48 - .01), reason: '$control');
    expect(bounds.height, greaterThanOrEqualTo(48 - .01), reason: '$control');
  }
  final dpr = tester.view.devicePixelRatio;
  final window = tester.view.physicalSize / dpr;
  final keyboard = tester.view.viewInsets.bottom / dpr;
  expect(
    bounds.left,
    greaterThanOrEqualTo(-.5),
    reason: '$control bounds $bounds',
  );
  expect(
    bounds.top,
    greaterThanOrEqualTo(-.5),
    reason: '$control bounds $bounds',
  );
  expect(
    bounds.right,
    lessThanOrEqualTo(window.width + .5),
    reason: '$control bounds $bounds',
  );
  expect(
    bounds.bottom,
    lessThanOrEqualTo(window.height - keyboard + .5),
    reason: '$control bounds $bounds',
  );
  final hits = HitTestResult();
  tester.binding.hitTestInView(hits, bounds.center, tester.view.viewId);
  expect(
    tester.widget(control) is LineupTouchTarget
        ? control.hitTestable().evaluate().isNotEmpty
        : hits.path.any((hit) {
            for (
              var node = hit.target;
              node is RenderObject;
              node = node.parent!
            ) {
              if (identical(node, box)) return true;
              if (node.parent == null) break;
            }
            return false;
          }),
    isTrue,
    reason: '$control center is covered',
  );
}

/// Verifies that each word's rendered glyph boxes share a line.
void expectHandheldWords(Iterable<RenderParagraph> paragraphs) {
  for (final paragraph in paragraphs) {
    final content = paragraph.text.toPlainText();
    for (final word in RegExp(r'[^\s-]+').allMatches(content)) {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
      );
      expect(
        boxes.map((box) => box.bottom).toSet(),
        hasLength(1),
        reason: '${word.group(0)} in $content',
      );
    }
  }
}

/// Verifies that every "·" is drawn on the line of the fact before it.
/// Checks that each of [units], such as "Genres 12", stands on one line.
void expectOneLine(RenderParagraph paragraph, Iterable<String> units) {
  final content = paragraph.text
      .toPlainText()
      .replaceAll('\u2060', '\u200b')
      .replaceAll('\u00a0', ' ');
  for (final unit in units) {
    final start = content.indexOf(unit);
    expect(start, isNonNegative, reason: '"$unit" in "$content"');
    final lines = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + unit.length),
        )
        .map((box) => box.bottom.round())
        .toSet();
    expect(lines, hasLength(1), reason: '"$unit" in "$content"');
  }
}

void expectTiedDots(RenderParagraph paragraph) {
  final content = paragraph.text.toPlainText();
  double line(int index) => paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: index, extentOffset: index + 1),
      )
      .first
      .bottom;
  for (final dot in RegExp(r'\S(\s+)·').allMatches(content)) {
    expect(
      line(dot.end - 1),
      closeTo(line(dot.start), .01),
      reason: 'The dot at ${dot.end - 1} of "$content"',
    );
  }
}

/// Android nonlinear font curves used in the December audit.
class AndroidFontScale extends TextScaler {
  const AndroidFontScale(this.factor);
  final double factor;
  static const _from = [8.0, 10.0, 12.0, 14.0, 18.0, 20.0, 24.0, 30.0, 100.0];
  static List<double> _table(double f) => f == 2.0
      ? const [16.0, 20.0, 24.0, 26.0, 30.0, 34.0, 36.0, 38.0, 100.0]
      : f == 1.3
      ? const [10.4, 13.0, 15.6, 18.8, 21.6, 23.6, 26.4, 30.0, 100.0]
      : _from;

  @override
  double scale(double fontSize) {
    final to = _table(factor);
    if (fontSize <= _from.first) return fontSize * to.first / _from.first;
    if (fontSize >= _from.last) return fontSize * to.last / _from.last;
    for (var i = 1; i < _from.length; i++) {
      if (fontSize <= _from[i]) {
        final t = (fontSize - _from[i - 1]) / (_from[i] - _from[i - 1]);
        return to[i - 1] + t * (to[i] - to[i - 1]);
      }
    }
    return fontSize;
  }

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => factor;

  @override
  bool operator ==(Object other) =>
      other is AndroidFontScale && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}

/// Turns on Android's "Bold text" for the rest of the test.
void setBoldText(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(boldText: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// A width halfway between regular and bold [text] in the style [paragraph] is
/// drawn with: regular fits it and bold doesn't, on every platform.
double widthOnlyRegularFits(RenderParagraph paragraph, String text) {
  double width(FontWeight? weight) => TextMeasure.size(
    text: text,
    style: (paragraph.text.style ?? const TextStyle()).copyWith(
      fontWeight: weight,
    ),
    textDirection: TextDirection.ltr,
    textScaler: paragraph.textScaler,
  ).width;
  final regular = width(null);
  final bold = width(FontWeight.bold);
  expect(bold - regular, greaterThan(4), reason: 'too close to tell apart');
  return (regular + bold) / 2;
}
