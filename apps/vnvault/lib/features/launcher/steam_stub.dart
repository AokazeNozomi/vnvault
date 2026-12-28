import 'dart:async';

final class SteamGame {
  const SteamGame._(this.appId, this.name);
  final int appId;
  final String name;
}

Future<List<Object>> steamRoots() async => const [];

Future<List<SteamGame>> discoverSteamGames(Iterable<Object> roots) async =>
    const [];
