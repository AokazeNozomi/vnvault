import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show ServerpodClientBadRequest, ServerpodClientHttpException;

import '../../core/operations.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../../ui/error_reason.dart';
import 'stores_controller.dart';
import 'stores_model.dart';

enum _Stage { choose, review, submitting, downloading, finished }

typedef _Purchase = ({String id, String title});

/// Local batches stop on session changes. A server queue starts only when
/// the operator explicitly hands the reviewed selection to the server.
class PurchaseMirrorDialog extends ConsumerStatefulWidget {
  const PurchaseMirrorDialog({
    required this.storeId,
    required this.storeName,
    required this.initialPage,
    required this.snapshot,
    this.accountId = defaultStoreAccountId,
    this.accountLabel,
    super.key,
  });

  final String storeId;
  final String storeName;
  final int initialPage;
  final String snapshot;
  final String accountId;
  final String? accountLabel;

  @override
  ConsumerState<PurchaseMirrorDialog> createState() =>
      _PurchaseMirrorDialogState();
}

class _PurchaseMirrorDialogState extends ConsumerState<PurchaseMirrorDialog> {
  late int page = widget.initialPage;
  final selected = <String, _Purchase>{};
  List<_Purchase> batch = const [];
  _Stage stage = _Stage.choose;
  int staged = 0;
  bool failed = false;
  String? failureDetail;
  bool stopping = false;

  Future<void> queue() async {
    if (stage != _Stage.review || batch.isEmpty || batch.length > 100) return;
    setState(() => stage = _Stage.submitting);
    final text = t.stores;
    try {
      final result = await ref
          .read(storesControllerProvider.notifier)
          .queueDownloads(
            storeId: widget.storeId,
            account: widget.accountId,
            snapshot: widget.snapshot,
            productIds: [for (final purchase in batch) purchase.id],
          );
      if (result.count != batch.length) throw StateError('Unconfirmed');
      if (mounted) notify(context, text.queued(count: batch.length));
    } on ServerpodClientBadRequest catch (error) {
      if (mounted) notify(context, errorReason(error), error: true);
    } on ServerpodClientHttpException catch (error) {
      if (mounted) {
        final message = (error.statusCode == 400 || error.statusCode == 403)
            ? errorReason(error)
            : text.unknownQueue;
        notify(context, message, error: true);
      }
    } on AdminError catch (error) {
      if (mounted) {
        final message = (error.status == 400 || error.status == 403)
            ? errorReason(error)
            : text.unknownQueue;
        notify(context, message, error: true);
      }
    } on Object {
      // A network failure need not mean the server rejected the request.
      if (mounted) notify(context, text.unknownQueue, error: true);
    } finally {
      if (mounted) Navigator.pop(context);
    }
  }

  void review() {
    setState(() {
      batch = selected.values.toList(growable: false);
      stage = _Stage.review;
      staged = 0;
      failed = false;
      failureDetail = null;
      stopping = false;
    });
  }

  Future<void> download() async {
    if (stage != _Stage.review || batch.isEmpty) return;
    setState(() => stage = _Stage.downloading);
    final controller = ref.read(storesControllerProvider.notifier);
    for (final product in batch) {
      if (!mounted || stopping) break;
      try {
        await controller.download(
          storeId: widget.storeId,
          account: widget.accountId,
          productId: product.id,
          snapshot: widget.snapshot,
          invalidateCaches: false,
        );
      } on Object catch (error) {
        // A timed-out request may still complete on the server. Never retry
        // automatically or advance to a potentially overlapping download.
        failureDetail = localizedDownloadFailure(badRequestFailureCode(error));
        failed = true;
        break;
      }
      if (!mounted) return;
      setState(() {
        selected.remove(product.id);
        staged++;
      });
    }
    if (!mounted) return;
    controller.finishMirrorBatch(stagedAny: staged > 0);
    setState(() => stage = _Stage.finished);
  }

  @override
  Widget build(BuildContext context) {
    final text = t.stores;
    final running = stage == _Stage.downloading;
    final submitting = stage == _Stage.submitting;
    final choosing = stage == _Stage.choose;
    final finished = stage == _Stage.finished;
    final catalog = choosing
        ? ref.watch(storeProvider(widget.storeId, widget.accountId, page))
        : null;
    final current =
        widget.snapshot.isNotEmpty &&
        catalog?.asData?.value.snapshot == widget.snapshot;
    return PopScope(
      canPop: !running && !submitting,
      child: AlertDialog(
        title: Text(text.mirror),
        content: SizedBox(
          width: 520,
          height: MediaQuery.sizeOf(context).height * .48,
          child: choosing
              ? Fetch(
                  catalog!,
                  () => ref.invalidate(
                    storeProvider(widget.storeId, widget.accountId, page),
                  ),
                  (data) => current
                      ? choices(data)
                      : Text(
                          text.catalogChanged,
                          style: const TextStyle(color: fault),
                        ),
                )
              : summary(),
        ),
        actions: [
          if (!running && !submitting)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(finished ? t.common.close : t.common.cancel),
            ),
          if (choosing)
            FilledButton(
              onPressed: selected.isEmpty || !current ? null : review,
              child: Text(text.review),
            ),
          if (stage == _Stage.review) ...[
            TextButton(
              onPressed: () => setState(() => stage = _Stage.choose),
              child: Text(text.changeSelection),
            ),
            OutlinedButton(
              onPressed: batch.length <= 100 ? queue : null,
              child: Text(text.queue),
            ),
            FilledButton(onPressed: download, child: Text(text.startMirror)),
          ],
          if (running)
            OutlinedButton(
              onPressed: stopping || staged + 1 >= batch.length
                  ? null
                  : () => setState(() => stopping = true),
              child: Text(stopping ? text.stopping : text.stopAfter),
            ),
          if (finished && selected.isNotEmpty)
            FilledButton(onPressed: review, child: Text(text.reviewRemaining)),
        ],
      ),
    );
  }

  Widget choices(StoreCatalog data) {
    final text = t.stores;
    final products = [
      for (final item in data.items)
        if (item.id.isNotEmpty && item.canDownload)
          (id: item.id, title: item.title),
    ];
    final all =
        products.isNotEmpty &&
        products.every((p) => selected.containsKey(p.id));
    return Column(
      children: [
        CheckboxListTile(
          title: Text(text.selectPage),
          subtitle: Text(text.selected(count: selected.length)),
          value: all,
          onChanged: products.isEmpty
              ? null
              : (checked) => setState(() {
                  for (final product in products) {
                    if (checked == true) {
                      selected[product.id] = product;
                    } else {
                      selected.remove(product.id);
                    }
                  }
                }),
        ),
        Expanded(
          child: ListView.builder(
            key: ValueKey(page),
            itemCount: products.length,
            itemBuilder: (_, index) {
              final product = products[index];
              return CheckboxListTile(
                title: Text(product.title),
                subtitle: Text(product.id),
                value: selected.containsKey(product.id),
                onChanged: (checked) => setState(() {
                  if (checked == true) {
                    selected[product.id] = product;
                  } else {
                    selected.remove(product.id);
                  }
                }),
              );
            },
          ),
        ),
        PageBar(
          label: t.common.pageNumber(page: page),
          onPrevious: page > 1 ? () => setState(() => page--) : null,
          onNext: data.more ? () => setState(() => page++) : null,
        ),
      ],
    );
  }

  Widget summary() {
    final text = t.stores;
    final running = stage == _Stage.downloading;
    final finished = stage == _Stage.finished;
    return ListView.builder(
      key: ValueKey(stage),
      itemCount: batch.length + 1,
      itemBuilder: (_, index) {
        if (index == 0) {
          return Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (stage == _Stage.review) ...[
                  Text(
                    text.stagingNotice(
                      store: widget.accountLabel != null
                          ? '${widget.storeName} (${widget.accountLabel})'
                          : widget.storeName,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(batch.length > 100 ? text.queueLimit : text.queueHelp),
                ],
                if (stage == _Stage.submitting) const LinearProgressIndicator(),
                if (running) ...[
                  LinearProgressIndicator(value: staged / batch.length),
                  const SizedBox(height: 10),
                  Text(
                    text.mirrorProgress(
                      current: staged + 1,
                      total: batch.length,
                    ),
                  ),
                  Text(batch[staged].title),
                ],
                if (finished) ...[
                  Text(text.stagedCount(count: staged)),
                  if (failed)
                    Text(
                      failureDetail ??
                          text.mirrorFailed(title: batch[staged].title),
                      style: const TextStyle(color: fault),
                    )
                  else if (staged < batch.length)
                    Text(text.mirrorStopped),
                ],
                const SizedBox(height: 8),
              ],
            ),
          );
        }
        final product = batch[index - 1];
        final status = index <= staged
            ? text.staged
            : !finished
            ? null
            : failed && index == staged + 1
            ? text.unconfirmed
            : text.skipped;
        return ListTile(
          title: Text(product.title),
          subtitle: Text([product.id, ?status].join(' · ')),
        );
      },
    );
  }
}
