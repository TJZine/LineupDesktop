import AVFoundation
import Testing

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
