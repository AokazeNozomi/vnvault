import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/admin.dart';

part 'console_controller.g.dart';

@Riverpod(keepAlive: true)
Admin backend(Ref ref) {
  final api = Admin(
    Uri.base,
    onExpired: () {
      if (ref.mounted) ref.invalidate(identityProvider);
    },
  );
  ref.onDispose(api.close);
  return api;
}

@riverpod
Future<Json> identity(Ref ref) => ref.watch(backendProvider).status();

@riverpod
Future<Json> overview(Ref ref) {
  final timer = Timer.periodic(
    const Duration(seconds: 15),
    (_) => ref.invalidateSelf(),
  );
  ref.onDispose(timer.cancel);
  return ref.watch(backendProvider).execute(Operation.overview);
}

@riverpod
Future<List<LibraryEntry>> games(Ref ref, int offset) =>
    ref.watch(backendProvider).page(offset);

@riverpod
Future<Json> details(Ref ref, int id) => ref.watch(backendProvider).details(id);

@riverpod
Future<Json> extensions(Ref ref) => ref.watch(backendProvider).extensions();

@riverpod
Future<Json> repository(Ref ref, String url) =>
    ref.watch(backendProvider).repository(url);

@riverpod
Future<Json> store(Ref ref, String id, int page) =>
    ref.watch(backendProvider).catalog(id, page);

@riverpod
Future<Json> keys(Ref ref) => ref.watch(backendProvider).keys();

@riverpod
Future<Json> inbox(Ref ref, int page) =>
    ref.watch(backendProvider).execute(Operation.inbox, {'page': page});
