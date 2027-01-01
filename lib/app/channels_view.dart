import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../channels/channel.dart';
import '../channels/channel_builder.dart';
import '../channels/channel_filter.dart';
import '../playback/player_coordinator.dart';
import '../plex/plex_models.dart' show PlexLibrary;
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/channel_facts.dart'
    show channelLibraryNames, channelSourceColumnLabel, handheldChannelFacts;
import '../ui/channel_identity.dart';
import '../ui/program_text.dart';
import '../ui/text_measure.dart';
import '../ui/handheld_list_room.dart';
import '../ui/handheld_management.dart';
import '../ui/lineup_canvas.dart';
import '../ui/lineup_list_reveal.dart';
import 'channel_health_monitor.dart';
import 'channel_setup/review_step.dart' show HandheldRosterAnchor;
import 'channel_studio_view.dart';
import 'lineup_controller.dart';
import 'navigation_shortcuts.dart';

enum _DirectoryMode { normal, selection, reorder }

/// How many channels get another number when [base] is saved in the order of
/// [orderedIds]. The lineup keeps its numbers and its gaps: the first channel
/// takes the lowest number.
@visibleForTesting
int changedChannelNumbers(List<Channel> base, List<String> orderedIds) {
  final numbers = [for (final channel in base) channel.number]..sort();
  final current = {for (final channel in base) channel.id: channel.number};
  var changed = 0;
  for (final (index, id) in orderedIds.indexed) {
    if (current[id] != numbers[index]) changed++;
  }
  return changed;
}

enum _DirectoryView { channelOrder, groupedBySource }

typedef _DirectoryGroupHeader = ({String key, String label, int count});

enum _RowAction { watch, favourite, edit, duplicate, delete }

enum _StackedFilter {
  all(ChannelFilter.all),
  favourites(ChannelFilter.favourites),
  custom(_customFilter),
  generated(null);

  const _StackedFilter(this.wideKey);
  final ChannelFilterKey? wideKey;
}

const ChannelFilterKey _customFilter = (
  group: ChannelFilterGroup.sourceType,
  value: 'custom',
);

enum _DirectoryAction { generate, select, reorder }

enum _MoveAction { up, down, to }

typedef _MoveDestination = ({String id, bool after});

double _channelTouchExtent(BuildContext context) =>
    math.max(56, LineupCanvas.minimumTouchExtentOf(context) + .001);

ButtonStyle? _channelMoveButtonStyle(BuildContext context) =>
    DeviceProfile.of(context).isHandheld
    ? TextButton.styleFrom(
        minimumSize: Size.square(_channelTouchExtent(context)),
      )
    : null;

double _moveKeyboardInset(BuildContext context) {
  // Observe inset changes and use the raw view value because a parent can
  // already have consumed the inset in its MediaQuery.
  MediaQuery.viewInsetsOf(context);
  return View.of(context).viewInsets.bottom /
      LineupCanvas.physicalPixelRatioOf(context);
}

class ChannelsView extends StatefulWidget {
  const ChannelsView({
    required this.controller,
    required this.player,
    required this.onOpenPlayer,
    required this.onOpenMenu,
    required this.menuFocusNode,
    this.onBack,
    this.showNavigationMenu = true,
    this.backLabel = '‹ Back to Guide',
    this.focusNode,
    this.clock,
    super.key,
  });

  final LineupController controller;
  final PlayerCoordinator player;
  final VoidCallback onOpenPlayer;
  final LineupMenuCallback onOpenMenu;
  final FocusNode menuFocusNode;
  final VoidCallback? onBack;
  final bool showNavigationMenu;
  final String backLabel;
  final FocusNode? focusNode;
  final DateTime Function()? clock;

  @override
  State<ChannelsView> createState() => ChannelsViewState();
}

class ChannelsViewState extends State<ChannelsView> {
  Future<void>? _generateLineupEntry;
  String? _error;
  ChannelStudioMode? _studioMode;
  Channel? _studioChannel;
  String? _returnFocusId;
  late final _anchor = HandheldRosterAnchor(
    _directoryScroll,
    () => _directoryRows,
  );
  final _search = TextEditingController();
  final _directoryScroll = ScrollController();
  final _searchSlot = GlobalKey();
  final _rowsOrigin = GlobalKey();
  final _scrollingError = GlobalKey();
  final _searchFocus = FocusNode(debugLabel: 'Search channels');
  // A selection stays with its layout until the user explicitly picks another
  // filter. Only All, Favorites and Custom have equivalents across the B0 boundary.
  ChannelFilterKey _filter = ChannelFilter.all;
  _StackedFilter _stackedFilter = _StackedFilter.all;

  List<Channel>? _filterLineup;
  late ChannelFilter _channelFilter;
  final _personLabels = StudioPersonLabels();
  _DirectoryMode _mode = _DirectoryMode.normal;
  _DirectoryView _view = _DirectoryView.channelOrder;
  bool _restoredView = false;
  final _openGroups = <String>{'custom'};
  final _collapsedSearchGroups = <String>{};
  String _searchQuery = '';
  final _groupFocus = <String, FocusNode>{};
  final _scheduleRequests = <String, Channel>{};
  bool _scheduleRequestPending = false;
  Timer? _clockTick;
  final Set<String> _selectedIds = {};
  bool _showSelected = false;
  bool _saving = false;
  List<Channel> _reorderBase = const [];
  List<String> _reorderIds = const [];
  final _openFocus = <String, FocusNode>{};
  final _stackedActionsFocus = <String, FocusNode>{};
  int _actionsGeneration = 0;
  List<String> _lastChannelOrder = const [];
  final _addFocus = FocusNode(debugLabel: 'Add a custom channel');
  final _filterFocus = FocusNode(debugLabel: 'Channel filter');
  final _viewFocus = FocusNode(debugLabel: 'Channel view');
  final _selectionFocus = FocusNode(debugLabel: 'Select channels');
  final _selectionCancelFocus = FocusNode(debugLabel: 'Cancel selection');
  final _reorderFocus = FocusNode(debugLabel: 'Reorder channels');
  final _reorderCancelFocus = FocusNode(debugLabel: 'Cancel reorder');
  final _moveFocus = <(String, _MoveAction), FocusNode>{};
  Future<bool>? _leaveRequest;
  bool _focusPruneScheduled = false;
  bool _focusPruneNeedsRestore = false;
  String? _focusPruneAnchorId;
  int? _focusPruneAnchorIndex;
  bool _returnToAdd = false;
  late ChannelHealthMonitor _healthMonitor;
  final _visibleHealthIds = <String>{};
  bool _visibleHealthPostFrameScheduled = false;
  GlobalKey<ChannelStudioViewState> _studioKey =
      GlobalKey<ChannelStudioViewState>();

  bool get studioOpen => _studioOpen;

  bool get _studioOpen => _studioMode != null;
  ChannelStudioViewState? get _studio => _studioKey.currentState;

  @override
  void initState() {
    super.initState();
    _search.addListener(_searchChanged);
    widget.player.guide.addListener(_guideChanged);
    _clockTick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && _view == _DirectoryView.groupedBySource && !_studioOpen) {
        setState(() {});
      }
    });
    _healthMonitor = ChannelHealthMonitor(controller: widget.controller)
      ..addListener(_healthChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredView) return;
    _restoredView = true;
    final stored = PageStorage.maybeOf(context)
        ?.readState(context, identifier: 'channels-directory-view');
    if (stored is _DirectoryView) _view = stored;
  }

  void _setView(_DirectoryView view) {
    setState(() => _view = view);
    PageStorage.maybeOf(context)
        ?.writeState(context, view, identifier: 'channels-directory-view');
  }

  void _guideChanged() {
    if (mounted && _view == _DirectoryView.groupedBySource && !_studioOpen) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant ChannelsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player.guide, widget.player.guide)) {
      oldWidget.player.guide.removeListener(_guideChanged);
      widget.player.guide.addListener(_guideChanged);
    }
    if (identical(oldWidget.controller, widget.controller)) return;
    _healthMonitor
      ..removeListener(_healthChanged)
      ..dispose();
    _healthMonitor = ChannelHealthMonitor(controller: widget.controller)
      ..addListener(_healthChanged);
    _visibleHealthIds.clear();
  }

  void _healthChanged() {
    if (mounted) setState(() {});
  }

  void openNew() {
    _actionsGeneration++;
    if (_saving) return;
    setState(() {
      _studioKey = GlobalKey<ChannelStudioViewState>();
      _studioMode = ChannelStudioMode.createCustom;
      _studioChannel = null;
      _returnFocusId = null;
      _returnToAdd = true;
      _error = null;
    });
  }

  void _open(Channel channel) => setState(() {
    _actionsGeneration++;
    _studioKey = GlobalKey<ChannelStudioViewState>();
    _studioMode = channel.builderKey == null
        ? ChannelStudioMode.editCustom
        : ChannelStudioMode.inspectGenerated;
    _studioChannel = channel;
    _returnFocusId = channel.id;
    _returnToAdd = false;
    _error = null;
  });

  void _openDuplicate(Channel source) => setState(() {
    _studioKey = GlobalKey<ChannelStudioViewState>();
    _studioMode = ChannelStudioMode.duplicateCustom;
    _studioChannel = source;
    _returnFocusId = source.id;
    _returnToAdd = false;
    _error = null;
  });

  /// Claims one local management Back action, if the current leaf has one.
  ///
  /// A false result is deliberately side-effect-free: the shell may then
  /// resolve the Channels route's captured parent. Directory transactions and
  /// Studio leave guards claim the press while they are pending.
  bool handleBack() {
    if (_saving || _leaveRequest != null) return true;
    if (_studioOpen) {
      unawaited(_handleStudioBack());
      return true;
    }
    if (_showSelected && !handheldStacked(context)) {
      final selectedFocusId = _selectedIds.firstOrNull;
      setState(() => _showSelected = false);
      _restoreNavigationFocus(preferredId: selectedFocusId);
      return true;
    }
    switch (_mode) {
      case _DirectoryMode.normal:
        return false;
      case _DirectoryMode.selection:
        _cancelSelection();
        return true;
      case _DirectoryMode.reorder:
        if (_reorderDirty) {
          unawaited(requestLeave());
        } else {
          _cancelReorder();
        }
        return true;
    }
  }

  /// Restores focus to an attached control in the current directory
  /// projection. The shell may call this after Channels is mounted.
  void restoreNavigationFocus() => _restoreNavigationFocus();

  bool _isTvBackEvent(BuildContext context, KeyEvent event) {
    if (!DeviceProfile.of(context).isTv || event is! KeyDownEvent) {
      return false;
    }
    return event.logicalKey == LogicalKeyboardKey.goBack ||
        event.logicalKey == LogicalKeyboardKey.escape;
  }

  Future<bool> requestLeave([String? focusId]) =>
      _leaveRequest ??= _requestLeave(focusId)
          .whenComplete(() => _leaveRequest = null);

  Future<bool> _requestLeave(String? focusId) async {
    if (_saving) return false;
    if (_reorderDirty) {
      if (!await _confirmDiscard('Your unsaved channel order will be lost.') ||
          !mounted) {
        return false;
      }
      _cancelReorder();
      return true;
    }
    if (!_studioOpen) return true;
    final studio = _studio;
    if (studio == null || studio.saving) return false;
    if (studio.dirty) {
      if (!await _confirmDiscard(
            'Your unsaved Channel Studio changes will be lost.',
          ) ||
          !mounted) {
        return false;
      }
    }
    _showList(focusId ?? _returnFocusId);
    return true;
  }

  Future<bool> _confirmDiscard(String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard changes?'),
          content: Text(message),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            if (DeviceProfile.of(context).isHandheld)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard changes'),
              )
            else
              LineupDestructiveButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard changes'),
              ),
          ],
        ),
      ) ??
      false;

  Future<void> closeStudio([String? focusId]) async {
    await requestLeave(focusId);
  }

  Future<void> _handleStudioBack([String? focusId]) async {
    final studio = _studio;
    if (_saving || _leaveRequest != null || studio == null || studio.saving) {
      return;
    }
    if (!studio.cancelPendingChoice()) await closeStudio(focusId);
  }

  Future<void> _openGenerateLineupFromStudio() =>
      _generateLineupEntry ??= _enterGenerateLineupFromStudio().whenComplete(
        () => _generateLineupEntry = null,
      );

  Future<void> _enterGenerateLineupFromStudio() async {
    if (!_studioOpen) return;
    final studio = _studio;
    if (studio == null || studio.saving) return;
    if (studio.dirty) {
      final discard =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Open Update lineup?'),
              content: const Text(
                'Your unsaved Studio draft cannot be carried into Update lineup. Existing custom channels remain protected while you review the proposed roster.',
              ),
              actions: [
                TextButton(
                  autofocus: true,
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Keep editing'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Discard draft and continue'),
                ),
              ],
            ),
          ) ??
          false;
      if (!discard || !mounted) return;
    }
    _showList(_returnFocusId);
    await widget.controller.enterChannelSetup();
  }

  void _showList(String? focusId) {
    setState(() {
      _studioMode = null;
      _studioChannel = null;
    });
    _restoreNavigationFocus(preferredId: focusId);
  }

  @override
  void dispose() {
    _clockTick?.cancel();
    widget.player.guide.removeListener(_guideChanged);
    for (final node in _groupFocus.values) {
      node.dispose();
    }
    _visibleHealthIds.clear();
    _healthMonitor
      ..removeListener(_healthChanged)
      ..dispose();
    _search.dispose();
    _directoryScroll.dispose();
    _searchFocus.dispose();
    _addFocus.dispose();
    _filterFocus.dispose();
    _viewFocus.dispose();
    _selectionFocus.dispose();
    _selectionCancelFocus.dispose();
    _reorderFocus.dispose();
    _reorderCancelFocus.dispose();
    _disposeMoveFocus();
    for (final node in [..._openFocus.values, ..._stackedActionsFocus.values]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = DeviceProfile.of(context);
    if (_studioMode case final mode?) {
      if (profile.isHandheld) _anchor.captureBeforeDetach();
      return PopScope(
        canPop: AndroidBackScope.claims(context),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !AndroidBackScope.claims(context)) {
            unawaited(profile.isHandheld ? _handleStudioBack() : closeStudio());
          }
        },
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (_isTvBackEvent(context, event) && handleBack()) {
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: ChannelStudioView(
            key: _studioKey,
            controller: widget.controller,
            mode: mode,
            channel: _studioChannel,
            onBack: profile.isHandheld ? _handleStudioBack : closeStudio,
            onOpenMenu: widget.showNavigationMenu ? widget.onOpenMenu : null,
            menuFocusNode: widget.menuFocusNode,
            onSaved: (id) {
              _returnFocusId = id;
              _returnToAdd = false;
            },
            onDuplicate: (draft) async {
              final lastSaved = _studio?.savedChannel;
              if (!await requestLeave(draft.id) || !mounted) return;
              // Keep editing returned above. Discarded edits must not reach
              // the copy, so copy the saved channel, or the version Studio
              // last saved if the channel has since been removed.
              final saved = widget.controller.channels
                  .where((channel) => channel.id == draft.id)
                  .firstOrNull;
              _openDuplicate(saved ?? lastSaved ?? draft);
            },
            onOpenChannel: (channel) async {
              if (await requestLeave(channel.id) && mounted) _open(channel);
            },
            onOpenGenerateLineup: _openGenerateLineupFromStudio,
            clock: widget.clock,
            onTune: (id) async {
              final originatingStudio = _studioKey;
              final success = await widget.player.tune(id);
              if (success &&
                  mounted &&
                  _studioOpen &&
                  identical(_studioKey, originatingStudio)) {
                widget.onOpenPlayer();
              }
              return success;
            },
          ),
        ),
      );
    }

    final channels = _sortedChannels();
    final liveIds = channels.map((channel) => channel.id).toSet();
    _selectedIds.removeWhere((id) => !liveIds.contains(id));
    final matching = _matchingChannels(channels);
    final filter = _channelFilter;
    final visible = _showSelected
        ? channels
              .where((channel) => _selectedIds.contains(channel.id))
              .toList(growable: false)
        : matching;
    _scheduleFocusPrune(liveIds);
    _lastChannelOrder = channels
        .map((channel) => channel.id)
        .toList(growable: false);
    final handheld = profile.isHandheld;
    final stacked = handheldStacked(context);
    if (handheld) {
      final reordering = _mode == _DirectoryMode.reorder;
      _anchor.update(
        context,
        stacked,
        reordering
            ? List.of(_reorderIds)
            : [
                for (final entry in _directoryEntries(visible))
                  entry is Channel ? entry.id : null,
              ],
        separated: !stacked && !reordering && _usesFlatDirectory,
      );
    }
    if (stacked) {
      final directory = _stackedDirectory(channels, matching, visible);
      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is UserScrollNotification &&
              notification.direction != ScrollDirection.idle) {
            _actionsGeneration++;
          }
          return _anchor.cancelOnDrag(notification);
        },
        child: _mode == _DirectoryMode.reorder
            ? _layoutReorderPage(directory)
            : directory,
      );
    }
    final headingStyle = LineupTypography.pageTitle.copyWith(
      color: LineupTheme.of(context).primaryText,
    );
    final countStyle = LineupTypography.body.copyWith(
      fontSize: _directorySize(28, 24),
      color: LineupTheme.of(context).secondaryText,
    );
    final actionLabelStyle = LineupTypography.tvLabelStyle(context);
    final bodyStyle = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(fontSize: 18);

    final page = LineupPage(
      title: 'Manage channels',
      showTitle: false,
      topBar: LineupTopBar(
        menuKey: const Key('channels-app-menu'),
        menuFocusNode: widget.menuFocusNode,
        onOpenMenu: widget.showNavigationMenu ? widget.onOpenMenu : null,
        trailing: widget.onBack == null
            ? null
            : Align(
                alignment: Alignment.centerRight,
                child: LineupTouchTarget(
                  onPressed: widget.onBack,
                  child: TextButton(
                    onPressed: widget.onBack,
                    child: Text(widget.backLabel),
                  ),
                ),
              ),
      ),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(vertical: _directorySize(24, 16)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _mode == _DirectoryMode.reorder
                                ? 'Reorder channels'
                                : 'Manage channels',
                            style: headingStyle,
                          ),
                          SizedBox(width: 12),
                          Text('${channels.length}', style: countStyle),
                        ],
                      ),
                      SizedBox(height: 6),
                      Text(
                        _mode == _DirectoryMode.reorder
                            ? 'Channels appear in number order. Reordering changes channel numbers.'
                            : _view == _DirectoryView.groupedBySource
                            ? 'Your lineup, grouped by where each channel comes from.'
                            : 'Your lineup, in channel order.',
                        style: bodyStyle?.copyWith(
                          color: LineupTheme.of(context).secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_mode == _DirectoryMode.normal && channels.isNotEmpty)
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.end,
                        children: [
                          LineupTouchTarget.button(
                            OutlinedButton(
                              focusNode: widget.focusNode,
                              onPressed: _saving
                                  ? null
                                  : widget.controller.enterChannelSetup,
                              child: Text(
                                'Update lineup…',
                                style: actionLabelStyle,
                              ),
                            ),
                          ),
                          LineupTouchTarget.button(
                            FilledButton(
                              focusNode: _addFocus,
                              onPressed: _saving ? null : openNew,
                              child: Text(
                                'Add a custom channel',
                                style: actionLabelStyle,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_error != null) ...[
            LineupNotice(message: _error!),
            SizedBox(height: 12),
          ],
          if (channels.isNotEmpty) ...[
            _directoryControls(matching, filter),
            SizedBox(height: 20),
            DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 18,
                color: LineupTheme.of(context).secondaryText,
              ),
              child: _mode == _DirectoryMode.reorder
                  ? _reorderColumns(
                      drag: const SizedBox.shrink(),
                      number: Text('No.', textAlign: _numberAlignment),
                      name: const Text('Channel'),
                      source: const Text('Source'),
                      playback: const Text('Playback'),
                      action: const Text('Move'),
                      heading: true,
                    )
                  : _directoryColumns(
                      leading: _mode == _DirectoryMode.selection
                          ? const SizedBox.shrink()
                          : null,
                      number: Text('No.', textAlign: _numberAlignment),
                      name: const Text('Channel'),
                      source: Text(
                        _view == _DirectoryView.groupedBySource
                            ? 'On now'
                            : 'Source',
                      ),
                      playback: const Text('Playback'),
                      action: const SizedBox.shrink(),
                      heading: true,
                    ),
            ),
            const Divider(height: 1),
          ],
          Expanded(
            child: channels.isEmpty
                ? LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            LineupEmptyState(
                              icon: Icons.view_list,
                              title: 'Build your first channel',
                              message: 'Generate a lineup from Plex or create one custom channel.',
                              action: LineupTouchTarget.button(
                                FilledButton.icon(
                                  focusNode: widget.focusNode,
                                  onPressed: _saving
                                      ? null
                                      : widget.controller.enterChannelSetup,
                                  icon: const Icon(Icons.auto_awesome_outlined),
                                  label: Text(
                                    'Generate lineup…',
                                    style: actionLabelStyle,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            LineupTouchTarget.button(
                              OutlinedButton.icon(
                                focusNode: _addFocus,
                                onPressed: _saving ? null : openNew,
                                icon: const Icon(Icons.add),
                                label: Text(
                                  'Add a custom channel',
                                  style: actionLabelStyle,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : _mode == _DirectoryMode.reorder
                ? _reorderList(channels)
                : visible.isEmpty
                ? LineupEmptyState(
                    icon: Icons.search_off,
                    title: _showSelected
                        ? 'No channels selected'
                        : 'No matching channels',
                    message: _showSelected
                        ? 'Return to results and select channels to inspect.'
                        : 'Adjust the search or channel filter.',
                    action: !_showSelected && _searchQuery.isNotEmpty
                        ? TextButton(
                            key: const Key('channels-clear-search-results'),
                            onPressed: _saving ? null : _clearSearch,
                            child: Text(
                              'Clear search',
                              style: actionLabelStyle,
                            ),
                          )
                        : null,
                  )
                : _directoryList(visible),
          ),
        ],
      ),
    );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (_isTvBackEvent(context, event) && handleBack()) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: handheld
          ? NotificationListener<ScrollNotification>(
              onNotification: _anchor.cancelOnDrag,
              child: page,
            )
          : page,
    );
  }

  void _searchChanged() {
    final query = _search.text.trim().toLowerCase();
    if (query == _searchQuery) return;
    _showFirstRow();
    setState(() {
      _actionsGeneration++;
      _searchQuery = query;
      _collapsedSearchGroups.clear();
    });
  }

  /// Another search or filter chip starts its stacked list at the first row.
  void _showFirstRow() =>
      HandheldRowsOrigin.reveal(_rowsOrigin, _directoryScroll);

  void _clearSearch() {
    _search.clear();
    final entries = _directoryEntries(_matchingChannels(_sortedChannels()));
    final row = entries.whereType<Channel>().firstOrNull;
    final group = entries.whereType<_DirectoryGroupHeader>().firstOrNull;
    if (entries.isEmpty) {
      _searchFocus.requestFocus();
      return;
    }
    void focusFirst() {
      if (!mounted || _studioOpen || _searchQuery.isNotEmpty) return;
      final target = [
        _openFocus[row?.id],
        _groupFocus[group?.key],
      ].where(_usableFocus).firstOrNull;
      (target ?? _searchFocus).requestFocus();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_directoryScroll.hasClients && _directoryScroll.offset != 0) {
        // The list may restore its previous position from PageStorage.
        _directoryScroll.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) => focusFirst());
      } else {
        focusFirst();
      }
    });
  }

  /// A search opens every group it matches without touching [_openGroups].
  bool _groupExpanded(String key) => _searchQuery.isEmpty
      ? _openGroups.contains(key)
      : !_collapsedSearchGroups.contains(key);

  void _toggleGroup(String key) => setState(() {
    LineupFocusScope.endHeldPress(context);
    final toggled = _searchQuery.isEmpty ? _openGroups : _collapsedSearchGroups;
    if (!toggled.remove(key)) toggled.add(key);
  });

  /// A row's focus and hover stay with its channel when the list changes.
  Key _directoryRowKey(Channel channel) =>
      ValueKey('channel-entry-${channel.id}');

  Widget _directoryList(List<Channel> visible) {
    int? indexOf(Key key, List<Object> rows) {
      final index = rows.indexWhere(
        (row) => row is Channel && _directoryRowKey(row) == key,
      );
      return index < 0 ? null : index;
    }

    if (_usesFlatDirectory) {
      return ListView.separated(
        controller: _directoryScroll,
        key: PageStorageKey(
          _showSelected ? 'channels-directory-selected' : 'channels-directory',
        ),
        itemCount: visible.length,
        findItemIndexCallback: (key) => indexOf(key, visible),
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) => _channelRow(context, visible[index]),
      );
    }
    final entries = _groupedEntries(visible);
    return ListView.builder(
      controller: _directoryScroll,
      key: const PageStorageKey('channels-directory-grouped'),
      itemCount: entries.length,
      findChildIndexCallback: (key) => indexOf(key, entries),
      itemBuilder: (context, index) {
        final entry = entries[index];
        if (entry is Channel) {
          return Column(
            key: _directoryRowKey(entry),
            mainAxisSize: MainAxisSize.min,
            children: [_channelRow(context, entry), const Divider(height: 1)],
          );
        }
        final group = entry as _DirectoryGroupHeader;
        final expanded = _groupExpanded(group.key);
        return LineupRowSurface(
          selected: false,
          child: TextButton(
            key: ValueKey('channel-group-${group.key}'),
            focusNode: _groupFocus.putIfAbsent(
              group.key,
              () => FocusNode(debugLabel: '${group.label} group'),
            ),
            onPressed: _saving ? null : () => _toggleGroup(group.key),
            child: Semantics(
              expanded: expanded,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Icon(expanded ? Icons.expand_more : Icons.chevron_right),
                    const SizedBox(width: 12),
                    Text(group.label, style: LineupTypography.title(24, 88)),
                    const SizedBox(width: 16),
                    Builder(
                      builder: (context) => Text(
                        group.count == 1
                            ? '1 channel'
                            : '${group.count} channels',
                        style: TextStyle(
                          color: LineupTheme.of(context).secondaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  List<Object> _groupedEntries(List<Channel> visible) {
    final groups = <String, List<Channel>>{};
    String keyFor(Channel channel) => channel.builderKey == null
        ? 'custom'
        : channelSourceType(channel)?.name ?? 'custom';
    for (final channel in visible) {
      final key = keyFor(channel);
      (groups[key] ??= []).add(channel);
    }
    const labels = {
      'custom': 'Custom',
      'collections': 'Collections',
      'recentlyAdded': 'Recently added',
      'genres': 'Genres',
      'decades': 'Decades',
      'studios': 'Studios',
      'actors': 'Actors',
      'directors': 'Directors',
      'playlists': 'Playlists',
    };
    final keys = [
      if (groups.containsKey('custom')) 'custom',
      ..._sortedChannels()
          .map(keyFor)
          .where((key) => key != 'custom' && groups.containsKey(key))
          .toSet(),
    ];
    return [
      for (final key in keys) ...[
        (key: key, label: labels[key]!, count: groups[key]!.length),
        if (_groupExpanded(key)) ...groups[key]!,
      ],
    ];
  }

  void _requestSchedule(Channel channel) {
    _scheduleRequests[channel.id] = channel;
    if (_scheduleRequestPending) return;
    _scheduleRequestPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduleRequestPending = false;
      final channels = _scheduleRequests.values.toList();
      _scheduleRequests.clear();
      if (mounted && _view == _DirectoryView.groupedBySource && !_studioOpen) {
        widget.player.guide.requestDirectoryRows(channels);
      }
    });
  }

  Widget _onNow(Channel channel, TextStyle? style) {
    final now = widget.clock?.call() ?? DateTime.now();
    final program = widget.player.guide.currentProgram(channel.id, now);
    if (program == null) return Text('—', style: style);
    final item = program.scheduled.item;
    final timeLeft =
        ' · ${remainingLabel(program.scheduled.end.difference(now))}';
    return Semantics(
      key: ValueKey('channel-on-now-${channel.id}'),
      label: '${programSemanticTitle(item)}$timeLeft',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                programTitle(item),
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: Text(
                timeLeft,
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _channelRow(BuildContext menuContext, Channel channel) {
    _noteVisibleHealth(channel.id);
    if (_view == _DirectoryView.groupedBySource) _requestSchedule(channel);
    // The selection-mode checkbox alone shows checked
    // state; the row surface carries focus and hover only.
    final rowFocus = _openFocus.putIfAbsent(
      channel.id,
      () => FocusNode(debugLabel: 'Open ${channel.name}'),
    );
    rowFocus.debugLabel = 'Open ${channel.name}';
    return LineupRowSurface(
      key: _directoryRowKey(channel),
      selected: false,
      // In selection mode the checkbox stands for the row.
      fillNode: _mode == _DirectoryMode.selection ? null : rowFocus,
      child: Builder(
        builder: (context) {
          final focusedTv = LineupFocusInk.isActive(context);
          final rowNameStyle = Theme.of(context).textTheme.titleMedium
              ?.copyWith(
                fontSize: _directorySize(22, 16),
                fontWeight: FontWeight.w500,
              );
          final rowSupportStyle = Theme.of(context).textTheme.bodyMedium
              ?.copyWith(
                fontSize: 18,
                color: LineupTheme.of(context).secondaryText,
              );
          return Material(
            key: ValueKey('channel-row-${channel.id}'),
            color: Colors.transparent,
            child: Tooltip(
              message: _mode == _DirectoryMode.selection
                  ? '${_selectedIds.contains(channel.id) ? 'Deselect' : 'Select'} ${channel.name}'
                  : 'Open ${channel.name}',
              child: _DirectoryRow(
                menuContext: menuContext,
                focusNode: rowFocus,
                channel: channel,
                enabled: !_saving,
                showActions: _mode == _DirectoryMode.normal,
                onActivate: _mode == _DirectoryMode.selection
                    ? () => _toggleSelected(channel.id)
                    : () => _open(channel),
                onLineupMenu: DeviceProfile.of(menuContext).isTv
                    ? () {
                        final anchor = widget.menuFocusNode.context;
                        if (anchor != null) {
                          widget.onOpenMenu(anchor, rowFocus);
                        }
                      }
                    : null,
                onAction: (action, invoker) =>
                    _applyRowAction(action, channel, invoker: invoker),
                builder: (action) => _directoryColumns(
                  leading: _mode == _DirectoryMode.selection
                      ? Checkbox(
                          semanticLabel: 'Select ${channel.name}',
                          value: _selectedIds.contains(channel.id),
                          onChanged: _saving
                              ? null
                              : (_) => _toggleSelected(channel.id),
                        )
                      : null,
                  identity: ChannelIdentity(
                    maxLines: null,
                    channel: channel,
                    semanticsContainer: false,
                    libraryTag: ChannelIdentity.libraryTagFor(
                      channel,
                      widget.controller.channels,
                    ),
                    numberWidth: 52 * MediaQuery.textScalerOf(context).scale(1),
                    numberAlignment: _numberAlignment,
                    numberStyle: rowSupportStyle,
                    nameStyle: rowNameStyle,
                    supportStyle: rowSupportStyle,
                  ),
                  name: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_healthMonitor.issueFor(channel.id) == true)
                        Text(
                          'Schedule issue — open this channel to recover',
                          style: rowSupportStyle?.copyWith(
                            color: focusedTv
                                ? LineupTheme.of(context).primaryText
                                : Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                  custom:
                      _view == _DirectoryView.channelOrder &&
                      channel.builderKey == null,
                  favourite: channel.favorite,
                  scheduleIssue: _healthMonitor.issueFor(channel.id) == true,
                  source: _view == _DirectoryView.groupedBySource
                      ? _onNow(channel, rowSupportStyle)
                      : _directorySource(channel, rowSupportStyle),
                  playback: Text(
                    channelRhythmLabel(channel.playbackMode, channel.blockSize),
                    style: rowSupportStyle,
                  ),
                  action: action,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // Reorder has no text fields. The Move sheet handles keyboard clearance
  // while the covered reorder page keeps its normal layout.
  Widget _layoutReorderPage(Widget directory) => LayoutBuilder(
    builder: (context, constraints) {
      final keyboard = _moveKeyboardInset(context);
      final height = constraints.maxHeight + keyboard;
      return ClipRect(
        clipBehavior: keyboard > 0 ? Clip.hardEdge : Clip.none,
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: height,
          maxHeight: height,
          child: directory,
        ),
      );
    },
  );

  Widget _stackedDirectory(
    List<Channel> channels,
    List<Channel> matching,
    List<Channel> visible,
  ) {
    final selecting = _mode == _DirectoryMode.selection;
    final reordering = _mode == _DirectoryMode.reorder;
    final bar = switch (_mode) {
      _DirectoryMode.normal => HandheldPageBar(
        title: 'Channels',
        subtitle:
            '${channels.length} ${channels.length == 1 ? 'channel' : 'channels'}',
        tabRoot: true,
        showMark: !widget.showNavigationMenu,
        actions: [
          _channelIcon(
            'Add a custom channel',
            Icons.add,
            _saving ? null : openNew,
            focusNode: channels.isEmpty ? null : _addFocus,
          ),
          if (channels.isNotEmpty)
            _channelIcon(
              'More channel actions',
              Icons.adaptive.more,
              _saving ? null : _stackedMoreActions,
              focusNode: widget.focusNode,
            ),
        ],
      ),
      _DirectoryMode.selection => HandheldPageBar(
        title: '${_selectedIds.length} selected',
        onBack: _saving ? null : _cancelSelection,
        reserveBack: true,
        backIcon: Icons.close,
        backTooltip: 'Cancel selection',
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: _saving || matching.isEmpty
                ? null
                : () => setState(
                    () => _selectedIds.addAll(
                      matching.map((channel) => channel.id),
                    ),
                  ),
            child: const Text('Select all'),
          ),
          _channelIcon(
            'Delete selected',
            Icons.delete_outline,
            _selectedIds.isEmpty || _saving ? null : _deleteSelected,
          ),
        ],
      ),
      _DirectoryMode.reorder => HandheldPageBar(
        title: 'Reorder channels',
        onBack: _saving ? null : handleBack,
        reserveBack: true,
        backIcon: Icons.close,
        backTooltip: 'Cancel reorder',
        actions: [
          FilledButton(
            onPressed: _saving || !_reorderDirty ? null : _saveOrder,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    };

    final navigation = widget.showNavigationMenu
        ? LineupTopBar(
            menuKey: const Key('channels-app-menu'),
            menuFocusNode: widget.menuFocusNode,
            onOpenMenu: widget.onOpenMenu,
            trailing: widget.onBack == null
                ? null
                : Align(
                    alignment: Alignment.centerRight,
                    child: LineupTouchTarget(
                      onPressed: widget.onBack,
                      child: TextButton(
                        onPressed: widget.onBack,
                        child: Text(widget.backLabel),
                      ),
                    ),
                  ),
          )
        : null;
    Widget inset(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: handheldGutter),
      child: child,
    );
    Widget page(List<Widget> content, {bool pinNavigation = true}) => Column(
      children: [
        if (pinNavigation && navigation != null) navigation,
        Expanded(
          child: HandheldPageWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: content,
            ),
          ),
        ),
      ],
    );
    if (channels.isEmpty || reordering) {
      return SafeArea(
        child: page([
          bar,
          Expanded(
            child: inset(
              reordering
                  ? _reorderList(channels, stacked: true)
                  : _stackedEmptyDirectory(),
            ),
          ),
          if (_error != null) inset(LineupNotice(message: _error!)),
        ]),
      );
    }

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.min(
            handheldMaxContent + 2 * handheldGutter,
            constraints.maxWidth,
          );
          var notice = _error == null ? null : LineupNotice(message: _error!);
          HandheldListRoom resolve() => HandheldListRoom.resolve(
            context,
            availableHeight: constraints.maxHeight,
            searchHeight: HandheldListRoom.searchFieldHeight(context),
            pageBarHeight:
                (navigation?.height ?? 0) + bar.naturalHeight(context, width),
            chipsHeight: 10 + HandheldFilterChip.heightOf(context) + 8,
            overviewHeight:
                notice?.naturalHeight(context, width - 2 * handheldGutter) ?? 0,
          );
          var room = resolve();
          final keyboard = View.of(context).viewInsets.bottom > 0;
          if (keyboard && notice != null && !room.pinOverview) {
            // The results need this room while typing. The notice returns
            // when the keyboard closes.
            notice = null;
            room = resolve();
          }
          final filters = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              inset(_stackedFilters(channels)),
              inset(const Divider(height: 8)),
            ],
          );
          final short = !room.pinOverview;
          final typing = short && keyboard;
          final search = SizedBox(
            key: _searchSlot,
            height: room.searchHeight,
            child: inset(
              _stackedSearch(compact: room.searchOnly, pinned: short),
            ),
          );
          final directory = CustomScrollView(
            key: const PageStorageKey('channels-directory'),
            controller: _directoryScroll,
            slivers: [
              if (short) ...[
                if (!typing) ...[
                  if (navigation != null) SliverToBoxAdapter(child: navigation),
                  SliverToBoxAdapter(child: bar),
                ],
                PinnedHeaderSliver(
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: search,
                  ),
                ),
                if (!typing) SliverToBoxAdapter(child: filters),
              ],
              if (short && notice != null)
                SliverToBoxAdapter(
                  child: KeyedSubtree(
                    key: _scrollingError,
                    child: inset(notice),
                  ),
                ),
              HandheldRowsOrigin(
                key: _rowsOrigin,
                pinnedExtent: short ? room.searchHeight : 0,
              ),
              if (visible.isEmpty)
                SliverToBoxAdapter(
                  child: inset(
                    LineupEmptyState(
                      icon: Icons.search_off,
                      title: _showSelected
                          ? 'No channels selected'
                          : 'No matching channels',
                      message: _showSelected
                          ? 'Return to results and select channels to inspect.'
                          : 'Adjust the search or channel type.',
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) =>
                      inset(_stackedChannelRow(visible[index], selecting)),
                ),
            ],
          );
          return page([
            if (!short) ...[bar, search, filters],
            Expanded(key: const ValueKey('directory-rows'), child: directory),
            if (!short && notice != null) inset(notice),
          ], pinNavigation: !short);
        },
      ),
    );
  }

  Widget _stackedEmptyDirectory() => LineupEmptyState(
    icon: Icons.view_list,
    title: 'Build your first channel',
    message: 'Generate a lineup from Plex or create one custom channel.',
    action: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          focusNode: widget.focusNode,
          onPressed: _saving ? null : widget.controller.enterChannelSetup,
          icon: const Icon(Icons.auto_awesome_outlined),
          label: const Text('Generate lineup'),
          style: FilledButton.styleFrom(
            minimumSize: Size.square(_channelTouchExtent(context)),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          focusNode: _addFocus,
          onPressed: _saving ? null : openNew,
          icon: const Icon(Icons.add),
          label: const Text('Create a custom channel'),
          style: OutlinedButton.styleFrom(
            minimumSize: Size.square(_channelTouchExtent(context)),
          ),
        ),
      ],
    ),
  );

  Widget _channelIcon(
    String tooltip,
    IconData icon,
    VoidCallback? onPressed, {
    FocusNode? focusNode,
  }) {
    final extent = _channelTouchExtent(context);
    return IconButton(
      focusNode: focusNode,
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: BoxConstraints.tightFor(width: extent, height: extent),
      icon: Icon(icon),
    );
  }

  Widget _stackedSearch({required bool compact, required bool pinned}) =>
      TextField(
        textAlignVertical: TextAlignVertical.center,
        key: const Key('channels-search'),
        controller: _search,
        focusNode: _searchFocus,
        enabled: !_saving,
        // Padding above a pinned field asks the list to scroll back to the top.
        scrollPadding: pinned ? EdgeInsets.zero : const EdgeInsets.all(96),
        decoration: InputDecoration(
          hintText: 'Search by name or number',
          contentPadding: compact
              ? const EdgeInsets.symmetric(horizontal: 18)
              : null,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _search.text.isEmpty
              ? null
              : _channelIcon(
                  'Clear search',
                  Icons.close,
                  _saving ? null : () => setState(_search.clear),
                ),
        ),
        onChanged: (_) => setState(() {}),
      );

  Widget _stackedFilters(List<Channel> channels) {
    final custom = channels
        .where((channel) => channel.builderKey == null)
        .length;
    final favourites = channels.where((channel) => channel.favorite).length;
    return HandheldChipRow(
      key: const PageStorageKey('channel-filters'),
      children: [
        for (final (filter, label, count) in [
          (_StackedFilter.all, 'All', channels.length),
          if (favourites > 0)
            (_StackedFilter.favourites, 'Favorites', favourites),
          (_StackedFilter.custom, 'Custom', custom),
          (_StackedFilter.generated, 'Generated', channels.length - custom),
        ])
          HandheldFilterChip(
            key: ValueKey(filter),
            label: label,
            count: count,
            selected: _stackedFilter == filter && !_showSelected,
            onSelected: _saving
                ? null
                : () {
                    if (_stackedFilter != filter || _showSelected) {
                      _showFirstRow();
                    }
                    setState(() {
                      _actionsGeneration++;
                      _stackedFilter = filter;
                      _filter = filter.wideKey ?? ChannelFilter.all;
                      _showSelected = false;
                    });
                  },
          ),
        if (_mode == _DirectoryMode.selection)
          HandheldFilterChip(
            key: const ValueKey('selected-channels'),
            label: 'Selected ${_selectedIds.length}',
            selected: _showSelected,
            onSelected: _saving || _selectedIds.isEmpty
                ? null
                : () {
                    _showFirstRow();
                    setState(() => _showSelected = !_showSelected);
                  },
          ),
      ],
    );
  }

  void _beginSelection([String? id]) => setState(() {
    _actionsGeneration++;
    _mode = _DirectoryMode.selection;
    _selectedIds.clear();
    if (id != null) _selectedIds.add(id);
  });

  /// The toolbar's Select goes away with its focus. On TV the first row in
  /// view gets it, so that the list stays where it is.
  void _selectFromToolbar() {
    _beginSelection();
    if (!DeviceProfile.of(context).isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _mode != _DirectoryMode.selection) return;
      final entries = _directoryEntries(_matchingChannels(_sortedChannels()));
      final target = [
        for (final row in entries.whereType<Channel>()) _openFocus[row.id],
        for (final group in entries.whereType<_DirectoryGroupHeader>())
          _groupFocus[group.key],
      ].where(_usableFocus).where((node) => _rowInView(node!)).firstOrNull;
      (target ?? _selectionCancelFocus).requestFocus();
    });
  }

  /// Whether the row of [node] can have the focus without scrolling the list.
  bool _rowInView(FocusNode node) {
    RenderObject? row;
    node.context!.visitAncestorElements((element) {
      if (element.widget is LineupRowSurface) row = element.findRenderObject();
      return row == null;
    });
    final viewport = RenderAbstractViewport.maybeOf(row);
    final box = row;
    if (box is! RenderBox || viewport == null) return false;
    final position = _directoryScroll.position;
    final rect = (Offset.zero & box.size).inflate(
      LineupTheme.of(context).largeFocusIndicators
          ? LineupFocusFrame.contentClearance
          : 0,
    );
    double offset(double alignment) => viewport
        .getOffsetToReveal(box, alignment, rect: rect)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    return offset(1) <= position.pixels + .01 &&
        offset(0) >= position.pixels - .01;
  }

  Widget _stackedChannelRow(Channel channel, bool selecting) {
    _noteVisibleHealth(channel.id);
    final controller = widget.controller;
    final facts = handheldChannelFacts(
      channel,
      libraries: controller.libraries,
      playlists: controller.availablePlaylists,
      resolveLabel: (library, filter, value) =>
          _personLabels.label(controller, library, filter, value),
    );
    final extent = _channelTouchExtent(context);
    final actionsFocus = selecting
        ? null
        : _stackedActionsFocus.putIfAbsent(
            channel.id,
            () => FocusNode(debugLabel: 'Actions for ${channel.name}'),
          );
    return KeyedSubtree(
      key: ValueKey('channel-row-${channel.id}'),
      child: HandheldStackedRow(
        number: channel.number,
        name: channel.name,
        facts: facts.line,
        fitFacts: facts.fit,
        favorite: channel.favorite,
        warning: _healthMonitor.issueFor(channel.id) == true
            ? 'Schedule issue — open this channel to recover'
            : null,
        onTap: _saving
            ? null
            : selecting
            ? () => _toggleSelected(channel.id)
            : () => _open(channel),
        onLongPress: _saving || selecting
            ? null
            : () => _beginSelection(channel.id),
        checked: selecting ? _selectedIds.contains(channel.id) : null,
        leading: selecting
            ? ExcludeSemantics(
                child: SizedBox.square(
                  dimension: extent,
                  child: Checkbox(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    value: _selectedIds.contains(channel.id),
                    onChanged: _saving
                        ? null
                        : (_) => _toggleSelected(channel.id),
                  ),
                ),
              )
            : null,
        trailing: selecting
            ? null
            : _channelIcon(
                'Actions for ${channel.name}',
                Icons.adaptive.more,
                _saving
                    ? null
                    : () => _stackedRowActions(channel, actionsFocus!),
                focusNode: actionsFocus,
              ),
      ),
    );
  }

  Widget _stackedReorderRow(
    Channel channel,
    int index,
    int nextNumber,
    Map<String, Channel> byId,
  ) => HandheldStackedRow(
    key: ValueKey('reorder-${channel.id}'),
    number: channel.number,
    next: nextNumber,
    name: channel.name,
    facts: '',
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _channelIcon(
          'Move ${channel.name}',
          Icons.adaptive.more,
          _saving ? null : () => _stackedMoveActions(index, byId),
        ),
        ReorderableDragStartListener(
          key: ValueKey('reorder-drag-${channel.id}'),
          enabled: !_saving,
          index: index,
          child: Semantics(
            label: 'Drag to reorder ${channel.name}',
            child: SizedBox.square(
              dimension: _channelTouchExtent(context),
              child: Icon(
                Icons.drag_handle,
                color: LineupTheme.of(context).secondaryText,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _stackedMoreActions() async {
    _actionsGeneration++;
    final action = await showHandheldChoiceSheet(
      context,
      title: 'Channels',
      showSelection: false,
      choices: const [
        HandheldChoice(
          value: _DirectoryAction.generate,
          label: 'Generate lineup',
          detail: 'Build or update channels from your Plex libraries',
        ),
        HandheldChoice(
          value: _DirectoryAction.select,
          label: 'Select channels',
          detail: 'Choose channels to delete',
        ),
        HandheldChoice(
          value: _DirectoryAction.reorder,
          label: 'Reorder channels',
          detail: 'Change channel order and numbers',
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case _DirectoryAction.generate:
        await widget.controller.enterChannelSetup();
      case _DirectoryAction.select:
        _beginSelection();
      case _DirectoryAction.reorder:
        _beginReorder();
      case null:
    }
  }

  Future<void> _stackedRowActions(Channel channel, FocusNode invoker) async {
    _actionsGeneration++;
    invoker.requestFocus();
    final action = await showHandheldChoiceSheet(
      context,
      title: '${channel.number} · ${channel.name}',
      showSelection: false,
      choices: [
        const HandheldChoice(value: _RowAction.watch, label: 'Watch'),
        HandheldChoice(
          value: _RowAction.favourite,
          label: channel.favorite ? 'Remove from favorites' : 'Favorite',
        ),
        if (channel.builderKey != null)
          const HandheldChoice(
            value: _RowAction.duplicate,
            label: 'Duplicate as custom',
            detail: 'Copy this channel so you can edit it',
          ),
        const HandheldChoice(
          value: _RowAction.delete,
          label: 'Delete…',
          destructive: true,
        ),
      ],
    );
    if (!mounted || action == null || _saving) return;
    await _applyRowAction(action, channel, invoker: invoker);
  }

  Future<void> _stackedMoveActions(int index, Map<String, Channel> byId) async {
    final action = await showHandheldChoiceSheet(
      context,
      title: 'Move channel',
      showSelection: false,
      choices: [
        if (index > 0)
          const HandheldChoice(value: _MoveAction.up, label: 'Move up'),
        if (index < _reorderIds.length - 1)
          const HandheldChoice(value: _MoveAction.down, label: 'Move down'),
        const HandheldChoice(
          value: _MoveAction.to,
          label: 'Move to…',
          detail: 'Choose a position by channel',
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case _MoveAction.up:
        _moveReorder(index, index - 1);
      case _MoveAction.down:
        _moveReorder(index, index + 1);
      case _MoveAction.to:
        await _moveTo(index, byId, stacked: true);
      case null:
    }
  }

  RenderSliverMultiBoxAdaptor? get _directoryRows => listRows(_directoryScroll);

  List<Channel> _sortedChannels() =>
      [...widget.controller.channels]
        ..sort((left, right) => left.number.compareTo(right.number));

  List<Channel> _matchingChannels(List<Channel> channels) {
    final lineup = widget.controller.channels;
    if (!identical(_filterLineup, lineup)) {
      _filterLineup = lineup;
      _channelFilter = ChannelFilter(channels);
    }
    if (!_channelFilter.entries.any((entry) => entry.key == _filter)) {
      _filter = ChannelFilter.all;
      _stackedFilter = _StackedFilter.all;
    }
    final query = _searchQuery;
    final key = handheldStacked(context) ? _stackedFilter.wideKey : _filter;
    final matching = key == null
        ? channels.where((channel) => channel.builderKey != null)
        : _channelFilter.channelsFor(key);
    return matching
        .where(
          (channel) =>
              query.isEmpty ||
              channel.name.toLowerCase().contains(query) ||
              channel.number.toString().contains(query),
        )
        .toList(growable: false);
  }

  Future<void> _applyRowAction(
    _RowAction action,
    Channel channel, {
    required FocusNode invoker,
  }) async {
    switch (action) {
      case _RowAction.watch:
        unawaited(widget.player.tune(channel.id));
        widget.onOpenPlayer();
      case _RowAction.favourite:
        final stacked = handheldStacked(context);
        final leavingFavorites =
            stacked &&
            channel.favorite &&
            _stackedFilter == _StackedFilter.favourites;
        final row = stacked ? invoker : _openFocus[channel.id];
        final rowScope = row?.enclosingScope;
        final visible = _visibleChannels();
        final index = visible.indexWhere((row) => row.id == channel.id);
        final generation = _actionsGeneration;
        try {
          await widget.controller.setFavorite(channel.id, !channel.favorite);
          if (!mounted) return;
          setState(() => _error = null);
          if (leavingFavorites && index >= 0) {
            _focusAfterFavoriteRemoval(invoker, rowScope, generation, [
              for (final row in visible.skip(index + 1)) row.id,
              for (var i = index - 1; i >= 0; i--) visible[i].id,
            ]);
          } else if (!stacked && channel.favorite) {
            _restoreNavigationFocus(
              preferredId: channel.id,
              preferredIndex: index,
              visibleIndex: true,
              canRestore: () {
                // setFavorite publishes at the end of its queued operation, so
                // the departing row may have left primary focus null by now.
                final primary = FocusManager.instance.primaryFocus;
                return primary == null ||
                    identical(primary, rowScope) ||
                    identical(primary, FocusManager.instance.rootScope) ||
                    (row?.hasFocus ?? false);
              },
            );
          }
        } catch (_) {
          _showDirectoryError('The favorite could not be saved.', generation);
        }
      case _RowAction.edit:
        _open(channel);
      case _RowAction.duplicate:
        _openDuplicate(channel);
      case _RowAction.delete:
        await _delete(channel, invoker: invoker);
    }
  }

  void _showDirectoryError(String message, int generation) {
    if (!mounted) return;
    setState(() => _error = message);
    if (!handheldStacked(context)) return;
    // Only inline notices need to scroll. A newer interaction owns the
    // directory even if this save finished in the meantime.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _actionsGeneration) return;
      final error = _scrollingError.currentContext;
      if (error != null) unawaited(Scrollable.ensureVisible(error));
    });
  }

  void _focusAfterFavoriteRemoval(
    FocusNode invoker,
    FocusScopeNode? scope,
    int generation,
    List<String> neighbors,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _actionsGeneration ||
          _studioOpen ||
          !handheldStacked(context) ||
          _mode != _DirectoryMode.normal) {
        return;
      }
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null &&
          primary != scope &&
          primary != FocusManager.instance.rootScope &&
          primary != invoker) {
        return;
      }
      // All may already be selected. The former favorites list has no
      // successor in that case, even if the removed row is still mounted.
      if (_stackedFilter == _StackedFilter.favourites) {
        final remaining = _visibleChannels().map((row) => row.id).toSet();
        for (final id in neighbors.where(remaining.contains)) {
          final actions = _stackedActionsFocus[id];
          if (_usableFocus(actions)) {
            actions!.requestFocus();
            return;
          }
        }
      }
      if (_usableFocus(_searchFocus)) _searchFocus.requestFocus();
    });
  }

  Widget _directorySource(Channel channel, TextStyle? style) {
    final text = Text(
      channelSourceColumnLabel(channel, widget.controller.libraries),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final people = _directorySourcePeople(channel.source).toSet();
    return people.isEmpty
        ? text
        : Tooltip(message: people.join(', '), child: text);
  }

  Iterable<String> _directorySourcePeople(ContentSource source) sync* {
    if (source case MixedSource(:final sources)) {
      for (final child in sources) {
        yield* _directorySourcePeople(child);
      }
    } else if (source case LibrarySource(:final libraryId, :final filters)) {
      for (final filter in [LibraryFilter.actor, LibraryFilter.director]) {
        for (final value in filters[filter] ?? const <String>[]) {
          yield _personLabels.label(
            widget.controller,
            libraryId,
            filter,
            value,
          );
        }
      }
    }
  }

  bool get _usesFlatDirectory =>
      handheldStacked(context) ||
      _showSelected ||
      _view == _DirectoryView.channelOrder;

  List<Channel> _visibleChannels() {
    final channels = _sortedChannels();
    final matching = _matchingChannels(channels);
    final visible = _showSelected
        ? channels
              .where((channel) => _selectedIds.contains(channel.id))
              .toList(growable: false)
        : matching;
    return _directoryEntries(visible).whereType<Channel>().toList();
  }

  List<Object> _directoryEntries(List<Channel> visible) =>
      _usesFlatDirectory ? visible : _groupedEntries(visible);

  bool _usableFocus(FocusNode? node) {
    final nodeContext = node?.context;
    return node != null &&
        node.canRequestFocus &&
        node.parent != null &&
        nodeContext != null &&
        nodeContext.mounted &&
        ModalRoute.of(nodeContext)?.isCurrent != false;
  }

  FocusNode? _focusForVisibleRow(
    List<Channel> visible, {
    String? preferredId,
    int? preferredIndex,
    bool visibleIndex = false,
  }) {
    final visibleIds = visible.map((channel) => channel.id).toSet();
    final preferred = preferredId == null ? null : _openFocus[preferredId];
    if (visibleIds.contains(preferredId) && _usableFocus(preferred)) {
      return preferred;
    }
    final attached = [
      for (var index = 0; index < visible.length; index++)
        if (_usableFocus(_openFocus[visible[index].id])) index,
    ];
    if (attached.isEmpty) return null;
    if (visibleIndex && preferredIndex != null) {
      final nearest = attached.reduce(
        (best, candidate) =>
            (candidate - preferredIndex).abs() < (best - preferredIndex).abs()
            ? candidate
            : best,
      );
      return _openFocus[visible[nearest].id];
    }
    final all = _sortedChannels();
    final anchorId =
        preferredId ??
        _openFocus.entries
            .where(
              (entry) => entry.value.hasFocus && visibleIds.contains(entry.key),
            )
            .map((entry) => entry.key)
            .firstOrNull;
    final anchor =
        preferredIndex ??
        (anchorId == null
            ? 0
            : all.indexWhere((channel) => channel.id == anchorId));
    attached.sort((left, right) {
      final leftDistance =
          (all.indexWhere((channel) => channel.id == visible[left].id) - anchor)
              .abs();
      final rightDistance =
          (all.indexWhere((channel) => channel.id == visible[right].id) -
                  anchor)
              .abs();
      return leftDistance.compareTo(rightDistance);
    });
    return _openFocus[visible[attached.first].id];
  }

  void _restoreNavigationFocus({
    String? preferredId,
    FocusNode? preferredNode,
    int? preferredIndex,
    bool visibleIndex = false,
    bool Function()? canRestore,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _studioOpen || canRestore?.call() == false) return;
      final pruneAnchorIndex =
          preferredId != null && _focusPruneAnchorId == preferredId
          ? _focusPruneAnchorIndex
          : null;
      final visible = _visibleChannels();
      final visibleIds = visible.map((channel) => channel.id).toSet();
      final hasFocusedVisibleRow = _openFocus.entries.any(
        (entry) => entry.value.hasFocus && visibleIds.contains(entry.key),
      );
      final addOrigin =
          _returnToAdd && preferredId == null && preferredNode == null;
      final target = _usableFocus(preferredNode)
          ? preferredNode
          : addOrigin && _usableFocus(_addFocus)
          ? _addFocus
          : preferredId == null &&
                preferredNode == null &&
                !hasFocusedVisibleRow &&
                _usableFocus(widget.focusNode)
          ? widget.focusNode
          : _focusForVisibleRow(
                  visible,
                  preferredId: preferredId,
                  preferredIndex: preferredIndex ?? pruneAnchorIndex,
                  visibleIndex: visibleIndex,
                ) ??
                (_mode == _DirectoryMode.selection &&
                        !_showSelected &&
                        _usableFocus(_searchFocus)
                    ? _searchFocus
                    : null) ??
                (_usableFocus(widget.focusNode) ? widget.focusNode : null);
      target?.requestFocus();
      if (target != null) FocusManager.instance.applyFocusChangesIfNeeded();
      if (addOrigin && identical(target, _addFocus)) _returnToAdd = false;
    });
  }

  Widget _directoryColumns({
    Widget? number,
    required Widget name,
    ChannelIdentity? identity,
    required Widget source,
    required Widget playback,
    bool custom = false,
    bool favourite = false,
    bool scheduleIssue = false,
    required Widget action,
    Widget? leading,
    bool heading = false,
  }) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final numberWidth = 52 * textScale;
    final tv = DeviceProfile.of(context).isTv;
    final rowHeight = tv ? 72.0 : _directorySize(80, 68);
    return ConstrainedBox(
      constraints: heading
          ? const BoxConstraints()
          : BoxConstraints(
              minHeight: rowHeight,
              maxHeight: scheduleIssue ? double.infinity : rowHeight,
            ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: heading || tv ? 8 : 10,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final lead = leading == null ? 0 : (36 + 16);
            final border = DeviceProfile.of(context).isHandheld
                ? 0.0
                : LineupRowSurface.selectionBorderWidth;
            final actionWidth = DeviceProfile.of(context).isHandheld
                ? _channelTouchExtent(context)
                : 44.0;
            final flexSpace =
                constraints.maxWidth -
                lead -
                numberWidth -
                16 -
                16 * 4 -
                actionWidth;
            final identityWidth =
                numberWidth +
                16 +
                4 * (flexSpace.clamp(0.0, double.infinity) / 9);
            return Row(
              children: [
                if (leading != null) ...[
                  SizedBox(width: 36, child: leading),
                  SizedBox(width: 16),
                ],
                if (identity == null) ...[
                  // Rows start inside their surface's leading border.
                  SizedBox(width: numberWidth + border, child: number),
                  SizedBox(width: 16 - border),
                  SizedBox(
                    width: identityWidth - numberWidth - 16,
                    child: name,
                  ),
                ] else
                  SizedBox(
                    width: identityWidth,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (scheduleIssue)
                          _DirectoryChannelIdentity(
                            identity: identity,
                            custom: custom,
                            favourite: favourite,
                          )
                        else
                          Flexible(
                            child: _DirectoryChannelIdentity(
                              identity: identity,
                              custom: custom,
                              favourite: favourite,
                            ),
                          ),
                        Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: identity.nameIndent(context),
                          ),
                          child: name,
                        ),
                      ],
                    ),
                  ),
                SizedBox(width: 16),
                Expanded(flex: 3, child: source),
                SizedBox(width: 16),
                Expanded(flex: 2, child: playback),
                SizedBox(width: 16),
                SizedBox(width: actionWidth, child: action),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _reorderColumns({
    required Widget drag,
    required Widget number,
    required Widget name,
    required Widget source,
    required Widget playback,
    required Widget action,
    bool heading = false,
  }) {
    final textScaler = MediaQuery.textScalerOf(context);
    final textScale = textScaler.scale(1);
    final numberWidth = 76 * textScale;
    final moveToTextWidth = TextPainter.computeWidth(
      text: TextSpan(
        text: 'Move to…',
        style: LineupTypography.button.copyWith(fontSize: 16),
      ),
      textDirection: Directionality.of(context),
      textScaler: textScaler,
    );
    final actionWidth = (88 + moveToTextWidth + 40 + 16)
        .clamp(216, 336)
        .toDouble();
    return DecoratedBox(
      decoration: heading
          ? const BoxDecoration()
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(color: LineupTheme.of(context).subtleBorder),
              ),
            ),
      child: ConstrainedBox(
        constraints: heading
            ? const BoxConstraints()
            : BoxConstraints(minHeight: _directorySize(80, 68)),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: (heading ? 8 : 10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(width: 36, child: drag),
              SizedBox(width: 16),
              SizedBox(width: numberWidth, child: number),
              SizedBox(width: 16),
              Expanded(flex: 4, child: name),
              SizedBox(width: 16),
              Expanded(flex: 2, child: source),
              SizedBox(width: 16),
              Expanded(flex: 2, child: playback),
              SizedBox(width: 16),
              SizedBox(
                width: actionWidth,
                child: LineupCompactControls(child: action),
              ),
            ],
          ),
        ),
      ),
    );
  }

  TextAlign get _numberAlignment =>
      DeviceProfile.of(context).isHandheld ? TextAlign.start : TextAlign.end;

  double _directorySize(double expanded, double compact) =>
      LineupLayout.isCompactWidth(MediaQuery.sizeOf(context).width)
      ? compact
      : expanded;

  TextStyle _channelBodyStyle(BuildContext context) {
    return Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 18) ??
        TextStyle(fontSize: 18);
  }

  Widget _directoryToolbar(ChannelFilter filter) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final entries = filter.entries;
    final tv = DeviceProfile.of(context).isTv;
    final roles = LineupTheme.of(context);
    final menuTheme = tv ? Theme.of(context) : null;
    final handheld = DeviceProfile.of(context).isHandheld;
    final touch = LineupTouchTarget.headerExtentOf(context);
    final filterBox = SizedBox(
      width: 180 * textScale.clamp(1, 1.5),
      child: LineupDropdownBox(
        compact: true,
        enabled: !_saving,
        child: Builder(
          builder: (context) => DropdownButton<ChannelFilterKey>(
            key: const Key('channels-filter'),
            focusNode: handheld ? _filterFocus : null,
            value: _filter,
            itemHeight: handheld ? null : kMinInteractiveDimension,
            isExpanded: true,
            style: tv
                ? _channelBodyStyle(context)
                      .copyWith(color: LineupTheme.of(context).primaryText)
                : null,
            iconEnabledColor: tv ? LineupTheme.of(context).secondaryText : null,
            selectedItemBuilder: (_) => [
              for (final entry in entries)
                SizedBox(
                  height: handheld ? kMinInteractiveDimension : null,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      entry.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
            underline: const SizedBox.shrink(),
            dropdownColor: roles.elevatedSurface,
            borderRadius: BorderRadius.circular(roles.panelRadius),
            items: lineupMenuItems(
              [
                for (final entry in entries)
                  DropdownMenuItem(
                    value: entry.key,
                    child: Text(
                      entry.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              _filter,
              menuTheme: menuTheme,
              minimumHeight: touch,
            ),
            onChanged: _saving
                ? null
                : (value) {
                    if (value == null) return;
                    setState(() {
                      _filter = value;
                      _stackedFilter = _StackedFilter.values.firstWhere(
                        (filter) => filter.wideKey == value,
                        orElse: () => _StackedFilter.all,
                      );
                      _showSelected = false;
                    });
                  },
          ),
        ),
      ),
    );
    final filters = LineupTouchTarget.dropdown(
      focusNode: _filterFocus,
      enabled: !_saving,
      child: filterBox,
    );
    final viewStyle = tv
        ? _channelBodyStyle(context).copyWith(color: roles.primaryText)
        : Theme.of(context).textTheme.titleMedium!;
    const viewLabels = ['Channel order', 'Grouped by source'];
    final viewLabelWidth = viewLabels
        .map(
          (label) => TextPainter.computeWidth(
            text: TextSpan(text: label, style: viewStyle),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
          ),
        )
        .reduce((a, b) => a > b ? a : b);
    // Include the trigger's box/icon and the popup row's normal insets. The
    // decorated menu row is not also the closed selector's value widget.
    final viewWidth =
        viewLabelWidth +
        LineupDropdownBox.contentPadding(compact: true).horizontal +
        LineupDropdownBox.borderWidth * 2 +
        24 +
        LineupDropdownMenuRow.contentPadding.horizontal +
        32;
    final lineHeight = TextMeasure.size(
      text: 'M',
      style: viewStyle,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    ).height;
    final viewItemHeight =
        (lineHeight + LineupDropdownMenuRow.contentPadding.vertical).clamp(
          kMinInteractiveDimension,
          double.infinity,
        );
    final viewBox = SizedBox(
      width: viewWidth,
      child: LineupDropdownBox(
        compact: true,
        enabled: !_saving,
        child: Builder(
          builder: (context) => DropdownButton<_DirectoryView>(
            key: const Key('channels-view'),
            focusNode: handheld ? _viewFocus : null,
            value: _view,
            isExpanded: true,
            underline: const SizedBox.shrink(),
            dropdownColor: roles.elevatedSurface,
            style: tv
                ? _channelBodyStyle(context)
                      .copyWith(color: LineupTheme.of(context).primaryText)
                : viewStyle,
            iconEnabledColor: tv ? LineupTheme.of(context).secondaryText : null,
            // Handheld menu rows grow independently of the closed trigger.
            itemHeight: handheld ? null : viewItemHeight,
            selectedItemBuilder: (_) => [
              for (final label in viewLabels)
                SizedBox(
                  height: handheld ? viewItemHeight : null,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
            borderRadius: BorderRadius.circular(roles.panelRadius),
            items: lineupMenuItems(
              const [
                DropdownMenuItem(
                  value: _DirectoryView.channelOrder,
                  child: Text(
                    'Channel order',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: _DirectoryView.groupedBySource,
                  child: Text(
                    'Grouped by source',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              _view,
              menuTheme: menuTheme,
              minimumHeight: touch,
            ),
            onChanged: _saving
                ? null
                : (value) {
                    if (value != null) _setView(value);
                  },
          ),
        ),
      ),
    );
    final view = LineupTouchTarget.dropdown(
      focusNode: _viewFocus,
      enabled: !_saving,
      child: viewBox,
    );
    final actions = [
      LineupTouchTarget.button(
        OutlinedButton(
          focusNode: _selectionFocus,
          onPressed: _saving ? null : _selectFromToolbar,
          child: const Text('Select'),
        ),
      ),
      LineupTouchTarget.button(
        OutlinedButton(
          focusNode: _reorderFocus,
          onPressed: _saving ? null : _beginReorder,
          child: const Text('Reorder channels'),
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final search = LineupTouchTarget.search(
          focusNode: _searchFocus,
          enabled: !_saving,
          child: Semantics(
            container: true,
            label: 'Search channels',
            child: LineupTextFieldActivation(
              focusNode: _searchFocus,
              enabled: !_saving,
              builder: (fieldContext, fieldFocus, finishEditing) => TextField(
                onEditingComplete: finishEditing,
                key: const Key('channels-search'),
                enabled: !_saving,
                controller: _search,
                focusNode: fieldFocus,
                style: _channelBodyStyle(fieldContext),
                decoration: InputDecoration(
                  hintText: 'Search by name or number',
                ),
              ),
            ),
          ),
        );
        final wide = constraints.maxWidth >= 1200 && textScale < 1.4;
        if (wide) {
          return Row(
            children: [
              Expanded(child: search),
              SizedBox(width: 8),
              filters,
              SizedBox(width: 8),
              view,
              SizedBox(width: 8),
              if (_mode == _DirectoryMode.normal) ...[
                const SizedBox(height: 28, child: VerticalDivider(width: 16)),
                actions.first,
                const SizedBox(width: 8),
                actions.last,
              ],
            ],
          );
        }
        final desiredWidth =
            constraints.maxWidth - 530 * textScale - viewWidth - 8;
        final minimumSearchWidth = 280;
        final searchWidth = constraints.maxWidth < minimumSearchWidth
            ? constraints.maxWidth
            : desiredWidth
                  .clamp(minimumSearchWidth, constraints.maxWidth)
                  .toDouble();
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: searchWidth, child: search),
            filters,
            view,
            if (_mode == _DirectoryMode.normal) ...[
              const SizedBox(height: 28, child: VerticalDivider(width: 16)),
              ...actions,
            ],
          ],
        );
      },
    );
  }

  Widget _directoryControls(List<Channel> matching, ChannelFilter filter) {
    if (_mode == _DirectoryMode.reorder) {
      final changed = changedChannelNumbers(_reorderBase, _reorderIds);
      return LineupCompactControls(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (changed > 0)
                    Text(
                      '$changed channel ${changed == 1 ? 'number' : 'numbers'} will change',
                      style: _channelBodyStyle(context),
                    ),
                  TextButton(
                    focusNode: _reorderCancelFocus,
                    onPressed: _saving ? null : _cancelReorder,
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _reorderDirty && !_saving ? _saveOrder : null,
                    child: Text(_saving ? 'Saving…' : 'Save order'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return LineupCompactControls(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_showSelected)
            Text('Selected channels', style: _channelBodyStyle(context))
          else
            _directoryToolbar(filter),
          if (_mode == _DirectoryMode.selection) ...[
            SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final leading = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: _saving || _selectedIds.isEmpty
                          ? null
                          : () => setState(() => _showSelected = true),
                      child: FactsText(
                        _showSelected
                            ? '${_selectedIds.length} selected'
                            : _selectionSummary(matching),
                      ),
                    ),
                    if (_showSelected)
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () {
                                final selectedFocusId =
                                    _selectedIds.firstOrNull;
                                setState(() => _showSelected = false);
                                _restoreNavigationFocus(
                                  preferredId: selectedFocusId,
                                );
                              },
                        child: const Text('Back to results'),
                      ),
                    if (!_showSelected)
                      TextButton(
                        onPressed: _saving || matching.isEmpty
                            ? null
                            : () => setState(
                                () => _selectedIds.addAll(
                                  matching.map((channel) => channel.id),
                                ),
                              ),
                        child: const Text('Select all matching'),
                      ),
                    TextButton(
                      onPressed: _saving || _selectedIds.isEmpty
                          ? null
                          : () => setState(_selectedIds.clear),
                      child: const Text('Clear selection'),
                    ),
                  ],
                );
                final trailing = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      focusNode: _selectionCancelFocus,
                      onPressed: _saving ? null : _cancelSelection,
                      child: const Text('Cancel'),
                    ),
                    OutlinedButton(
                      onPressed: _selectedIds.isEmpty || _saving
                          ? null
                          : _deleteSelected,
                      child: Text(_saving ? 'Deleting…' : 'Delete selected'),
                    ),
                  ],
                );
                if (constraints.maxWidth < 760) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      leading,
                      SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: trailing),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: leading),
                    SizedBox(width: 12),
                    trailing,
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  String _selectionSummary(List<Channel> matching) {
    final matchingIds = matching.map((channel) => channel.id).toSet();
    final outside = _selectedIds.difference(matchingIds).length;
    return '${_selectedIds.length} selected${outside == 0 ? '' : ' · $outside outside this view'}';
  }

  void _toggleSelected(String id) => setState(() {
    _selectedIds.contains(id) ? _selectedIds.remove(id) : _selectedIds.add(id);
  });

  void _cancelSelection() {
    setState(() {
      _mode = _DirectoryMode.normal;
      _selectedIds.clear();
      _showSelected = false;
    });
    _restoreNavigationFocus(preferredNode: _selectionFocus);
  }

  Future<bool> _confirmChannelDeletion(
    List<Channel> channels,
    String confirmLabel,
  ) async {
    final expandActions = DeviceProfile.of(context).isHandheld;
    return await showDialog<bool>(
          context: context,
          builder: (context) => _ChannelDeletionDialog(
            channels: channels,
            lineup: widget.controller.channels,
            libraries: widget.controller.libraries,
            confirmLabel: confirmLabel,
            expandActions: expandActions,
          ),
        ) ??
        false;
  }

  Future<void> _deleteSelected() async {
    if (_saving || _selectedIds.isEmpty) return;
    final orderedBeforeDelete = _sortedChannels();
    var selected = widget.controller.channels
        .where((channel) => _selectedIds.contains(channel.id))
        .toList(growable: false);
    final deletionAnchorIndex = orderedBeforeDelete.indexWhere(
      (channel) => _selectedIds.contains(channel.id),
    );
    final confirmed = await _confirmChannelDeletion(
      selected,
      'Delete ${selected.length} ${selected.length == 1 ? 'channel' : 'channels'}',
    );
    if (!confirmed || !mounted) return;
    final generation = ++_actionsGeneration;
    setState(() => _saving = true);
    try {
      await widget.controller.deleteChannels(expectedChannels: selected);
      if (!mounted) return;
      _cancelSelection();
      setState(() => _error = null);
      _focusAfterDeletion(
        selected.firstOrNull?.id,
        preferredIndex: deletionAnchorIndex,
      );
    } on ChannelStateConflictException {
      if (!mounted) return;
      selected = widget.controller.channels
          .where((channel) => _selectedIds.contains(channel.id))
          .toList(growable: false);
      _showDirectoryError(
        selected.isEmpty
            ? 'The selected channels already changed or were removed.'
            : 'The selected channels changed. Review them and confirm deletion again.',
        generation,
      );
    } catch (_) {
      _showDirectoryError(
        'The channels could not be deleted. No lineup changes were saved.',
        generation,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool get _reorderDirty =>
      _mode == _DirectoryMode.reorder &&
      !_sameOrder(_reorderBase.map((channel) => channel.id), _reorderIds);

  void _beginReorder() {
    _actionsGeneration++;
    _setView(_DirectoryView.channelOrder);
    setState(() {
      _mode = _DirectoryMode.reorder;
      _reorderBase = [...widget.controller.channels]
        ..sort((a, b) => a.number.compareTo(b.number));
      _reorderIds = _reorderBase.map((channel) => channel.id).toList();
    });
    if (DeviceProfile.of(context).isTv) {
      _restoreNavigationFocus(
        preferredNode: _reorderIds.length > 1
            ? _moveNode(_reorderIds.first, _MoveAction.down)
            : _reorderCancelFocus,
      );
    }
  }

  // A held key belongs to one action on one channel, even as its index changes.
  FocusNode _moveNode(String id, _MoveAction action) {
    return _moveFocus.putIfAbsent((
      id,
      action,
    ), () => FocusNode(debugLabel: 'Reorder ${action.name}'));
  }

  void _disposeMoveFocus() {
    for (final node in _moveFocus.values) {
      node.dispose();
    }
    _moveFocus.clear();
  }

  void _cancelReorder() {
    _disposeMoveFocus();
    setState(() {
      _mode = _DirectoryMode.normal;
      _reorderBase = const [];
      _reorderIds = const [];
    });
    _restoreNavigationFocus(preferredNode: _reorderFocus);
  }

  Widget _reorderList(List<Channel> current, {bool stacked = false}) {
    final byId = {for (final channel in current) channel.id: channel};
    final positions = _reorderBase.map((channel) => channel.number).toList()
      ..sort();
    return ReorderableListView.builder(
      key: const Key('channels-reorder-list'),
      buildDefaultDragHandles: false,
      scrollController: _directoryScroll,
      header: stacked
          ? Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Drag a handle, or use a row menu, to move a channel. Saving renumbers channels in this order.',
                style: TextStyle(
                  color: LineupTheme.of(context).secondaryText,
                  fontSize: 16,
                ),
              ),
            )
          : null,
      itemCount: _reorderIds.length,
      onReorderItem: _saving ? (_, _) {} : _moveReorder,
      itemBuilder: (context, index) {
        final channel =
            byId[_reorderIds[index]] ??
            _reorderBase.firstWhere((item) => item.id == _reorderIds[index]);
        final nextNumber = positions[index];
        if (stacked) {
          return _stackedReorderRow(channel, index, nextNumber, byId);
        }
        final rowNameStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
          fontSize: _directorySize(22, 16),
          fontWeight: FontWeight.w500,
        );
        final rowSupportStyle = Theme.of(context).textTheme.bodyMedium
            ?.copyWith(
              fontSize: 18,
              color: LineupTheme.of(context).secondaryText,
            );
        final moves = Wrap(
          alignment: WrapAlignment.end,
          children: [
            lineupArrowButton(
              tooltip: 'Move ${channel.name} up',
              focusNode: _moveNode(channel.id, _MoveAction.up),
              onPressed: _saving || index == 0
                  ? null
                  : () => _stepReorder(channel.id, -1),
              icon: Icons.arrow_upward,
            ),
            lineupArrowButton(
              tooltip: 'Move ${channel.name} down',
              focusNode: _moveNode(channel.id, _MoveAction.down),
              onPressed: _saving || index == _reorderIds.length - 1
                  ? null
                  : () => _stepReorder(channel.id, 1),
              icon: Icons.arrow_downward,
            ),
            TextButton(
              style: _channelMoveButtonStyle(context),
              focusNode: _moveNode(channel.id, _MoveAction.to),
              onPressed: _saving ? null : () => _moveTo(index, byId),
              child: const Text('Move to…'),
            ),
          ],
        );
        return KeyedSubtree(
          key: ValueKey('reorder-${channel.id}'),
          child: _reorderColumns(
            drag: ReorderableDragStartListener(
              enabled: !_saving,
              index: index,
              child: Icon(Icons.drag_handle, size: 24),
            ),
            number: Text(
              channel.number == nextNumber
                  ? '${channel.number}'
                  : '${channel.number} → $nextNumber',
              textAlign: _numberAlignment,
              style: rowSupportStyle?.copyWith(
                fontFamilyFallback: const ['Arial'],
              ),
            ),
            name: channel.builderKey == null
                ? _DirectoryCustomIdentity(
                    channelId: channel.id,
                    name: channel.name,
                    nameStyle: rowNameStyle,
                    supportStyle: rowSupportStyle,
                  )
                : Text(channel.name, style: rowNameStyle, softWrap: true),
            source: _directorySource(channel, rowSupportStyle),
            playback: Text(
              channelRhythmLabel(channel.playbackMode, channel.blockSize),
              style: rowSupportStyle,
            ),
            action: moves,
          ),
        );
      },
    );
  }

  void _stepReorder(String id, int delta) {
    // Several repeats may arrive before the next layout updates the buttons.
    final from = _reorderIds.indexOf(id);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= _reorderIds.length) return;
    _moveReorder(
      from,
      to,
      action: delta < 0 ? _MoveAction.up : _MoveAction.down,
    );
  }

  void _moveReorder(int from, int to, {_MoveAction? action}) {
    final generation = ++_actionsGeneration;
    final id = _reorderIds[from];
    setState(() {
      _reorderIds.removeAt(from);
      _reorderIds.insert(to, id);
    });
    if (action == null) return; // Drag or stacked row menu.
    final navigation = LineupFocusScope.navigationGenerationOf(context);
    final target = switch (action) {
      _MoveAction.up when to == 0 => _MoveAction.down,
      _MoveAction.down when to == _reorderIds.length - 1 => _MoveAction.up,
      _ => action,
    };
    unawaited(
      revealListRow(
        controller: _directoryScroll,
        index: to,
        itemCount: _reorderIds.length,
        focusNode: _moveNode(id, target),
        active: () =>
            mounted &&
            _mode == _DirectoryMode.reorder &&
            generation == _actionsGeneration &&
            navigation == LineupFocusScope.navigationGenerationOf(context) &&
            !_saving &&
            !handheldStacked(context) &&
            LineupFocusScope.visible(context) &&
            ModalRoute.isCurrentOf(context) == true,
      ),
    );
  }

  Future<void> _moveTo(
    int from,
    Map<String, Channel> byId, {
    bool stacked = false,
  }) async {
    final movedId = _reorderIds[from];
    final destinations = [
      for (final id in _reorderIds)
        if (id != movedId) ?byId[id],
    ];
    final target = stacked
        ? await showModalBottomSheet<_MoveDestination>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: false,
            backgroundColor: Colors.transparent,
            builder: (context) => _MoveChannelDialog(
              channels: destinations,
              movingName:
                  (byId[movedId] ??
                          _reorderBase.firstWhere(
                            (channel) => channel.id == movedId,
                          ))
                      .name,
            ),
          )
        : await showDialog<_MoveDestination>(
            context: context,
            builder: (context) => _MoveChannelDialog(channels: destinations),
          );
    if (target == null || !mounted) return;
    final destination = _reorderIds.indexOf(target.id);
    final index =
        destination - (from < destination ? 1 : 0) + (target.after ? 1 : 0);
    _moveReorder(from, index, action: stacked ? null : _MoveAction.to);
  }

  Future<void> _saveOrder() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.controller.reorderChannels(
        expectedLineup: _reorderBase,
        orderedChannelIds: _reorderIds,
      );
      if (!mounted) return;
      _cancelReorder();
      setState(() => _error = null);
    } on ChannelStateConflictException {
      if (mounted) {
        final current = [...widget.controller.channels]
          ..sort((a, b) => a.number.compareTo(b.number));
        final liveIds = current.map((channel) => channel.id).toSet();
        setState(() {
          _reorderBase = current;
          _reorderIds = [
            ..._reorderIds.where(liveIds.contains),
            ...current
                .map((channel) => channel.id)
                .where((id) => !_reorderIds.contains(id)),
          ];
          _error = 'The lineup changed. Review the refreshed order before saving again.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'The order could not be saved. No channel numbers were changed.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool _sameOrder(Iterable<String> left, Iterable<String> right) {
    final leftValues = left.toList();
    final rightValues = right.toList();
    if (leftValues.length != rightValues.length) return false;
    for (var index = 0; index < leftValues.length; index++) {
      if (leftValues[index] != rightValues[index]) return false;
    }
    return true;
  }

  void _noteVisibleHealth(String id) {
    _visibleHealthIds.add(id);
    if (_visibleHealthPostFrameScheduled) return;
    _visibleHealthPostFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibleHealthPostFrameScheduled = false;
      if (!mounted) {
        _visibleHealthIds.clear();
        return;
      }
      final ids = _visibleHealthIds.toList(growable: false);
      _visibleHealthIds.clear();
      for (final id in ids) {
        final channel = widget.controller.channels
            .where((item) => item.id == id)
            .firstOrNull;
        if (channel != null) _healthMonitor.request(channel);
      }
    });
  }

  void _scheduleFocusPrune(Set<String> liveIds) {
    final staleIds = {
      ..._openFocus.keys,
      ..._stackedActionsFocus.keys,
    }.where((id) => !liveIds.contains(id)).toList();
    if (staleIds.isEmpty) return;
    final focusedStaleId = staleIds
        .where((id) => _openFocus[id]?.hasFocus ?? false)
        .firstOrNull;
    if (focusedStaleId != null) {
      _focusPruneNeedsRestore = true;
      _focusPruneAnchorId ??= focusedStaleId;
      final previousIndex = _lastChannelOrder.indexOf(focusedStaleId);
      if (previousIndex >= 0) _focusPruneAnchorIndex ??= previousIndex;
    }
    if (_focusPruneScheduled) return;
    _focusPruneScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusPruneScheduled = false;
      if (!mounted) return;
      final currentIds = widget.controller.channels
          .map((channel) => channel.id)
          .toSet();
      final staleIds = {
        ..._openFocus.keys,
        ..._stackedActionsFocus.keys,
      }.where((id) => !currentIds.contains(id)).toList();
      final restoreFocus = _focusPruneNeedsRestore;
      final anchorId = _focusPruneAnchorId;
      final anchorIndex = _focusPruneAnchorIndex;
      _focusPruneNeedsRestore = false;
      _focusPruneAnchorId = null;
      _focusPruneAnchorIndex = null;
      for (final id in staleIds) {
        _openFocus.remove(id)?.dispose();
        _stackedActionsFocus.remove(id)?.dispose();
      }
      if (restoreFocus) {
        _restoreNavigationFocus(
          preferredId: anchorId,
          preferredIndex: anchorIndex,
        );
      }
    });
  }

  void _focusAfterDeletion(String? deletedId, {int? preferredIndex}) =>
      _restoreNavigationFocus(
        preferredId: deletedId,
        preferredIndex: preferredIndex,
      );

  Future<void> _delete(Channel channel, {required FocusNode? invoker}) async {
    if (_saving) return;
    final confirmed = await _confirmChannelDeletion([
      channel,
    ], 'Delete channel');
    if (!mounted) return;
    if (!confirmed) {
      _restoreNavigationFocus(preferredNode: invoker, preferredId: channel.id);
      return;
    }
    final deletionAnchorIndex = _sortedChannels().indexWhere(
      (item) => item.id == channel.id,
    );
    final generation = ++_actionsGeneration;
    var failed = false;
    setState(() => _saving = true);
    try {
      await widget.controller.deleteChannels(expectedChannels: [channel]);
      if (!mounted) return;
      setState(() => _error = null);
      _focusAfterDeletion(channel.id, preferredIndex: deletionAnchorIndex);
    } catch (_) {
      if (!mounted) return;
      _showDirectoryError(
        'The channel could not be deleted. No lineup changes were saved.',
        generation,
      );
      failed = true;
      if (!handheldStacked(context)) {
        _restoreNavigationFocus(preferredId: channel.id);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        if (failed && handheldStacked(context)) {
          // Saving disabled the button that opened the menu. Focus alone
          // doesn't scroll, so the error stays in view.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final focused = FocusManager.instance.primaryFocus;
            if (mounted &&
                generation == _actionsGeneration &&
                invoker?.context != null &&
                (focused == null || focused is FocusScopeNode)) {
              invoker!.requestFocus();
            }
          });
        }
      }
    }
  }
}

class _MoveChannelDialog extends StatefulWidget {
  const _MoveChannelDialog({required this.channels, this.movingName});

  final List<Channel> channels;
  final String? movingName;

  @override
  State<_MoveChannelDialog> createState() => _MoveChannelDialogState();
}

class _MoveChannelDialogState extends State<_MoveChannelDialog> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Move channel search');
  final _sheetSearch = GlobalKey();
  bool _autofocusRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_autofocusRequested && DeviceProfile.of(context).isTv) {
      _autofocusRequested = true;
      FocusScope.of(context).autofocus(_searchFocus);
    }
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final channels = widget.channels
        .where(
          (channel) =>
              query.isEmpty ||
              channel.name.toLowerCase().contains(query) ||
              channel.number.toString().contains(query),
        )
        .toList(growable: false);
    if (widget.movingName case final name?) {
      return _buildSheet(context, name, channels);
    }
    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);

    final contentWidth = (size.width - 128).clamp(0.0, 520).toDouble();
    final contentHeight = (size.height - viewInsets.vertical - 200)
        .clamp(0.0, 440)
        .toDouble();

    final searchDecoration = InputDecoration(hintText: 'Search channels');
    final buttonStyle = _channelMoveButtonStyle(context);
    final dialog = AlertDialog(
      insetPadding: EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      titlePadding: EdgeInsets.only(left: 24, top: 24, right: 24),
      contentPadding: EdgeInsets.fromLTRB(24, 16, 24, 24),
      actionsPadding: EdgeInsets.only(left: 24, right: 24, bottom: 24),
      buttonPadding: EdgeInsets.symmetric(horizontal: 8),
      actionsOverflowButtonSpacing: 8,
      title: const Text('Move channel'),
      content: SizedBox(
        width: contentWidth,
        height: contentHeight,
        child: Column(
          children: [
            LineupTextFieldActivation(
              focusNode: _searchFocus,
              builder: (fieldContext, fieldFocus, finishEditing) => TextField(
                controller: _search,
                focusNode: fieldFocus,
                autofocus: !DeviceProfile.of(fieldContext).isTv,
                onEditingComplete: finishEditing,
                decoration: searchDecoration,
                onChanged: (_) => setState(() {}),
              ),
            ),
            SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: channels.length,
                itemBuilder: (context, index) {
                  final channel = channels[index];
                  return ListTile(
                    minTileHeight: 56,
                    horizontalTitleGap: 16,
                    title: ChannelIdentity(
                      maxLines: null,
                      channel: channel,
                      libraryTag: ChannelIdentity.libraryTagFor(
                        channel,
                        widget.channels,
                      ),
                    ),
                    trailing: Wrap(
                      children: [
                        TextButton(
                          style: buttonStyle,
                          onPressed: () => Navigator.pop(context, (
                            id: channel.id,
                            after: false,
                          )),
                          child: const Text('Before'),
                        ),
                        TextButton(
                          style: buttonStyle,
                          onPressed: () => Navigator.pop(context, (
                            id: channel.id,
                            after: true,
                          )),
                          child: const Text('After'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: buttonStyle,
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: LineupTypography.tvLabelStyle(context)),
        ),
      ],
    );
    return dialog;
  }

  Widget _buildSheet(
    BuildContext context,
    String name,
    List<Channel> channels,
  ) {
    final size = MediaQuery.sizeOf(context);
    final keyboard = _moveKeyboardInset(context);
    final height = math.max(0.0, size.height - keyboard) * .9;
    final roles = LineupTheme.of(context);
    final handleHeight = 43 / LineupCanvas.scaleOf(context);
    final touchExtent = _channelTouchExtent(context);
    final textScaler = MediaQuery.textScalerOf(context);
    // Budget the tall header, field and one destination (label and buttons)
    // using the same canvas units as the sheet.
    final searchHeight = math.max(touchExtent, textScaler.scale(16) + 32);
    final resultHeight = math.max(touchExtent, textScaler.scale(18) * 1.4 + 24);
    final compact =
        height - MediaQuery.paddingOf(context).bottom <
        handleHeight + 72 + searchHeight + 8 + resultHeight + touchExtent + 16;
    // The IME can switch header layouts while this field is editing.
    final search = ConstrainedBox(
      key: _sheetSearch,
      constraints: BoxConstraints(minHeight: touchExtent),
      child: TextField(
        key: const Key('channels-move-search'),
        controller: _search,
        focusNode: _searchFocus,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Search channels',
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
    final cancel = TextButton(
      style: compact ? _channelMoveButtonStyle(context) : null,
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    );
    Widget inset(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: handheldGutter),
      child: child,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: Material(
        color: roles.elevatedSurface,
        clipBehavior: Clip.antiAlias,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: SizedBox(
          height: height,
          child: SafeArea(
            top: false,
            child: HandheldPageWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (compact)
                    inset(
                      Row(
                        children: [
                          Expanded(child: search),
                          const SizedBox(width: 8),
                          cancel,
                        ],
                      ),
                    )
                  else ...[
                    SizedBox(
                      height: handleHeight,
                      child: Center(
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: roles.mutedText,
                            shape: const StadiumBorder(),
                          ),
                          child: const SizedBox(width: 36, height: 4),
                        ),
                      ),
                    ),
                    HandheldPageBar(title: 'Move $name', actions: [cancel]),
                    inset(search),
                    const SizedBox(height: 8),
                  ],
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: handheldGutter,
                      ),
                      itemCount: channels.length,
                      itemBuilder: (context, index) {
                        final channel = channels[index];
                        return Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: compact ? 0 : 8,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              HandheldStackedRow(
                                number: channel.number,
                                name: channel.name,
                                facts: '',
                              ),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final after in [false, true])
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: Size.square(
                                          _channelTouchExtent(context),
                                        ),
                                      ),
                                      onPressed: () => Navigator.pop(context, (
                                        id: channel.id,
                                        after: after,
                                      )),
                                      child: Text(
                                        after ? 'Move after' : 'Move before',
                                        semanticsLabel: after
                                            ? 'Move after ${channel.name}'
                                            : 'Move before ${channel.name}',
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Reserves the row markers before fitting the name to the existing row height.
class _DirectoryChannelIdentity extends StatelessWidget {
  const _DirectoryChannelIdentity({
    required this.identity,
    required this.custom,
    required this.favourite,
  });

  final ChannelIdentity identity;
  final bool custom;
  final bool favourite;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final support = identity.supportStyle;
    final library = identity.libraryTag;
    const markerGap = 8.0;
    const starSize = 18.0;
    final customTag = _DirectoryCustomTag(
      markerKey: ValueKey('channel-custom-${identity.channel.id}'),
      supportStyle: support,
    );
    return Semantics(
      label: [
        ChannelIdentity.label(
          identity.channel,
          libraryTag: identity.libraryTag,
        ),
        if (custom) 'Custom',
        if (favourite) 'Favorite',
      ].join(', '),
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final baseStyle = DefaultTextStyle.of(context).style;
          final nameStyle = baseStyle.merge(identity.nameStyle);
          final textScaler = MediaQuery.textScalerOf(context);
          final textDirection = Directionality.of(context);
          double measure(String value, TextStyle style) =>
              TextPainter.computeWidth(
                text: TextSpan(text: value, style: style),
                textDirection: textDirection,
                textScaler: textScaler,
                locale: Localizations.maybeLocaleOf(context),
              );
          final nameRoom = constraints.maxWidth - identity.nameIndent(context);
          var libraryWidth = 0.0;
          var libraryGap = markerGap;
          if (library != null && library.isNotEmpty) {
            final customWidth = custom
                ? markerGap + customTag.width(context, measure)
                : 0.0;
            final starWidth = favourite ? markerGap + starSize : 0.0;
            final tag = identity.fitLibraryTag(
              context,
              labelRoom: nameRoom - customWidth - starWidth,
              maxWidth: constraints.maxWidth,
              gap: markerGap,
            );
            libraryGap = tag.gap;
            libraryWidth = tag.width;
          }
          int lines;
          if (constraints.hasBoundedHeight) {
            final nameLineHeight = TextMeasure.preferredLineHeight(
              text: 'M',
              style: nameStyle,
              textDirection: textDirection,
              textScaler: textScaler,
            );
            lines = (constraints.maxHeight / nameLineHeight).floor().clamp(
              1,
              2,
            );
          } else {
            // Recovery rows already reserve space for a health line. Markers may
            // truncate the name, but must not add lines to that existing state.
            final room = math.max(0.0, nameRoom);
            final longestWord = identity.channel.name
                .split(RegExp(r'\s+'))
                .map((word) => measure(word, nameStyle))
                .fold(0.0, (a, b) => a > b ? a : b);
            if (longestWord > room) {
              lines = 1;
            } else {
              lines = TextMeasure.lineCount(
                text: identity.channel.name,
                style: nameStyle,
                textDirection: textDirection,
                textScaler: textScaler,
                maxWidth: room,
              ).clamp(1, 1000);
            }
          }
          return Row(
            children: [
              Flexible(
                child: ChannelIdentity(
                  channel: identity.channel,
                  numberWidth: identity.numberWidth,
                  numberAlignment: identity.numberAlignment,
                  nameStyle: identity.nameStyle,
                  numberStyle: identity.numberStyle,
                  supportStyle: support,
                  maxLines: lines,
                  showSemantics: false,
                ),
              ),
              if (library != null && libraryWidth > 0) ...[
                SizedBox(width: libraryGap),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: libraryWidth),
                  child: Text(
                    library,
                    style: support,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              if (custom) ...[const SizedBox(width: markerGap), customTag],
              if (favourite) ...[
                const SizedBox(width: markerGap),
                Icon(
                  Icons.star,
                  key: ValueKey('channel-favourite-${identity.channel.id}'),
                  size: starSize,
                  color: LineupFocusInk.isActive(context)
                      ? roles.onFocus
                      : roles.progressFill,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _DirectoryCustomIdentity extends StatelessWidget {
  const _DirectoryCustomIdentity({
    required this.channelId,
    required this.name,
    required this.nameStyle,
    required this.supportStyle,
  });

  final String channelId;
  final String name;
  final TextStyle? nameStyle;
  final TextStyle? supportStyle;

  @override
  Widget build(BuildContext context) {
    const gap = 8.0;
    final baseStyle = DefaultTextStyle.of(context).style;
    final tag = _DirectoryCustomTag(
      markerKey: ValueKey('channel-custom-$channelId'),
      supportStyle: supportStyle,
    );
    final labelStyle = baseStyle.merge(nameStyle);
    final textScaler = MediaQuery.textScalerOf(context);
    double measure(String value, TextStyle style) => TextPainter.computeWidth(
      text: TextSpan(text: value, style: style),
      textDirection: Directionality.of(context),
      textScaler: textScaler,
      locale: Localizations.maybeLocaleOf(context),
    );
    final label = Text(name, style: nameStyle, softWrap: true);
    return LayoutBuilder(
      builder: (context, constraints) {
        final requiredWidth =
            measure(name, labelStyle) + gap + tag.width(context, measure);
        if (requiredWidth > constraints.maxWidth) return label;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(child: label),
            const SizedBox(width: gap),
            tag,
          ],
        );
      },
    );
  }
}

class _DirectoryCustomTag extends StatelessWidget {
  const _DirectoryCustomTag({this.markerKey, required this.supportStyle});

  static const _label = 'Custom';
  static const _padding = EdgeInsets.symmetric(horizontal: 4, vertical: 1);

  final Key? markerKey;
  final TextStyle? supportStyle;

  TextStyle? get _textStyle =>
      supportStyle?.copyWith(fontSize: 14, fontWeight: FontWeight.w600);

  Border _border(BuildContext context) =>
      Border.all(color: LineupTheme.of(context).defaultBorder);

  double width(
    BuildContext context,
    double Function(String value, TextStyle style) measure,
  ) =>
      measure(_label, DefaultTextStyle.of(context).style.merge(_textStyle)) +
      _padding.horizontal +
      _border(context).dimensions.horizontal;

  @override
  Widget build(BuildContext context) => Container(
    key: markerKey,
    padding: _padding,
    decoration: BoxDecoration(
      border: _border(context),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(_label, style: _textStyle),
  );
}

class _DirectoryRow extends StatefulWidget {
  const _DirectoryRow({
    required this.menuContext,
    required this.focusNode,
    required this.channel,
    required this.enabled,
    required this.showActions,
    required this.onActivate,
    required this.onAction,
    required this.onLineupMenu,
    required this.builder,
  });

  final BuildContext menuContext;
  final FocusNode focusNode;
  final Channel channel;
  final bool enabled;
  final bool showActions;
  final VoidCallback onActivate;
  final Future<void> Function(_RowAction, FocusNode) onAction;
  final VoidCallback? onLineupMenu;
  final Widget Function(Widget action) builder;

  @override
  State<_DirectoryRow> createState() => _DirectoryRowState();
}

class _DirectoryRowState extends State<_DirectoryRow> {
  final _actionKey = GlobalKey();
  final _actionFocus = FocusNode(debugLabel: 'Channel actions');
  Timer? _selectHold;
  LogicalKeyboardKey? _heldKey;
  bool _menuOpen = false;

  @override
  void dispose() {
    _selectHold?.cancel();
    _actionFocus.dispose();
    super.dispose();
  }

  void _rowFocusChanged(bool focused) {
    if (focused) return;
    _selectHold?.cancel();
    _selectHold = null;
    _heldKey = null;
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (!widget.enabled || !widget.showActions) {
      return KeyEventResult.ignored;
    }
    final tv = DeviceProfile.of(context).isTv;
    final key = event.logicalKey;
    final select =
        key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    if (tv && _actionFocus.hasPrimaryFocus) {
      if (select) {
        if (event is KeyDownEvent) unawaited(_openMenu());
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent && key == LogicalKeyboardKey.arrowLeft) {
        widget.focusNode.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (!widget.focusNode.hasPrimaryFocus) return KeyEventResult.ignored;
    if (!tv) {
      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.contextMenu ||
              (key == LogicalKeyboardKey.f10 &&
                  HardwareKeyboard.instance.isShiftPressed))) {
        unawaited(_openMenu());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && key == LogicalKeyboardKey.arrowRight) {
      _actionFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (!select) return KeyEventResult.ignored;
    if (event is KeyDownEvent && _heldKey == null) {
      _heldKey = key;
      _selectHold = Timer(kLongPressTimeout, () {
        _selectHold = null;
        if (widget.focusNode.hasPrimaryFocus) unawaited(_openMenu());
      });
    } else if (event is KeyUpEvent && key == _heldKey) {
      final shortPress = _selectHold?.isActive == true;
      _selectHold?.cancel();
      _selectHold = null;
      _heldKey = null;
      if (shortPress) widget.onActivate();
    }
    return KeyEventResult.handled;
  }

  Future<void> _openMenu() async {
    if (!widget.enabled || !widget.showActions || _menuOpen) return;
    final anchor = _actionKey.currentContext?.findRenderObject() as RenderBox?;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    if (anchor == null || !anchor.attached) return;
    final topLeft = anchor.localToGlobal(Offset.zero, ancestor: overlay);
    final channel = widget.channel;
    final onAction = widget.onAction;
    _menuOpen = true;
    var openLineupMenu = false;
    void requestLineupMenu() => openLineupMenu = true;
    final onMenu = widget.onLineupMenu == null ? null : requestLineupMenu;
    final action = await showMenu<_RowAction>(
      // Capture the list theme above the row's temporary TV focus ink.
      context: widget.menuContext,
      requestFocus: true,
      position: RelativeRect.fromSize(topLeft & anchor.size, overlay.size),
      menuPadding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 224, maxWidth: 320),
      items: [
        _DirectoryMenuItem(
          _RowAction.watch,
          'Watch',
          autofocus: true,
          onMenu: onMenu,
        ),
        _DirectoryMenuItem(
          _RowAction.favourite,
          channel.favorite ? 'Remove from favorites' : 'Favorite',
          onMenu: onMenu,
        ),
        if (channel.builderKey == null)
          _DirectoryMenuItem(_RowAction.edit, 'Edit', onMenu: onMenu)
        else
          _DirectoryMenuItem(
            _RowAction.duplicate,
            'Duplicate as custom',
            onMenu: onMenu,
          ),
        _DirectoryMenuItem(_RowAction.delete, 'Delete…', onMenu: onMenu),
      ],
    );
    _menuOpen = false;
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    widget.focusNode.requestFocus();
    if (openLineupMenu) {
      widget.onLineupMenu?.call();
      return;
    }
    if (action != null && widget.enabled && widget.showActions) {
      await onAction(
        action,
        DeviceProfile.of(context).isTv ? widget.focusNode : _actionFocus,
      );
    }
  }

  /// The app's button style is made for the page and is too light on the row's
  /// TV focus fill. The button's own focus keeps that style.
  ButtonStyle? _onFilledRow(BuildContext context) {
    if (!LineupFocusInk.isActive(context)) return null;
    final ink = LineupTheme.of(context).secondaryText;
    return ButtonStyle(
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.focused) ||
                states.contains(WidgetState.disabled)
            ? null
            : ink,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: _key,
    child: InkWell(
      focusNode: widget.focusNode,
      onFocusChange: _rowFocusChanged,
      onTap: widget.enabled ? widget.onActivate : null,
      onSecondaryTap:
          widget.enabled &&
              widget.showActions &&
              !DeviceProfile.of(context).isTv
          ? _openMenu
          : null,
      child: widget.builder(
        widget.showActions
            ? IconButton(
                key: _actionKey,
                focusNode: _actionFocus,
                constraints: DeviceProfile.of(context).isHandheld
                    ? BoxConstraints.tightFor(
                        width: _channelTouchExtent(context),
                        height: _channelTouchExtent(context),
                      )
                    : null,
                tooltip: 'Actions for ${widget.channel.name}',
                onPressed: widget.enabled ? _openMenu : null,
                style: _onFilledRow(context),
                padding: const EdgeInsets.all(8),
                icon: Icon(
                  Icons.more_vert,
                  size: 24,
                  semanticLabel: 'Actions for ${widget.channel.name}',
                ),
              )
            : const SizedBox.shrink(),
      ),
    ),
  );
}

class _DirectoryMenuItem extends PopupMenuItem<_RowAction> {
  const _DirectoryMenuItem(
    _RowAction action,
    this.label, {
    this.autofocus = false,
    this.onMenu,
  }) : super(value: action, height: 48, child: null);

  final String label;
  final bool autofocus;
  final VoidCallback? onMenu;

  @override
  PopupMenuItemState<_RowAction, _DirectoryMenuItem> createState() =>
      _DirectoryMenuItemState();
}

class _DirectoryMenuItemState
    extends PopupMenuItemState<_RowAction, _DirectoryMenuItem> {
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu &&
        widget.onMenu != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      if (event is KeyDownEvent) {
        widget.onMenu!();
        Navigator.pop(context);
      }
      return KeyEventResult.handled;
    }
    final select =
        key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    if (key != LogicalKeyboardKey.goBack &&
        key != LogicalKeyboardKey.escape &&
        !select) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      if (select) {
        if (widget.enabled) handleTap();
      } else {
        Navigator.pop(context);
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: _key,
    child: MergeSemantics(
      child: buildSemantics(
        child: InkWell(
          autofocus: widget.enabled && widget.autofocus,
          canRequestFocus: widget.enabled,
          onTap: widget.enabled ? handleTap : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: DeviceProfile.of(context).isHandheld
                  ? math.max(widget.height, _channelTouchExtent(context))
                  : widget.height,
            ),
            child: Center(
              child: LineupDropdownMenuRow(
                selected: false,
                child: SizedBox(
                  width: double.infinity,
                  child: Builder(
                    builder: (context) => Text(
                      widget.label,
                      style: LineupTypography.control.copyWith(
                        color: LineupTheme.of(context).primaryText,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ChannelDeletionDialog extends StatefulWidget {
  const _ChannelDeletionDialog({
    required this.channels,
    required this.lineup,
    required this.libraries,
    required this.confirmLabel,
    required this.expandActions,
  });

  final List<Channel> channels;
  final List<Channel> lineup;
  final List<PlexLibrary> libraries;
  final String confirmLabel;
  final bool expandActions;

  @override
  State<_ChannelDeletionDialog> createState() => _ChannelDeletionDialogState();
}

class _ChannelDeletionDialogState extends State<_ChannelDeletionDialog> {
  final _scrollController = ScrollController();
  final _readerFocus = FocusNode(debugLabel: 'Selected channels to delete');

  @override
  void dispose() {
    _readerFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Tells apart channels that share a name, in the list or outside it.
  String? _libraryBeside(Channel channel) {
    if (DeviceProfile.of(context).isHandheld ||
        !widget.lineup.any(
          (other) => other.id != channel.id && other.name == channel.name,
        )) {
      return null;
    }
    final names = channelLibraryNames(channel, widget.libraries);
    return names.isEmpty ? null : names;
  }

  KeyEventResult _readSelectedNames(FocusNode _, KeyEvent event) {
    if (!DeviceProfile.of(context).isTv ||
        !_scrollController.hasClients ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final amount = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 48.0,
      LogicalKeyboardKey.arrowUp => -48.0,
      _ => null,
    };
    if (amount == null) return KeyEventResult.ignored;
    final position = _scrollController.position;
    final target = (position.pixels + amount).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return KeyEventResult.ignored;
    position.jumpTo(target);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final channels = widget.channels;
    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final compact = LineupLayout.isCompactWidth(size.width);
    final roles = LineupTheme.of(context);
    final theme = Theme.of(context);
    final count = channels.length;
    final headingStyle = theme.textTheme.headlineSmall?.copyWith(
      fontSize: (compact ? 24 : 32),
      fontWeight: FontWeight.w600,
    );
    final supportStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: compact ? 14 : 18,
      color: roles.secondaryText,
    );
    final nameStyle = theme.textTheme.titleMedium?.copyWith(
      fontSize: compact ? 16 : 20,
      fontWeight: FontWeight.w500,
    );
    final numberStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: compact ? 14 : 18,
      color: roles.secondaryText,
    );

    final availableWidth = (size.width - (48)).clamp(0.0, 680).toDouble();
    final availableHeight = (size.height - viewInsets.vertical - (48))
        .clamp(0.0, 720)
        .toDouble();

    final cancel = TextButton(
      autofocus: true,
      onPressed: () => Navigator.pop(context, false),
      child: const Text('Cancel'),
    );
    final confirm = LineupDestructiveButton(
      onPressed: () => Navigator.pop(context, true),
      child: Text(widget.confirmLabel),
    );

    return Dialog(
      backgroundColor: roles.primarySurface,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(roles.panelRadius),
        side: BorderSide(color: roles.subtleBorder),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: availableWidth,
          maxHeight: availableHeight,
        ),
        child: Padding(
          padding: EdgeInsets.all((compact ? 24 : 32)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                namesRoute: true,
                container: true,
                child: Text(
                  'Delete $count ${count == 1 ? 'channel' : 'channels'}?',
                  style: headingStyle,
                ),
              ),
              SizedBox(height: 8),
              Text(
                count == 1
                    ? 'This removes this channel from your lineup. This action cannot be undone.'
                    : 'This removes these channels from your lineup. This action cannot be undone.',
                style: supportStyle,
              ),
              SizedBox(height: 16),
              Divider(height: 1, color: roles.subtleBorder),
              SizedBox(height: 8),
              Flexible(
                fit: FlexFit.loose,
                child: Focus(
                  focusNode: _readerFocus,
                  canRequestFocus: DeviceProfile.of(context).isTv,
                  skipTraversal: !DeviceProfile.of(context).isTv,
                  onKeyEvent: _readSelectedNames,
                  child: ListenableBuilder(
                    listenable: _readerFocus,
                    builder: (context, _) {
                      final fill =
                          DeviceProfile.of(context).isTv &&
                          roles.focusTreatment == LineupFocusTreatment.fill &&
                          LineupFocusScope.visible(
                            context,
                            _readerFocus.hasFocus,
                          );
                      return LineupFocusFrame(
                        focused: fill,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: fill
                                ? roles.focusedSurface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(
                              roles.panelRadius,
                            ),
                          ),
                          child: LineupFocusInk(
                            focused: fill,
                            child: Semantics(
                              label: DeviceProfile.of(context).isTv
                                  ? 'Selected channels for deletion'
                                  : null,
                              readOnly: DeviceProfile.of(context).isTv
                                  ? true
                                  : null,
                              child: Padding(
                                padding: EdgeInsets.all(
                                  DeviceProfile.of(context).isTv &&
                                          roles.focusTreatment ==
                                              LineupFocusTreatment.fill &&
                                          roles.largeFocusIndicators
                                      ? LineupFocusFrame.contentClearance
                                      : 0,
                                ),
                                child: Scrollbar(
                                  controller: _scrollController,
                                  thumbVisibility: true,
                                  child: ListView.separated(
                                    controller: _scrollController,
                                    shrinkWrap: true,
                                    padding: EdgeInsets.only(right: 12),
                                    itemCount: channels.length,
                                    separatorBuilder: (_, _) => Divider(
                                      height: 1,
                                      color: roles.subtleBorder,
                                    ),
                                    itemBuilder: (context, index) {
                                      final channel = channels[index];
                                      return ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minHeight: 52,
                                        ),
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                          child: Row(
                                            key: ValueKey(
                                              'delete-dialog-row-${channel.id}',
                                            ),
                                            crossAxisAlignment:
                                                CrossAxisAlignment.baseline,
                                            textBaseline:
                                                TextBaseline.alphabetic,
                                            children: [
                                              SizedBox(
                                                width: 56,
                                                child: Text(
                                                  '${channel.number}',
                                                  style: fill
                                                      ? numberStyle?.copyWith(
                                                          color: LineupTheme.of(
                                                            context,
                                                          ).secondaryText,
                                                        )
                                                      : numberStyle,
                                                ),
                                              ),
                                              SizedBox(width: 16),
                                              Expanded(
                                                child: Text.rich(
                                                  TextSpan(
                                                    text: channel.name,
                                                    children: [
                                                      if (_libraryBeside(
                                                            channel,
                                                          )
                                                          case final library?)
                                                        TextSpan(
                                                          text:
                                                              DeviceProfile.of(
                                                                context,
                                                              ).isHandheld
                                                              ? tieFactDots(
                                                                  ' · $library',
                                                                )
                                                              : ' · $library',
                                                          semanticsLabel:
                                                              ', $library library',
                                                          style: numberStyle
                                                              ?.copyWith(
                                                                color: LineupTheme.of(
                                                                  context,
                                                                ).secondaryText,
                                                              ),
                                                        ),
                                                    ],
                                                  ),
                                                  softWrap: true,
                                                  style: fill
                                                      ? nameStyle?.copyWith(
                                                          color: LineupTheme.of(
                                                            context,
                                                          ).primaryText,
                                                        )
                                                      : nameStyle,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (widget.expandActions) ...[
                    LineupTouchTarget(
                      onPressed: cancel.onPressed,
                      child: cancel,
                    ),
                    LineupTouchTarget(
                      onPressed: confirm.onPressed,
                      child: confirm,
                    ),
                  ] else ...[
                    cancel,
                    confirm,
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
