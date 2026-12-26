// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'auth_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(adminClient)
final adminClientProvider = AdminClientProvider._();

final class AdminClientProvider extends $FunctionalProvider<Admin, Admin, Admin>
    with $Provider<Admin> {
  AdminClientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'adminClientProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$adminClientHash();

  @$internal
  @override
  $ProviderElement<Admin> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Admin create(Ref ref) {
    return adminClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Admin value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Admin>(value),
    );
  }
}

String _$adminClientHash() => r'9ae49b60a3067fa1d63995ba85e31aa61807a1d9';

@ProviderFor(identity)
final identityProvider = IdentityProvider._();

final class IdentityProvider
    extends
        $FunctionalProvider<
          AsyncValue<AuthStatus>,
          AuthStatus,
          FutureOr<AuthStatus>
        >
    with $FutureModifier<AuthStatus>, $FutureProvider<AuthStatus> {
  IdentityProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'identityProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$identityHash();

  @$internal
  @override
  $FutureProviderElement<AuthStatus> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<AuthStatus> create(Ref ref) {
    return identity(ref);
  }
}

String _$identityHash() => r'2f74f2d6265ee8e17309616de66e7e28b00df1e5';

@ProviderFor(AuthController)
final authControllerProvider = AuthControllerProvider._();

final class AuthControllerProvider
    extends $NotifierProvider<AuthController, void> {
  AuthControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'authControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$authControllerHash();

  @$internal
  @override
  AuthController create() => AuthController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$authControllerHash() => r'bae9f61c4e90beaa6660b0d65c99a914dbb0bb15';

abstract class _$AuthController extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
