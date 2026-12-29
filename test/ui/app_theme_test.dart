import '../support/device_profile_test_support.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';

void main() {
  test('TV typography roles preserve desktop sizes in every palette', () {
    for (final name in LineupThemeName.values) {
      for (final tv in [false, true]) {
        final theme = LineupTheme.forName(
          name,
          formFactor: profileFor(tv).formFactor,
        );
        final roles = theme.extension<LineupThemeRoles>()!;
        expect(theme.textTheme.labelSmall!.fontSize, 14);
        expect(theme.textTheme.titleSmall!.fontSize, 16);
        expect(theme.inputDecorationTheme.errorStyle!.fontSize, 14);
        final button = LineupTheme.buttonStyle(
          roles,
          LineupButtonTier.text,
          compact: true,
        );
        for (final states in [
          <WidgetState>{},
          {WidgetState.focused},
        ]) {
          expect(button.textStyle!.resolve(states)!.fontSize, 16);
        }
      }
    }
  });
  test(
    'every palette keeps the approved dimming behind dialogs and sheets',
    () {
      for (final name in LineupThemeName.values) {
        final theme = LineupTheme.forName(name);
        expect(theme.dialogTheme.barrierColor, Colors.black54);
        expect(theme.bottomSheetTheme.modalBarrierColor, Colors.black54);
      }
    },
  );
  test('theme inventory starts with the approved Lineup identity', () {
    expect(LineupThemeName.values.map((theme) => theme.label), [
      'Ember & Steel',
      'Slate & Pine',
      'Mint Noir',
      'Satellite Blue',
    ]);
  });

  test('Ember & Steel exposes the approved semantic palette', () {
    final roles = LineupTheme.forName(LineupThemeName.emberSteel)
        .extension<LineupThemeRoles>()!;

    expect(roles.deepBackground, const Color(0xFF090806));
    expect(roles.primarySurface, const Color(0xFF12100D));
    expect(roles.elevatedSurface, const Color(0xFF1A1712));
    expect(roles.overlaySurface, const Color(0xF20A0907));
    expect(roles.selectedSurface, const Color(0xFF2B2419));
    expect(roles.tunedSurface, const Color(0xFF3B3020));
    expect(roles.progressFill, const Color(0xFFCC9F5B));
    expect(roles.focusBorder, const Color(0xFFF0D39A));
    expect(roles.liveAccent, const Color(0xFFFF7768));
    expect(roles.primaryText, const Color(0xFFF3E8D2));
    expect(roles.secondaryText, const Color(0xFFC7B99F));
    expect(roles.mutedText, const Color(0xFF978B76));
    expect(roles.subtleBorder, const Color(0xFF2B261E));
    expect(roles.defaultBorder, const Color(0xFF494031));
    expect(roles.panelRadius, 8);
  });

  test('every theme supplies usable semantic text and focus contrast', () {
    for (final name in LineupThemeName.values) {
      final theme = LineupTheme.forName(name);
      final roles = theme.extension<LineupThemeRoles>()!;
      final base = _paint(roles.deepBackground, Colors.black);
      for (final surface in [
        roles.deepBackground,
        roles.primarySurface,
        roles.elevatedSurface,
        roles.overlaySurface,
      ]) {
        final paintedSurface = _paint(surface, base);
        for (final text in [
          roles.primaryText,
          roles.secondaryText,
          roles.mutedText,
        ]) {
          expect(
            _contrast(_paint(text, paintedSurface), paintedSurface),
            greaterThanOrEqualTo(4.5),
            reason: '${name.label} semantic text on surface',
          );
        }
      }
      final primarySurface = _paint(roles.primarySurface, base);
      final progressSurface = _paint(roles.progressFill, primarySurface);
      expect(
        _contrast(_paint(roles.onFocus, progressSurface), progressSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${name.label} focused control',
      );
      final focusedSurface = _paint(roles.focusedSurface, primarySurface);
      expect(
        _contrast(_paint(roles.focusedText, focusedSurface), focusedSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${name.label} focused surface text',
      );
      expect(
        _contrast(_paint(roles.focusBorder, primarySurface), primarySurface),
        greaterThanOrEqualTo(3),
        reason: '${name.label} focus outline',
      );
      expect(roles.focusBorder, isNot(roles.deepBackground));
      expect(roles.focusedSurface, isNot(roles.selectedSurface));
      expect(roles.progressTrack, isNot(roles.progressFill));
    }
  });

  test('large focus mode enlarges the shared semantic outline', () {
    final normal = LineupTheme.forName(LineupThemeName.emberSteel)
        .extension<LineupThemeRoles>()!;
    final large = LineupTheme.forName(
      LineupThemeName.emberSteel,
      largeFocusIndicators: true,
    ).extension<LineupThemeRoles>()!;
    expect(large.focusBorderWidth, greaterThan(normal.focusBorderWidth));
  });

  test('Android TV uses fill focus while desktop keeps rings', () {
    final desktop = LineupTheme.forName(LineupThemeName.emberSteel)
        .extension<LineupThemeRoles>()!;
    final tv = LineupTheme.forName(
      LineupThemeName.emberSteel,
      formFactor: profileFor(true).formFactor,
    ).extension<LineupThemeRoles>()!;
    final directv = LineupTheme.forName(
      LineupThemeName.directv,
      formFactor: profileFor(true).formFactor,
    ).extension<LineupThemeRoles>()!;

    expect(desktop.focusTreatment, LineupFocusTreatment.ring);
    expect(tv.focusTreatment, LineupFocusTreatment.fill);
    expect(tv.focusedSurface, const Color(0xFFE9DCC3));
    expect(tv.focusedInsetSurface, const Color(0xFFD7C7A8));
    expect(tv.onFocus, const Color(0xFF090806));
    expect(tv.focusSecondaryText, const Color(0xFF3B3226));
    expect(tv.focusMutedText, const Color(0xFF5B5141));
    expect(directv.focusTreatment, LineupFocusTreatment.fill);
    expect(directv.focusedSurface, const Color(0xFFFFCC00));
    expect(directv.focusedInsetSurface, const Color(0xFFD7C7A8));
    expect(directv.onFocus, const Color(0xFF090806));
    expect(directv.focusBorder, const Color(0xFFFFCC00));
  });

  test('every Android TV palette follows the approved per-theme roles', () {
    const expected = {
      LineupThemeName.emberSteel: [
        0xFFE9DCC3,
        0xFFD7C7A8,
        0xFF3B3226,
        0xFF5B5141,
        0xFFF0D39A,
      ],
      LineupThemeName.slatePine: [
        0xFFD3DECF,
        0xFFC1CFBC,
        0xFF2F3B30,
        0xFF4A574B,
        0xFFA8C49E,
      ],
      LineupThemeName.swiss: [
        0xFFC6EEDB,
        0xFFB0E0C8,
        0xFF22372D,
        0xFF41554B,
        0xFF6EE7B7,
      ],
      LineupThemeName.directv: [
        0xFFFFCC00,
        0xFFD7C7A8,
        0xFF3B3226,
        0xFF5B5141,
        0xFFFFCC00,
      ],
    };
    for (final name in LineupThemeName.values) {
      final roles = LineupTheme.forName(
        name,
        formFactor: profileFor(true).formFactor,
      ).extension<LineupThemeRoles>()!;
      expect(roles.focusTreatment, LineupFocusTreatment.fill);
      expect([
        roles.focusedSurface,
        roles.focusedInsetSurface,
        roles.focusSecondaryText,
        roles.focusMutedText,
        roles.focusBorder,
      ], expected[name]!.map(Color.new).toList());
      expect(roles.onFocus, const Color(0xFF090806));
    }
  });

  test('every desktop palette rings focus in its own color', () {
    const expected = {
      LineupThemeName.emberSteel: Color(0xFFF0D39A),
      LineupThemeName.slatePine: Color(0xFFA8C49E),
      LineupThemeName.swiss: Color(0xFF6EE7B7),
      LineupThemeName.directv: Color(0xFFFFCC00),
    };
    for (final name in LineupThemeName.values) {
      final roles = LineupTheme.forName(name).extension<LineupThemeRoles>()!;
      expect(roles.focusTreatment, LineupFocusTreatment.ring);
      expect(roles.focusBorder, expected[name]);
    }
  });

  test('TV field focus fills without a border except in large-focus mode', () {
    final normal = LineupTheme.forName(
      LineupThemeName.emberSteel,
      formFactor: profileFor(true).formFactor,
    ).extension<LineupThemeRoles>()!;
    final large = LineupTheme.forName(
      LineupThemeName.emberSteel,
      formFactor: profileFor(true).formFactor,
      largeFocusIndicators: true,
    ).extension<LineupThemeRoles>()!;

    final normalDecoration = LineupTheme.fieldDecoration(normal);
    final largeDecoration = LineupTheme.fieldDecoration(large);

    expect(
      normalDecoration.focusedBorder!.borderSide.color,
      Colors.transparent,
    );
    expect(normalDecoration.focusedBorder!.borderSide.width, 0);
    expect(
      normalDecoration.focusedErrorBorder!.borderSide.color,
      normal.liveAccent,
    );
    expect(largeDecoration.focusedBorder!.borderSide.color, large.focusBorder);
    expect(largeDecoration.focusedBorder!.borderSide.width, 3);
  });

  test('navigation selection preserves the application label typography', () {
    for (final name in LineupThemeName.values) {
      final theme = LineupTheme.forName(name);
      final selected = theme.navigationRailTheme.selectedLabelTextStyle!;

      expect(selected.fontFamily, theme.textTheme.labelMedium!.fontFamily);
      expect(selected.color, theme.extension<LineupThemeRoles>()!.progressFill);
      expect(selected.fontWeight, FontWeight.w600);
    }
  });

  test('equivalent semantic role extensions use value equality', () {
    final first = LineupTheme.forName(LineupThemeName.emberSteel)
        .extension<LineupThemeRoles>()!;
    final second = LineupTheme.forName(LineupThemeName.emberSteel)
        .extension<LineupThemeRoles>()!;
    final changed = second.copyWith(panelRadius: second.panelRadius + 1);

    expect(first, equals(second));
    expect(first.hashCode, second.hashCode);
    expect(first, isNot(equals(changed)));
  });
}

Color _paint(Color foreground, Color background) =>
    Color.alphaBlend(foreground, background);

double _contrast(Color first, Color second) {
  double luminance(Color color) => color.computeLuminance();
  final lighter = [
    luminance(first),
    luminance(second),
  ].reduce((value, next) => value > next ? value : next);
  final darker = [
    luminance(first),
    luminance(second),
  ].reduce((value, next) => value < next ? value : next);
  return (lighter + 0.05) / (darker + 0.05);
}
