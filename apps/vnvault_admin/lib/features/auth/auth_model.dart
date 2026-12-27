/// Authentication status and logout models.
library;

import '../../core/json.dart';

class AuthStatus {
  const AuthStatus({
    required this.mode,
    required this.authenticated,
    required this.admin,
    required this.setupRequired,
    required this.autoLogin,
    this.user,
  });

  factory AuthStatus.fromJson(Json json) => AuthStatus(
    mode: json.field('mode'),
    authenticated: json['authenticated'] == true,
    admin: json['admin'] == true,
    setupRequired: json['setupRequired'] == true,
    autoLogin: json['autoLogin'] == true,
    user: json['user'] is String ? json['user'] as String : null,
  );

  final String mode;
  final bool authenticated;
  final bool admin;
  final bool setupRequired;
  final bool autoLogin;
  final String? user;

  bool get authorized => authenticated && admin;
}

class LogoutResult {
  const LogoutResult({this.redirect});

  factory LogoutResult.fromJson(Json json) => LogoutResult(
    redirect: json['redirect'] is String ? json['redirect'] as String : null,
  );

  final String? redirect;
}
