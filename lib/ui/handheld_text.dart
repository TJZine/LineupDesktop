import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'resolved_text_style.dart';
import 'text_measure.dart';

enum HandheldUnfitWord { ellipsis, lastResortBreak }

/// Keeps every word on one line using the inherited scaler. The whole text takes
/// the size its longest word needs, but never less than its unscaled size.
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
    double? fittingSize(String word, double room) {
      final display = keepTogether(word);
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

    final content = trailing == null ? text : text.trimRight();
    // Words and the pieces between separators, with the gaps before them.
    final pieces = <({String gap, String word, double room, bool fits})>[];
    var size = requested;
    void addPiece(String gap, String word, double room) {
      final fitted = fittingSize(word, room);
      size = math.min(size, fitted ?? math.min(requested, floor));
      pieces.add((gap: gap, word: word, room: room, fits: fitted != null));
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
    String visible(({String gap, String word, double room, bool fits}) piece) {
      if (piece.fits) return keepTogether(piece.word);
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
    void appendMarked(
      ({String gap, String word, double room, bool fits}) piece,
      ({double width, Widget child}) marker,
    ) {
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
      for (final (index, piece) in pieces.indexed) {
        if (piece.gap.isNotEmpty) spans.add(TextSpan(text: piece.gap));
        if (trailing case final marker? when index == pieces.length - 1) {
          appendMarked(piece, marker);
        } else {
          spans.add(TextSpan(text: visible(piece)));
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
