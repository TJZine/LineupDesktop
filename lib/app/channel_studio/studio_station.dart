part of '../channel_studio_view.dart';

class _StudioStation extends StatefulWidget {
  const _StudioStation({
    required this.draft,
    required this.name,
    required this.number,
    required this.saving,
    required this.busy,
    required this.hasShowGrouping,
    required this.confirmedMovieOnly,
    required this.hasNumberConflict,
    required this.hasFreeNumber,
    required this.sourceSummary,
    required this.validateNumber,
    required this.onChanged,
    required this.onNameChanged,
    required this.onUseNext,
    super.key,
  });
  final ChannelStudioDraft draft;
  final TextEditingController name;
  final TextEditingController number;
  final bool saving;
  final bool busy;
  final bool hasShowGrouping;
  final bool confirmedMovieOnly;
  final bool hasNumberConflict;
  final bool hasFreeNumber;
  final String sourceSummary;
  final String? Function(String?) validateNumber;
  final VoidCallback onChanged;
  final VoidCallback onNameChanged;
  final VoidCallback onUseNext;
  @override
  State<_StudioStation> createState() => _StudioStationState();
}

class _StudioStationState extends State<_StudioStation> {
  final _nameFocus = FocusNode(debugLabel: 'Channel name');
  final _numberFocus = FocusNode(debugLabel: 'Channel number');
  ChannelStudioDraft get _session => widget.draft;
  TextEditingController get _name => widget.name;
  TextEditingController get _number => widget.number;
  bool get _saving => widget.saving;
  bool get _busy => widget.busy;
  void _changed([VoidCallback? change]) {
    change?.call();
    widget.onChanged();
  }

  String? _validateNumber(String? value) => widget.validateNumber(value);
  void focusIdentity({required bool name}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusStudioNode(context, name ? _nameFocus : _numberFocus);
    });
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _numberFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final confirmedMovieOnly = widget.confirmedMovieOnly;
    final roles = LineupTheme.of(context);
    final handheld = DeviceProfile.of(context).isHandheld;
    return Container(
      key: const Key('studio-station'),
      padding: EdgeInsets.only(top: 8, bottom: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: roles.subtleBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final identity = LayoutBuilder(
                builder: (context, identityConstraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1);
                  final double numberWidth =
                      120 * (textScale > 1 ? textScale : 1);
                  final stackIdentity =
                      handheldStacked(context) &&
                      textScale > 0 &&
                      identityConstraints.maxWidth / textScale < 420;
                  return Flex(
                    key: const Key('studio-identity'),
                    direction: stackIdentity ? Axis.vertical : Axis.horizontal,
                    crossAxisAlignment: stackIdentity
                        ? CrossAxisAlignment.stretch
                        : CrossAxisAlignment.center,
                    children: [
                      _IdentityName(
                        stacked: stackIdentity,
                        child: LineupField(
                          label: 'Channel name',
                          child: LineupTextFieldActivation(
                            focusNode: _nameFocus,
                            enabled: !_saving,
                            builder:
                                (fieldContext, fieldFocus, finishEditing) =>
                                    TextFormField(
                                      key: const Key('studio-name'),
                                      controller: _name,
                                      focusNode: fieldFocus,
                                      onEditingComplete: finishEditing,
                                      enabled: !_saving,
                                      style: _studioBodyStyle(fieldContext),
                                      decoration: const InputDecoration(
                                        hintText: 'Required',
                                      ),
                                      onChanged: (_) => widget.onNameChanged(),
                                      validator: (value) =>
                                          value == null || value.trim().isEmpty
                                          ? 'Enter a channel name.'
                                          : null,
                                    ),
                          ),
                        ),
                      ),
                      SizedBox(width: 12, height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: 1,
                        child: SizedBox(
                          width: numberWidth,
                          child: LineupField(
                            label: 'Number',
                            child: LineupTextFieldActivation(
                              focusNode: _numberFocus,
                              enabled: !_saving,
                              builder:
                                  (fieldContext, fieldFocus, finishEditing) =>
                                      TextFormField(
                                        key: const Key('studio-number'),
                                        controller: _number,
                                        focusNode: fieldFocus,
                                        onEditingComplete: finishEditing,
                                        enabled: !_saving,
                                        keyboardType: TextInputType.number,
                                        style: _studioBodyStyle(fieldContext),
                                        decoration: const InputDecoration(),
                                        onChanged: (_) => _changed(),
                                        validator: _validateNumber,
                                      ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
              final playback = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_session.generated) ...[
                    Text(
                      handheld
                          ? tieFactDots('Playback order · Read\u2011only')
                          : 'Playback order',
                      semanticsLabel: handheld
                          ? 'Playback order · Read-only'
                          : null,
                      style: _studioSupportStyle(context),
                    ),
                    SizedBox(height: 12),
                    Text(
                      channelRhythmLabel(
                        _session.playbackMode,
                        _session.blockSize,
                      ),
                      style: _studioBodyStyle(context),
                    ),
                  ] else
                    _playbackEditor(confirmedMovieOnly),
                ],
              );
              if (constraints.maxWidth < 760) {
                return Column(
                  children: [identity, SizedBox(height: 12), playback],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 9, child: identity),
                  SizedBox(width: 24),
                  Expanded(flex: 11, child: playback),
                ],
              );
            },
          ),
          if (widget.hasNumberConflict)
            Align(
              alignment: Alignment.centerLeft,
              child: LineupInlineLink(
                onPressed: _saving || !widget.hasFreeNumber
                    ? null
                    : widget.onUseNext,
                child: const Text('Use next available'),
              ),
            ),
          if (handheld)
            if (_playbackNote case final note?) ...[
              if (_session.playbackMode == PlaybackMode.block)
                SizedBox(height: 12),
              _playbackNoteText(note),
            ],
          if (handheld && _session.generated) ...[
            SizedBox(height: 12),
            FactsText(
              'Generator recipe: ${widget.sourceSummary}. Schedule timing stays the same.',
              style: _studioSupportStyle(context),
            ),
          ],
        ],
      ),
    );
  }

  /// Why Mini-marathons can't be chosen, or can't play this source.
  String? get _playbackNote => _session.generated
      ? null
      : _session.playbackMode == PlaybackMode.block
      ? widget.hasShowGrouping
            ? null
            : 'Mini-marathons needs episodes grouped by show title or show artwork. Choose another rhythm or add grouped episodes.'
      : widget.confirmedMovieOnly
      ? 'Mini-marathons are available when this source includes episodes with series information.'
      : null;

  Widget _playbackNoteText(String note) => _StudioRowFocus(
    child: Focus(
      child: Semantics(
        key: const Key('studio-mini-marathon-explanation'),
        focusable: true,
        child: Padding(
          padding: _StudioRowFocus.clearance(context, vertical: true),
          child: Builder(
            builder: (context) =>
                Text(note, style: _studioSupportStyle(context)),
          ),
        ),
      ),
    ),
  );

  Widget _playbackEditor(bool confirmedMovieOnly) => LayoutBuilder(
    builder: (context, constraints) {
      final handheld = DeviceProfile.of(context).isHandheld;
      final block = _session.playbackMode == PlaybackMode.block;
      final inline =
          block &&
          constraints.maxWidth >= 740 &&
          MediaQuery.textScalerOf(context).scale(14) <= 21;
      final note = handheld ? null : _playbackNote;
      final order = _studioSelect<PlaybackMode>(
        context,
        label: 'Playback order',
        key: const Key('studio-playback-order'),
        value: _session.playbackMode,
        choices: [
          const HandheldChoice(value: PlaybackMode.shuffle, label: 'Shuffle'),
          const HandheldChoice(
            value: PlaybackMode.sequential,
            label: 'In order',
          ),
          HandheldChoice(
            value: PlaybackMode.block,
            enabled:
                !confirmedMovieOnly ||
                _session.playbackMode == PlaybackMode.block,
            label: 'Mini-marathons',
          ),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value == null) return;
                if (handheld && value == _session.playbackMode) return;
                _changed(() {
                  _session.playbackMode = value;
                  // Duplicate recipes retain even an inactive block size.
                  if (!handheld || value == PlaybackMode.block) {
                    _session.blockSize ??= 3;
                  }
                });
              },
      );
      return Wrap(
        spacing: 12,
        runSpacing: 16,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: inline ? constraints.maxWidth - 474 : constraints.maxWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                order,
                if (note != null && !inline) ...[
                  const SizedBox(height: 8),
                  _playbackNoteText(note),
                ],
              ],
            ),
          ),
          if (block) ...[
            SizedBox(
              width: inline ? 220 : constraints.maxWidth,
              child: _studioSelect<int>(
                context,
                label: 'Episodes per block',
                key: const Key('studio-block-size'),
                value:
                    (_session.blockSize ?? 3) >= 2 &&
                        (_session.blockSize ?? 3) <= 5
                    ? _session.blockSize ?? 3
                    : null,
                choices: [
                  for (var size = 2; size <= 5; size++)
                    HandheldChoice(value: size, label: '$size'),
                ],
                onChanged: _saving
                    ? null
                    : (value) => _changed(() => _session.blockSize = value),
              ),
            ),
            SizedBox(
              width: inline ? 230 : constraints.maxWidth,
              child: _StudioRowFocus(
                child: SwitchListTile(
                  key: const Key('studio-include-specials'),
                  contentPadding: _StudioRowFocus.clearance(context),
                  value: _session.includeSpecials,
                  title: const Text('Include specials'),
                  onChanged: _saving
                      ? null
                      : (value) =>
                            _changed(() => _session.includeSpecials = value),
                ),
              ),
            ),
            if (note != null && inline)
              SizedBox(
                width: constraints.maxWidth,
                child: _playbackNoteText(note),
              ),
            if (_session.includeSpecials)
              Text(
                'Season 0 specials play after regular seasons.',
                style: _studioSupportStyle(context),
              ),
          ],
        ],
      );
    },
  );
}

class _IdentityName extends StatelessWidget {
  const _IdentityName({required this.stacked, required this.child});

  final bool stacked;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      stacked ? child : Expanded(child: child);
}
