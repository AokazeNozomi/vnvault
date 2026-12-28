import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/origins.dart';
import '../../core/platform.dart';
import '../../ui/admin_error.dart';
import 'auth_model.dart';
import 'session_token_store.dart';

final _safeErrorCode = RegExp(r'^[a-z0-9_]{1,64}$');
final _safeCodeChallenge = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final _safeUserCode = RegExp(r'^[A-Za-z0-9-]{1,32}$');
final _controlChars = RegExp(r'[\x00-\x1F\x7F]');

/// Extracts strictly allow-listed and validated device-pairing query parameters
/// so unauthenticated SSO redirects return cleanly to `DeviceApproveView`
/// without forwarding arbitrary query parameters.
Map<String, String> sanitizePairingParams(Map<String, String> raw) {
  if (raw['pair'] != '1') return const {};
  final result = <String, String>{'pair': '1'};
  if (raw['handoff'] == '1') {
    result['handoff'] = '1';
  }
  final deviceName = raw['deviceName']?.trim();
  if (deviceName != null &&
      deviceName.isNotEmpty &&
      deviceName.length <= 80 &&
      !_controlChars.hasMatch(deviceName)) {
    result['deviceName'] = deviceName;
  }
  final codeChallenge = raw['codeChallenge']?.trim();
  if (codeChallenge != null && _safeCodeChallenge.hasMatch(codeChallenge)) {
    result['codeChallenge'] = codeChallenge;
  }
  final userCode = raw['userCode']?.trim();
  if (userCode != null && _safeUserCode.hasMatch(userCode)) {
    result['userCode'] = userCode;
  }
  return result;
}

class _AuthUnauthorized implements Exception {
  const _AuthUnauthorized();
}

/// Manages standard server authentication without access-token login.
///
/// On Web, uses same-origin HttpOnly cookies and suppresses OIDC auto-login
/// when the URL contains `?error=...`. On native platforms, uses device
/// pairing with PKCE S256 (falling back to forward-auth handoff on proxy
/// redirects) or local password sign-in, persisting only the standard token in
/// [SessionTokenStore].
class AuthController extends ChangeNotifier {
  AuthController({
    SessionTokenStore? tokenStore,
    http.Client? httpClient,
    bool? webOverride,
    Uri? baseUriOverride,
    this._verifyCapabilities,
    DateTime Function()? clock,
  }) : _isWeb = webOverride ?? isWeb,
       _tokenStore = tokenStore ?? createSessionTokenStore(null),
       _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _baseUri = baseUriOverride ?? ((webOverride ?? isWeb) ? Uri.base : null),
       _clock = clock ?? DateTime.now {
    if (_isWeb && _baseUri != null) {
      final rawError = _baseUri.queryParameters['error'];
      if (rawError != null && rawError.isNotEmpty) {
        final code = _safeErrorCode.hasMatch(rawError)
            ? rawError
            : 'auth_error';
        _state = _state.copyWith(
          autoLoginSuppressed: true,
          error: code,
        );
      }
    }
  }

  final bool _isWeb;
  final SessionTokenStore _tokenStore;
  final http.Client _http;
  final bool _ownsClient;
  final Uri? _baseUri;
  final Future<AuthStatus> Function(Uri origin, String? token)?
  _verifyCapabilities;
  final DateTime Function() _clock;

  AuthState _state = const AuthState();
  AuthState get state => _state;
  bool get isWebMode => _isWeb;
  bool _disposed = false;

  Uri get _sameOrigin {
    final base = _baseUri ?? Uri.base;
    return parseServerOrigin(base.origin);
  }

  void _setState(AuthState next) {
    _state = next;
    if (!_disposed) notifyListeners();
  }

  bool _isRedirect(int statusCode) =>
      statusCode == 301 ||
      statusCode == 302 ||
      statusCode == 303 ||
      statusCode == 307 ||
      statusCode == 308;

  static Uri _authOrigin(Uri origin) {
    final isLoopback =
        origin.host == '127.0.0.1' ||
        origin.host == '::1' ||
        origin.host == 'localhost';
    return origin.scheme == 'http' && isLoopback && origin.port == 8080
        ? origin.replace(port: 8082)
        : origin;
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, Object?>? body,
    String? bearerToken,
    Map<String, String>? headers,
    bool followRedirects = false,
  }) async {
    final request = http.Request(method, uri)..followRedirects = followRedirects;
    if (headers != null) {
      request.headers.addAll(headers);
    }
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (bearerToken != null && bearerToken.isNotEmpty) {
      request.headers['authorization'] = 'Bearer $bearerToken';
    }
    final streamed = await _http.send(request);
    return http.Response.fromStream(streamed);
  }

  Map<String, dynamic> _decodeObject(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return decoded;
  }

  Future<AuthStatus> _fetchCapabilities(Uri origin, String? token) async {
    final custom = _verifyCapabilities;
    if (custom != null) return custom(origin, token);
    final isDirectLocal = origin.scheme == 'http' && origin.port == 8080;
    final endpoint = isDirectLocal
        ? origin.resolve('library/capabilities')
        : origin.resolve('api/rpc/library/capabilities');
    final response = await _send(
      'POST',
      endpoint,
      body: const {},
      bearerToken: _isWeb ? null : token,
    );
    if (response.statusCode == 401) throw const _AuthUnauthorized();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Capabilities request failed (${response.statusCode})');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is String) {
      return AuthStatus.fromJson(
        _decodeObject(decoded),
        defaultAuthenticated: true,
      );
    }
    if (decoded is Map<String, dynamic>) {
      return AuthStatus.fromJson(decoded, defaultAuthenticated: true);
    }
    throw const FormatException('Invalid capabilities response');
  }

  String _defaultDeviceName(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isNotEmpty && trimmed.length <= 80) return trimmed;
    if (isWindows) return 'VNVault Windows';
    if (isLinux) return 'VNVault Linux';
    if (isIOS) return 'VNVault iOS';
    return 'VNVault Device';
  }

  // ---------------------------------------------------------------------------
  // Native startup & session management
  // ---------------------------------------------------------------------------

  /// Restores the last saved native session token and verifies it against
  /// `library.capabilities`. On `401`, removes only the dead token and falls
  /// back to local-only mode without touching `LocalWorkspaceDatabase`.
  Future<void> restoreSession() async {
    if (_isWeb) {
      await refreshStatus();
      return;
    }
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final origin = await _tokenStore.readLastOrigin();
      if (origin == null) {
        _setState(_state.copyWith(busy: false, isConnected: false));
        return;
      }
      final token = await _tokenStore.read(origin);
      if (token == null || token.isEmpty) {
        _setState(_state.copyWith(busy: false, isConnected: false));
        return;
      }
      try {
        final caps = await _fetchCapabilities(origin, token);
        _setState(
          _state.copyWith(
            busy: false,
            isConnected: true,
            isAdmin: caps.admin,
            origin: origin,
            token: token,
            capabilities: caps,
            clearError: true,
            clearPairing: true,
          ),
        );
      } on _AuthUnauthorized {
        await _tokenStore.delete(origin);
        _setState(
          _state.copyWith(
            busy: false,
            isConnected: false,
            isAdmin: false,
            clearOrigin: true,
            clearToken: true,
            clearCapabilities: true,
            clearError: true,
          ),
        );
      }
    } on Object {
      // Remain usable offline with the saved token intact; only 401 clears it.
      _setState(
        _state.copyWith(
          busy: false,
          isConnected: false,
          isAdmin: false,
          clearToken: true,
          clearCapabilities: true,
          clearError: true,
        ),
      );
    }
  }

  Future<void> _acceptNativeToken(Uri origin, String token) async {
    final caps = await _fetchCapabilities(origin, token);
    await _tokenStore.write(origin, token);
    await _tokenStore.writeLastOrigin(origin);
    _setState(
      _state.copyWith(
        busy: false,
        isConnected: true,
        isAdmin: caps.admin,
        origin: origin,
        token: token,
        capabilities: caps,
        clearPairing: true,
        clearError: true,
      ),
    );
  }

  /// Starts native PKCE S256 device pairing via `POST /auth/device/start`.
  /// If a forward-auth proxy responds with a redirect (`302`), switches to
  /// handoff mode with a `handoffUri`.
  Future<DevicePairingSession?> startDevicePairing(
    Uri rawOrigin, {
    String? deviceName,
  }) async {
    if (_isWeb) {
      throw UnsupportedError('Device pairing is only used on native clients');
    }
    final origin = parseServerOrigin(rawOrigin.toString());
    final authBase = _authOrigin(origin);
    final name = _defaultDeviceName(deviceName);
    final pkce = generatePkcePair();
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        authBase.resolve('auth/device/start'),
        body: {'deviceName': name, 'codeChallenge': pkce.challenge},
      );
      if (_isRedirect(response.statusCode)) {
        final handoffUri = authBase.resolveUri(
          Uri(
            path: '/',
            queryParameters: {
              'pair': '1',
              'handoff': '1',
              'deviceName': name,
              'codeChallenge': pkce.challenge,
            },
          ),
        );
        final session = DevicePairingSession(
          origin: origin,
          deviceName: name,
          codeVerifier: pkce.verifier,
          codeChallenge: pkce.challenge,
          handoffUri: handoffUri,
          expiresAt: _clock().add(const Duration(seconds: 60)),
          interval: const Duration(seconds: 2),
          handoff: true,
        );
        _setState(_state.copyWith(busy: false, pairing: session));
        return session;
      }
      if (response.statusCode != 200) {
        _setState(
          _state.copyWith(busy: false, error: 'pairing_start_failed'),
        );
        return null;
      }
      final data = _decodeObject(response.body);
      final deviceCode = data['deviceCode'] as String?;
      final userCode = data['userCode'] as String?;
      final verificationRaw = data['verificationUri'] as String?;
      final expiresIn = (data['expiresIn'] as num?)?.toInt() ?? 300;
      final intervalSeconds = (data['interval'] as num?)?.toInt() ?? 2;
      if (deviceCode == null ||
          deviceCode.isEmpty ||
          userCode == null ||
          userCode.isEmpty) {
        throw const FormatException('Incomplete device pairing response');
      }
      final parsedVerification = verificationRaw == null
          ? null
          : Uri.tryParse(verificationRaw);
      final safeVerification =
          parsedVerification != null &&
              parsedVerification.hasAuthority &&
              parsedVerification.origin == authBase.origin
          ? parsedVerification
          : authBase.resolve('?pair=1');
      final session = DevicePairingSession(
        origin: origin,
        deviceName: name,
        codeVerifier: pkce.verifier,
        codeChallenge: pkce.challenge,
        deviceCode: deviceCode,
        userCode: userCode,
        verificationUri: safeVerification,
        expiresAt: _clock().add(Duration(seconds: expiresIn)),
        interval: Duration(seconds: intervalSeconds),
        handoff: false,
      );
      _setState(_state.copyWith(busy: false, pairing: session));
      return session;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'pairing_start_failed'));
      return null;
    }
  }

  /// Polls `POST /auth/device/poll` for an active standard pairing session.
  /// Returns `true` when paired and connected, `false` while pending or failed.
  Future<bool> pollDevicePairing() async {
    final pairing = _state.pairing;
    if (_isWeb || pairing == null || pairing.handoff) return false;
    final deviceCode = pairing.deviceCode;
    if (deviceCode == null || deviceCode.isEmpty) return false;
    try {
      final response = await _send(
        'POST',
        _authOrigin(pairing.origin).resolve('auth/device/poll'),
        body: {
          'deviceCode': deviceCode,
          'codeVerifier': pairing.codeVerifier,
        },
      );
      if (response.statusCode == 202) return false;
      if (response.statusCode == 403) {
        _setState(_state.copyWith(clearPairing: true, error: 'pairing_denied'));
        return false;
      }
      if (response.statusCode != 200) {
        _setState(_state.copyWith(error: 'pairing_poll_failed'));
        return false;
      }
      final data = _decodeObject(response.body);
      if (data['status'] == 'pending') return false;
      final token = data['token'];
      if (token is! String || token.isEmpty) {
        throw const FormatException('Missing pairing token');
      }
      await _acceptNativeToken(pairing.origin, token);
      return true;
    } on Object {
      _setState(_state.copyWith(error: 'pairing_poll_failed'));
      return false;
    }
  }

  /// Exchanges a browser-issued handoff pairing code for a native token.
  Future<bool> completeHandoff(String pairingCode) async {
    final pairing = _state.pairing;
    final code = pairingCode.trim();
    if (_isWeb || pairing == null || code.isEmpty) return false;
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        _authOrigin(pairing.origin).resolve('auth/device/poll'),
        body: {
          'pairingCode': code,
          'codeVerifier': pairing.codeVerifier,
        },
      );
      if (response.statusCode != 200) {
        _setState(_state.copyWith(busy: false, error: 'handoff_failed'));
        return false;
      }
      final data = _decodeObject(response.body);
      final token = data['token'];
      if (token is! String || token.isEmpty) {
        throw const FormatException('Missing pairing token');
      }
      await _acceptNativeToken(pairing.origin, token);
      return true;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'handoff_failed'));
      return false;
    }
  }

  void cancelPairing() {
    _setState(_state.copyWith(clearPairing: true, clearError: true));
  }

  /// Signs in on native platforms with a local username and password via
  /// `POST /auth/device/login`.
  Future<bool> signInWithPassword(
    Uri rawOrigin,
    String username,
    String password, {
    String? deviceName,
  }) async {
    if (_isWeb) return loginLocal(username, password);
    final origin = parseServerOrigin(rawOrigin.toString());
    final name = _defaultDeviceName(deviceName);
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        _authOrigin(origin).resolve('auth/device/login'),
        body: {
          'username': username.trim(),
          'password': password,
          'deviceName': name,
        },
      );
      if (response.statusCode != 200) {
        _setState(_state.copyWith(busy: false, error: 'login_failed'));
        return false;
      }
      final data = _decodeObject(response.body);
      final token = data['token'];
      if (token is! String || token.isEmpty) {
        throw const FormatException('Missing login token');
      }
      await _acceptNativeToken(origin, token);
      return true;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'login_failed'));
      return false;
    }
  }

  /// Revokes the active native token (best effort), clears stored token and
  /// last origin, and returns cleanly to local-only mode.
  Future<void> disconnect() async {
    if (_isWeb) {
      await logout();
      return;
    }
    final origin = _state.origin;
    final token = _state.token;
    if (origin != null && token != null && token.isNotEmpty) {
      try {
        await _send(
          'POST',
          _authOrigin(origin).resolve('auth/device/logout'),
          body: const {},
          bearerToken: token,
        );
      } on Object {
        // Best-effort remote self-revoke; local state always clears.
      }
    }
    if (origin != null) {
      await _tokenStore.delete(origin);
    }
    await _tokenStore.clearLastOrigin();
    _setState(
      const AuthState(),
    );
  }

  // ---------------------------------------------------------------------------
  // Web same-origin cookie flows
  // ---------------------------------------------------------------------------

  Uri oidcLoginUri({Map<String, String>? pairingParams}) {
    final base = _sameOrigin.resolve('auth/oidc/login');
    final allowed = pairingParams == null
        ? const <String, String>{}
        : sanitizePairingParams(pairingParams);
    if (allowed.isEmpty) return base;
    return base.replace(queryParameters: allowed);
  }

  Future<AuthStatus?> refreshStatus() async {
    if (!_isWeb) return _state.capabilities;
    _setState(_state.copyWith(busy: true));
    try {
      final response = await _send(
        'GET',
        _sameOrigin.resolve('auth/status'),
        headers: const {'cache-control': 'no-store'},
      );
      if (response.statusCode != 200) {
        _setState(_state.copyWith(busy: false, error: 'status_failed'));
        return null;
      }
      final status = AuthStatus.fromJson(_decodeObject(response.body));
      _setState(
        _state.copyWith(
          busy: false,
          isConnected: status.authenticated,
          isAdmin: status.admin,
          origin: _sameOrigin,
          capabilities: status,
          clearToken: true,
        ),
      );
      return status;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'status_failed'));
      return null;
    }
  }

  Future<bool> loginLocal(String username, String password) async {
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        _sameOrigin.resolve('auth/login'),
        body: {'username': username.trim(), 'password': password},
      );
      if (response.statusCode != 200) {
        _setState(_state.copyWith(busy: false, error: 'login_failed'));
        return false;
      }
      await refreshStatus();
      return _state.isConnected;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'login_failed'));
      return false;
    }
  }

  Future<bool> setupLocal(String username, String password) async {
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        _sameOrigin.resolve('auth/setup'),
        body: {'username': username.trim(), 'password': password},
      );
      if (response.statusCode != 200) {
        _setState(_state.copyWith(busy: false, error: 'setup_failed'));
        return false;
      }
      await refreshStatus();
      return _state.isConnected;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'setup_failed'));
      return false;
    }
  }

  Future<Uri?> logout() async {
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        _sameOrigin.resolve('auth/logout'),
        body: const {},
      );
      Uri? redirect;
      if (response.statusCode == 200) {
        final data = _decodeObject(response.body);
        final rawRedirect = data['redirect'];
        if (rawRedirect is String && rawRedirect.isNotEmpty) {
          redirect = Uri.tryParse(rawRedirect);
        }
      }
      _setState(
        AuthState(
          origin: _sameOrigin,
          autoLoginSuppressed: _state.autoLoginSuppressed,
        ),
      );
      return redirect;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'logout_failed'));
      return null;
    }
  }

  Future<bool> changePassword({
    required String password,
    String? currentPassword,
    String? username,
  }) async {
    _setState(_state.copyWith(busy: true, clearError: true));
    try {
      final response = await _send(
        'POST',
        _sameOrigin.resolve('auth/password'),
        body: {
          'password': password,
          'currentPassword': ?currentPassword,
          'username': ?username?.trim(),
        },
      );
      if (response.statusCode != 200) {
        _setState(
          _state.copyWith(busy: false, error: 'password_change_failed'),
        );
        return false;
      }
      await refreshStatus();
      return true;
    } on Object {
      _setState(_state.copyWith(busy: false, error: 'password_change_failed'));
      return false;
    }
  }

  Future<List<AuthApiKey>> listApiKeys() async {
    final response = await _send('GET', _sameOrigin.resolve('auth/api-keys'));
    if (response.statusCode != 200) {
      throw AdminStatusError(response.statusCode);
    }
    final data = _decodeObject(response.body);
    final keys = data['keys'];
    if (keys is! List) return const [];
    return keys
        .whereType<Map<String, dynamic>>()
        .map(AuthApiKey.fromJson)
        .toList();
  }

  Future<({String id, String token})> createApiKey({
    required String name,
    required List<String> scopes,
  }) async {
    final response = await _send(
      'POST',
      _sameOrigin.resolve('auth/api-keys'),
      body: {'name': name.trim(), 'scopes': scopes},
    );
    if (response.statusCode != 200) {
      throw AdminStatusError(response.statusCode);
    }
    final data = _decodeObject(response.body);
    final id = data['id'];
    final token = data['token'];
    if (id is! String || token is! String) {
      throw const FormatException('Invalid API key response');
    }
    return (id: id, token: token);
  }

  Future<void> revokeApiKey(String id) async {
    final response = await _send(
      'POST',
      _sameOrigin.resolve('auth/api-keys/revoke'),
      body: {'id': id},
    );
    if (response.statusCode != 200) {
      throw AdminStatusError(response.statusCode);
    }
  }

  Future<String> authorizeDevice({
    required String userCode,
    required bool approve,
  }) async {
    final response = await _send(
      'POST',
      _sameOrigin.resolve('auth/device/authorize'),
      body: {'userCode': userCode.trim(), 'approve': approve},
    );
    if (response.statusCode != 200) {
      throw AdminStatusError(response.statusCode);
    }
    final data = _decodeObject(response.body);
    return data['status'] is String ? data['status'] as String : 'ok';
  }

  Future<({String pairingCode, int expiresIn})> createHandoffPairing({
    required String deviceName,
    required String codeChallenge,
  }) async {
    final response = await _send(
      'POST',
      _sameOrigin.resolve('auth/device/authorize'),
      body: {
        'handoff': true,
        'deviceName': deviceName.trim(),
        'codeChallenge': codeChallenge,
      },
    );
    if (response.statusCode != 200) {
      throw AdminStatusError(response.statusCode);
    }
    final data = _decodeObject(response.body);
    final code = data['pairingCode'];
    final expiresIn = (data['expiresIn'] as num?)?.toInt() ?? 60;
    if (code is! String || code.isEmpty) {
      throw const FormatException('Invalid handoff response');
    }
    return (pairingCode: code, expiresIn: expiresIn);
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ownsClient) _http.close();
    super.dispose();
  }
}
