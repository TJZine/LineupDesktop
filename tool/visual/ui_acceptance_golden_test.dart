@TestOn('mac-os')
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_ui.dart';

import '../../test/support/golden_test_support.dart';
import '../../test/support/ui_fixture.dart';

const _viewport = Size(1280, 720);
const _goldenKey = Key('visual-acceptance-boundary');
final _fixedNow = DateTime.utc(2026, 1, 15, 3, 17);
final _syntheticArtwork = File('assets/branding/lineup-logo-mark.png')
    .readAsBytesSync();
final _nowPlayingArtwork = <Uri, Uint8List>{
  Uri.parse('test://now-playing/poster'): File(
    'test/support/now_playing/signal-after-midnight-poster.png',
  ).readAsBytesSync(),
  Uri.parse('test://now-playing/title'): File(
    'test/support/now_playing/signal-after-midnight-title.png',
  ).readAsBytesSync(),
  Uri.parse('/library/metadata/test/now-playing/cast-elias'): File(
    'test/support/now_playing/cast-elias-vale.png',
  ).readAsBytesSync(),
  Uri.parse('/library/metadata/test/now-playing/cast-mina'): File(
    'test/support/now_playing/cast-mina-park.png',
  ).readAsBytesSync(),
  Uri.parse('/library/metadata/test/now-playing/cast-solomon'): File(
    'test/support/now_playing/cast-solomon-reed.png',
  ).readAsBytesSync(),
  Uri.parse('/library/metadata/test/now-playing/cast-clara'): File(
    'test/support/now_playing/cast-clara-wynn.png',
  ).readAsBytesSync(),
};

void main() {
  setUpAll(loadPinnedTestFonts);

  setUp(TestWidgetsFlutterBinding.ensureInitialized);

  testWidgets('player OSD at 1920x1080', (tester) async {
    final fixture = _readyFixture(
      playerState: const PlayerStatus(
        state: PlayerState.paused,
        message: 'Paused',
      ),
    );
    await _pump(tester, fixture.build(), viewport: const Size(1920, 1080));
    await openDestination(tester, 'Player');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.byKey(const Key('player-osd-surface')), findsOneWidget);
    expect(find.byKey(const Key('player-now-playing-surface')), findsNothing);
    await _match(tester, 'player-osd-1920x1080.png', additionalPumps: 2);
  });

  testWidgets('player Now Playing at 1920x1080', (tester) async {
    final fixture = _readyFixture(
      useWordmarkArtwork: true,
      playerState: const PlayerStatus(
        state: PlayerState.playing,
        message: 'Playing',
      ),
      scenario: LineupScenario(
        channels: _richPlayerChannels,
        settings: const LineupSettings(guideHours: 4, reduceMotion: true),
      ),
    );
    await _pump(tester, fixture.build(), viewport: const Size(1920, 1080));
    await openDestination(tester, 'Player');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pump();

    expect(find.byKey(const Key('player-now-playing-surface')), findsOneWidget);
    await _match(
      tester,
      'player-now-playing-1920x1080.png',
      precacheLogo: true,
      precacheRenderedImages: true,
      additionalPumps: 2,
    );
  });

  testWidgets('Appearance chooser at large desktop size', (tester) async {
    final fixture = _readyFixture();
    await _pump(tester, fixture.build(), viewport: const Size(1920, 1080));
    await openDestination(tester, 'Settings');

    expect(find.byKey(const ValueKey('settings-field-Theme')), findsOneWidget);
    await _match(
      tester,
      'settings-appearance-ember-steel-1920x1080.png',
      precacheLogo: true,
    );
  });
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size viewport = _viewport,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = viewport;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(RepaintBoundary(key: _goldenKey, child: child));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _match(
  WidgetTester tester,
  String name, {
  bool precacheLogo = false,
  bool precacheRenderedImages = false,
  int additionalPumps = 0,
}) async {
  if (precacheLogo) {
    final context = tester.element(find.byKey(_goldenKey));
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/branding/lineup-logo-mark.png'),
        context,
      ),
    );
  }
  for (var index = 0; index < additionalPumps; index++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
  final boundary = find.byKey(_goldenKey);
  if (precacheRenderedImages) {
    final images = find.descendant(of: boundary, matching: find.byType(Image));
    await tester.runAsync(() async {
      for (final element in images.evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
  }
  // ClearLogoImage paints a RawImage from its own async decode cache.
  // This optional test lives outside test/, so allow its test-only hook.
  // ignore: invalid_use_of_visible_for_testing_member
  await tester.runAsync(clearLogoDecodesSettled);
  await tester.pump();
  markSubtreeNeedsPaint(tester.renderObject(boundary));
  await tester.pump();
  await expectLater(boundary, matchesGoldenFile('goldens/$name'));
}

UiFixture _readyFixture({
  LineupScenario? scenario,
  PlayerStatus? playerState,
  bool useWordmarkArtwork = false,
}) {
  final player = FixturePlayer()
    ..capabilities = PlayerCapabilities.forHost(desktopProfile.host);
  if (playerState != null) {
    player.emit(
      playerState,
      position: const Duration(minutes: 18),
      duration: const Duration(minutes: 48),
      telemetry: useWordmarkArtwork
          ? const PlayerTelemetry(
              width: 3840,
              height: 2160,
              videoCodec: 'hevc',
              gamma: 'pq',
            )
          : const PlayerTelemetry(
              width: 1920,
              height: 1080,
              videoCodec: 'h264',
            ),
    );
  }
  final controller = _VisualController(
    scenario: (scenario ?? const LineupScenario()).withDefaults(
      LineupScenario(
        stage: SetupStage.ready,
        channels: _channels,
        currentChannelId: _channels[1].id,
      ),
    ),
  )..useWordmarkArtwork = useWordmarkArtwork;
  return UiFixture(
    controller: controller,
    player: player,
    guideClock: () => _fixedNow,
  );
}

class _VisualController extends FixtureController {
  _VisualController({super.scenario});

  bool useWordmarkArtwork = false;

  @override
  Future<Uint8List?> artworkForPath(
    Uri path, {
    int? width,
    int? height,
  }) async => useWordmarkArtwork ? _nowPlayingArtwork[path] : _syntheticArtwork;

  @override
  Future<ScheduleIndex> loadScheduleFor(Channel channel) async =>
      buildChannelSchedule(channel, (channel.source as ManualSource).items);
}

final _channels = List.generate(
  12,
  (index) => Channel(
    id: 'channel-$index',
    number: index + 1,
    name: const [
      'Action Cinema',
      'Comedy Club',
      'Documentary',
      'Family Favorites',
    ][index % 4],
    source: ManualSource([
      for (var program = 0; program < 8; program++)
        ChannelItem(
          id: 'program-$index-$program',
          title: const [
            'The Long Way Home',
            'City Stories',
            'After Midnight',
            'World in Focus',
          ][(index + program) % 4],
          showTitle: program.isEven ? 'Lineup Originals' : null,
          duration: Duration(minutes: 24 + program * 4),
        ),
    ]),
    playbackMode: PlaybackMode.sequential,
    anchor: DateTime.utc(2026, 8, 13),
    shuffleSeed: index,
  ),
  growable: false,
);

final _richPlayerChannels = [
  for (final channel in _channels)
    if (channel.id != 'channel-1')
      channel
    else
      Channel(
        id: channel.id,
        number: channel.number,
        name: 'Midnight Mysteries',
        source: ManualSource([
          for (var program = 0; program < 8; program++)
            ChannelItem(
              id: 'program-1-$program',
              title: const [
                'The Last Frequency',
                'Voices in the Static',
                'A Light Below',
                'The Silent Relay',
              ][program % 4],
              showTitle: 'Signal After Midnight',
              duration: const Duration(minutes: 48),
              poster: Uri.parse('test://now-playing/poster'),
              backdrop: Uri.parse('test://now-playing/poster'),
              clearLogo: Uri.parse('test://now-playing/title'),
              summary: 'When a vanished emergency broadcast returns after twenty years, a night-shift radio engineer and a skeptical detective trace its coded warnings through a city that insists the original case never happened.',
              contentRating: 'TV-14',
              genres: const ['Mystery', 'Drama', 'Thriller'],
              year: 2026,
              seasonNumber: 1,
              episodeNumber: program + 1,
              resolution: '4K',
              videoCodec: 'hevc',
              audioCodec: 'eac3',
              audioChannels: 6,
              dynamicRange: 'HDR10',
              cast: [
                ChannelCastMember(
                  name: 'Elias Vale',
                  role: 'Jonah Mercer',
                  portrait: Uri.parse(
                    '/library/metadata/test/now-playing/cast-elias',
                  ),
                ),
                ChannelCastMember(
                  name: 'Mina Park',
                  role: 'Detective Hana Voss',
                  portrait: Uri.parse(
                    '/library/metadata/test/now-playing/cast-mina',
                  ),
                ),
                ChannelCastMember(
                  name: 'Solomon Reed',
                  role: 'Arthur Bell',
                  portrait: Uri.parse(
                    '/library/metadata/test/now-playing/cast-solomon',
                  ),
                ),
                ChannelCastMember(
                  name: 'Clara Wynn',
                  role: 'June Mercer',
                  portrait: Uri.parse(
                    '/library/metadata/test/now-playing/cast-clara',
                  ),
                ),
                ChannelCastMember(name: 'Noa Bell', role: 'Evelyn Shaw'),
              ],
            ),
        ]),
        playbackMode: channel.playbackMode,
        anchor: channel.anchor,
        shuffleSeed: channel.shuffleSeed,
      ),
];
