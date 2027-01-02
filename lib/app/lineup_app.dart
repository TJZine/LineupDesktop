import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../devices/device_pairings.dart';
import '../playback/native_player.dart';
import '../persistence/app_store.dart';
import '../platform/device_profile.dart';
import '../platform/handheld_system_ui.dart';
import '../settings/lineup_settings.dart';
import '../ui/app_theme.dart';
import '../ui/lineup_canvas.dart';
import '../ui/keyboard_visibility.dart';
import 'lineup_controller.dart';
import 'lineup_shell.dart';

// Only the Windows backend reports required_engine_unavailable (its
// DirectComposition engine variant); the macOS backend never does.
const _requiredEngineFailureMessage =
    'The required Lineup DirectComposition Flutter engine is not active.';

/// Decoded-image cache budget on Android TV (default Flutter budget: 100 MB).
///
/// The Guide's image working set at 1920x1080 physical is about 5 MB: the
/// information backdrop decodes to cover 1344x384 (1344x756x4 = 4.1 MB) and
/// the idle picture to cover 576x384 (683x384x4 = 1.0 MB). Clear logos use
/// their own bounded cache. 48 MB keeps roughly nine recently focused
/// programs' backdrops warm and still admits one unresized 3840x2160 decode
/// (33.2 MB) from a consumer that cannot cover-resize, while bounding the
/// cache well below the default on a 1.7 GB device under memory pressure.
const tvImageCacheBytes = 48 << 20;

/// Applies the platform's decoded-image cache budget. Desktop keeps Flutter's
/// default.
void configureImageCache(ImageCache cache, {required bool isTv}) {
  if (isTv) cache.maximumSizeBytes = tvImageCacheBytes;
}

class LineupStartup extends StatefulWidget {
  const LineupStartup({
    required this.profile,
    required this.createBootstrap,
    super.key,
  });

  final DeviceProfile profile;
  final Future<LineupBootstrap> Function() createBootstrap;

  @override
  State<LineupStartup> createState() => _LineupStartupState();
}

class _LineupStartupState extends State<LineupStartup> {
  late final Future<LineupBootstrap> _composition;

  @override
  void initState() {
    super.initState();
    _composition = Future.sync(widget.createBootstrap);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LineupBootstrap>(
      future: _composition,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.requireData;
        return DeviceProfileScope(
          profile: widget.profile,
          child: MaterialApp(
            title: 'Lineup Desktop',
            debugShowCheckedModeBanner: false,
            theme: LineupTheme.forName(
              LineupThemeName.emberSteel,
              largeFocusIndicators: false,
              formFactor: widget.profile.formFactor,
            ),
            builder: LineupCanvas.builder,
            home: snapshot.hasError
                ? const _StartupFailureBody(
                    requiredEngineFailure: false,
                    unsupportedStateFormatFailure: false,
                  )
                : const _StartupProgress(),
          ),
        );
      },
    );
  }
}

class LineupBootstrap extends StatefulWidget {
  const LineupBootstrap({
    required this.player,
    required this.controller,
    this.initialMediaPath,
    this.guideClock,
    this.profile,
    this.pairings,
    this.keyboardVisibility,
    super.key,
  });

  final NativePlayer player;
  final LineupController controller;
  final String? initialMediaPath;
  final DateTime Function()? guideClock;

  /// Production passes the profile resolved before runApp.
  /// Null preserves the host fallback for alternate compositions.
  /// Tests and alternate compositions can inject the form factor explicitly.
  final DeviceProfile? profile;

  /// Null leaves out everything about continuing on another device.
  final DevicePairings? pairings;

  /// An injected observation source remains owned by its caller.
  final ValueListenable<bool?>? keyboardVisibility;

  @override
  State<LineupBootstrap> createState() => _LineupBootstrapState();
}

class LineupRuntimeFailure extends StatelessWidget {
  const LineupRuntimeFailure({super.key});

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return ColoredBox(
      color: roles.primarySurface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Semantics(
            liveRegion: true,
            label: 'This part of Lineup Desktop could not be displayed',
            child: Text(
              'Something went wrong while displaying this view.',
              style: TextStyle(color: roles.primaryText),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

class _LineupBootstrapState extends State<LineupBootstrap> {
  late final Future<void> _startup;
  late LineupSettings _settings;
  String? _startupRecoveryNotice;
  bool _nativeInitialized = false;
  bool _restoreStarted = false;

  PlatformKeyboardVisibility? _ownedKeyboardVisibility;
  DeviceProfile get _profile =>
      widget.profile ?? DeviceProfile.fallbackFor(defaultTargetPlatform);

  Widget _startupSurface(Widget child) =>
      _profile.host == TargetPlatform.android && _profile.isHandheld
      ? HandheldSystemUi(playerVisible: false, osdVisible: true, child: child)
      : child;

  void _configureKeyboardVisibility() {
    if (_profile.isTv && widget.keyboardVisibility == null) {
      _ownedKeyboardVisibility ??= PlatformKeyboardVisibility();
    } else {
      _ownedKeyboardVisibility?.dispose();
      _ownedKeyboardVisibility = null;
    }
  }

  @override
  void didUpdateWidget(LineupBootstrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configureKeyboardVisibility();
  }

  @override
  void initState() {
    super.initState();
    _configureKeyboardVisibility();
    _settings = widget.controller.settings;
    _startupRecoveryNotice = widget.controller.startupRecoveryNotice;
    _restoreStarted = widget.controller.restoringSavedLineup;
    widget.controller.addListener(_changed);
    _startup = Future.wait([
      _initializePlayer(),
      widget.controller.initialize(),
    ], eagerError: true);
  }

  Future<void> _initializePlayer() async {
    await widget.player.initialize();
    if (mounted) setState(() => _nativeInitialized = true);
  }

  void _changed() {
    final settings = widget.controller.settings;
    final startupRecoveryNotice = widget.controller.startupRecoveryNotice;
    final restoreStarted =
        _restoreStarted || widget.controller.restoringSavedLineup;
    if (settings.theme == _settings.theme &&
        settings.largeFocusIndicators == _settings.largeFocusIndicators &&
        settings.reduceMotion == _settings.reduceMotion &&
        settings.textSize == _settings.textSize &&
        startupRecoveryNotice == _startupRecoveryNotice &&
        restoreStarted == _restoreStarted) {
      return;
    }
    if (mounted) {
      setState(() {
        _settings = settings;
        _startupRecoveryNotice = startupRecoveryNotice;
        _restoreStarted = restoreStarted;
      });
    }
  }

  @override
  void dispose() {
    _ownedKeyboardVisibility?.dispose();
    widget.controller.removeListener(_changed);
    unawaited(_disposePlayer());
    widget.controller.dispose();
    super.dispose();
  }

  Future<void> _disposePlayer() async {
    try {
      await widget.player.dispose();
    } catch (_) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('Native player shutdown failed.'),
          library: 'Lineup Desktop',
          context: ErrorDescription('while disposing the native player'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final profile = _profile;
    return DeviceProfileScope(
      profile: profile,
      child: MaterialApp(
        title: 'Lineup Desktop',
        debugShowCheckedModeBanner: false,
        theme: LineupTheme.forName(
          settings.theme,
          largeFocusIndicators: settings.largeFocusIndicators,
          formFactor: profile.formFactor,
        ),
        themeAnimationDuration: settings.reduceMotion
            ? Duration.zero
            : kThemeAnimationDuration,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final canvas = MediaQuery(
            data: media.copyWith(
              textScaler: _SettingsTextScaler(
                media.textScaler,
                settings.textSize.multiplier,
              ).clamp(maxScaleFactor: 2.0),
            ),
            child: LineupCanvas(
              reduceMotion: settings.reduceMotion,
              child: child!,
            ),
          );
          return profile.isTv
              ? KeyboardVisibilityScope(
                  visibility:
                      widget.keyboardVisibility ?? _ownedKeyboardVisibility!,
                  child: canvas,
                )
              : canvas;
        },
        home: FutureBuilder<void>(
          future: _startup,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              final error = snapshot.error;
              return _startupSurface(
                _StartupFailureBody(
                  requiredEngineFailure:
                      error is PlayerUnavailable &&
                      error.failureCode == 'required_engine_unavailable',
                  unsupportedStateFormatFailure:
                      error is UnsupportedStateFormatException,
                ),
              );
            }
            if (snapshot.connectionState != ConnectionState.done &&
                !(_nativeInitialized && _restoreStarted)) {
              return _startupSurface(const _StartupProgress());
            }
            return Stack(
              children: [
                LineupShell(
                  profile: profile,
                  pairings: widget.pairings,
                  player: widget.player,
                  controller: widget.controller,
                  initialMediaPath: widget.initialMediaPath,
                  guideClock: widget.guideClock,
                ),
                if (_startupRecoveryNotice case final notice?)
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        label: notice,
                        child: Material(
                          child: MaterialBanner(
                            content: ExcludeSemantics(child: Text(notice)),
                            actions: [
                              TextButton(
                                onPressed: widget
                                    .controller
                                    .dismissStartupRecoveryNotice,
                                child: const Text('Dismiss'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StartupProgress extends StatelessWidget {
  const _StartupProgress();

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-0.5, -0.6),
            radius: 1.2,
            colors: [
              roles.progressFill.withValues(alpha: 0.10),
              roles.deepBackground,
            ],
          ),
        ),
        child: Center(
          child: Semantics(
            label: 'Starting Lineup Desktop',
            liveRegion: true,
            container: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset('assets/branding/lineup-logo-mark.png', height: 92),
                const SizedBox(height: 26),
                const SizedBox(width: 220, child: LinearProgressIndicator()),
                const SizedBox(height: 14),
                const Text('TUNING LINEUP'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupFailureBody extends StatelessWidget {
  const _StartupFailureBody({
    required this.requiredEngineFailure,
    required this.unsupportedStateFormatFailure,
  });

  final bool requiredEngineFailure;
  final bool unsupportedStateFormatFailure;

  @override
  Widget build(BuildContext context) {
    const failureLabel = 'Lineup Desktop could not start';
    return Scaffold(
      body: Center(
        child: Semantics(
          container: true,
          liveRegion: true,
          label: failureLabel,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 20),
                  ExcludeSemantics(
                    child: Text(
                      failureLabel,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    requiredEngineFailure
                        ? _requiredEngineFailureMessage
                        : unsupportedStateFormatFailure
                        ? 'This build is too old to open your saved data. '
                              'Your saved data was left intact. Update '
                              'Lineup Desktop and try again.'
                        : 'Restart the app. If the problem continues, report '
                              'the startup failure.',
                    textAlign: TextAlign.center,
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

/// Multiply the platform scaler without discarding Android's nonlinear curve.
class _SettingsTextScaler extends TextScaler {
  const _SettingsTextScaler(this.platform, this.multiplier);

  final TextScaler platform;
  final double multiplier;

  @override
  double scale(double fontSize) => platform.scale(fontSize) * multiplier;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _SettingsTextScaler &&
      other.platform == platform &&
      other.multiplier == multiplier;

  @override
  int get hashCode => Object.hash(platform, multiplier);
}
