import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:window_manager/legacy.dart';

import 'api.dart';
import 'engine_manager.dart';

class AppState extends ChangeNotifier {
  AppState(this.api) {
    instance = this;
  }

  /// 供窗口关闭监听等非 Widget 场景读取当前设置。
  static AppState? instance;

  final ApiClient api;

  bool loading = true;
  String? fatalError;
  bool winfspInstalled = false;

  AppSettings settings = AppSettings();
  List<Account> accounts = [];
  String? activeAccount;
  QuotaInfo? quota;
  bool quotaLoading = false;
  String? quotaError;
  MountStatus mount = MountStatus(running: false);
  List<TransferItem> transfers = [];
  AuthStatus? auth;
  bool authBusy = false;

  SyncStatusInfo? syncStatus;
  ShellMenuStatus? menuStatus;
  StartupStatus? startupStatus;
  String? lastShellMessage;

  Timer? _shellTimer;

  /// 托盘菜单触发的动作（files / transfers / settings）。
  final ValueNotifier<String?> trayCommand = ValueNotifier(null);

  Timer? _transferTimer;
  Timer? _quotaTimer;

  Account? get currentAccount {
    for (final a in accounts) {
      if (a.id == activeAccount) return a;
    }
    return accounts.isEmpty ? null : accounts.first;
  }

  bool get loggedIn => accounts.isNotEmpty;

  Future<void> bootstrap() async {
    try {
      final health = await api.get('/api/health') as Map<String, dynamic>;
      winfspInstalled = health['winfsp_installed'] ?? false;
      await refreshSettings();
      await refreshAccounts();
      mount = MountStatus.fromJson(
        await api.get('/api/mount') as Map<String, dynamic>,
      );
      if (loggedIn) {
        await refreshQuota();
        await refreshTransfers();
        await refreshSyncStatus();
      }
      await refreshShellStatus();
      _startTimers();
      fatalError = null;
    } catch (e) {
      fatalError = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
    // 启动时自动挂载放到后台，不阻塞首屏。
    unawaited(autoMountIfNeeded());
  }

  void _startTimers() {
    _transferTimer?.cancel();
    _transferTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (transfers.any((t) => t.status == 'running')) {
        refreshTransfers(silent: true);
      }
    });
    _quotaTimer?.cancel();
    final secs = settings.refreshIntervalSecs.clamp(30, 3600);
    _quotaTimer = Timer.periodic(Duration(seconds: secs), (_) {
      if (loggedIn) refreshQuota(silent: true);
    });
    _shellTimer?.cancel();
    _shellTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollShell(),
    );
  }

  Future<void> refreshSettings() async {
    final json = await api.get('/api/settings') as Map<String, dynamic>;
    settings = AppSettings.fromJson(json);
    notifyListeners();
  }

  Future<void> refreshAccounts() async {
    final json = await api.get('/api/accounts') as Map<String, dynamic>;
    final list = (json['accounts'] as List<dynamic>? ?? [])
        .map((e) => Account.fromJson(e as Map<String, dynamic>))
        .toList();
    accounts = list;
    activeAccount = json['active'] as String?;
    notifyListeners();
  }

  Future<void> refreshQuota({bool silent = false}) async {
    if (!silent) {
      quotaLoading = true;
      quotaError = null;
      notifyListeners();
    }
    try {
      quota = QuotaInfo.fromJson(
        await api.get('/api/quota') as Map<String, dynamic>,
      );
      quotaError = null;
    } catch (e) {
      quotaError = e.toString();
    } finally {
      quotaLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshTransfers({bool silent = false}) async {
    try {
      final list = await api.get('/api/transfers') as List<dynamic>;
      transfers = list
          .map((e) => TransferItem.fromJson(e as Map<String, dynamic>))
          .toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> saveSettings(AppSettings next) async {
    final json = await api.put('/api/settings', {
      'client_id': next.clientId,
      'client_secret': next.clientSecret,
      'refresh_interval_secs': next.refreshIntervalSecs,
      'mount': next.mount.toJson(),
      'ui': next.ui.toJson(),
      'sync': next.sync.toJson(),
    }) as Map<String, dynamic>;
    settings = AppSettings.fromJson(json);
    _startTimers();
    notifyListeners();
  }

  Future<void> importOAuthClient(String clientId, String clientSecret) async {
    await api.post('/api/client/import', {
      'client_id': clientId,
      'client_secret': clientSecret,
    });
    await refreshSettings();
    notifyListeners();
  }

  /// 选择 Google Cloud 下载的 client_secret.json，自动导入并保存。
  Future<String?> importOAuthClientFromFile() async {
    final file = await FilePicker.pickFile(
      dialogTitle: '选择 client_secret.json',
    );
    final path = file?.path;
    if (path == null) return null;
    final raw = await File(path).readAsString();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final config =
        (json['installed'] ?? json['web'] ?? json) as Map<String, dynamic>;
    final clientId = config['client_id'] as String?;
    final clientSecret = config['client_secret'] as String?;
    if (clientId == null ||
        clientSecret == null ||
        clientId.isEmpty ||
        clientSecret.isEmpty) {
      throw Exception(
        '这个 JSON 不是 Google OAuth 客户端文件（缺少 client_id / client_secret）',
      );
    }
    await importOAuthClient(clientId, clientSecret);
    return clientId;
  }

  Future<void> startLogin() async {
    authBusy = true;
    notifyListeners();
    try {
      await api.post('/api/auth/start', {});
      await pollAuth();
    } finally {
      authBusy = false;
      notifyListeners();
    }
  }

  Future<void> pollAuth() async {
    for (var i = 0; i < 310; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final status = AuthStatus.fromJson(
        await api.get('/api/auth/status') as Map<String, dynamic>,
      );
      auth = status;
      if (status.state == 'success' || status.state == 'error') {
        if (status.state == 'success') {
          await refreshAccounts();
          await refreshQuota();
          unawaited(autoMountIfNeeded());
        }
        notifyListeners();
        return;
      }
      if (i % 5 == 0) notifyListeners();
    }
  }

  Future<void> switchAccount(String id) async {
    if (mount.running) await stopMount();
    await api.post('/api/accounts/$id/activate', {});
    await refreshAccounts();
    await refreshQuota();
    unawaited(autoMountIfNeeded());
  }

  Future<void> removeAccount(String id) async {
    await api.delete('/api/accounts/$id');
    if (mount.running) await stopMount();
    await refreshAccounts();
    if (loggedIn) {
      await refreshQuota();
    } else {
      quota = null;
    }
    notifyListeners();
  }

  Future<void> refreshMount() async {
    mount = MountStatus.fromJson(
      await api.get('/api/mount') as Map<String, dynamic>,
    );
    notifyListeners();
  }

  Future<void> startMount(String letter) async {
    settings.mount.driveLetter = letter;
    await saveSettings(settings);
    mount = MountStatus.fromJson(
      await api.post('/api/mount/start', {'drive_letter': letter})
          as Map<String, dynamic>,
    );
    notifyListeners();
  }

  /// 启动 / 登录 / 切换账号后自动挂载。失败只记录到状态里，不打断使用。
  Future<void> autoMountIfNeeded() async {
    if (mount.running || !settings.mount.autoMount) return;
    if (!loggedIn || !winfspInstalled) return;
    try {
      await startMount(settings.mount.driveLetter);
    } catch (e) {
      mount = MountStatus(running: false, error: e.toString());
      notifyListeners();
    }
  }

  Future<void> stopMount() async {
    mount = MountStatus.fromJson(
      await api.post('/api/mount/stop', {}) as Map<String, dynamic>,
    );
    notifyListeners();
  }

  Future<FilesResult> listFiles({
    String parent = 'root',
    String? query,
    String? pageToken,
  }) async {
    final params = <String, String>{'parent': parent};
    if (query != null && query.isNotEmpty) {
      params['q'] = query;
      params.remove('parent');
    }
    if (pageToken != null) params['page_token'] = pageToken;
    final json = await api.get('/api/files', params) as Map<String, dynamic>;
    return FilesResult(
      items: (json['items'] as List<dynamic>? ?? [])
          .map((e) => FileItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      nextPageToken: json['next_page_token'] as String?,
    );
  }

  Future<void> createFolder(String parent, String name) async {
    await api.post('/api/files/folder', {'parent': parent, 'name': name});
  }

  Future<void> renameFile(String id, String name) async {
    await api.post('/api/files/$id/rename', {'name': name});
  }

  Future<void> trashFile(String id) async {
    await api.post('/api/files/$id/trash', {});
  }

  Future<void> uploadFiles(String parent, List<String> paths) async {
    for (final path in paths) {
      await api.post('/api/transfers/upload', {'parent': parent, 'path': path});
    }
    await refreshTransfers();
  }

  Future<void> downloadFile(FileItem file, String path) async {
    await api.post('/api/transfers/download', {
      'file_id': file.id,
      'file_name': file.name,
      'path': path,
      'size': file.size,
    });
    await refreshTransfers();
  }

  /// 上传一个本地文件夹（或文件）到指定云端目录。
  Future<void> uploadTree(String parent, String path) async {
    await api.post('/api/transfers/upload-tree', {
      'parent': parent,
      'path': path,
    });
    await refreshTransfers();
  }

  // -------------------------------------------------------------------------
  // Google 文档
  // -------------------------------------------------------------------------

  /// 新建 Google 原生文档（文档 / 表格 / 演示文稿），用官方网页编辑器打开。
  Future<FileItem> createGoogleDoc(
    String kind,
    String name, {
    String parent = 'root',
  }) async {
    final json = await api.post('/api/google/create', {
      'kind': kind,
      'name': name,
      'parent': parent,
    }) as Map<String, dynamic>;
    return FileItem.fromJson(json);
  }

  /// 把云端 Office 文件转换成 Google 原生格式。
  Future<FileItem> convertToGoogle({
    String? fileId,
    String? path,
    String kind = 'doc',
  }) async {
    final json = await api.post('/api/google/convert', {
      'file_id': fileId,
      'path': path,
      'kind': kind,
    }) as Map<String, dynamic>;
    return FileItem.fromJson(json);
  }

  // -------------------------------------------------------------------------
  // 分享链接
  // -------------------------------------------------------------------------

  /// 读取文件 / 文件夹的分享链接与访问权限。
  Future<ShareInfo> getShareInfo(String fileId) async {
    final json =
        await api.get('/api/files/$fileId/share') as Map<String, dynamic>;
    return ShareInfo.fromJson(json);
  }

  /// 开启 / 关闭「任何拥有链接的人」访问。
  Future<ShareInfo> setShareLink(
    String fileId, {
    required bool enabled,
    String role = 'reader',
  }) async {
    final json = await api.post('/api/files/$fileId/share', {
      'enabled': enabled,
      'role': role,
    }) as Map<String, dynamic>;
    return ShareInfo.fromJson(json);
  }

  // -------------------------------------------------------------------------
  // 自动同步
  // -------------------------------------------------------------------------

  Future<SyncStatusInfo?> refreshSyncStatus() async {
    try {
      syncStatus = SyncStatusInfo.fromJson(
        await api.get('/api/sync/status') as Map<String, dynamic>,
      );
      notifyListeners();
    } catch (_) {
      return null;
    }
    return syncStatus;
  }

  Future<SyncStatusInfo?> runSync() async {
    syncStatus = SyncStatusInfo.fromJson(
      await api.post('/api/sync/run') as Map<String, dynamic>,
    );
    notifyListeners();
    return syncStatus;
  }

  Future<void> resetSyncHistory() async {
    await api.post('/api/sync/reset');
    await refreshSyncStatus();
  }

  // -------------------------------------------------------------------------
  // 资源管理器右键菜单
  // -------------------------------------------------------------------------

  /// 以管理员身份安装安装目录里的 WinFsp 驱动（MSIX / 便携版用）。
  Future<void> installWinfsp() async {
    await api.post('/api/winfsp/install');
    await Future<void>.delayed(const Duration(seconds: 3));
    await refreshHealth();
    unawaited(autoMountIfNeeded());
  }

  Future<void> refreshHealth() async {
    try {
      final health = await api.get('/api/health') as Map<String, dynamic>;
      winfspInstalled = health['winfsp_installed'] ?? false;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshShellStatus() async {
    try {
      final json = await api.get('/api/shell/status') as Map<String, dynamic>;
      menuStatus = ShellMenuStatus.fromJson(
        (json['menu'] as Map<String, dynamic>?) ?? const {},
      );
      syncStatus = SyncStatusInfo.fromJson(
        (json['sync'] as Map<String, dynamic>?) ?? const {},
      );
      final pending = ShellPending.fromJson(
        (json['pending'] as Map<String, dynamic>?) ?? const {},
      );
      if (pending.uploads.isNotEmpty) {
        await _handlePending(pending);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<ShellMenuStatus> setShellMenu(bool install) async {
    final json = await api.post('/api/shell/menu', {
      'install': install,
    }) as Map<String, dynamic>;
    menuStatus = ShellMenuStatus.fromJson(json);
    notifyListeners();
    return menuStatus!;
  }

  Future<void> refreshStartupStatus() async {
    try {
      startupStatus = StartupStatus.fromJson(
        await api.get('/api/startup') as Map<String, dynamic>,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<StartupStatus> setStartup(bool enabled) async {
    final json =
        await api.put('/api/startup', {'enabled': enabled})
            as Map<String, dynamic>;
    startupStatus = StartupStatus.fromJson(json);
    settings.ui.launchAtStartup = startupStatus!.enabled;
    notifyListeners();
    return startupStatus!;
  }

  Future<void> _pollShell() async {
    await _pollTray();
    if (!loggedIn) return;
    try {
      final pending = ShellPending.fromJson(
        await api.get('/api/shell/pending') as Map<String, dynamic>,
      );
      if (pending.uploads.isEmpty) return;
      await _handlePending(pending);
    } catch (_) {}
  }

  Future<void> _pollTray() async {
    try {
      final json = await api.get('/api/tray/poll') as Map<String, dynamic>;
      for (final action in (json['actions'] as List<dynamic>? ?? [])) {
        final name = action.toString();
        if (name == 'quit') {
          await quitApp();
          return;
        }
        if (name == 'sync_changed') {
          await refreshSettings();
          await refreshSyncStatus();
          continue;
        }
        trayCommand.value = name;
      }
    } catch (_) {}
  }

  /// 真正退出：先请求引擎优雅关闭（删除托盘图标），再销毁窗口。
  Future<void> quitApp() async {
    try {
      await windowManager.setPreventClose(false);
    } catch (_) {}
    try {
      await api.post('/api/quit', {}, const Duration(seconds: 2));
    } catch (_) {}
    // 给托盘线程一点时间执行 NIM_DELETE，避免通知区域留下幽灵图标。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await EngineManager.instance.shutdown();
    await windowManager.destroy();
  }

  Future<void> _handlePending(ShellPending pending) async {
    final handledUploads = <String>[];
    for (final path in pending.uploads) {
      handledUploads.add(path);
      try {
        await api.post('/api/shell/upload', {'path': path});
        lastShellMessage = '已开始上传：$path';
      } catch (e) {
        lastShellMessage = '上传失败：$e';
      }
    }
    final handledSyncs = <String>[];
    for (final path in pending.syncs) {
      handledSyncs.add(path);
      try {
        await api.post('/api/shell/set-sync', {'path': path});
        await refreshSettings();
        await refreshSyncStatus();
      } catch (_) {}
    }
    try {
      await api.post('/api/shell/ack', {
        'uploads': handledUploads,
        'syncs': handledSyncs,
        'menus': <List<String>>[],
      });
    } catch (_) {}
    if (handledUploads.isNotEmpty) {
      await refreshTransfers();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _transferTimer?.cancel();
    _quotaTimer?.cancel();
    _shellTimer?.cancel();
    trayCommand.dispose();
    if (identical(instance, this)) instance = null;
    super.dispose();
  }
}
