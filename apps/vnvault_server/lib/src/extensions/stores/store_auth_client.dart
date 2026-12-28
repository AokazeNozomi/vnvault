import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';
import '../../filesystem/random_token.dart';
import '../domain/types.dart';
import '../runtime/provider_transport.dart';

final _formContentType = ContentType('application', 'x-www-form-urlencoded');
final _mergePatchContentType = ContentType('application', 'merge-patch+json');

sealed class JastLoginResult {
  const JastLoginResult();
}

final class JastLoginTokens extends JastLoginResult {
  const JastLoginTokens({
    required this.accessToken,
    required this.expiresAt,
    this.refreshToken,
  });
  final String accessToken;
  final DateTime expiresAt;
  final String? refreshToken;
}

final class JastTwoFactorChallenge extends JastLoginResult {
  const JastTwoFactorChallenge({
    required this.state,
    required this.methods,
    required this.expiresAt,
  });
  final String state;
  final List<String> methods;
  final DateTime expiresAt;
}

final class JastMagicLinkChallenge extends JastLoginResult {
  const JastMagicLinkChallenge({
    required this.state,
    required this.pairingNumber,
    required this.expiresAt,
  });
  final String state;
  final int pairingNumber;
  final DateTime expiresAt;
}

sealed class JastMagicLinkPollResult {
  const JastMagicLinkPollResult();
}

final class JastMagicLinkPending extends JastMagicLinkPollResult {
  const JastMagicLinkPending({
    required this.state,
    required this.pairingNumber,
    required this.expiresAt,
  });
  final String state;
  final int pairingNumber;
  final DateTime expiresAt;
}

final class JastMagicLinkApproved extends JastMagicLinkPollResult {
  const JastMagicLinkApproved({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.email,
  });
  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAt;
  final String email;
}

final class JastMagicLinkTwoFactor extends JastMagicLinkPollResult {
  const JastMagicLinkTwoFactor({
    required this.state,
    required this.methods,
    required this.expiresAt,
  });
  final String state;
  final List<String> methods;
  final DateTime expiresAt;
}

/// Handles official store OAuth2 exchanges, token refreshes, and credential
/// logins via [ProviderTransport] so every call inherits SSRF public-IP
/// pinning, TLS SNI checks, timeouts, and `followRedirects = false`.
class StoreAuthClient {
  StoreAuthClient({
    String? gogClientId,
    String? gogClientSecret,
    String? gogRedirectUri,
    String? itchClientId,
    String? itchRedirectUri,
    ProviderTransport? transport,
    DateTime Function()? clock,
  }) : gogClientId = (gogClientId != null && gogClientId.isNotEmpty)
           ? gogClientId
           : defaultGogClientId,
       gogClientSecret =
           (gogClientSecret != null && gogClientSecret.isNotEmpty)
           ? gogClientSecret
           : defaultGogClientSecret,
       gogRedirectUri = (gogRedirectUri != null && gogRedirectUri.isNotEmpty)
           ? gogRedirectUri
           : defaultGogRedirectUri,
       itchClientId = (itchClientId != null && itchClientId.isNotEmpty)
           ? itchClientId
           : null,
       itchRedirectUri = (itchRedirectUri != null && itchRedirectUri.isNotEmpty)
           ? itchRedirectUri
           : defaultItchRedirectUri,
       _transport = transport ?? ProviderTransport(),
       _clock = clock ?? (() => DateTime.now().toUtc());

  factory StoreAuthClient.fromEnvironment(
    Map<String, String> env, {
    ProviderTransport? transport,
  }) => StoreAuthClient(
    gogClientId: env['GOG_OAUTH_CLIENT_ID']?.trim(),
    gogClientSecret: env['GOG_OAUTH_CLIENT_SECRET']?.trim(),
    gogRedirectUri: env['GOG_OAUTH_REDIRECT_URI']?.trim(),
    itchClientId: env['ITCH_OAUTH_CLIENT_ID']?.trim(),
    itchRedirectUri: env['ITCH_OAUTH_REDIRECT_URI']?.trim(),
    transport: transport,
  );

  // Public GOG Galaxy desktop OAuth client pair used by open-source launchers.
  static const defaultGogClientId = '46899977096215655';
  static const defaultGogClientSecret =
      '9d85c43b1482497dbbce61f6e4aa173a433796eeae2ca8c5f6129f2dc4de46d9';
  static const defaultGogRedirectUri =
      'https://embed.gog.com/on_login_success?origin=client';
  static const defaultItchRedirectUri = 'urn:ietf:wg:oauth:2.0:oob';

  static const _pkceLimit = 64;
  static const _pkceTtl = Duration(minutes: 10);
  static const _challengeLimit = 64;
  static const _challengeTtl = Duration(minutes: 10);
  static const _magicLinkTtl = Duration(minutes: 15);

  /// Derives the 2-digit pairing confirmation number (`10..99`) from the
  /// unsigned big-endian uint32 prefix of `SHA-256(pairingSecret)`.
  static int jastPairingNumber(String pairingSecret) {
    final bytes = sha256.convert(utf8.encode(pairingSecret)).bytes;
    final prefix =
        (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
    return 10 + (prefix % 90);
  }

  final String gogClientId;
  final String gogClientSecret;
  final String gogRedirectUri;
  final String? itchClientId;
  final String itchRedirectUri;
  final ProviderTransport _transport;
  final DateTime Function() _clock;

  final _pendingItchPkce = <String, ({String verifier, DateTime expiresAt})>{};
  final _pendingJastChallenges =
      <
        String,
        ({
          String challenge,
          String email,
          String accountId,
          DateTime expiresAt,
          int attemptsLeft,
        })
      >{};
  final _pendingJastMagicLinks =
      <
        String,
        ({
          String pairingSecret,
          String email,
          String accountId,
          int pairingNumber,
          DateTime expiresAt,
        })
      >{};

  bool get itchOAuthAvailable =>
      itchClientId != null && itchClientId!.isNotEmpty;

  void _pruneExpiredPkce() {
    final now = _clock();
    _pendingItchPkce.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));
  }

  void _pruneExpiredChallenges() {
    final now = _clock();
    _pendingJastChallenges.removeWhere(
      (_, entry) => !entry.expiresAt.isAfter(now),
    );
  }

  void _pruneExpiredMagicLinks() {
    final now = _clock();
    _pendingJastMagicLinks.removeWhere(
      (_, entry) => !entry.expiresAt.isAfter(now),
    );
  }

  List<String> _parseJastMethods(Object? rawMethods) {
    final parsedMethods = rawMethods is List
        ? [
            for (final item in rawMethods)
              if (item is String &&
                  !controlCharactersPattern.hasMatch(item) &&
                  item.trim().isNotEmpty &&
                  item.trim().length <= 64 &&
                  item.trim().codeUnits.every((c) => c >= 0x20 && c <= 0x7e))
                item.trim(),
          ]
        : const <String>[];
    return parsedMethods.isEmpty ? const ['email'] : parsedMethods;
  }

  JastTwoFactorChallenge _registerJastTwoFactorChallenge(
    Json payload, {
    required String email,
    required String accountId,
  }) {
    final challenge = payload['challenge'];
    if (challenge is! String ||
        controlCharactersPattern.hasMatch(challenge) ||
        challenge.trim().isEmpty ||
        challenge.trim().length > 4096) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final methods = _parseJastMethods(payload['methods']);
    final rawExpiresIn = payload['expiresIn'];
    final seconds = rawExpiresIn is int
        ? rawExpiresIn.clamp(1, _challengeTtl.inSeconds)
        : _challengeTtl.inSeconds;
    final expiresAt = _clock().add(Duration(seconds: seconds));
    _pruneExpiredChallenges();
    if (_pendingJastChallenges.length >= _challengeLimit) {
      throw StateError('Too many pending 2FA flows');
    }
    final state = randomBase64UrlToken(24, false);
    _pendingJastChallenges[state] = (
      challenge: challenge.trim(),
      email: email,
      accountId: accountId,
      expiresAt: expiresAt,
      attemptsLeft: 5,
    );
    return JastTwoFactorChallenge(
      state: state,
      methods: methods,
      expiresAt: expiresAt,
    );
  }

  Json startGogOAuth() {
    final uri = Uri.https('auth.gog.com', '/auth', {
      'client_id': gogClientId,
      'redirect_uri': gogRedirectUri,
      'response_type': 'code',
      'layout': 'client2',
    });
    return {
      'authorizeUrl': uri.toString(),
      'redirectUri': gogRedirectUri,
      'mode': 'oauth_code',
    };
  }

  Json startItchOAuth() {
    final clientId = itchClientId;
    if (clientId == null || clientId.isEmpty) {
      throw StateError('itch.io OAuth is not configured');
    }
    _pruneExpiredPkce();
    if (_pendingItchPkce.length >= _pkceLimit) {
      throw StateError('Too many pending OAuth flows');
    }
    final state = randomBase64UrlToken(24, false);
    final verifier = randomBase64UrlToken(48, false);
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    _pendingItchPkce[state] = (
      verifier: verifier,
      expiresAt: _clock().add(_pkceTtl),
    );
    final uri = Uri.https('itch.io', '/user/oauth', {
      'client_id': clientId,
      'scope': 'profile:owned game:view:uploads',
      'response_type': 'code',
      'redirect_uri': itchRedirectUri,
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    });
    return {
      'authorizeUrl': uri.toString(),
      'state': state,
      'redirectUri': itchRedirectUri,
      'mode': 'oauth_pkce',
    };
  }

  String _extractGogCode(String codeOrUrl) {
    final trimmed = codeOrUrl.trim();
    String candidate = trimmed;
    if (trimmed.startsWith('https://')) {
      final parsed = Uri.tryParse(trimmed);
      final expectedHost = Uri.tryParse(gogRedirectUri)?.host;
      if (parsed == null ||
          parsed.scheme != 'https' ||
          expectedHost == null ||
          parsed.host != expectedHost) {
        throw const FormatException('Invalid GOG authorization URL');
      }
      candidate = parsed.queryParameters['code']?.trim() ?? '';
    }
    if (!asciiCodePattern.hasMatch(candidate)) {
      throw const FormatException('Invalid authorization code');
    }
    return candidate;
  }

  Future<({String accessToken, String refreshToken, DateTime expiresAt})>
  exchangeGogCode(String codeOrUrl) async {
    final code = _extractGogCode(codeOrUrl);
    final body = Uri(
      queryParameters: {
        'client_id': gogClientId,
        'client_secret': gogClientSecret,
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': gogRedirectUri,
      },
    ).query;
    final Json payload;
    try {
      final raw = await _transport.read(
        Uri.https('auth.gog.com', '/token'),
        body: body,
        contentType: _formContentType,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(raw) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        throw const FormatException('Authorization rejected');
      }
      rethrow;
    }
    final accessToken = payload['access_token'];
    final refreshToken = payload['refresh_token'];
    final expiresIn = payload['expires_in'];
    if (accessToken is! String ||
        !asciiTokenPattern.hasMatch(accessToken) ||
        refreshToken is! String ||
        !asciiTokenPattern.hasMatch(refreshToken)) {
      throw const FormatException('Invalid GOG token response');
    }
    final seconds = (expiresIn is int && expiresIn > 0) ? expiresIn : 3600;
    return (
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: _clock().add(Duration(seconds: seconds)),
    );
  }

  Future<({String accessToken, String refreshToken, DateTime expiresAt})>
  refreshGogToken(String refreshToken) async {
    if (!asciiTokenPattern.hasMatch(refreshToken)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final body = Uri(
      queryParameters: {
        'client_id': gogClientId,
        'client_secret': gogClientSecret,
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      },
    ).query;
    final Json payload;
    try {
      final raw = await _transport.read(
        Uri.https('auth.gog.com', '/token'),
        body: body,
        contentType: _formContentType,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(raw) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      rethrow;
    }
    final accessToken = payload['access_token'];
    final rotated = payload['refresh_token'];
    final expiresIn = payload['expires_in'];
    if (accessToken is! String || !asciiTokenPattern.hasMatch(accessToken)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final nextRefresh =
        (rotated is String && asciiTokenPattern.hasMatch(rotated))
        ? rotated
        : refreshToken;
    final seconds = (expiresIn is int && expiresIn > 0) ? expiresIn : 3600;
    return (
      accessToken: accessToken,
      refreshToken: nextRefresh,
      expiresAt: _clock().add(Duration(seconds: seconds)),
    );
  }

  Future<({String accessToken, String? refreshToken, DateTime? expiresAt})>
  exchangeItchCode(String code, String state) async {
    final clientId = itchClientId;
    if (clientId == null || clientId.isEmpty) {
      throw StateError('itch.io OAuth is not configured');
    }
    _pruneExpiredPkce();
    final pending = _pendingItchPkce.remove(state);
    if (pending == null) {
      throw const FormatException('Invalid or expired OAuth state');
    }
    if (!asciiCodePattern.hasMatch(code)) {
      throw const FormatException('Invalid authorization code');
    }
    final body = Uri(
      queryParameters: {
        'grant_type': 'authorization_code',
        'client_id': clientId,
        'code': code,
        'redirect_uri': itchRedirectUri,
        'code_verifier': pending.verifier,
      },
    ).query;
    final Json payload;
    try {
      final raw = await _transport.read(
        Uri.https('api.itch.io', '/oauth/token'),
        body: body,
        contentType: _formContentType,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(raw) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        throw const FormatException('Authorization rejected');
      }
      rethrow;
    }
    final accessToken = payload['access_token'];
    final refreshToken = payload['refresh_token'];
    final expiresIn = payload['expires_in'];
    if (accessToken is! String || !asciiTokenPattern.hasMatch(accessToken)) {
      throw const FormatException('Invalid itch.io token response');
    }
    final validRefresh =
        refreshToken is String && asciiTokenPattern.hasMatch(refreshToken)
        ? refreshToken
        : null;
    final expiresAt = (expiresIn is int && expiresIn > 0)
        ? _clock().add(Duration(seconds: expiresIn))
        : null;
    return (
      accessToken: accessToken,
      refreshToken: validRefresh,
      expiresAt: expiresAt,
    );
  }

  Future<({String accessToken, String refreshToken, DateTime? expiresAt})>
  refreshItchToken(String refreshToken) async {
    final clientId = itchClientId;
    if (clientId == null ||
        clientId.isEmpty ||
        !asciiTokenPattern.hasMatch(refreshToken)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final body = Uri(
      queryParameters: {
        'grant_type': 'refresh_token',
        'client_id': clientId,
        'refresh_token': refreshToken,
      },
    ).query;
    final Json payload;
    try {
      final raw = await _transport.read(
        Uri.https('api.itch.io', '/oauth/token'),
        body: body,
        contentType: _formContentType,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(raw) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      rethrow;
    }
    final accessToken = payload['access_token'];
    final rotated = payload['refresh_token'];
    final expiresIn = payload['expires_in'];
    if (accessToken is! String || !asciiTokenPattern.hasMatch(accessToken)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final nextRefresh =
        (rotated is String && asciiTokenPattern.hasMatch(rotated))
        ? rotated
        : refreshToken;
    final expiresAt = (expiresIn is int && expiresIn > 0)
        ? _clock().add(Duration(seconds: expiresIn))
        : null;
    return (
      accessToken: accessToken,
      refreshToken: nextRefresh,
      expiresAt: expiresAt,
    );
  }

  Future<JastLoginResult> loginJast(
    String email,
    String password, {
    String accountId = defaultStoreAccountId,
    bool allowTwoFactor = true,
  }) async {
    final ({int statusCode, String body}) response;
    try {
      response = await _transport.readWithStatus(
        Uri.https('app.jaststore.com', '/api/v2/shop/customers/token'),
        acceptedStatuses: const {HttpStatus.ok, HttpStatus.accepted},
        body: jsonEncode({
          'email': email,
          'password': password,
          'remember_me': true,
        }),
        contentType: ContentType.json,
        headers: const {'accept': 'application/json'},
      );
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      rethrow;
    }
    final payload = jsonDecode(response.body) as Json;
    if (response.statusCode == HttpStatus.accepted) {
      if (!allowTwoFactor) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      if (payload['twoFactorRequired'] != true) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      final methods = _parseJastMethods(payload['methods']);
      if (methods.contains('app') || methods.contains('recovery')) {
        return _registerJastTwoFactorChallenge(
          payload,
          email: email,
          accountId: accountId,
        );
      }
      if (methods.contains('email')) {
        return startJastMagicLink(email, accountId: accountId);
      }
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final token = payload['token'];
    if (token is! String || !asciiTokenPattern.hasMatch(token)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final refreshToken = payload['refresh_token'];
    final validRefresh =
        refreshToken is String && asciiTokenPattern.hasMatch(refreshToken)
        ? refreshToken
        : null;
    return JastLoginTokens(
      accessToken: token,
      refreshToken: validRefresh,
      expiresAt: _jwtExpiry(token),
    );
  }

  Future<JastMagicLinkChallenge> startJastMagicLink(
    String email, {
    String accountId = defaultStoreAccountId,
  }) async {
    _pruneExpiredMagicLinks();
    if (_pendingJastMagicLinks.length >= _challengeLimit) {
      throw StateError('Too many pending 2FA flows');
    }
    final pairingSecret = randomBase64UrlToken(32, false);
    final pairingNumber = jastPairingNumber(pairingSecret);
    final uri = Uri(
      scheme: 'https',
      host: 'app.jaststore.com',
      pathSegments: ['api', 'v2', 'shop', 'send-link', email],
    );
    try {
      await _transport.readWithStatus(
        uri,
        method: 'PATCH',
        acceptedStatuses: const {HttpStatus.ok, HttpStatus.accepted},
        contentType: _mergePatchContentType,
        headers: const {'accept': 'application/json'},
        body: jsonEncode({
          'email': email,
          'localeCode': 'en_US',
          'rememberMe': true,
          'pairingSecret': pairingSecret,
        }),
      );
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.tooManyRequests) {
        throw const DownloadFailureException(
          DownloadFailureReason.twoFactorExpired,
        );
      }
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized ||
          error.statusCode == HttpStatus.notFound ||
          error.statusCode == HttpStatus.unprocessableEntity) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      rethrow;
    }
    final expiresAt = _clock().add(_magicLinkTtl);
    final state = randomBase64UrlToken(24, false);
    _pendingJastMagicLinks[state] = (
      pairingSecret: pairingSecret,
      email: email,
      accountId: accountId,
      pairingNumber: pairingNumber,
      expiresAt: expiresAt,
    );
    return JastMagicLinkChallenge(
      state: state,
      pairingNumber: pairingNumber,
      expiresAt: expiresAt,
    );
  }

  Future<JastMagicLinkPollResult> pollJastMagicLink(
    String state, {
    String accountId = defaultStoreAccountId,
  }) async {
    _pruneExpiredMagicLinks();
    final pending = _pendingJastMagicLinks[state];
    if (pending == null) {
      throw const DownloadFailureException(
        DownloadFailureReason.twoFactorExpired,
      );
    }
    if (pending.accountId != accountId) {
      _pendingJastMagicLinks.remove(state);
      throw const DownloadFailureException(
        DownloadFailureReason.twoFactorExpired,
      );
    }
    final Json payload;
    try {
      final response = await _transport.readWithStatus(
        Uri.https('app.jaststore.com', '/api/v2/shop/magic-link/poll'),
        acceptedStatuses: const {HttpStatus.ok, HttpStatus.created},
        body: jsonEncode({
          'pairingSecret': pending.pairingSecret,
          'localeCode': 'en_US',
        }),
        contentType: ContentType.json,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(response.body) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.gone ||
          error.statusCode == HttpStatus.tooManyRequests) {
        _pendingJastMagicLinks.remove(state);
        throw const DownloadFailureException(
          DownloadFailureReason.twoFactorExpired,
        );
      }
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        _pendingJastMagicLinks.remove(state);
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      rethrow;
    }
    final token = payload['token'];
    if (token is String) {
      _pendingJastMagicLinks.remove(state);
      if (!asciiTokenPattern.hasMatch(token)) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      final refreshToken = payload['refresh_token'];
      final validRefresh =
          refreshToken is String && asciiTokenPattern.hasMatch(refreshToken)
          ? refreshToken
          : null;
      return JastMagicLinkApproved(
        accessToken: token,
        refreshToken: validRefresh,
        expiresAt: _jwtExpiry(token),
        email: pending.email,
      );
    }
    final status = payload['status'];
    if (status == 'pending') {
      return JastMagicLinkPending(
        state: state,
        pairingNumber: pending.pairingNumber,
        expiresAt: pending.expiresAt,
      );
    }
    if (status == 'declined') {
      _pendingJastMagicLinks.remove(state);
      throw const DownloadFailureException(
        DownloadFailureReason.twoFactorExpired,
      );
    }
    if (status == 'two_factor') {
      _pendingJastMagicLinks.remove(state);
      final methods = _parseJastMethods(payload['methods']);
      if (!methods.contains('app') && !methods.contains('recovery')) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      final challenge = _registerJastTwoFactorChallenge(
        payload,
        email: pending.email,
        accountId: pending.accountId,
      );
      return JastMagicLinkTwoFactor(
        state: challenge.state,
        methods: challenge.methods,
        expiresAt: challenge.expiresAt,
      );
    }
    _pendingJastMagicLinks.remove(state);
    throw const DownloadFailureException(
      DownloadFailureReason.storeSessionExpired,
    );
  }

  Future<
    ({String accessToken, String? refreshToken, DateTime expiresAt, String email})
  >
  verifyJastTwoFactor(
    String state,
    String code, {
    String accountId = defaultStoreAccountId,
  }) async {
    _pruneExpiredChallenges();
    final pending = _pendingJastChallenges[state];
    if (pending == null) {
      throw const DownloadFailureException(
        DownloadFailureReason.twoFactorExpired,
      );
    }
    if (pending.accountId != accountId) {
      _pendingJastChallenges.remove(state);
      throw const DownloadFailureException(
        DownloadFailureReason.twoFactorExpired,
      );
    }
    final Json payload;
    try {
      final raw = await _transport.read(
        Uri.https('app.jaststore.com', '/api/v2/shop/two-factor/verify'),
        body: jsonEncode({
          'challenge': pending.challenge,
          'code': code,
          'rememberMe': true,
        }),
        contentType: ContentType.json,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(raw) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.gone ||
          error.statusCode == HttpStatus.tooManyRequests) {
        _pendingJastChallenges.remove(state);
        throw const DownloadFailureException(
          DownloadFailureReason.twoFactorExpired,
        );
      }
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized ||
          error.statusCode == HttpStatus.unprocessableEntity) {
        final remaining = pending.attemptsLeft - 1;
        if (remaining <= 0) {
          _pendingJastChallenges.remove(state);
          throw const DownloadFailureException(
            DownloadFailureReason.twoFactorExpired,
          );
        }
        _pendingJastChallenges[state] = (
          challenge: pending.challenge,
          email: pending.email,
          accountId: pending.accountId,
          expiresAt: pending.expiresAt,
          attemptsLeft: remaining,
        );
        throw const DownloadFailureException(
          DownloadFailureReason.twoFactorInvalid,
        );
      }
      rethrow;
    }
    _pendingJastChallenges.remove(state);
    final token = payload['token'];
    if (token is! String || !asciiTokenPattern.hasMatch(token)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final refreshToken = payload['refresh_token'];
    final validRefresh =
        refreshToken is String && asciiTokenPattern.hasMatch(refreshToken)
        ? refreshToken
        : null;
    return (
      accessToken: token,
      refreshToken: validRefresh,
      expiresAt: _jwtExpiry(token),
      email: pending.email,
    );
  }

  Future<({String accessToken, String refreshToken, DateTime expiresAt})>
  refreshJastToken(String refreshToken) async {
    if (!asciiTokenPattern.hasMatch(refreshToken)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final Json payload;
    try {
      final raw = await _transport.read(
        Uri.https('app.jaststore.com', '/api/v2/shop/authentication-refresh'),
        body: jsonEncode({'refresh_token': refreshToken}),
        contentType: ContentType.json,
        headers: const {'accept': 'application/json'},
      );
      payload = jsonDecode(raw) as Json;
    } on UpstreamHttpException catch (error) {
      if (error.statusCode == HttpStatus.badRequest ||
          error.statusCode == HttpStatus.unauthorized) {
        throw const DownloadFailureException(
          DownloadFailureReason.storeSessionExpired,
        );
      }
      rethrow;
    }
    final token = payload['token'];
    if (token is! String || !asciiTokenPattern.hasMatch(token)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    final rotated = payload['refresh_token'];
    final nextRefresh =
        (rotated is String && asciiTokenPattern.hasMatch(rotated))
        ? rotated
        : refreshToken;
    return (
      accessToken: token,
      refreshToken: nextRefresh,
      expiresAt: _jwtExpiry(token),
    );
  }

  DateTime _jwtExpiry(String token) {
    final parts = token.split('.');
    if (parts.length == 3) {
      try {
        final decoded = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
        );
        if (decoded is Json && decoded['exp'] is num) {
          final exp = (decoded['exp'] as num).toDouble();
          if (exp.isFinite && exp > 0) {
            return DateTime.fromMillisecondsSinceEpoch(
              (exp * 1000).round(),
              isUtc: true,
            );
          }
        }
      } on Object {
        // Fall back to a conservative lifetime if the token payload is opaque.
      }
    }
    return _clock().add(const Duration(minutes: 55));
  }
}
