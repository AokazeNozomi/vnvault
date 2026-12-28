// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'work_controller_io.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(extraSaveFiles)
final extraSaveFilesProvider = ExtraSaveFilesProvider._();

final class ExtraSaveFilesProvider
    extends
        $FunctionalProvider<
          ExtraSaveFilesForEntry,
          ExtraSaveFilesForEntry,
          ExtraSaveFilesForEntry
        >
    with $Provider<ExtraSaveFilesForEntry> {
  ExtraSaveFilesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extraSaveFilesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extraSaveFilesHash();

  @$internal
  @override
  $ProviderElement<ExtraSaveFilesForEntry> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ExtraSaveFilesForEntry create(Ref ref) {
    return extraSaveFiles(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExtraSaveFilesForEntry value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExtraSaveFilesForEntry>(value),
    );
  }
}

String _$extraSaveFilesHash() => r'5ea86c7569c594a2fb5694fd81162886ff034586';

@ProviderFor(TransfersController)
final transfersControllerProvider = TransfersControllerProvider._();

final class TransfersControllerProvider
    extends $NotifierProvider<TransfersController, Transfers> {
  TransfersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'transfersControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$transfersControllerHash();

  @$internal
  @override
  TransfersController create() => TransfersController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Transfers value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Transfers>(value),
    );
  }
}

String _$transfersControllerHash() =>
    r'932bfe4af8d2ccfcea4def91c632547b5d083395';

abstract class _$TransfersController extends $Notifier<Transfers> {
  Transfers build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Transfers, Transfers>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Transfers, Transfers>,
              Transfers,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
