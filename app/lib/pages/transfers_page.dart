import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class TransfersPage extends StatelessWidget {
  const TransfersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final items = state.transfers;
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 54, 30, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('传输', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
              const SizedBox(width: 10),
              if (items.any((t) => t.status == 'running'))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: kSuccess.withOpacity(0.12), borderRadius: BorderRadius.circular(6)),
                  child: Text('${items.where((t) => t.status == 'running').length} 个进行中',
                      style: const TextStyle(fontSize: 11, color: kSuccess)),
                ),
              const Spacer(),
              IconButton(onPressed: () => state.refreshTransfers(), icon: const Icon(Icons.refresh_rounded, size: 20)),
              TextButton.icon(
                onPressed: () async {
                  await state.api.post('/api/transfers/clear', {});
                  await state.refreshTransfers();
                },
                icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                label: const Text('清理已完成'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: items.isEmpty
                ? PanelCard(
                    child: const EmptyState(
                      icon: Icons.swap_vert_rounded,
                      title: '还没有传输任务',
                      message: '在「文件」页上传或下载文件后，这里会显示进度、速度和结果。',
                    ),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) => _transferCard(context, items[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _transferCard(BuildContext context, TransferItem t) {
    final isUpload = t.direction == 'upload';
    final color = t.status == 'error' ? kDanger : (t.status == 'done' ? kSuccess : (isUpload ? kAccent : kAccent2));
    return PanelCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
            child: Icon(isUpload ? Icons.upload_rounded : Icons.download_rounded, size: 20, color: color),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                    _statusChip(t),
                  ],
                ),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: t.status == 'done' ? 1 : t.progress.clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: Theme.of(context).colorScheme.outline.withOpacity(0.3),
                    valueColor: AlwaysStoppedAnimation(color),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      '${formatBytes(t.doneBytes)} / ${formatBytes(t.totalBytes)}',
                      style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55)),
                    ),
                    const SizedBox(width: 12),
                    if (t.speedBps > 0 && t.status == 'running')
                      Text(formatSpeed(t.speedBps), style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
                    const Spacer(),
                    if (t.error != null)
                      Flexible(
                        child: Text(t.error!, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 11, color: kDanger)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusChip(TransferItem t) {
    final (label, color) = switch (t.status) {
      'running' => ('进行中', kAccent),
      'done' => ('已完成', kSuccess),
      'error' => ('失败', kDanger),
      _ => ('等待中', kAccent2),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(fontSize: 10.5, color: color)),
    );
  }
}
