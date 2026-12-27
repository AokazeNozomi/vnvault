import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/operations.dart';
import '../auth/auth_controller.dart';
import 'library_model.dart';

part 'library_controller.g.dart';

@riverpod
Future<List<LibraryEntry>> games(Ref ref, int offset) =>
    ref.watch(adminClientProvider).page(offset);

@riverpod
Future<TitleDetails> details(Ref ref, int id) =>
    ref.watch(adminClientProvider).details(id);

@Riverpod(keepAlive: true)
class LibraryController extends _$LibraryController {
  @override
  void build() {}

  Future<ActionResult> rescan() async {
    final result = await ref
        .read(adminClientProvider)
        .execute(Operation.rescan);
    if (ref.mounted) ref.invalidate(gamesProvider);
    return ActionResult.fromJson(result);
  }

  Future<ActionResult> importMatches(List<Map<String, String>> matches) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.import,
      {'matches': matches},
    );
    if (ref.mounted) {
      ref.invalidate(gamesProvider);
      ref.invalidate(detailsProvider);
    }
    return ActionResult.fromJson(result);
  }

  Future<void> saveTitle(int id, String title) async {
    await ref.read(adminClientProvider).execute(Operation.override, {
      'id': id,
      'title': title,
    });
    if (ref.mounted) {
      ref.invalidate(detailsProvider(id));
      ref.invalidate(gamesProvider);
    }
  }

  Future<void> matchVndb(int id, String vndbId) async {
    await ref.read(adminClientProvider).execute(Operation.match, {
      'id': id,
      'vndbId': vndbId,
    });
    if (ref.mounted) {
      ref.invalidate(detailsProvider(id));
      ref.invalidate(gamesProvider);
    }
  }

  Future<List<String>> listPatches(int id) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.patches,
      {'id': id},
    );
    return ActionResult.fromJson(result).patches;
  }

  Future<ActionResult> composeBuild(int id, String patch) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.compose,
      {'id': id, 'patch': patch},
    );
    return ActionResult.fromJson(result);
  }

  Future<CoverPreview> previewCover({
    required int entryId,
    required String game,
    required int index,
  }) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.previewCover,
      {'id': entryId, 'game': game, 'index': index},
    );
    return CoverPreview.fromJson(result);
  }

  Future<bool> saveCover({
    required int entryId,
    required String game,
    required int index,
    required String? version,
    required String digest,
    required int sexual,
    required int violence,
  }) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.saveCover,
      {
        'id': entryId,
        'game': game,
        'index': index,
        'version': version,
        'digest': digest,
        'sexual': sexual,
        'violence': violence,
      },
    );
    final saved = ActionResult.fromJson(result).saved;
    if (saved && ref.mounted) ref.invalidate(detailsProvider(entryId));
    return saved;
  }

  Future<void> removeCover(int id, String version) async {
    await ref.read(adminClientProvider).execute(Operation.removeCover, {
      'id': id,
      'version': version,
    });
    if (ref.mounted) ref.invalidate(detailsProvider(id));
  }

  Future<MetadataSearchResult> searchMetadata(
    String provider,
    String query,
    int page,
  ) => ref.read(adminClientProvider).searchMetadata(provider, query, page);

  Future<MetadataRecordDetails> lookupMetadata(String provider, String id) =>
      ref.read(adminClientProvider).lookupMetadata(provider, id);
}
