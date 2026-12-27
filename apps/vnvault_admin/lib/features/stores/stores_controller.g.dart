// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stores_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(store)
final storeProvider = StoreFamily._();

final class StoreProvider
    extends
        $FunctionalProvider<
          AsyncValue<StoreCatalog>,
          StoreCatalog,
          FutureOr<StoreCatalog>
        >
    with $FutureModifier<StoreCatalog>, $FutureProvider<StoreCatalog> {
  StoreProvider._({
    required StoreFamily super.from,
    required (String, String, int) super.argument,
  }) : super(
         retry: null,
         name: r'storeProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storeHash();

  @override
  String toString() {
    return r'storeProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<StoreCatalog> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<StoreCatalog> create(Ref ref) {
    final argument = this.argument as (String, String, int);
    return store(ref, argument.$1, argument.$2, argument.$3);
  }

  @override
  bool operator ==(Object other) {
    return other is StoreProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storeHash() => r'b95d1a11b7517e3036233aab03c8646d358ab571';

final class StoreFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<StoreCatalog>,
          (String, String, int)
        > {
  StoreFamily._()
    : super(
        retry: null,
        name: r'storeProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  StoreProvider call(String id, String account, int page) =>
      StoreProvider._(argument: (id, account, page), from: this);

  @override
  String toString() => r'storeProvider';
}

@ProviderFor(StoresController)
final storesControllerProvider = StoresControllerProvider._();

final class StoresControllerProvider
    extends $NotifierProvider<StoresController, void> {
  StoresControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'storesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$storesControllerHash();

  @$internal
  @override
  StoresController create() => StoresController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$storesControllerHash() => r'5133d5a51b1607afbd2e74a65872aa9047531206';

abstract class _$StoresController extends $Notifier<void> {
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
