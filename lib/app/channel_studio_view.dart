import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../channels/channel.dart';
import '../channels/content_resolver.dart';
import '../channels/scheduler.dart'
    show ScheduleBuildException, scheduleIncludesItem;
import '../plex/plex_models.dart';
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/lineup_list_reveal.dart';
import '../ui/channel_facts.dart' show channelRhythmLabel;
import '../ui/program_text.dart';
import '../ui/handheld_management.dart';
import 'channel_air_check.dart';
import 'air_check_verification.dart';
import 'channel_studio_draft.dart';
import 'form_error.dart';
import 'manual_rundown.dart';
import 'lineup_controller.dart';

export '../ui/channel_facts.dart' show channelRhythmLabel;

part 'channel_studio/studio_filter_controls.dart';
part 'channel_studio/studio_filter_editor.dart';
part 'channel_studio/studio_filter_picker.dart';
part 'channel_studio/studio_inventory.dart';
part 'channel_studio/studio_inventory_queries.dart';
part 'channel_studio/studio_manual_editor.dart';
part 'channel_studio/studio_playlist.dart';
part 'channel_studio/studio_program_list.dart';
part 'channel_studio/studio_programming.dart';
part 'channel_studio/studio_recovery.dart';
part 'channel_studio/studio_station.dart';
part 'channel_studio/studio_style.dart';
part 'channel_studio/studio_title.dart';

typedef _StudioInventory = ({
  List<PlexMediaItem> media,
  List<PlexPlaylist> playlists,
  Map<String, PlexMediaItem> byId,
});

enum ChannelStudioMode {
  createCustom,
  editCustom,
  inspectGenerated,
  duplicateCustom,
}

typedef _DraftResolution = ({
  Channel preview,
  List<ChannelItem>? content,
  bool onlyExcludedSpecials,
  String? sourceError,
});

extension on _DraftResolution {
  bool get canRetainOffAir =>
      content?.isEmpty == true &&
      hasNonemptyRetainedManualContent(preview.source);

  bool get hasShowGrouping =>
      content?.any(
        (item) =>
            item.showTitle?.trim().isNotEmpty == true ||
            item.showThumb?.trim().isNotEmpty == true,
      ) ??
      false;
}

typedef _FacetOptions = ({
  Map<String, List<String>> values,
  Map<String, Map<String, String>> labels,
});

const _facetKeys = [
  'collection',
  'genre',
  'studio',
  'actor',
  'director',
  'decade',
];

String _facetLabel(String key) => switch (key) {
  'collection' => 'Collection',
  'genre' => 'Genre',
  'studio' => 'Studio',
  'actor' => 'Actor',
  'director' => 'Director',
  'decade' => 'Decade',
  _ => key,
};

String _preferredFacetLabel(LibraryFilter filter, String first, String second) {
  if (filter != LibraryFilter.actor && filter != LibraryFilter.director) {
    return first.compareTo(second) <= 0 ? first : second;
  }
  bool hasMixedCase(String value) =>
      value != value.toLowerCase() && value != value.toUpperCase();
  final firstIsMixed = hasMixedCase(first);
  final secondIsMixed = hasMixedCase(second);
  if (firstIsMixed != secondIsMixed) return firstIsMixed ? first : second;
  return first.compareTo(second) <= 0 ? first : second;
}

class ChannelStudioView extends StatefulWidget {
  const ChannelStudioView({
    required this.controller,
    required this.mode,
    required this.onBack,
    this.onOpenMenu,
    this.menuFocusNode,
    required this.onSaved,
    required this.onTune,
    required this.onDuplicate,
    required this.onOpenGenerateLineup,
    this.onOpenChannel,
    this.channel,
    this.clock,
    super.key,
  });

  final LineupController controller;
  final LineupMenuCallback? onOpenMenu;
  final FocusNode? menuFocusNode;
  final ChannelStudioMode mode;
  final Channel? channel;
  final Future<void> Function(String? focusChannelId) onBack;
  final ValueChanged<String> onSaved;
  final Future<bool> Function(String channelId) onTune;
  final ValueChanged<Channel> onDuplicate;
  final Future<void> Function() onOpenGenerateLineup;
  final Future<void> Function(Channel channel)? onOpenChannel;
  final DateTime Function()? clock;

  @override
  State<ChannelStudioView> createState() => ChannelStudioViewState();
}

class ChannelStudioViewState extends State<ChannelStudioView> {
  GlobalKey<FormState> _form = GlobalKey<FormState>();
  final _scheduleOpen = ValueNotifier(false);
  final _scheduleRow = FocusNode(debugLabel: 'Schedule preview');
  final _schedulePage = FocusNode(debugLabel: 'Schedule page');
  final _scheduleKey = GlobalKey();
  final _titleKey = GlobalKey<_StudioTitleState>();
  var _stationKey = GlobalKey<_StudioStationState>();
  var _programmingKey = GlobalKey<_StudioProgrammingState>();
  final _recoveryKey = GlobalKey<_StudioRecoveryState>();
  late final TextEditingController _name;
  late final TextEditingController _number;
  late final ChannelStudioDraft _session;
  final _personLabels = StudioPersonLabels();
  bool _suggestionsEnabled = false;
  bool _nameEdited = false;
  bool _initialPresentation = true;
  bool _isTv = false;
  int _sourceRevision = 0;
  _StudioPendingChoice? _pendingProgrammingChoice;
  bool _saving = false;
  bool _tuning = false;
  int _tuneEpoch = 0;

  /// The newer saved version recovery is offering, or null without a conflict.
  Channel? _conflictingSave;
  bool _baseDeleted = false;
  bool get _conflict => _conflictingSave != null;
  String? _error;
  String? _success;
  late final AirCheckVerification _verification;
  String? _verificationInputKey;

  late _StudioInventory _playableInventory;

  bool get _busy => _saving || _tuning;
  bool get saving => _saving;
  bool get dirty => _session.dirty;

  /// The last saved version this Studio is editing, or null for a new draft.
  Channel? get savedChannel => _session.expectedBase;

  /// Cancels a reachable nested Studio choice without leaving the editor.
  ///
  /// A pending choice may briefly outlive its child during a rebuild. In that
  /// case the parent still claims Back so it cannot fall through to the dirty
  /// Studio leave guard and discard the draft.
  bool cancelPendingChoice() {
    if (_scheduleOpen.value) {
      _closeSchedule();
      return true;
    }
    final programming = _programmingKey.currentState;
    if (programming != null) {
      final cancelled = programming.cancelPendingChoice();
      return cancelled || _pendingProgrammingChoice != null;
    }
    return _pendingProgrammingChoice != null;
  }

  ChannelStudioMode get _effectiveMode =>
      _session.expectedBase != null && !_session.generated
      ? ChannelStudioMode.editCustom
      : widget.mode;

  @override
  void initState() {
    super.initState();
    _loadInitial();
    widget.controller.addListener(_checkScheduleBase);
    _verification = AirCheckVerification(
      loadSchedule: (channel) => widget.controller.loadScheduleFor(channel),
      clock: _clock,
    );
    _verification.addListener(_verificationChanged);
  }

  void _loadInitial() {
    _refreshPlayableInventory();
    final original = widget.channel;
    _session = ChannelStudioDraft(
      id:
          widget.mode == ChannelStudioMode.createCustom ||
              widget.mode == ChannelStudioMode.duplicateCustom
          ? createChannelId()
          : original!.id,
      source: original?.source ?? _defaultSource(),
      duplicate: widget.mode == ChannelStudioMode.duplicateCustom,
      original: original,
      generated: widget.mode == ChannelStudioMode.inspectGenerated,
      expectedBase: switch (widget.mode) {
        ChannelStudioMode.editCustom ||
        ChannelStudioMode.inspectGenerated => original,
        _ => null,
      },
    );
    final nextNumber = _lowestFreeNumber();
    final initialNumber = switch (widget.mode) {
      ChannelStudioMode.createCustom ||
      ChannelStudioMode.duplicateCustom => nextNumber,
      _ => original!.number,
    };
    _name = TextEditingController(
      text: widget.mode == ChannelStudioMode.duplicateCustom
          ? '${original!.name} copy'
          : original?.name ?? '',
    );
    _number = TextEditingController(text: initialNumber?.toString() ?? '');
    _configureSource();
    _session.acceptBaseline(_draftSignature);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduleOpen.value && !handheldStacked(context)) {
      _scheduleOpen.value = false;
    }
    if (!_initialPresentation) return;
    _initialPresentation = false;
    _isTv = DeviceProfile.of(context).isTv;
    _suggestionsEnabled =
        widget.mode == ChannelStudioMode.createCustom && _isTv;
    if (_suggestionsEnabled) {
      if (_session.source is LibrarySource) {
        _suggestName();
        _session.acceptBaseline(_draftSignature);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _programmingKey.currentState?.focusSourceChoice();
      });
    }
    _updateVerification();
  }

  void _suggestName() {
    if (!_suggestionsEnabled || _nameEdited || _session.expectedBase != null) {
      return;
    }
    String? suggestion;
    try {
      suggestion = switch (_editedSource()) {
        final LibrarySource library => _suggestLibraryName(library),
        PlaylistSource(:final playlistId) =>
          _playableInventory.playlists
              .where((playlist) => playlist.id == playlistId)
              .firstOrNull
              ?.title,
        ManualSource() => 'Hand-picked',
        MixedSource() => null,
      };
    } on FormatException {
      // A source without a selection has no name to suggest yet.
    }
    final name = suggestion?.trim() ?? '';
    if (_name.text != name) _name.text = name;
  }

  String? _suggestLibraryName(LibrarySource source) {
    final filter = source.filters.entries.singleOrNull;
    if (filter != null && filter.value.length == 1) {
      return _personLabels.label(
        widget.controller,
        source.libraryId,
        filter.key,
        filter.value.single,
      );
    }
    if (source.order == LibraryOrder.addedDescending) return 'Recently Added';
    return _selectedLibraries
        .where((library) => library.id == source.libraryId)
        .firstOrNull
        ?.title;
  }

  void _programmingChanged() => _changed(_suggestName);

  void _nameChanged() => _changed(() => _nameEdited = true);

  String _describeSource(ContentSource source) =>
      channelSourceLabel(source, widget.controller, _personLabels);

  @override
  void didUpdateWidget(ChannelStudioView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_checkScheduleBase);
      widget.controller.addListener(_checkScheduleBase);
      _checkScheduleBase();
    }
    _updateVerification();
  }

  Channel? _updateVerification() {
    _refreshPlayableInventory();
    final resolution = _session.generated ? null : _resolveDraftContent();
    var issue = resolution == null ? null : _programmingError(resolution);
    var preview = resolution?.preview ?? _projectDraft(_session.source);
    final content = resolution?.content;
    if (issue == null && content != null && _session.expectedBase == null) {
      try {
        _session.stageScheduleIdentity(preview, content, _clock);
        preview = _projectDraft(preview.source);
      } on ScheduleBuildException {
        issue = 'The schedule preview couldn’t verify the channel’s staggered start.';
      }
    }
    _verificationInputKey = channelScheduleRevision(
      preview,
      widget.controller.contentGeneration,
    );
    _verification.update(
      preview,
      _session.expectedBase,
      widget.controller.contentGeneration,
      issue,
      sourceLabel: _describeSource(preview.source),
    );
    return issue == null ? preview : null;
  }

  void _verificationChanged() {
    if (!mounted) return;
    final result = _verification.result;
    if (result.revisionKey != _verificationInputKey) return;
    setState(() {
      if (result.validity == ChannelAirCheckValidity.valid ||
          result.validity == ChannelAirCheckValidity.retainedOffAir) {
        _session.commitScheduleIdentity(_draftSignature);
      }
    });
  }

  DateTime _clock() => (widget.clock ?? DateTime.now)();

  ContentSource _defaultSource() {
    final library = widget.controller.libraries
        .where((item) => widget.controller.selectedLibraryIds.contains(item.id))
        .firstOrNull;
    return library == null
        ? const ManualSource([])
        : LibrarySource(
            libraryId: library.id,
            libraryType: library.type,
            order: LibraryOrder.title,
          );
  }

  void _configureSource() {
    _session.configureSource(
      defaultPlaylistId: _playableInventory.playlists.firstOrNull?.id,
      defaultLibraryId: widget.controller.selectedLibraryIds.firstOrNull,
    );
    _sourceRevision++;
    _pendingProgrammingChoice = null;
  }

  List<PlexLibrary> get _selectedLibraries => widget.controller.libraries
      .where(
        (library) => widget.controller.selectedLibraryIds.contains(library.id),
      )
      .toList(growable: false);

  void _refreshPlayableInventory() {
    _playableInventory = widget.controller.playableInventory;
  }

  int? _lowestFreeNumber() {
    final reusableId = _session.expectedBase == null ? null : _session.id;
    final used = widget.controller.channels
        .where((channel) => channel.id != reusableId)
        .map((channel) => channel.number)
        .toSet();
    for (var number = 1; number <= 1000; number++) {
      if (!used.contains(number)) return number;
    }
    return null;
  }

  Channel? get _currentBase => widget.controller.channels
      .where((channel) => channel.id == _session.id)
      .firstOrNull;

  @override
  void dispose() {
    _verification.removeListener(_verificationChanged);
    _verification.dispose();
    widget.controller.removeListener(_checkScheduleBase);
    _scheduleOpen.dispose();
    _scheduleRow.dispose();
    _schedulePage.dispose();
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  void _changed([VoidCallback? change]) {
    setState(() {
      change?.call();
      _session.updateDirty(_draftSignature);
      _success = null;
    });
    _updateVerification();
  }

  Map<String, Object?> get _draftSignature => _session.signature(
    name: _name.text,
    number: _number.text,
    libraries: _selectedLibraries,
  );

  bool _baseChanged(Channel? current) =>
      _session.expectedBase != null &&
      (current == null ||
          !canonicalChannelValueEquals(
            current.toJson(),
            _session.expectedBase!.toJson(),
          ));

  String _retainDraft(Channel? current) {
    _baseDeleted = current == null;
    _conflictingSave = current;
    return _baseDeleted
        ? 'This channel was deleted while you were editing. It will not be recreated.'
        : 'This channel changed while you were editing. Choose the saved version or deliberately replace it with your retained draft.';
  }

  /// Whether [current] differs from what recovery shows, or without recovery
  /// from the version being edited.
  bool _savedVersionIsNew(Channel? current) => switch (_conflictingSave) {
    _ when _baseDeleted => current != null,
    final shown? =>
      current == null ||
          !canonicalChannelValueEquals(current.toJson(), shown.toJson()),
    null => _baseChanged(current),
  };

  /// Compares the saved channel with the retained draft by source identity and
  /// effective playback settings. Labels only describe a difference.
  _StudioComparison? _compareWithSaved(_DraftResolution resolution) {
    final saved = _currentBase;
    final base = _session.expectedBase;
    if (saved == null || base == null) return null;
    final draft = resolution.preview;
    // A source without a selection falls back to the loaded one in a preview.
    final incomplete =
        resolution.sourceError != null &&
        _session.sourceChanged(_draftSignature);
    final playbackDiffers =
        saved.compareProgramming(
          source: saved.source,
          mode: draft.playbackMode,
          blockSize: draft.blockSize,
          includeSpecials: draft.includeSpecials,
        ) !=
        ChannelProgrammingMatch.schedule;
    final sourceDiffers =
        incomplete ||
        !scheduleProgrammingSourceEquals(
          saved.source,
          playbackDiffers
              ? _withOrderFrom(draft.source, saved.source)
              : draft.source,
        );
    final savedSource = _describeSource(saved.source);
    final draftSource = incomplete
        ? resolution.sourceError!
        : _describeSource(draft.source);
    final name = _name.text.trim();
    final number = _number.text.trim();
    final fields = [
      if ('${saved.number}' != '${int.tryParse(number) ?? number}')
        (
          label: 'Number',
          saved: '${saved.number}',
          draft: number.isEmpty ? 'No channel number' : number,
        ),
      if (saved.name != name)
        (
          label: 'Name',
          saved: saved.name,
          draft: name.isEmpty ? 'Unnamed channel' : name,
        ),
      if (sourceDiffers && savedSource != draftSource)
        (label: 'Source', saved: savedSource, draft: draftSource),
      if (playbackDiffers)
        (
          label: 'Playback order',
          saved: _describePlayback(saved),
          draft: _describePlayback(draft),
        ),
    ];
    return (
      fields: fields,
      note: sourceDiffers && savedSource == draftSource
          ? 'Programming is different'
          : fields.isNotEmpty
          ? null
          : _otherDetailsChanged(saved, base, draft)
          ? 'Other channel details changed'
          : 'The saved version matches your draft.',
    );
  }

  /// Studio derives a library's order from the playback order, so that order
  /// alone is not a second difference.
  ContentSource _withOrderFrom(ContentSource source, ContentSource saved) =>
      source is LibrarySource &&
          saved is LibrarySource &&
          source.order != LibraryOrder.addedDescending &&
          saved.order != LibraryOrder.addedDescending
      ? LibrarySource(
          libraryId: source.libraryId,
          libraryType: source.libraryType,
          includeWatched: source.includeWatched,
          filters: source.filters,
          order: saved.order,
        )
      : source;

  String _describePlayback(Channel channel) => [
    channelRhythmLabel(channel.playbackMode, channel.blockSize),
    if (channel.includeSpecials) 'Include specials',
  ].join(' · ');

  /// Whether the newer saved version changed something Studio doesn't show.
  bool _otherDetailsChanged(Channel saved, Channel base, Channel draft) {
    final before = base.toJson();
    final after = saved.toJson();
    final programmingUnchanged =
        base.compareProgramming(
          source: saved.source,
          mode: saved.playbackMode,
          blockSize: saved.blockSize,
          includeSpecials: saved.includeSpecials,
        ) ==
        ChannelProgrammingMatch.schedule;
    return {...before.keys, ...after.keys}.any((key) {
      final shown = switch (key) {
        'number' || 'name' || 'playbackMode' || 'includeSpecials' => true,
        // Saving new programming refreshes what is derived from it.
        'favorite' || 'anchor' || 'shuffleSeed' || 'builderKey' => false,
        'source' =>
          !programmingUnchanged ||
              canonicalSourceEquals(saved.source, draft.source),
        _ => !programmingUnchanged,
      };
      return !shown && !canonicalChannelValueEquals(before[key], after[key]);
    });
  }

  void _checkScheduleBase() {
    if (_saving) return;
    final open = _scheduleOpen.value;
    // Recovery on screen follows later changes, so that opening the schedule
    // has nothing left to bring up to date.
    if (!open &&
        !((_conflict || _baseDeleted) &&
            DeviceProfile.of(context).isHandheld)) {
      return;
    }
    final current = _currentBase;
    // The draft's schedule can be read before choosing a version, until
    // there is another one to choose from.
    if (!_savedVersionIsNew(current)) return;
    // Its buttons change when the channel is deleted or restored.
    final focusRecovery =
        open ||
        _baseDeleted != (current == null) &&
            FocusManager.instance.primaryFocus?.context
                    ?.findAncestorStateOfType<_StudioRecoveryState>() !=
                null;
    _scheduleOpen.value = false;
    setState(() {
      _success = null;
      _error = _retainDraft(current);
    });
    if (!focusRecovery) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _recoveryKey.currentState?.focusPrimary();
    });
  }

  void _openSchedule() {
    _scheduleOpen.value = true;
    // Autofocus loses to anything the scope focused before, such as a tab.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scheduleOpen.value) _schedulePage.requestFocus();
    });
  }

  void _closeSchedule() {
    _scheduleOpen.value = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusStudioNode(context, _scheduleRow);
    });
  }

  @override
  Widget build(BuildContext context) {
    _refreshPlayableInventory();
    final noNumber = _lowestFreeNumber() == null && _number.text.trim().isEmpty;
    final persisted = _session.expectedBase != null;
    final saved = !_session.dirty && persisted;
    final number = int.tryParse(_number.text);
    final validNumber = _validateNumber(_number.text) == null;
    final draftResolution = _resolveDraftContent();
    final previewChannel = draftResolution.preview;
    final readOnly =
        _session.generated && !DeviceProfile.of(context).isHandheld;
    final error = readOnly ? null : _programmingError(draftResolution);
    final programmingError = _session.generated ? null : error;
    final canSave =
        !_conflict &&
        !_baseDeleted &&
        _canSave(programmingError == null ? previewChannel : null);
    final sourceExplanation = readOnly
        ? _readOnlyExplanation(draftResolution)
        : error ?? _sourceExplanationMessage(draftResolution);
    // Retained programs look current here unless the last refresh is named.
    final inventoryStatus = readOnly
        ? widget.controller.sourceRefreshStatus(previewChannel.source)
        : widget.controller.libraryScanStatus;
    // A read-only source needs only the states that explain its programs.
    final showInventoryStatus =
        !readOnly ||
        const {
          LibraryScanStatus.scanning,
          LibraryScanStatus.cancelled,
          LibraryScanStatus.transientFailure,
        }.contains(inventoryStatus);
    final hasShowGrouping =
        draftResolution.canRetainOffAir || draftResolution.hasShowGrouping;
    final confirmedMovieOnly = _confirmedMovieOnly(draftResolution);
    final theme = Theme.of(context);
    final compact = LineupLayout.isCompactWidth(
      MediaQuery.sizeOf(context).width,
    );
    final baseFontSize = compact ? 14.0 : 18.0;
    final stacked = handheldStacked(context);
    Widget airCheck({
      double? height,
      required bool compact,
      bool summary = false,
    }) => ChannelAirCheck(
      key: summary || !DeviceProfile.of(context).isHandheld
          ? null
          : _scheduleKey,
      rowFocus: summary ? _scheduleRow : null,
      openSchedule: summary ? _openSchedule : null,
      closeSchedule: stacked && !summary ? _closeSchedule : null,
      canSave: canSave,
      hasUnsavedChanges: _session.expectedBase == null || _session.dirty,
      viewportHeight: height,
      controller: widget.controller,
      channel: previewChannel,
      clock: _clock,
      compact: compact,
      inclusionReason: _describeSource(previewChannel.source),
      sourceIssue: programmingError,
      sourceIssueExplained:
          sourceExplanation != null || (readOnly && showInventoryStatus),
      playableById: _playableInventory.byId,
      verification: _verification,
    );
    final title = _StudioTitle(
      key: _titleKey,
      name: _name.text,
      number: validNumber ? number : null,
      mode: _effectiveMode,
      saved: saved,
      persisted: persisted,
      conflict: _conflict,
      baseDeleted: _baseDeleted,
      dirty: _session.dirty,
      generated: _session.generated,
      busy: _busy,
      saving: _saving,
      canSave: canSave,
      hasPendingChoice: _hasPendingProgrammingChoice,
      pendingHint: _pendingProgrammingHint,
      autofocusBack: !_suggestionsEnabled,
      onLeave: _leave,
      onDuplicate: _duplicate,
      onTune: _tune,
      onSaveAndTune: _confirmSaveAndTune,
      onSave: _save,
    );
    final body = LayoutBuilder(
      builder: (context, viewportConstraints) {
        final fields = AbsorbPointer(
          absorbing: _busy,
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null && !_conflict && !_baseDeleted) ...[
                  LineupNotice(message: _error!),
                ],
                if (_success != null) ...[
                  SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(_success!)),
                ],
                if (_saving) ...[
                  SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    container: true,
                    label: 'Saving channel',
                    child: const Text('Saving channel…'),
                  ),
                ],
                if (noNumber) ...[
                  SizedBox(height: 12),
                  const LineupNotice(
                    message: 'No channel numbers are available. Free or renumber a channel from Channels before saving.',
                  ),
                ],
                if (_conflict || _baseDeleted) ...[
                  _StudioRecovery(
                    key: _recoveryKey,
                    baseDeleted: _baseDeleted,
                    saving: _saving,
                    error: _error,
                    name: _name.text,
                    number: _number.text,
                    currentName: _currentBase?.name,
                    comparison: DeviceProfile.of(context).isHandheld
                        ? null
                        : _compareWithSaved(draftResolution),
                    headingStyle: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    onSaveAsNew: _prepareSaveAsNew,
                    onReturn: _reload,
                    onUseSaved: _confirmUseSaved,
                    onReplace: _confirmReapply,
                  ),
                ],
                if (_error != null ||
                    _success != null ||
                    _saving ||
                    noNumber ||
                    _conflict ||
                    _baseDeleted)
                  SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final programming = _StudioProgramming(
                      controller: widget.controller,
                      key: _programmingKey,
                      draft: _session,
                      inventory: _playableInventory,
                      readInventory: () => widget.controller.playableInventory,
                      selectedLibraries: _selectedLibraries,
                      libraries: widget.controller.libraries,
                      channels: widget.controller.channels,
                      name: _name.text,
                      sourceLabel: _describeSource(previewChannel.source),
                      describeSource: _describeSource,
                      sourceExplanation: sourceExplanation,
                      programmingError: programmingError,
                      inventoryStatus: !showInventoryStatus
                          ? const SizedBox.shrink()
                          : _StudioInventoryStatus(
                              status: inventoryStatus,
                              totalItems:
                                  widget.controller.libraryScanTotalItems,
                              completedItems:
                                  widget.controller.libraryScanCompletedItems,
                              hasInventory: _playableInventory.byId.isNotEmpty,
                              saving: _saving,
                              onGenerate: widget.onOpenGenerateLineup,
                            ),
                      saving: _saving,
                      sourceRevision: _sourceRevision,
                      resolvedPrograms: draftResolution.content,
                      onChanged: _programmingChanged,
                      onPendingChanged: (choice) {
                        if (_pendingProgrammingChoice != choice) {
                          setState(() => _pendingProgrammingChoice = choice);
                        }
                      },
                      onOpenChannel: widget.onOpenChannel,
                    );
                    final station = _StudioStation(
                      key: _stationKey,
                      draft: _session,
                      name: _name,
                      number: _number,
                      saving: _saving,
                      busy: _busy,
                      hasShowGrouping: hasShowGrouping,
                      confirmedMovieOnly: confirmedMovieOnly,
                      hasNumberConflict: _conflictingChannel != null,
                      hasFreeNumber: _lowestFreeNumber() != null,
                      sourceSummary: _describeSource(_session.source),
                      validateNumber: _validateNumber,
                      onChanged: _changed,
                      onNameChanged: _nameChanged,
                      onUseNext: _useNextAvailable,
                    );
                    final singleColumn =
                        stacked ||
                        constraints.maxWidth /
                                MediaQuery.textScalerOf(context).scale(1) <
                            LineupLayout.compact;
                    final preview = airCheck(
                      height: viewportConstraints.maxHeight,
                      compact: singleColumn,
                      summary: stacked,
                    );
                    return singleColumn
                        ? Column(
                            children: [
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(1),
                                child: station,
                              ),
                              SizedBox(height: 16),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(2),
                                child: programming,
                              ),
                              SizedBox(height: 16),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(3),
                                child: preview,
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(1),
                                child: station,
                              ),
                              SizedBox(height: 16),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: FocusTraversalOrder(
                                      order: const NumericFocusOrder(2),
                                      child: programming,
                                    ),
                                  ),
                                  SizedBox(width: 16),
                                  Expanded(
                                    flex: 4,
                                    child: FocusTraversalOrder(
                                      order: const NumericFocusOrder(3),
                                      child: preview,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          );
                  },
                ),
              ],
            ),
          ),
        );
        if (!stacked) {
          return SingleChildScrollView(
            key: const Key('studio-scroll'),
            child: fields,
          );
        }
        // Back and Save stay in reach, except where they would leave too
        // little of the form: phone landscape, large text and the keyboard.
        final pinTitle =
            viewportConstraints.maxHeight /
                MediaQuery.textScalerOf(context).scale(1) >=
            500;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            pinTitle
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: title,
                  )
                : const SizedBox.shrink(),
            Expanded(
              child: SingleChildScrollView(
                key: const Key('studio-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    pinTitle ? const SizedBox.shrink() : title,
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        handheldGutter,
                        pinTitle ? 6 : handheldGutter,
                        handheldGutter,
                        handheldGutter,
                      ),
                      child: fields,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
    final editor = stacked
        ? FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: SafeArea(child: HandheldPageWidth(child: body)),
          )
        : LineupPage(
            traversalPolicy: OrderedTraversalPolicy(),
            topBar: LineupTopBar(
              menuKey: const Key('studio-app-menu'),
              onOpenMenu: widget.onOpenMenu,
              menuFocusNode: widget.menuFocusNode,
            ),
            title: _name.text.trim().isEmpty
                ? 'New channel'
                : _name.text.trim(),
            titleWidget: title,
            child: body,
          );
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          bodyMedium: theme.textTheme.bodyMedium?.copyWith(
            fontSize: baseFontSize,
          ),
          bodyLarge: theme.textTheme.bodyLarge?.copyWith(
            fontSize: baseFontSize,
          ),
          titleMedium: theme.textTheme.titleMedium?.copyWith(
            fontSize: baseFontSize,
          ),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: !stacked
            ? editor
            : ValueListenableBuilder(
                valueListenable: _scheduleOpen,
                child: editor,
                builder: (context, open, editor) => Stack(
                  fit: StackFit.expand,
                  children: [
                    Offstage(
                      offstage: open,
                      child: ExcludeFocus(excluding: open, child: editor!),
                    ),
                    if (open)
                      CallbackShortcuts(
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.escape):
                              _closeSchedule,
                        },
                        child: Focus(
                          focusNode: _schedulePage,
                          // It fills the page, so it can't take part in the
                          // reading order of what is on it.
                          skipTraversal: true,
                          onKeyEvent: (node, event) {
                            if (!node.hasPrimaryFocus ||
                                event is! KeyDownEvent ||
                                event.logicalKey !=
                                    LogicalKeyboardKey.arrowDown) {
                              return KeyEventResult.ignored;
                            }
                            node.nextFocus();
                            return KeyEventResult.handled;
                          },
                          child: SafeArea(child: airCheck(compact: true)),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  String get _specialsMessage => _session.generated
      ? 'All available episodes are specials. Duplicate as custom to change Include specials.'
      : 'All available episodes are specials. Turn on Include specials to put them on air.';

  String? _sourceExplanationMessage(_DraftResolution resolution) {
    return resolution.canRetainOffAir
        ? 'No retained hand-picked programs are currently available. They remain saved and explicitly off air.'
        : null;
  }

  /// Explains a generated channel's programs without offering edits it
  /// doesn't have. The inventory status covers loading and failed scans.
  String? _readOnlyExplanation(_DraftResolution resolution) {
    final source = resolution.preview.source;
    if (_unavailableSource(source) case final issue?) return issue;
    final content = resolution.content;
    if (content == null) return 'This source contains an unsupported filter.';
    if (content.isNotEmpty) {
      if (resolution.onlyExcludedSpecials) return _specialsMessage;
      return _session.playbackMode == PlaybackMode.block &&
              !resolution.hasShowGrouping
          ? 'Mini-marathons needs episodes grouped by show title or show artwork.'
          : null;
    }
    if (_sourceExplanationMessage(resolution) case final message?) {
      return message;
    }
    return switch (widget.controller.sourceRefreshStatus(source)) {
      LibraryScanStatus.scanning ||
      LibraryScanStatus.cancelled ||
      LibraryScanStatus.transientFailure => null,
      _
          when !widget.controller.isGeneratedSourceConfirmedGone(
            resolution.preview,
          ) =>
        'No usable programming is loaded for this source.',
      _ when source is PlaylistSource =>
        'This playlist has no playable programs.',
      _ => 'No programs match.',
    };
  }

  String? _unavailableSource(ContentSource source) {
    final status = widget.controller.sourceRefreshStatus(source);
    switch (source) {
      case LibrarySource(:final libraryId):
        if (!_selectedLibraries.any((library) => library.id == libraryId)) {
          return 'The saved library is unavailable.';
        }
        final missing = _missingFilterValues(source, status);
        return missing == 0 ? null : _missingFilterMessage(missing);
      case PlaylistSource(:final playlistId):
        return const {
                  LibraryScanStatus.scanning,
                  LibraryScanStatus.cancelled,
                  LibraryScanStatus.transientFailure,
                }.contains(status) ||
                _playableInventory.playlists.any(
                  (playlist) => playlist.id == playlistId,
                )
            ? null
            : 'The saved playlist is unavailable.';
      case MixedSource(:final sources):
        return sources.map(_unavailableSource).nonNulls.firstOrNull;
      case ManualSource():
        return null;
    }
  }

  /// Filter values the complete library no longer has.
  int _missingFilterValues(LibrarySource source, LibraryScanStatus status) {
    if (source.filters.isEmpty || status != LibraryScanStatus.complete) {
      return 0;
    }
    final available = _studioFacetOptions(
      source.libraryId,
      inventory: _playableInventory.byId.values,
    ).values;
    return source.filters.entries
        .expand(
          (entry) => entry.value.where(
            (value) => !(available[entry.key.name] ?? const []).contains(value),
          ),
        )
        .length;
  }

  String _missingFilterMessage(int count) =>
      '$count selected filter ${count == 1 ? 'value is' : 'values are'} unavailable.';

  Channel? get _conflictingChannel {
    final number = int.tryParse(_number.text);
    if (number == null) return null;
    return widget.controller.channels
        .where(
          (channel) => channel.id != _session.id && channel.number == number,
        )
        .firstOrNull;
  }

  String? _validateNumber(String? value) {
    final number = int.tryParse(value ?? '');
    if (number == null || number < 1 || number > 1000) {
      return 'Enter a number from 1 to 1000.';
    }
    final conflict = _conflictingChannel;
    return conflict == null
        ? null
        : 'Channel $number is already used by ${conflict.name}.';
  }

  void _useNextAvailable() {
    final next = _lowestFreeNumber();
    if (next == null) return;
    _changed(() {
      _number.text = '$next';
    });
  }

  Future<void> _leave() async {
    await widget.onBack(_session.expectedBase?.id ?? widget.channel?.id);
  }

  void _duplicate() {
    final source = _session.duplicateRecipe(
      name: _name.text,
      number: _number.text,
      template: widget.channel!,
    );
    widget.onDuplicate(source);
  }

  ContentSource _editedSource() => _session.editedSource(
    libraries: _selectedLibraries,
    available: _playableInventory.byId,
  );

  _DraftResolution _resolveDraftContent() {
    late final ContentSource source;
    try {
      source = _editedSource();
    } on FormatException catch (error) {
      return (
        preview: _projectDraft(_session.source),
        content: null,
        onlyExcludedSpecials: false,
        sourceError: error.message,
      );
    }
    final preview = _projectDraft(source);
    List<ChannelItem>? content;
    try {
      content = resolveContent(
        source,
        _playableInventory.media,
        _playableInventory.playlists,
      );
    } on FormatException {
      content = null;
    }
    return (
      preview: preview,
      content: content,
      onlyExcludedSpecials:
          content != null &&
          content.isNotEmpty &&
          !content.any(
            (item) => scheduleIncludesItem(
              item,
              mode: preview.playbackMode,
              includeSpecials: preview.includeSpecials,
              scheduleVersion: preview.scheduleVersion,
            ),
          ),
      sourceError: null,
    );
  }

  bool _confirmedMovieOnly(_DraftResolution resolution) {
    final content = resolution.content;
    if (content == null || content.isEmpty) return false;
    if (resolution.preview.source is LibrarySource &&
        widget.controller.libraryScanStatus != LibraryScanStatus.complete) {
      return false;
    }
    return content.every((item) => item.mediaKind == ChannelMediaKind.movie);
  }

  String? _programmingError(_DraftResolution resolution) {
    if (resolution.sourceError case final error?) return error;
    final source = resolution.preview.source;
    final liveSourceError = _liveSourceError(source, resolution.content);
    if (liveSourceError != null) return liveSourceError;
    final resolved = resolution.content;
    if (resolved == null) {
      return 'This source contains an unsupported filter and cannot be broadened. Choose a supported replacement.';
    }
    switch (source) {
      case ManualSource(:final items):
        if (items.isEmpty) return 'Select at least one program.';
      case MixedSource():
        if (resolved.isEmpty && !hasNonemptyRetainedManualContent(source)) {
          return 'This preserved mixed source has no currently playable programs. Choose a replacement source.';
        }
      case LibrarySource() || PlaylistSource():
        break;
    }
    final blockSize = _session.effectiveBlockSize;
    if (blockSize != null && (blockSize < 2 || blockSize > 5)) {
      return 'Choose a mini-marathon size from 2 to 5.';
    }
    if (resolution.onlyExcludedSpecials) return _specialsMessage;
    if (resolution.canRetainOffAir) return null;
    if (_session.playbackMode == PlaybackMode.block &&
        !resolution.hasShowGrouping) {
      return 'Mini-marathons needs episodes grouped by show title or show artwork.';
    }
    return null;
  }

  String? _liveSourceError(ContentSource source, List<ChannelItem>? resolved) {
    switch (source) {
      case LibrarySource(
        :final libraryId,
        :final filters,
        :final includeWatched,
      ):
        if (!_selectedLibraries.any((library) => library.id == libraryId)) {
          return 'The saved library is unavailable. Choose a selected Plex library.';
        }
        if (widget.controller.libraryScanStatus == LibraryScanStatus.scanning) {
          return filters.isNotEmpty
              ? 'Checking filters while library programming loads.'
              : 'Checking library programming while the selected Plex library finishes loading.';
        }
        final missing = _missingFilterValues(
          source,
          widget.controller.libraryScanStatus,
        );
        if (missing > 0) {
          return '${_missingFilterMessage(missing)} Replace or remove them before saving.';
        }
        if (resolved == null) {
          return 'This source contains an unsupported filter. Choose a supported replacement.';
        }
        if (resolved.isEmpty) {
          return _studioNoMatchMessage(
            hasFilters: filters.isNotEmpty,
            includeWatched: includeWatched,
          );
        }
      case PlaylistSource(:final playlistId):
        if (!_playableInventory.playlists.any(
          (playlist) => playlist.id == playlistId,
        )) {
          return 'The saved playlist is unavailable. Choose an available video playlist.';
        }
        if (resolved?.isEmpty ?? false) {
          return 'This playlist has no playable programs. Choose another playlist.';
        }
      case MixedSource(:final sources):
        for (final child in sources) {
          List<ChannelItem>? childContent;
          try {
            childContent = resolveContent(
              child,
              _playableInventory.media,
              _playableInventory.playlists,
            );
          } on FormatException {
            childContent = null;
          }
          if (_liveSourceError(child, childContent) case final error?) {
            return error;
          }
        }
      case ManualSource():
        break;
    }
    return null;
  }

  Channel _projectDraft(ContentSource source, {bool preview = true}) =>
      _session.project(
        name: _name.text,
        number: _number.text,
        programming: source,
        preview: preview,
      );

  bool _airCheckCanSave(Channel preview) {
    final result = _verification.result;
    return result.revisionKey ==
            channelScheduleRevision(
              preview,
              widget.controller.contentGeneration,
            ) &&
        (result.validity == ChannelAirCheckValidity.valid ||
            result.validity == ChannelAirCheckValidity.retainedOffAir);
  }

  bool get _hasPendingProgrammingChoice => _pendingProgrammingChoice != null;

  bool _canSave(Channel? preview) {
    final persisted = _session.expectedBase != null;
    final identityLooksValid =
        _name.text.trim().isNotEmpty && _validateNumber(_number.text) == null;
    return !_busy &&
        !_hasPendingProgrammingChoice &&
        (!persisted || _session.dirty) &&
        !(_lowestFreeNumber() == null && _number.text.trim().isEmpty) &&
        (!identityLooksValid ||
            (preview != null && _airCheckCanSave(preview))) &&
        _session.scheduleIdentityCommitted;
  }

  Future<void> _save({Channel? rebasedExpected}) async {
    if (_busy) return;
    if (_hasPendingProgrammingChoice) {
      setState(
        () => _error = 'Add or cancel the selected programs before saving.',
      );
      return;
    }
    final preview = _updateVerification();
    final valid = _form.currentState?.validate() ?? false;
    if (!valid) {
      setState(
        () => _error =
            'Fix the highlighted channel identity fields before saving.',
      );
      _stationKey.currentState?.focusIdentity(name: _name.text.trim().isEmpty);
      return;
    }
    if (preview == null) return;
    if (!_canSave(preview)) {
      setState(() => _error = 'Verify the schedule preview before saving.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _success = null;
      _conflictingSave = null;
      _baseDeleted = false;
    });
    try {
      final draft = _projectDraft(preview.source, preview: false);
      final committed = await widget.controller.saveChannel(
        draft,
        expectedBase: rebasedExpected ?? _session.expectedBase,
        verifiedNewScheduleRevision: _session.expectedBase == null
            ? _verification.result.revisionKey
            : null,
      );
      if (!mounted) return;
      setState(() {
        _session.loadSaved(committed);
        _session.acceptBaseline(_draftSignature);
        _saving = false;
        _success = 'Channel saved.';
      });
      _updateVerification();
      widget.onSaved(committed.id);
    } catch (error) {
      if (!mounted) return;
      final current = _currentBase;
      if (_baseChanged(current)) _scheduleOpen.value = false;
      setState(() {
        _saving = false;
        _error = _baseChanged(current)
            ? _retainDraft(current)
            : safeFormError(
                error,
                'The channel could not be saved. No lineup changes were saved.',
              );
      });
      if (error is ChannelScheduleChangedException) _updateVerification();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_conflict || _baseDeleted) {
          _recoveryKey.currentState?.focusPrimary();
        } else {
          _titleKey.currentState?.focusSave();
        }
      });
    }
  }

  void _reload() {
    final current = _currentBase;
    if (current == null) {
      unawaited(widget.onBack(null));
      return;
    }
    _name.text = current.name;
    _number.text = '${current.number}';
    setState(() {
      _form = GlobalKey<FormState>();
      _stationKey = GlobalKey<_StudioStationState>();
      _programmingKey = GlobalKey<_StudioProgrammingState>();
      _session.loadSaved(current);
      _configureSource();
      _session.acceptBaseline(_draftSignature);
      _conflictingSave = null;
      _baseDeleted = false;
      _error = null;
      _success = null;
    });
    _updateVerification();
  }

  Future<void> _confirmUseSaved() async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Use the saved version?'),
            content: const Text(
              'Your complete Studio draft will be discarded and the newer saved channel will be loaded.',
            ),
            actions: [
              TextButton(
                autofocus: DeviceProfile.of(context).isTv,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep my draft'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Use saved version'),
              ),
            ],
          ),
        ) ??
        false;
    if (confirmed && mounted) _reload();
  }

  void _prepareSaveAsNew() {
    final number = _lowestFreeNumber();
    if (number == null) {
      setState(
        () => _error = 'No channel numbers are available. Return to Channels and free a number first.',
      );
      return;
    }
    setState(() {
      _session.prepareSaveAsNew(createChannelId());
      _number.text = '$number';
      _baseDeleted = false;
      _conflictingSave = null;
      _error = 'Review the available channel number and schedule preview, then save this new custom channel.';
    });
    _updateVerification();
  }

  Future<void> _confirmReapply() async {
    final current = _currentBase;
    if (current == null) {
      setState(() {
        _conflictingSave = null;
        _baseDeleted = true;
        _error = 'This channel was deleted while you were editing. It will not be recreated.';
      });
      return;
    }
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Replace the saved version?'),
            content: const Text(
              'The newer saved channel will be replaced with your complete Studio draft.',
            ),
            actions: [
              TextButton(
                autofocus: DeviceProfile.of(context).isTv,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep my draft open'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace saved version'),
              ),
            ],
          ),
        ) ??
        false;
    if (confirmed && mounted) await _save(rebasedExpected: current);
  }

  Future<void> _tune() async {
    if (_busy) return;
    final epoch = ++_tuneEpoch;
    final channelId = _session.id;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tuning = true;
      _error = null;
    });
    var tuned = false;
    try {
      tuned = await widget.onTune(channelId);
    } catch (_) {
      tuned = false;
    }
    if (!mounted || epoch != _tuneEpoch) return;
    if (tuned) {
      setState(() => _tuning = false);
      return;
    }
    setState(() {
      _tuning = false;
      _error = _success == 'Channel saved.'
          ? 'Playback could not start, but your channel changes were saved.'
          : 'Playback could not start. Your saved lineup is unchanged.';
    });
  }

  Future<void> _confirmSaveAndTune() async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Save changes and tune in?'),
            content: const Text(
              'Your changes to this channel will be saved before playback starts.',
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep editing'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save and tune in'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    await _save();
    if (mounted &&
        !_session.dirty &&
        !_saving &&
        _session.expectedBase != null) {
      await _tune();
    }
  }
}

const _pendingProgrammingHint =
    'Add programs or cancel selection before saving or tuning.';

const _studioFilterRule =
    'Match any value in each filter. Programs must match every filter.';

String _studioProgramCount(int count, String qualifier) =>
    '$count $qualifier ${count == 1 ? 'program' : 'programs'}';

String _studioNoMatchMessage({
  String search = '',
  required bool hasFilters,
  required bool includeWatched,
}) {
  if (search.trim().isNotEmpty) return 'No programs match your search.';
  if (!hasFilters) return 'No programs match.';
  return includeWatched
      ? 'No programs match. Remove a filter.'
      : 'No programs match. Remove a filter or include watched items.';
}

String channelSourceLabel(
  ContentSource source,
  LineupController controller,
  StudioPersonLabels people,
) => switch (source) {
  LibrarySource(
    :final libraryId,
    :final includeWatched,
    :final filters,
    :final order,
  ) =>
    [
      'Library: ${controller.libraries.where((library) => library.id == libraryId).firstOrNull?.title ?? libraryId}',
      for (final filter in filters.entries)
        '${_facetLabel(filter.key.name)}: ${filter.value.map((value) => people.label(controller, libraryId, filter.key, value)).join(', ')}',
      if (order == LibraryOrder.addedDescending) 'Newest first',
      includeWatched ? 'includes watched' : 'unwatched only',
    ].join(' · '),
  ManualSource(:final items) => _studioProgramCount(
    items.length,
    'hand-picked',
  ),
  PlaylistSource(:final playlistId) =>
    'Playlist: ${controller.availablePlaylists.where((playlist) => playlist.id == playlistId).firstOrNull?.title ?? playlistId}',
  MixedSource(:final sources, :final interleave) =>
    '${sources.length}-source mix · ${interleave ? 'interleaved' : 'in sequence'}',
};

LibraryFilter _libraryFilter(String key) =>
    LibraryFilter.values.where((filter) => filter.name == key).first;

String _modeLabel(ChannelStudioMode mode) => switch (mode) {
  ChannelStudioMode.createCustom => 'Create custom channel',
  ChannelStudioMode.editCustom => 'Edit custom channel',
  ChannelStudioMode.inspectGenerated => 'Inspect generated channel',
  ChannelStudioMode.duplicateCustom => 'Duplicate as custom',
};

String _modeHeaderLabel(ChannelStudioMode mode) => switch (mode) {
  ChannelStudioMode.createCustom => 'Create',
  ChannelStudioMode.editCustom => 'Edit',
  ChannelStudioMode.inspectGenerated => 'Inspect',
  ChannelStudioMode.duplicateCustom => 'Duplicate',
};

/// The facts that tell apart programs listed by their own title.
List<String> _studioProgramFacts({
  required String? series,
  required int? season,
  required int? episode,
  required Duration duration,
}) => [
  if (series?.trim() case final series? when series.isNotEmpty) series,
  if (season != null || episode != null)
    [
      if (season != null) 'S$season',
      if (episode != null) 'E$episode',
    ].join(' '),
  if (duration > Duration.zero) durationLabel(duration),
];

List<String> _studioMediaFacts(PlexMediaItem item) => _studioProgramFacts(
  series: item.grandparentTitle,
  season: item.seasonNumber,
  episode: item.episodeNumber,
  duration: item.duration,
);
