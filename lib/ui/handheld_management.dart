import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import 'app_theme.dart';
import 'handheld_text.dart';
import 'lineup_canvas.dart';
import 'lineup_controls.dart';
import 'text_measure.dart';

/// UI-B's canvas-width threshold for the stacked management composition.
const handheldTableMinimum = 1100.0;

/// The gutter used by stacked management surfaces in canvas units.
const handheldGutter = 18.0;

/// The maximum width of a centered stacked management column in canvas units.
const handheldMaxContent = 840.0;

/// Returns whether the current management surface should use the UI-B stacked
/// composition.
///
/// Handheld-class windows always use the stacked composition. A Wide handheld
/// window switches when its canvas width, after the current text scale, is
/// below the approved 1100 cu threshold. Desktop and TV profiles never opt in.
bool handheldStacked(BuildContext context) {
  if (!DeviceProfile.of(context).isHandheld) return false;
  if (LineupCanvas.compositionOf(context) == LineupComposition.handheld) {
    return true;
  }
  final textScale = MediaQuery.textScalerOf(context).scale(1);
  return textScale > 0 &&
      MediaQuery.sizeOf(context).width / textScale < handheldTableMinimum;
}

/// Centers the bar and body before each applies its own gutter.
class HandheldPageWidth extends StatelessWidget {
  const HandheldPageWidth({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: handheldMaxContent + 2 * handheldGutter,
      ),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

/// A centered 840 cu column with the UI-B 18 cu side gutter.
///
/// [LineupContentWidth] has the same geometry as an opt-in for pages that
/// already own their outer content scaffold. This widget is useful for a
/// surface that owns its body layout directly.
class HandheldColumnWidth extends StatelessWidget {
  const HandheldColumnWidth({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: handheldGutter),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: handheldMaxContent),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );
}

double _minimumTouchExtent(BuildContext context, {double designExtent = 54}) {
  final required = LineupCanvas.minimumTouchExtentOf(context);
  // Keep the transformed layout at or above 48 dp even when the canvas
  // transform rounds a mathematically exact 48 to 47.99999999999999.
  return math.max(designExtent, required > 0 ? required + .001 : 0);
}

TextStyle _controlStyle(BuildContext context, {Color? color}) =>
    LineupTypography.control.copyWith(
      color: color ?? LineupTheme.of(context).primaryText,
    );

/// B1 page bar for stacked management surfaces.
class HandheldPageBar extends StatelessWidget {
  const HandheldPageBar({
    required this.title,
    this.onBack,
    this.backTooltip = 'Back',
    this.backIcon = Icons.arrow_back,
    this.actions = const [],
    this.backFocusNode,
    this.subtitle,
    this.tabRoot = false,
    this.showMark = true,
    this.reserveBack = false,
    this.titleBreakAfter,
    super.key,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final String backTooltip;
  final IconData backIcon;
  final List<Widget> actions;
  final FocusNode? backFocusNode;
  final bool tabRoot;

  /// Off where the Lineup header above the page already shows the mark.
  final bool showMark;
  final bool reserveBack;
  bool get _hasBack => onBack != null || reserveBack;

  /// Optional separators after which the visual title may wrap.
  final Pattern? titleBreakAfter;

  static final _rootTitleStyle = LineupTypography.title(30, 90, height: 1.12);
  TextStyle get _titleStyle =>
      tabRoot ? _rootTitleStyle : LineupTypography.title(26, 90, height: 1.12);
  TextStyle get _subtitleStyle => LineupTypography.small.copyWith(fontSize: 15);

  /// The space above the title. The smaller page title starts lower, so its
  /// first baseline is the tab root's.
  double _titleInset(BuildContext context, TextScaler scaler) {
    double baseline(TextStyle style) => TextMeasure.firstBaseline(
      text: title,
      style: DefaultTextStyle.of(context).style.merge(style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    );
    return 7 + baseline(_rootTitleStyle) - baseline(_titleStyle);
  }

  /// Used by short list pages before deciding whether to pin this bar.
  double naturalHeight(BuildContext context, double width) {
    final extent = _minimumTouchExtent(context, designExtent: 56);
    final horizontal =
        (_hasBack ? 4 : handheldGutter) +
        4 +
        (tabRoot && showMark ? 46 : 0) +
        (_hasBack ? extent : 0) +
        extent * actions.length;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    double height(String value, TextStyle style, int lines) => TextMeasure.size(
      text: value,
      style: DefaultTextStyle.of(context).style.merge(style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxWidth: math.max(0, width - horizontal),
      maxLines: lines,
    ).height;
    final text =
        height(title, _titleStyle, 2) +
        (subtitle == null ? 0 : height(subtitle!, _subtitleStyle, 1));
    return math.max(
      72,
      12 + math.max(extent, _titleInset(context, scaler) + text),
    );
  }

  Widget _backButton(BuildContext context) {
    final extent = _minimumTouchExtent(context, designExtent: 56);
    return LineupTouchTarget(
      onPressed: onBack,
      child: IconButton(
        focusNode: backFocusNode,
        tooltip: backTooltip,
        onPressed: onBack,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints(minWidth: extent, minHeight: extent),
        icon: Icon(backIcon, color: LineupTheme.of(context).primaryText),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final titleStyle = _titleStyle.copyWith(color: roles.primaryText);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: Padding(
          padding: EdgeInsets.fromLTRB(_hasBack ? 4 : handheldGutter, 6, 4, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_hasBack) _backButton(context),
              if (tabRoot && showMark)
                Padding(
                  padding: const EdgeInsets.only(right: 12, top: 8),
                  child: Image.asset(
                    'assets/branding/lineup-logo-mark.png',
                    width: 34,
                    height: 34,
                    excludeFromSemantics: true,
                  ),
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  label: subtitle == null ? title : '$title, $subtitle',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Builder(
                        builder: (context) => SizedBox(
                          height: _titleInset(
                            context,
                            MediaQuery.textScalerOf(context),
                          ),
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('handheld-page-bar-title'),
                        child: HandheldWordText(
                          title,
                          style: titleStyle,
                          maxLines: 2,
                          unfitWord: titleBreakAfter == null
                              ? HandheldUnfitWord.ellipsis
                              : HandheldUnfitWord.lastResortBreak,
                          breakAfter: titleBreakAfter,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: _subtitleStyle.copyWith(
                            color: roles.secondaryText,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                        ),
                    ],
                  ),
                ),
              ),
              for (final action in actions)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: _minimumTouchExtent(context, designExtent: 56),
                    minHeight: _minimumTouchExtent(context, designExtent: 56),
                  ),
                  child: action,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// B2's primary/secondary action layout. The primary action is last when the
/// labels need to stack, keeping it closest to the thumb.
class HandheldActionRow extends StatelessWidget {
  const HandheldActionRow({required this.primary, this.secondary, super.key});

  final Widget primary;
  final Widget? secondary;

  Widget _sized(BuildContext context, Widget child) => ConstrainedBox(
    constraints: BoxConstraints(
      minHeight: _minimumTouchExtent(context, designExtent: 54),
    ),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final secondary = this.secondary;
    if (secondary == null) return _sized(context, primary);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final narrow =
        textScale <= 0 || MediaQuery.sizeOf(context).width / textScale < 420;
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sized(context, secondary),
          const SizedBox(height: 8),
          _sized(context, primary),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: _sized(context, secondary)),
        const SizedBox(width: 12),
        Expanded(child: _sized(context, primary)),
      ],
    );
  }
}

/// B2 sticky action bar used by the full-screen Setup flow.
class HandheldSetupActionBar extends StatelessWidget {
  const HandheldSetupActionBar({
    required this.primary,
    this.secondary,
    this.summary,
    this.consent,
    super.key,
  });

  final Widget primary;
  final Widget? secondary;
  final Widget? summary;
  final Widget? consent;

  @override
  Widget build(BuildContext context) {
    // MediaQuery insets are consumed by the Scaffold body. View.of is the
    // unconsumed source and keeps the bar hidden for the full IME lifetime.
    if (View.of(context).viewInsets.bottom > 0) return const SizedBox.shrink();
    final roles = LineupTheme.of(context);
    final compact = consent != null && MediaQuery.sizeOf(context).height < 500;
    return DecoratedBox(
      key: const ValueKey('handheld-setup-action-bar'),
      decoration: BoxDecoration(
        color: roles.primarySurface,
        border: Border(top: BorderSide(color: roles.subtleBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: handheldGutter,
            vertical: compact ? 2 : 12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?summary,
              if (summary != null && (consent != null || secondary != null))
                const SizedBox(height: 10),
              ?consent,
              if (consent != null) SizedBox(height: compact ? 4 : 10),
              HandheldActionRow(primary: primary, secondary: secondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// B2 progress for the three Setup sections.
class HandheldStepProgress extends StatelessWidget {
  const HandheldStepProgress({
    required this.step,
    required this.label,
    super.key,
  });

  final int step;
  final String label;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final description = 'Step $step of 3, $label';
    return Semantics(
      label: description,
      container: true,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            handheldGutter,
            0,
            handheldGutter,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Step $step of 3 · $label',
                style: LineupTypography.small.copyWith(
                  color: roles.secondaryText,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var index = 1; index <= 3; index++) ...[
                    if (index > 1) const SizedBox(width: 6),
                    Expanded(
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: index <= step
                              ? roles.progressFill
                              : roles.progressTrack,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// B3 number block for a stacked channel row.
class HandheldNumberBlock extends StatelessWidget {
  const HandheldNumberBlock(this.number, {this.next, super.key});

  final int number;
  final int? next;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final changes = next != null && next != number;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Semantics(
        label: changes
            ? 'Channel $number, will become $next'
            : 'Channel $number',
        container: true,
        child: ExcludeSemantics(
          child: SizedBox(
            width: 62,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                HandheldWordText(
                  '$number',
                  style: LineupTypography.title(22, 90).copyWith(
                    color: roles.primaryText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (changes)
                  HandheldWordText(
                    '→ $next',
                    unfitWord: HandheldUnfitWord.lastResortBreak,
                    style: LineupTypography.small.copyWith(
                      color: roles.progressFill,
                      fontSize: 14,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A B3 badge with a swatch and a spoken label; color is never the only cue.
class HandheldBadge extends StatelessWidget {
  const HandheldBadge(this.label, {required this.color, super.key});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: LineupTypography.small.copyWith(
              color: roles.primaryText,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

enum _HandheldRowSlot { leading, number, text, trailing }

class _HandheldRowParentData extends ContainerBoxParentData<RenderBox> {
  _HandheldRowSlot? slot;
}

class _HandheldRowSlotChild extends ParentDataWidget<_HandheldRowParentData> {
  const _HandheldRowSlotChild({required this.slot, required super.child});

  final _HandheldRowSlot slot;

  @override
  void applyParentData(RenderObject renderObject) {
    final parentData = renderObject.parentData! as _HandheldRowParentData;
    if (parentData.slot == slot) return;
    parentData.slot = slot;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _HandheldRowLayout;
}

class _HandheldRowLayout extends MultiChildRenderObjectWidget {
  _HandheldRowLayout({
    required this.leading,
    required this.number,
    required this.text,
    required this.trailing,
    required this.name,
    required this.nameInset,
    required this.facts,
    required this.warning,
    required this.nameStyle,
    required this.factsStyle,
    required this.warningStyle,
    required this.textScaler,
    required this.textDirection,
    required this.touchExtent,
  }) : super(
         children: [
           if (leading != null)
             _HandheldRowSlotChild(
               slot: _HandheldRowSlot.leading,
               child: leading,
             ),
           _HandheldRowSlotChild(slot: _HandheldRowSlot.number, child: number),
           _HandheldRowSlotChild(slot: _HandheldRowSlot.text, child: text),
           if (trailing != null)
             _HandheldRowSlotChild(
               slot: _HandheldRowSlot.trailing,
               child: trailing,
             ),
         ],
       );

  final Widget? leading;
  final Widget number;
  final Widget text;
  final Widget? trailing;
  final String name;
  final double nameInset;
  final String facts;
  final String? warning;
  final TextStyle nameStyle;
  final TextStyle factsStyle;
  final TextStyle warningStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final double touchExtent;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHandheldRow(
    name: name,
    nameInset: nameInset,
    facts: facts,
    warning: warning,
    nameStyle: nameStyle,
    factsStyle: factsStyle,
    warningStyle: warningStyle,
    textScaler: textScaler,
    textDirection: textDirection,
    touchExtent: touchExtent,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHandheldRow renderObject,
  ) {
    renderObject
      ..nameInset = nameInset
      ..name = name
      ..facts = facts
      ..warning = warning
      ..nameStyle = nameStyle
      ..factsStyle = factsStyle
      ..warningStyle = warningStyle
      ..textScaler = textScaler
      ..textDirection = textDirection
      ..touchExtent = touchExtent
      ..markNeedsLayout();
  }
}

class _RenderHandheldRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HandheldRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HandheldRowParentData> {
  _RenderHandheldRow({
    required this.name,
    required this.nameInset,
    required this.facts,
    required this.warning,
    required this.nameStyle,
    required this.factsStyle,
    required this.warningStyle,
    required this.textScaler,
    required this.textDirection,
    required this.touchExtent,
  });

  String name;
  double nameInset;
  String facts;
  String? warning;
  TextStyle nameStyle;
  TextStyle factsStyle;
  TextStyle warningStyle;
  TextScaler textScaler;
  TextDirection textDirection;
  double touchExtent;

  RenderBox? _childFor(_HandheldRowSlot slot) {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final parentData = child.parentData! as _HandheldRowParentData;
      if (parentData.slot == slot) return child;
    }
    return null;
  }

  void _layoutChrome(RenderBox? child, double width, double maxHeight) {
    child?.layout(
      BoxConstraints.loose(Size(width, maxHeight)),
      parentUsesSize: true,
    );
  }

  bool _wordTooWide(
    String value,
    TextStyle style,
    double maxWidth, {
    double lastInset = 0,
  }) {
    if (value.trim().isEmpty) return false;
    final words = value.trim().split(RegExp(r'\s+'));
    for (final (i, word) in words.indexed) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final tooWide =
          painter.width + (i == words.length - 1 ? lastInset : 0) > maxWidth;
      painter.dispose();
      if (tooWide) return true;
    }
    return false;
  }

  void _position(RenderBox child, double x, double y) {
    (child.parentData! as _HandheldRowParentData).offset = Offset(x, y);
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HandheldRowParentData) {
      child.parentData = _HandheldRowParentData();
    }
  }

  @override
  void performLayout() {
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : constraints.minWidth;
    final maxHeight = constraints.maxHeight;
    final leading = _childFor(_HandheldRowSlot.leading);
    final number = _childFor(_HandheldRowSlot.number)!;
    final text = _childFor(_HandheldRowSlot.text)!;
    final trailing = _childFor(_HandheldRowSlot.trailing);
    _layoutChrome(leading, width, maxHeight);
    _layoutChrome(number, width, maxHeight);
    _layoutChrome(trailing, width, maxHeight);

    final leftPadding = leading == null ? handheldGutter : 4.0;
    final rightPadding = trailing == null ? handheldGutter : 2.0;
    final leadingWidth = leading?.size.width ?? 0;
    final trailingWidth = trailing?.size.width ?? 0;
    final double sideWidth = math
        .max(
          0,
          width -
              leftPadding -
              rightPadding -
              leadingWidth -
              number.size.width -
              trailingWidth,
        )
        .toDouble();
    final nameScale = textScaler.scale(18) / 18;
    final listStacked = nameScale <= 0 || width / nameScale < 280;
    final stacked =
        listStacked ||
        _wordTooWide(name, nameStyle, sideWidth, lastInset: nameInset) ||
        _wordTooWide(facts, factsStyle, sideWidth) ||
        (warning != null && _wordTooWide(warning!, warningStyle, sideWidth));

    final numberX = leftPadding + leadingWidth;
    final sideTextX = numberX + number.size.width;
    if (stacked) {
      final double topHeight = math
          .max(
            touchExtent,
            math.max(
              leading?.size.height ?? 0,
              math.max(number.size.height, trailing?.size.height ?? 0),
            ),
          )
          .toDouble();
      final double stackedTextWidth = math
          .max(0, width - numberX - handheldGutter)
          .toDouble();
      text.layout(
        BoxConstraints.tightFor(width: stackedTextWidth),
        parentUsesSize: true,
      );
      final top = 12.0;
      if (leading != null) {
        _position(
          leading,
          leftPadding,
          top + (topHeight - leading.size.height) / 2,
        );
      }
      _position(number, numberX, top + (topHeight - number.size.height) / 2);
      if (trailing != null) {
        _position(
          trailing,
          width - rightPadding - trailingWidth,
          top + (topHeight - trailing.size.height) / 2,
        );
      }
      _position(text, numberX, top + topHeight);
      size = constraints.constrain(
        Size(width, math.max(72, top + topHeight + text.size.height + 12)),
      );
      return;
    }

    text.layout(
      BoxConstraints.tightFor(width: sideWidth),
      parentUsesSize: true,
    );
    if (leading != null) _position(leading, leftPadding, 12);
    _position(number, numberX, 12);
    _position(text, sideTextX, 12);
    if (trailing != null) {
      _position(trailing, width - rightPadding - trailingWidth, 12);
    }
    final double contentHeight = math
        .max(
          text.size.height,
          math.max(
            leading?.size.height ?? 0,
            math.max(number.size.height, trailing?.size.height ?? 0),
          ),
        )
        .toDouble();
    size = constraints.constrain(Size(width, math.max(72, contentHeight + 24)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// B3 stacked row. The row itself is the tap and long-press target.
class HandheldStackedRow extends StatelessWidget {
  const HandheldStackedRow({
    required this.number,
    required this.name,
    required this.facts,
    this.fitFacts,
    this.favorite = false,
    this.next,
    this.leading,
    this.badge,
    this.warning,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.removed = false,
    this.checked,
    super.key,
  });

  final int number;
  final int? next;
  final String name;
  final String facts;
  final bool favorite;
  final String Function(bool Function(String) fits)? fitFacts;
  final Widget? leading;
  final Widget? badge;
  final String? warning;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool removed;
  final bool? checked;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final inheritedStyle = DefaultTextStyle.of(context).style;
    final nameStyle = inheritedStyle.merge(
      _controlStyle(context).copyWith(
        color: removed ? roles.secondaryText : roles.primaryText,
        decoration: removed ? TextDecoration.lineThrough : null,
      ),
    );
    final factsStyle = inheritedStyle.merge(
      LineupTypography.small.copyWith(
        color: roles.secondaryText,
        fontSize: 15,
        height: 1.35,
      ),
    );
    final warningStyle = inheritedStyle.merge(
      LineupTypography.small.copyWith(
        color: Theme.of(context).colorScheme.error,
        fontSize: 15,
      ),
    );
    const starSize = 18.0;
    const starGap = 8.0;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        HandheldWordText(
          name,
          style: nameStyle,
          unfitWord: HandheldUnfitWord.lastResortBreak,
          semanticsLabel: favorite ? '$name, Favorite' : null,
          trailing: favorite
              ? (
                  width: starGap + starSize,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: starGap),
                    child: Icon(
                      Icons.star,
                      size: starSize,
                      color: roles.progressFill,
                    ),
                  ),
                )
              : null,
        ),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 2),
          if (fitFacts case final fit?)
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final display = fit(
                  (value) =>
                      TextMeasure.size(
                        text: value,
                        style: factsStyle,
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                        locale: Localizations.maybeLocaleOf(context),
                      ).width <=
                      width,
                );
                return HandheldWordText(
                  display,
                  style: factsStyle,
                  maxWidth: width,
                  maxLines: 1,
                  semanticsLabel: facts,
                );
              },
            )
          else
            for (final line in facts.split('\n'))
              HandheldWordText(
                line,
                style: factsStyle,
                unfitWord: HandheldUnfitWord.lastResortBreak,
              ),
        ],
        if (warning != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: HandheldWordText(
              warning!,
              style: warningStyle,
              unfitWord: HandheldUnfitWord.lastResortBreak,
            ),
          ),
        if (badge != null) ...[const SizedBox(height: 6), badge!],
      ],
    );
    final trailingWidget = trailing == null
        ? null
        : ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: _minimumTouchExtent(context, designExtent: 56),
              minHeight: _minimumTouchExtent(context, designExtent: 56),
            ),
            child: trailing,
          );
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: _HandheldRowLayout(
        leading: leading,
        number: HandheldNumberBlock(number, next: next),
        text: text,
        trailing: trailingWidget,
        name: name,
        nameInset: favorite ? starGap + starSize : 0,
        facts: fitFacts == null ? facts : '',
        warning: warning,
        nameStyle: nameStyle,
        factsStyle: factsStyle,
        warningStyle: warningStyle,
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
        touchExtent: _minimumTouchExtent(context, designExtent: 56),
      ),
    );
    final decorated = DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: roles.subtleBorder)),
      ),
      child: row,
    );
    if (onTap == null && onLongPress == null) return decorated;
    return Semantics(
      container: true,
      checked: checked,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          excludeFromSemantics: true,
          child: decorated,
        ),
      ),
    );
  }
}

/// B4's one-line, horizontally scrolling chip row.
class HandheldChipRow extends StatelessWidget {
  const HandheldChipRow({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: handheldGutter),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < children.length; index++) ...[
          if (index > 0) const SizedBox(width: 8),
          children[index],
        ],
      ],
    ),
  );
}

/// B4 filter chip, including the approved section-position semantics.
class HandheldFilterChip extends StatelessWidget {
  const HandheldFilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.count,
    this.swatch,
    this.section,
    this.sectionCount = 3,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onSelected;
  final int? count;
  final Color? swatch;
  final int? section;
  final int sectionCount;

  static double heightOf(BuildContext context) => _minimumTouchExtent(context);

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final text = count == null ? label : '$label ($count)';
    final sectionText = section == null
        ? null
        : 'Section $section of $sectionCount';
    final semanticsLabel = sectionText == null ? text : '$text, $sectionText';
    final extent = heightOf(context);
    return Semantics(
      label: semanticsLabel,
      selected: selected,
      button: true,
      onTap: onSelected,
      excludeSemantics: true,
      child: Material(
        color: selected ? roles.selectedSurface : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? roles.selectedSurface : roles.defaultBorder,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onSelected,
          excludeFromSemantics: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: extent,
              minWidth: math.max(56, extent),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (swatch != null) ...[
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: swatch,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    text,
                    style: LineupTypography.control.copyWith(
                      color: selected ? roles.primaryText : roles.secondaryText,
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                    softWrap: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An option in a B5 choice sheet.
class HandheldChoice<T> {
  const HandheldChoice({
    required this.value,
    required this.label,
    this.enabled = true,
    this.labelWidget,
    this.detail,
    this.destructive = false,
  });

  final T value;
  final String label;
  final bool enabled;
  final Widget? labelWidget;
  final String? detail;
  final bool destructive;
}

/// Choice routes are outside the shell's focus subtree. Its key-repeat guard
/// must still see activations that start on a sheet and end on the field.
const handheldChoiceRoute = RouteSettings(name: 'handheld-choice');

/// Opens a B5 bottom choice sheet and resolves with the tapped option.
Future<T?> showHandheldChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required List<HandheldChoice<T>> choices,
  T? selected,
  bool showSelection = true,
}) => showModalBottomSheet<T>(
  context: context,
  routeSettings: handheldChoiceRoute,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: false,
  backgroundColor: LineupTheme.of(context).elevatedSurface,
  // Preserve the sheet's full width instead of Material 3's default cap.
  constraints: const BoxConstraints(),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .9,
    ),
    child: Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewPaddingOf(context).bottom,
      ),
      child: HandheldChoiceSheet<T>(
        title: title,
        choices: choices,
        selected: selected,
        showSelection: showSelection,
      ),
    ),
  ),
);

class HandheldChoiceSheet<T> extends StatelessWidget {
  const HandheldChoiceSheet({
    required this.title,
    required this.choices,
    this.selected,
    this.showSelection = true,
    super.key,
  });

  final String title;
  final List<HandheldChoice<T>> choices;
  final T? selected;
  final bool showSelection;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final enabled = choices.where((choice) => choice.enabled);
    final initial =
        enabled.where((choice) => choice.value == selected).firstOrNull ??
        enabled.firstOrNull;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            FocusScope.of(context).previousFocus(),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            FocusScope.of(context).nextFocus(),
        const SingleActivator(LogicalKeyboardKey.goBack): () =>
            Navigator.of(context).pop(),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                handheldGutter + 4,
                0,
                handheldGutter,
                8,
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 43,
                    child: Center(
                      child: SizedBox(
                        width: 36,
                        height: 4,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: roles.mutedText,
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.3,
                      child: HandheldWordText(
                        title,
                        style: LineupTypography.title(
                          24,
                          90,
                        ).copyWith(color: roles.primaryText),
                        maxLines: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                // Build the entire focus order, including off-screen selections.
                Column(
                  children: [
                    for (final choice in choices)
                      _HandheldChoiceRow<T>(
                        autofocus: identical(choice, initial),
                        choice: choice,
                        selected: choice.enabled && choice.value == selected,
                        showSelection: showSelection,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HandheldChoiceRow<T> extends StatelessWidget {
  const _HandheldChoiceRow({
    required this.choice,
    required this.autofocus,
    required this.selected,
    required this.showSelection,
  });

  final HandheldChoice<T> choice;
  final bool autofocus;
  final bool selected;
  final bool showSelection;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final color = !choice.enabled
        ? roles.mutedText
        : choice.destructive
        ? Theme.of(context).colorScheme.error
        : roles.primaryText;
    final label = choice.detail == null
        ? choice.label
        : '${choice.label}, ${choice.detail}';
    final extent = _minimumTouchExtent(context, designExtent: 64);
    final choose = choice.enabled
        ? () => Navigator.of(context).pop(choice.value)
        : null;
    return Semantics(
      enabled: choice.enabled,
      label: label,
      selected: selected,
      button: true,
      onTap: choose,
      excludeSemantics: true,
      child: LineupRowSurface(
        selected: false,
        child: InkWell(
          // The row surface draws focus; the theme's ink hides the label.
          focusColor: Colors.transparent,
          autofocus: autofocus,
          canRequestFocus: choice.enabled,
          onFocusChange: (focused) {
            if (focused && autofocus) {
              Scrollable.ensureVisible(
                context,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
              );
            }
          },
          onTap: choose,
          excludeFromSemantics: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: extent),
            child: Padding(
              padding: const EdgeInsets.only(
                left:
                    handheldGutter + 4 - LineupRowSurface.selectionBorderWidth,
                right: handheldGutter + 4,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        choice.labelWidget == null
                            ? HandheldWordText(
                                choice.label,
                                style: _controlStyle(context, color: color),
                              )
                            : DefaultTextStyle.merge(
                                style: _controlStyle(context, color: color),
                                child: choice.labelWidget!,
                              ),
                        if (choice.detail != null)
                          HandheldWordText(
                            choice.detail!,
                            style: LineupTypography.small.copyWith(
                              color: choice.enabled
                                  ? roles.secondaryText
                                  : roles.mutedText,
                              fontSize: 15,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (showSelection && selected)
                    Icon(Icons.check, color: roles.progressFill),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// B5 select field. The current value stays on one line and opens a choice
/// sheet on activation.
class HandheldSelectField<T> extends StatefulWidget {
  const HandheldSelectField({
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.focusNode,
    this.fallbackText = '',
    this.saving = false,
    super.key,
  });

  final String label;
  final T? value;
  final FocusNode? focusNode;
  final String fallbackText;

  /// Temporary Settings lock. Keep keyboard focus until the user navigates.
  final bool saving;
  final List<HandheldChoice<T>> choices;
  final ValueChanged<T>? onChanged;

  @override
  State<HandheldSelectField<T>> createState() => _HandheldSelectFieldState<T>();
}

class _HandheldSelectFieldState<T> extends State<HandheldSelectField<T>> {
  final _ownFocus = FocusNode();
  FocusNode get _focus => widget.focusNode ?? _ownFocus;

  @override
  void dispose() {
    _ownFocus.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (widget.onChanged == null) return;
    final picked = await showHandheldChoiceSheet<T>(
      context,
      title: widget.label,
      choices: widget.choices,
      selected: widget.value,
    );
    if (!mounted || widget.onChanged == null) return;
    _focus.requestFocus();
    if (picked != null &&
        widget.choices.any((item) => item.enabled && item.value == picked)) {
      widget.onChanged!(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final current = widget.choices
        .where((choice) => choice.value == widget.value)
        .firstOrNull;
    final text = current?.label ?? widget.fallbackText;
    final open = widget.onChanged == null ? null : _open;
    final extent = _minimumTouchExtent(context, designExtent: 54);
    return Semantics(
      enabled: open != null,
      label: '${widget.label}, $text',
      button: true,
      excludeSemantics: true,
      onTap: open,
      child: Material(
        color: roles.primarySurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: roles.defaultBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          focusNode: _focus,
          // InkWell drops focus if all callbacks go away during a save.
          canRequestFocus: open != null || widget.saving,
          onTap: widget.saving ? _open : open,
          excludeFromSemantics: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: extent),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      text,
                      style: _controlStyle(
                        context,
                        color: open == null
                            ? roles.mutedText
                            : roles.primaryText,
                      ),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.expand_more, color: roles.secondaryText),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HandheldRadioRow<T> extends StatelessWidget {
  const HandheldRadioRow({
    required this.value,
    required this.selected,
    required this.title,
    this.subtitle,
    this.focusNode,
    this.toggleable = false,
    this.enabled = true,
    super.key,
  });
  final T value;
  final bool selected;
  final String title;
  final String? subtitle;
  final FocusNode? focusNode;
  final bool toggleable;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Material(
      color: selected ? roles.selectedSurface : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected ? roles.progressFill : roles.defaultBorder,
        ),
      ),
      child: RadioListTile<T>(
        value: value,
        focusNode: focusNode,
        enabled: enabled,
        toggleable: toggleable,
        minTileHeight: 64,
        contentPadding: const EdgeInsets.only(left: 4, right: 12),
        title: Text(title),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle!,
                style: TextStyle(color: roles.secondaryText, fontSize: 15),
              ),
      ),
    );
  }
}
