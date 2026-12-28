// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'launcher_controller_io.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(saveMappingStore)
final saveMappingStoreProvider = SaveMappingStoreProvider._();

final class SaveMappingStoreProvider
    extends
        $FunctionalProvider<
          SaveMappingStore,
          SaveMappingStore,
          SaveMappingStore
        >
    with $Provider<SaveMappingStore> {
  SaveMappingStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'saveMappingStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$saveMappingStoreHash();

  @$internal
  @override
  $ProviderElement<SaveMappingStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SaveMappingStore create(Ref ref) {
    return saveMappingStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SaveMappingStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SaveMappingStore>(value),
    );
  }
}

String _$saveMappingStoreHash() => r'3a760767b538be7d4b54d342b071bbcb49e32d0b';

@ProviderFor(LauncherController)
final launcherControllerProvider = LauncherControllerProvider._();

final class LauncherControllerProvider
    extends $NotifierProvider<LauncherController, void> {
  LauncherControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launcherControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launcherControllerHash();

  @$internal
  @override
  LauncherController create() => LauncherController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$launcherControllerHash() =>
    r'bb728ca195121ddc7deeae4933184aedd57b4101';

abstract class _$LauncherController extends $Notifier<void> {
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
