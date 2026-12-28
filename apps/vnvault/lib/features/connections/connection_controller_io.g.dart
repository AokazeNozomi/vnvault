// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connection_controller_io.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(connection)
final connectionProvider = ConnectionProvider._();

final class ConnectionProvider
    extends
        $FunctionalProvider<
          LibraryConnection,
          LibraryConnection,
          LibraryConnection
        >
    with $Provider<LibraryConnection> {
  ConnectionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectionHash();

  @$internal
  @override
  $ProviderElement<LibraryConnection> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LibraryConnection create(Ref ref) {
    return connection(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LibraryConnection value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LibraryConnection>(value),
    );
  }
}

String _$connectionHash() => r'4824696aee49987553d43390800fcdf4d34ee88c';
