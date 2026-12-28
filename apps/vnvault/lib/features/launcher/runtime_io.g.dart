// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'runtime_io.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(gameRuntime)
final gameRuntimeProvider = GameRuntimeProvider._();

final class GameRuntimeProvider
    extends $FunctionalProvider<GameRuntime, GameRuntime, GameRuntime>
    with $Provider<GameRuntime> {
  GameRuntimeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'gameRuntimeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$gameRuntimeHash();

  @$internal
  @override
  $ProviderElement<GameRuntime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GameRuntime create(Ref ref) {
    return gameRuntime(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GameRuntime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GameRuntime>(value),
    );
  }
}

String _$gameRuntimeHash() => r'f5179df72e3a4c50b7311c9f871adaa32947ae72';
