import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:serverpod/serverpod.dart';

import '../builds/catalog.dart';
import '../extensions/download_failure.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import '../library/cover.dart';
import '../library/metadata.dart';
import '../library/scan.dart';
import '../play/broker.dart';
import 'commands.dart';
import 'downloads.dart';
import 'inbox.dart';

/// Injectable orchestrator for admin RPC operations. All job, download and scan
/// coordination state lives on the instance rather than in module globals.
class AdminService {
  AdminService({
    required this._libraryRoot,
    required this._inbox,
    required this._extensions,
    required this._broker,
    DownloadQueue? downloads,
    Future<int> Function(Session session, Directory root)? importLibraryFn,
    Future<int> Function(Session session, List<dynamic> matches)?
    importMatchesFn,
    Future<Map<String, dynamic>> Function(
      Session session,
      int id,
      String vndbId,
    )?
    matchTitleFn,
    Future<Map<String, dynamic>> Function(
      Session session,
      String action,
      Map<String, dynamic> request,
    )?
    reviewCoverFn,
    Future<LibraryEntry?> Function(Session session, int id)? findEntryById,
    Future<LibraryEntry?> Function(Session session, String folder)?
    findEntryByFolder,
    Future<LibraryEntry?> Function(Session session, int id, String title)?
    updateEntryTitle,
    BuildCatalog Function(Directory root)? buildCatalogForRoot,
    Future<Map<String, int>> Function(Directory root)? storageFn,
  }) : _importLibrary = importLibraryFn ?? importLibrary,
       _importMatches = importMatchesFn ?? importMatches,
       _matchTitle = matchTitleFn ?? matchTitle,
       _reviewCover = reviewCoverFn ?? reviewCover,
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
  final Future<Map<String, dynamic>> Function(
    Session session,
    String action,
    Map<String, dynamic> request,
  )
  _reviewCover;
  final Future<LibraryEntry?> Function(Session session, int id) _findEntryById;
  final Future<LibraryEntry?> Function(Session session, String folder)
  _findEntryByFolder;
  final Future<LibraryEntry?> Function(Session session, int id, String title)
  _updateEntryTitle;
  final BuildCatalog Function(Directory root) _buildCatalogForRoot;
  final Future<Map<String, int>> Function(Directory root) _storage;

  final _jobs = <Map<String, Object>>[];
  final _active = <String>{};
  int _number = 0;
  Future<void>? _activeScan;

  Directory _requireLibraryRoot() {
    final root = _libraryRoot;
    if (root == null) throw StateError('Missing LIBRARY_ROOT');
    return root;
  }

  Future<int> _runScan(Session session, Directory root) async {
    final done = Completer<void>();
    _activeScan = done.future;
    try {
      return await _importLibrary(session, root);
    } finally {
      _activeScan = null;
      done.complete();
    }
  }

  Future<int> _runCoordinatedScan(Session session, Directory root) async {
    while (!_active.add('rescan')) {
      final inFlight = _activeScan;
      if (inFlight != null) {
        await inFlight;
      } else {
        throw StateError('Already running');
      }
    }
    try {
      return await _runScan(session, root);
    } finally {
      _active.remove('rescan');
    }
  }

  Future<String> execute(Session session, String action, String payload) async {
    final command = parseAdminCommand(action, payload);
    return executeCommand(session, command);
  }

  Future<String> executeCommand(Session session, AdminCommand command) async {
    switch (command) {
      case OverviewCommand():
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
            (a, b) => (b['submittedAt'] as String).compareTo(
              a['submittedAt'] as String,
            ),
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
      case InboxCommand():
      case DownloadCommand():
      case QueueDownloadsCommand():
      case CancelDownloadCommand():
      case RetryDownloadCommand():
      case VerifyStagedCommand():
      case RemoveStagedCommand():
        return jsonEncode(await _storeOperation(command));
      case CredentialApprovedCommand():
        await _extensions.setCredential(
          command.id,
          command.credential,
          accountId: command.account,
          label: command.label,
          expectedApproval: command.expectedApproval,
          expectedRevision: command.expectedRevision,
        );
        return jsonEncode(<String, dynamic>{});
      case ConfigureApprovedCommand():
        await _extensions.configure(
          command.id,
          command.configAction,
          expectedApproval: command.expectedApproval,
          expectedRevision: command.expectedRevision,
        );
        return jsonEncode(<String, dynamic>{});
      case StartStoreOAuthCommand(:final id):
        return jsonEncode(await _extensions.startStoreOAuth(id));
      default:
        break;
    }

    final root = _requireLibraryRoot();
    final key = switch (command) {
      RescanCommand() => 'rescan',
      ImportCommand() => 'import',
      InstallApprovedCommand(:final id) => 'installApproved:$id',
      PromoteStagedCommand(:final id) => 'promoteStaged:$id',
      PreviewCoverCommand(:final id) => 'previewCover:$id',
      SaveCoverCommand(:final id) => 'saveCover:$id',
      RemoveCoverCommand(:final id) => 'removeCover:$id',
      PatchesCommand(:final id) => 'patches:$id',
      ComposeCommand(:final id) => 'compose:$id',
      MatchCommand(:final id) => 'match:$id',
      OverrideCommand(:final id) => 'override:$id',
      DetachCommand(:final id) => 'detach:$id',
      StopCommand(:final id) => 'stop:$id',
      _ => throw StateError('Unknown operation'),
    };
    if (!_active.add(key)) throw StateError('Already running');
    final job = <String, Object>{
      'id': '${++_number}',
      'label': command.action,
      'state': 'running',
      'submittedAt': DateTime.now().toUtc().toIso8601String(),
    };
    _jobs.insert(0, job);
    if (_jobs.length > 100) _jobs.removeLast();
    try {
      final result = await _perform(session, command, root);
      job['state'] = 'complete';
      return jsonEncode(result);
    } catch (_) {
      job['state'] = 'failed';
      rethrow;
    } finally {
      job['finishedAt'] = DateTime.now().toUtc().toIso8601String();
      _active.remove(key);
    }
  }

  Future<Map<String, Object>> _storeOperation(AdminCommand command) async {
    final inbox = _inbox;
    if (inbox == null) {
      if (command is InboxCommand) return {'configured': false};
      throw StateError('Configure STORE_INBOX');
    }
    switch (command) {
      case InboxCommand(:final page):
        return {...await inbox.list(page), ...await _storage(inbox.directory)};
      case DownloadCommand(
        :final id,
        :final productId,
        :final snapshot,
        :final account,
      ):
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
      case QueueDownloadsCommand(
        :final id,
        :final productIds,
        :final snapshot,
        :final account,
      ):
        final jobs = _downloads.enqueue(
          id,
          productIds,
          snapshot,
          account: account,
        );
        return {'count': jobs.length};
      case CancelDownloadCommand(:final id):
        _downloads.cancel(id);
        return {};
      case RetryDownloadCommand(:final id):
        return {'id': _downloads.retry(id).id};
      case VerifyStagedCommand(:final id, :final sha256, :final stamp):
      case RemoveStagedCommand(:final id, :final sha256, :final stamp):
        if (_downloads.active(id)) throw StateError('Download still active');
        final ok = await inbox.check(
          id,
          sha256,
          stamp,
          remove: command is RemoveStagedCommand,
        );
        return {'ok': ok};
      default:
        throw ArgumentError('Unknown store operation');
    }
  }

  Future<Map<String, dynamic>> _perform(
    Session session,
    AdminCommand command,
    Directory root,
  ) async {
    switch (command) {
      case PreviewCoverCommand(:final id, :final game, :final index):
        return _reviewCover(session, command.action, {
          'id': id,
          'game': game,
          'index': index,
        });
      case SaveCoverCommand(
        :final id,
        :final game,
        :final index,
        :final digest,
        :final sexual,
        :final violence,
        :final version,
      ):
        return _reviewCover(session, command.action, {
          'id': id,
          'game': game,
          'index': index,
          'digest': digest,
          'sexual': sexual,
          'violence': violence,
          'version': version,
        });
      case RemoveCoverCommand(:final id, :final version):
        return _reviewCover(session, command.action, {
          'id': id,
          'version': version,
        });
      case InstallApprovedCommand():
        await _extensions.install(
          command.url,
          command.id,
          expectedDigest: command.expectedDigest,
          expectedApproval: command.expectedApproval,
          expectedRevision: command.expectedRevision,
        );
        return {};
      case RescanCommand():
        return {'count': await _runScan(session, root)};
      case PromoteStagedCommand():
        final inbox = _inbox;
        if (inbox == null) throw StateError('Configure STORE_INBOX');
        if (_downloads.active(command.id)) {
          throw StateError('Download still active');
        }
        String? entryFolder;
        if (command.destinationKind == 'patch') {
          final entry = await _findEntryById(session, command.entryId!);
          if (entry == null) throw StateError('Unknown title');
          entryFolder = entry.folder;
        }
        final promoted = await inbox.promote(
          command.id,
          command.sha256,
          command.stamp,
          destinationKind: command.destinationKind,
          targetName: command.targetName,
          entryFolder: entryFolder,
        );
        final indexed = command.destinationKind == 'game'
            ? await _runCoordinatedScan(session, root)
            : null;
        if (command.destinationKind == 'game') {
          try {
            final entry = await _findEntryByFolder(
              session,
              promoted.destination,
            );
            if (entry != null && entry.id != null) {
              unawaited(
                _buildCatalogForRoot(root)
                    .prepare(entry, '')
                    .then<void>((_) {}, onError: (Object _) {}),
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
      case MatchCommand(:final id, :final vndbId):
        return _matchTitle(session, id, checkedVndbId(vndbId));
      case OverrideCommand(:final id, :final title):
        final changed = await _updateEntryTitle(session, id, title);
        if (changed == null) throw StateError('Unknown title');
        return {'message': 'Title saved'};
      case ImportCommand(:final matches):
        return {'count': await _importMatches(session, matches)};
      case PatchesCommand(:final id):
        final entry = await _findEntryById(session, id);
        if (entry == null) throw StateError('Unknown title');
        final catalog = _buildCatalogForRoot(root);
        return {'patches': await catalog.patches(entry)};
      case ComposeCommand(:final id, :final patch):
        final entry = await _findEntryById(session, id);
        if (entry == null) throw StateError('Unknown title');
        final catalog = _buildCatalogForRoot(root);
        final build = await catalog.prepare(entry, patch);
        return {
          'message': 'Verified ${build.files.length} files',
          'build': build.id,
        };
      case DetachCommand(:final id, :final generation):
      case StopCommand(:final id, :final generation):
        await _broker.interrupt(id, command.action, generation);
        return {'message': command is StopCommand ? 'Stopped' : 'Detached'};
      default:
        throw StateError('Unknown operation');
    }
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
        return {
          'bytes': int.parse(fields.first),
          'freeBytes': int.parse(fields.last),
        };
      }
    } on ProcessException {
      // Minimal containers may omit GNU coreutils.
    }
  }
  return {};
}
