part of '../channel_studio_view.dart';

class _StudioFilterPicker extends StatefulWidget {
  const _StudioFilterPicker({
    required this.picker,
    required this.inventory,
    required this.facets,
    required this.filters,
    required this.libraryId,
    required this.libraryTitle,
    required this.mediaType,
    required this.search,
    required this.includeWatched,
    required this.onCancel,
    required this.onApply,
    super.key,
  });
  final _FilterPickerController picker;
  final Iterable<PlexMediaItem> inventory;
  final _FacetOptions facets;
  final Map<LibraryFilter, List<String>> filters;
  final String? libraryId;
  final String libraryTitle;
  final String? mediaType;
  final String search;
  final bool includeWatched;
  final VoidCallback onCancel;
  final ValueChanged<List<String>> onApply;
  @override
  State<_StudioFilterPicker> createState() => _StudioFilterPickerState();
}

class _StudioFilterPickerState extends State<_StudioFilterPicker> {
  final _filterPickerSearch = TextEditingController();
  final _filterPickerFocus = FocusNode(debugLabel: 'Search filter values');
  final _valueControlsFocus = FocusNode(skipTraversal: true);
  final _selectedCountFocus = FocusNode(debugLabel: 'Filter selected count');
  final _firstValueFocus = FocusNode(debugLabel: 'First filter value');
  final _firstCriterionFocus = FocusNode(debugLabel: 'First filter');
  final _valuesScroll = ScrollController();
  FocusNode? _returnToControls;
  List<String> get _activeFilterValues => widget.picker.values;
  Set<String> get _activeAvailableFilterValues => widget.picker.available;
  Map<String, String> get _activeFilterLabels => widget.picker.labels;
  Set<String> get _pendingFilterValues => widget.picker.pending;
  bool get _showPendingFilterValues => widget.picker.showPending;
  set _showPendingFilterValues(bool value) => widget.picker.showPending = value;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.picker.activeKey != 'choose') {
        _studioFocusInView(context, _filterPickerFocus);
      } else if (DeviceProfile.of(context).isTv) {
        _studioFocusInView(context, _firstCriterionFocus);
      }
    });
  }

  @override
  void dispose() {
    _filterPickerSearch.dispose();
    _filterPickerFocus.dispose();
    _valueControlsFocus.dispose();
    _selectedCountFocus.dispose();
    _firstValueFocus.dispose();
    _firstCriterionFocus.dispose();
    _valuesScroll.dispose();
    super.dispose();
  }

  // Clearing all or just the unavailable values disables or removes the
  // action and can collapse a long summary above the picker. Restore focus
  // to the surviving count after layout, regardless of focus history.
  void _clearValues({Set<String>? only}) {
    setState(() {
      if (only == null) {
        _pendingFilterValues.clear();
      } else {
        _pendingFilterValues.removeAll(only);
      }
      widget.onApply(_pendingFilterValues.toList());
    });
    if (!DeviceProfile.of(context).isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && LineupFocusScope.visible(context)) {
        _studioFocusInView(context, _selectedCountFocus);
      }
    });
  }

  KeyEventResult _navigateValues(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        _firstValueFocus.hasPrimaryFocus) {
      // Search can enter values directly. Return to the actions so Clear
      // selection and the selected-only toggle remain reachable by remote.
      final previous = _returnToControls;
      final target =
          previous != null &&
              previous.ancestors.contains(_valueControlsFocus) &&
              previous.canRequestFocus
          ? previous
          : _selectedCountFocus;
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
      return KeyEventResult.handled;
    }
    if (event.logicalKey != LogicalKeyboardKey.arrowDown ||
        !(_filterPickerFocus.hasPrimaryFocus || _valueControlsFocus.hasFocus)) {
      return KeyEventResult.ignored;
    }

    final origin = FocusManager.instance.primaryFocus;
    _returnToControls = _valueControlsFocus.hasFocus ? origin : null;
    void focusFirstValue() {
      if (!mounted ||
          origin?.hasPrimaryFocus != true ||
          _firstValueFocus.parent == null) {
        return;
      }
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
        _firstValueFocus,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }

    // The first matching result can be offscreen or unmounted after scrolling.
    if (_valuesScroll.hasClients) {
      final position = _valuesScroll.position;
      if (position.pixels != position.minScrollExtent) {
        _valuesScroll.jumpTo(position.minScrollExtent);
      }
    }
    if (_firstValueFocus.parent != null) {
      focusFirstValue();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => focusFirstValue());
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final key = widget.picker.activeKey!;
    final isTv = DeviceProfile.of(context).isTv;
    final filters = widget.filters;
    final libraryId = widget.libraryId;
    if (key == 'choose') {
      final facets = widget.facets;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              widget.onCancel(),
        },
        child: Focus(
          autofocus: !isTv,
          canRequestFocus: !isTv,
          child: Column(
            key: const Key('studio-filter-criteria'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Choose a filter',
                style: _studioSectionHeadingStyle(context),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('studio-filter-back'),
                  onPressed: widget.onCancel,
                  child: const Text('Back'),
                ),
              ),
              for (final criterion in _facetKeys)
                TextButton(
                  key: Key('studio-filter-$criterion'),
                  focusNode: isTv && criterion == _facetKeys.first
                      ? _firstCriterionFocus
                      : null,
                  onPressed: () => widget.picker.open(
                    criterion,
                    facets.values[criterion] ?? const [],
                    facets.labels[criterion] ?? const {},
                    widget.filters[_libraryFilter(criterion)] ?? const [],
                    browse: widget.picker.forBrowse,
                  ),
                  child: Text(_facetLabel(criterion)),
                ),
            ],
          ),
        ),
      );
    }
    final query = _filterPickerSearch.text.trim().toLowerCase();
    final visible = _activeFilterValues
        .where(
          (value) =>
              (!_showPendingFilterValues ||
                  _pendingFilterValues.contains(value)) &&
              value.toLowerCase().contains(query),
        )
        .toList(growable: false);
    final pendingFilters = Map<LibraryFilter, List<String>>.from(filters);
    if (_pendingFilterValues.isEmpty) {
      pendingFilters.remove(_libraryFilter(key));
    } else {
      pendingFilters[_libraryFilter(key)] = _pendingFilterValues.toList();
    }
    final count = _studioFilteredInventory(
      inventory: widget.inventory,
      libraryId: libraryId,
      mediaType: widget.mediaType,
      search: widget.search,
      filters: pendingFilters,
      includeWatched: widget.includeWatched,
    ).length;
    final unavailable = _pendingFilterValues
        .where((value) => !_activeAvailableFilterValues.contains(value))
        .toSet();
    Widget valueTile(String value) => _StudioRowFocus(
      child: CheckboxListTile(
        focusNode: isTv && value == visible.first ? _firstValueFocus : null,
        controlAffinity: ListTileControlAffinity.leading,
        value: _pendingFilterValues.contains(value),
        title: Text(
          _activeAvailableFilterValues.contains(value)
              ? (_activeFilterLabels[value] ?? value)
              : '$value (unavailable — retained)',
          style: LineupTypography.tvLabelStyle(context),
        ),
        onChanged: (checked) => setState(() {
          // The next value takes this slot and its focus. Only a fresh
          // activation may remove that value too.
          if (_showPendingFilterValues && checked != true) {
            LineupFocusScope.endHeldPress(context);
          }
          checked == true
              ? _pendingFilterValues.add(value)
              : _pendingFilterValues.remove(value);
          widget.onApply(_pendingFilterValues.toList());
        }),
      ),
    );
    final media = MediaQuery.of(context);
    final independentlyScrollable =
        media.size.width >= LineupLayout.compact &&
        media.textScaler.scale(14) <= 21;
    return Material(
      type: MaterialType.transparency,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              widget.onCancel(),
        },
        child: Focus(
          autofocus: true,
          skipTraversal: isTv,
          onKeyEvent: isTv && visible.isNotEmpty
              ? (_, event) => _navigateValues(event)
              : null,
          child: Column(
            key: Key('studio-filter-picker-$key'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Choose ${_facetLabel(key).toLowerCase()} values',
                style: _studioSectionHeadingStyle(context),
              ),
              SizedBox(height: 4),
              Text(widget.libraryTitle, style: _studioSupportStyle(context)),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('studio-filter-back'),
                  onPressed: widget.onCancel,
                  child: const Text('Back'),
                ),
              ),
              SizedBox(height: 8),
              LineupTextFieldActivation(
                focusNode: _filterPickerFocus,
                builder: (fieldContext, fieldFocus, finishEditing) => TextField(
                  controller: _filterPickerSearch,
                  focusNode: fieldFocus,
                  // TV arrival focuses the navigation node (initState) without
                  // editing; autofocus would grant the editor a keyboard.
                  autofocus: !DeviceProfile.of(fieldContext).isTv,
                  onEditingComplete: finishEditing,
                  style: _studioBodyStyle(fieldContext),
                  decoration: const InputDecoration(hintText: 'Search values'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Focus(
                canRequestFocus: false,
                focusNode: _valueControlsFocus,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      focusNode: isTv ? _selectedCountFocus : null,
                      onPressed: () => setState(() {
                        LineupFocusScope.endHeldPress(context);
                        _showPendingFilterValues = !_showPendingFilterValues;
                      }),
                      child: Text('${_pendingFilterValues.length} selected'),
                    ),
                    TextButton(
                      onPressed: _pendingFilterValues.isEmpty
                          ? null
                          : _clearValues,
                      child: const Text('Clear selection'),
                    ),
                    if (unavailable.isNotEmpty)
                      TextButton(
                        onPressed: () => _clearValues(only: unavailable),
                        child: Text('Remove ${unavailable.length} unavailable'),
                      ),
                    Text(
                      _studioProgramCount(count, 'matching'),
                      style: _studioSupportStyle(context)
                          .merge(LineupTypography.tvLabelStyle(context)),
                    ),
                  ],
                ),
              ),
              if (independentlyScrollable)
                SizedBox(
                  height: (media.size.height * .29).clamp(180, 460),
                  child: ListView.builder(
                    controller: isTv ? _valuesScroll : null,
                    itemCount: visible.length,
                    itemBuilder: (context, index) => valueTile(visible[index]),
                  ),
                )
              else
                for (final value in visible) valueTile(value),
              SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
