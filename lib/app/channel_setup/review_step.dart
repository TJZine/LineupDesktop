import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../../channels/channel.dart';
import '../../channels/channel_builder.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_ui.dart';
import '../../ui/channel_identity.dart';
import '../../ui/handheld_management.dart';
import '../../ui/handheld_list_room.dart';
import '../../ui/lineup_canvas.dart';
import '../setup_review.dart';
import 'step_scaffold.dart';

enum SetupReviewFilter {
  all,
  unchanged,
  updated,
  added,
  removed;

  SetupReviewFilter availableFor(SetupReviewCounts counts) {
    final available = switch (this) {
      all => true,
      unchanged => counts.unchanged != 0,
      updated => counts.updated != 0,
      added => counts.added != 0,
      removed => counts.removed != 0,
    };
    return available ? this : all;
  }
}

/// Keeps a visible row stable when a handheld roster changes geometry.
class HandheldRosterAnchor {
  HandheldRosterAnchor(this.scroll, this.rows);

  final ScrollController scroll;
  final RenderSliverMultiBoxAdaptor? Function() rows;

  ({bool stacked, Size size, TextScaler scaler})? _geometry;
  List<String?> _ids = const [];
  bool _separated = false;
  int _generation = 0;
  bool _jumpPending = false;

  void cancel() {
    _generation++;
    _jumpPending = false;
  }

  // Explicit navigation owns the next layout, including any filter and
  // geometry change in that frame. Later drags and plan changes win.
  void jumpAfterLayout(VoidCallback jump) {
    final generation = ++_generation;
    _jumpPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (generation != _generation) return;
      _jumpPending = false;
      if (scroll.hasClients) jump();
    });
  }

  ({String? id})? _detachedAnchor;

  // Call before replacing the roster with a leaf that shares its route.
  void captureBeforeDetach() {
    _detachedAnchor ??= _capture();
    cancel();
  }

  void update(
    BuildContext context,
    bool stacked,
    List<String?> ids, {
    bool separated = false,
  }) {
    final geometry = (
      stacked: stacked,
      size: LineupCanvas.windowSizeOf(context),
      scaler: MediaQuery.textScalerOf(context),
    );
    final sameProjection = listEquals(_ids, ids);
    if (!sameProjection && !_jumpPending) _generation++;
    if (!_jumpPending && _geometry != null && _geometry != geometry) {
      final anchor = _detachedAnchor ?? _capture();
      if (anchor != null &&
          (sameProjection || (anchor.id != null && ids.contains(anchor.id)))) {
        unawaited(_restore(anchor.id, ++_generation));
      }
    }
    _detachedAnchor = null;
    _geometry = geometry;
    _ids = ids;
    _separated = separated;
  }

  bool cancelOnDrag(ScrollNotification notification) {
    if (notification.depth == 0 &&
        (notification is ScrollStartNotification &&
                notification.dragDetails != null ||
            notification is ScrollUpdateNotification &&
                notification.dragDetails != null)) {
      cancel();
    }
    return false;
  }

  ({String? id})? _capture() {
    if (!scroll.hasClients) return null;
    final sliver = rows();
    if (sliver == null || sliver.geometry == null) return null;
    // A pinned header covers the rows it overlaps.
    final top = sliver.constraints.scrollOffset + sliver.constraints.overlap;
    // After a removal jump the first row can still be below the leading
    // filters. Anchor that row rather than resetting to the overview.
    if (top <= 0 && (scroll.offset <= 0 || !sliver.geometry!.visible)) {
      return (id: null);
    }

    for (
      var row = sliver.firstChild;
      row != null;
      row = sliver.childAfter(row)
    ) {
      final index = sliver.indexOf(row);
      if (_separated && index.isOdd) continue;
      if (sliver.childScrollOffset(row)! + row.size.height <= top) continue;
      final rowIndex = _rowIndex(index);
      if (rowIndex >= _ids.length) break;
      // Group headers are absent from stacked lists. Anchor the next channel.
      if (_ids[rowIndex] != null) return (id: _ids[rowIndex]);
    }
    return null;
  }

  int _rowIndex(int sliverIndex) => _separated ? sliverIndex ~/ 2 : sliverIndex;

  Future<void> _restore(String? id, int generation) async {
    // Seek through the lazy list, then use the actual row bounds to align it.
    for (var attempt = 0; attempt <= _ids.length; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (generation != _generation || !scroll.hasClients) return;
      final position = scroll.position;
      if (id == null) {
        position.jumpTo(0);
        return;
      }
      final target = _ids.indexOf(id);
      final sliver = rows();
      if (target < 0 || sliver == null) return;
      final childIndex = _separated ? target * 2 : target;
      for (
        var row = sliver.firstChild;
        row != null;
        row = sliver.childAfter(row)
      ) {
        if (sliver.indexOf(row) != childIndex) continue;
        final offset = RenderAbstractViewport.of(row)
            .getOffsetToReveal(row, 0)
            .offset;
        position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
        return;
      }
      final first = sliver.firstChild;
      final direction = first == null || childIndex > sliver.indexOf(first)
          ? 1
          : -1;
      final next =
          (position.pixels + direction * position.viewportDimension * .8).clamp(
            0.0,
            position.maxScrollExtent,
          );
      if (next == position.pixels) return;
      position.jumpTo(next);
    }
  }
}

class SetupReviewStep extends StatefulWidget {
  const SetupReviewStep({
    required this.review,
    required this.notice,
    required this.removalConfirmed,
    required this.sourceOrder,
    required this.sourceLabel,
    this.channelSource,
    required this.initialFilter,
    this.restoreInitialFilter = false,
    required this.initialSearch,
    this.searchButton,
    this.pageBar,
    this.error,
    required this.onFilterChanged,
    required this.onSearchChanged,
    required this.isGeneratedSourceConfirmedGone,
    required this.onBack,
    required this.onModeChanged,
    required this.onRemovalChanged,
    required this.onRemovalConfirmationChanged,
    required this.onApply,
    this.orderChanged = false,
    required this.onViewLineup,
    super.key,
  });

  final SetupReview review;
  final String? notice;
  final bool removalConfirmed;
  final List<BuilderStrategy> sourceOrder;
  final String Function(ContentSource source) sourceLabel;

  /// The Source column's text. Handheld leaves it out and shows [sourceLabel].
  final String Function(Channel channel)? channelSource;
  final SetupReviewFilter initialFilter;
  final bool restoreInitialFilter;
  final String initialSearch;
  final FocusNode? searchButton;
  final HandheldPageBar? pageBar;
  final String? error;
  final ValueChanged<SetupReviewFilter> onFilterChanged;
  final ValueChanged<String> onSearchChanged;
  final bool Function(Channel channel) isGeneratedSourceConfirmedGone;
  final VoidCallback onBack;
  final ValueChanged<ChannelBuildMode> onModeChanged;
  final void Function(String id, bool remove) onRemovalChanged;
  final ValueChanged<bool> onRemovalConfirmationChanged;
  final VoidCallback onApply;
  final bool orderChanged;
  final VoidCallback onViewLineup;

  @override
  State<SetupReviewStep> createState() => SetupReviewStepState();
}

class SetupReviewStepState extends State<SetupReviewStep> {
  late SetupReviewFilter _filter =
      widget.restoreInitialFilter || DeviceProfile.of(context).isHandheld
      ? widget.initialFilter
      : _firstSetup
      ? SetupReviewFilter.all
      : _tabs.firstOrNull?.$1 ?? SetupReviewFilter.all;
  late final _search = TextEditingController(text: widget.initialSearch);
  final _searchFocus = FocusNode(debugLabel: 'Setup review search');

  late bool _searchOpen = widget.initialSearch.isNotEmpty;
  final _filtersKey = GlobalKey();
  final _chipKeys = {
    for (final filter in SetupReviewFilter.values) filter: GlobalKey(),
  };

  void openSearch() {
    setState(() => _searchOpen = true);
    _searchFocus.requestFocus();
    _jumpToFilters();
  }

  bool dismissSearch() {
    if (!_searchOpen) return false;
    if (View.of(context).viewInsets.bottom > 0) {
      _searchFocus.unfocus();
    } else {
      _closeSearch();
    }
    return true;
  }

  void _closeSearch({bool restoreFocus = true}) {
    _anchor.cancel();
    _searchFocus.unfocus();
    _search.clear();
    setState(() => _searchOpen = false);
    widget.onSearchChanged('');
    if (restoreFocus) widget.searchButton?.requestFocus();
  }

  final _rosterScroll = ScrollController();
  final _backFocus = FocusNode(debugLabel: 'Review Back to configure');
  final _primaryFocus = FocusNode(debugLabel: 'Review primary');
  final _rowScopes = <String, FocusNode>{};
  List<String> _returnOrder = const [];
  LogicalKeyboardKey? _heldRegionKey;
  String? _returnId;
  double _returnOffset = 0;
  bool _rosterFocused = false;
  int _revealGeneration = 0;

  List<(SetupReviewFilter, int)> get _tabs => [
    (SetupReviewFilter.added, widget.review.counts.added),
    (SetupReviewFilter.removed, widget.review.counts.removed),
    (SetupReviewFilter.updated, widget.review.counts.updated),
    (SetupReviewFilter.unchanged, widget.review.counts.unchanged),
  ].where((tab) => tab.$2 > 0).toList();

  SetupReviewFilter get _selectedFilter => DeviceProfile.of(context).isHandheld
      ? _filter
      : _firstSetup
      ? SetupReviewFilter.all
      : _tabs.any((tab) => tab.$1 == _filter)
      ? _filter
      : _tabs.firstOrNull?.$1 ?? SetupReviewFilter.all;
  final _handheldRowsKey = GlobalKey();
  late final _anchor = HandheldRosterAnchor(_rosterScroll, () => _handheldRows);

  RenderSliverMultiBoxAdaptor? get _handheldRows =>
      _handheldRowsKey.currentContext?.findRenderObject()
          as RenderSliverMultiBoxAdaptor?;

  List<SetupReviewEntry> get _visibleEntries {
    final query = _search.text.trim().toLowerCase();
    return widget.review.entries.where((entry) {
      final channel = entry.channel;
      return (query.isEmpty ||
              channel.name.toLowerCase().contains(query) ||
              '${channel.number}'.contains(query)) &&
          (_selectedFilter == SetupReviewFilter.all ||
              entry.kind.name == _selectedFilter.name);
    }).toList();
  }

  bool get _primaryEnabled =>
      !(_firstSetup && widget.review.finalChannels.isEmpty) &&
      ((!widget.review.counts.hasChanges && !widget.orderChanged) ||
          (widget.notice != 'Updating review…' &&
              (widget.review.counts.removed == 0 || widget.removalConfirmed)));

  void _rememberRow(String id) {
    _returnId = id;
    _returnOrder = widget.review.entries
        .map((entry) => entry.channel.id)
        .toList();
    _returnOffset = _rosterScroll.offset;
  }

  KeyEventResult _reviewKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent ||
        (event is KeyUpEvent && event.logicalKey == _heldRegionKey)) {
      _heldRegionKey = null;
    }
    return event is KeyRepeatEvent && event.logicalKey == _heldRegionKey
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  KeyEventResult _rowKey(String id, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowRight ||
        event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final target = [
      if (_primaryEnabled) _primaryFocus,
      _backFocus,
    ].where(_canFocus).firstOrNull;
    if (target == null) return KeyEventResult.ignored;
    _revealGeneration++;
    _rememberRow(id);
    _heldRegionKey = event.logicalKey;
    target.requestFocus();
    return KeyEventResult.handled;
  }

  bool _canFocus(FocusNode node) =>
      node.canRequestFocus && node.context?.mounted == true;

  void _clearReturn() {
    _returnId = null;
    _returnOrder = const [];
  }

  void _footerFocusChanged(bool focused) {
    if (!focused) {
      _revealGeneration++;
      _clearReturn();
    }
  }

  String? _returnTarget(List<SetupReviewEntry> entries) {
    final ids = entries.map((entry) => entry.channel.id).toSet();
    if (ids.contains(_returnId)) return _returnId;
    final origin = _returnOrder.indexOf(_returnId ?? '');
    // Equal-distance ties choose the preceding entry in the original order.
    for (var distance = 1; distance < _returnOrder.length; distance++) {
      for (final index in [origin - distance, origin + distance]) {
        if (index >= 0 &&
            index < _returnOrder.length &&
            ids.contains(_returnOrder[index])) {
          return _returnOrder[index];
        }
      }
    }
    return entries.isEmpty ? null : entries.first.channel.id;
  }

  Future<void> _returnToRoster() async {
    final generation = ++_revealGeneration;
    final entries = _visibleEntries;
    final id = _returnTarget(entries);
    final offset = _returnOffset;
    // Consume before moving focus. Footer exit cancels pending reveals, but
    // cannot erase the snapshot used by this return.
    _clearReturn();
    if (id == null) {
      if (_canFocus(_searchFocus)) {
        _searchFocus.requestFocus();
        await Scrollable.ensureVisible(_searchFocus.context!);
      }
      return;
    }
    if (!_rosterScroll.hasClients) return;
    final targetIndex = entries.indexWhere((entry) => entry.channel.id == id);
    final positions = {
      for (var i = 0; i < entries.length; i++) entries[i].channel.id: i,
    };
    _rosterScroll.jumpTo(
      offset.clamp(0, _rosterScroll.position.maxScrollExtent),
    );
    // A sliver may have disposed the return row while focus was in the footer.
    // Walk viewport-sized chunks until it is built; row heights can vary with
    // disclosure expansion and text scaling, so an estimated row extent is unsafe.
    for (var attempt = 0; attempt <= entries.length; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          generation != _revealGeneration ||
          (!_primaryFocus.hasFocus && !_backFocus.hasFocus)) {
        return;
      }
      final scope = _rowScopes[id];
      final target = scope?.traversalDescendants.where(_canFocus).firstOrNull;
      if (target?.context?.mounted == true) {
        target!.requestFocus();
        await Scrollable.ensureVisible(target.context!, alignment: .5);
        return;
      }
      final built =
          _rowScopes.entries
              .where(
                (entry) =>
                    entry.value.context?.mounted == true &&
                    positions.containsKey(entry.key),
              )
              .map((entry) => positions[entry.key]!)
              .toList()
            ..sort();
      final forward = built.isEmpty || targetIndex > built.last;
      final position = _rosterScroll.position;
      final next =
          (position.pixels +
                  (forward ? 1 : -1) * position.viewportDimension * .8)
              .clamp(0.0, position.maxScrollExtent);
      if (next == position.pixels) return;
      _rosterScroll.jumpTo(next);
    }
  }

  KeyEventResult _footerKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowUp || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (_returnId == null) return KeyEventResult.ignored;
    _heldRegionKey = event.logicalKey;
    unawaited(_returnToRoster());
    return KeyEventResult.handled;
  }

  bool get _firstSetup => widget.review.base.isEmpty;

  bool get _entryFocusIsEligible {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    if (!_searchFocus.canRequestFocus ||
        _searchFocus.context?.mounted != true) {
      return false;
    }
    if (_searchFocus.enclosingScope?.canRequestFocus == false) return false;
    if (context.findAncestorWidgetOfExactType<Offstage>()?.offstage == true) {
      return false;
    }
    if (context.findAncestorWidgetOfExactType<ExcludeFocus>()?.excluding ==
        true) {
      return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_entryFocusIsEligible && DeviceProfile.of(context).isTv) {
        _searchFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _revealGeneration++;
    _anchor.cancel();
    _rosterScroll.dispose();
    _backFocus.dispose();
    _primaryFocus.dispose();
    for (final node in _rowScopes.values) {
      node.dispose();
    }
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SetupReviewStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.review, widget.review)) {
      _anchor.cancel();
      _revealGeneration++;
      _clearReturn();
      final ids = widget.review.entries
          .map((entry) => entry.channel.id)
          .toSet();
      for (final id
          in _rowScopes.keys.where((id) => !ids.contains(id)).toList()) {
        _rowScopes.remove(id)!.dispose();
      }
    }
    if (oldWidget.initialFilter != widget.initialFilter) {
      _filter = widget.initialFilter;
    }
    if (DeviceProfile.of(context).isHandheld) {
      _filter = _filter.availableFor(widget.review.counts);
    }
    if (oldWidget.initialSearch != widget.initialSearch &&
        _search.text != widget.initialSearch) {
      _search.value = TextEditingValue(
        text: widget.initialSearch,
        selection: TextSelection.collapsed(offset: widget.initialSearch.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    final noChanges =
        !review.counts.hasChanges &&
        (!widget.orderChanged || review.finalChannels.isEmpty) &&
        !_firstSetup;
    final profile = DeviceProfile.of(context);
    if (profile.isHandheld) {
      _anchor.update(context, handheldStacked(context), [
        for (final entry in _visibleEntries) entry.channel.id,
      ]);
    }
    Widget footerButton(ButtonStyleButton button) =>
        profile.isHandheld && !handheldStacked(context)
        ? LineupTouchTarget.button(button)
        : button;
    final body = SetupStage(
      footer: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: DeviceProfile.of(context).isTv ? _footerKey : null,
        onFocusChange: _footerFocusChanged,
        child: SetupFooter(
          configuration: true,
          confirmation: handheldStacked(context) && review.counts.removed > 0
              ? _stackedConfirmation(review.counts.removed)
              : null,
          leading: [
            footerButton(
              TextButton(
                key: const ValueKey('back-to-configure'),
                focusNode: _backFocus,
                onPressed: widget.onBack,
                child: const Text('Back to channels'),
              ),
            ),
          ],
          summary: DeviceProfile.of(context).isTv && _rosterFocused
              ? Text(
                  'Press right on any channel to jump here',
                  key: const ValueKey('review-footer-hint'),
                  style: Theme.of(context).textTheme.bodyMedium!
                      .copyWith(color: LineupTheme.of(context).mutedText),
                )
              : const SizedBox.shrink(),
          trailing: footerButton(
            noChanges
                ? FilledButton(
                    focusNode: _primaryFocus,
                    onPressed: widget.onViewLineup,
                    child: Text(
                      DeviceProfile.of(context).isTv
                          ? 'Open guide'
                          : 'View lineup',
                    ),
                  )
                : FilledButton(
                    key: const ValueKey('apply-reviewed-lineup'),
                    focusNode: _primaryFocus,
                    onPressed: _primaryEnabled
                        ? () {
                            // The visible tab may be the fallback after an edit.
                            final filter = _selectedFilter;
                            if (filter != widget.initialFilter) {
                              widget.onFilterChanged(filter);
                            }
                            widget.onApply();
                          }
                        : null,
                    child: Text(_applyLabel(review.mode, _firstSetup)),
                  ),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isTv = DeviceProfile.of(context).isTv;
          if (profile.isHandheld) _recheckSearchJump();
          final short = constraints.maxHeight < 650;
          // Replacing asks for consent, whose notice takes height from a short
          // review. The overview gives it back to the rows in question.
          final compact =
              !isTv &&
              !handheldStacked(context) &&
              short &&
              review.mode == ChannelBuildMode.replace &&
              review.counts.removed > 0;
          final intro = <Widget>[
            if (widget.error != null) ...[
              LineupNotice(message: widget.error!),
              const SizedBox(height: 12),
            ],
            if (widget.notice != null &&
                widget.notice != 'Updating review…') ...[
              LineupNotice(message: widget.notice!),
              const SizedBox(height: 8),
            ],
            if (noChanges) ...[
              Text(
                'Your lineup is already up to date',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const Text('No changes needed.'),
              const SizedBox(height: 8),
            ],
            _reviewOverview(compact: compact),
            if (handheldStacked(context) && !_firstSetup) ...[
              const SizedBox(height: 16),
              _stackedMethod(),
            ],
            if (_missingSources.isNotEmpty &&
                !DeviceProfile.of(context).isTv) ...[
              const SizedBox(height: 16),
              _missingSourceReview(),
            ],
            SizedBox(height: compact ? 12 : 24),
          ];
          final orderedIntro = [
            for (final child in intro)
              FocusTraversalOrder(
                order: const NumericFocusOrder(-1),
                child: child,
              ),
          ];
          if (isTv) {
            return _roster(leading: orderedIntro, includeRemoval: true);
          }
          if (handheldStacked(context)) {
            return _stackedRoster(intro, constraints);
          }
          if (profile.isHandheld ||
              short ||
              MediaQuery.textScalerOf(context).scale(1) >= 1.5) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _roster(leading: orderedIntro)),
                if (review.counts.removed > 0)
                  _removalNotice(review.counts.removed),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...orderedIntro,
              Expanded(child: _roster()),
              if (review.counts.removed > 0)
                _removalNotice(review.counts.removed),
            ],
          );
        },
      ),
    );
    if (profile.isHandheld) {
      return NotificationListener<ScrollNotification>(
        onNotification: _anchor.cancelOnDrag,
        child: body,
      );
    }
    return profile.isTv
        ? FocusTraversalGroup(
            policy: SetupVerticalTraversalPolicy(),
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _reviewKey,
              onFocusChange: (focused) {
                if (!focused) _heldRegionKey = null;
              },
              child: body,
            ),
          )
        : body;
  }

  List<Channel> get _missingSources =>
      widget.review.mode == ChannelBuildMode.merge
      ? widget.review.unmatchedGenerated
            .where(widget.isGeneratedSourceConfirmedGone)
            .toList()
      : const [];

  Widget _missingSourceReview() {
    final roles = LineupTheme.of(context);
    return DecoratedBox(
      key: const ValueKey('source-not-found'),
      decoration: BoxDecoration(
        color: roles.primarySurface,
        border: Border.all(color: roles.subtleBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Source not found',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'These generated channels have no playable items after a complete scan. Keep them or remove them from your lineup.',
              style: TextStyle(
                color: roles.secondaryText,
                fontSize: 18,
                height: 1.4,
              ),
            ),
            for (final channel in _missingSources)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final choice = LineupSegmentedControl<bool>(
                      key: ValueKey('missing-source-choice-${channel.id}'),
                      segments: const [
                        ButtonSegment(
                          value: false,
                          label: _ReviewSegmentLabel('Keep'),
                        ),
                        ButtonSegment(
                          value: true,
                          label: _ReviewSegmentLabel('Remove'),
                        ),
                      ],
                      selected: {
                        widget.review.removeSourceIds.contains(channel.id),
                      },
                      onSelectionChanged: (selected) =>
                          widget.onRemovalChanged(channel.id, selected.single),
                    );
                    final title = Text(
                      '${channel.number}  ${channel.name}',
                      style: TextStyle(color: roles.primaryText, fontSize: 18),
                    );
                    if (constraints.maxWidth /
                            MediaQuery.textScalerOf(context).scale(1) <
                        600) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          title,
                          const SizedBox(height: 8),
                          Align(alignment: Alignment.centerLeft, child: choice),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: title),
                        const SizedBox(width: 16),
                        choice,
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _removalNotice(int count) {
    final roles = LineupTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Material(
        color: roles.primarySurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: roles.subtleBorder),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.warning_amber_rounded, color: roles.liveAccent),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      '$count existing generated ${count == 1 ? 'channel will' : 'channels will'} be removed.',
                    ),
                  ),
                ],
              ),
              SizedBox(
                width: 220,
                child: LineupToggleSurface(
                  child: CheckboxListTile(
                    key: const ValueKey('channel-setup-replace-confirmation'),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: DeviceProfile.of(context).isHandheld
                        ? LineupCanvas.minimumTouchExtentOf(context)
                        : null,
                    value: widget.removalConfirmed,
                    title: const Text('I understand'),
                    onChanged: (value) =>
                        widget.onRemovalConfirmationChanged(value == true),
                  ),
                ),
              ),
              if (DeviceProfile.of(context).isHandheld) _removalShortcut(count),
            ],
          ),
        ),
      ),
    );
  }

  String _modeDescription(ChannelBuildMode mode) => switch (mode) {
    ChannelBuildMode.merge when widget.review.ordering != null => 'Update generated channels and renumber them using the new Channel order. Custom channel numbers stay the same.',
    ChannelBuildMode.merge => 'Update matching generated channels and add new ones. Existing channel numbers stay the same.',
    ChannelBuildMode.replace => 'Replace generated channels. Favorites carry over for matching sources. Custom channels stay the same.',
    ChannelBuildMode.append => 'Keep existing channel numbers. The chosen order applies to the new channels only.',
  };

  Widget _methodDecision() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, constraints) =>
            LineupSegmentedControl<ChannelBuildMode>(
              key: const ValueKey('review-build-method'),
              direction:
                  constraints.maxWidth /
                          MediaQuery.textScalerOf(context).scale(1) <
                      800
                  ? Axis.vertical
                  : Axis.horizontal,
              expanded: true,
              segments: const [
                ButtonSegment(
                  value: ChannelBuildMode.merge,
                  label: _ReviewSegmentLabel('Update and add'),
                ),
                ButtonSegment(
                  value: ChannelBuildMode.replace,
                  label: _ReviewSegmentLabel('Replace generated channels'),
                ),
                ButtonSegment(
                  value: ChannelBuildMode.append,
                  label: _ReviewSegmentLabel('Add as new channels'),
                ),
              ],
              selected: {widget.review.mode},
              onSelectionChanged: (selection) =>
                  widget.onModeChanged(selection.single),
            ),
      ),
      const SizedBox(height: 8),
      Text(
        widget.notice == 'Updating review…'
            ? widget.notice!
            : _modeDescription(widget.review.mode),
        style: TextStyle(
          color: LineupTheme.of(context).secondaryText,
          fontSize: 18,
          height: 1.4,
        ),
      ),
    ],
  );

  Widget _reviewOverview({required bool compact}) {
    final review = widget.review;
    final roles = LineupTheme.of(context);
    final textTheme = Theme.of(context).textTheme;
    final finalCount = review.finalChannels.length;
    final generated = _finalGeneratedCounts(review.finalChannels);
    final totalStyle = textTheme.titleLarge!.copyWith(
      color: roles.primaryText,
      fontSize: 36,
      fontWeight: FontWeight.w600,
      height: 1.2,
    );
    final currentStyle = textTheme.bodyMedium!.copyWith(
      color: roles.secondaryText,
      fontSize: 18,
      height: 1.4,
    );
    final supportingStyle = currentStyle;
    final total = _firstSetup
        ? Text(
            '$finalCount ${finalCount == 1 ? 'channel' : 'channels'} ready to create',
            style: totalStyle,
          )
        : Semantics(
            label: '${review.base.length} current to $finalCount final',
            child: ExcludeSemantics(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 14,
                children: [
                  Text('${review.base.length} now', style: currentStyle),
                  Icon(
                    Icons.arrow_forward,
                    size: 32,
                    color: roles.secondaryText,
                  ),
                  Text('$finalCount after', style: totalStyle),
                ],
              ),
            ),
          );
    final changeSummary =
        '${review.counts.unchanged} unchanged, ${review.counts.updated} updated, ${review.counts.added} added, ${review.counts.removed} removed. ${review.finalChannels.length} channels after applying.';
    final countLabels = Wrap(
      spacing: 20,
      runSpacing: 8,
      children: [
        for (final tab in [
          (SetupReviewFilter.added, review.counts.added),
          (SetupReviewFilter.removed, review.counts.removed),
          (SetupReviewFilter.updated, review.counts.updated),
          (SetupReviewFilter.unchanged, review.counts.unchanged),
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 10, height: 10, color: _changeColor(tab.$1)),
              const SizedBox(width: 8),
              Text('${tab.$2} ${tab.$1.name}', style: supportingStyle),
            ],
          ),
      ],
    );
    // The change bar carries this summary when it is shown.
    final counts = compact
        ? Semantics(
            label: changeSummary,
            child: ExcludeSemantics(child: countLabels),
          )
        : countLabels;
    final sourceCounts = [
      for (final strategy in widget.sourceOrder)
        if ((generated.byStrategy[strategy] ?? 0) > 0)
          '${builderStrategyLabels[strategy]} ${generated.byStrategy[strategy]}',
      if (generated.other > 0) 'Other generated ${generated.other}',
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: roles.primarySurface,
        border: Border.all(color: roles.subtleBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: handheldStacked(context)
            ? const EdgeInsets.all(18)
            : compact
            ? const EdgeInsets.symmetric(horizontal: 28, vertical: 12)
            : const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_firstSetup && !handheldStacked(context)) ...[
              _methodDecision(),
              SizedBox(height: compact ? 8 : 16),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final effectiveWidth =
                    constraints.maxWidth /
                    MediaQuery.textScalerOf(context).scale(1);
                final inline =
                    !_firstSetup &&
                    effectiveWidth >= 760 &&
                    !handheldStacked(context);
                if (handheldStacked(context)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [total],
                  );
                }
                if (inline) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: total),
                      counts,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    total,
                    if (!_firstSetup) ...[const SizedBox(height: 12), counts],
                  ],
                );
              },
            ),
            if (!_firstSetup && !compact) ...[
              const SizedBox(height: 24),
              Text(
                'Changes in this review${review.counts.removed > 0 && !handheldStacked(context) ? ' · Includes channels being removed' : ''}',
                style: supportingStyle,
              ),
              const SizedBox(height: 12),
              if (review.entries.isNotEmpty)
                Semantics(
                  label: changeSummary,
                  child: ExcludeSemantics(
                    child: Row(
                      children: [
                        _segment(
                          review.counts.unchanged,
                          roles.mutedText,
                          height: 14,
                        ),
                        _segment(
                          review.counts.updated,
                          roles.secondaryText,
                          height: 14,
                        ),
                        _segment(
                          review.counts.added,
                          roles.progressFill,
                          height: 14,
                        ),
                        _segment(
                          review.counts.removed,
                          Theme.of(context).colorScheme.error,
                          height: 14,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            if (compact)
              const SizedBox(height: 8)
            else ...[
              const SizedBox(height: 24),
              Divider(height: 1, color: roles.subtleBorder),
              const SizedBox(height: 16),
            ],
            Text(
              'By source: ${sourceCounts.join(' · ')}',
              style: supportingStyle,
            ),
            if (review.mode == ChannelBuildMode.append &&
                review.plan.existingSkipped > 0)
              Padding(
                padding: EdgeInsets.only(top: compact ? 4 : 8),
                child: Text(
                  '${review.plan.existingSkipped} already in your lineup',
                  key: const ValueKey('existing-sources-skipped'),
                  style: supportingStyle,
                ),
              ),
            if (review.base.any((channel) => channel.builderKey == null))
              Padding(
                padding: EdgeInsets.only(top: compact ? 4 : 8),
                child: Text(
                  '${review.base.where((channel) => channel.builderKey == null).length} custom channels will be kept.',
                  style: supportingStyle,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// UI-B item 2: the removal consent sits in the action bar, beside the
  /// primary action it unlocks, so it can never scroll or clip away.
  Widget _stackedConfirmation(int count) {
    final roles = LineupTheme.of(context);
    final message =
        '$count existing generated ${count == 1 ? 'channel will' : 'channels will'} be removed.';
    final description = TextStyle(color: roles.secondaryText, fontSize: 15);
    final consent = CheckboxListTile(
      key: const ValueKey('channel-setup-replace-confirmation'),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.only(left: 4, right: 12),
      minTileHeight: 56,
      value: widget.removalConfirmed,
      title: const Text('I understand'),
      subtitle: Text(message, style: description),
      onChanged: (value) => widget.onRemovalConfirmationChanged(value == true),
    );
    final shortcut = _removalShortcut(count);
    return Material(
      color: roles.elevatedSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: Theme.of(context).colorScheme.error),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          final shortcutWidth =
              TextPainter.computeWidth(
                text: TextSpan(
                  text: _shortcutLabel(count),
                  style: LineupTypography.button,
                ),
                textDirection: direction,
                textScaler: scaler,
              ) +
              56; // TextButton horizontal padding.
          // Allow two lines beside the leading checkbox, including the tile
          // insets and gap. Reject an inline shortcut if it crowds the copy.
          final room = constraints.maxWidth - shortcutWidth - 80;
          final text = TextPainter(
            text: TextSpan(
              text: message,
              style: Theme.of(context).textTheme.bodyMedium!.merge(description),
            ),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 2,
          )..layout(maxWidth: math.max(0, room));
          final inline = room > 0 && !text.didExceedMaxLines;
          text.dispose();
          if (inline) {
            return Row(
              children: [
                Expanded(child: consent),
                shortcut,
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [consent, shortcut],
          );
        },
      ),
    );
  }

  Widget _stackedMethod() {
    final roles = LineupTheme.of(context);
    final busy = widget.notice == 'Updating review…';
    return Semantics(
      key: const ValueKey('review-build-method'),
      container: true,
      label: 'Build method',
      child: RadioGroup<ChannelBuildMode>(
        groupValue: widget.review.mode,
        onChanged: (mode) {
          if (mode != null) widget.onModeChanged(mode);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'How to apply this setup',
              style: TextStyle(color: roles.secondaryText, fontSize: 16),
            ),
            const SizedBox(height: 8),
            for (final mode in const [
              ChannelBuildMode.merge,
              ChannelBuildMode.replace,
              ChannelBuildMode.append,
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: HandheldRadioRow(
                  value: mode,
                  selected: widget.review.mode == mode,
                  title: switch (mode) {
                    ChannelBuildMode.merge => 'Update and add',
                    ChannelBuildMode.replace => 'Replace generated channels',
                    ChannelBuildMode.append => 'Add as new channels',
                  },
                  subtitle: _modeDescription(mode),
                ),
              ),
            if (busy)
              Text(
                widget.notice!,
                style: TextStyle(color: roles.secondaryText, fontSize: 16),
              ),
          ],
        ),
      ),
    );
  }

  // Keep this short, variable-height section in one sliver. A lazy list
  // estimates its extent until the last child is built, so its estimate
  // cannot reliably position the filters on the first jump.
  Widget _reviewIntro(List<Widget> children) => SliverToBoxAdapter(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  double get _filtersOffset {
    final sliver =
        _filtersKey.currentContext!.findRenderObject()! as RenderSliver;
    return sliver.constraints.precedingScrollExtent;
  }

  // A short viewport may only have space for the first result. Measure
  // the actual first row, including any wrapping, badges and change lines.
  // Null means row zero is still outside the lazy list's cache.
  double? get _searchOffset {
    final filters = _filtersOffset;
    final rows = _handheldRows;
    if (!_searchOpen || rows == null) return filters;
    final first = rows.firstChild;
    if (first == null || rows.indexOf(first) != 0) return null;
    final start = rows.constraints.precedingScrollExtent;
    final required = start - filters + first.size.height;
    return required > rows.constraints.viewportMainAxisExtent ? start : filters;
  }

  // Reserve just enough space to align even a one-result search.
  Widget _filterTail({required bool hasResults}) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final start = hasResults
          ? _searchOffset ?? _filtersOffset
          : _filtersOffset;
      final results = constraints.precedingScrollExtent - start;
      return SliverToBoxAdapter(
        child: SizedBox(
          height: math.max(0, constraints.viewportMainAxisExtent - results),
        ),
      );
    },
  );

  void _reviewRemovals() {
    _closeSearch(restoreFocus: false);
    setState(() => _filter = SetupReviewFilter.removed);
    widget.onFilterChanged(_filter);
    _jumpToFilters();
  }

  void _jumpToFilters() {
    _anchor.jumpAfterLayout(() {
      final offset = _searchOffset;
      _rosterScroll.jumpTo(offset ?? _filtersOffset);
      if (offset == null) {
        // Opening search from far down the list builds row zero on the
        // next layout. A drag or plan replacement still cancels this jump.
        _anchor.jumpAfterLayout(() {
          final target = _searchOffset;
          if (target != null) _rosterScroll.jumpTo(target);
        });
      }
      final chip = _chipKeys[_selectedFilter]!.currentContext;
      if (chip != null) {
        final horizontal = Scrollable.of(chip, axis: Axis.horizontal);
        unawaited(
          horizontal.position.ensureVisible(
            chip.findRenderObject()!,
            alignment: .5,
          ),
        );
      }
    });
  }

  String _shortcutLabel(int count) =>
      'Review $count ${count == 1 ? 'removal' : 'removals'}';

  Widget _removalShortcut(int count) => LineupTouchTarget(
    onPressed: _reviewRemovals,
    child: TextButton(
      onPressed: _reviewRemovals,
      child: Text(_shortcutLabel(count)),
    ),
  );

  Widget _pinnedSearch({bool compact = false}) => TextField(
    textAlignVertical: compact ? TextAlignVertical.center : null,
    key: const ValueKey('channel-setup-review-search'),
    controller: _search,
    focusNode: _searchFocus,
    decoration: InputDecoration(
      contentPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 18)
          : null,
      prefixIcon: const Icon(Icons.search),
      suffixIconConstraints: BoxConstraints(
        minWidth: LineupCanvas.minimumTouchExtentOf(context) + .001,
        minHeight: LineupCanvas.minimumTouchExtentOf(context) + .001,
      ),
      hintText: 'Search by name or number',
      suffixIcon: LineupTouchTarget(
        onPressed: _closeSearch,
        child: IconButton(
          tooltip: 'Clear search',
          onPressed: _closeSearch,
          icon: const Icon(Icons.close),
        ),
      ),
    ),
    onChanged: (value) {
      setState(() {});
      widget.onSearchChanged(value);
    },
  );

  double _keyboardInset = 0;

  // Opening the keyboard can shrink the results after the first search
  // jump. Recheck an aligned jump only while the keyboard is growing.
  // Closing it or scrolling the list never moves the results.
  void _recheckSearchJump() {
    final inset = View.of(context).viewInsets.bottom;
    if (inset > _keyboardInset &&
        _searchOpen &&
        _rosterScroll.hasClients &&
        _filtersKey.currentContext != null &&
        (_rosterScroll.offset - _filtersOffset).abs() < 1) {
      _jumpToFilters();
    }
    _keyboardInset = inset;
  }

  Widget _stackedRoster(List<Widget> intro, BoxConstraints constraints) {
    final review = widget.review;
    final roles = LineupTheme.of(context);
    final entries = _visibleEntries;
    final filtered = _selectedFilter != SetupReviewFilter.all;
    final query = _search.text.trim().toLowerCase();
    final textStyle = TextStyle(color: roles.secondaryText, fontSize: 16);
    Widget gutter(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: handheldGutter),
      child: child,
    );
    final kinds = review.entries.map((entry) => entry.kind).toSet().length;
    final bar = widget.pageBar;
    const gap = 8.0;
    final room = HandheldListRoom.resolve(
      context,
      availableHeight: constraints.maxHeight,
      pageBarHeight: bar?.naturalHeight(context, constraints.maxWidth) ?? 0,
      searchHeight: _searchOpen
          ? HandheldListRoom.searchFieldHeight(context) + gap
          : 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (room.pinPageBar && bar != null) bar,
        if (_searchOpen) ...[
          SizedBox(
            key: const ValueKey('review-search-slot'),
            height: room.searchHeight - (room.searchOnly ? 0 : gap),
            child: gutter(_pinnedSearch(compact: room.searchOnly)),
          ),
          if (!room.searchOnly) SizedBox(height: gap),
        ],
        Expanded(
          child: CustomScrollView(
            controller: _rosterScroll,
            key: const ValueKey('channel-setup-review-roster'),
            slivers: [
              _reviewIntro([
                // While search is open, a bar without room stays out. Its
                // coming and going with the keyboard would move the results.
                if (bar != null && !room.pinPageBar && !_searchOpen) bar,
                const HandheldStepProgress(step: 3, label: 'Review'),
                for (final child in intro) gutter(child),
              ]),
              SliverToBoxAdapter(
                key: _filtersKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    HandheldChipRow(
                      children: [
                        HandheldFilterChip(
                          key: _chipKeys[SetupReviewFilter.all],
                          label: 'All',
                          count: review.entries.length,
                          selected: !filtered,
                          onSelected: () {
                            setState(() => _filter = SetupReviewFilter.all);
                            widget.onFilterChanged(SetupReviewFilter.all);
                          },
                        ),
                        for (final (filter, count) in [
                          (SetupReviewFilter.added, review.counts.added),
                          (SetupReviewFilter.updated, review.counts.updated),
                          (SetupReviewFilter.removed, review.counts.removed),
                          (
                            SetupReviewFilter.unchanged,
                            review.counts.unchanged,
                          ),
                        ])
                          if (count > 0)
                            HandheldFilterChip(
                              key: _chipKeys[filter],
                              label: _capitalized(filter.name),
                              count: count,
                              swatch: _changeColor(filter),
                              selected: _selectedFilter == filter,
                              onSelected: () {
                                setState(() => _filter = filter);
                                widget.onFilterChanged(filter);
                              },
                            ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    gutter(
                      Text(
                        filtered || query.isNotEmpty
                            ? '${entries.length} matching ${entries.length == 1 ? 'channel' : 'channels'}'
                            : '${entries.length} review entries',
                        style: textStyle,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Divider(height: 1, color: roles.subtleBorder),
                  ],
                ),
              ),
              if (entries.isEmpty)
                SliverToBoxAdapter(child: _emptyRoster(query, filtered))
              else
                SliverList.builder(
                  key: _handheldRowsKey,
                  itemCount: entries.length,
                  itemBuilder: (_, index) {
                    final entry = entries[index];
                    final channel = entry.channel;
                    final changes = entry.kind == SetupReviewKind.updated
                        ? _changedFields(entry.before, channel)
                        : const <String>[];
                    final kind = SetupReviewFilter.values.byName(
                      entry.kind.name,
                    );
                    return KeyedSubtree(
                      key: ValueKey(channel.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: handheldGutter,
                        ),
                        child: HandheldStackedRow(
                          key: ValueKey('review-channel-${channel.id}'),
                          number: channel.number,
                          name: channel.name,
                          removed: entry.kind == SetupReviewKind.removed,
                          facts: [
                            '${widget.sourceLabel(channel.source)} · ${_playbackLabel(channel)}',
                            ...changes,
                          ].join('\n'),
                          badge: kinds > 1
                              ? HandheldBadge(
                                  _capitalized(entry.kind.name),
                                  color: _changeColor(kind),
                                )
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
              _filterTail(hasResults: entries.isNotEmpty),
            ],
          ),
        ),
      ],
    );
  }

  Widget _segment(int count, Color color, {required double height}) =>
      count == 0
      ? const SizedBox.shrink()
      : Expanded(
          flex: count,
          child: Container(height: height, color: color),
        );

  ({Map<BuilderStrategy, int> byStrategy, int other}) _finalGeneratedCounts(
    List<Channel> channels,
  ) {
    final byStrategy = <BuilderStrategy, int>{};
    var other = 0;
    for (final channel in channels.where(
      (candidate) => candidate.builderKey != null,
    )) {
      final strategy = widget
          .review
          .strategyBySource[canonicalSourceIdentity(channel.source)];
      if (strategy == null) {
        other++;
      } else {
        byStrategy.update(strategy, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return (byStrategy: byStrategy, other: other);
  }

  Color _changeColor(SetupReviewFilter filter) => switch (filter) {
    SetupReviewFilter.added => LineupTheme.of(context).progressFill,
    SetupReviewFilter.removed =>
      handheldStacked(context)
          ? Theme.of(context).colorScheme.error
          : LineupTheme.of(context).liveAccent,
    SetupReviewFilter.updated => LineupTheme.of(context).secondaryText,
    _ => LineupTheme.of(context).mutedText,
  };

  Widget _filterChip(SetupReviewFilter filter, int count) {
    final roles = LineupTheme.of(context);
    final selected = _selectedFilter == filter;
    return Semantics(
      selected: selected,
      child: LineupTouchTarget.button(
        TextButton(
          onPressed: () {
            setState(() => _filter = filter);
            widget.onFilterChanged(filter);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected ? roles.progressFill : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            child: Text(
              '${_capitalized(filter.name)} $count',
              style: TextStyle(
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _roster({
    List<Widget> leading = const [],
    bool includeRemoval = false,
  }) {
    final review = widget.review;
    final roles = LineupTheme.of(context);
    final textStyle = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: roles.secondaryText, fontSize: 18, height: 1.4);
    final searchStyle = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: roles.primaryText, fontSize: 18, height: 1.4);
    final query = _search.text.trim().toLowerCase();
    final entries = _visibleEntries;
    final filtered = _selectedFilter != SetupReviewFilter.all;
    final pinned = DeviceProfile.of(context).isHandheld;
    // Unlike a single-kind tab, Show all can mix removals with kept rows.
    final changeWidth = _firstSetup || (!filtered && _tabs.length > 1)
        ? _reviewChangeWidth()
        : 0.0;
    final roster = LineupCompactControls(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (_rosterFocused != focused) {
            setState(() => _rosterFocused = focused);
          }
        },
        child: CustomScrollView(
          controller: _rosterScroll,
          key: const ValueKey('channel-setup-review-roster'),
          slivers: [
            if (leading.isNotEmpty)
              pinned
                  ? _reviewIntro(leading)
                  : SliverList.list(children: leading),
            // The overview gets shorter while the keyboard is open.
            if (pinned && leading.isNotEmpty)
              const HandheldRowsOrigin(pinnedExtent: 0, keepAligned: true),
            SliverList.list(
              key: pinned ? _filtersKey : null,
              children: [
                if (!pinned || !_firstSetup)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (!_firstSetup) ...[
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              // Keep tabs after the intro (-1) and before search
                              // (0), so vertical remote traversal reaches rows.
                              for (final (index, tab) in _tabs.indexed)
                                FocusTraversalOrder(
                                  order: NumericFocusOrder(-0.5 + index * 0.1),
                                  child: _filterChip(tab.$1, tab.$2),
                                ),
                            ],
                          ),
                        ),
                        if (!pinned) const SizedBox(width: 16),
                      ],
                      if (!pinned)
                        Expanded(
                          child: FocusTraversalOrder(
                            order: const NumericFocusOrder(0),
                            child: LineupTextFieldActivation(
                              focusNode: _searchFocus,
                              builder:
                                  (
                                    fieldContext,
                                    fieldFocus,
                                    finishEditing,
                                  ) => TextField(
                                    onEditingComplete: finishEditing,
                                    focusNode: fieldFocus,
                                    key: const ValueKey(
                                      'channel-setup-review-search',
                                    ),
                                    controller: _search,
                                    style: searchStyle.copyWith(
                                      color: LineupTheme.of(fieldContext)
                                          .primaryText,
                                    ),
                                    decoration: InputDecoration(
                                      hintText:
                                          'Search channels by name or number',
                                      hintStyle: searchStyle.copyWith(
                                        color: LineupTheme.of(fieldContext)
                                            .primaryText,
                                      ),
                                    ),
                                    onChanged: (value) {
                                      setState(() {});
                                      widget.onSearchChanged(value);
                                    },
                                  ),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (_firstSetup) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${entries.length} ${entries.length == 1 ? 'channel' : 'channels'}',
                    style: textStyle,
                  ),
                ],
                const SizedBox(height: 12),
                _rosterHeader(changeWidth),
              ],
            ),
            if (entries.isEmpty)
              SliverToBoxAdapter(child: _emptyRoster(query, filtered))
            else
              SliverList.builder(
                key: pinned ? _handheldRowsKey : null,
                itemCount: entries.length,
                itemBuilder: (_, index) => KeyedSubtree(
                  key: ValueKey(entries[index].channel.id),
                  child: _reviewRow(entries[index], index, changeWidth),
                ),
                findChildIndexCallback: (key) {
                  final index = entries.indexWhere(
                    (entry) => ValueKey(entry.channel.id) == key,
                  );
                  return index < 0 ? null : index;
                },
              ),
            if (pinned) _filterTail(hasResults: entries.isNotEmpty),
            if (includeRemoval && _missingSources.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: FocusTraversalOrder(
                    order: NumericFocusOrder(review.entries.length + .5),
                    child: _missingSourceReview(),
                  ),
                ),
              ),
            if (includeRemoval && review.counts.removed > 0)
              SliverToBoxAdapter(
                child: FocusTraversalOrder(
                  order: NumericFocusOrder(review.entries.length + 1),
                  child: _removalNotice(review.counts.removed),
                ),
              ),
          ],
        ),
      ),
    );
    if (!pinned) return roster;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_searchOpen || !_firstSetup)
          Row(
            children: [
              if (_searchOpen)
                Expanded(child: _pinnedSearch())
              else
                const Spacer(),
              if (!_firstSetup)
                LineupTouchTarget.button(
                  TextButton(
                    key: const ValueKey('review-show-all'),
                    onPressed: () {
                      setState(() => _filter = SetupReviewFilter.all);
                      widget.onFilterChanged(SetupReviewFilter.all);
                    },
                    child: const Text('Show all'),
                  ),
                ),
            ],
          ),
        Expanded(child: roster),
      ],
    );
  }

  double _reviewChangeWidth() {
    final style = Theme.of(context).textTheme.bodyMedium!
        .copyWith(fontSize: 18, height: 1.4);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    var width = 120.0;
    for (final label in [
      'Change',
      'Unchanged',
      '· Updated',
      '+ Added',
      'Removed',
    ]) {
      width = math.max(
        width,
        TextPainter.computeWidth(
              text: TextSpan(text: label, style: style),
              textDirection: direction,
              textScaler: scaler,
              maxLines: 1,
            ) +
            8,
      );
    }
    return width;
  }

  Widget _rosterHeader(double changeWidth) {
    final roles = LineupTheme.of(context);
    final headerStyle = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: roles.secondaryText, fontSize: 18, height: 1.4);
    return DecoratedBox(
      key: const ValueKey('review-roster-header'),
      decoration: BoxDecoration(color: roles.primarySurface),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 52, 8),
        child: Row(
          children: [
            SizedBox(width: 80, child: Text('No.', style: headerStyle)),
            Expanded(
              flex: _nameFlex,
              child: Text('Channel', style: headerStyle),
            ),
            Expanded(
              flex: _sourceFlex,
              child: Text('Source', style: headerStyle),
            ),
            Expanded(flex: 16, child: Text('Playback', style: headerStyle)),
            if (changeWidth > 0)
              SizedBox(
                width: changeWidth,
                child: Text(
                  'Change',
                  textAlign: TextAlign.end,
                  style: headerStyle,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _emptyRoster(String query, bool filtered) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          query.isNotEmpty
              ? 'No matching channels'
              : 'No channels in this filter',
        ),
        if (query.isNotEmpty || _firstSetup)
          LineupInlineLink(
            onPressed: DeviceProfile.of(context).isHandheld && query.isNotEmpty
                ? _closeSearch
                : () => setState(() {
                    if (query.isNotEmpty) _search.clear();
                    if (query.isNotEmpty) widget.onSearchChanged('');
                  }),
            child: Text(query.isNotEmpty ? 'Clear search' : 'Show all'),
          ),
      ],
    ),
  );

  Widget _reviewRow(SetupReviewEntry entry, int index, double changeWidth) {
    if (!DeviceProfile.of(context).isTv) {
      return _reviewRowContent(context, entry, changeWidth);
    }
    return FocusTraversalOrder(
      order: NumericFocusOrder(index + 1),
      child: Focus(
        focusNode: _rowScopes.putIfAbsent(
          entry.channel.id,
          () => FocusNode(debugLabel: 'Review row ${entry.channel.id}'),
        ),
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => _rowKey(entry.channel.id, event),
        child: LineupRowSurface(
          selected: false,
          child: Builder(
            builder: (context) =>
                _reviewRowContent(context, entry, changeWidth),
          ),
        ),
      ),
    );
  }

  Widget _reviewRowContent(
    BuildContext context,
    SetupReviewEntry entry,
    double changeWidth,
  ) {
    final roles = LineupTheme.of(context);
    final focusedTv =
        DeviceProfile.of(context).isTv &&
        LineupFocusScope.visible(context, Focus.of(context).hasFocus);
    final textTheme = Theme.of(context).textTheme;
    final nameStyle = textTheme.bodyMedium!.copyWith(
      color: roles.primaryText,
      fontSize: 20,
      height: 1.4,
    );
    final metaStyle = textTheme.bodyMedium!.copyWith(
      color: roles.secondaryText,
      fontSize: 18,
      height: 1.4,
    );
    final changeStyle = metaStyle.copyWith(
      color: switch (entry.kind) {
        SetupReviewKind.unchanged => roles.mutedText,
        SetupReviewKind.updated => roles.secondaryText,
        SetupReviewKind.added => roles.secondaryText,
        SetupReviewKind.removed =>
          focusedTv ? roles.primaryText : Theme.of(context).colorScheme.error,
      },
    );
    final content = LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width:
                80 +
                (constraints.maxWidth - changeWidth - 80).clamp(
                      0.0,
                      double.infinity,
                    ) *
                    _nameFlex /
                    92,
            child: ChannelIdentity(
              maxLines: null,
              channel: entry.channel,
              libraryTag: ChannelIdentity.libraryTagFor(
                entry.channel,
                entry.kind == SetupReviewKind.removed
                    ? widget.review.base
                    : widget.review.finalChannels,
              ),
              numberWidth: 80,
              nameStyle: nameStyle,
              numberStyle: metaStyle,
              supportStyle: metaStyle,
            ),
          ),
          Expanded(
            flex: _sourceFlex,
            // The two-part label stays on one line, as in Manage channels.
            child: widget.channelSource == null
                ? Text(_columnSource(entry.channel), style: metaStyle)
                : Padding(
                    padding: const EdgeInsetsDirectional.only(end: 16),
                    child: Text(
                      _columnSource(entry.channel),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                  ),
          ),
          Expanded(
            flex: 16,
            child: Text(_playbackLabel(entry.channel), style: metaStyle),
          ),
          if (changeWidth > 0)
            SizedBox(
              width: changeWidth,
              child: Text(
                switch (entry.kind) {
                  SetupReviewKind.added => '+ Added',
                  SetupReviewKind.updated => '· Updated',
                  _ => _capitalized(entry.kind.name),
                },
                textAlign: TextAlign.end,
                style: changeStyle,
              ),
            ),
        ],
      ),
    );
    final changes = _changedFields(entry.before, entry.channel);
    return DecoratedBox(
      key: ValueKey('review-channel-${entry.channel.id}'),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: roles.subtleBorder)),
      ),
      child: entry.kind == SetupReviewKind.updated && changes.isNotEmpty
          ? ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              title: content,
              childrenPadding: const EdgeInsets.fromLTRB(92, 0, 12, 16),
              children: [
                for (final change in changes)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      change,
                      style: metaStyle.copyWith(
                        fontFamilyFallback: const ['Arial'],
                      ),
                    ),
                  ),
              ],
            )
          : Focus(
              canRequestFocus: DeviceProfile.of(context).isTv,
              skipTraversal: !DeviceProfile.of(context).isTv,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 52, 16),
                child: content,
              ),
            ),
    );
  }

  // Of 92 parts, with 16 for Playback. The two-part label needs more room.
  int get _sourceFlex => widget.channelSource == null ? 16 : 26;
  int get _nameFlex => 92 - 16 - _sourceFlex;

  String _columnSource(Channel channel) =>
      widget.channelSource?.call(channel) ?? widget.sourceLabel(channel.source);

  /// Two sources can share a column label and still differ in their libraries.
  String _sourceChange(Channel before, Channel after) {
    var (from, to) = (_columnSource(before), _columnSource(after));
    if (from == to) {
      from = widget.sourceLabel(before.source);
      to = widget.sourceLabel(after.source);
    }
    return 'Source: $from → $to';
  }

  List<String> _changedFields(Channel? before, Channel after) {
    if (before == null) return const [];
    return [
      if (before.name != after.name) 'Name: ${before.name} → ${after.name}',
      if (before.number != after.number)
        'Number: ${before.number} → ${after.number}',
      if (!canonicalSourceEquals(before.source, after.source))
        _sourceChange(before, after),
      if (before.playbackMode != after.playbackMode ||
          before.blockSize != after.blockSize ||
          before.includeSpecials != after.includeSpecials)
        'Playback: ${_playbackLabel(before)} → ${_playbackLabel(after)}',
    ];
  }
}

class _ReviewSegmentLabel extends StatelessWidget {
  const _ReviewSegmentLabel(this.label);
  final String label;
  @override
  Widget build(BuildContext context) {
    final text = Text(label);
    if (!DeviceProfile.of(context).isHandheld) return text;
    // SegmentedButton does not forward minimumSize to its individual
    // buttons. Reserve the hit area inside each segment instead.
    final extent = LineupTouchTarget.headerExtentOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: extent, minHeight: extent),
      child: Center(widthFactor: 1, heightFactor: 1, child: text),
    );
  }
}

String _applyLabel(ChannelBuildMode mode, bool firstSetup) => switch (mode) {
  ChannelBuildMode.replace =>
    firstSetup ? 'Create lineup' : 'Replace generated channels',
  ChannelBuildMode.append => 'Add channels',
  ChannelBuildMode.merge => 'Apply changes',
};

String _playbackLabel(Channel channel) => switch (channel.playbackMode) {
  PlaybackMode.shuffle => 'Shuffle',
  PlaybackMode.sequential => 'In order',
  PlaybackMode.block =>
    'Mini-marathons · ${channel.blockSize ?? 3}${channel.includeSpecials ? ' · specials' : ''}',
};

String _capitalized(String value) =>
    '${value[0].toUpperCase()}${value.substring(1)}';
