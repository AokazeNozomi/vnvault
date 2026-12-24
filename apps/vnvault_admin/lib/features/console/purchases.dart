import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'widgets.dart';

enum _Stage { choose, review, submitting, downloading, finished }

typedef _Purchase = ({String id, String title});

/// Local batches stop on session changes. A server queue starts only when
/// the operator explicitly hands the reviewed selection to the server.
class PurchaseDialog extends ConsumerStatefulWidget {
  const PurchaseDialog({
    required this.storeId,
    required this.storeName,
    required this.initialPage,
    required this.snapshot,
    super.key,
  });

  final String storeId;
  final String storeName;
  final int initialPage;
  final String snapshot;

  @override
  ConsumerState<PurchaseDialog> createState() => _PurchaseDialogState();
}

class _PurchaseDialogState extends ConsumerState<PurchaseDialog> {
  late int page = widget.initialPage;
  final selected = <String, _Purchase>{};
  List<_Purchase> batch = const [];
  _Stage stage = _Stage.choose;
  int staged = 0;
  bool failed = false;
  bool stopping = false;

  Future<void> queue() async {
    if (stage != _Stage.review || batch.isEmpty || batch.length > 100) return;
    setState(() => stage = _Stage.submitting);
    final text = t.console;
    try {
      final result = await ref.read(backendProvider).execute(
        Operation.queueDownloads,
        {
          'id': widget.storeId,
          'snapshot': widget.snapshot,
          'productIds': [for (final purchase in batch) purchase.id],
        },
      );
      if (result['count'] != batch.length) throw StateError('Unconfirmed');
      if (mounted) notify(context, text.queued(count: batch.length));
    } on Object {
      // A network failure need not mean the server rejected the request.
      if (mounted) notify(context, text.unknownQueue, error: true);
    } finally {
      if (mounted) {
        ref.invalidate(overviewProvider);
        Navigator.pop(context);
      }
    }
  }

  void review() {
    setState(() {
      batch = selected.values.toList(growable: false);
      stage = _Stage.review;
      staged = 0;
      failed = false;
      stopping = false;
    });
  }

  Future<void> download() async {
    if (stage != _Stage.review || batch.isEmpty) return;
    setState(() => stage = _Stage.downloading);
    for (final product in batch) {
      if (!mounted || stopping) break;
      try {
        await ref.read(backendProvider).execute(Operation.download, {
          'id': widget.storeId,
          'productId': product.id,
          'snapshot': widget.snapshot,
        });
      } on Object {
        // A timed-out request may still complete on the server. Never retry
        // automatically or advance to a potentially overlapping download.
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
    ref.invalidate(overviewProvider);
    if (staged > 0) ref.invalidate(gamesProvider);
    setState(() => stage = _Stage.finished);
  }

  @override
  Widget build(BuildContext context) {
    final text = t.console;
    final running = stage == _Stage.downloading;
    final submitting = stage == _Stage.submitting;
    final choosing = stage == _Stage.choose;
    final finished = stage == _Stage.finished;
    final catalog = choosing
        ? ref.watch(storeProvider(widget.storeId, page))
        : null;
    final current =
        widget.snapshot.isNotEmpty &&
        catalog?.asData?.value.field('snapshot') == widget.snapshot;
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
                  () => ref.invalidate(storeProvider(widget.storeId, page)),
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
              child: Text(finished ? text.close : text.cancel),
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

  Widget choices(Json data) {
    final text = t.console;
    final products = [
      for (final item in data.rows('items'))
        if (item.field('id').isNotEmpty && item['canDownload'] != false)
          (id: item.field('id'), title: item.field('title')),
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
        Row(
          children: [
            Expanded(child: Text(text.pageNumber(page: page))),
            IconButton(
              tooltip: text.previousPage,
              onPressed: page > 1 ? () => setState(() => page--) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: text.nextPage,
              onPressed: data['more'] == true
                  ? () => setState(() => page++)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }

  Widget summary() {
    final text = t.console;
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
                  Text(text.stagingNotice(store: widget.storeName)),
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
