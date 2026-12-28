import 'dart:async';

import 'preferences.dart';
import 'stores.dart';

/// Web-safe local game record matching Drift's `LocalGame` surface.
class LocalGame {
  const LocalGame({
    required this.id,
    required this.title,
    required this.folderPath,
    required this.executablePath,
    this.coverPath,
    this.steamAppId,
    required this.addedAt,
    this.lastPlayedAt,
  });

  final int id;
  final String title;
  final String folderPath;
  final String executablePath;
  final String? coverPath;
  final int? steamAppId;
  final DateTime addedAt;
  final DateTime? lastPlayedAt;

  LocalGame copyWith({
    int? id,
    String? title,
    String? folderPath,
    String? executablePath,
    String? coverPath,
    bool clearCover = false,
    int? steamAppId,
    bool clearSteamAppId = false,
    DateTime? addedAt,
    DateTime? lastPlayedAt,
  }) => LocalGame(
    id: id ?? this.id,
    title: title ?? this.title,
    folderPath: folderPath ?? this.folderPath,
    executablePath: executablePath ?? this.executablePath,
    coverPath: clearCover ? null : (coverPath ?? this.coverPath),
    steamAppId: clearSteamAppId ? null : (steamAppId ?? this.steamAppId),
    addedAt: addedAt ?? this.addedAt,
    lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
  );
}

/// In-memory Web implementation avoiding `dart:io` and `drift/native.dart`.
class LocalWorkspaceDatabase implements PreferencesStore {
  LocalWorkspaceDatabase.memory();

  factory LocalWorkspaceDatabase.openAtPath(String supportPath) =>
      LocalWorkspaceDatabase.memory();

  final _games = <LocalGame>[];
  final _controller = StreamController<List<LocalGame>>.broadcast();
  var _nextId = 1;
  Preferences _preferences = const Preferences();

  List<LocalGame> _sorted() {
    final copy = List<LocalGame>.of(_games)
      ..sort((a, b) => a.title.compareTo(b.title));
    return List.unmodifiable(copy);
  }

  void _emit() {
    if (!_controller.isClosed) _controller.add(_sorted());
  }

  Future<List<LocalGame>> allGames() async => _sorted();

  Stream<List<LocalGame>> watchGames() async* {
    yield _sorted();
    yield* _controller.stream;
  }

  Future<int> addGame({
    required String title,
    required String folderPath,
    required String executablePath,
    String? coverPath,
    int? steamAppId,
    DateTime? addedAt,
    DateTime? lastPlayedAt,
  }) async {
    if (_games.any((game) => game.folderPath == folderPath)) {
      throw StateError('A local game with this folderPath already exists');
    }
    final id = _nextId++;
    _games.add(
      LocalGame(
        id: id,
        title: title,
        folderPath: folderPath,
        executablePath: executablePath,
        coverPath: coverPath,
        steamAppId: steamAppId,
        addedAt: addedAt ?? DateTime.now().toUtc(),
        lastPlayedAt: lastPlayedAt,
      ),
    );
    _emit();
    return id;
  }

  Future<void> removeGame(int id) async {
    _games.removeWhere((game) => game.id == id);
    _emit();
  }

  Future<void> updateGame(
    int id, {
    String? title,
    String? folderPath,
    String? executablePath,
    String? coverPath,
    bool clearCover = false,
    int? steamAppId,
    bool clearSteamAppId = false,
    DateTime? lastPlayedAt,
  }) async {
    final index = _games.indexWhere((game) => game.id == id);
    if (index < 0) return;
    if (folderPath != null &&
        _games.any((g) => g.id != id && g.folderPath == folderPath)) {
      throw StateError('A local game with this folderPath already exists');
    }
    _games[index] = _games[index].copyWith(
      title: title,
      folderPath: folderPath,
      executablePath: executablePath,
      coverPath: coverPath,
      clearCover: clearCover,
      steamAppId: steamAppId,
      clearSteamAppId: clearSteamAppId,
      lastPlayedAt: lastPlayedAt,
    );
    _emit();
  }

  Future<void> markPlayed(int id, DateTime when) =>
      updateGame(id, lastPlayedAt: when);

  Future<Preferences> preferences() async => _preferences;

  Future<void> savePreferences(Preferences value) async {
    _preferences = value;
  }

  @override
  Future<void> save(Preferences value) => savePreferences(value);

  Future<void> close() async {
    await _controller.close();
  }
}
