import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:serverpod/serverpod.dart';

import '../builds/catalog.dart';
import '../extensions/domain/types.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import '../library/cover.dart';
import '../library/metadata.dart';
import '../library/scan.dart';
import '../play/broker.dart';
import 'commands.dart';
import 'downloads.dart';
import 'inbox.dart';
import 'promoter.dart';

/// Serializes library scans without a microtask gap between releasing an
/// in-flight scan and waking callers waiting to run a follow-up scan.
final class ScanCoordinator {
  Future<int>? _inFlight;

  bool get isRunning => _inFlight != null;

  /// Starts an exclusive scan; throws [StateError] if another scan is running.
  Future<int> startExclusive(Future<int> Function() action) {
    if (_inFlight != null) {
      throw StateError('Already running');
    }
    return _launch(action);
  }

  /// Waits for any active scan to settle, then immediately starts [action].
  Future<int> runAfterCurrent(Future<int> Function() action) async {
    while (true) {
      final current = _inFlight;
      if (current == null) {
        return _launch(action);
      }
      try {
        await current;
      } on Object {
        // Prior scan failed; continue to execute the queued scan.
      }
    }
  }

  Future<int> _launch(Future<int> Function() action) {
    final completer = Completer<int>();
    _inFlight = completer.future;
    () async {
      try {
        final result = await action();
        _inFlight = null;
        completer.complete(result);
      } on Object catch (error, stackTrace) {
        _inFlight = null;
        completer.completeError(error, stackTrace);
      }
    }();
    return completer.future;
  }
}

/// Injectable orchestrator for admin RPC operations. All job, download and scan
/// coordination state lives on the instance rather than in module globals.
class AdminService {
  AdminService({
    required this._libraryRoot,
    required this._inbox,
    required this._extensions,
    required this._broker,
    DownloadQueue? downloads,
    CoverService? coverService,
    Future<int> Function(Session session, Directory root)? importLibraryFn,
    Future<int> Function(Session session, List<dynamic> matches)?
    importMatchesFn,
    Future<Map<String, dynamic>> Function(
      Session session,
      int id,
      String vndbId,
    )?
    matchTitleFn,
    Future<LibraryEntry?> Function(Session session, int id)? findEntryById,
    Future<LibraryEntry?> Function(Session session, String folder)?
    findEntryByFolder,
    Future<LibraryEntry?> Function(Session session, int id, String title)?
    updateEntryTitle,
    BuildCatalog Function(Directory root)? buildCatalogForRoot,
    Future<Map<String, int>> Function(Directory root)? storageFn,
  }) : _coverService = coverService ?? CoverService(),
       _importLibrary = importLibraryFn ?? importLibrary,
       _importMatches = importMatchesFn ?? importMatches,
       _matchTitle = matchTitleFn ?? matchTitle,
       _findEntryById =
           findEntryById ??
           ((session, id) => LibraryEntry.db.findById(session, id)),
       _findEntryByFolder =
           findEntryByFolder ??
           ((session, folder) => LibraryEntry.db.findFirstRow(
             session,
             where: (row) => row.folder.equals(folder),
           )),
       _updateEntryTitle =
           updateEntryTitle ??
           ((session, id, title) => LibraryEntry.db.updateById(
             session,
             id,
             columnValues: (row) => [row.title(title)],
           )),
       _buildCatalogForRoot = buildCatalogForRoot ?? BuildCatalog.forRoot,
       _storage = storageFn ?? _defaultStorage {
    _downloads =
        downloads ??
        DownloadQueue((purchase, id, cancelled) {
          final currentInbox = _inbox;
          if (currentInbox == null) {
            throw StateError('Configure STORE_INBOX');
          }
          return currentInbox.stage(
            id,
            cancelled,
            (stage) => _extensions.download(
              purchase.store,
              purchase.product,
              stage,
              accountId: purchase.account,
              snapshot: purchase.snapshot,
              cancelled: cancelled,
            ),
          );
        });
  }

  static AdminService? _instance;

  static AdminService get instance =>
      _instance ??= AdminService.fromEnvironment(Platform.environment);

  static void configure(AdminService service) {
    _instance = service;
  }

  factory AdminService.fromEnvironment(
    Map<String, String> env, {
    Extensions? extensions,
    HostBroker? broker,
  }) {
    final libraryValue = env['LIBRARY_ROOT'];
    final libraryRoot = libraryValue != null && libraryValue.isNotEmpty
        ? Directory(libraryValue)
        : null;
    final inboxValue = env['STORE_INBOX'];
    StoreInbox? inbox;
    if (inboxValue != null && inboxValue.isNotEmpty) {
      if (libraryRoot == null) {
        throw StateError('STORE_INBOX requires LIBRARY_ROOT');
      }
      inbox = StoreInbox(Directory(inboxValue), libraryRoot);
    }
    return AdminService(
      libraryRoot: libraryRoot,
      inbox: inbox,
      extensions: extensions ?? Extensions.instance,
      broker: broker ?? HostBroker.instance,
    );
  }

  final Directory? _libraryRoot;
  final StoreInbox? _inbox;
  final Extensions _extensions;
  final HostBroker _broker;
  final CoverService _coverService;
  late final DownloadQueue _downloads;
  final Future<int> Function(Session session, Directory root) _importLibrary;
  final Future<int> Function(Session session, List<dynamic> matches)
  _importMatches;
  final Future<Map<String, dynamic>> Function(
    Session session,
    int id,
    String vndbId,
  )
  _matchTitle;
  final Future<LibraryEntry?> Function(Session session, int id) _findEntryById;
  final Future<LibraryEntry?> Function(Session session, String folder)
  _findEntryByFolder;
  final Future<LibraryEntry?> Function(Session session, int id, String title)
  _updateEntryTitle;
  final BuildCatalog Function(Directory root) _buildCatalogForRoot;
  final Future<Map<String, int>> Function(Directory root) _storage;

  final _jobs = <Map<String, Object>>[];
  final _active = <String>{};
  final _scans = ScanCoordinator();
  int _number = 0;

  Directory _requireLibraryRoot() {
    final root = _libraryRoot;
    if (root == null) throw StateError('Missing LIBRARY_ROOT');
    return root;
  }

  Future<String> execute(Session session, String action, String payload) async {
    final command = parseAdminCommand(action, payload);
    return executeCommand(session, command);
  }

  Future<String> _runTrackedJob(
    String key,
    String label,
    Future<Map<String, dynamic>> Function() action, {
    bool checkActive = true,
  }) async {
    if (checkActive && !_active.add(key)) {
      throw StateError('Already running');
    }
    final job = <String, Object>{
      'id': '${++_number}',
      'label': label,
      'state': 'running',
      'submittedAt': DateTime.now().toUtc().toIso8601String(),
    };
    _jobs.insert(0, job);
    if (_jobs.length > 100) _jobs.removeLast();
    try {
      final result = await action();
      job['state'] = 'complete';
      return jsonEncode(result);
    } catch (_) {
      job['state'] = 'failed';
      rethrow;
    } finally {
      job['finishedAt'] = DateTime.now().toUtc().toIso8601String();
      if (checkActive) _active.remove(key);
    }
  }

  Future<String> executeCommand(Session session, AdminCommand command) async =>
      switch (command) {
        OverviewCommand() => _overview(),
        InboxCommand(:final page) => _withInbox(
          (inbox) async => {
            ...await inbox.list(page),
            ...await _storage(inbox.directory),
          },
          unconfigured: {'configured': false},
        ),
        DownloadCommand(
          :final id,
          :final productId,
          :final snapshot,
          :final account,
        ) =>
          _withInbox(
            (_) => _stageSingleDownload(id, productId, snapshot, account),
          ),
        QueueDownloadsCommand(
          :final id,
          :final productIds,
          :final snapshot,
          :final account,
        ) =>
          _withInbox(
            (_) async => {
              'count': _downloads
                  .enqueue(id, productIds, snapshot, account: account)
                  .length,
            },
          ),
        CancelDownloadCommand(:final id) => _withInbox((_) async {
          _downloads.cancel(id);
          return {};
        }),
        RetryDownloadCommand(:final id) => _withInbox(
          (_) async => {'id': _downloads.retry(id).id},
        ),
        VerifyStagedCommand(:final id, :final sha256, :final stamp) =>
          _withInbox(
            (inbox) => _checkStaged(inbox, id, sha256, stamp, remove: false),
          ),
        RemoveStagedCommand(:final id, :final sha256, :final stamp) =>
          _withInbox(
            (inbox) => _checkStaged(inbox, id, sha256, stamp, remove: true),
          ),
        CredentialApprovedCommand() => _setCredential(command),
        ConfigureApprovedCommand() => _configureExtension(command),
        StartStoreOAuthCommand(:final id) => jsonEncode(
          await _extensions.startStoreOAuth(id),
        ),
        InstallApprovedCommand() => _runTrackedJob(
          'installApproved:${command.id}',
          command.action,
          () async {
            await _extensions.install(
              command.url,
              command.id,
              expectedDigest: command.expectedDigest,
              expectedApproval: command.expectedApproval,
              expectedRevision: command.expectedRevision,
            );
            return {};
          },
        ),
        RescanCommand() => _runTrackedJob(
          'rescan',
          command.action,
          () async => {
            'count': await _scans.startExclusive(
              () => _importLibrary(session, _requireLibraryRoot()),
            ),
          },
          checkActive: false,
        ),
        ImportCommand() => _runTrackedJob(
          'import',
          command.action,
          () async => {
            'count': await _importMatches(session, command.matches),
          },
        ),
        PromoteStagedCommand() => _runTrackedJob(
          'promoteStaged:${command.id}',
          command.action,
          () => _promoteStaged(session, command, _requireLibraryRoot()),
        ),
        PreviewCoverCommand() => _runTrackedJob(
          'previewCover:${command.id}',
          command.action,
          () => _coverService.preview(
            session,
            id: command.id,
            game: command.game,
            index: command.index,
          ),
        ),
        SaveCoverCommand() => _runTrackedJob(
          'saveCover:${command.id}',
          command.action,
          () => _coverService.save(
            session,
            id: command.id,
            game: command.game,
            index: command.index,
            digest: command.digest,
            sexual: command.sexual,
            violence: command.violence,
            version: command.version,
          ),
        ),
        RemoveCoverCommand() => _runTrackedJob(
          'removeCover:${command.id}',
          command.action,
          () => _coverService.remove(
            session,
            id: command.id,
            version: command.version,
          ),
        ),
        PatchesCommand() => _runTrackedJob(
          'patches:${command.id}',
          command.action,
          () async {
            final root = _requireLibraryRoot();
            final entry = await _findEntryById(session, command.id);
            if (entry == null) throw StateError('Unknown title');
            return {'patches': await _buildCatalogForRoot(root).patches(entry)};
          },
        ),
        ComposeCommand() => _runTrackedJob(
          'compose:${command.id}',
          command.action,
          () async {
            final root = _requireLibraryRoot();
            final entry = await _findEntryById(session, command.id);
            if (entry == null) throw StateError('Unknown title');
            final build = await _buildCatalogForRoot(
              root,
            ).prepare(entry, command.patch);
            return {
              'message': 'Verified ${build.files.length} files',
              'build': build.id,
            };
          },
        ),
        MatchCommand() => _runTrackedJob(
          'match:${command.id}',
          command.action,
          () {
            _requireLibraryRoot();
            return _matchTitle(session, command.id, checkedVndbId(command.vndbId));
          },
        ),
        OverrideCommand() => _runTrackedJob(
          'override:${command.id}',
          command.action,
          () async {
            _requireLibraryRoot();
            final changed = await _updateEntryTitle(
              session,
              command.id,
              command.title,
            );
            if (changed == null) throw StateError('Unknown title');
            return {'message': 'Title saved'};
          },
        ),
        DetachCommand() => _runTrackedJob(
          'detach:${command.id}',
          command.action,
          () async {
            _requireLibraryRoot();
            await _broker.interrupt(
              command.id,
              command.action,
              command.generation,
            );
            return {'message': 'Detached'};
          },
        ),
        StopCommand() => _runTrackedJob(
          'stop:${command.id}',
          command.action,
          () async {
            _requireLibraryRoot();
            await _broker.interrupt(
              command.id,
              command.action,
              command.generation,
            );
            return {'message': 'Stopped'};
          },
        ),
      };

  Future<String> _overview() async {
    final root = _requireLibraryRoot();
    final hosts = _broker.overview();
    final catalog = await _extensions.catalog();
    final stores = (catalog['extensions'] as List)
        .whereType<Map<String, dynamic>>()
        .where((row) => row['kind'] == 'store')
        .map(
          (row) => {
            'id': row['id'],
            'name': row['name'],
            'status': row['enabled'] != true
                ? 'disabled'
                : row['configured'] == true
                ? 'linked'
                : 'unlinked',
          },
        );
    final jobs = [..._jobs, ..._downloads.jobs]
      ..sort(
        (a, b) =>
            (b['submittedAt'] as String).compareTo(a['submittedAt'] as String),
      );
    return jsonEncode({
      'jobs': jobs,
      'hosts': hosts,
      'stores': stores.toList(),
      'sessions': [
        for (final host in hosts)
          if (host['entryId'] != null)
            {
              'id': host['id'],
              'generation': host['generation'],
              'title': '${host['name']} · #${host['entryId']}',
              'state': host['state'],
            },
      ],
      'storage': await _storage(root),
    });
  }

  Future<String> _setCredential(CredentialApprovedCommand command) async =>
      jsonEncode(
        await _extensions.setCredential(
          command.id,
          command.credential,
          accountId: command.account,
          label: command.label,
          expectedApproval: command.expectedApproval,
          expectedRevision: command.expectedRevision,
        ),
      );

  Future<String> _configureExtension(ConfigureApprovedCommand command) async {
    await _extensions.configure(
      command.id,
      command.configAction,
      expectedApproval: command.expectedApproval,
      expectedRevision: command.expectedRevision,
    );
    return jsonEncode(<String, dynamic>{});
  }

  Future<Map<String, dynamic>> _promoteStaged(
    Session session,
    PromoteStagedCommand command,
    Directory root,
  ) async {
    final inbox = _inbox;
    if (inbox == null) throw StateError('Configure STORE_INBOX');
    if (_downloads.active(command.id)) {
      throw StateError('Download still active');
    }
    final PromotionTarget resolvedTarget = switch (command.target) {
      PendingGamePromotion(:final targetName) => GamePromotionTarget(
        targetName,
      ),
      PendingPatchPromotion(:final targetName, :final entryId) => await () async {
        final entry = await _findEntryById(session, entryId);
        if (entry == null) throw StateError('Unknown title');
        return PatchPromotionTarget(
          targetName: targetName,
          entryFolder: entry.folder,
        );
      }(),
    };
    final promoted = await inbox.promote(
      command.id,
      command.sha256,
      command.stamp,
      target: resolvedTarget,
    );
    final isGame = resolvedTarget is GamePromotionTarget;
    final indexed = isGame
        ? await _scans.runAfterCurrent(() => _importLibrary(session, root))
        : null;
    if (isGame) {
      try {
        final entry = await _findEntryByFolder(session, promoted.destination);
        if (entry != null && entry.id != null) {
          unawaited(
            _buildCatalogForRoot(
              root,
            ).prepare(entry, '').then<void>((_) {}, onError: (Object _) {}),
          );
        }
      } on Object {
        // Digest pre-warming is best-effort after promotion succeeds.
      }
    }
    return {
      'ok': true,
      'destination': promoted.destination,
      'files': promoted.files,
      'indexed': ?indexed,
    };
  }

  Future<String> _withInbox(
    Future<Map<String, Object>> Function(StoreInbox inbox) action, {
    Map<String, Object>? unconfigured,
  }) async {
    final inbox = _inbox;
    if (inbox == null) {
      if (unconfigured != null) return jsonEncode(unconfigured);
      throw StateError('Configure STORE_INBOX');
    }
    return jsonEncode(await action(inbox));
  }

  Future<Map<String, Object>> _stageSingleDownload(
    String id,
    String productId,
    String snapshot,
    String account,
  ) async {
    final job = _downloads
        .enqueue(id, [productId], snapshot, account: account)
        .single;
    final receipt = await job.done;
    if (receipt == null) {
      final reason = job.failureReason;
      if (reason != null) throw DownloadFailureException(reason);
      throw StateError('Download failed or cancelled');
    }
    return {'message': 'Staged ${receipt.bytes} bytes in the store inbox'};
  }

  Future<Map<String, Object>> _checkStaged(
    StoreInbox inbox,
    String id,
    String sha256,
    String stamp, {
    required bool remove,
  }) async {
    if (_downloads.active(id)) throw StateError('Download still active');
    final ok = await inbox.check(id, sha256, stamp, remove: remove);
    return {'ok': ok};
  }
}

Future<Map<String, int>> _defaultStorage(Directory root) async {
  if (Platform.isLinux) {
    try {
      final usage = await Process.run(
        '/usr/bin/df',
        ['-B1', '--output=size,avail', '--', root.path],
        environment: {'LC_ALL': 'C'},
        includeParentEnvironment: false,
      );
      if (usage.exitCode == 0) {
        final fields = (usage.stdout as String)
            .trim()
            .split('\n')
            .last
            .trim()
            .split(RegExp(r'\s+'));
        if (fields.length >= 2) {
          return {
            'bytes': int.parse(fields.first),
            'freeBytes': int.parse(fields.last),
          };
        }
      }
    } on ProcessException {
      // Minimal containers may omit GNU coreutils.
    } on FormatException {
      // Ignore unexpected df output rather than breaking overview/inbox.
    }
  }
  return {};
}
