import 'dart:io';

import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../filesystem/build_paths.dart';
import '../library/scan.dart';
import 'downloads.dart';
import 'inbox.dart';
import 'operations.dart';
import 'promoter.dart';
import 'staged_item_store.dart';

typedef SessionRunner = Future<T> Function<T>(
  Future<T> Function(Session session) action,
);

const _maxPromotionFolderLength = 120;

final _forbiddenPathChars = RegExp(r'[\x00-\x1f\x7f<>:"/\\|?*]');
final _whitespaceCollapse = RegExp(r'\s+');
final _edgeDotsOrSpaces = RegExp(r'^[.\s]+|[.\s]+$');
final _trailingDotsOrSpaces = RegExp(r'[.\s]+$');
final _reservedWindowsName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);

String _truncateRunes(String value, int maxChars) {
  if (value.length <= maxChars) return value;
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    final char = String.fromCharCode(rune);
    if (buffer.length + char.length > maxChars) break;
    buffer.write(char);
  }
  return buffer.toString().replaceAll(_trailingDotsOrSpaces, '');
}

String _cleanFolderCandidate(String input) {
  var cleaned = input
      .replaceAll(_forbiddenPathChars, ' ')
      .replaceAll(_whitespaceCollapse, ' ')
      .replaceAll(_edgeDotsOrSpaces, '');
  if (cleaned.isEmpty) return '';
  cleaned = _truncateRunes(cleaned, _maxPromotionFolderLength);
  cleaned = cleaned.replaceAll(_edgeDotsOrSpaces, '');
  if (cleaned.isEmpty) return '';
  if (_reservedWindowsName.hasMatch(cleaned)) {
    final dot = cleaned.indexOf('.');
    final renamed = dot < 0
        ? '${cleaned}_game'
        : '${cleaned.substring(0, dot)}_game${cleaned.substring(dot)}';
    cleaned = _truncateRunes(renamed, _maxPromotionFolderLength);
  }
  return isPortableName(cleaned, maxLength: _maxPromotionFolderLength)
      ? cleaned
      : '';
}

/// Converts a raw store title into a safe, portable single folder name under
/// `managed/` (<= 120 UTF-16 code units, never a Windows reserved name, no
/// forbidden path or control characters, no leading/trailing dots or spaces).
String sanitizePromotionFolderName(
  String rawTitle, {
  required String fallback,
}) {
  final primary = _cleanFolderCandidate(rawTitle);
  if (primary.isNotEmpty) return primary;
  final backup = _cleanFolderCandidate(fallback);
  if (backup.isNotEmpty) return backup;
  return 'game';
}

String _recordTitle(String? title, String fallback) {
  final raw = (title != null && title.trim().isNotEmpty) ? title.trim() : fallback;
  final stripped = raw
      .replaceAll(controlCharactersPattern, ' ')
      .replaceAll(_whitespaceCollapse, ' ')
      .trim();
  final candidate = stripped.isEmpty ? 'game' : stripped;
  return _truncateRunes(candidate, 512);
}

/// Promotes newly staged store downloads into `managed/<title>`, runs a
/// serialized library scan, and deletes the staged archive and metadata row
/// only after both promotion and library import succeed.
class AutoImporter {
  AutoImporter({
    required this.inbox,
    required this.libraryRoot,
    required this.scans,
    required this.withSession,
    required this.importLibraryFn,
    required this.stagedStoreFor,
    this.recordEntrySource,
    this.prewarmBuild,
    this.sevenZipPath,
    this.innoExtractPath,
  });

  final StoreInbox inbox;
  final Directory libraryRoot;
  final ScanCoordinator scans;
  final SessionRunner withSession;
  final Future<int> Function(Session session, Directory root) importLibraryFn;
  final StagedItemRepository Function(Session session) stagedStoreFor;
  final Future<void> Function(
    Session session,
    String destination,
    Purchase purchase,
  )?
  recordEntrySource;
  final Future<void> Function(Session session, String destination)?
  prewarmBuild;
  final String? sevenZipPath;
  final String? innoExtractPath;
  final _inFlight = <String>{};

  bool isActive(String jobId) => _inFlight.contains(jobId);

  Future<void> _setAttention(String jobId, String reason) async {
    try {
      await withSession(
        (session) => stagedStoreFor(session).setAttentionReason(jobId, reason),
      );
    } on Object {
      // Never let background attention updates surface unhandled zone errors.
    }
  }

  Future<void> handleStaged(
    Purchase purchase,
    String jobId,
    Receipt receipt, {
    String? title,
  }) async {
    if (!_inFlight.add(jobId)) return;
    try {
      final effectiveTitle = _recordTitle(title, purchase.product);
      try {
        await withSession(
          (session) => stagedStoreFor(session).upsert(
            StagedItemRecord(
              jobId: jobId,
              sha256: receipt.digest,
              title: effectiveTitle,
              store: purchase.store,
              account: purchase.account,
              productId: purchase.product,
            ),
          ),
        );
      } on Object {
        // Continue only if we cannot persist the initial row? Keep attempting
        // promotion so a transient metadata write doesn't strand a valid game,
        // while avoiding unhandled errors.
      }

      final String stamp;
      try {
        final described = await inbox.describeItem(jobId, receipt.digest);
        stamp = described['stamp']! as String;
      } on Object {
        await _setAttention(jobId, 'importFailed');
        return;
      }

      final targetName = sanitizePromotionFolderName(
        title ?? purchase.product,
        fallback: purchase.product,
      );

      final ({String destination, int files}) promoted;
      try {
        promoted = await inbox.promote(
          jobId,
          receipt.digest,
          stamp,
          target: GamePromotionTarget(targetName),
          sevenZipPath: sevenZipPath,
          innoExtractPath: innoExtractPath,
          acceptExtracted: (files) => hasLaunchableRelativePaths(files.keys),
        );
      } on NonLaunchableArchiveException {
        await _setAttention(jobId, 'patchOrNonGame');
        return;
      } on DestinationExistsException {
        await _setAttention(jobId, 'destinationExists');
        return;
      } on StateError catch (error) {
        await _setAttention(
          jobId,
          error.message == 'Destination already exists'
              ? 'destinationExists'
              : 'importFailed',
        );
        return;
      } on Object {
        await _setAttention(jobId, 'importFailed');
        return;
      }

      try {
        await scans.runAfterCurrent(
          () => withSession((session) => importLibraryFn(session, libraryRoot)),
        );
      } on Object {
        await _setAttention(jobId, 'importFailed');
        return;
      }

      if (recordEntrySource case final record?) {
        try {
          await withSession(
            (session) => record(session, promoted.destination, purchase),
          );
        } on Object {
          // Recording store artwork provenance is best-effort and must not block cleanup.
        }
      }

      try {
        await inbox.check(jobId, receipt.digest, stamp, remove: true);
      } on Object {
        await _setAttention(jobId, 'importFailed');
        return;
      }

      try {
        await withSession((session) => stagedStoreFor(session).delete(jobId));
      } on Object {
        // The archive is promoted, indexed, and removed from inbox.
      }

      if (prewarmBuild case final prewarm?) {
        try {
          await withSession((session) => prewarm(session, promoted.destination));
        } on Object {
          // Digest pre-warming is best-effort after cleanup completes.
        }
      }
    } finally {
      _inFlight.remove(jobId);
    }
  }
}
