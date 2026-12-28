import 'package:vnvault_client/validation.dart';

import '../domain/store_credential.dart';
import '../domain/types.dart';
import '../storage/secret_store.dart';
import 'dlsite_worker.dart';
import 'store_auth_client.dart';

/// Resolves, caches, refreshes, and rotates store session tokens and cookies.
///
/// Only persists updated `.secret` envelopes when an OAuth provider actually
/// rotates the `refreshToken`, keeping the installation `revision` unchanged
/// on routine access-token refreshes.
final class StoreSessionManager {
  StoreSessionManager({
    required this._secrets,
    required this._storeAuth,
    this.dlsiteWorker,
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  static const _refreshMargin = Duration(minutes: 5);

  final ExtensionSecretStore _secrets;
  final StoreAuthClient _storeAuth;
  final DlsiteWorker? dlsiteWorker;
  final DateTime Function() _clock;

  bool isRefreshable(StoreCredential? credential) => switch (credential) {
    GogOAuthCredential() => true,
    JastLoginCredential() => true,
    JastSessionCredential() => true,
    ItchOAuthCredential(:final refreshToken) =>
      refreshToken != null && refreshToken.isNotEmpty,
    _ => false,
  };

  Future<String?> resolveBearerToken(
    Json data,
    StoreCredential credential, {
    required String accountId,
    bool forceRefresh = false,
  }) async {
    final now = _clock();
    return switch (credential) {
      PurchaseExportCredential() => null,
      ApiTokenCredential(:final token) => token,
      DlsiteLoginCredential() => null,
      ItchOAuthCredential(
        :final accessToken,
        :final refreshToken,
        :final purchases,
      ) =>
        _resolveItchToken(
          data,
          accessToken: accessToken,
          refreshToken: refreshToken,
          purchases: purchases,
          accountId: accountId,
          now: now,
          forceRefresh: forceRefresh,
        ),
      GogOAuthCredential(:final refreshToken, :final purchases) =>
        _resolveGogToken(
          data,
          storedRefreshToken: refreshToken,
          purchases: purchases,
          accountId: accountId,
          now: now,
          forceRefresh: forceRefresh,
        ),
      JastLoginCredential(:final email, :final password) => _resolveJastToken(
        data,
        email: email,
        password: password,
        accountId: accountId,
        now: now,
        forceRefresh: forceRefresh,
      ),
      JastSessionCredential(
        :final refreshToken,
        :final email,
        :final purchases,
      ) =>
        _resolveJastSessionToken(
          data,
          storedRefreshToken: refreshToken,
          email: email,
          purchases: purchases,
          accountId: accountId,
          now: now,
          forceRefresh: forceRefresh,
        ),
    };
  }

  Future<String> _resolveGogToken(
    Json data, {
    required String storedRefreshToken,
    required Map<String, Json> purchases,
    required String accountId,
    required DateTime now,
    required bool forceRefresh,
  }) async {
    final session = await _secrets.readSession(data, accountId: accountId);
    if (!forceRefresh) {
      final cached = session?['accessToken'];
      final expiry = DateTime.tryParse(session?['expiresAt'] as String? ?? '');
      if (cached is String &&
          cached.isNotEmpty &&
          expiry != null &&
          expiry.isAfter(now.add(_refreshMargin))) {
        return cached;
      }
    }
    final activeRefresh =
        session?['refreshToken'] is String &&
            (session!['refreshToken'] as String).isNotEmpty
        ? session['refreshToken'] as String
        : storedRefreshToken;
    final refreshed = await _storeAuth.refreshGogToken(activeRefresh);
    await _secrets.writeSession(
      data,
      {
        'accessToken': refreshed.accessToken,
        'refreshToken': refreshed.refreshToken,
        'expiresAt': refreshed.expiresAt.toIso8601String(),
      },
      accountId: accountId,
    );
    if (refreshed.refreshToken != storedRefreshToken) {
      await _secrets.writeCredential(
        data,
        GogOAuthCredential(
          refreshToken: refreshed.refreshToken,
          purchases: purchases,
        ).toStorageString(),
        accountId: accountId,
        preserveSession: true,
      );
    }
    return refreshed.accessToken;
  }

  Future<String> _resolveItchToken(
    Json data, {
    required String accessToken,
    required String? refreshToken,
    required Map<String, Json> purchases,
    required String accountId,
    required DateTime now,
    required bool forceRefresh,
  }) async {
    final session = await _secrets.readSession(data, accountId: accountId);
    if (!forceRefresh) {
      final cached = session?['accessToken'];
      final expiryRaw = session?['expiresAt'] as String?;
      final expiry = expiryRaw == null ? null : DateTime.tryParse(expiryRaw);
      final stillValid =
          expiry == null || expiry.isAfter(now.add(_refreshMargin));
      if (cached is String && cached.isNotEmpty && stillValid) {
        return cached;
      }
      if (cached == null && (refreshToken == null || refreshToken.isEmpty)) {
        return accessToken;
      }
    }
    if (refreshToken == null || refreshToken.isEmpty) {
      return accessToken;
    }
    final activeRefresh =
        session?['refreshToken'] is String &&
            (session!['refreshToken'] as String).isNotEmpty
        ? session['refreshToken'] as String
        : refreshToken;
    final refreshed = await _storeAuth.refreshItchToken(activeRefresh);
    await _secrets.writeSession(
      data,
      {
        'accessToken': refreshed.accessToken,
        'refreshToken': refreshed.refreshToken,
        if (refreshed.expiresAt != null)
          'expiresAt': refreshed.expiresAt!.toIso8601String(),
      },
      accountId: accountId,
    );
    if (refreshed.refreshToken != refreshToken) {
      await _secrets.writeCredential(
        data,
        ItchOAuthCredential(
          accessToken: refreshed.accessToken,
          refreshToken: refreshed.refreshToken,
          purchases: purchases,
        ).toStorageString(),
        accountId: accountId,
        preserveSession: true,
      );
    }
    return refreshed.accessToken;
  }

  Future<String> _resolveJastToken(
    Json data, {
    required String email,
    required String password,
    required String accountId,
    required DateTime now,
    required bool forceRefresh,
  }) async {
    final session = await _secrets.readSession(data, accountId: accountId);
    if (!forceRefresh) {
      final cached = session?['accessToken'];
      final expiry = DateTime.tryParse(session?['expiresAt'] as String? ?? '');
      if (cached is String &&
          cached.isNotEmpty &&
          expiry != null &&
          expiry.isAfter(now.add(_refreshMargin))) {
        return cached;
      }
    }
    final login = await _storeAuth.loginJast(
      email,
      password,
      accountId: accountId,
      allowTwoFactor: false,
    );
    if (login is! JastLoginTokens) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    await _secrets.writeSession(
      data,
      {
        'accessToken': login.accessToken,
        'expiresAt': login.expiresAt.toIso8601String(),
      },
      accountId: accountId,
    );
    return login.accessToken;
  }

  Future<String> _resolveJastSessionToken(
    Json data, {
    required String storedRefreshToken,
    required String? email,
    required Map<String, Json> purchases,
    required String accountId,
    required DateTime now,
    required bool forceRefresh,
  }) async {
    final session = await _secrets.readSession(data, accountId: accountId);
    if (!forceRefresh) {
      final cached = session?['accessToken'];
      final expiry = DateTime.tryParse(session?['expiresAt'] as String? ?? '');
      if (cached is String &&
          cached.isNotEmpty &&
          expiry != null &&
          expiry.isAfter(now.add(_refreshMargin))) {
        return cached;
      }
    }
    final activeRefresh =
        session?['refreshToken'] is String &&
            (session!['refreshToken'] as String).isNotEmpty
        ? session['refreshToken'] as String
        : storedRefreshToken;
    final refreshed = await _storeAuth.refreshJastToken(activeRefresh);
    await _secrets.writeSession(
      data,
      {
        'accessToken': refreshed.accessToken,
        'refreshToken': refreshed.refreshToken,
        'expiresAt': refreshed.expiresAt.toIso8601String(),
      },
      accountId: accountId,
    );
    if (refreshed.refreshToken != storedRefreshToken) {
      await _secrets.writeCredential(
        data,
        JastSessionCredential(
          refreshToken: refreshed.refreshToken,
          email: email,
          purchases: purchases,
        ).toStorageString(),
        accountId: accountId,
        preserveSession: true,
      );
    }
    return refreshed.accessToken;
  }

  Future<List<Json>> resolveDlsiteCookies(
    Json data,
    DlsiteLoginCredential credential, {
    required String accountId,
    bool forceLogin = false,
  }) async {
    if (!forceLogin) {
      final session = await _secrets.readSession(data, accountId: accountId);
      final cached = session?['cookies'];
      if (cached is List &&
          cached.isNotEmpty &&
          cached.every((entry) => entry is Json)) {
        return cached.cast<Json>();
      }
    }
    final cookies = await dlsiteWorker!.login(
      loginId: credential.loginId,
      password: credential.password,
    );
    await _secrets.writeSession(
      data,
      {'cookies': cookies},
      accountId: accountId,
    );
    return cookies;
  }
}
