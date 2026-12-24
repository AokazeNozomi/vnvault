import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:test/test.dart';
import 'package:vnvault_client/installer.dart';
import 'package:vnvault_client/vnvault_client.dart';

class _Reader implements ClientAuthKeyProvider {
  @override
  Future<String?> get authHeaderValue async =>
      'Bearer ${Platform.environment['API_KEY']!}';
}

/// Runs only against the disposable game created by tool/check_server.sh.
void main() {
  test(
    'RPC manifests install over HTTP, repair a patch and roll back offline',
    () async {
      final root = await Directory.systemTemp.createTemp('install-rpc-');
      addTearDown(() => root.delete(recursive: true));
      final key = _Reader();
      final client = Client('http://127.0.0.1:8080/')..authKeyProvider = key;
      addTearDown(client.close);
      final installer = GameInstaller(
        root: root,
        webBase: Uri.parse('http://127.0.0.1:8082'),
        authorization: () => key.authHeaderValue,
      );
      const id = 1, patch = 'fixture';
      expect(await client.build.patches(id), [patch]);
      final base = await client.build.manifest(id, '');
      final build = await client.build.manifest(id, patch);
      final original = await installer.install(
        base,
        expectedId: id,
        expectedPatch: '',
      );
      expect(await original.readAsString(), 'game data');
      final save = File(path.join(original.parent.path, 'Save', 'slot1'));
      await save.parent.create();
      await save.writeAsString('before');
      Future<File> installPatch() =>
          installer.install(build, expectedId: id, expectedPatch: patch);
      final patched = await installPatch();
      expect(await patched.readAsString(), 'patched data');
      final slot = File(path.join(patched.parent.path, 'Save', 'slot1'));
      expect(await slot.readAsString(), 'before');
      await slot.writeAsString('after');
      await patched.writeAsString('damaged data');
      final repaired = await installPatch();
      expect(await repaired.readAsString(), 'patched data');
      expect(await installer.currentBuild(id), GameInstaller.buildId(build));
      final offline = GameInstaller(
        root: root,
        webBase: installer.webBase,
        authorization: () async =>
            fail('Offline rollback requested credentials'),
      );
      expect(await (await offline.rollback(id)).readAsString(), 'game data');
      expect(await offline.currentBuild(id), GameInstaller.buildId(base));
      expect(await save.readAsString(), 'after');
    },
    skip: Platform.environment['VNVAULT_TEST_BUILDS'] != '1',
  );
}
