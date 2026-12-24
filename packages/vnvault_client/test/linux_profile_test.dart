import 'package:test/test.dart';
import 'package:vnvault_client/linux_profile.dart';

void main() {
  test(
    'desktop and dedicated host agree on Japanese locale and prefix settings',
    () {
      const exe = '/games/First Episode/player.exe';
      const prefix = '/prefix/one';
      final host = HostedTitle.parse({
        'executable': exe,
        'prefix': prefix,
        'arguments': ['a b', '--flag'],
        'gamescope': true,
      });
      const local = LinuxProfile(arguments: ['a b', '--flag'], gamescope: true);
      expect(host.environment, local.environment(prefix));
      expect(host.environment['LC_ALL'], 'ja_JP.UTF-8');
      expect(host.directory, '/games/First Episode');
      expect(host.command, [
        '/usr/bin/gamescope',
        '--',
        '/usr/bin/umu-run',
        exe,
        'a b',
        '--flag',
      ]);
      expect(local.command(exe), [
        'gamescope',
        '--',
        'umu-run',
        exe,
        'a b',
        '--flag',
      ]);
    },
  );
  test('native commands inherit no credentials and Wine can disable locale overrides', () {
    expect(HostedTitle.parse(['/usr/bin/example']).environment, isEmpty);
    final wine = HostedTitle.parse({
      'executable': '/game/a.exe',
      'prefix': '/prefix/two',
      'runner': 'wine',
      'japanese': false,
    });
    expect(wine.environment, {'WINEPREFIX': '/prefix/two'});
    expect(wine.command, ['/usr/bin/wine', '/game/a.exe']);
    for (final prefix in ['relative', '/', '/foo/..']) {
      expect(
        () => const LinuxProfile().environment(prefix),
        throwsFormatException,
      );
    }
  });
}
