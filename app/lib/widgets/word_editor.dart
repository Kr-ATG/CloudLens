import 'package:flutter/material.dart';

import '../models/office.dart';
import '../theme.dart';

/// Word 文档编辑器：按「段落 / 表格」块编辑，支持标题、列表、对齐、加粗等。
class WordEditor extends StatefulWidget {
  const WordEditor({super.key, required this.doc, required this.onChanged});

  final WordDoc doc;
  final VoidCallback onChanged;

  @override
  State<WordEditor> createState() => _WordEditorState();
}

class _WordEditorState extends State<WordEditor> {
  WordBlock? _focused;

  WordParagraph? get _focusedParagraph => _focused?.paragraph;

  void _touch() {
    setState(() {});
    widget.onChanged();
  }

  void _addParagraph({String style = '', int? at}) {
    final block = WordBlock.paragraph(WordParagraph(style: style, runs: [WordRun(text: '')]));
    setState(() {
      final index = at ?? widget.doc.blocks.length;
      widget.doc.blocks.insert(index.clamp(0, widget.doc.blocks.length), block);
      _focused = block;
    });
    widget.onChanged();
  }

  void _addTable({int? at}) {
    final block = WordBlock.table(WordTable(rows: [
      ['列 1', '列 2', '列 3'],
      ['', '', ''],
      ['', '', ''],
    ]));
    setState(() {
      final index = at ?? widget.doc.blocks.length;
      widget.doc.blocks.insert(index.clamp(0, widget.doc.blocks.length), block);
    });
    widget.onChanged();
  }

  void _removeBlock(WordBlock block) {
    setState(() {
      widget.doc.blocks.remove(block);
      if (_focused == block) _focused = null;
    });
    widget.onChanged();
  }

  void _moveBlock(WordBlock block, int delta) {
    final index = widget.doc.blocks.indexOf(block);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= widget.doc.blocks.length) return;
    setState(() {
      widget.doc.blocks.removeAt(index);
      widget.doc.blocks.insert(target, block);
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageColor = isDark ? const Color(0xFF0D0D0D) : Colors.white;
    return Column(
      children: [
        _toolbar(context),
        Expanded(
          child: Container(
            color: isDark ? const Color(0xFF050505) : const Color(0xFFF3F3F3),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 20),
              child: Center(
                child: Container(
                  width: 780,
                  constraints: const BoxConstraints(minHeight: 900),
                  padding: const EdgeInsets.fromLTRB(64, 56, 64, 72),
                  decoration: BoxDecoration(
                    color: pageColor,
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(isDark ? 0.5 : 0.08),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final block in widget.doc.blocks) _blockView(context, block),
                      const SizedBox(height: 26),
                      _addBar(context),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _blockView(BuildContext context, WordBlock block) {
    final index = widget.doc.blocks.indexOf(block);
    final isFocused = _focused == block;
    return MouseRegion(
      onEnter: (_) => setState(() {}),
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: isFocused ? kAccent.withOpacity(0.5) : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        padding: const EdgeInsets.only(left: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: block.isParagraph
                  ? _ParagraphTile(
                      key: ObjectKey(block),
                      paragraph: block.paragraph!,
                      focused: isFocused,
                      onFocus: () => setState(() => _focused = block),
                      onChanged: _touch,
                    )
                  : _TableTile(
                      key: ObjectKey(block),
                      table: block.table!,
                      onChanged: _touch,
                    ),
            ),
            _blockMenu(context, block, index),
          ],
        ),
      ),
    );
  }

  Widget _blockMenu(BuildContext context, WordBlock block, int index) {
    final color = Theme.of(context).colorScheme.onSurface.withOpacity(0.28);
    return SizedBox(
      width: 28,
      child: PopupMenuButton<String>(
        tooltip: '段落操作',
        icon: Icon(Icons.more_vert, size: 16, color: color),
        padding: EdgeInsets.zero,
        splashRadius: 14,
        onSelected: (value) {
          switch (value) {
            case 'up':
              _moveBlock(block, -1);
              break;
            case 'down':
              _moveBlock(block, 1);
              break;
            case 'delete':
              _removeBlock(block);
              break;
            case 'after-p':
              _addParagraph(at: index + 1);
              break;
            case 'after-table':
              _addTable(at: index + 1);
              break;
          }
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'up', child: Text('上移')),
          PopupMenuItem(value: 'down', child: Text('下移')),
          PopupMenuItem(value: 'after-p', child: Text('在下方插入段落')),
          PopupMenuItem(value: 'after-table', child: Text('在下方插入表格')),
          PopupMenuDivider(),
          PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      ),
    );
  }

  Widget _addBar(BuildContext context) {
    final style = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45));
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('添加：', style: style),
        _chip(context, '正文', () => _addParagraph()),
        _chip(context, '标题', () => _addParagraph(style: 'Heading1')),
        _chip(context, '二级标题', () => _addParagraph(style: 'Heading2')),
        _chip(context, '项目符号', () => _addParagraph(style: 'ListBullet')),
        _chip(context, '编号', () => _addParagraph(style: 'ListNumber')),
        _chip(context, '引用', () => _addParagraph(style: 'Quote')),
        _chip(context, '表格', () => _addTable()),
      ],
    );
  }

  Widget _chip(BuildContext context, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.7)),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 工具栏
  // -------------------------------------------------------------------------

  Widget _toolbar(BuildContext context) {
    final para = _focusedParagraph;
    final enabled = para != null;
    final firstRun = (para != null && para.runs.isNotEmpty) ? para.runs.first : null;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0A0A0A) : const Color(0xFFFAFAFA),
        border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          _toolbarLabel(context, enabled ? '段落样式' : '点击正文开始编辑'),
          const SizedBox(width: 8),
          SizedBox(
            width: 128,
            height: 34,
            child: DropdownButtonFormField<String>(
              key: ValueKey('style-${para?.style ?? ''}'),
              initialValue: _styleValue(para?.style ?? ''),
              isExpanded: true,
              isDense: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
              items: const [
                DropdownMenuItem(value: '', child: Text('正文', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'Title', child: Text('标题', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'Heading1', child: Text('标题 1', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'Heading2', child: Text('标题 2', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'Heading3', child: Text('标题 3', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'Quote', child: Text('引用', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'ListBullet', child: Text('项目符号', style: TextStyle(fontSize: 12.5))),
                DropdownMenuItem(value: 'ListNumber', child: Text('编号列表', style: TextStyle(fontSize: 12.5))),
              ],
              onChanged: enabled
                  ? (value) {
                      setState(() => para.style = value ?? '');
                      widget.onChanged();
                    }
                  : null,
            ),
          ),
          const SizedBox(width: 10),
          _toggle(context, Icons.format_bold, '加粗', firstRun?.bold ?? false, enabled ? () {
            final next = !(firstRun?.bold ?? false);
            para.applyFormat(bold: next);
            _touch();
          } : null),
          _toggle(context, Icons.format_italic, '斜体', firstRun?.italic ?? false, enabled ? () {
            final next = !(firstRun?.italic ?? false);
            para.applyFormat(italic: next);
            _touch();
          } : null),
          _toggle(context, Icons.format_underlined, '下划线', firstRun?.underline ?? false, enabled ? () {
            final next = !(firstRun?.underline ?? false);
            para.applyFormat(underline: next);
            _touch();
          } : null),
          const SizedBox(width: 6),
          _divider(context),
          const SizedBox(width: 6),
          _toggle(context, Icons.format_align_left, '左对齐', (para?.align ?? '') == 'left' || (para?.align ?? '') == '',
              enabled ? () {
            para.align = 'left';
            _touch();
          } : null),
          _toggle(context, Icons.format_align_center, '居中', (para?.align ?? '') == 'center', enabled ? () {
            para.align = 'center';
            _touch();
          } : null),
          _toggle(context, Icons.format_align_right, '右对齐', (para?.align ?? '') == 'right', enabled ? () {
            para.align = 'right';
            _touch();
          } : null),
          _toggle(context, Icons.format_align_justify, '两端对齐', (para?.align ?? '') == 'justify', enabled ? () {
            para.align = 'justify';
            _touch();
          } : null),
          const SizedBox(width: 6),
          _divider(context),
          const SizedBox(width: 6),
          SizedBox(
            width: 104,
            height: 34,
            child: DropdownButtonFormField<int>(
              key: ValueKey('size-${firstRun?.size ?? 0}'),
              initialValue: firstRun?.size?.round().clamp(8, 72) ?? 0,
              isExpanded: true,
              isDense: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
              items: [
                const DropdownMenuItem(value: 0, child: Text('默认字号', style: TextStyle(fontSize: 12))),
                for (final size in const [10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 44])
                  DropdownMenuItem(value: size, child: Text('$size pt', style: const TextStyle(fontSize: 12))),
              ],
              onChanged: enabled
                  ? (value) {
                      para.applyFormat(size: (value == null || value == 0) ? null : value.toDouble());
                      _touch();
                    }
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          _colorButton(context, para, enabled),
          const Spacer(),
          if (para != null && para.style == 'ListNumber')
            Text('编号列表', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4))),
        ],
      ),
    );
  }

  String _styleValue(String style) {
    const allowed = {'', 'Title', 'Heading1', 'Heading2', 'Heading3', 'Quote', 'ListBullet', 'ListNumber'};
    return allowed.contains(style) ? style : '';
  }

  Widget _toolbarLabel(BuildContext context, String text) => Text(
        text,
        style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4)),
      );

  Widget _divider(BuildContext context) => Container(
        width: 1,
        height: 18,
        color: Theme.of(context).colorScheme.outline.withOpacity(0.6),
      );

  Widget _toggle(BuildContext context, IconData icon, String tooltip, bool active, VoidCallback? onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 32,
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: active ? kAccent.withOpacity(0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: 17,
            color: onTap == null
                ? Theme.of(context).colorScheme.onSurface.withOpacity(0.2)
                : (active ? kAccent : Theme.of(context).colorScheme.onSurface.withOpacity(0.7)),
          ),
        ),
      ),
    );
  }

  Widget _colorButton(BuildContext context, WordParagraph? para, bool enabled) {
    const colors = ['000000', '7F7F7F', 'C00000', 'ED7D31', '2E75B6', '548235'];
    return PopupMenuButton<String>(
      tooltip: '文字颜色',
      enabled: enabled,
      icon: Icon(Icons.format_color_text, size: 17,
          color: enabled ? Theme.of(context).colorScheme.onSurface.withOpacity(0.7) : Theme.of(context).colorScheme.onSurface.withOpacity(0.2)),
      onSelected: (value) {
        if (para == null) return;
        if (value == 'clear') {
          para.applyFormat(clearColor: true);
        } else {
          para.applyFormat(color: value);
        }
        _touch();
      },
      itemBuilder: (context) => [
        for (final hex in colors)
          PopupMenuItem(
            value: hex,
            child: Row(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(color: Color(int.parse('FF$hex', radix: 16)), shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Text('#$hex', style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'clear', child: Text('清除颜色')),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 段落
// ---------------------------------------------------------------------------

class _ParagraphTile extends StatefulWidget {
  const _ParagraphTile({
    super.key,
    required this.paragraph,
    required this.focused,
    required this.onFocus,
    required this.onChanged,
  });

  final WordParagraph paragraph;
  final bool focused;
  final VoidCallback onFocus;
  final VoidCallback onChanged;

  @override
  State<_ParagraphTile> createState() => _ParagraphTileState();
}

class _ParagraphTileState extends State<_ParagraphTile> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.paragraph.text);
    _focusNode = FocusNode()..addListener(() {
      if (_focusNode.hasFocus) widget.onFocus();
      setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant _ParagraphTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus && _controller.text != widget.paragraph.text) {
      _controller.text = widget.paragraph.text;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final para = widget.paragraph;
    final run = para.runs.isEmpty ? null : para.runs.first;
    final baseSize = _sizeFor(para.style, run?.size);
    final style = TextStyle(
      fontSize: baseSize,
      height: para.style.startsWith('Heading') || para.style == 'Title' ? 1.35 : 1.7,
      fontWeight: _weightFor(para.style, run?.bold ?? false),
      fontStyle: (run?.italic ?? false) ? FontStyle.italic : FontStyle.normal,
      decoration: (run?.underline ?? false) ? TextDecoration.underline : TextDecoration.none,
      color: run?.color != null ? Color(int.parse('FF${run!.color}', radix: 16)) : null,
    );
    final align = switch (para.align) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      'justify' => TextAlign.justify,
      _ => TextAlign.left,
    };
    final prefix = switch (para.style) {
      'ListBullet' => '•',
      'ListNumber' => '1.',
      _ => null,
    };

    return Container(
      padding: EdgeInsets.symmetric(vertical: para.style == 'Quote' ? 6 : 2, horizontal: para.style == 'Quote' ? 12 : 0),
      decoration: para.style == 'Quote'
          ? BoxDecoration(border: Border(left: BorderSide(color: kAccent.withOpacity(0.5), width: 3)))
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (prefix != null)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 2),
              child: Text(prefix, style: style.copyWith(color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55))),
            ),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              maxLines: null,
              style: style,
              textAlign: align,
              cursorColor: kAccent,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: para.style == 'Title' ? '标题' : (para.style.startsWith('Heading') ? '小节标题' : '输入内容…'),
                hintStyle: style.copyWith(color: Theme.of(context).colorScheme.onSurface.withOpacity(0.25)),
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (value) {
                para.setText(value);
                widget.onChanged();
              },
            ),
          ),
        ],
      ),
    );
  }

  double _sizeFor(String style, double? runSize) {
    if (runSize != null) return runSize;
    return switch (style) {
      'Title' => 30,
      'Heading1' => 23,
      'Heading2' => 19,
      'Heading3' => 16.5,
      'Heading4' => 15,
      'Quote' => 14.5,
      _ => 14.5,
    };
  }

  FontWeight _weightFor(String style, bool bold) {
    if (bold) return FontWeight.w700;
    return switch (style) {
      'Title' => FontWeight.w700,
      'Heading1' || 'Heading2' || 'Heading3' || 'Heading4' => FontWeight.w600,
      _ => FontWeight.w400,
    };
  }
}

// ---------------------------------------------------------------------------
// 表格
// ---------------------------------------------------------------------------

class _TableTile extends StatefulWidget {
  const _TableTile({super.key, required this.table, required this.onChanged});

  final WordTable table;
  final VoidCallback onChanged;

  @override
  State<_TableTile> createState() => _TableTileState();
}

class _TableTileState extends State<_TableTile> {
  final Map<String, TextEditingController> _controllers = {};

  TextEditingController _controller(int row, int col) {
    final key = '$row:$col';
    return _controllers.putIfAbsent(key, () {
      final value = (row < widget.table.rows.length && col < widget.table.rows[row].length)
          ? widget.table.rows[row][col]
          : '';
      return TextEditingController(text: value);
    });
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _resize() {
    final columns = widget.table.columns;
    for (final row in widget.table.rows) {
      while (row.length < columns) {
        row.add('');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final table = widget.table;
    _resize();
    final columns = table.columns;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.7)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            children: [
              for (var r = 0; r < table.rows.length; r++)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var c = 0; c < columns; c++)
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: (table.header && r == 0)
                                  ? Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.6)
                                  : null,
                              border: Border(
                                right: c == columns - 1
                                    ? BorderSide.none
                                    : BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5)),
                                bottom: r == table.rows.length - 1
                                    ? BorderSide.none
                                    : BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5)),
                              ),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            child: TextField(
                              controller: _controller(r, c),
                              maxLines: null,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: (table.header && r == 0) ? FontWeight.w600 : FontWeight.w400,
                              ),
                              decoration: const InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                contentPadding: EdgeInsets.zero,
                              ),
                              onChanged: (value) {
                                table.rows[r][c] = value;
                                widget.onChanged();
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            _small(context, '＋行', () {
              setState(() {
                table.rows.add(List.generate(columns, (_) => ''));
              });
              widget.onChanged();
            }),
            _small(context, '＋列', () {
              setState(() {
                for (final row in table.rows) {
                  row.add('');
                }
              });
              widget.onChanged();
            }),
            _small(context, '－行', () {
              if (table.rows.length <= 1) return;
              setState(() {
                table.rows.removeLast();
              });
              widget.onChanged();
            }),
            _small(context, '－列', () {
              if (table.columns <= 1) return;
              setState(() {
                for (final row in table.rows) {
                  if (row.isNotEmpty) row.removeLast();
                }
              });
              widget.onChanged();
            }),
            _small(context, '表头', () {
              setState(() => table.header = !table.header);
              widget.onChanged();
            }, active: table.header),
          ],
        ),
      ],
    );
  }

  Widget _small(BuildContext context, String label, VoidCallback onTap, {bool active = false}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: active ? kAccent.withOpacity(0.12) : null,
          border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.7)),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.65))),
      ),
    );
  }
}
