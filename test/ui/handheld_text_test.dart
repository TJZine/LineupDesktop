import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/platform/device_profile.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/handheld_text.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';

// Four 25-unit glyphs with less than one fitting step to spare. An exact 100
// would depend on how each platform rounds the measured width.
const _fitWidth = 100.2;

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);

void main() {
  testWidgets('one text takes the size its longest word needs', (tester) async {
    await _pump(tester, _fitWidth, const HandheldWordText('Hi MMMM'));
    final paragraph = _paragraph(tester);
    final short = _glyphs(paragraph, 0, 2);
    final fitted = _glyphs(paragraph, 3, 7);
    expect(short, hasLength(2));
    // 27 on its own. The gap between the words shrinks with them.
    expect(short.first.width, closeTo(25, .01));
    expect(short.first.height, closeTo(fitted.first.height, .01));
    expect(fitted, hasLength(4));
    expect(fitted.map((glyph) => glyph.top).toSet(), hasLength(1));
    expect(fitted.first.width, closeTo(25, .01));
    expect(fitted.last.right, lessThanOrEqualTo(_fitWidth));
    expect(fitted.first.top, greaterThan(short.first.top));
  });

  // Linux and Android round font sizes and advances. Fitting to the exact edge
  // there painted "Documentary" across two lines, though it measured as fitting.
  testWidgets('a fitted word stays on one line at every width', (tester) async {
    await tester.runAsync(loadPinnedTestFonts);
    tester.view.physicalSize = const Size(800, 12000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const text = 'Documentary Stories';
    final style = LineupTypography.small.copyWith(
      fontSize: 13.5,
      height: 1.15,
      letterSpacing: 0,
    );
    // From the smallest size that fits up to the full requested size.
    final widths = [for (var width = 88.0; width <= 113; width += .125) width];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Column(
            children: [
              for (final width in widths)
                SizedBox(
                  width: width,
                  child: HandheldWordText(text, style: style),
                ),
            ],
          ),
        ),
      ),
    );
    final paragraphs = tester
        .renderObjectList<RenderParagraph>(find.text(text, findRichText: true))
        .toList();
    expect(paragraphs, hasLength(widths.length));
    expectHandheldWords(paragraphs);
  });

  testWidgets('ellipsis keeps floor-sized glyphs and full semantics once', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    const original = 'MMMMMMMM';
    await _pump(tester, 80, const HandheldWordText(original));
    final paragraph = _paragraph(tester);
    expect(paragraph.text.toPlainText(), 'MMM…');
    final glyphs = _glyphs(paragraph, 0, 4);
    expect(glyphs, hasLength(4));
    expect(glyphs.map((glyph) => glyph.top).toSet(), hasLength(1));
    expect(glyphs.first.width, closeTo(18, .01));
    expect(glyphs.last.right, lessThanOrEqualTo(80));
    expect(find.semantics.byLabel(original), findsOne);
    handle.dispose();
  });

  testWidgets('a word too wide at any size takes the others with it', (
    tester,
  ) async {
    await _pump(tester, 80, const HandheldWordText('Hi MMMMMMMM Hi'));
    final paragraph = _paragraph(tester);
    expect(paragraph.text.toPlainText(), 'Hi MMM… Hi');
    for (final index in [0, 3, 8]) {
      expect(
        _glyphs(paragraph, index, index + 1).single.width,
        closeTo(18, .01),
      );
    }
  });

  testWidgets('only words that show set the size', (tester) async {
    double firstWidth() => _glyphs(_paragraph(tester), 0, 1).single.width;
    // The long word starts on line two.
    const text = 'Hi MMMMMMMM';
    await _pump(tester, 110, const HandheldWordText(text, maxLines: 1));
    expect(firstWidth(), closeTo(27, .01));
    await _pump(tester, 110, const HandheldWordText(text, maxLines: 2));
    expect(firstWidth(), closeTo(18, .01));
    // A word on the last line counts, the ones below it don't.
    await _pump(
      tester,
      _fitWidth,
      const HandheldWordText('Hi MMMM MMMMMMMM', maxLines: 2),
    );
    expect(firstWidth(), closeTo(25, .01));
  });

  for (final (name, emoji) in [
    ('an emoji', '\u{1F3AC}'),
    ('a flag', '\u{1F1E8}\u{1F1E6}'),
    ('a family', '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}'),
  ]) {
    testWidgets('a word after $name is fitted', (tester) async {
      for (final text in ['$emoji MMMM', '${emoji}A MMMM']) {
        await _pump(tester, _fitWidth, HandheldWordText(text, maxLines: 2));
        final paragraph = _paragraph(tester);
        final start = paragraph.text.toPlainText().indexOf('MMMM');
        final glyphs = _glyphs(paragraph, start, start + 4);
        expect(glyphs, hasLength(4), reason: text);
        expect(glyphs.map((glyph) => glyph.top).toSet(), hasLength(1));
        expect(glyphs.first.width, closeTo(25, .01));
      }
      // Below the last line it still has no say.
      await _pump(
        tester,
        _fitWidth,
        HandheldWordText('Hi MMM ${emoji}MMMMMMMM', maxLines: 2),
      );
      expect(_glyphs(_paragraph(tester), 0, 1).single.width, closeTo(27, .01));
    });
  }

  testWidgets('a fitted word stays on one line in bold text', (tester) async {
    await tester.runAsync(loadPinnedTestFonts);
    final style = LineupTypography.body.copyWith(fontSize: 24);
    const word = 'Documentaries';
    await tester.pumpWidget(
      MaterialApp(home: HandheldWordText(word, style: style)),
    );
    final width = widthOnlyRegularFits(_paragraph(tester), word);
    setBoldText(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            boldText: true,
            textScaler: TextScaler.linear(1.5),
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: HandheldWordText(word, style: style, maxWidth: width * 1.4),
          ),
        ),
      ),
    );
    expectHandheldWords([_paragraph(tester)]);
    expect(_paragraph(tester).size.width, lessThanOrEqualTo(width * 1.4));
  });

  const facts = 'Harbor Lights · S2 E2 · 24m · Newest first · Shuffle';
  for (final factor in [1.0, 2.0]) {
    testWidgets('no line begins with a dot at text $factor', (tester) async {
      await tester.runAsync(loadPinnedTestFonts);
      final semantics = tester.ensureSemantics();
      var wrapped = 0;
      for (var width = 120.0; width <= 420; width += 7) {
        for (final text in const [HandheldWordText(facts), FactsText(facts)]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: LineupTheme.forName(LineupThemeName.emberSteel),
              home: DeviceProfileScope(
                profile: const DeviceProfile(
                  host: TargetPlatform.android,
                  formFactor: FormFactor.handheld,
                ),
                child: MediaQuery(
                  data: MediaQueryData(textScaler: AndroidFontScale(factor)),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: DefaultTextStyle(
                      style: LineupTypography.body,
                      child: SizedBox(width: width, child: text),
                    ),
                  ),
                ),
              ),
            ),
          );
          final paragraph = _paragraph(tester);
          expectTiedDots(paragraph);
          if (paragraph.size.height > 80) wrapped++;
          expect(find.bySemanticsLabel(facts), findsOneWidget);
        }
      }
      expect(wrapped, greaterThan(0));
      semantics.dispose();
    });
  }

  testWidgets('a count stays with its word', (tester) async {
    await tester.runAsync(loadPinnedTestFonts);
    final semantics = tester.ensureSemantics();
    const cases = {
      'By source: Collections 1 · Recently Added 3 · Genres 12': [
        'Collections 1',
        'Added 3',
        'Genres 12',
      ],
      'By source: Collections 100 · Recently Added 100 · Genres 12': [
        'Collections 100',
        'Added 100',
        'Genres 12',
      ],
      'Commentary · 6 channels · AAC': ['6 channels'],
      'Rota · 1h 54m left': ['1h 54m left'],
    };
    final wide = <String>{};
    for (final factor in [1.0, 2.0]) {
      for (final MapEntry(key: facts, value: units) in cases.entries) {
        for (var width = 204.0; width <= 420; width += 6) {
          for (final text in [HandheldWordText(facts), FactsText(facts)]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: LineupTheme.forName(LineupThemeName.emberSteel),
                home: DeviceProfileScope(
                  profile: const DeviceProfile(
                    host: TargetPlatform.android,
                    formFactor: FormFactor.handheld,
                  ),
                  child: MediaQuery(
                    data: MediaQueryData(textScaler: AndroidFontScale(factor)),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: DefaultTextStyle(
                        style: LineupTypography.body,
                        child: SizedBox(width: width, child: text),
                      ),
                    ),
                  ),
                ),
              ),
            );
            final paragraph = _paragraph(tester);
            final fitting = [
              for (final unit in units)
                if (TextPainter.computeWidth(
                      text: TextSpan(text: unit, style: LineupTypography.body),
                      textDirection: TextDirection.ltr,
                      textScaler: AndroidFontScale(factor),
                    ) <
                    width - 1)
                  unit,
            ];
            if (width >= 240) wide.addAll(fitting);
            expectOneLine(paragraph, fitting);
            expectTiedDots(paragraph);
            expectHandheldWords([paragraph]);
            expect(find.bySemanticsLabel(facts), findsOneWidget);
          }
        }
      }
    }
    expect(wide, cases.values.expand((units) => units).toSet());
    semantics.dispose();
  });

  testWidgets('an emoji, a joined count and a trailing dot keep their lines', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    final semantics = tester.ensureSemantics();
    const facts = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467} Collections 100 · ';
    final style = LineupTypography.body.copyWith(fontSize: 24);
    var wrapped = 0;
    for (var width = 200.0; width <= 420; width += 6) {
      for (final maxLines in [null, 3]) {
        await tester.pumpWidget(
          MaterialApp(
            home: DeviceProfileScope(
              profile: _handheld,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: HandheldWordText(
                    facts,
                    style: style,
                    maxLines: maxLines,
                  ),
                ),
              ),
            ),
          ),
        );
        final paragraph = _paragraph(tester);
        expectOneLine(paragraph, ['Collections 100']);
        expectTiedDots(paragraph);
        expect(paragraph.didExceedMaxLines, isFalse);
        if (paragraph.size.height > 50) wrapped++;
        expect(find.bySemanticsLabel(facts), findsOneWidget);
      }
    }
    expect(wrapped, greaterThan(0));
    semantics.dispose();
  });

  testWidgets('a count never shrinks the text', (tester) async {
    // The word is 108 wide at its full size and 162 with its count.
    await _pump(tester, 130, const HandheldWordText('MMMM 3 · M'));
    final paragraph = _paragraph(tester);
    expect(paragraph.text.toPlainText(), startsWith('MMMM 3'));
    expect(_glyphs(paragraph, 0, 1).single.width, closeTo(27, .01));
    // One line keeps the plain string.
    await _pump(tester, 400, const HandheldWordText('MM 3 · M', maxLines: 1));
    expect(_paragraph(tester).text.toPlainText(), 'MM 3 · M');
  });

  // Ahem letters and spaces are 27 wide here.
  testWidgets('facts keep an ordinary space where a count has no room', (
    tester,
  ) async {
    Future<String> shown(String facts, double width) async {
      await _pump(
        tester,
        width,
        DeviceProfileScope(profile: _handheld, child: FactsText(facts)),
      );
      expect(find.bySemanticsLabel(facts), findsOneWidget);
      return _paragraph(tester).text.toPlainText(includeSemanticsLabels: false);
    }

    const facts = 'Genres 12 · 6 channels';
    // The ten characters of "6 channels" need 270, "Genres 12 ·" needs 297.
    expect(await shown(facts, 310), 'Genres\u00a012\u00a0· 6\u00a0channels');
    expect(await shown(facts, 280), 'Genres\u00a012\n6\u00a0channels');
    expect(await shown(facts, 255), 'Genres\u00a012\n6 channels');
    expect(await shown(facts, 230), 'Genres 12\u00a0· 6 channels');
    expect(await shown('2 · Drama', 310), '2\u00a0· Drama');
    // Only joined facts have counts to tie.
    expect(await shown('Blade Runner 2049', 600), 'Blade Runner 2049');
    expect(await shown('1 selected', 600), '1 selected');
  });

  testWidgets('facts have a size where one is asked for before the width', (
    tester,
  ) async {
    const facts = 'By source: Collections 100 · Recently Added 100';
    for (final width in [90.0, 200.0, 330.0, 800.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceProfileScope(
            profile: _handheld,
            child: DefaultTextStyle(
              style: const TextStyle(fontFamily: 'Ahem', fontSize: 14),
              child: Align(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width),
                  child: const IntrinsicWidth(
                    child: IntrinsicHeight(
                      child: Column(children: [FactsText(facts)]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: '$width');
      final box = tester.renderObject<RenderBox>(find.byType(FactsText));
      final constraints = box.constraints;
      expect(box.getDryLayout(constraints), box.size, reason: '$width');
      expect(
        box.getMaxIntrinsicHeight(box.size.width),
        box.size.height,
        reason: '$width',
      );
      expect(
        box.getDryBaseline(constraints, TextBaseline.alphabetic),
        _paragraph(tester).getDryBaseline(constraints, TextBaseline.alphabetic),
        reason: '$width',
      );
    }
  });

  testWidgets('facts shared with TV and desktop keep their string there', (
    tester,
  ) async {
    for (final formFactor in [FormFactor.tv, FormFactor.desktop]) {
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceProfileScope(
            profile: DeviceProfile(
              host: TargetPlatform.android,
              formFactor: formFactor,
            ),
            child: const FactsText(facts),
          ),
        ),
      );
      final text = tester.widget<Text>(find.text(facts));
      expect(text.semanticsLabel, isNull);
    }
  });

  testWidgets('a wrapped tab never begins a line with its count dot', (
    tester,
  ) async {
    await tester.runAsync(loadPinnedTestFonts);
    final semantics = tester.ensureSemantics();
    Future<void> pump(FormFactor formFactor, double width) => tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(LineupThemeName.emberSteel),
        home: DeviceProfileScope(
          profile: DeviceProfile(
            host: TargetPlatform.android,
            formFactor: formFactor,
          ),
          child: MediaQuery(
            data: const MediaQueryData(textScaler: AndroidFontScale(2)),
            child: Center(
              child: SizedBox(
                width: width,
                child: LineupTab(
                  label: 'Channel programs',
                  count: 12,
                  selected: true,
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (var width = 220.0; width <= 420; width += 5) {
      await pump(FormFactor.handheld, width);
      expectTiedDots(_paragraph(tester));
      expectOneLine(_paragraph(tester), ['Channel', 'programs']);
      // A 320 dp phone leaves a tab more than this.
      if (width >= 300) expectOneLine(_paragraph(tester), ['programs · 12']);
      expect(
        find.bySemanticsLabel(RegExp(r'^Channel programs · 12$')),
        findsOneWidget,
      );
    }
    for (final formFactor in [FormFactor.tv, FormFactor.desktop]) {
      await pump(formFactor, 300);
      expect(_paragraph(tester).text.toPlainText(), 'Channel programs · 12');
    }
    semantics.dispose();
  });

  testWidgets('a word without room for its dot stays whole', (tester) async {
    // Five 14-unit glyphs fit; the space and the dot after them don't.
    await _pump(
      tester,
      80,
      const HandheldWordText('MMMMM · M', style: TextStyle(fontSize: 14)),
    );
    final content = _paragraph(tester).text.toPlainText();
    expect(content, isNot(contains('…')));
    expect(content.replaceAll('\u2060', ''), 'MMMMM\nM');
  });

  testWidgets('a dot never shrinks the text', (tester) async {
    // The word is 108 wide at its full size and 162 with its dot. That pair
    // would only fit 130 at a size of 21.
    await _pump(tester, 130, const HandheldWordText('MMMM · M'));
    final paragraph = _paragraph(tester);
    expect(paragraph.text.toPlainText(), 'MMMM\nM');
    expect(_glyphs(paragraph, 0, 1).single.width, closeTo(27, .01));

    // A longer word shrinks everything, and the first dot fits again.
    await _pump(tester, 130, const HandheldWordText('MMM · MMMMMM'));
    final shrunk = _paragraph(tester);
    expect(shrunk.text.toPlainText(), 'MMM\u00a0· MMMMMM');
    expect(_glyphs(shrunk, 0, 1).single.width, lessThan(22));
  });

  testWidgets('last resort breaks an unfit word at its unscaled size', (
    tester,
  ) async {
    await _pump(
      tester,
      80,
      const HandheldWordText(
        'MMMMMMMM',
        unfitWord: HandheldUnfitWord.lastResortBreak,
      ),
    );
    final glyphs = _glyphs(_paragraph(tester), 0, 8);
    expect(glyphs, hasLength(8));
    expect(glyphs.map((glyph) => glyph.top).toSet(), hasLength(2));
    expect(glyphs.every((glyph) => (glyph.width - 18).abs() < .01), isTrue);
  });

  testWidgets('breakAfter allows a line break after a visible separator', (
    tester,
  ) async {
    await _pump(tester, 100, const HandheldWordText('AB/CD', breakAfter: '/'));
    final paragraph = _paragraph(tester);
    final visual = paragraph.text.toPlainText();
    final first = _glyphs(
      paragraph,
      0,
      visual.indexOf('C'),
    ).where((glyph) => glyph.width > 0).toList();
    final second = _glyphs(paragraph, visual.indexOf('C'), visual.length);
    expect(first, hasLength(3));
    expect(second, hasLength(2));
    expect(first.map((glyph) => glyph.top).toSet(), hasLength(1));
    expect(second.map((glyph) => glyph.top).toSet(), hasLength(1));
    expect(second.first.top, greaterThan(first.first.top));
    expect(first.first.width, closeTo(27, .01));
    expect(second.first.width, closeTo(27, .01));

    await _pump(tester, 100, const HandheldWordText('AB/CD'));
    final unbroken = _paragraph(tester);
    final glyphs = _glyphs(
      unbroken,
      0,
      unbroken.text.toPlainText().length,
    ).where((glyph) => glyph.width > 0).toList();
    expect(glyphs, hasLength(5));
    expect(glyphs.map((glyph) => glyph.top).toSet(), hasLength(1));
  });

  testWidgets('explicit width supports intrinsic height and centered text', (
    tester,
  ) async {
    await _pump(
      tester,
      200,
      const IntrinsicHeight(
        child: HandheldWordText(
          'Hi\nMMMM',
          maxWidth: _fitWidth,
          textAlign: TextAlign.center,
        ),
      ),
    );
    final paragraph = _paragraph(tester);
    final short = _glyphs(paragraph, 0, 2);
    final fitted = _glyphs(paragraph, 3, 7);
    expect(paragraph.size.width, closeTo(100, .01));
    expect(short.first.left, closeTo((100 - 50) / 2, .01));
    expect(fitted, hasLength(4));
    expect(fitted.map((glyph) => glyph.top).toSet(), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pump(WidgetTester tester, double width, Widget text) =>
    tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: _NonlinearScaler()),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Ahem', fontSize: 18),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: Align(child: text),
              ),
            ),
          ),
        ),
      ),
    );

RenderParagraph _paragraph(WidgetTester tester) =>
    tester.renderObject<RenderParagraph>(find.byType(RichText));

List<Rect> _glyphs(RenderParagraph paragraph, int start, int end) => [
  for (var index = start; index < end; index++)
    for (final box in paragraph.getBoxesForSelection(
      TextSelection(baseOffset: index, extentOffset: index + 1),
    ))
      box.toRect(),
];

class _NonlinearScaler extends TextScaler {
  const _NonlinearScaler();

  @override
  double scale(double fontSize) => fontSize * (fontSize >= 18 ? 1.5 : 2);

  @override
  double get textScaleFactor => 2;
}
