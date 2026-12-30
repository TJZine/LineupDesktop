part of '../channel_studio_view.dart';

class _StudioProgramming extends StatefulWidget {
  const _StudioProgramming({
    required this.draft,
    required this.inventory,
    required this.controller,
    required this.readInventory,
    required this.selectedLibraries,
    required this.libraries,
    required this.channels,
    required this.name,
    required this.sourceLabel,
    required this.describeSource,
    required this.sourceExplanation,
    required this.programmingError,
    required this.inventoryStatus,
    required this.saving,
    required this.sourceRevision,
    required this.resolvedPrograms,
    required this.onChanged,
    required this.onPendingChanged,
    required this.onOpenChannel,
    super.key,
  });
  final ChannelStudioDraft draft;
  final _StudioInventory inventory;
  final LineupController controller;
  final _StudioInventory Function() readInventory;
  final List<PlexLibrary> selectedLibraries;
  final List<PlexLibrary> libraries;
  final List<Channel> channels;
  final String name;
  final String sourceLabel;
  final String Function(ContentSource) describeSource;
  final String? sourceExplanation;
  final String? programmingError;
  final Widget inventoryStatus;
  final bool saving;
  final int sourceRevision;

  /// What the source resolves to, in order, or null when it can't.
  final List<ChannelItem>? resolvedPrograms;
  final VoidCallback onChanged;
  final ValueChanged<_StudioPendingChoice?> onPendingChanged;
  final Future<void> Function(Channel)? onOpenChannel;
  @override
  State<_StudioProgramming> createState() => _StudioProgrammingState();
}

class _StudioProgrammingState extends State<_StudioProgramming> {
  late final _FilterPickerController _picker;
  final _radioFocus = <StudioSourceChoice, FocusNode>{};
  final _sourceFocusKey = GlobalKey();
  final _choicesKey = GlobalKey();
  final _filterKey = GlobalKey<_StudioFilterEditorState>();
  final _manualKey = GlobalKey<_StudioManualEditorState>();
  BuildContext? _programmingContext;
  final _reveal = _StudioProgramReveal();
  double _pickerMinimumHeight = 0;
  bool _selectionPending = false;
  final _mixFocus = FocusNode(debugLabel: 'Replace source or keep the mix');

  /// The version whose mix shows the source choices. A saved or loaded version
  /// is another one, so its mix starts closed. The draft doesn't change until a
  /// source is chosen.
  ({String id, Channel? base})? _replacingMixOf;
  ChannelStudioDraft get _session => widget.draft;
  bool get _saving => widget.saving;
  ({String id, Channel? base}) get _version =>
      (id: _session.id, base: _session.expectedBase);

  @override
  void initState() {
    super.initState();
    _picker = _FilterPickerController(onOpening: _retainProgrammingHeight);
    _picker.addListener(_pickerChanged);
  }

  void focusSourceChoice() {
    final selected = _session.sourceChoice;
    final radio =
        _radioFocus[selected == StudioSourceChoice.filter
            ? StudioSourceChoice.library
            : selected ?? StudioSourceChoice.library];
    if (radio?.context != null) {
      radio!.requestFocus();
      return;
    }
    final sourceContext = _sourceFocusKey.currentContext;
    if (sourceContext != null &&
        ModalRoute.of(sourceContext)?.isCurrent != false) {
      Focus.of(sourceContext).requestFocus();
    }
  }

  @override
  void didUpdateWidget(_StudioProgramming oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceRevision != widget.sourceRevision) {
      _picker.close(notify: false);
      _selectionPending = false;
    }
  }

  void _retainProgrammingHeight() {
    final box = _programmingContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) _pickerMinimumHeight = box.size.height;
  }

  void _pickerChanged() {
    setState(() {});
    _publishPending();
  }

  void _selectionChanged(bool value) {
    _selectionPending = value;
    _publishPending();
  }

  void _publishPending() => widget.onPendingChanged(
    _selectionPending ? _StudioPendingChoice.selection : null,
  );

  bool cancelPendingChoice() {
    final key = _picker.activeKey;
    if (key != null) {
      final forBrowse = _picker.forBrowse;
      if (forBrowse) {
        final owner = _manualKey.currentState;
        if (owner != null) return owner._cancelPendingFilter();
      } else {
        final owner = _filterKey.currentState;
        if (owner != null) return owner._cancelPendingFilter();
      }
      _picker.close();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (forBrowse) {
          _manualKey.currentState?._restoreFilterFocus(key);
        } else {
          _filterKey.currentState?._restoreFilterFocus(key);
        }
      });
      return true;
    }
    if (_selectionPending) {
      final manual = _manualKey.currentState;
      return manual?.cancelPendingChoice() ?? true;
    }
    return false;
  }

  Widget _sourceChoiceLabel(StudioSourceChoice choice, String label) => Text(
    label,
    key: choice == (_session.sourceChoice ?? StudioSourceChoice.library)
        ? _sourceFocusKey
        : null,
  );

  void _replaceMix() {
    setState(() => _replacingMixOf = _version);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      focusSourceChoice();
      // Every choice where they fit, and always the focused one.
      _showInView([
        _choicesKey.currentContext,
        _radioFocus[StudioSourceChoice.library]?.context ??
            _sourceFocusKey.currentContext,
      ]);
    });
  }

  void _keepMix() {
    setState(() => _replacingMixOf = null);
    // The other choices stay in the draft, as after any source switch.
    _selectSource(null);
    _mixFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _showInView([_mixFocus.context]),
    );
  }

  /// Scrolls only as far as each control needs, the last one with priority.
  void _showInView(List<BuildContext?> controls) {
    for (final control in controls) {
      if (control == null || !control.mounted) continue;
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(Scrollable.ensureVisible(control, alignmentPolicy: policy));
      }
    }
  }

  void _selectSource(StudioSourceChoice? choice) {
    if (choice == _session.sourceChoice) return;
    _picker.close(notify: false);
    _selectionPending = false;
    _holdMixAction();
    _session.sourceChoice = choice;
    _publishPending();
    widget.onChanged();
  }

  void _editorChanged() {
    _holdMixAction();
    widget.onChanged();
  }

  /// Whether the chosen source is there to replace a mix. Until then the
  /// heading names the mix.
  bool get _replacementResolves => switch (_session.sourceChoice) {
    StudioSourceChoice.library ||
    StudioSourceChoice.filter => widget.selectedLibraries.any(
      (library) => library.id == _session.filterLibraryId,
    ),
    StudioSourceChoice.playlist => widget.inventory.playlists.any(
      (playlist) => playlist.id == _session.playlistId,
    ),
    StudioSourceChoice.handPicked => _session.rundown.occurrences.isNotEmpty,
    null => false,
  };

  /// Keeps the button and the choices below it where they are when the lines
  /// above change out of sight.
  void _holdMixAction() {
    if (_session.source is! MixedSource) return;
    final scrollable = Scrollable.maybeOf(context);
    final viewport = scrollable?.context.findRenderObject();
    double? top(BuildContext? of) => switch (of?.findRenderObject()) {
      final RenderBox box when box.attached =>
        box.localToGlobal(Offset.zero, ancestor: viewport).dy,
      _ => null,
    };
    final heading = top(context);
    final before = top(_mixFocus.context);
    if (scrollable == null || before == null || heading == null) return;
    if (heading >= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final after = mounted ? top(_mixFocus.context) : null;
      if (after == null || after == before) return;
      final position = scrollable.position;
      position.jumpTo(
        (position.pixels + after - before).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  void dispose() {
    _mixFocus.dispose();
    for (final node in _radioFocus.values) {
      node.dispose();
    }
    _picker.removeListener(_pickerChanged);
    _picker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) {
      _programmingContext = context;
      return ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: _picker.activeKey == null ? 0 : _pickerMinimumHeight,
        ),
        child: _programmingCard(),
      );
    },
  );
  Widget _sourceRows(StudioSourceChoice? selected) =>
      RadioGroup<StudioSourceChoice>(
        key: const Key('studio-source-choices'),
        groupValue: selected,
        onChanged: _selectSource,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            for (final (choice, label) in const [
              (StudioSourceChoice.library, 'Library'),
              (StudioSourceChoice.playlist, 'Plex playlist'),
              (StudioSourceChoice.handPicked, 'Hand-picked'),
            ])
              HandheldRadioRow(
                value: choice,
                title: label,
                selected: choice == selected,
                focusNode: _radioFocus.putIfAbsent(choice, FocusNode.new),
                toggleable: _session.source is MixedSource,
                enabled: !_saving,
              ),
          ],
        ),
      );

  List<Widget> _readOnlyPrograms() {
    final programs = widget.resolvedPrograms ?? const <ChannelItem>[];
    return [
      Text(
        'Programming and playback order are read-only and will be preserved exactly.',
        style: _studioSupportStyle(context),
      ),
      if (widget.inventoryStatus is _StudioInventoryStatus ||
          widget.sourceExplanation != null)
        const SizedBox(height: 8),
      widget.inventoryStatus,
      _studioSourceExplanation(context, widget.sourceExplanation),
      ..._mixSummary(),
      if (programs.isNotEmpty) ...[
        const SizedBox(height: 16),
        _StudioProgramList(
          controller: widget.controller,
          reveal: _reveal,
          rule: canonicalSourceIdentity(_session.source),
          count: programs.length,
          countLabel: _studioProgramCount(programs.length, 'matching'),
          programAt: (index) {
            final item = programs[index];
            return (
              title: item.title,
              facts: _studioProgramFacts(
                series: item.showTitle,
                season: item.seasonNumber,
                episode: item.episodeNumber,
                duration: item.duration,
              ),
              artwork: item.poster,
            );
          },
        ),
      ],
    ];
  }

  List<Widget> _mixSummary() => switch (_session.source) {
    final MixedSource mix => [
      const SizedBox(height: 8),
      _StudioMixSummary(mix: mix, describe: widget.describeSource),
    ],
    _ => const [],
  };

  /// A custom channel's mix, and the way to its replacement and back.
  List<Widget> _mixEditor({required bool replacing}) => [
    if (_session.sourceChoice == null) widget.inventoryStatus,
    if (_replacementResolves)
      FactsText(
        'Being replaced · ${widget.describeSource(_session.source)}',
        style: _studioSupportStyle(context),
      ),
    ..._mixSummary(),
    const SizedBox(height: 12),
    if (_session.sourceChoice == null && widget.sourceExplanation != null) ...[
      _studioSourceExplanation(context, widget.sourceExplanation),
      const SizedBox(height: 8),
    ],
    Text(
      replacing
          ? 'This replaces the whole mix, not just one of its sources.'
          : 'The sources in a mix can’t be edited one by one.',
      style: _studioSupportStyle(context),
    ),
    const SizedBox(height: 12),
    Align(
      // The lines above come and go. A rebuilt button wouldn't show the focus
      // its node already has.
      key: const Key('studio-mix-action-row'),
      alignment: Alignment.centerLeft,
      child: LineupFocusReveal(
        child: LineupTouchTarget.button(
          OutlinedButton(
            key: const Key('studio-mix-action'),
            focusNode: _mixFocus,
            onPressed: _saving
                ? null
                : replacing
                ? _keepMix
                : _replaceMix,
            child: Text(replacing ? 'Keep the mix' : 'Replace source'),
          ),
        ),
      ),
    ),
    if (replacing) const SizedBox(height: 16),
  ];

  Widget _programmingCard() {
    final roles = LineupTheme.of(context);
    final mixed = _session.source is MixedSource;
    final replacing =
        mixed && (_replacingMixOf == _version || _session.sourceChoice != null);
    final namesMix = mixed && !_replacementResolves;
    final libraryActive =
        _session.sourceChoice == StudioSourceChoice.library ||
        _session.sourceChoice == StudioSourceChoice.filter;
    final manualActive = _session.sourceChoice == StudioSourceChoice.handPicked;
    return DefaultTextStyle.merge(
      style: _studioBodyStyle(context),
      child: Column(
        key: const Key('studio-programming'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 16,
            runSpacing: 4,
            children: [
              Text('Programming', style: _studioSectionHeadingStyle(context)),
              // The Channel programs tab carries a hand-picked count.
              if (!manualActive ||
                  namesMix ||
                  _session.sourceReadOnly ||
                  DeviceProfile.of(context).isHandheld)
                Text(
                  namesMix
                      ? widget.describeSource(_session.source)
                      : widget.sourceLabel,
                  style: _studioSupportStyle(
                    context,
                    color: roles.secondaryText,
                  ),
                ),
            ],
          ),
          SizedBox(height: 16),
          if (_session.sourceReadOnly && !DeviceProfile.of(context).isHandheld)
            ..._readOnlyPrograms()
          else if (_session.sourceReadOnly) ...[
            Text(
              'Programming is read-only and will be preserved exactly.',
              style: _studioSupportStyle(context),
            ),
            _studioSourceExplanation(context, widget.sourceExplanation),
            ..._mixSummary(),
          ] else ...[
            if (mixed) ..._mixEditor(replacing: replacing),
            if (mixed && !replacing)
              const SizedBox.shrink()
            else if (handheldStacked(context))
              KeyedSubtree(
                key: _choicesKey,
                child: _sourceRows(
                  libraryActive
                      ? StudioSourceChoice.library
                      : _session.sourceChoice,
                ),
              )
            else
              LayoutBuilder(
                key: _choicesKey,
                builder: (context, constraints) =>
                    LineupSegmentedControl<StudioSourceChoice>(
                      key: const Key('studio-source-choices'),
                      expanded: true,
                      direction:
                          MediaQuery.textScalerOf(context).scale(14) > 21 ||
                              constraints.maxWidth < 480
                          ? Axis.vertical
                          : Axis.horizontal,
                      multiSelectionEnabled: false,
                      emptySelectionAllowed: _session.source is MixedSource,
                      segments: [
                        ButtonSegment(
                          value: StudioSourceChoice.library,
                          label: _sourceChoiceLabel(
                            StudioSourceChoice.library,
                            'Library',
                          ),
                        ),
                        ButtonSegment(
                          value: StudioSourceChoice.playlist,
                          label: _sourceChoiceLabel(
                            StudioSourceChoice.playlist,
                            'Plex playlist',
                          ),
                        ),
                        ButtonSegment(
                          value: StudioSourceChoice.handPicked,
                          label: _sourceChoiceLabel(
                            StudioSourceChoice.handPicked,
                            'Hand-picked',
                          ),
                        ),
                      ],
                      selected: {?_session.sourceChoice},
                      showSelectedIcon: false,
                      onSelectionChanged: _saving
                          ? null
                          : (value) => _selectSource(value.singleOrNull),
                    ),
              ),
            SizedBox(height: 8),
            // Retain completed searches and browser filters across source switches.
            // Inactive editors retain State without building inventory-derived controls.
            Offstage(
              offstage: !libraryActive,
              child: ExcludeFocus(
                excluding: !libraryActive,
                child: _StudioFilterEditor(
                  controller: widget.controller,
                  key: _filterKey,
                  draft: _session,
                  active: libraryActive,
                  inventory: widget.inventory,
                  selectedLibraries: widget.selectedLibraries,
                  libraries: widget.libraries,
                  picker: _picker,
                  saving: _saving,
                  inventoryStatus: widget.inventoryStatus,
                  sourceExplanation: widget.sourceExplanation,
                  programmingError: widget.programmingError,
                  onChanged: _editorChanged,
                ),
              ),
            ),
            if (_session.sourceChoice == StudioSourceChoice.playlist)
              _StudioPlaylist(
                playlists: widget.inventory.playlists,
                selectedId: _session.playlistId,
                otherUses: widget.channels.where(
                  (channel) =>
                      channel.id != _session.id &&
                      channel.source is PlaylistSource &&
                      (channel.source as PlaylistSource).playlistId ==
                          _session.playlistId,
                ),
                saving: _saving,
                inventoryStatus: widget.inventoryStatus,
                sourceExplanation: widget.sourceExplanation,
                onChanged: (value) {
                  _session.playlistId = value;
                  _editorChanged();
                },
                onOpenChannel: widget.onOpenChannel,
              ),
            Offstage(
              offstage: !manualActive,
              child: ExcludeFocus(
                excluding: !manualActive,
                child: _StudioManualEditor(
                  controller: widget.controller,
                  key: _manualKey,
                  rundown: _session.rundown,
                  inventory: widget.inventory,
                  readInventory: widget.readInventory,
                  selectedLibraries: widget.selectedLibraries,
                  libraries: widget.libraries,
                  picker: _picker,
                  saving: _saving,
                  active: manualActive,
                  sourceRevision: widget.sourceRevision,
                  name: widget.name,
                  inventoryStatus: widget.inventoryStatus,
                  sourceExplanation: widget.sourceExplanation,
                  onChanged: _editorChanged,
                  onSelectionPendingChanged: _selectionChanged,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A mix's sources in order, one row each. A mix inside it keeps its own rows
/// together below its name.
class _StudioMixSummary extends StatelessWidget {
  const _StudioMixSummary({required this.mix, required this.describe});
  final MixedSource mix;
  final String Function(ContentSource) describe;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('studio-mix-summary'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _rows(context, mix),
  );

  List<Widget> _rows(BuildContext context, MixedSource mix) => [
    for (final source in mix.sources) ...[
      _row(context, describe(source)),
      if (source is MixedSource)
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _rows(context, source),
          ),
        ),
    ],
  ];

  Widget _row(BuildContext context, String label) {
    final profile = DeviceProfile.of(context);
    final row = Padding(
      padding: EdgeInsets.symmetric(
        vertical: 8,
        horizontal: profile.isTv ? 8 : 0,
      ),
      child: Builder(
        builder: (context) =>
            FactsText(label, style: _studioBodyStyle(context)),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: LineupTheme.of(context).subtleBorder),
        ),
      ),
      child: profile.isHandheld
          ? row
          : _StudioReadingRow(focusNode: null, child: row),
    );
  }
}
