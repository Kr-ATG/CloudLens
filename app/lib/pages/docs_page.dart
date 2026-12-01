import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../models/office.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/common.dart';
import 'doc_editor_page.dart';
import 'google_editor_page.dart';

class DocsPage extends StatefulWidget {
  const DocsPage({super.key});

  @override
  State<DocsPage> createState() => _DocsPageState();
}

class _DocsPageState extends State<DocsPage> {
  String? _creating;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppState>();
      state.refreshRecentDocs();
      state.refreshLocalDocs();
    });
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final state = context.read<AppState>();
    await state.refreshRecentDocs();
    await state.refreshLocalDocs();
  }

  Future<void> _open(OfficeDoc doc) async {
    await openDocEditor(context, doc);
    if (!mounted) return;
    await _refresh();
  }

  Future<void> _pickLocal() async {
    final result = await FilePicker.pickFiles(
      dialogTitle: '打开 Office 文档',
      allowedExtensions: const ['docx', 'xlsx', 'pptx'],
      type: FileType.custom,
    );
    final path = result.isEmpty ? null : result.first.path;
    if (path == null) return;
    final state = context.read<AppState>();
    try {
      final doc = await state.openLocalDoc(path);
      if (!mounted) return;
      await _open(doc);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('打开失败：$e')));
    }
  }

  Future<void> _openLocal(LocalDoc doc) async {
    final state = context.read<AppState>();
    try {
      final opened = await state.openLocalDoc(doc.path);
      if (!mounted) return;
      await _open(opened);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('打开失败：$e')));
    }
  }

  Future<void> _create(String kind) async {
    final defaultName = switch (kind) {
      'xlsx' => '未命名表格',
      'pptx' => '未命名演示文稿',
      _ => '未命名文档',
    };
    final controller = TextEditingController(text: defaultName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建文档'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '文件名（不用写扩展名）'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('创建并打开')),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    setState(() => _creating = kind);
    final state = context.read<AppState>();
    try {
      final doc = await state.createDoc(kind, name.trim());
      if (!mounted) return;
      await _open(doc);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('新建失败：$e')));
    } finally {
      if (mounted) setState(() => _creating = null);
    }
  }

  Future<void> _createGoogle(String kind) async {
    final defaultName = switch (kind) {
      'sheet' => '未命名表格',
      'slides' => '未命名演示文稿',
      _ => '未命名文档',
    };
    final controller = TextEditingController(text: defaultName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建 Google 文档'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '文件名'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('创建并打开')),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    setState(() => _creating = kind);
    final state = context.read<AppState>();
    try {
      final doc = await state.createGoogleDoc(kind, name.trim());
      if (!mounted) return;
      final url = doc.webViewLink ?? _googleUrl(doc);
      if (url == null) throw Exception('Google 没有返回文档链接');
      await openGoogleEditor(context, url, title: doc.name);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('新建失败：$e')));
    } finally {
      if (mounted) setState(() => _creating = null);
    }
  }

  String? _googleUrl(FileItem doc) {
    switch (doc.mimeType) {
      case 'application/vnd.google-apps.document':
        return 'https://docs.google.com/document/d/${doc.id}/edit';
      case 'application/vnd.google-apps.spreadsheet':
        return 'https://docs.google.com/spreadsheets/d/${doc.id}/edit';
      case 'application/vnd.google-apps.presentation':
        return 'https://docs.google.com/presentation/d/${doc.id}/edit';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 54, 30, 34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('文档', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
              const SizedBox(width: 12),
              Text(
                'Google 官方编辑器（含 Gemini）+ 本地 Office 编辑',
                style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                tooltip: '新建本地 Office 文档',
                onSelected: _create,
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'docx', child: Text('本地 Word 文档')),
                  PopupMenuItem(value: 'xlsx', child: Text('本地 Excel 表格')),
                  PopupMenuItem(value: 'pptx', child: Text('本地 PPT 演示文稿')),
                ],
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.9)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.laptop_windows_outlined, size: 16),
                      SizedBox(width: 6),
                      Text('本地 Office', style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _pickLocal,
                icon: const Icon(Icons.folder_open_outlined, size: 16),
                label: const Text('打开本地文件'),
              ),
            ],
          ),
          const SizedBox(height: 22),
          if (!isPackagedApp && state.menuStatus?.installed != true) ...[
            _menuBanner(context, state),
            const SizedBox(height: 16),
          ],
          Row(
            children: [
              Expanded(child: _createCard(context, 'doc', 'Google 文档', '官方编辑器 · Gemini AI', Icons.description_outlined)),
              const SizedBox(width: 14),
              Expanded(child: _createCard(context, 'sheet', 'Google 表格', '官方编辑器 · Gemini AI', Icons.table_chart_outlined)),
              const SizedBox(width: 14),
              Expanded(child: _createCard(context, 'slides', 'Google 演示文稿', '官方编辑器 · Gemini AI', Icons.slideshow_outlined)),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: PanelCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionHeader(
                        title: '最近编辑',
                        subtitle: state.recentDocs.isEmpty ? '还没有打开过文档' : '${state.recentDocs.length} 个文档',
                      ),
                      const SizedBox(height: 16),
                      if (state.recentDocs.isEmpty)
                        _emptyHint(context, '点击上方卡片新建，或在「文件」页双击 Office 文档直接编辑。')
                      else
                        for (final doc in state.recentDocs.take(12)) _recentRow(context, doc),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: Column(
                  children: [
                    PanelCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SectionHeader(title: '本地文档文件夹', subtitle: '新建的文档默认保存在这里'),
                          const SizedBox(height: 12),
                          SelectableText(
                            state.localDocsDir.isEmpty ? '%USERPROFILE%\\CloudLens\\文档' : state.localDocsDir,
                            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
                          ),
                          const SizedBox(height: 14),
                          if (state.localDocs.isEmpty)
                            _emptyHint(context, '这个文件夹里还没有 Office 文档。')
                          else
                            for (final doc in state.localDocs.take(8)) _localRow(context, doc),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    PanelCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SectionHeader(title: '云端文档'),
                          const SizedBox(height: 12),
                          Text(
                            '在「文件」页双击 .docx / .xlsx / .pptx 即可直接打开编辑，保存时自动上传回云端。'
                            '也可以在资源管理器里右键任意 Office 文件，选择「用 CloudLens 打开并编辑」。',
                            style: TextStyle(fontSize: 12.5, height: 1.7, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55)),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Icon(Icons.sync_rounded, size: 15, color: kAccent),
                              const SizedBox(width: 6),
                              Text(
                                state.settings.sync.enabled ? '自动同步已开启：${state.settings.sync.remoteFolder}' : '自动同步未开启（可在设置里打开）',
                                style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _menuBanner(BuildContext context, AppState state) {
    return PanelCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: kAccent.withOpacity(0.12), borderRadius: BorderRadius.circular(9)),
            child: Icon(Icons.mouse_outlined, size: 18, color: kAccent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('开启 Windows 右键菜单', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  '右键任意文件或文件夹，选择「上传到 CloudLens 云盘」或「设置为自动同步」。',
                  style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: () async {
              try {
                await state.setShellMenu(true);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('右键菜单已安装')));
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('安装失败：$e')));
              }
            },
            child: const Text('立即开启'),
          ),
        ],
      ),
    );
  }

  Widget _createCard(BuildContext context, String kind, String title, String subtitle, IconData icon) {
    final busy = _creating == kind;
    return PanelCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: busy ? null : () => _createGoogle(kind),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: kAccent.withOpacity(0.12), borderRadius: BorderRadius.circular(12)),
                child: busy
                    ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(icon, size: 21, color: kAccent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('新建$title', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
                  ],
                ),
              ),
              Icon(Icons.add_circle_outline, size: 19, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.3)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recentRow(BuildContext context, DocSummary doc) {
    return InkWell(
      onTap: () async {
        final state = context.read<AppState>();
        try {
          final opened = await state.openLocalDoc(doc.localPath);
          if (!mounted) return;
          await _open(opened);
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('打开失败：$e')));
        }
      },
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            Icon(_kindIcon(doc.kind), size: 18, color: kAccent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(doc.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
            ),
            if (doc.fileId != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(color: kAccent.withOpacity(0.1), borderRadius: BorderRadius.circular(4)),
                child: const Text('云端', style: TextStyle(fontSize: 10, color: kAccent)),
              ),
            Text(
              _kindLabel(doc.kind),
              style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4)),
            ),
            const SizedBox(width: 10),
            Icon(Icons.chevron_right, size: 16, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.3)),
          ],
        ),
      ),
    );
  }

  Widget _localRow(BuildContext context, LocalDoc doc) {
    return InkWell(
      onTap: () => _openLocal(doc),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
        child: Row(
          children: [
            Icon(_kindIcon(doc.kind), size: 15, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(doc.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
            ),
            Text(formatBytes(doc.size), style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4))),
            const SizedBox(width: 8),
            IconButton(
              tooltip: '上传到云盘',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                final state = context.read<AppState>();
                try {
                  await state.uploadTree('root', doc.path);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已加入上传队列：${doc.name}')));
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('上传失败：$e')));
                }
              },
              icon: const Icon(Icons.cloud_upload_outlined, size: 15),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyHint(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(text, style: TextStyle(fontSize: 12, height: 1.6, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.42))),
    );
  }

  IconData _kindIcon(String kind) {
    switch (kind) {
      case 'xlsx':
        return Icons.table_chart_outlined;
      case 'pptx':
        return Icons.slideshow_outlined;
      default:
        return Icons.description_outlined;
    }
  }

  String _kindLabel(String kind) {
    switch (kind) {
      case 'xlsx':
        return 'Excel';
      case 'pptx':
        return 'PPT';
      default:
        return 'Word';
    }
  }
}
