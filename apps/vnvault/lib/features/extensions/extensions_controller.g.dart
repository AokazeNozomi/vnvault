// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'extensions_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(extensionCatalog)
final extensionCatalogProvider = ExtensionCatalogProvider._();

final class ExtensionCatalogProvider
    extends
        $FunctionalProvider<
          AsyncValue<ExtensionCatalog>,
          ExtensionCatalog,
          FutureOr<ExtensionCatalog>
        >
    with $FutureModifier<ExtensionCatalog>, $FutureProvider<ExtensionCatalog> {
  ExtensionCatalogProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extensionCatalogProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extensionCatalogHash();

  @$internal
  @override
  $FutureProviderElement<ExtensionCatalog> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ExtensionCatalog> create(Ref ref) {
    return extensionCatalog(ref);
  }
}

String _$extensionCatalogHash() => r'd74c90181dcfc09a9b6f281c4b9b5e610cb843ec';

@ProviderFor(extensionRepository)
final extensionRepositoryProvider = ExtensionRepositoryFamily._();

final class ExtensionRepositoryProvider
    extends
        $FunctionalProvider<
          AsyncValue<RepositoryCatalog>,
          RepositoryCatalog,
          FutureOr<RepositoryCatalog>
        >
    with
        $FutureModifier<RepositoryCatalog>,
        $FutureProvider<RepositoryCatalog> {
  ExtensionRepositoryProvider._({
    required ExtensionRepositoryFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'extensionRepositoryProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$extensionRepositoryHash();

  @override
  String toString() {
    return r'extensionRepositoryProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<RepositoryCatalog> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<RepositoryCatalog> create(Ref ref) {
    final argument = this.argument as String;
    return extensionRepository(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ExtensionRepositoryProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$extensionRepositoryHash() =>
    r'738abd8935a2a049366360ff3ddbb9e069ca9825';

final class ExtensionRepositoryFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<RepositoryCatalog>, String> {
  ExtensionRepositoryFamily._()
    : super(
        retry: null,
        name: r'extensionRepositoryProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ExtensionRepositoryProvider call(String url) =>
      ExtensionRepositoryProvider._(argument: url, from: this);

  @override
  String toString() => r'extensionRepositoryProvider';
}

@ProviderFor(extensionUpdates)
final extensionUpdatesProvider = ExtensionUpdatesProvider._();

final class ExtensionUpdatesProvider
    extends
        $FunctionalProvider<
          Map<String, RepositoryExtension>,
          Map<String, RepositoryExtension>,
          Map<String, RepositoryExtension>
        >
    with $Provider<Map<String, RepositoryExtension>> {
  ExtensionUpdatesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extensionUpdatesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extensionUpdatesHash();

  @$internal
  @override
  $ProviderElement<Map<String, RepositoryExtension>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, RepositoryExtension> create(Ref ref) {
    return extensionUpdates(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, RepositoryExtension> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, RepositoryExtension>>(
        value,
      ),
    );
  }
}

String _$extensionUpdatesHash() => r'857c26477a4479e47234e0fdec6e752c2b1d0cda';

@ProviderFor(ExtensionsController)
final extensionsControllerProvider = ExtensionsControllerProvider._();

final class ExtensionsControllerProvider
    extends $NotifierProvider<ExtensionsController, void> {
  ExtensionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extensionsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extensionsControllerHash();

  @$internal
  @override
  ExtensionsController create() => ExtensionsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$extensionsControllerHash() =>
    r'5b0087e4cba3ecd5952a46384f7d642f290c9409';

abstract class _$ExtensionsController extends $Notifier<void> {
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
