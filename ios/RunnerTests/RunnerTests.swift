import AVFoundation
import Flutter
import Testing
import UIKit

@testable import Runner

struct SessionLoadTests {
  private let uri = "https://plex.example:32400/video/session/1/index.m3u8"

  @Test func acceptsATokenFreeSession() throws {
    let load = try #require(SessionLoad(["uri": uri, "startPaused": true]))
    #expect(load.url.absoluteString == uri)
    #expect(load.startPaused)
  }

  @Test(arguments: [
    "http://plex.example/index.m3u8",
    "https:///index.m3u8",
    "https://user:secret@plex.example/index.m3u8",
    "https://plex.example/index.m3u8?X-Plex-Token=secret",
  ])
  func refusesAnUnsafeAddress(uri: String) {
    #expect(SessionLoad(["uri": uri]) == nil)
  }

  @Test func refusesATokenBesideTheAddress() {
    #expect(SessionLoad(["uri": uri, "plexToken": "secret"]) == nil)
  }
}

struct FailureCodeTests {
  @Test func namesFailuresWithoutTheirText() {
    let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
    let wrapped = NSError(
      domain: AVFoundationErrorDomain, code: AVError.Code.unknown.rawValue,
      userInfo: [NSUnderlyingErrorKey: offline])
    let decode = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.decodeFailed.rawValue)
    #expect(NativePlayer.failureCode(offline) == "network_error")
    #expect(NativePlayer.failureCode(wrapped) == "network_error")
    #expect(NativePlayer.failureCode(decode) == "video_decode_error")
    #expect(NativePlayer.failureCode(nil) == "source_open_error")
  }
}

@MainActor struct AppTests {
  @Test func videoSitsBelowTheFlutterView() throws {
    let app = try #require(UIApplication.shared.delegate as? AppDelegate)
    let video = try #require(app.nativePlayer?.view)
    let window = try #require(video.window)
    #expect(window.subviews.first === video)
    let root = try #require(window.rootViewController as? PlayerViewController)
    #expect(!root.isViewOpaque)
  }
}

@MainActor struct NativePlayerTests {
  private let dart = DartSide()
  private let player: NativePlayer

  init() {
    player = NativePlayer(messenger: dart)
  }

  @Test func refusesCommandsBeforeInitialize() {
    #expect((dart.call("play") as? FlutterError)?.code == "not_initialized")
  }

  @Test func sendsADirectFileBackToDart() {
    _ = dart.call("initialize")
    #expect(dart.call("load", ["loadId": 7, "uri": "https://plex.example/file.mkv"]) == nil)
    #expect(dart.events.last?["failureCode"] as? String == "container_error")
    #expect(dart.events.last?["loadId"] as? Int == 7)
  }

  @Test func confirmsAStop() {
    _ = dart.call("initialize")
    _ = dart.call("stop", ["stopId": 3])
    #expect(dart.events.last?["type"] as? String == "stopResult")
    #expect(dart.events.last?["stopId"] as? Int == 3)
  }

  @Test func hidesAnEmptyRectangleButKeepsItsSize() {
    _ = dart.call("initialize")
    _ = dart.call("setVideoRect", ["left": 1.0, "top": 2.0, "width": 30.0, "height": 40.0])
    #expect(!player.view.isHidden)
    _ = dart.call("setVideoRect", ["left": 0.0, "top": 0.0, "width": 0.0, "height": 0.0])
    #expect(player.view.isHidden)
    #expect(player.view.frame == CGRect(x: 1, y: 2, width: 30, height: 40))
  }
}

/// Stands in for Dart: calls the player's channel and keeps what it sends.
final class DartSide: NSObject, FlutterBinaryMessenger {
  private let codec = FlutterStandardMethodCodec.sharedInstance()
  private var handler: FlutterBinaryMessageHandler?
  private(set) var events: [[String: Any]] = []

  func call(_ method: String, _ arguments: [String: Any]? = nil) -> Any? {
    var result: Any?
    handler?(codec.encode(FlutterMethodCall(methodName: method, arguments: arguments))) {
      [codec] in result = $0.flatMap(codec.decodeEnvelope)
    }
    return result
  }

  func send(onChannel channel: String, message: Data?) {
    guard let message else { return }
    events.append(codec.decodeMethodCall(message).arguments as? [String: Any] ?? [:])
  }

  func send(onChannel channel: String, message: Data?, binaryReply: FlutterBinaryReply?) {
    send(onChannel: channel, message: message)
  }

  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection {
    self.handler = handler
    return 0
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}
