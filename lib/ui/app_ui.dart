import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import 'app_theme.dart';
import 'handheld_management.dart';
import 'handheld_text.dart';
import 'lineup_canvas.dart';
import 'lineup_focus.dart';
import 'lineup_controls.dart';
import 'text_measure.dart';

export 'handheld_text.dart' show HandheldWordText;
export 'lineup_controls.dart';
export 'lineup_focus.dart';
export 'lineup_text_field_activation.dart';

typedef LineupMenuCallback = void Function(
  BuildContext invokerContext,
  FocusNode invokerFocus,
);

abstract final class LineupLayout {
  static const compact = 900.0;
  static const expandedNavigation = 1100.0;

  static bool isCompactWidth(double width) => width < compact;

  static EdgeInsets pageInsets(Size size) =>
      EdgeInsets.all((isCompactWidth(size.width) ? 20.0 : 32.0));
}

/// Handheld headline/display text keeps whole words even at large Android
/// font scales. Only an over-wide word reduces its requested scaling, bounded
/// by its unscaled size. Body text and the inherited nonlinear scaler are never
/// changed. Surface owners opt in when applying their approved composition.
class LineupHeading extends StatelessWidget {
  const LineupHeading(this.text, {required this.style, super.key});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    if (!DeviceProfile.of(context).isHandheld || (style.fontSize ?? 0) < 28) {
      return Text(text, style: style);
    }
    return HandheldWordText(text, style: style);
  }
}

/// Shared shell geometry is expressed in canvas pixels; LineupCanvas scales it.
class LineupTopBar extends StatelessWidget {
  const LineupTopBar({
    this.onOpenMenu,
    this.menuFocusNode,
    this.menuKey,
    this.trailing,
    this.inset = 48,
    this.height = 80,
    this.divider = true,
    super.key,
  });

  final LineupMenuCallback? onOpenMenu;
  final FocusNode? menuFocusNode;
  final Key? menuKey;
  final Widget? trailing;
  final double inset;
  final double height;
  final bool divider;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final roles = LineupTheme.of(context);
      final menu = onOpenMenu != null && menuFocusNode != null;
      final condensed = constraints.maxWidth < 900;
      final lockup = Builder(
        builder: (context) {
          final ink = LineupTheme.of(context);
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/branding/lineup-logo-mark.png',
                  width: 30,
                  height: 30,
                  excludeFromSemantics: true,
                ),
                if (!condensed) ...[
                  const SizedBox(width: 14),
                  Text(
                    'LINEUP',
                    style: TextStyle(
                      fontFamily: 'Arimo',
                      fontSize: 22,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 3,
                      color: ink.primaryText,
                    ),
                  ),
                ],
                if (menu) ...[
                  const SizedBox(width: 14),
                  Icon(Icons.menu, size: 22, color: ink.primaryText),
                ],
              ],
            ),
          );
        },
      );
      return Container(
        key: const ValueKey('lineup-top-bar'),
        height: height,
        padding: EdgeInsets.symmetric(horizontal: inset),
        decoration: BoxDecoration(
          border: divider
              ? Border(bottom: BorderSide(color: roles.subtleBorder))
              : null,
        ),
        child: Row(
          children: [
            if (menu)
              Builder(
                builder: (invokerContext) => Tooltip(
                  message: 'Open Lineup menu',
                  child: LineupTouchTarget(
                    onPressed: () =>
                        onOpenMenu!(invokerContext, menuFocusNode!),
                    child: TextButton(
                      key: menuKey,
                      focusNode: menuFocusNode,
                      onPressed: () =>
                          onOpenMenu!(invokerContext, menuFocusNode!),
                      style: TextButton.styleFrom(
                        padding: DeviceProfile.of(context).isTv
                            ? const EdgeInsets.symmetric(horizontal: 20)
                            : EdgeInsets.zero,
                      ),
                      child: lockup,
                    ),
                  ),
                ),
              )
            else
              Semantics(label: 'Lineup', child: lockup),
            const SizedBox(width: 20),
            Expanded(child: trailing ?? const SizedBox.shrink()),
          ],
        ),
      );
    },
  );
}

/// The cap applies to content, with the bar retaining the full window width.
class LineupContentWidth extends StatelessWidget {
  const LineupContentWidth({
    required this.child,
    this.maxWidth = 1824,
    this.vertical = 0,
    this.handheldContent = false,
    super.key,
  });
  final Widget child;
  final double maxWidth;
  final double vertical;

  /// Uses the UI-B stacked-surface gutter and content cap when enabled.
  ///
  /// The default remains the existing 48 cu gutter and caller-provided cap so
  /// desktop and TV surfaces retain their current geometry.
  final bool handheldContent;

  @override
  Widget build(BuildContext context) {
    if (handheldContent) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: vertical),
        child: HandheldColumnWidth(child: child),
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 48, vertical: vertical),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }
}

class LineupNotice extends StatelessWidget {
  const LineupNotice({required this.message, super.key});

  final String message;

  static const _padding = 14.0;
  static const _icon = 24.0;
  static const _gap = 12.0;

  double naturalHeight(BuildContext context, double width) {
    const inset = 2 * (_padding + 1); // Include the one-unit border.
    final text = TextMeasure.size(
      text: message,
      style: DefaultTextStyle.of(context).style,
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxWidth: math.max(0, width - inset - _icon - _gap),
    );
    return inset + math.max(_icon, text.height);
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    final radius = LineupTheme.of(context).panelRadius;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(_padding),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: color, size: _icon),
            const SizedBox(width: _gap),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }
}

class LineupPage extends StatelessWidget {
  const LineupPage({
    required this.title,
    required this.child,
    this.actions,
    this.titleWidget,
    this.traversalPolicy,
    this.topBar,
    this.showTitle = true,
    this.handheldContent = false,
    super.key,
  });

  final String title;
  final Widget child;
  final Widget? actions;
  final Widget? titleWidget;
  final FocusTraversalPolicy? traversalPolicy;
  final Widget? topBar;
  final bool showTitle;

  /// Opts this page into the UI-B stacked-surface content geometry.
  final bool handheldContent;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: traversalPolicy,
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = LineupLayout.isCompactWidth(constraints.maxWidth);

          return DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium!,
            child: Column(
              children: [
                ?topBar,
                Expanded(
                  child: LineupContentWidth(
                    vertical: 24,
                    handheldContent: handheldContent,
                    child: Column(
                      key: const ValueKey('lineup-page-content'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showTitle && compact)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (titleWidget != null && actions != null) ...[
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: actions,
                                ),
                                const SizedBox(height: 16),
                                titleWidget!,
                              ] else ...[
                                titleWidget ?? _PageTitle(title),
                                if (actions != null) ...[
                                  const SizedBox(height: 16),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: actions,
                                  ),
                                ],
                              ],
                            ],
                          )
                        else if (showTitle)
                          Row(
                            children: [
                              Expanded(child: titleWidget ?? _PageTitle(title)),
                              ?actions,
                            ],
                          ),
                        if (showTitle) SizedBox(height: 24),
                        Expanded(child: child),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _PageTitle extends StatelessWidget {
  const _PageTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: LineupHeading(
      title,
      style: Theme.of(context).textTheme.headlineMedium!,
    ),
  );
}

class LineupSection extends StatelessWidget {
  const LineupSection({required this.title, required this.children, super.key});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: LineupHeading(
              title,
              style: Theme.of(context).textTheme.titleLarge!,
            ),
          ),
          const SizedBox(height: 16),
          const Divider(),
          ...children,
        ],
      ),
    ),
  );
}

class LineupEmptyState extends StatelessWidget {
  const LineupEmptyState({
    this.icon,
    required this.title,
    required this.message,
    this.action,
    super.key,
  });
  final IconData? icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final block = Center(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 48, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
              ],
              Semantics(
                header: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(fontSize: 24),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: LineupTheme.of(context).secondaryText,
                ),
              ),
              if (action != null) ...[const SizedBox(height: 24), action!],
            ],
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.hasBoundedHeight
          ? SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: block,
              ),
            )
          : block,
    );
  }
}

Future<bool> confirmDestructiveAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: LineupTheme.buttonStyle(
              LineupTheme.of(context),
              LineupButtonTier.destructive,
              focusVisible: LineupFocusScope.visible(context),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ??
    false;

/// Decodes [imageProvider] no larger than needed to cover a [width] x
/// [height] physical-pixel slot with [BoxFit.cover], preserving aspect ratio
/// and never upscaling. Unlike [ResizeImage], the target depends on the
/// intrinsic aspect ratio, so a wide slot never receives a softer decode.
@immutable
class CoverResizeImage extends ImageProvider<CoverResizeImageKey> {
  const CoverResizeImage(
    this.imageProvider, {
    required this.width,
    required this.height,
  }) : assert(width > 0 && height > 0);

  /// Decode bucket in physical pixels. Rounding the slot up to it keeps a
  /// resizing desktop window from decoding on every frame, and is never
  /// smaller than the painted slot.
  static const bucket = 64;

  /// A cover-decoded provider for [bytes] laid out in [constraints] (canvas
  /// pixels), or a plain [MemoryImage] unless the slot is tight. A loose slot
  /// sizes an image from its intrinsic pixels, which resizing would change.
  static ImageProvider forSlot(
    BuildContext context,
    Uint8List bytes,
    BoxConstraints constraints,
  ) {
    final memory = MemoryImage(bytes);
    final slot = constraints.biggest;
    if (!constraints.isTight || slot.isEmpty || !slot.isFinite) return memory;
    final ratio = LineupCanvas.physicalPixelRatioOf(context);
    int physical(double extent) =>
        ((extent * ratio).ceil() / bucket).ceil() * bucket;
    return CoverResizeImage(
      memory,
      width: physical(slot.width),
      height: physical(slot.height),
    );
  }

  /// The proportional decode size that covers [width] x [height], capped at
  /// the intrinsic size.
  static ui.TargetImageSize targetSize(
    int intrinsicWidth,
    int intrinsicHeight,
    int width,
    int height,
  ) {
    final scale = math.min(
      1.0,
      math.max(width / intrinsicWidth, height / intrinsicHeight),
    );
    return ui.TargetImageSize(
      width: math.min(intrinsicWidth, (intrinsicWidth * scale).ceil()),
      height: math.min(intrinsicHeight, (intrinsicHeight * scale).ceil()),
    );
  }

  final ImageProvider imageProvider;
  final int width;
  final int height;

  @override
  Future<CoverResizeImageKey> obtainKey(ImageConfiguration configuration) {
    Completer<CoverResizeImageKey>? completer;
    SynchronousFuture<CoverResizeImageKey>? result;
    unawaited(
      imageProvider.obtainKey(configuration).then((Object key) {
        final value = CoverResizeImageKey._(key, width, height);
        if (completer == null) {
          result = SynchronousFuture(value);
        } else {
          completer.complete(value);
        }
      }),
    );
    if (result != null) return result!;
    completer = Completer<CoverResizeImageKey>();
    return completer.future;
  }

  @override
  ImageStreamCompleter loadImage(
    CoverResizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    Future<ui.Codec> decodeCover(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) {
      assert(getTargetSize == null);
      return decode(
        buffer,
        getTargetSize: (intrinsicWidth, intrinsicHeight) =>
            targetSize(intrinsicWidth, intrinsicHeight, width, height),
      );
    }

    final completer = imageProvider.loadImage(key._providerKey, decodeCover);
    completer.addEphemeralErrorListener((_, _) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
    });
    return completer;
  }

  @override
  bool operator ==(Object other) =>
      other is CoverResizeImage &&
      other.imageProvider == imageProvider &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(imageProvider, width, height);
}

@immutable
class CoverResizeImageKey {
  const CoverResizeImageKey._(this._providerKey, this.width, this.height);

  final Object _providerKey;
  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is CoverResizeImageKey &&
      other._providerKey == _providerKey &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(_providerKey, width, height);
}

bool clearLogoIsUsable(
  Size intrinsicSize,
  BoxConstraints constraints, {
  double? visibleSlotHeight,
}) {
  if (!intrinsicSize.width.isFinite ||
      !intrinsicSize.height.isFinite ||
      intrinsicSize.width <= 0 ||
      intrinsicSize.height <= 0 ||
      !constraints.hasBoundedWidth ||
      !constraints.hasBoundedHeight) {
    return false;
  }
  final fitted = applyBoxFit(
    BoxFit.contain,
    intrinsicSize,
    constraints.biggest,
  ).destination;
  return fitted.height >= (visibleSlotHeight ?? constraints.maxHeight) * 0.35 &&
      fitted.width >= constraints.maxWidth * 0.2;
}

class ClearLogoImage extends StatefulWidget {
  const ClearLogoImage(
    this.bytes, {
    required this.fallback,
    this.imageKey,
    this.semanticLabel,
    this.excludeFromSemantics = false,
    this.maximumSize,
    this.minimumVisibleSize,
    this.maximumVisibleHeight,
    this.reserveVisibleSlot = false,
    this.fitVisibleContent = false,
    super.key,
  });

  final Uint8List bytes;
  final Widget fallback;
  final Key? imageKey;
  final String? semanticLabel;
  final bool excludeFromSemantics;
  final Size? maximumSize;
  final Size? minimumVisibleSize;

  /// Optional cap on the actual alpha-bearing artwork after padding is cropped.
  /// Existing consumers retain their original contain scale when omitted.
  final double? maximumVisibleHeight;

  /// Reserve [maximumVisibleHeight] for accepted artwork and use that height
  /// for the usability check. The fallback keeps its own dimensions.
  final bool reserveVisibleSlot;

  /// Fit the detected alpha bounds rather than the full padded raster.
  final bool fitVisibleContent;

  @override
  State<ClearLogoImage> createState() => _ClearLogoImageState();
}

typedef _ClearLogoFit = ({
  BoxConstraints constraints,
  double? visibleHeightCap,
  Size? visibleMinimum,
  bool reserveVisibleSlot,
});

typedef _ClearLogoRequest = ({
  Uint8List bytes,
  int width,
  int height,
  ({_ClearLogoFit fit, double pixelRatio})? visibleDecode,
});

Size? _clearLogoPaintSize(
  Size intrinsic,
  Rect fraction,
  _ClearLogoFit fit, {
  required bool fitVisibleContent,
}) {
  final fitSize = fitVisibleContent
      ? Size(
          intrinsic.width * fraction.width,
          intrinsic.height * fraction.height,
        )
      : intrinsic;
  if (!clearLogoIsUsable(
    fitSize,
    fit.constraints,
    visibleSlotHeight: fit.reserveVisibleSlot ? fit.visibleHeightCap : null,
  )) {
    return null;
  }
  var painted = applyBoxFit(
    BoxFit.contain,
    fitSize,
    fit.constraints.biggest,
  ).destination;
  if (fitVisibleContent) {
    // Recover the full raster's paint rectangle from the fitted alpha bounds.
    painted = Size(
      painted.width / fraction.width,
      painted.height / fraction.height,
    );
  }
  if (fit.visibleHeightCap case final cap?) {
    final visibleHeight = painted.height * fraction.height;
    if (visibleHeight > cap) painted *= cap / visibleHeight;
  }
  final minimum = fit.visibleMinimum;
  if (minimum != null &&
      (painted.width * fraction.width < minimum.width ||
          painted.height * fraction.height < minimum.height)) {
    return null;
  }
  return painted;
}

class _ClearLogoImageState extends State<ClearLogoImage> {
  _ClearLogoRequest? _request;
  _ClearLogoRaster? _raster;
  int _generation = 0;

  void _reset() {
    _generation++;
    _request = null;
    _raster?.image.dispose();
    _raster = null;
  }

  @override
  void didUpdateWidget(covariant ClearLogoImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) _reset();
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }

  void _load(_ClearLogoRequest request) {
    // Layout changes can request a sharper decode of the same logo. Keep
    // painting the previous frame until the replacement is ready.
    if (request.visibleDecode == null ||
        !identical(_request?.bytes, request.bytes)) {
      _reset();
    }
    final generation = ++_generation;
    _request = request;
    final entry = _clearLogoCacheEntry(request);
    if (entry.completed) {
      // Called from build before `_raster` is read, so no setState is needed.
      _replaceRaster(entry.cloneRaster());
      return;
    }
    unawaited(
      entry.done.then((_) {
        if (!mounted || generation != _generation) return;
        setState(() => _replaceRaster(entry.cloneRaster()));
      }),
    );
  }

  void _replaceRaster(_ClearLogoRaster? raster) {
    _raster?.image.dispose();
    _raster = raster;
  }

  // Round down so every bucket still fits the current slot. Changes within a
  // bucket only relayout the existing raster, avoiding repeated decodes.
  static int _pixelBucket(double pixels) =>
      math.max(1, (pixels / 8).floor() * 8);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, available) {
      final constraints = widget.maximumSize == null
          ? available
          : BoxConstraints(
              maxWidth: math.min(available.maxWidth, widget.maximumSize!.width),
              maxHeight: math.min(
                available.maxHeight,
                widget.maximumSize!.height,
              ),
            );
      if (!constraints.hasBoundedWidth ||
          !constraints.hasBoundedHeight ||
          constraints.biggest.isEmpty) {
        if (_request != null) _reset();
        return widget.fallback;
      }
      // Canvas pixels are scaled by LineupCanvas before reaching the window,
      // so decode at the painted physical size, not canvas size x DPR.
      final ratio = LineupCanvas.physicalPixelRatioOf(context);
      final fit = (
        constraints: constraints,
        visibleHeightCap: widget.maximumVisibleHeight,
        visibleMinimum: widget.minimumVisibleSize,
        reserveVisibleSlot: widget.reserveVisibleSlot,
      );
      final request = (
        bytes: widget.bytes,
        width: _pixelBucket(constraints.maxWidth * ratio),
        height: _pixelBucket(constraints.maxHeight * ratio),
        visibleDecode: widget.fitVisibleContent
            ? (fit: fit, pixelRatio: ratio)
            : null,
      );
      if (request != _request) _load(request);
      final raster = _raster;
      if (raster == null) return widget.fallback;
      final fraction = raster.visibleFraction;
      final fitted = _clearLogoPaintSize(
        raster.intrinsicSize,
        fraction,
        fit,
        fitVisibleContent: widget.fitVisibleContent,
      );
      if (fitted == null) return widget.fallback;
      final crop =
          widget.fitVisibleContent ||
          widget.minimumVisibleSize != null ||
          widget.maximumVisibleHeight != null;
      Widget image = ConstrainedBox(
        constraints: constraints,
        child: RawImage(
          key: widget.imageKey,
          image: raster.image,
          // Preserve the original contain geometry independently of decode size.
          width: fitted.width,
          height: fitted.height,
          // Visible-fit geometry already preserves the source aspect ratio.
          // Independent integer decode dimensions can differ by a fraction of a pixel.
          fit: widget.fitVisibleContent ? BoxFit.fill : BoxFit.contain,
          alignment: Alignment.centerLeft,
        ),
      );
      if (!widget.excludeFromSemantics) {
        image = Semantics(
          container: widget.semanticLabel != null,
          image: true,
          label: widget.semanticLabel ?? '',
          child: image,
        );
      }
      if (!crop) return image;
      final cropped = SizedBox(
        width: fitted.width * fraction.width,
        height: fitted.height * fraction.height,
        child: Stack(
          children: [
            Positioned(
              left: -fitted.width * fraction.left,
              top: -fitted.height * fraction.top,
              width: fitted.width,
              height: fitted.height,
              child: image,
            ),
          ],
        ),
      );
      if (!widget.reserveVisibleSlot || widget.maximumVisibleHeight == null) {
        return cropped;
      }
      return SizedBox(
        height: widget.maximumVisibleHeight,
        child: Align(
          alignment: Alignment.topLeft,
          widthFactor: 1,
          child: cropped,
        ),
      );
    },
  );
}

class _ClearLogoRaster {
  const _ClearLogoRaster(this.image, this.intrinsicSize, this.visibleFraction);

  final ui.Image image;
  final Size intrinsicSize;
  final Rect visibleFraction;
}

const _clearLogoCacheCapacity = 8;

/// One decoded (or failed) logo for a request. The cache owns the master
/// image. Mounted states only hold clones.
class _ClearLogoCacheEntry {
  _ClearLogoCacheEntry(this.request);

  final _ClearLogoRequest request;
  late final Future<void> done;
  _ClearLogoRaster? raster;
  bool completed = false;

  /// Set when the cache was reset while this decode was in flight.
  bool dropped = false;

  _ClearLogoRaster? cloneRaster() {
    final master = raster;
    if (master == null) return null;
    return _ClearLogoRaster(
      master.image.clone(),
      master.intrinsicSize,
      master.visibleFraction,
    );
  }
}

// Least recently used first. Bytes are matched by identity, never by content.
final List<_ClearLogoCacheEntry> _clearLogoCache = [];

_ClearLogoCacheEntry _clearLogoCacheEntry(_ClearLogoRequest request) {
  final index = _clearLogoCache.indexWhere((entry) => entry.request == request);
  if (index >= 0) {
    final entry = _clearLogoCache.removeAt(index);
    _clearLogoCache.add(entry);
    return entry;
  }
  final entry = _ClearLogoCacheEntry(request);
  entry.done = _decodeClearLogo(request).then((raster) {
    entry.completed = true;
    if (entry.dropped) {
      raster?.image.dispose();
      return;
    }
    entry.raster = raster;
  });
  _clearLogoCache.add(entry);
  _evictClearLogos();
  return entry;
}

// Runs only on insertion, which happens during build. Waiters clone in the
// microtasks that follow a decode, so every completed entry has been cloned
// before it can be evicted here.
void _evictClearLogos() {
  while (_clearLogoCache.length > _clearLogoCacheCapacity) {
    final index = _clearLogoCache.indexWhere((entry) => entry.completed);
    if (index < 0) return; // Never evict an in-flight decode.
    _clearLogoCache.removeAt(index).raster?.image.dispose();
  }
}

/// Waits for all pending clear-logo rasters, including decodes started by waiters.
/// Widget tests should call this in `runAsync`, then pump to paint the result.
@visibleForTesting
Future<void> clearLogoDecodesSettled() async {
  while (true) {
    final pending = [
      for (final entry in _clearLogoCache)
        if (!entry.completed) entry.done,
    ];
    if (pending.isEmpty) return;
    await Future.wait(pending);
  }
}

@visibleForTesting
void debugResetClearLogoCache() {
  for (final entry in _clearLogoCache) {
    if (entry.completed) {
      entry.raster?.image.dispose();
      entry.raster = null;
    } else {
      entry.dropped = true;
    }
  }
  _clearLogoCache.clear();
}

Future<_ClearLogoRaster?> _decodeClearLogo(_ClearLogoRequest request) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(request.bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final intrinsicSize = Size(
      descriptor.width.toDouble(),
      descriptor.height.toDouble(),
    );
    final scale = math.min(
      1.0,
      math.min(
        request.width / descriptor.width,
        request.height / descriptor.height,
      ),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).floor()),
      targetHeight: math.max(1, (descriptor.height * scale).floor()),
    );
    image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) return null;
    var left = image.width, right = -1, top = image.height, bottom = -1;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        if (pixels.getUint8((y * image.width + x) * 4 + 3) >= 32) {
          left = math.min(left, x);
          right = math.max(right, x);
          top = math.min(top, y);
          bottom = math.max(bottom, y);
        }
      }
    }
    if (right < left || bottom < top) return null;
    final fraction = Rect.fromLTRB(
      math.max(0, left - 1) / image.width,
      math.max(0, top - 1) / image.height,
      math.min(image.width, right + 2) / image.width,
      math.min(image.height, bottom + 2) / image.height,
    );
    if (request.visibleDecode case final visible?) {
      final painted = _clearLogoPaintSize(
        intrinsicSize,
        fraction,
        visible.fit,
        fitVisibleContent: true,
      );
      if (painted == null) return null;
      final width = (painted.width * visible.pixelRatio).ceil().clamp(
        1,
        descriptor.width,
      );
      final height = (painted.height * visible.pixelRatio).ceil().clamp(
        1,
        descriptor.height,
      );
      if (image.width != width || image.height != height) {
        // The probe pins the alpha geometry. Decode the final raster at the
        // full paint size without reading back or rescanning those pixels.
        image.dispose();
        image = null;
        codec.dispose();
        codec = null;
        codec = await descriptor.instantiateCodec(
          targetWidth: width,
          targetHeight: height,
        );
        image = (await codec.getNextFrame()).image;
      }
    }
    final result = _ClearLogoRaster(image, intrinsicSize, fraction);
    image = null; // The caller now owns this validated image handle.
    return result;
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
