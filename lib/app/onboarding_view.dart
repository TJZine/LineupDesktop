import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../plex/plex_models.dart';
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/resolved_text_style.dart';
import '../ui/text_measure.dart';
import '../ui/lineup_canvas.dart';
import '../ui/lineup_unseen.dart';
import 'lineup_controller.dart';
import 'navigation_shortcuts.dart';
import 'plex_link_launcher.dart';
import 'setup_result_atmosphere.dart';

sealed class _ServerAttempt {
  const _ServerAttempt();

  String? get serverId => null;
  String? get message => null;
  bool get pending => false;
}

final class _NoServerAttempt extends _ServerAttempt {
  const _NoServerAttempt();
}

final class _PendingServerAttempt extends _ServerAttempt {
  const _PendingServerAttempt(this.serverId);

  @override
  final String serverId;

  @override
  bool get pending => true;
}

final class _FailedServerAttempt extends _ServerAttempt {
  const _FailedServerAttempt(this.serverId, this.message);

  @override
  final String serverId;

  @override
  final String message;
}

final class _GeneralServerAttemptFailure extends _ServerAttempt {
  const _GeneralServerAttemptFailure(this.message);

  @override
  final String message;
}

class UpstreamOnboardingView extends StatefulWidget {
  const UpstreamOnboardingView({
    required this.controller,
    required this.onLogout,
    required this.onSelectProfile,
    required this.onSelectServer,
    this.authorizationTransitionPending = false,
    this.authorizationStopPending = false,
    this.authorizationTransitionError,
    this.onRequestLogout,
    this.openBrowser = openPlexLink,
    this.accountOrigin = false,
    this.onOpenMenu,
    this.onOpenSettings,
    this.menuFocusNode,
    super.key,
  });

  final LineupController controller;
  final Future<bool> Function(PlexHomeUser user, {String? pin}) onSelectProfile;
  final Future<bool> Function(PlexServer server) onSelectServer;
  final bool authorizationTransitionPending;
  final bool authorizationStopPending;
  // Submission can finish before the shell rebuilds with the latest error.
  final String? Function()? authorizationTransitionError;
  final Future<void> Function() onLogout;
  final Future<void> Function()? onRequestLogout;
  final Future<void> Function() openBrowser;
  final bool accountOrigin;
  final LineupMenuCallback? onOpenMenu;
  final VoidCallback? onOpenSettings;
  final FocusNode? menuFocusNode;

  @override
  State<UpstreamOnboardingView> createState() => UpstreamOnboardingViewState();
}

class UpstreamOnboardingViewState extends State<UpstreamOnboardingView>
    with WidgetsBindingObserver {
  bool get _actionsBusy =>
      widget.controller.busy || widget.authorizationTransitionPending;
  String? get _selectionError =>
      widget.authorizationTransitionError?.call() ?? widget.controller.error;

  Timer? _clock;
  final _navigationFocus = FocusNode(debugLabel: 'Onboarding navigation');
  final _linkActionFocus = FocusNode(debugLabel: 'Retry secure cancellation');
  final _settingsFocus = FocusNode(debugLabel: 'Onboarding Settings');
  final _profileCancelFocus = FocusNode(debugLabel: 'Cancel profile selection');
  final _serverCancelFocus = FocusNode(debugLabel: 'Cancel server selection');
  final _firstServerFocus = FocusNode(debugLabel: 'First server action');
  bool _serverEntryFocused = false;
  final _profileReturnFocus = FocusNode(debugLabel: 'Return to profiles');
  final _profilePinKey = GlobalKey<_ProfilePinStepState>();
  late bool _linkingStopped;
  late bool _wasLinking;
  late bool _busy;

  /// The code last shown, for the space it takes once the controller drops it.
  /// It is never shown, spoken or copied again.
  String? _sizingCode;

  /// The problem last shown, which a retried cancellation clears at its start.
  String? _lastLinkProblem;

  /// Counts failed cancellations. Android announces a live region only when its
  /// label changes, so the same problem needs a new one to be heard again.
  int _failedCancellations = 0;

  Widget _linkProblem(String message, TextStyle? style) => KeyedSubtree(
    key: ValueKey(_failedCancellations),
    child: Semantics(
      key: const ValueKey('linking-message-slot'),
      container: _isHandheld,
      liveRegion: true,
      child: Text(message, style: style),
    ),
  );

  void _rememberLink() {
    final controller = widget.controller;
    if (!_isHandheld || controller.stage != SetupStage.linking) {
      _sizingCode = null;
      _lastLinkProblem = null;
      return;
    }
    _sizingCode = controller.activePin?.code ?? _sizingCode;
    _lastLinkProblem =
        controller.linkProblem ??
        (_retryingCancellation ? _lastLinkProblem : null);
  }

  /// Phones and tablets keep the page and its problem until a retry has a
  /// result.
  bool get _retryingCancellation =>
      _isHandheld &&
      widget.controller.busy &&
      widget.controller.secureCancellationRequired;

  PlexPin? _browserPin;
  bool get _openingBrowser =>
      _browserPin != null &&
      identical(_browserPin, widget.controller.activePin);
  ({PlexPin pin, ScaffoldMessengerState messenger, Object token})?
  _linkFeedback;
  _ServerAttempt _serverAttempt = const _NoServerAttempt();
  Object? _serverRefresh;
  int _serverAttemptRevision = 0;
  PlexHomeUser? _pinUser;
  int? _pinContentGeneration;
  String? _invokedProfileId;
  bool _profileGridHasFocus = false;
  bool _pulse = true;
  FocusNode? _lastControlFocus;
  bool _focusRecoveryScheduled = false;
  var _isTv = false;
  var _isHandheld = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final profile = DeviceProfile.of(context);
    _isTv = profile.isTv;
    _isHandheld = profile.isHandheld;
    _rememberLink();
  }

  void _recoverAndroidFocus() {
    if (!_isTv || !mounted) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null &&
        primary != _navigationFocus &&
        primary.ancestors.contains(_navigationFocus)) {
      _lastControlFocus = primary;
      return;
    }
    if (_focusRecoveryScheduled) return;
    _focusRecoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRecoveryScheduled = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final current = FocusManager.instance.primaryFocus;
      final stranded =
          current == null ||
          current == _navigationFocus ||
          (current is FocusScopeNode &&
              _navigationFocus.ancestors.contains(current));
      if (!stranded) return;
      final previous = _lastControlFocus;
      final target =
          previous != null &&
              previous.context?.mounted == true &&
              previous.canRequestFocus &&
              previous.ancestors.contains(_navigationFocus)
          ? previous
          : _navigationFocus.descendants
                .where((node) => node.canRequestFocus && !node.skipTraversal)
                .firstOrNull;
      target?.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _recoverAndroidFocus();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_recoverAndroidFocus);
    _linkingStopped = _isLinkingStopped(widget.controller);
    _wasLinking = widget.controller.stage == SetupStage.linking;
    _busy = widget.controller.busy;
    widget.controller.addListener(_controllerChanged);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.controller.stage == SetupStage.linking) {
        setState(() => _pulse = !_pulse);
      }
    });
  }

  @override
  void didUpdateWidget(UpstreamOnboardingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_controllerChanged);
    _serverRefresh = null;
    _serverEntryFocused = false;
    _linkingStopped = _isLinkingStopped(widget.controller);
    _wasLinking = widget.controller.stage == SetupStage.linking;
    _busy = widget.controller.busy;
    _sizingCode = null;
    _lastLinkProblem = null;
    _rememberLink();
    widget.controller.addListener(_controllerChanged);
  }

  void _controllerChanged() {
    if (!mounted) return;
    _retireLinkFeedback();
    final controller = widget.controller;
    final nextBusy = controller.busy;
    final nextLinkingStopped = _isLinkingStopped(controller);
    final retryNeedsFocus = !_linkingStopped && nextLinkingStopped;
    final linkNeedsFocus =
        _isTv &&
        !_wasLinking &&
        controller.stage == SetupStage.linking &&
        controller.pinUsable;
    final becameBusy = !_busy && nextBusy;
    final acceptedPinOnProfiles =
        _isTv &&
        _pinUser != null &&
        controller.stage == SetupStage.profiles &&
        _pinContentGeneration != controller.contentGeneration;
    setState(() {
      if (_isHandheld &&
          _busy &&
          !nextBusy &&
          controller.secureCancellationRequired) {
        _failedCancellations++;
      }
      _rememberLink();
      _linkingStopped = nextLinkingStopped;
      _wasLinking = controller.stage == SetupStage.linking;
      _busy = nextBusy;
      if (controller.stage != SetupStage.profiles ||
          _pinContentGeneration != controller.contentGeneration) {
        _pinUser = null;
      }
      if (controller.stage != SetupStage.servers) _serverEntryFocused = false;
    });
    if (retryNeedsFocus ||
        linkNeedsFocus ||
        becameBusy ||
        acceptedPinOnProfiles) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.controller != controller) return;
        if (linkNeedsFocus &&
            (controller.stage != SetupStage.linking || !controller.pinUsable)) {
          return;
        }
        final target = retryNeedsFocus || linkNeedsFocus
            ? _linkActionFocus
            : acceptedPinOnProfiles &&
                  controller.stage == SetupStage.profiles &&
                  _actionsBusy
            ? _settingsFocus
            : _busyCancelFocus;
        if (target != null &&
            target.context?.mounted == true &&
            target.canRequestFocus) {
          target.requestFocus();
        }
      });
    }
  }

  FocusNode? get _busyCancelFocus {
    final controller = widget.controller;
    if (!controller.busy || widget.authorizationStopPending) return null;
    return switch (controller.stage) {
      SetupStage.profiles
          when _pinUser == null && controller.profileSelectionCanCancel =>
        _profileCancelFocus,
      SetupStage.servers
          when _serverAttempt.pending &&
              controller.serverSelectionCanCancel &&
              controller.canSwitchServer =>
        _serverCancelFocus,
      _ => null,
    };
  }

  static bool _isLinkingStopped(LineupController controller) =>
      controller.stage == SetupStage.linking &&
      controller.error != null &&
      (controller.activePin == null || controller.secureCancellationRequired);

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_recoverAndroidFocus);
    _clock?.cancel();
    _navigationFocus.dispose();
    _linkActionFocus.dispose();
    _settingsFocus.dispose();
    _profileCancelFocus.dispose();
    _serverCancelFocus.dispose();
    _firstServerFocus.dispose();
    _profileReturnFocus.dispose();
    super.dispose();
  }

  void _returnFromPin() {
    if (_pinUser == null) return;
    setState(() => _pinUser = null);
    if (!DeviceProfile.of(context).isTv &&
        widget.accountOrigin &&
        widget.controller.profileSelectionCanCancel &&
        widget.controller.profileSelectionOriginStage == SetupStage.ready) {
      widget.controller.cancelProfileSelection();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _profileReturnFocus.canRequestFocus) {
        _profileReturnFocus.requestFocus();
      }
    });
  }

  /// Claims one contextual Back press for the active onboarding owner.
  ///
  /// A false result is deliberately side-effect-free: the shell may then
  /// classify this screen as a legitimate first-run root. Pending work and a
  /// temporarily unavailable child state are claimed so a press cannot race
  /// an asynchronous owner or fall through to task backgrounding.
  bool handleBack() {
    if (widget.authorizationStopPending) return true;
    final controller = widget.controller;
    if (_pinUser != null) {
      return _profilePinKey.currentState?.handleBack() ?? true;
    }

    switch (controller.stage) {
      case SetupStage.welcome:
        return _actionsBusy;
      case SetupStage.linking:
        if (_actionsBusy) return true;
        unawaited(controller.cancelLinking());
        return true;
      case SetupStage.profiles:
        if (controller.profileSelectionCanCancel) {
          controller.cancelProfileSelection();
          _focusNavigation();
          return true;
        }
        return _actionsBusy;
      case SetupStage.servers:
        if (!controller.canSwitchServer) return true;
        if (controller.serverSelectionCanCancel) {
          controller.cancelServerSelection();
          _focusNavigation();
          return true;
        }
        return _actionsBusy;
      case SetupStage.channelSetup || SetupStage.ready:
        return false;
    }
  }

  // Preserve the pre-NAV desktop PopScope/shortcut behavior. The shared TV
  // shell calls handleBack() directly; desktop has no new implicit linking or
  // root-exit policy in this leaf.
  void _handleBack() {
    if (widget.authorizationStopPending) return;
    if (_pinUser != null) {
      _profilePinKey.currentState?.handleBack();
      return;
    }
    final controller = widget.controller;
    if (controller.stage == SetupStage.profiles &&
        controller.profileSelectionCanCancel) {
      controller.cancelProfileSelection();
      _focusNavigation();
    } else if (controller.stage == SetupStage.servers &&
        controller.serverSelectionCanCancel) {
      controller.cancelServerSelection();
      _focusNavigation();
    }
  }

  bool _editableTextOwnsBackspace() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context?.widget is EditableText ||
        context?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _focusNavigation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _navigationFocus.canRequestFocus) {
        if (_isTv) {
          _navigationFocus.descendants
              .where((node) => node.canRequestFocus && !node.skipTraversal)
              .firstOrNull
              ?.requestFocus();
        } else {
          _navigationFocus.requestFocus();
        }
      }
    });
  }

  void _cancelProfileSelection() {
    if (widget.authorizationStopPending) return;
    widget.controller.cancelProfileSelection();
    _focusNavigation();
  }

  void _cancelServerSelection() {
    if (widget.authorizationStopPending) return;
    widget.controller.cancelServerSelection();
    _focusNavigation();
  }

  KeyEventResult _navigationKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace && _editableTextOwnsBackspace()) {
      return KeyEventResult.ignored;
    }
    final contextualBack =
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.backspace;
    if (!contextualBack) return KeyEventResult.ignored;
    if (_isTv) {
      return handleBack() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (_pinUser == null &&
        (widget.controller.profileSelectionCanCancel ||
            widget.controller.serverSelectionCanCancel)) {
      _handleBack();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final handheldPin =
        _pinUser != null && DeviceProfile.of(context).isHandheld;
    _scheduleServerEntryFocus();
    final stage = widget.controller.stage;
    final contentMaxWidth = switch (stage) {
      SetupStage.linking => math.max(
        1040.0,
        864 * MediaQuery.textScalerOf(context).scale(1),
      ),
      SetupStage.profiles || SetupStage.servers => 1040.0,
      _ => double.infinity,
    };
    return PopScope(
      canPop: AndroidBackScope.claims(context),
      onPopInvokedWithResult: (_, _) {
        if (!AndroidBackScope.claims(context)) _handleBack();
      },
      child: Focus(
        focusNode: _navigationFocus,
        skipTraversal: DeviceProfile.of(context).isTv,
        canRequestFocus: true,
        onKeyEvent: _navigationKey,
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            // Desktop keeps its existing shortcut path. TV routes these keys
            // through the leaf adapter above and the shared shell fallback.
            if (!DeviceProfile.of(context).isTv &&
                (!AndroidBackScope.claims(context) ||
                    _pinUser != null ||
                    widget.controller.profileSelectionCanCancel ||
                    widget.controller.serverSelectionCanCancel)) ...{
              const SingleActivator(LogicalKeyboardKey.escape): _handleBack,
              const SingleActivator(LogicalKeyboardKey.goBack): _handleBack,
              const SingleActivator(LogicalKeyboardKey.backspace): _handleBack,
            },
          },
          child: Scaffold(
            body: _background(
              child: SafeArea(
                child: Column(
                  children: [
                    if (contentMaxWidth.isFinite ||
                        widget.onOpenSettings != null)
                      LineupTopBar(
                        trailing: widget.onOpenSettings == null
                            ? null
                            : Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  focusNode: _settingsFocus,
                                  onPressed: widget.onOpenSettings,
                                  child: Text(
                                    'Settings',
                                    style: LineupTypography.tvLabelStyle(
                                      context,
                                    ),
                                  ),
                                ),
                              ),
                        menuKey: const ValueKey('onboarding-app-menu'),
                        onOpenMenu: widget.onOpenMenu,
                        menuFocusNode: widget.menuFocusNode,
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, page) {
                          final padding = EdgeInsets.symmetric(
                            horizontal: handheldPin ? 18 : 48,
                            vertical: 24,
                          );
                          final room = padding.deflateSize(page.biggest);
                          return Center(
                            child: SingleChildScrollView(
                              padding: padding,
                              child: ConstrainedBox(
                                key: const ValueKey('onboarding-content'),
                                constraints: BoxConstraints(
                                  maxWidth: contentMaxWidth,
                                ),
                                child: FocusTraversalGroup(
                                  policy: ReadingOrderTraversalPolicy(),
                                  child: AnimatedSwitcher(
                                    duration:
                                        widget.controller.settings.reduceMotion
                                        ? Duration.zero
                                        : const Duration(milliseconds: 180),
                                    child: _screen(
                                      key: ValueKey(widget.controller.stage),
                                      room: Size(
                                        math.min(room.width, contentMaxWidth),
                                        room.height,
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
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _background({required Widget child}) => ColoredBox(
    color: LineupTheme.of(context).deepBackground,
    child: widget.controller.stage == SetupStage.welcome
        ? SetupResultAtmosphere(applying: false, failed: false, child: child)
        : child,
  );

  Widget _screen({required Key key, required Size room}) {
    final controller = widget.controller;
    final content = _pinUser != null
        ? _profilePin(key: key)
        : switch (controller.stage) {
            SetupStage.welcome => _welcome(room),
            SetupStage.linking
                when widget.controller.activePin == null &&
                    _actionsBusy &&
                    !_retryingCancellation =>
              Center(
                child: Semantics(
                  liveRegion: true,
                  child: const Text('Connecting to Plex…'),
                ),
              ),
            SetupStage.linking => Builder(builder: _linking),
            SetupStage.profiles => _profiles(),
            SetupStage.servers => _servers(),
            SetupStage.channelSetup ||
            SetupStage.ready => const SizedBox.shrink(),
          };
    return Theme(key: key, data: Theme.of(context), child: content);
  }

  Widget _welcome(Size room) {
    const title = 'Your Plex library, scheduled like television';
    const subtitle =
        'Link Plex once, choose who is watching, then tune Lineup to your server.';
    final enabled = !_actionsBusy;
    // The button comes first: a short window has no large logo, which the top
    // bar still shows small, and then a title in the size of other pages and
    // less space above the button.
    var showLogo = true;
    var tight = false;
    if (_isHandheld) {
      double height(String text, TextStyle style) => TextMeasure.size(
        text: text,
        style: resolvedTextStyle(context, style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        maxWidth: room.width,
      ).height;
      final button = math.max(
        56.0,
        height('Sign in to Plex', LineupTypography.control) + 16,
      );
      final needed =
          height(title, LineupTypography.pageTitle) +
          _HeroContent.titleGap +
          height(subtitle, LineupTypography.body) +
          _HeroContent.childGap +
          button;
      tight = needed > room.height;
      showLogo =
          needed + _welcomeLogoHeight + _HeroContent.leadingGap <= room.height;
    }
    return _HeroContent(
      title: title,
      subtitle: subtitle,
      titleStyle: tight ? LineupTypography.title(26, 90, height: 1.12) : null,
      compact: tight,
      leading: showLogo
          ? Image.asset(
              'assets/branding/lineup-logo-mark.png',
              height: _welcomeLogoHeight,
            )
          : null,
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              autofocus: enabled,
              onPressed: enabled ? widget.controller.startLinking : null,
              icon: const Icon(Icons.link),
              label: Text(
                'Sign in to Plex',
                style: LineupTypography.tvLabelStyle(context),
              ),
            ),
            _onboardingFeedback(const ValueKey('welcome-feedback-slot')),
          ],
        ),
      ),
    );
  }

  static const _welcomeLogoHeight = 120.0;

  bool get _usableLink {
    return widget.controller.pinUsable;
  }

  bool get _phoneDisplay {
    if (!DeviceProfile.of(context).isHandheld) return false;
    final display = View.of(context).display;
    return (display.size / display.devicePixelRatio).shortestSide < 600;
  }

  static const _copyFailure =
      'Couldn’t copy the code. Enter the code shown here.';

  Future<bool> _writeCode(PlexPin pin) async {
    try {
      await Clipboard.setData(ClipboardData(text: pin.code));
      return true;
    } catch (_) {
      return false;
    }
  }

  // Cancellation keeps the PIN until credential cleanup and Plex both finish.
  bool get _cancellingLink => _isHandheld && widget.controller.busy;

  bool _canUseLink(PlexPin pin) =>
      mounted &&
      widget.controller.stage == SetupStage.linking &&
      identical(widget.controller.activePin, pin) &&
      _usableLink &&
      !_cancellingLink &&
      widget.controller.error == null;

  Future<void> _openBrowser() async {
    if (!_usableLink || _openingBrowser || _cancellingLink) return;
    final pin = widget.controller.activePin!;
    final phone = _phoneDisplay;
    setState(() => _browserPin = pin);
    var copyFailed = false;
    try {
      if (phone) {
        copyFailed = !await _writeCode(pin);
        if (!_canUseLink(pin)) return;
        if (copyFailed) _showLinkFeedback(pin, _copyFailure);
      }
      try {
        await widget.openBrowser();
      } catch (_) {
        if (mounted &&
            (_isHandheld
                ? _canUseLink(pin)
                : identical(widget.controller.activePin, pin))) {
          _showLinkFeedback(
            pin,
            phone
                ? "Couldn't open your browser. Copy the code, then visit plex.tv/link on any device."
                : 'Couldn’t open your browser. Scan the QR code or visit plex.tv/link and enter the code.',
            queue: copyFailed,
          );
        }
      }
    } finally {
      if (mounted && identical(_browserPin, pin)) {
        setState(() => _browserPin = null);
      }
    }
  }

  Future<void> _copyCode() async {
    if (!_usableLink || _cancellingLink) return;
    final pin = widget.controller.activePin!;
    final copied = await _writeCode(pin);
    if (!mounted || !identical(widget.controller.activePin, pin)) return;
    if (_isHandheld && !_canUseLink(pin)) return;
    _showLinkFeedback(pin, copied ? 'Code copied' : _copyFailure);
  }

  void _showLinkFeedback(PlexPin pin, String message, {bool queue = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    if (!queue) messenger.hideCurrentSnackBar();
    final token = Object();
    _linkFeedback = (pin: pin, messenger: messenger, token: token);
    unawaited(
      messenger
          .showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Semantics(liveRegion: true, child: Text(message)),
            ),
          )
          .closed
          .whenComplete(() {
            if (identical(_linkFeedback?.token, token)) _linkFeedback = null;
          }),
    );
  }

  // Both messages can still be waiting when their sign-in attempt ends.
  void _retireLinkFeedback() {
    final feedback = _linkFeedback;
    if (feedback == null || !_isHandheld || _canUseLink(feedback.pin)) return;
    _linkFeedback = null;
    if (feedback.messenger.mounted) feedback.messenger.clearSnackBars();
  }

  Widget _linking(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _linkingContent(context, constraints.maxWidth),
  );

  Widget _linkingContent(BuildContext context, double contentWidth) {
    final controller = widget.controller;
    final pin = controller.activePin;
    final isPhone = _phoneDisplay;
    final isTv = DeviceProfile.of(context).isTv;
    final usable = _usableLink && controller.error == null;
    final expired =
        controller.pinExpired && !controller.secureCancellationRequired;
    final seconds = controller.pinRemaining.inSeconds.clamp(0, 3599);
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final roles = LineupTheme.of(context);
    const expiredMessage = 'That code expired before sign-in finished.';
    // The button alone asks for a new code. The slots below keep their size.
    final message = expired
        ? expiredMessage
        : controller.linkProblem ??
              (_retryingCancellation ? _lastLinkProblem : null);
    // Nothing is happening then, so the footer keeps only the status's room.
    final ended = message != null && !controller.secureCancellationRequired;
    final openLink = Semantics(
      label: isTv
          ? 'Open plex.tv/link in a browser on this TV, if available.'
          : null,
      button: true,
      child: FilledButton.icon(
        style: isPhone
            ? FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
              )
            : null,
        focusNode: isTv ? _linkActionFocus : null,
        onPressed: _openingBrowser || _cancellingLink ? null : _openBrowser,
        icon: const Icon(Icons.open_in_browser),
        label: Text(
          isTv
              ? 'Open on this TV'
              : isPhone
              ? 'Copy code and open Plex'
              : 'Open browser',
          textAlign: isPhone ? TextAlign.center : null,
          style: LineupTypography.tvLabelStyle(context),
        ),
      ),
    );
    final action = usable
        ? openLink
        : FilledButton(
            focusNode: _linkActionFocus,
            autofocus: !controller.busy && controller.canRenewPin,
            onPressed: controller.busy || !controller.canRenewPin
                ? null
                : controller.secureCancellationRequired
                ? controller.cancelLinking
                : controller.startLinking,
            child: Text(
              controller.secureCancellationRequired
                  ? 'Retry secure cancellation'
                  : 'Get a new code',
            ),
          );
    if (isPhone ||
        LineupCanvas.compositionOf(context) == LineupComposition.handheld) {
      return _handheldLinking(
        context,
        contentWidth,
        action: action,
        openLink: openLink,
        hideQr: isPhone,
        usable: usable,
        expired: expired,
        message: message,
        ended: ended,
        time: time,
      );
    }
    final scaler = MediaQuery.textScalerOf(context);
    final stacked = contentWidth / scaler.scale(1) < 840;
    final panelWidth = stacked ? contentWidth : (contentWidth - 24) / 2;
    final innerWidth = math.max(1.0, panelWidth - 64);
    final bodyStyle = Theme.of(context).textTheme.bodyMedium!
        .copyWith(fontSize: 18, height: 1.45, color: roles.secondaryText);
    double textHeight(String text, TextStyle style) {
      return TextMeasure.size(
        text: text,
        style: style,
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxWidth: innerWidth,
      ).height;
    }

    final buttonStyle = Theme.of(context).textTheme.labelLarge!;
    double actionWidth(String label) =>
        TextPainter.computeWidth(
          text: TextSpan(text: label, style: buttonStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        ) +
        48;
    final buttonHeight = math.max(
      56.0,
      scaler.scale(buttonStyle.fontSize ?? 18) * 1.4 + 24,
    );
    final actionHeight =
        !isTv &&
            actionWidth('Open browser') + 28 + 12 + actionWidth('Copy code') >
                innerWidth
        ? buttonHeight * 2 + 8
        : buttonHeight;
    const freshCodePrompt = 'Request a fresh code to finish signing in.';
    final instructionHeight = textHeight(freshCodePrompt, bodyStyle);
    final codeHeight = math.max(
      scaler.scale(96) * 1.2,
      textHeight(expiredMessage, bodyStyle),
    );
    final panelHeight = math.max(
      420.0,
      64 +
          scaler.scale(20) * 1.4 +
          16 +
          instructionHeight +
          12 +
          codeHeight +
          32 +
          actionHeight,
    );
    final qrSize = math.min(232.0, innerWidth);
    Widget panel({
      required String label,
      required Widget child,
      required Key key,
    }) => Container(
      key: key,
      height: panelHeight,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: roles.primarySurface,
        border: Border.all(color: roles.subtleBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: bodyStyle.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          Expanded(child: child),
        ],
      ),
    );
    final phone = panel(
      key: const ValueKey('linking-phone-panel'),
      label: 'With your phone',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Semantics(
            key: const ValueKey('linking-qr-slot'),
            label: usable ? 'QR code for plex.tv/link' : 'QR code unavailable',
            image: true,
            excludeSemantics: true,
            child: Container(
              width: qrSize,
              height: qrSize,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: usable ? const Color(0xFFF3E8D2) : roles.elevatedSurface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: roles.subtleBorder),
              ),
              alignment: Alignment.center,
              child: usable
                  ? QrImageView(
                      data: 'https://plex.tv/link',
                      size: qrSize - 24,
                      padding: EdgeInsets.zero,
                      semanticsLabel: 'QR code for plex.tv/link',
                    )
                  : _isHandheld
                  ? HandheldWordText(
                      expired ? 'Code expired' : 'Unavailable',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: roles.mutedText),
                    )
                  : Text(
                      expired ? 'Code expired' : 'Unavailable',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: roles.mutedText),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: math.max(
              textHeight('Scan with your camera', bodyStyle),
              textHeight('Request a new code', bodyStyle),
            ),
            child: usable
                ? Text(
                    'Scan with your camera',
                    textAlign: TextAlign.center,
                    style: bodyStyle,
                  )
                : null,
          ),
        ],
      ),
    );
    final device = panel(
      key: const ValueKey('linking-device-panel'),
      label: 'On another device',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: instructionHeight,
            child: usable
                ? RichText(
                    textScaler: scaler,
                    text: TextSpan(
                      style: bodyStyle,
                      children: [
                        const TextSpan(text: 'Open '),
                        TextSpan(
                          text: 'plex.tv/link',
                          style: bodyStyle.copyWith(
                            color: roles.progressFill,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const TextSpan(text: ' and enter'),
                      ],
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 12),
          SizedBox(
            key: const ValueKey('linking-code-slot'),
            height: codeHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: message != null
                  ? _linkProblem(message, bodyStyle)
                  : pin == null || _retryingCancellation
                  ? const SizedBox.shrink()
                  : Semantics(
                      label: 'Plex link code ${pin.code.split('').join(' ')}',
                      excludeSemantics: true,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: SelectableText(
                          pin.code,
                          style: LineupTypography.pageTitle.copyWith(
                            fontSize: 96,
                            letterSpacing: 12,
                            color: roles.primaryText,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const Spacer(),
          SizedBox(
            key: const ValueKey('linking-action-slot'),
            height: actionHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  action,
                  if (!isTv && usable)
                    OutlinedButton(
                      onPressed: _copyCode,
                      child: const Text('Copy code'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Sign in to Plex',
          style: LineupTypography.pageTitle.copyWith(color: roles.primaryText),
        ),
        const SizedBox(height: 12),
        Text(
          'Use whichever is easier. Lineup continues by itself once you have signed in.',
          style: bodyStyle,
        ),
        const SizedBox(height: 32),
        if (stacked) ...[
          phone,
          const SizedBox(height: 24),
          device,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: phone),
              const SizedBox(width: 24),
              Expanded(child: device),
            ],
          ),
        const SizedBox(height: 24),
        SizedBox(
          key: const ValueKey('linking-footer'),
          height: math.max(56, scaler.scale(18) * 2.9),
          child: Row(
            children: [
              if (!ended) ...[
                _LinkStatusDot(
                  animated: usable && !controller.settings.reduceMotion,
                  phase: _pulse,
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: ended
                    ? const SizedBox.shrink()
                    : FactsText(
                        usable
                            ? 'Waiting for sign-in · the code expires in $time'
                            : 'Sign-in unavailable',
                        style: bodyStyle,
                      ),
              ),
              if (!controller.secureCancellationRequired)
                TextButton(
                  onPressed: controller.busy ? null : controller.cancelLinking,
                  child: Text(
                    'Cancel',
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _handheldLinking(
    BuildContext context,
    double contentWidth, {
    required Widget action,
    required Widget openLink,
    required bool hideQr,
    required bool usable,
    required bool expired,
    required String? message,
    required bool ended,
    required String time,
  }) {
    final controller = widget.controller;
    final pin = controller.activePin;
    final roles = LineupTheme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final narrow = contentWidth <= 720 || textScaler.scale(1) >= 1.6;
    final theme = Theme.of(context);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 18,
      height: 1.45,
    );
    double textHeight(String text, TextStyle? style, double width) {
      return TextMeasure.size(
        text: text,
        style: style ?? DefaultTextStyle.of(context).style,
        textDirection: Directionality.of(context),
        textScaler: textScaler,
        maxWidth: math.max(1, width),
      ).height;
    }

    const qrColumnWidth = 232.0;
    final deviceWidth = narrow || hideQr
        ? contentWidth
        : contentWidth - qrColumnWidth - 40;
    final instructionsHeight = math.max(
      textHeight(
        'Open plex.tv/link and enter this code.',
        bodyStyle,
        deviceWidth,
      ),
      textHeight(
        'Request a fresh code to finish signing in.',
        bodyStyle,
        deviceWidth,
      ),
    );
    final bodyLineHeight = textScaler.scale(18) * 1.45;
    final codeHeight = math.max(
      58.0,
      math.max(
        textScaler.scale(narrow ? 32 : 40) * 1.4,
        bodyLineHeight *
            (narrow
                ? 4
                : textScaler.scale(1) > 1
                ? 3
                : 2),
      ),
    );
    final captionHeight = math.max(
      28.0,
      math.max(
        textHeight(
          'Scan with your camera',
          theme.textTheme.bodyMedium,
          qrColumnWidth,
        ),
        textHeight(
          'Request a new code',
          theme.textTheme.bodyMedium,
          qrColumnWidth,
        ),
      ),
    );
    final cancelWidth = textScaler.scale(18) * 4 + 56;
    final footerHeight = math.max(
      56.0,
      textHeight(
        'Waiting for sign-in · the code expires in 3:59',
        bodyStyle,
        contentWidth - cancelWidth - 18,
      ),
    );
    // Without a QR code the slots take their contents' height. A code that no
    // longer works leaves the page where the working one had it, also after the
    // controller has dropped it.
    final hadCode = pin != null || message != null;
    Widget slot({
      required Widget? valid,
      required Widget? shown,
      AlignmentDirectional alignment = AlignmentDirectional.centerStart,
    }) => usable || !hideQr
        ? (usable ? valid : shown) ?? const SizedBox.shrink()
        : Stack(
            alignment: alignment,
            children: [
              if (valid != null && hadCode) LineupUnseen(child: valid),
              ?shown,
            ],
          );
    // Without a PIN this only sizes the slot. Plex codes have four characters.
    final codeText = pin?.code ?? _sizingCode ?? 'ABCD';
    final code = Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          label: 'Plex link code ${codeText.split('').join(' ')}',
          excludeSemantics: true,
          child: SelectableText(
            codeText,
            style: LineupTypography.time.copyWith(
              fontSize: narrow ? 32 : 40,
              letterSpacing: 6,
              fontWeight: FontWeight.w500,
              color: roles.primaryText,
            ),
          ),
        ),
        LineupCompactControls(
          child: OutlinedButton(
            style: hideQr
                ? OutlinedButton.styleFrom(
                    minimumSize: Size(
                      0,
                      LineupCanvas.minimumTouchExtentOf(context).ceilToDouble(),
                    ),
                  )
                : null,
            onPressed: usable && !_cancellingLink ? _copyCode : null,
            child: const Text('Copy code'),
          ),
        ),
      ],
    );
    final problem = message == null
        ? null
        : _linkProblem(
            message,
            bodyStyle?.copyWith(color: roles.secondaryText),
          );
    final qrSize = narrow ? 172.0 : 200.0;
    final qr = SizedBox(
      width: qrColumnWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Visibility(
            visible: usable,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 64, child: Divider(color: roles.subtleBorder)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text('or', style: TextStyle(color: roles.mutedText)),
                ),
                SizedBox(width: 64, child: Divider(color: roles.subtleBorder)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            key: const ValueKey('linking-qr-slot'),
            label: usable ? 'QR code for plex.tv/link' : 'QR code unavailable',
            image: true,
            excludeSemantics: true,
            child: Container(
              width: qrSize,
              height: qrSize,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF3E8D2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: roles.subtleBorder),
              ),
              alignment: Alignment.center,
              child: usable
                  ? QrImageView(
                      data: 'https://plex.tv/link',
                      size: qrSize - 24,
                      padding: EdgeInsets.zero,
                      semanticsLabel: 'QR code for plex.tv/link',
                    )
                  : HandheldWordText(
                      expired ? 'Code expired' : 'Unavailable',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFF2D241C)),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: captionHeight,
            child: Center(
              child: Text(
                usable ? 'Scan with your camera' : '',
                textAlign: TextAlign.center,
                style: TextStyle(color: roles.secondaryText),
              ),
            ),
          ),
        ],
      ),
    );
    final validStatus = 'Waiting for sign-in · the code expires in $time';
    final status = usable ? validStatus : 'Sign-in unavailable';
    final statusStyle = bodyStyle?.copyWith(color: roles.secondaryText);
    final instructions = RichText(
      textScaler: textScaler,
      text: TextSpan(
        style: bodyStyle,
        children: [
          const TextSpan(text: 'Open '),
          TextSpan(
            text: 'plex.tv/link',
            style: bodyStyle?.copyWith(
              color: roles.progressFill,
              fontWeight: FontWeight.w600,
            ),
          ),
          const TextSpan(text: ' and enter this code.'),
        ],
      ),
    );
    final deviceColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Sign in to Plex',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontSize: 44,
            height: 1.2,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        if (hideQr)
          // The problem stands in the middle of the space the instructions and
          // the code leave, so the space doesn't look like a missing line.
          Align(
            key: const ValueKey('linking-code-slot'),
            alignment: Alignment.centerLeft,
            child: slot(
              valid: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [instructions, const SizedBox(height: 20), code],
              ),
              shown: problem,
            ),
          )
        else ...[
          SizedBox(
            height: instructionsHeight,
            child: Align(
              alignment: Alignment.topLeft,
              child: usable ? instructions : null,
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            key: const ValueKey('linking-code-slot'),
            height: codeHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: usable ? code : problem,
            ),
          ),
        ],
        SizedBox(height: hideQr ? 12 : 8),
        ConstrainedBox(
          key: const ValueKey('linking-action-slot'),
          constraints: const BoxConstraints(minHeight: 56),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            // A shorter button begins where a wrapped one did.
            child: slot(
              valid: openLink,
              shown: action,
              alignment: AlignmentDirectional.topStart,
            ),
          ),
        ),
      ],
    );
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          hideQr
              ? deviceColumn
              : narrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [deviceColumn, const SizedBox(height: 24), qr],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: deviceColumn),
                    const SizedBox(width: 40),
                    qr,
                  ],
                ),
          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 12),
          SizedBox(
            key: const ValueKey('linking-footer'),
            height: hideQr ? null : footerHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (ended)
                  const SizedBox(width: _LinkStatusDot.size)
                else
                  _LinkStatusDot(
                    animated: usable && !controller.settings.reduceMotion,
                    phase: _pulse,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: hideQr
                      ? slot(
                          valid: HandheldWordText(
                            validStatus,
                            style: statusStyle,
                          ),
                          shown: ended
                              ? null
                              : HandheldWordText(status, style: statusStyle),
                        )
                      : ended
                      ? const SizedBox.shrink()
                      : FactsText(status, style: statusStyle),
                ),
                if (!controller.secureCancellationRequired)
                  TextButton(
                    style: hideQr
                        ? TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          )
                        : null,
                    onPressed: controller.busy
                        ? null
                        : controller.cancelLinking,
                    child: const Text('Cancel'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool _profileReturnTarget(int index) =>
      DeviceProfile.of(context).isTv &&
          widget.controller.profiles.any((p) => p.id == _invokedProfileId)
      ? widget.controller.profiles[index].id == _invokedProfileId
      : index == 0;

  Widget _profiles() => _HeroContent(
    title: "Who’s watching?",
    subtitle: 'Choose a Plex Home profile to continue.',
    compact: true,
    child: Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context)
                .scale(1)
                .clamp(1.0, 1.75);
            final availableWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 1080.0;
            final double gap = 16;
            final compact = DeviceProfile.of(context).isHandheld;
            final compactColumns =
                LineupCanvas.windowSizeOf(context).width < 600 ? 2 : 3;
            final itemWidth = compact
                ? math.min(
                    220.0,
                    (availableWidth - (compactColumns - 1) * gap) /
                        compactColumns,
                  )
                : 200 * textScale;
            final count = widget.controller.profiles.length;
            final targetColumns = count <= 3
                ? count.clamp(1, 3)
                : ((count + 1) ~/ 2).clamp(1, 5);
            final fittingColumns = ((availableWidth + gap) / (itemWidth + gap))
                .floor()
                .clamp(1, targetColumns);
            final columns = compact ? compactColumns : fittingColumns.toInt();
            final rows = <Widget>[];
            for (var start = 0; start < count; start += columns) {
              final rowCount = (count - start).clamp(0, columns).toInt();
              final double rowWidth =
                  ((rowCount * itemWidth) + ((rowCount - 1) * gap)).clamp(
                    0.0,
                    availableWidth,
                  );
              rows.add(
                Padding(
                  padding: EdgeInsets.only(top: start == 0 ? 0 : gap),
                  child: Center(
                    child: SizedBox(
                      width: rowWidth,
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (
                              var column = 0;
                              column < rowCount;
                              column++
                            ) ...[
                              if (column > 0) SizedBox(width: gap),
                              Expanded(
                                child: _ProfileCard(
                                  key: ValueKey(
                                    'profile-card-${widget.controller.profiles[start + column].id}',
                                  ),
                                  compactWidth: compact ? itemWidth : null,
                                  user: widget
                                      .controller
                                      .profiles[start + column],
                                  gridHasFocus: _profileGridHasFocus,
                                  active:
                                      widget
                                          .controller
                                          .profiles[start + column]
                                          .id ==
                                      widget.controller.profile?.id,
                                  autofocus:
                                      !_actionsBusy &&
                                      _profileReturnTarget(start + column),
                                  focusNode:
                                      _profileReturnTarget(start + column)
                                      ? _profileReturnFocus
                                      : null,
                                  onPressed: _actionsBusy
                                      ? null
                                      : () => _selectProfile(
                                          widget.controller.profiles[start +
                                              column],
                                        ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }
            return Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (focused) {
                if (DeviceProfile.of(context).isTv &&
                    _profileGridHasFocus != focused) {
                  setState(() => _profileGridHasFocus = focused);
                }
              },
              child: Center(child: Column(children: rows)),
            );
          },
        ),
        SizedBox(height: 28),
        TextButton(
          onPressed: _actionsBusy ? null : widget.onLogout,
          child: Text(
            'Sign out',
            style: LineupTypography.tvLabelStyle(context),
          ),
        ),
        if (widget.controller.profileSelectionCanCancel) ...[
          SizedBox(height: 12),
          TextButton(
            focusNode: _profileCancelFocus,
            onPressed: widget.authorizationStopPending
                ? null
                : _cancelProfileSelection,
            child: Text(
              widget.accountOrigin &&
                      widget.controller.profileSelectionOriginStage ==
                          SetupStage.ready
                  ? '‹ Settings · Account'
                  : 'Back',
            ),
          ),
        ],
        _onboardingFeedback(
          const ValueKey('profile-feedback-slot'),
          recoveryNotice: widget.controller.profileCredentialRecoveryNotice,
        ),
      ],
    ),
  );

  Widget _onboardingFeedback(Key key, {String? recoveryNotice}) {
    final message = _actionsBusy
        ? 'Working…'
        : _withRecoveryNotice(_selectionError, recoveryNotice);
    final roles = LineupTheme.of(context);
    if (message == null) return SizedBox.shrink(key: key);
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _actionsBusy
                ? roles.secondaryText
                : Theme.of(context).colorScheme.error,
            fontSize: 18,
          ),
        ),
      ),
    );
  }

  bool get _serverEntryCanFocus =>
      _isTv &&
      !_serverEntryFocused &&
      widget.controller.stage == SetupStage.servers &&
      widget.controller.servers.isNotEmpty &&
      !_actionsBusy &&
      !_serverAttempt.pending &&
      _serverRefresh == null;

  void _scheduleServerEntryFocus() {
    if (!_serverEntryCanFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_serverEntryCanFocus ||
          ModalRoute.of(context)?.isCurrent != true ||
          _firstServerFocus.context?.mounted != true ||
          !_firstServerFocus.canRequestFocus) {
        return;
      }
      _serverEntryFocused = true;
      _firstServerFocus.requestFocus();
    });
  }

  Widget _servers() => _HeroContent(
    title: 'Choose a server',
    subtitle: 'Select the Plex server you want to watch from.',
    centered: false,
    maxWidth: 1040,
    child: Column(
      children: [
        if (widget.controller.servers.isEmpty && !_actionsBusy)
          Builder(
            builder: (context) {
              final theme = Theme.of(context);
              return Theme(
                data: theme.copyWith(textTheme: theme.textTheme),
                child: DefaultTextStyle.merge(
                  style: DefaultTextStyle.of(context).style,
                  child: const LineupEmptyState(
                    icon: Icons.dns_outlined,
                    title: 'No servers found',
                    message: 'Make sure Plex Media Server is online and reachable, then retry discovery.',
                  ),
                ),
              );
            },
          ),
        for (final (index, server) in widget.controller.servers.indexed)
          Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: _ServerCard(
              server: server,
              autofocus: index == 0,
              focusNode: index == 0 ? _firstServerFocus : null,
              current: widget.controller.server?.id == server.id,
              connection: widget.controller.server?.id == server.id
                  ? widget.controller.connection
                  : null,
              unreachable: _unreachableServerId == server.id,
              onPressed:
                  _actionsBusy ||
                      (_serverAttempt.pending &&
                          _serverAttempt.serverId == server.id)
                  ? null
                  : widget.controller.server?.id == server.id &&
                        _unreachableServerId != server.id
                  ? () => _continueServer(server)
                  : () => _connectServer(server),
              previouslyUsed: widget.controller.savedServerId == server.id,
              pending:
                  _serverAttempt.pending &&
                  _serverAttempt.serverId == server.id,
              error: _serverAttempt.serverId == server.id
                  ? _serverAttempt.message
                  : null,
              profileCredentialRecoveryNotice:
                  widget.controller.profileCredentialRecoveryNotice,
            ),
          ),
        SizedBox(height: 12),
        _serverActions(
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.start,
            children: [
              OutlinedButton.icon(
                autofocus: !_actionsBusy && widget.controller.servers.isEmpty,
                // Keep remote focus on Refresh while its request is pending.
                // _refreshServers ignores repeated activation while busy.
                onPressed: !_actionsBusy || (_isTv && _serverRefresh != null)
                    ? _refreshServers
                    : null,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh servers'),
              ),
              if (widget.controller.profiles.length > 1)
                OutlinedButton.icon(
                  onPressed: _actionsBusy ? null : _showProfiles,
                  icon: const Icon(Icons.switch_account),
                  label: const Text('Switch profile'),
                ),
              if (widget.controller.serverSelectionCanCancel)
                TextButton(
                  focusNode: _serverCancelFocus,
                  onPressed: widget.authorizationStopPending
                      ? null
                      : _cancelServerSelection,
                  child: Text(
                    widget.accountOrigin ? '‹ Settings · Account' : 'Back',
                  ),
                ),
            ],
          ),
          widget.onRequestLogout == null
              ? null
              : TextButton(
                  onPressed: _actionsBusy ? null : widget.onRequestLogout,
                  child: const Text('Sign out'),
                ),
        ),
        if (_serverFeedback case final feedback?)
          Align(
            alignment: Alignment.center,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  feedback,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _serverActions(Widget actions, Widget? signOut) {
    if (!DeviceProfile.of(context).isHandheld) {
      return Row(
        children: [
          Expanded(child: actions),
          ?signOut,
        ],
      );
    }
    // The buttons take the width their labels need on one line. Sign out goes
    // below them when it doesn't fit beside that.
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 12,
        children: [actions, ?signOut],
      ),
    );
  }

  String? get _unreachableServerId =>
      widget.authorizationTransitionError?.call() == null &&
          !_serverAttempt.pending
      ? widget.controller.unreachableServerId
      : null;

  /// Probe feedback lives with its row. Other errors keep their recovery copy.
  String? get _serverFeedback => _serverAttempt.serverId != null
      ? null
      : _withRecoveryNotice(
          _unreachableServerId == null
              ? _serverAttempt.message ?? _selectionError
              : null,
          widget.controller.profileCredentialRecoveryNotice,
        );

  void _clearServerError() {
    if (!mounted) return;
    setState(() => _serverAttempt = const _NoServerAttempt());
  }

  Future<void> _refreshServers() async {
    if (!mounted || _actionsBusy) return;
    final controller = widget.controller;
    final refresh = Object();
    setState(() {
      _serverAttempt = const _NoServerAttempt();
      _serverRefresh = refresh;
      _serverEntryFocused = true;
    });
    try {
      await controller.refreshServers();
      if (!mounted ||
          !identical(_serverRefresh, refresh) ||
          controller.stage != SetupStage.servers ||
          _serverAttempt.pending) {
        return;
      }
      if (controller.error case final message?) {
        setState(() => _serverAttempt = _GeneralServerAttemptFailure(message));
      }
    } finally {
      if (mounted && identical(_serverRefresh, refresh)) {
        setState(() => _serverRefresh = null);
      }
    }
  }

  void _showProfiles() {
    if (!mounted || _actionsBusy) return;
    _clearServerError();
    widget.controller.showProfiles();
  }

  Future<void> _connectServer(PlexServer server) async {
    if (_actionsBusy) return;
    final attempt = ++_serverAttemptRevision;
    setState(() {
      _serverAttempt = _PendingServerAttempt(server.id);
    });
    await widget.onSelectServer(server);
    if (!mounted || attempt != _serverAttemptRevision) return;
    setState(() {
      if (widget.controller.stage == SetupStage.servers &&
          (widget.authorizationTransitionError?.call() != null ||
              widget.controller.unreachableServerId != server.id) &&
          _selectionError != null) {
        _serverAttempt = _FailedServerAttempt(server.id, _selectionError!);
      } else {
        _serverAttempt = const _NoServerAttempt();
      }
    });
  }

  void _continueServer(PlexServer server) {
    if (_actionsBusy || widget.controller.server?.id != server.id) {
      return;
    }
    widget.controller.continueCurrentServer();
  }

  Future<void> _selectProfile(PlexHomeUser user) async {
    if (!mounted || _actionsBusy) return;
    if (!user.protected) {
      await widget.onSelectProfile(user);
      return;
    }
    setState(() {
      if (DeviceProfile.of(context).isTv) _invokedProfileId = user.id;
      _pinUser = user;
      _pinContentGeneration = widget.controller.contentGeneration;
    });
  }

  Widget _profilePin({required Key key}) => KeyedSubtree(
    key: key,
    child: _ProfilePinStep(
      key: _profilePinKey,
      user: _pinUser!,
      accountOrigin: widget.accountOrigin,
      profileOriginIsReady:
          widget.controller.profileSelectionOriginStage == SetupStage.ready,
      onBack: _returnFromPin,
      onAccepted: () {
        if (mounted) setState(() => _pinUser = null);
      },
      onSubmit: (pin) => widget.onSelectProfile(_pinUser!, pin: pin),
      error: () => _selectionError,
      profileCredentialRecoveryNotice:
          widget.controller.profileCredentialRecoveryNotice,
    ),
  );
}

/// Joins the credential-recovery notice to another error, or shows it alone in
/// the same slot. Its request may be superseded, so it cannot rely on an error.
String? _withRecoveryNotice(String? message, String? notice) =>
    switch ((message, notice)) {
      (null, _) => notice,
      (_, null) => message,
      _ => '$message\n$notice',
    };

class _LinkStatusDot extends StatelessWidget {
  const _LinkStatusDot({required this.animated, required this.phase});

  static const size = 8.0;

  final bool animated;
  final bool phase;

  @override
  Widget build(BuildContext context) {
    final color = LineupTheme.of(context).progressFill;
    return AnimatedOpacity(
      duration: animated ? const Duration(milliseconds: 450) : Duration.zero,
      opacity: animated && !phase ? .35 : 1,
      child: Container(
        key: const ValueKey('linking-status-dot'),
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

class _HeroContent extends StatelessWidget {
  const _HeroContent({
    required this.title,
    required this.subtitle,
    required this.child,
    this.leading,
    this.titleStyle,
    this.compact = false,
    this.centered = true,
    this.maxWidth,
  });
  final String title;
  final String subtitle;
  final TextStyle? titleStyle;
  final Widget? leading;
  final bool compact;
  final bool centered;
  final double? maxWidth;
  final Widget child;

  static const leadingGap = 28.0;
  static const titleGap = 10.0;
  static const childGap = 30.0;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: centered
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        if (leading != null) ...[
          leading!,
          SizedBox(height: compact ? 20 : leadingGap),
        ],
        Semantics(
          header: true,
          child: centered && DeviceProfile.of(context).isHandheld
              ? HandheldWordText(
                  title,
                  style: titleStyle ?? LineupTypography.pageTitle,
                  textAlign: TextAlign.center,
                )
              : Text(
                  title,
                  textAlign: centered ? TextAlign.center : TextAlign.left,
                  style: LineupTypography.pageTitle,
                ),
        ),
        const SizedBox(height: titleGap),
        Text(
          subtitle,
          textAlign: centered ? TextAlign.center : TextAlign.left,
          style: LineupTypography.body.copyWith(
            color: LineupTheme.of(context).secondaryText,
          ),
        ),
        SizedBox(height: compact ? 16 : childGap),
        child,
      ],
    );
    if (maxWidth == null) return content;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth!),
        child: SizedBox(width: double.infinity, child: content),
      ),
    );
  }
}

class _ProfileCard extends StatefulWidget {
  const _ProfileCard({
    required this.user,
    required this.gridHasFocus,
    required this.active,
    required this.autofocus,
    required this.onPressed,
    this.focusNode,
    this.compactWidth,
    super.key,
  });
  final PlexHomeUser user;
  final bool gridHasFocus;
  final bool active;
  final double? compactWidth;
  bool get compact => compactWidth != null;
  final bool autofocus;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<_ProfileCard> {
  FocusNode? _ownedFocusNode;
  bool _focused = false;
  final _nameOverlay = OverlayPortalController();
  final _nameAnchor = GlobalKey();

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _attachFocusNode(_focusNode);
  }

  @override
  void didUpdateWidget(covariant _ProfileCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode == widget.focusNode) return;
    _detachFocusNode(oldWidget.focusNode ?? _ownedFocusNode!);
    _attachFocusNode(_focusNode);
  }

  void _attachFocusNode(FocusNode node) {
    node.addListener(_focusChanged);
    _focused = node.hasFocus;
  }

  void _detachFocusNode(FocusNode node) {
    node.removeListener(_focusChanged);
  }

  void _focusChanged() {
    final next = _focusNode.hasFocus;
    if (widget.compact || next == _focused || !mounted) return;
    setState(() => _focused = next);
    if (DeviceProfile.of(context).isTv) {
      _nameOverlay.hide();
      return;
    }
    final style = LineupTypography.body.copyWith(fontWeight: FontWeight.w600);
    final clipped = TextMeasure.exceedsMaxLines(
      text: widget.user.name,
      style: style,
      maxLines: 2,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxWidth: _nameAnchor.currentContext?.size?.width ?? 200,
    );
    if (next && clipped) {
      _nameOverlay.show();
    } else {
      _nameOverlay.hide();
    }
  }

  @override
  void dispose() {
    _detachFocusNode(_focusNode);
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  Widget _badges() => Wrap(
    alignment: WrapAlignment.center,
    spacing: 4,
    runSpacing: 4,
    children: [
      if (widget.user.admin) const _ProfileBadge('Admin'),
      if (widget.user.restricted == true) const _ProfileBadge('Restricted'),
      if (widget.active) const _ProfileBadge('Current'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final tv = DeviceProfile.of(context).isTv;
    final showFocus = tv && LineupFocusScope.visible(context);
    final focused = showFocus && _focused;
    final dimmed = showFocus && widget.gridHasFocus && !_focused;
    final roles = LineupTheme.of(context);
    final avatar = LineupProfileAvatar(
      name: user.name,
      identity: user.id,
      size: widget.compact
          ? 88 / LineupCanvas.scaleOf(context)
          : _TvProfileAvatar.size,
      locked: user.protected,
      photo: user.thumb?.isAbsolute == true
          ? NetworkImage(user.thumb.toString())
          : null,
    );
    final button = TextButton(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      onPressed: widget.onPressed,
      style: tv
          ? TextButton.styleFrom(
              alignment: Alignment.topCenter,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ).copyWith(
              backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
              side: const WidgetStatePropertyAll(BorderSide.none),
              backgroundBuilder: (_, _, child) => child!,
              foregroundBuilder: (_, _, child) => child!,
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.pressed) ||
                        states.contains(WidgetState.hovered)
                    ? roles.primaryText.withValues(alpha: .08)
                    : Colors.transparent,
              ),
            )
          : TextButton.styleFrom(
              alignment: Alignment.topCenter,
              padding: widget.compact ? EdgeInsets.zero : null,
            ),
      child: Padding(
        padding: widget.compact
            ? const EdgeInsets.fromLTRB(6, 14, 6, 12)
            : const EdgeInsets.fromLTRB(12, 16, 12, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tv)
              _TvProfileAvatar(focused: focused, dimmed: dimmed, child: avatar)
            else
              avatar,
            SizedBox(height: tv ? 16 : 12),
            SizedBox(
              width: double.infinity,
              child: Builder(
                builder: (context) {
                  final roles = LineupTheme.of(context);
                  final nameStyle = LineupTypography.body.copyWith(
                    color: tv && !focused
                        ? roles.secondaryText.withValues(alpha: dimmed ? .8 : 1)
                        : roles.primaryText,
                    fontWeight: FontWeight.w600,
                  );
                  if (widget.compact) {
                    return HandheldWordText(
                      user.name,
                      style: nameStyle,
                      maxWidth: widget.compactWidth! - 18,
                      textAlign: TextAlign.center,
                    );
                  }
                  return OverlayPortal.overlayChildLayoutBuilder(
                    controller: _nameOverlay,
                    overlayChildBuilder: (context, info) =>
                        DeviceProfile.of(context).isTv
                        ? const SizedBox.shrink()
                        : _FocusedProfileName(
                            nameKey: ValueKey('profile-name-full-${user.id}'),
                            name: user.name,
                            style: nameStyle,
                            anchor: MatrixUtils.transformRect(
                              info.childPaintTransform,
                              Offset.zero & info.childSize,
                            ),
                            window: info.overlaySize,
                          ),
                    child: Tooltip(
                      key: _nameAnchor,
                      message: user.name,
                      child: Semantics(
                        label: user.name,
                        child: Text(
                          user.name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyle,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (user.protected ||
                user.admin ||
                user.restricted == true ||
                widget.active)
              Padding(
                padding: EdgeInsets.only(top: 4),
                child: widget.compact
                    ? MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.3,
                        child: _badges(),
                      )
                    : _badges(),
              ),
          ],
        ),
      ),
    );
    return SizedBox(
      width: double.infinity,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: widget.active,
          enabled: widget.onPressed != null,
          child: tv
              ? LineupFocusReveal(child: button)
              : LineupRowSurface(
                  selected: widget.active,
                  scaleOnFocus: true,
                  child: button,
                ),
        ),
      ),
    );
  }
}

/// The whole of a clipped name, drawn over its two resting lines. It grows
/// upward, so the badges below the name stay readable.
class _FocusedProfileName extends StatelessWidget {
  const _FocusedProfileName({
    required this.nameKey,
    required this.name,
    required this.style,
    required this.anchor,
    required this.window,
  });

  static const _margin = 8.0;
  static const _padding = EdgeInsets.fromLTRB(8, 4, 8, 1);
  static const _belowName = 2.0;
  static const _border = 1.0;

  final Key nameKey;
  final String name;
  final TextStyle style;
  final Rect anchor;
  final Size window;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final below = anchor.bottom + _belowName;
    // A tile scrolled out of the window takes its name along.
    final bottom = anchor.top >= window.height
        ? below
        : math.min(below, window.height - _margin);
    final widest = math.max(0.0, window.width - 2 * _margin);
    final inset = _padding.horizontal + 2 * _border;
    double height(double width) =>
        TextMeasure.size(
          text: name,
          style: style,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxWidth: math.max(1, width - inset),
        ).height +
        _padding.vertical +
        2 * _border;
    // Widen only a name too long to fit above its badges at the tile's width,
    // and not once the tile itself leaves at the top.
    final room = bottom - _margin;
    var width = math.min(anchor.width + inset, widest);
    while (room > anchor.height && width < widest && height(width) > room) {
      width = math.min(width * 1.25, widest);
    }
    final left = math.max(
      _margin,
      math.min(anchor.center.dx - width / 2, window.width - _margin - width),
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(
          children: [
            Positioned(
              left: left,
              width: width,
              bottom: window.height - bottom,
              child: DecoratedBox(
                key: nameKey,
                decoration: BoxDecoration(
                  color: roles.elevatedSurface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: roles.subtleBorder),
                ),
                child: Padding(
                  padding: _padding + const EdgeInsets.all(_border),
                  child: Text(name, textAlign: TextAlign.center, style: style),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvProfileAvatar extends StatelessWidget {
  const _TvProfileAvatar({
    required this.focused,
    required this.dimmed,
    required this.child,
  });

  static const size = 120.0;
  static const _focusScale = 1.08;
  static const _gap = 4.0;
  static const _largeStroke = 5.0;
  static const _slot = size * _focusScale + 2 * (_gap + _largeStroke);

  final bool focused;
  final bool dimmed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final stroke = roles.largeFocusIndicators ? _largeStroke : 3.0;
    return SizedBox(
      width: _slot,
      height: _slot,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: focused && !reduceMotion ? _focusScale : 1.0),
        duration: reduceMotion ? Duration.zero : LineupTheme.fast,
        child: Opacity(opacity: dimmed ? .8 : 1, child: child),
        builder: (context, scale, avatar) => Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (focused)
              SizedBox.square(
                key: const ValueKey('tv-profile-focus-ring'),
                dimension: size * scale + 2 * (_gap + stroke),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: roles.deepBackground,
                    border: Border.all(
                      color: roles.focusedSurface,
                      width: stroke,
                    ),
                  ),
                ),
              ),
            Transform.scale(scale: scale, child: avatar),
          ],
        ),
      ),
    );
  }
}

class _ProfileBadge extends StatelessWidget {
  const _ProfileBadge(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: LineupTheme.of(context).elevatedSurface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: LineupTheme.of(context).subtleBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Text(
              label,
              style: TextStyle(
                color: label == 'Current'
                    ? roles.progressFill
                    : roles.secondaryText,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

PlexConnection? _measuredConnection(PlexServer server) {
  for (final connection in server.connections) {
    if (connection.latency != null) return connection;
  }
  return null;
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({
    required this.server,
    required this.autofocus,
    required this.current,
    required this.connection,
    required this.onPressed,
    this.pending = false,
    this.unreachable = false,
    this.previouslyUsed = false,
    this.focusNode,
    this.error,
    this.profileCredentialRecoveryNotice,
  });
  final PlexServer server;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool current;
  final PlexConnection? connection;
  final VoidCallback? onPressed;
  final bool pending;
  final bool unreachable;
  final bool previouslyUsed;
  final String? error;
  final String? profileCredentialRecoveryNotice;

  @override
  Widget build(BuildContext context) {
    final measuredConnection = connection ?? _measuredConnection(server);
    final supportStyle = TextStyle(
      color: LineupTheme.of(context).secondaryText,
      fontSize: 18,
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              server.name,
              softWrap: true,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
            ),
            if (current)
              Container(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: LineupTheme.of(context).progressFill
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Current',
                  style: TextStyle(
                    color: LineupTheme.of(context).progressFill,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        SizedBox(height: 4),
        Text(server.owned ? 'Yours' : 'Shared with you', style: supportStyle),
        if (previouslyUsed && !current)
          Text('Previously used', style: supportStyle),
      ],
    );
    final buttonLabel = pending
        ? 'Connecting…'
        : unreachable
        ? 'Retry'
        : current
        ? 'Continue'
        : error != null
        ? 'Retry'
        : 'Connect';
    final actionLabel = switch (buttonLabel) {
      'Connect' => 'Connect to ${server.name}',
      'Retry' when unreachable => 'Retry ${server.name}',
      _ => buttonLabel,
    };
    final action = MergeSemantics(
      child: Semantics(
        label: actionLabel,
        // Only continuing with the connected server is emphasized; list
        // position never promotes a row.
        child: current && !unreachable
            ? FilledButton(
                autofocus: autofocus && onPressed != null,
                focusNode: focusNode,
                onPressed: onPressed,
                child: ExcludeSemantics(
                  child: Text(
                    buttonLabel,
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
              )
            : OutlinedButton(
                autofocus: autofocus && onPressed != null,
                focusNode: focusNode,
                onPressed: onPressed,
                child: ExcludeSemantics(
                  child: Text(
                    buttonLabel,
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
              ),
      ),
    );
    final status = unreachable
        ? Semantics(
            liveRegion: true,
            child: Text(
              'Unreachable',
              style: supportStyle.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          )
        : measuredConnection?.latency != null
        ? LineupConnectionStatus(connection: measuredConnection)
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 520 ||
            MediaQuery.textScalerOf(context).scale(1) >= 1.6;
        final trailing = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status != null) ...[
              if (stacked) Flexible(child: status) else status,
              const SizedBox(width: 16),
            ],
            action,
          ],
        );
        final content = stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  details,
                  SizedBox(height: 12),
                  Align(alignment: Alignment.centerLeft, child: trailing),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: details),
                  SizedBox(width: 24),
                  trailing,
                ],
              );
        return MouseRegion(
          cursor: onPressed == null
              ? MouseCursor.defer
              : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onPressed,
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(vertical: 20),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: LineupTheme.of(context).subtleBorder,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  content,
                  if (error != null) ...[
                    SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _withRecoveryNotice(
                          error,
                          profileCredentialRecoveryNotice,
                        )!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProfilePinStep extends StatefulWidget {
  const _ProfilePinStep({
    required this.user,
    required this.accountOrigin,
    required this.profileOriginIsReady,
    required this.onBack,
    required this.onAccepted,
    required this.onSubmit,
    required this.error,
    required this.profileCredentialRecoveryNotice,
    super.key,
  });
  final PlexHomeUser user;
  final bool accountOrigin;
  final bool profileOriginIsReady;
  final VoidCallback onBack;
  final VoidCallback onAccepted;
  final Future<bool> Function(String pin) onSubmit;
  final String? Function() error;
  final String? profileCredentialRecoveryNotice;

  @override
  State<_ProfilePinStep> createState() => _ProfilePinStepState();
}

class _ProfilePinStepState extends State<_ProfilePinStep> {
  String _pin = '';
  String? _error;
  bool _submitting = false;
  int _attempt = 0;
  final _keyboardFocus = FocusNode(debugLabel: 'Profile PIN keyboard owner');
  final _firstDigitFocus = FocusNode(debugLabel: 'Profile PIN digit 1');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && DeviceProfile.of(context).isTv) {
        // The onboarding focus scope can already own focus when the keypad
        // replaces Profiles, so the digit's autofocus alone is insufficient.
        _firstDigitFocus.requestFocus();
      }
    });
  }

  bool handleBack() {
    if (_submitting) return true;
    widget.onBack();
    return true;
  }

  @override
  void dispose() {
    _keyboardFocus.dispose();
    _firstDigitFocus.dispose();
    super.dispose();
  }

  void _digit(int digit) {
    if (_submitting || _pin.length >= 4) return;
    setState(() {
      _error = null;
      _pin += '$digit';
    });
    if (_pin.length == 4) unawaited(_submit());
  }

  Future<void> _submit() async {
    if (_submitting || _pin.length != 4) return;
    final attempt = ++_attempt;
    final pin = _pin;
    setState(() => _submitting = true);
    bool accepted;
    String? submissionError;
    try {
      accepted = await widget.onSubmit(pin);
    } catch (_) {
      accepted = false;
      submissionError = 'The profile could not be selected. Try again.';
    }
    if (!mounted || attempt != _attempt) return;
    if (accepted) {
      widget.onAccepted();
      return;
    }
    final reportedError = submissionError ?? widget.error();
    setState(() {
      _pin = '';
      _submitting = false;
      _error = reportedError == 'That Plex Home PIN was not accepted.'
          ? 'Incorrect PIN. Try again.'
          : reportedError ?? 'Incorrect PIN. Try again.';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _firstDigitFocus.canRequestFocus) {
        _firstDigitFocus.requestFocus();
      }
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final digit = <LogicalKeyboardKey, int>{
      LogicalKeyboardKey.digit0: 0,
      LogicalKeyboardKey.digit1: 1,
      LogicalKeyboardKey.digit2: 2,
      LogicalKeyboardKey.digit3: 3,
      LogicalKeyboardKey.digit4: 4,
      LogicalKeyboardKey.digit5: 5,
      LogicalKeyboardKey.digit6: 6,
      LogicalKeyboardKey.digit7: 7,
      LogicalKeyboardKey.digit8: 8,
      LogicalKeyboardKey.digit9: 9,
      LogicalKeyboardKey.numpad0: 0,
      LogicalKeyboardKey.numpad1: 1,
      LogicalKeyboardKey.numpad2: 2,
      LogicalKeyboardKey.numpad3: 3,
      LogicalKeyboardKey.numpad4: 4,
      LogicalKeyboardKey.numpad5: 5,
      LogicalKeyboardKey.numpad6: 6,
      LogicalKeyboardKey.numpad7: 7,
      LogicalKeyboardKey.numpad8: 8,
      LogicalKeyboardKey.numpad9: 9,
    }[event.logicalKey];
    if (digit != null) {
      _digit(digit);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      if (!_submitting && _pin.isNotEmpty) {
        setState(() {
          _error = null;
          _pin = _pin.substring(0, _pin.length - 1);
        });
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.goBack) {
      return handleBack() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.of(context).isTv;
    final error = _error;
    final notice = widget.profileCredentialRecoveryNotice;
    final message = _withRecoveryNotice(error, notice);
    const gap = 16.0;
    return PopScope(
      canPop: AndroidBackScope.claims(context),
      onPopInvokedWithResult: (_, _) {
        if (!AndroidBackScope.claims(context)) handleBack();
      },
      child: Focus(
        key: const Key('profile-pin-keyboard-owner'),
        focusNode: _keyboardFocus,
        // TV traversal starts on the real digit control; this ancestor still
        // owns number and Back routing without competing for autofocus.
        autofocus: !isTv,
        // The arrows would stop on the whole keypad, which shows no focus.
        skipTraversal: isTv,
        onKeyEvent: _key,
        child: SizedBox(
          key: const Key('profile-pin-sheet'),
          width: double.infinity,
          child: ConstrainedBox(
            key: const Key('profile-pin-surface'),
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: LineupBackLink(
                      onPressed: _submitting ? null : handleBack,
                      child: Text(
                        !isTv &&
                                widget.accountOrigin &&
                                widget.profileOriginIsReady
                            ? '‹ Settings · Account'
                            : '‹ Profiles',
                        style: LineupTypography.tvLabelStyle(context),
                      ),
                    ),
                  ),
                  SizedBox(height: 28),
                  LineupProfileAvatar(
                    name: widget.user.name,
                    identity: widget.user.id,
                    size: 120,
                    locked: true,
                    photo: widget.user.thumb?.isAbsolute == true
                        ? NetworkImage(widget.user.thumb.toString())
                        : null,
                  ),
                  SizedBox(height: gap),
                  DeviceProfile.of(context).isHandheld
                      ? HandheldWordText(
                          widget.user.name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: LineupTypography.pageTitle,
                        )
                      : Text(
                          widget.user.name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: LineupTypography.pageTitle,
                        ),
                  SizedBox(height: 28),
                  Semantics(
                    key: const Key('profile-pin-progress'),
                    container: true,
                    explicitChildNodes: true,
                    liveRegion: true,
                    label: '${_pin.length} of 4 digits entered',
                    child: ExcludeSemantics(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var index = 0; index < 4; index++)
                            Container(
                              width: 24,
                              height: 24,
                              margin: const EdgeInsets.symmetric(horizontal: 8),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: index < _pin.length
                                    ? LineupTheme.of(context).progressFill
                                    : Colors.transparent,
                                border: Border.all(
                                  color: index < _pin.length
                                      ? LineupTheme.of(context).progressFill
                                      : LineupTheme.of(context).defaultBorder,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: gap),
                  SizedBox(
                    key: const Key('profile-pin-status'),
                    height: !_submitting && notice != null ? null : 44,
                    child: _submitting
                        ? Semantics(
                            label: 'Checking PIN',
                            child: const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : message == null
                        ? const SizedBox.shrink()
                        : Semantics(
                            key: const Key('profile-pin-error'),
                            container: true,
                            liveRegion: true,
                            label: message,
                            child: ExcludeSemantics(
                              child: Center(
                                child: Text(
                                  message,
                                  softWrap: true,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                  SizedBox(height: gap),
                  LineupCompactControls(
                    child: SizedBox(
                      width: 3 * 104 + 2 * 8,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var digit = 1; digit <= 9; digit++)
                            _PinKey(
                              digit: digit,
                              focusNode: digit == 1 ? _firstDigitFocus : null,
                              autofocus: !isTv && digit == 1 && !_submitting,
                              onPressed: _submitting
                                  ? null
                                  : () => _digit(digit),
                            ),
                          SizedBox(width: 104, height: 76),
                          _PinKey(
                            digit: 0,
                            onPressed: _submitting ? null : () => _digit(0),
                          ),
                          _PinControlKey(
                            tooltip: 'Backspace',
                            onPressed: _submitting || _pin.isEmpty
                                ? null
                                : () => setState(() {
                                    _error = null;
                                    _pin = _pin.substring(0, _pin.length - 1);
                                  }),
                            child: const Text(
                              '⌫',
                              style: TextStyle(fontSize: 24),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: 20),
                  TextButton(
                    onPressed: _submitting ? null : handleBack,
                    child: Text(
                      'Cancel',
                      style: LineupTypography.tvLabelStyle(context),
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

class _PinKey extends StatelessWidget {
  const _PinKey({
    required this.digit,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
  });

  final int digit;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$digit',
    button: true,
    child: SizedBox(
      width: 104,
      height: 76,
      child: OutlinedButton(
        focusNode: focusNode,
        autofocus: autofocus,
        onPressed: onPressed,
        child: ExcludeSemantics(
          child: Text(
            '$digit',
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    ),
  );
}

class _PinControlKey extends StatelessWidget {
  const _PinControlKey({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: tooltip,
    button: true,
    child: Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: SizedBox(
        width: 104,
        height: 76,
        child: OutlinedButton(onPressed: onPressed, child: child),
      ),
    ),
  );
}
