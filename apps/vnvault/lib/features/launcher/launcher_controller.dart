import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vnvault_client/saves.dart';

import '../../core/profile.dart';
import '../connections/connection_controller.dart';
import '../library/library_model.dart';
import 'runtime.dart';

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

  Future<List<Fields>> hosts() async =>
      objects(jsonDecode(await server.client.play.hosts()));
  Future<Fields> control(String host, String action) async {
    final command = prefs.webRtc && (action == 'start' || action == 'resume')
        ? '$action:webrtc'
        : action;
    final payload = jsonDecode(
      await server.client.play.control(host, id, command),
    );
    return payload as Fields;
  }
}
