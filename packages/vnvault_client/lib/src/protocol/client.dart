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

/// Lists installed library candidates from the last completed import.
/// {@category Endpoint}
class EndpointLibrary extends _isc.EndpointRef {
  EndpointLibrary(_isc.EndpointCaller caller) : super(caller);

  @override
  String get name => 'library';

  _ida.Future<List<_igsesq4s.LibraryEntry>> list({required int offset}) =>
      caller.callServerEndpoint<List<_igsesq4s.LibraryEntry>>(
        'library',
        'list',
        {'offset': offset},
      );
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

  late final EndpointLibrary library = EndpointLibrary(this);

  @override
  Map<String, _isc.EndpointRef> get endpointRefLookup => {'library': library};

  @override
  Map<String, _isc.ModuleEndpointCaller> get moduleLookup => {};
}
