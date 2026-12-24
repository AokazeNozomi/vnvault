import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vnvault_client/saves.dart';

import '../../core/profile.dart';
import '../connections/connection_controller.dart';
import '../library/library_model.dart';
import 'runtime.dart';

enum HostState { idle, suspended, running, waiting }

/// Only authenticated, live records for the current connection can be used.
class StreamHost {
  const StreamHost._(this.id, this.name, this.entry, this.state);

  final String id, name;
  final int? entry;
  final HostState state;

  bool get needsTakeover =>
      state == HostState.running || state == HostState.waiting;

  static bool connected(LibraryConnection server) =>
      server.online && !(GameRuntime.supported && server.runtime.locked);

  static Future<List<StreamHost>> list(LibraryConnection server) async {
    if (!connected(server)) return const [];
    final records = objects(jsonDecode(await server.client.play.hosts()));
    if (!connected(server)) return const [];
    final hosts = <StreamHost>[];
    for (final row in records) {
      final id = label(row['id']);
      final name = label(row['name']);
      if (row['online'] != true || id.isEmpty) continue;
      final state = HostState.values
          .where((s) => s.name == row['state'])
          .firstOrNull;
      if (state == null ||
          (row['status'] != null && row['status'] != state.name)) {
        continue;
      }
      final entry = row['entryId'];
      if (state == HostState.idle
          ? entry != null
          : entry is! int || entry <= 0) {
        continue;
      }
      hosts.add(
        StreamHost._(id, name.isEmpty ? id : name, entry as int?, state),
      );
    }
    return hosts;
  }
}

class Launcher {
  Launcher(this.server, this.novel, this.prefs);
  final LibraryConnection server;
  final Novel novel;
  final Preferences prefs;
  int get id => novel.id;
  String get prefix => p.join(server.home.path, 'prefixes', id.toString());
  Future<File> executable() async =>
      await server.installer.executable(id) ??
      (throw StateError('Install missing'));

  Future<LudusaviRules> readRules(
    String path,
    String title,
    String directory,
  ) async {
    if (!p.isAbsolute(path) ||
        title.isEmpty ||
        path.startsWith(r'\\') ||
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const FormatException(
        'Expected a trusted local Ludusavi file and game name',
      );
    }
    final file = File(path);
    if (await file.length() > 32 * 1024 * 1024) {
      throw const FormatException('Manifest is too large');
    }
    return ludusaviRules(
      await file.readAsString(),
      title,
      directory,
      prefix: Platform.isLinux ? prefix : null,
    );
  }

  Future<SaveSync> saves() async {
    final directory = (await executable()).parent.path;
    final mapping = await server.database.mapping(id, novel.folder);
    final rules = mapping == null
        ? null
        : await readRules(
            mapping.manifestPath,
            mapping.manifestTitle,
            directory,
          );
    return SaveSync(
      server.client,
      id,
      directory,
      stateDirectory: p.join(server.home.path, 'sync', id.toString()),
      prefix: Platform.isLinux ? prefix : null,
      title: Platform.isLinux && rules == null ? novel.title : null,
      rules: rules,
    );
  }

  Future<void> play() => server.exclusive(id, () async {
    final file = await executable();
    final sync = server.online && prefs.sync ? await saves() : null;
    await sync?.beforeLaunch();
    if (server.closed || server.runtime.locked) return;
    final process = await server.runtime.launch(
      directory: file.parent,
      executable: p.basename(file.path),
      prefix: Directory(prefix),
      profile: LaunchProfile(
        wine: prefs.wine,
        japanese: prefs.japanese,
        dxvk: prefs.dxvk,
        gamescope: prefs.gamescope,
        protonPath: prefs.protonPath.isEmpty ? null : prefs.protonPath,
      ),
    );
    await process.exitCode;
    if (!server.closed && !server.runtime.locked) await sync?.afterExit();
  });

  Future<List<StreamHost>> hosts() => StreamHost.list(server);
  Future<Fields> control(String host, String action) async {
    final command =
        prefs.webRtc && const {'start', 'resume', 'takeover'}.contains(action)
        ? '$action:webrtc'
        : action;
    final payload = jsonDecode(
      await server.client.play.control(host, id, command),
    );
    return payload as Fields;
  }
}
