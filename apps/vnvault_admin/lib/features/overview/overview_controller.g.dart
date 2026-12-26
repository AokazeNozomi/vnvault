// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'overview_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(overview)
final overviewProvider = OverviewProvider._();

final class OverviewProvider
    extends
        $FunctionalProvider<
          AsyncValue<AdminOverview>,
          AdminOverview,
          FutureOr<AdminOverview>
        >
    with $FutureModifier<AdminOverview>, $FutureProvider<AdminOverview> {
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
  $FutureProviderElement<AdminOverview> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<AdminOverview> create(Ref ref) {
    return overview(ref);
  }
}

String _$overviewHash() => r'639bb81e80a7ec4445b3b0d7855a23ca35f711d1';

@ProviderFor(OverviewController)
final overviewControllerProvider = OverviewControllerProvider._();

final class OverviewControllerProvider
    extends $NotifierProvider<OverviewController, void> {
  OverviewControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'overviewControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$overviewControllerHash();

  @$internal
  @override
  OverviewController create() => OverviewController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$overviewControllerHash() =>
    r'577468420d0f91aa6422961020783739c67c1d67';

abstract class _$OverviewController extends $Notifier<void> {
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
