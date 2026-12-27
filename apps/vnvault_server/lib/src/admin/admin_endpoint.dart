import 'package:serverpod/serverpod.dart';

import '../extensions/domain/types.dart';
import 'operations.dart';

class AdminEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('admin')};

  Future<String> execute(Session session, String action, String payload) async {
    try {
      return await AdminService.instance.execute(session, action, payload);
    } on ExtensionReviewChanged {
      // The reviewed revision is no longer a valid RPC parameter. Use a
      // fixed, non-sensitive value that clients can localize.
      throw InvalidParametersException('stale_extension_review');
    } on DownloadFailureException catch (error) {
      throw InvalidParametersException(error.reason.code);
    } on FormatException {
      throw InvalidParametersException('Invalid admin operation');
    }
  }
}
