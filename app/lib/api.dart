import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ApiClient {
  ApiClient(this.baseUrl);
  final String baseUrl;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    final resp = await http.get(_uri(path, query)).timeout(const Duration(seconds: 60));
    return _decode(resp);
  }

  Future<dynamic> post(String path, [Object? body]) async {
    final resp = await http
        .post(_uri(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body ?? {}))
        .timeout(const Duration(seconds: 120));
    return _decode(resp);
  }

  Future<dynamic> put(String path, [Object? body]) async {
    final resp = await http
        .put(_uri(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body ?? {}))
        .timeout(const Duration(seconds: 60));
    return _decode(resp);
  }

  Future<dynamic> delete(String path) async {
    final resp = await http.delete(_uri(path)).timeout(const Duration(seconds: 60));
    return _decode(resp);
  }

  dynamic _decode(http.Response resp) {
    final text = utf8.decode(resp.bodyBytes);
    dynamic data;
    try {
      data = text.isEmpty ? null : jsonDecode(text);
    } catch (_) {
      data = text;
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final message = data is Map && data['error'] != null ? data['error'].toString() : text;
      throw ApiException(message);
    }
    return data;
  }
}

class Account {
  Account({required this.id, required this.email, required this.name, this.picture});
  final String id;
  final String email;
  final String name;
  final String? picture;

  factory Account.fromJson(Map<String, dynamic> json) => Account(
        id: json['id'] ?? '',
        email: json['email'] ?? '',
        name: json['name'] ?? '',
        picture: json['picture'] as String?,
      );
}

class QuotaInfo {
  QuotaInfo({
    this.limit,
    required this.usage,
    this.usageInDrive,
    this.usageInDriveTrash,
    this.free,
    this.refreshedAt,
  });
  final int? limit;
  final int usage;
  final int? usageInDrive;
  final int? usageInDriveTrash;
  final int? free;
  final int? refreshedAt;

  double get ratio => (limit != null && limit! > 0) ? usage / limit! : 0;

  factory QuotaInfo.fromJson(Map<String, dynamic> json) => QuotaInfo(
        limit: (json['limit'] as num?)?.toInt(),
        usage: (json['usage'] as num?)?.toInt() ?? 0,
        usageInDrive: ((json['usageInDrive'] ?? json['usage_in_drive']) as num?)?.toInt(),
        usageInDriveTrash: ((json['usageInDriveTrash'] ?? json['usage_in_drive_trash']) as num?)?.toInt(),
        free: (json['free'] as num?)?.toInt(),
        refreshedAt: ((json['refreshed_at'] ?? json['refreshedAt']) as num?)?.toInt(),
      );
}

class FileItem {
  FileItem({
    required this.id,
    required this.name,
    required this.isFolder,
    required this.size,
    this.modifiedTime,
    this.mimeType,
    this.webViewLink,
  });
  final String id;
  final String name;
  final bool isFolder;
  final int size;
  final String? modifiedTime;
  final String? mimeType;
  final String? webViewLink;

  factory FileItem.fromJson(Map<String, dynamic> json) => FileItem(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        isFolder: json['is_folder'] ?? false,
        size: (json['size'] as num?)?.toInt() ?? 0,
        modifiedTime: json['modified_time'] as String?,
        mimeType: json['mime_type'] as String?,
        webViewLink: json['web_view_link'] as String?,
      );
}

class FilesResult {
  FilesResult({required this.items, this.nextPageToken});
  final List<FileItem> items;
  final String? nextPageToken;
}

class MountStatus {
  MountStatus({
    required this.running,
    this.driveLetter,
    this.account,
    this.error,
    this.totalBytes,
    this.freeBytes,
  });
  final bool running;
  final String? driveLetter;
  final String? account;
  final String? error;
  final int? totalBytes;
  final int? freeBytes;

  factory MountStatus.fromJson(Map<String, dynamic> json) => MountStatus(
        running: json['running'] ?? false,
        driveLetter: json['drive_letter'] as String?,
        account: json['account'] as String?,
        error: json['error'] as String?,
        totalBytes: (json['total_bytes'] as num?)?.toInt(),
        freeBytes: (json['free_bytes'] as num?)?.toInt(),
      );
}

class TransferItem {
  TransferItem({
    required this.id,
    required this.name,
    required this.direction,
    required this.status,
    required this.totalBytes,
    required this.doneBytes,
    required this.speedBps,
    this.error,
    this.localPath,
  });
  final String id;
  final String name;
  final String direction;
  final String status;
  final int totalBytes;
  final int doneBytes;
  final int speedBps;
  final String? error;
  final String? localPath;

  double get progress => totalBytes > 0 ? doneBytes / totalBytes : 0;

  factory TransferItem.fromJson(Map<String, dynamic> json) => TransferItem(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        direction: json['direction'] ?? '',
        status: json['status'] ?? '',
        totalBytes: (json['total_bytes'] as num?)?.toInt() ?? 0,
        doneBytes: (json['done_bytes'] as num?)?.toInt() ?? 0,
        speedBps: (json['speed_bps'] as num?)?.toInt() ?? 0,
        error: json['error'] as String?,
        localPath: json['local_path'] as String?,
      );
}

class AuthStatus {
  AuthStatus({required this.state, this.authUrl, this.account, this.message});
  final String state;
  final String? authUrl;
  final Account? account;
  final String? message;

  factory AuthStatus.fromJson(Map<String, dynamic> json) => AuthStatus(
        state: json['state'] ?? 'idle',
        authUrl: json['auth_url'] as String?,
        account: json['account'] is Map<String, dynamic>
            ? Account.fromJson(json['account'] as Map<String, dynamic>)
            : null,
        message: json['message'] as String?,
      );
}

class MountSettings {
  MountSettings({this.driveLetter = 'X:', this.autoMount = false, this.readOnly = true});
  String driveLetter;
  bool autoMount;
  bool readOnly;

  factory MountSettings.fromJson(Map<String, dynamic> json) => MountSettings(
        driveLetter: json['drive_letter'] ?? 'X:',
        autoMount: json['auto_mount'] ?? false,
        readOnly: json['read_only'] ?? true,
      );
  Map<String, dynamic> toJson() => {
        'drive_letter': driveLetter,
        'auto_mount': autoMount,
        'read_only': readOnly,
      };
}

class UiSettings {
  UiSettings({this.theme = 'system', this.language = 'zh', this.minimizeToTray = true});
  String theme;
  String language;
  bool minimizeToTray;

  factory UiSettings.fromJson(Map<String, dynamic> json) => UiSettings(
        theme: json['theme'] ?? 'system',
        language: json['language'] ?? 'zh',
        minimizeToTray: json['minimize_to_tray'] ?? true,
      );
  Map<String, dynamic> toJson() => {
        'theme': theme,
        'language': language,
        'minimize_to_tray': minimizeToTray,
      };
}

class AppSettings {
  AppSettings({
    this.clientId = '',
    this.clientSecret = '',
    this.refreshIntervalSecs = 300,
    MountSettings? mount,
    UiSettings? ui,
  })  : mount = mount ?? MountSettings(),
        ui = ui ?? UiSettings();

  String clientId;
  String clientSecret;
  int refreshIntervalSecs;
  MountSettings mount;
  UiSettings ui;

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        clientId: json['client_id'] ?? '',
        clientSecret: json['client_secret'] ?? '',
        refreshIntervalSecs: (json['refresh_interval_secs'] as num?)?.toInt() ?? 300,
        mount: MountSettings.fromJson((json['mount'] as Map<String, dynamic>?) ?? {}),
        ui: UiSettings.fromJson((json['ui'] as Map<String, dynamic>?) ?? {}),
      );
}
