// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stream_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(RemoteStream)
final remoteStreamProvider = RemoteStreamProvider._();

final class RemoteStreamProvider extends $NotifierProvider<RemoteStream, void> {
  RemoteStreamProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'remoteStreamProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$remoteStreamHash();

  @$internal
  @override
  RemoteStream create() => RemoteStream();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$remoteStreamHash() => r'e10c9ac4d8042d4b5564cc965c15745f0c2dadff';

abstract class _$RemoteStream extends $Notifier<void> {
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
