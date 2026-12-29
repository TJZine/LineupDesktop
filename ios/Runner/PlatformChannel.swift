import Flutter
import UIKit

/// The iOS half of `lineup/platform`. Native code owns the linking URL.
final class PlatformChannel {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "lineup/platform", binaryMessenger: messenger)
    channel.setMethodCallHandler { [channel] call, result in
      switch call.method {
      case "openPlexLink":
        // Only this fixed URL is ever opened; Dart supplies none.
        UIApplication.shared.open(URL(string: "https://plex.tv/link")!) { result($0) }
      case "watchWindowFacts":
        // An iPad window can be any size and can't lock its rotation. An
        // iPhone always has the whole screen.
        channel.invokeMethod(
          "multiWindowChanged", arguments: UIDevice.current.userInterfaceIdiom == .pad)
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
