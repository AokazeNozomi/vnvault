import 'package:flutter_riverpod/flutter_riverpod.dart';

final workDatabaseProvider = Provider<WorkDatabase>(
  (ref) => throw StateError('No server selected'),
);

class Download {
  const Download({
    required this.entry,
    required this.title,
    required this.patch,
    this.paused = false,
    this.saveRecovery = false,
  });

  final int entry;
  final String title;
  final String patch;
  final bool paused;
  final bool saveRecovery;

  Download copyWith({
    int? entry,
    String? title,
    String? patch,
    bool? paused,
    bool? saveRecovery,
  }) => Download(
    entry: entry ?? this.entry,
    title: title ?? this.title,
    patch: patch ?? this.patch,
    paused: paused ?? this.paused,
    saveRecovery: saveRecovery ?? this.saveRecovery,
  );
}

class WorkDatabase {
  WorkDatabase.memory();

  Future<List<Download>> all() async => const [];
  Stream<List<Download>> watchAll() => Stream.value(const []);
  Future<void> enqueue(Download task) async {}
  Future<void> remove(int id) async {}
  Future<void> close() async {}
}
