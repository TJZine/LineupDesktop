part of '../channel_studio_view.dart';

enum _StudioPendingChoice { selection }

Widget _studioFilterFieldInk(BuildContext context, LineupFieldButton field) {
  final roles = LineupTheme.of(context);
  if (roles.focusTreatment != LineupFocusTreatment.fill) return field;
  return IconTheme.merge(
    data: IconThemeData(color: roles.primaryText),
    child: field,
  );
}

/// Opening and closing a filter changes the page's height above and below, so
/// on TV the control that gets the focus is brought whole into view.
void _studioFocusInView(BuildContext context, FocusNode node) {
  node.requestFocus();
  if (DeviceProfile.of(context).isTv) {
    node.context?.findRenderObject()?.showOnScreen();
  }
}

/// Shared only by the library filter editor and the manual browser.
/// The open picker retains navigation state while values update the draft.
final class _FilterPickerController extends ChangeNotifier {
  _FilterPickerController({required this.onOpening});
  final VoidCallback onOpening;
  String? activeKey;
  bool forBrowse = false;
  List<String> values = const [];
  Map<String, String> labels = const {};
  Set<String> available = const {};
  final pending = <String>{};
  bool showPending = false;

  void choose({required bool browse}) {
    if (activeKey == null) onOpening();
    forBrowse = browse;
    activeKey = 'choose';
    notifyListeners();
  }

  void open(
    String key,
    List<String> options,
    Map<String, String> optionLabels,
    List<String> selected, {
    required bool browse,
  }) {
    if (activeKey == null) onOpening();
    forBrowse = browse;
    activeKey = key;
    values = ({...options, ...selected}.toList()..sort());
    available = options.toSet();
    labels = Map.unmodifiable(optionLabels);
    pending
      ..clear()
      ..addAll(selected);
    showPending = false;
    notifyListeners();
  }

  void close({bool notify = true}) {
    activeKey = null;
    pending.clear();
    if (notify) notifyListeners();
  }
}

mixin _StudioFilterControls<T extends StatefulWidget> on State<T> {
  _FilterPickerController get _picker;
  _StudioInventory get _playableInventory;
  List<PlexLibrary> get _selectedLibraries;
  List<PlexLibrary> get _libraries;
  bool get _saving;
  bool get _browse;
  Map<LibraryFilter, List<String>> get _currentFilters;
  String? get _currentLibraryId;
  String? get _currentMediaType;
  String get _currentSearch;
  bool get _includeWatched;
  void _filtersChanged(VoidCallback apply);
  final _filterControlFocus = <String, FocusNode>{};
  final _expandedFilterSummaries = <String>{};
  String? get _activeFilterKey =>
      _picker.forBrowse == _browse ? _picker.activeKey : null;
  String _libraryTitle(String? id) =>
      _libraries.where((library) => library.id == id).firstOrNull?.title ??
      id ??
      'Library';

  _FacetOptions _facetOptions(
    String? libraryId, {
    Iterable<PlexMediaItem>? inventory,
  }) => _studioFacetOptions(
    libraryId,
    inventory: inventory ?? _playableInventory.byId.values,
  );
  List<PlexMediaItem> _filteredInventory({
    Iterable<PlexMediaItem>? inventory,
    String? libraryId,
    String? mediaType,
    Map<LibraryFilter, List<String>> filters = const {},
    String search = '',
    bool includeWatched = true,
  }) => _studioFilteredInventory(
    inventory: inventory ?? _playableInventory.byId.values,
    libraryId: libraryId,
    mediaType: mediaType,
    filters: filters,
    search: search,
    includeWatched: includeWatched,
  );

  void _openFilterPicker(
    String key,
    List<String> values,
    Map<String, String> labels, {
    bool browse = false,
  }) {
    _picker.open(
      key,
      values,
      labels,
      _currentFilters[_libraryFilter(key)] ?? const [],
      browse: _browse,
    );
  }

  Widget _filterPickerPanel(String key) => _StudioFilterPicker(
    key: ValueKey('filter-picker-$key'),
    picker: _picker,
    inventory: _playableInventory.byId.values,
    facets: _facetOptions(_currentLibraryId),
    filters: _currentFilters,
    libraryId: _currentLibraryId,
    libraryTitle: _libraryTitle(_currentLibraryId),
    mediaType: _currentMediaType,
    search: _currentSearch,
    includeWatched: _includeWatched,
    onCancel: _cancelPendingFilter,
    onApply: (values) {
      _filtersChanged(() {
        final filter = _libraryFilter(key);
        if (values.isEmpty) {
          _currentFilters.remove(filter);
        } else {
          _currentFilters[filter] = List.unmodifiable(values);
        }
      });
    },
  );

  void _restoreFilterFocus(String key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final opener = _filterControlFocus[key];
      final target =
          opener != null && opener.parent != null && opener.canRequestFocus
          ? opener
          : _filterControlFocus['choose'];
      if (target != null && target.parent != null && target.canRequestFocus) {
        _studioFocusInView(context, target);
      }
    });
  }

  bool _cancelPendingFilter() {
    final key = _picker.activeKey;
    if (key == null) return false;
    _picker.close();
    _restoreFilterFocus(key);
    return true;
  }

  @override
  void dispose() {
    for (final node in _filterControlFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _filterControl(
    String key,
    List<String> values,
    Map<String, String> labels,
  ) {
    final filter = _libraryFilter(key);
    final selected = _currentFilters[filter] ?? const [];
    final selectedLabels = selected
        .map((value) => labels[value] ?? value)
        .toList(growable: false);
    final unavailable = selected
        .where((value) => !values.contains(value))
        .length;
    final focus = _filterControlFocus.putIfAbsent(
      key,
      () => FocusNode(debugLabel: 'Edit ${_facetLabel(key)} filter'),
    );
    final summary = selected.isEmpty
        ? key == 'collection'
              ? 'Any collection'
              : 'Any'
        : '${selectedLabels.take(3).join(', ')}${selected.length > 3 ? ' · +${selected.length - 3} more' : ''}${unavailable > 0 ? ' · $unavailable unavailable' : ''}';
    return _studioFilterFieldInk(
      context,
      LineupFieldButton(
        key: Key('studio-filter-$key'),
        label: _facetLabel(key),
        value: key == 'collection' && values.isEmpty && selected.isEmpty
            ? 'None in this library'
            : summary,
        focusNode: focus,
        onPressed:
            _saving ||
                (key == 'collection' && values.isEmpty && selected.isEmpty)
            ? null
            : () => _openFilterPicker(key, values, labels),
      ),
    );
  }

  void _toggleFilterSummary(String key) {
    LineupFocusScope.endHeldPress(context);
    setState(() {
      if (!_expandedFilterSummaries.remove(key)) {
        _expandedFilterSummaries.add(key);
      }
    });
  }

  Widget _filterChips(_FacetOptions facets, {required bool browse}) {
    final filters = _currentFilters;
    return LayoutBuilder(
      builder: (context, constraints) => Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final entry in filters.entries.where(
            (entry) => browse || entry.key != LibraryFilter.collection,
          )) ...[
            _StudioFilterChip(
              chipKey: Key(
                'studio-${browse ? 'browse' : 'applied'}-${entry.key.name}',
              ),
              focusNode: _filterControlFocus.putIfAbsent(
                entry.key.name,
                () => FocusNode(
                  debugLabel: 'Edit ${_facetLabel(entry.key.name)} filter',
                ),
              ),
              label: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: (constraints.maxWidth - 96).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                child: Builder(
                  builder: (context) => FactsText(
                    '${_facetLabel(entry.key.name)}: ${entry.value.take(3).map((value) => facets.labels[entry.key.name]?[value] ?? value).join(', ')}${entry.value.length > 3 ? ' · +${entry.value.length - 3} more' : ''}',
                    style: _studioSupportStyle(context),
                  ),
                ),
              ),
              onPressed: _saving
                  ? null
                  : () => _openFilterPicker(
                      entry.key.name,
                      facets.values[entry.key.name] ?? const [],
                      facets.labels[entry.key.name] ?? const {},
                      browse: browse,
                    ),
              onDeleted: _saving
                  ? null
                  : () {
                      final key = entry.key.name;
                      final hadFocus =
                          _filterControlFocus[key]?.hasFocus ?? false;
                      _filtersChanged(() => filters.remove(entry.key));
                      if (hadFocus) _restoreFilterFocus(key);
                    },
            ),
            if (entry.value.length > 3)
              TextButton(
                onPressed: () => _toggleFilterSummary(
                  '${browse ? 'browse' : 'library'}-${entry.key.name}',
                ),
                child: Text(
                  _expandedFilterSummaries.contains(
                        '${browse ? 'browse' : 'library'}-${entry.key.name}',
                      )
                      ? 'Show fewer ${_facetLabel(entry.key.name).toLowerCase()} values'
                      : 'Show all ${entry.value.length} ${_facetLabel(entry.key.name).toLowerCase()} values',
                ),
              ),
            if (_expandedFilterSummaries.contains(
              '${browse ? 'browse' : 'library'}-${entry.key.name}',
            ))
              Text(
                entry.value
                    .map(
                      (value) => facets.labels[entry.key.name]?[value] ?? value,
                    )
                    .join(', '),
                style: _studioSupportStyle(context),
              ),
          ],
          TextButton(
            key: Key('studio-${browse ? 'browse' : 'library'}-add-filter'),
            focusNode: _filterControlFocus.putIfAbsent(
              'choose',
              () => FocusNode(debugLabel: 'Add filter'),
            ),
            onPressed: _saving ? null : () => _picker.choose(browse: browse),
            child: const Text('+ Filter'),
          ),
        ],
      ),
    );
  }

  Widget _libraryDropdown({
    required Key key,
    required String? value,
    required ValueChanged<String?> onChanged,
    bool allowAll = false,
  }) {
    final selected = _selectedLibraries.any((library) => library.id == value);
    return _studioSelect<String>(
      context,
      label: 'Library',
      key: key,
      value: selected
          ? value
          : allowAll
          ? ''
          : null,
      choices: [
        if (allowAll) const HandheldChoice(value: '', label: 'All libraries'),
        for (final library in _selectedLibraries)
          HandheldChoice(value: library.id, label: library.title),
      ],
      onChanged: _saving
          ? null
          : (value) => onChanged(value?.isEmpty == true ? null : value),
    );
  }
}

/// An applied filter. The chip opens the filter and its icon removes it. On TV
/// the one with the focus has the fill.
class _StudioFilterChip extends StatelessWidget {
  const _StudioFilterChip({
    required this.chipKey,
    required this.focusNode,
    required this.label,
    required this.onPressed,
    required this.onDeleted,
  });
  final Key chipKey;
  final FocusNode focusNode;
  final Widget label;
  final VoidCallback? onPressed;
  final VoidCallback? onDeleted;

  static const _remove = Icon(Icons.close, size: 20);

  @override
  Widget build(BuildContext context) {
    if (!DeviceProfile.of(context).isTv) {
      return InputChip(
        key: chipKey,
        focusNode: focusNode,
        label: label,
        onPressed: onPressed,
        onDeleted: onDeleted,
        deleteIcon: _remove,
      );
    }
    final roles = LineupTheme.of(context);
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, _) {
        final fill = LineupFocusScope.visible(
          context,
          focusNode.hasPrimaryFocus,
        );
        return LineupFocusInk(
          focused: fill,
          child: InputChip(
            key: chipKey,
            focusNode: focusNode,
            label: label,
            onPressed: onPressed,
            onDeleted: onDeleted,
            backgroundColor: fill ? roles.focusedSurface : null,
            deleteIconColor: fill ? roles.onFocus : null,
            shape: fill ? _StudioFocusStadium.of(roles) : null,
            side: fill ? _StudioFocusStadium.of(roles).side : null,
            deleteIcon: Builder(
              builder: (context) {
                final fill = LineupFocusScope.visible(
                  context,
                  Focus.of(context).hasPrimaryFocus,
                );
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      left: -6,
                      top: -6,
                      right: -6,
                      bottom: -6,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: fill ? roles.focusedSurface : null,
                          shape: fill
                              ? _StudioFocusStadium.of(roles)
                              : const StadiumBorder(),
                        ),
                      ),
                    ),
                    IconTheme.merge(
                      data: IconThemeData(color: fill ? roles.onFocus : null),
                      child: _remove,
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// The round outline of a focus fill. With large focus indicators it has the
/// two strokes of [LineupFocusFrame], otherwise none.
class _StudioFocusStadium extends StadiumBorder {
  const _StudioFocusStadium({required this.inner, super.side});

  factory _StudioFocusStadium.of(LineupThemeRoles roles) => _StudioFocusStadium(
    inner: roles.onFocus,
    side: roles.largeFocusIndicators
        ? BorderSide(
            color: roles.focusBorder,
            width: LineupFocusFrame.strokeWidth,
          )
        : BorderSide.none,
  );

  final Color inner;

  /// The width of a resting chip's outline. The chip lays its label out inside
  /// the outline, so another width would move what follows it.
  @override
  EdgeInsetsGeometry get dimensions => const EdgeInsets.all(1);

  @override
  StadiumBorder copyWith({BorderSide? side}) =>
      _StudioFocusStadium(inner: inner, side: side ?? this.side);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    super.paint(canvas, rect, textDirection: textDirection);
    if (side == BorderSide.none) return;
    StadiumBorder(side: side.copyWith(color: inner))
        .paint(canvas, rect.deflate(side.width), textDirection: textDirection);
  }

  @override
  bool operator ==(Object other) =>
      other is _StudioFocusStadium &&
      other.inner == inner &&
      other.side == side;

  @override
  int get hashCode => Object.hash(inner, side);
}
