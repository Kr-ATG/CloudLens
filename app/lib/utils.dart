import 'dart:io';

Future<void> openUrl(String url) async {
  if (!Platform.isWindows) return;
  try {
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
    return;
  } catch (_) {}
  await Process.start('cmd', ['/c', 'start', '', url], runInShell: true);
}

/// 是否是 MSIX 安装（打包目录里有 package.marker）。
/// MSIX 由清单注册 Win11 新版右键菜单，不再需要应用内写 HKCU。
bool get isPackagedApp {
  try {
    final dir = File(Platform.resolvedExecutable).parent.path;
    return File('$dir\\package.marker').existsSync();
  } catch (_) {
    return false;
  }
}
/// 是否是 Microsoft Store 版（安装目录里有 store.marker）。
/// Store 政策不允许自带/自动安装 WinFsp 内核驱动，Store 版只显示手动安装说明。
bool get isStoreBuild {
  try {
    final dir = File(Platform.resolvedExecutable).parent.path;
    return File('$dir\\store.marker').existsSync();
  } catch (_) {
    return false;
  }
}