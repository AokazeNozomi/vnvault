import 'dart:convert';
import 'dart:io';

import 'package:serverpod/serverpod.dart';

import '../builds/catalog.dart';
import '../builds/paths.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import '../library/cover.dart';
import '../library/metadata.dart';
import '../library/scan.dart';
import '../play/broker.dart';
import 'downloads.dart';
import 'inbox.dart';

final _jobs = <Map<String, Object>>[];
final _active = <String>{};
int _number = 0;

StoreInbox? _configuredInbox() {
  final path = Platform.environment['STORE_INBOX'];
  if (path == null || path.isEmpty) return null;
  return StoreInbox(
    Directory(path),
    Directory(Platform.environment['LIBRARY_ROOT']!),
  );
}

final _inbox = _configuredInbox();
final _downloads = DownloadQueue((purchase, id, cancelled) {
  return _inbox!.stage(
    id,
    cancelled,
    (stage) => Extensions.instance.download(
      purchase.store,
      purchase.product,
      stage,
      snapshot: purchase.snapshot,
      cancelled: cancelled,
    ),
  );
});

Future<Map<String, Object>> _storeOperation(
  String action,
  Map<String, dynamic> values,
) async {
  final inbox = _inbox;
  if (inbox == null) {
    if (action == 'inbox') return {'configured': false};
    throw StateError('Configure STORE_INBOX');
  }
  if (action == 'inbox') {
    return {
      ...await inbox.list(values['page'] as int? ?? 1),
      ...await _storage(inbox.directory),
    };
  }
  final id = values['id'] as String;
  switch (action) {
    case 'queueDownloads':
    case 'download':
      final jobs = _downloads.enqueue(
        id,
        action == 'download'
            ? [values['productId'] as String]
            : (values['productIds'] as List<dynamic>).cast<String>(),
        values['snapshot'] as String,
      );
      if (action == 'queueDownloads') return {'count': jobs.length};
      final receipt = await jobs.single.done;
      if (receipt == null) throw StateError('Download failed or cancelled');
      return {'message': 'Staged ${receipt.bytes} bytes in the store inbox'};
    case 'cancelDownload':
      _downloads.cancel(id);
      return {};
    case 'retryDownload':
      return {'id': _downloads.retry(id).id};
    case 'verifyStaged':
    case 'removeStaged':
      if (_downloads.active(id)) throw StateError('Download still active');
      final ok = await inbox.check(
        id,
        values['sha256'] as String,
        values['stamp'] as String,
        remove: action == 'removeStaged',
      );
      return {'ok': ok};
    default:
      throw ArgumentError('Unknown store operation');
  }
}

final _reviewDigest = RegExp(r'^[a-f0-9]{64}$');

bool _validReview(Object? value) =>
    value is String && _reviewDigest.hasMatch(value);

// Validate the RPC envelope before opening storage or assigning a job slot.
// Never include the action or payload in an error. Both are client supplied.
Map<String, dynamic> _request(String action, String payload) {
  const reviewed = {
    'credentialApproved',
    'configureApproved',
    'installApproved',
  };
  Never invalid() => throw InvalidParametersException(
    reviewed.contains(action)
        ? 'Invalid extension operation'
        : 'Invalid admin operation',
  );
  final Object? request;
  try {
    request = jsonDecode(payload);
  } on FormatException {
    // A JSON parser error can include the original credential.
    invalid();
  }
  if (request is! Map<String, dynamic>) invalid();
  if (!reviewed.contains(action)) {
    if (!_validOperation(action, request)) invalid();
    return request;
  }
  final install = action == 'installApproved';
  final revision = request['expectedRevision'];
  // Explicit null reviews the absence of a previous installation. Omitting
  // the revision would let an older client skip this check entirely.
  final validRevision =
      request.containsKey('expectedRevision') &&
      ((install && revision == null) || _validReview(revision));
  if (!_validReview(request['expectedApproval']) ||
      !validRevision ||
      (install && !_validReview(request['expectedDigest']))) {
    throw ExtensionReviewChanged();
  }
  final id = request['id'];
  if (id is! String || id.trim().isEmpty) invalid();
  if (install) {
    final url = request['url'];
    if (url is! String || url.trim().isEmpty) invalid();
  } else if (action == 'configureApproved') {
    if (!const {'enable', 'disable', 'remove'}.contains(request['action'])) {
      invalid();
    }
  } else if (request['credential'] is! String) {
    invalid();
  }
  return request;
}

// Check the wire types here. Domain services still own state-dependent checks
// such as the reviewed snapshot, current host generation and inbox contents.
bool _validOperation(String action, Map<String, dynamic> request) {
  final id = request['id'];
  final entry = id is int && id > 0;
  final reference = id is String && id.trim().isNotEmpty;
  final page = request['page'] ?? 1;
  final title = switch (request['title']) {
    String value => value.trim(),
    _ => '',
  };
  final matches = request['matches'];
  final products = request['productIds'];
  final cover = entry && request['game'] is String && request['index'] is int;
  return switch (action) {
    'overview' || 'rescan' => true,
    'inbox' => page is int && page >= 1 && page <= 100000,
    'download' =>
      reference &&
          _validReview(request['snapshot']) &&
          request['productId'] is String,
    'queueDownloads' =>
      reference &&
          _validReview(request['snapshot']) &&
          products is List<dynamic> &&
          products.isNotEmpty &&
          products.every((product) => product is String),
    'cancelDownload' || 'retryDownload' => reference,
    'verifyStaged' || 'removeStaged' =>
      reference &&
          _validReview(request['sha256']) &&
          _validReview(request['stamp']),
    'promoteStaged' =>
      reference &&
          _validReview(request['sha256']) &&
          _validReview(request['stamp']) &&
          const {'game', 'patch'}.contains(request['destinationKind']) &&
          request['targetName'] is String &&
          portableName(request['targetName'] as String) &&
          (request['destinationKind'] != 'patch' ||
              (request['entryId'] is int && (request['entryId'] as int) > 0)),
    'previewCover' => cover,
    'saveCover' =>
      cover &&
          _validReview(request['digest']) &&
          request['sexual'] is int &&
          request['violence'] is int &&
          request['version'] is String?,
    'removeCover' => entry && request['version'] is String?,
    'patches' => entry,
    'compose' => entry && request['patch'] is String,
    'match' => entry && validVndbId(request['vndbId']),
    'override' => entry && title.isNotEmpty && title.length <= 512,
    'import' =>
      matches is List<dynamic> &&
          matches.length <= 2000 &&
          matches.every(
            (row) =>
                row is Map<String, dynamic> &&
                row['folder'] is String &&
                validVndbId(row['vndbId']),
          ),
    'detach' || 'stop' => reference && request['generation'] is String,
    _ => false,
  };
}

Future<String> executeAdmin(
  Session session,
  String action,
  String payload,
) async {
  final values = _request(action, payload);
  final root = Directory(Platform.environment['LIBRARY_ROOT']!);
  final broker = HostBroker.instance;
  if (action == 'overview') {
    final hosts = broker.overview();
    final catalog = await Extensions.instance.catalog();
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
  if (const {
    'inbox',
    'removeStaged',
    'verifyStaged',
    'queueDownloads',
    'cancelDownload',
    'retryDownload',
    'download',
  }.contains(action)) {
    return jsonEncode(await _storeOperation(action, values));
  }
  if (action == 'credentialApproved' || action == 'configureApproved') {
    final approval = values['expectedApproval'] as String;
    final revision = values['expectedRevision'] as String;
    final id = values['id'] as String;
    if (action == 'credentialApproved') {
      await Extensions.instance.setCredential(
        id,
        values['credential'] as String,
        expectedApproval: approval,
        expectedRevision: revision,
      );
    } else {
      await Extensions.instance.configure(
        id,
        values['action'] as String,
        expectedApproval: approval,
        expectedRevision: revision,
      );
    }
    return jsonEncode(<String, dynamic>{});
  }
  final key = action == 'rescan' || action == 'import'
      ? action
      : '$action:${values['id']}';
  if (!_active.add(key)) throw StateError('Already running');
  final job = <String, Object>{
    'id': '${++_number}',
    'label': action,
    'state': 'running',
    'submittedAt': DateTime.now().toUtc().toIso8601String(),
  };
  _jobs.insert(0, job);
  if (_jobs.length > 100) _jobs.removeLast();
  try {
    final result = await _perform(session, action, values, root);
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

Future<Map<String, dynamic>> _perform(
  Session session,
  String action,
  Map<String, dynamic> values,
  Directory root,
) async {
  final id = values['id'];
  switch (action) {
    case 'previewCover':
    case 'saveCover':
    case 'removeCover':
      return reviewCover(session, action, values);
    case 'installApproved':
      final digest = values['expectedDigest'] as String;
      final approval = values['expectedApproval'] as String;
      await Extensions.instance.install(
        values['url'] as String,
        id as String,
        expectedDigest: digest,
        expectedApproval: approval,
        expectedRevision: values['expectedRevision'] as String?,
      );
      return {};
    case 'rescan':
      return {'count': await importLibrary(session, root)};
    case 'promoteStaged':
      final inbox = _inbox;
      if (inbox == null) throw StateError('Configure STORE_INBOX');
      final stagedId = id as String;
      if (_downloads.active(stagedId)) {
        throw StateError('Download still active');
      }
      final destinationKind = values['destinationKind'] as String;
      final targetName = values['targetName'] as String;
      String? entryFolder;
      if (destinationKind == 'patch') {
        final entry = await LibraryEntry.db.findById(
          session,
          values['entryId'] as int,
        );
        if (entry == null) throw StateError('Unknown title');
        entryFolder = entry.folder;
      }
      final promoted = await inbox.promote(
        stagedId,
        values['sha256'] as String,
        values['stamp'] as String,
        destinationKind: destinationKind,
        targetName: targetName,
        entryFolder: entryFolder,
      );
      final indexed = destinationKind == 'game'
          ? await importLibrary(session, root)
          : null;
      return {
        'ok': true,
        'destination': promoted.destination,
        'files': promoted.files,
        'indexed': ?indexed,
      };
    case 'match':
      return matchTitle(session, id as int, checkedVndbId(values['vndbId']));
    case 'override':
      final title = (values['title'] as String).trim();
      final changed = await LibraryEntry.db.updateById(
        session,
        id as int,
        columnValues: (row) => [row.title(title)],
      );
      if (changed == null) throw StateError('Unknown title');
      return {'message': 'Title saved'};
    case 'import':
      return {
        'count': await importMatches(
          session,
          values['matches'] as List<dynamic>,
        ),
      };
    case 'patches':
    case 'compose':
      final entry = await LibraryEntry.db.findById(session, id as int);
      if (entry == null) throw StateError('Unknown title');
      final catalog = BuildCatalog.forRoot(root);
      if (action == 'patches') return {'patches': await catalog.patches(entry)};
      final build = await catalog.prepare(entry, values['patch'] as String);
      return {
        'message': 'Verified ${build.files.length} files',
        'build': build.id,
      };
    case 'detach':
    case 'stop':
      await HostBroker.instance.interrupt(
        id as String,
        action,
        values['generation'] as String,
      );
      return {'message': action == 'stop' ? 'Stopped' : 'Detached'};
    default:
      throw StateError('Unknown operation');
  }
}

Future<Map<String, int>> _storage(Directory root) async {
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
