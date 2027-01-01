part of '../channel_studio_view.dart';

typedef _StudioProgram = ({String title, List<String> facts, Uri? artwork});

/// How many matching programs are revealed. A new rule or search starts over.
class _StudioProgramReveal {
  static const _initial = 5;
  static const _step = 25;
  Object? _rule;
  int _count = _initial;

  int countFor(Object rule) {
    if (rule != _rule) {
      _rule = rule;
      _count = _initial;
    }
    return _count;
  }

  void showMore() => _count += _step;
}

/// The matching programs, their total, and what is revealed of them.
///
/// Only revealed programs are built, so only they load artwork. The handheld
/// Studio keeps its fixed sample.
class _StudioProgramList extends StatefulWidget {
  const _StudioProgramList({
    required this.controller,
    required this.reveal,
    required this.rule,
    required this.count,
    required this.countLabel,
    required this.programAt,
    this.beforePrograms = const [],
  });

  final LineupController controller;
  final _StudioProgramReveal reveal;
  final Object rule;
  final int count;

  /// The total, used while every program is shown.
  final String countLabel;
  final _StudioProgram Function(int index) programAt;
  final List<Widget> beforePrograms;

  @override
  State<_StudioProgramList> createState() => _StudioProgramListState();
}

class _StudioProgramListState extends State<_StudioProgramList> {
  final _moreFocus = FocusNode(debugLabel: 'Show more programs');
  final _revealedFocus = FocusNode(debugLabel: 'First revealed program');
  int? _firstRevealed;

  @override
  void dispose() {
    _moreFocus.dispose();
    _revealedFocus.dispose();
    super.dispose();
  }

  void _showMore(int shown) {
    final moveFocus = _moreFocus.hasFocus;
    setState(() {
      widget.reveal.showMore();
      _firstRevealed = shown;
    });
    if (!moveFocus) return;
    // The button moves past the new programs, or leaves with the last of them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusStudioNode(context, _revealedFocus);
    });
  }

  @override
  Widget build(BuildContext context) {
    final handheld = DeviceProfile.of(context).isHandheld;
    final revealed = handheld
        ? _StudioProgramReveal._initial
        : widget.reveal.countFor(widget.rule);
    final shown = revealed < widget.count ? revealed : widget.count;
    final more = shown < widget.count;
    final showing =
        'Showing $shown of ${_studioProgramCount(widget.count, 'matching')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 4,
          children: [
            Text(
              'Matching programs',
              style: _studioSectionHeadingStyle(context),
            ),
            if (handheld)
              Text(widget.countLabel, style: _studioSupportStyle(context))
            else
              Semantics(
                liveRegion: true,
                child: Text(
                  more ? showing : widget.countLabel,
                  style: _studioSupportStyle(context),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        ...widget.beforePrograms,
        for (var index = 0; index < shown; index++)
          _row(
            widget.programAt(index),
            index == _firstRevealed ? _revealedFocus : null,
          ),
        if (more && handheld)
          Text('$showing.', style: _studioSupportStyle(context))
        else if (more)
          Align(
            alignment: Alignment.centerLeft,
            child: LineupFocusReveal(
              child: LineupInlineLink(
                key: const Key('studio-show-more-programs'),
                focusNode: _moreFocus,
                onPressed: () => _showMore(shown),
                child: Text(
                  'Show more',
                  style: LineupTypography.tvLabelStyle(context),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _row(_StudioProgram program, FocusNode? focusNode) {
    final tv = DeviceProfile.of(context).isTv;
    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: 8, horizontal: tv ? 8 : 0),
      child: Row(
        children: [
          StudioProgramArtwork(
            controller: widget.controller,
            path: program.artwork,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Builder(
              builder: (context) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(program.title, style: _studioBodyStyle(context)),
                  if (program.facts.isNotEmpty)
                    FactsText(
                      program.facts.join(' · '),
                      style: _studioSupportStyle(context),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: LineupTheme.of(context).subtleBorder),
        ),
      ),
      child: DeviceProfile.of(context).isHandheld
          ? row
          : _StudioReadingRow(focusNode: focusNode, child: row),
    );
  }
}

/// Lets the remote travel read-only rows. Desktop focuses one only to keep
/// the keyboard's place when Show more moves away.
class _StudioReadingRow extends StatelessWidget {
  const _StudioReadingRow({required this.focusNode, required this.child});
  final FocusNode? focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) => LineupFocusReveal(
    child: Focus(
      focusNode: focusNode,
      skipTraversal: !DeviceProfile.of(context).isTv,
      child: Builder(
        builder: (context) {
          final roles = LineupTheme.of(context);
          final focused = LineupFocusScope.visible(
            context,
            Focus.of(context).hasFocus,
          );
          final fill =
              focused && roles.focusTreatment == LineupFocusTreatment.fill;
          final ring = focused && !fill;
          // Both decorations stay, so focus never rebuilds the row's artwork.
          return Container(
            decoration: BoxDecoration(
              color: fill ? roles.focusedSurface : Colors.transparent,
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(
                color: ring ? roles.focusBorder : Colors.transparent,
                width: ring ? roles.focusBorderWidth : 0,
              ),
            ),
            child: LineupFocusFrame(
              focused: fill,
              child: LineupFocusInk(focused: fill, child: child),
            ),
          );
        },
      ),
    ),
  );
}
