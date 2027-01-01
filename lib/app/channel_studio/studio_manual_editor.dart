part of '../channel_studio_view.dart';

class _StudioManualEditor extends StatefulWidget {
  const _StudioManualEditor({
    required this.rundown,
    required this.inventory,
    required this.controller,
    required this.readInventory,
    required this.selectedLibraries,
    required this.libraries,
    required this.picker,
    required this.saving,
    required this.active,
    required this.sourceRevision,
    required this.name,
    required this.inventoryStatus,
    required this.sourceExplanation,
    required this.onChanged,
    required this.onSelectionPendingChanged,
    super.key,
  });
  final ManualRundown rundown;
  final _StudioInventory inventory;
  final LineupController controller;
  final _StudioInventory Function() readInventory;
  final List<PlexLibrary> selectedLibraries;
  final List<PlexLibrary> libraries;
  final _FilterPickerController picker;
  final bool saving;
  final bool active;
  final int sourceRevision;
  final String name;
  final Widget inventoryStatus;
  final String? sourceExplanation;
  final VoidCallback onChanged;
  final ValueChanged<bool> onSelectionPendingChanged;
  @override
  State<_StudioManualEditor> createState() => _StudioManualEditorState();
}

class _StudioManualEditorState extends State<_StudioManualEditor>
    with _StudioFilterControls<_StudioManualEditor> {
  static const _countAnnouncementDelay = Duration(milliseconds: 300);
  final _search = TextEditingController();
  final _rundownSearch = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Search programming');
  final _rundownSearchFocus = FocusNode(debugLabel: 'Search channel programs');
  final _rundownFocus = <ManualOccurrence, FocusNode>{};
  final _showSelectedFocus = FocusNode(debugLabel: 'Show selected');
  final _cancelSelectionFocus = FocusNode(debugLabel: 'Cancel selection');
  final _browseScroll = ScrollController();
  final _rundownScroll = ScrollController();
  int _moveGeneration = 0;
  final _browseSelection = <String>{};
  final _browseSelectionItems = <String, PlexMediaItem>{};
  final _manualFilters = <LibraryFilter, List<String>>{};
  String? _manualLibraryId;
  String? _manualMediaType;
  bool _manualRundown = false;
  bool _browseSelecting = false;
  bool _showBrowseSelected = false;
  Timer? _countAnnouncementTimer;
  String _settledCountLabel = '';
  late _StudioInventory _inventorySnapshot;
  @override
  _StudioInventory get _playableInventory => _inventorySnapshot;
  set _playableInventory(_StudioInventory value) => _inventorySnapshot = value;
  ManualRundown get _rundown => widget.rundown;
  @override
  _FilterPickerController get _picker => widget.picker;
  @override
  List<PlexLibrary> get _selectedLibraries => widget.selectedLibraries;
  @override
  List<PlexLibrary> get _libraries => widget.libraries;
  @override
  bool get _saving => widget.saving;
  @override
  bool get _browse => true;
  @override
  Map<LibraryFilter, List<String>> get _currentFilters => _manualFilters;
  @override
  String? get _currentLibraryId => _manualLibraryId;
  @override
  String? get _currentMediaType => _manualMediaType;
  @override
  String get _currentSearch => _search.text;
  @override
  bool get _includeWatched => true;
  @override
  void _filtersChanged(VoidCallback apply) => _browseChanged(apply);

  @override
  void initState() {
    super.initState();
    _playableInventory = widget.inventory;
    _manualRundown = _rundown.occurrences.isNotEmpty;
  }

  @override
  void didUpdateWidget(_StudioManualEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _playableInventory = widget.inventory;
    if (oldWidget.sourceRevision != widget.sourceRevision) {
      _retireRemovedFocus(_rundownFocus.keys.toList(growable: false));
      _manualRundown = _rundown.occurrences.isNotEmpty;
      _manualLibraryId = null;
      _manualMediaType = null;
      _manualFilters.clear();
    }
    if (oldWidget.active && !widget.active) {
      _clearSelection();
    }
  }

  void _refreshPlayableInventory() {
    _playableInventory = widget.readInventory();
  }

  void _changed([VoidCallback? apply]) {
    setState(() {
      apply?.call();
    });
    widget.onChanged();
  }

  void _browseChanged([VoidCallback? apply]) {
    setState(apply ?? () {});
    _scheduleCountAnnouncement();
  }

  void _scheduleCountAnnouncement() {
    _countAnnouncementTimer?.cancel();
    _countAnnouncementTimer = Timer(_countAnnouncementDelay, () {
      if (mounted) setState(() => _settledCountLabel = _countLabel);
    });
  }

  void _setSelecting(bool value) {
    setState(() => _browseSelecting = value);
    widget.onSelectionPendingChanged(value);
  }

  void _clearSelection() {
    _browseSelecting = false;
    _browseSelection.clear();
    _browseSelectionItems.clear();
    _showBrowseSelected = false;
  }

  void _cancelSelection() {
    setState(_clearSelection);
    widget.onSelectionPendingChanged(false);
  }

  bool cancelPendingChoice() {
    if (_showBrowseSelected) {
      _setShowBrowseSelected(false);
      return true;
    }
    if (_browseSelecting) {
      _cancelSelection();
      return true;
    }
    return false;
  }

  Widget _pendingHint() => Semantics(
    liveRegion: true,
    child: Text(_pendingProgrammingHint, style: _studioSupportStyle(context)),
  );
  @override
  void dispose() {
    _countAnnouncementTimer?.cancel();
    _search.dispose();
    _rundownSearch.dispose();
    _searchFocus.dispose();
    _rundownSearchFocus.dispose();
    _showSelectedFocus.dispose();
    _cancelSelectionFocus.dispose();
    _browseScroll.dispose();
    _rundownScroll.dispose();
    for (final node in _rundownFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    // Reuse one immutable snapshot for this projection and its row closures.
    final entries = _rundown.occurrences;
    final inventory = _playableInventory.byId.values;
    final inventoryById = _playableInventory.byId;
    final facets = _facetOptions(_manualLibraryId, inventory: inventory);
    final visible = _filteredInventory(
      inventory: inventory,
      libraryId: _manualLibraryId,
      mediaType: _manualMediaType,
      filters: _manualFilters,
      search: _search.text,
    );
    final shown = _showBrowseSelected
        ? _browseSelection
              .map(
                (id) =>
                    _playableInventory.byId[id] ?? _browseSelectionItems[id],
              )
              .nonNulls
              .toList(growable: false)
        : visible;
    final unavailableSelections = _browseSelection
        .where((id) => !_playableInventory.byId.containsKey(id))
        .length;
    final selectedIds = entries.map((entry) => entry.id).toSet();
    final rundownQuery = _rundownSearch.text.trim().toLowerCase();
    final rundownEntries = _manualRundown
        ? _visibleRundownEntries(entries, inventoryById, rundownQuery)
        : const <({ManualOccurrence entry, int index})>[];
    final countLabel = _formatCountLabel(visible.length, entries.length);
    final rundownControls = DeviceProfile.of(context).isTv
        ? 'Use Move to… or the arrows on each program to reorder'
        : 'Alt+Up/Down reorders · Delete removes${rundownQuery.isEmpty ? '' : ' · Clear search to drag reorder'}';
    final handheld = DeviceProfile.of(context).isHandheld;
    final stages = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        LineupTab(
          key: const Key('studio-manual-browse-stage'),
          selected: !_manualRundown,
          label: 'Browse library',
          count: visible.length,
          onPressed: _saving
              ? null
              : () => setState(() => _manualRundown = false),
        ),
        LineupTab(
          key: const Key('studio-manual-rundown-stage'),
          selected: _manualRundown,
          label: 'Channel programs',
          count: entries.length,
          onPressed: _saving
              ? null
              : () => setState(() => _manualRundown = true),
        ),
      ],
    );
    final select = _manualRundown || _browseSelecting
        ? null
        : OutlinedButton(
            onPressed: _saving ? null : () => _setSelecting(true),
            child: const Text('Select'),
          );
    return LineupCompactControls(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.inventoryStatus,
          if (handheld) ...[
            stages,
            SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                FactsText(countLabel, style: _studioSupportStyle(context)),
                ?select,
              ],
            ),
          ] else
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [stages, ?select],
            ),
          if (_settledCountLabel.isNotEmpty)
            Semantics(
              liveRegion: true,
              label: _settledCountLabel,
              child: const SizedBox.shrink(),
            ),
          _studioSourceExplanation(context, widget.sourceExplanation),
          SizedBox(height: 12),
          if (!_manualRundown && _activeFilterKey != null)
            _filterPickerPanel(_activeFilterKey!)
          else if (!_manualRundown) ...[
            LineupField(
              label: 'Search',
              child: LineupTextFieldActivation(
                focusNode: _searchFocus,
                enabled: !_saving,
                builder: (fieldContext, fieldFocus, finishEditing) => TextField(
                  key: const Key('studio-search'),
                  controller: _search,
                  focusNode: fieldFocus,
                  onEditingComplete: finishEditing,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    hintText: 'Search title or show title',
                  ),
                  onChanged: (_) => _browseChanged(),
                ),
              ),
            ),
            SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 960
                    ? 4
                    : constraints.maxWidth >= 700
                    ? 3
                    : constraints.maxWidth >= 480
                    ? 2
                    : 1;
                final double gap = 12;
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: 16,
                  children: [
                    SizedBox(
                      width: width,
                      child: _libraryDropdown(
                        key: const Key('studio-manual-library'),
                        value: _manualLibraryId,
                        allowAll: true,
                        onChanged: (value) =>
                            _browseChanged(() => _manualLibraryId = value),
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _studioSelect<String>(
                        context,
                        label: 'Media type',
                        key: const Key('studio-media-type'),
                        value: _manualMediaType ?? '',
                        style: _studioBodyStyle(context),
                        decoration: const InputDecoration(
                          hintText: 'All types',
                        ),
                        choices: [
                          const HandheldChoice(value: '', label: 'All types'),
                          for (final type
                              in inventory.map((item) => item.type).toSet())
                            HandheldChoice(value: type, label: type),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => _browseChanged(
                                () => _manualMediaType = value?.isEmpty == true
                                    ? null
                                    : value,
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
            SizedBox(height: 12),
            _filterChips(facets, browse: true),
            if (_manualFilters.isNotEmpty)
              Text(_studioFilterRule, style: _studioSupportStyle(context)),
            SizedBox(height: 12),
            if (_browseSelecting) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FactsText(
                    '${_browseSelection.length} selected${_browseSelection.where((id) => !visible.any((item) => item.id == id)).isEmpty ? '' : ' · selections outside this view'}${unavailableSelections == 0 ? '' : ' · $unavailableSelections unavailable; retained off air if added'}',
                    style: _studioSupportStyle(context),
                  ),
                  TextButton(
                    focusNode: _showSelectedFocus,
                    onPressed: _saving || _browseSelection.isEmpty
                        ? null
                        : () => _setShowBrowseSelected(true),
                    child: const Text('Show selected'),
                  ),
                  if (_showBrowseSelected)
                    TextButton(
                      key: const Key('studio-back-to-results'),
                      onPressed: () => _setShowBrowseSelected(false),
                      child: const Text('Back to results'),
                    ),
                  TextButton(
                    key: const Key('studio-cancel-selection'),
                    focusNode: _cancelSelectionFocus,
                    onPressed: _cancelSelection,
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saving || _browseSelection.isEmpty
                        ? null
                        : _addBrowseSelected,
                    child: Text('Add selected (${_browseSelection.length})'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _pendingHint(),
            ] else if (_rundown.canUndo)
              Wrap(
                children: [
                  TextButton(
                    onPressed: _saving ? null : _undoLastAddition,
                    child: const Text('Undo last addition'),
                  ),
                ],
              ),
            if (shown.isEmpty)
              Text(
                _studioNoMatchMessage(
                  search: _search.text,
                  hasFilters:
                      _manualFilters.isNotEmpty ||
                      _manualLibraryId != null ||
                      _manualMediaType != null,
                  includeWatched: _includeWatched,
                ),
                style: _studioSupportStyle(context),
              ),
            SizedBox(
              height: _studioSize(context, 300, 300),
              child: ListView.builder(
                key: const Key('studio-results'),
                controller: _browseScroll,
                itemCount: shown.length,
                itemBuilder: (context, index) {
                  final item = shown[index];
                  final available = _playableInventory.byId.containsKey(
                    item.id,
                  );

                  final browseCheckbox = Checkbox(
                    value: _browseSelection.contains(item.id),
                    onChanged: _saving || selectedIds.contains(item.id)
                        ? null
                        : (_) => _toggleBrowseSelection(item),
                  );
                  return _StudioBrowseRow(
                    key: ValueKey('browse-row-${item.id}'),
                    // While selecting, the checkbox stands for the row.
                    selecting: _browseSelecting,
                    builder: (context, focusNode) => ListTile(
                      focusNode: focusNode,
                      key: Key('studio-result-${item.id}'),
                      minTileHeight: null,
                      title: Text(
                        item.title,
                        style: _studioBodyStyle(
                          context,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      subtitleTextStyle: _studioSupportStyle(context),
                      subtitle: FactsText(
                        [
                          ..._studioMediaFacts(item),
                          if (!available)
                            'Unavailable — retained off air if added',
                        ].join(' · '),
                      ),
                      leading: handheldStacked(context)
                          ? (_browseSelecting ? browseCheckbox : null)
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_browseSelecting) browseCheckbox,
                                StudioProgramArtwork(
                                  controller: widget.controller,
                                  path: item.thumbPath == null
                                      ? null
                                      : Uri.tryParse(item.thumbPath!),
                                ),
                              ],
                            ),
                      trailing: selectedIds.contains(item.id)
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.check,
                                  size: 20,
                                  color: LineupTheme.of(context).progressFill,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Added',
                                  style: _studioSupportStyle(context),
                                ),
                              ],
                            )
                          : _browseSelecting
                          ? null
                          : _StudioRowActions(
                              child: OutlinedButton(
                                onPressed: _saving
                                    ? null
                                    : () => _addManualItem(item),
                                child: const Text('Add'),
                              ),
                            ),
                      onTap: _saving || selectedIds.contains(item.id)
                          ? null
                          : _browseSelecting
                          ? () => _toggleBrowseSelection(item)
                          : () => _addManualItem(item),
                    ),
                  );
                },
              ),
            ),
          ] else ...[
            TextFieldTapRegion(
              child: Stack(
                children: [
                  LineupTextFieldActivation(
                    focusNode: _rundownSearchFocus,
                    builder: (fieldContext, fieldFocus, finishEditing) =>
                        TextField(
                          key: const Key('studio-rundown-search'),
                          controller: _rundownSearch,
                          focusNode: fieldFocus,
                          onEditingComplete: finishEditing,
                          decoration: InputDecoration(
                            hintText: 'Search channel programs',
                            // Retain InputDecorator's suffix slot, but keep the
                            // action outside the native text field's leaf
                            // semantics.
                            suffixIcon: rundownQuery.isEmpty
                                ? null
                                : const SizedBox.shrink(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                  ),
                  if (rundownQuery.isNotEmpty)
                    PositionedDirectional(
                      end: 0,
                      top: 0,
                      bottom: 0,
                      width: Theme.of(context).visualDensity
                          .effectiveConstraints(
                            const BoxConstraints(
                              minWidth: kMinInteractiveDimension,
                            ),
                          )
                          .minWidth,
                      child: IconButton(
                        tooltip: 'Clear channel program search',
                        onPressed: () {
                          setState(_rundownSearch.clear);
                          _rundownSearchFocus.requestFocus();
                        },
                        icon: Icon(
                          Icons.clear,
                          size: 24,
                          semanticLabel: 'Clear channel program search',
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: 8),
            FactsText(
              entries.isEmpty
                  ? 'No programs selected. Return to Browse library to add programming.'
                  : handheld
                  ? '${rundownEntries.length} of ${entries.length} shown${rundownQuery.isEmpty ? '' : ' · Clear search to drag reorder'}'
                  : [
                      if (rundownQuery.isNotEmpty)
                        '${rundownEntries.length} of ${entries.length} shown',
                      rundownControls,
                    ].join(' · '),
              style: _studioSupportStyle(context),
            ),
            SizedBox(height: 8),
            SizedBox(
              height: rundownEntries.isEmpty ? 0 : 420,
              child: ReorderableListView.builder(
                key: const Key('studio-rundown'),
                scrollController: _rundownScroll,
                buildDefaultDragHandles: false,
                itemCount: rundownEntries.length,
                onReorderItem: _saving || rundownQuery.isNotEmpty
                    ? (_, _) {}
                    : _reorderManual,
                itemBuilder: (context, visibleIndex) {
                  final item = rundownEntries[visibleIndex];
                  return _rundownRow(
                    item.entry,
                    item.index,
                    !inventoryById.containsKey(item.entry.id),
                    inventoryById,
                    dragIndex: rundownQuery.isEmpty ? visibleIndex : null,
                    entries: entries,
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _addManualItem(PlexMediaItem item) {
    if (_saving) return;
    _refreshPlayableInventory();
    final current = _playableInventory.byId[item.id];
    if (current == null) {
      setState(() {});
      return;
    }
    _changed(() => _rundown.addCurrent(current.id, _playableInventory.byId));
  }

  void _toggleBrowseSelection(PlexMediaItem item) => setState(() {
    if (_browseSelection.remove(item.id)) {
      _browseSelectionItems.remove(item.id);
    } else {
      _browseSelection.add(item.id);
      _browseSelectionItems[item.id] = item;
    }
  });

  void _setShowBrowseSelected(bool value) {
    if (!value) LineupFocusScope.endHeldPress(context);
    setState(() => _showBrowseSelected = value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_browseScroll.hasClients) return;
      _browseScroll.jumpTo(0);
      // Back to results has gone. Show selected can be disabled if the
      // last program was unticked while inspecting the selection.
      if (!value && _browseSelecting && LineupFocusScope.visible(context)) {
        _studioFocusInView(
          context,
          _saving || _browseSelection.isEmpty
              ? _cancelSelectionFocus
              : _showSelectedFocus,
        );
      }
    });
  }

  void _addBrowseSelected() {
    if (_saving) return;
    _refreshPlayableInventory();
    _changed(() {
      _rundown.addBatch(
        _browseSelection,
        _playableInventory.byId,
        _browseSelectionItems,
      );
      _browseSelection.clear();
      _browseSelectionItems.clear();
      _browseSelecting = false;
      _showBrowseSelected = false;
    });
    widget.onSelectionPendingChanged(false);
  }

  void _undoLastAddition() {
    if (_saving) return;
    // Focus retirement needs the occurrences from before the mutation.
    final previous = _rundown.occurrences;
    _changed(_rundown.undoLastAddition);
    _retireRemovedFocus(previous);
  }

  List<PlexMediaItem> get _manualMatches => _filteredInventory(
    libraryId: _manualLibraryId,
    mediaType: _manualMediaType,
    filters: _manualFilters,
    search: _search.text,
  );

  String get _countLabel =>
      _formatCountLabel(_manualMatches.length, _rundown.occurrences.length);

  String _formatCountLabel(int matching, int added) => [
    if (_search.text.trim().isNotEmpty ||
        _manualLibraryId != null ||
        _manualMediaType != null ||
        _manualFilters.isNotEmpty)
      '$matching matching',
    '$added added',
  ].join(' · ');

  Widget _rundownRow(
    ManualOccurrence entry,
    int index,
    bool unavailable,
    Map<String, PlexMediaItem> inventoryById, {
    int? dragIndex,
    required List<ManualOccurrence> entries,
  }) {
    final title = _manualEntryTitle(entry, inventoryById);
    final repeatedTitle =
        entries
            .where(
              (candidate) =>
                  _manualEntryTitle(candidate, inventoryById) == title,
            )
            .length >
        1;
    final positionedTitle = repeatedTitle
        ? '$title, item ${index + 1} of ${entries.length}'
        : title;
    final focus = _rundownFocus.putIfAbsent(
      entry,
      () => FocusNode(debugLabel: 'Selected program $positionedTitle'),
    );
    focus.debugLabel = 'Selected program $positionedTitle';
    final liveItem = inventoryById[entry.id];
    final facts = [
      '${index + 1} of ${entries.length}',
      ..._studioProgramFacts(
        series: liveItem?.grandparentTitle ?? entry.item.showTitle,
        season: liveItem?.seasonNumber ?? entry.item.seasonNumber,
        episode: liveItem?.episodeNumber ?? entry.item.episodeNumber,
        duration: liveItem?.duration ?? entry.item.duration,
      ),
    ];
    final actionChildren = <Widget>[
      lineupArrowButton(
        tooltip: 'Move $positionedTitle earlier in $_draftChannelLabel',
        onPressed: _saving || index == 0 ? null : () => _moveManual(entry, -1),
        icon: Icons.arrow_upward,
      ),
      lineupArrowButton(
        tooltip: 'Move $positionedTitle later in $_draftChannelLabel',
        onPressed: _saving || index == entries.length - 1
            ? null
            : () => _moveManual(entry, 1),
        icon: Icons.arrow_downward,
      ),
      LineupTouchTarget(
        onPressed: _saving ? null : () => _moveManualTo(entry),
        child: TextButton(
          onPressed: _saving ? null : () => _moveManualTo(entry),
          child: const Text('Move to…'),
        ),
      ),
      LineupTouchTarget(
        onPressed: _saving ? null : () => _removeManual(entry),
        child: IconButton(
          tooltip: 'Remove from channel',
          onPressed: _saving ? null : () => _removeManual(entry),
          icon: const Icon(Icons.close, semanticLabel: 'Remove from channel'),
        ),
      ),
    ];
    final Widget actionButtons = handheldStacked(context)
        ? Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actionChildren,
          )
        : Row(mainAxisSize: MainAxisSize.min, children: actionChildren);
    final actions = _StudioRowActions(child: actionButtons);
    final tile = LayoutBuilder(
      builder: (context, constraints) {
        final wrapActions =
            DeviceProfile.of(context).isHandheld ||
            constraints.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
                640;
        return ListTile(
          key: entry.occurrence == 1 ? Key('studio-rundown-${entry.id}') : null,
          title: Text(
            title,
            style: _studioBodyStyle(context, fontWeight: FontWeight.w500),
          ),
          subtitleTextStyle: _studioSupportStyle(context),
          minTileHeight: null,
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FactsText(facts.join(' · '), style: _studioSupportStyle(context)),
              if (unavailable)
                Text(
                  'Unavailable — retained until removed',
                  style: _studioSupportStyle(context),
                ),
              if (wrapActions)
                Align(alignment: Alignment.centerRight, child: actions),
            ],
          ),
          trailing: wrapActions ? null : actions,
          leading: handheldStacked(context) && dragIndex == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (dragIndex != null)
                      Tooltip(
                        message: 'Drag $positionedTitle to reorder',
                        child: ReorderableDragStartListener(
                          index: dragIndex,
                          child: const Icon(Icons.drag_handle, size: 24),
                        ),
                      ),
                    if (!handheldStacked(context))
                      StudioProgramArtwork(
                        controller: widget.controller,
                        path: liveItem?.thumbPath == null
                            ? entry.item.poster
                            : Uri.tryParse(liveItem!.thumbPath!),
                      ),
                  ],
                ),
        );
      },
    );
    final row = repeatedTitle
        ? Semantics(
            container: true,
            label:
                '$positionedTitle${unavailable ? ', unavailable — retained until removed' : ''}',
            child: tile,
          )
        : tile;
    return CallbackShortcuts(
      key: ObjectKey(entry),
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
            _moveManual(entry, -1),
        const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
            _moveManual(entry, 1),
        const SingleActivator(LogicalKeyboardKey.delete): () =>
            _removeManual(entry),
      },
      child: DeviceProfile.of(context).isTv
          ? LineupRowSurface(
              selected: false,
              fillNode: focus,
              child: Focus(focusNode: focus, child: row),
            )
          : Focus(
              focusNode: focus,
              child: ListenableBuilder(
                listenable: focus,
                builder: (context, child) {
                  final roles = LineupTheme.of(context);
                  final focusRing = LineupFocusScope.visible(
                    context,
                    focus.hasFocus,
                  );
                  return Container(
                    decoration: BoxDecoration(
                      color: focus.hasFocus ? roles.selectedSurface : null,
                      border: Border(
                        left: BorderSide(
                          color: focus.hasFocus
                              ? roles.progressFill
                              : Colors.transparent,
                          width: 3,
                        ),
                      ),
                      borderRadius: BorderRadius.zero,
                    ),
                    foregroundDecoration: focusRing
                        ? BoxDecoration(
                            border: Border.all(
                              color: roles.focusBorder,
                              width: roles.focusBorderWidth,
                            ),
                          )
                        : null,
                    child: child,
                  );
                },
                child: row,
              ),
            ),
    );
  }

  String _manualEntryTitle(
    ManualOccurrence entry,
    Map<String, PlexMediaItem> inventoryById,
  ) => inventoryById[entry.id]?.title ?? entry.item.title;

  String _manualEntrySearchText(
    ManualOccurrence entry,
    Map<String, PlexMediaItem> inventoryById,
  ) {
    final item = inventoryById[entry.id];
    return [
      item?.title ?? entry.item.title,
      item?.grandparentTitle ?? entry.item.showTitle,
      item?.seasonNumber ?? entry.item.seasonNumber,
      item?.episodeNumber ?? entry.item.episodeNumber,
      entry.id,
    ].join(' ').toLowerCase();
  }

  String get _draftChannelLabel => widget.name.trim().isEmpty
      ? 'new channel'
      : 'channel ${widget.name.trim()}';

  void _moveManual(ManualOccurrence entry, int delta) {
    if (_saving) return;
    final entries = _rundown.occurrences;
    final from = entries.indexOf(entry);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= entries.length) return;
    _changed(() {
      _rundown.move(entry, delta);
    });
    unawaited(_followMove(entry, fromDialog: false));
  }

  void _reorderManual(int from, int to) {
    if (_saving || from == to) return;
    _changed(() => _rundown.reorder(from, to));
  }

  Future<void> _moveManualTo(ManualOccurrence entry) async {
    if (_saving) return;
    final entries = _rundown.occurrences;
    final target = await showDialog<({int index, bool after})>(
      context: context,
      builder: (context) => _MoveProgramDialog(
        entries: entries,
        moving: entry,
        titleFor: (candidate) =>
            _manualEntryTitle(candidate, _playableInventory.byId),
      ),
    );
    if (target == null || !mounted || _saving) return;
    _changed(() {
      _rundown.moveTo(entry, target.index, after: target.after);
    });
    await _followMove(entry, fromDialog: true);
  }

  Future<void> _followMove(
    ManualOccurrence entry, {
    required bool fromDialog,
  }) async {
    final generation = ++_moveGeneration;
    final navigation = LineupFocusScope.navigationGenerationOf(context);
    await WidgetsBinding.instance.endOfFrame;
    bool current() =>
        generation == _moveGeneration &&
        navigation == LineupFocusScope.navigationGenerationOf(context);
    if (!mounted || !current()) return;
    final node = _rundownFocus[entry];
    if (node == null) return;
    if (!LineupFocusScope.visible(context) || handheldStacked(context)) {
      // Arrow clicks already transfer focus to the row. A pointer move via
      // the dialog leaves focus restoration to the route.
      if (!fromDialog) node.requestFocus();
      return;
    }

    // A search can hide the destination. Return to the complete order
    // for a keyboard move, preserving the exact occurrence of a repeat.
    final entries = _rundown.occurrences;
    final index = entries.indexOf(entry);
    if (index < 0) return;
    // Detaching a focused row otherwise restores an old search editor from
    // focus history and can reopen the keyboard during the jump.
    if ((fromDialog || _rundownSearch.text.isNotEmpty) && node.hasFocus) {
      node.unfocus();
    }
    if (_rundownSearch.text.isNotEmpty) setState(_rundownSearch.clear);
    bool active() =>
        mounted &&
        current() &&
        widget.active &&
        _manualRundown &&
        !_saving &&
        _rundownSearch.text.isEmpty &&
        _rundownFocus[entry] == node &&
        LineupFocusScope.visible(context) &&
        ModalRoute.isCurrentOf(context) == true;
    await revealListRow(
      controller: _rundownScroll,
      index: index,
      itemCount: entries.length,
      focusNode: node,
      active: active,
    );
    // The whole editor can scroll independently of its program list.
    await WidgetsBinding.instance.endOfFrame;
    if (active() && node.hasPrimaryFocus && node.context != null) {
      LineupFocusScope.revealMovedRow(node.context!);
    }
  }

  List<({ManualOccurrence entry, int index})> _visibleRundownEntries(
    List<ManualOccurrence> entries,
    Map<String, PlexMediaItem> inventoryById,
    String query,
  ) => [
    for (var index = 0; index < entries.length; index++)
      if (_manualEntrySearchText(entries[index], inventoryById).contains(query))
        (entry: entries[index], index: index),
  ];

  void _removeManual(ManualOccurrence entry) {
    if (_saving) return;
    final entries = _rundown.occurrences;
    final index = entries.indexOf(entry);
    if (index < 0) return;
    late List<ManualOccurrence> remaining;
    _changed(() {
      _rundown.remove(entry);
      remaining = _rundown.occurrences;
      if (remaining.isEmpty) _manualRundown = false;
    });
    final visible = _visibleRundownEntries(
      remaining,
      _playableInventory.byId,
      _rundownSearch.text.trim().toLowerCase(),
    );
    final nextEntry =
        visible.where((row) => row.index >= index).firstOrNull ??
        visible.lastOrNull;
    final restoreSearchFocus =
        !DeviceProfile.of(context).isHandheld ||
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final removedFocus = _rundownFocus.remove(entry);
    // Clear focus before the row detaches, or scope history can restore a text field.
    if (nextEntry == null && !restoreSearchFocus) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (nextEntry != null) {
          _rundownFocus[nextEntry.entry]?.requestFocus();
        } else if (restoreSearchFocus) {
          (remaining.isEmpty ? _searchFocus : _rundownSearchFocus)
              .requestFocus();
        }
      }
      removedFocus?.dispose();
    });
  }

  void _retireRemovedFocus(List<ManualOccurrence> previous) {
    final current = _rundown.occurrences.toSet();
    final removed = previous.where((entry) => !current.contains(entry));
    final removedFocus = removed
        .map(_rundownFocus.remove)
        .nonNulls
        .toList(growable: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final focus in removedFocus) {
        focus.dispose();
      }
    });
  }
}

class _MoveProgramDialog extends StatefulWidget {
  const _MoveProgramDialog({
    required this.entries,
    required this.moving,
    required this.titleFor,
  });

  final List<ManualOccurrence> entries;
  final ManualOccurrence moving;
  final String Function(ManualOccurrence entry) titleFor;

  @override
  State<_MoveProgramDialog> createState() => _MoveProgramDialogState();
}

class _MoveProgramDialogState extends State<_MoveProgramDialog> {
  /// Kept between builds: the control remembers each segment's focus by its
  /// segment object.
  static final _placeSegments = [
    for (final (after, label) in const [(false, 'Before'), (true, 'After')])
      ButtonSegment(
        value: after,
        label: Builder(
          builder: (context) =>
              Text(label, style: LineupTypography.tvLabelStyle(context)),
        ),
      ),
  ];

  ManualOccurrence? _target;
  bool _after = false;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _label(ManualOccurrence entry) {
    final title = widget.titleFor(entry);
    final matches = widget.entries
        .where((candidate) => widget.titleFor(candidate) == title)
        .toList();
    final occurrence = matches.indexOf(entry) + 1;
    return '$title · position ${widget.entries.indexOf(entry) + 1}${matches.length > 1 ? ' · occurrence $occurrence of ${matches.length}' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final targets = widget.entries
        .where(
          (entry) =>
              !identical(entry, widget.moving) &&
              _label(entry).toLowerCase().contains(query),
        )
        .toList(growable: false);
    if (_target == null || !targets.contains(_target)) {
      _target = targets.firstOrNull;
    }
    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);

    final dialog = AlertDialog(
      title: Text('Move ${widget.titleFor(widget.moving)}'),
      content: SizedBox(
        width: (size.width - 128).clamp(0.0, 520),
        height: (size.height - viewInsets.vertical - 200).clamp(0.0, 380),
        child: Column(
          children: [
            LineupTextFieldActivation(
              builder: (fieldContext, fieldFocus, finishEditing) => TextField(
                key: const Key('move-program-search'),
                controller: _search,
                focusNode: fieldFocus,
                autofocus: !DeviceProfile.of(fieldContext).isTv,
                onEditingComplete: finishEditing,
                decoration: InputDecoration(hintText: 'Search programs'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            SizedBox(height: 8),
            Expanded(
              child: RadioGroup<ManualOccurrence>(
                groupValue: _target,
                onChanged: (value) => setState(() => _target = value),
                child: ListView(
                  children: [
                    for (final entry in targets)
                      _StudioRowFocus(
                        child: Builder(
                          builder: (context) => RadioListTile<ManualOccurrence>(
                            value: entry,

                            minTileHeight: null,
                            // The theme's marks are made for the dialog.
                            fillColor: LineupFocusInk.isActive(context)
                                ? WidgetStatePropertyAll(
                                    LineupTheme.of(context).primaryText,
                                  )
                                : null,
                            title: Text(_label(entry)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            LineupSegmentedControl<bool>(
              segments: _placeSegments,
              selected: {_after},
              onSelectionChanged: (value) =>
                  setState(() => _after = value.single),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _target == null
              ? null
              : () => Navigator.pop(context, (
                  index: widget.entries.indexOf(_target!),
                  after: _after,
                )),
          child: const Text('Move'),
        ),
      ],
    );
    return dialog;
  }
}

/// A program in Browse library. On TV it owns the row's focus node, so that
/// the row and its Add button can show the focus apart.
class _StudioBrowseRow extends StatefulWidget {
  const _StudioBrowseRow({
    required this.selecting,
    required this.builder,
    super.key,
  });
  final bool selecting;
  final Widget Function(BuildContext context, FocusNode? focusNode) builder;

  @override
  State<_StudioBrowseRow> createState() => _StudioBrowseRowState();
}

class _StudioBrowseRowState extends State<_StudioBrowseRow> {
  final _focus = FocusNode(debugLabel: 'Library program');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DeviceProfile.of(context).isTv
      ? _StudioRowFocus(
          fillNode: widget.selecting ? null : _focus,
          child: Builder(builder: (context) => widget.builder(context, _focus)),
        )
      : widget.builder(context, null);
}
