import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models/office.dart';
import '../theme.dart';
import '../widgets/slides_editor.dart';
import '../widgets/sheet_editor.dart';
import '../widgets/word_editor.dart';

/// 打开文档编辑器（新建 / 本地 / 云端都走这里）。
Future<void> openDocEditor(BuildContext context, OfficeDoc doc) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => DocEditorPage(doc: doc)),
  );
}

class DocEditorPage extends StatefulWidget {
  const DocEditorPage({super.key, required this.doc});

  final OfficeDoc doc;

  @override
  State<DocEditorPage> createState() => _DocEditorPageState();
}

class _DocEditorPageState extends State<DocEditorPage> {
  late OfficeDoc _doc;
  late WordDoc? _word;
  late WorkbookModel? _sheet;
  late DeckModel? _deck;

  bool _dirty = false;
  bool _saving = false;
  bool _autoUpload = true;
  String? _status;

  @override
  void initState() {
    super.initState();
    _doc = widget.doc;
    _word = _doc.word;
    _sheet = _doc.sheet;
    _deck = _doc.deck;
    // 云端文档默认回传；本地文档在开启自动同步时也默认回传。
    _autoUpload = _doc.isCloud || context.read<AppState>().settings.sync.enabled;
  }

  OfficeDoc _snapshot() => OfficeDoc(
        docId: _doc.docId,
        kind: _doc.kind,
        name: _doc.name,
        localPath: _doc.localPath,
        fileId: _doc.fileId,
        parent: _doc.parent,
        word: _word,
        sheet: _sheet,
        deck: _deck,
        openedAt: _doc.openedAt,
        updatedAt: _doc.updatedAt,
      );

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<bool> _save({bool silent = false, bool uploadOverride = false}) async {
    if (_saving) return false;
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final state = context.read<AppState>();
      final result = await state.saveDoc(_snapshot(), upload: uploadOverride || _autoUpload);
      if (!mounted) return true;
      setState(() {
        _doc = result.doc;
        _dirty = false;
        if (result.uploaded) {
          _status = '已保存并同步到云盘';
        } else if (result.uploadError != null) {
          _status = '已保存到本地，上传失败：${result.uploadError}';
        } else {
          _status = '已保存到本地';
        }
      });
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_status!)));
      }
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _status = '保存失败：$e');
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败：$e')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _slideOperation(Future<OfficeDoc> Function(String docId) operation) async {
    final saved = await _save(silent: true);
    if (!saved) return;
    try {
      final doc = await operation(_doc.docId);
      if (!mounted) return;
      setState(() {
        _doc = doc;
        _deck = doc.deck;
        _dirty = false;
        _status = '幻灯片已更新';
      });
      if (_autoUpload) {
        // 幻灯片结构变化已经写盘，这里再同步一次云端副本。
        await _save(silent: true);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('操作失败：$e')));
    }
  }

  Future<void> _close() async {
    if (_dirty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('还有未保存的修改'),
          content: const Text('关闭前要先保存吗？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('放弃修改')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存并关闭')),
          ],
        ),
      );
      if (ok == null) return;
      if (ok) {
        final saved = await _save();
        if (!saved) return;
      }
    }
    if (!mounted) return;
    await context.read<AppState>().closeDoc(_doc.docId);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => _save(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              _header(context),
              Expanded(
                child: _body(context),
              ),
              if (_status != null)
                Container(
                  width: double.infinity,
                  color: isDark ? const Color(0xFF0A0A0A) : const Color(0xFFFAFAFA),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  child: Text(
                    _status!,
                    style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final kindLabel = switch (_doc.kind) {
      'xlsx' => 'Excel 表格',
      'pptx' => 'PPT 演示文稿',
      _ => 'Word 文档',
    };
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: _saving ? null : _close,
            icon: const Icon(Icons.arrow_back_rounded, size: 19),
          ),
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: kAccent.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
            child: Icon(_kindIcon(_doc.kind), size: 17, color: kAccent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _doc.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (_dirty) ...[
                      const SizedBox(width: 6),
                      Container(width: 6, height: 6, decoration: const BoxDecoration(color: kWarning, shape: BoxShape.circle)),
                    ],
                  ],
                ),
                Text(
                  '$kindLabel · ${_doc.isCloud ? '云端文档' : '本地文档'}${_dirty ? ' · 未保存' : ''}',
                  style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
                ),
              ],
            ),
          ),
          Row(
            children: [
              Text('保存后同步到云盘',
                  style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55))),
              Switch(
                value: _autoUpload,
                onChanged: (value) => setState(() => _autoUpload = value),
              ),
            ],
          ),
          const SizedBox(width: 6),
          OutlinedButton.icon(
            onPressed: _saving ? null : () => _save(uploadOverride: true),
            icon: const Icon(Icons.cloud_upload_outlined, size: 16),
            label: const Text('保存并同步'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _saving ? null : () => _save(),
            icon: _saving
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined, size: 16),
            label: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    switch (_doc.kind) {
      case 'xlsx':
        return SheetEditor(workbook: _sheet!, onChanged: _markDirty);
      case 'pptx':
        return SlidesEditor(
          deck: _deck!,
          onChanged: _markDirty,
          onAddSlide: (after) => _slideOperation((docId) async {
            final state = context.read<AppState>();
            final doc = await state.addSlide(docId, after);
            await state.refreshRecentDocs();
            return doc;
          }),
          onDeleteSlide: (index) => _slideOperation((docId) async {
            final state = context.read<AppState>();
            final doc = await state.deleteSlide(docId, index);
            await state.refreshRecentDocs();
            return doc;
          }),
          onMoveSlide: (from, to) => _slideOperation((docId) async {
            final state = context.read<AppState>();
            final doc = await state.moveSlide(docId, from, to);
            await state.refreshRecentDocs();
            return doc;
          }),
        );
      default:
        return WordEditor(doc: _word!, onChanged: _markDirty);
    }
  }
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
