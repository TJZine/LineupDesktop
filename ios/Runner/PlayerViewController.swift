import Flutter
import UIKit

/// The Flutter view, transparent so the native video below it shows through.
final class PlayerViewController: FlutterViewController {
  var barsHidden = false {
    didSet {
      setNeedsStatusBarAppearanceUpdate()
      setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
  }

  override var prefersStatusBarHidden: Bool { barsHidden }
  override var prefersHomeIndicatorAutoHidden: Bool { barsHidden }

  override func viewDidLoad() {
    super.viewDidLoad()
    isViewOpaque = false
    view.backgroundColor = .clear
  }
}
