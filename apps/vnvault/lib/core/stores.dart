import 'preferences.dart';

abstract interface class PreferencesStore {
  Future<void> save(Preferences value);
}

final class SavedMapping {
  const SavedMapping({
    required this.manifestPath,
    required this.manifestTitle,
    required this.manifestDigest,
    required this.extraDirectories,
    required this.registryValues,
  });

  final String manifestPath;
  final String manifestTitle;
  final String manifestDigest;
  final String extraDirectories;
  final String registryValues;
}

typedef TitleEntry = ({String name, String folder});

abstract interface class SaveMappingStore {
  Future<TitleEntry?> titleEntry(int id);
  Future<SavedMapping?> loadMapping(int id, String folder);
  Future<void> setMapping(
    int id,
    String folder,
    String path,
    String title, {
    String manifestDigest = '',
    String extraDirectories = '',
    String registryValues = '',
  });
}
