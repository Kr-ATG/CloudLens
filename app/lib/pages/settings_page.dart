import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/common.dart';
import 'oauth_setup_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late String _theme;
  late int _refresh;
  late String _driveLetter;
  late bool _autoMount;
  late bool _syncEnabled;
  late String _syncDir;
  late int _syncInterval;
  late bool _notifyUpload;
  late bool _notifySound;
  late bool _launchAtStartup;
  late final TextEditingController _syncRemote;
  bool _busy = false;
  bool _menuBusy = false;
  bool _startupBusy = false;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>().settings;
    _theme = s.ui.theme;
    _refresh = s.refreshIntervalSecs;
    _driveLetter = s.mount.driveLetter;
    _autoMount = s.mount.autoMount;
    _syncEnabled = s.sync.enabled;
    _syncDir = s.sync.localDir;
    _syncInterval = s.sync.intervalSecs;
    _notifyUpload = s.ui.notifyUploadDone;
    _notifySound = s.ui.notifySound;
    _launchAtStartup = s.ui.launchAtStartup;
    _syncRemote = TextEditingController(text: s.sync.remoteFolder);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppState>().refreshSyncStatus();
      context.read<AppState>().refreshShellStatus();
      context.read<AppState>().refreshStartupStatus();
    });
  }

  @override
  void dispose() {
    _syncRemote.dispose();
    super.dispose();
  }

  Future<void> _importClient() async {
    final state = context.read<AppState>();
    try {
      final id = await state.importOAuthClientFromFile();
      if (id == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('OAuth 客户端已导入，正在重新登录…')));
      await state.startLogin();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _save() async {
    final state = context.read<AppState>();
    setState(() => _busy = true);
    try {
      state.settings.ui.theme = _theme;
      state.settings.refreshIntervalSecs = _refresh;
      state.settings.mount.driveLetter = _driveLetter;
      state.settings.mount.autoMount = _autoMount;
      state.settings.sync.enabled = _syncEnabled;
      state.settings.sync.localDir = _syncDir;
      state.settings.sync.remoteFolder = _syncRemote.text.trim().isEmpty ? 'CloudLens 同步' : _syncRemote.text.trim();
      state.settings.sync.intervalSecs = _syncInterval;
      state.settings.ui.notifyUploadDone = _notifyUpload;
      state.settings.ui.notifySound = _notifySound;
      state.settings.ui.launchAtStartup = _launchAtStartup;
      await state.saveSettings(state.settings);
      await state.refreshSyncStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('设置已保存')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSyncDir() async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择要自动同步的文件夹');
    if (dir == null) return;
    setState(() => _syncDir = dir);
  }

  Future<void> _toggleMenu(bool install) async {
    final state = context.read<AppState>();
    setState(() => _menuBusy = true);
    try {
      final status = await state.setShellMenu(install);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(status.installed || status.openInstalled ? '右键菜单已安装' : '右键菜单已移除'),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('操作失败：$e')));
    } finally {
      if (mounted) setState(() => _menuBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 54, 30, 34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('设置', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
              const Spacer(),
              FilledButton.icon(
                onPressed: _busy ? null : () => _save(),
                icon: _busy
                    ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 17),
                label: const Text('保存设置'),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    _oauthCard(context, state),
                    const SizedBox(height: 16),
                    _accountsCard(context, state),
                    const SizedBox(height: 16),
                    _syncCard(context, state),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  children: [
                    _generalCard(context, state),
                    if (!isPackagedApp) ...[
                      const SizedBox(height: 16),
                      _menuCard(context, state),
                    ],
                    const SizedBox(height: 16),
                    _aboutCard(context, state),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _oauthCard(BuildContext context, AppState state) {
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: 'Google 账号', subtitle: '点击登录会弹出 Google 登录窗口，登录后自动获取账号信息与配额'),
          const SizedBox(height: 20),
          Text(
            '不需要填写 OAuth 客户端 ID 或密钥，CloudLens 已内置登录配置。支持添加多个 Google 账号，登录后自动切换到新账号。',
            style: TextStyle(fontSize: 12.5, height: 1.6, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55)),
          ),
          const SizedBox(height: 18),
          if (state.settings.clientId.isEmpty)
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const OAuthSetupPage()),
              ),
              icon: const Icon(Icons.menu_book_outlined, size: 17),
              label: const Text('打开 OAuth 配置教程'),
            )
          else
            FilledButton.icon(
              onPressed: state.authBusy ? null : () => state.startLogin(),
              icon: const Icon(Icons.login_rounded, size: 17),
              label: Text(state.authBusy ? '等待 Google 授权…' : (state.loggedIn ? '登录另一个账号' : '登录 Google 账号')),
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _importClient,
            icon: const Icon(Icons.upload_file_outlined, size: 16),
            label: const Text('导入 client_secret.json'),
          ),
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const OAuthSetupPage()),
            ),
            icon: const Icon(Icons.menu_book_outlined, size: 16),
            label: const Text('查看 OAuth 配置教程'),
          ),
          if (state.auth?.state == 'error') ...[
            const SizedBox(height: 10),
            Text(state.auth!.message ?? '授权失败', style: const TextStyle(fontSize: 12, color: kDanger)),
          ],
        ],
      ),
    );
  }

  Widget _accountsCard(BuildContext context, AppState state) {
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '已连接账号', subtitle: '令牌保存在 Windows 凭据管理器'),
          const SizedBox(height: 16),
          if (state.accounts.isEmpty)
            Text('还没有账号，点击上方「登录 Google 账号」即可。',
                style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5)))
          else
            for (final account in state.accounts) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: account.id == state.activeAccount ? kAccent.withOpacity(0.45) : Theme.of(context).colorScheme.outline.withOpacity(0.5),
                  ),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: kAccent.withOpacity(0.15),
                      backgroundImage: account.picture != null ? NetworkImage(account.picture!) : null,
                      child: account.picture == null
                          ? Text(account.name.isNotEmpty ? account.name.characters.first.toUpperCase() : 'G',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kAccent))
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(account.name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                          Text(account.email, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
                        ],
                      ),
                    ),
                    if (account.id == state.activeAccount)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(color: kSuccess.withOpacity(0.12), borderRadius: BorderRadius.circular(5)),
                        child: const Text('当前', style: TextStyle(fontSize: 10.5, color: kSuccess)),
                      )
                    else
                      TextButton(onPressed: () => state.switchAccount(account.id), child: const Text('切换')),
                    IconButton(
                      tooltip: '移除账号',
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('移除账号'),
                            content: Text('确定移除 ${account.email} 吗？本机保存的登录凭据会被删除。'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: kDanger),
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('移除'),
                              ),
                            ],
                          ),
                        );
                        if (ok == true) await state.removeAccount(account.id);
                      },
                      icon: Icon(Icons.delete_outline, size: 17, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4)),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _generalCard(BuildContext context, AppState state) {
    final startupOn = state.startupStatus?.enabled ?? _launchAtStartup;
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '通用', subtitle: '外观、刷新频率与虚拟盘自动挂载'),
          const SizedBox(height: 20),
          _label(context, '主题'),
          DropdownButtonFormField<String>(
            initialValue: _theme,
            items: const [
              DropdownMenuItem(value: 'dark', child: Text('深色')),
              DropdownMenuItem(value: 'light', child: Text('浅色')),
              DropdownMenuItem(value: 'system', child: Text('跟随系统')),
            ],
            onChanged: (v) => setState(() => _theme = v ?? 'dark'),
          ),
          const SizedBox(height: 16),
          _label(context, '配额刷新间隔'),
          DropdownButtonFormField<int>(
            initialValue: _refresh,
            items: const [
              DropdownMenuItem(value: 60, child: Text('1 分钟')),
              DropdownMenuItem(value: 300, child: Text('5 分钟')),
              DropdownMenuItem(value: 900, child: Text('15 分钟')),
              DropdownMenuItem(value: 1800, child: Text('30 分钟')),
            ],
            onChanged: (v) => setState(() => _refresh = v ?? 300),
          ),
          const SizedBox(height: 16),
          _label(context, '默认挂载盘符'),
          DropdownButtonFormField<String>(
            initialValue: _driveLetter,
            items: const [
              'X:', 'Y:', 'Z:', 'W:', 'V:', 'U:', 'T:', 'S:'
            ].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
            onChanged: (v) => setState(() => _driveLetter = v ?? 'X:'),
          ),
          const SizedBox(height: 14),
          Text('提示：请避开 Google Drive 官方客户端占用的 G: 盘符。',
              style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
          const SizedBox(height: 16),
          _switchRow(
            context,
            '自动挂载虚拟盘',
            '启动 CloudLens 时自动挂载到上面的盘符，无需再手动点「挂载」',
            _autoMount,
            (value) => setState(() => _autoMount = value),
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: Theme.of(context).colorScheme.outline.withOpacity(0.5)),
          const SizedBox(height: 8),
          _switchRow(
            context,
            '开机自动启动',
            '登录 Windows 后在后台启动并常驻托盘（默认不显示主界面），可在「任务管理器 → 启动」里随时关闭',
            startupOn,
            _startupBusy ? (value) {} : (value) => _toggleStartup(value),
          ),
          if (state.startupStatus?.message != null)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 4),
              child: Text(
                state.startupStatus!.message!,
                style: const TextStyle(fontSize: 10.5, color: kDanger),
              ),
            ),
          _switchRow(
            context,
            '上传完成时弹出桌面通知',
            '右下角自绘小窗，点击可回到 CloudLens',
            _notifyUpload,
            (value) => setState(() => _notifyUpload = value),
          ),
          _switchRow(
            context,
            '播放提示音',
            '通知出现时播放一声轻提示',
            _notifySound,
            (value) => setState(() => _notifySound = value),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleStartup(bool value) async {
    final state = context.read<AppState>();
    setState(() {
      _startupBusy = true;
      _launchAtStartup = value;
    });
    try {
      final status = await state.setStartup(value);
      if (!mounted) return;
      setState(() => _launchAtStartup = status.enabled);
      final message = status.message;
      if (message != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _launchAtStartup = !value);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('设置开机启动失败：$e')));
    } finally {
      if (mounted) setState(() => _startupBusy = false);
    }
  }

  Widget _switchRow(BuildContext context, String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                Text(subtitle, style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.42))),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _syncCard(BuildContext context, AppState state) {
    final status = state.syncStatus;
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '自动同步到云盘', subtitle: '本地文件夹里的新增与修改会自动上传到 Google Drive'),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(child: Text('启用自动同步', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
              Switch(value: _syncEnabled, onChanged: (v) => setState(() => _syncEnabled = v)),
            ],
          ),
          const SizedBox(height: 6),
          _label(context, '本地文件夹'),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.6)),
                  ),
                  child: Text(_syncDir, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _pickSyncDir, child: const Text('选择')),
              IconButton(
                tooltip: '打开文件夹',
                onPressed: _syncDir.isEmpty ? null : () => Process.start('explorer.exe', [_syncDir]),
                icon: const Icon(Icons.folder_open_outlined, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _label(context, '云端文件夹名称'),
          TextField(
            controller: _syncRemote,
            decoration: const InputDecoration(hintText: '例如：CloudLens 同步', isDense: true),
          ),
          const SizedBox(height: 14),
          _label(context, '扫描间隔'),
          DropdownButtonFormField<int>(
            initialValue: _syncInterval,
            items: const [
              DropdownMenuItem(value: 30, child: Text('30 秒')),
              DropdownMenuItem(value: 60, child: Text('1 分钟')),
              DropdownMenuItem(value: 300, child: Text('5 分钟')),
              DropdownMenuItem(value: 900, child: Text('15 分钟')),
            ],
            onChanged: (v) => setState(() => _syncInterval = v ?? 60),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: status?.busy == true || _busy
                    ? null
                    : () async {
                        // 先保存开关与路径，否则引擎里的同步配置还是旧的。
                        await _save();
                        if (!mounted) return;
                        try {
                          await state.runSync();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('同步完成')));
                        } catch (e) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('同步失败：$e')));
                        }
                      },
                icon: const Icon(Icons.sync_rounded, size: 16),
                label: Text(status?.busy == true ? '同步中…' : '立即同步'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await state.resetSyncHistory();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已清空同步记录，下次会重新上传全部文件')));
                },
                icon: const Icon(Icons.restart_alt, size: 16),
                label: const Text('重置记录'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            status == null
                ? '同步状态未知（请先登录 Google 账号）'
                : (status.lastError != null
                    ? '上次同步：${status.uploaded} 个上传，${status.failed} 个失败 · ${status.lastError}'
                    : '上次同步：扫描 ${status.scanned} 个文件，上传 ${status.uploaded} 个，跳过 ${status.skipped} 个'),
            style: TextStyle(fontSize: 11.5, height: 1.5, color: status?.lastError != null ? kDanger : Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
          ),
        ],
      ),
    );
  }

  Widget _menuCard(BuildContext context, AppState state) {
    final menu = state.menuStatus;
    final packaged = isPackagedApp;
    final installed = packaged || (menu?.installed ?? false);
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '资源管理器右键菜单', subtitle: '在 Windows 里右键文件 / 文件夹，直接上传或设置为自动同步'),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: installed ? kSuccess : Theme.of(context).colorScheme.outline,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  packaged
                      ? 'MSIX 安装：Windows 11 新版右键菜单已启用'
                      : (installed ? '已安装到当前用户（无需管理员权限）' : '未安装'),
                  style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.35),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _menuPreview(context, Icons.cloud_upload_outlined, '上传到 CloudLens 云盘', '所有文件、文件夹、文件夹空白处'),
                const SizedBox(height: 8),
                _menuPreview(context, Icons.sync_rounded, '设置为自动同步', '把所在文件夹设为自动同步目录'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            packaged
                ? '当前是 MSIX 安装包，右键菜单由系统清单注册，会直接出现在 Windows 11 的新版菜单里（两个独立条目）。'
                : (menu?.win11Note ?? 'Windows 11 会把桌面程序的右键菜单放在「显示更多选项」里（Shift + 右键可直接展开）。'),
            style: TextStyle(fontSize: 11.5, height: 1.55, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
          ),
          if (!packaged) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _menuBusy ? null : () => _toggleMenu(true),
                  icon: const Icon(Icons.add_link, size: 16),
                  label: const Text('安装右键菜单'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _menuBusy ? null : () => _toggleMenu(false),
                  icon: const Icon(Icons.link_off, size: 16),
                  label: const Text('卸载'),
                ),
              ],
            ),
            if (menu != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                '程序：${menu.engineExe}',
                style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.35)),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _menuPreview(BuildContext context, IconData icon, String title, String subtitle) {
    return Row(
      children: [
        Icon(icon, size: 16, color: kAccent),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 12)),
              Text(subtitle, style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _aboutCard(BuildContext context, AppState state) {
    final dataDir = '${Platform.environment['APPDATA']}\\CloudLens';
    return PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '关于 CloudLens'),
          const SizedBox(height: 16),
          _row(context, '版本', '1.2.10'),
          _row(context, 'Rust 引擎', '本地 127.0.0.1'),
          _row(context, 'WinFsp', state.winfspInstalled ? '已安装' : '未安装'),
          _row(context, '当前账号', state.currentAccount?.email ?? '未登录'),
          const SizedBox(height: 14),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () => Process.start('explorer.exe', [dataDir]),
                icon: const Icon(Icons.folder_outlined, size: 16),
                label: const Text('打开数据目录'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => Process.start('notepad.exe', ['$dataDir\\engine.log']),
                icon: const Icon(Icons.receipt_long_outlined, size: 16),
                label: const Text('查看引擎日志'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      );

  Widget _row(BuildContext context, String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          Text(k, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5))),
          const Spacer(),
          Text(v, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}
