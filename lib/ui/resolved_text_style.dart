import 'package:material_ui/material_ui.dart';

/// The style a [Text] given [style] paints with here. Measure with this one:
/// the ambient style and accessibility overrides change both width and height.
TextStyle resolvedTextStyle(BuildContext context, TextStyle? style) {
  final merged = DefaultTextStyle.of(context).style.merge(style);
  return merged.copyWith(
    fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
    height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
    letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
    wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    locale: merged.locale ?? Localizations.maybeLocaleOf(context),
  );
}
