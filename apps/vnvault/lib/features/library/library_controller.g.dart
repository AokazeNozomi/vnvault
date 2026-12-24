// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(Library)
final libraryProvider = LibraryProvider._();

final class LibraryProvider extends $AsyncNotifierProvider<Library, Catalog> {
  LibraryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'libraryProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$libraryHash();

  @$internal
  @override
  Library create() => Library();
}

String _$libraryHash() => r'a01df996c9899b80981293a092ecd49cfb734224';

abstract class _$Library extends $AsyncNotifier<Catalog> {
  FutureOr<Catalog> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<Catalog>, Catalog>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<Catalog>, Catalog>,
              AsyncValue<Catalog>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
