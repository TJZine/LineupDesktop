import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../support/ui_fixture.dart';

/// Every page that has an unchecked checkbox or an off switch, in every theme.
/// The colors are read from the painted page, so a focus fill, a card or a
/// hover tint counts the way a viewer sees it.
void main() {
  for (final device in _Device.values) {
    for (final theme in LineupThemeName.values) {
      final name = '${device.name}, ${theme.label}';

      _page('settings switches stand out: $name', device, (page) async {
        await page.open(_ready(theme));
        await page.destination('Settings');
        await page.tap(find.text('Accessibility', findRichText: true).first);
        await page.check('Accessibility', _off(find.byType(Scaffold)));
      });

      _page('subtitle switches stand out: $name', device, (page) async {
        await page.open(_ready(theme));
        await page.destination('Settings');
        await page.tap(find.text('Subtitles', findRichText: true).first);
        await page.tap(
          find.byKey(const Key('subtitle-field-subtitleCustomise')),
        );
        await page.check(
          'Customize',
          _off(find.byKey(const Key('subtitle-rows'))),
        );
      });

      _page('channel selection stands out: $name', device, (page) async {
        await page.open(_ready(theme));
        await page.destination('Channels');
        if (device == _Device.phone) {
          await page.tap(find.byTooltip('More channel actions'));
          await page.tap(find.text('Select channels'));
        } else {
          await page.tap(find.text('Select'));
        }
        final row = find.byKey(const ValueKey('channel-row-one'));
        await page.check('Manage channels', _unchecked(row), row: row);
      });

      _page('Studio controls stand out: $name', device, (page) async {
        await page.open(_ready(theme));
        await page.destination('Channels');
        await page.tap(find.byKey(const ValueKey('channel-row-one')));
        final watched = find.byKey(const Key('studio-filter-include-watched'));
        await page.check('Include watched items', _off(watched), fill: false);
        await page.check(
          'Include specials',
          _off(find.byKey(const Key('studio-include-specials'))),
          fill: false,
        );
        await page.tap(find.byKey(const Key('studio-library-add-filter')));
        await page.tap(find.byKey(const Key('studio-filter-genre')));
        await page.check(
          'Filter values',
          _unchecked(find.byKey(const Key('studio-filter-picker-genre'))),
          fill: false,
        );
      });

      _page('hand-picked selection stands out: $name', device, (page) async {
        await page.open(_ready(theme));
        await page.destination('Channels');
        await page.tap(find.byKey(const ValueKey('channel-row-two')));
        await page.tap(find.byKey(const Key('studio-manual-browse-stage')));
        await page.tap(find.text('Select'));
        await page.check(
          'Browse library',
          _unchecked(find.byKey(const Key('studio-results'))),
          fill: false,
        );
      });

      _page('setup controls stand out: $name', device, (page) async {
        await page.open(_setup(theme));
        final movies = find.byKey(const ValueKey('library-row-movies'));
        final shows = find.byKey(const ValueKey('library-row-tv'));
        final all = find.ancestor(
          of: find.byKey(const ValueKey('select-all-libraries')),
          matching: find.byType(TextButton),
        );
        for (final row in [movies, shows]) {
          await page.tap(
            find.descendant(of: row, matching: find.byType(Checkbox)),
          );
        }
        await page.check('Libraries', _unchecked(movies), row: movies);
        await page.check('Select all', _unchecked(all), row: all);
        await page.tap(
          find.descendant(of: all, matching: find.text('Select all')),
        );
        await page.tap(find.byKey(const ValueKey('scan-selected-libraries')));

        final genres = find.widgetWithText(CheckboxListTile, 'Genres');
        await page.tap(
          find.descendant(of: genres, matching: find.byType(Text)).first,
        );
        await page.check('Channel sources', _unchecked(genres), row: genres);
        await page.tap(find.byKey(const ValueKey('configure-section-1')));
        await page.check('Additional versions', _off(find.byType(Scaffold)));
        await page.tap(find.byKey(const ValueKey('setup-playback-block')));
        final specials = find.byType(CheckboxMenuButton);
        await page.check('Specials', _unchecked(specials), row: specials);

        await page.tap(find.byKey(const ValueKey('review-channels')));
        final replace = find.text('Replace generated channels');
        if (replace.evaluate().isEmpty) {
          await page.tester.scrollUntilVisible(
            replace,
            130,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('channel-setup-review-roster')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await page.tap(replace);
        final consent = find.byKey(
          const ValueKey('channel-setup-replace-confirmation'),
        );
        if (consent.evaluate().isEmpty) {
          await page.tester.scrollUntilVisible(
            consent,
            200,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('channel-setup-review-roster')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await page.check('Review consent', _unchecked(consent), row: consent);
      });
    }
  }

  test('checked and disabled controls keep their colors', () {
    for (final theme in LineupThemeName.values) {
      for (final form in FormFactor.values) {
        final data = LineupTheme.forName(theme, formFactor: form);
        final roles = data.extension<LineupThemeRoles>()!;
        for (final (box, toggle) in [
          (data.checkboxTheme, data.switchTheme),
          (
            LineupTheme.checkboxStyle(roles),
            LineupTheme.switchStyle(roles, onFocusFill: true),
          ),
        ]) {
          const on = {WidgetState.selected};
          const disabled = {WidgetState.disabled};
          final side = box.side! as WidgetStateBorderSide;
          expect(side.resolve(on), isNull);
          expect(side.resolve({...on, ...disabled}), isNull);
          expect(
            side.resolve(disabled),
            BorderSide(color: roles.defaultBorder, width: 2),
          );
          expect(box.fillColor!.resolve(on), roles.progressFill);
          expect(box.checkColor!.resolve(on), roles.onFocus);
          for (final states in [
            on,
            disabled,
            {...on, ...disabled},
          ]) {
            expect(toggle.thumbColor!.resolve(states), isNull);
            expect(toggle.trackColor!.resolve(states), isNull);
          }
          expect(toggle.trackOutlineColor!.resolve(on), Colors.transparent);
          expect(
            toggle.trackOutlineColor!.resolve(disabled),
            roles.defaultBorder,
          );
        }
        expect(data.colorScheme.outline, roles.defaultBorder);
        expect(
          data.inputDecorationTheme.enabledBorder!.borderSide.color,
          roles.defaultBorder,
        );
      }
    }
  });
}

enum _Device { desktop, tv, phone }

Finder _unchecked(Finder root) => find.descendant(
  of: root,
  matching: find.byWidgetPredicate(
    (w) => w is Checkbox && w.value == false && w.onChanged != null,
  ),
);

Finder _off(Finder root) => find.descendant(
  of: root,
  matching: find.byWidgetPredicate(
    (w) => w is Switch && !w.value && w.onChanged != null,
  ),
);

void _page(
  String name,
  _Device device,
  Future<void> Function(_Page page) body,
) => testWidgets(name, (tester) async {
  debugDefaultTargetPlatformOverride = device == _Device.desktop
      ? TargetPlatform.macOS
      : TargetPlatform.android;
  final (size, ratio) = switch (device) {
    _Device.desktop => (const Size(1280, 720), 1.0),
    _Device.tv => (const Size(960, 540), 2.0),
    _Device.phone => (const Size(412, 915), 2.0),
  };
  tester.view
    ..devicePixelRatio = ratio
    ..physicalSize = size * ratio;
  tester.view.display
    ..devicePixelRatio = ratio
    ..size = size * ratio;
  addTearDown(tester.view.display.reset);
  addTearDown(tester.view.reset);
  try {
    final page = _Page(tester, device);
    await body(page);
    expect(page.checked, greaterThan(0));
    expect(page.faults, isEmpty, reason: page.faults.join('\n'));
    await tester.pumpWidget(const SizedBox.shrink());
    await page.settle();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
});

class _Page {
  _Page(this.tester, this.device);

  static const _boundary = Key('painted-page');
  final WidgetTester tester;
  final _Device device;
  final faults = <String>[];
  var checked = 0;

  bool get tv => device == _Device.tv;

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(_Controller controller) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundary,
        child: ColoredBox(
          color: Colors.black,
          child: UiFixture(
            controller: controller,
            player: FixturePlayer.preloaded(),
            guideClock: () => DateTime.utc(2026, 1, 15, 3),
            profile: switch (device) {
              _Device.desktop => desktopProfile,
              _Device.tv => tvProfile,
              _Device.phone => const DeviceProfile(
                host: TargetPlatform.android,
                formFactor: FormFactor.handheld,
              ),
            },
          ).build(),
        ),
      ),
    );
    await settle();
  }

  Future<void> destination(String name) async {
    if (device == _Device.phone) {
      return tap(find.byKey(ValueKey('handheld-tab-${name.toLowerCase()}')));
    }
    await tap(find.byTooltip('Open Lineup menu'));
    await tap(find.text(name == 'Channels' ? 'Manage channels' : name).last);
  }

  /// The control that holds the focus for what is drawn at [finder].
  FocusNode _node(Finder finder) {
    FocusNode? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget is RawImage ||
          element.widget is RichText ||
          element.widget is CustomPaint) {
        final node = Focus.maybeOf(element, scopeOk: true);
        if (node != null &&
            node is! FocusScopeNode &&
            node.canRequestFocus &&
            node.rect.height < 200) {
          found = node;
          return;
        }
      }
      element.visitChildren(visit);
    }

    final element = finder.evaluate().first;
    visit(element);
    // A tile or a row can own the focus of the control inside it.
    for (
      var node = Focus.maybeOf(element, scopeOk: true);
      found == null && node != null && node is! FocusScopeNode;
      node = node.parent
    ) {
      if (node.canRequestFocus && node.rect.height < 200) found = node;
    }
    return found ?? (throw StateError('Nothing takes the focus at $finder'));
  }

  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    if (tv) {
      _node(finder).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
    } else {
      await tester.tap(finder);
    }
    await settle();
  }

  /// Checks the first of [controls] at rest, and on TV also in a focused row.
  /// [row] owns the focus where the control itself doesn't. Studio's own rows
  /// have no light [fill], so the resting colors hold there.
  Future<void> check(
    String place,
    Finder controls, {
    Finder? row,
    bool fill = true,
  }) async {
    final control = controls.first;
    expect(control, findsOneWidget, reason: place);
    await Scrollable.ensureVisible(tester.element(control), alignment: .5);
    if (tv) FocusManager.instance.primaryFocus?.unfocus();
    await settle();
    final roles = LineupTheme.of(tester.element(control));
    await _measure('$place at rest', control, null);
    if (!tv) return;
    _node(row ?? control).requestFocus();
    await settle();
    await _measure('$place focused', control, fill ? roles.onFocus : null);
  }

  /// The outline against the surface beside it, and an off thumb against its
  /// track. On a light focus fill both are [ink].
  Future<void> _measure(String place, Finder control, Color? ink) async {
    checked++;
    const ratio = 4.0;
    final page = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_boundary),
    );
    late ByteData pixels;
    late int width;
    await tester.runAsync(() async {
      final image = await page.toImage(pixelRatio: ratio);
      width = image.width;
      pixels = (await image.toByteData())!;
      image.dispose();
    });
    final box = tester.renderObject<RenderBox>(control);
    final center = box.size.center(Offset.zero);
    Color at(Offset fromCenter) {
      final point =
          box.localToGlobal(center + fromCenter, ancestor: page) * ratio;
      final i = (point.dy.floor() * width + point.dx.floor()) * 4;
      return Color.fromARGB(
        255,
        pixels.getUint8(i),
        pixels.getUint8(i + 1),
        pixels.getUint8(i + 2),
      );
    }

    final isSwitch = tester.widget(control) is Switch;
    // A checkbox is 18 wide, a switch track 52 by 32, its thumb 16 units in.
    final (outside, line) = isSwitch
        ? (const Offset(14, -19), const Offset(14, -15))
        : (const Offset(-12, 0), const Offset(-8, 0));
    void require(String part, Color front, Color back) {
      final contrast = _contrast(front, back);
      if (contrast < 3) {
        faults.add('$place, $part ${contrast.toStringAsFixed(2)} : 1');
      }
      if (ink != null && _contrast(front, ink) > 1.05) {
        faults.add('$place, $part is $front instead of the focused ink');
      }
    }

    require('outline', at(line), at(outside));
    if (isSwitch) {
      require('thumb', at(const Offset(-10, 0)), at(const Offset(14, 0)));
    }
  }
}

double _contrast(Color a, Color b) {
  final first = a.computeLuminance(), second = b.computeLuminance();
  return (math.max(first, second) + .05) / (math.min(first, second) + .05);
}

class _Controller extends FixtureController {
  _Controller({super.scenario});
  Set<String>? _scanned;

  @override
  Set<String> get libraryScanReadyIds => _scanned ?? super.libraryScanReadyIds;

  @override
  Future<bool> commitLibraryScan(Set<String> readyIds) async {
    fixtureActor.publishInventory(selectedLibraryIds: readyIds);
    return true;
  }

  @override
  Future<bool> scanLibraries(
    Set<String> ids, {
    bool retryFailedOnly = false,
  }) async {
    fixtureActor.reportScan(status: LibraryScanStatus.complete);
    _scanned = ids;
    return true;
  }
}

final _anchor = DateTime.utc(2026, 1, 15);
const _libraries = [
  PlexLibrary(id: 'movies', title: 'Movies', type: PlexLibraryType.movie),
  PlexLibrary(id: 'tv', title: 'TV Shows', type: PlexLibraryType.show),
];
final _media = [
  for (var i = 0; i < 24; i++)
    PlexMediaItem(
      id: 'item-$i',
      title: 'Program $i',
      type: i.isEven ? 'movie' : 'episode',
      libraryId: i.isEven ? 'movies' : 'tv',
      grandparentTitle: i.isEven ? null : 'Show',
      grandparentRatingKey: i.isEven ? null : 'show',
      seasonNumber: i.isEven ? null : 1,
      episodeNumber: i.isEven ? null : i,
      duration: const Duration(minutes: 30),
      genres: const ['Drama', 'Comedy'],
      parts: [PlexMediaPart(path: '/p/$i')],
    ),
];

LineupSettings _settings(LineupThemeName theme) =>
    LineupSettings(theme: theme, reduceMotion: true);

_Controller _ready(LineupThemeName theme) => _Controller(
  scenario: LineupScenario(
    stage: SetupStage.ready,
    settings: _settings(theme),
    availableMedia: _media,
    libraries: _libraries,
    selectedLibraryIds: const {'movies', 'tv'},
    libraryScanStatus: LibraryScanStatus.complete,
    currentChannelId: 'one',
    channels: [
      Channel(
        id: 'one',
        number: 1,
        name: 'One',
        source: const LibrarySource(
          libraryId: 'tv',
          libraryType: PlexLibraryType.show,
          includeWatched: false,
        ),
        playbackMode: PlaybackMode.block,
        blockSize: 3,
        anchor: _anchor,
        shuffleSeed: 1,
      ),
      Channel(
        id: 'two',
        number: 2,
        name: 'Two',
        source: const ManualSource([
          ChannelItem(
            id: 'item-0',
            title: 'Program 0',
            duration: Duration(minutes: 30),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: _anchor,
        shuffleSeed: 2,
      ),
    ],
  ),
);

_Controller _setup(LineupThemeName theme) => _Controller(
  scenario: LineupScenario(
    stage: SetupStage.channelSetup,
    settings: _settings(theme),
    availableMedia: _media,
    libraries: _libraries,
    selectedLibraryIds: const {'movies', 'tv'},
    libraryScanStatus: LibraryScanStatus.idle,
    channels: [
      Channel(
        id: 'old',
        number: 42,
        name: 'Old channel',
        source: const LibrarySource(
          libraryId: 'movies',
          libraryType: PlexLibraryType.movie,
          filters: {
            LibraryFilter.genre: ['Lost'],
          },
        ),
        playbackMode: PlaybackMode.shuffle,
        anchor: _anchor,
        shuffleSeed: 3,
        builderKey: 'synthetic:old',
      ),
    ],
  ),
);
