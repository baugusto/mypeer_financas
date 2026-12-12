import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var shield: UIView?

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    guard let window = window else { return }
    if shield == nil {
      let view = UIView(frame: window.bounds)
      view.backgroundColor = .systemBackground
      view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      window.addSubview(view)
      shield = view
    }
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    shield?.removeFromSuperview()
    shield = nil
  }
}
