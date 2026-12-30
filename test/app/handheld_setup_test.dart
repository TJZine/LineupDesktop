import 'dart:ui' show CheckedState, SemanticsAction;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_setup/review_step.dart';
import 'package:lineup_desktop/app/channel_setup_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/setup_review.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_builder.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/ui/handheld_management.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

import '../support/golden_test_support.dart';
import '../support/handheld_probe.dart';
import '../support/ui_fixture.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);
const _windows = [
  (Size(412, 915), 2.625),
  (Size(360, 800), 3.0),
  (Size(800, 1280), 2.0),
  (Size(600, 960), 2.0),
  (Size(690, 840), 2.6),
  (Size(960, 600), 2.0),
  (Size(1280, 800), 2.0),
];

Finder _key(String name) => find.byKey(ValueKey(name));
final _roster = _key('channel-setup-review-roster');
final _openSearch = find.byWidgetPredicate(
  (w) => w is IconButton && w.tooltip == 'Search channels',
);
final _closeSearch = find.byTooltip('Clear search');
final _search = _key('channel-setup-review-search');
final _apply = _key('apply-reviewed-lineup');
final _consent = _key('channel-setup-replace-confirmation');

void main() {
  _handheldTest('Libraries counts only usable selections on a phone', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _MixedLibraries();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(1, UpstreamChannelSetupView(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 usable library selected'), findsOneWidget);
    expect(find.text('Only Movies will be used.'), findsOneWidget);
  });

  for (final (title, size, beside) in const [
    ('Movies', Size(412, 915), true),
    ('Restored Classics and World Cinema', Size(360, 800), false),
    ('Restored Classics and World Cinema', Size(1280, 800), true),
  ]) {
    _handheldTest(
      'The type of $title stands ${beside ? 'beside' : 'under'} its name at $size',
      (tester) async {
        _window(tester, size, 2);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _TitledLibraries(title);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _host(1, UpstreamChannelSetupView(controller: controller)),
        );
        await tester.pumpAndSettle();
        Finder within(String id, String text) => find.descendant(
          of: _key('library-row-$id'),
          matching: find.text(text),
        );
        for (final (id, name, type) in [
          ('movies', title, 'Movies'),
          ('tv', 'Shows', 'TV Shows'),
        ]) {
          final nameRect = tester.getRect(within(id, name).first);
          final typeRect = tester.getRect(within(id, type).last);
          if (beside) {
            expect(typeRect.left, greaterThan(nameRect.left));
            expect(typeRect.top, lessThan(nameRect.bottom));
          } else {
            expect(typeRect.left, closeTo(nameRect.left, .01));
            expect(typeRect.top, greaterThanOrEqualTo(nameRect.bottom));
          }
          final status = tester.getRect(
            find
                .descendant(
                  of: _key('library-row-$id'),
                  matching: find.textContaining('12\u00a0items'),
                )
                .first,
          );
          expect(status.left, closeTo(nameRect.left, .01));
          if (size.width < 600) {
            expect(status.top, greaterThanOrEqualTo(typeRect.bottom));
          }
        }
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    _handheldTest(
      'Configure names stay whole beside or above counts at $scale',
      (tester) async {
        _window(tester, const Size(360, 800), 3);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _SetupController();
        addTearDown(controller.dispose);
        await _pumpSetup(tester, controller, scale: scale);
        await _tap(tester, _key('scan-selected-libraries'));
        await _tap(tester, _key('continue-ready-libraries'));
        final name = find.text('Collections', findRichText: true).first;
        await _scrollConfig(tester, name);
        expectHandheldWords([
          tester.renderObject<RenderParagraph>(
            find
                .descendant(
                  of: name,
                  matching: find.byType(RichText),
                  matchRoot: true,
                )
                .first,
          ),
        ]);
        final count = find
            .descendant(
              of: find
                  .ancestor(of: name, matching: find.byType(ListTile))
                  .first,
              matching: find.text('None in your libraries'),
            )
            .first;
        if (scale == 1) {
          expect(
            tester.getTopLeft(count).dx,
            greaterThan(tester.getTopRight(name).dx),
          );
        } else {
          expect(
            tester.getTopLeft(count).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(name).dy - .5),
          );
          expect(
            tester.getTopLeft(count).dx,
            closeTo(tester.getTopLeft(name).dx, .5),
          );
        }
        final summary = find.byKey(
          const ValueKey('configuration-allocation-summary'),
        );
        expect(
          tester.widget<Text>(summary).textSpan!.toPlainText(),
          matches(RegExp(r'^\d+ generated channels?$')),
        );
        expect(
          tester.getTopLeft(_key('review-channels')).dy -
              tester.getBottomLeft(summary).dy,
          greaterThanOrEqualTo(8 * .9 - .01),
        );
      },
    );
  }

  _handheldTest('Configure puts the count below a name that bold text widens', (
    tester,
  ) async {
    _window(tester, const Size(700, 1100), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pumpSetup(tester, controller, scale: 3);
    await _tap(tester, _key('scan-selected-libraries'));
    await _tap(tester, _key('continue-ready-libraries'));
    final name = find.text('Collections', findRichText: true).first;
    RenderParagraph paragraph() => tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: name,
            matching: find.byType(RichText),
            matchRoot: true,
          )
          .first,
    );
    final count = find
        .descendant(
          of: find.ancestor(of: name, matching: find.byType(ListTile)).first,
          matching: find.text('None in your libraries'),
        )
        .first;
    bool beside() =>
        tester.getTopLeft(count).dx > tester.getTopLeft(name).dx + 10;
    await _scrollConfig(tester, name);
    final column = widthOnlyRegularFits(paragraph(), 'Collections');
    // Name and count share the row's title in two equal columns.
    final title = find
        .ancestor(of: count, matching: find.byType(LayoutBuilder))
        .first;
    final chrome = 700 - tester.getSize(title).width * .9;
    _window(tester, Size((2 * column + 12) * .9 + chrome, 1100), 2);
    await tester.pumpAndSettle();
    await _scrollConfig(tester, name);
    expect(beside(), isTrue);
    expectHandheldWords([paragraph()]);
    setBoldText(tester);
    await tester.pumpAndSettle();
    await _scrollConfig(tester, name);
    expect(beside(), isFalse);
    expectHandheldWords([paragraph()]);
  });

  for (final (size, dpr) in _windows) {
    for (final scale in [1.0, 1.3, 2.0]) {
      _handheldTest('Setup ${size.width}×${size.height} @$dpr text $scale', (
        tester,
      ) async {
        _window(tester, size, dpr);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _SetupController();
        addTearDown(controller.dispose);
        await _pumpSetup(tester, controller, scale: scale);

        _checkTitleWords(tester);
        final scan = _key('scan-selected-libraries');
        await _tap(tester, scan);
        await _tap(tester, _key('continue-ready-libraries'));
        _checkTitleWords(tester);
        final review = _key('review-channels');
        await _tap(tester, review);

        _checkTitleWords(tester);
        final stacked = find.byType(HandheldPageBar).evaluate().isNotEmpty;
        expect(stacked, size.width != 1280 || scale == 2);
        expect(_search, findsNothing);
        expect(
          find.ancestor(
            of: _openSearch,
            matching: stacked
                ? find.byType(HandheldPageBar)
                : _key('channel-setup-header'),
          ),
          findsOneWidget,
        );
        if (stacked) {
          expect(
            find.descendant(
              of: _roster,
              matching: find.byType(HandheldStepProgress),
            ),
            findsOneWidget,
          );
        }
        final replaceMode = find.text('Replace generated channels');
        if (replaceMode.evaluate().isEmpty ||
            replaceMode.hitTestable().evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            replaceMode,
            140,
            scrollable: find
                .descendant(of: _roster, matching: find.byType(Scrollable))
                .first,
          );
        }
        await _tap(tester, replaceMode);
        expect(tester.widget<FilledButton>(_apply).onPressed, isNull);
        await expectHandheldReachable(tester, _consent);
        await expectHandheldReachable(tester, _apply);
        await _tap(tester, _openSearch);
        expect(find.ancestor(of: _search, matching: _roster), findsNothing);
        expect(tester.widget<TextField>(_search).focusNode!.hasFocus, isTrue);
        await _imeTap(tester, _search);
        expect(_apply, findsNothing);
        if (stacked) expect(_consent, findsNothing);
        tester.view.resetViewInsets();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(_search, findsOneWidget);
        await tester.enterText(_search, 'xyz');
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Review 1 removal'));
        expect(_search, findsNothing);
        final row = tester.getRect(_key('review-channel-channel-100'));
        final viewport = tester.getRect(_roster);
        final filters = stacked
            ? find.byType(HandheldChipRow)
            : find
                  .ancestor(
                    of: find.widgetWithText(TextButton, 'Removed 1'),
                    matching: find.byType(Wrap),
                  )
                  .first;
        expect(tester.getTopLeft(filters).dy, closeTo(viewport.top, 2));
        final header = stacked
            ? find.text('1 matching channel')
            : _key('review-roster-header');
        expect(
          row.top - tester.getBottomLeft(header).dy,
          inInclusiveRange(-.5, 12),
        );
        expect(row.bottom, lessThanOrEqualTo(viewport.bottom + 1));
        expect(tester.widget<FilledButton>(_apply).onPressed, isNull);
        await _tap(tester, _consent);
        if (stacked) {
          await _tap(tester, _apply);
        } else {
          final target = find
              .ancestor(of: _apply, matching: find.byType(LineupTouchTarget))
              .first;
          await expectHandheldReachable(tester, target, touch: true);
          await tester.tapAt(tester.getTopLeft(target) + const Offset(1, 1));
          await tester.pumpAndSettle();
        }
        expect(controller.applied, 1);
        await expectHandheldReachable(
          tester,
          find.widgetWithText(FilledButton, 'View lineup'),
        );
        for (final status in [
          LibraryScanStatus.scanning,
          LibraryScanStatus.transientFailure,
          LibraryScanStatus.empty,
        ]) {
          await tester.pumpWidget(const SizedBox.shrink());
          final recovery = _SetupController(scanStatus: status);
          addTearDown(recovery.dispose);
          await _pumpSetup(tester, recovery, scale: scale);
          await _checkRecovery(tester, recovery);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  _handheldTest('Wide Review identifies removed and retained rows in All', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    await tester.pumpWidget(_host(1, _ReviewFixture(count: 3)));
    await tester.pumpAndSettle();

    final header = find.descendant(
      of: _key('review-roster-header'),
      matching: find.text('Change'),
    );
    final kept = _key('review-channel-channel-2');
    final removed = _key('review-channel-channel-3');
    void expectMixedRows() {
      expect(kept, findsOneWidget);
      expect(removed, findsOneWidget);
      expect(
        find.descendant(of: removed, matching: find.text('Removed')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: kept, matching: find.text('Unchanged')),
        findsOneWidget,
      );
      expect(header, findsOneWidget);
    }

    expectMixedRows();
    await _tap(tester, find.widgetWithText(TextButton, 'Removed 1'));
    expect(removed, findsOneWidget);
    expect(kept, findsNothing);
    expect(header, findsNothing);
    await _tap(tester, _key('review-show-all'));
    expectMixedRows();
  });

  for (final interruption in ['resize', 'drag', 'plan']) {
    _handheldTest('Review repeated removal jump during $interruption', (
      tester,
    ) async {
      _window(tester, const Size(360, 800), 3);
      await tester.runAsync(loadPinnedTestFonts);
      await tester.pumpWidget(_host(2, _ReviewFixture()));
      await tester.pumpAndSettle();
      final jump = find.text('Review 1 removal');
      await _tap(tester, jump);
      final scroll = tester.widget<CustomScrollView>(_roster).controller!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(jump);
      switch (interruption) {
        case 'resize':
          tester.view.physicalSize = const Size(412, 915) * 3;
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(find.byType(HandheldChipRow)).dy,
            closeTo(tester.getTopLeft(_roster).dy, 2),
          );
        case 'drag':
          final drag = await tester.startGesture(tester.getCenter(_roster));
          await drag.moveBy(const Offset(0, -60));
          await drag.moveBy(const Offset(0, -60));
          final offset = scroll.offset;
          expect(offset, greaterThan(0));
          await tester.pump();
          expect(scroll.offset, closeTo(offset, 1));
          await drag.up();
        case 'plan':
          await tester.pumpWidget(_host(2, _ReviewFixture(count: 3)));
          await tester.pumpAndSettle();
          expect(scroll.offset, 0);
      }
    });
  }

  _handheldTest(
    'Review search aligns filters, preserves selection and leaves scroll on close',
    (tester) async {
      _window(tester, const Size(1280, 800), 2);
      await tester.runAsync(loadPinnedTestFonts);
      await tester.pumpWidget(_host(1, _ReviewFixture()));
      await tester.pumpAndSettle();
      final filter = find.widgetWithText(TextButton, 'Unchanged 182');
      await _tap(tester, filter);
      final scroll = tester.widget<CustomScrollView>(_roster).controller!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      tester
          .state<SetupReviewStepState>(find.byType(SetupReviewStep))
          .openSearch();
      await tester.pumpAndSettle();
      expect(
        tester
            .getTopLeft(
              find.ancestor(of: filter, matching: find.byType(Wrap)).first,
            )
            .dy,
        closeTo(tester.getTopLeft(_roster).dy, 2),
      );
      expect(_key('review-channel-channel-1'), findsNothing);
      scroll.jumpTo(1200);
      await tester.pumpAndSettle();
      await _tap(tester, _closeSearch);
      expect(scroll.offset, closeTo(1200, 1));
    },
  );

  _handheldTest('Review wide Back and empty-result link dismiss search first', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pumpSetup(tester, controller, scale: 1);
    await _tap(tester, _key('scan-selected-libraries'));
    await _tap(tester, _key('continue-ready-libraries'));
    await _tap(tester, _key('review-channels'));
    final back = _key('back-to-configure');
    final target = find.ancestor(
      of: _openSearch,
      matching: find.byType(LineupTouchTarget),
    );
    await tester.longPressAt(tester.getTopLeft(target) + const Offset(.5, .5));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Search channels', findRichText: true), findsOneWidget);
    expect(_search, findsNothing);
    for (final query in ['', 'xyz']) {
      await _tap(tester, _openSearch);
      expect(tester.widget<TextField>(_search).controller!.text, isEmpty);
      await tester.enterText(_search, query);
      await tester.pumpAndSettle();
      await _tap(tester, back);
      expect(_search, findsNothing);
      expect(
        tester.widget<IconButton>(_openSearch).focusNode!.hasFocus,
        isTrue,
      );
    }
    await _tap(tester, _openSearch);
    await tester.enterText(_search, 'xyz');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Clear search'));
    expect(_search, findsNothing);
    expect(tester.widget<IconButton>(_openSearch).focusNode!.hasFocus, isTrue);
    await _tap(tester, back);
    expect(_key('review-channels'), findsOneWidget);
  });

  _handheldTest('Review keyboard focus stays on each activated filter', (
    tester,
  ) async {
    _window(tester, const Size(800, 1280), 2);
    await tester.runAsync(loadPinnedTestFonts);
    await tester.pumpWidget(_host(1, const _ReviewFixture()));
    await tester.pumpAndSettle();
    for (final label in ['Updated', 'Removed', 'All']) {
      final chip = find.byWidgetPredicate(
        (w) => w is HandheldFilterChip && w.label == label,
      );
      final text = find.descendant(of: chip, matching: find.byType(Text));
      final node = Focus.of(tester.element(text));
      node.requestFocus();
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.widget<HandheldFilterChip>(chip).selected, isTrue);
      expect(FocusManager.instance.primaryFocus, same(node));
    }
  });

  _handheldTest('Review drops a filter when that change kind disappears', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    await tester.pumpWidget(_host(1, _ReviewFixture(count: 3)));
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(TextButton, 'Unchanged 1'));
    expect(_key('review-channel-channel-1'), findsNothing);
    await tester.pumpWidget(_host(1, _ReviewFixture(count: 2)));
    await tester.pumpAndSettle();
    expect(_key('review-channel-channel-1'), findsOneWidget);
    expect(_key('review-channel-channel-2'), findsOneWidget);
  });

  _handheldTest(
    'Review segments respond at both edges of their 48 dp targets',
    (tester) async {
      _window(tester, const Size(1280, 800), 2);
      await tester.runAsync(loadPinnedTestFonts);
      final controller = _SetupController(missingSource: true);
      addTearDown(controller.dispose);
      await _pumpSetup(tester, controller, scale: 1);
      await _tap(tester, _key('scan-selected-libraries'));
      await _tap(tester, _key('continue-ready-libraries'));
      await _tap(tester, _key('review-channels'));
      SetupReview review() =>
          tester.widget<SetupReviewStep>(find.byType(SetupReviewStep)).review;
      Future<void> edge(String label, double dy) async {
        final target = find.text(label);
        final control = label == 'Keep' || label == 'Remove'
            ? _key('missing-source-choice-channel-100')
            : _key('review-build-method');
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(target) + Offset(0, dy));
        await tester.pumpAndSettle();
      }

      for (final dy in [-23.0, 23.0]) {
        await edge('Remove', dy);
        expect(review().counts.removed, 1);
        await edge('Keep', dy);
        expect(review().counts.removed, 0);
        for (final (label, mode) in [
          ('Replace generated channels', ChannelBuildMode.replace),
          ('Add as new channels', ChannelBuildMode.append),
          ('Update and add', ChannelBuildMode.merge),
        ]) {
          await edge(label, dy);
          expect(review().mode, mode);
        }
      }
    },
  );

  // Large text, the consent card and a status bar leave no room for the page
  // bar beside an open search, with or without the keyboard.
  for (final (closeSearch, tight) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    _handheldTest(
      'Review long roster keeps aligned and scrolled rows when closing ${closeSearch ? 'search' : 'keyboard'}${tight ? ' without room for the page bar' : ''}',
      (tester) async {
        _window(tester, const Size(800, 360), 3);
        await tester.runAsync(loadPinnedTestFonts);
        if (tight) {
          tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
            top: 72,
          );
        }
        final controller = _SetupController(
          channels: [for (var i = 1; i <= 80; i++) _channel(i)],
        );
        addTearDown(controller.dispose);
        await _pumpSetup(tester, controller, scale: tight ? 2 : 1);
        await _tap(tester, _key('scan-selected-libraries'));
        await _tap(tester, _key('continue-ready-libraries'));
        await _tap(tester, _key('review-channels'));
        if (tight) {
          final replace = find.text('Replace generated channels');
          await tester.scrollUntilVisible(
            replace,
            60,
            scrollable: find
                .descendant(of: _roster, matching: find.byType(Scrollable))
                .first,
          );
          await tester.ensureVisible(replace);
          await tester.pumpAndSettle();
          await tester.tap(replace);
          await tester.pumpAndSettle();
          expect(_consent, findsOneWidget);
          // The same rows with and without a query.
          await _tap(tester, find.text('Review 80 removals'));
        }
        final roster = tester.element(_roster);
        for (final scrolled in [false, true]) {
          await _tap(tester, _openSearch);
          if (tight) expect(find.byType(HandheldPageBar), findsNothing);
          await tester.tap(_search);
          tester.view.viewInsets = const FakeViewPadding(bottom: 720);
          await tester.pumpAndSettle();
          final opened = _topRow(tester);
          expect(
            tester.getTopLeft(_key(opened)).dy,
            closeTo(tester.getTopLeft(_roster).dy, 2),
          );
          await tester.enterText(_search, 'Test channel');
          await tester.pumpAndSettle();
          expect(tester.element(_roster), same(roster));
          expect(find.byType(HandheldPageBar), findsNothing);
          final first = _topRow(tester);
          expect(first, 'review-channel-channel-1');
          if (scrolled) {
            await tester.drag(_roster, const Offset(0, -380));
            await tester.pumpAndSettle();
          }
          final anchor = _topRow(tester);
          if (scrolled) expect(anchor, isNot(first));
          double offset() =>
              tester.getTopLeft(_key(anchor)).dy -
              tester.getTopLeft(_roster).dy;
          final before = offset();
          if (closeSearch) {
            await tester.tap(_closeSearch);
          } else {
            FocusManager.instance.primaryFocus?.unfocus();
          }
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(tester.element(_roster), same(roster));
          expect(
            find.byType(HandheldPageBar),
            tight && !closeSearch ? findsNothing : findsOneWidget,
          );
          expect(_topRow(tester), anchor);
          expect(offset(), closeTo(before, 1));
          if (!closeSearch) await _tap(tester, _closeSearch);
        }
      },
    );
  }
  _handheldTest('wide Review shows a result once the keyboard is up', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    await tester.pumpWidget(_host(1, const _ReviewFixture()));
    await tester.pumpAndSettle();
    expect(find.byType(HandheldChipRow), findsNothing);
    tester
        .state<SetupReviewStepState>(find.byType(SetupReviewStep))
        .openSearch();
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pumpAndSettle();
    final viewport = tester.getRect(_roster);
    final row = tester.getRect(_key('review-channel-channel-1'));
    // The shorter page also gets a shorter overview, which moves the results.
    expect(row.top, greaterThanOrEqualTo(viewport.top - .1));
    expect(row.bottom, lessThanOrEqualTo(viewport.bottom + .1));
  });
  for (final scrolled in [false, true]) {
    _handheldTest(
      'wide Review keeps its ${scrolled ? 'scrolled' : 'aligned'} rows when the keyboard comes and goes',
      (tester) async {
        // The keyboard makes the page short, which shortens the overview. It is
        // higher here to stand in for the bars around the step in the app.
        _window(tester, const Size(1280, 900), 2);
        await tester.runAsync(loadPinnedTestFonts);
        await tester.pumpWidget(_host(1, const _ReviewFixture()));
        await tester.pumpAndSettle();
        expect(find.byType(HandheldChipRow), findsNothing);
        final overview = tester.getSize(_key('review-build-method')).height;
        tester
            .state<SetupReviewStepState>(find.byType(SetupReviewStep))
            .openSearch();
        await tester.pumpAndSettle();
        if (scrolled) {
          await tester.drag(_roster, const Offset(0, -380));
          await tester.pumpAndSettle();
        }
        // Each window change replaces the scroll position.
        final scroll = tester.widget<CustomScrollView>(_roster).controller!;
        // The jump puts the filters at the top, with the first row below them.
        final anchor = scrolled ? _topRow(tester) : 'review-channel-channel-1';
        double top() =>
            tester.getTopLeft(_key(anchor)).dy - tester.getTopLeft(_roster).dy;
        final before = top();
        for (var round = 0; round < 2; round++) {
          final open = scroll.offset;
          tester.view.viewInsets = const FakeViewPadding(bottom: 800);
          await tester.pumpAndSettle();
          expect(scroll.offset, lessThan(open - 40));
          expect(top(), closeTo(before, 1));
          tester.view.resetViewInsets();
          await tester.pump();
          expect(top(), closeTo(before, 1));
          await tester.pumpAndSettle();
          expect(scroll.offset, closeTo(open, 1));
          expect(top(), closeTo(before, 1));
        }
        // Someone reading the overview keeps the overview.
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 800);
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        expect(tester.getSize(_key('review-build-method')).height, overview);
      },
    );
  }
  for (final (size, dpr, side) in [
    (const Size(800, 360), 3.0, 28.0),
    (const Size(915, 412), 2.625, 36.0),
  ]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      _handheldTest('Review landscape keyboard $size at $scale', (
        tester,
      ) async {
        _window(tester, size, dpr);
        await tester.runAsync(loadPinnedTestFonts);
        tester.view.padding = tester.view.viewPadding = FakeViewPadding(
          left: side * dpr,
          right: side * dpr,
        );
        final controller = _SetupController();
        addTearDown(controller.dispose);
        final fixture = UiFixture(controller: controller, profile: _handheld);
        await tester.pumpWidget(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: AndroidFontScale(scale)),
              child: fixture.build(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, _key('scan-selected-libraries'));
        await _tap(tester, _key('continue-ready-libraries'));
        await _tap(tester, _key('review-channels'));
        await _tap(tester, _openSearch);
        final focus = tester.widget<TextField>(_search).focusNode!;
        for (final height in [240.0, 300.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height * dpr);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(focus.hasFocus, isTrue);
          expectHandheldTarget(tester, _search, touch: true);
          final close = find.ancestor(
            of: _closeSearch,
            matching: find.byType(LineupTouchTarget),
          );
          expectHandheldTarget(tester, close, touch: true);
          await tester.tap(_search);
          await tester.pumpAndSettle();
          expect(focus.hasFocus, isTrue);
          final roster = tester.getRect(_roster);
          expect(
            roster.height,
            greaterThanOrEqualTo((size.height - height - 48).clamp(0, 48) - .1),
          );
          expect(roster.bottom, lessThanOrEqualTo(size.height - height + .1));
          final row = tester.getRect(
            find
                .descendant(
                  of: _roster,
                  matching: find.byType(HandheldStackedRow),
                )
                .first,
          );
          expect(row.top, closeTo(roster.top, 2));
        }
        await _tap(tester, _closeSearch);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(_search, findsNothing);
      });
    }
  }
  _handheldTest(
    'Review touch scroll keeps its row and search across B0 flips',
    (tester) async {
      _window(tester, const Size(1280, 800), 2);
      await tester.runAsync(loadPinnedTestFonts);
      await tester.pumpWidget(_host(1, _ReviewFixture()));
      await tester.pumpAndSettle();
      for (final scale in [2.0, 1.0]) {
        await tester.pumpWidget(_host(scale, _ReviewFixture()));
        await tester.pumpAndSettle();
        final roster = tester.widget<CustomScrollView>(_roster);
        expect(roster.controller!.offset, 0);
        final method = _key('review-build-method');
        expect(method, findsOneWidget);
        final window =
            Offset.zero &
            (tester.view.physicalSize / tester.view.devicePixelRatio);
        expect(tester.getRect(method).overlaps(window), isTrue);
      }
      await _tap(tester, find.widgetWithText(TextButton, 'Unchanged 182'));
      tester
          .state<SetupReviewStepState>(find.byType(SetupReviewStep))
          .openSearch();
      await tester.pumpAndSettle();
      await tester.enterText(_search, 'Test');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      for (var drag = 0; drag < 10; drag++) {
        await tester.drag(_roster, const Offset(0, -280));
        await tester.pumpAndSettle();
      }
      final anchor = _topRow(tester);
      expect(anchor, isNot('review-channel-channel-1'));
      await _imeTap(tester, _search);
      tester.view.resetViewInsets();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final before = _topRow(tester);
      await tester.pumpWidget(_host(2, _ReviewFixture()));
      await tester.pumpAndSettle();
      expect(_topRow(tester), before);
      expect(tester.widget<TextField>(_search).controller!.text, 'Test');
      await _imeTap(tester, _search);
      tester.view.resetViewInsets();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final stackedAnchor = _topRow(tester);
      await tester.pumpWidget(_host(1, _ReviewFixture()));
      await tester.pumpAndSettle();
      expect(_topRow(tester), stackedAnchor);
      final roster = tester.widget<CustomScrollView>(_roster);
      roster.controller!.jumpTo(0);
      await tester.pumpAndSettle();
      final filter = find.ancestor(
        of: find.text('Unchanged 182'),
        matching: find.byType(Semantics),
      );
      expect(
        tester
            .widgetList<Semantics>(filter)
            .any((widget) => widget.properties.selected == true),
        isTrue,
      );
      await _tap(tester, find.byTooltip('Clear search'));
      expect(_search, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final interruption in ['none', 'search', 'drag']) {
    _handheldTest('stacked Review rotation with $interruption interruption', (
      tester,
    ) async {
      _window(
        tester,
        interruption == 'none' ? const Size(360, 800) : const Size(1280, 800),
        3,
      );
      await tester.runAsync(loadPinnedTestFonts);
      await tester.pumpWidget(
        _host(interruption == 'none' ? 2 : 1, _ReviewFixture()),
      );
      await tester.pumpAndSettle();
      final scroll = tester.widget<CustomScrollView>(_roster).controller!;
      if (interruption == 'search') {
        tester
            .state<SetupReviewStepState>(find.byType(SetupReviewStep))
            .openSearch();
        await tester.pumpAndSettle();
      }
      scroll.jumpTo(interruption == 'none' ? 5017 : 9000);
      await tester.pumpAndSettle();
      final anchor = _topRow(tester);
      tester.view.physicalSize = const Size(800, 360) * 3;
      await tester.pump();
      if (interruption == 'search') {
        await tester.enterText(_search, '1');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        final afterSearch = scroll.offset;
        await tester.pumpAndSettle();
        expect(scroll.offset, afterSearch);
      } else if (interruption == 'drag') {
        final viewport = tester.getRect(_roster);
        final gesture = await tester.startGesture(
          viewport.bottomCenter - const Offset(0, 36),
        );
        await gesture.moveBy(const Offset(0, 45));
        await gesture.moveBy(const Offset(0, 45));
        final afterDrag = scroll.offset;
        await tester.pumpAndSettle();
        expect(scroll.offset, afterDrag);
        await gesture.up();
      } else {
        await tester.pumpAndSettle();
        expect(_topRow(tester), anchor);
        expect(
          tester.getTopLeft(_key(anchor)).dy,
          closeTo(tester.getTopLeft(_roster).dy, 2),
        );
        tester.view.physicalSize = const Size(360, 800) * 3;
        await tester.pumpAndSettle();
        expect(_topRow(tester), anchor);
      }
      expect(tester.takeException(), isNull);
    });
  }

  _handheldTest('production Setup retains its active step across B0', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await _pumpSetup(tester, controller, scale: 1.3);
    await _tap(tester, _key('scan-selected-libraries'));
    await _tap(tester, _key('continue-ready-libraries'));
    await _tap(tester, _key('configure-section-2'));
    await _pumpSetup(tester, controller, scale: 2);
    expect(
      tester.widget<HandheldFilterChip>(_key('configure-section-2')).selected,
      isTrue,
    );
    await _tap(tester, _key('review-channels'));
    await _tap(tester, _openSearch);
    await tester.enterText(_search, 'Drama');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _pumpSetup(tester, controller, scale: 1.3);
    expect(tester.widget<TextField>(_search).controller!.text, 'Drama');
    expect(tester.widget<TextField>(_search).focusNode!.hasFocus, isFalse);
    await _tap(tester, _closeSearch);
    expect(_search, findsNothing);
    expect(tester.widget<IconButton>(_openSearch).focusNode!.hasFocus, isTrue);
    await _tap(tester, _openSearch);
    expect(tester.widget<TextField>(_search).controller!.text, isEmpty);
    expect(_apply, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final escape in [false, true]) {
    _handheldTest(
      'Review dismisses IME, search, then step with ${escape ? "Escape" : "Back"}',
      (tester) async {
        _window(tester, const Size(360, 800), 3);
        await tester.runAsync(loadPinnedTestFonts);
        final controller = _SetupController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: _handheld).build(),
        );
        await tester.pumpAndSettle();
        await _tap(tester, _key('scan-selected-libraries'));
        await _tap(tester, _key('continue-ready-libraries'));
        await _tap(tester, _key('review-channels'));
        await _tap(tester, _openSearch);
        await _imeTap(tester, _search);
        Future<void> back() async {
          if (escape) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
        }

        await back();
        expect(tester.widget<TextField>(_search).focusNode!.hasFocus, isFalse);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(_search, findsOneWidget);
        await back();
        expect(_search, findsNothing);
        expect(
          tester.widget<IconButton>(_openSearch).focusNode!.hasFocus,
          isTrue,
        );
        await back();
        expect(_key('review-channels'), findsOneWidget);
      },
    );
  }

  _handheldTest(
    'Review shortcut aligns the long first removal and preserves consent',
    (tester) async {
      _window(tester, const Size(360, 800), 3);
      await tester.runAsync(loadPinnedTestFonts);
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
        top: 84,
        bottom: 72,
      );
      final controller = _SetupController(
        channels: [
          _channel(42).copyWith(
            name: 'It’s Always Raining in Aberdeen and the Outer Hebrides',
          ),
          _channel(43).copyWith(name: 'Retro Detectives'),
          _channel(44),
        ],
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const AndroidFontScale(2)),
            child: UiFixture(
              controller: controller,
              profile: _handheld,
            ).build(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, _key('scan-selected-libraries'));
      await _tap(tester, _key('continue-ready-libraries'));
      await _tap(tester, _key('review-channels'));
      Future<void> changeMode(String mode) async {
        tester.widget<CustomScrollView>(_roster).controller!.jumpTo(0);
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.descendant(
            of: _key('review-build-method'),
            matching: find.text(mode),
          ),
        );
      }

      await changeMode('Replace generated channels');
      final label = find.descendant(of: _apply, matching: find.byType(Text));
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.descendant(of: label, matching: find.byType(RichText)),
            )
            .textAlign,
        TextAlign.center,
      );
      final buttonBox = tester.getRect(_apply);
      final labelBox = tester.getRect(label);
      expect(labelBox.top - buttonBox.top, greaterThanOrEqualTo(7.1));
      expect(buttonBox.bottom - labelBox.bottom, greaterThanOrEqualTo(7.1));
      await _tap(tester, _consent);
      await _tap(tester, _openSearch);
      await tester.enterText(_search, 'not here');
      await tester.pumpAndSettle();
      final shortcut = find.widgetWithText(TextButton, 'Review 3 removals');
      expect(find.descendant(of: _consent, matching: shortcut), findsNothing);
      expectHandheldTarget(tester, shortcut, touch: true);
      final check = tester.getSemantics(_consent);
      final jump = tester.getSemantics(shortcut);
      expect(check.id, isNot(jump.id));
      for (final node in [jump, check]) {
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      }
      expect(
        check.getSemanticsData().flagsCollection.isChecked,
        CheckedState.isTrue,
      );
      expect(
        jump.getSemanticsData().flagsCollection.isChecked,
        CheckedState.none,
      );
      final step = find.byType(SetupReviewStep);
      final plan = tester.widget<SetupReviewStep>(step).review;
      await _tap(tester, shortcut);
      expect(tester.widget<SetupReviewStep>(step).review, same(plan));
      expect(tester.widget<CheckboxListTile>(_consent).value, isTrue);
      expect(tester.widget<FilledButton>(_apply).onPressed, isNotNull);
      expect(_search, findsNothing);
      final removed = find.byWidgetPredicate(
        (widget) => widget is HandheldFilterChip && widget.label == 'Removed',
      );
      expectHandheldTarget(tester, removed, touch: true);
      expect(tester.widget<HandheldFilterChip>(removed).selected, isTrue);
      final roster = tester.getRect(_roster);
      final row = tester.getRect(_key('review-channel-channel-42'));
      final count = tester.getRect(find.text('3 matching channels'));
      expect(tester.getTopLeft(removed).dy, closeTo(roster.top, 2));
      expect(row.top, greaterThanOrEqualTo(count.bottom));
      expect(row.bottom, lessThanOrEqualTo(roster.bottom));
      controller.failApply = true;
      await _tap(tester, _apply);
      await _tap(tester, find.widgetWithText(FilledButton, 'Back to review'));
      final error = find.text('The lineup could not be saved.');
      expect(find.descendant(of: _roster, matching: error), findsOneWidget);
      expect(
        tester
            .getSemantics(error)
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isTrue,
      );
      await _tap(tester, shortcut);
      expect(
        tester.getRect(_key('review-channel-channel-42')).bottom,
        lessThanOrEqualTo(tester.getRect(_roster).bottom),
      );
      await _tap(tester, _openSearch);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(412, 915) * 3;
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_search).focusNode!.hasFocus, isFalse);
      expect(
        tester
            .getRect(_roster)
            .overlaps(tester.getRect(_key('review-channel-channel-42'))),
        isTrue,
      );
      await _tap(tester, _closeSearch);
      await changeMode('Add as new channels');
      expect(shortcut, findsNothing);
      expect(
        tester.widget<SetupReviewStep>(step).initialFilter,
        SetupReviewFilter.all,
      );
      await changeMode('Replace generated channels');
      await tester.ensureVisible(removed);
      await tester.pumpAndSettle();
      expect(tester.widget<HandheldFilterChip>(removed).selected, isFalse);
      expect(tester.widget<CheckboxListTile>(_consent).value, isFalse);
    },
  );

  _handheldTest('updated fields render on their own lines below facts', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    await tester.pumpWidget(_host(2, _ReviewFixture(search: 'updated')));
    await tester.pumpAndSettle();
    final row = _key('review-channel-channel-1');
    await tester.scrollUntilVisible(
      row,
      180,
      scrollable: find
          .descendant(of: _roster, matching: find.byType(Scrollable))
          .first,
    );
    Finder line(String text) => find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().startsWith(text),
      ),
    );
    expect(
      tester.getTopLeft(line('Name:')).dy,
      greaterThan(tester.getTopLeft(line('Library')).dy),
    );
    expect(
      tester.getTopLeft(line('Playback:')).dy,
      greaterThan(tester.getTopLeft(line('Name:')).dy),
    );
    expect(tester.takeException(), isNull);
  });
  _handheldTest('Configure choice sheet, touch expansion and Setup Back', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final controller = _SetupController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      UiFixture(controller: controller, profile: _handheld).build(),
    );
    await tester.pumpAndSettle();
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await _tap(tester, _key('scan-selected-libraries'));
    await expectHandheldReachable(tester, _key('scan-again-libraries'));
    await _tap(tester, _key('continue-ready-libraries'));
    await _tap(tester, _key('configure-section-2'));
    final limit = _key('rules-maximum');
    await _scrollConfig(tester, limit);
    await _tap(tester, limit);
    final sheet = find.byType(HandheldChoiceSheet<int>);
    final option = tester
        .widget<HandheldChoiceSheet<int>>(sheet)
        .choices
        .singleWhere((choice) => choice.value == 100);
    await _tap(
      tester,
      find.descendant(of: sheet, matching: find.text(option.label)),
    );
    expect(tester.widget<HandheldSelectField<int>>(limit).value, option.value);

    final order = find.byType(HandheldSelectField<ChannelOrder>);
    expect(order, findsOneWidget);
    await _scrollConfig(tester, order);
    await _tap(tester, order);
    await _tap(
      tester,
      find.descendant(
        of: find.byType(HandheldChoiceSheet<ChannelOrder>),
        matching: find.text('Grouped by type'),
      ),
    );
    expect(
      tester.widget<HandheldSelectField<ChannelOrder>>(order).value,
      ChannelOrder.grouped,
    );

    final arrow = find.byTooltip('Move later').first;
    await _scrollConfig(tester, arrow);
    await _checkTouchRegion(tester, arrow);
    await _tap(tester, arrow);
    await _tap(tester, _key('configure-section-1'));
    final block = _key('setup-playback-block');
    await _scrollConfig(tester, block);
    await _tap(tester, block);
    final specials = find.widgetWithText(
      CheckboxMenuButton,
      'Include specials',
    );
    await _scrollConfig(tester, specials);
    await _checkTouchRegion(tester, specials);
    await _tap(tester, specials);
    expect(tester.widget<CheckboxMenuButton>(specials).value, isTrue);

    await _tap(tester, _key('review-channels'));
    await back();
    expect(_key('review-channels'), findsOneWidget);
    await _tap(tester, find.byTooltip('Back to libraries').last);
    expect(_key('continue-ready-libraries'), findsOneWidget);
    await _tap(tester, _key('continue-ready-libraries'));
    await back();
    expect(_key('continue-ready-libraries'), findsOneWidget);
    await _tap(tester, _key('continue-ready-libraries'));
    await _tap(tester, _key('review-channels'));
    await _tap(tester, find.byTooltip('Back to configure').last);
    expect(_key('review-channels'), findsOneWidget);
    await _tap(tester, _key('review-channels'));
    controller.failApply = true;
    await _tap(tester, _apply);
    await expectHandheldReachable(
      tester,
      find.widgetWithText(FilledButton, 'Back to review'),
    );
    await back();
    expect(_apply, findsOneWidget);
    await back();
    await back();
    await _tap(tester, find.byTooltip('Cancel setup').last);
    expect(controller.cancelled, 1);
    await back();
    expect(controller.cancelled, 2);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _checkRecovery(
  WidgetTester tester,
  _SetupController controller,
) async {
  switch (controller.scanStatus) {
    case LibraryScanStatus.scanning:
      await _tap(tester, find.widgetWithText(TextButton, 'Cancel scan'));
      expect(controller.libraryScanStatus, LibraryScanStatus.cancelled);
    case LibraryScanStatus.transientFailure:
      await _tap(tester, _key('retry-failed-libraries'));
      expect(controller.retried, isTrue);
    case LibraryScanStatus.empty:
      await _tap(tester, _key('setup-switch-server'));
      expect(controller.switched, 1);
    default:
      throw StateError('Unexpected fixture status');
  }
}

void _handheldTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void _window(WidgetTester tester, Size size, double dpr) {
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = size * dpr;
  addTearDown(tester.view.reset);
}

Widget _host(double scale, Widget child) => MaterialApp(
  theme: LineupTheme.forName(
    LineupThemeName.emberSteel,
    formFactor: _handheld.formFactor,
  ),
  builder: (context, navigator) => DeviceProfileScope(
    profile: _handheld,
    child: MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: LineupCanvas(child: navigator!),
    ),
  ),
  home: child,
);

Future<void> _tap(WidgetTester tester, Finder control) async {
  await expectHandheldReachable(tester, control);
  await tester.tap(control);
  await tester.pumpAndSettle();
}

Future<void> _imeTap(WidgetTester tester, Finder field) async {
  tester.view.viewInsets = FakeViewPadding(
    bottom: 300 * tester.view.devicePixelRatio,
  );
  await tester.pumpAndSettle();
  await expectHandheldReachable(tester, field);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await tester.tapAt(tester.getCenter(field));
  await tester.pumpAndSettle();
  final editable = tester.widget<EditableText>(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  expect(editable.focusNode.hasFocus, isTrue);
}

void _checkTitleWords(WidgetTester tester) {
  final title = _key('handheld-page-bar-title');
  if (title.evaluate().isEmpty) return;
  expectHandheldWords(
    tester.renderObjectList<RenderParagraph>(
      find.descendant(of: title, matching: find.byType(RichText)),
    ),
  );
}

Future<void> _scrollConfig(WidgetTester tester, Finder control) async {
  final scrollable = find
      .descendant(
        of: _key('channel-configuration'),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(control, 160, scrollable: scrollable);
}

Future<void> _checkTouchRegion(WidgetTester tester, Finder control) async {
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  final region = find
      .ancestor(of: control, matching: find.byType(LineupTouchTarget))
      .first;
  expectHandheldTarget(tester, region, touch: true);
}

Future<void> _pumpSetup(
  WidgetTester tester,
  _SetupController controller, {
  required double scale,
}) async {
  await tester.pumpWidget(
    _host(
      scale,
      ListenableBuilder(
        listenable: controller,
        builder: (_, _) => UpstreamChannelSetupView(controller: controller),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _topRow(WidgetTester tester) {
  final viewport = tester.getRect(_roster);
  return find
      .byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('review-channel-');
      })
      .evaluate()
      .map((element) {
        final box = element.renderObject! as RenderBox;
        return (
          (element.widget.key! as ValueKey<String>).value,
          MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          ),
        );
      })
      .firstWhere(
        (row) =>
            row.$2.top < viewport.top + 3 && row.$2.bottom > viewport.top + 3,
      )
      .$1;
}

Channel _channel(int number, {bool updated = false}) => Channel(
  id: 'channel-$number',
  number: number,
  name: updated ? 'Test updated channel $number' : 'Test channel $number',
  builderKey: 'synthetic-$number',
  source: const ManualSource([]),
  playbackMode: updated ? PlaybackMode.sequential : PlaybackMode.shuffle,
  anchor: DateTime.utc(2026),
  shuffleSeed: number,
);

class _ReviewFixture extends StatelessWidget {
  const _ReviewFixture({this.search = '', this.count = 184});
  final String search;
  final int count;

  @override
  Widget build(BuildContext context) {
    final base = [for (var i = 1; i <= count; i++) _channel(i)];
    final review = SetupReview(
      base: base,
      plan: (
        channels: [_channel(1, updated: true), ...base.sublist(1, count - 1)],
        allocatedOriginals: count - 1,
        excludedOriginals: 0,
        allocatedExtras: 0,
        excludedExtras: 0,
        numberLimitExcluded: 0,
        existingSkipped: 0,
        unmatchedGenerated: const [],
        eligibleOriginalsByStrategy: const {},
        allocatedOriginalsByStrategy: const {},
        allocatedChannelsByStrategy: const {},
        truncated: false,
      ),
      mode: ChannelBuildMode.replace,
      strategyBySource: const {},
    );
    return Scaffold(
      body: SetupReviewStep(
        review: review,
        notice: null,
        removalConfirmed: false,
        sourceOrder: const [],
        sourceLabel: (_) => 'Library',
        initialFilter: SetupReviewFilter.all,
        initialSearch: search,
        onFilterChanged: (_) {},
        onSearchChanged: (_) {},
        isGeneratedSourceConfirmedGone: (_) => false,
        onBack: () {},
        onModeChanged: (_) {},
        onRemovalChanged: (_, _) {},
        onRemovalConfirmationChanged: (_) {},
        onApply: () {},
        onViewLineup: () {},
      ),
    );
  }
}

class _SetupController extends FixtureController {
  _SetupController({
    this.scanStatus = LibraryScanStatus.idle,
    this.missingSource = false,
    List<Channel>? channels,
  }) : super(
         scenario: LineupScenario(
           stage: SetupStage.channelSetup,
           channelSetupCanCancel: true,
           channels: channels ?? [_channel(100)],
           libraryScanStatus: scanStatus,
           libraries: scanStatus == LibraryScanStatus.empty
               ? const []
               : const [
                   PlexLibrary(
                     id: 'movies',
                     title: 'Movies',
                     type: PlexLibraryType.movie,
                   ),
                 ],
           availableMedia: [
             for (var i = 0; i < 8; i++)
               PlexMediaItem(
                 id: 'movie-$i',
                 title: 'Film $i',
                 type: 'movie',
                 duration: const Duration(minutes: 30),
                 libraryId: 'movies',
                 parts: [PlexMediaPart(path: '/parts/$i')],
                 genres: const ['Drama'],
               ),
           ],
         ),
       );

  final LibraryScanStatus scanStatus;
  final bool missingSource;
  @override
  bool isGeneratedSourceConfirmedGone(Channel channel) => missingSource;
  bool failApply = false;
  int applied = 0;
  int switched = 0;
  int cancelled = 0;
  bool retried = false;

  @override
  Set<String> get libraryScanRetryIds =>
      scanStatus == LibraryScanStatus.transientFailure && !retried
      ? const {'movies'}
      : const {};

  @override
  void cancelLibraryScan() {
    fixtureActor.reportScan(status: LibraryScanStatus.cancelled);
  }

  @override
  void cancelChannelSetup() => cancelled++;

  @override
  void showServers() => switched++;

  Set<String> ready = {};

  @override
  Set<String> get libraryScanReadyIds => ready;

  @override
  Future<bool> scanLibraries(
    Set<String> ids, {
    bool retryFailedOnly = false,
  }) async {
    retried = retryFailedOnly;
    ready = ids;
    fixtureActor.reportScan(status: LibraryScanStatus.complete);
    return false; // Keep Libraries open to exercise Continue.
  }

  @override
  Future<bool> commitLibraryScan(Set<String> readyIds) async {
    fixtureActor.publishInventory(selectedLibraryIds: readyIds);
    return true;
  }

  @override
  Future<ChannelPlanApplyResult> applyReviewedChannelPlan(
    List<Channel> planned, {
    required ChannelBuildMode mode,
    required List<Channel> expectedBase,
    Set<String> removeChannelIds = const {},
    ChannelOrder? channelOrder,
    Map<String, int> reviewedNumbers = const {},
  }) async {
    applied++;
    if (failApply) throw StateError('Synthetic failure');
    return ChannelPlanApplyResult.applied;
  }
}

class _MixedLibraries extends FixtureController {
  _MixedLibraries()
    : super(
        scenario: const LineupScenario(
          stage: SetupStage.channelSetup,
          libraryScanStatus: LibraryScanStatus.complete,
          selectedLibraryIds: {'movies', 'archive'},
          libraries: [
            PlexLibrary(
              id: 'movies',
              title: 'Movies',
              type: PlexLibraryType.movie,
            ),
            PlexLibrary(
              id: 'archive',
              title: 'Archive',
              type: PlexLibraryType.show,
            ),
          ],
          scanFacts: {
            'movies': LibraryScanFact(status: LibraryScanStatus.complete),
            'archive': LibraryScanFact(status: LibraryScanStatus.empty),
          },
        ),
      );

  @override
  Set<String> get libraryScanReadyIds => {'movies'};
}

class _TitledLibraries extends FixtureController {
  _TitledLibraries(String title)
    : super(
        scenario: LineupScenario(
          stage: SetupStage.channelSetup,
          libraryScanStatus: LibraryScanStatus.complete,
          selectedLibraryIds: const {'movies', 'tv'},
          libraries: [
            PlexLibrary(
              id: 'movies',
              title: title,
              type: PlexLibraryType.movie,
            ),
            const PlexLibrary(
              id: 'tv',
              title: 'Shows',
              type: PlexLibraryType.show,
            ),
          ],
          scanFacts: {
            for (final id in ['movies', 'tv'])
              id: const LibraryScanFact(
                status: LibraryScanStatus.complete,
                completedItems: 12,
              ),
          },
        ),
      );

  @override
  Set<String> get libraryScanReadyIds => {'movies', 'tv'};
}
