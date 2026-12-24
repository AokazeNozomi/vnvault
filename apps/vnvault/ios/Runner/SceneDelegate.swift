import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private let cover = UIView()

  override init() {
    super.init()
    NotificationCenter.default.addObserver(self, selector: #selector(shield(_:)),
      name: UIScene.willDeactivateNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(reveal(_:)),
      name: UIScene.didActivateNotification, object: nil)
  }

  @objc private func shield(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene,
          let window = scene.windows.first(where: { $0.isKeyWindow }) else { return }
    cover.frame = window.bounds
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.backgroundColor = .black
    window.addSubview(cover)
  }

  @objc private func reveal(_ notification: Notification) {
    cover.removeFromSuperview()
  }
}
