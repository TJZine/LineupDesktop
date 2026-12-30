import 'dart:async';
import 'dart:ui' show CheckedState, SemanticsAction;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channels_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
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
final _directory = find.byKey(const PageStorageKey('channels-directory'));
final _search = _key('channels-search');
final _reorder = _key('channels-reorder-list');
final _moveSearch = _key('channels-move-search');
final _more = find.byTooltip('More channel actions');
final _move = find.byTooltip('Move Documentaries');
final _drag = _key('reorder-drag-channel-1');

void main() {
  _handheldTest(
    'compact facts retain a source prefix with the whole spoken line',
    (tester) async {
      _window(tester, const Size(360, 800), 3);
      await tester.runAsync(loadPinnedTestFonts);
      final fixture = _DirectoryFixture();
      const title = 'AReallyLongLibraryTitleThatCannotPossiblyFitInThisRow';
      fixture.controller.fixtureActor.replaceChannels([
        Channel(
          id: 'channel-2',
          number: 2,
          name: 'Test',
          source: const PlaylistSource(title),
          playbackMode: PlaybackMode.sequential,
          anchor: DateTime.utc(2026),
          shuffleSeed: 2,
        ),
      ]);
      await fixture.pump(tester, 1);
      final row = _key('channel-row-channel-2');
      final facts = find.descendant(
        of: row,
        matching: find.textContaining('AReally', findRichText: true),
      );
      final paragraph = tester.renderObject<RenderParagraph>(facts);
      expect(paragraph.text.toPlainText(), endsWith('…'));
      expect(paragraph.text.toPlainText(), isNot(contains('In order')));
      expect(paragraph.maxLines, 1);
      expect(
        tester.getSemantics(row).label,
        contains('$title · In order · Custom'),
      );
      expect(
        tester.getTopLeft(facts).dx,
        greaterThan(tester.getCenter(find.text('2', findRichText: true)).dx),
      );
      await fixture.pump(tester, 2);
      expect(
        tester.getSemantics(row).label,
        contains('$title · In order · Custom'),
      );
    },
  );

  _handheldTest(
    'short Channels reserves rows below search with playback, a failed save and the keyboard',
    (tester) async {
      final controller = await _playingDirectory(tester);
      controller.fail = true;
      final mini = _key('handheld-mini-player');
      void checkRoom() {
        expect(tester.takeException(), isNull);
        expect(tester.getRect(_directory).height, greaterThanOrEqualTo(47.99));
        expectHandheldTarget(tester, _search, touch: true);
      }

      checkRoom();
      final bar = find.byType(HandheldPageBar);
      final chips = find.byType(HandheldChipRow);
      expect(
        tester.getBottomLeft(bar).dy,
        lessThanOrEqualTo(tester.getTopLeft(_search).dy + .1),
      );
      expect(
        tester.getBottomLeft(_search).dy,
        lessThanOrEqualTo(tester.getTopLeft(chips).dy),
      );
      final position = _directoryPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(_search).dy,
        closeTo(tester.getTopLeft(_directory).dy, .1),
      );
      final actions = find.byTooltip('Actions for Channel 40');
      await _tap(tester, actions);
      await _tap(tester, find.text('Favorite'));
      checkRoom();
      final error = find.text('The favorite could not be saved.');
      expect(find.descendant(of: _directory, matching: error), findsOneWidget);
      expect(error.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(error).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(_search).dy),
      );
      expect(
        tester.getBottomLeft(error).dy,
        lessThanOrEqualTo(tester.getBottomLeft(_directory).dy),
      );
      await tester.tap(_search);
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      await tester.enterText(_search, 'Doc');
      for (final height in [240.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: height * 3);
        await tester.pumpAndSettle();
        expect(mini, findsNothing);
        expect(chips, findsNothing);
        expect(bar, findsNothing);
        expect(_directoryPosition(tester).context, same(position.context));
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editor),
        );
        expect(tester.testTextInput.isVisible, isTrue);
        expectHandheldTarget(tester, _search, touch: true);
        expect(find.byTooltip('Clear search').hitTestable(), findsOneWidget);
        if (height == 240) checkRoom();
      }
    },
  );

  for (final scale in [1.0, 2.0]) {
    _handheldTest(
      'typing in short Channels keeps the first visible row at text $scale',
      (tester) async {
        final controller = await _playingDirectory(tester, scale: scale);
        final position = _directoryPosition(tester);
        position.jumpTo(position.maxScrollExtent / 2);
        await tester.pumpAndSettle();
        // The first row in sight, and where it stands. The field covers the
        // rows only while it is pinned inside the list.
        (Key, double) first() {
          final pinned = find
              .descendant(of: _directory, matching: _search)
              .evaluate()
              .isNotEmpty;
          final top = pinned
              ? tester.getBottomLeft(_search).dy
              : tester.getTopLeft(_directory).dy;
          final row = find
              .byWidgetPredicate((widget) {
                final key = widget.key;
                return key is ValueKey<String> &&
                    key.value.startsWith('channel-row-');
              })
              .evaluate()
              .map((element) => find.byKey(element.widget.key!))
              .firstWhere((row) => tester.getBottomLeft(row).dy > top + 1);
          return (
            row.evaluate().single.widget.key!,
            tester.getTopLeft(row).dy - top,
          );
        }

        final (row, distance) = first();
        expect(row, isNot(const ValueKey('channel-row-channel-1')));
        void checkFirst() {
          final (key, now) = first();
          expect(key, row);
          expect(now, closeTo(distance, 1));
        }

        await tester.tap(_search);
        await tester.pumpAndSettle();
        checkFirst();
        for (final height in [120.0, 240.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height * 3);
          await tester.pumpAndSettle();
          checkFirst();
        }
        // A failure that arrives late takes its place above the rows.
        controller.fail = true;
        final actions = find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              (widget.tooltip ?? '').startsWith('Actions for'),
        );
        await tester.tap(actions.hitTestable().first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorite'));
        await tester.drag(_directory, const Offset(0, -8), warnIfMissed: false);
        await tester.pumpAndSettle();
        // Rows kept in place can leave the notice above the visible part.
        final error = find.text(
          'The favorite could not be saved.',
          skipOffstage: false,
        );
        expect(error, findsOneWidget);
        await tester.tap(_search);
        tester.view.viewInsets = const FakeViewPadding(bottom: 720);
        await tester.pumpAndSettle();
        expect(error, findsNothing);
        final viewport = tester.getRect(_directory);
        final (visible, _) = first();
        expect(
          tester.getTopLeft(find.byKey(visible)).dy,
          lessThan(viewport.bottom - 24),
        );
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(error, findsOneWidget);
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    for (final offset in [0.0, 100.0]) {
      _handheldTest(
        'the keyboard keeps the first channel and then the title from offset $offset at text $scale',
        (tester) async {
          await _playingDirectory(tester, scale: scale);
          final position = _directoryPosition(tester);
          position.jumpTo(offset);
          await tester.pumpAndSettle();
          final first = _key('channel-row-channel-1');
          await tester.tap(_search);
          tester.view.viewInsets = const FakeViewPadding(bottom: 720);
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(first).dy,
            closeTo(tester.getBottomLeft(_search).dy, 1),
          );
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(_directoryPosition(tester).pixels, closeTo(0, .1));
          expect(_more.hitTestable(), findsOneWidget);
          // One result is shorter than the controls that come back.
          await tester.enterText(_search, 'Channel 40');
          tester.view.viewInsets = const FakeViewPadding(bottom: 720);
          await tester.pumpAndSettle();
          tester.view.resetViewInsets();
          await tester.pump();
          final now = _directoryPosition(tester);
          expect(now.pixels, inInclusiveRange(0, now.maxScrollExtent + .1));
        },
      );
    }
  }

  _handheldTest('adding Favorites leaves keyboard focus on the Custom filter', (
    tester,
  ) async {
    _window(tester, const Size(690, 840), 2);
    final fixture = _DirectoryFixture();
    await fixture.pump(tester, 1);
    final custom = find.text('Custom (1)');
    Focus.of(tester.element(custom)).requestFocus();
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    await fixture.controller.setFavorite('channel-1', true);
    await tester.pumpAndSettle();
    expect(find.text('Favorites (1)'), findsOneWidget);
    expect(Focus.of(tester.element(custom)), same(focus));
    expect(focus!.hasPrimaryFocus, isTrue);
  });

  _handheldTest('another chip or search starts the list at its first row', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = _DirectoryFixture(count: 40);
    await fixture.pump(tester, 1);
    final position = _directoryPosition(tester);
    final chips = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(HandheldChipRow),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final sideways = chips.maxScrollExtent / 2;
    expect(sideways, greaterThan(0));
    chips.jumpTo(sideways);
    void scrollDown() => position.jumpTo(400);
    void expectFirst(int number) {
      expect(position.pixels, 0);
      expect(
        tester.getTopLeft(_key('channel-row-channel-$number')).dy,
        closeTo(tester.getTopLeft(_directory).dy, .5),
      );
    }

    scrollDown();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom (38)'));
    await tester.pumpAndSettle();
    expectFirst(2);
    expect(chips.pixels, sideways);
    scrollDown();
    await tester.pumpAndSettle();
    // The chosen chip changes nothing.
    await tester.tap(find.text('Custom (38)'));
    await tester.pumpAndSettle();
    expect(position.pixels, 400);
    await tester.enterText(_search, 'Channel');
    await tester.pumpAndSettle();
    expectFirst(4);
  });

  for (final interruption in ['chip', 'search']) {
    _handheldTest(
      'a short directory shows its first row after a $interruption',
      (tester) async {
        await _playingDirectory(tester, scale: 1);
        final position = _directoryPosition(tester);
        position.jumpTo(600);
        await tester.pumpAndSettle();
        if (interruption == 'chip') {
          // Out of sight for a finger, but not for a keyboard or a reader.
          tester
              .widgetList<HandheldFilterChip>(
                find.byType(HandheldFilterChip, skipOffstage: false),
              )
              .firstWhere((chip) => chip.label == 'Custom')
              .onSelected!();
        } else {
          await tester.enterText(_search, 'Channel');
        }
        await tester.pumpAndSettle();
        final first = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('channel-row-'),
        );
        expect(
          tester.getTopLeft(first.first).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(_search).dy - .5),
        );
      },
    );
  }

  _handheldTest('the chip strip stores its own offset in a short directory', (
    tester,
  ) async {
    await _playingDirectory(tester);
    final vertical = _directoryPosition(tester);
    final horizontal = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(HandheldChipRow),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final ctx = vertical.context.storageContext;
    final storage = PageStorage.of(ctx);
    storage.writeState(ctx, 500.0);
    storage.writeState(horizontal.context.storageContext, 30.0);
    expect(storage.readState(ctx), 500.0);
    expect(storage.readState(horizontal.context.storageContext), 30.0);
  });

  for (final short in [false, true]) {
    for (final selection in [false, true]) {
      _handheldTest(
        'failed deletion is visible from the end, selection=$selection short=$short',
        (tester) async {
          if (short) {
            (await _playingDirectory(tester)).fail = true;
          } else {
            _window(tester, const Size(412, 915), 2);
            await tester.runAsync(loadPinnedTestFonts);
            final fixture = _DirectoryFixture(count: 40);
            fixture.controller.fail = true;
            await fixture.pump(tester, 1);
          }
          final position = _directoryPosition(tester);
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();
          if (selection) {
            await tester.longPress(
              _key('channel-row-channel-40').hitTestable(),
            );
            await tester.pumpAndSettle();
            if (short) {
              _directoryPosition(tester).jumpTo(0);
              await tester.pumpAndSettle();
            }
            await _tap(tester, find.byTooltip('Delete selected'));
          } else {
            await _tap(tester, find.byTooltip('Actions for Channel 40'));
            await _tap(tester, find.text('Delete…'));
          }
          final before = _directoryPosition(tester).pixels;
          final invoker = selection || short
              ? null
              : tester
                    .widget<IconButton>(
                      find.widgetWithIcon(IconButton, Icons.adaptive.more).last,
                    )
                    .focusNode;
          await _tap(
            tester,
            find.widgetWithText(
              FilledButton,
              selection ? 'Delete 1 channel' : 'Delete channel',
            ),
          );
          final error = find.textContaining('could not be deleted.');
          expect(error.hitTestable(), findsOneWidget);
          final bounds = tester.getRect(error);
          if (short) {
            expect(
              bounds.top,
              greaterThanOrEqualTo(tester.getBottomLeft(_search).dy),
            );
            expect(
              bounds.bottom,
              lessThanOrEqualTo(tester.getBottomLeft(_directory).dy),
            );
          } else {
            expect(
              bounds.top,
              greaterThanOrEqualTo(tester.getBottomLeft(_directory).dy),
            );
            expect(_directoryPosition(tester).pixels, closeTo(before, 1));
            if (!selection) expect(invoker!.hasPrimaryFocus, isTrue);
          }
        },
      );
    }
  }

  for (final interruption in ['drag', 'reorder', 'another action']) {
    _handheldTest('late favorite failure cannot scroll after $interruption', (
      tester,
    ) async {
      final controller = await _playingDirectory(tester);
      controller.pending = Completer<void>();
      final position = _directoryPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Actions for Channel 40'));
      await _tap(tester, find.text('Favorite'));
      switch (interruption) {
        case 'drag':
          await tester.dragFrom(
            tester.getBottomLeft(_directory) + const Offset(150, -80),
            const Offset(0, 65),
          );
          await tester.pumpAndSettle();
        case 'reorder':
          _directoryPosition(tester).jumpTo(0);
          await tester.pumpAndSettle();
          await _startReorder(tester);
          await tester.drag(_reorder, const Offset(0, -500));
          await tester.pumpAndSettle();
        default:
          await _tap(tester, find.byTooltip('Actions for Channel 40'));
          await _back(tester);
      }
      final scroll = interruption == 'reorder'
          ? tester
                .widget<ReorderableListView>(_reorder)
                .scrollController!
                .position
          : _directoryPosition(tester);
      final offset = scroll.pixels;
      expect(offset, greaterThan(100));
      // The notice goes above the rows, so compare what is in sight.
      final row = interruption == 'reorder'
          ? null
          : find.byKey(
              find
                  .byWidgetPredicate((widget) {
                    final key = widget.key;
                    return key is ValueKey<String> &&
                        key.value.startsWith('channel-row-');
                  })
                  .hitTestable()
                  .evaluate()
                  .last
                  .widget
                  .key!,
            );
      final top = row == null ? null : tester.getTopLeft(row).dy;
      controller.pending!.completeError(StateError('save failed'));
      await tester.pumpAndSettle();
      if (row == null) {
        expect(scroll.pixels, closeTo(offset, 1));
      } else {
        expect(tester.getTopLeft(row).dy, closeTo(top!, 1));
      }
    });
  }

  for (final (size, dpr) in _windows) {
    for (final scale in [1.0, 1.3, 2.0]) {
      _handheldTest('Channels ${size.width}×${size.height} @$dpr text $scale', (
        tester,
      ) async {
        _window(tester, size, dpr);
        await tester.runAsync(loadPinnedTestFonts);
        final fixture = _DirectoryFixture();
        await fixture.pump(tester, scale);
        final stacked = size.width != 1280 || scale == 2;
        expect(
          find.byType(HandheldPageBar),
          stacked ? findsOneWidget : findsNothing,
        );
        if (stacked) {
          final header = tester
              .widget<ChannelsView>(find.byType(ChannelsView))
              .showNavigationMenu;
          expect(
            find.descendant(
              of: find.byType(HandheldPageBar),
              matching: find.byType(Image),
            ),
            header ? findsNothing : findsOneWidget,
          );
          expect(
            tester.getRect(find.byType(HandheldChipRow)).left,
            closeTo(tester.getRect(_search).left, 0.1),
          );
        }
        await _imeTap(tester, _search);
        await _dismissIme(tester);
        if (stacked) {
          await tester.enterText(_search, 'Late Night');
          await tester.pumpAndSettle();
          expect(_key('channel-row-channel-1'), findsNothing);
          await _tap(tester, find.byTooltip('Clear search'), touch: true);
          await _dismissIme(tester);
        }
        if (!stacked) {
          await expectHandheldReachable(
            tester,
            find.text('Add a custom channel'),
          );
          await _tap(
            tester,
            find.byTooltip('Actions for Documentaries'),
            touch: true,
          );
          for (final label in ['Duplicate as custom', 'Delete…']) {
            final item = find.ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate(
                (widget) => widget is PopupMenuItem,
              ),
            );
            await expectHandheldReachable(tester, item, touch: true);
          }
          await _tap(tester, find.text('Delete…'));
          for (final label in ['Cancel', 'Delete channel']) {
            await expectHandheldReachable(
              tester,
              find
                  .ancestor(
                    of: find.text(label).last,
                    matching: find.byType(LineupTouchTarget),
                  )
                  .last,
              touch: true,
            );
          }
          await _tap(tester, find.widgetWithText(TextButton, 'Cancel'));
          await _tap(tester, find.text('Reorder channels'));
          await _tap(
            tester,
            find.widgetWithText(TextButton, 'Move to…').first,
            touch: true,
          );
          await expectHandheldReachable(
            tester,
            find.widgetWithText(TextField, 'Search channels'),
          );
          Finder moveAction(String label) => find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(TextButton, label),
          );
          for (final label in ['Before', 'After', 'Cancel']) {
            await expectHandheldReachable(
              tester,
              moveAction(label).first,
              touch: true,
            );
          }
          await _tap(tester, moveAction('Cancel'));
          await expectHandheldReachable(tester, find.text('Cancel'));
          expect(tester.takeException(), isNull);
          return;
        }
        _checkWords(tester);
        await expectHandheldReachable(
          tester,
          find.byTooltip('Add a custom channel'),
          touch: true,
        );
        final first = _key('channel-row-channel-1');
        await _tap(
          tester,
          find.byTooltip('Actions for Documentaries'),
          touch: true,
        );
        expect(find.text('Duplicate as custom'), findsOneWidget);
        await _back(tester);
        await expectHandheldReachable(tester, first);
        await tester.longPress(first);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        _checkWords(tester);
        await _tap(
          tester,
          find.text('Select all'),
          touch: true,
          target: find.widgetWithText(TextButton, 'Select all'),
        );
        expect(find.text('3 selected'), findsOneWidget);
        await _tap(tester, find.byTooltip('Delete selected'), touch: true);
        await expectHandheldReachable(
          tester,
          find.ancestor(
            of: find.widgetWithText(FilledButton, 'Delete 3 channels'),
            matching: find.byType(LineupTouchTarget),
          ),
          touch: true,
        );
        await _back(tester);
        await _tap(
          tester,
          find.byTooltip('Cancel selection').last,
          touch: true,
        );
        await _startReorder(tester);
        _checkWords(tester);
        await expectHandheldReachable(tester, _drag, touch: true);
        await _tap(tester, _move, touch: true);
        await _tap(tester, find.text('Move down'));
        final semantics = tester.ensureSemantics();
        expect(
          find.bySemanticsLabel('Channel 1, will become 2'),
          findsOneWidget,
        );
        semantics.dispose();
        await expectHandheldReachable(
          tester,
          find.widgetWithText(FilledButton, 'Save'),
          touch: true,
        );
        await _tap(tester, _move, touch: true);
        await _tap(tester, find.text('Move to…'));
        _checkWords(tester);
        final moveTitle = find.ancestor(
          of: _moveSearch,
          matching: find.byType(Material),
        );
        final heading = find.descendant(
          of: moveTitle.first,
          matching: _key('handheld-page-bar-title'),
        );
        if (heading.evaluate().isNotEmpty) {
          expect(
            tester.getTopLeft(heading).dx,
            closeTo(tester.getTopLeft(_moveSearch).dx, .1),
          );
        }
        await _imeTap(tester, _moveSearch);
        await _tap(
          tester,
          find.widgetWithText(TextButton, 'Cancel'),
          touch: true,
        );
        await _dismissIme(tester);
        expect(_moveSearch, findsNothing);
        expect(_reorder, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  _handheldTest('selection row exposes one labeled checked action', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2.625);
    final semantics = tester.ensureSemantics();
    try {
      await _DirectoryFixture().pump(tester, 1);
      final row = _key('channel-row-channel-1');
      await tester.longPress(row);
      await tester.pumpAndSettle();
      final node = tester.getSemantics(row);
      expect(node.label, contains('Documentaries'));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      final childActions = <SemanticsNode>[];
      void inspect(SemanticsNode parent) {
        parent.visitChildren((child) {
          if (child.getSemanticsData().hasAction(SemanticsAction.tap)) {
            childActions.add(child);
          }
          inspect(child);
          return true;
        });
      }

      inspect(node);
      expect(childActions, isEmpty);
      expect(
        node.getSemanticsData().flagsCollection.isChecked,
        CheckedState.isTrue,
      );
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(row).getSemanticsData().flagsCollection.isChecked,
        CheckedState.isFalse,
      );
    } finally {
      semantics.dispose();
    }
  });

  for (final scale in [1.0, 1.3]) {
    for (final keyboard in [200.0, 300.0]) {
      _handheldTest('short Move sheet at text $scale with $keyboard dp IME', (
        tester,
      ) async {
        _window(tester, const Size(915, 412), 2.625);
        await tester.runAsync(loadPinnedTestFonts);
        await _DirectoryFixture().pump(tester, scale);
        await _startReorder(tester);
        await _tap(tester, _move);
        await _tap(tester, find.text('Move to…'));
        final editable = find.descendant(
          of: _moveSearch,
          matching: find.byType(EditableText),
        );
        await tester.showKeyboard(_moveSearch);
        final editing = tester.state<EditableTextState>(editable);
        expect(tester.testTextInput.isVisible, isTrue);
        tester.view.viewInsets = FakeViewPadding(
          bottom: keyboard * tester.view.devicePixelRatio,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.state<EditableTextState>(editable), same(editing));
        expect(tester.testTextInput.isVisible, isTrue);
        expectHandheldTarget(tester, _moveSearch);
        final cancel = find.widgetWithText(TextButton, 'Cancel');
        expectHandheldTarget(tester, cancel, touch: true);
        expect(
          tester.getCenter(cancel).dy,
          closeTo(tester.getCenter(_moveSearch).dy, 1),
        );
        expect(
          find.text('Late Night News', findRichText: true).hitTestable(),
          findsOneWidget,
        );
        await tester.tap(_moveSearch);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: _moveSearch,
                  matching: find.byType(EditableText),
                ),
              )
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(_moveSearch, findsNothing);
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
      });
    }
  }

  _handheldTest(
    'touch drag, Move up/down/to and confirmed delete reach the controller',
    (tester) async {
      _window(tester, const Size(412, 915), 2.625);
      await tester.runAsync(loadPinnedTestFonts);
      final fixture = _DirectoryFixture();
      await fixture.pump(tester, 1);
      await _startReorder(tester);
      await expectHandheldReachable(tester, _drag);
      final third = _key('reorder-channel-3');
      final gesture = await tester.startGesture(
        tester.getCenter(_drag),
        kind: PointerDeviceKind.touch,
      );
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(
        Offset(tester.getCenter(_drag).dx, tester.getBottomLeft(third).dy + 65),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(_key('reorder-channel-1')).dy,
        greaterThan(tester.getTopLeft(third).dy),
      );
      await _tap(tester, _move);
      await _tap(tester, find.text('Move up'));
      expect(
        tester.getTopLeft(_key('reorder-channel-1')).dy,
        lessThan(tester.getTopLeft(third).dy),
      );
      await _tap(tester, _move);
      await _tap(tester, find.text('Move down'));
      expect(
        tester.getTopLeft(_key('reorder-channel-1')).dy,
        greaterThan(tester.getTopLeft(third).dy),
      );
      await _tap(tester, _move);
      await _tap(tester, find.text('Move to…'));
      await _imeTap(tester, _moveSearch);
      await tester.enterText(_moveSearch, 'Late Night');
      await _dismissIme(tester);
      await _tap(tester, find.text('Move after'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(fixture.controller.channels.map((channel) => channel.id), [
        'channel-2',
        'channel-1',
        'channel-3',
      ]);
      expect(fixture.controller.channels.map((channel) => channel.number), [
        1,
        2,
        3,
      ]);

      await _startReorder(tester);
      await _tap(tester, _move);
      await _tap(tester, find.text('Move to…'));
      await tester.enterText(_moveSearch, 'Late Night');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Move before'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(fixture.controller.channels.map((channel) => channel.id), [
        'channel-1',
        'channel-2',
        'channel-3',
      ]);

      await tester.longPress(_key('channel-row-channel-1'));
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(TextButton, 'Select all'));
      await _tap(tester, find.byTooltip('Delete selected'));
      expect(fixture.controller.channels, hasLength(3));
      await _tap(
        tester,
        find.widgetWithText(FilledButton, 'Delete 3 channels'),
      );
      expect(fixture.controller.channels, isEmpty);
      expect(find.text('Build your first channel'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _handheldTest('cancelling stacked row deletion restores Actions', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2.625);
    await tester.runAsync(loadPinnedTestFonts);
    await _DirectoryFixture(count: 3).pump(tester, 1);
    final actions = find.byTooltip('Actions for Documentaries');
    await _tap(tester, actions);
    await _tap(tester, find.text('Delete…'));
    await _tap(tester, find.widgetWithText(TextButton, 'Cancel'));
    expect(
      FocusManager.instance.primaryFocus,
      same(
        tester
            .widget<IconButton>(
              find.ancestor(of: actions, matching: find.byType(IconButton)),
            )
            .focusNode,
      ),
    );
  });

  _handheldTest('Back closes Channels sheets, then mode, then tab', (
    tester,
  ) async {
    _window(tester, const Size(412, 915), 2.625);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = UiFixture(profile: _handheld, scenario: _scenario(3));
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Channels'));
    await _imeTap(tester, _search);
    await _dismissIme(tester);
    await _tap(tester, _more);
    await _back(tester);
    expect(find.text('Select channels'), findsNothing);
    await tester.longPress(_key('channel-row-channel-1'));
    await tester.pumpAndSettle();
    final selectedChip = find.byWidgetPredicate(
      (widget) => widget is HandheldFilterChip && widget.label == 'Selected 1',
    );
    await _tap(tester, selectedChip);
    expect(_key('channel-row-channel-2'), findsNothing);
    await _back(tester);
    expect(find.text('1 selected'), findsNothing);
    await _startReorder(tester);
    await _tap(tester, _move);
    await _tap(tester, find.text('Move to…'));
    await _imeTap(tester, _moveSearch);
    await _dismissIme(tester);
    await _back(tester);
    expect(_moveSearch, findsNothing);
    expect(_reorder, findsOneWidget);
    await _tap(tester, _move);
    await _tap(tester, find.text('Move down'));
    await _tap(tester, _move);
    await _back(tester);
    expect(find.text('Move channel'), findsNothing);
    expect(find.text('Discard changes?'), findsNothing);
    await _back(tester);
    expect(
      find.text('Your unsaved channel order will be lost.'),
      findsOneWidget,
    );
    expect(
      Focus.of(tester.element(find.text('Keep editing'))).hasPrimaryFocus,
      isTrue,
    );
    await _tap(tester, find.text('Keep editing'));
    final cancelReorder = find.byTooltip('Cancel reorder');
    await _tap(tester, cancelReorder);
    expect(
      find.text('Your unsaved channel order will be lost.'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Discard changes'));
    expect(_reorder, findsNothing);
    await _startReorder(tester);
    await _tap(tester, cancelReorder);
    expect(find.text('Discard changes?'), findsNothing);
    expect(_reorder, findsNothing);
    expect(_search, findsOneWidget);
    await _back(tester);
    expect(_search, findsNothing);
    expect(tester.takeException(), isNull);
  });

  _handheldTest('directory restores its anchor after a resize in Studio', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    await _DirectoryFixture(count: 70).pump(tester, 1);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: _directory, matching: find.byType(Scrollable)),
        )
        .position;
    position.jumpTo(2400);
    await tester.pumpAndSettle();
    final anchor = _topRow(tester, _directory, 'channel-row-');
    final next = _key(
      'channel-row-channel-${int.parse(anchor.split('-').last) + 1}',
    );
    await tester.tap(next);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(800, 360) * 2;
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Back to Channels').last);
    expect(_topRow(tester, _directory, 'channel-row-'), anchor);
  });

  _handheldTest('Wide directory separator anchors the next row', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = _DirectoryFixture(count: 70);
    await fixture.pump(tester, 1);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: _directory, matching: find.byType(Scrollable)),
        )
        .position;
    final row = tester.renderObject<RenderBox>(_key('channel-row-channel-4'));
    final start = RenderAbstractViewport.of(row)
        .getOffsetToReveal(row, 0)
        .offset;
    position.jumpTo(start + row.size.height + .5);
    await tester.pumpAndSettle();
    expect(
      _topRow(tester, _directory, 'channel-row-'),
      'channel-row-channel-5',
    );
    await fixture.pump(tester, 2);
    expect(
      _topRow(tester, _directory, 'channel-row-'),
      'channel-row-channel-5',
    );
  });

  _handheldTest(
    'row actions watch live and mark favorites in normal and selection rows',
    (tester) async {
      _window(tester, const Size(412, 915), 2);
      await tester.runAsync(loadPinnedTestFonts);
      final fixture = _DirectoryFixture();
      await fixture.pump(tester, 1);
      final actions = find.byTooltip('Actions for Documentaries');
      for (var tunes = 1; tunes <= 2; tunes++) {
        await _tap(tester, actions);
        final labels = ['Watch', 'Favorite', 'Duplicate as custom', 'Delete…'];
        final positions = labels
            .map(
              (label) =>
                  tester.getCenter(find.text(label, findRichText: true)).dy,
            )
            .toList();
        expect(positions, orderedEquals([...positions]..sort()));
        await _tap(tester, find.text('Watch'));
        expect(fixture.opened, tunes);
        expect(fixture.native.loads, hasLength(tunes));
      }
      await _tap(tester, actions);
      await _tap(tester, find.text('Favorite'));
      expect(fixture.controller.channels.first.favorite, isTrue);
      expect(find.text('Favorites (1)'), findsOneWidget);
      final row = _key('channel-row-channel-1');
      void marker() {
        final icon = find.descendant(
          of: row,
          matching: find.byIcon(Icons.star),
        );
        expect(tester.widget<Icon>(icon).size, 18);
        expect(
          RegExp('Favorite').allMatches(tester.getSemantics(row).label),
          hasLength(1),
        );
      }

      marker();
      await tester.longPress(row);
      await tester.pumpAndSettle();
      marker();
      await _tap(tester, find.byTooltip('Cancel selection').last);
      await _tap(tester, find.byTooltip('Actions for Late Night News'));
      expect(find.text('Duplicate as custom'), findsNothing);
      await _back(tester);
      await _startReorder(tester);
      expect(find.byIcon(Icons.star), findsNothing);
    },
  );

  _handheldTest('a favorite line keeps the same height as an ordinary line', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = _DirectoryFixture();
    for (final (scale, name) in [
      (1.0, 'History\nToday'),
      (1.3, 'History\nToday'),
      (2.0, 'History Documentary Today'),
    ]) {
      Future<double> rowHeight(bool favorite) async {
        fixture.controller.fixtureActor.replaceChannels([
          fixture.controller.channels.first.copyWith(
            name: name,
            favorite: favorite,
          ),
        ]);
        await fixture.pump(tester, scale);
        return tester.getSize(_key('channel-row-channel-1')).height;
      }

      final ordinary = await rowHeight(false);
      expect(
        await rowHeight(true),
        closeTo(ordinary, .5),
        reason: 'scale $scale',
      );
    }
  });

  _handheldTest('wrapped favorite keeps the star with its final word', (
    tester,
  ) async {
    _window(tester, const Size(360, 800), 3);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = _DirectoryFixture();
    for (final name in [
      'Documentary and Discovery Today',
      'History Documentary Today',
      'Discovery II Today',
      'Discovery A Today',
      'Today',
      'DiscoveryChannelChannelChannelChannelChannelToday',
    ]) {
      fixture.controller.fixtureActor.replaceChannels([
        fixture.controller.channels.first.copyWith(name: name, favorite: true),
      ]);
      await fixture.pump(tester, 2);
      final row = _key('channel-row-channel-1');
      final title = tester
          .renderObjectList<RenderParagraph>(
            find.descendant(of: row, matching: find.byType(RichText)),
          )
          .singleWhere((p) => p.text.toPlainText().endsWith('y'));
      final end = title.text.toPlainText().length;
      final last = title
          .getBoxesForSelection(
            TextSelection(baseOffset: end - 1, extentOffset: end),
          )
          .single;
      final star = title.globalToLocal(
        tester.getCenter(find.byIcon(Icons.star)),
      );
      expect(star.dx - 9 - last.right, closeTo(8, 1));
      expect(star.dy, closeTo((last.top + last.bottom) / 2, 2));
      expect(tester.getSemantics(row).label, contains('$name, Favorite'));
    }
  });

  _handheldTest(
    'overlapping favorite removals restore the next surviving identity',
    (tester) async {
      _window(tester, const Size(412, 915), 2);
      await tester.runAsync(loadPinnedTestFonts);
      final fixture = _DirectoryFixture(count: 4);
      final controller = fixture.controller;
      controller.fixtureActor.replaceChannels([
        for (final c in controller.channels) c.copyWith(favorite: true),
      ]);
      await fixture.pump(tester, 1);
      await _tap(tester, find.text('Favorites (4)'));
      controller.pending = Completer<void>();
      for (final name in ['Documentaries', 'Late Night News']) {
        await _tap(tester, find.byTooltip('Actions for $name'));
        await _tap(tester, find.text('Remove from favorites'));
      }
      controller.pending!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Favorites (2)'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Actions for Weihnachtsfilmklassiker',
      );
    },
  );

  _handheldTest(
    'favorite removal keeps failed choice and restores next, previous, then search',
    (tester) async {
      _window(tester, const Size(412, 915), 2);
      await tester.runAsync(loadPinnedTestFonts);
      final fixture = _DirectoryFixture();
      final controller = fixture.controller;
      controller.fixtureActor.replaceChannels([
        for (final c in controller.channels) c.copyWith(favorite: true),
      ]);
      await fixture.pump(tester, 1);
      await _tap(tester, find.text('Favorites (3)'));
      Future<void> remove(String name) async {
        await _tap(tester, find.byTooltip('Actions for $name'));
        await _tap(tester, find.text('Remove from favorites'));
      }

      controller.fail = true;
      await remove('Late Night News');
      expect(find.text('The favorite could not be saved.'), findsOneWidget);
      expect(find.text('Favorites (3)'), findsOneWidget);
      expect(_key('channel-row-channel-2'), findsOneWidget);
      controller.fail = false;
      await remove('Late Night News');
      expect(_key('channel-row-channel-2'), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Actions for Weihnachtsfilmklassiker',
      );
      await remove('Weihnachtsfilmklassiker');
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Actions for Documentaries',
      );
      await remove('Documentaries');
      expect(find.textContaining('Favorites ('), findsNothing);
      expect(
        tester
            .widget<HandheldFilterChip>(find.byType(HandheldFilterChip).first)
            .selected,
        isTrue,
      );
      expect(_key('channel-row-channel-2'), findsOneWidget);
      expect(tester.widget<TextField>(_search).focusNode!.hasFocus, isTrue);
    },
  );

  _handheldTest(
    'favorite save respects newer focus and outside changes reset both filters',
    (tester) async {
      _window(tester, const Size(1280, 800), 2);
      await tester.runAsync(loadPinnedTestFonts);
      final fixture = _DirectoryFixture();
      final controller = fixture.controller;
      final original = controller.channels;
      controller.fixtureActor.replaceChannels([
        for (final c in original) c.copyWith(favorite: true),
      ]);
      await fixture.pump(tester, 2);
      await _tap(tester, find.text('Favorites (3)'));
      controller.pending = Completer<void>();
      await _tap(tester, find.byTooltip('Actions for Late Night News'));
      await _tap(tester, find.text('Remove from favorites'));
      final search = tester.widget<TextField>(_search).focusNode!;
      search.requestFocus();
      await tester.pump();
      controller.pending!.complete();
      await tester.pumpAndSettle();
      expect(search.hasFocus, isTrue);
      expect(_key('channel-row-channel-2'), findsNothing);
      controller.fixtureActor.replaceChannels(original);
      await tester.pumpAndSettle();
      expect(_key('channel-row-channel-2'), findsOneWidget);
      expect(
        tester
            .widget<HandheldFilterChip>(find.byType(HandheldFilterChip).first)
            .selected,
        isTrue,
      );
      await fixture.pump(tester, 1);
      expect(
        tester
            .widget<DropdownButton<ChannelFilterKey>>(_key('channels-filter'))
            .value,
        ChannelFilter.all,
      );
    },
  );

  _handheldTest('B0 remembers layout-specific filters until another choice', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = _DirectoryFixture();
    fixture.controller.fixtureActor.replaceChannels([
      for (final channel in fixture.controller.channels)
        channel.copyWith(favorite: channel.number == 2),
    ]);
    Finder chip(String label) => find.byWidgetPredicate(
      (widget) => widget is HandheldFilterChip && widget.label == label,
    );
    bool selected(String label) =>
        tester.widget<HandheldFilterChip>(chip(label)).selected;
    final filter = _key('channels-filter');
    ChannelFilterKey? wideSelection() =>
        tester.widget<DropdownButton<ChannelFilterKey>>(filter).value;

    await fixture.pump(tester, 2);
    await _tap(tester, chip('Generated'));
    await fixture.pump(tester, 1);
    expect(wideSelection(), ChannelFilter.all);
    await fixture.pump(tester, 2);
    expect(selected('Generated'), isTrue);
    expect(_key('channel-row-channel-2'), findsNothing);

    await fixture.pump(tester, 1);
    await _tap(tester, filter);
    await _tap(tester, find.text('Favorites').last);
    await fixture.pump(tester, 2);
    expect(selected('Favorites'), isTrue);
    expect(_key('channel-row-channel-1'), findsNothing);
    await _tap(tester, chip('All'));
    await _tap(tester, chip('Favorites'));
    await fixture.pump(tester, 1);
    expect(wideSelection(), ChannelFilter.favourites);
    expect(_key('channel-row-channel-1'), findsNothing);

    await fixture.pump(tester, 2);
    await _tap(tester, chip('Custom'));
    await fixture.pump(tester, 1);
    expect(wideSelection(), (
      group: ChannelFilterGroup.sourceType,
      value: 'custom',
    ));
  });

  _handheldTest('selection, filter, search, reorder and anchor survive B0', (
    tester,
  ) async {
    _window(tester, const Size(1280, 800), 2);
    await tester.runAsync(loadPinnedTestFonts);
    final fixture = _DirectoryFixture(count: 70);
    await fixture.pump(tester, 1);
    await tester.enterText(_search, 'Channel');
    await _dismissIme(tester);
    await _tap(tester, _key('channels-filter'));
    await _tap(tester, find.text('Custom').last);
    for (var i = 0; i < 4; i++) {
      await tester.drag(_directory, const Offset(0, -270));
      await tester.pumpAndSettle();
    }
    final anchor = _topRow(tester, _directory, 'channel-row-');
    expect(anchor, isNot('channel-row-channel-4'));
    await fixture.pump(tester, 2);
    expect(_topRow(tester, _directory, 'channel-row-'), anchor);
    expect(tester.widget<TextField>(_search).controller!.text, 'Channel');
    expect(
      tester
          .widget<HandheldFilterChip>(
            find.byWidgetPredicate(
              (w) => w is HandheldFilterChip && w.label == 'Custom',
            ),
          )
          .selected,
      isTrue,
    );
    await tester.longPress(_key(anchor).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    tester.view.physicalSize = const Size(800, 1280) * 2;
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(_topRow(tester, _directory, 'channel-row-'), anchor);
    tester.view.physicalSize = const Size(1280, 800) * 2;
    await fixture.pump(tester, 1);
    expect(find.text('Delete selected'), findsOneWidget);
    expect(_topRow(tester, _directory, 'channel-row-'), anchor);
    await _tap(tester, find.text('Cancel'));
    await fixture.pump(tester, 2);
    await _startReorder(tester);
    final firstMove = find.byTooltip('Move Documentaries');
    await tester.scrollUntilVisible(
      firstMove,
      -200,
      scrollable: find.descendant(
        of: _reorder,
        matching: find.byType(Scrollable),
      ),
    );
    await _tap(tester, firstMove);
    await _tap(tester, find.text('Move down'));
    for (var i = 0; i < 4; i++) {
      await tester.dragFrom(
        tester.getCenter(_reorder) - const Offset(100, 0),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
    }
    final reorderAnchor = _topRow(tester, _reorder, 'reorder-channel-');
    expect(reorderAnchor, isNot('reorder-channel-1'));
    await fixture.pump(tester, 1);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save order'))
          .onPressed,
      isNotNull,
    );
    expect(_topRow(tester, _reorder, 'reorder-channel-'), reorderAnchor);
    await fixture.pump(tester, 2);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNotNull,
    );
    expect(_topRow(tester, _reorder, 'reorder-channel-'), reorderAnchor);
    expect(tester.takeException(), isNull);
  });
}

Future<_DirectoryController> _playingDirectory(
  WidgetTester tester, {
  double scale = 2,
}) async {
  _window(tester, const Size(800, 360), 3);
  await tester.runAsync(loadPinnedTestFonts);
  tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
    left: 84,
    right: 84,
  );
  final controller = _DirectoryController(40, playing: true);
  addTearDown(controller.dispose);
  final fixture = UiFixture(
    profile: _handheld,
    player: FixturePlayer.preloaded()
      ..emit(const PlayerStatus(state: PlayerState.playing, message: 'Ready')),
    controller: controller,
    guideClock: () => DateTime.utc(2026, 11, 3, 12),
  );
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
  await _tap(tester, find.text('Channels').last);
  final mini = _key('handheld-mini-player');
  expect(mini, findsOneWidget);
  return controller;
}

ScrollPosition _directoryPosition(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: _directory, matching: find.byType(Scrollable)).first,
    )
    .position;

Future<void> _startReorder(WidgetTester tester) async {
  await _tap(tester, _more, touch: true);
  await _tap(tester, find.text('Reorder channels'));
  expect(_reorder, findsOneWidget);
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _dismissIme(WidgetTester tester) async {
  tester.view.resetViewInsets();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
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

Future<void> _tap(
  WidgetTester tester,
  Finder control, {
  bool touch = false,
  Finder? target,
}) async {
  await expectHandheldReachable(tester, target ?? control, touch: touch);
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

void _checkWords(WidgetTester tester) {
  final controls = [
    _key('handheld-page-bar-title'),
    for (final prefix in ['channel-row-', 'reorder-'])
      find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> && key.value.startsWith(prefix);
      }),
  ];
  expectHandheldWords([
    for (final control in controls)
      ...tester.renderObjectList<RenderParagraph>(
        find.descendant(of: control, matching: find.byType(RichText)),
      ),
  ]);
}

String _topRow(WidgetTester tester, Finder list, String prefix) {
  final viewport = tester.getRect(list);
  final rows = find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> && key.value.startsWith(prefix);
  });
  final visible =
      [
        for (final element in rows.evaluate())
          if (tester.getRect(find.byWidget(element.widget)).bottom >
              viewport.top + 1)
            element,
      ]..sort(
        (a, b) => tester
            .getTopLeft(find.byWidget(a.widget))
            .dy
            .compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy),
      );
  return (visible.first.widget.key! as ValueKey<String>).value;
}

LineupScenario _scenario(int count, {bool playing = false}) => LineupScenario(
  currentChannelId: playing ? 'channel-1' : null,
  stage: SetupStage.ready,
  settings: const LineupSettings(reduceMotion: true),
  channels: [
    for (var number = 1; number <= count; number++)
      Channel(
        id: 'channel-$number',
        number: number,
        name: switch (number) {
          1 => 'Documentaries',
          2 => 'Late Night News',
          3 => 'Weihnachtsfilmklassiker',
          _ => 'Channel $number',
        },
        source: ManualSource([
          ChannelItem(
            id: 'program-$number',
            title: 'Test program $number',
            duration: const Duration(minutes: 30),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026),
        shuffleSeed: number,
        builderKey: number == 1 || number == 3 ? 'generated-$number' : null,
      ),
  ],
);

class _DirectoryController extends FixtureController {
  _DirectoryController(int count, {bool playing = false})
    : super(scenario: _scenario(count, playing: playing));
  bool fail = false;
  Completer<void>? pending;
  @override
  Future<void> setFavorite(String channelId, bool favorite) async {
    if (fail) throw StateError('save failed');
    await pending?.future;
    await super.setFavorite(channelId, favorite);
  }

  @override
  Future<void> deleteChannels({required List<Channel> expectedChannels}) async {
    if (fail) throw StateError('delete failed');
    await super.deleteChannels(expectedChannels: expectedChannels);
  }

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async {
    if (channel.source case ManualSource(:final items)) {
      return buildChannelSchedule(channel, items);
    }
    return super.loadScheduleFor(channel);
  }

  @override
  LineupPlaybackRequest playbackFor(String itemId) =>
      LineupPlaybackRequest.parts([
        LineupPlaybackPart(uri: Uri.parse('test://media/$itemId')),
      ]);
}

class _DirectoryFixture {
  final native = FixturePlayer();
  int opened = 0;
  _DirectoryFixture({int count = 3})
    : controller = _DirectoryController(count) {
    DateTime clock() => DateTime.utc(2026, 11, 3, 12);
    final guide = GuideController(lineup: controller, clock: clock);
    player = PlayerCoordinator(
      player: native,
      lineup: controller,
      guide: guide,
      clock: clock,
    );
    addTearDown(guide.dispose);
    addTearDown(controller.dispose);
    addTearDown(player.dispose);
    addTearDown(menuFocus.dispose);
  }

  final _DirectoryController controller;
  final menuFocus = FocusNode();
  late final PlayerCoordinator player;

  Future<void> pump(WidgetTester tester, double scale) async {
    await tester.pumpWidget(
      _host(
        scale,
        Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => ChannelsView(
              controller: controller,
              player: player,
              onOpenPlayer: () => opened++,
              onOpenMenu: (_, _) {},
              menuFocusNode: menuFocus,
              showNavigationMenu: !LineupCanvas.usesPortraitCompositionOf(
                context,
              ),
              onBack: LineupCanvas.usesPortraitCompositionOf(context)
                  ? null
                  : () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}
