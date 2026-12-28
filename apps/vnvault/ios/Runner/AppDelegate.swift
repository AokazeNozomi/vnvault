import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var profileChannel: FlutterMethodChannel?
  private var sessionChannel: FlutterMethodChannel?
  private var linksChannel: FlutterMethodChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    profileChannel = FlutterMethodChannel(
      name: "dev.vnvault/profile", binaryMessenger: messenger)
    profileChannel?.setMethodCallHandler { call, result in
      // Keychain authorization can block until the owner responds.
      DispatchQueue.global(qos: .userInitiated).async {
        let value = LockedProfile.handle(call)
        DispatchQueue.main.async { result(value) }
      }
    }
    sessionChannel = FlutterMethodChannel(
      name: "dev.vnvault/session", binaryMessenger: messenger)
    sessionChannel?.setMethodCallHandler { call, result in
      DispatchQueue.global(qos: .userInitiated).async {
        let value = SessionKeychain.handle(call)
        DispatchQueue.main.async { result(value) }
      }
    }
    linksChannel = FlutterMethodChannel(
      name: "dev.vnvault/links", binaryMessenger: messenger)
    linksChannel?.setMethodCallHandler { call, result in
      guard call.method == "open" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let raw = call.arguments as? String,
            let url = ExternalLinks.validatedHttpsUrl(raw) else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { opened in
          result(opened)
        }
      }
    }
  }
}

private enum ExternalLinks {
  static func validatedHttpsUrl(_ raw: String) -> URL? {
    if raw.isEmpty || raw.count > 2048 { return nil }
    if raw.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7f }) {
      return nil
    }
    if raw.contains("\\") || raw.lowercased().contains("%5c") { return nil }
    guard let components = URLComponents(string: raw),
          components.scheme?.lowercased() == "https",
          let host = components.host, !host.isEmpty,
          components.user == nil,
          components.password == nil,
          let url = components.url,
          url.absoluteString.count <= 2048 else {
      return nil
    }
    if let port = components.port, port < 1 || port > 65535 { return nil }
    return url
  }
}

private enum SessionKeychain {
  private static let service = "dev.vnvault.session"

  private static func isValidAccount(_ account: String) -> Bool {
    guard account.count == 64 else { return false }
    return account.unicodeScalars.allSatisfy {
      ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
    }
  }

  static func handle(_ call: FlutterMethodCall) -> Any? {
    let failure = FlutterError(code: "unavailable", message: "Cannot access session", details: nil)
    func baseQuery(_ account: String) -> [String: Any] {
      [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
      ]
    }
    switch call.method {
    case "read":
      guard let account = call.arguments as? String, isValidAccount(account) else {
        return failure
      }
      var query = baseQuery(account)
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var value: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &value)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess, let data = value as? Data,
            let token = String(data: data, encoding: .utf8) else { return failure }
      return token
    case "write":
      guard let args = call.arguments as? [String: Any],
            let account = args["account"] as? String, isValidAccount(account),
            let token = args["token"] as? String, !token.isEmpty,
            token.utf8.count <= 4096 else {
        return failure
      }
      let deleteQuery = baseQuery(account)
      let deleteStatus = SecItemDelete(deleteQuery as CFDictionary)
      guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
        return failure
      }
      var query = baseQuery(account)
      query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      query[kSecValueData as String] = Data(token.utf8)
      guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else {
        return failure
      }
      return nil
    case "delete":
      guard let account = call.arguments as? String, isValidAccount(account) else {
        return failure
      }
      let status = SecItemDelete(baseQuery(account) as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        return failure
      }
      return nil
    default:
      return FlutterMethodNotImplemented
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
