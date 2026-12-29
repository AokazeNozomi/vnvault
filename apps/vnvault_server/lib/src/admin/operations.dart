import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:serverpod/serverpod.dart';

import '../builds/catalog.dart';
import '../extensions/domain/types.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import '../library/cover.dart';
import '../library/entry_source_store.dart';
import '../library/metadata.dart';
import '../library/scan.dart';
import '../play/broker.dart';
import 'auto_importer.dart';
import 'commands.dart';
import 'downloads.dart';
import 'hidden_store_items.dart';
import 'inbox.dart';
import 'promoter.dart';
import 'staged_item_store.dart';

typedef SessionFactory = Future<T> Function<T>(
  Future<T> Function(Session session) action,
);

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
    Future<List<LibraryEntry>> Function(Session session, String destination)?
    findEntriesByDestination,
    Future<LibraryEntry?> Function(Session session, int id, String title)?
    updateEntryTitle,
    BuildCatalog Function(Directory root)? buildCatalogForRoot,
    Future<Map<String, int>> Function(Directory root)? storageFn,
    this._withSession,
    StagedItemRepository Function(Session session)? stagedStoreFor,
    HiddenStoreItemsRepository Function(Session session)? hiddenStoreFor,
    EntrySourceRepository Function(Session session)? entrySourceStoreFor,
    AutoImporter? autoImporter,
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
       _findEntriesByDestination =
           findEntriesByDestination ?? _defaultFindEntriesByDestination,
       _updateEntryTitle =
           updateEntryTitle ??
           ((session, id, title) => LibraryEntry.db.updateById(
             session,
             id,
             columnValues: (row) => [row.title(title)],
           )),
       _buildCatalogForRoot = buildCatalogForRoot ?? BuildCatalog.forRoot,
       _storage = storageFn ?? _defaultStorage,
       _hasCustomStagedStore = stagedStoreFor != null,
       _stagedStoreFor = stagedStoreFor ?? PostgresStagedItemStore.new,
       _hiddenStoreFor = hiddenStoreFor ?? PostgresHiddenStoreItemsStore.new,
       _hasCustomEntrySourceStore = entrySourceStoreFor != null,
       _entrySourceStoreFor =
           entrySourceStoreFor ?? PostgresEntrySourceStore.new,
       _explicitAutoImporter = autoImporter {
    _downloads =
        downloads ??
        DownloadQueue(
          (purchase, id, cancelled, {onProgress}) {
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
                onProgress: onProgress,
              ),
            );
          },
          onStaged: (job, receipt) {
            final importer = _resolvedAutoImporter;
            if (importer == null) return;
            unawaited(
              importer.handleStaged(
                job.purchase,
                job.id,
                receipt,
                title: job.title,
              ),
            );
          },
        );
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
  final Future<List<LibraryEntry>> Function(Session session, String destination)
  _findEntriesByDestination;
  final Future<LibraryEntry?> Function(Session session, int id, String title)
  _updateEntryTitle;
  final BuildCatalog Function(Directory root) _buildCatalogForRoot;
  final Future<Map<String, int>> Function(Directory root) _storage;
  SessionFactory? _withSession;
  final bool _hasCustomStagedStore;
  final StagedItemRepository Function(Session session) _stagedStoreFor;
  final HiddenStoreItemsRepository Function(Session session) _hiddenStoreFor;
  final bool _hasCustomEntrySourceStore;
  final EntrySourceRepository Function(Session session) _entrySourceStoreFor;
  final AutoImporter? _explicitAutoImporter;
  AutoImporter? _cachedAutoImporter;
  bool _initialized = false;

  static String _escapeLike(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  static Future<List<LibraryEntry>> _defaultFindEntriesByDestination(
    Session session,
    String destination,
  ) async {
    final prefix = '${_escapeLike(destination)}/%';
    final rows = await LibraryEntry.db.find(
      session,
      where: (row) => row.folder.equals(destination) | row.folder.like(prefix),
    );
    return rows
        .where(
          (entry) =>
              entry.folder == destination ||
              entry.folder.startsWith('$destination/'),
        )
        .toList();
  }

  final _jobs = <Map<String, Object>>[];
  final _active = <String>{};
  final _scans = ScanCoordinator();
  int _number = 0;

  void attachSessionFactory(SessionFactory factory) {
    _withSession = factory;
    _cachedAutoImporter = null;
  }

  Future<void> initialize() async {
    final withSession = _withSession;
    if (withSession == null) return;
    await withSession((session) async {
      await _stagedStoreFor(session).initialize();
      await _hiddenStoreFor(session).initialize();
      await _entrySourceStoreFor(session).initialize();
    });
    _initialized = true;
  }

  Future<void> _recordEntrySource(
    Session session,
    String destination, {
    required String store,
    required String account,
    required String productId,
  }) async {
    if (!_hasCustomEntrySourceStore && !_initialized && _withSession == null) {
      return;
    }
    final entries = await _findEntriesByDestination(session, destination);
    if (entries.isEmpty) return;
    ({Map<String, dynamic> product, Set<String> extraArtworkHosts})? cached;
    try {
      cached = await _extensions.readCachedStoreProduct(
        store,
        account,
        productId,
      );
    } on Object {
      cached = null;
    }
    final coverUrl = normalizeCachedCoverUrl(cached?.product['coverUrl']);
    final isAdult = cached?.product['isAdult'] is bool
        ? cached!.product['isAdult'] as bool
        : null;
    final sourceStore = _entrySourceStoreFor(session);
    for (final entry in entries) {
      final entryId = entry.id;
      if (entryId == null) continue;
      await sourceStore.upsert(
        EntrySourceRecord(
          entryId: entryId,
          store: store,
          account: account,
          productId: productId,
          coverUrl: coverUrl,
          isAdult: isAdult,
        ),
      );
    }
  }

  AutoImporter? get _resolvedAutoImporter {
    final explicit = _explicitAutoImporter;
    if (explicit != null) return explicit;
    final cached = _cachedAutoImporter;
    if (cached != null) return cached;
    final inbox = _inbox;
    final libraryRoot = _libraryRoot;
    final withSession = _withSession;
    if (inbox == null || libraryRoot == null || withSession == null) {
      return null;
    }
    return _cachedAutoImporter = AutoImporter(
      inbox: inbox,
      libraryRoot: libraryRoot,
      scans: _scans,
      withSession: withSession,
      importLibraryFn: _importLibrary,
      stagedStoreFor: _stagedStoreFor,
      recordEntrySource: (session, destination, purchase) =>
          _recordEntrySource(
            session,
            destination,
            store: purchase.store,
            account: purchase.account,
            productId: purchase.product,
          ),
      prewarmBuild: (session, destination) async {
        final entry = await _findEntryByFolder(session, destination);
        if (entry != null && entry.id != null) {
          await _buildCatalogForRoot(libraryRoot).prepare(entry, '');
        }
      },
    );
  }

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
          (inbox) => _listInbox(session, inbox, page),
          unconfigured: {'configured': false},
        ),
        DownloadCommand(
          :final id,
          :final productId,
          :final snapshot,
          :final account,
          :final title,
        ) =>
          _withInbox(
            (_) => _stageSingleDownload(
              id,
              productId,
              snapshot,
              account,
              title: title,
            ),
          ),
        QueueDownloadsCommand(
          :final id,
          :final productIds,
          :final snapshot,
          :final account,
          :final titles,
        ) =>
          _withInbox(
            (_) async => {
              'count': _downloads
                  .enqueue(
                    id,
                    productIds,
                    snapshot,
                    account: account,
                    titles: titles,
                  )
                  .length,
            },
          ),
        ListHiddenStoreItemsCommand(:final store, :final account) => () async {
          final items = await _hiddenStoreFor(session).list(
            store: store,
            account: account,
          );
          return jsonEncode({
            'items': [for (final item in items) item.toJson()],
          });
        }(),
        HideStoreItemCommand(:final store, :final account, :final productId) =>
          () async {
            await _hiddenStoreFor(session).hide(store, account, productId);
            return jsonEncode({'ok': true});
          }(),
        UnhideStoreItemCommand(
          :final store,
          :final account,
          :final productId,
        ) =>
          () async {
            await _hiddenStoreFor(session).unhide(store, account, productId);
            return jsonEncode({'ok': true});
          }(),
        CancelDownloadCommand(:final id) => _withInbox((_) async {
          _downloads.cancel(id);
          return {};
        }),
        RetryDownloadCommand(:final id) => _withInbox(
          (_) async => {'id': _downloads.retry(id).id},
        ),
        VerifyStagedCommand(:final id, :final sha256, :final stamp) =>
          _withInbox(
            (inbox) =>
                _checkStaged(session, inbox, id, sha256, stamp, remove: false),
          ),
        RemoveStagedCommand(:final id, :final sha256, :final stamp) =>
          _withInbox(
            (inbox) =>
                _checkStaged(session, inbox, id, sha256, stamp, remove: true),
          ),
        CredentialApprovedCommand() => _setCredential(command),
        ConfigureApprovedCommand() => _configureExtension(command),
        StartStoreOAuthCommand(:final id) => jsonEncode(
          await _extensions.startStoreOAuth(id),
        ),
        PreviewRepositoryCommand(:final url) => jsonEncode(
          await _extensions.previewRepository(url),
        ),
        AddRepositoryCommand(:final url, :final hosts) => jsonEncode(
          await _extensions.addRepository(url, hosts),
        ),
        RemoveRepositoryCommand(:final url) => () async {
          await _extensions.removeRepository(url);
          return jsonEncode({'ok': true});
        }(),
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
          'previewCover:${command.slot.name}:${command.id}',
          command.action,
          () => _coverService.preview(
            session,
            id: command.id,
            game: command.game,
            index: command.index,
            slot: command.slot,
          ),
        ),
        SaveCoverCommand() => _runTrackedJob(
          'saveCover:${command.slot.name}:${command.id}',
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
            slot: command.slot,
          ),
        ),
        RemoveCoverCommand() => _runTrackedJob(
          'removeCover:${command.slot.name}:${command.id}',
          command.action,
          () => _coverService.remove(
            session,
            id: command.id,
            version: command.version,
            slot: command.slot,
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
    final importer = _resolvedAutoImporter;
    var importingCount = 0;
    final downloadJobs = <Map<String, Object>>[];
    for (final row in _downloads.jobs) {
      final id = row['id']! as String;
      if (importer?.isActive(id) == true) {
        importingCount++;
        downloadJobs.add({...row, 'importing': true});
      } else {
        downloadJobs.add(row);
      }
    }
    final jobs = [..._jobs, ...downloadJobs]
      ..sort(
        (a, b) =>
            (b['submittedAt'] as String).compareTo(a['submittedAt'] as String),
      );
    final attentionCount = _inbox == null
        ? 0
        : ((await _inbox.list(1))['count']! as int);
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
      'attentionCount': attentionCount,
      'downloadCount': _downloads.activeCount + importingCount,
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
    if (_downloads.active(command.id) ||
        _resolvedAutoImporter?.isActive(command.id) == true) {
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
    if (isGame && (_hasCustomStagedStore || _initialized || _withSession != null)) {
      try {
        final records = await _stagedStoreFor(session).findByJobIds([command.id]);
        final record = records[command.id];
        if (record != null) {
          await _recordEntrySource(
            session,
            promoted.destination,
            store: record.store,
            account: record.account,
            productId: record.productId,
          );
        }
      } on Object {
        // Recording store artwork provenance is best-effort after promotion.
      }
    }
    await _tryDeleteStagedRecord(session, command.id);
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

  Future<Map<String, Object>> _listInbox(
    Session session,
    StoreInbox inbox,
    int page,
  ) async {
    final listing = await inbox.list(page);
    final storage = await _storage(inbox.directory);
    final rawItems = listing['items'];
    if (rawItems is List<Map<String, Object>> &&
        rawItems.isNotEmpty &&
        (_hasCustomStagedStore || _initialized || _withSession != null)) {
      final ids = [for (final row in rawItems) row['id']! as String];
      final records = await _stagedStoreFor(session).findByJobIds(ids);
      if (records.isNotEmpty) {
        final enriched = <Map<String, Object>>[
          for (final row in rawItems)
            () {
              final record = records[row['id']! as String];
              if (record == null) return row;
              return {
                ...row,
                'title': record.title,
                'store': record.store,
                'account': record.account,
                'productId': record.productId,
                if (record.attentionReason != null)
                  'attentionReason': record.attentionReason!,
              };
            }(),
        ];
        return {...listing, 'items': enriched, ...storage};
      }
    }
    return {...listing, ...storage};
  }

  Future<void> _tryDeleteStagedRecord(Session session, String jobId) async {
    if (!_hasCustomStagedStore && !_initialized && _withSession == null) {
      return;
    }
    try {
      await _stagedStoreFor(session).delete(jobId);
    } on Object {
      // Best-effort metadata cleanup after manual remove or promote.
    }
  }

  Future<Map<String, Object>> _stageSingleDownload(
    String id,
    String productId,
    String snapshot,
    String account, {
    String? title,
  }) async {
    final job = _downloads
        .enqueue(
          id,
          [productId],
          snapshot,
          account: account,
          titles: title == null ? const {} : {productId: title},
        )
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
    Session session,
    StoreInbox inbox,
    String id,
    String sha256,
    String stamp, {
    required bool remove,
  }) async {
    if (_downloads.active(id) || _resolvedAutoImporter?.isActive(id) == true) {
      throw StateError('Download still active');
    }
    final ok = await inbox.check(id, sha256, stamp, remove: remove);
    if (remove && ok) {
      await _tryDeleteStagedRecord(session, id);
    }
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
