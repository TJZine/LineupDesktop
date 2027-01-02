import AVFoundation
import UIKit

/// The video, below the Flutter view. Flutter owns touch and accessibility.
final class PlayerLayerView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

  init(player: AVPlayer) {
    super.init(frame: .zero)
    playerLayer.player = player
    isHidden = true
    isUserInteractionEnabled = false
    accessibilityElementsHidden = true
  }

  required init?(coder: NSCoder) { fatalError("PlayerLayerView is created in code.") }
}
