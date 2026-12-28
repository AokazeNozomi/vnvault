import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/auth_controller.dart';
import 'local_workspace_database.dart';
import 'platform.dart';
import 'preferences.dart';

/// True when running on the web platform (overrideable in tests).
final isWebPlatformProvider = Provider<bool>((ref) => isWeb);

/// True when a server `LibrarySession` is attached to the current scope.
/// Local-first native startup sets this to `false` until a server connects.
final hasServerConnectionProvider = Provider<bool>((ref) => true);

/// True only when the attached server session has the `admin` capability.
/// Always `false` in local-only mode and inside Private Vault.
final isAdminProvider = Provider<bool>((ref) => false);

/// True only while inside an unlocked Private Vault session.
/// When true, `LocalWorkspaceDatabase` must never be read or written.
final isPrivateVaultProvider = Provider<bool>((ref) => false);

/// Nullable handle to the standard non-vault `LocalWorkspaceDatabase`.
/// Always `null` inside Private Vault and on Web.
final optionalLocalWorkspaceDatabaseProvider =
    Provider<LocalWorkspaceDatabase?>((ref) => null);

/// Nullable handle to the standard `AuthController`.
/// Always `null` inside Private Vault (which uses ephemeral in-memory auth).
final optionalAuthControllerProvider = Provider<AuthController?>((ref) => null);

/// Initial preferences used when running without a connected server session.
final initialPreferencesProvider = Provider<Preferences?>((ref) => null);

/// Optional callback invoked when the user asks to open the native server
/// connection dialog from the shell or Settings.
final openConnectDialogProvider = Provider<void Function()?>((ref) => null);
