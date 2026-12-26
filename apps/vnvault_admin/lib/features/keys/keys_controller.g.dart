// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'keys_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(keys)
final keysProvider = KeysProvider._();

final class KeysProvider
    extends
        $FunctionalProvider<
          AsyncValue<ApiKeyList>,
          ApiKeyList,
          FutureOr<ApiKeyList>
        >
    with $FutureModifier<ApiKeyList>, $FutureProvider<ApiKeyList> {
  KeysProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'keysProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$keysHash();

  @$internal
  @override
  $FutureProviderElement<ApiKeyList> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<ApiKeyList> create(Ref ref) {
    return keys(ref);
  }
}

String _$keysHash() => r'fb9c05debbd2a40c439a6b5ddbaddf9dcb60e71d';

@ProviderFor(KeysController)
final keysControllerProvider = KeysControllerProvider._();

final class KeysControllerProvider
    extends $NotifierProvider<KeysController, void> {
  KeysControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'keysControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$keysControllerHash();

  @$internal
  @override
  KeysController create() => KeysController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$keysControllerHash() => r'62894d3e0ac730211f00d373a716c0c2f39ebd33';

abstract class _$KeysController extends $Notifier<void> {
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
