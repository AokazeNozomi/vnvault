import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private let cover = UIButton(type: .custom)
  private var activation = 0
  private var needsFrame = false

  override init() {
    super.init()
    cover.backgroundColor = .black
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.tintColor = .white
    cover.accessibilityViewIsModal = true
    cover.addTarget(self, action: #selector(requestFrame), for: .touchUpInside)
    NotificationCenter.default.addObserver(self, selector: #selector(shield(_:)),
      name: UIScene.willDeactivateNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(shield(_:)),
      name: UIScene.didEnterBackgroundNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(reveal(_:)),
      name: UIScene.didActivateNotification, object: nil)
  }

  @objc private func shield(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene,
          let window = scene.windows.first(where: {
            $0.rootViewController is FlutterViewController
          }) else { return }
    activation &+= 1
    if notification.name == UIScene.didEnterBackgroundNotification { needsFrame = true }
    cover.setImage(nil, for: .normal)
    cover.isEnabled = false
    cover.frame = window.bounds
    window.addSubview(cover)
  }

  @objc private func reveal(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene,
          scene === cover.window?.windowScene else { return }
    // A biometric prompt deactivates the scene without backgrounding it.
    if needsFrame {
      requestFrame()
    } else {
      cover.removeFromSuperview()
    }
  }

  @objc private func requestFrame() {
    guard let controller = cover.window?.rootViewController as? FlutterViewController else { return }
    cover.isEnabled = false
    cover.setImage(nil, for: .normal)
    activation &+= 1
    let attempt = activation
    let channel = FlutterMethodChannel(
      name: "dev.vnvault/foreground", binaryMessenger: controller.binaryMessenger)
    let finish: (Bool) -> Void = { [weak self] ready in
      guard let self, self.activation == attempt,
            self.cover.window?.windowScene?.activationState == .foregroundActive else { return }
      self.activation &+= 1
      if ready {
        self.needsFrame = false
        self.cover.removeFromSuperview()
      } else {
        self.cover.setImage(UIImage(systemName: "arrow.clockwise"), for: .normal)
        self.cover.isEnabled = true
      }
    }
    channel.invokeMethod("prepare", arguments: nil) { result in
      finish((result as? Bool) == true)
    }
    // An engine interrupted before its Dart handler starts cannot reply.
    // Offer the same retry and ignore any response from the older request.
    DispatchQueue.main.asyncAfter(deadline: .now() + 7) { finish(false) }
  }
}
