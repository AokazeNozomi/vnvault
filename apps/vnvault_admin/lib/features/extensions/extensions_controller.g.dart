// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'extensions_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(extensions)
final extensionsProvider = ExtensionsProvider._();

final class ExtensionsProvider
    extends
        $FunctionalProvider<
          AsyncValue<ExtensionCatalog>,
          ExtensionCatalog,
          FutureOr<ExtensionCatalog>
        >
    with $FutureModifier<ExtensionCatalog>, $FutureProvider<ExtensionCatalog> {
  ExtensionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extensionsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extensionsHash();

  @$internal
  @override
  $FutureProviderElement<ExtensionCatalog> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ExtensionCatalog> create(Ref ref) {
    return extensions(ref);
  }
}

String _$extensionsHash() => r'f709597a03544575d33cd02a126baea07ce1c534';

@ProviderFor(repository)
final repositoryProvider = RepositoryFamily._();

final class RepositoryProvider
    extends
        $FunctionalProvider<
          AsyncValue<RepositoryCatalog>,
          RepositoryCatalog,
          FutureOr<RepositoryCatalog>
        >
    with
        $FutureModifier<RepositoryCatalog>,
        $FutureProvider<RepositoryCatalog> {
  RepositoryProvider._({
    required RepositoryFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'repositoryProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$repositoryHash();

  @override
  String toString() {
    return r'repositoryProvider'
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
    return repository(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RepositoryProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$repositoryHash() => r'951cb09fca4752d6582ec696c313481e207aceff';

final class RepositoryFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<RepositoryCatalog>, String> {
  RepositoryFamily._()
    : super(
        retry: null,
        name: r'repositoryProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  RepositoryProvider call(String url) =>
      RepositoryProvider._(argument: url, from: this);

  @override
  String toString() => r'repositoryProvider';
}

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
    r'c87b2d1f533488eea265137a9128f6b106984ebe';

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
