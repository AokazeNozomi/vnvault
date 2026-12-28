// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'downloads_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(adminOverview)
final adminOverviewProvider = AdminOverviewProvider._();

final class AdminOverviewProvider
    extends
        $FunctionalProvider<
          AsyncValue<AdminOverview>,
          AdminOverview,
          FutureOr<AdminOverview>
        >
    with $FutureModifier<AdminOverview>, $FutureProvider<AdminOverview> {
  AdminOverviewProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'adminOverviewProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$adminOverviewHash();

  @$internal
  @override
  $FutureProviderElement<AdminOverview> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<AdminOverview> create(Ref ref) {
    return adminOverview(ref);
  }
}

String _$adminOverviewHash() => r'e951f1cb18eb33e256c8c37b5b55689217acdf20';

@ProviderFor(adminInbox)
final adminInboxProvider = AdminInboxFamily._();

final class AdminInboxProvider
    extends
        $FunctionalProvider<
          AsyncValue<StoreInbox>,
          StoreInbox,
          FutureOr<StoreInbox>
        >
    with $FutureModifier<StoreInbox>, $FutureProvider<StoreInbox> {
  AdminInboxProvider._({
    required AdminInboxFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'adminInboxProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$adminInboxHash();

  @override
  String toString() {
    return r'adminInboxProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<StoreInbox> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<StoreInbox> create(Ref ref) {
    final argument = this.argument as int;
    return adminInbox(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is AdminInboxProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$adminInboxHash() => r'9699e0dfb5b225df8e6bdf5de843f7cd076c3cd8';

final class AdminInboxFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<StoreInbox>, int> {
  AdminInboxFamily._()
    : super(
        retry: null,
        name: r'adminInboxProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  AdminInboxProvider call(int page) =>
      AdminInboxProvider._(argument: page, from: this);

  @override
  String toString() => r'adminInboxProvider';
}

@ProviderFor(downloadCounts)
final downloadCountsProvider = DownloadCountsProvider._();

final class DownloadCountsProvider
    extends $FunctionalProvider<DownloadCounts, DownloadCounts, DownloadCounts>
    with $Provider<DownloadCounts> {
  DownloadCountsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'downloadCountsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$downloadCountsHash();

  @$internal
  @override
  $ProviderElement<DownloadCounts> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DownloadCounts create(Ref ref) {
    return downloadCounts(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DownloadCounts value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DownloadCounts>(value),
    );
  }
}

String _$downloadCountsHash() => r'42d5462f3ce1eb231bc6d7392bdba7b74aea3b9e';

@ProviderFor(DownloadsController)
final downloadsControllerProvider = DownloadsControllerProvider._();

final class DownloadsControllerProvider
    extends $NotifierProvider<DownloadsController, void> {
  DownloadsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'downloadsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$downloadsControllerHash();

  @$internal
  @override
  DownloadsController create() => DownloadsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$downloadsControllerHash() =>
    r'8537b32a0435c17beba1c856ff12b6d65be1c1bf';

abstract class _$DownloadsController extends $Notifier<void> {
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
