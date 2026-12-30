part of '../channel_studio_view.dart';

double _studioSize(BuildContext context, double wide, double compact) =>
    (LineupLayout.isCompactWidth(MediaQuery.sizeOf(context).width)
    ? compact
    : wide);

TextStyle _studioBodyStyle(
  BuildContext context, {
  Color? color,
  FontWeight? fontWeight,
}) =>
    Theme.of(context).textTheme.bodyMedium
        ?.copyWith(fontSize: 18, color: color, fontWeight: fontWeight) ??
    TextStyle(fontSize: 18, color: color, fontWeight: fontWeight);

TextStyle _studioSupportStyle(
  BuildContext context, {
  Color? color,
  FontWeight? fontWeight,
}) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: 18,
      color: color ?? LineupTheme.of(context).secondaryText,
      fontWeight: fontWeight,
    ) ??
    TextStyle(
      fontSize: 18,
      color: color ?? LineupTheme.of(context).secondaryText,
      fontWeight: fontWeight,
    );

TextStyle _studioSectionHeadingStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleLarge?.copyWith(
      fontSize: _studioSize(context, 24, 20),
      fontWeight: FontWeight.w600,
    ) ??
    TextStyle(
      fontSize: _studioSize(context, 24, 20),
      fontWeight: FontWeight.w600,
    );

Widget _studioSourceExplanation(BuildContext context, String? message) =>
    message == null
    ? const SizedBox.shrink()
    : Semantics(
        liveRegion: true,
        child: Text(message, style: _studioSupportStyle(context)),
      );

void _focusStudioNode(BuildContext owner, FocusNode node) {
  if (!owner.mounted) return;
  final focusContext = node.context;
  if (focusContext == null) return;
  node.requestFocus();
  unawaited(Scrollable.ensureVisible(focusContext, alignment: 0.35));
}

Widget _studioSelect<T>(
  BuildContext context, {
  required Key key,
  required String label,
  required T? value,
  required List<HandheldChoice<T>> choices,
  required ValueChanged<T?>? onChanged,
  TextStyle? style,
  InputDecoration decoration = const InputDecoration(),
}) => LineupField(
  label: label,
  child: DeviceProfile.of(context).isHandheld
      ? HandheldSelectField<T>(
          key: key,
          label: label,
          value: value,
          choices: choices,
          onChanged: choices.isEmpty ? null : onChanged,
        )
      : lineupDropdownField<T>(
          context: context,
          key: key,
          initialValue: value,
          iconSize: 24,
          icon: onChanged == null || choices.isEmpty
              ? Icon(
                  Icons.keyboard_arrow_down,
                  color: Theme.of(context).disabledColor,
                )
              : null,
          itemHeight: null,
          style: style,
          decoration: decoration,
          items: [
            for (final choice in choices)
              DropdownMenuItem(
                value: choice.value,
                enabled: choice.enabled,
                child: Text(choice.label),
              ),
          ],
          onChanged: onChanged,
        ),
);

/// Shows the TV focus of a row in Studio without moving anything in it. Other
/// platforms keep the row as it is.
class _StudioRowFocus extends StatelessWidget {
  const _StudioRowFocus({required this.child, this.fillNode});
  final Widget child;

  /// See [LineupRowSurface.fillNode].
  final FocusNode? fillNode;

  /// Keeps a row without gutters clear of the large focus frame. [vertical] is
  /// for one without room above and below either.
  static EdgeInsets clearance(BuildContext context, {bool vertical = false}) {
    final room =
        DeviceProfile.of(context).isTv &&
            LineupTheme.of(context).largeFocusIndicators
        ? LineupFocusFrame.contentClearance
        : 0.0;
    return EdgeInsets.symmetric(
      horizontal: room,
      vertical: vertical ? room : 0,
    );
  }

  @override
  Widget build(BuildContext context) => DeviceProfile.of(context).isTv
      ? LineupRowSurface(
          selected: false,
          inset: false,
          fillNode: fillNode,
          child: child,
        )
      : child;
}

/// Gives the buttons of a filled TV row the ink of the fill. The app's button
/// styles are made for the page and are too light there. The list tile around
/// them does the same for icon buttons.
class _StudioRowActions extends StatelessWidget {
  const _StudioRowActions({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DeviceProfile.of(context).isTv
      ? LineupCompactControls(child: child)
      : child;
}
