import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var profileChannel: FlutterMethodChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    profileChannel = FlutterMethodChannel(
      name: "dev.vnvault/profile", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    profileChannel?.setMethodCallHandler { call, result in
      // Keychain authorization can block until the owner responds.
      DispatchQueue.global(qos: .userInitiated).async {
        let value = LockedProfile.handle(call)
        DispatchQueue.main.async { result(value) }
      }
    }
  }
}

private enum LockedProfile {
  static func handle(_ call: FlutterMethodCall) -> Any? {
    let failure = FlutterError(code: "unavailable", message: "Cannot open profile", details: nil)
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "dev.vnvault.profile",
      kSecAttrAccount as String: "address",
    ]
    switch call.method {
    case "read":
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var value: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &value)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess, let data = value as? Data,
            let address = String(data: data, encoding: .utf8) else { return failure }
      return address
    case "create":
      guard let address = call.arguments as? String, address.utf8.count < 4096,
            let access = SecAccessControlCreateWithFlags(nil,
              kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
      else { return failure }
      query[kSecAttrAccessControl as String] = access
      query[kSecValueData as String] = Data(address.utf8)
      guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { return failure }
      return nil
    default:
      return FlutterMethodNotImplemented
    }
  }
}
