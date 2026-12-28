import 'dart:convert';

export 'save_locations_io.dart'
    if (dart.library.js_interop) 'save_locations_stub.dart'
    show readSaveManifest;

enum SaveLocationError implements Exception {
  folder,
  manifest,
  registry,
  changed,
}

/// Per-installation choices. Never infer registry values or custom folders
/// from library metadata, and never send the manifest or its path to a host.
final class SaveLocations {
  const SaveLocations({
    this.path = '',
    this.title = '',
    this.folders = '',
    this.registry = '',
  });

  final String path, title, folders, registry;
  bool get automatic =>
      path.isEmpty && folders.isEmpty && registry.isEmpty && title.isEmpty;

  List<String> get extraDirectories {
    final entries = _lines(folders);
    if (entries.length > 32) throw SaveLocationError.folder;
    final seen = <String>{};
    for (final folder in entries) {
      if (folder.length > 512 ||
          folder
              .split('/')
              .any((part) => part.isEmpty || part == '.' || part == '..') ||
          !seen.add(folder.toLowerCase())) {
        throw SaveLocationError.folder;
      }
    }
    return entries;
  }

  Map<String, List<String>> get approvedValues {
    final entries = _lines(registry);
    if (entries.length > 16 || (registry.isNotEmpty && entries.isEmpty)) {
      throw SaveLocationError.registry;
    }
    final result = <String, List<String>>{};
    for (final row in entries) {
      final slash = row.lastIndexOf('/');
      if (slash <= 0 || slash == row.length - 1) {
        throw SaveLocationError.registry;
      }
      result
          .putIfAbsent(row.substring(0, slash), () => [])
          .add(row.substring(slash + 1));
    }
    return result;
  }

  static List<String> _lines(String input) => const LineSplitter()
      .convert(input)
      .map((row) => row.trim().replaceAll(r'\', '/'))
      .where((row) => row.isNotEmpty)
      .toList();
}

final class SaveReview {
  const SaveReview(this.locations, this.digest, this.patterns);
  const SaveReview.automatic() : this(const SaveLocations(), '', const []);
  final SaveLocations locations;
  final String digest;
  final List<String> patterns;
}
