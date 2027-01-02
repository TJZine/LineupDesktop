import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/app/channel_air_check.dart';
import 'package:lineup_desktop/app/channel_setup_view.dart';
import 'package:lineup_desktop/app/channel_studio_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/settings_view.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_builder.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_ui.dart';
import 'package:lineup_desktop/ui/app_theme.dart';

import '../support/ui_fixture.dart';

Widget _desktopCanvasBuilder(BuildContext context, Widget? child) =>
    DeviceProfileScope(
      profile: desktopProfile,
      child: LineupCanvas(child: child ?? const SizedBox.shrink()),
    );

void main() {
  testWidgets('profile cards expose one complete semantic control', (
    tester,
  ) async {
    const profile = PlexHomeUser(
      id: 'movies',
      name: 'Movies',
      protected: false,
    );
    final controller = FixtureController(
      scenario: const LineupScenario(
        stage: SetupStage.profiles,
        profile: profile,
        profiles: [profile],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('profile-card-movies'));
    final semantics = find
        .descendant(of: card, matching: find.byType(Semantics))
        .first;
    final node = tester.getSemantics(semantics);
    expect(node.getSemanticsData().label, contains('Movies'));
    expect(
      node,
      matchesSemantics(
        hasEnabledState: true,
        isEnabled: true,
        hasSelectedState: true,
        isSelected: true,
        isButton: true,
        isFocusable: true,
        isFocused: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
  });

  testWidgets('Studio fields expose one complete semantic control', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [_channel],
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: {'movies'},
        availableMedia: [
          PlexMediaItem(
            id: 'member',
            title: 'Collection member',
            type: 'movie',
            duration: const Duration(minutes: 30),
            libraryId: 'movies',
            collections: const ['Library collection'],
            parts: [PlexMediaPart(path: '/collection-member')],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: _studio(controller, _channel),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('studio-filter-collection'));
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(field),
      matchesSemantics(
        label: 'Collection',
        value: 'Any collection',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    expect(find.text('Media type'), findsNothing);
  });

  testWidgets('disabled navigation rows retain selection semantics', (
    tester,
  ) async {
    for (final selected in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: _desktopCanvasBuilder,
          home: LineupNavigationRow(
            key: const ValueKey('navigation-row'),
            selected: selected,
            onPressed: null,
            child: const Text('Movies'),
          ),
        ),
      );

      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('navigation-row')))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        selected ? ui.Tristate.isTrue : ui.Tristate.isFalse,
      );
      final disabled = tester
          .getSemantics(find.widgetWithText(TextButton, 'Movies'))
          .getSemanticsData();
      expect(disabled.flagsCollection.isEnabled, ui.Tristate.isFalse);
      expect(disabled.hasAction(ui.SemanticsAction.tap), isFalse);
      final label = tester.element(find.text('Movies'));
      expect(
        DefaultTextStyle.of(label).style.color,
        LineupTheme.of(label).secondaryText.withValues(alpha: .45),
      );
    }
  });

  testWidgets('Swiss notices keep square production corners', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        theme: LineupTheme.forName(LineupThemeName.swiss),
        home: const LineupNotice(message: 'Unavailable'),
      ),
    );

    final notice = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(LineupNotice),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(
      (notice.decoration! as BoxDecoration).borderRadius,
      BorderRadius.zero,
    );
  });

  testWidgets('Swiss TV profile uses the Large avatar ring on a clear tile', (
    tester,
  ) async {
    const profile = PlexHomeUser(
      id: 'movies',
      name: 'Movies',
      protected: false,
    );
    final controller = FixtureController(
      scenario: const LineupScenario(
        settings: LineupSettings(
          theme: LineupThemeName.swiss,
          largeFocusIndicators: true,
        ),
        stage: SetupStage.profiles,
        profile: profile,
        profiles: [profile],
      ),
    );
    addTearDown(controller.dispose);
    final fixture = UiFixture(
      controller: controller,
      profile: profileFor(true),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Movies'))
        .focusNode!
        .requestFocus();
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('profile-card-movies'));
    final ring = find.descendant(
      of: card,
      matching: find.byKey(const ValueKey('tv-profile-focus-ring')),
    );
    final decoration =
        tester
                .widget<DecoratedBox>(
                  find.descendant(
                    of: ring,
                    matching: find.byType(DecoratedBox),
                  ),
                )
                .decoration
            as BoxDecoration;
    expect(decoration.shape, BoxShape.circle);
    expect(decoration.border!.top.width, 5);
    expect(decoration.border!.top.color, const Color(0xFFC6EEDB));
    expect(LineupTheme.of(tester.element(ring)).panelRadius, 0);
    final materials = tester.widgetList<Material>(
      find.descendant(of: card, matching: find.byType(Material)),
    );
    expect(materials, isNotEmpty);
    expect(
      materials.every((material) => material.color == Colors.transparent),
      isTrue,
    );
  });

  testWidgets('management pages use their available width for compact layout', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: Align(
          child: SizedBox(
            width: 800,
            height: 700,
            child: LineupPage(
              title: 'Constrained page',
              actions: TextButton(
                onPressed: () {},
                child: const Text('Action'),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final contentBounds = tester.getRect(
      find.byKey(const ValueKey('lineup-page-content')),
    );
    final actionBounds = tester.getRect(find.text('Action'));
    final titleBounds = tester.getRect(find.text('Constrained page'));
    expect(contentBounds.intersect(actionBounds), actionBounds);
    expect(contentBounds.intersect(titleBounds), titleBounds);
    expect(actionBounds.top, greaterThan(titleBounds.bottom));
  });

  testWidgets('successful channel deletion clears a prior failure', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = FixtureController(
      store: _FailNextSaveStore(),
      scenario: LineupScenario(stage: SetupStage.ready, channels: [_channel]),
    );
    final fixture = UiFixture(controller: controller);
    await tester.pumpWidget(fixture.build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');

    await _confirmDelete(tester);
    expect(
      find.text(
        'The channel could not be deleted. No lineup changes were saved.',
      ),
      findsOneWidget,
    );
    expect(controller.channels, hasLength(1));
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Open Newsroom');

    await _confirmDelete(tester);
    expect(controller.channels, isEmpty);
    expect(
      find.text(
        'The channel could not be deleted. No lineup changes were saved.',
      ),
      findsNothing,
    );
  });

  testWidgets('manual channels hide the inapplicable watched-items control', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: const {'movies'},
      ),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await tester.tap(find.text('Add a custom channel'));
    await tester.pumpAndSettle();

    expect(find.text('Include watched items'), findsOneWidget);
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.ensureVisible(find.text('Hand-picked'));
    await tester.tap(find.text('Hand-picked'));
    await tester.pumpAndSettle();
    expect(find.text('Include watched items'), findsNothing);

    final libraryChoice = find.descendant(
      of: find.byKey(const Key('studio-source-choices')),
      matching: find.text('Library'),
    );
    await tester.ensureVisible(libraryChoice);
    await tester.tap(libraryChoice);
    await tester.pumpAndSettle();
    expect(find.text('Include watched items'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });

  testWidgets('channel editor reports a library removed while it is open', (
    tester,
  ) async {
    final fixture = UiFixture(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: const {'movies'},
      ),
    );
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Channels');
    await tester.tap(find.text('Add a custom channel'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Movies');

    fixture.controller.fixtureActor.discoverLibraries(
      const [],
      selectedLibraryIds: const {},
    );
    await tester.tap(find.text('Save channel'));
    await tester.pumpAndSettle();

    expect(find.text('Select a library.'), findsOneWidget);
  });

  testWidgets('Studio recovery honors keep editing and confirmed discard', (
    tester,
  ) async {
    final controller = _CountingSetupController(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    await tester.pumpWidget(UiFixture(controller: controller).build());
    await tester.pump();
    await tester.pump();
    await openDestination(tester, 'Channels');
    await tester.tap(find.text('Add a custom channel'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('studio-name')), 'Unsaved');
    await tester.pump();

    await tester.ensureVisible(find.text('Update lineup…'));
    await tester.tap(find.text('Update lineup…'));
    await tester.pumpAndSettle();
    expect(find.text('Open Update lineup?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(controller.setupEntries, 0);
    final studio = find.byType(ChannelStudioView);
    expect(studio, findsOneWidget);
    final view = tester.widget<ChannelStudioView>(studio);
    expect(view.mode, ChannelStudioMode.createCustom);
    expect(view.channel?.id, isNull);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.byKey(const Key('studio-status-tag')),
          matching: find.byWidgetPredicate(
            (widget) => widget is Semantics && widget.properties.header == true,
          ),
        ),
        matching: find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == 'Unsaved',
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

    await tester.ensureVisible(find.text('Update lineup…'));
    final recovery = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Update lineup…'),
    );
    recovery.onPressed!();
    recovery.onPressed!();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard draft and continue'));
    await tester.pumpAndSettle();
    expect(controller.setupEntries, 1);
    expect(controller.stage, SetupStage.channelSetup);
    expect(find.byType(ChannelStudioView), findsNothing);
  });

  testWidgets('manual channel edits retain unavailable selected items', (
    tester,
  ) async {
    const availableItem = ChannelItem(
      id: 'available',
      title: 'Available program',
      duration: Duration(minutes: 30),
    );
    const unavailableItem = ChannelItem(
      id: 'unavailable',
      title: 'Unavailable program',
      duration: Duration(minutes: 45),
    );
    final channel = Channel(
      id: 'manual',
      number: 8,
      name: 'Manual channel',
      source: const ManualSource([availableItem, unavailableItem]),
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime.utc(2026),
      shuffleSeed: 8,
    );
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        channels: [channel],
        availableMedia: [
          PlexMediaItem(
            id: 'available',
            title: 'Available program',
            type: 'movie',
            duration: const Duration(minutes: 30),
            libraryId: 'movies',
            parts: [PlexMediaPart(path: '/parts/available')],
            addedAt: DateTime.utc(2026),
          ),
        ],
      ),
    );

    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => _studio(controller, channel),
            ),
            child: const Text('Open editor'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();

    expect(find.text('Unavailable — retained until removed'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final source = controller.channels.single.source as ManualSource;
    expect(source.items.map((item) => item.id), ['available', 'unavailable']);
  });

  for (final testCase
      in <
        ({
          String name,
          ContentSource source,
          PlaybackMode initialMode,
          int? initialBlockSize,
          PlaybackMode savedMode,
          int? savedBlockSize,
        })
      >[
        (
          name: 'generated filtered library',
          source: const LibrarySource(
            libraryId: 'movies',
            libraryType: PlexLibraryType.movie,
            includeWatched: false,
            filters: {
              LibraryFilter.genre: ['Comedy'],
            },
          ),
          initialMode: PlaybackMode.block,
          initialBlockSize: 5,
          savedMode: PlaybackMode.sequential,
          savedBlockSize: null,
        ),
        (
          name: 'generated playlist',
          source: const PlaylistSource('playlist-1'),
          initialMode: PlaybackMode.shuffle,
          initialBlockSize: 7,
          savedMode: PlaybackMode.block,
          savedBlockSize: 7,
        ),
        (
          name: 'generated mixed source',
          source: const MixedSource(
            interleave: true,
            sources: [
              LibrarySource(
                libraryId: 'shows',
                libraryType: PlexLibraryType.show,
                filters: {
                  LibraryFilter.decade: ['2020s'],
                },
              ),
              PlaylistSource('playlist-2'),
            ],
          ),
          initialMode: PlaybackMode.shuffle,
          initialBlockSize: null,
          savedMode: PlaybackMode.block,
          savedBlockSize: 3,
        ),
      ]) {
    testWidgets('${testCase.name} edits metadata without changing provenance', (
      tester,
    ) async {
      final original = Channel(
        id: 'generated',
        number: 10,
        name: 'Original',
        source: testCase.source,
        playbackMode: testCase.initialMode,
        anchor: DateTime.utc(2026, 8, 23, 12),
        shuffleSeed: 8675309,
        blockSize: testCase.initialBlockSize,
        builderKey: 'builder:${testCase.name}',
      );
      final controller = _ReviewStudioController(
        scenario: LineupScenario(
          stage: SetupStage.ready,
          connection: _studioConnection,
          channels: [original],
          availableMedia: [_studioMovie, _studioEpisode],
          availablePlaylists: [
            PlexPlaylist(
              id: 'playlist-1',
              title: 'Playlist 1',
              items: [_studioMovie],
            ),
            PlexPlaylist(
              id: 'playlist-2',
              title: 'Playlist 2',
              items: [_studioEpisode],
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);

      await _openChannelEditor(tester, controller, original);

      expect(
        find.text(
          'Programming and playback order are read-only and will be preserved exactly.',
        ),
        findsOneWidget,
      );
      expect(find.text('Entire library'), findsNothing);
      expect(find.text('Hand-picked'), findsNothing);
      expect(find.textContaining('Convert'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, 'Renamed');
      await tester.enterText(find.byType(TextFormField).at(1), '42');
      await tester.pump(channelAirCheckDebounce + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save identity'));
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save identity'),
          )
          .onPressed!();
      await tester.pumpAndSettle();

      final saved = controller.channels.single;
      expect(saved.name, 'Renamed');
      expect(saved.number, 42);
      expect(saved.source.toJson(), original.source.toJson());
      expect(saved.builderKey, original.builderKey);
      expect(saved.anchor, original.anchor);
      expect(saved.shuffleSeed, original.shuffleSeed);
      expect(saved.playbackMode, testCase.initialMode);
      expect(saved.blockSize, testCase.initialBlockSize);
    });
  }

  testWidgets('custom sources expose authoring or lossless replacement', (
    tester,
  ) async {
    const item = ChannelItem(
      id: 'item',
      title: 'Program',
      duration: Duration(minutes: 30),
    );
    final cases = <ContentSource>[
      const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
        filters: {
          LibraryFilter.genre: ['Comedy'],
        },
      ),
      const PlaylistSource('playlist-1'),
      const MixedSource(sources: [PlaylistSource('playlist-1')]),
      const LibrarySource(
        libraryId: 'movies',
        libraryType: PlexLibraryType.movie,
      ),
      const ManualSource([item]),
    ];
    final controller = FixtureController(
      scenario: LineupScenario(
        stage: SetupStage.ready,
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
        selectedLibraryIds: const {'movies'},
      ),
    );
    addTearDown(controller.dispose);

    for (var index = 0; index < cases.length; index++) {
      final source = cases[index];
      final channel = Channel(
        id: 'channel-$index',
        number: index + 1,
        name: 'Channel $index',
        source: source,
        playbackMode: PlaybackMode.shuffle,
        anchor: DateTime.utc(2026),
        shuffleSeed: index,
      );
      await _openChannelEditor(tester, controller, channel);
      expect(
        find.text(
          'Programming and playback order are read-only and will be preserved exactly.',
        ),
        findsNothing,
      );
      final sourceChoices = find.byKey(const Key('studio-source-choices'));
      if (source is MixedSource) {
        expect(sourceChoices, findsNothing);
        await tester.ensureVisible(find.text('Replace source'));
        await tester.tap(find.text('Replace source'));
        await tester.pumpAndSettle();
      }
      expect(
        find.descendant(of: sourceChoices, matching: find.text('Library')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sourceChoices, matching: find.text('Hand-picked')),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('‹ Manage channels'));
      await tester.tap(find.text('‹ Manage channels'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('read-only channel cancel and failed save keep the original', (
    tester,
  ) async {
    final original = Channel(
      id: 'playlist',
      number: 12,
      name: 'Playlist channel',
      source: const PlaylistSource('playlist-1'),
      playbackMode: PlaybackMode.shuffle,
      anchor: DateTime.utc(2026),
      shuffleSeed: 12,
      builderKey: 'playlist:playlist-1',
    );
    final controller = _ReviewStudioController(
      store: _FailNextSaveStore(),
      scenario: LineupScenario(
        stage: SetupStage.ready,
        connection: _studioConnection,
        channels: [original],
        availablePlaylists: [
          PlexPlaylist(
            id: 'playlist-1',
            title: 'Playlist 1',
            items: [_studioMovie],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await _openChannelEditor(tester, controller, original);
    await tester.enterText(find.byType(TextFormField).first, 'Cancelled');
    await tester.tap(find.text('‹ Manage channels'));
    await tester.pumpAndSettle();
    expect(controller.channels.single.toJson(), original.toJson());

    await _openChannelEditor(tester, controller, original);
    await tester.enterText(find.byType(TextFormField).first, 'Failed');
    await tester.pump(channelAirCheckDebounce);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save identity'));
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save identity'),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Save identity'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(LineupNotice),
        matching: find.textContaining(
          'The channel could not be saved. No lineup changes were saved.',
        ),
      ),
      findsOneWidget,
    );
    expect(controller.channels.single.toJson(), original.toJson());
  });

  testWidgets('settings dropdowns stay disabled until persistence completes', (
    tester,
  ) async {
    final controller = _SettingsFixtureController(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    final fixture = UiFixture(controller: controller);
    await tester.pumpWidget(fixture.build());
    await tester.pumpAndSettle();
    await openDestination(tester, 'Settings');

    await tester.tap(find.widgetWithText(TextButton, 'Guide'));
    await tester.pumpAndSettle();

    final dropdowns = find.byType(DropdownButton<int>);
    expect(dropdowns, findsOneWidget);
    await tester.tap(dropdowns);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Extended (4 hours)').last);
    await tester.pump();

    expect(dropdowns, findsOneWidget);
    expect(tester.widget<DropdownButton<int>>(dropdowns).onChanged, isNull);

    controller.failUpdate();
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save. The previous value was restored.'),
      findsOneWidget,
    );
    expect(dropdowns, findsOneWidget);
    expect(tester.widget<DropdownButton<int>>(dropdowns).onChanged, isNotNull);
  });

  testWidgets('PIN dialog leaves autofocus with its keyboard owner', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const profile = PlexHomeUser(id: 'child', name: 'Child', protected: true);
    final controller = _ProfileFixtureController(
      scenario: LineupScenario(
        stage: SetupStage.profiles,
        profiles: const [profile],
      ),
    );
    addTearDown(controller.dispose);
    try {
      await tester.pumpWidget(UiFixture(controller: controller).build());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Child'));
      await tester.pumpAndSettle();

      final keyboardOwner = tester.widget<Focus>(
        find.byKey(const Key('profile-pin-keyboard-owner')),
      );
      expect(keyboardOwner.focusNode, isNotNull);
      expect(keyboardOwner.autofocus, isTrue);
      expect(keyboardOwner.focusNode!.hasFocus, isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Channel Setup excludes descriptor-invalid inventory', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _InvalidChannelSetupController(
      scenario: LineupScenario(
        stage: SetupStage.channelSetup,
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: UpstreamChannelSetupView(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Scan selected libraries'));
    await tester.tap(find.text('Scan selected libraries'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Review channels'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('Channel Setup counts unique playlist-only programs', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _PlaylistOnlyChannelSetupController(
      scenario: LineupScenario(
        stage: SetupStage.channelSetup,
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: UpstreamChannelSetupView(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Scan selected libraries'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.widgetWithText(CheckboxListTile, 'Playlists'),
        matching: find.text('2 channels'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Channel Setup apply is non-cancellable and waits on Complete', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _PendingChannelSetupController(
      scenario: LineupScenario(
        stage: SetupStage.channelSetup,
        libraries: const [
          PlexLibrary(
            id: 'movies',
            title: 'Movies',
            type: PlexLibraryType.movie,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: UpstreamChannelSetupView(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan selected libraries'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('review-channels')),
      500,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('channel-configuration')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('review-channels')));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Create lineup'))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.text('Creating your lineup…'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('View lineup'), findsNothing);
    expect(controller.stage, SetupStage.channelSetup);

    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(find.text('Creating your lineup…'), findsOneWidget);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.hasScheduledFrame, isTrue);

    controller.finishApply();
    await tester.pump();
    expect(find.text('Your lineup is ready'), findsOneWidget);
    expect(find.text('View lineup'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);

    expect(find.text('Your lineup is ready'), findsOneWidget);
    expect(find.text('1 channel in your lineup'), findsOneWidget);
    expect(controller.stage, SetupStage.channelSetup);
    expect(Focus.of(tester.element(find.text('View lineup'))).hasFocus, isTrue);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.stage, SetupStage.channelSetup);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.stage, SetupStage.ready);
  });

  testWidgets(
    'Channel Setup autofocus does not reclaim focus after scrolling',
    (tester) async {
      tester.view
        ..physicalSize = const Size(700, 500)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = FixtureController(
        scenario: LineupScenario(
          stage: SetupStage.channelSetup,
          libraries: List.generate(
            30,
            (index) => PlexLibrary(
              id: 'library-$index',
              title: 'Library $index',
              type: PlexLibraryType.movie,
            ),
          ),
        ),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          builder: _desktopCanvasBuilder,
          home: UpstreamChannelSetupView(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Select all'))).requestFocus();
      await tester.pump();
      final intendedFocus = FocusManager.instance.primaryFocus;
      expect(intendedFocus, isNotNull);

      await tester.dragFrom(const Offset(350, 450), const Offset(0, -2400));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(350, 450), const Offset(0, 2400));
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, same(intendedFocus));
    },
  );

  testWidgets('Settings does not reclaim focus after a layout remount', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(700, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = FixtureController(
      scenario: LineupScenario(stage: SetupStage.ready),
    );
    final outsideFocus = FocusNode(debugLabel: 'Outside Settings');
    addTearDown(controller.dispose);
    addTearDown(outsideFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: _desktopCanvasBuilder,
        home: Column(
          children: [
            TextButton(
              focusNode: outsideFocus,
              onPressed: () {},
              child: const Text('Outside'),
            ),
            Expanded(child: SettingsView(controller: controller)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    outsideFocus.requestFocus();
    await tester.pump();

    await tester.binding.setSurfaceSize(const Size(1200, 700));
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus, same(outsideFocus));
  });
}

Future<void> _confirmDelete(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Actions for Newsroom'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Delete…'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Delete channel'));
  await tester.pumpAndSettle();
}

Future<void> _openChannelEditor(
  WidgetTester tester,
  FixtureController controller,
  Channel channel,
) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: _desktopCanvasBuilder,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => _studio(controller, channel),
          ),
          child: const Text('Open editor'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

Widget _studio(FixtureController controller, Channel channel) => Scaffold(
  body: Builder(
    builder: (context) => ChannelStudioView(
      controller: controller,
      mode: channel.builderKey == null
          ? ChannelStudioMode.editCustom
          : ChannelStudioMode.inspectGenerated,
      channel: channel,
      onBack: (_) async => Navigator.of(context).maybePop(),
      onSaved: (_) {},
      onDuplicate: (_) {},
      onOpenGenerateLineup: () async {},
      onTune: (_) async => false,
    ),
  ),
);

final _studioMovie = PlexMediaItem(
  id: 'studio-movie',
  title: 'Studio movie',
  type: 'movie',
  duration: const Duration(minutes: 90),
  libraryId: 'movies',
  parts: [PlexMediaPart(path: '/studio-movie')],
  genres: const ['Comedy'],
  year: 2026,
);

final _studioConnection = PlexConnection(
  uri: Uri.parse('https://studio.example:32400'),
  local: true,
  relay: false,
);

final _studioEpisode = PlexMediaItem(
  id: 'studio-episode',
  title: 'Studio episode',
  type: 'episode',
  duration: const Duration(minutes: 30),
  libraryId: 'shows',
  parts: [PlexMediaPart(path: '/studio-episode')],
  year: 2026,
);

class _CountingSetupController extends FixtureController {
  _CountingSetupController({super.scenario});

  var setupEntries = 0;

  @override
  Future<void> enterChannelSetup() async {
    setupEntries++;
    await super.enterChannelSetup();
  }
}

class _ReviewStudioController extends FixtureController {
  _ReviewStudioController({super.scenario, super.store});

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async => buildSchedule(
    resolveContent(channel.source, availableMedia, availablePlaylists),
    mode: channel.playbackMode,
    seed: channel.shuffleSeed,
    blockSize: channel.blockSize ?? 3,
  );
}

class _FailNextSaveStore extends MemoryAppStore {
  bool _failNextSave = true;

  @override
  Future<void> save(PersistedState value) async {
    if (_failNextSave) {
      _failNextSave = false;
      throw StateError('synthetic save failure');
    }
    await super.save(value);
  }
}

class _SettingsFixtureController extends FixtureController {
  _SettingsFixtureController({super.scenario});

  final _update = Completer<void>();

  @override
  Future<void> updateSettings(LineupSettings Function(LineupSettings) change) =>
      _update.future;

  void failUpdate() =>
      _update.completeError(StateError('synthetic save failure'));
}

class _ProfileFixtureController extends FixtureController {
  _ProfileFixtureController({super.scenario});

  @override
  Future<bool> selectProfile(PlexHomeUser selected, {String? pin}) async =>
      true;
}

abstract class _SetupScanFixtureController extends FixtureController {
  _SetupScanFixtureController({super.scenario});

  @override
  bool get playlistCatalogUnavailable => false;
  Set<String> _readyIds = const {};
  Map<String, LibraryScanFact> _scanFacts = const {};

  @override
  Set<String> get libraryScanReadyIds => _readyIds;

  @override
  Set<String> get libraryScanRetryIds => const {};

  @override
  Map<String, LibraryScanFact> get libraryScanFacts => _scanFacts;

  @override
  Future<bool> scanLibraries(
    Set<String> ids, {
    bool retryFailedOnly = false,
  }) async {
    installInventory(ids);
    _readyIds = Set.unmodifiable(ids);
    _scanFacts = {
      for (final id in ids)
        id: const LibraryScanFact(
          status: LibraryScanStatus.complete,
          completedPages: 1,
          completedItems: 6,
          totalItems: 6,
        ),
    };
    fixtureActor.reportScan(status: LibraryScanStatus.complete);
    notifyListeners();
    return true;
  }

  @override
  Future<bool> commitLibraryScan(Set<String> readyIds) async {
    fixtureActor.publishInventory(
      selectedLibraryIds: Set.unmodifiable(readyIds),
    );
    return true;
  }

  void installInventory(Set<String> ids);
}

class _MediaChannelSetupController extends _SetupScanFixtureController {
  _MediaChannelSetupController({super.scenario, this.includeGenre = true});

  final bool includeGenre;

  @override
  void installInventory(Set<String> ids) {
    fixtureActor.publishInventory(
      media: [
        for (var index = 0; index < 6; index++)
          PlexMediaItem(
            id: 'movie-$index',
            title: 'Movie $index',
            type: 'movie',
            duration: const Duration(minutes: 90),
            libraryId: 'movies',
            parts: [PlexMediaPart(path: '/parts/movie-$index')],
            genres: includeGenre ? const ['Drama'] : const [],
          ),
      ],
    );
  }
}

class _PendingChannelSetupController extends _MediaChannelSetupController {
  _PendingChannelSetupController({super.scenario}) : super(includeGenre: false);

  final _apply = Completer<void>();

  @override
  Future<ChannelPlanApplyResult> applyReviewedChannelPlan(
    List<Channel> planned, {
    required ChannelBuildMode mode,
    required List<Channel> expectedBase,
    Set<String> removeChannelIds = const {},
    ChannelOrder? channelOrder,
    Map<String, int> reviewedNumbers = const {},
  }) async {
    await _apply.future;
    fixtureActor.replaceChannels(
      composeChannelPlan(
        existing: channels
            .where((channel) => !removeChannelIds.contains(channel.id))
            .toList(),
        planned: planned,
        mode: mode,
      ),
    );
    return ChannelPlanApplyResult.applied;
  }

  void finishApply() => _apply.complete();
}

class _InvalidChannelSetupController extends _SetupScanFixtureController {
  _InvalidChannelSetupController({super.scenario});

  @override
  void installInventory(Set<String> ids) {
    fixtureActor.publishInventory(
      media: [
        for (var index = 0; index < 6; index++)
          PlexMediaItem(
            id: 'invalid-$index',
            title: 'Invalid $index',
            type: 'movie',
            duration: const Duration(minutes: 90),
            libraryId: 'movies',
            genres: const ['Drama'],
          ),
      ],
    );
  }
}

class _PlaylistOnlyChannelSetupController extends _SetupScanFixtureController {
  _PlaylistOnlyChannelSetupController({super.scenario});

  @override
  void installInventory(Set<String> ids) {
    final items = [
      for (var index = 0; index < 6; index++)
        PlexMediaItem(
          id: 'playlist-item-$index',
          title: 'Playlist item $index',
          type: 'movie',
          duration: const Duration(minutes: 30),
          parts: [PlexMediaPart(path: '/playlist-item-$index')],
        ),
    ];
    fixtureActor.publishInventory(
      playlists: [
        PlexPlaylist(id: 'primary', title: 'Primary', items: items),
        PlexPlaylist(
          id: 'shared',
          title: 'Shared',
          items: items.take(5).toList(),
        ),
      ],
    );
  }
}

final _channel = Channel(
  id: 'newsroom',
  number: 7,
  name: 'Newsroom',
  source: const LibrarySource(
    libraryId: 'movies',
    libraryType: PlexLibraryType.movie,
  ),
  playbackMode: PlaybackMode.sequential,
  anchor: DateTime.utc(2026),
  shuffleSeed: 7,
);
