part of 'player_view_test.dart';

void _osdFitCases(void Function(String, WidgetTesterCallback) handheldTest) {
  const longTitle = 'It’s Always Raining in Aberdeen and the Outer Hebrides';
  final badge = find.byKey(const Key('player-osd-channel-bug'));
  final title = find.byKey(const Key('player-osd-title'));

  Future<PlayerCoordinator> mount(
    WidgetTester t, {
    int timeoutSeconds = 4,
    Size size = const Size(800, 360),
    double scale = 2,
    bool extra = false,
    bool extended = false,
    String? library,
    bool fourDigits = false,
  }) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      channelCount: 2,
      shortPrograms: true,
      dvrControlsEnabled: extra,
      nativePosition: extended
          ? const Duration(hours: 10)
          : const Duration(minutes: 10),
      nativeDuration: extended
          ? const Duration(hours: 12, minutes: 58)
          : const Duration(hours: 1),
      richItemOverride: const ChannelItem(
        id: 'program',
        title: 'Rota',
        showTitle: longTitle,
        seasonNumber: 3,
        episodeNumber: 3,
        duration: Duration(hours: 1),
      ),
    );
    addTearDown(f.dispose);
    const name = 'Documentary and Discovery Programming';
    f.lineup.fixtureActor.replaceChannels([
      if (library == null) ...[
        f.lineup.channels.first.copyWith(name: name),
        f.lineup.channels.last,
      ] else
        for (final channel in f.lineup.channels)
          Channel.fromJson({
            ...channel.toJson(),
            'name': name,
            if (fourDigits) ...{
              'number': channel.number == 7 ? 1000 : 999,
              'kind': ChannelKind.tv.name,
            },
            'sourceLibraries': {
              'tv': channel.number == 7 ? library : 'Kids TV',
            },
          }),
    ]);
    f.lineup.fixtureActor.publishSettings(
      f.lineup.settings.copyWith(osdAutoHideSeconds: timeoutSeconds),
    );
    final side = size.width == 800 ? 28.0 : 36.0;
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = FakeViewPadding(left: side, right: side);
    addTearDown(t.view.reset);
    await _pumpHandheldPlayer(
      t,
      f,
      shell: true,
      scaler: AndroidFontScale(scale),
    );
    final c = t.widget<PlayerView>(find.byType(PlayerView)).controller;
    expect(await c.tune('channel'), isTrue);
    f.native.emitState(PlayerState.playing);
    await t.pump();
    c.showOsd();
    await t.pumpAndSettle();
    expect(c.channelTagWindowActive, isTrue);
    expect(title, findsOneWidget);
    return c;
  }

  handheldTest('handheld badge keeps an identifying library prefix', (t) async {
    const library = 'Western European and British Documentary Archives';
    await mount(t, library: library);
    final tag = find.descendant(of: badge, matching: find.text('· $library'));
    expect(tag, findsOneWidget);
    final text = t.widget<Text>(tag);
    expect(text.overflow, TextOverflow.ellipsis);
    final context = t.element(tag);
    final style = DefaultTextStyle.of(context).style.merge(text.style);
    double width(String value) => TextPainter.computeWidth(
      text: TextSpan(text: value, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    expect(t.getSize(tag).width, greaterThanOrEqualTo(width('· W…')));
    expect(t.getSize(tag).width, lessThan(width('· $library')));
    expect(find.bySemanticsLabel(RegExp('$library library')), findsOneWidget);
    expect(_drawnRect(t, badge).overlaps(_drawnRect(t, title)), isFalse);
  });

  handheldTest(
    'handheld badge keeps the library when only the name ellipsis fits',
    (t) async {
      const library = 'Western European and British Documentary Archives';
      await mount(
        t,
        size: const Size(640, 360),
        library: library,
        fourDigits: true,
      );
      final name = find.descendant(of: badge, matching: find.text('…'));
      expect(t.renderObject<RenderParagraph>(name).didExceedMaxLines, isFalse);
      final tag = find.descendant(of: badge, matching: find.text('· W…'));
      expect(tag, findsOneWidget);
      final paragraph = t.renderObject<RenderParagraph>(tag);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 2, extentOffset: 3),
        ),
        isNotEmpty,
      );
      expect(
        find.bySemanticsLabel(RegExp('Channel 1000, .*TV, $library library')),
        findsOneWidget,
      );
      expect(_drawnRect(t, badge).overlaps(_drawnRect(t, title)), isFalse);
    },
  );

  for (final timeout in [false, true]) {
    handheldTest(
      'handheld channel steps leave inert with controls timeout=$timeout',
      (t) async {
        final c = await mount(t, timeoutSeconds: 6);
        final up = find.byIcon(Icons.keyboard_arrow_up);
        final down = find.byIcon(Icons.keyboard_arrow_down);
        expect(up.hitTestable(), findsOneWidget);
        Iterable<String> buttons() => t.semantics
            .simulatedAccessibilityTraversal()
            .where((node) => node.getSemanticsData().flagsCollection.isButton)
            .map((node) => node.tooltip);
        expect(buttons(), containsAll(['Channel down', 'Channel up']));
        final start = _drawnRect(t, up);
        final titleStart = _drawnRect(t, title);
        if (timeout) {
          await t.pump(const Duration(seconds: 6));
        } else {
          await t.tapAt(const Offset(28, 128));
          await t.pump();
        }
        expect(c.overlay, PlayerOverlay.none);
        for (final ms in [0, 100, 100]) {
          await t.pump(Duration(milliseconds: ms));
          final distance = _drawnRect(t, title).top - titleStart.top;
          if (ms > 0) expect(distance, greaterThan(0));
          for (final step in [down, up]) {
            expect(step, findsOneWidget);
            expect(_drawnRect(t, step).top - start.top, closeTo(distance, .1));
            expect(step.hitTestable(), findsNothing);
            expect(Focus.of(t.element(step)).canRequestFocus, isFalse);
          }
          // TooltipVisibility alone leaves two unnamed buttons in traversal.
          expect(buttons(), isEmpty);
        }
        if (timeout) {
          await t.pumpAndSettle();
          expect(title, findsNothing);
        } else {
          c.showMiniGuide();
          await t.pump();
          expect(c.overlay, PlayerOverlay.miniGuide);
        }
        expect(up, findsNothing);
        expect(down, findsNothing);
      },
    );
  }

  handheldTest('a covering route interrupts the channel steps exit', (t) async {
    final c = await mount(t);
    final up = find.byIcon(Icons.keyboard_arrow_up);
    c.closeOverlay();
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    expect(up, findsOneWidget);
    final navigator = Navigator.of(t.element(title));
    unawaited(
      showDialog<void>(
        context: t.element(title),
        builder: (_) => const Dialog(child: Text('Dialog')),
      ),
    );
    await t.pump();
    expect(title, findsOneWidget);
    expect(up, findsNothing);
    navigator.pop();
    await t.pump();
    expect(up, findsNothing);
    await t.pumpAndSettle();
  });

  handheldTest(
    'handheld channel steps retire only with the OSD that fit them',
    (t) async {
      final c = await mount(t, scale: 1);
      final up = find.byIcon(Icons.keyboard_arrow_up);
      expect(up, findsNothing);
      c.closeOverlay();
      await t.pump();
      t.view.physicalSize = const Size(915, 412);
      await t.pump(const Duration(milliseconds: 50));
      expect(title, findsOneWidget);
      expect(up, findsNothing);
      c.showOsd();
      await t.pumpAndSettle();
      expect(up.hitTestable(), findsOneWidget);
      c.closeOverlay();
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(up, findsOneWidget);
      expect(up.hitTestable(), findsNothing);
    },
  );

  double? checkFrame(WidgetTester t) {
    if (badge.evaluate().isEmpty) return null;
    final tag = _drawnRect(t, badge);
    for (final element in title.evaluate()) {
      final rect = _drawnRect(t, find.byWidget(element.widget));
      expect(tag.overlaps(rect), isFalse, reason: '$tag vs $rect');
    }
    return tag.width;
  }

  Future<List<double>> checkSlide(WidgetTester t) async {
    // Sample both ends and the frames where the sliding title leaves or
    // enters the badge's vertical band. Allow the switcher to retire at 350 ms.
    final widths = <double>[];
    for (var frame = 0; frame < 35; frame++) {
      await t.pump(const Duration(milliseconds: 10));
      if (checkFrame(t) case final width?) widths.add(width);
    }
    await t.pump(const Duration(milliseconds: 1));
    checkFrame(t);
    return widths;
  }

  for (final timeout in [false, true]) {
    for (final active in [true, false]) {
      handheldTest(
        'handheld badge motion on dismissal timeout=$timeout active=$active',
        (t) async {
          final seconds = active ? 2 : 6;
          final c = await mount(t, timeoutSeconds: seconds);
          final capped = checkFrame(t)!;
          if (timeout) {
            await t.pump(Duration(seconds: seconds));
          } else {
            if (!active) await t.pump(const Duration(seconds: 4));
            await t.tapAt(const Offset(28, 128));
            await t.pump();
          }
          expect(c.overlay, PlayerOverlay.none);
          expect(c.channelTagWindowActive, active);
          expect(title, findsOneWidget);
          expect(checkFrame(t), closeTo(capped, .01));
          final widths = await checkSlide(t);
          expect(widths.first, closeTo(capped, .01));
          expect(title, findsNothing);
          if (active) {
            final natural = checkFrame(t)!;
            expect(widths, contains(inExclusiveRange(capped, natural)));
          } else {
            expect(badge, findsNothing);
          }
        },
      );
    }
  }

  handheldTest(
    'handheld badge motion when controls enter over the channel tag',
    (t) async {
      final c = await mount(t);
      final capped = checkFrame(t)!;
      c.closeOverlay();
      await t.pumpAndSettle();
      expect(title, findsNothing);
      expect(c.channelTagWindowActive, isTrue);
      final natural = checkFrame(t)!;
      expect(natural, greaterThan(capped));
      await t.tapAt(const Offset(28, 128));
      await t.pump();
      expect(c.overlay, PlayerOverlay.osd);
      expect(checkFrame(t), closeTo(natural, .01));
      final widths = await checkSlide(t);
      expect(widths, contains(inExclusiveRange(capped, natural)));
      expect(checkFrame(t), closeTo(capped, .01));
    },
  );

  handheldTest(
    'handheld badge motion resizes and reopens while a title leaves',
    (t) async {
      final c = await mount(t);
      final cap = checkFrame(t)!;
      c.closeOverlay();
      await t.pump();
      await t.pump(const Duration(milliseconds: 10));
      t.view.physicalSize = const Size(790, 360);
      await t.pump();
      expect(checkFrame(t), lessThan(cap));
      c.showOsd();
      await t.pump();
      checkFrame(t);
      await checkSlide(t);
      expect(title, findsOneWidget);
      c.showMiniGuide();
      await t.pump();
      expect(badge, findsNothing);
      await t.pump(const Duration(milliseconds: 10));
      c.showOsd();
      await t.pump();
      checkFrame(t);
      await checkSlide(t);
      final resized = checkFrame(t)!;
      expect(resized, lessThan(cap));
      expect(await c.tune('channel-1'), isTrue);
      await t.pumpAndSettle();
      expect(checkFrame(t), lessThan(resized));
      expect(await c.tune('channel'), isTrue);
      await t.pumpAndSettle();
      expect(checkFrame(t), closeTo(resized, .01));
    },
  );

  handheldTest('bold time labels stack when they no longer fit side by side', (
    t,
  ) async {
    final c = await mount(t, extended: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final timing = find.byKey(const Key('player-osd-timing'));
    final left = find.byKey(const Key('player-osd-remaining'));
    Future<void> layout(double width, {required bool bold}) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(boldText: bold);
      t.view
        ..physicalSize = Size(width, 360)
        ..padding = FakeViewPadding.zero;
      await t.pumpAndSettle();
      c.showOsd();
      await t.pumpAndSettle();
    }

    double labels() => t.getSize(timing).width + t.getSize(left).width;
    await layout(800, bold: false);
    final regular = labels();
    await layout(800, bold: true);
    final bold = labels();
    expect(bold - regular, greaterThan(4));

    // Halfway: room for the regular labels and their gap, not for bold ones.
    final room = (regular + bold) / 2 + 24;
    final canvas = math.max(room + 48, room / .9);
    for (final isBold in [false, true]) {
      await layout(canvas * .9, bold: isBold);
      expect(
        t.getSize(find.byKey(const Key('player-osd-progress-block'))).width,
        closeTo(room, .1),
      );
      expect(
        t.getRect(left).top > t.getRect(timing).center.dy,
        isBold,
        reason: 'bold $isBold',
      );
    }
  });

  handheldTest('Up next gives up its time before its title', (t) async {
    final now = DateTime(2026, 12, 23, 20);
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      shortPrograms: true,
      longNextTitle: true,
      guideClock: () => now,
      playerClock: () => now,
    );
    addTearDown(f.dispose);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 360);
    addTearDown(t.view.reset);
    const title =
        'A deliberately long synthetic next program title that must remain ellipsized';
    final next = find.byKey(const Key('player-osd-next'));
    for (final (scale, bold) in [(1.0, false), (1.3, false), (1.0, true)]) {
      final seen = <String>{};
      for (final width in [
        for (var width = 560.0; width <= 1240; width += 40) width,
        // Wide enough for the whole line in any font.
        3600.0,
      ]) {
        final reason = 'width $width, text $scale, bold $bold';
        t.view.physicalSize = Size(width, 360);
        t.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(boldText: bold);
        addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await _pumpHandheldPlayer(t, f, scaler: AndroidFontScale(scale));
        if (f.player.currentChannel == null || f.player.nextProgram == null) {
          expect(await f.player.tune('channel'), isTrue);
          f.native.emitState(PlayerState.playing);
        }
        if (_portraitShown(t, f.player)) await f.player.toggleFullscreen();
        f.player.showOsd();
        await t.pumpAndSettle();
        expect(f.player.nextProgram, isNotNull, reason: reason);
        const sentence = 'Up next · 8:30 PM · $title';
        final spoken = t.semantics.simulatedAccessibilityTraversal().map(
          (node) => sentence.allMatches(node.label).length,
        );
        expect(spoken.fold(0, (a, b) => a + b), 1, reason: reason);
        if (next.evaluate().isEmpty) {
          seen.add('nothing');
          continue;
        }
        final text = t.widget<Text>(next);
        expect(text.semanticsLabel, sentence);
        final paragraph = t.renderObject<RenderParagraph>(
          find.descendant(of: next, matching: find.byType(RichText)),
        );
        if (text.data == text.semanticsLabel) {
          seen.add('time');
          expect(paragraph.didExceedMaxLines, isFalse, reason: reason);
          continue;
        }
        seen.add('title');
        expect(text.data, 'Up next · $title', reason: reason);
        // At least the first letters of the title are drawn.
        final start = TextPainter.computeWidth(
          text: TextSpan(text: 'Up next · A d', style: paragraph.text.style),
          textDirection: TextDirection.ltr,
          textScaler: paragraph.textScaler,
        );
        expect(paragraph.size.width, greaterThan(start), reason: reason);
      }
      expect(seen, {'nothing', 'title', 'time'}, reason: 'text $scale');
    }
  });

  for (final size in [const Size(800, 360), const Size(915, 412)]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final extra in [false, true]) {
        for (final extended in [false, true]) {
          handheldTest(
            'long handheld title clearance $size scale=$scale extras=$extra extended=$extended',
            (t) async {
              final c = await mount(
                t,
                size: size,
                scale: scale,
                extra: extra,
                extended: extended,
              );
              Rect rect(String name) =>
                  _drawnRect(t, find.byKey(Key('player-osd-$name')));
              final title = rect('title');
              final badge = rect('channel-bug');
              final timing = rect('progress-block');
              if (extended) {
                expect(find.text('10:00:00 / 12:58:00'), findsOneWidget);
                expect(find.text('2h 58m left'), findsOneWidget);
                expect(c.nextProgram, isNotNull);
                if (size.width == 915 && scale == 1) {
                  expect(
                    find.byKey(const Key('player-osd-next')),
                    findsOneWidget,
                  );
                }
              }
              expect(
                title.overlaps(badge),
                isFalse,
                reason: '$title vs $badge',
              );
              if (title.top < badge.bottom) {
                expect(badge.width, lessThanOrEqualTo(timing.width / 2 + .01));
                expect(title.width, greaterThan(timing.width * .44));
              } else {
                expect(badge.width, greaterThan(timing.width / 2));
              }
              expect(
                find.bySemanticsLabel(
                  RegExp('.*Documentary and Discovery Programming.*'),
                ),
                findsWidgets,
              );
              expect(timing.bottom, lessThanOrEqualTo(size.height));
              expect(find.bySemanticsLabel(longTitle), findsWidgets);
              final step = find.byTooltip('Channel up');
              if (!extended && size.width == 800 && scale == 1) {
                expect(step, findsNothing);
                expect(
                  t
                      .widget<Text>(find.byKey(const Key('player-osd-title')))
                      .maxLines,
                  2,
                );
              }
              if (step.evaluate().isNotEmpty) {
                for (final label in ['Channel up', 'Channel down']) {
                  final box = _drawnRect(t, find.byTooltip(label));
                  expect(title.overlaps(box), isFalse);
                  expect(rect('status').overlaps(box), isFalse);
                }
              }
            },
          );
        }
      }
    }
  }
}

bool _portraitShown(WidgetTester t, PlayerCoordinator player) =>
    PlayerView.usesPortraitComposition(
      t.element(find.byType(PlayerView)),
      player,
    );
