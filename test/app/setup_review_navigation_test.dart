import '../support/device_profile_test_support.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_setup/review_step.dart';
import 'package:lineup_desktop/app/setup_review.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_builder.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

void main() {
  testWidgets(
    'U-D1 TV 1.3 tab selection returns through search to readonly rows',
    (tester) async {
      final fixture = _Fixture()..review = _review(updated: 92);
      await fixture.pump(tester, scale: 1.3);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Setup review search',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      final tab = find.text('Unchanged 183');
      expect(Focus.of(tester.element(tab)).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(fixture.filter, SetupReviewFilter.unchanged);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Setup review search',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final row = _row(1);
      expect(_readNode(tester, row).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_primary(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_readNode(tester, row).hasPrimaryFocus, isTrue);
      expect(fixture.actions, 0);
    },
  );

  testWidgets('184 virtualized rows: first, middle, last region key counts', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.pump(tester);
    for (final number in [1, 92, 184]) {
      final row = _row(number);
      await _reveal(tester, row);
      _readNode(tester, row).requestFocus();
      await tester.pumpAndSettle();
      expect(
        find.text('Press right on any channel to jump here'),
        findsOneWidget,
      );
      final builtRows = find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'review-channel-',
                ),
          )
          .evaluate()
          .length;
      expect(
        builtRows,
        lessThan(184),
        reason: 'Must exercise the real lazy roster',
      );
      var right = 0;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      right++;
      await tester.pumpAndSettle();

      expect(
        find.text('Press right on any channel to jump here'),
        findsNothing,
      );
      expect(_primary(tester).hasPrimaryFocus, isTrue);
      // Move the viewport while in the footer: the remembered row can be
      // disposed by the real sliver, so Up must also rebuild and reveal it.
      _scroll(tester)
          .jumpTo(number == 184 ? 0 : _scroll(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_readNode(tester, row).hasPrimaryFocus, isTrue);
      final viewport = tester.getRect(
        find.byKey(const ValueKey('channel-setup-review-roster')),
      );
      final rect = tester.getRect(row);
      expect(rect.top, greaterThanOrEqualTo(viewport.top - 1));
      expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 1));
      debugPrint(
        'R1 row=$number right=$right up=1 builtRows=$builtRows rowRect=$rect viewport=$viewport',
      );

      if (number == 184) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(_back(tester).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(_readNode(tester, row).hasPrimaryFocus, isTrue);
      }
      expect(fixture.actions, 0);
    }
  });
  testWidgets(
    'disclosure, disabled primary, consent, recalculation and both footer returns',
    (tester) async {
      final fixture = _Fixture()
        ..review = _review(updated: 92, removed: true)
        ..filter = SetupReviewFilter.updated
        ..search = 'Test';
      await fixture.pump(tester);
      // Entry chooses the first nonempty tab even if an earlier view supplied
      // another category. Choose Updated explicitly before its disclosure path.
      await _reveal(tester, find.text('Removed 1'));
      final removedTab = find
          .ancestor(
            of: find.text('Removed 1'),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected != null,
            ),
          )
          .first;
      expect(tester.widget<Semantics>(removedTab).properties.selected, isTrue);
      await tester.tap(find.text('Updated 1'));
      await tester.pumpAndSettle();
      final row = _row(92);
      await _reveal(tester, row);
      final tile = find.descendant(
        of: row,
        matching: find.byType(ExpansionTile),
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(
        find.text('Name: Test channel 92 → Test updated channel 92'),
        findsOneWidget,
      );
      final node = _readNode(tester, row);
      node.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_back(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      expect(
        find.text('Name: Test channel 92 → Test updated channel 92'),
        findsOneWidget,
      );
      expect(fixture.confirmed, isFalse);
      expect(fixture.search, 'Test');
      expect(fixture.actions, 0);

      fixture.confirmed = true;
      await fixture.pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_primary(tester).hasPrimaryFocus, isTrue);
      // Footer horizontal navigation stays ordinary button traversal.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(_back(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_primary(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      fixture.notice = 'Updating review…';
      await fixture.pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_back(tester).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      expect(fixture.confirmed, isTrue);
      expect(fixture.search, 'Test');
      expect(fixture.filter, SetupReviewFilter.updated);
      expect(fixture.actions, 0);
    },
  );

  testWidgets(
    'filtered fallback uses original order, preceding tie, then Search',
    (tester) async {
      final fixture = _Fixture()..review = _review(updated: 92);
      await fixture.pump(tester);
      await _reveal(tester, _row(92));
      _readNode(tester, _row(92)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      fixture.filter = SetupReviewFilter.unchanged;
      await fixture.pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_readNode(tester, _row(91)).hasPrimaryFocus, isTrue);
      expect(fixture.filter, SetupReviewFilter.unchanged);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      fixture.search = 'no matches';
      await fixture.pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Setup review search',
      );
      expect(fixture.search, 'no matches');
      expect(fixture.actions, 0);
    },
  );

  testWidgets('no-memory Up traverses to last row; return memory is consumed', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.pump(tester);
    await _reveal(tester, _row(184));
    // Direct footer entry has no remembered row. Normal Up traversal must
    // select the last row, even when no row has ever owned focus.
    _back(tester).requestFocus();
    await tester.pumpAndSettle();
    expect(_back(tester).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_readNode(tester, _row(184)).hasPrimaryFocus, isTrue);

    await _reveal(tester, _row(92));
    _readNode(tester, _row(92)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_readNode(tester, _row(92)).hasPrimaryFocus, isTrue);
    await _reveal(tester, _row(184));
    _back(tester).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_readNode(tester, _row(184)).hasPrimaryFocus, isTrue);
    expect(fixture.actions, 0);
  });

  testWidgets('held Right and Up do not remember, reveal or refocus', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.pump(tester);
    await _reveal(tester, _row(92));
    final node = _readNode(tester, _row(92));
    node.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_primary(tester).hasPrimaryFocus, isTrue);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    final returnOffset = _scroll(tester).pixels;
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    expect(_scroll(tester).pixels, returnOffset);
    // Keep Up held, enter the footer again, and move the viewport. A repeat
    // must not start another return or run ordinary traversal.
    _back(tester).requestFocus();
    await tester.pumpAndSettle();
    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    final offset = _scroll(tester).pixels;
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_back(tester).hasPrimaryFocus, isTrue);
    expect(_scroll(tester).pixels, offset);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);

    await _reveal(tester, _row(92));
    final freshNode = _readNode(tester, _row(92));
    freshNode.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(freshNode.hasPrimaryFocus, isFalse);
    freshNode.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    freshNode
        .requestFocus(); // another path out of the footer clears the memory
    await tester.pumpAndSettle();
    final rowOffset = _scroll(tester).pixels;
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(freshNode.hasPrimaryFocus, isTrue);
    expect(_scroll(tester).pixels, rowOffset);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(fixture.actions, 0);
  });

  testWidgets(
    'leaving footer and new review clear memory; recalculation prunes scopes',
    (tester) async {
      final fixture = _Fixture();
      await fixture.pump(tester);
      await _reveal(tester, _row(92));
      final removedScope = _rowScope(tester, _row(92));
      _readNode(tester, _row(92)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('channel-setup-review-search'));
      await _reveal(tester, search);
      tester.widget<TextField>(search).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await _reveal(tester, _row(184));
      final retainedScope = _rowScope(tester, _row(184));
      _back(tester).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_readNode(tester, _row(184)).hasPrimaryFocus, isTrue);

      await _reveal(tester, _row(92));
      _readNode(tester, _row(92)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      fixture.review = _review(omit: 92);
      await fixture.pump(tester);
      expect(removedScope.context?.mounted, isNot(true));
      expect(() => removedScope.addListener(() {}), throwsFlutterError);
      await _reveal(tester, _row(184));
      expect(_rowScope(tester, _row(184)), same(retainedScope));
      _back(tester).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_readNode(tester, _row(184)).hasPrimaryFocus, isTrue);
      expect(fixture.actions, 0);
    },
  );

  testWidgets(
    'region moves skip ineligible targets and cancel obsolete reveals',
    (tester) async {
      final fixture = _Fixture();
      await fixture.pump(tester);
      await _reveal(tester, _row(92));
      _readNode(tester, _row(92)).requestFocus();
      await tester.pumpAndSettle();
      _primary(tester).canRequestFocus = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_back(tester).hasPrimaryFocus, isTrue);
      _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      // A return starts asynchronously; leaving the footer before its next frame
      // must prevent it from stealing focus or continuing to scroll.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      _back(tester).unfocus(disposition: UnfocusDisposition.scope);
      FocusManager.instance.applyFocusChangesIfNeeded();
      await tester.pumpAndSettle();
      expect(_footerFocused(tester), isFalse);
      expect(find.byKey(const ValueKey('review-footer-hint')), findsNothing);
      expect(fixture.actions, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Search editing and method/removal leaves keep Right; region movement does not activate',
    (tester) async {
      final fixture = _Fixture()..review = _review(updated: 92, removed: true);
      await fixture.pump(tester);
      final search = find.byKey(const ValueKey('channel-setup-review-search'));
      await tester.ensureVisible(search);
      await tester.tap(search);
      await tester.enterText(search, 'Test');
      await tester.pumpAndSettle();
      final editor = tester.widget<EditableText>(find.byType(EditableText));
      editor.controller.selection = const TextSelection.collapsed(offset: 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(editor.controller.selection.baseOffset, 2);
      expect(_footerFocused(tester), isFalse);
      final method = find.byKey(const ValueKey('review-build-method'));
      await _reveal(tester, method);
      await tester.tap(
        find.descendant(of: method, matching: find.text('Update and add')),
      );
      await tester.pumpAndSettle();
      final before = fixture.actions;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_footerFocused(tester), isFalse);
      expect(fixture.actions, before);
      final consent = find.byType(CheckboxListTile);
      await _reveal(tester, consent);
      await tester.tap(consent);
      await tester.pumpAndSettle();
      final afterConsent = fixture.actions;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_footerFocused(tester), isFalse);
      expect(fixture.actions, afterConsent);
    },
  );

  testWidgets(
    'filter fallback is nearest in original order and missing-source segments keep Right',
    (tester) async {
      final fixture = _Fixture()..review = _review(updated: 92, missing: true);
      await fixture.pump(tester);
      await _reveal(tester, _row(92));
      _readNode(tester, _row(92)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      fixture.filter = SetupReviewFilter.unchanged;
      await fixture.pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_readNode(tester, _row(91)).hasPrimaryFocus, isTrue);
      expect(fixture.filter, SetupReviewFilter.unchanged);
      final choice = find.byKey(
        const ValueKey('missing-source-choice-channel-1'),
      );
      await _reveal(tester, choice);
      await tester.tap(
        find.descendant(of: choice, matching: find.text('Keep')),
      );
      await tester.pumpAndSettle();
      final before = fixture.actions;
      final keep = find.descendant(of: choice, matching: find.text('Keep'));
      Focus.of(tester.element(keep)).requestFocus();
      await tester.pumpAndSettle();
      expect(_footerFocused(tester), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);

      await tester.pumpAndSettle();
      expect(_footerFocused(tester), isFalse);
      expect(fixture.actions, before);
      expect(fixture.filter, SetupReviewFilter.unchanged);
    },
  );

  for (final tv in [true, false]) {
    testWidgets('no-change Review copy and existing callback: tv=$tv', (
      tester,
    ) async {
      final fixture = _Fixture()..review = _review(unchanged: true);
      await fixture.pump(tester, tv: tv);
      expect(find.text(tv ? 'Open guide' : 'View lineup'), findsOneWidget);
      if (!tv) {
        expect(find.byKey(const ValueKey('review-footer-hint')), findsNothing);
      }
      await tester.tap(
        find.widgetWithText(FilledButton, tv ? 'Open guide' : 'View lineup'),
      );
      expect(fixture.actions, 1);
    });
  }

  for (final scale in [1.0, 1.3]) {
    for (final missing in [0, 1, 3, 20]) {
      for (final removing in [false, if (missing > 0) true]) {
        testWidgets('entry: Search has the focus in view, missing $missing, '
            'removing $removing, text $scale', (tester) async {
          final panels = _PanelFixture(missing: missing, removing: removing);
          await panels.pump(tester, scale: scale);
          expect(_place(), 'search');
          _expectInView(tester, _search);
          if (removing && missing <= 3) _expectInView(tester, _consent);
          expect(_consent, removing ? findsOneWidget : findsNothing);
          expect(_footerLine(tester), removing ? _confirmLine : _rightLine);
        });
      }
    }

    testWidgets('20 missing sources: the remote reaches everything both ways, '
        'text $scale', (tester) async {
      final panels = _PanelFixture(missing: 20, removing: true);
      await panels.pump(tester, scale: scale);
      final up = <String>[];
      final top = [
        for (var i = 0; i < 3; i++) 'method',
        for (var i = 1; i <= 20; i++) ...['source $i', 'source $i'],
        'consent',
        'Added 12',
        'Removed 20',
        'Updated 1',
        'Unchanged 5',
        'search',
      ];
      for (var i = top.length - 2; i >= 0; i--) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        _expectFocusInView(tester);
        up.add(_place());
      }
      // The consent comes right after the tabs.
      expect(up.take(5), [
        'Unchanged 5',
        'Updated 1',
        'Removed 20',
        'Added 12',
        'consent',
      ]);
      expect(up.reversed, top.take(top.length - 1));
      final down = [_place()];
      while (down.last != 'back' && down.length < 100) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        _expectFocusInView(tester);
        down.add(_place());
      }
      expect(down, [...top, for (var i = 1; i <= 12; i++) 'row $i', 'back']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_place(), 'row 12');
      expect(panels.applied, 0);
      expect(panels.confirmed, isFalse);
    });
  }

  testWidgets('held Down and Up pass both panels and stop at the ends', (
    tester,
  ) async {
    final panels = _PanelFixture(missing: 20, removing: true);
    await panels.pump(tester);
    Future<List<String>> hold(LogicalKeyboardKey key) async {
      final places = <String>[];
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        places.add(_place());
        await tester.sendKeyRepeatEvent(key);
      }
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      _expectFocusInView(tester);
      return places;
    }

    final up = await hold(LogicalKeyboardKey.arrowUp);
    expect(up, containsAllInOrder(['consent', 'source 20', 'source 1']));
    expect(_place(), 'method');
    final down = await hold(LogicalKeyboardKey.arrowDown);
    expect(
      down,
      containsAllInOrder([
        'source 1',
        'source 20',
        'consent',
        'search',
        'row 1',
        'row 12',
      ]),
    );
    expect(_place(), anyOf('back', 'primary'));
  });

  for (final mode in [ChannelBuildMode.merge, ChannelBuildMode.replace]) {
    testWidgets('the consent unlocks the primary action, mode ${mode.name}', (
      tester,
    ) async {
      final panels = _PanelFixture(missing: 3, removing: true, mode: mode);
      await panels.pump(tester);
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      Future<void> walk(LogicalKeyboardKey key, String place) =>
          _walk(tester, key, place);

      await walk(LogicalKeyboardKey.arrowDown, 'row 1');
      expect(_footerLine(tester), _confirmLine);
      await press(LogicalKeyboardKey.arrowRight);
      expect(_place(), 'back');
      expect(_footerLine(tester), _confirmLine);
      await press(LogicalKeyboardKey.arrowUp);
      expect(_place(), 'row 1');
      await walk(LogicalKeyboardKey.arrowUp, 'consent');
      _expectInView(tester, _consent);
      _expectInView(tester, find.textContaining('will be removed.'));
      await press(LogicalKeyboardKey.select);
      expect(panels.confirmed, isTrue);
      expect(_place(), 'consent');
      expect(_footerLine(tester), _rightLine);
      // Right is a shortcut to the footer on rows only.
      await press(LogicalKeyboardKey.arrowRight);
      expect(_place(), isNot(anyOf('back', 'primary')));
      expect(panels.confirmed, isTrue);
      await walk(LogicalKeyboardKey.arrowDown, 'row 1');
      await press(LogicalKeyboardKey.arrowRight);
      expect(_place(), 'primary');
      expect(_footerLine(tester), isNull);
      await press(LogicalKeyboardKey.arrowUp);
      expect(_place(), 'row 1');
      await press(LogicalKeyboardKey.arrowRight);
      await press(LogicalKeyboardKey.select);
      expect(panels.applied, 1);
    });
  }

  for (final recalculating in [false, true]) {
    testWidgets('a sideways press never leaves the footer, recalculating '
        '$recalculating', (tester) async {
      final panels = _PanelFixture(missing: 3, removing: true)
        ..notice = recalculating ? 'Updating review…' : null;
      await panels.pump(tester);
      Future<void> press(LogicalKeyboardKey key, [int repeats = 0]) async {
        await tester.sendKeyDownEvent(key);
        for (var i = 0; i < repeats; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.sendKeyRepeatEvent(key);
        }
        await tester.sendKeyUpEvent(key);
        await tester.pumpAndSettle();
      }

      Future<void> expectStays(String place) async {
        final offset = _scroll(tester).pixels;
        for (final repeats in [0, 5]) {
          await press(
            place == 'back'
                ? LogicalKeyboardKey.arrowLeft
                : LogicalKeyboardKey.arrowRight,
            repeats,
          );
          expect(_place(), place);
        }
        expect(_scroll(tester).pixels, offset);
      }

      // Apply is off: the page's neighbor, Keep, is far above the view.
      await _walk(tester, LogicalKeyboardKey.arrowDown, 'back');
      await expectStays('back');
      await press(LogicalKeyboardKey.arrowRight, 5);
      expect(_place(), 'back');
      expect(panels.review.removeSourceIds, hasLength(3));
      await _walk(tester, LogicalKeyboardKey.arrowUp, 'row 9');
      await press(LogicalKeyboardKey.arrowRight, 5);
      expect(_place(), 'back');
      await press(LogicalKeyboardKey.arrowRight);
      await press(LogicalKeyboardKey.arrowLeft);
      await press(LogicalKeyboardKey.arrowUp);
      expect(_place(), 'row 9');
      if (recalculating) return;
      // With both buttons on, the arrows move between them.
      await _walk(tester, LogicalKeyboardKey.arrowUp, 'consent');
      await press(LogicalKeyboardKey.select);
      await _walk(tester, LogicalKeyboardKey.arrowDown, 'row 1');
      await press(LogicalKeyboardKey.arrowRight, 5);
      expect(_place(), 'primary');
      await expectStays('primary');
      await press(LogicalKeyboardKey.arrowLeft);
      await expectStays('back');
      await press(LogicalKeyboardKey.arrowRight);
      expect(_place(), 'primary');
      await press(LogicalKeyboardKey.arrowUp);
      expect(_place(), 'row 1');
      expect(panels.applied, 0);
    });
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets('a tab reached sideways from the consent is in view, '
        'text $scale', (tester) async {
      final panels = _PanelFixture(missing: 3, removing: true);
      await panels.pump(tester, scale: scale);
      await _walk(tester, LogicalKeyboardKey.arrowUp, 'consent');
      // The consent at the lower edge leaves the tabs under it out of view.
      final scroll = _scroll(tester);
      final below =
          tester.getRect(_consent).bottom - tester.getRect(_roster).bottom;
      scroll.jumpTo(scroll.pixels + below);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(_place(), matches(r'^[A-Z][a-z]+ \d+$'));
      _expectFocusInView(tester);
    });
  }

  testWidgets('Remove brings the consent and Keep takes it away', (
    tester,
  ) async {
    final panels = _PanelFixture(missing: 1);
    await panels.pump(tester);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    expect(_footerLine(tester), _rightLine);
    await _walk(tester, LogicalKeyboardKey.arrowUp, 'source 1');
    await press(LogicalKeyboardKey.select);
    expect(panels.review.removeSourceIds, {'missing-1'});
    expect(_place(), 'source 1');
    expect(_footerLine(tester), _confirmLine);
    await press(LogicalKeyboardKey.arrowDown);
    expect(_place(), 'consent');
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.select);
    expect(panels.review.removeSourceIds, isEmpty);
    expect(_consent, findsNothing);
    expect(_footerLine(tester), _rightLine);
  });

  for (final (missing, scale) in [(1, 1.0), (3, 1.0), (20, 1.0), (3, 1.3)]) {
    testWidgets('Remove and Keep as the only change keep the focus, missing '
        '$missing, text $scale', (tester) async {
      final panels = _PanelFixture(missing: missing, onlyMissing: true);
      await panels.pump(tester, scale: scale);
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final heading = find.text('No changes needed.');
      for (final source in {missing, 1}) {
        final place = 'source $source';
        FocusNode on(String label) => Focus.of(
          tester.element(
            find.descendant(
              of: find.byKey(ValueKey('missing-source-choice-missing-$source')),
              matching: find.text(label),
            ),
          ),
        );
        expect(heading, findsOneWidget);
        await _walk(tester, LogicalKeyboardKey.arrowUp, place);
        final remove = on('Remove');
        expect(remove.hasPrimaryFocus, isTrue);
        await press(LogicalKeyboardKey.select);
        expect(panels.review.removeSourceIds, {'missing-$source'});
        expect(heading, findsNothing);
        expect(on('Remove').hasPrimaryFocus, isTrue);
        expect(on('Remove'), same(remove));
        _expectFocusInView(tester);
        for (var i = source; i < missing; i++) {
          await press(LogicalKeyboardKey.arrowDown);
          expect(_place(), 'source ${i + 1}');
          await press(LogicalKeyboardKey.arrowDown);
        }
        await press(LogicalKeyboardKey.arrowDown);
        expect(_place(), 'consent');
        await _walk(tester, LogicalKeyboardKey.arrowUp, place);
        await press(LogicalKeyboardKey.arrowUp);
        final keep = on('Keep');
        expect(keep.hasPrimaryFocus, isTrue);
        await press(LogicalKeyboardKey.select);
        expect(panels.review.removeSourceIds, isEmpty);
        expect(heading, findsOneWidget);
        expect(on('Keep').hasPrimaryFocus, isTrue);
        expect(on('Keep'), same(keep));
        _expectFocusInView(tester);
        await press(LogicalKeyboardKey.arrowDown);
        expect(on('Remove').hasPrimaryFocus, isTrue);
        _expectFocusInView(tester);
        await _walk(tester, LogicalKeyboardKey.arrowDown, 'search');
      }
    });
  }

  testWidgets('the footer asks for the consent only when nothing else is '
      'missing', (tester) async {
    final panels = _PanelFixture(missing: 1, removing: true)
      ..notice = 'Updating review…';
    await panels.pump(tester);
    expect(_footerLine(tester), _rightLine);
  });

  testWidgets('first setup keeps its hint and has neither panel', (
    tester,
  ) async {
    await _Fixture().pump(tester);
    expect(_place(), 'search');
    expect(_consent, findsNothing);
    expect(find.byKey(const ValueKey('source-not-found')), findsNothing);
    expect(_footerLine(tester), _rightLine);
  });

  for (final theme in LineupThemeName.values) {
    testWidgets('the arrow of a focused row is readable, ${theme.name}', (
      tester,
    ) async {
      final fixture = _Fixture()
        ..theme = theme
        ..review = _review(count: 3, updated: 1);
      await fixture.pump(tester);
      final row = _row(1);
      final arrow = find.descendant(of: row, matching: find.byType(Icon)).last;
      Color ink() => tester
          .widget<RichText>(
            find.descendant(of: arrow, matching: find.byType(RichText)),
          )
          .text
          .style!
          .color!;
      expect(tester.widget<Icon>(arrow).icon, Icons.expand_more);
      final resting = ink();
      await _walk(tester, LogicalKeyboardKey.arrowDown, 'row 1');
      final surface = tester
          .widgetList<DecoratedBox>(
            find.ancestor(of: row, matching: find.byType(DecoratedBox)),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((box) => box.color)
          .whereType<Color>()
          .first;
      final roles = LineupTheme.of(tester.element(_roster));
      expect(surface, roles.focusedSurface);
      expect(_contrast(ink(), surface), greaterThanOrEqualTo(3));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.textContaining('Name: '), findsOneWidget);
      expect(_contrast(ink(), surface), greaterThanOrEqualTo(3));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(ink(), resting);
    });
  }
}

const _confirmLine = 'Confirm the removals above to continue';
const _rightLine = 'Press right on any channel to jump here';

Finder get _search => find.byKey(const ValueKey('channel-setup-review-search'));
Finder get _consent =>
    find.byKey(const ValueKey('channel-setup-replace-confirmation'));

String? _footerLine(WidgetTester tester) {
  final line = find.byKey(const ValueKey('review-footer-hint'));
  return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
}

double _contrast(Color a, Color b) {
  final (first, second) = (a.computeLuminance(), b.computeLuminance());
  return first > second
      ? (first + .05) / (second + .05)
      : (second + .05) / (first + .05);
}

/// What the remote stands on, by its nearest known ancestor.
String _place() {
  final focus = FocusManager.instance.primaryFocus!;
  if (focus.debugLabel == 'Setup review search') return 'search';
  if (focus.debugLabel == 'Review primary') return 'primary';
  if (focus.debugLabel == 'Review Back to configure') return 'back';
  String? place;
  void read(Widget widget) {
    final key = widget.key;
    if (key is! ValueKey<String>) return;
    place = switch (key.value) {
      'channel-setup-replace-confirmation' => 'consent',
      'review-build-method' => 'method',
      final id when id.startsWith('missing-source-choice-missing-') =>
        'source ${id.split('-').last}',
      final id when id.startsWith('review-channel-channel-') =>
        'row ${id.split('-').last}',
      _ => null,
    };
  }

  final context = focus.context! as Element;
  read(context.widget);
  context.visitAncestorElements((element) {
    if (place == null) read(element.widget);
    return place == null;
  });
  if (place != null) return place!;
  // A row's focus stands around its content.
  void visit(Element element) {
    if (place != null) return;
    if (element.widget case Text(:final data?)) place = data;
    element.visitChildren(visit);
  }

  visit(context);
  return place ?? '$focus';
}

Future<void> _walk(
  WidgetTester tester,
  LogicalKeyboardKey key,
  String place,
) async {
  for (var i = 0; i < 60 && _place() != place; i++) {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }
  expect(_place(), place);
}

void _expectInView(WidgetTester tester, Finder finder) {
  final view = tester.getRect(_roster);
  final rect = tester.getRect(finder);
  expect(rect.top, greaterThanOrEqualTo(view.top - .5), reason: '$finder');
  expect(rect.bottom, lessThanOrEqualTo(view.bottom + .5), reason: '$finder');
}

void _expectFocusInView(WidgetTester tester) {
  if (_place() case 'back' || 'primary') return;
  final view = tester.getRect(_roster);
  final rect = FocusManager.instance.primaryFocus!.rect;
  expect(rect.top, greaterThanOrEqualTo(view.top - .5), reason: _place());
  expect(rect.bottom, lessThanOrEqualTo(view.bottom + .5), reason: _place());
}

/// Review in the room the TV page leaves it, with choices that take effect.
class _PanelFixture {
  _PanelFixture({
    required int missing,
    bool removing = false,
    bool onlyMissing = false,
    ChannelBuildMode mode = ChannelBuildMode.merge,
  }) {
    Channel channel(String id, int number, String name) => Channel(
      id: id,
      number: number,
      name: name,
      source: const ManualSource([]),
      builderKey: 'generated-$id',
      playbackMode: PlaybackMode.shuffle,
      anchor: DateTime.utc(2026),
      shuffleSeed: number,
    );
    final gone = [
      for (var i = 1; i <= missing; i++)
        channel('missing-$i', 100 + i, 'Missing channel $i'),
    ];
    final kept = [
      for (var i = 13; i <= 18; i++) channel('channel-$i', i, 'Channel $i'),
    ];
    review = SetupReview(
      base: [...kept, ...gone],
      plan: (
        channels: [
          if (!onlyMissing) ...[
            for (var i = 1; i <= 12; i++)
              channel('channel-$i', i, 'Channel $i'),
            channel('channel-13', 13, 'Renamed channel'),
          ],
          ...kept.skip(onlyMissing ? 0 : 1),
        ],
        allocatedOriginals: 18,
        excludedOriginals: 0,
        allocatedExtras: 0,
        excludedExtras: 0,
        numberLimitExcluded: 0,
        existingSkipped: 0,
        unmatchedGenerated: gone,
        eligibleOriginalsByStrategy: const {},
        allocatedOriginalsByStrategy: const {},
        allocatedChannelsByStrategy: const {},
        truncated: false,
      ),
      mode: mode,
      removeSourceIds: {
        if (removing)
          for (final channel in gone) channel.id,
      },
      strategyBySource: const {},
    );
  }

  late SetupReview review;
  String? notice;
  bool confirmed = false;
  int applied = 0;

  Future<void> pump(WidgetTester tester, {double scale = 1}) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profileFor(true).formFactor,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: DeviceProfileScope(
            profile: profileFor(true),
            child: LineupCanvas(child: child!),
          ),
        ),
        home: Scaffold(
          body: Padding(
            // The page's bar and heading stand above Review.
            padding: EdgeInsets.fromLTRB(48, 180 + 32 * scale, 48, 24),
            child: StatefulBuilder(
              builder: (context, setState) => SetupReviewStep(
                review: review,
                notice: notice,
                removalConfirmed: confirmed,
                sourceOrder: const [],
                sourceLabel: (_) => 'Library',
                initialFilter: SetupReviewFilter.all,
                initialSearch: '',
                onFilterChanged: (_) {},
                onSearchChanged: (_) {},
                isGeneratedSourceConfirmedGone: (_) => true,
                onBack: () {},
                onModeChanged: (_) {},
                onRemovalChanged: (id, remove) => setState(() {
                  review = review.withRemoval(id, remove);
                  confirmed = false;
                }),
                onRemovalConfirmationChanged: (value) =>
                    setState(() => confirmed = value),
                onApply: () => applied++,
                onViewLineup: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Finder _row(int number) =>
    find.byKey(ValueKey('review-channel-channel-$number'));
Finder get _roster => find.byKey(const ValueKey('channel-setup-review-roster'));
ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: _roster, matching: find.byType(Scrollable)).first,
    )
    .position;
Future<void> _reveal(WidgetTester tester, Finder row) async {
  _scroll(tester).jumpTo(0);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    row,
    500,
    maxScrolls: 80,
    scrollable: find
        .descendant(of: _roster, matching: find.byType(Scrollable))
        .first,
  );
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
}

FocusNode _readNode(WidgetTester tester, Finder row) => Focus.of(
  tester.element(find.descendant(of: row, matching: find.byType(Text)).first),
);
FocusNode _rowScope(WidgetTester tester, Finder row) => _readNode(tester, row)
    .ancestors
    .firstWhere((node) => node.debugLabel?.startsWith('Review row ') == true);
FocusNode _back(WidgetTester tester) => tester
    .widget<TextButton>(find.byKey(const ValueKey('back-to-configure')))
    .focusNode!;
FocusNode _primary(WidgetTester tester) => Focus.of(
  tester.element(
    find
        .descendant(of: find.byType(FilledButton), matching: find.byType(Text))
        .last,
  ),
);
bool _footerFocused(WidgetTester tester) =>
    _primary(tester).hasFocus ||
    Focus.of(tester.element(find.text('Back to channels'))).hasFocus;

class _Fixture {
  SetupReview review = _review();
  String search = '';
  SetupReviewFilter filter = SetupReviewFilter.all;
  String? notice;
  bool confirmed = false;
  int actions = 0;
  LineupThemeName theme = LineupThemeName.emberSteel;
  Future<void> pump(
    WidgetTester tester, {
    bool tv = true,
    double scale = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          theme,
          formFactor: profileFor(tv).formFactor,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: DeviceProfileScope(
            profile: profileFor(tv),
            child: LineupCanvas(child: child!),
          ),
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(40),
            child: SetupReviewStep(
              review: review,
              notice: notice,
              removalConfirmed: confirmed,
              sourceOrder: const [],
              sourceLabel: (_) => 'Library',
              initialFilter: filter,
              initialSearch: search,
              onFilterChanged: (value) => filter = value,
              onSearchChanged: (value) => search = value,
              isGeneratedSourceConfirmedGone: (channel) =>
                  channel.id == 'channel-1',
              onBack: () => actions++,
              onModeChanged: (_) => actions++,
              onRemovalChanged: (_, _) => actions++,
              onRemovalConfirmationChanged: (_) => actions++,
              onApply: () => actions++,
              onViewLineup: () => actions++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

SetupReview _review({
  int count = 184,
  int? updated,
  int? omit,
  int? moved,
  bool removed = false,
  bool unchanged = false,
  bool missing = false,
}) {
  Channel channel(int i, {bool before = false}) => Channel(
    id: 'channel-$i',
    number: moved == i && !before ? 999 : i,
    name: updated == i && !before
        ? 'Test updated channel $i'
        : 'Test channel $i',
    source: const ManualSource([]),
    builderKey: 'generated-$i',
    playbackMode: PlaybackMode.shuffle,
    anchor: DateTime.utc(2026),
    shuffleSeed: i,
  );
  final channels = [
    for (var i = 1; i <= count; i++)
      if (i != omit) channel(i),
  ];
  return SetupReview(
    base: updated != null || removed || unchanged
        ? [
            for (var i = 1; i <= count; i++)
              if (i != omit) channel(i, before: true),
            if (removed) channel(count + 1),
          ]
        : const [],
    plan: (
      channels: unchanged ? const [] : channels,
      allocatedOriginals: count,
      excludedOriginals: 0,
      allocatedExtras: 0,
      excludedExtras: 0,
      numberLimitExcluded: 0,
      existingSkipped: 0,
      unmatchedGenerated: missing ? [channel(1)] : const [],
      eligibleOriginalsByStrategy: const {},
      allocatedOriginalsByStrategy: const {},
      allocatedChannelsByStrategy: const {},
      truncated: false,
    ),
    mode: unchanged || missing
        ? ChannelBuildMode.merge
        : ChannelBuildMode.replace,
    strategyBySource: const {},
  );
}
