// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'console_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(backend)
final backendProvider = BackendProvider._();

final class BackendProvider extends $FunctionalProvider<Admin, Admin, Admin>
    with $Provider<Admin> {
  BackendProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backendProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backendHash();

  @$internal
  @override
  $ProviderElement<Admin> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Admin create(Ref ref) {
    return backend(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Admin value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Admin>(value),
    );
  }
}

String _$backendHash() => r'938f3b4c5259f9fd37a15677eedaee0d66211350';

@ProviderFor(identity)
final identityProvider = IdentityProvider._();

final class IdentityProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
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
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    return identity(ref);
  }
}

String _$identityHash() => r'4cf62ae08265fd2002c3ac8398a3d1664c92abef';

@ProviderFor(overview)
final overviewProvider = OverviewProvider._();

final class OverviewProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
  OverviewProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'overviewProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$overviewHash();

  @$internal
  @override
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    return overview(ref);
  }
}

String _$overviewHash() => r'85265525043073eb772bd51888400f28224a2680';

@ProviderFor(games)
final gamesProvider = GamesFamily._();

final class GamesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<LibraryEntry>>,
          List<LibraryEntry>,
          FutureOr<List<LibraryEntry>>
        >
    with
        $FutureModifier<List<LibraryEntry>>,
        $FutureProvider<List<LibraryEntry>> {
  GamesProvider._({
    required GamesFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'gamesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$gamesHash();

  @override
  String toString() {
    return r'gamesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<LibraryEntry>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<LibraryEntry>> create(Ref ref) {
    final argument = this.argument as int;
    return games(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is GamesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$gamesHash() => r'64625fb9c8b2429984dbf827ff161d7ccce6ebf3';

final class GamesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<LibraryEntry>>, int> {
  GamesFamily._()
    : super(
        retry: null,
        name: r'gamesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  GamesProvider call(int offset) =>
      GamesProvider._(argument: offset, from: this);

  @override
  String toString() => r'gamesProvider';
}

@ProviderFor(details)
final detailsProvider = DetailsFamily._();

final class DetailsProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
  DetailsProvider._({
    required DetailsFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'detailsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$detailsHash();

  @override
  String toString() {
    return r'detailsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    final argument = this.argument as int;
    return details(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is DetailsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$detailsHash() => r'8931508a0dbb3407316679f50b0e090c1bbd9125';

final class DetailsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Json>, int> {
  DetailsFamily._()
    : super(
        retry: null,
        name: r'detailsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  DetailsProvider call(int id) => DetailsProvider._(argument: id, from: this);

  @override
  String toString() => r'detailsProvider';
}

@ProviderFor(extensions)
final extensionsProvider = ExtensionsProvider._();

final class ExtensionsProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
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
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    return extensions(ref);
  }
}

String _$extensionsHash() => r'8fb51396974acc0e28212804005e8f3c75465aeb';

@ProviderFor(repository)
final repositoryProvider = RepositoryFamily._();

final class RepositoryProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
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
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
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

String _$repositoryHash() => r'9283cb17cebe0ad3528f560e98a22a1bdea17cb7';

final class RepositoryFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Json>, String> {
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

@ProviderFor(store)
final storeProvider = StoreFamily._();

final class StoreProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
  StoreProvider._({
    required StoreFamily super.from,
    required (String, int) super.argument,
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
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    final argument = this.argument as (String, int);
    return store(ref, argument.$1, argument.$2);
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

String _$storeHash() => r'fc066c122202b2168e8e1a2a1d2ed7402836d506';

final class StoreFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Json>, (String, int)> {
  StoreFamily._()
    : super(
        retry: null,
        name: r'storeProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  StoreProvider call(String id, int page) =>
      StoreProvider._(argument: (id, page), from: this);

  @override
  String toString() => r'storeProvider';
}

@ProviderFor(keys)
final keysProvider = KeysProvider._();

final class KeysProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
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
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    return keys(ref);
  }
}

String _$keysHash() => r'c2b12cc8087bd3e04e15d1458ab8c5810ef37306';

@ProviderFor(inbox)
final inboxProvider = InboxFamily._();

final class InboxProvider
    extends $FunctionalProvider<AsyncValue<Json>, Json, FutureOr<Json>>
    with $FutureModifier<Json>, $FutureProvider<Json> {
  InboxProvider._({
    required InboxFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'inboxProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$inboxHash();

  @override
  String toString() {
    return r'inboxProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Json> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Json> create(Ref ref) {
    final argument = this.argument as int;
    return inbox(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is InboxProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$inboxHash() => r'8ae5d52ed077396472972fc7f574f597369032ed';

final class InboxFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Json>, int> {
  InboxFamily._()
    : super(
        retry: null,
        name: r'inboxProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  InboxProvider call(int page) => InboxProvider._(argument: page, from: this);

  @override
  String toString() => r'inboxProvider';
}
