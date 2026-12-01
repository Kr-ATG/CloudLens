import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../theme.dart';
import '../utils.dart';

/// 用 WebView2 内嵌 Google 官方编辑器（Docs / Sheets / Slides，自带 Gemini）。
Future<void> openGoogleEditor(BuildContext context, String url, {String title = 'Google 文档'}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => GoogleEditorPage(url: url, title: title)),
  );
}

class GoogleEditorPage extends StatefulWidget {
  const GoogleEditorPage({super.key, required this.url, this.title = 'Google 文档'});

  final String url;
  final String title;

  @override
  State<GoogleEditorPage> createState() => _GoogleEditorPageState();
}

class _GoogleEditorPageState extends State<GoogleEditorPage> {
  WebViewEnvironment? _environment;
  InAppWebViewController? _controller;
  bool _loading = true;
  String? _error;
  bool _showLoginHint = true;

  @override
  void initState() {
    super.initState();
    _initEnvironment();
  }

  Future<void> _initEnvironment() async {
    try {
      // 必须放在可写目录：MSIX 的安装目录（WindowsApps）是只读的。
      final dataDir = '${Platform.environment['APPDATA']}\\CloudLens\\WebView2';
      await Directory(dataDir).create(recursive: true);
      final environment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(userDataFolder: dataDir),
      );
      if (!mounted) return;
      setState(() => _environment = environment);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'WebView2 初始化失败：$e');
    }
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    await _controller?.reload();
  }

  Future<void> _openInBrowser() async {
    await openUrl(widget.url);
  }

  Future<void> _login() async {
    await _controller?.loadUrl(urlRequest: URLRequest(url: WebUri('https://accounts.google.com/')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          _header(context),
          if (_showLoginHint) _loginHint(context),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 19),
          ),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: kAccent.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
            child: Icon(Icons.description_outlined, size: 16, color: kAccent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                Text(
                  'Google 官方编辑器 · 含 Gemini AI',
                  style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: _login,
            icon: const Icon(Icons.account_circle_outlined, size: 16),
            label: const Text('登录 Google'),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded, size: 19),
          ),
          TextButton.icon(
            onPressed: _openInBrowser,
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('浏览器打开'),
          ),
        ],
      ),
    );
  }

  Widget _loginHint(BuildContext context) {
    return Container(
      width: double.infinity,
      color: kAccent.withOpacity(0.08),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 15, color: kAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '首次使用需要在这里登录 Google（与 CloudLens 的 OAuth 是两套会话）。登录后文档会直接打开，Gemini 在页面右上角。',
              style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6)),
            ),
          ),
          IconButton(
            tooltip: '知道了',
            onPressed: () => setState(() => _showLoginHint = false),
            icon: const Icon(Icons.close, size: 15),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 38, color: kDanger),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(onPressed: _openInBrowser, icon: const Icon(Icons.open_in_new, size: 16), label: const Text('在浏览器打开')),
                  OutlinedButton.icon(
                    onPressed: () {
                      setState(() => _error = null);
                      _initEnvironment();
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重试'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (_environment == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Stack(
      children: [
        InAppWebView(
          webViewEnvironment: _environment,
          initialUrlRequest: URLRequest(url: WebUri(widget.url)),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            thirdPartyCookiesEnabled: true,
            supportZoom: true,
            isInspectable: true,
          ),
          onWebViewCreated: (controller) => _controller = controller,
          onLoadStart: (controller, url) {
            if (mounted) setState(() => _loading = true);
          },
          onLoadStop: (controller, url) {
            if (mounted) setState(() => _loading = false);
          },
          onReceivedError: (controller, request, error) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _error = '加载失败：${error.description}';
            });
          },
        ),
        if (_loading)
          const Center(
            child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.4)),
          ),
      ],
    );
  }
}
