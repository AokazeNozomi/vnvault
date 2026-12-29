import 'dart:convert';

import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../extensions/domain/manifest.dart';
import '../extensions/domain/types.dart';
import '../filesystem/build_paths.dart';
import '../library/cover.dart';

sealed class AdminCommand {
  const AdminCommand(this.action);
  final String action;
}

final class OverviewCommand extends AdminCommand {
  const OverviewCommand() : super('overview');
}

final class RescanCommand extends AdminCommand {
  const RescanCommand() : super('rescan');
}

final class InboxCommand extends AdminCommand {
  const InboxCommand({required this.page}) : super('inbox');
  final int page;
}

final class DownloadCommand extends AdminCommand {
  const DownloadCommand({
    required this.id,
    required this.snapshot,
    required this.productId,
    this.account = defaultStoreAccountId,
    this.title,
  }) : super('download');
  final String id;
  final String snapshot;
  final String productId;
  final String account;
  final String? title;
}

final class QueueDownloadsCommand extends AdminCommand {
  const QueueDownloadsCommand({
    required this.id,
    required this.snapshot,
    required this.productIds,
    this.account = defaultStoreAccountId,
    this.titles = const {},
  }) : super('queueDownloads');
  final String id;
  final String snapshot;
  final List<String> productIds;
  final String account;
  final Map<String, String> titles;
}

final class ListHiddenStoreItemsCommand extends AdminCommand {
  const ListHiddenStoreItemsCommand({this.store, this.account})
    : super('listHiddenStoreItems');
  final String? store;
  final String? account;
}

final class HideStoreItemCommand extends AdminCommand {
  const HideStoreItemCommand({
    required this.store,
    required this.account,
    required this.productId,
  }) : super('hideStoreItem');
  final String store;
  final String account;
  final String productId;
}

final class UnhideStoreItemCommand extends AdminCommand {
  const UnhideStoreItemCommand({
    required this.store,
    required this.account,
    required this.productId,
  }) : super('unhideStoreItem');
  final String store;
  final String account;
  final String productId;
}

final class CancelDownloadCommand extends AdminCommand {
  const CancelDownloadCommand({required this.id}) : super('cancelDownload');
  final String id;
}

final class RetryDownloadCommand extends AdminCommand {
  const RetryDownloadCommand({required this.id}) : super('retryDownload');
  final String id;
}

final class VerifyStagedCommand extends AdminCommand {
  const VerifyStagedCommand({
    required this.id,
    required this.sha256,
    required this.stamp,
  }) : super('verifyStaged');
  final String id;
  final String sha256;
  final String stamp;
}

final class RemoveStagedCommand extends AdminCommand {
  const RemoveStagedCommand({
    required this.id,
    required this.sha256,
    required this.stamp,
  }) : super('removeStaged');
  final String id;
  final String sha256;
  final String stamp;
}

final class PromoteStagedCommand extends AdminCommand {
  const PromoteStagedCommand({
    required this.id,
    required this.sha256,
    required this.stamp,
    required this.target,
  }) : super('promoteStaged');
  final String id;
  final String sha256;
  final String stamp;
  final PendingPromotionTarget target;
}

sealed class PendingPromotionTarget {
  const PendingPromotionTarget(this.targetName);
  final String targetName;
}

final class PendingGamePromotion extends PendingPromotionTarget {
  const PendingGamePromotion(super.targetName);
}

final class PendingPatchPromotion extends PendingPromotionTarget {
  const PendingPatchPromotion({
    required String targetName,
    required this.entryId,
  }) : super(targetName);
  final int entryId;
}

final class PreviewCoverCommand extends AdminCommand {
  const PreviewCoverCommand({
    required this.id,
    required this.game,
    required this.index,
    this.slot = ArtworkSlot.cover,
  }) : super('previewCover');
  final int id;
  final String game;
  final int index;
  final ArtworkSlot slot;
}

final class SaveCoverCommand extends AdminCommand {
  const SaveCoverCommand({
    required this.id,
    required this.game,
    required this.index,
    required this.digest,
    required this.sexual,
    required this.violence,
    required this.version,
    this.slot = ArtworkSlot.cover,
  }) : super('saveCover');
  final int id;
  final String game;
  final int index;
  final String digest;
  final int sexual;
  final int violence;
  final String? version;
  final ArtworkSlot slot;
}

final class RemoveCoverCommand extends AdminCommand {
  const RemoveCoverCommand({
    required this.id,
    required this.version,
    this.slot = ArtworkSlot.cover,
  }) : super('removeCover');
  final int id;
  final String? version;
  final ArtworkSlot slot;
}

final class PatchesCommand extends AdminCommand {
  const PatchesCommand({required this.id}) : super('patches');
  final int id;
}

final class ComposeCommand extends AdminCommand {
  const ComposeCommand({required this.id, required this.patch})
    : super('compose');
  final int id;
  final String patch;
}

final class MatchCommand extends AdminCommand {
  const MatchCommand({required this.id, required this.vndbId}) : super('match');
  final int id;
  final String vndbId;
}

final class OverrideCommand extends AdminCommand {
  const OverrideCommand({required this.id, required this.title})
    : super('override');
  final int id;
  final String title;
}

final class ImportCommand extends AdminCommand {
  const ImportCommand({required this.matches}) : super('import');
  final List<Map<String, dynamic>> matches;
}

final class DetachCommand extends AdminCommand {
  const DetachCommand({required this.id, required this.generation})
    : super('detach');
  final String id;
  final String generation;
}

final class StopCommand extends AdminCommand {
  const StopCommand({required this.id, required this.generation})
    : super('stop');
  final String id;
  final String generation;
}

final class InstallApprovedCommand extends AdminCommand {
  const InstallApprovedCommand({
    required this.id,
    required this.url,
    required this.expectedDigest,
    required this.expectedApproval,
    required this.expectedRevision,
  }) : super('installApproved');
  final String id;
  final String url;
  final String expectedDigest;
  final String expectedApproval;
  final String? expectedRevision;
}

final class ConfigureApprovedCommand extends AdminCommand {
  const ConfigureApprovedCommand({
    required this.id,
    required this.configAction,
    required this.expectedApproval,
    required this.expectedRevision,
  }) : super('configureApproved');
  final String id;
  final String configAction;
  final String expectedApproval;
  final String expectedRevision;
}

final class CredentialApprovedCommand extends AdminCommand {
  const CredentialApprovedCommand({
    required this.id,
    required this.credential,
    required this.expectedApproval,
    required this.expectedRevision,
    this.account = defaultStoreAccountId,
    this.label,
  }) : super('credentialApproved');
  final String id;
  final String credential;
  final String expectedApproval;
  final String expectedRevision;
  final String account;
  final String? label;
}

final class StartStoreOAuthCommand extends AdminCommand {
  const StartStoreOAuthCommand({required this.id}) : super('startStoreOAuth');
  final String id;
}

final class PreviewRepositoryCommand extends AdminCommand {
  const PreviewRepositoryCommand({required this.url})
    : super('previewRepository');
  final String url;
}

final class AddRepositoryCommand extends AdminCommand {
  const AddRepositoryCommand({required this.url, required this.hosts})
    : super('addRepository');
  final String url;
  final List<String> hosts;
}

final class RemoveRepositoryCommand extends AdminCommand {
  const RemoveRepositoryCommand({required this.url})
    : super('removeRepository');
  final String url;
}

const maxDownloadBatchSize = 100;
const _maxRepositoryHosts = 32;

bool _validReview(Object? value) => value is String && isSha256Hex(value);

bool _isValidProductId(Object? value) =>
    value is String &&
    value.trim().isNotEmpty &&
    value.length <= 512 &&
    !controlCharactersPattern.hasMatch(value);

bool _isValidVndbId(Object? value) =>
    value is String && validVndbId.hasMatch(value);

String _parseAccount(Map<String, dynamic> request, Never Function() invalid) {
  if (!request.containsKey('account') || request['account'] == null) {
    return defaultStoreAccountId;
  }
  final raw = request['account'];
  if (raw is! String || !isValidStoreAccountId(raw)) invalid();
  return raw;
}

String? _parseOptionalTitle(
  Map<String, dynamic> request,
  Never Function() invalid,
) {
  if (!request.containsKey('title') || request['title'] == null) return null;
  final raw = request['title'];
  if (raw is! String ||
      raw.length > 512 ||
      controlCharactersPattern.hasMatch(raw)) {
    invalid();
  }
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

Map<String, String> _parseTitlesMap(
  Map<String, dynamic> request,
  Never Function() invalid,
) {
  if (!request.containsKey('titles') || request['titles'] == null) {
    return const {};
  }
  final raw = request['titles'];
  if (raw is! Map<String, dynamic> || raw.length > maxDownloadBatchSize) {
    invalid();
  }
  final result = <String, String>{};
  for (final entry in raw.entries) {
    final value = entry.value;
    if (!_isValidProductId(entry.key) ||
        value is! String ||
        value.length > 512 ||
        controlCharactersPattern.hasMatch(value)) {
      invalid();
    }
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) {
      result[entry.key] = trimmed;
    }
  }
  return result;
}

String? _parseOptionalStore(
  Map<String, dynamic> request,
  Never Function() invalid,
) {
  if (!request.containsKey('store') || request['store'] == null) return null;
  final raw = request['store'];
  if (raw is! String || !storeIdPattern.hasMatch(raw)) invalid();
  return raw;
}

String? _parseOptionalAccount(
  Map<String, dynamic> request,
  Never Function() invalid,
) {
  if (!request.containsKey('account') || request['account'] == null) {
    return null;
  }
  final raw = request['account'];
  if (raw is! String || !isValidStoreAccountId(raw)) invalid();
  return raw;
}

String? _parseLabel(Map<String, dynamic> request, Never Function() invalid) {
  if (!request.containsKey('label') || request['label'] == null) return null;
  final raw = request['label'];
  if (raw is! String || !isValidStoreAccountLabel(raw)) invalid();
  return raw.trim();
}

ArtworkSlot _parseArtworkSlot(
  Map<String, dynamic> request,
  Never Function() invalid,
) {
  final raw = request['slot'];
  if (raw == null || raw == 'cover') return ArtworkSlot.cover;
  if (raw == 'hero') return ArtworkSlot.hero;
  invalid();
}

// Validate the RPC envelope before opening storage or assigning a job slot.
// Never include the action or payload in an error. Both are client supplied.
AdminCommand parseAdminCommand(String action, String payload) {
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
  final Object? decoded;
  try {
    decoded = jsonDecode(payload);
  } on FormatException {
    // A JSON parser error can include the original credential.
    invalid();
  }
  if (decoded is! Map<String, dynamic>) invalid();
  if (reviewed.contains(action)) {
    return _parseReviewed(action, decoded, invalid);
  }
  return _parseOperation(action, decoded, invalid);
}

AdminCommand _parseReviewed(
  String action,
  Map<String, dynamic> request,
  Never Function() invalid,
) {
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
  if (id is! String || !extensionIdPattern.hasMatch(id)) invalid();
  final approval = request['expectedApproval'] as String;
  if (install) {
    final url = request['url'];
    if (url is! String || url.trim().isEmpty) invalid();
    return InstallApprovedCommand(
      id: id,
      url: url,
      expectedDigest: request['expectedDigest'] as String,
      expectedApproval: approval,
      expectedRevision: revision as String?,
    );
  }
  if (action == 'configureApproved') {
    final configAction = request['action'];
    if (!const {'enable', 'disable', 'remove'}.contains(configAction)) {
      invalid();
    }
    return ConfigureApprovedCommand(
      id: id,
      configAction: configAction as String,
      expectedApproval: approval,
      expectedRevision: revision as String,
    );
  }
  final credential = request['credential'];
  if (credential is! String) invalid();
  return CredentialApprovedCommand(
    id: id,
    credential: credential,
    expectedApproval: approval,
    expectedRevision: revision as String,
    account: _parseAccount(request, invalid),
    label: _parseLabel(request, invalid),
  );
}

// Check wire types here. Domain services still own state-dependent checks
// such as the reviewed snapshot, current host generation and inbox contents.
AdminCommand _parseOperation(
  String action,
  Map<String, dynamic> request,
  Never Function() invalid,
) {
  final id = request['id'];
  final entry = id is int && id > 0;
  final reference = id is String && id.trim().isNotEmpty;
  final isJobId = id is String && jobIdPattern.hasMatch(id);
  final page = request['page'] ?? 1;
  final title = switch (request['title']) {
    String value => value.trim(),
    _ => '',
  };
  final matches = request['matches'];
  final products = request['productIds'];
  final cover = entry && request['game'] is String && request['index'] is int;
  switch (action) {
    case 'overview':
      return const OverviewCommand();
    case 'rescan':
      return const RescanCommand();
    case 'inbox':
      if (page is! int || page < 1 || page > 100000) invalid();
      return InboxCommand(page: page);
    case 'download':
      if (id is! String ||
          !storeIdPattern.hasMatch(id) ||
          !_validReview(request['snapshot']) ||
          !_isValidProductId(request['productId'])) {
        invalid();
      }
      return DownloadCommand(
        id: id,
        snapshot: request['snapshot'] as String,
        productId: request['productId'] as String,
        account: _parseAccount(request, invalid),
        title: _parseOptionalTitle(request, invalid),
      );
    case 'queueDownloads':
      if (id is! String ||
          !storeIdPattern.hasMatch(id) ||
          !_validReview(request['snapshot']) ||
          products is! List<dynamic> ||
          products.isEmpty ||
          products.length > maxDownloadBatchSize ||
          !products.every(_isValidProductId) ||
          products.toSet().length != products.length) {
        invalid();
      }
      return QueueDownloadsCommand(
        id: id,
        snapshot: request['snapshot'] as String,
        productIds: products.cast<String>(),
        account: _parseAccount(request, invalid),
        titles: _parseTitlesMap(request, invalid),
      );
    case 'listHiddenStoreItems':
      return ListHiddenStoreItemsCommand(
        store: _parseOptionalStore(request, invalid),
        account: _parseOptionalAccount(request, invalid),
      );
    case 'hideStoreItem':
    case 'unhideStoreItem':
      final store = request['store'];
      final productId = request['productId'];
      if (store is! String ||
          !storeIdPattern.hasMatch(store) ||
          !_isValidProductId(productId)) {
        invalid();
      }
      final account = _parseAccount(request, invalid);
      return action == 'hideStoreItem'
          ? HideStoreItemCommand(
              store: store,
              account: account,
              productId: productId as String,
            )
          : UnhideStoreItemCommand(
              store: store,
              account: account,
              productId: productId as String,
            );
    case 'startStoreOAuth':
      if (id is! String || !storeIdPattern.hasMatch(id)) invalid();
      return StartStoreOAuthCommand(id: id);
    case 'previewRepository':
    case 'removeRepository':
      final url = request['url'];
      if (url is! String ||
          url.trim().isEmpty ||
          url.trim().length > 2048 ||
          controlCharactersPattern.hasMatch(url)) {
        invalid();
      }
      return action == 'previewRepository'
          ? PreviewRepositoryCommand(url: url.trim())
          : RemoveRepositoryCommand(url: url.trim());
    case 'addRepository':
      final url = request['url'];
      final rawHosts = request['hosts'];
      if (url is! String ||
          url.trim().isEmpty ||
          url.trim().length > 2048 ||
          controlCharactersPattern.hasMatch(url)) {
        invalid();
      }
      if (rawHosts != null &&
          (rawHosts is! List<dynamic> ||
              rawHosts.length > _maxRepositoryHosts ||
              !rawHosts.every(
                (item) =>
                    item is String &&
                    item.trim().isNotEmpty &&
                    item.trim().length <= 255 &&
                    !controlCharactersPattern.hasMatch(item),
              ))) {
        invalid();
      }
      return AddRepositoryCommand(
        url: url.trim(),
        hosts: rawHosts == null
            ? const []
            : [for (final item in rawHosts as List<dynamic>) (item as String).trim()],
      );
    case 'cancelDownload':
      if (!isJobId) invalid();
      return CancelDownloadCommand(id: id);
    case 'retryDownload':
      if (!isJobId) invalid();
      return RetryDownloadCommand(id: id);
    case 'verifyStaged':
    case 'removeStaged':
      if (!isJobId ||
          !_validReview(request['sha256']) ||
          !_validReview(request['stamp'])) {
        invalid();
      }
      return action == 'verifyStaged'
          ? VerifyStagedCommand(
              id: id,
              sha256: request['sha256'] as String,
              stamp: request['stamp'] as String,
            )
          : RemoveStagedCommand(
              id: id,
              sha256: request['sha256'] as String,
              stamp: request['stamp'] as String,
            );
    case 'promoteStaged':
      final kind = request['destinationKind'];
      final targetName = request['targetName'];
      final entryId = request['entryId'];
      if (!isJobId ||
          !_validReview(request['sha256']) ||
          !_validReview(request['stamp']) ||
          !const {'game', 'patch'}.contains(kind) ||
          targetName is! String ||
          !(kind == 'patch'
              ? isValidPatchDirectoryName(targetName)
              : isPortableName(targetName)) ||
          (kind == 'patch' && (entryId is! int || entryId <= 0))) {
        invalid();
      }
      return PromoteStagedCommand(
        id: id,
        sha256: request['sha256'] as String,
        stamp: request['stamp'] as String,
        target: kind == 'patch'
            ? PendingPatchPromotion(
                targetName: targetName,
                entryId: entryId as int,
              )
            : PendingGamePromotion(targetName),
      );
    case 'previewCover':
      if (!cover) invalid();
      return PreviewCoverCommand(
        id: id,
        game: request['game'] as String,
        index: request['index'] as int,
        slot: _parseArtworkSlot(request, invalid),
      );
    case 'saveCover':
      if (!cover ||
          !_validReview(request['digest']) ||
          request['sexual'] is! int ||
          request['violence'] is! int ||
          request['version'] is! String?) {
        invalid();
      }
      return SaveCoverCommand(
        id: id,
        game: request['game'] as String,
        index: request['index'] as int,
        digest: request['digest'] as String,
        sexual: request['sexual'] as int,
        violence: request['violence'] as int,
        version: request['version'] as String?,
        slot: _parseArtworkSlot(request, invalid),
      );
    case 'removeCover':
      if (!entry || request['version'] is! String?) invalid();
      return RemoveCoverCommand(
        id: id,
        version: request['version'] as String?,
        slot: _parseArtworkSlot(request, invalid),
      );
    case 'patches':
      if (!entry) invalid();
      return PatchesCommand(id: id);
    case 'compose':
      if (!entry || request['patch'] is! String) invalid();
      return ComposeCommand(id: id, patch: request['patch'] as String);
    case 'match':
      if (!entry || !_isValidVndbId(request['vndbId'])) invalid();
      return MatchCommand(id: id, vndbId: request['vndbId'] as String);
    case 'override':
      if (!entry || title.isEmpty || title.length > 512) invalid();
      return OverrideCommand(id: id, title: title);
    case 'import':
      if (matches is! List<dynamic> ||
          matches.length > 2000 ||
          !matches.every(
            (row) =>
                row is Map<String, dynamic> &&
                row['folder'] is String &&
                _isValidVndbId(row['vndbId']),
          )) {
        invalid();
      }
      return ImportCommand(matches: matches.cast<Map<String, dynamic>>());
    case 'detach':
    case 'stop':
      if (!reference || request['generation'] is! String) invalid();
      return action == 'detach'
          ? DetachCommand(id: id, generation: request['generation'] as String)
          : StopCommand(id: id, generation: request['generation'] as String);
    default:
      invalid();
  }
}


