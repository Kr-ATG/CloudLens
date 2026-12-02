import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/common.dart';

class MountPage extends StatefulWidget {
  const MountPage({super.key});

  @override
  State<MountPage> createState() => _MountPageState();
}

class _MountPageState extends State<MountPage> {
  String _letter = 'X:';
  bool _busy = false;

  static const _letters = ['X:', 'Y:', 'Z:', 'W:', 'V:', 'U:', 'T:', 'S:'];

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>().settings.mount.driveLetter;
    if (_letters.contains(s)) _letter = s;
  }

  Future<void> _toggle(AppState state) async {
    setState(() => _busy = true);
    try {
      if (state.mount.running) {
        await state.stopMount();
      } else {
        await state.startMount(_letter);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.mount.running
                ? '虚拟盘已挂载到 ${state.mount.driveLetter}'
                : '虚拟盘已停止',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('操作失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final running = state.mount.running;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 54, 30, 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '挂载',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '把 Google Drive 变成「此电脑」里的一个磁盘，容量显示真实配额。',
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
            ),
          ),
          const SizedBox(height: 22),
          _hero(context, state, running),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: _howItWorks(context)),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: _requirements(context, state)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hero(BuildContext context, AppState state, bool running) {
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
          color: running
              ? kSuccess.withOpacity(0.35)
              : Theme.of(context).colorScheme.outline.withOpacity(0.6),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 92,
            height: 92,
            decoration: BoxDecoration(
              color: running
                  ? kSuccess.withOpacity(0.12)
                  : kAccent.withOpacity(0.1),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(
              Icons.storage_rounded,
              size: 44,
              color: running ? kSuccess : kAccent,
            ),
          ),
          const SizedBox(width: 28),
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
                        color: (running ? kSuccess : kWarning).withOpacity(
                          0.12,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        running ? '运行中' : '未挂载',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: running ? kSuccess : kWarning,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'WinFsp 虚拟盘',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).colorScheme.onSurface
                            .withOpacity(0.5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  running ? '${state.mount.driveLetter} 已就绪' : '选择一个盘符开始挂载',
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  running
                      ? '资源管理器现在会把该盘识别为 ${formatBytes(state.quota?.limit)} 的磁盘，而不是本地硬盘的 475 GB。'
                      : '挂载后，Windows 资源管理器会显示 Google 账号的真实总容量与剩余空间。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.6),
                  ),
                ),
                if (!running) ...[
                  const SizedBox(height: 8),
                  Text(
                    state.settings.mount.autoMount
                        ? '已开启自动挂载：每次启动 CloudLens 都会自动挂载到 ${state.settings.mount.driveLetter}。'
                        : '自动挂载未开启，可在「设置 → 通用」中开启。',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: state.settings.mount.autoMount
                          ? kSuccess
                          : Theme.of(context).colorScheme.onSurface.withOpacity(
                              0.45,
                            ),
                    ),
                  ),
                ],
                if (!running && state.mount.error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: kDanger.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '自动挂载失败：${state.mount.error}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: kDanger,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                if (!running)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final letter in _letters)
                        ChoiceChip(
                          label: Text(letter),
                          selected: _letter == letter,
                          onSelected: (_) => setState(() => _letter = letter),
                          labelStyle: TextStyle(
                            fontSize: 12,
                            color: _letter == letter ? Colors.white : null,
                          ),
                          selectedColor: kAccent,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withOpacity(0.4),
                          side: BorderSide(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                    ],
                  ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _toggle(state),
                      style: FilledButton.styleFrom(
                        backgroundColor: running ? kDanger : kAccent,
                      ),
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              running
                                  ? Icons.stop_rounded
                                  : Icons.play_arrow_rounded,
                              size: 19,
                            ),
                      label: Text(running ? '停止挂载' : '挂载到 $_letter'),
                    ),
                    const SizedBox(width: 12),
                    if (running)
                      OutlinedButton.icon(
                        onPressed: () =>
                            openUrl('file:///${state.mount.driveLetter}/'),
                        icon: const Icon(Icons.folder_open_rounded, size: 17),
                        label: const Text('在资源管理器打开'),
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

  Widget _howItWorks(BuildContext context) {
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: '它是怎么做到的',
            subtitle: '官方客户端不向 Windows 上报云端配额；CloudLens 自己上报',
          ),
          const SizedBox(height: 20),
          _step(
            context,
            '01',
            '读取真实配额',
            '登录后调用 Google Drive API 的 about.get，拿到 5 TB 总容量、已用与回收站占用。',
          ),
          _step(
            context,
            '02',
            '实现 WinFsp 文件系统',
            'Rust 引擎把目录与文件操作翻译成 Drive API 请求，并实现 GetVolumeInfo。',
          ),
          _step(
            context,
            '03',
            '上报给 Windows',
            'GetVolumeInfo 返回真实总容量/剩余空间，资源管理器于是显示 5 TB 而不是本地磁盘大小。',
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kWarning.withOpacity(0.07),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline, size: 18, color: kWarning),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '当前版本为只读挂载：可在资源管理器浏览、复制、打开文件；上传/删除请使用「文件」页。读取大文件会按需从云端流式拉取。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.55,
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

  Widget _step(BuildContext context, String n, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            n,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: kAccent,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(width: 14),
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
                const SizedBox(height: 3),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.55,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.55),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _requirements(BuildContext context, AppState state) {
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '运行条件'),
          const SizedBox(height: 18),
          _check(
            context,
            state.winfspInstalled,
            'WinFsp 2.x',
            state.winfspInstalled ? '已安装' : '未检测到，请安装 WinFsp',
          ),
          _check(
            context,
            state.loggedIn,
            'Google 账号',
            state.currentAccount?.email ?? '未登录',
          ),
          _check(
            context,
            state.quota?.limit != null,
            '真实配额',
            state.quota?.limit != null
                ? formatBytes(state.quota!.limit)
                : '读取中',
          ),
          _check(
            context,
            state.mount.running,
            '虚拟盘状态',
            state.mount.running ? '${state.mount.driveLetter} 运行中' : '未挂载',
          ),
          const SizedBox(height: 16),
          if (!state.winfspInstalled) ...[
            if (isStoreBuild)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Microsoft Store 版不包含 WinFsp 驱动安装包。请先从 winfsp.dev 手动安装 WinFsp，再回来挂载。',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.55),
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!isStoreBuild)
                  FilledButton.icon(
                    onPressed: () async {
                      try {
                        await state.installWinfsp();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              state.winfspInstalled
                                  ? 'WinFsp 已安装'
                                  : '安装程序已启动，请在弹出的 UAC 窗口中确认',
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('安装失败：$e')));
                      }
                    },
                    icon: const Icon(
                      Icons.download_for_offline_outlined,
                      size: 17,
                    ),
                    label: const Text('一键安装 WinFsp'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => openUrl('https://winfsp.dev/rel/'),
                  icon: const Icon(Icons.open_in_new, size: 17),
                  label: Text(isStoreBuild ? '打开 WinFsp 下载页' : '下载 WinFsp'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _check(BuildContext context, bool ok, String title, String desc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 18,
            color: ok
                ? kSuccess
                : Theme.of(context).colorScheme.onSurface.withOpacity(0.3),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  desc,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.45),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
