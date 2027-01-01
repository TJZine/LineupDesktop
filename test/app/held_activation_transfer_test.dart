import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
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

      if (profile.isHandheld) continue;

      held('a move arrow goes on moving its channel', (page) async {
        await page.openChannels(12);
        await page.focus(find.text('Reorder channels'));
        await page.press();
        await page.focusTooltip('Move Channel 1 down');
        await page.tester.sendKeyDownEvent(key);
        await page.settle();
        for (var i = 2; i <= 8; i++) {
          expect(page.order().indexOf('Channel 1,'), page.nth(i));
          await page.tester.sendKeyRepeatEvent(key);
          await page.settle();
        }
        // Past the end nothing else moves or acts.
        for (var i = 0; i < 6; i++) {
          await page.tester.sendKeyRepeatEvent(key);
          await page.settle();
        }
        final order = page.order();
        expect(order, endsWith('Channel 12,Channel 1,'));
        await page.tester.sendKeyRepeatEvent(key);
        await page.settle();
        expect(page.order(), order);
        await page.tester.sendKeyUpEvent(key);
        // The list doesn't follow the row.
        final scroll = page.tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byKey(const Key('channels-reorder-list')),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        scroll.jumpTo(scroll.maxScrollExtent);
        await page.settle();
        await page.focusTooltip('Move Channel 1 up');
        await page.tester.sendKeyDownEvent(key);
        for (var i = 0; i < 14; i++) {
          await page.settle();
          await page.tester.sendKeyRepeatEvent(key);
        }
        await page.tester.sendKeyUpEvent(key);
        await page.settle();
        expect(page.order(), startsWith('Channel 1,Channel 2,'));
      });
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

  /// Where the row at [index] begins in [order], when Channel 1 is there.
  int nth(int index) =>
      [for (var i = 2; i <= index; i++) 'Channel $i,'].join().length;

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
