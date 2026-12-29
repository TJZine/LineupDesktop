part of 'player_view_test.dart';

void _portraitPlayerCases(
  void Function(String, WidgetTesterCallback) handheldTest,
) {
  Finder control(String name) => find.byKey(Key('handheld-player-$name'));
  Future<void> show(
    WidgetTester tester,
    _Fixture f, {
    double scale = 1,
    Size size = const Size(360, 800),
  }) async {
    addTearDown(f.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = const FakeViewPadding(top: 36, bottom: 24);
    addTearDown(tester.view.reset);
    await _pumpHandheldPlayer(tester, f, scaler: AndroidFontScale(scale));
  }

  handheldTest(
    'track sheet grows lazily, keeps confirmation and dismisses from the header',
    (tester) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        tracks: [
          for (var i = 1; i <= 80; i++)
            PlayerTrack(
              id: i,
              type: PlayerTrackType.subtitle,
              title: 'Caption $i',
              selected: i == 1,
            ),
        ],
      );
      await show(tester, f, scale: 2);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.playing);
      f.player.showTracks(PlayerTrackType.subtitle);
      await tester.pumpAndSettle();
      final sheet = control('sheet');
      expect(tester.getRect(sheet).height, closeTo(800 * .62, .01));
      final done = find.widgetWithText(TextButton, 'Done');
      final header = tester.getRect(done);
      expect(Focus.of(tester.element(find.text('Done'))).hasFocus, isTrue);
      final off = find.descendant(of: sheet, matching: find.text('Off'));
      expect(
        tester.getCenter(off).dy,
        lessThan(
          tester
              .getCenter(
                find.descendant(of: sheet, matching: find.text('Caption 1')),
              )
              .dy,
        ),
      );
      expect(find.text('Caption 80'), findsNothing);
      await tester.tap(off);
      await tester.pump();
      expect(f.native.selectedTracks, [(PlayerTrackType.subtitle, null)]);
      expect(f.player.tracks.first.selected, isTrue);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      final error = find.text('Could not change this track. Try again.');
      expect(
        find.ancestor(
          of: error,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsWidgets,
      );
      await tester.dragFrom(
        tester.getBottomLeft(sheet) + const Offset(140, -65),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(off.hitTestable(), findsNothing);
      await tester.dragFrom(tester.getCenter(sheet), const Offset(0, 65));
      await tester.pumpAndSettle();
      expect(tester.getRect(done), header);
      await tester.dragFrom(
        tester.getRect(sheet).topCenter + const Offset(0, 17),
        const Offset(0, 90),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    },
  );

  handheldTest('short stopped landscape lets the sleep header scroll away', (
    tester,
  ) async {
    final f = _Fixture(PlayerState.playing, profile: _handheldPlayerProfile);
    await show(tester, f, size: const Size(800, 250), scale: 2);
    await f.player.stop();
    f.player.showSleepTimer();
    await tester.pumpAndSettle();
    final sheet = control('sheet');
    expect(tester.getRect(sheet).height, lessThanOrEqualTo(250 * .62 + .01));
    await tester.dragFrom(
      tester.getRect(sheet).bottomCenter - const Offset(0, 31),
      const Offset(0, -255),
    );
    await tester.pumpAndSettle();
    expect(find.text('Done').hitTestable(), findsNothing);
    await tester.tap(find.text('90 minutes'));
    await tester.pumpAndSettle();
    expect(f.player.sleepDuration, const Duration(minutes: 90));
    expect(sheet, findsNothing);
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    handheldTest('portrait tiles, step direction and return at $scale', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        channelCount: 3,
        profile: _handheldPlayerProfile,
      );
      await show(tester, f, scale: scale);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      final strip = control('strip');
      final last = control('last');
      expect(last, findsNothing);
      final more = control('more');
      await _handheldPlayerTarget(tester, more, 'More about Program');
      final down = find.byTooltip('Channel down');
      final up = find.byTooltip('Channel up');
      for (final button in [down, up]) {
        expectHandheldTarget(tester, button, touch: true);
      }
      expect(tester.getCenter(down).dx, lessThan(tester.getCenter(up).dx));
      final audio = tester.getTopLeft(control('audio'));
      final playback = tester.getTopLeft(control('playback'));
      if (scale < 1.3) {
        expect(audio.dy, closeTo(playback.dy, .01));
      } else {
        expect(audio.dx, closeTo(playback.dx, .01));
        expect(audio.dy, greaterThan(playback.dy));
      }
      Future<void> step(Finder button, String id) async {
        final loads = f.native.loadCalls;
        await tester.tap(button);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(f.native.loadCalls, loads + 1);
        expect(f.player.currentChannel?.id, id);
      }

      await step(down, 'channel-2');
      await _handheldPlayerTarget(tester, last, 'Back to channel 7, Channel');
      expect(
        find.descendant(of: strip, matching: last),
        scale < 1.3 ? findsOneWidget : findsNothing,
      );
      await step(last, 'channel');
      await step(up, 'channel-1');
    });

    handheldTest('portrait failure tile keeps the whole error at $scale', (
      tester,
    ) async {
      final f = _Fixture(PlayerState.playing, profile: _handheldPlayerProfile);
      await show(tester, f, scale: scale);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.error, failureCode: 'network_error');
      await tester.pumpAndSettle();
      final value = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: control('playback'),
          matching: find.text('Playback error'),
        ),
      );
      expect(value.didExceedMaxLines, isFalse);
      expectHandheldWords([value]);
      final size = tester.getSize(control('playback'));
      for (final name in ['subtitles', 'audio', 'sleep']) {
        expect(tester.getSize(control(name)), size);
      }
    });

    handheldTest('portrait short window keeps the list usable at $scale', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        richProgram: true,
        channelCount: 12,
      );
      await show(tester, f, scale: scale, size: const Size(360, 420));
      await f.player.tune('channel');
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      final strip = tester.getRect(control('strip'));
      final content = find.byKey(
        const PageStorageKey('handheld-player-content'),
      );
      expect(tester.getRect(content).height, greaterThanOrEqualTo(72));
      await tester.drag(content, const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(tester.getRect(control('strip')), strip);
      expect(control('more').hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (minutes, label) in [(34, '34m left'), (118, '1h 58m left')]) {
    handheldTest(
      'time stays together in portrait details and More for $label',
      (tester) async {
        final end = DateTime(2026, 1, 16, 0, 15);
        final now = end.subtract(Duration(minutes: minutes));
        final duration = Duration(minutes: 60 + minutes);
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          channelCount: 2,
          guideClock: () => now,
          playerClock: () => now,
          nativeDuration: duration,
          nativePosition: const Duration(hours: 1),
          richItemOverride: _fixtureItem(
            0,
            rich: true,
            title: 'Rota',
            duration: duration,
          ),
        );
        await show(tester, f, scale: 2);
        await f.player.tune('channel-1');
        await f.player.tune('channel');
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        RenderParagraph timing(Finder parent) {
          final suffix = RegExp('\\s·\\s${label.replaceAll(' ', r'\s')}\$');
          return tester.renderObject<RenderParagraph>(
            find
                .descendant(
                  of: parent,
                  matching: find.textContaining(suffix, findRichText: true),
                )
                .first,
          );
        }

        int lines(RenderParagraph line, String phrase) {
          final text = line.text.toPlainText().replaceAll(RegExp(r'\s'), ' ');
          final start = text.indexOf(phrase);
          expect(start, isNonNegative, reason: text);
          return line
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + phrase.length,
                ),
              )
              .map((box) => box.bottom)
              .toSet()
              .length;
        }

        final details = timing(
          find.byKey(const PageStorageKey('handheld-player-content')),
        );
        await tester.tap(control('more'));
        await tester.pumpAndSettle();
        final sheet = timing(find.byKey(const Key('handheld-program-sheet')));
        expect((lines(details, label), lines(sheet, label)), (1, 1));
        expect(lines(sheet, '12:15 AM'), 1);
        expect(lines(sheet, '· $label'), 1);
      },
    );
  }

  handheldTest('More exposes the full synopsis at large text', (tester) async {
    final summary = List.filled(
      20,
      'Every complete sentence should be available.',
    ).join(' ');
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        summary: summary,
      ),
    );
    await show(tester, f, scale: 2);
    await f.player.tune('channel');
    await tester.pumpAndSettle();
    await tester.tap(control('more'));
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const Key('handheld-program-sheet')),
        matching: find.text(summary, findRichText: true),
      ),
    );
    expect(paragraph.didExceedMaxLines, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  handheldTest('portrait synopsis uses ellipsis only at the end of its preview', (
    tester,
  ) async {
    const summary =
        'The team argues about the new rota while the generator slowly fails, and somebody has to drive out in the rain to fetch the part that nobody ordered.';
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        summary: summary,
      ),
    );
    await show(tester, f, scale: 2, size: const Size(412, 915));
    await f.player.tune('channel');
    await tester.pumpAndSettle();
    for (final width in [412.0, 425.0, 446.0, 500.0]) {
      tester.view.physicalSize = Size(width, 915);
      await tester.pumpAndSettle();
      final first = tester.renderObject<RenderParagraph>(
        find.textContaining('The team argues', findRichText: true),
      );
      expect(first.maxLines, 1);
      expect(
        first.didExceedMaxLines,
        isFalse,
        reason: 'First line at $width dp',
      );
    }
  });

  handheldTest('portrait synopsis never divides an overlong word around More', (
    tester,
  ) async {
    final word = List.filled(30, 'Broadcast').join();
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      richItemOverride: _fixtureItem(
        0,
        rich: true,
        duration: const Duration(hours: 1),
        summary: word,
      ),
    );
    await show(tester, f);
    await f.player.tune('channel');
    await tester.pumpAndSettle();
    final summary = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText().startsWith('Broad'),
    );
    expect(summary, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(summary);
    expect(paragraph.text.toPlainText(), endsWith('…'));
    expectHandheldWords([paragraph]);
    expectHandheldTarget(tester, control('more'), touch: true);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    handheldTest(
      'portrait controls activate once and restore focus with ${key.debugName}',
      (tester) async {
        final f = _Fixture(
          PlayerState.playing,
          profile: _handheldPlayerProfile,
          tracks: const [
            PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
            PlayerTrack(id: 2, type: PlayerTrackType.subtitle, selected: false),
          ],
        );
        f.native.emitControlEvents = true;
        await show(tester, f);
        await f.player.tune('channel');
        f.native.emitState(PlayerState.playing);
        await tester.pumpAndSettle();
        FocusNode node(String name) =>
            tester.widget<TextButton>(control(name)).focusNode!;
        Future<void> activate(String name) async {
          node(name).requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        await activate('playback');
        expect(f.native.pausedValues, [true]);
        expect(find.text('Paused'), findsOneWidget);
        await activate('playback');
        expect(f.native.pausedValues, [true, false]);
        for (final name in ['sleep', 'audio', 'subtitles', 'more']) {
          await activate(name);
          if (name == 'more') {
            expect(
              find.byKey(const Key('handheld-program-sheet')),
              findsOneWidget,
            );
            expect(find.text('Watch'), findsNothing);
            await tester.binding.handlePopRoute();
          } else {
            expect(find.text('Done'), findsOneWidget);
            await tester.sendKeyEvent(key);
          }
          await tester.pumpAndSettle();
          expect(node(name).hasPrimaryFocus, isTrue, reason: name);
          expect(f.native.pausedValues, [true, false]);
          expect(f.native.loadCalls, 1);
        }
      },
    );
  }

  for (final tile in ['sleep', 'audio', 'more']) {
    handheldTest('portrait $tile returns focus to Player after rotation', (
      tester,
    ) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        tracks: const [
          PlayerTrack(id: 1, type: PlayerTrackType.audio, selected: true),
        ],
      );
      await show(tester, f);
      await f.player.tune('channel');
      f.native.emitState(PlayerState.playing);
      await tester.pumpAndSettle();
      tester.widget<TextButton>(control(tile)).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      tester.view
        ..physicalSize = const Size(915, 412)
        ..padding = const FakeViewPadding(left: 36, right: 36);
      await tester.pumpAndSettle();
      if (tile == 'more') {
        await tester.binding.handlePopRoute();
      } else {
        expect(
          tester
              .state<PlayerViewState>(find.byType(PlayerView))
              .handleSystemBack(),
          isTrue,
        );
      }
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Player root');
      expect(f.native.loadCalls, 1);
      expect(f.native.pausedValues, isEmpty);
    });
  }

  handheldTest('portrait tile can pause and resume during tune', (
    tester,
  ) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      blockLoad: true,
    );
    f.native.emitControlEvents = true;
    await show(tester, f);
    final pending = f.player.tune('channel');
    await tester.pump();
    final tile = control('playback');
    expect(
      find.descendant(of: tile, matching: find.text('Loading')),
      findsOneWidget,
    );
    await tester.tap(tile);
    await tester.pump();
    expect(
      find.descendant(of: tile, matching: find.text('Resume')),
      findsOneWidget,
    );
    await tester.tap(tile);
    await tester.pump();
    f.native.completeLoad();
    await tester.pumpAndSettle();
    expect(await pending, isTrue);
    // The pending load receives only the final viewer intent on release.
    expect(f.native.pausedValues, [false]);
  });
}
