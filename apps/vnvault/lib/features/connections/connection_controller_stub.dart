import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/origins.dart';
import '../../core/preferences.dart';
import 'artwork_client.dart';
import 'web_rpc_transport.dart';

final connectionProvider = Provider<LibraryConnection>(
  (ref) => throw StateError('No server selected'),
);

class ConnectionAttempt {
  void cancel() {}
}

class StubInstaller {
  const StubInstaller();
  Future<Object?> executable(int id) async => null;
}

/// Minimal Web connection wrapper backed by same-origin cookie requests.
class LibraryConnection {
  LibraryConnection.web({
    required Uri origin,
    this.preferences = const Preferences(),
    void Function()? onUnauthorized,
  }) : origin = parseServerOrigin(origin.toString()),
       client = Client(
         parseServerOrigin(origin.toString()).resolve('api/rpc/').toString(),
         httpClientOverride: WebRpcTransport(
           origin: parseServerOrigin(origin.toString()),
           onUnauthorized: onUnauthorized,
         ),
         connectionTimeout: const Duration(minutes: 10),
       ),
       artwork = ArtworkClient(serverOrigin: origin);

  final Uri origin;
  Preferences preferences;
  final Client client;
  Client get controlClient => client;
  final StubInstaller installer = const StubInstaller();
  final ArtworkClient artwork;
  bool closed = false;
  bool get online => !closed;
  Uri get webOrigin => origin;

  Future<T> track<T>(Future<T> Function() operation) => operation();
  Future<T> exclusive<T>(int id, Future<T> Function() operation) => operation();
  bool busy(int id) => false;
  void rememberLease(String lease, int entry, String host) {}
  Future<void> detach(String lease) async {}

  Future<void> close() async {
    closed = true;
    artwork.close();
    client.close();
  }
}

LibraryConnection createWebLibraryConnection(
  Uri origin, {
  void Function()? onUnauthorized,
}) => LibraryConnection.web(origin: origin, onUnauthorized: onUnauthorized);
