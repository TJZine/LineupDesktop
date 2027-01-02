import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../plex/plex_models.dart';
import 'app_theme.dart';
import 'handheld_text.dart';
import 'lineup_focus.dart';
import 'lineup_scroll_edge_fade.dart';
import 'lineup_canvas.dart';

/// Reserves symmetric, nonoverlapping touch space around an unchanged visual.
/// The layout reservation matters: painting a larger hit box outside a tight
/// parent would neither receive hits reliably nor separate neighboring targets.
/// Wrap exactly one control. The child supplies semantics and activation.
/// [MergeSemantics] gives that single node the reserved touch bounds.
class LineupTouchTarget extends StatelessWidget {
  const LineupTouchTarget({
    required this.child,
    required this.onPressed,
    super.key,
  }) : _header = false;

  // Header measurement and layout use the same whole-canvas-unit budget.
  const LineupTouchTarget.header({
    required this.child,
    required this.onPressed,
    super.key,
  }) : _header = true;

  LineupTouchTarget.button(ButtonStyleButton button, {Key? key})
    : this.header(key: key, child: button, onPressed: button.onPressed);

  LineupTouchTarget.icon(IconButton button, {Key? key})
    : this.header(key: key, child: button, onPressed: button.onPressed);

  // The decorated box and its padding are outside DropdownButton's own
  // recognizer. Forward taps there to the same action as keyboard activation.
  LineupTouchTarget.dropdown({
    required FocusNode focusNode,
    required Widget child,
    bool enabled = true,
    Key? key,
  }) : this.header(
         key: key,
         child: child,
         onPressed: enabled
             ? () {
                 final context = focusNode.context;
                 if (context != null) {
                   Actions.handler(context, const ActivateIntent())?.call();
                 }
               }
             : null,
       );

  // Android can hide the IME while the editor keeps primary focus. Use
  // the same keyboard request as a tap inside the TextField in that case.
  LineupTouchTarget.search({
    required FocusNode focusNode,
    required Widget child,
    bool enabled = true,
    Key? key,
  }) : this.header(
         key: key,
         child: child,
         onPressed: !enabled
             ? null
             : () {
                 final editor = focusNode.context
                     ?.findAncestorStateOfType<EditableTextState>();
                 if (editor != null) {
                   editor.requestKeyboard();
                 } else {
                   focusNode.requestFocus();
                 }
               },
       );

  static double headerExtentOf(BuildContext context) =>
      LineupCanvas.minimumTouchExtentOf(context).ceilToDouble();

  final bool _header;
  final Widget child;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (!DeviceProfile.of(context).isHandheld) return child;
    final extent = _header
        ? headerExtentOf(context)
        : LineupCanvas.minimumTouchExtentOf(context);
    final tooltip = _header && child is IconButton
        ? (child as IconButton).tooltip
        : null;
    final target = LayoutBuilder(
      builder: (context, constraints) => MergeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: extent, minHeight: extent),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: constraints,
                child: tooltip == null
                    ? child
                    : TooltipVisibility(visible: false, child: child),
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return target;
    return Tooltip(message: tooltip, child: target);
  }
}

class LineupCompactControls extends StatelessWidget {
  const LineupCompactControls({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roles = LineupTheme.of(context);
    ButtonStyle style(LineupButtonTier tier) => LineupTheme.buttonStyle(
      roles,
      tier,
      compact: true,
      focusVisible: LineupFocusScope.visible(context),
      handheld: DeviceProfile.of(context).isHandheld,
    );
    return Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(
          style: style(LineupButtonTier.primary),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: style(LineupButtonTier.secondary),
        ),
        textButtonTheme: TextButtonThemeData(
          style: style(LineupButtonTier.text),
        ),
        inputDecorationTheme: LineupTheme.fieldDecoration(
          roles,
          compact: true,
          focusVisible: LineupFocusScope.visible(context),
        ),
      ),
      child: child,
    );
  }
}

class LineupField extends StatelessWidget {
  const LineupField({required this.label, required this.child, super.key});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: LineupTypography.fieldLabel.copyWith(
          color: LineupTheme.of(context).secondaryText,
        ),
      ),
      const SizedBox(height: 8),
      child,
    ],
  );
}

/// Square selection is independent of keyboard focus and hover.
class LineupNavigationRow extends StatelessWidget {
  const LineupNavigationRow({
    required this.selected,
    required this.onPressed,
    required this.child,
    this.focusNode,
    this.autofocus = false,
    this.contentInset,
    super.key,
  });
  final bool selected;
  final VoidCallback? onPressed;
  final Widget child;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Distance from both edges of the row to its content.
  final double? contentInset;
  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Semantics(
      selected: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? roles.selectedSurface : Colors.transparent,
          border: Border(
            left: BorderSide(
              color: selected ? roles.progressFill : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: LineupTouchTarget(
          onPressed: onPressed,
          child: TextButton(
            focusNode: focusNode,
            autofocus: autofocus,
            onPressed: onPressed,
            style:
                LineupTheme.buttonStyle(
                  roles,
                  LineupButtonTier.text,
                  focusVisible: LineupFocusScope.visible(context),
                ).copyWith(
                  shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
                  alignment: Alignment.centerLeft,
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return roles.secondaryText.withValues(alpha: .45);
                    }
                    if (roles.focusTreatment == LineupFocusTreatment.fill &&
                        states.contains(WidgetState.focused)) {
                      return roles.onFocus;
                    }
                    return selected ? roles.primaryText : roles.secondaryText;
                  }),
                  padding: WidgetStatePropertyAll(
                    contentInset == null
                        ? const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          )
                        : EdgeInsets.symmetric(
                            horizontal: contentInset!,
                            vertical: 12,
                          ),
                  ),
                  textStyle: const WidgetStatePropertyAll(
                    LineupTypography.control,
                  ),
                ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class LineupSegmentedControl<T> extends StatelessWidget {
  const LineupSegmentedControl({
    required this.segments,
    required this.selected,
    required this.onSelectionChanged,
    this.expanded = false,
    this.showSelectedIcon = false,
    this.direction = Axis.horizontal,
    this.multiSelectionEnabled = false,
    this.emptySelectionAllowed = false,
    super.key,
  });
  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;
  final bool expanded;
  final bool showSelectedIcon;
  final Axis direction;
  final bool multiSelectionEnabled;
  final bool emptySelectionAllowed;
  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final visible = LineupFocusScope.visible(context);
    final ringFocus = roles.focusTreatment == LineupFocusTreatment.ring;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        border: Border.all(color: roles.defaultBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SegmentedButton<T>(
        segments: segments,
        selected: selected,
        direction: direction,
        multiSelectionEnabled: multiSelectionEnabled,
        emptySelectionAllowed: emptySelectionAllowed,
        showSelectedIcon: showSelectedIcon,
        onSelectionChanged: onSelectionChanged,
        expandedInsets: expanded && direction == Axis.horizontal
            ? EdgeInsets.zero
            : null,
        style: LineupTheme.segmentedStyle(roles, focusVisible: visible).copyWith(
          // This control already has an outer frame. Desktop keeps its
          // borderless segments and hover wash; TV retains shared fill focus.
          side: ringFocus
              ? WidgetStateProperty.resolveWith(
                  (states) => visible && states.contains(WidgetState.focused)
                      ? BorderSide(
                          color: roles.focusBorder,
                          width: roles.focusBorderWidth,
                        )
                      : BorderSide.none,
                )
              : null,
          backgroundColor: ringFocus
              ? WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? roles.selectedSurface
                      : states.contains(WidgetState.hovered)
                      ? roles.primaryText.withValues(alpha: .08)
                      : Colors.transparent,
                )
              : null,
          minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          textStyle: WidgetStateProperty.resolveWith(
            (states) => LineupTypography.control.copyWith(
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w600
                  : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class LineupConnectionStatus extends StatelessWidget {
  const LineupConnectionStatus({required this.connection, super.key});
  final PlexConnection? connection;
  static bool hasWarning(PlexConnection? connection) =>
      plexConnectionHasWarning(connection);
  static String description(PlexConnection? connection) =>
      plexConnectionDescription(connection);

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasWarning(connection)) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: roles.progressFill,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            description(connection),
            style: LineupTypography.body.copyWith(color: roles.secondaryText),
          ),
        ),
      ],
    );
  }
}

class LineupProfileAvatar extends StatelessWidget {
  const LineupProfileAvatar({
    required this.name,
    required this.identity,
    this.photo,
    this.size = 64,
    this.locked = false,
    super.key,
  });
  final String name;
  final String identity;
  final ImageProvider? photo;
  final double size;
  final bool locked;
  static const _tones = [
    Color(0xFFB98960),
    Color(0xFFC5A275),
    Color(0xFF9E735A),
    Color(0xFFB47B68),
    Color(0xFFA98D65),
    Color(0xFFC39B85),
  ];
  @override
  Widget build(BuildContext context) {
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? '?'
        : words
              .take(2)
              .map((word) => word.characters.first.toUpperCase())
              .join();
    final hash = identity.codeUnits.fold(
      0,
      (value, unit) => (value * 31 + unit) & 0x7fffffff,
    );
    final initialSize =
        DeviceProfile.of(context).isHandheld && size * .32 < 13.5
        ? 13.5
        : size * .32;
    final avatar = ClipOval(
      child: ColoredBox(
        color: _tones[hash % _tones.length],
        child: photo == null
            ? Center(
                child: Text(
                  initials,
                  style: LineupTypography.control.copyWith(
                    fontSize: initialSize,
                    color: const Color(0xFF20150F),
                  ),
                ),
              )
            : Image(
                image: photo!,
                fit: BoxFit.cover,
                errorBuilder: (_, error, stack) => Center(
                  child: Text(
                    initials,
                    style: LineupTypography.control.copyWith(
                      fontSize: initialSize,
                      color: const Color(0xFF20150F),
                    ),
                  ),
                ),
              ),
      ),
    );
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: avatar),
          if (locked)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: size * .3,
                height: size * .3,
                decoration: BoxDecoration(
                  color: LineupTheme.of(context).elevatedSurface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: LineupTheme.of(context).defaultBorder,
                  ),
                ),
                child: Semantics(
                  label: 'Profile lock',
                  child: Icon(
                    Icons.lock,
                    size: size * .17,
                    color: LineupTheme.of(context).primaryText,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Widget lineupArrowButton({
  Key? key,
  required IconData icon,
  required VoidCallback? onPressed,
  String? tooltip,
  FocusNode? focusNode,
}) => LineupTouchTarget(
  onPressed: onPressed,
  child: IconButton(
    key: key,
    onPressed: onPressed,
    tooltip: tooltip,
    focusNode: focusNode,
    icon: Icon(icon, semanticLabel: tooltip),
  ),
);

/// Toggleable's focus highlight can stay suppressed in Android touch mode even
/// while D-pad focus is real. Observe descendant focus at the row boundary.
/// Desktop keeps the original control subtree without a new surface.
class LineupToggleSurface extends StatelessWidget {
  const LineupToggleSurface({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => DeviceProfile.of(context).isTv
      ? LineupRowSurface(selected: false, child: child)
      : child;
}

/// Reveals a row's complete context while its child retains focus ownership.
/// This observer adds no paint or traversal target.
class LineupFocusReveal extends StatefulWidget {
  const LineupFocusReveal({
    required this.child,
    this.scaleOnFocus = false,
    this.onFocusChange,
    super.key,
  });

  final Widget child;
  final bool scaleOnFocus;
  final ValueChanged<bool>? onFocusChange;

  /// Rechecks the enclosing row when its focused control moves during layout.
  static void revealFocusedRowAfterLayout(BuildContext descendant) {
    descendant
        .findAncestorStateOfType<_LineupFocusRevealState>()
        ?._revealAfterLayout();
  }

  @override
  State<LineupFocusReveal> createState() => _LineupFocusRevealState();
}

class _LineupFocusRevealState extends State<LineupFocusReveal> {
  bool _focused = false;

  void _focusChanged(bool value) {
    _focused = value;
    widget.onFocusChange?.call(value);
    if (value &&
        (DeviceProfile.of(context).isTv ||
            LineupScrollEdgeFade.clearanceOf(context) > 0)) {
      _revealAfterLayout();
    }
  }

  void _revealAfterLayout() {
    if (!_focused) return;
    final isTv = DeviceProfile.of(context).isTv;
    // Traversal reveals the child control. Also reveal the whole context,
    // including any card expansion and optional outer focus frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_focused ||
          (!isTv && !LineupFocusScope.visible(context))) {
        return;
      }
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final roles = LineupTheme.of(context);
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final expansion = widget.scaleOnFocus && !reduceMotion ? .03 : 0.0;
      final clearance = roles.largeFocusIndicators
          ? LineupFocusFrame.contentClearance
          : 0.0;
      box.showOnScreen(
        rect: Rect.fromLTRB(
          -box.size.width * expansion - clearance,
          -box.size.height * expansion - clearance,
          box.size.width * (1 + expansion) + clearance,
          box.size.height * (1 + expansion) +
              clearance +
              LineupScrollEdgeFade.clearanceOf(context),
        ),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: _focusChanged,
    child: widget.child,
  );
}

/// Reuses the child's real focus/traversal, with independent selection and focus.
class LineupRowSurface extends StatefulWidget {
  static const selectionBorderWidth = 3.0;

  const LineupRowSurface({
    required this.selected,
    required this.child,
    this.focused = false,
    this.scaleOnFocus = false,
    this.fillNode,
    this.inset = true,
    super.key,
  }) : assert(inset || !selected);
  final bool selected;
  final bool focused;
  final bool scaleOnFocus;

  /// The row's own focus node, where a control inside the row shows its own
  /// focus fill. While that control has the focus, the row takes the resting
  /// treatment, so that one thing looks focused.
  final FocusNode? fillNode;

  /// Whether the child leaves room for the selection border. Without it the
  /// surface moves nothing in a row that is never selected.
  final bool inset;
  final Widget child;
  @override
  State<LineupRowSurface> createState() => _LineupRowSurfaceState();
}

class _LineupRowSurfaceState extends State<LineupRowSurface> {
  bool _focused = false;
  bool _hovered = false;

  void _focusChanged(bool value) {
    setState(() => _focused = value);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([?widget.fillNode]),
    builder: (context, _) => _surface(context),
  );

  Widget _surface(BuildContext context) {
    final roles = LineupTheme.of(context);
    final focused = LineupFocusScope.visible(
      context,
      _focused || widget.focused,
    );
    final fills = focused && roles.focusTreatment == LineupFocusTreatment.fill;
    final focusFill = fills && (widget.fillNode?.hasPrimaryFocus ?? true);
    final focusRing =
        focused && roles.focusTreatment == LineupFocusTreatment.ring;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scale = widget.scaleOnFocus && focusFill && !reduceMotion
        ? 1.06
        : 1.0;
    final material = Material(
      type: MaterialType.transparency,
      child: widget.child,
    );
    final content = roles.focusTreatment == LineupFocusTreatment.fill
        ? LineupFocusInk(
            focused: focusFill,
            child: LineupFocusFrame(focused: focusFill, child: material),
          )
        : material;
    return LineupFocusReveal(
      scaleOnFocus: widget.scaleOnFocus,
      onFocusChange: _focusChanged,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: widget.scaleOnFocus
            ? AnimatedScale(
                scale: scale,
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                child: _rowSurfaceContainer(
                  roles: roles,
                  focusFill: focusFill,
                  focusRing: focusRing,
                  resting: fills && !focusFill,
                  selected: widget.selected,
                  hovered: _hovered,
                  inset: widget.inset,
                  child: content,
                ),
              )
            : _rowSurfaceContainer(
                roles: roles,
                focusFill: focusFill,
                focusRing: focusRing,
                resting: fills && !focusFill,
                selected: widget.selected,
                hovered: _hovered,
                inset: widget.inset,
                child: content,
              ),
      ),
    );
  }
}

Widget _rowSurfaceContainer({
  required LineupThemeRoles roles,
  required bool focusFill,
  required bool focusRing,
  required bool selected,
  required bool hovered,
  required bool inset,
  required Widget child,
  bool resting = false,
}) => Container(
  decoration: BoxDecoration(
    color: focusFill
        ? roles.focusedSurface
        : resting
        ? roles.elevatedSurface
        : selected
        ? roles.selectedSurface
        : hovered
        ? roles.primaryText.withValues(alpha: .08)
        : Colors.transparent,
    border: inset
        ? Border(
            left: BorderSide(
              color: selected ? roles.progressFill : Colors.transparent,
              width: LineupRowSurface.selectionBorderWidth,
            ),
          )
        : null,
  ),
  foregroundDecoration: BoxDecoration(
    border: Border.all(
      color: focusRing ? roles.focusBorder : Colors.transparent,
      width: focusRing ? roles.focusBorderWidth : 0,
    ),
  ),
  child: child,
);

class LineupTab extends StatelessWidget {
  const LineupTab({
    required this.label,
    required this.count,
    required this.selected,
    required this.onPressed,
    super.key,
  });
  final String label;
  final int count;
  final bool selected;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Semantics(
      selected: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? roles.progressFill : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: LineupCompactControls(
          child: TextButton(
            onPressed: onPressed,
            child: Builder(
              builder: (context) {
                final roles = LineupTheme.of(context);
                final handheld = DeviceProfile.of(context).isHandheld;
                final suffix = ' · $count';
                return Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: label,
                        style: LineupTypography.control.copyWith(
                          color: selected
                              ? roles.primaryText
                              : roles.secondaryText,
                        ),
                      ),
                      TextSpan(
                        text: handheld
                            ? suffix.replaceAll(' ', '\u00a0')
                            : suffix,
                        semanticsLabel: handheld ? suffix : null,
                        style: LineupTypography.control.copyWith(
                          color: roles.mutedText,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class LineupDropdownMenuRow extends StatelessWidget {
  static const contentPadding = EdgeInsets.symmetric(
    horizontal: 12,
    vertical: 8,
  );

  const LineupDropdownMenuRow({
    required this.selected,
    required this.child,
    this.menuTheme,
    super.key,
  }) : _menuInset = 0;

  const LineupDropdownMenuRow._dropdownButton({
    required this.selected,
    required this.child,
    this.menuTheme,
  }) : _menuInset = 16;

  final bool selected;
  final Widget child;
  final ThemeData? menuTheme;
  final double _menuInset;
  @override
  Widget build(BuildContext context) {
    Widget row(BuildContext context) {
      Widget surface(double inset) => LineupRowSurface(
        selected: selected,
        focused: Focus.maybeOf(context)?.hasFocus ?? false,
        child: Padding(
          padding: contentPadding.add(EdgeInsets.symmetric(horizontal: inset)),
          child: selected
              ? SizedBox(width: double.infinity, child: child)
              : child,
        ),
      );
      if (!selected || _menuInset == 0) return surface(0);
      // DropdownButton insets each item by 16 px. Extend the selected surface
      // into that space while preserving the content alignment of every row.
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth + 2 * _menuInset;
          return OverflowBox(
            minWidth: width,
            maxWidth: width,
            fit: OverflowBoxFit.deferToChild,
            child: surface(_menuInset),
          );
        },
      );
    }

    return menuTheme == null
        ? row(context)
        : Theme(
            data: menuTheme!,
            child: Builder(builder: row),
          );
  }
}

List<DropdownMenuItem<T>> lineupMenuItems<T>(
  List<DropdownMenuItem<T>>? items,
  T? selected, {
  ThemeData? menuTheme,
  double minimumHeight = 0,
}) => [
  // A focused trigger may have a local ink theme. Its popup rows need the
  // caller's base theme before applying their own independent focus ink.
  for (final item in items ?? <DropdownMenuItem<T>>[])
    DropdownMenuItem<T>(
      value: item.value,
      enabled: item.enabled,
      onTap: item.onTap,
      child: LineupDropdownMenuRow._dropdownButton(
        selected: item.value == selected,
        menuTheme: menuTheme,
        child: minimumHeight == 0
            ? item.child
            : ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      minimumHeight -
                      LineupDropdownMenuRow.contentPadding.vertical,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  child: item.child,
                ),
              ),
      ),
    ),
];

Widget lineupDropdownField<T>({
  required BuildContext context,
  required List<DropdownMenuItem<T>>? items,
  required ValueChanged<T?>? onChanged,
  List<Widget>? selectedItemChildren,
  Key? key,
  T? initialValue,
  bool isExpanded = true,
  bool isDense = true,
  double iconSize = 20,
  double? itemHeight = kMinInteractiveDimension,
  Widget? icon,
  TextStyle? style,
  InputDecoration decoration = const InputDecoration(),
  FormFieldValidator<T>? validator,
  FocusNode? focusNode,
  bool autofocus = false,
}) => _LineupDropdownField<T>(
  // Capture popup colors before the trigger inherits the row's focus ink.
  menuTheme: Theme.of(context),
  dropdownColor: LineupTheme.of(context).elevatedSurface,
  fieldKey: key,
  items: items,
  onChanged: onChanged,
  selectedItemChildren: selectedItemChildren,
  initialValue: initialValue,
  isExpanded: isExpanded,
  isDense: isDense,
  iconSize: iconSize,
  itemHeight: itemHeight,
  icon: icon,
  style: style,
  decoration: decoration,
  validator: validator,
  focusNode: focusNode,
  autofocus: autofocus,
);

class _LineupDropdownField<T> extends StatefulWidget {
  const _LineupDropdownField({
    required this.menuTheme,
    required this.dropdownColor,
    required this.fieldKey,
    required this.items,
    required this.onChanged,
    required this.selectedItemChildren,
    required this.initialValue,
    required this.isExpanded,
    required this.isDense,
    required this.iconSize,
    required this.itemHeight,
    required this.icon,
    required this.style,
    required this.decoration,
    required this.validator,
    required this.focusNode,
    required this.autofocus,
  });

  final ThemeData menuTheme;
  final Color dropdownColor;
  final Key? fieldKey;
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final List<Widget>? selectedItemChildren;
  final T? initialValue;
  final bool isExpanded;
  final bool isDense;
  final double iconSize;
  final double? itemHeight;
  final Widget? icon;
  final TextStyle? style;
  final InputDecoration decoration;
  final FormFieldValidator<T>? validator;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<_LineupDropdownField<T>> createState() =>
      _LineupDropdownFieldState<T>();
}

class _LineupDropdownFieldState<T> extends State<_LineupDropdownField<T>> {
  FormFieldState<T>? _fieldState;
  bool _reconciliationScheduled = false;
  bool _reconciling = false;

  void _selected(T? value) {
    if (_reconciling) return;
    widget.onChanged?.call(value);
    if (_reconciliationScheduled) return;
    _reconciliationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reconciliationScheduled = false;
      final field = _fieldState;
      if (!mounted ||
          field == null ||
          !field.mounted ||
          field.value == widget.initialValue) {
        return;
      }
      // The owner can reject a selection without changing initialValue.
      // Reset restores its value and also calls onChanged.
      _reconciling = true;
      try {
        field.reset();
      } finally {
        _reconciling = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tv = DeviceProfile.of(context).isTv;
    Widget field(BuildContext context) {
      final roles = LineupTheme.of(context);
      return DropdownButtonFormField<T>(
        key: widget.fieldKey,
        initialValue: widget.initialValue,
        onChanged: widget.onChanged == null ? null : _selected,
        items: lineupMenuItems(
          widget.items,
          widget.initialValue,
          menuTheme: tv ? widget.menuTheme : null,
        ),
        selectedItemBuilder: (context) {
          _fieldState = context.findAncestorStateOfType<FormFieldState<T>>();
          return widget.selectedItemChildren ??
              (widget.items ?? <DropdownMenuItem<T>>[])
                  .map((item) => item.child)
                  .toList();
        },
        dropdownColor: widget.dropdownColor,
        borderRadius: BorderRadius.circular(8),
        isExpanded: widget.isExpanded,
        isDense: widget.isDense,
        iconSize: widget.iconSize,
        itemHeight: widget.itemHeight,
        icon:
            widget.icon ??
            Icon(
              Icons.keyboard_arrow_down,
              // On tablets a disabled arrow takes the color of its text.
              color:
                  widget.onChanged == null &&
                      DeviceProfile.of(context).isHandheld
                  ? Theme.of(context).disabledColor
                  : null,
            ),
        style: tv
            ? (widget.style ?? LineupTypography.control).copyWith(
                color: widget.onChanged == null
                    ? roles.mutedText
                    : roles.primaryText,
              )
            : widget.style ?? LineupTypography.control,
        iconEnabledColor: tv ? roles.secondaryText : null,
        iconDisabledColor: tv ? roles.mutedText : null,
        decoration: widget.decoration,
        validator: widget.validator,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
      );
    }

    if (!tv) return field(context);
    return _LineupDropdownFocus(
      enabled: widget.onChanged != null,
      builder: field,
    );
  }
}

class _LineupDropdownFocus extends StatefulWidget {
  const _LineupDropdownFocus({required this.enabled, required this.builder});
  final bool enabled;
  final WidgetBuilder builder;
  @override
  State<_LineupDropdownFocus> createState() => _LineupDropdownFocusState();
}

class _LineupDropdownFocusState extends State<_LineupDropdownFocus> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    final focused =
        widget.enabled && LineupFocusScope.visible(context, _focused);
    // Capture the surface before applying inset ink roles.
    final surface = LineupTheme.of(context).focusedSurface;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) => setState(() => _focused = value),
      child: LineupFocusFrame(
        focused: focused,
        child: LineupFocusInk(
          focused: focused,
          child: Builder(
            builder: (context) => Theme(
              data: Theme.of(context).copyWith(
                inputDecorationTheme: Theme.of(context).inputDecorationTheme
                    .copyWith(fillColor: focused ? surface : null),
              ),
              child: Builder(builder: widget.builder),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dropdown trigger uses the same inset field and keyboard ring as text inputs.
class LineupDropdownBox extends StatefulWidget {
  static const borderWidth = 1.0;
  static EdgeInsets contentPadding({bool compact = false}) =>
      EdgeInsets.symmetric(horizontal: compact ? 14 : 18);
  const LineupDropdownBox({
    required this.child,
    required this.enabled,
    this.compact = false,
    this.insetFocusRing = false,
    super.key,
  });
  final Widget child;
  final bool enabled;
  final bool compact;

  /// Paint the thicker ring over the inside edge so the layout border
  /// always contributes [borderWidth] on each side.
  final bool insetFocusRing;
  @override
  State<LineupDropdownBox> createState() => _LineupDropdownBoxState();
}

class _LineupDropdownBoxState extends State<LineupDropdownBox> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final visible =
        widget.enabled && LineupFocusScope.visible(context, _focused);
    final focusFill =
        visible && roles.focusTreatment == LineupFocusTreatment.fill;
    final focusRing =
        visible && roles.focusTreatment == LineupFocusTreatment.ring;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) => setState(() => _focused = value),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        constraints: BoxConstraints(minHeight: widget.compact ? 44 : 56),
        padding: LineupDropdownBox.contentPadding(compact: widget.compact),
        foregroundDecoration: widget.insetFocusRing
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: focusRing ? roles.focusBorder : Colors.transparent,
                  width: roles.focusBorderWidth,
                ),
              )
            : null,
        decoration: BoxDecoration(
          color: focusFill ? roles.focusedSurface : roles.onFocus,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: focusRing
                ? roles.focusBorder
                : widget.enabled
                ? roles.defaultBorder
                : roles.defaultBorder.withValues(alpha: .5),
            width: focusRing && !widget.insetFocusRing
                ? roles.focusBorderWidth
                : LineupDropdownBox.borderWidth,
          ),
        ),
        child: LineupFocusFrame(
          focused: focusFill,
          child: LineupFocusInk(
            focused: focusFill,
            child: Material(
              type: MaterialType.transparency,
              child: Builder(builder: (context) => widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

class LineupFieldButton extends StatelessWidget {
  const LineupFieldButton({
    required this.label,
    required this.value,
    required this.onPressed,
    this.focusNode,
    super.key,
  });
  final String label;
  final String value;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: true,
      value: value,
      enabled: onPressed != null,
      child: LineupField(
        label: label,
        child: LineupDropdownBox(
          enabled: onPressed != null,
          child: Builder(
            builder: (context) {
              final roles = LineupTheme.of(context);
              return InkWell(
                focusNode: focusNode,
                onTap: onPressed,
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  children: [
                    Expanded(
                      child: ExcludeSemantics(
                        child: FactsText(
                          value,
                          style: LineupTypography.control.copyWith(
                            color: onPressed == null
                                ? roles.mutedText
                                : roles.primaryText,
                          ),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down,
                      size: 20,
                      color: onPressed == null ? roles.mutedText : null,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

class LineupInlineLink extends StatelessWidget {
  const LineupInlineLink({
    required this.onPressed,
    required this.child,
    this.focusNode,
    this.autofocus = false,
    this.horizontalPadding,
    super.key,
  });
  final double? horizontalPadding;
  final VoidCallback? onPressed;
  final Widget child;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => LineupTouchTarget(
    onPressed: onPressed,
    child: TextButton(
      onPressed: onPressed,
      focusNode: focusNode,
      autofocus: autofocus,
      style:
          LineupTheme.buttonStyle(
            LineupTheme.of(context),
            LineupButtonTier.link,
            compact: true,
            focusVisible: LineupFocusScope.visible(context),
          ).copyWith(
            padding: horizontalPadding == null
                ? null
                : WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: horizontalPadding!),
                  ),
          ),
      child: child,
    ),
  );
}

/// The named link above a page title. On desktop its text starts at the page
/// edge, and the hover and focus shape extends past that edge.
class LineupBackLink extends StatelessWidget {
  const LineupBackLink({
    required this.onPressed,
    required this.child,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final FocusNode? focusNode;
  final bool autofocus;

  static bool _aligns(BuildContext context) =>
      DeviceProfile.of(context).formFactor == FormFactor.desktop;

  static double _inset(BuildContext context) => LineupTheme.buttonStyle(
    LineupTheme.of(context),
    LineupButtonTier.link,
    compact: true,
  ).padding!.resolve(const {})!.resolve(Directionality.of(context)).left;

  /// The clip for a scroll view that holds a back link. Pair it with
  /// [clipSides], which still clips the scroll view's top and bottom.
  static Clip scrollClip(BuildContext context) =>
      _aligns(context) ? Clip.none : Clip.hardEdge;

  static Widget clipSides(BuildContext context, {required Widget child}) =>
      _aligns(context)
      ? ClipRect(clipper: _SideOutsetClipper(_inset(context)), child: child)
      : child;

  @override
  Widget build(BuildContext context) {
    final link = LineupInlineLink(
      onPressed: onPressed,
      focusNode: focusNode,
      autofocus: autofocus,
      child: child,
    );
    return _aligns(context)
        ? Transform.translate(offset: Offset(-_inset(context), 0), child: link)
        : link;
  }
}

class _SideOutsetClipper extends CustomClipper<Rect> {
  const _SideOutsetClipper(this.outset);
  final double outset;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-outset, 0, size.width + outset, size.height);

  @override
  bool shouldReclip(_SideOutsetClipper oldClipper) =>
      oldClipper.outset != outset;
}

class LineupDestructiveButton extends StatelessWidget {
  const LineupDestructiveButton({
    required this.onPressed,
    required this.child,
    super.key,
  });
  final VoidCallback? onPressed;
  final Widget child;
  @override
  Widget build(BuildContext context) => FilledButton(
    style: LineupTheme.buttonStyle(
      LineupTheme.of(context),
      LineupButtonTier.destructive,
      focusVisible: LineupFocusScope.visible(context),
      handheld: DeviceProfile.of(context).isHandheld,
    ),
    onPressed: onPressed,
    child: child,
  );
}
