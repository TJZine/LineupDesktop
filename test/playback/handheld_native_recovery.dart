part of 'player_view_test.dart';

void _handheldNativeRecoveryTests(
  void Function(String, WidgetTesterCallback) handheldTest,
) {
  for (final surface in ['portrait', 'slate', 'Guide']) {
    for (final rejected in [false, true]) {
      handheldTest(
        'native failure recovery waits for stop in $surface, rejected=$rejected',
        (tester) async {
          final f = _Fixture(
            PlayerState.playing,
            profile: _handheldPlayerProfile,
          );
          addTearDown(f.dispose);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = surface == 'slate'
                ? const Size(915, 412)
                : const Size(412, 915);
          addTearDown(tester.view.reset);
          await _pumpHandheldPlayer(tester, f, shell: surface == 'Guide');
          final c = tester
              .widget<PlayerView>(find.byType(PlayerView))
              .controller;
          expect(await c.tune('channel'), isTrue);
          f.native.emitState(PlayerState.playing);
          await tester.pumpAndSettle();
          if (surface == 'Guide') {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
          }

          final loads = f.native.loadCalls;
          final stops = f.native.stopCalls;
          final gate = f.native.stopGate = Completer<void>();
          f.native.failStop = rejected;
          f.native.emitState(PlayerState.error, failureCode: 'network_error');
          await tester.pumpAndSettle();
          expect(f.native.stopCalls, stops + 1);
          expect(
            find.text(PlaybackFailureCause.serverUnreachable.message),
            findsOneWidget,
          );
          final retry = find.widgetWithText(FilledButton, 'Retry');
          final row = find.byKey(const ValueKey('handheld-channel-channel'));
          bool hasTap(Finder finder) => tester
              .getSemantics(finder)
              .getSemanticsData()
              .hasAction(SemanticsAction.tap);
          expect(c.handheldPlaybackAction, isNull);
          expect(retry, findsNothing);
          if (surface == 'portrait') {
            expect(hasTap(row), isFalse);
            expect(
              hasTap(find.byKey(const Key('handheld-player-playback'))),
              isFalse,
            );
          }

          if (!rejected) {
            // Native stop publishes Stopped after retiring the load, before
            // its Future settles. Let that notification paint first.
            f.native.lastLoadGeneration = null;
            f.native.emitState(PlayerState.stopped);
            await tester.pumpAndSettle();
            expect(retry, findsNothing);
          }
          gate.complete();
          await tester.pumpAndSettle();
          expect(c.handheldPlaybackAction, HandheldPlaybackAction.retry);
          if (surface == 'portrait') expect(hasTap(row), isTrue);
          expect(retry, findsOneWidget);
          expect(hasTap(retry), isTrue);

          f.native.failStop = false;
          await tester.tap(surface == 'portrait' && rejected ? row : retry);
          await tester.pumpAndSettle();
          expect(f.native.loadCalls, loads + 1);
          expect(c.error, isNull);
        },
      );
    }
  }
}
