part of 'player_view_test.dart';

void _osdFitCases(void Function(String, WidgetTesterCallback) handheldTest) {
  const longTitle = 'It’s Always Raining in Aberdeen and the Outer Hebrides';
  for (final size in [const Size(800, 360), const Size(915, 412)]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final extra in [false, true]) {
        for (final extended in [false, true]) {
          handheldTest(
            'long handheld title clearance $size scale=$scale extras=$extra extended=$extended',
            (t) async {
              final f = _Fixture(
                PlayerState.playing,
                profile: _handheldPlayerProfile,
                dvrControlsEnabled: extra,
                shortPrograms: true,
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
              f.lineup.fixtureActor.replaceChannels([
                f.lineup.channels.first.copyWith(
                  name: 'Documentary and Discovery Programming',
                ),
              ]);
              t.view
                ..devicePixelRatio = 1
                ..physicalSize = size;
              final side = size.width == 800 ? 28.0 : 36.0;
              t.view.padding = FakeViewPadding(left: side, right: side);
              addTearDown(t.view.reset);
              await _pumpHandheldPlayer(
                t,
                f,
                shell: true,
                scaler: AndroidFontScale(scale),
              );
              final c = t
                  .widget<PlayerView>(find.byType(PlayerView))
                  .controller;
              expect(await c.tune('channel'), isTrue);
              f.native.emitState(PlayerState.playing);
              c.showOsd();
              await t.pumpAndSettle();
              Rect rect(String name) =>
                  _drawnRect(t, find.byKey(Key('player-osd-$name')));
              final title = rect('title');
              final badge = rect('channel-bug');
              final timing = rect('progress-block');
              if (extended) {
                expect(find.text('10:00:00 / 12:58:00'), findsOneWidget);
                expect(find.text('2h 58m left'), findsOneWidget);
                expect(c.nextProgram, isNotNull);
                expect(
                  find.byKey(const Key('player-osd-next')),
                  findsOneWidget,
                );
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
