import AVFoundation
import Combine
import Flutter
import UIKit

/// The `lineup/native_player` protocol on AVPlayer. The iOS section of
/// docs/native-player-protocol.md lists what it leaves out and why.
///
/// Lives as long as the app and runs on the main thread. Retiring a load
/// cancels its observations, so late AVFoundation callbacks never reach a
/// newer load.
final class NativePlayer {
  let view: PlayerLayerView

  private let channel: FlutterMethodChannel
  private let player = AVPlayer()
  private weak var controller: PlayerViewController?
  private var positionObserver: Any?
  private var backgroundPlayback: BackgroundPlayback?
  private var initialized = false

  private var loadId: Int?
  private var ready = false
  private var observations = Set<AnyCancellable>()

  init(messenger: FlutterBinaryMessenger) {
    view = PlayerLayerView(player: player)
    channel = FlutterMethodChannel(name: "lineup/native_player", binaryMessenger: messenger)
    // The default pauses at the end, which Dart would read as the viewer's
    // pause and carry into the next program.
    player.actionAtItemEnd = .none
    // Also called when time jumps, so a paused seek still reports.
    positionObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 4), queue: .main
    ) { [weak self] _ in self?.publishPosition() }
    backgroundPlayback = BackgroundPlayback(player: player, layer: view.playerLayer) {
      [weak self] active in
      self?.send(["type": "backgroundPlayback", "active": active])
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      handle(call, result)
    }
  }

  func attach(to window: UIWindow, below controller: PlayerViewController) {
    self.controller = controller
    window.backgroundColor = .black
    window.insertSubview(view, at: 0)
  }

  // MARK: Commands

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let arguments = call.arguments as? [String: Any] ?? [:]
    if call.method != "initialize", call.method != "dispose", !initialized {
      return result(FlutterError(code: "not_initialized", message: nil, details: nil))
    }
    let invalid = FlutterError(code: "invalid_argument", message: nil, details: nil)
    switch call.method {
    case "initialize":
      // Sound plays with the silent switch on, as in other video apps.
      try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
      initialized = true
      result([
        "clientApiVersion": 1,
        "capabilities": ["displayMatching": false, "fullscreen": "systemBars"] as [String: Any],
      ] as [String: Any])
    case "dispose":
      retire()
      initialized = false
      result(nil)
    case "mediaCapabilities":
      result(Self.mediaCapabilities)
    case "load":
      guard let id = arguments["loadId"] as? Int else { return result(invalid) }
      if arguments["kind"] as? String == "plexSession" {
        guard let load = SessionLoad(arguments) else { return result(invalid) }
        result(nil)
        start(load, id: id)
      } else {
        // AVPlayer has no supported way to send a direct file's token header.
        // This failure code makes Dart retry once through a session.
        result(nil)
        retire()
        loadId = id
        fail("container_error")
      }
    case "play":
      // Without an item, this would start the next one before Dart asks.
      if loadId != nil { player.play() }
      result(nil)
    case "pause":
      player.pause()
      result(nil)
    case "stop":
      guard let stopId = arguments["stopId"] as? Int else { return result(invalid) }
      retire()
      result(nil)
      send(["type": "stopResult", "stopId": stopId, "success": true])
    case "alignSession":
      guard let id = arguments["loadId"] as? Int, let seekId = arguments["seekId"] as? Int,
        let positionMs = arguments["positionMs"] as? Int
      else { return result(invalid) }
      result(nil)
      if id == loadId, ready { align(to: positionMs, seekId: seekId) }
    case "setVideoRect":
      guard let left = arguments["left"] as? Double, let top = arguments["top"] as? Double,
        let width = arguments["width"] as? Double, let height = arguments["height"] as? Double
      else { return result(invalid) }
      // Flutter's logical pixels are UIKit points. A hidden view keeps its
      // size, because Dart hides the video while playback continues.
      view.isHidden = width <= 0 || height <= 0
      if !view.isHidden { view.frame = CGRect(x: left, y: top, width: width, height: height) }
      result(nil)
    case "setFullscreen":
      guard let fullscreen = arguments["fullscreen"] as? Bool else { return result(invalid) }
      controller?.barsHidden = fullscreen
      result(nil)
      send(["type": "fullscreen", "fullscreen": fullscreen])
    case "setSubtitlePresentation":
      // Plex burns the chosen subtitles into the picture.
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Loads

  private func start(_ load: SessionLoad, id: Int) {
    retire()
    loadId = id
    state("loading", "Loading media")
    let item = AVPlayerItem(url: load.url)
    item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] status in
      switch status {
      case .readyToPlay: self?.becomeReady()
      case .failed: self?.fail(Self.failureCode(item.error))
      default: break
      }
    }.store(in: &observations)
    let center = NotificationCenter.default
    center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
      .receive(on: DispatchQueue.main).sink { [weak self] _ in
        self?.state("ended", "Playback ended")
        self?.retire()
      }.store(in: &observations)
    center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
      .receive(on: DispatchQueue.main).sink { [weak self] notification in
        let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        self?.fail(Self.failureCode(error))
      }.store(in: &observations)
    player.replaceCurrentItem(with: item)
    if !load.startPaused { player.play() }
    // Buffering is not a pause. A failing item pauses the player first, and
    // Dart must not take that for the viewer's pause either.
    player.publisher(for: \.timeControlStatus).map { $0 == .paused }.removeDuplicates()
      .receive(on: DispatchQueue.main).sink { [weak self] paused in
        if item.status != .failed { self?.property("pause", paused) }
      }.store(in: &observations)
  }

  private func becomeReady() {
    guard !ready else { return }
    ready = true
    let clock: [String: Any] = ["state": "ready", "adjustmentUs": Self.sessionAdjustmentUs]
    property("session-clock", clock)
    state("playing", "Playing", ["paused": player.timeControlStatus == .paused])
    publishPosition()
  }

  private func align(to positionMs: Int, seekId: Int) {
    let item = player.currentItem
    player.seek(
      to: CMTime(value: Int64(positionMs), timescale: 1000), toleranceBefore: .zero,
      toleranceAfter: .zero
    ) { [weak self] landed in
      DispatchQueue.main.async {
        guard let self, let item, item === self.player.currentItem else { return }
        self.publishPosition()
        self.sendForLoad([
          "type": "sessionSeekResult", "seekId": seekId, "outcome": landed ? "landed" : "failed",
        ])
      }
    }
  }

  private func fail(_ code: String) {
    state("error", "Native playback failed", ["failureCode": code])
    retire()
  }

  private func retire() {
    observations.removeAll()
    loadId = nil
    ready = false
    player.pause()
    player.replaceCurrentItem(with: nil)
  }

  // MARK: Events

  private func send(_ event: [String: Any]) {
    channel.invokeMethod("event", arguments: event)
  }

  private func sendForLoad(_ event: [String: Any]) {
    guard let loadId else { return }
    send(event.merging(["loadId": loadId]) { current, _ in current })
  }

  private func state(_ state: String, _ message: String, _ extra: [String: Any] = [:]) {
    sendForLoad(
      ["type": "state", "state": state, "message": message].merging(extra) { current, _ in current }
    )
  }

  private func property(_ name: String, _ value: Any) {
    sendForLoad(["type": "property", "name": name, "value": value])
  }

  private func publishPosition() {
    if ready { property("time-pos", max(0, player.currentTime().seconds)) }
  }

  // MARK: Facts

  /// Dart reads a session's place in the program as `position - adjustment - 10 s`.
  /// AVPlayer counts from the start of the playlist, and Plex's playlist covers
  /// the whole file, so its position already is that place. Unproven on a real
  /// server: a copied stream's segments may not match their listed lengths.
  private static let sessionAdjustmentUs = -10_000_000

  /// Apple's HLS limits for H.264 and HEVC. No container is listed because no
  /// file plays directly. Dolby Vision 8 plays as its HDR10 base layer; other
  /// profiles have no such layer that AVPlayer can use, so Plex converts them.
  private static let mediaCapabilities: [String: Any] = [
    "videoDecoders": [
      [
        "codec": "h264",
        "profiles": ["constrained baseline", "baseline", "main", "high"],
        "maxLevel": "5.2", "maxWidth": 4096, "maxHeight": 2304,
      ],
      [
        "codec": "hevc", "profiles": ["main", "main 10"],
        "maxLevel": "5.1", "maxWidth": 4096, "maxHeight": 2304,
        "dolbyVisionProfiles": [8],
      ],
    ] as [[String: Any]],
    "audioDecoders": ["aac", "ac3", "eac3"],
    "audioPassthrough": [String](),
    "containers": [String](),
  ]

  /// Codes from the shared protocol. The error's own text can hold the address
  /// of the stream, so it never leaves this function.
  static func failureCode(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "source_open_error" }
    let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
    if error.domain == NSURLErrorDomain || cause?.domain == NSURLErrorDomain {
      return "network_error"
    }
    guard error.domain == AVFoundationErrorDomain else { return "source_open_error" }
    switch AVError.Code(rawValue: error.code) {
    case .decodeFailed, .decoderNotFound, .decoderTemporarilyUnavailable:
      return "video_decode_error"
    case .fileFormatNotRecognized, .failedToParse:
      return "container_error"
    default:
      return "source_open_error"
    }
  }
}
