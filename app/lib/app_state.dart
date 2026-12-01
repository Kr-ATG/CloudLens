import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:window_manager/legacy.dart';

import 'api.dart';
import 'engine_manager.dart';
import 'models/office.dart';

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

  List<DocSummary> recentDocs = [];
  List<LocalDoc> localDocs = [];
  String localDocsDir = '';
  SyncStatusInfo? syncStatus;
  ShellMenuStatus? menuStatus;
  String? lastShellMessage;

  final List<String> _pendingOpens = [];
  Timer? _shellTimer;

  /// 托盘菜单触发的动作（docs / transfers）。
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
      mount = MountStatus.fromJson(await api.get('/api/mount') as Map<String, dynamic>);
      if (loggedIn) {
        await refreshQuota();
        await refreshTransfers();
        await refreshRecentDocs();
        await refreshLocalDocs();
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
    _shellTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollShell());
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
      quota = QuotaInfo.fromJson(await api.get('/api/quota') as Map<String, dynamic>);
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
      transfers = list.map((e) => TransferItem.fromJson(e as Map<String, dynamic>)).toList();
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
    final file = await FilePicker.pickFile(dialogTitle: '选择 client_secret.json');
    final path = file?.path;
    if (path == null) return null;
    final raw = await File(path).readAsString();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final config = (json['installed'] ?? json['web'] ?? json) as Map<String, dynamic>;
    final clientId = config['client_id'] as String?;
    final clientSecret = config['client_secret'] as String?;
    if (clientId == null || clientSecret == null || clientId.isEmpty || clientSecret.isEmpty) {
      throw Exception('这个 JSON 不是 Google OAuth 客户端文件（缺少 client_id / client_secret）');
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
      final status = AuthStatus.fromJson(await api.get('/api/auth/status') as Map<String, dynamic>);
      auth = status;
      if (status.state == 'success' || status.state == 'error') {
        if (status.state == 'success') {
          await refreshAccounts();
          await refreshQuota();
        }
        notifyListeners();
        return;
      }
      if (i % 5 == 0) notifyListeners();
    }
  }

  Future<void> switchAccount(String id) async {
    await api.post('/api/accounts/$id/activate', {});
    await refreshAccounts();
    await refreshQuota();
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
    mount = MountStatus.fromJson(await api.get('/api/mount') as Map<String, dynamic>);
    notifyListeners();
  }

  Future<void> startMount(String letter) async {
    settings.mount.driveLetter = letter;
    await saveSettings(settings);
    mount = MountStatus.fromJson(
        await api.post('/api/mount/start', {'drive_letter': letter}) as Map<String, dynamic>);
    notifyListeners();
  }

  Future<void> stopMount() async {
    mount = MountStatus.fromJson(await api.post('/api/mount/stop', {}) as Map<String, dynamic>);
    notifyListeners();
  }

  Future<FilesResult> listFiles({String parent = 'root', String? query, String? pageToken}) async {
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
    await api.post('/api/transfers/upload-tree', {'parent': parent, 'path': path});
    await refreshTransfers();
  }

  // -------------------------------------------------------------------------
  // Office 文档
  // -------------------------------------------------------------------------

  Future<OfficeDoc> openLocalDoc(String path) async {
    final json = await api.post('/api/office/open', {'path': path}) as Map<String, dynamic>;
    await refreshRecentDocs();
    return OfficeDoc.fromJson(json);
  }

  /// 新建 Google 原生文档（文档 / 表格 / 演示文稿），用官方网页编辑器打开。
  Future<FileItem> createGoogleDoc(String kind, String name, {String parent = 'root'}) async {
    final json = await api.post('/api/google/create', {
      'kind': kind,
      'name': name,
      'parent': parent,
    }) as Map<String, dynamic>;
    return FileItem.fromJson(json);
  }

  /// 把云端 Office 文件（或本地文件）转换成 Google 原生格式。
  Future<FileItem> convertToGoogle({String? fileId, String? path, String kind = 'doc'}) async {
    final json = await api.post('/api/google/convert', {
      'file_id': fileId,
      'path': path,
      'kind': kind,
    }) as Map<String, dynamic>;
    return FileItem.fromJson(json);
  }

  Future<OfficeDoc> openCloudDoc(FileItem file, {String parent = 'root'}) async {
    final json = await api.post('/api/office/open', {
      'file_id': file.id,
      'name': file.name,
      'parent': parent,
    }) as Map<String, dynamic>;
    await refreshRecentDocs();
    return OfficeDoc.fromJson(json);
  }

  Future<OfficeDoc> createDoc(String kind, String name, {String parent = 'root', bool upload = true}) async {
    final json = await api.post('/api/office/create', {
      'kind': kind,
      'name': name,
      'parent': parent,
      'upload': upload,
    }) as Map<String, dynamic>;
    await refreshRecentDocs();
    await refreshLocalDocs();
    return OfficeDoc.fromJson(json['doc'] as Map<String, dynamic>);
  }

  Future<DocSaveResult> saveDoc(OfficeDoc doc, {bool upload = false}) async {
    final json = await api.post('/api/office/save', {
      'doc_id': doc.docId,
      'content': doc.contentJson(),
      'upload': upload,
    }) as Map<String, dynamic>;
    await refreshRecentDocs();
    return DocSaveResult(
      doc: OfficeDoc.fromJson(json['doc'] as Map<String, dynamic>),
      uploaded: json['uploaded'] == true,
      uploadError: json['upload_error'] as String?,
    );
  }

  Future<OfficeDoc> addSlide(String docId, int after) async {
    final json = await api.post('/api/office/slides/add', {'doc_id': docId, 'after': after})
        as Map<String, dynamic>;
    return OfficeDoc.fromJson(json);
  }

  Future<OfficeDoc> deleteSlide(String docId, int index) async {
    final json = await api.post('/api/office/slides/delete', {'doc_id': docId, 'index': index})
        as Map<String, dynamic>;
    return OfficeDoc.fromJson(json);
  }

  Future<OfficeDoc> moveSlide(String docId, int from, int to) async {
    final json = await api.post('/api/office/slides/move', {'doc_id': docId, 'from': from, 'to': to})
        as Map<String, dynamic>;
    return OfficeDoc.fromJson(json);
  }

  Future<void> closeDoc(String docId) async {
    try {
      await api.post('/api/office/close', {'doc_id': docId});
    } catch (_) {}
    await refreshRecentDocs();
  }

  Future<void> refreshRecentDocs() async {
    try {
      final list = await api.get('/api/office/recent') as List<dynamic>;
      recentDocs = list.map((e) => DocSummary.fromJson(e as Map<String, dynamic>)).toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshLocalDocs() async {
    try {
      final json = await api.get('/api/office/local') as Map<String, dynamic>;
      localDocsDir = json['dir'] as String? ?? '';
      localDocs = (json['items'] as List<dynamic>? ?? [])
          .map((e) => LocalDoc.fromJson(e as Map<String, dynamic>))
          .toList();
      notifyListeners();
    } catch (_) {}
  }

  // -------------------------------------------------------------------------
  // 自动同步
  // -------------------------------------------------------------------------

  Future<SyncStatusInfo?> refreshSyncStatus() async {
    try {
      syncStatus = SyncStatusInfo.fromJson(await api.get('/api/sync/status') as Map<String, dynamic>);
      notifyListeners();
    } catch (_) {
      return null;
    }
    return syncStatus;
  }

  Future<SyncStatusInfo?> runSync() async {
    syncStatus = SyncStatusInfo.fromJson(await api.post('/api/sync/run') as Map<String, dynamic>);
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
  }

  Future<void> refreshHealth() async {
    try {
      final health = await api.get('/api/health') as Map<String, dynamic>;
      winfspInstalled = health['winfsp_installed'] ?? false;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshShellStatus() async {    try {
      final json = await api.get('/api/shell/status') as Map<String, dynamic>;
      menuStatus = ShellMenuStatus.fromJson((json['menu'] as Map<String, dynamic>?) ?? const {});
      syncStatus = SyncStatusInfo.fromJson((json['sync'] as Map<String, dynamic>?) ?? const {});
      final pending = ShellPending.fromJson((json['pending'] as Map<String, dynamic>?) ?? const {});
      if (pending.opens.isNotEmpty || pending.uploads.isNotEmpty) {
        await _handlePending(pending);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<ShellMenuStatus> setShellMenu(bool install) async {
    final json = await api.post('/api/shell/menu', {'install': install}) as Map<String, dynamic>;
    menuStatus = ShellMenuStatus.fromJson(json);
    notifyListeners();
    return menuStatus!;
  }

  Future<void> _pollShell() async {
    await _pollTray();
    if (!loggedIn) return;
    try {
      final pending = ShellPending.fromJson(await api.get('/api/shell/pending') as Map<String, dynamic>);
      if (pending.opens.isEmpty && pending.uploads.isEmpty) return;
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

  /// 真正退出：先停掉引擎（托盘图标随之消失），再销毁窗口。
  Future<void> quitApp() async {
    try {
      await windowManager.setPreventClose(false);
    } catch (_) {}
    await EngineManager.instance.shutdown();
    await windowManager.destroy();
  }

  Future<void> _handlePending(ShellPending pending) async {
    final handledOpens = <String>[];
    for (final path in pending.opens) {
      if (!_pendingOpens.contains(path)) _pendingOpens.add(path);
      handledOpens.add(path);
    }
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
        'opens': handledOpens,
        'uploads': handledUploads,
        'syncs': handledSyncs,
        'menus': <List<String>>[],
      });
    } catch (_) {}
    if (handledUploads.isNotEmpty) {
      await refreshTransfers();
    }
    if (handledOpens.isNotEmpty || handledUploads.isNotEmpty) {
      notifyListeners();
    }
  }

  /// 取出一个等待打开的本地文件路径（右键菜单「用 CloudLens 打开」）。
  String? takePendingOpen() {
    if (_pendingOpens.isEmpty) return null;
    return _pendingOpens.removeAt(0);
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

class DocSaveResult {
  DocSaveResult({required this.doc, required this.uploaded, this.uploadError});
  final OfficeDoc doc;
  final bool uploaded;
  final String? uploadError;
}
