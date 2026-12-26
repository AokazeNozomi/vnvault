// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'storage_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(inbox)
final inboxProvider = InboxFamily._();

final class InboxProvider
    extends
        $FunctionalProvider<
          AsyncValue<StoreInbox>,
          StoreInbox,
          FutureOr<StoreInbox>
        >
    with $FutureModifier<StoreInbox>, $FutureProvider<StoreInbox> {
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
  $FutureProviderElement<StoreInbox> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<StoreInbox> create(Ref ref) {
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

String _$inboxHash() => r'7463c1946bf13afe65823979e4b1e3a4d49a4ab7';

final class InboxFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<StoreInbox>, int> {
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

@ProviderFor(StorageController)
final storageControllerProvider = StorageControllerProvider._();

final class StorageControllerProvider
    extends $NotifierProvider<StorageController, void> {
  StorageControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'storageControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$storageControllerHash();

  @$internal
  @override
  StorageController create() => StorageController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$storageControllerHash() => r'889a6733ee8b9129236fca05437172b4441ec2a6';

abstract class _$StorageController extends $Notifier<void> {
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
