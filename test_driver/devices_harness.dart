import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:lineup_desktop/app/lineup_app.dart';
import 'package:lineup_desktop/devices/device_pairings.dart';
import 'package:lineup_desktop/platform/device_profile_resolver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/lineup_backup_fixture.dart';
import '../test/support/synthetic_device.dart';

/// Lineup over a made-up library and without a Plex sign-in, to try "Continue
/// on..." between a computer and a TV emulator. Everything but the picture and
/// the library is real, including the pairing and what is sent.
///
/// The TV starts with two of the computer's channels under other names, so the
/// first hand-off also replaces its lineup. See docs/DEVELOPMENT.md.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final profile = resolveDeviceProfile(
    host: defaultTargetPlatform,
    arguments: arguments,
  );
  final support = await getApplicationSupportDirectory();
  final directory = Directory('${support.path}/devices-harness');
  if (await directory.exists()) await directory.delete(recursive: true);
  final device = SyntheticDevice(directory);
  runApp(
    LineupBootstrap(
      player: device.player,
      controller: await device.createController(
        channels: profile.isTv
            ? [
                for (final channel in backupChannels.skip(1).take(2))
                  channel.copyWith(name: 'TV ${channel.name}'),
              ]
            : backupChannels,
      ),
      profile: profile,
      pairings: DevicePairings(const KeychainPairings()),
    ),
  );
}
