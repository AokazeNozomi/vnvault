import 'package:path/path.dart' as p;

/// Shared launch settings for a local prefix or a dedicated Linux host.
/// Executables and arguments remain separate all the way to exec.
class LinuxProfile {
  const LinuxProfile({
    this.wine = false,
    this.protonPath,
    this.japanese = true,
    this.dxvk = true,
    this.gamescope = false,
    this.arguments = const [],
  });
  final bool wine;
  final String? protonPath;
  final bool japanese;
  final bool dxvk;
  final bool gamescope;
  final List<String> arguments;

  Map<String, String> environment(String prefix) {
    if (!p.posix.isAbsolute(prefix) || p.posix.normalize(prefix) == '/') {
      throw const FormatException('A dedicated absolute prefix is required');
    }
    return {
      'WINEPREFIX': prefix,
      if (japanese) ...{'LANG': 'ja_JP.UTF-8', 'LC_ALL': 'ja_JP.UTF-8'},
      if (!dxvk) 'PROTON_USE_WINED3D': '1',
      if (!wine) ...{
        'GAMEID': 'umu-default',
        'PROTONPATH': protonPath ?? 'GE-Proton',
      },
    };
  }

  List<String> command(String executable, {String? bin}) {
    if (!p.posix.isAbsolute(executable) ||
        (bin != null && !p.posix.isAbsolute(bin))) {
      throw const FormatException('Expected an absolute Linux path');
    }
    String program(String name) => bin == null ? name : p.posix.join(bin, name);
    return [
      if (gamescope) ...[program('gamescope'), '--'],
      program(wine ? 'wine' : 'umu-run'),
      executable,
      ...arguments,
    ];
  }
}

/// JSON is read only from a trusted host administrator's local configuration.
/// Native foreground commands can still use the simple argument-list format.
class HostedTitle {
  HostedTitle._(this.command, this.environment, this.directory, this.label);
  final List<String> command;
  final Map<String, String> environment;
  final String? directory;
  final String? label;

  factory HostedTitle.parse(Object? value) {
    if (value is List<dynamic> &&
        value.isNotEmpty &&
        value.first is String &&
        p.posix.isAbsolute(value.first as String)) {
      return HostedTitle._(List<String>.from(value), const {}, null, null);
    }
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid host title');
    }
    final executable = value['executable'] as String;
    final runner = value['runner'] ?? 'umu';
    if (!{'wine', 'umu'}.contains(runner)) {
      throw const FormatException('Unknown runner');
    }
    final profile = LinuxProfile(
      wine: runner == 'wine',
      japanese: value['japanese'] as bool? ?? true,
      dxvk: value['dxvk'] as bool? ?? true,
      gamescope: value['gamescope'] as bool? ?? false,
      protonPath: value['protonPath'] as String?,
      arguments: List<String>.from(
        value['arguments'] as List<dynamic>? ?? const <String>[],
      ),
    );
    return HostedTitle._(
      profile.command(executable, bin: value['bin'] as String? ?? '/usr/bin'),
      profile.environment(value['prefix'] as String),
      p.posix.dirname(executable),
      value['title'] as String?,
    );
  }
}
