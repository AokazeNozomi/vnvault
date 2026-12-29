import 'dart:async';

import 'package:vnvault_client/validation.dart';

import '../extensions/domain/types.dart';
import '../filesystem/build_paths.dart';
import '../filesystem/random_token.dart';

typedef Purchase = ({
  String store,
  String account,
  String product,
  String snapshot,
});
typedef Receipt = ({String digest, int bytes});

typedef StagePurchase = Future<Receipt> Function(
  Purchase purchase,
  String jobId,
  bool Function() cancelled, {
  DownloadProgressCallback? onProgress,
});

enum _State {
  queued,
  running,
  cancelling,
  cancelled,
  failed,
  complete,
  retried,
}

String _newId() => randomHexToken(16);

class DownloadJob {
  DownloadJob._(this.purchase, {this.title});

  final Purchase purchase;
  final String? title;
  final String id = _newId();
  final DateTime _submitted = DateTime.now().toUtc();
  final _result = Completer<Receipt?>();
  Future<Receipt?> get done => _result.future;

  _State _state = _State.queued;
  DownloadProgress? _progress;
  Receipt? _receipt;
  DownloadFailureReason? _failureReason;
  DateTime? _finished;

  DownloadFailureReason? get failureReason => _failureReason;
  bool get _canCancel => _state == _State.queued || _state == _State.running;
  bool get _canRetry => _state == _State.cancelled || _state == _State.failed;

  void _updateProgress(DownloadProgress next) {
    if (_result.isCompleted ||
        (_state != _State.running && _state != _State.cancelling)) {
      return;
    }
    final bytes = next.downloadedBytes < 0 ? 0 : next.downloadedBytes;
    final total = next.totalBytes != null && next.totalBytes! > 0
        ? next.totalBytes
        : null;
    final fraction = next.fraction != null && next.fraction!.isFinite
        ? next.fraction!.clamp(0.0, 1.0)
        : null;
    final hasParts =
        next.part != null &&
        next.parts != null &&
        next.parts! > 1 &&
        next.part! >= 1 &&
        next.part! <= next.parts!;
    _progress = DownloadProgress(
      phase: next.phase,
      downloadedBytes: bytes,
      totalBytes: total,
      fraction: fraction,
      part: hasParts ? next.part : null,
      parts: hasParts ? next.parts : null,
    );
  }

  void _finish(
    _State state, {
    Receipt? receipt,
    DownloadFailureReason? failureReason,
  }) {
    _state = state;
    _progress = null;
    _receipt = receipt;
    _failureReason = failureReason;
    _finished = DateTime.now().toUtc();
    _result.complete(receipt);
  }

  Map<String, Object> toJson() => {
    'id': id,
    'store': purchase.store,
    'account': purchase.account,
    'productId': purchase.product,
    if (title != null && title!.isNotEmpty) 'title': title!,
    'label': purchase.account == defaultStoreAccountId
        ? '${purchase.store} · ${purchase.product}'
        : '${purchase.store} (${purchase.account}) · ${purchase.product}',
    'state': _state.name,
    'submittedAt': _submitted.toIso8601String(),
    if (_finished != null) 'finishedAt': _finished!.toIso8601String(),
    'canCancel': _canCancel,
    'canRetry': _canRetry,
    if ((_state == _State.running || _state == _State.cancelling) &&
        _progress != null) ...{
      'phase': _progress!.phase.name,
      'downloadedBytes': _progress!.downloadedBytes,
      if (_progress!.totalBytes != null) 'totalBytes': _progress!.totalBytes!,
      if (_progress!.fraction != null) 'progress': _progress!.fraction!,
      if (_progress!.part != null && _progress!.parts != null) ...{
        'part': _progress!.part!,
        'parts': _progress!.parts!,
      },
    },
    if (_failureReason case final reason?) 'reason': reason.code,
    if (_receipt case final receipt?) ...{
      'bytes': receipt.bytes,
      'sha256': receipt.digest,
    },
  };
}

/// A single server-side worker stages reviewed files independently of browser
/// requests. Only opaque catalog references are retained in process memory.
/// Every attempt, including retries, uses the exact snapshot originally approved.
class DownloadQueue {
  DownloadQueue(this._stage, {this.onStaged});

  final StagePurchase _stage;
  final void Function(DownloadJob job, Receipt receipt)? onStaged;
  final _jobs = <DownloadJob>[];
  bool _running = false;
  static const _limit = 100;

  Iterable<Map<String, Object>> get jobs =>
      _jobs.reversed.map((j) => j.toJson());

  int get activeCount => _jobs.where((j) => !j._result.isCompleted).length;

  bool active(String id) =>
      _jobs.any((job) => job.id == id && !job._result.isCompleted);

  List<DownloadJob> enqueue(
    String store,
    List<String> products,
    String snapshot, {
    String account = defaultStoreAccountId,
    Map<String, String> titles = const {},
  }) {
    final pending = _jobs.where((j) => !j._result.isCompleted);
    if (!storeIdPattern.hasMatch(store) ||
        !isValidStoreAccountId(account) ||
        !isSha256Hex(snapshot) ||
        products.isEmpty ||
        products.length + pending.length > _limit ||
        products.toSet().length != products.length ||
        products.any(
          (id) =>
              id.trim().isEmpty ||
              id.length > 512 ||
              controlCharactersPattern.hasMatch(id),
        ) ||
        titles.values.any(
          (value) =>
              value.length > 512 || controlCharactersPattern.hasMatch(value),
        )) {
      throw const FormatException('Invalid download selection');
    }
    if (pending.any(
      (j) =>
          j.purchase.store == store &&
          j.purchase.account == account &&
          products.contains(j.purchase.product),
    )) {
      throw StateError('Download already queued');
    }
    String? cleanTitle(String product) {
      final raw = titles[product]?.trim();
      if (raw == null || raw.isEmpty) return null;
      return raw;
    }

    final batch = [
      for (final product in products)
        DownloadJob._(
          (
            store: store,
            account: account,
            product: product,
            snapshot: snapshot,
          ),
          title: cleanTitle(product),
        ),
    ];
    _jobs.addAll(batch);
    while (_jobs.length > _limit) {
      _jobs.removeAt(_jobs.indexWhere((j) => j._result.isCompleted));
    }
    if (!_running) unawaited(_drain());
    return batch;
  }

  DownloadJob _find(String id) => _jobs.singleWhere((j) => j.id == id);

  void cancel(String id) {
    final job = _find(id);
    if (!job._canCancel) throw StateError('Download cannot be cancelled');
    if (job._state == _State.queued) {
      job._finish(_State.cancelled);
    } else {
      job._state = _State.cancelling;
    }
  }

  DownloadJob retry(String id) {
    final job = _find(id);
    if (!job._canRetry) throw StateError('Download cannot be retried');
    final p = job.purchase;
    final replacement = enqueue(
      p.store,
      [p.product],
      p.snapshot,
      account: p.account,
      titles: job.title == null ? const {} : {p.product: job.title!},
    ).single;
    job._state = _State.retried;
    return replacement;
  }

  Future<void> _drain() async {
    _running = true;
    try {
      while (true) {
        final job = _jobs.where((j) => j._state == _State.queued).firstOrNull;
        if (job == null) return;
        job._state = _State.running;
        bool cancelled() => job._state == _State.cancelling;
        try {
          final result = await _stage(
            job.purchase,
            job.id,
            cancelled,
            onProgress: job._updateProgress,
          );
          // A cancellation sent during atomic publication can arrive too late.
          // Always show the file that actually reached the inbox.
          job._finish(_State.complete, receipt: result);
          try {
            onStaged?.call(job, result);
          } on Object {
            // Post-stage callbacks must never stall the download queue.
          }
        } on DownloadFailureException catch (error) {
          job._finish(
            cancelled() ? _State.cancelled : _State.failed,
            failureReason: cancelled() ? null : error.reason,
          );
        } on Object {
          // Provider and OS exceptions may contain credentials or local paths.
          job._finish(cancelled() ? _State.cancelled : _State.failed);
        }
      }
    } finally {
      _running = false;
    }
  }
}
