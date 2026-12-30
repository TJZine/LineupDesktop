part of 'player_view_test.dart';

void _handheldChannelTests(
  void Function(String, WidgetTesterCallback) handheldTest,
) {
  const portrait = Size(360, 800);
  const landscape = Size(800, 360);
  final content = find.byKey(const PageStorageKey('handheld-player-content'));
  Finder row(String id) => find.byKey(ValueKey('handheld-channel-$id'));
  void setWindow(WidgetTester tester, Size size) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
  }

  handheldTest('folding preserves independent details and clipped channels', (
    tester,
  ) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      channelCount: 60,
      richProgram: true,
    );
    addTearDown(f.dispose);
    const phone = Size(412, 915);
    const fold = Size(690, 840);
    setWindow(tester, phone);
    tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
    await f.player.tune('channel');
    f.native.emitState(PlayerState.playing);
    await _pumpHandheldPlayer(tester, f);
    final loads = f.native.loadCalls;
    final surface = tester.state(find.byType(NativeVideoSurface));
    f.native.subtitleCues.value = SubtitleCues([
      SubtitleCue(
        align: 2,
        lines: [
          [const SubtitleSegment(text: 'Fold caption')],
        ],
      ),
    ]);
    final left = find.byKey(const PageStorageKey('handheld-player-details'));
    ScrollPosition position(Finder list) => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    Future<void> resize(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(NativeVideoSurface)), same(surface));
      expect(find.byType(SubtitleLayer), findsOneWidget);
      expect(f.player.subtitleCues.value.cues, isNotEmpty);
      expect(
        f.native.videoRects.where((r) => r.width == 0 || r.height == 0),
        isEmpty,
      );
      expect(f.native.loadCalls, loads);
      final picture = tester.getRect(find.byType(NativeVideoSurface));
      final output = f.native.videoRects.last;
      expect(picture.width, closeTo(size.width, .01));
      expect(output.left, closeTo(picture.left, .01));
      expect(output.top, closeTo(picture.top, .01));
      expect(output.width, closeTo(picture.width, .01));
      expect(output.height, closeTo(picture.height, .01));
    }

    position(content).jumpTo(87);
    await tester.pumpAndSettle();
    await resize(fold);
    expect(position(content).pixels, 0);
    expect(tester.getRect(content).left, closeTo(690 * .45, .01));
    position(left).jumpTo(45);
    await tester.pumpAndSettle();
    final saved = position(left).pixels;
    expect(saved, isPositive);
    await resize(phone);
    expect(position(content).pixels, closeTo(87, .01));
    await resize(fold);
    expect(position(left).pixels, closeTo(saved, .01));
    position(content).jumpTo(846);
    await tester.pumpAndSettle();
    final first = f.lineup.channels
        .map((c) => row(c.id))
        .firstWhere(
          (r) =>
              r.evaluate().isNotEmpty &&
              tester.getRect(r).overlaps(tester.getRect(content)),
        );
    double clip() => tester.getRect(content).top - tester.getRect(first).top;
    final before = clip();
    expect(before, isPositive);
    await resize(phone);
    expect(clip(), closeTo(before, .01));
    await resize(fold);
    expect(clip(), closeTo(before, .01));
    await _pumpHandheldPlayer(tester, f, scaler: AndroidFontScale(2));
    expect(left, findsNothing);
    expect(clip(), closeTo(before, .01));
  });

  const phone = Size(412, 915);
  const fold = Size(690, 840);
  ScrollPosition rows(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: content, matching: find.byType(Scrollable)),
      )
      .position;
  FocusNode rowFocus(WidgetTester tester, String id) => Focus.of(
    tester.element(
      find.descendant(
        of: row(id),
        matching: find.byType(HandheldProgramPoster),
      ),
    ),
  );
  double clip(WidgetTester tester, String id) =>
      tester.getRect(content).top - tester.getRect(row(id)).top;

  Future<_Fixture> foldable(
    WidgetTester tester, {
    required int channels,
    Size size = fold,
    List<PlayerTrack> tracks = const [],
  }) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      channelCount: channels,
      richProgram: true,
      tracks: tracks,
    );
    addTearDown(f.dispose);
    setWindow(tester, size);
    tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
    await f.player.tune('channel');
    f.native.emitState(PlayerState.playing);
    await _pumpHandheldPlayer(tester, f);
    return f;
  }

  for (final change in [
    'insert',
    'delete entry',
    'delete visible',
    'delete visible and next',
  ]) {
    for (final scale in [1.0, 2.0]) {
      handheldTest(
        'folding with a lineup change keeps the row $change $scale',
        (tester) async {
          final f = await foldable(tester, channels: 60);
          // Leave the entry channel, so it can go without stopping playback.
          await f.player.tune('channel-50');
          f.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          final heading = tester.getRect(row('channel')).top;
          final extent = tester.getRect(row('channel-1')).top - heading;
          rows(tester).jumpTo(
            (heading - tester.getRect(content).top + 9 * extent + 31) /
                LineupCanvas.scaleOf(tester.element(content)),
          );
          await tester.pumpAndSettle();
          final before = clip(tester, 'channel-9');
          expect(before, inExclusiveRange(1, extent));
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          final survivor = change == 'delete visible and next'
              ? 'channel-11'
              : change == 'delete visible'
              ? 'channel-10'
              : 'channel-9';
          final focus = rowFocus(tester, survivor)..requestFocus();
          await tester.pumpAndSettle();
          expect(clip(tester, 'channel-9'), closeTo(before, .01));

          final source = f.lineup.channels;
          final gone = switch (change) {
            'delete entry' => {'channel'},
            'delete visible' => {'channel-9'},
            'delete visible and next' => {'channel-9', 'channel-10'},
            _ => const <String>{},
          };
          final added = change == 'insert'
              ? [
                  for (final number in [100, 101])
                    Channel(
                      id: 'new-$number',
                      number: number,
                      name: 'New $number',
                      source: source.first.source,
                      playbackMode: source.first.playbackMode,
                      anchor: source.first.anchor,
                      shuffleSeed: number,
                    ),
                ]
              : const <Channel>[];
          f.lineup.fixtureActor.replaceChannels([
            for (final channel in source.take(3))
              if (!gone.contains(channel.id)) channel,
            ...added,
            for (final channel in source.skip(3))
              if (!gone.contains(channel.id)) channel,
          ]);
          tester.view.physicalSize = phone;
          await _pumpHandheldPlayer(tester, f, scaler: AndroidFontScale(scale));
          expect(clip(tester, survivor), closeTo(before, .01));
          expect(rowFocus(tester, survivor), same(focus));
          expect(focus.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(f.player.currentChannel?.id, survivor);
        },
      );
    }
  }

  for (final channels in [3, 60]) {
    for (final (from, to) in const [(fold, phone), (phone, fold)]) {
      handheldTest(
        'folding stays in range at both ends with $channels channels from $from',
        (tester) async {
          await foldable(tester, channels: channels, size: from);
          for (final atEnd in [true, false]) {
            tester.view.physicalSize = from;
            await tester.pumpAndSettle();
            final start = rows(tester);
            start.jumpTo(atEnd ? start.maxScrollExtent : 0);
            await tester.pumpAndSettle();
            tester.view.physicalSize = to;
            await tester.pump();
            // Read the frame that is painted first, then the settled one.
            final first = rows(tester).pixels;
            expect(first, inInclusiveRange(0, rows(tester).maxScrollExtent));
            await tester.pumpAndSettle();
            expect(rows(tester).pixels, closeTo(first, .01));
            if (!atEnd) expect(first, 0);
          }
        },
      );
    }
  }

  handheldTest('folding never leaves focus on a control out of sight', (
    tester,
  ) async {
    final f = await foldable(tester, channels: 60);
    final sleep = find.byKey(const Key('handheld-player-sleep'));
    final tile = tester.widget<TextButton>(sleep).focusNode!;
    void expectVisibleRow() {
      final focused = FocusManager.instance.primaryFocus!;
      expect(focused, isNot(tile));
      final focusedRect = tester.getRect(
        find.byElementPredicate((element) => element == focused.context),
      );
      expect(focusedRect.height, isPositive);
      expect(
        focusedRect.top,
        greaterThanOrEqualTo(tester.getRect(content).top - .01),
      );
      expect(focusedRect.bottom, lessThanOrEqualTo(phone.height - 24));
    }

    // Sleep stays in sight while the details do.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    tile.requestFocus();
    await tester.pumpAndSettle();
    tester.view.physicalSize = phone;
    await tester.pumpAndSettle();
    expect(tile.hasPrimaryFocus, isTrue);
    tester.view.physicalSize = fold;
    await tester.pumpAndSettle();
    expect(tile.hasPrimaryFocus, isTrue);

    // It scrolls away in the stacked layout once the channels are in rows.
    rows(tester).jumpTo(846);
    await tester.pumpAndSettle();
    expect(tile.hasPrimaryFocus, isTrue);
    final anchor = f.lineup.channels
        .map((channel) => channel.id)
        .firstWhere(
          (id) =>
              row(id).evaluate().isNotEmpty &&
              tester.getRect(row(id)).overlaps(tester.getRect(content)),
        );
    final before = clip(tester, anchor);
    tester.view.physicalSize = phone;
    await tester.pumpAndSettle();
    expectVisibleRow();
    expect(clip(tester, anchor), closeTo(before, .01));

    // The same when its sheet was open during the fold.
    tester.view.physicalSize = fold;
    await tester.pumpAndSettle();
    await tester.tap(sleep);
    await tester.pumpAndSettle();
    expect(f.player.sleepPickerOpen, isTrue);
    tester.view.physicalSize = phone;
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(f.player.sleepPickerOpen, isFalse);
    expectVisibleRow();
    expect(clip(tester, anchor), closeTo(before, .01));
  });

  handheldTest(
    'a sheet opened in landscape returns focus to something in sight',
    (tester) async {
      final f = await foldable(
        tester,
        channels: 60,
        size: phone,
        tracks: const [
          PlayerTrack(
            id: 1,
            type: PlayerTrackType.subtitle,
            title: 'English',
            selected: true,
          ),
        ],
      );
      rows(tester).jumpTo(1600);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(841, 690);
      await tester.pumpAndSettle();
      f.player.showOsd();
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('player-osd-subtitles'));
      final node = tester.widget<ButtonStyleButton>(action).focusNode!;
      node.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(f.player.overlay, PlayerOverlay.subtitleTracks);
      tester.view.physicalSize = phone;
      await tester.pumpAndSettle();
      final done = find.text('Done');
      Focus.of(tester.element(done)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(done, findsNothing);
      expect(node.hasPrimaryFocus, isFalse);
      final focused = FocusManager.instance.primaryFocus!;
      final rect = tester.getRect(
        find.byElementPredicate((element) => element == focused.context),
      );
      expect(rect.top, greaterThanOrEqualTo(tester.getRect(content).top - .01));
      expect(rect.bottom, lessThanOrEqualTo(phone.height - 24));
    },
  );

  handheldTest(
    'foldable boundary keeps Last channel independent of tile layout',
    (tester) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 6,
      );
      addTearDown(f.dispose);
      setWindow(tester, const Size(600, 700));
      tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
      await f.player.tune('channel');
      await f.player.tune('channel-1');
      f.native.emitState(PlayerState.playing);
      Finder control(String name) => find.byKey(Key('handheld-player-$name'));
      for (final (size, scale, split) in const [
        (Size(600, 700), 1.0, true),
        (Size(600, 601), 1.3, true),
        (Size(600, 839), 1.3, true),
        (Size(600, 840), 1.0, false),
        (Size(599, 700), 1.0, false),
        (Size(673, 841), 2.0, false),
        (Size(673, 841), 1.3, true),
      ]) {
        tester.view.physicalSize = size;
        await _pumpHandheldPlayer(tester, f, scaler: AndroidFontScale(scale));
        expect(
          tester.getRect(content).left,
          closeTo(split ? size.width * .45 : 0, .01),
        );
        expect(
          tester.getRect(control('strip')).width,
          closeTo(size.width, .01),
        );
        expect(
          tester.getRect(control('audio')).top >
              tester.getRect(control('playback')).top,
          split || scale >= 1.3,
        );
        expect(
          find.descendant(of: control('strip'), matching: control('last')),
          scale < 1.3 ? findsOneWidget : findsNothing,
        );
        if (split) {
          expect(
            tester.getRect(row('channel-1')).bottom,
            lessThanOrEqualTo(size.height - 24),
          );
        }
      }
    },
  );

  for (final panel in [false, true]) {
    handheldTest(
      'channel list requests only visible schedules with a retained row panel=$panel',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 200,
        );
        addTearDown(f.dispose);
        setWindow(tester, panel ? landscape : portrait);
        expect(await f.player.tune('channel'), isTrue);
        f.native.emitState(PlayerState.playing);
        await _pumpHandheldPlayer(tester, f);
        if (panel) {
          f.player.showMiniGuide();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        } else {
          await tester.drag(content, const Offset(0, -250));
        }
        await tester.pumpAndSettle();
        final early = row('channel-1');
        if (panel) {
          // The panel cursor is virtual. Retain its row through the same
          // automatic keep-alive mechanism used by a focused control.
          expect(f.player.miniGuideChannelIndex, 1);
          final handle = KeepAliveHandle();
          addTearDown(handle.dispose);
          KeepAliveNotification(handle).dispatch(tester.element(early));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          final focus = Focus.of(
            tester.element(
              find.descendant(of: early, matching: find.text('8')),
            ),
          );
          focus.requestFocus();
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
        }
        await tester.pumpAndSettle();
        final list = panel
            ? find.byKey(const Key('handheld-channels-list'))
            : content;
        final position = tester
            .state<ScrollableState>(
              find.descendant(of: list, matching: find.byType(Scrollable)),
            )
            .position;
        final box = tester.getRect(list);
        final extent = tester.getSize(early).height;
        final firstTop = tester.getTopLeft(early).dy;
        f.scheduleLoads.clear();
        position.jumpTo(
          position.pixels +
              (firstTop - box.top) /
                  LineupCanvas.scaleOf(tester.element(list)) +
              extent * 99 +
              13,
        );
        await tester.pump();
        await tester.pump();
        final visible = <String>[
          for (final channel in f.lineup.channels)
            if (row(channel.id).evaluate().isNotEmpty &&
                tester.getRect(row(channel.id)).overlaps(box))
              channel.id,
        ];
        expect(visible.first, 'channel-100');
        expect(f.scheduleLoads, unorderedEquals(visible));
        await tester.pumpAndSettle();
      },
    );

    handheldTest('channel list skips playback position updates panel=$panel', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 20,
        richProgram: true,
      );
      addTearDown(f.dispose);
      setWindow(tester, panel ? landscape : portrait);
      expect(await f.player.tune('channel-1'), isTrue);
      f.native.emitState(PlayerState.playing);
      await _pumpHandheldPlayer(tester, f);
      if (panel) {
        f.player.showMiniGuide();
      } else {
        await tester.drag(content, const Offset(0, -380));
      }
      await tester.pumpAndSettle();
      final rowType = tester
          .widget(
            find
                .byWidgetPredicate(
                  (widget) => switch (widget.key) {
                    ValueKey<String>(:final value) => value.startsWith(
                      'handheld-channel-',
                    ),
                    _ => false,
                  },
                )
                .first,
          )
          .runtimeType;
      final previous = debugOnRebuildDirtyWidget;
      int builds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget.runtimeType == rowType) builds++;
        previous?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);
      final list = panel
          ? find.byKey(const Key('handheld-channels-list'))
          : content;
      await tester.drag(list, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(builds, greaterThan(0));
      builds = 0;
      if (panel) {
        Focus.of(tester.element(find.text('Full Guide'))).requestFocus();
        await tester.pump();
      }
      final focus = FocusManager.instance.primaryFocus;
      final loads = f.lineup.artworkRequests.length;
      for (int i = 1; i <= 8; i++) {
        final position = Duration(minutes: 10, milliseconds: 250 * i);
        f.native.emitState(PlayerState.playing, at: position);
        await tester.pump(const Duration(milliseconds: 250));
        expect(f.player.position, position);
      }
      expect(builds, 0);
      expect(f.lineup.artworkRequests, hasLength(loads));
      expect(FocusManager.instance.primaryFocus, same(focus));
    });
  }

  handheldTest('channel list keeps its first visible row through text resize', (
    tester,
  ) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      channelCount: 100,
    );
    addTearDown(f.dispose);
    setWindow(tester, portrait);
    await _pumpHandheldPlayer(tester, f);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: content, matching: find.byType(Scrollable)),
        )
        .position;
    position.jumpTo(3251);
    await tester.pumpAndSettle();
    final first = f.lineup.channels
        .map((channel) => row(channel.id))
        .firstWhere(
          (finder) =>
              finder.evaluate().isNotEmpty &&
              tester.getRect(finder).overlaps(tester.getRect(content)),
        );
    double offset() =>
        tester.getTopLeft(first).dy - tester.getTopLeft(content).dy;
    final before = offset();
    expect(before, isNegative);
    for (final scale in [2.0, 1.0]) {
      await _pumpHandheldPlayer(tester, f, scaler: AndroidFontScale(scale));
      expect(first, findsOneWidget);
      expect(offset(), closeTo(before, .01));
    }
  });

  // Scrollable can replace its position during resize. Read the live offset.
  double panelOffset(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('handheld-channels-list')),
          matching: find.byType(Scrollable),
        ),
      )
      .position
      .pixels;

  const compact = Size(960, 600);
  const wide = Size(1280, 800);
  for (final start in [compact, wide]) {
    handheldTest(
      'Channels panel keeps manual scroll across the wide breakpoint from $start',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 100,
        );
        addTearDown(f.dispose);
        setWindow(tester, start);
        await _pumpHandheldPlayer(tester, f);
        f.player.showMiniGuide();
        await tester.pumpAndSettle();
        final list = find.byKey(const Key('handheld-channels-list'));
        await tester.drag(list, const Offset(0, -1200));
        await tester.pumpAndSettle();
        final before = panelOffset(tester);
        expect(before, greaterThan(1000));
        expect(row('channel'), findsNothing);
        tester.view.physicalSize = start == compact ? wide : compact;
        await tester.pumpAndSettle();
        expect(panelOffset(tester), closeTo(before, .01));
        expect(row('channel'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(row('channel-1').hitTestable(), findsOneWidget);
      },
    );
  }

  handheldTest('Channels panel resize lets a drag continue past the cursor', (
    tester,
  ) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      channelCount: 30,
    );
    addTearDown(f.dispose);
    setWindow(tester, const Size(915, 412));
    await _pumpHandheldPlayer(tester, f);
    f.player.showMiniGuide();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    final list = find.byKey(const Key('handheld-channels-list'));
    final drag = await tester.startGesture(tester.getCenter(list));
    await drag.moveBy(const Offset(0, -25));
    await drag.moveBy(const Offset(0, -25));
    await tester.pump();
    expect(f.player.miniGuideChannelIndex, 7);
    expect(
      tester.getRect(row('channel-7')).overlaps(tester.getRect(list)),
      isTrue,
    );
    tester.view.physicalSize = landscape;
    await tester.pump();
    final before = panelOffset(tester);
    await drag.moveBy(const Offset(0, -80));
    await tester.pump();
    expect(panelOffset(tester), greaterThan(before + 40));
    await drag.up();
    await tester.pumpAndSettle();
  });

  for (final text in [true, false]) {
    handheldTest(
      'Channels panel keeps cursor visible unless scrolled away on resize text=$text',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 100,
        );
        addTearDown(f.dispose);
        setWindow(tester, const Size(915, 412));
        await _pumpHandheldPlayer(tester, f);
        f.player.showMiniGuide();
        await tester.pumpAndSettle();
        final list = find.byKey(const Key('handheld-channels-list'));
        final cursor = row('channel-35');
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
          await tester.pumpAndSettle();
        }
        void expectVisible() {
          expect(cursor, findsOneWidget);
          expect(
            tester.getTopLeft(cursor).dy,
            greaterThanOrEqualTo(tester.getTopLeft(list).dy - .01),
          );
          expect(
            tester.getBottomLeft(cursor).dy,
            lessThanOrEqualTo(tester.getBottomLeft(list).dy + .01),
          );
        }

        Future<void> resize(bool changed) async {
          if (text) {
            await _pumpHandheldPlayer(
              tester,
              f,
              scaler: AndroidFontScale(changed ? 2 : 1),
            );
          } else {
            tester.view.physicalSize = changed
                ? landscape
                : const Size(915, 412);
            await tester.pumpAndSettle();
          }
        }

        expectVisible();
        await resize(true);
        expectVisible();
        await tester.drag(list, const Offset(0, -580));
        await tester.pumpAndSettle();
        expect(cursor, findsNothing);
        final before = panelOffset(tester);
        await resize(false);
        expect(cursor, findsNothing);
        expect(panelOffset(tester), closeTo(before, .01));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(row('channel-36').hitTestable(), findsOneWidget);
      },
    );
  }

  handheldTest(
    'channel list remembers landscape entry, updates the lineup and resets on re-entry',
    (tester) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 20,
      );
      addTearDown(f.dispose);
      setWindow(tester, landscape);
      final tune = f.player.tune('channel-18');
      await _pumpHandheldPlayer(tester, f);
      expect(await tune, isTrue);
      expect(await f.player.tune('channel-2'), isTrue);
      tester.view.physicalSize = portrait;
      await tester.pumpAndSettle();
      await tester.drag(content, const Offset(0, -180));
      await tester.pumpAndSettle();
      double top(String id) => tester.getTopLeft(row(id)).dy;
      expect(top('channel-18'), lessThan(top('channel-19')));
      expect(f.guide.currentProgram('channel-19'), isNotNull);
      final original = f.lineup.channels;
      f.lineup.fixtureActor.replaceChannels(
        original.where((c) => c.id != 'channel-18').toList(),
      );
      await tester.pumpAndSettle();
      expect(row('channel-18'), findsNothing);
      expect(top('channel-19'), lessThan(top('channel')));
      f.lineup.fixtureActor.replaceChannels(original);
      await tester.pumpAndSettle();
      expect(top('channel-18'), lessThan(top('channel-19')));
      await tester.drag(content, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpHandheldPlayer(tester, f);
      expect(
        tester
            .state<ScrollableState>(
              find.descendant(of: content, matching: find.byType(Scrollable)),
            )
            .position
            .pixels,
        0,
      );
      await tester.drag(content, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(top('channel-2'), lessThan(top('channel-3')));
    },
  );

  handheldTest(
    'channel list keeps a visible row fixed across detail changes and rotation',
    (tester) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 20,
        richItemOverride: _fixtureItem(
          0,
          rich: true,
          duration: const Duration(hours: 24),
        ),
      );
      addTearDown(f.dispose);
      setWindow(tester, portrait);
      expect(await f.player.tune('channel'), isTrue);
      await _pumpHandheldPlayer(tester, f, scaler: const AndroidFontScale(2));
      await tester.drag(content, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(find.text('CHANNELS').hitTestable(), findsNothing);
      final visible = List.generate(
        19,
        (index) => 'channel-${index + 1}',
      ).firstWhere((id) => row(id).hitTestable().evaluate().isNotEmpty);
      double top() => tester.getTopLeft(row(visible)).dy;
      final before = top();
      await tester.tap(row(visible));
      await tester.pumpAndSettle();
      expect(f.player.currentChannel?.id, visible);
      expect(top(), closeTo(before, .01));
      tester.view.physicalSize = landscape;
      await tester.pumpAndSettle();
      expect(await f.player.tune('channel'), isTrue);
      tester.view.physicalSize = portrait;
      await tester.pumpAndSettle();
      expect(top(), closeTo(before, .01));
    },
  );

  for (final panel in [false, true]) {
    handheldTest('channel name ellipsis stays next to time panel=$panel', (
      tester,
    ) async {
      final now = DateTime(2026, 1, 15, 12);
      final f = _Fixture(
        PlayerState.playing,
        channelCount: 2,
        profile: _handheldPlayerProfile,
        guideClock: () => now,
        playerClock: () => now,
      );
      addTearDown(f.dispose);
      const longName =
          'Science Fiction and Fantasy Programming from Around the World';
      f.lineup.fixtureActor.replaceChannels([
        f.lineup.channels.first,
        f.lineup.channels.last.copyWith(name: longName),
      ]);
      setWindow(tester, panel ? landscape : portrait);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.playing);
      await _pumpHandheldPlayer(tester, f);
      if (panel) {
        f.player.showMiniGuide();
        await tester.pumpAndSettle();
      }
      final channel = row('channel-1');
      final facts = find.descendant(
        of: channel,
        matching: find.textContaining('23h left', findRichText: true),
      );
      final line = tester.renderObject<RenderParagraph>(facts);
      expect(
        line.text.toPlainText(),
        matches(RegExp(r'^Science.*\S… · 23h left$')),
      );
      expect(line.didExceedMaxLines, isFalse);
      expect(tester.getSemantics(channel).label, contains(longName));
    });
  }

  handheldTest(
    'channel list keeps the poster, time and spoken names at large text',
    (tester) async {
      final now = DateTime(2026, 1, 15, 12);
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 12,
        richProgram: true,
        guideClock: () => now,
        playerClock: () => now,
      );
      addTearDown(f.dispose);
      const longName = 'Literature and documentaries from around the world';
      f.lineup.fixtureActor.replaceChannels([
        f.lineup.channels.first.copyWith(name: longName),
        ...f.lineup.channels.skip(1),
      ]);
      setWindow(tester, portrait);
      expect(await f.player.tune('channel'), isTrue);
      f.native.emitState(PlayerState.playing);
      await _pumpHandheldPlayer(tester, f, scaler: const AndroidFontScale(2));
      final tuned = row('channel');
      await tester.scrollUntilVisible(
        tuned,
        120,
        scrollable: find.descendant(
          of: content,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      final label = tester.getSemantics(tuned).label;
      expect(label, contains(longName));
      expect(label, contains('Watching'));
      expect(label, contains('Lineup Stories, Program'));
      final facts = find.descendant(
        of: tuned,
        matching: find.text('● 23h left', findRichText: true),
      );
      expect(facts, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(facts).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester.getSize(
          find.descendant(
            of: tuned,
            matching: find.byType(HandheldProgramPoster),
          ),
        ),
        const Size(40, 60),
      );
    },
  );

  for (final state in ['stopped', 'failed', 'outside pause']) {
    handheldTest('channel list rejoins live after $state', (tester) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 10,
      );
      addTearDown(f.dispose);
      setWindow(tester, portrait);
      expect(await f.player.tune('channel'), isTrue);
      f.native.emitState(PlayerState.playing);
      await _pumpHandheldPlayer(tester, f);
      switch (state) {
        case 'stopped':
          await f.player.requestStop();
        case 'failed':
          f.native.emitState(PlayerState.error, failureCode: 'network_error');
        default:
          f.native.emitState(PlayerState.paused);
      }
      await tester.pumpAndSettle();
      final tuned = row('channel');
      await tester.ensureVisible(tuned);
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(tuned)
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      await tester.tap(tuned);
      await tester.pumpAndSettle();
      expect(f.native.loadCalls, 2);
      expect(f.native.pausedValues, isEmpty);
      expect(f.player.currentChannel?.id, 'channel');
    });
  }

  for (final extras in [false, true]) {
    handheldTest(
      'channel list clock advances while paused, tuned row resumes once extras=$extras',
      (tester) async {
        var now = DateTime(2026, 1, 15, 12);
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 12,
          shortPrograms: true,
          dvrControlsEnabled: extras,
          guideClock: () => now,
          playerClock: () => now,
        );
        addTearDown(f.dispose);
        setWindow(tester, portrait);
        expect(await f.player.tune('channel-1'), isTrue);
        f.native.emitState(PlayerState.playing);
        await _pumpHandheldPlayer(tester, f);
        final tuned = row('channel-1');
        await tester.ensureVisible(tuned);
        await tester.pumpAndSettle();
        String label() => tester.getSemantics(tuned).label;
        expect(label(), contains('Watching'));
        await tester.tap(tuned);
        expect(f.native.loadCalls, 1);
        expect(f.native.pausedValues, isEmpty);
        await f.player.pause();
        f.native.emitState(PlayerState.paused);
        await tester.pumpAndSettle();
        final height = tester.getSize(tuned).height;
        now = now.add(const Duration(minutes: 31));
        await tester.pump(const Duration(seconds: 30));
        expect(f.player.watchingProgram?.scheduled.item.title, 'Program 1');
        expect(label(), contains('Replacement Program'));
        expect(label(), contains('59m left'));
        expect(label(), isNot(contains('Watching')));
        expect(tester.getSize(tuned).height, height);
        await tester.tap(tuned);
        await tester.pumpAndSettle();
        expect(f.native.pausedValues, [true, false]);
        expect(f.native.loadCalls, 1);
      },
    );
  }
}
