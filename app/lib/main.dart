import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/legacy.dart';

import 'api.dart';
import 'app_state.dart';
import 'engine_manager.dart';
import 'pages/home_page.dart';
import 'pages/oauth_setup_page.dart';
import 'pages/onboarding_page.dart';
import 'theme.dart';
import 'widgets/window_frame.dart';

Future<void> main(List<String> args) async {
  // 开机自启：只常驻托盘，不弹主界面。由 MSIX StartupTask 的
  // uap10:Parameters 或便携版 HKCU Run 的 --autostart 传入。
  final autostart = args.contains('--autostart');
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  const windowOptions = WindowOptions(
    size: Size(1280, 820),
    minimumSize: Size(1040, 680),
    center: true,
    titleBarStyle: TitleBarStyle.hidden,
  );
  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    if (!autostart) {
      await windowManager.show();
      await windowManager.focus();
    }
  });
  // 关闭按钮默认隐藏到托盘，真正退出走托盘菜单。
  await windowManager.setPreventClose(true);
  windowManager.addListener(_WindowCloseListener());
  String? error;
  try {
    await EngineManager.instance.ensureStarted();
  } catch (e) {
    error = e.toString();
    // 后台自启时如果引擎起不来，必须把窗口显示出来，否则用户完全不知道
    // CloudLens 已经启动失败。
    if (autostart) {
      await windowManager.show();
      await windowManager.focus();
    }
  }
  runApp(CloudLensApp(startupError: error));
}

/// 点关闭时：开启「最小化到托盘」就隐藏窗口，否则彻底退出。
class _WindowCloseListener extends WindowListener {
  @override
  void onWindowClose() async {
    final minimize = AppState.instance?.settings.ui.minimizeToTray ?? true;
    if (minimize) {
      await windowManager.hide();
      return;
    }
    final state = AppState.instance;
    if (state != null) {
      await state.quitApp();
      return;
    }
    await windowManager.setPreventClose(false);
    await EngineManager.instance.shutdown();
    await windowManager.destroy();
  }
}

class CloudLensApp extends StatelessWidget {
  const CloudLensApp({super.key, this.startupError});
  final String? startupError;

  @override
  Widget build(BuildContext context) {
    final baseUrl = EngineManager.instance.baseUrl ?? 'http://127.0.0.1:47653';
    return ChangeNotifierProvider(
      create: (_) => AppState(ApiClient(baseUrl))..bootstrap(),
      child: Consumer<AppState>(
        builder: (context, state, _) {
          final themeMode = switch (state.settings.ui.theme) {
            'light' => ThemeMode.light,
            'system' => ThemeMode.system,
            _ => ThemeMode.dark,
          };
          return MaterialApp(
            title: 'CloudLens 云镜',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: themeMode,
            builder: (context, child) => WindowFrame(child: child ?? const SizedBox.shrink()),
            home: startupError != null
                ? _StartupError(message: startupError!)
                : state.loading
                    ? const _Splash()
                    : (state.loggedIn
                        ? const HomePage()
                        : (state.settings.clientId.isEmpty ? const OAuthSetupPage() : const OnboardingPage())),
          );
        },
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(colors: [kAccent, kAccent2]),
                boxShadow: [BoxShadow(color: kAccent.withOpacity(0.35), blurRadius: 28, offset: const Offset(0, 10))],
              ),
              child: const Icon(Icons.cloud_outlined, color: Colors.white, size: 34),
            ),
            const SizedBox(height: 20),
            const Text('CloudLens 云镜', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
            const SizedBox(height: 10),
            SizedBox(
              width: 160,
              child: LinearProgressIndicator(
                minHeight: 3,
                backgroundColor: Theme.of(context).colorScheme.outline.withOpacity(0.3),
                valueColor: const AlwaysStoppedAnimation(kAccent),
              ),
            ),
            const SizedBox(height: 10),
            Text('正在启动本地引擎…', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
          ],
        ),
      ),
    );
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline_rounded, size: 40, color: kDanger),
                const SizedBox(height: 16),
                const Text('本地引擎启动失败', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                SelectableText(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6))),
                const SizedBox(height: 18),
                Text('请先运行 scripts/build.ps1 编译 Rust 引擎，或确认 cloudlens-engine.exe 与主程序在同一目录。',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
