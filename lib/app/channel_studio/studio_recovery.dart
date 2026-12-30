part of '../channel_studio_view.dart';

/// The fields whose saved and draft values differ, saved version first, and a
/// note for a difference their labels can't show.
typedef _StudioComparison = ({
  List<({String label, String saved, String draft})> fields,
  String? note,
});

class _StudioRecovery extends StatefulWidget {
  const _StudioRecovery({
    required this.baseDeleted,
    required this.saving,
    required this.error,
    required this.name,
    required this.number,
    required this.currentName,
    required this.comparison,
    required this.headingStyle,
    required this.onSaveAsNew,
    required this.onReturn,
    required this.onUseSaved,
    required this.onReplace,
    super.key,
  });
  final bool baseDeleted;
  final bool saving;
  final String? error;
  final String name;
  final String number;
  final String? currentName;

  /// What differs from the saved version. The handheld page compares names.
  final _StudioComparison? comparison;
  final TextStyle? headingStyle;
  final VoidCallback onSaveAsNew;
  final VoidCallback onReturn;
  final VoidCallback onUseSaved;
  final VoidCallback onReplace;
  @override
  State<_StudioRecovery> createState() => _StudioRecoveryState();
}

class _StudioRecoveryState extends State<_StudioRecovery> {
  static const _savedNow = 'SAVED NOW';
  static const _yourDraft = 'YOUR DRAFT';
  final _recoveryFocus = FocusNode(debugLabel: 'Use saved Studio version');
  final _saveFocus = FocusNode(debugLabel: 'Save channel');
  void focusPrimary() {
    final node = widget.baseDeleted ? _saveFocus : _recoveryFocus;
    if (widget.baseDeleted || DeviceProfile.of(context).isHandheld) {
      _focusStudioNode(context, node);
      return;
    }
    final action = node.context;
    if (action == null) return;
    node.requestFocus();
    // Read what differs from the top, unless that hides the first action.
    unawaited(Scrollable.ensureVisible(context));
    unawaited(
      Scrollable.ensureVisible(
        action,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ),
    );
  }

  @override
  void dispose() {
    _recoveryFocus.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final error = Theme.of(context).colorScheme.error;
    final currentName = widget.currentName;
    final comparison = widget.comparison;

    return Semantics(
      liveRegion: true,
      container: true,
      label: widget.error,
      child: Container(
        padding: EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            error.withValues(alpha: 0.08),
            roles.primarySurface,
          ),
          border: Border.all(color: error.withValues(alpha: 0.45)),
          borderRadius: BorderRadius.circular(roles.panelRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.report_problem_outlined, color: error, size: 24),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.baseDeleted
                            ? 'This channel was deleted'
                            : 'Another edit was saved first',
                        style: widget.headingStyle,
                      ),
                      SizedBox(height: 4),
                      Text(
                        widget.baseDeleted
                            ? 'Your draft is retained for reference, but it will not recreate the deleted channel.'
                            : DeviceProfile.of(context).isHandheld
                            ? 'Your complete draft is retained. Choose which version should own channel ${widget.number}.'
                            : 'Your complete draft is retained. Choose which version to keep.',
                        style: TextStyle(color: roles.secondaryText),
                      ),
                      if (!widget.baseDeleted && comparison != null) ...[
                        const SizedBox(height: 12),
                        _comparison(comparison),
                      ] else if (!widget.baseDeleted &&
                          currentName != null) ...[
                        SizedBox(height: 10),
                        _recoveryVersion(_savedNow, currentName),
                        _recoveryVersion(
                          _yourDraft,
                          widget.name.trim().isEmpty
                              ? 'Unnamed channel'
                              : widget.name.trim(),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (widget.baseDeleted) ...[
                  LineupTouchTarget.button(
                    OutlinedButton(
                      focusNode: _saveFocus,
                      onPressed: widget.saving ? null : widget.onSaveAsNew,
                      child: const Text('Save as new custom channel'),
                    ),
                  ),
                  LineupTouchTarget.button(
                    OutlinedButton(
                      onPressed: widget.saving ? null : widget.onReturn,
                      child: const Text('Return to Channels'),
                    ),
                  ),
                ] else ...[
                  LineupTouchTarget.button(
                    OutlinedButton(
                      focusNode: _recoveryFocus,
                      onPressed: widget.saving ? null : widget.onUseSaved,
                      child: const Text('Use saved version…'),
                    ),
                  ),
                  LineupTouchTarget.button(
                    OutlinedButton(
                      focusNode: _saveFocus,
                      onPressed: widget.saving ? null : widget.onReplace,
                      child: const Text('Replace saved version with my draft…'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _comparison(_StudioComparison comparison) => LayoutBuilder(
    builder: (context, constraints) {
      final heading = _studioSupportStyle(
        context,
        color: LineupTheme.of(context).mutedText,
        fontWeight: FontWeight.w600,
      ).copyWith(letterSpacing: .7);
      final value = _studioBodyStyle(context, fontWeight: FontWeight.w600);
      final stacked =
          constraints.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
          640;
      Widget columns(Widget field, Widget saved, Widget draft) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 24,
        children: [
          Expanded(flex: 2, child: field),
          Expanded(flex: 5, child: saved),
          Expanded(flex: 5, child: draft),
        ],
      );
      return Column(
        key: const Key('studio-recovery-comparison'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (!stacked && comparison.fields.isNotEmpty)
            ExcludeSemantics(
              child: columns(
                const SizedBox.shrink(),
                Text(_savedNow, style: heading),
                Text(_yourDraft, style: heading),
              ),
            ),
          for (final field in comparison.fields)
            Semantics(
              container: true,
              excludeSemantics: true,
              label:
                  '${field.label}, saved now ${field.saved}, your draft ${field.draft}',
              child: stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(field.label, style: _studioSupportStyle(context)),
                        Text(_savedNow, style: heading),
                        Text(field.saved, style: value),
                        Text(_yourDraft, style: heading),
                        Text(field.draft, style: value),
                      ],
                    )
                  : columns(
                      Text(field.label, style: _studioSupportStyle(context)),
                      Text(field.saved, style: value),
                      Text(field.draft, style: value),
                    ),
            ),
          if (comparison.note case final note?) Text(note, style: value),
        ],
      );
    },
  );

  Widget _recoveryVersion(String label, String value) {
    final heading = Text(
      label,
      style: TextStyle(
        color: LineupTheme.of(context).mutedText,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        letterSpacing: .7,
      ),
    );
    const style = TextStyle(fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          HandheldWordText(value, style: style),
        ],
      ),
    );
  }
}
