import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/guide/artwork_band_color.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';

const _width = ArtworkBandColor.sampleWidth;
const _height = ArtworkBandColor.sampleHeight;

/// Straight RGBA pixels at the sampling size, painted by [paint].
Uint8List _pixels(Color Function(int x, int y) paint) {
  final rgba = Uint8List(_width * _height * 4);
  for (var y = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++) {
      final color = paint(x, y);
      final offset = (y * _width + x) * 4;
      rgba[offset] = (color.r * 255).round();
      rgba[offset + 1] = (color.g * 255).round();
      rgba[offset + 2] = (color.b * 255).round();
      rgba[offset + 3] = (color.a * 255).round();
    }
  }
  return rgba;
}

Color? _sample(Color Function(int x, int y) paint) =>
    ArtworkBandColor.fromRgba(_pixels(paint), width: _width, height: _height);

double _chroma(Color color) {
  final lab = ArtworkBandColor.oklab(color);
  return math.sqrt(lab.a * lab.a + lab.b * lab.b);
}

double _hueDegrees(Color color) {
  final lab = ArtworkBandColor.oklab(color);
  return (math.atan2(lab.b, lab.a) * 180 / math.pi) % 360;
}

double _hueDistance(Color a, Color b) {
  final difference = (_hueDegrees(a) - _hueDegrees(b)).abs() % 360;
  return math.min(difference, 360 - difference);
}

double _contrast(Color foreground, Color background) {
  final front = foreground.computeLuminance();
  final back = background.computeLuminance();
  return (math.max(front, back) + 0.05) / (math.min(front, back) + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ArtworkBandColor.fromRgba', () {
    test('neutral and black-and-white art stay neutral', () {
      final gray = _sample((_, _) => const Color(0xFF7A7A7A))!;
      final blackAndWhite = _sample(
        (x, y) => (x ~/ 4 + y ~/ 4).isEven
            ? const Color(0xFF000000)
            : const Color(0xFFFFFFFF),
      )!;
      final grayscalePhoto = _sample((x, y) {
        final level = 40 + (x * 5 + y * 3) % 180;
        return Color.fromARGB(255, level, level, level);
      })!;

      for (final color in [gray, blackAndWhite, grayscalePhoto]) {
        expect(_chroma(color), lessThan(0.005));
      }
    });

    test('badge strips do not change the result', () {
      Color body(int x, int y) =>
          x < 16 ? const Color(0xFF5E6670) : const Color(0xFF8C8478);
      Color withBadges(int x, int y) {
        if (y < 7) return const Color(0xFFE5001C);
        if (y >= _height - 5) return const Color(0xFFFFD400);
        return body(x, y);
      }

      expect(_sample(withBadges), _sample(body));
    });

    test('strongly colored art keeps its hue family', () {
      for (final source in const [Color(0xFFC62828), Color(0xFF00897B)]) {
        final color = _sample((x, y) {
          // A little texture and a neutral border, as on a real poster.
          if (x < 3 || x >= _width - 3) return const Color(0xFF202020);
          return Color.lerp(source, Colors.black, (x + y) % 5 * 0.04)!;
        })!;
        expect(_hueDistance(color, source), lessThan(10), reason: '$source');
        expect(_chroma(color), greaterThan(0.06), reason: '$source');
        expect(_chroma(color), lessThanOrEqualTo(0.1201), reason: '$source');
      }
    });

    test('a mixed poster picks one of its colors instead of averaging', () {
      const sky = Color(0xFF4F8FD0);
      const sand = Color(0xFFD9BE8C);
      final color = _sample((_, y) => y < _height / 2 ? sky : sand)!;

      final nearest = math.min(
        _hueDistance(color, sky),
        _hueDistance(color, sand),
      );
      expect(nearest, lessThan(10));
      expect(_chroma(color), greaterThan(0.06));
    });

    test('a lighter poster gives a lighter band color of the same hue', () {
      final dark = _sample((_, _) => const Color(0xFF1F3F66))!;
      final light = _sample((_, _) => const Color(0xFF7FA6D6))!;
      final darkL = ArtworkBandColor.oklab(dark).l;
      final lightL = ArtworkBandColor.oklab(light).l;

      expect(lightL, greaterThan(darkL + 0.05));
      expect(darkL, greaterThanOrEqualTo(ArtworkBandColor.minimumLightness));
      expect(lightL, lessThanOrEqualTo(ArtworkBandColor.maximumLightness));
      expect(_hueDistance(dark, light), lessThan(10));
    });

    test('results are deterministic', () {
      final random = math.Random(42);
      final noise = _pixels(
        (_, _) => Color.fromARGB(
          255,
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        ),
      );
      final first = ArtworkBandColor.fromRgba(
        noise,
        width: _width,
        height: _height,
      );
      for (var run = 0; run < 3; run++) {
        expect(
          ArtworkBandColor.fromRgba(noise, width: _width, height: _height),
          first,
        );
      }
    });

    test('degenerate art has a defined result', () {
      final black = _sample((_, _) => const Color(0xFF000000))!;
      final white = _sample((_, _) => const Color(0xFFFFFFFF))!;

      expect(_chroma(black), lessThan(0.001));
      expect(_chroma(white), lessThan(0.001));
      expect(
        ArtworkBandColor.oklab(black).l,
        closeTo(ArtworkBandColor.minimumLightness, 0.002),
      );
      expect(
        ArtworkBandColor.oklab(white).l,
        closeTo(ArtworkBandColor.maximumLightness, 0.002),
      );
      expect(_sample((_, _) => const Color(0x40FF0000)), isNull);
      expect(
        ArtworkBandColor.fromRgba(Uint8List(0), width: _width, height: _height),
        isNull,
      );
    });

    test('out-of-gamut colors keep lightness and hue', () {
      final hue = 140 * math.pi / 180;
      final color = ArtworkBandColor.fromLch(0.50, 0.40, hue);
      final lab = ArtworkBandColor.oklab(color);

      expect(lab.l, closeTo(0.50, 0.005));
      expect(_chroma(color), lessThan(0.40));
      expect(
        (math.atan2(lab.b, lab.a) - hue).abs(),
        lessThan(2 * math.pi / 180),
      );
    });
  });

  group('ArtworkBandColor.sample', () {
    Future<Uint8List> encodePoster(Color Function(int y) row) async {
      const width = 200;
      const height = 300;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var y = 0; y < height; y++) {
        canvas.drawRect(
          Rect.fromLTWH(0, y.toDouble(), width.toDouble(), 1),
          Paint()..color = row(y),
        );
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return data!.buffer.asUint8List();
    }

    test('decodes a poster and ignores its badge strips', () async {
      const teal = Color(0xFF00897B);
      final plain = await encodePoster((_) => teal);
      final badged = await encodePoster(
        (y) => y < 30 ? const Color(0xFFE5001C) : teal,
      );

      final color = await ArtworkBandColor.sample(plain);
      expect(color, isNotNull);
      expect(_hueDistance(color!, teal), lessThan(10));
      expect(await ArtworkBandColor.sample(badged), color);
    });

    test('partly transparent pixels are not darkened', () async {
      const teal = Color(0xFF00897B);
      final opaque = await ArtworkBandColor.sample(
        await encodePoster((_) => teal),
      );
      final translucent = await ArtworkBandColor.sample(
        await encodePoster((_) => teal.withAlpha(160)),
      );

      expect(translucent, isNotNull);
      expect(
        ArtworkBandColor.oklab(translucent!).l,
        closeTo(ArtworkBandColor.oklab(opaque!).l, 0.003),
      );
      expect(_hueDistance(translucent, opaque), lessThan(2));
    });

    test('transparent and corrupt artwork give no color', () async {
      final transparent = await encodePoster((_) => const Color(0x00000000));

      expect(await ArtworkBandColor.sample(transparent), isNull);
      expect(
        await ArtworkBandColor.sample(Uint8List.fromList([1, 2, 3, 4, 5])),
        isNull,
      );
      expect(await ArtworkBandColor.sample(Uint8List(0)), isNull);
    });
  });

  group('ArtworkBandColorCache', () {
    test('evicts the least recently used entry', () {
      final cache = ArtworkBandColorCache(capacity: 2);
      cache.store('a', const Color(0xFF111111));
      cache.store('b', null);
      expect(cache.lookup('a')?.color, const Color(0xFF111111));
      cache.store('c', const Color(0xFF333333));

      expect(cache.length, 2);
      expect(cache.lookup('b'), isNull);
      expect(cache.lookup('a'), isNotNull);
      expect(cache.lookup('c')?.color, const Color(0xFF333333));
    });

    test('records artwork that has no color', () {
      final cache = ArtworkBandColorCache()..store('undecodable', null);

      expect(cache.lookup('undecodable'), isNotNull);
      expect(cache.lookup('undecodable')!.color, isNull);
      expect(cache.lookup('unsampled'), isNull);
    });
  });

  // The band paints the color at 65% over primarySurface behind the
  // information text, or primarySurface alone without an artwork color. The
  // brightest tinted center uses the highest output lightness at every hue and
  // chroma the sampler can produce.
  test('band text keeps its contrast over tinted and untinted bands', () {
    for (final name in LineupThemeName.values) {
      final roles = LineupTheme.forName(name).extension<LineupThemeRoles>()!;
      final badgeText = LineupTheme.forName(name).textTheme.labelMedium!.color!;
      final bands = [
        roles.primarySurface,
        for (var degrees = 0; degrees < 360; degrees++)
          for (var step = 0; step <= 12; step++)
            Color.alphaBlend(
              ArtworkBandColor.fromLch(
                ArtworkBandColor.maximumLightness,
                ArtworkBandColor.maximumChroma * step / 12,
                degrees * math.pi / 180,
              ).withValues(alpha: 0.65),
              roles.primarySurface,
            ),
      ];
      double over(Color text, Color background) =>
          _contrast(Color.alphaBlend(text, background), background);
      var title = double.infinity;
      var body = double.infinity;
      var badge = double.infinity;
      for (final band in bands) {
        title = math.min(title, over(roles.primaryText, band));
        // Channel line, synopsis, episode title, metadata, and airtime.
        body = math.min(body, over(roles.secondaryText, band));
        final pill = Color.alphaBlend(
          roles.elevatedSurface.withValues(alpha: .82),
          band,
        );
        badge = math.min(badge, over(badgeText, pill));
      }
      expect(title, greaterThanOrEqualTo(3), reason: '$name title');
      expect(body, greaterThanOrEqualTo(4.5), reason: '$name body');
      expect(badge, greaterThanOrEqualTo(4.5), reason: '$name badge');
    }
  });
}
