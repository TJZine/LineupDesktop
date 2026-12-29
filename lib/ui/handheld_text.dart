import 'package:material_ui/material_ui.dart';

enum HandheldUnfitWord { ellipsis, lastResortBreak }

/// Fits individual words within the available line using the inherited scaler.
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
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final floor = effectiveStyle.fontSize ?? 14;
    final requested = MediaQuery.textScalerOf(context).scale(floor);
    final scaledStyle = effectiveStyle.copyWith(fontSize: requested);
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

    TextSpan fit(String word, {double? available}) {
      final room = available ?? width;
      var size = requested;
      var display = word;
      var measured = measure(word, requested);
      // Use the paragraph's own line breaker to detect words with a natural
      // break at punctuation or between ideographs.
      final hasInternalBreak =
          painter.minIntrinsicWidth + .01 < painter.maxIntrinsicWidth;
      String keepTogether(String value) =>
          hasInternalBreak ? value.characters.join('\u2060') : value;

      if (hasInternalBreak) {
        display = keepTogether(word);
        measured = measure(display, requested);
      }
      if (measured > room) {
        size = floor;
        if (requested <= floor || measure(display, floor) > room) {
          size = requested < floor ? requested : floor;
          if (unfitWord == HandheldUnfitWord.lastResortBreak) {
            display = word;
          } else {
            final characters = word.characters.toList();
            var low = 0;
            var high = characters.length;
            while (low < high) {
              final middle = (low + high + 1) ~/ 2;
              final candidate = keepTogether(
                '${characters.take(middle).join()}…',
              );
              if (measure(candidate, size) <= room) {
                low = middle;
              } else {
                high = middle - 1;
              }
            }
            display = measure('…', size) <= room
                ? keepTogether('${characters.take(low).join()}…')
                : '';
          }
        } else {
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
          size = floor + low * step;
        }
      }
      return TextSpan(
        text: display,
        style: TextStyle(fontSize: size),
      );
    }

    final spans = <InlineSpan>[];
    void appendMarkedWord(String word, ({double width, Widget child}) marker) {
      final room = width - marker.width;
      var label = fit(word, available: room);
      // If even the unscaled word wraps, let the text engine pick the
      // final fragment. Keep just that fragment together with the marker.
      if (room > 0 &&
          unfitWord == HandheldUnfitWord.lastResortBreak &&
          label.style!.fontSize! <= floor) {
        painter.text = TextSpan(
          text: word,
          style: effectiveStyle.merge(label.style),
        );
        painter.layout(maxWidth: room);
        final line = painter.getLineBoundary(
          TextPosition(offset: word.length, affinity: TextAffinity.upstream),
        );
        if (line.start > 0) {
          spans.add(
            TextSpan(text: word.substring(0, line.start), style: label.style),
          );
          label = TextSpan(
            text: word.substring(line.start),
            style: label.style,
          );
        }
      }
      spans.add(
        WidgetSpan(
          style: label.style,
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text.rich(
                  label,
                  style: scaledStyle,
                  textScaler: TextScaler.noScaling,
                ),
              ),
              IgnoreBaseline(child: marker.child),
            ],
          ),
        ),
      );
    }

    final content = trailing == null ? text : text.trimRight();
    var end = 0;
    try {
      for (final match in _words.allMatches(content)) {
        if (match.start > end) {
          spans.add(TextSpan(text: text.substring(end, match.start)));
        }
        final word = match.group(0)!;
        if (trailing != null && match.end == content.length) {
          appendMarkedWord(word, trailing!);
          end = match.end;
          break;
        }
        var start = 0;
        for (final separator
            in breakAfter?.allMatches(word) ?? const <Match>[]) {
          if (separator.end <= start || separator.end == word.length) continue;
          spans
            ..add(fit(word.substring(start, separator.end)))
            ..add(const TextSpan(text: '\u200b'));
          start = separator.end;
        }
        spans.add(fit(word.substring(start)));
        end = match.end;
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
        style: scaledStyle,
        textAlign: textAlign,
        // A placeholder alone would otherwise get different line spacing
        // from the surrounding title, even at the same font size.
        strutStyle: trailing == null
            ? null
            : StrutStyle.fromTextStyle(scaledStyle, forceStrutHeight: true),
        textScaler: TextScaler.noScaling,
        softWrap: true,
        maxLines: maxLines,
        overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      ),
    );
  }
}
