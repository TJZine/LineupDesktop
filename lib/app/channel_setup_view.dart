import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../channels/channel.dart';
import '../channels/channel_builder.dart';
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/channel_facts.dart';
import '../ui/handheld_management.dart';
import 'channel_setup_projection.dart';
import 'channel_setup/review_step.dart';
import 'channel_setup/result_step.dart';
import 'channel_setup/library_step.dart';
import 'channel_setup/configure_step.dart';
import 'form_error.dart';
import 'lineup_controller.dart';
import 'lineup_restore_view.dart';
import 'setup_review.dart';
import 'setup_result_atmosphere.dart';

enum _SetupStep { libraries, configure, review, result }

class UpstreamChannelSetupView extends StatefulWidget {
  const UpstreamChannelSetupView({
    required this.controller,
    this.onRequestLogout,
    this.onFirstLibrariesBack,
    this.setupActionsBlocked,
    this.authorizationTransitionPending,
    this.onViewLineup,
    this.onAddCustomChannel,
    super.key,
  });

  final LineupController controller;
  final Future<void> Function()? onRequestLogout;
  final VoidCallback? onFirstLibrariesBack;
  // Also checked by callbacks that can outlive the frame that enabled them.
  final bool Function()? setupActionsBlocked;
  final bool Function()? authorizationTransitionPending;
  final VoidCallback? onViewLineup;
  final VoidCallback? onAddCustomChannel;

  @override
  State<UpstreamChannelSetupView> createState() =>
      UpstreamChannelSetupViewState();
}

class UpstreamChannelSetupViewState extends State<UpstreamChannelSetupView> {
  _SetupStep _step = _SetupStep.libraries;
  int _configurationSection = 0;
  final _selectedLibraries = <String>{};
  final _strategies = <BuilderStrategy>{...BuilderStrategy.values};
  final _grouped = <BuilderStrategy>{};
  final _sourceOrder = <BuilderStrategy>[...BuilderStrategy.values];
  late ChannelBuildMode _mode;
  late ChannelOrder _channelOrder;
  PlaybackMode _playback = PlaybackMode.shuffle;
  int _blockSize = 3;
  bool _includeSpecials = false;
  bool _extras = false;
  int _alternateCopies = 1;
  PlaybackMode? _variantMode;
  int _variantBlockSize = 3;
  int _maximum = 200;
  int _minimum = 5;
  SetupPhase? _phase;
  SetupReviewFilter _reviewFilter = SetupReviewFilter.all;
  bool _restoreReviewFilter = false;
  String _reviewSearch = '';
  final _reviewKey = GlobalKey<SetupReviewStepState>();
  final _reviewSearchButton = FocusNode(debugLabel: 'Open review search');
  bool _discoveryRetry = false;
  String? _notice;
  String? _error;
  bool _isTv = false;
  bool _committingLibraries = false;
  int _libraryCommitRevision = 0;
  bool _completionActionStarted = false;
  final _libraryEntryFocus = FocusNode(debugLabel: 'Setup libraries entry');
  bool _libraryFocusCallbackScheduled = false;
  bool _libraryFocusClearScheduled = false;
  bool _libraryEntryWasEnabled = false;

  SetupReview? get _review => _phase?.review;

  final _stageKey = GlobalKey();

  bool get _firstSetup => _review?.base.isEmpty ?? true;

  bool get _setupContinuationBlocked =>
      !mounted || (widget.authorizationTransitionPending?.call() ?? false);

  bool get _setupActionsBlocked =>
      _setupContinuationBlocked ||
      (widget.setupActionsBlocked?.call() ?? false);

  bool get _librariesBusy => widget.controller.busy || _setupActionsBlocked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTv = DeviceProfile.of(context).isTv;
  }

  @override
  void initState() {
    super.initState();
    _channelOrder = widget.controller.channelOrder;
    _mode = widget.controller.channels.isEmpty
        ? ChannelBuildMode.replace
        : ChannelBuildMode.merge;
    _selectedLibraries.addAll(
      widget.controller.selectedLibraryIds.isEmpty
          ? widget.controller.libraries.map((library) => library.id)
          : widget.controller.selectedLibraryIds,
    );
  }

  @override
  void dispose() {
    _reviewSearchButton.dispose();
    _libraryEntryFocus.dispose();
    super.dispose();
  }

  bool get _libraryEntryFocusIsEligible {
    if (!mounted || _step != _SetupStep.libraries) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (!_libraryEntryFocus.canRequestFocus ||
        _libraryEntryFocus.context?.mounted != true) {
      return false;
    }
    if (_libraryEntryFocus.enclosingScope?.canRequestFocus == false) {
      return false;
    }
    if (context.findAncestorWidgetOfExactType<Offstage>()?.offstage == true) {
      return false;
    }
    if (context.findAncestorWidgetOfExactType<ExcludeFocus>()?.excluding ==
        true) {
      return false;
    }
    return true;
  }

  void _scheduleLibraryEntryFocus() {
    if (!_isTv ||
        _step != _SetupStep.libraries ||
        _libraryFocusCallbackScheduled) {
      return;
    }
    _libraryFocusCallbackScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _libraryFocusCallbackScheduled = false;
      restoreNavigationFocus();
    });
  }

  /// Restores the existing Libraries entry after a retained navigation return.
  /// The shell calls this only once its subtree is visible again.
  void restoreNavigationFocus() {
    if (_libraryEntryTargetIsEnabled && _libraryEntryFocusIsEligible) {
      _libraryEntryFocus.requestFocus();
    }
  }

  bool get _libraryEntryTargetIsEnabled {
    if (!mounted ||
        !_isTv ||
        _committingLibraries ||
        _step != _SetupStep.libraries) {
      return false;
    }
    final controller = widget.controller;
    if (controller.libraryScanStatus == LibraryScanStatus.scanning) {
      return false;
    }
    if (controller.libraries.isEmpty) {
      return !_librariesBusy && controller.canSwitchServer;
    }
    return !_librariesBusy;
  }

  void _clearLibraryEntryFocusIfUnavailable() {
    if (_libraryEntryTargetIsEnabled ||
        !_libraryEntryFocus.hasFocus ||
        _libraryFocusClearScheduled) {
      return;
    }
    _libraryFocusClearScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _libraryFocusClearScheduled = false;
      if (mounted && !_libraryEntryTargetIsEnabled) {
        _libraryEntryFocus.unfocus(disposition: UnfocusDisposition.scope);
      }
    });
  }

  /// Claims one contextual Back press for the active setup owner.
  bool handleBack() {
    if (!mounted) return false;
    if (_step == _SetupStep.libraries) {
      if (_committingLibraries || !widget.controller.canSwitchServer) {
        return true;
      }
      if (widget.controller.libraryScanStatus == LibraryScanStatus.scanning) {
        widget.controller.cancelLibraryScan();
        return true;
      }
      if (_setupActionsBlocked) return true;
      if (widget.controller.channelSetupCanCancel) {
        widget.controller.cancelChannelSetup();
        return true;
      }
      if (widget.controller.busy) return true;
      final back = widget.onFirstLibrariesBack;
      if (widget.controller.firstLibrariesOrigin != null && back != null) {
        back();
        return true;
      }
      return false;
    }

    if (_step == _SetupStep.configure) {
      _backToLibraries();
      return true;
    }
    if (_step == _SetupStep.review) {
      if (_reviewKey.currentState?.dismissSearch() == true) return true;
      _backToConfigure();
      return true;
    }

    final phase = _phase;
    if (phase is Applying || phase == null) return true;
    if (phase is Failed) {
      _backToReview(phase);
      return true;
    }
    if (phase is Completed) {
      _viewLineupFromBack();
      return true;
    }
    return true;
  }

  bool _editableTextOwnsBackspace() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context?.widget is EditableText ||
        context?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _navigationKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace && _editableTextOwnsBackspace()) {
      return KeyEventResult.ignored;
    }
    if (_step == _SetupStep.review &&
        DeviceProfile.of(context).isHandheld &&
        (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack)) {
      handleBack();
      return KeyEventResult.handled;
    }
    if (!_isTv ||
        ![
          LogicalKeyboardKey.escape,
          LogicalKeyboardKey.goBack,
          LogicalKeyboardKey.backspace,
        ].contains(key)) {
      return KeyEventResult.ignored;
    }
    return handleBack() ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  void _backToLibraries() {
    if (!mounted) return;
    setState(() => _step = _SetupStep.libraries);
    _scheduleLibraryEntryFocus();
  }

  void _backToConfigure() {
    if (!mounted) return;
    setState(() => _step = _SetupStep.configure);
  }

  void _backToReview(SetupPhase phase) {
    if (!mounted) return;
    setState(() {
      _step = _SetupStep.review;
      _restoreReviewFilter = phase is Failed;
      _phase = Reviewing(
        phase.review,
        confirmed: phase is Failed && phase.confirmed,
      );
    });
  }

  final _projection = ChannelSetupProjection();

  List<ChannelProposal> _buildProposals() {
    final inventory = widget.controller.playableInventory;
    return _projection.proposals(
      libraries: widget.controller.libraries,
      selectedLibraries: _selectedLibraries,
      items: inventory.media,
      playlists: inventory.playlists,
      strategies: _strategies,
      strategyOrder: _sourceOrder,
      crossLibraryStrategies: _grouped,
      minimumItems: _minimum,
    );
  }

  ChannelSetupAllocationOptions _allocationOptions(ChannelBuildMode mode) => (
    mode: mode,
    seriesMode: _playback,
    seriesBlockSize: _blockSize,
    alternateCopies: _extras ? _alternateCopies : 0,
    variantMode: _extras ? _variantMode : null,
    variantBlockSize: _variantBlockSize,
    includeSpecials: _includeSpecials,
    minimumItems: _minimum,
    maximumChannels: _maximum,
  );

  SetupReview _allocateReview(
    List<Channel> existing, {
    required ChannelBuildMode mode,
    required DateTime anchor,
    Set<String> previousRemovals = const {},
  }) {
    final proposals = _buildProposals();
    final inventory = widget.controller.playableInventory;
    final order = _channelOrder;
    final strategyOrder = List<BuilderStrategy>.of(_sourceOrder);
    final reorderExisting = order != widget.controller.channelOrder;
    final strategyBySource = <String, BuilderStrategy>{};
    for (final proposal in proposals) {
      strategyBySource.putIfAbsent(
        canonicalSourceIdentity(proposal.source),
        () => proposal.strategy,
      );
    }
    ChannelPlanAllocation planFactory(
      ChannelBuildMode nextMode,
      DateTime nextAnchor,
      List<Channel> roster,
      List<Channel> reviewed,
    ) => ChannelSetupProjection.allocate(
      proposals,
      existing: roster,
      options: _allocationOptions(nextMode),
      anchor: nextAnchor,
      order: order,
      strategyOrder: strategyOrder,
      items: inventory.media,
      playlists: inventory.playlists,
      reorderExisting: reorderExisting,
      reviewedChannels: reviewed,
    );

    final plan = planFactory(mode, anchor, existing, const []);
    return SetupReview(
      base: existing,
      plan: plan,
      removeSourceIds: {
        if (mode == ChannelBuildMode.merge && previousRemovals.isNotEmpty)
          for (final channel in plan.unmatchedGenerated)
            if (previousRemovals.contains(channel.id) &&
                widget.controller.isGeneratedSourceConfirmedGone(channel))
              channel.id,
      },
      mode: mode,
      strategyBySource: strategyBySource,
      ordering: _reviewOrdering(existing),
      planFactory: planFactory,
      allocationAnchor: anchor,
      recoverNumberLimitedAdditions:
          order == ChannelOrder.grouped && !reorderExisting,
    );
  }

  SetupReviewOrdering? _reviewOrdering(List<Channel> existing) {
    if (_channelOrder == widget.controller.channelOrder) {
      return null;
    }

    return (
      order: _channelOrder,
      strategyOrder: _sourceOrder,
      sourceCounts: _projection.reviewSourceCounts(existing),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firstLibrariesOrigin = widget.controller.firstLibrariesOrigin;
    final backError = widget.controller.firstLibrariesBackError;
    final entryEnabled = _libraryEntryTargetIsEnabled;
    if (entryEnabled && !_libraryEntryWasEnabled) {
      _scheduleLibraryEntryFocus();
    }
    _libraryEntryWasEnabled = entryEnabled;
    _clearLibraryEntryFocusIfUnavailable();
    final resultState = _step == _SetupStep.result;
    final phase = _phase;
    final stacked = handheldStacked(context);
    final page = stacked && !resultState
        ? _stackedPage()
        : SafeArea(
            child: IconTheme.merge(
              data: const IconThemeData(size: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LineupTopBar(
                    divider: phase is! Completed && phase is! Applying,
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: SingleChildScrollView(child: _setupSteps()),
                    ),
                  ),
                  Expanded(
                    child: LineupContentWidth(
                      key: const ValueKey('channel-setup-content'),
                      maxWidth: _step == _SetupStep.libraries ? 1040 : 1824,
                      vertical: 24,
                      handheldContent: stacked,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!_isTv &&
                              _step == _SetupStep.libraries &&
                              widget.onFirstLibrariesBack != null &&
                              firstLibrariesOrigin != null)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: _librariesBusy ? null : handleBack,
                                icon: const Icon(Icons.chevron_left),
                                label: Text(switch (firstLibrariesOrigin) {
                                  FirstLibrariesOrigin.profiles =>
                                    'Back to profiles',
                                  FirstLibrariesOrigin.signIn =>
                                    'Back to sign-in',
                                }),
                              ),
                            ),
                          if (_step == _SetupStep.libraries &&
                              backError != null) ...[
                            LineupNotice(message: backError),
                            const SizedBox(height: 12),
                          ],
                          if (_step != _SetupStep.libraries &&
                              !resultState &&
                              !_desktopReview) ...[
                            _header(),
                            const SizedBox(height: 32),
                          ],
                          if (_error != null &&
                              !_desktopReview &&
                              (_step != _SetupStep.review ||
                                  !DeviceProfile.of(context).isHandheld) &&
                              phase is! Failed &&
                              _step != _SetupStep.libraries) ...[
                            LineupNotice(message: _error!),
                            const SizedBox(height: 12),
                          ],
                          Expanded(child: _stage()),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
    final scaffold = Scaffold(
      body: Material(
        color: LineupTheme.of(context).deepBackground,
        child: resultState
            ? SetupResultAtmosphere(
                applying: phase is Applying,
                failed: phase is Failed,
                child: page,
              )
            : page,
      ),
    );
    // Keep Escape in the Review step when a touch dismisses the keyboard
    // without transferring focus to another control.
    if (_step == _SetupStep.review && DeviceProfile.of(context).isHandheld) {
      return FocusScope(
        autofocus: true,
        onKeyEvent: _navigationKey,
        child: scaffold,
      );
    }
    return Focus(
      // Route descendant Back keys without becoming a directional focus target.
      canRequestFocus: false,
      onKeyEvent: _navigationKey,
      child: scaffold,
    );
  }

  // Desktop Review places its own header, which a short window scrolls.
  bool get _desktopReview =>
      _step == _SetupStep.review &&
      !_isTv &&
      !DeviceProfile.of(context).isHandheld;

  // Keep the active step mounted when the handheld composition changes.
  Widget _stage({HandheldPageBar? reviewBar}) => KeyedSubtree(
    key: _stageKey,
    child: KeyedSubtree(
      key: const ValueKey('channel-setup-stage'),
      child: switch (_step) {
        _SetupStep.libraries => _libraryStep(),
        _SetupStep.configure => _configureStep(),
        _SetupStep.review => _reviewStep(reviewBar),
        _SetupStep.result => _resultStep(),
      },
    ),
  );

  Widget _stackedPage() {
    final (title, backLabel) = switch (_step) {
      _SetupStep.libraries => ('Choose libraries', 'Cancel setup'),
      _SetupStep.configure => ('Shape your lineup', 'Back to libraries'),
      _SetupStep.review => (
        _firstSetup ? 'Review your first lineup' : 'Review your lineup',
        'Back to configure',
      ),
      _SetupStep.result => throw StateError('Results use the existing page'),
    };
    final libraries = _step == _SetupStep.libraries;
    final controller = widget.controller;
    final canCancel =
        controller.channelSetupCanCancel &&
        controller.canSwitchServer &&
        !_committingLibraries &&
        controller.libraryScanStatus != LibraryScanStatus.scanning;
    final bar = HandheldPageBar(
      reserveBack: true,
      showBack: !libraries || controller.channelSetupCanCancel,
      title: title,
      actions: [if (_step == _SetupStep.review) _reviewSearchAction()],
      onBack: !libraries || canCancel ? handleBack : null,
      backTooltip: backLabel,
      backIcon: libraries ? Icons.close : Icons.arrow_back,
    );
    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          // The shared bars apply their own gutter.
          constraints: const BoxConstraints(
            maxWidth: handheldMaxContent + 2 * handheldGutter,
          ),
          child: _step == _SetupStep.review
              ? _stage(reviewBar: bar)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    bar,
                    HandheldStepProgress(
                      step: _step.index + 1,
                      label: libraries ? 'Libraries' : 'Configure',
                    ),
                    if (_error != null && !libraries)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          handheldGutter,
                          0,
                          handheldGutter,
                          12,
                        ),
                        child: LineupNotice(message: _error!),
                      ),
                    Expanded(child: _stage()),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _reviewSearchAction() {
    void open() => _reviewKey.currentState?.openSearch();
    return LineupTouchTarget.icon(
      IconButton(
        tooltip: 'Search channels',
        focusNode: _reviewSearchButton,
        icon: const Icon(Icons.search),
        onPressed: open,
      ),
    );
  }

  Widget _header() {
    if (_step == _SetupStep.configure) return _configurationHeader();
    if (_step == _SetupStep.review) {
      return _configurationHeader(
        titleText: 'Review channels',
        action: DeviceProfile.of(context).isHandheld
            ? _reviewSearchAction()
            : null,
        subtitleText: _firstSetup
            ? 'Check your channels before creating your lineup.'
            : 'Check what changes and what stays.',
      );
    }
    return const SizedBox.shrink();
  }

  Widget _setupSteps() {
    final roles = LineupTheme.of(context);
    final complete = _phase is Completed;
    final visibleStep = _step == _SetupStep.result ? _SetupStep.review : _step;
    return Wrap(
      key: const ValueKey('channel-setup-steps'),
      alignment: WrapAlignment.end,
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final (index, label) in [
          (_SetupStep.libraries, 'Libraries'),
          (_SetupStep.configure, 'Channels'),
          (_SetupStep.review, 'Review'),
        ])
          Text(
            '${complete || index.index < visibleStep.index ? "✓" : index.index + 1} $label',
            style: LineupTypography.body.copyWith(
              color: complete || index == visibleStep
                  ? roles.primaryText
                  : roles.secondaryText,
              fontWeight: complete || index == visibleStep
                  ? FontWeight.w600
                  : FontWeight.w400,
            ),
          ),
      ],
    );
  }

  Widget _configurationHeader({
    String titleText = 'Choose channels',
    String? subtitleText,
    Widget? action,
  }) {
    final title = Semantics(
      header: true,
      child: Text(
        titleText,
        style: LineupTypography.pageTitle.copyWith(
          color: LineupTheme.of(context).primaryText,
        ),
      ),
    );
    return Column(
      key: const ValueKey('channel-setup-header'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (action == null)
          title
        else
          Row(
            children: [
              Expanded(child: title),
              action,
            ],
          ),
        if (subtitleText != '') ...[
          const SizedBox(height: 10),
          Text(
            subtitleText ??
                switch (_configurationSection) {
                  0 => 'Choose which kinds of channels Lineup builds from your libraries.',
                  1 => 'Choose how your generated channels will play.',
                  _ => 'Choose the size and balance of your generated lineup.',
                },
            style: LineupTypography.body.copyWith(
              height: 1.4,
              color: LineupTheme.of(context).secondaryText,
            ),
          ),
        ],
      ],
    );
  }

  Widget _libraryStep() => SetupLibraryStep(
    data: SetupLibraryData(
      libraries: widget.controller.libraries,
      libraryScanFacts: widget.controller.libraryScanFacts,
      libraryScanReadyIds: widget.controller.libraryScanReadyIds,
      libraryScanRetryIds: widget.controller.libraryScanRetryIds,
      libraryScanCommittableIds: widget.controller.libraryScanCommittableIds,
      unavailableCollectionLibraryIds:
          widget.controller.unavailableCollectionLibraryIds,
      failedPlaylistIds: widget.controller.failedPlaylistIds,
      libraryScanStatus: widget.controller.libraryScanStatus,
      playlistCatalogUnavailable: widget.controller.playlistCatalogUnavailable,
      busy: _librariesBusy,
      canSwitchServer:
          widget.controller.canSwitchServer && !_setupActionsBlocked,
      channelSetupCanCancel: widget.controller.channelSetupCanCancel,
      canCancelSetup:
          widget.controller.canSwitchServer && !_committingLibraries,
      error: widget.controller.error,
      profileCredentialRecoveryNotice:
          widget.controller.profileCredentialRecoveryNotice,
      collectionRecoveryByLibrary: Map.unmodifiable({
        for (final library in widget.controller.libraries)
          library.id: ?widget.controller.collectionScaleRecovery({library.id}),
      }),
      selectionCollectionRecovery: widget.controller.collectionScaleRecovery(
        _selectedLibraries,
      ),
      progress: LibraryScanProgress.fromController(widget.controller),
    ),
    onSwitchServer: () {
      if (!_setupActionsBlocked) widget.controller.showServers();
    },
    onCancelSetup: () {
      if (!_setupActionsBlocked) widget.controller.cancelChannelSetup();
    },
    onCancelScan: widget.controller.cancelLibraryScan,
    selectedLibraryIds: Set.unmodifiable(_selectedLibraries),
    error: _error ?? widget.controller.libraryScanLimitError,
    onScan: _scan,
    onCommit: (ready) async {
      if (!_setupActionsBlocked) await _commitLibraries(ready);
    },
    onToggleLibrary: (id) {
      if (_setupActionsBlocked) return;
      setState(() {
        if (!_selectedLibraries.remove(id)) _selectedLibraries.add(id);
      });
    },
    onToggleAll: (usableIds) {
      if (_setupActionsBlocked) return;
      setState(() {
        if (_selectedLibraries.containsAll(usableIds)) {
          _selectedLibraries.removeAll(usableIds);
        } else {
          _selectedLibraries.addAll(usableIds);
        }
      });
    },
    entryFocusNode: _libraryEntryFocus,
    onRequestLogout: widget.onRequestLogout,
  );

  Future<void> _scan({
    bool retryFailedOnly = false,
    Set<String>? retryLibraryIds,
    bool advanceWhenReady = true,
  }) async {
    if (_setupActionsBlocked) return;
    final startingStep = _step;
    setState(() {
      _error = null;
      _notice = null;
    });
    try {
      final ids = {
        ..._selectedLibraries,
        if (retryLibraryIds != null) ...widget.controller.libraryScanFacts.keys,
        ...?retryLibraryIds,
      };
      final settled = retryLibraryIds == null
          ? await widget.controller.scanLibraries(
              ids,
              retryFailedOnly: retryFailedOnly,
            )
          : await widget.controller.retryLibraryScan(ids, retryLibraryIds);
      if (_setupContinuationBlocked) return;
      if (!settled) {
        setState(() {});
        return;
      }
      final ready = widget.controller.libraryScanCommittableIds.intersection(
        _selectedLibraries,
      );
      if (advanceWhenReady &&
          _step == startingStep &&
          ready.isNotEmpty &&
          ready.length == _selectedLibraries.length &&
          widget.controller.libraryScanStatus == LibraryScanStatus.complete &&
          widget.controller.error == null) {
        await _commitLibraries(ready);
      } else {
        setState(() {});
      }
    } catch (error) {
      if (!_setupContinuationBlocked) {
        setState(
          () => _error = safeFormError(error, 'The library scan failed.'),
        );
      }
    }
  }

  Future<void> _commitLibraries(Set<String> ready) async {
    if (_committingLibraries || _setupContinuationBlocked) return;
    final startingStep = _step;
    final revision = ++_libraryCommitRevision;
    setState(() => _committingLibraries = true);
    try {
      final saved = await widget.controller.commitLibraryScan(ready);
      if (_setupContinuationBlocked) return;
      if (!saved) {
        setState(() => _error = 'The ready libraries could not be saved.');
        return;
      }
      setState(() {
        _selectedLibraries
          ..clear()
          ..addAll(ready);
        if (_step == startingStep) _step = _SetupStep.configure;
        _error = null;
      });
    } catch (error) {
      if (!_setupContinuationBlocked) {
        setState(
          () => _error = safeFormError(
            error,
            'The ready libraries could not be saved.',
          ),
        );
      }
    } finally {
      if (mounted && revision == _libraryCommitRevision) {
        _committingLibraries = false;
      }
    }
  }

  Widget _configureStep() {
    _buildProposals();
    final existing = widget.controller.channels;
    final allocation = _projection.configure(
      existing: existing,
      options: _allocationOptions(_mode),
      order: _channelOrder,
      reorderExisting: _channelOrder != widget.controller.channelOrder,
    );
    final canSavePreference =
        existing.isNotEmpty &&
        (_mode != ChannelBuildMode.replace ||
            existing.any((channel) => channel.builderKey == null)) &&
        _channelOrder != widget.controller.channelOrder;
    return SetupConfigureStep(
      allocation: freezeSetupAllocation(allocation),
      section: _configurationSection,
      onSectionChanged: (section) =>
          setState(() => _configurationSection = section),
      onBack: _backToLibraries,
      onReview: _prepareReview,
      orderChanged: canSavePreference,
      hasConfirmedMissingSources:
          _mode == ChannelBuildMode.merge &&
          allocation.unmatchedGenerated.any(
            widget.controller.isGeneratedSourceConfirmedGone,
          ),
      configuration: SetupConfiguration(
        strategies: _strategies,
        grouped: _grouped,
        sourceOrder: _sourceOrder,
        channelOrder: _channelOrder,
        playback: _playback,
        blockSize: _blockSize,
        includeSpecials: _includeSpecials,
        extras: _extras,
        alternateCopies: _alternateCopies,
        variantMode: _variantMode,
        variantBlockSize: _variantBlockSize,
        maximum: _maximum,
        minimum: _minimum,
      ),
      hasPlaylists: widget.controller.playableInventory.playlists.any(
        (playlist) => playlist.items.any((item) => item.isPlayable),
      ),
      selectedLibraryCount: _selectedLibraries.length,
      disabledEligibility: Map.unmodifiable({
        for (final strategy in BuilderStrategy.values)
          if (_configurationSection == 0 && !_strategies.contains(strategy))
            strategy: _projection.disabledEligibility(strategy),
      }),
      eligibleAlternateGrouping: Set.unmodifiable({
        for (final strategy in BuilderStrategy.values)
          if (_configurationSection == 0 &&
              _projection.hasEligibleAlternateGrouping(strategy))
            strategy,
      }),
      discoveryFailures: Map.unmodifiable({
        for (final strategy in BuilderStrategy.values)
          strategy: ?_discoveryFailure(strategy),
      }),
      collectionRecovery: widget.controller.collectionScaleRecovery(
        _selectedLibraries,
      ),
      retryingDiscovery: _discoveryRetry,
      busy: widget.controller.busy,
      notice: _notice,
      onSourceEnabledChanged: (strategy, enabled) => setState(() {
        enabled ? _strategies.add(strategy) : _strategies.remove(strategy);
      }),
      onGroupingChanged: (strategy, grouped) => setState(() {
        grouped ? _grouped.add(strategy) : _grouped.remove(strategy);
      }),
      onRetryDiscovery: _retryDiscovery,
      onPlaybackChanged: _setPlaybackMode,
      onExtrasChanged: (value) => setState(() {
        _extras = value;
        _clearIncludeSpecialsIfUnused();
      }),
      onVariantModeChanged: (value) => setState(() {
        _variantMode = value;
        _clearDuplicateVariant();
        _clearIncludeSpecialsIfUnused();
      }),
      onAlternateCopiesChanged: (value) =>
          setState(() => _alternateCopies = value),
      onIncludeSpecialsChanged: (value) =>
          setState(() => _includeSpecials = value),
      onBlockSizeChanged: (main, value) => setState(() {
        if (main) {
          _blockSize = value;
        } else {
          _variantBlockSize = value;
        }
        _clearDuplicateVariant();
      }),
      onMaximumChanged: (value) => setState(() => _maximum = value),
      onMinimumChanged: (value) => setState(() => _minimum = value),
      onChannelOrderChanged: (order) => setState(() => _channelOrder = order),
      onSourceOrderChanged: (order) => setState(() {
        _sourceOrder
          ..clear()
          ..addAll(order);
      }),
    );
  }

  String? _discoveryFailure(BuilderStrategy strategy) {
    final controller = widget.controller;
    if (strategy == BuilderStrategy.playlists) {
      if (controller.playlistCatalogUnavailable) {
        return 'Playlists unavailable';
      }
      final count = controller.failedPlaylistIds.length;
      if (count > 0) {
        return '$count ${count == 1 ? 'playlist' : 'playlists'} unavailable';
      }
    }
    if (strategy == BuilderStrategy.collections) {
      final scaleCount = _selectedLibraries
          .where((id) => controller.collectionScaleRecovery({id}) != null)
          .length;
      final unavailable = controller.unavailableCollectionLibraryIds
          .intersection(_selectedLibraries)
          .length;
      final failed = _selectedLibraries.fold<int>(
        0,
        (count, id) =>
            count + (controller.failedCollectionTitles[id]?.length ?? 0),
      );
      if (scaleCount > 0) {
        final transient = unavailable - scaleCount;
        return [
          'Collection limit exceeded in $scaleCount ${scaleCount == 1 ? 'library' : 'libraries'}',
          if (transient > 0)
            'collections unavailable in $transient other ${transient == 1 ? 'library' : 'libraries'}',
          if (failed > 0)
            '$failed ${failed == 1 ? 'collection' : 'collections'} unavailable',
        ].join(' · ');
      }
      if (unavailable > 0) {
        return 'Collections unavailable in $unavailable ${unavailable == 1 ? 'library' : 'libraries'}${failed > 0 ? ' · $failed ${failed == 1 ? 'collection' : 'collections'} unavailable' : ''}';
      }
      if (failed > 0) {
        return '$failed ${failed == 1 ? 'collection' : 'collections'} unavailable';
      }
    }
    return null;
  }

  Future<void> _retryDiscovery(BuilderStrategy strategy) async {
    final controller = widget.controller;
    final ids = strategy == BuilderStrategy.collections
        ? _selectedLibraries
              .where(
                (id) =>
                    controller.unavailableCollectionLibraryIds.contains(id) ||
                    (controller.failedCollectionTitles[id]?.isNotEmpty ??
                        false),
              )
              .toSet()
        : Set<String>.of(_selectedLibraries);
    setState(() => _discoveryRetry = true);
    await _scan(retryLibraryIds: ids);
    if (mounted) setState(() => _discoveryRetry = false);
  }

  void _setPlaybackMode(PlaybackMode mode) {
    if (mode == _playback) return;
    setState(() {
      _playback = mode;
      _notice = null;
      final enteringInOrder = mode == PlaybackMode.sequential;
      final removedAlternateSchedules = enteringInOrder && _alternateCopies > 0;
      if (removedAlternateSchedules) _alternateCopies = 0;
      _clearDuplicateVariant();
      if (removedAlternateSchedules && _notice == null) {
        _notice = 'Alternate schedules aren’t available with In order.';
      }
      _clearIncludeSpecialsIfUnused();
    });
  }

  void _clearIncludeSpecialsIfUnused() {
    final hasBlockOutput =
        _playback == PlaybackMode.block ||
        (_extras && _variantMode == PlaybackMode.block);
    if (!hasBlockOutput) _includeSpecials = false;
  }

  void _clearDuplicateVariant() {
    final duplicate =
        _variantMode == _playback &&
        (_variantMode != PlaybackMode.block || _variantBlockSize == _blockSize);
    if (!duplicate) return;
    final removed = _variantMode;
    _variantMode = null;
    _notice = removed == PlaybackMode.sequential
        ? 'Extra In order version removed—it now matches your main playback order.'
        : 'The duplicate extra version was removed because it matches your main playback order.';
  }

  void _prepareReview() {
    if (_discoveryRetry || _committingLibraries || widget.controller.busy) {
      return;
    }
    final base = widget.controller.channels;
    final review = _allocateReview(
      base,
      mode: _mode,
      anchor: DateTime.now().toUtc(),
    );
    if (base.isEmpty && review.finalChannels.isEmpty) return;
    setState(() {
      _phase = Reviewing(review, confirmed: false);
      _restoreReviewFilter = false;
      _error = null;
      _notice = null;
      _step = _SetupStep.review;
    });
  }

  Widget _reviewStep(HandheldPageBar? reviewBar) {
    final review = _review;
    if (review == null) return const SizedBox.shrink();
    final phase = _phase;
    final handheld = DeviceProfile.of(context).isHandheld;
    if (handheld) _reviewFilter = _reviewFilter.availableFor(review.counts);
    return SetupReviewStep(
      key: handheld ? _reviewKey : null,
      pageBar: reviewBar,
      header: _desktopReview
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                const SizedBox(height: 32),
                if (_error != null) ...[
                  LineupNotice(message: _error!),
                  const SizedBox(height: 12),
                ],
              ],
            )
          : null,
      error: handheld ? _error : null,
      searchButton: handheld ? _reviewSearchButton : null,
      review: review,
      notice: _notice,
      removalConfirmed: phase is Reviewing && phase.confirmed,
      sourceOrder: List.unmodifiable(_sourceOrder),
      sourceLabel: _reviewSourceLabel,
      channelSource: handheld
          ? null
          : (channel) =>
                channelSourceColumnLabel(channel, widget.controller.libraries),
      initialFilter: _reviewFilter,
      restoreInitialFilter: _restoreReviewFilter,
      initialSearch: _reviewSearch,
      onFilterChanged: (filter) => setState(() => _reviewFilter = filter),
      onSearchChanged: (search) => setState(() => _reviewSearch = search),
      isGeneratedSourceConfirmedGone:
          widget.controller.isGeneratedSourceConfirmedGone,
      onBack: handheld ? handleBack : _backToConfigure,
      onModeChanged: _changeReviewMode,
      onRemovalChanged: _changeReviewRemoval,
      onRemovalConfirmationChanged: (confirmed) => setState(() {
        final current = _review;
        if (current != null) {
          _phase = Reviewing(current, confirmed: confirmed);
        }
      }),
      orderChanged: _channelOrder != widget.controller.channelOrder,
      onApply: _applyReview,
      onViewLineup: _viewLineup,
    );
  }

  void _changeReviewMode(ChannelBuildMode mode) {
    final current = _review;
    if (current == null || current.mode == mode) return;
    setState(() {
      _mode = mode;
      _phase = Reviewing(
        current.withMode(mode, DateTime.now().toUtc()),
        confirmed: false,
      );
      _notice = 'Updating review…';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _changeReviewRemoval(String id, bool remove) {
    final current = _review;
    if (current == null) return;
    setState(() {
      _phase = Reviewing(current.withRemoval(id, remove), confirmed: false);
    });
  }

  String _reviewSourceLabel(ContentSource source) => switch (source) {
    PlaylistSource() => 'Playlist',
    LibrarySource(:final libraryId) =>
      widget.controller.libraries
              .where((library) => library.id == libraryId)
              .firstOrNull
              ?.title ??
          'Library',
    MixedSource() => 'Grouped libraries',
    ManualSource() => 'Custom',
  };

  Future<void> _applyReview() async {
    final phase = _phase;
    if (_step != _SetupStep.review || phase is! Reviewing) return;
    final review = phase.review;
    final confirmed = phase.confirmed;
    if (review.counts.removed > 0 && !confirmed) return;
    setState(() {
      _phase = Applying(review);
      _error = null;
      _step = _SetupStep.result;
    });
    try {
      final result = await widget.controller.applyReviewedChannelPlan(
        review.plan.channels,
        mode: review.mode,
        expectedBase: review.base,
        removeChannelIds: review.removeSourceIds,
        channelOrder: review.finalChannels.isEmpty ? null : _channelOrder,
        reviewedNumbers: review.reviewedNumbers,
      );
      if (!mounted) return;
      if (result == ChannelPlanApplyResult.stale) {
        final base = widget.controller.channels;
        setState(() {
          _restoreReviewFilter = false;
          _phase = Reviewing(
            _allocateReview(
              base,
              mode: review.mode,
              anchor: DateTime.now().toUtc(),
              previousRemovals: review.removeSourceIds,
            ),
            confirmed: false,
          );
          _notice = 'Your lineup changed. Review the updated changes before applying.';
          _step = _SetupStep.review;
        });
        return;
      }
      setState(() => _phase = Completed(review));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = safeFormError(error, 'The lineup could not be saved.');
        _phase = Failed(review, _error!, confirmed: confirmed);
      });
    }
  }

  Widget _resultStep() {
    final phase = _phase;
    if (phase == null) return const SizedBox.shrink();
    return SetupResultStep(
      phase: phase,
      totalChannels: widget.controller.channels.length,
      onBackToReview: () => _backToReview(phase),
      onViewLineup: _viewLineup,
      onAddCustom: _addCustom,
    );
  }

  void _viewLineup() {
    (widget.onViewLineup ?? widget.controller.completeChannelSetup)();
  }

  void _viewLineupFromBack() {
    if (_completionActionStarted) return;
    _completionActionStarted = true;
    _viewLineup();
  }

  void _addCustom() =>
      (widget.onAddCustomChannel ?? widget.controller.completeChannelSetup)();
}
