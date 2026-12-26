import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/artwork_client.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/vault/vault_storage.dart';
import 'package:vnvault_client/vnvault_client.dart';

class UnusedVaultStorage extends Fake implements VaultStorage {
  int calls = 0;

  @override
  Future<bool> configured() async {
    calls++;
    return false;
  }

  @override
  Future<Directory> mount(String passphrase, {required bool initialize}) async {
    calls++;
    throw StateError('Unexpected mount');
  }

  @override
  Future<void> unmount() async => calls++;
}

class DiskVaultStorage implements VaultStorageMonitor {
  DiskVaultStorage(this.directory);
  final Directory directory;
  final events = <String>[];
  bool refuse = false;
  bool busy = false;
  Completer<void>? gate;
  Future<bool>? probe;

  @override
  Future<bool> attached() => probe ?? Future.value(true);

  @override
  Future<bool> configured() async =>
      File(p.join(directory.path, 'connection.json')).exists();

  @override
  Future<Directory> mount(String passphrase, {required bool initialize}) async {
    events.add('mount');
    await gate?.future;
    return directory;
  }

  @override
  Future<void> unmount() async {
    events.add('unmount');
    if (refuse) throw StateError('Simulated busy mount');
  }
}

class FakeLibraryDatabase extends Fake implements LibraryDatabase {
  final saved = <Preferences>[];

  @override
  Future<void> save(Preferences value) async => saved.add(value);

  @override
  Future<void> updateMetadata(int id, String json) async {}
}

class FakeClient extends Fake implements Client {
  FakeClient({this._play, this._library});

  final EndpointPlay? _play;
  final EndpointLibrary? _library;

  @override
  EndpointPlay get play => _play ?? (throw UnimplementedError('play'));

  @override
  EndpointLibrary get library =>
      _library ?? (throw UnimplementedError('library'));
}

class FakeLibraryConnection extends Fake implements LibraryConnection {
  FakeLibraryConnection({
    this._online = false,
    this._preferences = const Preferences(solid: true),
    Uri? origin,
    GameRuntime? runtime,
    this._client,
    this._controlClient,
    this._artwork,
  }) : origin = origin ?? Uri.parse('https://example.invalid'),
       runtime = runtime ?? GameRuntime();

  bool _online;
  @override
  bool get online => _online;
  set online(bool value) => _online = value;

  Preferences _preferences;
  @override
  Preferences get preferences => _preferences;
  @override
  set preferences(Preferences value) => _preferences = value;

  bool closedValue = false;
  @override
  bool get closed => closedValue;

  @override
  final Uri origin;

  @override
  final GameRuntime runtime;

  final Client? _client;
  @override
  Client get client => _client ?? (throw UnimplementedError('client'));

  final Client? _controlClient;
  @override
  Client get controlClient =>
      _controlClient ?? _client ?? (throw UnimplementedError('controlClient'));

  final ArtworkClient? _artwork;
  @override
  ArtworkClient get artwork =>
      _artwork ?? (throw UnimplementedError('artwork'));

  final leases = <String>[];
  final cleanups = <Future<void> Function()>[];

  @override
  void registerCleanup(Future<void> Function() close) => cleanups.add(close);

  @override
  Future<T> track<T>(Future<T> Function() operation) => operation();

  @override
  void rememberLease(String lease, int entry, String host) {
    leases.add('attach:$host/$entry/$lease');
  }

  @override
  Future<void> detach(String lease) async => leases.add('detach:$lease');
}
