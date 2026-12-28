import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vnvault_client/saves.dart' show SaveSnapshot;

import '../../core/stores.dart';
import '../library/library_model.dart';
import 'save_locations.dart';

export 'save_locations.dart' show SaveLocationError, SaveLocations, SaveReview;

final saveMappingStoreProvider = Provider<SaveMappingStore>(
  (ref) => throw StateError('No server selected'),
);

sealed class SaveChoice {
  const SaveChoice();
}

final class KeepLocalSave extends SaveChoice {
  const KeepLocalSave();
}

final class RestoreSave extends SaveChoice {
  const RestoreSave(this.snapshotId);
  final String snapshotId;
}

final launcherControllerProvider =
    NotifierProvider<LauncherController, void>(LauncherController.new);

class LauncherController extends Notifier<void> {
  @override
  void build() {}

  bool get supportsRegistry => false;

  Future<List<String>> patches(int id) async => const [];

  Future<void> rollback(Novel novel) async {
    throw UnsupportedError('Local install rollback requires desktop');
  }

  Future<List<SaveSnapshot>> saveHistory(Novel novel) async => const [];

  Future<void> applySaveChoice(
    Novel novel,
    SaveChoice choice,
    List<SaveSnapshot> reviewedHistory,
  ) async {
    throw UnsupportedError('Save sync requires desktop');
  }

  Future<({SaveLocations locations, String digest})> savedLocations(
    Novel novel,
  ) async => (locations: const SaveLocations(), digest: '');

  Future<SaveReview> reviewLocations(Novel novel, SaveLocations input) async =>
      const SaveReview.automatic();

  Future<void> saveLocations(Novel novel, SaveReview review) async {}

  Future<void> play(Novel novel) async {
    throw UnsupportedError('Local play requires desktop');
  }
}
