import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    guard let window, let controller = window.rootViewController as? PlayerViewController,
      let app = UIApplication.shared.delegate as? AppDelegate
    else { return }
    app.nativePlayer?.attach(to: window, below: controller)
  }
}
