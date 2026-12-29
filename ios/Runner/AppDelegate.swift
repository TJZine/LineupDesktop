import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platformChannel: PlatformChannel?
  private var nowPlaying: NowPlaying?
  private(set) var nativePlayer: NativePlayer?

  /// Runs before Dart starts, so its first platform calls find their handlers.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    platformChannel = PlatformChannel(messenger: messenger)
    nativePlayer = NativePlayer(messenger: messenger)
    nowPlaying = NowPlaying(messenger: messenger)
  }
}
