import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';

class AppState extends ChangeNotifier {
  AppState(this.api);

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
      }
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

  @override
  void dispose() {
    _transferTimer?.cancel();
    _quotaTimer?.cancel();
    super.dispose();
  }
}
