import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'focus_ink.dart';
import 'lineup_scroll_edge_fade.dart';
import '../platform/device_profile.dart';

export 'focus_ink.dart';

/// D14 aliases belong to the explicit TV capability, including injected TV
/// surfaces on desktop hosts. Share that policy between command routing and
/// focus modality; ordinary desktop Application/Menu keys remain untouched.
LogicalKeyboardKey? tvRemoteKeyAlias(
  LogicalKeyboardKey key, {
  required bool enabled,
}) {
  if (!enabled) return null;
  return switch (key) {
    LogicalKeyboardKey.channelUp => LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.channelDown => LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.guide => LogicalKeyboardKey.f2,
    LogicalKeyboardKey.info => LogicalKeyboardKey.keyI,
    // Guide checks this alias alongside the raw Menu key. The Player handles
    // the raw key before aliasing, and the shell handles Menu on other screens.
    LogicalKeyboardKey.contextMenu => LogicalKeyboardKey.keyI,
    _ => null,
  };
}

/// Paint modality is separate from focus ownership. Pointer input never unfocuses.
///
/// This scope shows rings for navigation keys only. Player and shell separately
/// observe every key-down/repeat for focus restoration and overlay timeout policy.
/// Their resets are intentional (b86693d9): Player hover returns to pointer mode
/// and calls handlePointerActivity independently; shell pointer-down returns to
/// pointer mode. Do not substitute ring visibility for actual input modality.
class LineupFocusScope extends StatefulWidget {
  const LineupFocusScope({required this.child, super.key});
  final Widget child;

  static bool visible(BuildContext context, [bool focused = true]) =>
      focused && (_FocusVisibility.maybeOf(context)?.visible ?? true);

  /// A pending row move yields to the user's next navigation. Focus history
  /// alone cannot tell a new key from an automatically restored control.
  static int navigationGenerationOf(BuildContext context) =>
      context
          .findAncestorStateOfType<_LineupFocusScopeState>()
          ?._navigationGeneration ??
      0;

  /// Reveal a row that moved in layout without an arrow traversal.
  static void revealMovedRow(BuildContext row) {
    if (!visible(row)) return;
    _ArrowReveal._show(row, _ArrowReveal._scrollsAround(row));
  }

  /// Moves the focus from [node] as an arrow key does, for a control that
  /// handles its arrows itself.
  static void moveFocus(
    BuildContext context,
    FocusNode node,
    TraversalDirection direction,
  ) {
    final scope = context.findAncestorStateOfType<_LineupFocusScopeState>();
    if (scope != null && DeviceProfile.of(context).isTv) {
      scope._reveal.move(node, direction);
    } else {
      node.focusInDirection(direction);
    }
  }

  /// Ends the held press: until its key is released, its repeats do nothing.
  ///
  /// For a button that gets a new meaning in place, such as one that opens and
  /// closes something. It is still the control the key was pressed on, so the
  /// scope can't tell its repeats from those of a stepper.
  static void endHeldPress(BuildContext context) => context
      .findAncestorStateOfType<_LineupFocusScopeState>()
      ?._heldActivations
      .updateAll((_, _) => null);

  @override
  State<LineupFocusScope> createState() => _LineupFocusScopeState();
}

class _LineupFocusScopeState extends State<LineupFocusScope> {
  bool _visible = false;
  bool _initialized = false;
  int _navigationGeneration = 0;
  late final _reveal = _ArrowReveal(() => mounted && _visible);
  late final _arrowActions = <Type, Action<Intent>>{
    DirectionalFocusIntent: _ArrowAction(_reveal),
  };
  static final _navigationKeys = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.select,
  };

  /// The keys of the app's default activation shortcuts, which repeat.
  static final _activationKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };

  /// The control that each held activation key was pressed on, or null once its
  /// press has ended.
  final _heldActivations = <PhysicalKeyboardKey, FocusNode?>{};

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _visible = DeviceProfile.of(context).isTv;
      _initialized = true;
    }
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyUpEvent &&
        (_navigationKeys.contains(event.logicalKey) ||
            tvRemoteKeyAlias(
                  event.logicalKey,
                  enabled: DeviceProfile.of(context).isTv,
                ) !=
                null)) {
      _setVisible(true);
    }
    return false;
  }

  /// A held activation key belongs to the control it was pressed on until it is
  /// released. Its repeats never act on a control that the focus moved to.
  ///
  /// Runs before any control sees the key, so the focus is still where it was
  /// at the press.
  KeyEventResult _onEarlyKey(KeyEvent event) {
    if (event is KeyDownEvent ||
        (event is KeyRepeatEvent &&
            !_activationKeys.contains(event.logicalKey))) {
      _navigationGeneration++;
    }
    final key = event.physicalKey;
    final focus = FocusManager.instance.primaryFocus;
    if (event is KeyRepeatEvent) {
      // A press from before the app had the focus has no owner to protect.
      return !_heldActivations.containsKey(key) ||
              identical(_heldActivations[key], focus)
          ? KeyEventResult.ignored
          : KeyEventResult.handled;
    }
    _heldActivations.remove(key);
    if (event is KeyDownEvent &&
        focus != null &&
        _activationKeys.contains(event.logicalKey)) {
      _heldActivations[key] = focus;
    }
    return KeyEventResult.ignored;
  }

  void _setVisible(bool value) {
    if (!value) _reveal.stop();
    if (mounted && _visible != value) setState(() => _visible = value);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
    _reveal.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _setVisible(false),
    onPointerMove: (_) => _setVisible(false),
    child: MouseRegion(
      onHover: (_) => _setVisible(false),
      child: _FocusVisibility(
        visible: _visible,
        child: LineupFocusTheme(
          data: Theme.of(context),
          child: DeviceProfile.of(context).isTv
              ? Actions(actions: _arrowActions, child: widget.child)
              : widget.child,
        ),
      ),
    ),
  );
}

class _ArrowAction extends DirectionalFocusAction {
  _ArrowAction(this._reveal);
  final _ArrowReveal _reveal;

  @override
  void invoke(DirectionalFocusIntent intent) =>
      _reveal.move(FocusManager.instance.primaryFocus!, intent.direction);
}

/// Keeps the control that an arrow key reached whole in view on TV.
///
/// Flutter scrolls only in the direction of the key: after Right or Down it
/// leaves a control above the view where it is, after Left or Up one below it.
class _ArrowReveal {
  _ArrowReveal(this._active);
  final bool Function() _active;

  /// The control to show, until it is shown or the focus or the pointer leaves
  /// it. Every reveal is a new object, also when the focus comes back.
  _Reveal? _pending;

  void stop() {
    final reveal = _pending;
    if (reveal == null) return;
    _pending = null;
    reveal.stopWaiting?.call();
    FocusManager.instance.removeListener(_focusChanged);
  }

  void _focusChanged() {
    if (_pending?.node.hasPrimaryFocus == false) stop();
  }

  void move(FocusNode from, TraversalDirection direction) {
    final before = FocusManager.instance.primaryFocus;
    if (!from.focusInDirection(direction)) return;
    // The focus manager applies the move in a microtask queued before this.
    scheduleMicrotask(() {
      final node = FocusManager.instance.primaryFocus;
      if (node == null || node is FocusScopeNode || node == before) return;
      stop();
      final reveal = _pending = _Reveal(node);
      FocusManager.instance.addListener(_focusChanged);
      _afterLayout(reveal);
    });
  }

  bool _isPending(_Reveal reveal) =>
      identical(_pending, reveal) &&
      _active() &&
      reveal.node.hasPrimaryFocus &&
      reveal.node.context?.mounted == true;

  void _afterLayout(_Reveal reveal) => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (!_isPending(reveal)) return;
      final scrolls = _scrollsAround(reveal.node.context!);
      if (scrolls.isEmpty) return stop();
      final offsets = [for (final scroll in scrolls) scroll.pixels];
      // A row that reveals itself starts in this same frame. It goes first.
      scheduleMicrotask(() {
        if (!_isPending(reveal)) return;
        for (final (index, scroll) in scrolls.indexed) {
          if (scroll.isScrollingNotifier.value) return _wait(reveal, scroll);
          if (scroll.pixels != offsets[index]) return _afterLayout(reveal);
        }
        stop();
        _show(reveal.node.context!, scrolls);
      });
    })
    ..ensureVisualUpdate();

  void _wait(_Reveal reveal, ScrollPosition scroll) {
    final scrolling = scroll.isScrollingNotifier;
    void changed() {
      if (scrolling.value) return;
      scrolling.removeListener(changed);
      reveal.stopWaiting = null;
      if (_isPending(reveal)) _afterLayout(reveal);
    }

    scrolling.addListener(changed);
    reveal.stopWaiting = () => scrolling.removeListener(changed);
  }

  static List<ScrollPosition> _scrollsAround(BuildContext context) {
    final scrolls = <ScrollPosition>[];
    context.visitAncestorElements((element) {
      if (element case StatefulElement(:final ScrollableState state)) {
        if (state.position.hasViewportDimension) scrolls.add(state.position);
      }
      return true;
    });
    return scrolls;
  }

  static void _show(BuildContext context, List<ScrollPosition> scrolls) {
    final control = context.findRenderObject();
    if (control is! RenderBox || !control.attached || !control.hasSize) return;
    var room = Size.infinite;
    for (final scroll in scrolls) {
      room = scroll.axis == Axis.vertical
          ? Size(room.width, math.min(room.height, scroll.viewportDimension))
          : Size(math.min(room.width, scroll.viewportDimension), room.height);
    }
    bool fits(Size size) =>
        size.width <= room.width && size.height <= room.height;
    // A control can be whole in view while the fill around it isn't.
    var box = control;
    context.visitAncestorElements((element) {
      if (element.widget is Scrollable) return false;
      if (element.widget case LineupFocusFrame(focused: true)) {
        if (element.findRenderObject() case final RenderBox frame
            when frame.hasSize && fits(frame.size)) {
          box = frame;
        }
      }
      return true;
    });
    final frame = LineupTheme.of(context).largeFocusIndicators
        ? LineupFocusFrame.contentClearance
        : 0.0;
    var rect = (Offset.zero & box.size).inflate(frame);
    rect = Rect.fromLTRB(
      rect.left,
      rect.top,
      rect.right,
      rect.bottom + LineupScrollEdgeFade.clearanceOf(context),
    );
    if (!fits(rect.size)) rect = Offset.zero & box.size;
    // A control larger than the view shows from its start.
    box.showOnScreen(
      rect:
          rect.topLeft &
          Size(
            math.min(rect.width, room.width),
            math.min(rect.height, room.height),
          ),
    );
  }
}

class _Reveal {
  _Reveal(this.node);
  final FocusNode node;

  /// Removes the listener on a scroll view that still moves.
  VoidCallback? stopWaiting;
}

/// Applies the current modality to a palette without introducing another
/// keyboard handler or resetting focus when a preview palette changes.
class LineupFocusTheme extends StatelessWidget {
  const LineupFocusTheme({required this.data, required this.child, super.key});
  final ThemeData data;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final visible = LineupFocusScope.visible(context);
    final roles = data.extension<LineupThemeRoles>() ?? LineupTheme.of(context);
    final handheld = DeviceProfile.of(context).isHandheld;
    ButtonStyle style(LineupButtonTier tier) => LineupTheme.buttonStyle(
      roles,
      tier,
      focusVisible: visible,
      handheld: handheld,
    );
    final segmented = data.segmentedButtonTheme.style?.copyWith(
      side: WidgetStateProperty.resolveWith((states) {
        final focused = visible && states.contains(WidgetState.focused);
        if (!focused) return BorderSide(color: roles.defaultBorder, width: 1);
        if (roles.focusTreatment == LineupFocusTreatment.fill) {
          return roles.largeFocusIndicators
              ? BorderSide(color: roles.focusBorder, width: 3)
              : BorderSide.none;
        }
        return BorderSide(
          color: roles.focusBorder,
          width: roles.focusBorderWidth,
        );
      }),
    );
    return Theme(
      data: data.copyWith(
        focusColor: visible
            ? roles.focusTreatment == LineupFocusTreatment.fill
                  ? Colors.transparent
                  : roles.focusBorder.withValues(alpha: .08)
            : Colors.transparent,
        filledButtonTheme: FilledButtonThemeData(
          style: style(LineupButtonTier.primary),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: style(LineupButtonTier.secondary),
        ),
        textButtonTheme: TextButtonThemeData(
          style: style(LineupButtonTier.text),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: LineupTheme.iconStyle(roles, focusVisible: visible),
        ),
        inputDecorationTheme: LineupTheme.fieldDecoration(
          roles,
          focusVisible: visible,
        ),
        segmentedButtonTheme: SegmentedButtonThemeData(style: segmented),
        menuButtonTheme: MenuButtonThemeData(
          style:
              LineupTheme.buttonStyle(
                roles,
                LineupButtonTier.text,
                compact: true,
                focusVisible: visible,
              ).copyWith(
                shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
                alignment: Alignment.centerLeft,
              ),
        ),
      ),
      child: child,
    );
  }
}

class _FocusVisibility extends InheritedWidget {
  const _FocusVisibility({required this.visible, required super.child});
  final bool visible;
  static _FocusVisibility? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FocusVisibility>();
  @override
  bool updateShouldNotify(_FocusVisibility oldWidget) =>
      visible != oldWidget.visible;
}
