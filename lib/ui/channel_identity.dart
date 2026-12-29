import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../channels/channel.dart';
import 'app_theme.dart';
import 'resolved_text_style.dart';
import 'text_measure.dart';

class ChannelIdentity extends StatelessWidget {
  const ChannelIdentity({
    required this.channel,
    this.libraryTag,
    this.nameStyle,
    this.numberStyle,
    this.supportStyle,
    this.numberWidth,
    this.numberText,
    this.numberAlignment = TextAlign.start,
    this.tickerBuilder,
    this.showNameTooltip = false,
    this.maxLines = 1,
    this.allowTagBelow = false,
    this.shortenTagBeside = false,
    this.tagYieldsToName = false,
    this.secondary,
    this.secondaryWidth,
    this.showSemantics = true,
    this.semanticsContainer = true,
    super.key,
  });

  final Channel channel;
  final String? libraryTag;
  final TextStyle? nameStyle;
  final TextStyle? numberStyle;
  final TextStyle? supportStyle;
  final double? numberWidth;
  final String? numberText;
  final TextAlign numberAlignment;
  final Widget Function(TextStyle style)? tickerBuilder;
  final bool showNameTooltip;
  final int? maxLines;
  final bool allowTagBelow;
  final bool shortenTagBeside;

  /// Shortens the library beside the name, then drops it, before the name
  /// gives up any width.
  final bool tagYieldsToName;
  final Widget? secondary;

  /// The whole width of a [secondary] that is never cut. The library gives way
  /// to it, and it starts further left when it is wider than the name column.
  final double? secondaryWidth;

  /// Rows which already own an interactive semantics node can include [label]
  /// on that node and exclude this widget's visuals.
  final bool showSemantics;
  final bool semanticsContainer;

  static String? libraryTagFor(Channel channel, Iterable<Channel> lineup) {
    final library = channel.libraryTitle;
    if (library == null) return null;
    return lineup.any(
          (other) =>
              other.id != channel.id &&
              other.name == channel.name &&
              other.libraryTitle != null &&
              other.libraryTitle != library,
        )
        ? library
        : null;
  }

  static String label(Channel channel, {String? libraryTag}) => [
    'Channel ${channel.number}',
    channel.name,
    switch (channel.kind) {
      ChannelKind.tv => 'TV',
      ChannelKind.film => 'Film',
      ChannelKind.both => 'TV and film',
      ChannelKind.unknown => null,
    },
    if (libraryTag != null) '$libraryTag library',
  ].nonNulls.join(', ');

  static double _textWidth(
    BuildContext context,
    String text,
    TextStyle style,
  ) => TextPainter.computeWidth(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  );

  static double _drawnWidth(
    BuildContext context,
    String text,
    TextStyle style,
  ) => TextMeasure.size(
    text: text,
    style: resolvedTextStyle(context, style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  ).width;

  /// The width of the whole number, icon, name and library on one line.
  double lineWidth(BuildContext context) {
    final library = libraryTag;
    final name = nameStyle ?? const TextStyle();
    return nameIndent(context) +
        _drawnWidth(context, channel.name, name) +
        (library == null
            ? 0
            : _tagGap(context) +
                  _drawnWidth(
                    context,
                    '· $library',
                    supportStyle ?? const TextStyle(),
                  ));
  }

  double _tagGap(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(
        DefaultTextStyle.of(context).style.merge(nameStyle).fontSize ?? 14,
      ) *
      .25;

  /// As much of [tag] as fits [room], or null when not even its separator and
  /// first letter do.
  static String? _fitTag(
    BuildContext context,
    String tag,
    TextStyle style,
    double room,
  ) {
    if (_drawnWidth(context, tag, style) <= room) return tag;
    for (
      var start = tag.characters.skipLast(1);
      start.length >= 3;
      start = start.skipLast(1)
    ) {
      final shortened = '${start.string.trimRight()}…';
      if (_drawnWidth(context, shortened, style) <= room) return shortened;
    }
    return null;
  }

  /// Keep the library's first character visible. Prefer up to four name
  /// characters and yield gap space before dropping another character.
  ({double gap, double width, String title, String tag}) fitLibraryTag(
    BuildContext context, {
    required double labelRoom,
    required double maxWidth,
    required double gap,
    String separator = '',
  }) {
    final noTag = (gap: gap, width: 0.0, title: channel.name, tag: '');
    final library = libraryTag;
    if (library == null || library.isEmpty) return noTag;
    final base = DefaultTextStyle.of(context).style;
    final name = base.merge(nameStyle);
    final support = base.merge(supportStyle);
    final tag = '$separator$library';
    final prefixTag = '$separator${library.characters.first}…';
    final tagWidth = _textWidth(context, tag, support);
    final minimumLibrary = math.min(
      tagWidth,
      _textWidth(context, prefixTag, support),
    );
    // At the minimum width, shaping the full tag with automatic ellipsis can
    // discard the first character. Render exactly the prefix we measured.
    final minimumTag = tagWidth <= minimumLibrary ? tag : prefixTag;
    final fullNameWidth = _textWidth(context, channel.name, name);
    for (
      var prefix = channel.name.characters.take(4);
      prefix.isNotEmpty;
      prefix = prefix.skipLast(1)
    ) {
      final nameWidth = math.min(
        fullNameWidth,
        _textWidth(context, '$prefix…', name),
      );
      final spare = labelRoom - nameWidth - minimumLibrary;
      if (spare < 0) continue;
      final libraryGap = math.min(gap, spare);
      final width = math.min(
        minimumLibrary + (spare - libraryGap),
        math.max(minimumLibrary, maxWidth * .3),
      );
      return (
        gap: libraryGap,
        width: width,
        title: channel.name,
        tag: width == minimumLibrary ? minimumTag : tag,
      );
    }
    // On the handheld badge the library disambiguates duplicate names.
    // Let the name fall back to just its ellipsis before dropping the tag.
    if (shortenTagBeside) {
      final spare = labelRoom - _textWidth(context, '…', name) - minimumLibrary;
      if (spare >= 0) {
        return (
          gap: math.min(gap, spare),
          width: minimumLibrary,
          title: '…',
          tag: minimumTag,
        );
      }
    }
    return noTag;
  }

  double nameIndent(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final name = base.merge(nameStyle);
    final scaledSize = MediaQuery.textScalerOf(context)
        .scale(name.fontSize ?? 14);
    final hasIcon = channel.kind != ChannelKind.unknown;
    final number =
        numberWidth ??
        _textWidth(
          context,
          numberText ?? '${channel.number}',
          name.merge(numberStyle),
        );
    return number + scaledSize * (hasIcon ? .5 + .9 : .25);
  }

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final name = base.merge(nameStyle);
    final support = base
        .merge(supportStyle)
        .copyWith(
          color: supportStyle?.color ?? LineupTheme.of(context).secondaryText,
        );
    final icon = switch (channel.kind) {
      ChannelKind.tv => Icons.tv_outlined,
      ChannelKind.film => Icons.movie_outlined,
      ChannelKind.both => Icons.video_library_outlined,
      ChannelKind.unknown => null,
    };
    final scaledSize = MediaQuery.textScalerOf(context)
        .scale(name.fontSize ?? 14);
    final gap = _tagGap(context);
    final number = Text(
      numberText ?? '${channel.number}',
      textAlign: numberAlignment,
      style: name.merge(numberStyle),
      maxLines: 1,
      softWrap: false,
    );
    final tag = libraryTag == null ? null : '· $libraryTag';
    final identity = LayoutBuilder(
      builder: (context, constraints) {
        final prefix = nameIndent(context);
        final bounded = constraints.hasBoundedWidth;
        final labelRoom = math.max(0.0, constraints.maxWidth - prefix);
        final nameWidth = tickerBuilder != null || tag != null
            ? _textWidth(context, channel.name, name)
            : null;
        final tagWidth = tag == null ? 0.0 : _textWidth(context, tag, support);
        final besideTagRoom = labelRoom - tagWidth - gap;
        // Flutter can wrap an overwide word between letters, and a ticker can
        // scroll it offscreen. Keep the same static ellipsis in either case.
        final longestWord = bounded && (maxLines != 1 || tickerBuilder != null)
            ? channel.name.split(RegExp(r'\s+')).fold(0.0, (width, word) {
                return math.max(width, _textWidth(context, word, name));
              })
            : 0.0;
        final tagBelow =
            tag != null &&
            allowTagBelow &&
            nameWidth! > besideTagRoom &&
            (maxLines == 1 ||
                longestWord > labelRoom ||
                nameWidth <= labelRoom);
        final tagBeside =
            tag != null &&
            !tagBelow &&
            !tagYieldsToName &&
            (nameWidth! <= besideTagRoom ||
                (!allowTagBelow &&
                    maxLines == 1 &&
                    besideTagRoom >= math.min(nameWidth, scaledSize * 2.5)));
        final yieldingRoom = tagYieldsToName && tag != null && !tagBelow
            ? labelRoom - gap - _drawnWidth(context, channel.name, name)
            : 0.0;
        final yieldingTag = yieldingRoom > 0
            ? _fitTag(context, tag!, support, yieldingRoom)
            : null;
        final shortened = tagYieldsToName
            ? yieldingTag == null
                  ? null
                  : (
                      gap: gap,
                      width: yieldingRoom,
                      title: channel.name,
                      tag: yieldingTag,
                    )
            : shortenTagBeside && !tagBeside && !tagBelow && tag != null
            ? fitLibraryTag(
                context,
                labelRoom: labelRoom,
                maxWidth: constraints.maxWidth,
                gap: gap,
                separator: '· ',
              )
            : null;
        final overwide = longestWord > (tagBeside ? besideTagRoom : labelRoom);
        final lines = overwide ? 1 : maxLines;
        final ticker = overwide ? null : tickerBuilder;
        Widget title =
            ticker?.call(name) ??
            Text(
              shortened?.title ?? channel.name,
              style: name,
              maxLines: lines,
              overflow: lines == null
                  ? TextOverflow.clip
                  : TextOverflow.ellipsis,
            );
        if (showNameTooltip) {
          title = Tooltip(
            message: channel.name,
            excludeFromSemantics: true,
            child: title,
          );
        }
        final label = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (numberWidth case final width?)
              SizedBox(width: width, child: number)
            else
              number,
            if (icon != null) ...[
              SizedBox(width: gap),
              Icon(icon, size: scaledSize * .9, color: support.color),
            ],
            SizedBox(width: gap),
            if (bounded)
              Flexible(
                child: ticker != null && nameWidth != null
                    ? ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: nameWidth),
                        child: title,
                      )
                    : title,
              )
            else
              title,
            if (tagBeside) ...[
              SizedBox(width: gap),
              Text(tag, style: support, maxLines: 1, softWrap: false),
            ] else if (shortened != null && shortened.width > 0) ...[
              SizedBox(width: shortened.gap),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: shortened.width),
                child: Text(
                  shortened.tag,
                  style: support,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        );
        final secondaryLine = secondary;
        final wholeWidth = secondaryWidth;
        final belowText = !tagBelow
            ? null
            : secondaryLine == null
            ? libraryTag!
            : wholeWidth == null
            ? tag
            : _fitTag(context, tag, support, labelRoom - gap - wholeWidth);
        final belowTag = belowText != null
            ? Text(
                belowText,
                style: support,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            : null;
        if (belowTag == null && secondaryLine == null) return label;
        // Let the library use the space beyond half the line when possible.
        // Leave room for a supporting icon and truncation mark.
        final sharedTagWidth = secondaryLine != null && belowTag != null
            ? wholeWidth != null
                  ? labelRoom - gap - wholeWidth
                  : math.min(
                      tagWidth,
                      math.max(
                        math.max(0.0, labelRoom - gap) / 2,
                        labelRoom -
                            2 * gap -
                            scaledSize -
                            _textWidth(context, '…', support),
                      ),
                    )
            : 0.0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label,
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: wholeWidth == null
                    ? prefix
                    : math.max(
                        0,
                        math.min(prefix, constraints.maxWidth - wholeWidth),
                      ),
              ),
              child: secondaryLine != null && belowTag != null
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: secondaryLine),
                        SizedBox(width: gap),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: sharedTagWidth),
                          child: belowTag,
                        ),
                      ],
                    )
                  : secondaryLine ?? belowTag!,
            ),
          ],
        );
      },
    );
    return showSemantics
        ? Semantics(
            container: semanticsContainer,
            label: label(channel, libraryTag: libraryTag),
            excludeSemantics: true,
            child: identity,
          )
        : ExcludeSemantics(child: identity);
  }
}
