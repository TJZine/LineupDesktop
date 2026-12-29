import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platformChannel: PlatformChannel?

  /// Runs before Dart starts, so its first platform calls find their handlers.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    platformChannel = PlatformChannel(messenger: engineBridge.applicationRegistrar.messenger())
  }
}
