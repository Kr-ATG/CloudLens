import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/common.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, required this.onNavigate});
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final quota = state.quota;
    final account = state.currentAccount;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(34, 54, 34, 34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '你好，${account?.name ?? '朋友'}',
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '这是你的 Google Drive 实时容量概览。',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurface
                            .withOpacity(0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _heroCard(context, state, quota),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: '总容量',
                  value: formatBytes(quota?.limit),
                  icon: Icons.storage_rounded,
                  color: kAccent,
                  caption: quota?.limit != null ? '来自 Google 账号真实配额' : '等待读取',
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatTile(
                  label: '已使用',
                  value: formatBytes(quota?.usage),
                  icon: Icons.data_usage_rounded,
                  color: kAccent2,
                  caption: quota != null
                      ? '使用率 ${(quota.ratio * 100).toStringAsFixed(1)}%'
                      : null,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatTile(
                  label: '可用空间',
                  value: formatBytes(quota?.free),
                  icon: Icons.check_circle_outline_rounded,
                  color: kSuccess,
                  caption: '上传前无需再担心本地磁盘大小',
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatTile(
                  label: '回收站占用',
                  value: formatBytes(quota?.usageInDriveTrash),
                  icon: Icons.delete_outline_rounded,
                  color: kWarning,
                  caption: '清空回收站可释放空间',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _syncCard(context, state),
          const SizedBox(height: 26),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: _breakdownCard(context, quota)),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: _quickActions(context, state)),
            ],
          ),
          const SizedBox(height: 22),
          _mountHint(context, state),
        ],
      ),
    );
  }

  Widget _syncCard(BuildContext context, AppState state) {
    final enabled = state.settings.sync.enabled;
    final status = state.syncStatus;
    final busy = status?.busy == true;
    return PanelCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: kAccent.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              enabled ? Icons.cloud_sync_rounded : Icons.cloud_off_rounded,
              size: 19,
              color: kAccent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '自动同步',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: enabled
                            ? kAccent.withOpacity(0.12)
                            : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        enabled ? (busy ? '同步中…' : '已开启') : '未开启',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: enabled
                              ? kAccent
                              : Theme.of(context).colorScheme.onSurface
                                    .withOpacity(0.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  enabled
                      ? '本地文件夹 → 云端「${state.settings.sync.remoteFolder}」'
                      : '开启后，本地新增或修改的文件会自动镜像到云端',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.45),
                  ),
                ),
              ],
            ),
          ),
          TextButton(onPressed: () => onNavigate(4), child: const Text('设置')),
          Switch(
            value: enabled,
            onChanged: (value) async {
              state.settings.sync.enabled = value;
              await state.saveSettings(state.settings);
              await state.refreshSyncStatus();
            },
          ),
        ],
      ),
    );
  }

  Widget _heroCard(BuildContext context, AppState state, QuotaInfo? quota) {
    final percent = quota == null ? 0.0 : quota.ratio.clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.all(30),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: AppPalette.heroGradient(context),
        ),
        border: Border.all(
          color: Theme.of(context).colorScheme.outline.withOpacity(0.6),
        ),
      ),
      child: Row(
        children: [
          QuotaRing(
            ratio: percent,
            size: 216,
            stroke: 19,
            center: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${(percent * 100).toStringAsFixed(1)}%',
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '已使用',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 38),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: kAccent.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'GOOGLE DRIVE',
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 0.8,
                          color: kAccent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (quota != null)
                      Text(
                        '更新于 ${_timeAgo(quota.refreshedAt)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(context).colorScheme.onSurface
                              .withOpacity(0.4),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  formatBytes(quota?.limit),
                  style: const TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1.4,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '真实账号总容量',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.5),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    _miniStat(context, '已用', formatBytes(quota?.usage)),
                    const SizedBox(width: 28),
                    _miniStat(context, '可用', formatBytes(quota?.free)),
                    const SizedBox(width: 28),
                    _miniStat(
                      context,
                      '账号',
                      state.currentAccount?.email.split('@').first ?? '—',
                    ),
                  ],
                ),
                if (quota?.limit != null && quota!.limit! > 0) ...[
                  const SizedBox(height: 22),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: percent,
                      minHeight: 8,
                      backgroundColor: Theme.of(context).colorScheme.outline
                          .withOpacity(0.35),
                      valueColor: const AlwaysStoppedAnimation(kAccent),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniStat(BuildContext context, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _breakdownCard(BuildContext context, QuotaInfo? quota) {
    final total = quota?.limit ?? 0;
    final drive = quota?.usageInDrive ?? 0;
    final trash = quota?.usageInDriveTrash ?? 0;
    final other = ((quota?.usage ?? 0) - drive - trash).clamp(0, 1 << 62);
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '容量构成', subtitle: 'Google Drive 与回收站分开计算'),
          const SizedBox(height: 24),
          _bar(context, '我的云端文件', drive, total, kAccent),
          const SizedBox(height: 16),
          _bar(context, '回收站', trash, total, kWarning),
          const SizedBox(height: 16),
          _bar(context, '其他占用', other, total, const Color(0xFF6E6E73)),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kAccent.withOpacity(0.06),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.lightbulb_outline, size: 18, color: kAccent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '资源管理器里的 475 GB 是本地磁盘容量。CloudLens 挂载的虚拟盘会直接上报这里的 ${formatBytes(quota?.limit)}。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: Theme.of(context).colorScheme.onSurface
                          .withOpacity(0.65),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar(
    BuildContext context,
    String label,
    int value,
    int total,
    Color color,
  ) {
    final ratio = total > 0 ? (value / total).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label, style: const TextStyle(fontSize: 12.5)),
            ),
            Text(
              formatBytes(value),
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 52,
              child: Text(
                '${(ratio * 100).toStringAsFixed(1)}%',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withOpacity(0.45),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 5,
            backgroundColor: Theme.of(context).colorScheme.outline
                .withOpacity(0.3),
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }

  Widget _quickActions(BuildContext context, AppState state) {
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '快速操作'),
          const SizedBox(height: 18),
          _action(
            context,
            Icons.language_rounded,
            '打开网页版',
            '在浏览器管理云端文件',
            () => openUrl('https://drive.google.com'),
          ),
          _action(
            context,
            Icons.link_rounded,
            '访问分享链接',
            '查看别人分享给你的云端文件',
            () => openUrl('https://drive.google.com/drive/shared-with-me'),
          ),
          _action(
            context,
            Icons.storage_rounded,
            state.mount.running ? '虚拟盘运行中' : '挂载虚拟盘',
            state.mount.running
                ? state.mount.driveLetter ?? ''
                : '让资源管理器显示真实容量',
            () => onNavigate(3),
          ),
          _action(
            context,
            Icons.upload_rounded,
            '上传文件',
            '选择本地文件上传到云端',
            () => onNavigate(1),
          ),
          _action(
            context,
            Icons.folder_rounded,
            '浏览文件',
            '查看目录、搜索与管理云端文件',
            () => onNavigate(1),
          ),
        ],
      ),
    );
  }

  Widget _action(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: kAccent.withOpacity(0.09),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: kAccent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurface
                          .withOpacity(0.45),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.3),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mountHint(BuildContext context, AppState state) {
    return PanelCard(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      child: Row(
        children: [
          Icon(
            state.mount.running
                ? Icons.check_circle_rounded
                : Icons.info_outline_rounded,
            size: 19,
            color: state.mount.running ? kSuccess : kAccent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              state.mount.running
                  ? '虚拟盘 ${state.mount.driveLetter} 正在运行，资源管理器现在显示的是 Google 账号的真实容量。'
                  : state.settings.mount.autoMount
                      ? '已开启自动挂载：启动 CloudLens 时会自动挂载到 ${state.settings.mount.driveLetter}；若未成功，请到「挂载」页查看原因。'
                      : '想让「此电脑」里显示 5 TB？到「挂载」页选择一个盘符即可，WinFsp 会把真实配额上报给 Windows。',
              style: TextStyle(
                fontSize: 12.5,
                color: Theme.of(context).colorScheme.onSurface
                    .withOpacity(0.65),
              ),
            ),
          ),
          if (!state.mount.running)
            TextButton(
              onPressed: () => onNavigate(3),
              child: const Text('去挂载'),
            ),
        ],
      ),
    );
  }

  String _timeAgo(int? ts) {
    if (ts == null) return '刚刚';
    final diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(ts * 1000),
    );
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    return '${diff.inHours} 小时前';
  }
}
