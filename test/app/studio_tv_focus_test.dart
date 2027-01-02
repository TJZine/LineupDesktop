import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/manual_rundown.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:lineup_desktop/ui/lineup_focus.dart';
import 'package:material_ui/material_ui.dart';

import '../support/ui_fixture.dart';

/// Every row of Studio that takes the focus on TV shows it. The tests press
/// the remote's keys only and read the colors from the painted page.
void main() {
  for (final (useDialog, filtered) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    _tv(
      'reordering a program keeps the row in view, dialog $useDialog, filtered $filtered',
      LineupThemeName.emberSteel,
      (page) async {
        final tester = page.tester;
        await page.open(
          _controller([
            _channel(
              1,
              'One',
              ManualSource([
                for (var i = 0; i < 25; i++) channelItemFor(_episode(i)),
              ]),
            ),
          ], extra: 19),
        );
        final row = _key('studio-rundown-item-0');
        final title = find.descendant(
          of: row,
          matching: find.text('Program 0'),
        );
        Future<void> activate(Finder label) async {
          Focus.of(tester.element(label)).requestFocus();
          await page.settle();
          await page.press(LogicalKeyboardKey.select);
        }

        if (filtered && !useDialog) {
          final search = _key('studio-rundown-search');
          await tester.enterText(search, 'Program 24');
          await page.settle();
          final last = _key('studio-rundown-item-24');
          await activate(
            find.descendant(
              of: last,
              matching: find.byIcon(Icons.arrow_upward),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(search).controller!.text, isEmpty);
          expect(
            page.focused(
              find.descendant(of: last, matching: find.text('Program 24')),
            ),
            isTrue,
          );
          page.expectFocusWhole();
          return;
        }
        await tester.ensureVisible(row);
        await page.settle();
        for (final down in [true, false]) {
          if (useDialog) {
            final search = _key('studio-rundown-search');
            if (down && filtered) {
              await tester.enterText(search, 'Program 0');
              await page.settle();
            }
            await activate(
              find.descendant(of: row, matching: find.text('Move to…')),
            );
            if (down) {
              await tester.enterText(_key('move-program-search'), 'Program 24');
              await page.settle();
              await activate(find.text('After'));
            }
            await activate(find.text('Move'));
            await tester.pumpAndSettle();
            expect(tester.widget<TextField>(search).controller!.text, isEmpty);
            expect(page.focused(title), isTrue);
            page.expectFocusWhole();
            expect(
              find.descendant(
                of: row,
                matching: find.textContaining(down ? '25 of 25' : '1 of 25'),
              ),
              findsWidgets,
            );
          } else {
            for (var step = 0; step < 24; step++) {
              await activate(
                find.descendant(
                  of: row,
                  matching: find.byIcon(
                    down ? Icons.arrow_downward : Icons.arrow_upward,
                  ),
                ),
              );
              expect(page.focused(title), isTrue);
              page.expectFocusWhole();
            }
          }
          await page.shoot();
          expect(page._surface(row), page.roles.focusedSurface);
        }
      },
      large: true,
      scale: 1.3,
    );
  }

  for (final theme in LineupThemeName.values) {
    _tv('switches and the Mini-marathons note show the focus', theme, (
      page,
    ) async {
      await page.open(_library(blockSize: 3));
      await page.toSpecials();
      await page.expectFilled(_key('studio-include-specials'));
      await page.open(_library());
      await page.walk(_down, find.text('Include watched items'));
      await page.expectFilled(_key('studio-filter-include-watched'));
      // Select still works the switch, and the row keeps its fill.
      await page.press(LogicalKeyboardKey.select);
      expect(
        page.tester
            .widget<SwitchListTile>(_key('studio-filter-include-watched'))
            .value,
        isFalse,
      );
      await page.expectFilled(_key('studio-filter-include-watched'));

      await page.open(_library(films: true));
      final note = _key('studio-mini-marathon-explanation');
      // Channel name, channel number, playback order and the note under it.
      await page.press(_down);
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.walk(
        _down,
        find.descendant(of: note, matching: find.byType(Text)),
      );
      await page.expectFilled(note);
    });

    _tv('filter criteria and values show the focus', theme, (page) async {
      await page.open(_library());
      await page.walk(_down, find.text('+ Filter'));
      await page.press(LogicalKeyboardKey.select);
      // The first criterion has the focus on entry.
      final first = _key('studio-filter-collection');
      final label = find.descendant(of: first, matching: find.byType(Text));
      expect(page.focused(label), isTrue);
      await page.expectFilled(first);
      await page.press(LogicalKeyboardKey.arrowUp);
      expect(page.focused(find.text('Back')), isTrue);
      await page.press(_down);
      expect(page.focused(label), isTrue);
      await page.press(_down);
      await page.press(LogicalKeyboardKey.select);
      await page.walk(_down, find.text('Comedy'));
      final row = find.widgetWithText(CheckboxListTile, 'Comedy');
      await page.expectFilled(row);
      await page.expectContrast(
        find.descendant(of: row, matching: find.byType(Checkbox)),
      );
      await page.press(LogicalKeyboardKey.select);
      expect(page.tester.widget<CheckboxListTile>(row).value, isTrue);
      await page.expectFilled(row);
    });

    for (final large in [false, true]) {
      _tv(
        'a filter chip and its remove icon show the focus apart'
        '${large ? ', large' : ''}',
        theme,
        (page) async {
          await page.open(_library(genre: 'Comedy'));
          final chip = _key('studio-applied-genre');
          final remove = find.descendant(
            of: chip,
            matching: find.byIcon(Icons.close),
          );
          final label = find.text('Genre: Comedy');
          final after = find.text('+ Filter');
          final place = page.tester.getRect(after).left;
          await page.walk(_down, remove);
          await page.expectChip(remove, filled: true, large: large);
          await page.expectChip(label, filled: false, large: large);
          await page.walk(LogicalKeyboardKey.arrowLeft, label);
          await page.expectChip(label, filled: true, large: large);
          await page.expectChip(remove, filled: true, large: false);
          // The focus moves nothing.
          expect(page.tester.getRect(after).left, place);
          await page.press(LogicalKeyboardKey.select);
          expect(_key('studio-filter-picker-genre'), findsOneWidget);
        },
        large: large,
      );
    }

    _tv('a library program and its Add button show the focus apart', theme, (
      page,
    ) async {
      await page.open(_handPicked(count: 1));
      await page.walk(
        _down,
        find.text('Channel programs · 1', findRichText: true),
      );
      await page.walk(
        LogicalKeyboardKey.arrowLeft,
        find.text('Browse library · 6', findRichText: true),
      );
      await page.press(LogicalKeyboardKey.select);
      final row = _key('studio-result-item-1');
      final add = find.descendant(
        of: row,
        matching: find.byType(OutlinedButton),
      );
      await page.walk(
        _down,
        find.descendant(of: row, matching: find.text('Program 1')),
      );
      await page.expectFilled(row);
      // The way back from the schedule preview reaches the button.
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.walk(
        LogicalKeyboardKey.arrowLeft,
        find.descendant(of: add, matching: find.text('Add')),
      );
      await page.expectOnlyButtonFilled(row, add);
      await page.press(LogicalKeyboardKey.arrowLeft);
      await page.expectFilled(row);
    });

    _tv('a library program shows the focus while selecting', theme, (
      page,
    ) async {
      await page.open(_handPicked(count: 1));
      await page.walk(
        _down,
        find.text('Channel programs · 1', findRichText: true),
      );
      await page.walk(
        LogicalKeyboardKey.arrowLeft,
        find.text('Browse library · 6', findRichText: true),
      );
      await page.press(LogicalKeyboardKey.select);
      await page.walk(LogicalKeyboardKey.arrowRight, find.text('Select'));
      await page.press(LogicalKeyboardKey.select);
      final row = _key('studio-result-item-1');
      final box = find.descendant(of: row, matching: find.byType(Checkbox));
      await page.walk(
        _down,
        find.descendant(of: row, matching: find.text('Program 1')),
      );
      await page.expectFilled(row);
      await page.expectContrast(box);
      await page.press(LogicalKeyboardKey.select);
      expect(page.tester.widget<Checkbox>(box).value, isTrue);
      await page.expectFilled(row);
      // The checkbox can take the focus too. It stands for the row. In this
      // layout no arrow leads to it.
      Focus.of(
        page.tester.element(
          find.descendant(of: box, matching: find.byType(CustomPaint)),
        ),
      ).requestFocus();
      await page.settle();
      await page.expectFilled(row);
    });

    _tv('a channel program and its buttons show the focus apart', theme, (
      page,
    ) async {
      await page.open(_handPicked());
      final row = _key('studio-rundown-item-0');
      await page.walk(
        _down,
        find.descendant(of: row, matching: find.text('Program 0')),
      );
      final move = find.descendant(
        of: row,
        matching: find.widgetWithText(TextButton, 'Move to…'),
      );
      final remove = find.descendant(
        of: row,
        matching: find.widgetWithIcon(IconButton, Icons.close),
      );
      await page.expectFilled(row);
      await page.expectContrast(
        find.descendant(of: remove, matching: find.byType(Icon)),
      );
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.press(LogicalKeyboardKey.arrowLeft);
      expect(
        page.focused(find.descendant(of: remove, matching: find.byType(Icon))),
        isTrue,
      );
      await page.expectOnlyButtonFilled(row, remove);
      await page.expectContrast(
        find.descendant(of: remove, matching: find.byType(Icon)),
      );
      await page.walk(
        LogicalKeyboardKey.arrowLeft,
        find.descendant(of: move, matching: find.text('Move to…')),
      );
      await page.expectOnlyButtonFilled(row, move);
    });

    _tv('a program in the Move dialog shows the focus', theme, (page) async {
      await page.open(_handPicked());
      final first = _key('studio-rundown-item-0');
      await page.walk(
        _down,
        find.descendant(of: first, matching: find.text('Program 0')),
      );
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.walk(
        LogicalKeyboardKey.arrowLeft,
        find.descendant(of: first, matching: find.text('Move to…')),
      );
      await page.press(LogicalKeyboardKey.select);
      for (final name in [
        'Program 3 · position 4', 'Program 2 · position 3',
        // The chosen one.
        'Program 1 · position 2',
      ]) {
        await page.walk(LogicalKeyboardKey.arrowUp, find.text(name));
        final row = find.widgetWithText(RadioListTile<ManualOccurrence>, name);
        await page.expectFilled(row);
        await page.expectContrast(
          find.descendant(
            of: row,
            matching: find.byType(Radio<ManualOccurrence>),
          ),
        );
      }
    });
  }

  _tv(
    'the large focus frame stays clear of the text',
    LineupThemeName.emberSteel,
    (page) async {
      for (final (text, id) in [
        ('Include specials', 'studio-include-specials'),
        ('Include watched items', 'studio-filter-include-watched'),
      ]) {
        if (id == 'studio-include-specials') {
          await page.open(_library(blockSize: 3));
          await page.toSpecials();
        } else {
          await page.open(_library());
          await page.walk(_down, find.text(text));
        }
        final row = page.tester.getRect(_key(id));
        final roles = page.roles;
        await page.shoot();
        expect(
          page.at(row.centerLeft + const Offset(.75, 0)),
          roles.focusBorder,
        );
        expect(page.at(row.centerLeft + const Offset(2.25, 0)), roles.onFocus);
        expect(
          page.tester.getRect(find.text(text)).left,
          greaterThanOrEqualTo(row.left + 3),
        );
      }
      // The Mini-marathons note has no room of its own above and below either.
      await page.open(_library(films: true));
      final note = _key('studio-mini-marathon-explanation');
      await page.press(_down);
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.press(LogicalKeyboardKey.arrowRight);
      await page.walk(
        _down,
        find.descendant(of: note, matching: find.byType(Text)),
      );
      final box = page.tester.getRect(
        find.ancestor(of: note, matching: find.byType(LineupRowSurface)),
      );
      final words = page.tester.getRect(
        find.descendant(of: note, matching: find.byType(RichText)),
      );
      for (final gap in [
        words.left - box.left,
        words.top - box.top,
        box.bottom - words.bottom,
      ]) {
        expect(gap, greaterThanOrEqualTo(3));
      }
    },
    large: true,
  );

  _tv(
    'a focused library program is whole in view',
    LineupThemeName.emberSteel,
    (page) async {
      await page.open(_handPicked(count: 1, extra: 20));
      await page.walk(
        _down,
        find.text('Channel programs · 1', findRichText: true),
      );
      await page.walk(
        LogicalKeyboardKey.arrowLeft,
        find.text('Browse library · 26', findRichText: true),
      );
      await page.press(LogicalKeyboardKey.select);
      for (final selecting in [false, true]) {
        if (selecting) {
          await page.walk(
            LogicalKeyboardKey.arrowUp,
            find.text('Channel programs · 1', findRichText: true),
          );
          await page.walk(LogicalKeyboardKey.arrowRight, find.text('Select'));
          await page.press(LogicalKeyboardKey.select);
        }
        Finder title(int i) => find.descendant(
          of: _key('studio-result-item-$i'),
          matching: find.text('Program $i'),
        );
        // The first row that isn't in the channel, a middle one, and back up.
        await page.walk(_down, title(1));
        page.expectWhole(1);
        for (var i = 2; i <= 10; i++) {
          await page.press(_down);
          expect(page.focused(title(i)), isTrue);
          page.expectWhole(i);
        }
        for (var i = 9; i >= 1; i--) {
          await page.press(LogicalKeyboardKey.arrowUp);
          expect(page.focused(title(i)), isTrue);
          page.expectWhole(i);
        }
      }
    },
  );

  for (final (use, dialog, keep) in [
    (true, 'Use the saved version?', 'Keep my draft'),
    (false, 'Replace the saved version?', 'Keep my draft open'),
  ]) {
    _tv('“$dialog” starts on $keep', LineupThemeName.emberSteel, (page) async {
      final controller = _library();
      await page.open(controller);
      await page.tester.enterText(_key('studio-name'), 'Mine');
      await page.settle();
      controller.fixtureActor.replaceChannels([
        _channel(1, 'Theirs', controller.channels.first.source, id: 'one'),
      ]);
      page.tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed!();
      await page.settle();
      expect(page.focused(find.text('Use saved version…')), isTrue);
      if (!use) {
        await page.press(LogicalKeyboardKey.arrowRight);
        expect(
          page.focused(find.text('Replace saved version with my draft…')),
          isTrue,
        );
      }
      await page.press(LogicalKeyboardKey.select);
      expect(find.text(dialog), findsOneWidget);
      expect(page.focused(find.text(keep)), isTrue);
      await page.expectFilled(find.widgetWithText(TextButton, keep));
      // Select changes nothing, and the draft is still there.
      await page.press(LogicalKeyboardKey.select);
      expect(find.text(dialog), findsNothing);
      expect(controller.channels.single.name, 'Theirs');
      expect(
        page.tester
            .widget<EditableText>(
              find.descendant(
                of: _key('studio-name'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'Mine',
      );
    });
  }

  for (final (scale, large, motion) in [
    (1.0, false, false),
    (1.0, false, true),
    (1.3, true, false),
  ]) {
    void whole(String what, Future<void> Function(_Page page) body) => _tv(
      '$what is whole in view, text $scale, motion $motion',
      LineupThemeName.emberSteel,
      body,
      scale: scale,
      large: large,
      motion: motion,
    );

    whole('a filter’s search field on opening', (page) async {
      // A filter under a long mix opens below the screen.
      await page.open(_mix());
      await page.walk(_down, find.text('Replace source'));
      await page.press(LogicalKeyboardKey.select);
      await page.press(LogicalKeyboardKey.select);
      await page.walk(_down, find.text('+ Filter'));
      await page.press(LogicalKeyboardKey.select);
      // The first criterion at the lower edge, as the remote reaches it.
      final first = _key('studio-filter-collection');
      expect(
        page.focused(find.descendant(of: first, matching: find.byType(Text))),
        isTrue,
      );
      await Scrollable.ensureVisible(page.tester.element(first), alignment: 1);
      await page.settle();
      await page.press(LogicalKeyboardKey.select);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Search filter values',
      );
      expect(page.tester.testTextInput.isVisible, isFalse);
      page.expectFocusWhole();
    });

    whole('playback order reached from Tune in', (page) async {
      // It can lie above the view.
      await page.open(_mix());
      final scroll = page.tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: _key('studio-scroll'),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      var reached = 0;
      for (var offset = 120.0; offset >= 0; offset -= 15) {
        Focus.of(page.tester.element(find.text('Tune in'))).requestFocus();
        scroll.jumpTo(offset.clamp(0, scroll.maxScrollExtent));
        await page.settle();
        await page.press(_down);
        page.expectFocusWhole();
        if (FocusManager.instance.primaryFocus!.context!
                .findAncestorWidgetOfExactType<
                  DropdownButtonFormField<PlaybackMode>
                >() !=
            null) {
          reached++;
        }
      }
      expect(scroll.maxScrollExtent, greaterThan(120));
      expect(reached, greaterThan(1));
    });

    whole('every program in the Move dialog', (page) async {
      await page.open(_handPicked(count: 6));
      final move = find.text('Move to…').first;
      await page.tester.ensureVisible(move);
      Focus.of(page.tester.element(move)).requestFocus();
      await page.settle();
      await page.press(LogicalKeyboardKey.select);
      Focus.of(page.tester.element(find.text('Cancel').last)).requestFocus();
      await page.settle();
      for (var i = 0; i < 6; i++) {
        await page.press(LogicalKeyboardKey.arrowUp);
        page.expectFocusWhole();
      }
    });
  }

  for (final (scale, large) in [(1.0, false), (1.3, true)]) {
    for (final removeUnavailable in [false, true]) {
      _tv(
        'the filter action stays in view after shrinking a long summary, '
        'remove unavailable $removeUnavailable, text $scale',
        LineupThemeName.emberSteel,
        (page) async {
          await page.open(
            _library(
              genres: [
                'Comedy',
                'Drama',
                for (var i = 0; i < 70; i++) 'Long retained genre number $i',
              ],
            ),
          );
          final more = find.text('Show all 72 genre values');
          Focus.of(page.tester.element(more)).requestFocus();
          await page.settle();
          await page.press(LogicalKeyboardKey.select);
          final label = find.descendant(
            of: _key('studio-applied-genre'),
            matching: find.textContaining('Genre: Comedy'),
          );
          Focus.of(page.tester.element(label)).requestFocus();
          await page.settle();
          await page.press(LogicalKeyboardKey.select);
          final action = find.text(
            removeUnavailable ? 'Remove 70 unavailable' : 'Clear selection',
          );
          Focus.of(page.tester.element(action)).requestFocus();
          await Scrollable.ensureVisible(
            page.tester.element(action),
            alignment: .1,
          );
          await page.settle();
          expect(page.focused(action), isTrue);
          page.expectFocusWhole();
          await page.press(LogicalKeyboardKey.select);
          expect(
            find.text(removeUnavailable ? '2 selected' : '0 selected'),
            findsOneWidget,
          );
          page.expectFocusWhole();
          expect(
            page.focused(
              find.text(removeUnavailable ? '2 selected' : '0 selected'),
            ),
            isTrue,
          );
        },
        scale: scale,
        large: large,
      );
    }

    _tv(
      'a filter opened under long values and closed again is in view, '
      'text $scale',
      LineupThemeName.emberSteel,
      (page) async {
        await page.open(
          _library(genres: [for (var i = 0; i < 60; i++) 'Unusual genre $i']),
        );
        final label = find.descendant(
          of: _key('studio-applied-genre'),
          matching: find.textContaining('Unusual genre 0'),
        );
        final more = find.text('Show all 60 genre values');
        Focus.of(page.tester.element(more)).requestFocus();
        await page.settle();
        await page.press(LogicalKeyboardKey.select);
        final add = find.text('+ Filter');
        final first = find.descendant(
          of: _key('studio-filter-collection'),
          matching: find.byType(Text),
        );
        Focus.of(page.tester.element(add)).requestFocus();
        for (final alignment in [0.0, 1.0]) {
          await Scrollable.ensureVisible(
            page.tester.element(add),
            alignment: alignment,
          );
          await page.settle();
          expect(page.focused(add), isTrue);
          await page.press(LogicalKeyboardKey.select);
          expect(page.focused(first), isTrue);
          page.expectFocusWhole();
          await page.press(LogicalKeyboardKey.escape);
          expect(page.focused(add), isTrue);
          page.expectFocusWhole();
          // The same from a filter's values.
          await page.press(LogicalKeyboardKey.select);
          await page.walk(_down, find.text('Genre'));
          await page.press(LogicalKeyboardKey.select);
          page.expectFocusWhole();
          await page.press(LogicalKeyboardKey.escape);
          expect(page.focused(label), isTrue);
          page.expectFocusWhole();
          Focus.of(page.tester.element(add)).requestFocus();
          await page.settle();
        }
      },
      scale: scale,
      large: large,
    );
  }

  _tv(
    'holding Select on the filter count switches views once',
    LineupThemeName.emberSteel,
    (page) async {
      await page.open(_library(genre: 'Drama'));
      Focus.of(page.tester.element(find.text('Genre: Drama'))).requestFocus();
      await page.settle();
      await page.press(LogicalKeyboardKey.select);
      await page.press(_down);
      await page.press(LogicalKeyboardKey.arrowUp);
      expect(page.focused(find.text('1 selected')), isTrue);
      await page.holdSelect(() => expect(find.text('Comedy'), findsNothing));
      await page.holdSelect(() => expect(find.text('Comedy'), findsOneWidget));
    },
  );

  _tv(
    'holding Select removes only one selected filter value',
    LineupThemeName.emberSteel,
    (page) async {
      await page.open(_library(genres: const ['Comedy', 'Drama', 'Westerns']));
      final label = find.descendant(
        of: _key('studio-applied-genre'),
        matching: find.textContaining('Genre: Comedy'),
      );
      Focus.of(page.tester.element(label)).requestFocus();
      await page.settle();
      await page.press(LogicalKeyboardKey.select);
      await page.press(_down);
      await page.press(LogicalKeyboardKey.arrowUp);
      expect(page.focused(find.text('3 selected')), isTrue);
      await page.press(LogicalKeyboardKey.select);
      await page.press(_down);
      expect(page.focused(find.text('Comedy')), isTrue);
      await page.holdSelect(() {
        expect(find.text('Comedy'), findsNothing);
        expect(find.text('2 selected'), findsOneWidget);
        expect(page.focused(find.text('Drama')), isTrue);
        expect(find.textContaining('Westerns'), findsWidgets);
      });
      await page.expectFilled(find.widgetWithText(CheckboxListTile, 'Drama'));
      await page.press(LogicalKeyboardKey.select);
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Drama'), findsNothing);
    },
  );

  for (final collections in [false, true]) {
    final expand = collections
        ? 'Show all selected collections'
        : 'Show all 60 genre values';
    final collapse = collections
        ? 'Show fewer collections'
        : 'Show fewer genre values';
    _tv(
      'holding Select acts once on $expand and $collapse',
      LineupThemeName.emberSteel,
      (page) async {
        await page.open(
          collections
              ? _library(collections: const ['One', 'Two', 'Three', 'Four'])
              : _library(
                  genres: [for (var i = 0; i < 60; i++) 'Unusual genre $i'],
                ),
        );
        Focus.of(page.tester.element(find.text(expand))).requestFocus();
        await page.settle();
        await page.holdSelect(
          () => expect(page.focused(find.text(collapse)), isTrue),
        );
        await page.holdSelect(
          () => expect(page.focused(find.text(expand)), isTrue),
        );
      },
    );
  }

  _tv(
    'the ordinary editor stays where it is when a filter opens',
    LineupThemeName.emberSteel,
    (page) async {
      await page.open(_library());
      await page.walk(_down, find.text('+ Filter'));
      await page.press(LogicalKeyboardKey.select);
      await page.walk(_down, find.text('Genre'));
      final scroll = page.tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: _key('studio-scroll'),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final before = scroll.pixels;
      await page.press(LogicalKeyboardKey.select);
      page.expectFocusWhole();
      expect(scroll.pixels, before);
    },
  );

  _tv(
    'a playlist’s other channel is not a stop, its button is',
    LineupThemeName.emberSteel,
    (page) async {
      await page.open(_playlist());
      final row = find.widgetWithText(ListTile, '2  Two');
      final open = find.widgetWithText(TextButton, 'Open channel');
      await page.walk(_down, find.text('Open channel'));
      await page.shoot();
      expect(
        page.at(page.tester.getRect(open).centerLeft + const Offset(4, 0)),
        page.roles.focusedSurface,
      );
      expect(
        page.at(page.tester.getRect(row).topLeft + const Offset(1, 1)),
        isNot(page.roles.focusedSurface),
      );
      await page.press(LogicalKeyboardKey.arrowLeft);
      expect(page.focused(find.text('2  Two')), isFalse);
    },
  );
}

const _down = LogicalKeyboardKey.arrowDown;

Finder _key(String key) => find.byKey(Key(key));

void _tv(
  String name,
  LineupThemeName theme,
  Future<void> Function(_Page page) body, {
  bool large = false,
  bool motion = false,
  double scale = 1,
}) => testWidgets('$name, ${theme.label}', (tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  try {
    await body(_Page(tester, theme, large, motion, scale));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
});

class _Page {
  _Page(this.tester, this.theme, this.large, this.motion, this.scale);

  static const _boundary = Key('painted-page');
  final WidgetTester tester;
  final LineupThemeName theme;
  final bool large;
  final bool motion;
  final double scale;
  late ByteData _pixels;
  late int _width;

  LineupThemeRoles get roles =>
      LineupTheme.of(tester.element(find.byType(ChannelStudioView)));

  Future<void> open(FixtureController controller) async {
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: LineupTheme.forName(
          theme,
          formFactor: FormFactor.tv,
          largeFocusIndicators: large,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: !motion,
            textScaler: TextScaler.linear(scale),
          ),
          child: DeviceProfileScope(
            profile: tvProfile,
            child: RepaintBoundary(
              key: _boundary,
              child: LineupCanvas(child: LineupFocusScope(child: child!)),
            ),
          ),
        ),
        home: Scaffold(
          body: ChannelStudioView(
            controller: controller,
            mode: ChannelStudioMode.editCustom,
            channel: controller.channels.first,
            onBack: (_) async {},
            onSaved: (_) {},
            onDuplicate: (_) {},
            onOpenGenerateLineup: () async {},
            onOpenChannel: (_) async {},
            onTune: (_) async => false,
            clock: () => DateTime.utc(2026, 1, 15, 3),
          ),
        ),
      ),
    );
    await settle();
  }

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle();
  }

  Future<void> holdSelect(VoidCallback check) async {
    const key = LogicalKeyboardKey.select;
    await tester.sendKeyDownEvent(key);
    await settle();
    check();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(key);
      await settle();
      check();
    }
    await tester.sendKeyUpEvent(key);
    await settle();
    check();
  }

  bool focused(Finder at) {
    if (at.evaluate().isEmpty) return false;
    FocusNode? node = Focus.of(at.evaluate().first);
    while (node != null && !node.canRequestFocus) {
      node = node.parent;
    }
    return node!.hasPrimaryFocus;
  }

  /// Presses [key] until the control at [target] has the focus.
  Future<void> walk(LogicalKeyboardKey key, Finder target) async {
    final path = <String?>[];
    for (var i = 0; i < 30; i++) {
      if (focused(target)) return;
      await press(key);
      path.add('${FocusManager.instance.primaryFocus?.debugLabel}');
    }
    fail('The remote did not reach $target: $path');
  }

  /// The switch is last in the row of the channel's name.
  Future<void> toSpecials() async {
    await press(_down);
    await walk(LogicalKeyboardKey.arrowRight, find.text('Include specials'));
  }

  /// What has the focus, in every scroll view around it.
  void expectFocusWhole() {
    final focus = FocusManager.instance.primaryFocus!;
    final box = focus.context!.findRenderObject()! as RenderBox;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    focus.context!.visitAncestorElements((element) {
      if (element.widget is Scrollable) {
        final view = element.findRenderObject()! as RenderBox;
        final bounds = MatrixUtils.transformRect(
          view.getTransformTo(null),
          Offset.zero & view.size,
        );
        expect(rect.top, greaterThanOrEqualTo(bounds.top - .01));
        expect(rect.bottom, lessThanOrEqualTo(bounds.bottom + .01));
      }
      return true;
    });
  }

  void expectWhole(int program) {
    final row = tester.getRect(_key('studio-result-item-$program'));
    for (final view in [_key('studio-results'), _key('studio-scroll')]) {
      final rect = tester.getRect(view);
      expect(row.top, greaterThanOrEqualTo(rect.top - .01), reason: '$program');
      expect(
        row.bottom,
        lessThanOrEqualTo(rect.bottom + .01),
        reason: '$program',
      );
    }
  }

  Future<void> shoot() async {
    final page = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_boundary),
    );
    await tester.runAsync(() async {
      final image = await page.toImage(pixelRatio: 2);
      _width = image.width;
      _pixels = (await image.toByteData())!;
      image.dispose();
    });
  }

  Color at(Offset point) {
    final i = ((point.dy * 2).floor() * _width + (point.dx * 2).floor()) * 4;
    return Color.fromARGB(
      255,
      _pixels.getUint8(i),
      _pixels.getUint8(i + 1),
      _pixels.getUint8(i + 2),
    );
  }

  /// The strongest contrast with the surface at [back] inside [box].
  double _strongest(Rect box, Color back) {
    var best = 1.0;
    for (var y = box.top + .5; y < box.bottom; y += .5) {
      for (var x = box.left + .5; x < box.right; x += .5) {
        best = math.max(best, _contrast(at(Offset(x, y)), back));
      }
    }
    return best;
  }

  /// Beside the content. A button's corners are round.
  Color _surface(Finder row) {
    final rect = tester.getRect(row);
    return at(
      tester.widget(row) is ButtonStyleButton
          ? rect.centerLeft + const Offset(3, 0)
          : rect.topLeft + const Offset(1, 1),
    );
  }

  /// [row] has the fill, and its words, its buttons' too, are readable on it.
  Future<void> expectFilled(Finder row) async {
    await shoot();
    final fill = roles.focusedSurface;
    expect(_surface(row), fill, reason: 'fill of $row');
    final words = find.descendant(
      of: row,
      matching: find.byType(RichText),
      matchRoot: true,
    );
    expect(words, findsWidgets);
    for (final word in words.evaluate()) {
      final box = word.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      // The first letters are enough, and a disabled button is exempt.
      final button = word.findAncestorWidgetOfExactType<IconButton>();
      if (button != null && button.onPressed == null) continue;
      expect(
        _strongest(
          Rect.fromLTWH(
            rect.left,
            rect.top,
            math.min(rect.width, 60),
            rect.height,
          ),
          fill,
        ),
        greaterThanOrEqualTo(4.5),
        reason: '${(word.widget as RichText).text.toPlainText()} on the fill',
      );
    }
  }

  /// [button] has the fill and [row], around it, hasn't.
  Future<void> expectOnlyButtonFilled(Finder row, Finder button) async {
    await shoot();
    expect(
      at(tester.getRect(button).centerLeft + const Offset(3, 0)),
      roles.focusedSurface,
      reason: 'fill of $button',
    );
    final surface = _surface(row);
    expect(
      _contrast(surface, roles.focusedSurface),
      greaterThan(3),
      reason: 'surface of $row',
    );
    final title = tester.getRect(
      find.descendant(of: row, matching: find.byType(RichText)).first,
    );
    expect(_strongest(title, surface), greaterThanOrEqualTo(4.5));
  }

  /// [part] of a chip, its words or its remove icon, on the fill or beside it.
  /// Both are pictures of their own shape, so the surface is read next to them.
  Future<void> expectChip(
    Finder part, {
    required bool filled,
    required bool large,
  }) async {
    await shoot();
    final rect = tester.getRect(part);
    final icon = tester.widget(part) is Icon;
    // The frame of the icon's own fill lies right beside the icon.
    final framed = filled && large && icon;
    final surface = framed
        ? roles.focusedSurface
        : at(rect.centerLeft - const Offset(1, 0));
    if (filled) {
      expect(surface, roles.focusedSurface, reason: 'fill at $part');
    } else {
      expect(_contrast(surface, roles.focusedSurface), greaterThan(3));
    }
    expect(_strongest(rect, surface), greaterThanOrEqualTo(icon ? 3 : 4.5));
    if (!filled || !large) return;
    final shape = icon
        ? rect.inflate(3)
        : tester.getRect(
            find
                .descendant(
                  of: find.byType(InputChip),
                  matching: find.byType(Material),
                )
                .first,
          );
    expect(at(shape.centerLeft + const Offset(.75, 0)), roles.focusBorder);
    expect(at(shape.centerLeft + const Offset(2.25, 0)), roles.onFocus);
  }

  /// The mark at [control] on the fill.
  Future<void> expectContrast(Finder control) async {
    await shoot();
    expect(
      _strongest(tester.getRect(control), roles.focusedSurface),
      greaterThanOrEqualTo(3),
      reason: '$control on the fill',
    );
  }
}

double _contrast(Color a, Color b) {
  final first = a.computeLuminance(), second = b.computeLuminance();
  return (math.max(first, second) + .05) / (math.min(first, second) + .05);
}

PlexMediaItem _episode(int i) => PlexMediaItem(
  id: 'item-$i',
  title: 'Program $i',
  type: 'episode',
  libraryId: 'tv',
  grandparentTitle: 'Show',
  grandparentRatingKey: 'show',
  seasonNumber: 1,
  episodeNumber: i + 1,
  duration: const Duration(minutes: 30),
  genres: const ['Drama', 'Comedy'],
  parts: [PlexMediaPart(path: '/p/$i')],
);

final _media = [
  for (var i = 0; i < 6; i++) _episode(i),
  PlexMediaItem(
    id: 'film',
    title: 'Film',
    type: 'movie',
    libraryId: 'movies',
    duration: const Duration(minutes: 90),
    parts: [PlexMediaPart(path: '/p/film')],
  ),
];

class _Controller extends FixtureController {
  _Controller({super.scenario});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      buildChannelSchedule(
        channel,
        resolveContent(
          channel.source,
          playableInventory.media,
          playableInventory.playlists,
        ),
      );
}

_Controller _controller(List<Channel> channels, {int extra = 0}) => _Controller(
  scenario: LineupScenario(
    stage: SetupStage.ready,
    availableMedia: [
      ..._media.where((m) => m.id != 'film' || channels.first.id == 'films'),
      for (var i = 6; i < 6 + extra; i++) _episode(i),
    ],
    availablePlaylists: [
      PlexPlaylist(id: 'p', title: 'Evening', items: _media.take(3).toList()),
    ],
    libraries: const [
      PlexLibrary(id: 'movies', title: 'Movies', type: PlexLibraryType.movie),
      PlexLibrary(id: 'tv', title: 'TV Shows', type: PlexLibraryType.show),
    ],
    selectedLibraryIds: const {'movies', 'tv'},
    libraryScanStatus: LibraryScanStatus.complete,
    channels: channels,
  ),
);

Channel _channel(
  int number,
  String name,
  ContentSource source, {
  int? blockSize,
  String? id,
}) => Channel(
  id: id ?? name,
  number: number,
  name: name,
  source: source,
  playbackMode: blockSize == null
      ? PlaybackMode.sequential
      : PlaybackMode.block,
  blockSize: blockSize,
  anchor: DateTime.utc(2026),
  shuffleSeed: number,
);

FixtureController _library({
  int? blockSize,
  bool films = false,
  String? genre,
  List<String> genres = const [],
  List<String> collections = const [],
}) => _controller([
  _channel(
    1,
    'One',
    LibrarySource(
      libraryId: films ? 'movies' : 'tv',
      libraryType: films ? PlexLibraryType.movie : PlexLibraryType.show,
      filters: {
        if (genre != null || genres.isNotEmpty)
          LibraryFilter.genre: [?genre, ...genres],
        if (collections.isNotEmpty) LibraryFilter.collection: collections,
      },
    ),
    blockSize: blockSize,
    id: films ? 'films' : 'one',
  ),
]);

FixtureController _handPicked({int count = 5, int extra = 0}) => _controller([
  _channel(
    1,
    'One',
    ManualSource([for (final item in _media.take(count)) channelItemFor(item)]),
  ),
], extra: extra);

FixtureController _mix() => _controller([
  _channel(
    1,
    'One',
    MixedSource(
      sources: [
        for (var i = 0; i < 20; i++)
          const LibrarySource(
            libraryId: 'tv',
            libraryType: PlexLibraryType.show,
          ),
      ],
    ),
    id: 'one',
  ),
]);

FixtureController _playlist() => _controller([
  _channel(1, 'One', const PlaylistSource('p')),
  _channel(2, 'Two', const PlaylistSource('p')),
]);
