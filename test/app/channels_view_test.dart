import 'dart:async';
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channels_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_app.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/playback/player_coordinator.dart';
import 'package:lineup_desktop/playback/player_view.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:lineup_desktop/ui/channel_identity.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/focus_ink.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';

import '../support/golden_test_support.dart';
import '../support/text_painter_lifetime.dart';
import '../support/ui_fixture.dart';

void main() {
  for (final target in [
    for (final theme in LineupThemeName.values) (isTv: true, theme: theme),
    (isTv: false, theme: LineupThemeName.emberSteel),
  ]) {
    testWidgets(
      'group count follows existing focus ink ${target.theme.name} TV=${target.isTv}',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          UiFixture(
            profile: profileFor(target.isTv),
            scenario: LineupScenario(
              stage: SetupStage.ready,
              settings: LineupSettings(theme: target.theme),
              channels: [
                _channel('first', 1, 'First'),
                _channel('second', 2, 'Second'),
              ],
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        expect(find.text('Your lineup, in channel order.'), findsOneWidget);
        await _chooseDirectoryView(tester, 'Grouped by source');
        expect(
          find.text('Your lineup, grouped by where each channel comes from.'),
          findsOneWidget,
        );
        expect(find.text('Your lineup, in channel order.'), findsNothing);
        final header = find.byKey(const ValueKey('channel-group-custom'));
        final count = find.descendant(
          of: header,
          matching: find.text('2 channels'),
        );
        final roles = LineupTheme.of(tester.element(find.byType(ChannelsView)));
        Color? countInk() => tester.widget<Text>(count).style?.color;
        expect(countInk(), roles.secondaryText);
        await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
        final focus = tester.widget<TextButton>(header).focusNode!;
        focus.requestFocus();
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        final focusedInk = target.isTv
            ? roles.focusSecondaryText
            : roles.secondaryText;
        expect(countInk(), focusedInk);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Open First');
        expect(countInk(), roles.secondaryText);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        expect(countInk(), focusedInk);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final isTv in [false, true]) {
    testWidgets(
      'directory semantics retain marker facts and row controls TV=$isTv',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const name = 'Shared station';
        await tester.pumpWidget(
          UiFixture(
            profile: profileFor(isTv),
            scenario: LineupScenario(
              stage: SetupStage.ready,
              channels: [
                _channel(
                  'marked',
                  1,
                  name,
                  sourceLibraries: const {'one': 'Library One'},
                ).copyWith(favorite: true),
                _channel(
                  'other',
                  2,
                  name,
                  sourceLibraries: const {'two': 'Library Two'},
                ),
              ],
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        final row = find.byKey(const ValueKey('channel-row-marked'));
        final other = find.byKey(const ValueKey('channel-row-other'));
        void expectFacts(
          Finder row,
          String fullIdentity, {
          required bool custom,
          required bool favourite,
        }) {
          final node = tester.getSemantics(
            find.descendant(of: row, matching: find.text(name)),
          );
          final label = node.label;
          expect(label, contains(fullIdentity));
          expect(
            RegExp('Channel [12], Shared station').allMatches(label),
            hasLength(1),
          );
          expect(
            RegExp(r'\bCustom\b').allMatches(label),
            hasLength(custom ? 1 : 0),
          );
          expect(
            RegExp(r'\bFavorite\b').allMatches(label),
            hasLength(favourite ? 1 : 0),
          );
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
        }

        void expectActions() {
          final actions = tester
              .getSemantics(
                find.descendant(
                  of: row,
                  matching: find.byTooltip('Actions for $name'),
                ),
              )
              .getSemanticsData();
          expect(actions.label, 'Actions for $name');
          expect(actions.flagsCollection.isButton, isTrue);
          expect(actions.hasAction(SemanticsAction.tap), isTrue);
        }

        const identity = 'Channel 1, Shared station, Library One library';
        expectFacts(row, identity, custom: true, favourite: true);
        expectFacts(
          other,
          'Channel 2, Shared station, Library Two library',
          custom: true,
          favourite: false,
        );
        expectActions();
        await _chooseDirectoryView(tester, 'Grouped by source');
        expectFacts(row, identity, custom: false, favourite: true);
        expectFacts(
          other,
          'Channel 2, Shared station, Library Two library',
          custom: false,
          favourite: false,
        );
        expectActions();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        final checkbox = find.descendant(
          of: row,
          matching: find.byType(Checkbox),
        );
        var selection = tester.getSemantics(checkbox).getSemanticsData();
        expect(selection.label, 'Select $name');
        expect(selection.flagsCollection.isChecked, CheckedState.isFalse);
        expect(selection.hasAction(SemanticsAction.tap), isTrue);
        expectFacts(row, identity, custom: false, favourite: true);
        expect(
          find.descendant(
            of: row,
            matching: find.byTooltip('Actions for $name'),
          ),
          findsNothing,
        );
        await tester.tap(checkbox);
        await tester.pumpAndSettle();
        selection = tester.getSemantics(checkbox).getSemanticsData();
        expect(selection.flagsCollection.isChecked, CheckedState.isTrue);
        expectFacts(row, identity, custom: false, favourite: true);
        await _chooseDirectoryView(tester, 'Channel order');
        expectFacts(row, identity, custom: true, favourite: true);
        expect(
          tester
              .getSemantics(checkbox)
              .getSemanticsData()
              .flagsCollection
              .isChecked,
          CheckedState.isTrue,
        );
        await tester.pumpWidget(const SizedBox());
      },
      semanticsEnabled: true,
    );
  }

  for (final isTv in [false, true]) {
    testWidgets(
      'directory markers follow name and keep platform row height TV=$isTv',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final name = 'Shared station';
        await tester.pumpWidget(
          UiFixture(
            profile: profileFor(isTv),
            scenario: LineupScenario(
              stage: SetupStage.ready,
              channels: [
                _channel(
                  'marked',
                  1,
                  name,
                  sourceLibraries: const {'one': 'Library One'},
                ).copyWith(favorite: true),
                _channel(
                  'other',
                  2,
                  name,
                  sourceLibraries: const {'two': 'Library Two'},
                ),
                _channel(
                  'long',
                  3,
                  'A very long channel name ' * 10,
                ).copyWith(favorite: true),
              ],
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        final row = find.byKey(const ValueKey('channel-row-marked'));
        final library = find.descendant(
          of: row,
          matching: find.text('Library One'),
        );
        final tag = find.byKey(const ValueKey('channel-custom-marked'));
        final star = find.byKey(const ValueKey('channel-favourite-marked'));
        expect(
          tester.getTopLeft(library).dx,
          greaterThan(
            tester
                .getTopRight(
                  find.descendant(of: row, matching: find.text(name)),
                )
                .dx,
          ),
        );
        expect(
          tester.getTopLeft(tag).dx,
          greaterThan(tester.getTopRight(library).dx),
        );
        expect(
          tester.getTopLeft(star).dx,
          greaterThan(tester.getTopRight(tag).dx),
        );
        expect(
          (tester.widget<Container>(tag).decoration as BoxDecoration).border,
          isNotNull,
        );
        expect(tester.widget<Icon>(star).icon, Icons.star);
        expect(
          tester.widget<Icon>(star).color,
          LineupTheme.of(tester.element(star)).progressFill,
        );
        expect(tester.getSize(row).height, isTv ? 72 : 80);
        expect(
          tester.getSize(find.byKey(const ValueKey('channel-row-long'))).height,
          tester.getSize(row).height,
        );
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(tester.getSize(row).height, isTv ? 72 : 80);
        expect(
          tester.getSize(find.byKey(const ValueKey('channel-row-long'))).height,
          tester.getSize(row).height,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final theme in LineupThemeName.values) {
    testWidgets('the favorite star stays readable on a focused TV row $theme', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UiFixture(
          profile: tvProfile,
          scenario: LineupScenario(
            stage: SetupStage.ready,
            settings: LineupSettings(theme: theme),
            channels: [
              _channel(
                'marked',
                1,
                'Marked',
                sourceLibraries: const {'one': 'Library One'},
              ).copyWith(favorite: true),
              _channel(
                'other',
                2,
                'Other',
                sourceLibraries: const {'one': 'Library One'},
              ).copyWith(favorite: true),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      final roles = LineupTheme.of(
        tester.element(find.byKey(const ValueKey('channel-row-other'))),
      );
      Color star(String id) => tester
          .widget<Icon>(find.byKey(ValueKey('channel-favourite-$id')))
          .color!;
      double contrast(Color a, Color b) {
        final x = a.computeLuminance() + .05;
        final y = b.computeLuminance() + .05;
        return x > y ? x / y : y / x;
      }

      Future<void> check() async {
        // The remote shows the focus, which a tap had hidden.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        Focus.of(
          tester.element(
            find
                .descendant(
                  of: find.byKey(const ValueKey('channel-row-marked')),
                  matching: find.text('Marked'),
                )
                .first,
          ),
        ).requestFocus();
        await tester.pumpAndSettle();
        expect(star('marked'), roles.onFocus);
        expect(
          contrast(star('marked'), roles.focusedSurface),
          greaterThanOrEqualTo(3),
        );
        expect(star('other'), roles.progressFill);
      }

      await check();
      await _chooseDirectoryView(tester, 'Grouped by source');
      await check();
      expect(tester.takeException(), isNull);
    });
  }

  for (final theme in LineupThemeName.values) {
    testWidgets(
      'one thing looks focused in a TV row, and its icons stay readable, $theme',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          UiFixture(
            profile: tvProfile,
            scenario: LineupScenario(
              stage: SetupStage.ready,
              settings: LineupSettings(theme: theme),
              channels: [
                for (final (index, name) in ['One', 'Two'].indexed)
                  _channel(
                    name,
                    index + 1,
                    name,
                    sourceLibraries: const {'one': 'Library One'},
                  ).copyWith(favorite: true),
              ],
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        Finder row(String id) => find.byKey(ValueKey('channel-row-$id'));
        final roles = LineupTheme.of(tester.element(row('Two')));
        Finder icon(String id) => find.descendant(
          of: row(id),
          matching: find.byIcon(Icons.more_vert),
        );
        // What is painted, after the button's own style.
        Color ink(Finder text) => tester
            .widget<RichText>(
              find.descendant(
                of: text,
                matching: find.byType(RichText),
                matchRoot: true,
              ),
            )
            .text
            .style!
            .color!;
        double contrast(Color a, Color b) {
          final x = a.computeLuminance() + .05;
          final y = b.computeLuminance() + .05;
          return x > y ? x / y : y / x;
        }

        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(
            key,
            // The simulator has no physical mapping for the remote Back key.
            physicalKey: key == LogicalKeyboardKey.goBack
                ? PhysicalKeyboardKey.escape
                : null,
          );
          await tester.pumpAndSettle();
        }

        Color? rowFill() =>
            (tester
                        .widget<Container>(
                          find
                              .ancestor(
                                of: row('One'),
                                matching: find.byType(Container),
                              )
                              .first,
                        )
                        .decoration!
                    as BoxDecoration)
                .color;

        // One thing looks focused: the row, or the button in it.
        void expectOn({required bool button}) {
          final focus = Focus.of(tester.element(icon('One')));
          expect(focus.hasPrimaryFocus, button);
          final buttonFill = tester
              .widget<Material>(
                find
                    .ancestor(of: icon('One'), matching: find.byType(Material))
                    .first,
              )
              .color;
          final star = tester
              .widget<Icon>(find.byKey(const ValueKey('channel-favourite-One')))
              .color;
          final name = ink(
            find.descendant(of: row('One'), matching: find.text('One')).first,
          );
          expect(
            rowFill(),
            button ? roles.elevatedSurface : roles.focusedSurface,
          );
          expect(
            buttonFill,
            button ? roles.focusedSurface : isNot(roles.focusedSurface),
          );
          expect(star, button ? roles.progressFill : roles.onFocus);
          expect(name, button ? roles.primaryText : roles.onFocus);
        }

        Future<void> check() async {
          // The remote shows the focus, which a tap had hidden.
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          Focus.of(
            tester.element(
              find.descendant(of: row('One'), matching: find.text('One')).first,
            ),
          ).requestFocus();
          await tester.pumpAndSettle();
          // The number is supporting text.
          final support = ink(
            find.descendant(of: row('One'), matching: find.text('1')).first,
          );
          expect(ink(icon('One')), support);
          expect(
            contrast(
              Color.alphaBlend(ink(icon('One')), roles.focusedSurface),
              roles.focusedSurface,
            ),
            greaterThanOrEqualTo(3),
          );
          expect(ink(icon('Two')), roles.secondaryText);
          expectOn(button: false);

          // With the focus on it, the button keeps its own ink.
          await press(LogicalKeyboardKey.arrowRight);
          expect(ink(icon('One')), roles.onFocus);
          expectOn(button: true);
          await press(LogicalKeyboardKey.arrowLeft);
          expect(ink(icon('One')), support);
          expectOn(button: false);

          // Holding Select opens the menu from the row, and Back returns there.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
          await tester.pumpAndSettle();
          expect(find.text('Watch'), findsOneWidget);
          expect(rowFill(), Colors.transparent);
          await press(LogicalKeyboardKey.goBack);
          expect(find.text('Watch'), findsNothing);
          expectOn(button: false);

          // Opened from the button, Back returns to the row as well.
          await press(LogicalKeyboardKey.arrowRight);
          await press(LogicalKeyboardKey.select);
          expect(find.text('Watch'), findsOneWidget);
          expect(rowFill(), Colors.transparent);
          await press(LogicalKeyboardKey.goBack);
          expect(find.text('Watch'), findsNothing);
          expectOn(button: false);
        }

        await check();
        await _chooseDirectoryView(tester, 'Grouped by source');
        await check();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'grouped selection leaves room for a colliding channel name at 2×',
    (tester) async {
      // Use the shipped row typography without changing other tests' font metrics.
      const rowFont = 'Inter directory fixture';
      await tester.runAsync(() async {
        await (FontLoader(rowFont)..addFont(
              rootBundle.load('assets/fonts/inter/Inter[opsz,wght].ttf'),
            ))
            .load();
      });
      final theme = LineupTheme.forName(LineupThemeName.emberSteel);
      tester.view
        ..physicalSize = const Size(854, 1500)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const name = 'Reel channel';
      const library = 'Synthetic film library with a long label';
      final controller = _GroupedScheduleController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel(
              'marked',
              12,
              name,
              kind: ChannelKind.film,
              sourceLibraries: const {'one': library},
            ).copyWith(favorite: true),
            _channel(
              'other',
              13,
              name,
              kind: ChannelKind.film,
              sourceLibraries: const {'two': 'Other film library'},
            ),
          ],
        ),
      );
      final guide = GuideController(lineup: controller);
      final native = FixturePlayer();
      final player = PlayerCoordinator(
        player: native,
        lineup: controller,
        guide: guide,
      );
      final menuFocus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(guide.dispose);
      addTearDown(native.dispose);
      addTearDown(player.dispose);
      addTearDown(menuFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.copyWith(
            textTheme: theme.textTheme.copyWith(
              titleMedium: theme.textTheme.titleMedium!.copyWith(
                fontFamily: rowFont,
              ),
              bodyMedium: theme.textTheme.bodyMedium!.copyWith(
                fontFamily: rowFont,
              ),
            ),
          ),
          home: Scaffold(
            body: ChannelsView(
              controller: controller,
              player: player,
              onOpenPlayer: () {},
              onOpenMenu: (_, _) {},
              menuFocusNode: menuFocus,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _chooseDirectoryView(tester, 'Grouped by source');
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();

      final row = find.byKey(const ValueKey('channel-row-marked'));
      Finder inRow(Finder matching) =>
          find.descendant(of: row, matching: matching);
      final number = inRow(find.text('12'));
      final glyph = inRow(find.byIcon(Icons.movie_outlined));
      final title = inRow(find.text(name));
      final tag = inRow(find.text(library));
      final star = inRow(find.byIcon(Icons.star));
      void expectRenderedPrefix(Finder label, String prefix) {
        final paragraph = tester.renderObject<RenderParagraph>(label);
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: prefix.length),
        );
        double measure(String text) => TextPainter.computeWidth(
          text: TextSpan(text: text, style: paragraph.text.style),
          textDirection: paragraph.textDirection,
          textScaler: paragraph.textScaler,
        );
        expect(boxes, hasLength(1));
        // The last visible character's selection box can include the ellipsis.
        expect(
          boxes.single.toRect().width,
          anyOf(
            closeTo(measure(prefix), .75),
            closeTo(measure('$prefix…'), .75),
          ),
        );
      }

      expectRenderedPrefix(title, 'Ree');
      expectRenderedPrefix(tag, 'S');
      expect(
        tester.getTopRight(number).dx,
        lessThan(tester.getTopLeft(glyph).dx),
      );
      expect(
        tester.getTopRight(glyph).dx,
        lessThan(tester.getTopLeft(title).dx),
      );
      final nameTagGap =
          tester.getTopLeft(tag).dx - tester.getTopRight(title).dx;
      expect(nameTagGap, inExclusiveRange(0, 8));
      expect(tester.getTopRight(tag).dx, lessThan(tester.getTopLeft(star).dx));
      expect(
        tester.renderObject<RenderParagraph>(tag).didExceedMaxLines,
        isTrue,
      );
      final bounds = tester.getRect(row);
      for (final part in [number, glyph, title, tag, star]) {
        final rect = tester.getRect(part);
        expect(bounds.contains(rect.topLeft), isTrue);
        expect(rect.right, lessThanOrEqualTo(bounds.right));
        expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
      }
      expect(tester.getSize(row).height, 68);
      expect(
        tester.getSemantics(title).label,
        contains('Channel 12, $name, Film, $library library, Favorite'),
      );
      // Selection review keeps the grouped row columns at narrower widths.
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 selected'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(800, 1500);
      await tester.pumpAndSettle();
      expectRenderedPrefix(title, 'R');
      expectRenderedPrefix(tag, 'S');

      tester.view.physicalSize = const Size(745, 1500);
      await tester.pumpAndSettle();
      expectRenderedPrefix(title, 'R');
      expect(tag, findsNothing);
      expect(
        tester.getSemantics(title).label,
        contains('Channel 12, $name, Film, $library library, Favorite'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    semanticsEnabled: true,
  );

  for (final isTv in [false, true]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'recovery row retains its pre-refinement height TV=$isTv text=$scale',
        (tester) async {
          tester.view
            ..physicalSize = isTv
                ? const Size(1920, 1080)
                : const Size(1280, 720)
            ..devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(
            UiFixture(
              profile: profileFor(isTv),
              controller: _FailedScheduleController(
                scenario: LineupScenario(
                  stage: SetupStage.ready,
                  channels: [
                    _channel(
                      'recovery',
                      1,
                      'Recovery station',
                    ).copyWith(favorite: true),
                  ],
                ),
              ),
            ).build(),
          );
          await tester.pumpAndSettle();
          await openDestination(tester, 'Channels');
          final row = find.byKey(const ValueKey('channel-row-recovery'));
          final recovery = find.text(
            'Schedule issue — open this channel to recover',
          );
          expect(recovery, findsOneWidget);
          // Measured from the production baseline with identical profile/font scale.
          final baseline = isTv
              ? (scale == 1 ? 101.0 : 125.0)
              : (scale == 1 ? 105.0 : 129.0);
          expect(tester.getSize(row).height, baseline);
          expect(
            tester.getBottomRight(recovery).dy,
            lessThanOrEqualTo(tester.getBottomRight(row).dy),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final isTv in [false, true]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'view selector contains full closed and open labels TV=$isTv text=$scale',
        (tester) async {
          tester.view
            ..physicalSize = isTv
                ? const Size(1920, 1080)
                : const Size(1280, 720)
            ..devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(
            UiFixture(
              profile: profileFor(isTv),
              scenario: LineupScenario(
                stage: SetupStage.ready,
                channels: [_channel('custom', 1, 'Custom station')],
              ),
            ).build(),
          );
          await tester.pumpAndSettle();
          await openDestination(tester, 'Channels');
          await _chooseDirectoryView(tester, 'Grouped by source');
          void expectFullLabel(Finder label, String text) {
            final paragraph = tester.renderObject<RenderParagraph>(label);
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(
              paragraph.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: text.length),
              ),
              hasLength(1),
            );
            expect(
              paragraph.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(paragraph.size.width + .01),
            );
          }

          final selector = find.byKey(const Key('channels-view'));
          expectFullLabel(
            find.descendant(
              of: selector,
              matching: find.text('Grouped by source'),
            ),
            'Grouped by source',
          );
          void expectCentered(String label) {
            final box = find.ancestor(
              of: selector,
              matching: find.byType(LineupDropdownBox),
            );
            final value = find.descendant(
              of: selector,
              matching: find.text(label),
            );
            final arrow = find.descendant(
              of: selector,
              matching: find.byIcon(Icons.arrow_drop_down),
            );
            final center = tester.getCenter(box).dy;
            expect(tester.getCenter(value).dy, closeTo(center, 1));
            expect(tester.getCenter(arrow).dy, closeTo(center, 1));
          }

          expectCentered('Grouped by source');
          await tester.tap(selector);
          await tester.pumpAndSettle();
          for (final label in ['Channel order', 'Grouped by source']) {
            expectFullLabel(find.text(label).last, label);
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          await _chooseDirectoryView(tester, 'Channel order');
          expectCentered('Channel order');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'grouped directory preserves choice across routes and reorder resets it',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UiFixture(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('custom', 1, 'Custom station'),
              _sourceChannel('genre', 2, 'Drama', LibraryFilter.genre),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await _chooseDirectoryView(tester, 'Grouped by source');
      expect(
        find.byKey(const ValueKey('channel-group-custom')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('channel-group-genres')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('channel-row-custom')), findsOneWidget);
      expect(find.byKey(const ValueKey('channel-row-genre')), findsNothing);
      expect(find.text('On now'), findsOneWidget);
      await openDestination(tester, 'Guide');
      await openDestination(tester, 'Channels');
      expect(
        find.byKey(const ValueKey('channel-group-custom')),
        findsOneWidget,
      );
      await tester.tap(find.text('Reorder channels'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('channel-group-custom')), findsNothing);
      expect(find.text('Channel order'), findsOneWidget);
    },
  );

  testWidgets(
    'groups follow source order with Custom first and search/filter inside groups',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UiFixture(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _sourceChannel(
                'studio',
                1,
                'Studio station',
                LibraryFilter.studio,
              ),
              _sourceChannel('genre', 2, 'Drama', LibraryFilter.genre),
              _channel('custom', 3, 'Custom station'),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await _chooseDirectoryView(tester, 'Grouped by source');
      final custom = find.byKey(const ValueKey('channel-group-custom'));
      final studios = find.byKey(const ValueKey('channel-group-studios'));
      final genres = find.byKey(const ValueKey('channel-group-genres'));
      expect(
        tester.getTopLeft(custom).dy,
        lessThan(tester.getTopLeft(studios).dy),
      );
      expect(
        tester.getTopLeft(studios).dy,
        lessThan(tester.getTopLeft(genres).dy),
      );
      expect(find.text('1 channel'), findsNWidgets(3));
      await tester.tap(genres);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('channel-row-genre')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('channel-row-custom')),
          matching: find.text('Custom'),
        ),
        findsNothing,
      );
      await tester.enterText(find.byKey(const Key('channels-search')), 'Drama');
      await tester.pumpAndSettle();
      expect(custom, findsNothing);
      expect(studios, findsNothing);
      expect(genres, findsOneWidget);
      await tester.enterText(find.byKey(const Key('channels-search')), '');
      await tester.tap(find.byKey(const Key('channels-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Studios').last);
      await tester.pumpAndSettle();
      expect(studios, findsOneWidget);
      expect(genres, findsNothing);
    },
  );

  testWidgets('search preserves full-lineup source group order', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UiFixture(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _sourceChannel(
              'hidden',
              1,
              'Hidden collection',
              LibraryFilter.collection,
            ),
            _sourceChannel('genre', 2, 'Keep genre', LibraryFilter.genre),
            _sourceChannel(
              'collection',
              3,
              'Keep collection',
              LibraryFilter.collection,
            ),
          ],
        ),
      ).build(),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await _chooseDirectoryView(tester, 'Grouped by source');
    final collections = find.byKey(const ValueKey('channel-group-collections'));
    final genres = find.byKey(const ValueKey('channel-group-genres'));
    expect(
      tester.getTopLeft(collections).dy,
      lessThan(tester.getTopLeft(genres).dy),
    );
    await tester.enterText(find.byKey(const Key('channels-search')), 'Keep');
    await tester.pumpAndSettle();
    expect(find.text('1 channel'), findsNWidgets(2));
    expect(
      tester.getTopLeft(collections).dy,
      lessThan(tester.getTopLeft(genres).dy),
    );
  });

  testWidgets(
    'grouped On now requests built rows only and updates after schedule completion and clock',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.utc(2026, 1, 1, 0, 5);
      final longTitle = List.filled(8, 'A long synthetic series').join(' ');
      var clock = now;
      final controller = _GroupedScheduleController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            for (var i = 0; i < 200; i++)
              _channel(
                'lazy-$i',
                i + 1,
                'Station $i',
                source: i == 0
                    ? ManualSource([
                        ChannelItem(
                          id: 'lazy-0-program',
                          title: 'Pilot',
                          showTitle: longTitle,
                          duration: const Duration(hours: 2, minutes: 3),
                        ),
                      ])
                    : null,
              ),
          ],
        ),
      );
      final guide = GuideController(
        lineup: controller,
        clock: () => clock,
        loadSchedule: controller.loadDirectorySchedule,
      );
      final native = FixturePlayer();
      final player = PlayerCoordinator(
        player: native,
        lineup: controller,
        guide: guide,
        clock: () => clock,
      );
      final menuFocus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(guide.dispose);
      addTearDown(player.dispose);
      addTearDown(native.dispose);
      addTearDown(menuFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: LineupTheme.forName(LineupThemeName.emberSteel),
          home: Scaffold(
            body: ChannelsView(
              controller: controller,
              player: player,
              onOpenPlayer: () {},
              onOpenMenu: (_, _) {},
              menuFocusNode: menuFocus,
              clock: () => clock,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _chooseDirectoryView(tester, 'Grouped by source');
      final built = find.byWidgetPredicate(
        (w) => w is Material && w.key.toString().contains('channel-row-lazy-'),
      );
      expect(built.evaluate().length, lessThan(30));
      expect(controller.requests.toSet().length, lessThan(30));
      expect(find.text('—'), findsWidgets);
      controller.release.complete();
      await tester.pumpAndSettle();
      void expectOnNow(
        String id,
        String title,
        String remaining, {
        String? spoken,
      }) {
        final cell = find.byKey(ValueKey('channel-on-now-$id'));
        final countdown = ' · $remaining left';
        final timeLeft = find.descendant(
          of: cell,
          matching: find.text(countdown),
        );
        final program = find.descendant(of: cell, matching: find.text(title));
        expect(program, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(program).didExceedMaxLines,
          title == longTitle,
        );
        expect(
          tester.renderObject<RenderParagraph>(timeLeft).didExceedMaxLines,
          isFalse,
        );
        expect(
          tester.getTopRight(timeLeft).dx,
          lessThanOrEqualTo(tester.getTopRight(cell).dx),
        );
        expect(
          tester.getSemantics(timeLeft).label,
          contains('${spoken ?? title}$countdown'),
        );
      }

      final spoken = '$longTitle, Pilot';
      expectOnNow('lazy-0', longTitle, '1h 58m', spoken: spoken);
      clock = now.add(const Duration(minutes: 2));
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expectOnNow('lazy-0', longTitle, '1h 56m', spoken: spoken);
      final requestedBeforeDrag = controller.requests.toSet();
      await tester.drag(
        find.byKey(const PageStorageKey('channels-directory-grouped')),
        const Offset(0, -800),
      );
      await tester.pumpAndSettle();
      expect(controller.requests.toSet().length, greaterThan(8));
      expect(controller.requests.toSet().length, lessThan(60));
      final newlyVisible = controller.requests
          .toSet()
          .difference(requestedBeforeDrag)
          .where(
            (id) => find
                .byKey(ValueKey('channel-row-$id'))
                .hitTestable()
                .evaluate()
                .isNotEmpty,
          );
      expect(newlyVisible, isNotEmpty);
      final id = newlyVisible.first;
      expectOnNow(id, 'Station ${id.substring('lazy-'.length)} program', '23m');
      await tester.pumpWidget(const SizedBox());
    },
    semanticsEnabled: true,
  );

  testWidgets('grouped failed schedules keep a quiet placeholder', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UiFixture(
        controller: _FailedScheduleController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [_channel('failed', 1, 'Unavailable schedule')],
          ),
        ),
      ).build(),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await _chooseDirectoryView(tester, 'Grouped by source');
    final row = find.byKey(const ValueKey('channel-row-failed'));
    expect(find.descendant(of: row, matching: find.text('—')), findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
  });

  testWidgets('grouped selection review includes rows from collapsed groups', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 1, 'First station'),
          _channel('second', 2, 'Second station'),
          _sourceChannel('genre', 3, 'Genre station', LibraryFilter.genre),
        ],
      ),
    );
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await _chooseDirectoryView(tester, 'Grouped by source');
    final search = find.byKey(const Key('channels-search'));
    await tester.enterText(search, 'station');
    await tester.pumpAndSettle();
    final genreHeader = find.byKey(const ValueKey('channel-group-genres'));
    final genreRow = find.byKey(const ValueKey('channel-row-genre'));
    expect(genreHeader, findsOneWidget);
    expect(genreRow, findsOneWidget);
    await tester.tap(genreHeader);
    await tester.pumpAndSettle();
    expect(genreRow, findsNothing);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all matching'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 selected'));
    await tester.pumpAndSettle();
    expect(genreHeader, findsNothing);
    expect(genreRow, findsOneWidget);
    expect(find.text('On now'), findsOneWidget);
    await tester.tap(genreRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete selected'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('delete-dialog-row-first')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('delete-dialog-row-second')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('delete-dialog-row-genre')), findsNothing);
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Cancel')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to results'));
    await tester.pumpAndSettle();
    expect(genreHeader, findsOneWidget);
    expect(genreRow, findsNothing);
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: search, matching: find.byType(EditableText)),
          )
          .controller
          .text,
      'station',
    );
    await tester.tap(find.text('Delete selected'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete 2 channels'));
    await tester.pumpAndSettle();
    expect(controller.deleted.map((channel) => channel.id), [
      'first',
      'second',
    ]);
  });

  testWidgets(
    'grouped search opens its matches and restores the groups after it',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UiFixture(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('custom', 1, 'Custom station'),
              _sourceChannel('genre', 2, 'Genre station', LibraryFilter.genre),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await _chooseDirectoryView(tester, 'Grouped by source');
      final search = find.byKey(const Key('channels-search'));
      void expectGroups({required bool custom, required bool genre}) {
        for (final (group, row, open) in [
          ('custom', 'custom', custom),
          ('genres', 'genre', genre),
        ]) {
          expect(
            find.byKey(ValueKey('channel-row-$row')),
            open ? findsOneWidget : findsNothing,
            reason: row,
          );
          expect(
            tester
                .getSemantics(find.byKey(ValueKey('channel-group-$group')))
                .getSemanticsData()
                .flagsCollection
                .isExpanded,
            open ? Tristate.isTrue : Tristate.isFalse,
            reason: group,
          );
        }
      }

      Future<void> enter(String text) async {
        await tester.enterText(search, text);
        await tester.pumpAndSettle();
      }

      final customHeader = find.byKey(const ValueKey('channel-group-custom'));
      await tester.tap(customHeader);
      await tester.pumpAndSettle();
      expectGroups(custom: false, genre: false);

      await enter('stat');
      expectGroups(custom: true, genre: true);
      await tester.tap(customHeader);
      await tester.pumpAndSettle();
      expectGroups(custom: false, genre: true);
      await enter(' STAT ');
      expectGroups(custom: false, genre: true);
      await enter('station');
      expectGroups(custom: true, genre: true);
      await tester.tap(customHeader);
      await tester.pumpAndSettle();
      await enter('');
      expectGroups(custom: false, genre: false);
      await enter('station');
      expectGroups(custom: true, genre: true);
    },
    semanticsEnabled: true,
  );

  for (final (name, toggled, focused) in const [
    ('the first channel', <String>[], 'Open Custom station'),
    (
      'the first channel in an open group',
      ['custom', 'genres'],
      'Open Genre station',
    ),
    ('a heading when every group is collapsed', ['custom'], 'Custom group'),
  ]) {
    testWidgets('grouped Clear search focuses $name', (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UiFixture(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('custom', 1, 'Custom station'),
              _sourceChannel('genre', 2, 'Genre station', LibraryFilter.genre),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await _chooseDirectoryView(tester, 'Grouped by source');
      for (final group in toggled) {
        await tester.tap(find.byKey(ValueKey('channel-group-$group')));
        await tester.pumpAndSettle();
      }
      await tester.enterText(
        find.byKey(const Key('channels-search')),
        'no matching channel',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('channels-clear-search-results')));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, focused);
      expect(
        find.byKey(const ValueKey('channel-row-custom')),
        toggled.contains('custom') ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('TV grouped header Select toggles and Down reaches its rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      UiFixture(
        profile: profileFor(true),
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [_channel('custom', 1, 'Custom station')],
        ),
      ).build(),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await _chooseDirectoryView(tester, 'Grouped by source');
    final header = find.byKey(const ValueKey('channel-group-custom'));
    void expectDisclosure(Tristate expanded) {
      final nodes = tester.semantics.simulatedAccessibilityTraversal().where(
        (node) =>
            node.label.contains('Custom') && node.label.contains('1 channel'),
      );
      expect(nodes, hasLength(1));
      final data = nodes.single.getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isExpanded, expanded);
    }

    tester.widget<TextButton>(header).focusNode!.requestFocus();
    await tester.pump();
    expectDisclosure(Tristate.isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('channel-row-custom')), findsNothing);
    expectDisclosure(Tristate.isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expectDisclosure(Tristate.isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Open Custom station',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(header).focusNode!.hasFocus, isTrue);
  }, semanticsEnabled: true);

  for (final isTv in [true, false]) {
    testWidgets(
      'bulk-selected channel rows show checked state on the checkbox only (TV: $isTv)',
      (tester) async {
        await tester.pumpWidget(
          UiFixture(
            profile: profileFor(isTv),
            scenario: LineupScenario(
              stage: SetupStage.ready,
              channels: [
                _channel('first', 1, 'First'),
                _channel('second', 2, 'Second'),
              ],
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('channel-row-first'));
        await tester.tap(row);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Checkbox>(
                find.descendant(of: row, matching: find.byType(Checkbox)),
              )
              .value,
          isTrue,
        );
        final roles = LineupTheme.of(tester.element(row));
        final surface =
            tester
                    .widget<Container>(
                      find
                          .ancestor(of: row, matching: find.byType(Container))
                          .first,
                    )
                    .decoration!
                as BoxDecoration;
        expect(surface.color, isNot(roles.selectedSurface));
        expect((surface.border! as Border).left.color, Colors.transparent);
      },
    );
  }

  testWidgets('Channels Back unwinds local layers before background fallback', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const platform = MethodChannel('lineup/platform');
    var backgrounded = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
          expect(call.method, 'moveTaskToBack');
          backgrounded++;
          return true;
        });
    try {
      await tester.pumpWidget(
        UiFixture(
          profile: profileFor(true),
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('back', 2, 'Back channel'),
              _channel('next', 3, 'Next channel'),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      final channelsState = tester.state<ChannelsViewState>(
        find.byType(ChannelsView),
      );

      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(channelsState.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Select'), findsOneWidget);
      expect(backgrounded, 0);

      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('channel-row-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 selected'));
      await tester.pumpAndSettle();
      expect(find.text('Selected channels'), findsOneWidget);
      expect(channelsState.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Selected channels'), findsNothing);
      expect(find.byKey(const Key('channels-search')), findsOneWidget);
      expect(backgrounded, 0);

      expect(channelsState.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Select'), findsOneWidget);
      expect(backgrounded, 0);

      await tester.tap(find.text('Reorder channels'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move Next channel up'));
      await tester.pumpAndSettle();
      expect(channelsState.handleBack(), isTrue);
      expect(channelsState.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(
        find.text('Your unsaved channel order will be lost.'),
        findsOneWidget,
      );
      expect(find.text('Discard changes?'), findsOneWidget);
      expect(
        Focus.of(tester.element(find.text('Keep editing'))).hasPrimaryFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byTooltip('Move Back channel up'), findsOneWidget);
      final moveUp = find.ancestor(
        of: find.byTooltip('Move Back channel up'),
        matching: find.byType(IconButton),
      );
      Focus.of(
        tester.element(
          find.descendant(
            of: moveUp,
            matching: find.byIcon(Icons.arrow_upward),
          ),
        ),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(
        LogicalKeyboardKey.goBack,
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Move Back channel up'), findsNothing);
      expect(find.text('Reorder channels'), findsOneWidget);
      expect(backgrounded, 0);

      await tester.tap(find.text('Reorder channels'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move Next channel up'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move Next channel down'));
      await tester.pumpAndSettle();
      expect(channelsState.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byKey(const Key('channels-reorder-list')), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(backgrounded, 0);
      expect(find.byKey(const Key('guide-search-button')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(backgrounded, 1);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platform, null);
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final tv in [false, true]) {
    testWidgets(
      'Clear search is reachable and focuses the first channel TV=$tv',
      (tester) async {
        final controller = _RecordingDirectoryController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('first', 1, 'First'),
              _channel('second', 2, 'Second'),
            ],
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: profileFor(tv)).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');

        final search = find.byKey(const Key('channels-search'));
        await tester.enterText(search, 'no matching channel');
        await tester.pumpAndSettle();
        expect(find.text('No matching channels'), findsOneWidget);
        final clear = find.byKey(const Key('channels-clear-search-results'));
        if (tv) {
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(
            Focus.of(tester.element(find.text('Clear search'))).hasFocus,
            isTrue,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          expect(
            tester.widget<TextField>(search).focusNode!.hasPrimaryFocus,
            isTrue,
          );
          final resultsFocus = Focus.of(
            tester.element(find.text('Clear search')),
          );
          for (var tab = 0; tab < 12 && !resultsFocus.hasPrimaryFocus; tab++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
          }
          expect(resultsFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        }
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).controller!.text, isEmpty);
        expect(clear, findsNothing);
        final first = find.byKey(const ValueKey('channel-row-first'));
        expect(
          tester
              .widget<InkWell>(
                find
                    .descendant(of: first, matching: find.byType(InkWell))
                    .first,
              )
              .focusNode!
              .hasPrimaryFocus,
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('channel-row-second')),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'selected-only Back restores search focus for an empty filtered projection',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const platform = MethodChannel('lineup/platform');
      var backgrounded = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platform, (call) async {
            expect(call.method, 'moveTaskToBack');
            backgrounded++;
            return true;
          });
      final controller = _RecordingDirectoryController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('first', 1, 'First'),
            _channel('second', 2, 'Second'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      try {
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: profileFor(true)).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        final channelsState = tester.state<ChannelsViewState>(
          find.byType(ChannelsView),
        );

        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('channel-row-first')));
        await tester.pumpAndSettle();
        final search = find.byKey(const Key('channels-search'));
        await tester.enterText(search, 'no matching channel');
        await tester.pumpAndSettle();
        final selectedSummary = find.text('1 selected · 1 outside this view');
        await tester.tap(selectedSummary);
        await tester.pumpAndSettle();
        expect(find.text('Selected channels'), findsOneWidget);
        expect(find.byKey(const ValueKey('channel-row-first')), findsOneWidget);

        final rowFocus = tester
            .widgetList<Focus>(find.byType(Focus))
            .map((widget) => widget.focusNode)
            .whereType<FocusNode>()
            .firstWhere((node) => node.debugLabel == 'Open First');
        rowFocus.requestFocus();
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, same(rowFocus));
        await tester.sendKeyEvent(
          LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape,
        );
        await tester.pumpAndSettle();

        expect(find.text('Selected channels'), findsNothing);
        expect(
          tester.widget<TextField>(search).controller!.text,
          'no matching channel',
        );
        expect(find.text('1 selected · 1 outside this view'), findsOneWidget);
        final searchFocus = tester
            .widgetList<Focus>(find.byType(Focus))
            .map((widget) => widget.focusNode)
            .whereType<FocusNode>()
            .firstWhere((node) => node.debugLabel == 'Search channels');
        expect(FocusManager.instance.primaryFocus, same(searchFocus));
        expect(searchFocus.context, isNotNull);
        expect(searchFocus.parent, isNotNull);
        expect(searchFocus.canRequestFocus, isTrue);
        expect(backgrounded, 0);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'TV text field editor',
        );
        await tester.enterText(search, '');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(find.text('Cancel'), findsOneWidget);
        expect(backgrounded, 0);
        await tester.sendKeyEvent(
          LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape,
        );
        await tester.pumpAndSettle();
        expect(find.text('Cancel'), findsOneWidget);
        expect(backgrounded, 0);

        searchFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(find.text('Cancel'), findsOneWidget);
        expect(backgrounded, 0);

        expect(channelsState.handleBack(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Select'), findsOneWidget);
        expect(backgrounded, 0);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platform, null);
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  for (final large in [false, true]) {
    testWidgets(
      'TV deletion dialog reads every selected name before cancel or confirm (large focus $large)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final previousHighlight = FocusManager.instance.highlightStrategy;
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        final semantics = tester.ensureSemantics();
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 2;
        try {
          final channels = [
            for (var i = 0; i < 40; i++)
              _channel(
                'selected-$i',
                i + 100,
                'Selected channel $i with a name that wraps clearly in the review list',
              ),
          ];
          final controller = _RecordingDirectoryController(
            scenario: LineupScenario(
              stage: SetupStage.ready,
              channels: channels,
              settings: LineupSettings(largeFocusIndicators: large),
            ),
          );
          await tester.pumpWidget(
            UiFixture(
              controller: controller,
              profile: profileFor(true),
            ).build(),
          );
          await tester.pumpAndSettle();
          // Establish selection through existing controls. Reading and the dialog's
          // actions below use remote keys only, without requestFocus/ensureVisible.
          await openDestination(tester, 'Channels');
          await tester.tap(find.text('Select'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Select all matching'));
          await tester.pumpAndSettle();
          Future<void> openDelete() async {
            await tester.tap(find.text('Delete selected'));
            await tester.pumpAndSettle();
          }

          Future<void> key(LogicalKeyboardKey key) async {
            await tester.sendKeyEvent(key);
            await tester.pumpAndSettle();
          }

          bool focusedIn(Finder finder) {
            final target = tester.element(finder);
            final primary =
                FocusManager.instance.primaryFocus?.context as Element?;
            var inside = identical(target, primary);
            primary?.visitAncestorElements((e) {
              inside |= identical(e, target);
              return !inside;
            });
            return inside;
          }

          await openDelete();
          final dialog = find.byType(Dialog);
          final cancel = find.descendant(
            of: dialog,
            matching: find.widgetWithText(TextButton, 'Cancel'),
          );
          expect(focusedIn(cancel), isTrue);
          final list = find.descendant(
            of: dialog,
            matching: find.byType(ListView),
          );
          final originalState = tester.state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)),
          );
          final scroll = tester.widget<ListView>(list).controller!;
          expect(scroll.position.maxScrollExtent, greaterThan(0));
          await key(LogicalKeyboardKey.arrowUp);
          await key(LogicalKeyboardKey.arrowDown);
          expect(scroll.offset, greaterThan(0));
          await key(LogicalKeyboardKey.arrowUp);
          expect(scroll.offset, 0);
          final firstRow = find.byKey(
            const ValueKey('delete-dialog-row-selected-0'),
          );
          final frame = find.ancestor(
            of: list,
            matching: find.byType(LineupFocusFrame),
          );
          expect(frame, findsOneWidget);
          expect(tester.widget<LineupFocusFrame>(frame).focused, isTrue);
          final frameBox = tester.renderObject<RenderBox>(frame);
          final clearance = large ? 6.0 : 0.0;
          final safeViewport = Rect.fromPoints(
            frameBox.localToGlobal(Offset(clearance, clearance)),
            frameBox.localToGlobal(
              Offset(
                frameBox.size.width - clearance,
                frameBox.size.height - clearance,
              ),
            ),
          );
          expect(tester.getRect(list), safeViewport);
          final viewportWidget = tester.widget<ShrinkWrappingViewport>(
            find.descendant(
              of: list,
              matching: find.byType(ShrinkWrappingViewport),
            ),
          );
          expect(viewportWidget.clipBehavior, Clip.hardEdge);
          final surface = find
              .ancestor(of: list, matching: find.byType(DecoratedBox))
              .first;
          final roles = LineupTheme.of(tester.element(dialog));
          expect(
            (tester.widget<DecoratedBox>(surface).decoration as BoxDecoration)
                .color,
            roles.focusedSurface,
          );
          expect(
            tester
                .widget<Text>(
                  find.descendant(
                    of: firstRow,
                    matching: find.text(channels.first.name),
                  ),
                )
                .style
                ?.color,
            roles.onFocus,
          );
          expect(
            find.bySemanticsLabel(RegExp('Selected channels for deletion')),
            findsOneWidget,
          );
          void expectReaderContentClear(Channel channel) {
            final row = find.byKey(ValueKey('delete-dialog-row-${channel.id}'));
            final frameBox = tester.renderObject<RenderBox>(frame);
            // The shared large indicator paints two 3cu strokes inside its
            // outer region. Its scroll clip and text must clear that paint.
            final clearance = large ? 6.0 : 0.0;
            final safe = Rect.fromPoints(
              frameBox.localToGlobal(Offset(clearance, clearance)),
              frameBox.localToGlobal(
                Offset(
                  frameBox.size.width - clearance,
                  frameBox.size.height - clearance,
                ),
              ),
            );
            for (final label in ['${channel.number}', channel.name]) {
              final text = find.descendant(of: row, matching: find.text(label));
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(of: text, matching: find.byType(RichText)),
              );
              final boxes = paragraph.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: label.length),
              );
              expect(boxes, isNotEmpty);
              for (final box in boxes) {
                final rect = Rect.fromPoints(
                  paragraph.localToGlobal(box.toRect().topLeft),
                  paragraph.localToGlobal(box.toRect().bottomRight),
                );
                expect(
                  rect.left,
                  greaterThanOrEqualTo(safe.left - .25),
                  reason: label,
                );
                expect(
                  rect.right,
                  lessThanOrEqualTo(safe.right + .25),
                  reason: label,
                );
                expect(
                  rect.top,
                  greaterThanOrEqualTo(safe.top - .25),
                  reason: label,
                );
                expect(
                  rect.bottom,
                  lessThanOrEqualTo(safe.bottom + .25),
                  reason: label,
                );
              }
            }
          }

          expectReaderContentClear(channels.first);
          final seen = <String>{};
          for (var i = 0; i < 150; i++) {
            final viewport = tester.getRect(list);
            for (final channel in channels) {
              final row = find.byKey(
                ValueKey('delete-dialog-row-${channel.id}'),
              );
              if (row.evaluate().isNotEmpty) {
                final rect = tester.getRect(row);
                if (rect.top >= viewport.top &&
                    rect.bottom <= viewport.bottom) {
                  expectReaderContentClear(channel);
                  seen.add(channel.id);
                }
              }
            }
            if (scroll.offset >= scroll.position.maxScrollExtent) break;
            await key(LogicalKeyboardKey.arrowDown);
          }
          expect(seen, channels.map((c) => c.id).toSet());
          // At the end the same arrow resumes ordinary action traversal. Reading
          // does not authorize or invoke deletion, and Cancel retains its result.
          await key(LogicalKeyboardKey.arrowDown);
          expect(focusedIn(cancel), isTrue);
          expect(
            tester.state<ScrollableState>(
              find.descendant(of: list, matching: find.byType(Scrollable)),
            ),
            same(originalState),
          );
          expect(tester.widget<LineupFocusFrame>(frame).focused, isFalse);
          await key(LogicalKeyboardKey.arrowRight);
          expect(
            focusedIn(
              find.widgetWithText(
                LineupDestructiveButton,
                'Delete 40 channels',
              ),
            ),
            isTrue,
          );
          await key(LogicalKeyboardKey.arrowLeft);
          await key(LogicalKeyboardKey.select);
          expect(find.byType(Dialog), findsNothing);
          expect(controller.deleted, isEmpty);
          await openDelete();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing);
          expect(controller.deleted, isEmpty);
          await openDelete();
          await key(LogicalKeyboardKey.arrowRight);
          await key(LogicalKeyboardKey.select);
          expect(
            controller.deleted.map((c) => c.id),
            channels.map((c) => c.id),
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          tester.view.reset();
          semantics.dispose();
          FocusManager.instance.highlightStrategy = previousHighlight;
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets('directory exposes search, management actions and channel rows', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [_channel('first', 2, 'First')],
      ),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.pumpAndSettle();

    void outsideTextField(SemanticsNode node) {
      SemanticsNode? ancestor = node;
      while (ancestor != null) {
        expect(
          ancestor.getSemanticsData().flagsCollection.isTextField,
          isFalse,
          reason: 'Directory controls must not be children of a text field',
        );
        ancestor = ancestor.parent;
      }
    }

    final search = tester.getSemantics(
      find.byKey(const Key('channels-search')),
    );
    expect(search.label, contains('Search channels'));
    expect(search.getSemanticsData().flagsCollection.isTextField, isTrue);
    for (final label in [
      'Update lineup…',
      'Add a custom channel',
      'Select',
      'Reorder channels',
    ]) {
      final node = tester.getSemantics(find.text(label).first);
      expect(node.getSemanticsData().label, contains(label));
      outsideTextField(node);
      expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    }
    expect(find.text('Manage channels'), findsOneWidget);
    expect(find.text('Type'), findsNothing);
    expect(find.text('Custom'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Add a custom channel'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(OutlinedButton, 'Update lineup…'),
      findsOneWidget,
    );
    outsideTextField(
      tester.getSemantics(find.byKey(const Key('channels-filter'))),
    );
    final row = tester.getSemantics(find.text('First'));
    expect(row.label, contains('First'));
    outsideTextField(row);
    expect(row.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    final actions = tester.getSemantics(find.byTooltip('Actions for First'));
    expect(actions.label, 'Actions for First');
    outsideTextField(actions);
    expect(actions.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(actions.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  }, semanticsEnabled: true);
  testWidgets(
    'selection survives search and batch delete receives the reviewed channels',
    (tester) async {
      final controller = _RecordingDirectoryController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('first', 2, 'First'),
            _channel('second', 7, 'Second'),
            _channel('third', 20, 'Third', generated: true),
          ],
        ),
      );
      final fixture = UiFixture(controller: controller);
      await tester.pumpWidget(fixture.build());
      await tester.pump();
      await openDestination(tester, 'Channels');

      await tester.tap(find.text('Select'));
      await tester.pump();
      expect(
        tester
            .getSemantics(
              find.descendant(
                of: find.byKey(const ValueKey('channel-row-first')),
                matching: find.byType(Checkbox),
              ),
            )
            .label,
        contains('Select First'),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('channel-row-first')),
          matching: find.text('First'),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('channels-search')),
        'Second',
      );
      await tester.pumpAndSettle();
      final secondRow = find.byKey(const ValueKey('channel-row-second'));
      await tester.ensureVisible(secondRow);
      await tester.tap(secondRow);
      await tester.pump();
      expect(find.text('2 selected · 1 outside this view'), findsOneWidget);

      await tester.tap(find.text('2 selected · 1 outside this view'));
      await tester.pump();
      expect(find.text('Selected channels'), findsOneWidget);
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byKey(const Key('channels-search')), findsNothing);
      expect(find.byKey(const ValueKey('channel-row-first')), findsOneWidget);
      expect(find.byKey(const ValueKey('channel-row-second')), findsOneWidget);
      await tester.tap(find.text('Delete selected'));
      await tester.pumpAndSettle();
      final confirmation = find.byType(Dialog);
      for (final name in ['First', 'Second']) {
        expect(
          find.descendant(of: confirmation, matching: find.text(name)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: confirmation, matching: find.text('Third')),
        findsNothing,
      );
      await tester.tap(find.text('Delete 2 channels'));
      await tester.pumpAndSettle();

      expect(controller.deleted.map((channel) => channel.id), [
        'first',
        'second',
      ]);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'TV move search enters navigation and restores it after IME hide and Done',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final visibility = ValueNotifier<bool?>(false);
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      try {
        final controller = _RecordingDirectoryController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('first', 2, 'First'),
              _channel('second', 7, 'Second'),
              _channel('third', 20, 'Third'),
            ],
          ),
        );
        await tester.pumpWidget(
          LineupBootstrap(
            controller: controller,
            player: FixturePlayer(),
            profile: profileFor(true),
            keyboardVisibility: visibility,
          ),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        await tester.tap(find.text('Reorder channels'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Move to…').first);
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        final field = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        EditableText editor() => tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        Future<void> key(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        bool focusedIn(Finder finder) {
          final target = tester.element(finder);
          final primary =
              FocusManager.instance.primaryFocus?.context as Element?;
          var inside = identical(target, primary);
          primary?.visitAncestorElements((e) {
            inside |= identical(e, target);
            return !inside;
          });
          return inside;
        }

        expect(editor().focusNode.hasFocus, isFalse);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Move channel search',
        );
        expect(tester.testTextInput.isVisible, isFalse);
        await key(LogicalKeyboardKey.select);
        expect(editor().focusNode.hasFocus, isTrue);
        await tester.enterText(field, 'Third');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.descendant(
              of: dialog,
              matching: find.byType(ChannelIdentity),
            ),
            matching: find.text('Third'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.descendant(
              of: dialog,
              matching: find.byType(ChannelIdentity),
            ),
            matching: find.text('Second'),
          ),
          findsNothing,
        );
        // Observed native shown->hidden restores navigation before any arrow.
        visibility.value = true;
        await tester.pump();
        visibility.value = false;
        await tester.pumpAndSettle();
        expect(editor().focusNode.hasFocus, isFalse);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Move channel search',
        );
        await key(LogicalKeyboardKey.select);
        expect(editor().focusNode.hasFocus, isTrue);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(editor().focusNode.hasFocus, isFalse);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Move channel search',
        );
        await key(LogicalKeyboardKey.arrowDown);
        expect(focusedIn(find.widgetWithText(TextButton, 'Before')), isTrue);
        await key(LogicalKeyboardKey.arrowRight);
        expect(focusedIn(find.widgetWithText(TextButton, 'After')), isTrue);
        await key(LogicalKeyboardKey.select);
        expect(dialog, findsNothing);
        // Reopening retains the same navigation-only entry. Back and Cancel
        // dismiss without adding another reorder operation.
        await tester.tap(find.text('Move to…').first);
        await tester.pumpAndSettle();
        expect(editor().focusNode.hasFocus, isFalse);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        await tester.tap(find.text('Move to…').first);
        await tester.pumpAndSettle();
        await key(LogicalKeyboardKey.arrowDown);
        await key(LogicalKeyboardKey.arrowDown);
        await key(LogicalKeyboardKey.arrowDown);
        expect(
          focusedIn(
            find.descendant(
              of: dialog,
              matching: find.widgetWithText(TextButton, 'Cancel'),
            ),
          ),
          isTrue,
        );
        await key(LogicalKeyboardKey.select);
        expect(dialog, findsNothing);
        await tester.tap(find.text('Save order'));
        await tester.pumpAndSettle();
        expect(controller.orderedIds, ['second', 'third', 'first']);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        visibility.dispose();
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('desktop move search keeps autofocus editing', (tester) async {
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 2, 'First'),
          _channel('second', 7, 'Second'),
        ],
      ),
    );
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await tester.tap(find.text('Reorder channels'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to…').first);
    await tester.pumpAndSettle();
    final editor = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.orderedIds, isEmpty);
  });

  testWidgets('reorder previews retained number gaps and saves one order', (
    tester,
  ) async {
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 2, 'First'),
          _channel('second', 7, 'Second'),
          _channel('third', 20, 'Third'),
        ],
      ),
    );
    controller.pendingReorder = Completer<void>();
    final fixture = UiFixture(controller: controller);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await openDestination(tester, 'Channels');

    await tester.tap(find.text('Reorder channels'));
    await tester.pump();
    await tester.tap(find.byTooltip('Move First down'));
    await tester.pump();
    expect(find.text('7 → 2'), findsOneWidget);
    expect(find.text('2 → 7'), findsOneWidget);
    await tester.tap(find.text('Save order'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<ReorderableDragStartListener>(
            find.byType(ReorderableDragStartListener),
          )
          .every((handle) => !handle.enabled),
      isTrue,
    );
    controller.pendingReorder!.complete();
    await tester.pumpAndSettle();

    expect(controller.reorderBase.map((channel) => channel.id), [
      'first',
      'second',
      'third',
    ]);
    expect(controller.orderedIds, ['second', 'first', 'third']);
  });

  test('counts the channels that get another number, gaps kept', () {
    final base = [
      for (final (index, number) in [2, 7, 20, 21].indexed)
        _channel('c$index', number, 'Channel $index'),
    ];
    int changed(List<String> ids) => changedChannelNumbers(base, ids);
    expect(changed(['c0', 'c1', 'c2', 'c3']), 0);
    expect(changed(['c1', 'c0', 'c2', 'c3']), 2);
    expect(changed(['c1', 'c2', 'c0', 'c3']), 3);
    expect(changed(['c3', 'c0', 'c1', 'c2']), 4);
    // The base can come in any order. Its numbers decide.
    expect(
      changedChannelNumbers(base.reversed.toList(), ['c0', 'c1', 'c2', 'c3']),
      0,
    );
    expect(changedChannelNumbers(const [], const []), 0);
  });

  for (final (profile, size, scale) in [
    (desktopProfile, const Size(1280, 720), 1.0),
    (desktopProfile, const Size(800, 1400), 2.0),
    (tvProfile, const Size(1920, 1080), 1.3),
    (
      const DeviceProfile(
        host: TargetPlatform.android,
        formFactor: FormFactor.handheld,
      ),
      // Larger text gives a tablet the stacked page.
      const Size(1280, 800),
      1.3,
    ),
  ]) {
    testWidgets(
      'reorder says how many numbers change, ${profile.formFactor.name} $size text $scale',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          UiFixture(
            profile: profile,
            controller: _RecordingDirectoryController(
              scenario: LineupScenario(
                stage: SetupStage.ready,
                channels: [
                  _channel('first', 2, 'First'),
                  _channel('second', 7, 'Second'),
                  _channel('third', 20, 'Third'),
                ],
              ),
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        await tester.tap(find.text('Reorder channels'));
        await tester.pumpAndSettle();
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        final summary = find.textContaining('will change');
        final cancel = find.widgetWithText(TextButton, 'Cancel');
        final save = find.widgetWithText(FilledButton, 'Save order');
        expect(summary, findsNothing);
        final cancelSize = tester.getSize(cancel);
        final saveSize = tester.getSize(save);
        final right = tester.getTopRight(save).dx;

        Future<void> move(String tooltip) async {
          final button = find.byTooltip(tooltip);
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        await move('Move First down');
        expect(find.text('2 channel numbers will change'), findsOneWidget);
        await move('Move First down');
        expect(find.text('3 channel numbers will change'), findsOneWidget);
        // Both buttons keep their size and their edge; the sentence gives way.
        expect(tester.getSize(cancel), cancelSize);
        expect(tester.getSize(save), saveSize);
        expect(tester.getTopRight(save).dx, closeTo(right, .01));
        expect(
          tester.getRect(summary).overlaps(tester.getRect(cancel)),
          isFalse,
        );
        for (final label in ['Cancel', 'Save order']) {
          expect(
            tester
                .renderObject<RenderParagraph>(
                  find.descendant(
                    of: label == 'Cancel' ? cancel : save,
                    matching: find.byType(RichText),
                  ),
                )
                .didExceedMaxLines,
            isFalse,
          );
        }
        await move('Move First up');
        await move('Move First up');
        expect(summary, findsNothing);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reorder uses the directory number label and compact move action',
    (tester) async {
      final controller = _RecordingDirectoryController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('first', 2, 'First'),
            _channel('second', 7, 'Second'),
          ],
        ),
      );
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');

      await expectTextPaintersReleased(tester, () async {
        await tester.tap(find.text('Reorder channels'));
        await tester.pump();

        expect(find.text('No.'), findsOneWidget);
        expect(find.text('Number'), findsNothing);
        expect(find.text('Move to…'), findsNWidgets(2));
        final firstUp = find.ancestor(
          of: find.byTooltip('Move First up'),
          matching: find.byType(IconButton),
        );
        final firstDown = find.ancestor(
          of: find.byTooltip('Move First down'),
          matching: find.byType(IconButton),
        );
        final secondDown = find.ancestor(
          of: find.byTooltip('Move Second down'),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(firstUp).onPressed, isNull);
        expect(tester.widget<IconButton>(firstDown).onPressed, isNotNull);
        expect(tester.widget<IconButton>(secondDown).onPressed, isNull);
      });
    },
  );

  for (final (size, textScale) in [
    (const Size(1280, 720), 1.0),
    (const Size(1920, 1080), 1.0),
    (const Size(1920, 1080), 1.5),
  ]) {
    testWidgets(
      'reorder action row stays single-line at ${size.width}x${size.height} text $textScale',
      (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = _RecordingDirectoryController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('first', 2, 'First', source: const PlaylistSource('P')),
              _channel(
                'second',
                7,
                'Second',
                source: const PlaylistSource('P'),
              ),
            ],
          ),
        );
        await tester.pumpWidget(UiFixture(controller: controller).build());
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        await tester.tap(find.text('Reorder channels'));
        await tester.pump();

        final row = find.byKey(const ValueKey('reorder-first'));
        final move = find
            .descendant(of: row, matching: find.text('Move to…'))
            .first;
        final moveButton = find
            .ancestor(of: move, matching: find.byType(TextButton))
            .first;
        final upButton = find.ancestor(
          of: find.byTooltip('Move First up'),
          matching: find.byType(IconButton),
        );
        final downButton = find.ancestor(
          of: find.byTooltip('Move First down'),
          matching: find.byType(IconButton),
        );
        final rowSize = tester.getSize(row);
        final moveTop = tester.getTopLeft(moveButton).dy;
        expect(tester.getTopLeft(upButton).dy, closeTo(moveTop, 0.5));
        expect(tester.getTopLeft(downButton).dy, closeTo(moveTop, 0.5));
        expect(rowSize.height, lessThanOrEqualTo(80));
        expect(tester.getSize(moveButton).width, lessThanOrEqualTo(248));
      },
    );
  }

  testWidgets(
    'directory filters the shared lineup and shows one-line sources',
    (tester) async {
      const library = PlexLibrary(
        id: 'movies',
        title: 'Movies',
        type: PlexLibraryType.movie,
      );
      final controller = FixtureController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          libraries: const [library],
          selectedLibraryIds: const {'movies'},
          availableMedia: [
            PlexMediaItem(
              id: 'film',
              title: 'Synthetic film',
              type: 'movie',
              duration: const Duration(hours: 1),
              libraryId: 'movies',
              actors: const ['Marisol de la Cruz'],
              parts: [PlexMediaPart(path: '/synthetic-film')],
            ),
          ],
          channels: [
            Channel.fromJson(
              _channel(
                'actor',
                1,
                'Marisol de la Cruz',
                generated: true,
                source: const MixedSource(
                  sources: [
                    LibrarySource(
                      libraryId: 'movies',
                      libraryType: PlexLibraryType.movie,
                      filters: {
                        LibraryFilter.actor: ['marisol de la cruz'],
                      },
                    ),
                    LibrarySource(
                      libraryId: 'movies',
                      libraryType: PlexLibraryType.movie,
                      filters: {
                        LibraryFilter.genre: ['Drama'],
                      },
                    ),
                  ],
                ),
                sourceLibraries: const {'movies': 'Movies'},
              ).copyWith(favorite: true).toJson(),
            ),
            _channel('custom', 2, 'Custom station'),
          ],
        ),
      );
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');

      final source = find.text('Actor · Movies');
      final text = tester.widget<Text>(source);
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(find.byTooltip('Marisol de la Cruz'), findsOneWidget);
      expect(find.byTooltip('marisol de la cruz'), findsNothing);
      expect(find.textContaining('includes watched'), findsNothing);
      final filter = find.byKey(const Key('channels-filter'));
      expect(
        find.ancestor(of: filter, matching: find.byType(LineupDropdownBox)),
        findsOneWidget,
      );
      final choices = tester.widget<DropdownButton<ChannelFilterKey>>(filter);
      expect(choices.items!.map((item) => item.value), [
        ChannelFilter.all,
        ChannelFilter.favourites,
        (group: ChannelFilterGroup.sourceType, value: 'actors'),
        (group: ChannelFilterGroup.sourceType, value: 'custom'),
        (group: ChannelFilterGroup.library, value: 'movies'),
      ]);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Favorites').last);
      await tester.pumpAndSettle();
      expect(find.text('Custom station'), findsNothing);
      await tester.tap(find.byTooltip('Actions for Marisol de la Cruz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from favorites'));
      await tester.pumpAndSettle();
      expect(controller.channels.first.favorite, isFalse);
      expect(find.text('Custom station'), findsOneWidget);
    },
  );

  for (final tv in [false, true]) {
    testWidgets(
      'row actions use platform input and restore row focus (TV: $tv)',
      (tester) async {
        await tester.pumpWidget(
          UiFixture(
            profile: profileFor(tv),
            scenario: LineupScenario(
              stage: SetupStage.ready,
              channels: [_channel('custom', 1, 'Custom station')],
            ),
          ).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');

        final row = find.byKey(const ValueKey('channel-row-custom'));
        final rowFocus = tester
            .widget<InkWell>(
              find.descendant(of: row, matching: find.byType(InkWell)).first,
            )
            .focusNode!;
        rowFocus.requestFocus();
        await tester.pump();
        Future<void> checkMenuAndBack() async {
          await tester.pumpAndSettle();
          final watchInk = find
              .ancestor(of: find.text('Watch'), matching: find.byType(InkWell))
              .first;
          expect(
            FocusManager.instance.primaryFocus!.context!
                .findAncestorWidgetOfExactType<InkWell>(),
            same(tester.widget<InkWell>(watchInk)),
          );
          expect(find.text('Favorite'), findsOneWidget);
          expect(find.text('Edit'), findsOneWidget);
          expect(find.text('Duplicate as custom'), findsNothing);
          expect(find.text('Delete…'), findsOneWidget);
          await tester.sendKeyEvent(
            tv ? LogicalKeyboardKey.goBack : LogicalKeyboardKey.escape,
            physicalKey: PhysicalKeyboardKey.escape,
          );
          await tester.pumpAndSettle();
          expect(find.text('Watch'), findsNothing);
          expect(rowFocus.hasPrimaryFocus, isTrue);
        }

        if (tv) {
          // The shell owns the remote Menu key: it opens the Lineup menu,
          // never the row actions, and a second press returns to the row.
          await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
          await tester.pumpAndSettle();
          expect(find.text('Watch'), findsNothing);
          expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('immersive-app-menu')), findsNothing);
          expect(rowFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'Channel actions',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pump();
          expect(rowFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pumpAndSettle();
          expect(find.text('Watch'), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
          await tester.pumpAndSettle();
          expect(find.text('Watch'), findsNothing);
          expect(find.byKey(const Key('immersive-app-menu')), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
          await tester.pumpAndSettle();
          expect(rowFocus.hasPrimaryFocus, isTrue);
          await tester.tap(find.byTooltip('Actions for Custom station'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete…'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('delete-dialog-row-custom')),
            findsOneWidget,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('delete-dialog-row-custom')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('immersive-app-menu')), findsNothing);
          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await tester.pumpAndSettle();
          expect(rowFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
          await checkMenuAndBack();
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          await tester.tap(row, buttons: kSecondaryMouseButton);
          await checkMenuAndBack();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.f10);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await checkMenuAndBack();
          await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
          await checkMenuAndBack();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        }
        await tester.pumpAndSettle();
        final studio = find.byType(ChannelStudioView);
        expect(studio, findsOneWidget);
        final view = tester.widget<ChannelStudioView>(studio);
        expect(view.mode, ChannelStudioMode.editCustom);
        expect(view.channel?.id, 'custom');
        expect(
          find.descendant(
            of: studio,
            matching: find.byWidgetPredicate(
              (widget) => widget is Text && widget.data == 'Custom station',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('studio-status-tag')),
            matching: find.text('Saved'),
          ),
          findsOneWidget,
        );
      },
    );
  }

  for (final last in [false, true]) {
    testWidgets(
      'TV removal restores the right row after the favourite commits (last: $last)',
      (tester) async {
        final controller = _RecordingDirectoryController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('first', 1, 'First').copyWith(favorite: !last),
              _channel('target', 2, 'Target').copyWith(favorite: true),
              _channel('regular', 3, 'Regular'),
              _channel('regular-2', 4, 'Another regular'),
              _channel('nearest', 5, 'Nearest').copyWith(favorite: !last),
            ],
          ),
        );
        await tester.pumpWidget(
          UiFixture(controller: controller, profile: tvProfile).build(),
        );
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        final filter = find.byKey(const Key('channels-filter'));
        await tester.tap(filter);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorites').last);
        await tester.pumpAndSettle();

        Future<void> remove() async {
          await tester.tap(find.byTooltip('Actions for Target'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Remove from favorites'));
          await tester.pumpAndSettle();
        }

        controller.favoriteFailure = true;
        await remove();
        expect(find.text('The favorite could not be saved.'), findsOneWidget);
        controller.pendingFavorite = Completer<void>();
        await remove();
        expect(
          controller.channels
              .firstWhere((channel) => channel.id == 'target')
              .favorite,
          isTrue,
        );
        controller.pendingFavorite!.complete();
        await tester.pumpAndSettle();
        expect(find.text('The favorite could not be saved.'), findsNothing);
        expect(
          tester.widget<DropdownButton<ChannelFilterKey>>(filter).value,
          last ? ChannelFilter.all : ChannelFilter.favourites,
        );
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          last ? 'Open Target' : 'Open Nearest',
        );
      },
    );
  }

  testWidgets('a pending favourite removal leaves newer focus alone', (
    tester,
  ) async {
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 1, 'First').copyWith(favorite: true),
          _channel('middle', 2, 'Middle').copyWith(favorite: true),
          _channel('target', 3, 'Target').copyWith(favorite: true),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      UiFixture(controller: controller, profile: tvProfile).build(),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await tester.tap(find.byKey(const Key('channels-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorites').last);
    await tester.pumpAndSettle();
    controller.pendingFavorite = Completer<void>();
    await tester.tap(find.byTooltip('Actions for Target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from favorites'));
    await tester.pumpAndSettle();
    final first = tester
        .widget<InkWell>(
          find
              .descendant(
                of: find.byKey(const ValueKey('channel-row-first')),
                matching: find.byType(InkWell),
              )
              .first,
        )
        .focusNode!;
    first.requestFocus();
    await tester.pump();
    controller.pendingFavorite!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('channel-row-target')), findsNothing);
    expect(first.hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'menu items expose enabled button semantics and open Edit or Duplicate',
    (tester) async {
      await tester.pumpWidget(
        UiFixture(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('custom', 1, 'Custom station'),
              _channel('gen', 2, 'Generated station', generated: true),
            ],
          ),
        ).build(),
      );
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');

      Future<void> choose(String channel, String label) async {
        await tester.tap(find.byTooltip('Actions for $channel'));
        await tester.pumpAndSettle();
        for (final item in ['Watch', 'Favorite', label, 'Delete…']) {
          final data = tester.getSemantics(find.text(item)).getSemanticsData();
          expect(data.role, SemanticsRole.menuItem);
          expect(data.flagsCollection.isButton, isTrue);
          expect(data.flagsCollection.isEnabled, Tristate.isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
        }
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await choose('Custom station', 'Edit');
      final studio = find.byType(ChannelStudioView);
      expect(studio, findsOneWidget);
      final view = tester.widget<ChannelStudioView>(studio);
      expect(view.mode, ChannelStudioMode.editCustom);
      expect(view.channel?.id, 'custom');
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.byKey(const Key('studio-status-tag')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.header == true,
            ),
          ),
          matching: find.byWidgetPredicate(
            (widget) => widget is Text && widget.data == 'Custom station',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('studio-status-tag')),
          matching: find.text('Saved'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('‹ Manage channels'));
      await tester.pumpAndSettle();
      await choose('Generated station', 'Duplicate as custom');
      final duplicate = tester.widget<ChannelStudioView>(
        find.byType(ChannelStudioView),
      );
      expect(duplicate.mode, ChannelStudioMode.duplicateCustom);
      expect(duplicate.channel?.id, 'gen');
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.byKey(const Key('studio-status-tag')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.header == true,
            ),
          ),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text && widget.data == 'Generated station copy',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('studio-status-tag')),
          matching: find.text('Draft'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('studio-name')))
            .controller!
            .text,
        'Generated station copy',
      );
      expect(find.text('Save channel'), findsOneWidget);
    },
    semanticsEnabled: true,
  );

  testWidgets('reorder centers the directory Custom tag when it fits', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1280, 1080)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final long = 'Supercalifragilistic' * 6;
    await tester.pumpWidget(
      UiFixture(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('short', 10, 'Short'),
            _channel('long', 1000, long),
          ],
        ),
      ).build(),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');

    final customTag = find.byKey(const ValueKey('channel-custom-short'));
    final directoryTag = tester.widget<Container>(customTag);

    void expectTags(String prefix, double numberWidth) {
      final shortRow = find.byKey(ValueKey('$prefix-short'));
      final longRow = find.byKey(ValueKey('$prefix-long'));
      final shortName = find.descendant(
        of: shortRow,
        matching: find.text('Short'),
      );
      expect(tester.getCenter(customTag).dy, tester.getCenter(shortName).dy);
      expect(
        tester.getTopLeft(customTag).dx,
        greaterThanOrEqualTo(tester.getTopRight(shortName).dx),
      );
      expect(
        find.descendant(of: longRow, matching: find.text('Custom')),
        prefix == 'reorder' ? findsNothing : findsOneWidget,
      );
      expect(
        tester
            .getSize(find.descendant(of: longRow, matching: find.text('1000')))
            .width,
        numberWidth,
      );
    }

    expectTags('channel-row', 52 * 1.5);
    await tester.tap(find.text('Reorder channels'));
    await tester.pumpAndSettle();
    expectTags('reorder', 76 * 1.5);
    final reorderTag = tester.widget<Container>(customTag);
    expect(reorderTag.decoration, directoryTag.decoration);
    expect(reorderTag.padding, directoryTag.padding);
  });

  testWidgets('Watch opens Player and tunes the row channel', (tester) async {
    final controller = _DirectoryWatchController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('custom', 1, 'Custom station'),
          _channel('other', 2, 'Other station'),
        ],
        availableMedia: [
          PlexMediaItem(
            id: 'custom-program',
            title: 'Synthetic programme',
            type: 'movie',
            duration: const Duration(minutes: 30),
            parts: [PlexMediaPart(path: '/synthetic-programme')],
          ),
        ],
      ),
    );
    final player = FixturePlayer();
    await tester.pumpWidget(
      UiFixture(
        controller: controller,
        player: player,
        profile: tvProfile,
      ).build(),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await tester.tap(find.byTooltip('Actions for Custom station'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Manage channels'), findsNothing);
    expect(find.byType(PlayerView), findsOneWidget);
    expect(controller.currentChannelId, 'custom');
    expect(controller.requestedItem, 'custom-program');
    expect(player.generation, 1);
  });

  testWidgets('row actions use themed menu rows and baseline delete rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const longName =
        'A very long channel name that wraps across multiple lines in the deletion confirmation';
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [_channel('long', 42, longName, generated: true)],
      ),
    );
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');

    final actionButton = find.byTooltip('Actions for $longName');
    await tester.ensureVisible(actionButton);
    await tester.tap(actionButton);
    await tester.pumpAndSettle();
    expect(find.text('Duplicate as custom'), findsOneWidget);
    expect(find.text('Delete…'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byWidgetPredicate((widget) => widget is PopupMenuEntry),
        matching: find.byType(LineupDropdownMenuRow),
      ),
      findsNWidgets(4),
    );

    await tester.tap(find.text('Delete…'));
    await tester.pumpAndSettle();
    final dialogRow = find.byKey(const ValueKey('delete-dialog-row-long'));
    final row = tester.renderObject<RenderFlex>(dialogRow);
    expect(row.crossAxisAlignment, CrossAxisAlignment.baseline);
    expect(row.textBaseline, TextBaseline.alphabetic);
    expect(
      tester
          .getSize(
            find.descendant(of: dialogRow, matching: find.text(longName)),
          )
          .height,
      greaterThan(40),
    );
    Future<void> cancelAndReopen() async {
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: actionButton,
          matching: find.byElementPredicate(
            (element) =>
                identical(element, FocusManager.instance.primaryFocus?.context),
          ),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Delete…'), findsOneWidget);
    }

    await cancelAndReopen();
    await tester.tap(find.text('Delete…'));
    await tester.pumpAndSettle();
    await cancelAndReopen();
  });

  for (final (label, batch, deletedName, expectedFocus) in [
    ('batch middle', true, 'Third', 'Open Fourth'),
    ('single end', false, 'Fourth', 'Open Third'),
  ]) {
    testWidgets('$label deletion restores the ordered adjacent survivor', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _RecordingDirectoryController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('first', 1, 'First'),
            _channel('second', 2, 'Second'),
            _channel('third', 3, 'Third'),
            _channel('fourth', 4, 'Fourth'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');

      if (batch) {
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        final row = find.text(deletedName);
        await tester.scrollUntilVisible(
          row,
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(
          find.byKey(ValueKey('channel-row-${deletedName.toLowerCase()}')),
        );
        await tester.pumpAndSettle();
        final deleteFinder = find.widgetWithText(
          OutlinedButton,
          'Delete selected',
        );
        final deleteButton = tester.widget<OutlinedButton>(deleteFinder);
        final deleteFocus = Focus.of(
          tester.element(find.text('Delete selected')),
        );
        deleteFocus.requestFocus();
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, same(deleteFocus));
        deleteButton.onPressed!();
      } else {
        final actions = find.byTooltip('Actions for $deletedName');
        await tester.scrollUntilVisible(
          actions,
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(actions);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete…'));
      }
      await tester.pumpAndSettle();

      final confirmFinder = find.widgetWithText(
        FilledButton,
        batch ? 'Delete 1 channel' : 'Delete channel',
      );
      final confirm = tester.widget<FilledButton>(confirmFinder);
      final confirmFocus = Focus.of(
        tester.element(
          find.text(batch ? 'Delete 1 channel' : 'Delete channel'),
        ),
      );
      confirmFocus.requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(confirmFocus));
      confirm.onPressed!();
      await tester.pumpAndSettle();

      expect(controller.deleted.single.name, deletedName);
      expect(FocusManager.instance.primaryFocus?.debugLabel, expectedFocus);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('channel'), findsWidgets);
    });
  }

  testWidgets(
    'filtered middle deletion restores the nearest visible survivor',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _RecordingDirectoryController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('first', 1, 'First'),
            _channel('second', 2, 'Second'),
            _channel('third', 3, 'Third'),
            _channel('fourth', 4, 'Fourth'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      final third = find.text('Third');
      await tester.scrollUntilVisible(
        third,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const ValueKey('channel-row-third')));
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('channels-search'));
      await tester.enterText(search, 'Fourth');
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 selected · 1 outside this view'));
      await tester.pumpAndSettle();
      final deleteFinder = find.widgetWithText(
        OutlinedButton,
        'Delete selected',
      );
      final deleteButton = tester.widget<OutlinedButton>(deleteFinder);
      final deleteFocus = Focus.of(
        tester.element(find.text('Delete selected')),
      );
      deleteFocus.requestFocus();
      await tester.pump();
      deleteButton.onPressed!();
      await tester.pumpAndSettle();
      final confirmFinder = find.widgetWithText(
        FilledButton,
        'Delete 1 channel',
      );
      final confirm = tester.widget<FilledButton>(confirmFinder);
      final confirmFocus = Focus.of(
        tester.element(find.text('Delete 1 channel')),
      );
      confirmFocus.requestFocus();
      await tester.pump();
      confirm.onPressed!();
      await tester.pumpAndSettle();

      expect(controller.channels.map((channel) => channel.name), [
        'First',
        'Second',
        'Fourth',
      ]);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Open Fourth');
      expect(tester.widget<TextField>(search).controller!.text, 'Fourth');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('Fourth'), findsWidgets);
    },
  );

  testWidgets('Back during delayed deletion preserves conflict scope', (
    tester,
  ) async {
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 1, 'First'),
          _channel('second', 2, 'Second'),
        ],
      ),
    )..pendingDelete = Completer<void>();
    controller.deleteFailure = const ChannelStateConflictException();
    addTearDown(controller.dispose);
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    final channelsState = tester.state<ChannelsViewState>(
      find.byType(ChannelsView),
    );
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('First'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete selected'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete 1 channel'));
    await tester.pump();
    expect(controller.deleteCalls, 1);
    expect(controller.deleteRequests.single.map((channel) => channel.id), [
      'first',
    ]);

    expect(channelsState.handleBack(), isTrue);
    expect(controller.deleteCalls, 1);
    expect(await channelsState.requestLeave(), isFalse);
    expect(controller.deleteCalls, 1);
    expect(controller.deleted.map((channel) => channel.id), ['first']);
    expect(controller.channels, hasLength(2));

    controller.pendingDelete!.complete();
    await tester.pumpAndSettle();
    expect(controller.deleteCalls, 1);
    expect(find.textContaining('changed'), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    expect(controller.deleted.map((channel) => channel.id), ['first']);
  });

  testWidgets('Back during delayed reorder preserves the conflict preview', (
    tester,
  ) async {
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 1, 'First'),
          _channel('second', 2, 'Second'),
        ],
      ),
    )..pendingReorder = Completer<void>();
    controller.reorderFailure = const ChannelStateConflictException();
    addTearDown(controller.dispose);
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    final channelsState = tester.state<ChannelsViewState>(
      find.byType(ChannelsView),
    );
    await tester.tap(find.text('Reorder channels'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Move Second up'));
    await tester.pump();
    await tester.tap(find.text('Save order'));
    await tester.pump();
    expect(controller.reorderCalls, 1);
    expect(controller.reorderRequests.single, ['second', 'first']);

    expect(channelsState.handleBack(), isTrue);
    expect(controller.reorderCalls, 1);
    expect(await channelsState.requestLeave(), isFalse);
    expect(controller.reorderCalls, 1);
    expect(controller.orderedIds, ['second', 'first']);
    expect(controller.channels.map((channel) => channel.number), [1, 2]);

    controller.pendingReorder!.complete();
    await tester.pumpAndSettle();
    expect(controller.reorderCalls, 1);
    expect(find.textContaining('lineup changed'), findsOneWidget);
    expect(find.text('Reorder channels'), findsOneWidget);
    expect(controller.orderedIds, ['second', 'first']);
  });

  testWidgets('removed focused row restores focus to a surviving channel', (
    tester,
  ) async {
    final controller = _RecordingDirectoryController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          _channel('first', 1, 'First'),
          _channel('second', 2, 'Second'),
        ],
      ),
    );
    final fixture = UiFixture(controller: controller);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await openDestination(tester, 'Channels');

    final firstFocus = tester
        .widgetList<Focus>(find.byType(Focus))
        .map((widget) => widget.focusNode)
        .whereType<FocusNode>()
        .firstWhere((node) => node.debugLabel == 'Open First');
    firstFocus.requestFocus();
    await tester.pump();
    controller.fixtureActor.replaceChannels([controller.channels.last]);
    controller.notifyListeners();
    await tester.pump();
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Open Second');
  });
  for (final batch in [false, true]) {
    testWidgets(
      '${batch ? 'batch' : 'single'} deletion locks mutations and retains retry scope',
      (tester) async {
        final controller = _RecordingDirectoryController(
          scenario: LineupScenario(
            stage: SetupStage.ready,
            channels: [
              _channel('first', 2, 'First'),
              _channel('second', 7, 'Second'),
            ],
          ),
        )..pendingDelete = Completer<void>();
        await tester.pumpWidget(UiFixture(controller: controller).build());
        await tester.pumpAndSettle();
        await openDestination(tester, 'Channels');
        if (batch) {
          await tester.tap(find.text('Select'));
          await tester.pump();
          await tester.tap(find.text('First'));
          await tester.pump();
          await tester.tap(find.text('Delete selected'));
        } else {
          await tester.tap(find.byTooltip('Actions for First'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete…'));
        }
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(batch ? 'Delete 1 channel' : 'Delete channel'),
        );
        await tester.pumpAndSettle();
        for (final label
            in batch
                ? [
                    'Select all matching',
                    'Clear selection',
                    'Cancel',
                    'Deleting…',
                  ]
                : [
                    'Update lineup…',
                    'Add a custom channel',
                    'Select',
                    'Reorder channels',
                  ]) {
          final button = find
              .ancestor(
                of: find.text(label),
                matching: find.byWidgetPredicate(
                  (widget) => widget is ButtonStyleButton,
                ),
              )
              .first;
          expect(
            tester.widget<ButtonStyleButton>(button).onPressed,
            isNull,
            reason: label,
          );
        }
        controller.pendingDelete!.completeError(
          StateError('synthetic save failure'),
        );
        await tester.pumpAndSettle();
        expect(controller.channels, hasLength(2));
        expect(controller.deleted.map((channel) => channel.id), ['first']);
        if (batch) expect(find.text('1 selected'), findsOneWidget);
        expect(find.textContaining('could not be deleted'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'batch deletion restores an actionable surviving row or empty action',
    (tester) async {
      final controller = _RecordingDirectoryController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          channels: [
            _channel('first', 2, 'First'),
            _channel('second', 7, 'Second'),
          ],
        ),
      );
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
      for (final name in ['First', 'Second']) {
        await tester.tap(find.text('Select'));
        await tester.pump();
        await tester.tap(find.text(name));
        await tester.pump();
        await tester.tap(find.text('Delete selected'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete 1 channel'));
        await tester.pumpAndSettle();
        if (name == 'First') {
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'Open Second');
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(find.text('‹ Manage channels'), findsOneWidget);
          await tester.tap(find.text('‹ Manage channels'));
          await tester.pumpAndSettle();
        } else {
          expect(
            find.widgetWithText(FilledButton, 'Generate lineup…'),
            findsOneWidget,
          );
          expect(
            find.widgetWithText(OutlinedButton, 'Add a custom channel'),
            findsOneWidget,
          );
          expect(
            Focus.of(tester.element(find.text('Generate lineup…'))).hasFocus,
            isTrue,
          );
        }
      }
    },
  );

  Future<UiFixture> openTvChannels(WidgetTester tester, int count) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final fixture = UiFixture(
      profile: tvProfile,
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [
          for (var i = 1; i <= count; i++) _channel('c$i', i, 'Channel $i'),
        ],
      ),
    );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    return fixture;
  }

  /// The controls the remote stands on, by the text or tooltip they show.
  bool focusOn(WidgetTester tester, Finder at) {
    FocusNode? node = Focus.of(tester.element(at));
    while (node != null && !node.canRequestFocus) {
      node = node.parent;
    }
    return node!.hasPrimaryFocus;
  }

  Finder mark(String tooltip) =>
      find.descendant(of: find.byTooltip(tooltip), matching: find.byType(Icon));

  Future<void> pressTv(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> walkTo(
    WidgetTester tester,
    LogicalKeyboardKey key,
    Finder at,
  ) async {
    for (var i = 0; i < 12 && !focusOn(tester, at); i++) {
      await pressTv(tester, key);
    }
    expect(focusOn(tester, at), isTrue, reason: '$at');
  }

  Future<void> selectReorder(WidgetTester tester) async {
    await pressTv(tester, LogicalKeyboardKey.arrowDown);
    await walkTo(
      tester,
      LogicalKeyboardKey.arrowRight,
      find.text('Reorder channels'),
    );
    await pressTv(tester, LogicalKeyboardKey.select);
  }

  testWidgets('Reorder on TV starts on the first row’s first move control', (
    tester,
  ) async {
    await openTvChannels(tester, 4);
    await selectReorder(tester);
    expect(focusOn(tester, mark('Move Channel 1 down')), isTrue);
    // The focus goes along with the channel, and on to the next row.
    await pressTv(tester, LogicalKeyboardKey.select);
    expect(focusOn(tester, mark('Move Channel 1 down')), isTrue);
    expect(find.text('2 channel numbers will change'), findsOneWidget);
    await pressTv(tester, LogicalKeyboardKey.arrowDown);
    expect(focusOn(tester, mark('Move Channel 3 down')), isTrue);
    await pressTv(tester, LogicalKeyboardKey.escape);
    expect(focusOn(tester, find.text('Keep editing')), isTrue);
  });

  testWidgets('Reorder on TV with one channel starts on Cancel', (
    tester,
  ) async {
    await openTvChannels(tester, 1);
    await selectReorder(tester);
    expect(focusOn(tester, find.text('Cancel')), isTrue);
    await pressTv(tester, LogicalKeyboardKey.select);
    expect(focusOn(tester, find.text('Reorder channels')), isTrue);
  });

  Future<void> pressSelect(WidgetTester tester) async {
    await pressTv(tester, LogicalKeyboardKey.arrowDown);
    await walkTo(tester, LogicalKeyboardKey.arrowRight, find.text('Select'));
    await pressTv(tester, LogicalKeyboardKey.select);
  }

  bool onRow(WidgetTester tester, int channel) => focusOn(
    tester,
    find
        .descendant(
          of: find.byKey(ValueKey('channel-row-c$channel')),
          matching: find.byType(ChannelIdentity),
        )
        .first,
  );

  ScrollPosition directory(WidgetTester tester) => tester
      .widgetList<ListView>(
        find.descendant(
          of: find.byType(ChannelsView),
          matching: find.byType(ListView),
        ),
      )
      .first
      .controller!
      .position;

  /// Leaves no earlier control for the focus to fall back to.
  Future<void> pressSelectAfterReorder(WidgetTester tester) async {
    await walkTo(
      tester,
      LogicalKeyboardKey.arrowRight,
      find.text('Reorder channels'),
    );
    await pressTv(tester, LogicalKeyboardKey.select);
    await pressTv(tester, LogicalKeyboardKey.arrowRight);
    await pressTv(tester, LogicalKeyboardKey.arrowUp);
    expect(focusOn(tester, find.text('Cancel')), isTrue);
    await pressTv(tester, LogicalKeyboardKey.select);
    expect(focusOn(tester, find.text('Reorder channels')), isTrue);
    await pressTv(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusOn(tester, find.text('Select')), isTrue);
    await pressTv(tester, LogicalKeyboardKey.select);
  }

  for (final afterReorder in [false, true]) {
    testWidgets(
      'Select on TV starts on the first channel, after Reorder $afterReorder',
      (tester) async {
        await openTvChannels(tester, 30);
        if (afterReorder) {
          await pressTv(tester, LogicalKeyboardKey.arrowDown);
          await pressSelectAfterReorder(tester);
        } else {
          await pressSelect(tester);
        }
        expect(onRow(tester, 1), isTrue);
        expect(directory(tester).pixels, 0);
        expect(find.text('0 selected'), findsOneWidget);
        await pressTv(tester, LogicalKeyboardKey.select);
        expect(find.text('1 selected'), findsOneWidget);
        expect(onRow(tester, 1), isTrue);
        await pressTv(tester, LogicalKeyboardKey.arrowDown);
        expect(onRow(tester, 2), isTrue);
        await pressTv(tester, LogicalKeyboardKey.escape);
        expect(focusOn(tester, find.text('Select')), isTrue);
      },
    );
  }

  for (final large in [false, true]) {
    testWidgets('Select on TV leaves a scrolled list where it is, '
        'large focus $large', (tester) async {
      final fixture = await openTvChannels(tester, 30);
      fixture.controller.fixtureActor.publishSettings(
        fixture.controller.settings.copyWith(largeFocusIndicators: large),
      );
      await tester.pumpAndSettle();
      await pressTv(tester, LogicalKeyboardKey.arrowDown);
      await walkTo(tester, LogicalKeyboardKey.arrowRight, find.text('Select'));
      for (final offset in [500.0, 511.0, 0.0]) {
        directory(tester).jumpTo(offset);
        await tester.pumpAndSettle();
        await pressTv(tester, LogicalKeyboardKey.select);
        expect(directory(tester).pixels, offset);
        final view = tester.getRect(
          find
              .descendant(
                of: find.byType(ChannelsView),
                matching: find.byType(ListView),
              )
              .first,
        );
        Rect row(int channel) =>
            tester.getRect(find.byKey(ValueKey('channel-row-c$channel')));
        final focused = [
          for (var i = 1; i <= 30; i++)
            if (find.byKey(ValueKey('channel-row-c$i')).evaluate().isNotEmpty &&
                onRow(tester, i))
              i,
        ].single;
        expect(row(focused).top, greaterThanOrEqualTo(view.top - .01));
        expect(row(focused).bottom, lessThanOrEqualTo(view.bottom + .01));
        if (find
            .byKey(ValueKey('channel-row-c${focused - 1}'))
            .evaluate()
            .isNotEmpty) {
          expect(
            row(focused - 1).top,
            lessThan(view.top + (large ? 6 : 0)),
            reason: 'the row before $focused is not whole in view',
          );
        }
        expect(focused == 1, offset == 0);
        await pressTv(tester, LogicalKeyboardKey.escape);
        expect(focusOn(tester, find.text('Select')), isTrue);
      }
    });
  }

  testWidgets('Select on TV grouped by source starts on a channel, or on a '
      'closed group', (tester) async {
    await openTvChannels(tester, 4);
    await _chooseDirectoryView(tester, 'Grouped by source');
    final group = find.byKey(const ValueKey('channel-group-custom'));
    final heading = find.descendant(of: group, matching: find.text('Custom'));
    final first = find.byKey(const ValueKey('channel-row-c1'));
    for (var round = 0; round < 2; round++) {
      final open = first.evaluate().isNotEmpty;
      Focus.of(tester.element(find.text('Select'))).requestFocus();
      await tester.pumpAndSettle();
      await pressTv(tester, LogicalKeyboardKey.select);
      expect(find.text('0 selected'), findsOneWidget);
      expect(open ? onRow(tester, 1) : focusOn(tester, heading), isTrue);
      await pressTv(tester, LogicalKeyboardKey.escape);
      await tester.tap(group);
      await tester.pumpAndSettle();
      expect(first.evaluate().isNotEmpty, !open);
    }
  });

  for (final afterReorder in [false, true]) {
    testWidgets('Select on TV without a match starts on Cancel, '
        'after Reorder $afterReorder', (tester) async {
      await openTvChannels(tester, 4);
      await tester.enterText(find.byKey(const Key('channels-search')), 'zzz');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      if (afterReorder) {
        await pressSelectAfterReorder(tester);
      } else {
        await walkTo(
          tester,
          LogicalKeyboardKey.arrowRight,
          find.text('Select'),
        );
        await pressTv(tester, LogicalKeyboardKey.select);
      }
      expect(find.text('No matching channels'), findsOneWidget);
      expect(focusOn(tester, find.text('Cancel')), isTrue);
      await pressTv(tester, LogicalKeyboardKey.select);
      expect(focusOn(tester, find.text('Select')), isTrue);
    });
  }

  testWidgets('no row keeps the fill of a row that left the selection', (
    tester,
  ) async {
    await openTvChannels(tester, 4);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    for (final id in ['c1', 'c2', 'c3']) {
      await tester.tap(find.byKey(ValueKey('channel-row-$id')));
      await tester.pumpAndSettle();
    }
    Focus.of(tester.element(find.text('3 selected'))).requestFocus();
    await tester.pumpAndSettle();
    await pressTv(tester, LogicalKeyboardKey.select);
    Color? fill(String id) {
      final box = tester.widget<Container>(
        find
            .ancestor(
              of: find.byKey(ValueKey('channel-row-$id')),
              matching: find.byType(Container),
            )
            .first,
      );
      return (box.decoration! as BoxDecoration).color;
    }

    final roles = LineupTheme.of(tester.element(find.byType(ChannelsView)));
    await pressTv(tester, LogicalKeyboardKey.arrowDown);
    expect(fill('c1'), roles.focusedSurface);
    await pressTv(tester, LogicalKeyboardKey.select);
    expect(find.byKey(const ValueKey('channel-row-c1')), findsNothing);
    expect(find.text('2 selected'), findsOneWidget);
    for (final id in ['c2', 'c3']) {
      expect(fill(id), isNot(roles.focusedSurface), reason: id);
    }
    // And the row that is reached next has it alone.
    await pressTv(tester, LogicalKeyboardKey.arrowDown);
    expect(
      [fill('c2'), fill('c3')].where((color) => color == roles.focusedSurface),
      hasLength(1),
    );
  });

  for (final grouped in [false, true]) {
    testWidgets('rows keep their state and focus when another one leaves, '
        'grouped $grouped', (tester) async {
      final fixture = await openTvChannels(tester, 4);
      if (grouped) {
        await _chooseDirectoryView(tester, 'Grouped by source');
        if (find.byKey(const ValueKey('channel-row-c1')).evaluate().isEmpty) {
          await tester.tap(find.byKey(const ValueKey('channel-group-custom')));
          await tester.pumpAndSettle();
        }
      }
      final row = find.byKey(const ValueKey('channel-row-c3'));
      State surface() => tester.state(
        find.ancestor(of: row, matching: find.byType(LineupRowSurface)).first,
      );
      final focus = tester
          .widgetList<Focus>(
            find.descendant(of: row, matching: find.byType(Focus)),
          )
          .map((widget) => widget.focusNode)
          .firstWhere((node) => node?.debugLabel == 'Open Channel 3')!;
      focus.requestFocus();
      await tester.pumpAndSettle();
      final before = surface();
      fixture.controller.fixtureActor.replaceChannels([
        for (final channel in fixture.controller.channels)
          if (channel.id != 'c1') channel,
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('channel-row-c1')), findsNothing);
      expect(surface(), same(before));
      expect(focus.hasPrimaryFocus, isTrue);
    });
  }

  for (final isTv in [false, true]) {
    final device = isTv ? 'TV' : 'desktop';
    Future<void> open(WidgetTester tester, List<Channel> channels) async {
      await tester.runAsync(loadPinnedTestFonts);
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = UiFixture(
        profile: profileFor(isTv),
        scenario: LineupScenario(stage: SetupStage.ready, channels: channels),
      );
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(fixture.build());
      await tester.pumpAndSettle();
      await openDestination(tester, 'Channels');
    }

    testWidgets('$device numbers and their heading share a right edge', (
      tester,
    ) async {
      await open(tester, [
        _channel('one', 1, 'First'),
        _channel('two', 104, 'Second'),
      ]);
      double glyphRight(String text) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        );
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: text.length),
            )
            .last;
        return paragraph.localToGlobal(Offset(box.right, box.top)).dx;
      }

      void expectAligned(List<String> values) {
        for (final value in values) {
          expect(
            glyphRight(value),
            closeTo(glyphRight('No.'), .5),
            reason: value,
          );
        }
      }

      final select = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Select'),
      );
      final reorder = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Reorder channels'),
      );
      expect(select.top, reorder.top);
      expect(
        reorder.left - select.right,
        closeTo(
          8 * LineupCanvas.scaleOf(tester.element(find.byType(ChannelsView))),
          .1,
        ),
      );

      expectAligned(['1', '104']);
      await _chooseDirectoryView(tester, 'Grouped by source');
      expectAligned(['1', '104']);
      await _chooseDirectoryView(tester, 'Channel order');
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expectAligned(['1', '104']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reorder channels'));
      await tester.pumpAndSettle();
      expectAligned(['1', '104']);
      await tester.tap(find.byTooltip('Move First down'));
      await tester.pumpAndSettle();
      expectAligned(['1 → 104', '104 → 1']);
    });

    testWidgets('$device delete confirmation tells same-name channels apart', (
      tester,
    ) async {
      await open(tester, [
        _channel('tv', 1, 'Drama', sourceLibraries: const {'tv': 'TV Shows'}),
        _channel(
          'film',
          2,
          'Drama',
          sourceLibraries: const {'movies': 'Movies'},
        ),
        _channel(
          'other',
          3,
          'Comedy',
          sourceLibraries: const {'movies': 'Movies'},
        ),
        _channel(
          'mix',
          4,
          'Drama',
          sourceLibraries: const {'tv': 'TV Shows', 'kids': 'Kids TV'},
        ),
      ]);
      InlineSpan name(String id) => tester
          .renderObject<RenderParagraph>(
            find
                .descendant(
                  of: find.byKey(ValueKey('delete-dialog-row-$id')),
                  matching: find.byType(RichText),
                )
                .last,
          )
          .text;
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      // The other Drama stays in the lineup, outside this selection.
      await tester.tap(find.byKey(const ValueKey('channel-row-film')));
      await tester.tap(find.byKey(const ValueKey('channel-row-other')));
      await tester.tap(find.byKey(const ValueKey('channel-row-mix')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete selected'));
      await tester.pumpAndSettle();
      expect(
        name('film').toPlainText(includeSemanticsLabels: false),
        'Drama · Movies',
      );
      expect(
        name('mix').toPlainText(includeSemanticsLabels: false),
        'Drama · TV Shows, Kids TV',
      );
      expect(name('film').toPlainText(), 'Drama, Movies library');
      expect(name('other').toPlainText(), 'Comedy');
    });
  }
}

Channel _channel(
  String id,
  int number,
  String name, {
  bool generated = false,
  ChannelKind kind = ChannelKind.unknown,
  ContentSource? source,
  Map<String, String> sourceLibraries = const {},
}) => Channel(
  id: id,
  number: number,
  name: name,
  source:
      source ??
      ManualSource([
        ChannelItem(
          id: '$id-program',
          title: '$name program',
          duration: const Duration(minutes: 30),
        ),
      ]),
  playbackMode: PlaybackMode.sequential,
  anchor: DateTime.utc(2026),
  shuffleSeed: number,
  builderKey: generated ? 'generated:$id' : null,
  kind: kind,
  sourceLibraries: sourceLibraries,
);

class _DirectoryWatchController extends FixtureController {
  _DirectoryWatchController({super.scenario});

  String? requestedItem;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      buildChannelSchedule(channel, (channel.source as ManualSource).items);

  @override
  LineupPlaybackRequest playbackFor(String itemId) {
    requestedItem = itemId;
    return LineupPlaybackRequest.parts([
      LineupPlaybackPart(
        uri: Uri.parse('https://synthetic.invalid/fixture'),
        duration: const Duration(minutes: 30),
      ),
    ]);
  }
}

class _RecordingDirectoryController extends FixtureController {
  _RecordingDirectoryController({super.scenario});

  Completer<void>? pendingDelete;
  Completer<void>? pendingFavorite;
  bool favoriteFailure = false;

  @override
  Future<void> setFavorite(String channelId, bool favorite) async {
    if (favoriteFailure) {
      favoriteFailure = false;
      throw StateError('synthetic favourite failure');
    }
    await pendingFavorite?.future;
    await super.setFavorite(channelId, favorite);
  }

  Completer<void>? pendingReorder;
  Object? deleteFailure;
  Object? reorderFailure;
  int deleteCalls = 0;
  int reorderCalls = 0;
  final deleteRequests = <List<Channel>>[];
  final reorderRequests = <List<String>>[];
  List<Channel> deleted = const [];
  List<Channel> reorderBase = const [];
  List<String> orderedIds = const [];

  @override
  Future<void> deleteChannels({required List<Channel> expectedChannels}) async {
    deleteCalls++;
    deleteRequests.add(List.unmodifiable(expectedChannels));
    deleted = List.unmodifiable(expectedChannels);
    await pendingDelete?.future;
    if (deleteFailure case final failure?) {
      deleteFailure = null;
      // The fixture injects arbitrary failures to exercise propagation.
      // ignore: only_throw_errors
      throw failure;
    }
    final ids = expectedChannels.map((channel) => channel.id).toSet();
    fixtureActor.replaceChannels(
      channels.where((channel) => !ids.contains(channel.id)).toList(),
    );
    notifyListeners();
  }

  @override
  Future<void> reorderChannels({
    required List<Channel> expectedLineup,
    required List<String> orderedChannelIds,
  }) async {
    reorderCalls++;
    reorderRequests.add(List.unmodifiable(orderedChannelIds));
    reorderBase = List.unmodifiable(expectedLineup);
    orderedIds = List.unmodifiable(orderedChannelIds);
    await pendingReorder?.future;
    if (reorderFailure case final failure?) {
      reorderFailure = null;
      // The fixture injects arbitrary failures to exercise propagation.
      // ignore: only_throw_errors
      throw failure;
    }
  }
}

Future<void> _chooseDirectoryView(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('channels-view')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Channel _sourceChannel(
  String id,
  int number,
  String name,
  LibraryFilter filter,
) => _channel(
  id,
  number,
  name,
  generated: true,
  source: LibrarySource(
    libraryId: 'movies',
    libraryType: PlexLibraryType.movie,
    filters: {
      filter: [name],
    },
  ),
);

class _GroupedScheduleController extends FixtureController {
  _GroupedScheduleController({super.scenario});
  final requests = <String>[];
  final release = Completer<void>();

  Future<ScheduleIndex> loadDirectorySchedule(Channel channel) async {
    requests.add(channel.id);
    await release.future;
    return loadScheduleFor(channel);
  }

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      buildChannelSchedule(channel, (channel.source as ManualSource).items);
}

class _FailedScheduleController extends FixtureController {
  _FailedScheduleController({super.scenario});
  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      throw StateError('Synthetic schedule failure');
}
