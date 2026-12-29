import 'package:vnvault_client/validation.dart';

typedef Json = Map<String, dynamic>;

final asciiTokenPattern = RegExp(r'^[\x21-\x7e]{1,4096}$');
final asciiCodePattern = RegExp(r'^[\x21-\x7e]{1,2048}$');
final numericIdPattern = RegExp(r'^[1-9]\d{0,15}$');
final storeIdPattern = RegExp(r'^store-[a-z][a-z0-9-]{0,53}$');

/// Only this known conflict is safe to expose as a rejected review.
/// Network, disk and provider failures must keep their own error paths.
final class ExtensionReviewChanged extends StateError {
  ExtensionReviewChanged()
    : super('Extension changed. Review the current installation.');
}

final class DownloadFailureException implements Exception {
  const DownloadFailureException(this.reason);
  final DownloadFailureReason reason;

  @override
  String toString() => reason.code;
}

enum DownloadPhase { downloading, packing, verifying }

final class DownloadProgress {
  const DownloadProgress({
    required this.phase,
    required this.downloadedBytes,
    this.totalBytes,
    this.fraction,
    this.part,
    this.parts,
  });

  final DownloadPhase phase;
  final int downloadedBytes;
  final int? totalBytes;
  final double? fraction;
  final int? part;
  final int? parts;
}

typedef DownloadProgressCallback = void Function(DownloadProgress progress);
