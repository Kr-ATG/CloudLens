import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/cloud_menu.dart';
import '../widgets/common.dart';
import '../widgets/share_dialog.dart';
import 'google_editor_page.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({super.key, this.active = true});

  /// 当前是否显示在首页的 IndexedStack 里；切回来时会自动刷新。
  final bool active;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  final List<_Crumb> _stack = [const _Crumb('我的云端硬盘', 'root')];
  final TextEditingController _search = TextEditingController();
  List<FileItem> _items = [];
  String? _nextPage;
  bool _loading = true;
  String? _error;
  FileItem? _selected;
  String? _searchQuery;

  AppState? _state;
  Timer? _autoTimer;
  Timer? _debounce;
  int _finishedTransfers = 0;

  String get _currentId => _stack.last.id;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = context.read<AppState>();
      _state = state;
      _finishedTransfers = _countFinished(state.transfers);
      state.addListener(_onStateChanged);
      _autoTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!mounted || !widget.active || _searchQuery != null) return;
        _load(silent: true);
      });
    });
  }

  @override
  void didUpdateWidget(covariant FilesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _load(silent: true);
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _debounce?.cancel();
    _state?.removeListener(_onStateChanged);
    _search.dispose();
    super.dispose();
  }

  int _countFinished(List<TransferItem> items) =>
      items.where((t) => t.status == 'done' || t.status == 'error').length;

  /// 传输完成 / 失败后自动刷新当前目录，不用再手动点刷新。
  void _onStateChanged() {
    final state = _state;
    if (state == null) return;
    final finished = _countFinished(state.transfers);
    if (finished <= _finishedTransfers) {
      _finishedTransfers = finished;
      return;
    }
    _finishedTransfers = finished;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted && _searchQuery == null) _load(silent: true);
    });
  }

  Future<void> _load({bool reset = true, bool silent = false}) async {
    final state = context.read<AppState>();
    if (reset && !silent) {
      setState(() {
        _loading = true;
        _error = null;
        _nextPage = null;
      });
    }
    try {
      final page = await state.listFiles(
        parent: _currentId,
        query: _searchQuery,
        pageToken: reset ? null : _nextPage,
      );
      if (!mounted) return;
      setState(() {
        if (reset)
          _items = page.items;
        else
          _items = [..._items, ...page.items];
        _nextPage = page.nextPageToken;
        _loading = false;
        _error = null;
        if (_selected != null) {
          final match = _items.where((e) => e.id == _selected!.id);
          if (match.isNotEmpty) _selected = match.first;
        }
      });
    } catch (e) {
      if (!mounted) return;
      if (silent) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _enter(FileItem folder) {
    setState(() {
      _stack.add(_Crumb(folder.name, folder.id));
      _searchQuery = null;
      _search.clear();
      _selected = null;
    });
    _load();
  }

  void _goTo(int index) {
    setState(() {
      while (_stack.length > index + 1) {
        _stack.removeLast();
      }
      _searchQuery = null;
      _search.clear();
      _selected = null;
    });
    _load();
  }

  Future<void> _searchNow(String value) async {
    setState(() {
      _searchQuery = value.trim().isEmpty ? null : value.trim();
      _selected = null;
    });
    await _load();
  }

  Future<void> _upload() async {
    final result = await FilePicker.pickFiles(dialogTitle: '选择要上传的文件');
    final paths = result.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;
    final state = context.read<AppState>();
    try {
      await state.uploadFiles(_currentId, paths);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已加入上传队列：${paths.length} 个文件')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('上传失败：$e')));
    }
  }

  Future<void> _uploadFolder() async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择要上传的文件夹');
    if (dir == null) return;
    final state = context.read<AppState>();
    try {
      await state.uploadTree(_currentId, dir);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已开始上传文件夹')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('上传失败：$e')));
    }
  }

  bool _isOffice(FileItem item) {
    final name = item.name.toLowerCase();
    return name.endsWith('.docx') ||
        name.endsWith('.xlsx') ||
        name.endsWith('.pptx');
  }

  bool _isGoogle(FileItem item) =>
      !item.isFolder &&
      (item.mimeType ?? '').startsWith('application/vnd.google-apps.');

  String? _googleUrl(FileItem item) {
    switch (item.mimeType ?? '') {
      case 'application/vnd.google-apps.document':
        return 'https://docs.google.com/document/d/${item.id}/edit';
      case 'application/vnd.google-apps.spreadsheet':
        return 'https://docs.google.com/spreadsheets/d/${item.id}/edit';
      case 'application/vnd.google-apps.presentation':
        return 'https://docs.google.com/presentation/d/${item.id}/edit';
    }
    return null;
  }

  Future<void> _openGoogle(FileItem item) async {
    final url = item.webViewLink ?? _googleUrl(item);
    if (url == null) return;
    await openGoogleEditor(context, url, title: item.name);
  }

  Future<void> _convertToGoogle(FileItem item) async {
    final lower = item.name.toLowerCase();
    final kind = lower.endsWith('.xlsx')
        ? 'sheet'
        : (lower.endsWith('.pptx') ? 'slides' : 'doc');
    try {
      final doc = await context.read<AppState>().convertToGoogle(
        fileId: item.id,
        kind: kind,
      );
      if (!mounted) return;
      final url = doc.webViewLink ?? _googleUrl(doc);
      if (url == null) throw Exception('Google 没有返回文档链接');
      await openGoogleEditor(context, url, title: doc.name);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('转换失败：$e')));
    }
  }

  Future<String?> _shareLink(FileItem item) async {
    final direct = item.webViewLink ?? _googleUrl(item);
    if (direct != null && direct.isNotEmpty) return direct;
    final info = await context.read<AppState>().getShareInfo(item.id);
    return info.link.isEmpty ? null : info.link;
  }

  Future<void> _copyShareLink(FileItem item) async {
    try {
      final info = await context.read<AppState>().getShareInfo(item.id);
      final link = info.link.isNotEmpty ? info.link : item.webViewLink;
      if (link == null || link.isEmpty) throw Exception('这个文件没有可用的分享链接');
      await Clipboard.setData(ClipboardData(text: link));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(info.anyone ? '分享链接已复制' : '链接已复制（仅受邀用户可访问）')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('复制分享链接失败：$e')));
    }
  }

  Future<void> _openShareLink(FileItem item) async {
    try {
      final link = await _shareLink(item);
      if (link == null) throw Exception('这个文件没有可用的分享链接');
      await openUrl(link);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('打开分享链接失败：$e')));
    }
  }

  Future<void> _newGoogleDoc(String kind) async {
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建并打开'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    try {
      final doc = await context.read<AppState>().createGoogleDoc(
        kind,
        name.trim(),
        parent: _currentId,
      );
      await _load();
      if (!mounted) return;
      final url = doc.webViewLink ?? _googleUrl(doc);
      if (url == null) throw Exception('Google 没有返回文档链接');
      await openGoogleEditor(context, url, title: doc.name);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('新建失败：$e')));
    }
  }

  Future<void> _newFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建文件夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '文件夹名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await context.read<AppState>().createFolder(_currentId, name);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('创建失败：$e')));
    }
  }

  Future<void> _download(FileItem item) async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择保存文件夹');
    if (dir == null) return;
    final path = '$dir\\${item.name}';
    try {
      await context.read<AppState>().downloadFile(item, path);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已开始下载：${item.name}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('下载失败：$e')));
    }
  }

  Future<void> _rename(FileItem item) async {
    final controller = TextEditingController(text: item.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await context.read<AppState>().renameFile(item.id, name);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('重命名失败：$e')));
    }
  }

  Future<void> _delete(FileItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移到回收站'),
        content: Text('确定要把「${item.name}」移到 Google Drive 回收站吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kDanger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await context.read<AppState>().trashFile(item.id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除失败：$e')));
    }
  }

  /// 「新建」平铺在工具栏里：文件夹 / Google 文档 / 表格 / 演示文稿，
  /// 点一下就直接进入对应的新建流程，不再先展开一个下拉菜单。
  Widget _newActions(BuildContext context) {
    final border = Theme.of(context).colorScheme.outline.withOpacity(0.9);
    final muted = Theme.of(context).colorScheme.onSurface.withOpacity(0.5);
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, size: 15, color: muted),
                const SizedBox(width: 3),
                Text(
                  '新建',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          Container(width: 1, height: 18, color: border),
          const SizedBox(width: 3),
          _HoverIconButton(
            icon: Icons.create_new_folder_outlined,
            tooltip: '新建文件夹',
            size: 32,
            onTap: _newFolder,
          ),
          Container(
            width: 1,
            height: 16,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            color: border,
          ),
          _HoverIconButton(
            icon: Icons.description_outlined,
            tooltip: '新建 Google 文档',
            size: 32,
            onTap: () => _newGoogleDoc('doc'),
          ),
          _HoverIconButton(
            icon: Icons.table_chart_outlined,
            tooltip: '新建 Google 表格',
            size: 32,
            onTap: () => _newGoogleDoc('sheet'),
          ),
          _HoverIconButton(
            icon: Icons.slideshow_outlined,
            tooltip: '新建 Google 演示文稿',
            size: 32,
            onTap: () => _newGoogleDoc('slides'),
          ),
        ],
      ),
    );
  }

  Future<void> _openFileMenu(BuildContext anchorContext, FileItem item) async {
    final value = await showCloudMenu<String>(
      context: context,
      anchorContext: anchorContext,
      items: _fileMenuItems(item),
    );
    if (value == null || !mounted) return;
    _onFileMenuSelected(item, value);
  }

  List<CloudMenuItem<String>> _fileMenuItems(FileItem item) {
    final items = <CloudMenuItem<String>>[];
    if (item.isFolder) {
      items.add(
        const CloudMenuItem(
          value: 'open',
          label: '打开',
          icon: Icons.folder_open_rounded,
        ),
      );
    }
    if (_isGoogle(item)) {
      items.add(
        const CloudMenuItem(
          value: 'google-open',
          label: '在 Google 编辑器中打开',
          icon: Icons.open_in_new_rounded,
        ),
      );
    }
    if (_isOffice(item)) {
      items.add(
        const CloudMenuItem(
          value: 'google-convert',
          label: '用 Google 文档打开（转换）',
          icon: Icons.sync_alt_rounded,
        ),
      );
    }
    if (!item.isFolder &&
        !_isOffice(item) &&
        !_isGoogle(item) &&
        item.webViewLink != null) {
      items.add(
        const CloudMenuItem(
          value: 'open',
          label: '在网页打开',
          icon: Icons.language_rounded,
        ),
      );
    }
    items.addAll(const [
      CloudMenuItem(
        value: 'share',
        label: '分享链接…',
        icon: Icons.link_rounded,
        dividerBefore: true,
      ),
      CloudMenuItem(
        value: 'copy-link',
        label: '复制分享链接',
        icon: Icons.content_copy_rounded,
      ),
    ]);
    if (item.isFolder || _isOffice(item)) {
      items.add(
        const CloudMenuItem(
          value: 'open-link',
          label: '在浏览器打开分享链接',
          icon: Icons.open_in_browser_rounded,
        ),
      );
    }
    if (!item.isFolder) {
      items.add(
        const CloudMenuItem(
          value: 'download',
          label: '下载到本地',
          icon: Icons.download_rounded,
          dividerBefore: true,
        ),
      );
    }
    items.add(
      CloudMenuItem(
        value: 'rename',
        label: '重命名',
        icon: Icons.drive_file_rename_outline_rounded,
        dividerBefore: item.isFolder,
      ),
    );
    items.add(
      const CloudMenuItem(
        value: 'delete',
        label: '移到回收站',
        icon: Icons.delete_outline_rounded,
        danger: true,
        dividerBefore: true,
      ),
    );
    return items;
  }

  void _onFileMenuSelected(FileItem item, String value) {
    switch (value) {
      case 'open':
        if (item.isFolder) {
          _enter(item);
        } else if (item.webViewLink != null) {
          openUrl(item.webViewLink!);
        }
        break;
      case 'google-open':
        _openGoogle(item);
        break;
      case 'google-convert':
        _convertToGoogle(item);
        break;
      case 'share':
        showShareDialog(context, item);
        break;
      case 'copy-link':
        _copyShareLink(item);
        break;
      case 'open-link':
        _openShareLink(item);
        break;
      case 'download':
        _download(item);
        break;
      case 'rename':
        _rename(item);
        break;
      case 'delete':
        _delete(item);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 54, 30, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '文件',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 220,
                height: 40,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _searchNow,
                  decoration: InputDecoration(
                    hintText: '搜索整个云端硬盘',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _searchQuery != null
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _search.clear();
                              _searchNow('');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _newActions(context),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _uploadFolder,
                icon: const Icon(Icons.drive_folder_upload_outlined, size: 17),
                label: const Text('上传文件夹'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _upload,
                icon: const Icon(Icons.upload_rounded, size: 17),
                label: const Text('上传'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              IconButton(
                onPressed: _stack.length > 1
                    ? () => _goTo(_stack.length - 2)
                    : null,
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                tooltip: '返回上级',
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (_searchQuery != null)
                        Text(
                          '搜索结果：$_searchQuery',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      else
                        for (var i = 0; i < _stack.length; i++) ...[
                          InkWell(
                            onTap: () => _goTo(i),
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              child: Text(
                                _stack[i].name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: i == _stack.length - 1
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: i == _stack.length - 1
                                      ? null
                                      : Theme.of(context).colorScheme.onSurface
                                            .withOpacity(0.5),
                                ),
                              ),
                            ),
                          ),
                          if (i < _stack.length - 1)
                            Icon(
                              Icons.chevron_right,
                              size: 14,
                              color: Theme.of(context).colorScheme.onSurface
                                  .withOpacity(0.3),
                            ),
                        ],
                    ],
                  ),
                ),
              ),
              Text(
                '${_items.length} 项',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withOpacity(0.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: PanelCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _tableHeader(context),
                  Divider(
                    height: 1,
                    color: Theme.of(context).colorScheme.outline
                        .withOpacity(0.5),
                  ),
                  Expanded(child: _content(context)),
                ],
              ),
            ),
          ),
          if (_selected != null) ...[
            const SizedBox(height: 10),
            _selectionBar(context, _selected!),
          ],
        ],
      ),
    );
  }

  Widget _tableHeader(BuildContext context) {
    final style = TextStyle(
      fontSize: 11.5,
      color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45),
      letterSpacing: 0.2,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 13, 20, 13),
      child: Row(
        children: [
          Expanded(flex: 6, child: Text('名称', style: style)),
          Expanded(
            flex: 2,
            child: Text('大小', style: style, textAlign: TextAlign.right),
          ),
          Expanded(
            flex: 3,
            child: Text('修改时间', style: style, textAlign: TextAlign.right),
          ),
          const SizedBox(width: 44),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    if (_loading)
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    if (_error != null) {
      return EmptyState(
        icon: Icons.error_outline_rounded,
        title: '加载失败',
        message: _error,
        action: FilledButton(onPressed: () => _load(), child: const Text('重试')),
      );
    }
    if (_items.isEmpty) {
      return EmptyState(
        icon: Icons.folder_open_rounded,
        title: _searchQuery != null ? '没有找到匹配文件' : '这里还是空的',
        message: _searchQuery != null ? '换个关键词试试。' : '上传第一个文件，或新建一个文件夹。',
        action: _searchQuery == null
            ? FilledButton.icon(
                onPressed: _upload,
                icon: const Icon(Icons.upload_rounded),
                label: const Text('上传文件'),
              )
            : null,
      );
    }
    return ListView.builder(
      itemCount: _items.length + (_nextPage != null ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Center(
              child: TextButton(
                onPressed: () {
                  _load(reset: false);
                },
                child: const Text('加载更多'),
              ),
            ),
          );
        }
        return _fileRow(context, _items[index]);
      },
    );
  }

  Widget _fileRow(BuildContext context, FileItem item) {
    final selected = _selected?.id == item.id;
    final icon = item.isFolder
        ? Icons.folder_rounded
        : _iconFor(item.mimeType, item.name);
    final color = item.isFolder ? const Color(0xFFA1A1A1) : kAccent;
    return Material(
      color: selected ? kAccent.withOpacity(0.07) : Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _selected = item),
        onDoubleTap: item.isFolder
            ? () => _enter(item)
            : (_isGoogle(item)
                  ? () => _openGoogle(item)
                  : (_isOffice(item)
                        ? () => _convertToGoogle(item)
                        : () => _download(item))),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 6,
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  item.isFolder ? '—' : formatBytes(item.size),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.55),
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  formatDate(item.modifiedTime),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurface
                        .withOpacity(0.55),
                  ),
                ),
              ),
              SizedBox(
                width: 44,
                child: Center(
                  child: Builder(
                    builder: (buttonContext) => _HoverIconButton(
                      icon: Icons.more_horiz_rounded,
                      tooltip: '更多',
                      size: 34,
                      iconSize: 18,
                      color: Theme.of(context).colorScheme.onSurface
                          .withOpacity(0.5),
                      onTap: () => _openFileMenu(buttonContext, item),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectionBar(BuildContext context, FileItem item) {
    return PanelCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: Row(
        children: [
          Icon(
            item.isFolder
                ? Icons.folder_rounded
                : Icons.insert_drive_file_outlined,
            size: 18,
            color: kAccent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          TextButton(
            onPressed: () => showShareDialog(context, item),
            child: const Text('分享'),
          ),
          if (!item.isFolder)
            TextButton(
              onPressed: () => _download(item),
              child: const Text('下载'),
            ),
          TextButton(onPressed: () => _rename(item), child: const Text('重命名')),
          TextButton(
            onPressed: () => _delete(item),
            style: TextButton.styleFrom(foregroundColor: kDanger),
            child: const Text('删除'),
          ),
          IconButton(
            onPressed: () => setState(() => _selected = null),
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(String? mime, String name) {
    if (mime == null) return Icons.insert_drive_file_outlined;
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime.startsWith('video/')) return Icons.video_file_outlined;
    if (mime.startsWith('audio/')) return Icons.audio_file_outlined;
    if (mime.contains('pdf')) return Icons.picture_as_pdf_outlined;
    if (mime.contains('zip') || mime.contains('compressed'))
      return Icons.archive_outlined;
    if (mime.contains('spreadsheet') ||
        name.endsWith('.xlsx') ||
        name.endsWith('.csv'))
      return Icons.table_chart_outlined;
    if (mime.contains('document') || name.endsWith('.docx'))
      return Icons.description_outlined;
    if (mime.contains('presentation') || name.endsWith('.pptx'))
      return Icons.slideshow_outlined;
    return Icons.insert_drive_file_outlined;
  }
}

class _Crumb {
  const _Crumb(this.name, this.id);
  final String name;
  final String id;
}

/// 工具栏 / 列表行里的轻量图标按钮：自绘悬停底色，不用 Material 的
/// IconButton 水波纹，和文件页整体的圆角、细描边风格保持一致。
class _HoverIconButton extends StatefulWidget {
  const _HoverIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 34,
    this.iconSize = 17,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  State<_HoverIconButton> createState() => _HoverIconButtonState();
}

class _HoverIconButtonState extends State<_HoverIconButton> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'hover-icon-button');
  bool _hover = false;
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color =
        widget.color ??
        Theme.of(context).colorScheme.onSurface.withOpacity(0.62);
    final highlighted = _hover || _focused;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: Focus(
        focusNode: _focusNode,
        onFocusChange: (value) => setState(() => _focused = value),
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOut,
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: highlighted
                    ? Theme.of(context).colorScheme.onSurface.withOpacity(0.08)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(widget.icon, size: widget.iconSize, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
