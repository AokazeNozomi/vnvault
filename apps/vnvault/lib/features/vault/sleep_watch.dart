import 'dart:async';

import 'package:dbus/dbus.dart';

/// Watches one private session. The signal stream alone can stay silent when
/// dbus loses its socket. Check that the same login manager still owns it.
final class SleepWatch {
  SleepWatch({
    required Stream<bool> preparing,
    required Stream<DBusNameOwnerChangedEvent> owners,
    required this._readOwner,
    required this._disconnect,
    required this._lock,
  }) {
    unawaited(_start(preparing, owners));
  }

  factory SleepWatch.system(void Function() lock) =>
      SleepWatch.onBus(DBusClient.system(), lock);

  /// Takes ownership of a dedicated connection for this session.
  factory SleepWatch.onBus(DBusClient bus, void Function() lock) {
    return SleepWatch(
      preparing: DBusSignalStream(
        bus,
        sender: _service,
        path: DBusObjectPath('/org/freedesktop/login1'),
        interface: 'org.freedesktop.login1.Manager',
        name: 'PrepareForSleep',
        signature: DBusSignature('b'),
      ).map((signal) => signal.values.single.asBoolean()),
      owners: bus.nameOwnerChanged,
      readOwner: () => bus.getNameOwner(_service),
      disconnect: bus.close,
      lock: lock,
    );
  }

  static const _service = 'org.freedesktop.login1';
  final _ready = Completer<bool>();
  Timer? _timer;
  StreamSubscription<bool>? _sleep;
  StreamSubscription<DBusNameOwnerChangedEvent>? _owners;
  final Future<String?> Function() _readOwner;
  final Future<void> Function() _disconnect;
  final void Function() _lock;
  bool _closed = false;

  /// Check ownership before and after attaching the listeners. Mounting can
  /// only begin after the same manager has answered both times.
  Future<bool> get ready => _ready.future;

  Future<String?> _query() =>
      Future.sync(_readOwner).timeout(const Duration(seconds: 2));

  Future<void> _start(
    Stream<bool> preparing,
    Stream<DBusNameOwnerChangedEvent> owners,
  ) async {
    try {
      // A failed initial connection has no match rules to remove.
      final owner = await _query();
      if (_closed) return;
      if (owner == null || owner.isEmpty) {
        _failClosed();
        return;
      }
      _sleep = preparing.listen(
        (sleeping) {
          if (sleeping) _failClosed();
        },
        onError: (Object _) => _failClosed(),
        onDone: _failClosed,
      );
      _owners = owners.listen(
        (event) {
          if (event.name == _service) _failClosed();
        },
        onError: (Object _) => _failClosed(),
        onDone: _failClosed,
      );
      await _probe(owner);
    } on Object {
      _failClosed();
    }
  }

  Future<void> _probe(String owner) async {
    try {
      final current = await _query();
      if (_closed) return;
      if (current != owner) {
        _failClosed();
        return;
      }
      if (!_ready.isCompleted) _ready.complete(true);
      // Never queue calls behind a stalled bus. This timer is independent of
      // filesystem verification, which can block on removable storage.
      _timer = Timer(
        const Duration(seconds: 1),
        () => unawaited(_probe(owner)),
      );
    } on Object {
      _failClosed();
    }
  }

  void _failClosed() {
    if (_closed) return;
    dispose();
    _lock();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    if (!_ready.isCompleted) _ready.complete(false);
    unawaited(
      () async {
        try {
          await Future.wait<void>([?_sleep?.cancel(), ?_owners?.cancel()]);
        } finally {
          await _disconnect();
        }
      }().catchError((Object _) {}),
    );
  }
}
