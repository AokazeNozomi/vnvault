import 'dart:async';

import 'package:vnvault_client/validation.dart';

import '../extensions/download_failure.dart';
import '../random_token.dart';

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
  bool Function() cancelled,
);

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
  DownloadJob._(this.purchase);

  final Purchase purchase;
  final String id = _newId();
  final DateTime _submitted = DateTime.now().toUtc();
  final _result = Completer<Receipt?>();
  Future<Receipt?> get done => _result.future;

  _State _state = _State.queued;
  Receipt? _receipt;
  DownloadFailureReason? _failureReason;
  DateTime? _finished;

  DownloadFailureReason? get failureReason => _failureReason;
  bool get _canCancel => _state == _State.queued || _state == _State.running;
  bool get _canRetry => _state == _State.cancelled || _state == _State.failed;

  void _finish(
    _State state, {
    Receipt? receipt,
    DownloadFailureReason? failureReason,
  }) {
    _state = state;
    _receipt = receipt;
    _failureReason = failureReason;
    _finished = DateTime.now().toUtc();
    _result.complete(receipt);
  }

  Map<String, Object> toJson() => {
    'id': id,
    'label': purchase.account == defaultStoreAccountId
        ? '${purchase.store} · ${purchase.product}'
        : '${purchase.store} (${purchase.account}) · ${purchase.product}',
    'state': _state.name,
    'submittedAt': _submitted.toIso8601String(),
    if (_finished != null) 'finishedAt': _finished!.toIso8601String(),
    'canCancel': _canCancel,
    'canRetry': _canRetry,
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
  DownloadQueue(this._stage);

  final StagePurchase _stage;
  final _jobs = <DownloadJob>[];
  bool _running = false;
  static const _limit = 100;
  static final _store = RegExp(r'^store-[a-z][a-z0-9-]{0,53}$');

  Iterable<Map<String, Object>> get jobs =>
      _jobs.reversed.map((j) => j.toJson());

  bool active(String id) =>
      _jobs.any((job) => job.id == id && !job._result.isCompleted);

  List<DownloadJob> enqueue(
    String store,
    List<String> products,
    String snapshot, {
    String account = defaultStoreAccountId,
  }) {
    final pending = _jobs.where((j) => !j._result.isCompleted);
    if (!_store.hasMatch(store) ||
        !isValidStoreAccountId(account) ||
        !isSha256Hex(snapshot) ||
        products.isEmpty ||
        products.length + pending.length > _limit ||
        products.toSet().length != products.length ||
        products.any(
          (id) =>
              id.trim().isEmpty ||
              id.length > 512 ||
              id.contains(RegExp(r'[\x00-\x1f\x7f]')),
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
    final batch = [
      for (final product in products)
        DownloadJob._((
          store: store,
          account: account,
          product: product,
          snapshot: snapshot,
        )),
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
          final result = await _stage(job.purchase, job.id, cancelled);
          // A cancellation sent during atomic publication can arrive too late.
          // Always show the file that actually reached the inbox.
          job._finish(_State.complete, receipt: result);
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
