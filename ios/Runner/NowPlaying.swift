import Flutter
import MediaPlayer

/// The lock screen, Control Center and headphone buttons, over
/// `lineup/now_playing`. Dart sends what to show and handles every button.
final class NowPlaying {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "lineup/now_playing", binaryMessenger: messenger)
    let center = MPRemoteCommandCenter.shared()
    for (command, method) in [
      (center.playCommand, "play"), (center.pauseCommand, "pause"),
      (center.togglePlayPauseCommand, "toggle"),
      (center.nextTrackCommand, "nextChannel"),
      (center.previousTrackCommand, "previousChannel"),
    ] {
      command.addTarget { [channel] _ in
        channel.invokeMethod(method, arguments: nil)
        return .success
      }
    }
    channel.setMethodCallHandler { call, result in
      guard call.method == "show" else { return result(FlutterMethodNotImplemented) }
      let info = MPNowPlayingInfoCenter.default()
      if let shown = call.arguments as? [String: Any] {
        info.nowPlayingInfo = [
          MPMediaItemPropertyTitle: shown["title"] ?? "",
          MPMediaItemPropertyArtist: shown["channel"] ?? "",
          // A channel is live, so there is no position to show or drag.
          MPNowPlayingInfoPropertyIsLiveStream: true,
          MPNowPlayingInfoPropertyPlaybackRate: shown["playing"] as? Bool == true ? 1.0 : 0.0,
        ]
      } else {
        info.nowPlayingInfo = nil
      }
      result(nil)
    }
  }
}
