import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../theme.dart';
import '../utils.dart';
import '../widgets/window_frame.dart';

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

  /// 标题栏固定使用这个颜色，和 Google 网页顶部保持同一种浅色，不做自动取色。
  static const Color _topColor = Color(0xFFF8FAFD);
  static const Color _topForeground = Color(0xFF202124);

  @override
  void initState() {
    super.initState();
    windowTopBackground.value = _topColor;
    _initEnvironment();
  }

  @override
  void dispose() {
    if (windowTopBackground.value == _topColor) {
      windowTopBackground.value = null;
    }
    super.dispose();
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
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    return WindowDragDetector(
      child: Container(
        height: 38,
        // 右侧紧贴窗口的最小化 / 最大化 / 关闭按钮，保持同一行图标的间距。
        padding: const EdgeInsets.only(left: 6, right: kWindowCaptionReservedWidth - 12),
        color: _topColor,
        child: Row(
          children: [
            _HeaderIcon(
              icon: Icons.arrow_back_rounded,
              tooltip: '返回',
              color: _topForeground,
              onTap: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 4),
            Icon(Icons.description_outlined, size: 14, color: _topForeground.withOpacity(0.55)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _topForeground),
              ),
            ),
            _HeaderIcon(icon: Icons.account_circle_outlined, tooltip: '登录 Google', color: _topForeground, onTap: _login),
            _HeaderIcon(icon: Icons.refresh_rounded, tooltip: '刷新', color: _topForeground, onTap: _reload),
            _HeaderIcon(icon: Icons.open_in_new_rounded, tooltip: '在浏览器打开', color: _topForeground, onTap: _openInBrowser),
          ],
        ),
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

/// 紧凑的 28×28 图标按钮，替代 Material 默认 48px 的 IconButton，给网页腾高度。
class _HeaderIcon extends StatefulWidget {
  const _HeaderIcon({required this.icon, required this.tooltip, required this.color, required this.onTap});

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_HeaderIcon> createState() => _HeaderIconState();
}

class _HeaderIconState extends State<_HeaderIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: widget.onTap,
          child: Container(
            width: 28,
            height: 28,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(
              color: _hover ? widget.color.withOpacity(0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(widget.icon, size: 16, color: widget.color.withOpacity(0.7)),
          ),
        ),
      ),
    );
  }
}
