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
  final _filterKey = GlobalKey<_StudioFilterEditorState>();
  final _manualKey = GlobalKey<_StudioManualEditorState>();
  BuildContext? _programmingContext;
  final _reveal = _StudioProgramReveal();
  double _pickerMinimumHeight = 0;
  bool _selectionPending = false;
  ChannelStudioDraft get _session => widget.draft;
  bool get _saving => widget.saving;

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
    key: choice == _session.sourceChoice ? _sourceFocusKey : null,
  );

  void _selectSource(StudioSourceChoice? choice) {
    if (choice == _session.sourceChoice) return;
    _picker.close(notify: false);
    _selectionPending = false;
    _session.sourceChoice = choice;
    _publishPending();
    widget.onChanged();
  }

  @override
  void dispose() {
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

  Widget _programmingCard() {
    final roles = LineupTheme.of(context);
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
                  _session.sourceReadOnly ||
                  DeviceProfile.of(context).isHandheld)
                Text(
                  widget.sourceLabel,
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
          ] else ...[
            if (_session.source is MixedSource &&
                _session.sourceChoice == null) ...[
              widget.inventoryStatus,
              Text(
                'This mixed source is preserved exactly. Choose a source below only if you want to replace it.',
                style: _studioSupportStyle(context),
              ),
              SizedBox(height: 8),
            ],
            if (handheldStacked(context))
              _sourceRows(
                libraryActive
                    ? StudioSourceChoice.library
                    : _session.sourceChoice,
              )
            else
              LayoutBuilder(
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
                  onChanged: widget.onChanged,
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
                  widget.onChanged();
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
                  onChanged: widget.onChanged,
                  onSelectionPendingChanged: _selectionChanged,
                ),
              ),
            ),
            if (_session.sourceChoice == null)
              _studioSourceExplanation(context, widget.sourceExplanation),
          ],
        ],
      ),
    );
  }
}
