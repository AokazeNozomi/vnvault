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
import 'package:serverpod/serverpod.dart' as _is;

import '../admin/admin_endpoint.dart' as _ido5l6pj;
import '../builds/build_endpoint.dart' as _iu98uiq9;
import '../extensions/extension_endpoint.dart' as _if6jbfdb;
import '../library/library_endpoint.dart' as _in7rjfvw;
import '../play/play_endpoint.dart' as _ii1g43bc;
import '../saves/save_endpoint.dart' as _iaf26jr0;

class Endpoints extends _is.EndpointDispatch {
  @override
  void initializeEndpoints(_is.Server server) {
    initializeOwnEndpoints(server);
  }

  @override
  void initializeOwnEndpoints(_is.Server server) {
    var endpoints = <String, _is.Endpoint>{
      'admin': _ido5l6pj.AdminEndpoint()..initialize(server, 'admin', null),
      'build': _iu98uiq9.BuildEndpoint()..initialize(server, 'build', null),
      'extension': _if6jbfdb.ExtensionEndpoint()
        ..initialize(server, 'extension', null),
      'library': _in7rjfvw.LibraryEndpoint()
        ..initialize(server, 'library', null),
      'play': _ii1g43bc.PlayEndpoint()..initialize(server, 'play', null),
      'hostAgent': _ii1g43bc.HostAgentEndpoint()
        ..initialize(server, 'hostAgent', null),
      'save': _iaf26jr0.SaveEndpoint()..initialize(server, 'save', null),
    };
    connectors['admin'] = _is.EndpointConnector(
      name: 'admin',
      endpoint: endpoints['admin']!,
      methodConnectors: {
        'execute': _is.MethodConnector(
          name: 'execute',
          params: {
            'action': _is.ParameterDescription(
              name: 'action',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'payload': _is.ParameterDescription(
              name: 'payload',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['admin'] as _ido5l6pj.AdminEndpoint).execute(
                session,
                params['action'],
                params['payload'],
              ),
        ),
      },
    );
    connectors['build'] = _is.EndpointConnector(
      name: 'build',
      endpoint: endpoints['build']!,
      methodConnectors: {
        'manifest': _is.MethodConnector(
          name: 'manifest',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<int>(),
              nullable: false,
            ),
            'patch': _is.ParameterDescription(
              name: 'patch',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['build'] as _iu98uiq9.BuildEndpoint).manifest(
                session,
                params['id'],
                params['patch'],
              ),
        ),
        'patches': _is.MethodConnector(
          name: 'patches',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<int>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['build'] as _iu98uiq9.BuildEndpoint).patches(
                session,
                params['id'],
              ),
        ),
      },
    );
    connectors['extension'] = _is.EndpointConnector(
      name: 'extension',
      endpoint: endpoints['extension']!,
      methodConnectors: {
        'catalog': _is.MethodConnector(
          name: 'catalog',
          params: {},
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['extension'] as _if6jbfdb.ExtensionEndpoint).catalog(
                session,
              ),
        ),
        'repository': _is.MethodConnector(
          name: 'repository',
          params: {
            'url': _is.ParameterDescription(
              name: 'url',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['extension'] as _if6jbfdb.ExtensionEndpoint)
                  .repository(session, params['url']),
        ),
        'install': _is.MethodConnector(
          name: 'install',
          params: {
            'url': _is.ParameterDescription(
              name: 'url',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['extension'] as _if6jbfdb.ExtensionEndpoint).install(
                session,
                params['url'],
                params['id'],
              ),
        ),
        'configure': _is.MethodConnector(
          name: 'configure',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'action': _is.ParameterDescription(
              name: 'action',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['extension'] as _if6jbfdb.ExtensionEndpoint).configure(
                session,
                params['id'],
                params['action'],
              ),
        ),
        'credential': _is.MethodConnector(
          name: 'credential',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'credential': _is.ParameterDescription(
              name: 'credential',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['extension'] as _if6jbfdb.ExtensionEndpoint)
                  .credential(session, params['id'], params['credential']),
        ),
        'invoke': _is.MethodConnector(
          name: 'invoke',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'operation': _is.ParameterDescription(
              name: 'operation',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'input': _is.ParameterDescription(
              name: 'input',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['extension'] as _if6jbfdb.ExtensionEndpoint).invoke(
                session,
                params['id'],
                params['operation'],
                params['input'],
              ),
        ),
      },
    );
    connectors['library'] = _is.EndpointConnector(
      name: 'library',
      endpoint: endpoints['library']!,
      methodConnectors: {
        'profile': _is.MethodConnector(
          name: 'profile',
          params: {},
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['library'] as _in7rjfvw.LibraryEndpoint).profile(
                session,
              ),
        ),
        'details': _is.MethodConnector(
          name: 'details',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<int>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['library'] as _in7rjfvw.LibraryEndpoint).details(
                session,
                params['id'],
              ),
        ),
        'list': _is.MethodConnector(
          name: 'list',
          params: {
            'offset': _is.ParameterDescription(
              name: 'offset',
              type: _is.getType<int>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['library'] as _in7rjfvw.LibraryEndpoint).list(
                session,
                offset: params['offset'],
              ),
        ),
      },
    );
    connectors['play'] = _is.EndpointConnector(
      name: 'play',
      endpoint: endpoints['play']!,
      methodConnectors: {
        'hosts': _is.MethodConnector(
          name: 'hosts',
          params: {},
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['play'] as _ii1g43bc.PlayEndpoint).hosts(session),
        ),
        'control': _is.MethodConnector(
          name: 'control',
          params: {
            'host': _is.ParameterDescription(
              name: 'host',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<int>(),
              nullable: false,
            ),
            'action': _is.ParameterDescription(
              name: 'action',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['play'] as _ii1g43bc.PlayEndpoint).control(
                session,
                params['host'],
                params['id'],
                params['action'],
              ),
        ),
      },
    );
    connectors['hostAgent'] = _is.EndpointConnector(
      name: 'hostAgent',
      endpoint: endpoints['hostAgent']!,
      methodConnectors: {
        'poll': _is.MethodConnector(
          name: 'poll',
          params: {
            'host': _is.ParameterDescription(
              name: 'host',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'report': _is.ParameterDescription(
              name: 'report',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['hostAgent'] as _ii1g43bc.HostAgentEndpoint).poll(
                session,
                params['host'],
                params['report'],
              ),
        ),
        'sync': _is.MethodConnector(
          name: 'sync',
          params: {
            'host': _is.ParameterDescription(
              name: 'host',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'secret': _is.ParameterDescription(
              name: 'secret',
              type: _is.getType<String>(),
              nullable: false,
            ),
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<int>(),
              nullable: false,
            ),
            'request': _is.ParameterDescription(
              name: 'request',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['hostAgent'] as _ii1g43bc.HostAgentEndpoint).sync(
                session,
                params['host'],
                params['secret'],
                params['id'],
                params['request'],
              ),
        ),
      },
    );
    connectors['save'] = _is.EndpointConnector(
      name: 'save',
      endpoint: endpoints['save']!,
      methodConnectors: {
        'sync': _is.MethodConnector(
          name: 'sync',
          params: {
            'id': _is.ParameterDescription(
              name: 'id',
              type: _is.getType<int>(),
              nullable: false,
            ),
            'request': _is.ParameterDescription(
              name: 'request',
              type: _is.getType<String>(),
              nullable: false,
            ),
          },
          call: (_is.Session session, Map<String, dynamic> params) async =>
              (endpoints['save'] as _iaf26jr0.SaveEndpoint).sync(
                session,
                params['id'],
                params['request'],
              ),
        ),
      },
    );
  }
}
