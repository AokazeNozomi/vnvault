// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'work_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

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
    r'81750d7b9fa105d069356160a382db30f17ab3be';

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
