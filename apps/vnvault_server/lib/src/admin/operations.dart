import 'dart:convert';
import 'dart:io';

import 'package:serverpod/serverpod.dart';

import '../builds/catalog.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import '../library/metadata.dart';
import '../library/scan.dart';
import '../play/broker.dart';

final _jobs = <Map<String, Object>>[];
final _active = <String>{};
int _number = 0;

Future<String> executeAdmin(
  Session session,
  String action,
  String payload,
) async {
  final values = jsonDecode(payload) as Map<String, dynamic>;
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
    return jsonEncode({
      'jobs': _jobs,
      'hosts': hosts,
      'stores': stores.toList(),
      'sessions': [
        for (final host in hosts)
          if (host['entryId'] != null)
            {
              'id': host['id'],
              'title': '${host['name']} · #${host['entryId']}',
              'state': host['state'],
            },
      ],
      'storage': await _storage(root),
    });
  }
  if (!{
    'rescan',
    'match',
    'override',
    'import',
    'compose',
    'patches',
    'download',
    'detach',
    'stop',
  }.contains(action)) {
    throw ArgumentError('Unknown operation');
  }
  final key = '$action:${values['id']}';
  if (!_active.add(key)) throw StateError('Already running');
  final job = <String, Object>{
    'id': '${++_number}',
    'label': action,
    'state': 'running',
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
    case 'rescan':
      return {'count': await importLibrary(session, root)};
    case 'match':
      return matchTitle(session, id as int, checkedVndbId(values['vndbId']));
    case 'override':
      final title = (values['title'] as String).trim();
      if (title.isEmpty || title.length > 512) {
        throw const FormatException('Invalid title');
      }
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
    case 'download':
      final destination = Platform.environment['STORE_INBOX'];
      if (destination == null || !Directory(destination).isAbsolute) {
        throw StateError('Configure STORE_INBOX');
      }
      final snapshot = values['snapshot'] as String;
      final stage = await Directory(destination).createTemp('owned-');
      final File file;
      try {
        file = await Extensions.instance.download(
          id as String,
          values['productId'] as String,
          stage,
          snapshot: snapshot,
        );
      } catch (_) {
        if (await stage.exists() && await stage.list().isEmpty) {
          await stage.delete();
        }
        rethrow;
      }
      return {
        'message': 'Staged ${await file.length()} bytes in the store inbox',
      };
    case 'detach':
    case 'stop':
      await HostBroker.instance.interrupt(id as String, action);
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
