part of 'player_view_test.dart';

void _handheldTuneAdmissionTests(
  void Function(String, WidgetTesterCallback) handheldTest,
) {
  final other = find.byKey(const ValueKey('handheld-channel-channel-1'));
  Future<_Fixture> show(
    WidgetTester tester, {
    bool portrait = false,
    bool blockLoad = false,
  }) async {
    final f = _Fixture(
      PlayerState.playing,
      profile: _handheldPlayerProfile,
      channelCount: 3,
      blockLoad: blockLoad,
    );
    addTearDown(f.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = portrait ? const Size(412, 915) : const Size(915, 412);
    addTearDown(tester.view.reset);
    await _pumpHandheldPlayer(tester, f);
    return f;
  }

  Future<void> block(_Fixture f, WidgetTester tester) async {
    f.native.failStop = true;
    expect(await f.player.logout(), isFalse);
    await tester.pumpAndSettle();
    expect(f.player.authorizationTransitionError, isNotNull);
  }

  void disabled(WidgetTester tester, Finder control) {
    final semantics = tester.getSemantics(control).getSemanticsData();
    expect(
      semantics.hasAction(SemanticsAction.tap),
      isFalse,
      reason: control.toString(),
    );
    expect(
      semantics.flagsCollection.isEnabled,
      Tristate.isFalse,
      reason: control.toString(),
    );
  }

  for (final activation in ['touch', 'Enter', 'digit', 'semantics']) {
    handheldTest('channel admission keeps blocked panel open for $activation', (
      tester,
    ) async {
      final f = await show(tester);
      expect(await f.player.tune('channel'), isTrue);
      await block(f, tester);
      f.player.showMiniGuide();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(f.player.miniGuideChannelId, 'channel-1');
      switch (activation) {
        case 'touch':
          await tester.tap(other);
        case 'Enter':
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        case 'digit':
          await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
        case 'semantics':
          disabled(tester, other);
      }
      await tester.pumpAndSettle();
      expect(f.player.overlay, PlayerOverlay.miniGuide);
      expect(f.player.miniGuideChannelId, 'channel-1');
      expect(f.native.loadCalls, 1);
    });
  }
  for (final unsupported in [false, true]) {
    handheldTest(
      'channel admission disables portrait controls unsupported=$unsupported',
      (tester) async {
        final f = await show(tester, portrait: true);
        expect(await f.player.tune('channel-2'), isTrue);
        expect(await f.player.tune('channel'), isTrue);
        if (unsupported) {
          f.native.emitState(PlayerState.unsupported);
          await tester.pumpAndSettle();
        } else {
          await block(f, tester);
        }
        final last = find.byKey(const Key('handheld-player-last'));
        expect(last, unsupported ? findsOneWidget : findsNothing);
        for (final action in [
          if (unsupported) last,
          find.byTooltip('Channel up'),
          find.byTooltip('Channel down'),
          other,
        ]) {
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          disabled(tester, action);
          await tester.tap(action);
          await tester.pumpAndSettle();
        }
        expect(f.native.loadCalls, 2);
        expect(f.player.currentChannel?.id, 'channel');
      },
    );
  }
  handheldTest(
    'channel admission allows superseding a tune but blocks page keys after a failed logout',
    (tester) async {
      final f = await show(tester, blockLoad: true);
      final pending = f.player.tune('channel');
      await tester.pump();
      f.player.showMiniGuide();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(f.player.tuning, isTrue);
      final node = tester.getSemantics(other);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();
      expect(f.player.currentChannel?.id, 'channel-1');
      f.native.completeLoad();
      await tester.pumpAndSettle();
      expect(await pending, isFalse);
      expect(f.native.loadCalls, 2);
      expect(f.player.currentChannel?.id, 'channel-1');
      await block(f, tester);
      f.player.closeOverlay();
      await tester.pumpAndSettle();
      for (final key in [
        LogicalKeyboardKey.pageUp,
        LogicalKeyboardKey.pageDown,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(f.player.overlay, PlayerOverlay.none);
        expect(f.native.loadCalls, 2);
      }
    },
  );

  handheldTest(
    'channel admission returns after a stopped handheld app resumes',
    (tester) async {
      final f = _Fixture(
        PlayerState.playing,
        profile: _handheldPlayerProfile,
        channelCount: 2,
      );
      addTearDown(f.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
      await _pumpHandheldPlayer(tester, f, shell: true);
      final c = tester.widget<PlayerView>(find.byType(PlayerView)).controller;
      await c.requestStop();
      await tester.pumpAndSettle();
      await c.setApplicationForeground(false);
      await tester.pumpAndSettle();
      final up = find.byTooltip('Channel up');
      disabled(tester, up);
      await c.setApplicationForeground(true);
      await tester.pumpAndSettle();
      final before = f.native.loadCalls;
      await tester.tap(up);
      await tester.pumpAndSettle();
      expect(f.native.loadCalls, before + 1);
      expect(c.currentChannel?.id, 'channel-1');
    },
  );
}
