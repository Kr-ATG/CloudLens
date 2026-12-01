import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class EngineHandle {
  EngineHandle(this.baseUrl, this.process);
  final String baseUrl;
  final Process? process;
}

class EngineManager {
  static final EngineManager instance = EngineManager._();
  EngineManager._();

  EngineHandle? _handle;

  String? get baseUrl => _handle?.baseUrl;

  /// 与 Rust 引擎保持一致：支持 CLOUDLENS_DATA_DIR 覆盖数据目录（便携 / 测试用）。
  String get _dataDir {
    final override = Platform.environment['CLOUDLENS_DATA_DIR'];
    if (override != null && override.trim().isNotEmpty) return override;
    return '${Platform.environment['APPDATA']}\\CloudLens';
  }

  Future<EngineHandle> ensureStarted() async {
    if (_handle != null) return _handle!;
    final portFile = File('$_dataDir\\engine.port');

    // Reuse an already-running engine (hot restart / dev reload).
    if (await portFile.exists()) {
      final port = int.tryParse((await portFile.readAsString()).trim());
      if (port != null) {
        try {
          final resp = await http
              .get(Uri.parse('http://127.0.0.1:$port/api/health'))
              .timeout(const Duration(milliseconds: 800));
          if (resp.statusCode == 200) {
            _handle = EngineHandle('http://127.0.0.1:$port', null);
            return _handle!;
          }
        } catch (_) {}
      }
    }

    final exe = _findEngine();
    if (exe == null) {
      throw Exception('找不到 cloudlens-engine.exe，请先运行 scripts/build.ps1 编译 Rust 引擎。');
    }
    try {
      await portFile.delete();
    } catch (_) {}

    final process = await Process.start(exe, ['--port', '47653', '--tray']);
    process.stdout.listen((_) {});
    process.stderr.listen((_) {});

    for (var i = 0; i < 80; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!await portFile.exists()) continue;
      final port = int.tryParse((await portFile.readAsString()).trim());
      if (port == null) continue;
      try {
        final resp = await http
            .get(Uri.parse('http://127.0.0.1:$port/api/health'))
            .timeout(const Duration(milliseconds: 800));
        if (resp.statusCode == 200) {
          _handle = EngineHandle('http://127.0.0.1:$port', process);
          return _handle!;
        }
      } catch (_) {}
    }
    process.kill();
    throw Exception('引擎启动超时，请查看 %APPDATA%\\CloudLens\\engine.log');
  }

  String? _findEngine() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundled = '$exeDir\\cloudlens-engine.exe';
    if (File(bundled).existsSync()) return bundled;

    final cwd = Directory.current.path;
    final candidates = [
      '$cwd\\engine\\target\\debug\\cloudlens-engine.exe',
      '$cwd\\..\\engine\\target\\debug\\cloudlens-engine.exe',
      '$cwd\\engine\\target\\release\\cloudlens-engine.exe',
      '$cwd\\..\\engine\\target\\release\\cloudlens-engine.exe',
      '$cwd\\cloudlens-engine.exe',
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  Future<void> shutdown() async {
    _handle?.process?.kill();
    _handle = null;
  }
}

String prettyJson(Object? value) => const JsonEncoder.withIndent('  ').convert(value);
