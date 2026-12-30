import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/device_profile.dart';
import 'resolved_text_style.dart';
import 'text_measure.dart';

/// Ties each "·" to the text before it, so that a wrapped line can end with a
/// dot but never begin with one. For display only: spoken text and search keep
/// the ordinary space.
String tieFactDots(String text) => text.replaceAll(' ·', _tiedDot);

const _tiedDot = '\u00a0·';

// A count at the start or the end of a fact: "6 channels", "1h 54m left",
// "Genres 12".
const _count = r'\d[\d,]*[hm]?';
final _leadingCount = RegExp('(?<=^|· )(?:$_count )+[^\\s·]+');
final _trailingCount = RegExp('[^\\s·]+(?: $_count)+(?= ·|\$)');

/// Ties each count to the word it belongs to, so that a line never breaks
/// between them. Where [fits] says the two don't fit one line, the ordinary
/// space stays. For display only, like [tieFactDots].
String tieCounts(String text, {required bool Function(String unit) fits}) {
  String tie(Match match) {
    final unit = match[0]!.replaceAll(' ', '\u00a0');
    return fits(unit) ? unit : match[0]!;
  }

  return text
      .replaceAllMapped(_leadingCount, tie)
      .replaceAllMapped(_trailingCount, tie);
}

/// [tieCounts] and [tieFactDots] for facts joined by "·" in [maxWidth]. A unit
/// that doesn't fit keeps its ordinary space, and a dot that doesn't fit beside
/// its word gives way to the line break, so no word breaks inside. Other text,
/// such as a title, stays as it is.
String tieFacts(
  BuildContext context,
  String text, {
  required double maxWidth,
  TextStyle? style,
}) => _factsPainter(context, text, style: style).tie(maxWidth);

final _wordBeforeDot = RegExp('([\\S\u00a0]+) ·( |\$)');

/// Facts joined by " · " in a [Text] shared with TV and desktop, which draw
/// them unchanged. Handheld-only text uses [HandheldWordText] instead.
class FactsText extends StatelessWidget {
  const FactsText(
    this.text, {
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    super.key,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final handheld = DeviceProfile.of(context).isHandheld;
    Text draw(String shown) => Text(
      shown,
      semanticsLabel: handheld ? text : null,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
    if (!handheld || !text.contains(' ·')) return draw(text);
    final painter = _factsPainter(
      context,
      text,
      style: style,
      maxLines: maxLines,
    );
    return _FactsLayout(
      painter: painter,
      builder: (_, constraints) => draw(painter.tie(constraints.maxWidth)),
    );
  }
}

_FactsPainter _factsPainter(
  BuildContext context,
  String text, {
  TextStyle? style,
  int? maxLines,
}) => _FactsPainter(
  text,
  style: resolvedTextStyle(context, style),
  textDirection: Directionality.of(context),
  textScaler: MediaQuery.textScalerOf(context),
  locale: Localizations.maybeLocaleOf(context),
  maxLines: maxLines ?? DefaultTextStyle.of(context).maxLines,
);

/// Measures facts as a [Text] draws them.
class _FactsPainter {
  const _FactsPainter(
    this.text, {
    required this.style,
    required this.textDirection,
    required this.textScaler,
    required this.locale,
    required this.maxLines,
  });

  final String text;
  final TextStyle style;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final Locale? locale;
  final int? maxLines;

  T _paint<T>(T Function(TextPainter painter) read) {
    final painter = TextPainter(
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
      maxLines: maxLines,
    );
    try {
      return read(painter);
    } finally {
      painter.dispose();
    }
  }

  String tie(double maxWidth) {
    if (!text.contains(' ·')) return text;
    return _paint((painter) {
      bool fits(String unit) {
        if (maxWidth == double.infinity || maxLines == 1) return true;
        painter
          ..text = TextSpan(text: unit, style: style)
          ..layout();
        return painter.width <= maxWidth;
      }

      return tieCounts(text, fits: fits)
          .replaceAllMapped(
            _wordBeforeDot,
            (match) => fits('${match[1]}$_tiedDot')
                ? '${match[1]}$_tiedDot${match[2]}'
                : '${match[1]}\n',
          )
          .replaceAll(' ·', _tiedDot);
    });
  }

  /// The tied text laid out in [constraints].
  T layout<T>(
    BoxConstraints constraints,
    T Function(TextPainter painter) read,
  ) => _paint((painter) {
    painter
      ..text = TextSpan(text: tie(constraints.maxWidth), style: style)
      ..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
    return read(painter);
  });
}

/// A [LayoutBuilder] for facts that also works under [IntrinsicHeight] and in
/// dialogs, where Flutter asks for a size before there is a width.
class _FactsLayout extends ConstrainedLayoutBuilder<BoxConstraints> {
  const _FactsLayout({required this.painter, required super.builder});

  final _FactsPainter painter;

  @override
  _RenderFactsLayout createRenderObject(BuildContext context) =>
      _RenderFactsLayout(painter);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFactsLayout renderObject,
  ) => renderObject.painter = painter;
}

class _RenderFactsLayout extends RenderProxyBox
    with
        RenderObjectWithLayoutCallbackMixin,
        RenderAbstractLayoutBuilderMixin<BoxConstraints, RenderBox> {
  _RenderFactsLayout(this._painter);

  _FactsPainter _painter;
  set painter(_FactsPainter value) {
    _painter = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _painter.layout(
    const BoxConstraints(maxWidth: 0),
    (painter) => painter.minIntrinsicWidth,
  );

  @override
  double computeMaxIntrinsicWidth(double height) => _painter.layout(
    const BoxConstraints(),
    (painter) => painter.maxIntrinsicWidth,
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeMaxIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _painter.layout(
    BoxConstraints(maxWidth: width),
    (painter) => painter.height,
  );

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_painter.layout(constraints, (p) => p.size));

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => _painter.layout(
    constraints,
    (painter) => painter.computeDistanceToActualBaseline(baseline),
  );

  @override
  void performLayout() {
    runLayoutCallback();
    super.performLayout();
  }
}

enum HandheldUnfitWord { ellipsis, lastResortBreak }

/// A word, or a part of one between separators, with the gap before it.
/// [display] is the word joined so that it can't break inside. [dot] is whether
/// a "·" follows it, which never counts toward the size.
typedef _Piece = ({
  String gap,
  String word,
  String display,
  double room,
  bool fits,
  bool dot,
});

/// Keeps every word on one line using the inherited scaler. The whole text takes
/// the size its longest visible word needs, but never less than its unscaled
/// size. A line never begins with the "·" between two facts, and a count stays
/// with its word where the two fit at the full size.
class HandheldWordText extends StatelessWidget {
  const HandheldWordText(
    this.text, {
    this.style,
    this.textAlign = TextAlign.start,
    this.maxLines,
    this.maxWidth,
    this.breakAfter,
    this.unfitWord = HandheldUnfitWord.ellipsis,
    this.semanticsLabel,
    this.trailing,
    super.key,
  });

  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? maxLines;
  final double? maxWidth;
  final Pattern? breakAfter;
  final HandheldUnfitWord unfitWord;
  final String? semanticsLabel;

  /// Inline marker that always travels with the final word.
  final ({double width, Widget child})? trailing;

  // Text joined by a no-break space is fitted as one word.
  static final _words = RegExp(r'[\S\u00a0]+');

  /// Whether every word of [text] fits [maxWidth] at the full scaled size.
  static bool wordsFit(
    BuildContext context,
    String text, {
    required double maxWidth,
    TextStyle? style,
  }) => _words
      .allMatches(text)
      .every(
        (word) =>
            TextMeasure.size(
              text: word.group(0)!,
              style: resolvedTextStyle(context, style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              locale: Localizations.maybeLocaleOf(context),
            ).width <=
            maxWidth,
      );

  @override
  Widget build(BuildContext context) {
    final width = maxWidth;
    return width == null
        ? LayoutBuilder(
            builder: (context, constraints) =>
                _buildText(context, constraints.maxWidth),
          )
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: _buildText(context, width),
          );
  }

  Widget _buildText(BuildContext context, double width) {
    final effectiveStyle = resolvedTextStyle(context, style);
    final floor = effectiveStyle.fontSize ?? 14;
    final requested = MediaQuery.textScalerOf(context).scale(floor);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
    );

    double measure(String value, double size) {
      painter.text = TextSpan(
        text: value,
        style: effectiveStyle.copyWith(fontSize: size),
      );
      painter.layout();
      return painter.width;
    }

    // Use the paragraph's own line breaker to detect words with a natural
    // break at punctuation or between ideographs.
    String keepTogether(String value) {
      measure(value, requested);
      return painter.minIntrinsicWidth + .01 < painter.maxIntrinsicWidth
          ? value.characters.join('\u2060')
          : value;
    }

    // The largest size at which the word stays on one line, or null.
    double? fittingSize(String display, double room) {
      if (measure(display, requested) <= room) return requested;
      if (requested <= floor || measure(display, floor) > room) return null;
      // Search whole steps, never the exact edge. The text engine caches
      // shapes for sizes within 1/4096, and FreeType's advances jump
      // between nearby sizes. A closer candidate can reuse a narrower
      // measurement and then break in the middle when painted.
      const step = 1 / 8;
      var low = 0;
      var high = ((requested - floor) / step).floor();
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        if (measure(display, floor + middle * step) <= room) {
          low = middle;
        } else {
          high = middle - 1;
        }
      }
      return floor + low * step;
    }

    final trimmed = trailing == null ? text : text.trimRight();
    final room = width - (trailing?.width ?? 0);
    final content = maxLines == 1 || !trimmed.contains(' ·')
        ? trimmed
        : tieFactDots(
            tieCounts(
              trimmed,
              fits: (unit) => measure(unit, requested) <= room,
            ),
          );
    final pieces = <_Piece>[];
    final smallest = math.min(requested, floor);
    var size = requested;
    var before = '';

    // Whether the next word starts below the last line. The size never grows
    // again, so the words after it stay hidden as well and don't set the size.
    bool startsHidden(String gap, String display) {
      if (maxLines == null || size <= smallest) return false;
      final start = before.length + gap.length;
      painter
        ..text = TextSpan(
          text: '$before$gap$display',
          style: effectiveStyle.copyWith(fontSize: size),
        )
        ..maxLines = maxLines
        ..layout(maxWidth: width);
      // Ask for the whole word. A part of an emoji has no boxes of its own.
      final hidden = painter
          .getBoxesForSelection(
            TextSelection(
              baseOffset: start,
              extentOffset: start + display.length,
            ),
          )
          .isEmpty;
      painter.maxLines = null;
      return hidden;
    }

    // A dot that doesn't fit beside its word gives way to the line break.
    bool keepsDot(String display, double room) =>
        measure('$display$_tiedDot', size) <= room;

    var hidden = false;
    void addPiece(String gap, String word, double room) {
      final dot = word.endsWith(_tiedDot);
      if (dot) word = word.substring(0, word.length - _tiedDot.length);
      var display = word;
      double? fitted;
      if (!hidden) {
        display = keepTogether(word);
        final lead = before.endsWith('\n') ? '' : gap;
        hidden = startsHidden(lead, display);
      }
      if (!hidden) {
        fitted = fittingSize(display, room);
        size = math.min(size, fitted ?? smallest);
        before = '$before${before.endsWith('\n') ? '' : gap}$display';
        if (dot) before += keepsDot(display, room) ? _tiedDot : '\n';
      }
      pieces.add((
        gap: gap,
        word: word,
        display: display,
        room: room,
        fits: hidden || fitted != null,
        dot: dot,
      ));
    }

    var end = 0;
    for (final match in _words.allMatches(content)) {
      var gap = content.substring(end, match.start);
      final word = match.group(0)!;
      end = match.end;
      if (trailing case final marker? when match.end == content.length) {
        addPiece(gap, word, width - marker.width);
        break;
      }
      var start = 0;
      for (final separator in breakAfter?.allMatches(word) ?? const <Match>[]) {
        if (separator.end <= start || separator.end == word.length) continue;
        addPiece(gap, word.substring(start, separator.end), width);
        gap = '\u200b';
        start = separator.end;
      }
      addPiece(gap, word.substring(start), width);
    }
    final fittedStyle = effectiveStyle.copyWith(fontSize: size);

    // Only a piece that is too wide even at the unscaled size is shortened.
    String visible(_Piece piece) {
      if (piece.fits) return piece.display;
      if (unfitWord == HandheldUnfitWord.lastResortBreak) return piece.word;
      final characters = piece.word.characters.toList();
      String shortened(int count) =>
          keepTogether('${characters.take(count).join()}…');
      var low = 0;
      var high = characters.length;
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        if (measure(shortened(middle), size) <= piece.room) {
          low = middle;
        } else {
          high = middle - 1;
        }
      }
      return measure('…', size) <= piece.room ? shortened(low) : '';
    }

    final spans = <InlineSpan>[];
    void appendMarked(_Piece piece, ({double width, Widget child}) marker) {
      var label = visible(piece);
      // If even the unscaled word wraps, let the text engine pick the
      // final fragment. Keep just that fragment together with the marker.
      if (piece.room > 0 &&
          !piece.fits &&
          unfitWord == HandheldUnfitWord.lastResortBreak) {
        painter.text = TextSpan(text: label, style: fittedStyle);
        painter.layout(maxWidth: piece.room);
        final line = painter.getLineBoundary(
          TextPosition(offset: label.length, affinity: TextAffinity.upstream),
        );
        if (line.start > 0) {
          spans.add(TextSpan(text: label.substring(0, line.start)));
          label = label.substring(line.start);
        }
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: fittedStyle,
                  textScaler: TextScaler.noScaling,
                ),
              ),
              IgnoreBaseline(child: marker.child),
            ],
          ),
        ),
      );
    }

    try {
      var broken = false;
      for (final (index, piece) in pieces.indexed) {
        if (piece.gap.isNotEmpty && !broken) {
          spans.add(TextSpan(text: piece.gap));
        }
        if (trailing case final marker? when index == pieces.length - 1) {
          appendMarked(piece, marker);
        } else {
          spans.add(TextSpan(text: visible(piece)));
          // Only the final size tells whether the dot fits.
          broken =
              piece.dot && !(piece.fits && keepsDot(piece.display, piece.room));
          if (piece.dot) spans.add(TextSpan(text: broken ? '\n' : _tiedDot));
        }
      }
      if (end < content.length) {
        spans.add(TextSpan(text: content.substring(end)));
      }
    } finally {
      painter.dispose();
    }
    return Semantics(
      label: semanticsLabel ?? text,
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(children: spans),
        style: fittedStyle,
        textAlign: textAlign,
        // A placeholder alone would otherwise get different line spacing
        // from the surrounding title, even at the same font size.
        strutStyle: trailing == null
            ? null
            : StrutStyle.fromTextStyle(fittedStyle, forceStrutHeight: true),
        textScaler: TextScaler.noScaling,
        softWrap: true,
        maxLines: maxLines,
        overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      ),
    );
  }
}
