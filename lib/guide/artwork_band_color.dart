import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// The Guide information band's artwork color: the dominant color cluster of
/// a program poster, kept theme-independent so it can be cached.
///
/// The poster is decoded at [sampleWidth] x [sampleHeight], overlay badge
/// strips at the top and bottom are ignored, and the remaining pixels are
/// clustered in OKLab. Neutral art stays neutral: chroma is scaled and capped
/// but never raised to a minimum.
abstract final class ArtworkBandColor {
  static const sampleWidth = 32;
  static const sampleHeight = 48;

  /// Fractions of rows ignored at the top and bottom (overlay badge strips).
  static const ignoredTop = 0.14;
  static const ignoredBottom = 0.10;

  static const clusterCount = 5;
  static const iterations = 12;

  /// Chroma of the output relative to the picked cluster, and its ceiling.
  static const chromaGain = 1.5;
  static const maximumChroma = 0.12;

  /// Output OKLab lightness range, mapped from cluster lightness 0.25–0.75.
  static const minimumLightness = 0.34;
  static const maximumLightness = 0.50;

  /// Decodes [bytes] and samples the band color. Returns null when the bytes
  /// cannot be decoded or contain no opaque pixels.
  static Future<Color?> sample(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: sampleWidth,
        targetHeight: sampleHeight,
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) return null;
      return fromRgba(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        width: image.width,
        height: image.height,
      );
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// Samples straight (unpremultiplied) RGBA pixels, row-major.
  static Color? fromRgba(
    Uint8List rgba, {
    required int width,
    required int height,
  }) {
    final firstRow = (height * ignoredTop).ceil();
    final endRow = height - (height * ignoredBottom).ceil();
    final opaque = <_Lab>[];
    for (var y = firstRow; y < endRow; y++) {
      for (var x = 0; x < width; x++) {
        final offset = (y * width + x) * 4;
        if (offset + 3 >= rgba.length) break;
        if (rgba[offset + 3] < 128) continue;
        opaque.add(
          _Lab.fromSrgb(rgba[offset], rgba[offset + 1], rgba[offset + 2]),
        );
      }
    }
    if (opaque.isEmpty) return null;
    final midtones = [
      for (final point in opaque)
        if (point.l > 0.12 && point.l < 0.97) point,
    ];
    final points = midtones.length >= 8 ? midtones : opaque;
    final cluster = _dominantCluster(points);
    final chroma = math.min(cluster.chroma * chromaGain, maximumChroma);
    final lightness =
        minimumLightness +
        (maximumLightness - minimumLightness) *
            ((cluster.l - 0.25) / 0.5).clamp(0.0, 1.0);
    return fromLch(lightness, chroma, math.atan2(cluster.b, cluster.a));
  }

  /// The sRGB color at OKLab [lightness], [chroma] and [hue] (radians),
  /// reducing chroma at constant lightness and hue until it is in gamut.
  static Color fromLch(double lightness, double chroma, double hue) {
    var c = chroma;
    while (true) {
      final rgb = _Lab(
        lightness,
        c * math.cos(hue),
        c * math.sin(hue),
      ).toLinearSrgb();
      const epsilon = 1e-6;
      final inGamut = rgb.every((v) => v >= -epsilon && v <= 1 + epsilon);
      if (inGamut || c < 1e-4) {
        return Color.from(
          alpha: 1,
          red: _encode(rgb[0]),
          green: _encode(rgb[1]),
          blue: _encode(rgb[2]),
        );
      }
      c *= 0.92;
    }
  }

  /// OKLab lightness, a and b of an opaque [color].
  static ({double l, double a, double b}) oklab(Color color) {
    final lab = _Lab.fromLinear(
      _decode(color.r),
      _decode(color.g),
      _decode(color.b),
    );
    return (l: lab.l, a: lab.a, b: lab.b);
  }

  static _Lab _dominantCluster(List<_Lab> points) {
    final sorted = [...points]..sort(_Lab.compare);
    final n = sorted.length;
    final centers = [
      for (var i = 0; i < clusterCount; i++)
        sorted[(i * (n - 1) / (clusterCount - 1)).round()],
    ];
    final counts = List.filled(clusterCount, 0);
    for (var iteration = 0; iteration < iterations; iteration++) {
      final sums = List.generate(clusterCount, (_) => [0.0, 0.0, 0.0]);
      counts.fillRange(0, clusterCount, 0);
      for (final point in sorted) {
        var nearest = 0;
        var nearestDistance = double.infinity;
        for (var k = 0; k < clusterCount; k++) {
          final distance = point.distanceSquared(centers[k]);
          if (distance < nearestDistance) {
            nearest = k;
            nearestDistance = distance;
          }
        }
        counts[nearest]++;
        sums[nearest][0] += point.l;
        sums[nearest][1] += point.a;
        sums[nearest][2] += point.b;
      }
      for (var k = 0; k < clusterCount; k++) {
        final count = counts[k];
        if (count == 0) continue;
        centers[k] = _Lab(
          sums[k][0] / count,
          sums[k][1] / count,
          sums[k][2] / count,
        );
      }
    }
    var best = 0;
    var bestScore = -1.0;
    for (var k = 0; k < clusterCount; k++) {
      final score =
          math.pow(counts[k], 0.7).toDouble() * (centers[k].chroma + 0.02);
      if (score > bestScore) {
        best = k;
        bestScore = score;
      }
    }
    return centers[best];
  }

  static double _decode(double channel) => channel <= 0.04045
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

  static double _encode(double linear) {
    final value = linear.clamp(0.0, 1.0);
    return value <= 0.0031308
        ? value * 12.92
        : 1.055 * math.pow(value, 1 / 2.4) - 0.055;
  }
}

/// A bounded least-recently-used cache of sampled band colors. A stored null
/// records artwork that produced no color, so it is not sampled again. That
/// includes a transient decode failure (no pixel data or an engine error): the
/// key keeps showing the theme color until it is evicted or the content
/// generation changes.
class ArtworkBandColorCache {
  ArtworkBandColorCache({this.capacity = 256});

  final int capacity;
  final _entries = <String, Color?>{};

  /// The cached result for [key], or null when [key] has not been sampled.
  ({Color? color})? lookup(String key) {
    if (!_entries.containsKey(key)) return null;
    final color = _entries.remove(key);
    _entries[key] = color;
    return (color: color);
  }

  void store(String key, Color? color) {
    _entries.remove(key);
    _entries[key] = color;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  int get length => _entries.length;
}

class _Lab {
  const _Lab(this.l, this.a, this.b);

  factory _Lab.fromSrgb(int red, int green, int blue) => _Lab.fromLinear(
    ArtworkBandColor._decode(red / 255),
    ArtworkBandColor._decode(green / 255),
    ArtworkBandColor._decode(blue / 255),
  );

  factory _Lab.fromLinear(double r, double g, double b) {
    final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return _Lab(
      0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    );
  }

  final double l;
  final double a;
  final double b;

  double get chroma => math.sqrt(a * a + b * b);

  double distanceSquared(_Lab other) {
    final dl = l - other.l;
    final da = a - other.a;
    final db = b - other.b;
    return dl * dl + da * da + db * db;
  }

  List<double> toLinearSrgb() {
    final lp = l + 0.3963377774 * a + 0.2158037573 * b;
    final mp = l - 0.1055613458 * a - 0.0638541728 * b;
    final sp = l - 0.0894841775 * a - 1.2914855480 * b;
    final lc = lp * lp * lp;
    final mc = mp * mp * mp;
    final sc = sp * sp * sp;
    return [
      4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc,
      -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc,
      -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc,
    ];
  }

  /// Orders by lightness, then a and b, so seeding is independent of pixel
  /// order among equally light pixels.
  static int compare(_Lab x, _Lab y) {
    final byL = x.l.compareTo(y.l);
    if (byL != 0) return byL;
    final byA = x.a.compareTo(y.a);
    return byA != 0 ? byA : x.b.compareTo(y.b);
  }

  static double _cbrt(double value) => value < 0
      ? -math.pow(-value, 1 / 3).toDouble()
      : math.pow(value, 1 / 3).toDouble();
}
