import 'dart:io';

Future<void> openUrl(String url) async {
  if (!Platform.isWindows) return;
  try {
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
    return;
  } catch (_) {}
  await Process.start('cmd', ['/c', 'start', '', url], runInShell: true);
}
