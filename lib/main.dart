import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart'
    show
        defaultTargetPlatform,
        debugPrint,
        debugPrintSynchronously,
        kDebugMode,
        kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'app/lineup_app.dart';
import 'app/lineup_controller.dart';
import 'devices/device_pairings.dart';
import 'persistence/app_store.dart';
import 'persistence/lineup_backup_store.dart';
import 'platform/device_profile_resolver.dart';
import 'playback/native_player_factory.dart';
import 'plex/plex_client.dart';

@pragma('vm:entry-point')
void nativeRunnerLifecycleTestMain() {
  runApp(const SizedBox.shrink());
}

void main(List<String> arguments) {
  configureRuntimeErrors();
  WidgetsFlutterBinding.ensureInitialized();

  final profile = resolveDeviceProfile(
    host: defaultTargetPlatform,
    arguments: arguments,
  );
  if (kDebugMode) {
    debugPrint('Lineup device profile: ${profile.formFactor.name}');
  }
  configureImageCache(PaintingBinding.instance.imageCache, isTv: profile.isTv);

  String? mediaArgument;
  for (final argument
      in Platform.isAndroid && kReleaseMode ? const <String>[] : arguments) {
    if (argument.startsWith('--media=')) {
      mediaArgument = argument.substring('--media='.length);
      break;
    }
  }
  runApp(
    LineupStartup(
      profile: profile,
      createBootstrap: () async {
        final store = await FileAppStore.create();
        final clientIdentifier = await store.clientIdentifier();
        return LineupBootstrap(
          profile: profile,
          controller: LineupController(
            store: store,
            credentials: const KeychainCredentialStore(),
            plex: PlexClient(clientIdentifier: clientIdentifier),
            copies: LineupBackupStore(
              Directory('${store.directory.path}/backups'),
            ),
          ),
          player: createPlatformNativePlayer(
            isWindows: Platform.isWindows,
            isMacOS: Platform.isMacOS,
            isAndroid: Platform.isAndroid,
          ),
          initialMediaPath: mediaArgument,
          pairings: DevicePairings(const KeychainPairings()),
        );
      },
    ),
  );
}

/// Must run before bindings/plugins can emit diagnostic output.
void configureRuntimeErrors({bool release = kReleaseMode}) {
  if (release) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }
  FlutterError.onError = (details) {
    if (release) {
      debugPrintSynchronously('Lineup: framework_error');
    } else {
      FlutterError.presentError(details);
    }
  };
  ErrorWidget.builder = (_) => const LineupRuntimeFailure();

  PlatformDispatcher.instance.onError = (error, stack) {
    if (release) {
      debugPrintSynchronously('Lineup: unhandled_error');
      return true;
    }
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Lineup Desktop',
      ),
    );
    return true;
  };
}
