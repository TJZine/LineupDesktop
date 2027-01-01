import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:material_ui/material_ui.dart';

import '../support/ui_fixture.dart';

const _tablet = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);
const _enter = LogicalKeyboardKey.enter;
const _numpadEnter = LogicalKeyboardKey.numpadEnter;
const _select = LogicalKeyboardKey.select;
const _down = LogicalKeyboardKey.arrowDown;

/// A press that moves the focus, in the page or into a dialog, does one thing
/// however long the key is held.
///
/// To add a place: open its page, focus the control and call [_Page.hold] with
/// a text that changes with everything the held key could do there. `actsAfter`
/// says that the control which took the focus acts on a new press.
void main() {
  for (final (device, profile) in [
    ('TV', tvProfile),
    ('desktop', desktopProfile),
    ('tablet', _tablet),
  ]) {
    final tv = profile.isTv;
    // A Mac keyboard has no Select.
    for (final key in [
      _enter,
      profile == desktopProfile ? _numpadEnter : _select,
    ]) {
      void held(String name, Future<void> Function(_Page page) body) =>
          testWidgets('$name, $device, ${key.keyLabel}', (tester) async {
            debugDefaultTargetPlatformOverride = profile.host;
            tester.view
              ..devicePixelRatio = 1
              ..physicalSize = tv
                  ? const Size(1920, 1080)
                  : const Size(1366, 1024);
            addTearDown(tester.view.reset);
            try {
              await body(_Page(tester, profile, key));
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(seconds: 1));
            } finally {
              debugDefaultTargetPlatformOverride = null;
            }
          });

      held('Replace source and Keep the mix', (page) async {
        await page.openStudio(_mix());
        final replace = find.text('Replace source');
        final keep = find.text('Keep the mix');
        // Library has filters, a mix hasn't.
        String state() => page.shown([replace, keep, find.text('+ Filter')]);
        await page.focus(replace);
        await page.hold(state, actsAfter: true);
        await page.focus(keep);
        await page.hold(state, actsAfter: true);
        expect(keep, findsOneWidget);
      });

      held('Back to results keeps the pending selection', (page) async {
        await page.openStudio(
          _controller([_channel(1, 'One', const ManualSource([]))]),
        );
        await page.focus(find.text('Select'));
        await page.press();
        for (var i = 0; i < 2; i++) {
          await page.focus(
            find.descendant(
              of: find.byKey(Key('studio-result-item-$i')),
              matching: find.text('Program $i'),
            ),
          );
          await page.press();
        }
        final show = find.text('Show selected');
        final back = find.text('Back to results');
        final add = find.text('Add selected (2)');
        expect(add, findsOneWidget);
        await page.focus(show);
        await page.press();
        await page.focus(back);
        await page.hold(
          () => page.shown([back, add, show]),
          actsAfter: false,
          fresh: false,
        );
        expect(back, findsNothing);
        expect(add, findsOneWidget);
        expect(Focus.of(page.tester.element(show)).hasPrimaryFocus, isTrue);
        expect(show.hitTestable(), findsOneWidget);
        await page.focus(find.text('Cancel'));
        await page.press();
        expect(show, findsNothing);
        expect(find.text('Select'), findsOneWidget);
      });

      held('a program further down the schedule', (page) async {
        await page.openStudio(_library());
        final list = find.byKey(const Key('air-check-schedule-list'));
        final row = find.descendant(of: list, matching: find.text('Program 3'));
        await page.tester.ensureVisible(row.first);
        await page.focus(row.first);
        await page.hold(
          () => page.shown([find.text('Back to now')]),
          actsAfter: true,
        );
        expect(find.text('Back to now'), findsNothing);
      });

      held('Select and Cancel in Manage channels', (page) async {
        await page.openChannels(3);
        // The mode, and how many channels are ticked.
        String state() {
          final ticked = page.tester
              .widgetList<Checkbox>(find.byType(Checkbox))
              .where((box) => box.value ?? false);
          return '${page.shown([find.text('Clear selection')])} '
              '${ticked.length}';
        }

        // The phone layout, also of a tablet, has Select in its menu.
        if (profile.isHandheld) return;
        await page.focus(find.text('Select'));
        // On TV the first row takes the focus, and a new press ticks it.
        await page.hold(state, actsAfter: tv);
        await page.focus(find.text('Cancel'));
        await page.hold(state, actsAfter: false, fresh: false);
      });

      held('Record redacted diagnostics', (page) async {
        final controller = await page.openChannels(1);
        await openDestination(page.tester, 'Settings');
        await page.settle();
        await page.tester.tap(find.text('Support').first);
        await page.settle();
        final row = find.text('Record redacted diagnostics');
        await page.tester.ensureVisible(row);
        await page.settle();
        final control = find.descendant(
          of: find.byType(Switch),
          matching: find.byType(CustomPaint),
        );
        await page.focus(control.first);
        await page.hold(
          () => '${controller.settings.diagnosticsEnabled}',
          actsAfter: true,
        );
      });

      held('+ Filter', (page) async {
        await page.openStudio(_library());
        await page.focus(find.text('+ Filter'));
        await page.hold(
          () => page.shown([find.byKey(const Key('studio-filter-criteria'))]),
          actsAfter: tv,
        );
      });

      for (final (choice, title) in [
        ('Use saved version…', 'Use the saved version?'),
        ('Replace saved version with my draft…', 'Replace the saved version?'),
      ]) {
        held(title, (page) async {
          final controller = _library();
          await page.openStudio(controller);
          await page.tester.enterText(
            find.byKey(const Key('studio-name')),
            'Mine',
          );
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
          await page.focus(find.text(choice));
          await page.hold(
            () =>
                '${page.shown([find.text(title), find.text('Mine')])}'
                '${controller.channels.single.name}',
            actsAfter: tv,
          );
          expect(controller.channels.single.name, 'Theirs');
          expect(find.text('Mine'), findsWidgets);
        });
      }

      for (final count in [1, 3]) {
        held('Reorder channels with $count', (page) async {
          await page.openChannels(count);
          await page.focus(find.text('Reorder channels'));
          await page.hold(page.order, actsAfter: tv);
        });
      }

      if (key == (tv ? _select : _enter)) {
        held('repeats before layout never move a neighboring channel', (
          page,
        ) async {
          await page.startReorder(3);
          await page.focusTooltip('Move Channel 1 down');
          await page.tester.sendKeyDownEvent(key);
          await page.tester.sendKeyRepeatEvent(key);
          await page.tester.sendKeyRepeatEvent(key);
          await page.tester.sendKeyUpEvent(key);
          await page.settle();
          // The handheld shell consumes activation repeats, even on a stepper.
          if (profile.isHandheld) {
            page.checkPosition(2, page.arrow('down'));
          } else {
            page.checkPosition(3, page.arrow('up'));
          }
        });

        held('Move to… follows the channel across the list', (page) async {
          await page.startReorder(40);
          await page.focus(find.text('Cancel'));
          final tester = page.tester;
          final move = find.descendant(
            of: page.firstChannel,
            matching: find.text('Move to…'),
          );
          await page.focus(move);
          for (final (title, action, number) in [
            ('Channel 40', 'After', 40),
            ('', 'Cancel', 40),
            ('Channel 2', 'Before', 1),
          ]) {
            await page.press();
            final dialog = find.byType(AlertDialog);
            if (title.isNotEmpty) {
              await tester.enterText(
                find.descendant(of: dialog, matching: find.byType(TextField)),
                title,
              );
              await page.settle();
            }
            await page.focus(
              find.descendant(of: dialog, matching: find.text(action)).first,
            );
            await page.press();
            await tester.pumpAndSettle();
            page.checkPosition(number, move);
          }
        });

        held('single arrow presses follow the row at both edges', (page) async {
          await page.startReorder(40);
          await page.focusTooltip('Move Channel 1 down');
          for (var i = 2; i <= 16; i++) {
            await page.press();
            page.checkPosition(i, page.arrow('down'));
          }
          await page.focusTooltip('Move Channel 1 up');
          for (var i = 15; i >= 1; i--) {
            await page.press();
            page.checkPosition(i, page.arrow(i == 1 ? 'down' : 'up'));
          }
        });
      }

      if (profile == desktopProfile && key == _enter) {
        held('mouse moves and dragging leave navigation alone', (page) async {
          await page.startReorder(40);
          final tester = page.tester;
          final list = find.byKey(const Key('channels-reorder-list'));
          final scroll = tester
              .state<ScrollableState>(
                find.descendant(of: list, matching: find.byType(Scrollable)),
              )
              .position;
          final cancel = find.text('Cancel');
          await page.focus(cancel);
          final focus = FocusManager.instance.primaryFocus;
          final last =
              tester
                  .widget<ReorderableDragStartListener>(
                    find
                        .byType(ReorderableDragStartListener)
                        .hitTestable()
                        .last,
                  )
                  .index +
              1;
          await tester.tap(
            find.byTooltip('Move Channel $last down'),
            kind: PointerDeviceKind.mouse,
          );
          await page.settle();
          expect(find.text('$last → ${last + 1}'), findsOneWidget);
          expect(scroll.pixels, 0);
          expect(FocusManager.instance.primaryFocus, same(focus));
          final handle = find.descendant(
            of: page.firstChannel,
            matching: find.byIcon(Icons.drag_handle),
          );
          final height = tester.getSize(page.firstChannel).height;
          await tester.drag(
            handle,
            Offset(0, height * 1.5),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: page.firstChannel,
              matching: find.textContaining('1 → '),
            ),
            findsOneWidget,
          );
          expect(scroll.pixels, 0);
          expect(FocusManager.instance.primaryFocus, same(focus));
        });

        held('navigation during a distant move keeps its focus', (page) async {
          await page.startReorder(80);
          final tester = page.tester;
          await page.focus(
            find.descendant(
              of: page.firstChannel,
              matching: find.text('Move to…'),
            ),
          );
          await page.press();
          await tester.enterText(find.byType(TextField), 'Channel 80');
          await page.settle();
          await page.focus(find.text('After'));
          await tester.sendKeyEvent(key);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final focus = FocusManager.instance.primaryFocus;
          expect(focus, isNot(isA<FocusScopeNode>()));
          await tester.pumpAndSettle();
          expect(FocusManager.instance.primaryFocus, same(focus));
        });
      }

      if (profile.isHandheld) continue;
      for (final count in [3, 40]) {
        held('a held move arrow follows its channel through $count rows', (
          page,
        ) async {
          await page.startReorder(count);
          // The framework can restore this control when an arrow turns off.
          await page.focus(find.text('Cancel'));
          await page.focusTooltip('Move Channel 1 down');
          for (final down in [true, false]) {
            final tester = page.tester;
            final pressed = FocusManager.instance.primaryFocus;
            await tester.sendKeyDownEvent(key);
            for (var i = 1; i < count; i++) {
              if (i > 1) await tester.sendKeyRepeatEvent(key);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 30));
              final atEnd = i == count - 1;
              if (!atEnd) {
                expect(FocusManager.instance.primaryFocus, same(pressed));
              }
              page.checkPosition(
                down ? i + 1 : count - i,
                page.arrow(down != atEnd ? 'down' : 'up'),
              );
            }
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyRepeatEvent(key);
              await page.settle();
              page.checkPosition(
                down ? count : 1,
                page.arrow(down ? 'up' : 'down'),
              );
            }
            await tester.sendKeyUpEvent(key);
          }
        });
      }
    }
  }

  for (final key in [_enter, _select]) {
    testWidgets('a row menu, its dialog and Back, ${key.keyLabel}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      try {
        final page = _Page(tester, tvProfile, key);
        await page.openChannels(3);
        final menu = find.text('Delete…');
        final dialog = find.byKey(const ValueKey('delete-dialog-row-c2'));
        String state() => page.shown([menu, dialog]);
        // Long Select on the row opens the menu, and holding on chooses
        // nothing there.
        await page.focus(find.text('Channel 2'));
        await tester.sendKeyDownEvent(key);
        await tester.pump(const Duration(milliseconds: 600));
        await page.settle();
        expect(menu, findsOneWidget);
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyRepeatEvent(key);
          await page.settle();
          expect(menu, findsOneWidget);
        }
        await tester.sendKeyUpEvent(key);
        await page.settle();
        expect(menu, findsOneWidget);
        for (var i = 0; i < 3; i++) {
          await page.press(_down);
        }
        await page.hold(state, actsAfter: false, fresh: false);
        expect(dialog, findsOneWidget);
        await tester.binding.handlePopRoute();
        await page.settle();
        expect(dialog, findsNothing);
        await tester.sendKeyDownEvent(key);
        await tester.pump(const Duration(milliseconds: 600));
        await page.settle();
        expect(menu, findsOneWidget);
        await tester.sendKeyUpEvent(key);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}

class _Page {
  _Page(this.tester, this.profile, this.key);
  final WidgetTester tester;
  final DeviceProfile profile;
  final LogicalKeyboardKey key;

  Future<void> openStudio(FixtureController controller) async {
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profile.formFactor,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: DeviceProfileScope(
            profile: profile,
            child: LineupCanvas(child: child!),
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

  Future<FixtureController> openChannels(int count) async {
    final controller = _controller([
      for (var i = 1; i <= count; i++)
        _channel(i, 'Channel $i', _tvSource, id: 'c$i'),
    ]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      UiFixture(
        controller: controller,
        profile: profile,
        guideClock: () => DateTime.utc(2026, 1, 15, 3),
      ).build(),
    );
    await settle();
    await openDestination(tester, 'Channels');
    await settle();
    return controller;
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> press([LogicalKeyboardKey? other]) async {
    await tester.sendKeyEvent(other ?? key);
    await settle();
  }

  Future<void> focus(Finder label) async {
    await tester.ensureVisible(label);
    await settle();
    FocusNode? node = Focus.of(tester.element(label));
    while (node != null && !node.canRequestFocus) {
      node = node.parent;
    }
    node!.requestFocus();
    await settle();
    expect(node.hasPrimaryFocus, isTrue);
  }

  Future<void> focusTooltip(String tooltip) => focus(
    find
        .descendant(of: find.byTooltip(tooltip), matching: find.byType(Icon))
        .first,
  );

  String shown(List<Finder> parts) =>
      [for (final part in parts) part.evaluate().length].join(' ');

  /// The names in the reorder list from first to last, or the ordinary page.
  String order() {
    if (find.byKey(const Key('channels-reorder-list')).evaluate().isEmpty) {
      return 'not reordering';
    }
    // From the list itself, which builds only the rows in view.
    final list = tester.widget<ReorderableListView>(
      find.byKey(const Key('channels-reorder-list')),
    );
    final context = tester.element(find.byType(ReorderableListView));
    return [
      for (var i = 0; i < list.itemCount; i++)
        'Channel ${switch (list.itemBuilder(context, i).key) {
          ValueKey<String>(:final value) => value.substring('reorder-c'.length),
          _ => '?',
        }},',
    ].join();
  }

  Future<void> startReorder(int count) async {
    await openChannels(count);
    await focus(find.text('Reorder channels'));
    await press();
  }

  Finder get firstChannel => find.byKey(const ValueKey('reorder-c1'));

  Finder arrow(String direction) => find
      .descendant(
        of: find.byTooltip('Move Channel 1 $direction'),
        matching: find.byType(Icon),
      )
      .first;

  void checkPosition(int number, Finder control) {
    final list = tester.getRect(find.byKey(const Key('channels-reorder-list')));
    final row = tester.getRect(firstChannel);
    expect(
      find.descendant(
        of: firstChannel,
        matching: find.text(number == 1 ? '1' : '1 → $number'),
      ),
      findsOneWidget,
    );
    expect(
      Focus.of(tester.element(control)).hasPrimaryFocus,
      isTrue,
      reason: 'Focused: ${FocusManager.instance.primaryFocus}',
    );
    expect(row.top, greaterThanOrEqualTo(list.top - .01));
    expect(row.bottom, lessThanOrEqualTo(list.bottom + .01));
  }

  /// Holds the key on the focused control. After the press itself nothing
  /// changes until a new one.
  Future<void> hold(
    String Function() state, {
    required bool actsAfter,
    bool fresh = true,
  }) async {
    final before = state();
    await tester.sendKeyDownEvent(key);
    await settle();
    final after = state();
    expect(after, isNot(before));
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyRepeatEvent(key);
      await settle();
      expect(state(), after, reason: 'repeat $i');
    }
    await tester.sendKeyUpEvent(key);
    await settle();
    expect(state(), after, reason: 'key up');
    if (!fresh) return;
    await press();
    if (actsAfter) expect(state(), isNot(after), reason: 'a new press');
  }
}

const _tvSource = LibrarySource(
  libraryId: 'tv',
  libraryType: PlexLibraryType.show,
);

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

_Controller _controller(List<Channel> channels) => _Controller(
  scenario: LineupScenario(
    stage: SetupStage.ready,
    availableMedia: [
      for (var i = 0; i < 6; i++)
        PlexMediaItem(
          id: 'item-$i',
          title: 'Program $i',
          type: 'episode',
          libraryId: 'tv',
          grandparentTitle: 'Show',
          grandparentRatingKey: 'show',
          seasonNumber: 1,
          episodeNumber: i + 1,
          duration: const Duration(minutes: 30),
          genres: const ['Drama'],
          parts: [PlexMediaPart(path: '/p/$i')],
        ),
    ],
    libraries: const [
      PlexLibrary(id: 'tv', title: 'TV Shows', type: PlexLibraryType.show),
    ],
    selectedLibraryIds: const {'tv'},
    libraryScanStatus: LibraryScanStatus.complete,
    channels: channels,
  ),
);

Channel _channel(int number, String name, ContentSource source, {String? id}) =>
    Channel(
      id: id ?? name,
      number: number,
      name: name,
      source: source,
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime.utc(2026),
      shuffleSeed: number,
    );

FixtureController _library() =>
    _controller([_channel(1, 'One', _tvSource, id: 'one')]);

FixtureController _mix() => _controller([
  _channel(
    1,
    'One',
    const MixedSource(sources: [_tvSource, _tvSource]),
    id: 'one',
  ),
]);
