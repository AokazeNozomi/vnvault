// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stores_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(StoresController)
final storesControllerProvider = StoresControllerProvider._();

final class StoresControllerProvider
    extends $NotifierProvider<StoresController, StoresState> {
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
  Override overrideWithValue(StoresState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<StoresState>(value),
    );
  }
}

String _$storesControllerHash() => r'6184ee9cc737677c74a42a141ea4e34467c226b1';

abstract class _$StoresController extends $Notifier<StoresState> {
  StoresState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<StoresState, StoresState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<StoresState, StoresState>,
              StoresState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
