// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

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

String _$gamesHash() => r'ec2b14d4c3f58f55119bcd3c01216a3d57070a35';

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
    extends
        $FunctionalProvider<
          AsyncValue<TitleDetails>,
          TitleDetails,
          FutureOr<TitleDetails>
        >
    with $FutureModifier<TitleDetails>, $FutureProvider<TitleDetails> {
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
  $FutureProviderElement<TitleDetails> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<TitleDetails> create(Ref ref) {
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

String _$detailsHash() => r'4522391df4e7fe88f5150a49715703907d31817b';

final class DetailsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<TitleDetails>, int> {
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

@ProviderFor(LibraryController)
final libraryControllerProvider = LibraryControllerProvider._();

final class LibraryControllerProvider
    extends $NotifierProvider<LibraryController, void> {
  LibraryControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'libraryControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$libraryControllerHash();

  @$internal
  @override
  LibraryController create() => LibraryController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$libraryControllerHash() => r'bef538f9c27aa62b697afd36a8df64d6c7800494';

abstract class _$LibraryController extends $Notifier<void> {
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
