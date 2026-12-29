import AVKit
import Combine

/// Reports whether the picture stays on after the viewer leaves the app: in a
/// Picture in Picture window, or on a TV over AirPlay.
final class BackgroundPlayback: NSObject, AVPictureInPictureControllerDelegate {
  private let changed: (Bool) -> Void
  private let pictureInPicture: AVPictureInPictureController?
  private var airPlay: AnyCancellable?
  private var inPicture = false { didSet { update() } }
  private var onTV = false { didSet { update() } }
  private var active = false

  init(player: AVPlayer, layer: AVPlayerLayer, changed: @escaping (Bool) -> Void) {
    self.changed = changed
    pictureInPicture = AVPictureInPictureController(playerLayer: layer)
    super.init()
    pictureInPicture?.delegate = self
    pictureInPicture?.canStartPictureInPictureAutomaticallyFromInline = true
    // A channel is live, so its window has no skip buttons.
    pictureInPicture?.requiresLinearPlayback = true
    airPlay = player.publisher(for: \.isExternalPlaybackActive)
      .receive(on: DispatchQueue.main).sink { [weak self] in self?.onTV = $0 }
  }

  private func update() {
    guard active != (inPicture || onTV) else { return }
    active.toggle()
    changed(active)
  }

  // "Will", because Dart hears that the app is leaving at the same moment.
  func pictureInPictureControllerWillStartPictureInPicture(_: AVPictureInPictureController) {
    inPicture = true
  }

  func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
    inPicture = false
  }

  func pictureInPictureController(
    _: AVPictureInPictureController, failedToStartPictureInPictureWithError _: Error
  ) {
    inPicture = false
  }
}
