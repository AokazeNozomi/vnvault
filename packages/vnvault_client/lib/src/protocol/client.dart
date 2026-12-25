/* AUTOMATICALLY GENERATED CODE DO NOT MODIFY */
/*   To generate run: "serverpod generate"    */

// ignore_for_file: implementation_imports
// ignore_for_file: library_private_types_in_public_api
// ignore_for_file: non_constant_identifier_names
// ignore_for_file: public_member_api_docs
// ignore_for_file: type_literal_in_constant_pattern
// ignore_for_file: use_super_parameters
// ignore_for_file: invalid_use_of_internal_member

// ignore_for_file: no_leading_underscores_for_library_prefixes
import 'dart:async' as _ida;

import 'package:http/http.dart' as _i85jenna;
import 'package:serverpod_client/serverpod_client.dart' as _isc;
import 'package:vnvault_client/src/protocol/library/library_entry.dart'
    as _igsesq4s;

import 'protocol.dart' as _il2as5qe;

/// {@category Endpoint}
class EndpointAdmin extends _isc.EndpointRef {
  EndpointAdmin(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'admin';

  _ida.Future<String> execute(String action, String payload) =>
      caller.callServerEndpoint<String>('admin', 'execute', {
        'action': action,
        'payload': payload,
      });
}

/// Resolve titles by database ID. Callers never supply a library path.
/// {@category Endpoint}
class EndpointBuild extends _isc.EndpointRef {
  EndpointBuild(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'build';

  _ida.Future<String> manifest(int id, String patch) =>
      caller.callServerEndpoint<String>('build', 'manifest', {
        'id': id,
        'patch': patch,
      });

  _ida.Future<List<String>> patches(int id) =>
      caller.callServerEndpoint<List<String>>('build', 'patches', {'id': id});
}

/// Administrator-only extension setup and provider invocation.
/// {@category Endpoint}
class EndpointExtension extends _isc.EndpointRef {
  EndpointExtension(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'extension';

  _ida.Future<String> catalog() =>
      caller.callServerEndpoint<String>('extension', 'catalog', {});

  _ida.Future<String> repository(String url) => caller
      .callServerEndpoint<String>('extension', 'repository', {'url': url});

  /// This older contract cannot carry the reviewed manifest and source hashes.
  /// Keep the route for older clients, but never act on an unpinned request.
  _ida.Future<String> install(String url, String id) =>
      caller.callServerEndpoint<String>('extension', 'install', {
        'url': url,
        'id': id,
      });

  _ida.Future<String> configure(String id, String action) =>
      caller.callServerEndpoint<String>('extension', 'configure', {
        'id': id,
        'action': action,
      });

  _ida.Future<String> credential(String id, String credential) =>
      caller.callServerEndpoint<String>('extension', 'credential', {
        'id': id,
        'credential': credential,
      });

  _ida.Future<String> invoke(String id, String operation, String input) =>
      caller.callServerEndpoint<String>('extension', 'invoke', {
        'id': id,
        'operation': operation,
        'input': input,
      });
}

/// Lists installed library candidates from the last completed import.
/// {@category Endpoint}
class EndpointLibrary extends _isc.EndpointRef {
  EndpointLibrary(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'library';

  /// An opaque local cache key for the same owner used by save sync.
  /// Credentials can rotate without changing a player's local installation.
  _ida.Future<String> profile() =>
      caller.callServerEndpoint<String>('library', 'profile', {});

  _ida.Future<String> details(int id) =>
      caller.callServerEndpoint<String>('library', 'details', {'id': id});

  _ida.Future<List<_igsesq4s.LibraryEntry>> list({required int offset}) =>
      caller.callServerEndpoint<List<_igsesq4s.LibraryEntry>>(
        'library',
        'list',
        {'offset': offset},
      );
}

/// {@category Endpoint}
class EndpointPlay extends _isc.EndpointRef {
  EndpointPlay(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'play';

  _ida.Future<String> hosts() =>
      caller.callServerEndpoint<String>('play', 'hosts', {});

  _ida.Future<String> control(String host, int id, String action) =>
      caller.callServerEndpoint<String>('play', 'control', {
        'host': host,
        'id': id,
        'action': action,
      });
}

/// {@category Endpoint}
class EndpointHostAgent extends _isc.EndpointRef {
  EndpointHostAgent(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'hostAgent';

  _ida.Future<String> poll(String host, String report) =>
      caller.callServerEndpoint<String>('hostAgent', 'poll', {
        'host': host,
        'report': report,
      });

  _ida.Future<String> sync(
    String host,
    String secret,
    int id,
    String request,
  ) => caller.callServerEndpoint<String>('hostAgent', 'sync', {
    'host': host,
    'secret': secret,
    'id': id,
    'request': request,
  });
}

/// The caller's authenticated identity owns every operation and revision.
/// {@category Endpoint}
class EndpointSave extends _isc.EndpointRef {
  EndpointSave(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'save';

  _ida.Future<String> sync(int id, String request) =>
      caller.callServerEndpoint<String>('save', 'sync', {
        'id': id,
        'request': request,
      });
}

class Client extends _isc.ServerpodClientShared {
  Client(
    String host, {
    dynamic securityContext,
    Duration? streamingConnectionTimeout,
    Duration? connectionTimeout,
    Function(_isc.MethodCallContext, Object, StackTrace)? onFailedCall,
    Function(_isc.MethodCallContext)? onSucceededCall,
    bool? disconnectStreamsOnLostInternetConnection,
    _i85jenna.Client? httpClientOverride,
  }) : super(
         host,
         _il2as5qe.Protocol(),
         securityContext: securityContext,
         streamingConnectionTimeout: streamingConnectionTimeout,
         connectionTimeout: connectionTimeout,
         onFailedCall: onFailedCall,
         onSucceededCall: onSucceededCall,
         disconnectStreamsOnLostInternetConnection:
             disconnectStreamsOnLostInternetConnection,
         httpClientOverride: httpClientOverride,
       );

  late final EndpointAdmin admin = EndpointAdmin(this);

  late final EndpointBuild build = EndpointBuild(this);

  late final EndpointExtension extension = EndpointExtension(this);

  late final EndpointLibrary library = EndpointLibrary(this);

  late final EndpointPlay play = EndpointPlay(this);

  late final EndpointHostAgent hostAgent = EndpointHostAgent(this);

  late final EndpointSave save = EndpointSave(this);

  @override
  Map<String, _isc.EndpointRef> get endpointRefLookup => {
    'admin': admin,
    'build': build,
    'extension': extension,
    'library': library,
    'play': play,
    'hostAgent': hostAgent,
    'save': save,
  };

  @override
  Map<String, _isc.ModuleEndpointCaller> get moduleLookup => {};
}
