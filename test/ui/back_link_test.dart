import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/diagnostics_view.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/app/settings_view.dart';
import 'package:lineup_desktop/licenses/licenses_repository.dart';
import 'package:lineup_desktop/licenses/licenses_view.dart';
import 'package:lineup_desktop/diagnostics/diagnostics.dart';
import 'package:lineup_desktop/playback/native_player.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:material_ui/material_ui.dart';

import '../support/ui_fixture.dart';

const _handheld = DeviceProfile(
  host: TargetPlatform.android,
  formFactor: FormFactor.handheld,
);

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget page, {
    DeviceProfile profile = desktopProfile,
  }) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          LineupThemeName.emberSteel,
          formFactor: profile.formFactor,
        ),
        builder: (_, child) => DeviceProfileScope(
          profile: profile,
          child: LineupCanvas(child: child!),
        ),
        home: Scaffold(body: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  FixtureController controller(WidgetTester tester) {
    final controller = FixtureController();
    addTearDown(controller.dispose);
    return controller;
  }

  Widget settings(WidgetTester tester) =>
      SettingsView(controller: controller(tester), onBack: () {});

  testWidgets('desktop Settings lines its back link up with the page edge', (
    tester,
  ) async {
    await show(tester, settings(tester));
    final text = tester.getRect(find.text('‹ Back to Guide'));
    expect(text.left, closeTo(tester.getRect(find.text('Settings')).left, .1));
    expect(
      tester.getRect(find.widgetWithText(TextButton, '‹ Back to Guide')).left,
      lessThan(text.left - 5),
    );
  });

  testWidgets('desktop Diagnostics shows the whole back link shape', (
    tester,
  ) async {
    final lineup = controller(tester);
    var left = 0;
    await show(
      tester,
      DiagnosticsView(
        controller: lineup,
        playback: const PlaybackDiagnosticSnapshot(state: PlayerState.idle),
        onBack: () => left++,
        onRecordingSettings: () {},
      ),
    );
    final link = find.text('‹ Settings · Support');
    expect(
      tester.getRect(link).left,
      closeTo(tester.getRect(find.text('Diagnostics')).left, .1),
    );
    _expectUnclippedSides(tester, link);
    await tester.tapAt(tester.getTopLeft(link) + const Offset(2, 4));
    expect(left, 1);
  });

  testWidgets('desktop Licenses shows the whole back link shape', (
    tester,
  ) async {
    await show(tester, LicensesView(repository: _NoLicenses(), onBack: () {}));
    final link = find.text('‹ Back to Support');
    expect(
      tester.getRect(link).left,
      closeTo(tester.getRect(find.text('Licenses')).left, .1),
    );
    _expectUnclippedSides(tester, link);
  });

  for (final (name, profile) in [('TV', tvProfile), ('handheld', _handheld)]) {
    testWidgets('$name keeps the back link shape inside the page', (
      tester,
    ) async {
      await show(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: LineupBackLink(onPressed: () {}, child: const Text('Back')),
        ),
        profile: profile,
      );
      expect(tester.getRect(find.byType(TextButton)).left, 0);
      expect(tester.getRect(find.text('Back')).left, greaterThan(5));
    });
  }
}

/// The scroll view would otherwise cut off the shape's left side.
void _expectUnclippedSides(WidgetTester tester, Finder link) {
  final button = tester.getRect(
    find.ancestor(of: link, matching: find.byType(TextButton)),
  );
  final scroll = find
      .ancestor(of: link, matching: find.byType(Scrollable))
      .first;
  final viewport = tester.getRect(scroll);
  expect(button.left, lessThan(viewport.left));
  expect(
    tester
        .widget<Viewport>(
          find.descendant(of: scroll, matching: find.byType(Viewport)).first,
        )
        .clipBehavior,
    Clip.none,
  );
  final clip = find.ancestor(of: scroll, matching: find.byType(ClipRect)).first;
  final size = tester.getSize(clip);
  final bounds = tester.widget<ClipRect>(clip).clipper!.getClip(size);
  expect(bounds.left, lessThanOrEqualTo(-20));
  expect((bounds.top, bounds.bottom), (0, size.height));
}

class _NoLicenses extends LicensesRepository {
  @override
  List<LicenseSource> get sources => const [];
}
