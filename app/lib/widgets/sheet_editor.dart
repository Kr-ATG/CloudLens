import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/office.dart';
import '../theme.dart';

/// Excel 表格编辑器：单元格编辑、公式栏、工作表管理、行列增删。
class SheetEditor extends StatefulWidget {
  const SheetEditor({super.key, required this.workbook, required this.onChanged});

  final WorkbookModel workbook;
  final VoidCallback onChanged;

  @override
  State<SheetEditor> createState() => _SheetEditorState();
}

class _SheetEditorState extends State<SheetEditor> {
  int _row = 0;
  int _col = 0;
  bool _editing = false;
  int _editRow = 0;
  int _editCol = 0;

  final TextEditingController _cellController = TextEditingController();
  final TextEditingController _formulaController = TextEditingController();
  final FocusNode _gridFocus = FocusNode();
  final FocusNode _cellFocus = FocusNode();

  SheetModel get _sheet => widget.workbook.current;

  @override
  void initState() {
    super.initState();
    _syncFormula();
    WidgetsBinding.instance.addPostFrameCallback((_) => _gridFocus.requestFocus());
  }

  @override
  void dispose() {
    _cellController.dispose();
    _formulaController.dispose();
    _gridFocus.dispose();
    _cellFocus.dispose();
    super.dispose();
  }

  void _syncFormula() {
    _formulaController.text = _sheet.cell(_row, _col).editingValue;
  }

  void _select(int row, int col) {
    if (_editing) _commitEdit(moveDown: false);
    setState(() {
      _row = row.clamp(0, 100000);
      _col = col.clamp(0, 1000);
      _syncFormula();
    });
    _gridFocus.requestFocus();
  }

  void _startEdit({String? initial}) {
    final cell = _sheet.cell(_row, _col);
    _cellController.text = initial ?? cell.editingValue;
    _cellController.selection = TextSelection.collapsed(offset: _cellController.text.length);
    setState(() {
      _editing = true;
      _editRow = _row;
      _editCol = _col;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _cellFocus.requestFocus());
  }

  void _commitEdit({bool moveDown = true}) {
    if (!_editing) return;
    final value = _cellController.text;
    _sheet.ensureSize(_editRow, _editCol);
    _sheet.rows[_editRow][_editCol].setInput(value);
    setState(() {
      _editing = false;
      if (moveDown) {
        _row = _editRow + 1;
        _col = _editCol;
      }
      _syncFormula();
    });
    widget.onChanged();
    _gridFocus.requestFocus();
  }

  void _commitFormula() {
    _sheet.ensureSize(_row, _col);
    _sheet.rows[_row][_col].setInput(_formulaController.text);
    widget.onChanged();
    setState(() {});
  }

  void _clearCell() {
    _sheet.ensureSize(_row, _col);
    _sheet.rows[_row][_col] = SheetCell();
    setState(_syncFormula);
    widget.onChanged();
  }

  void _moveSelection(int dRow, int dCol) {
    setState(() {
      _row = (_row + dRow).clamp(0, 100000);
      _col = (_col + dCol).clamp(0, 1000);
      _syncFormula();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _editing) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _moveSelection(0, -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _moveSelection(0, 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.f2) {
      _startEdit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
      _clearCell();
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null && character.isNotEmpty && character.codeUnitAt(0) >= 32) {
      _startEdit(initial: character);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      children: [
        _formulaBar(context),
        Expanded(
          child: Container(
            color: isDark ? const Color(0xFF050505) : Colors.white,
            child: Focus(
              focusNode: _gridFocus,
              onKeyEvent: _onKey,
              child: _grid(context),
            ),
          ),
        ),
        _sheetTabs(context),
      ],
    );
  }

  Widget _formulaBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.25),
        border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          Container(
            width: 74,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.6)),
            ),
            child: Text(
              '${columnName(_col)}${_row + 1}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          Text('fx', style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4))),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 32,
              child: TextField(
                controller: _formulaController,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '输入内容，以 = 开头表示公式',
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onSubmitted: (_) => _commitFormula(),
                onTapOutside: (_) => _commitFormula(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _toolButton(context, Icons.table_rows_outlined, '插入行', () {
            setState(() {
              final columns = _sheet.colCount;
              _sheet.rows.insert(_row, List.generate(columns, (_) => SheetCell()));
            });
            widget.onChanged();
          }),
          _toolButton(context, Icons.delete_sweep_outlined, '删除行', () {
            if (_sheet.rows.length <= 1) return;
            setState(() {
              _sheet.rows.removeAt(_row.clamp(0, _sheet.rows.length - 1));
              if (_row >= _sheet.rows.length) _row = _sheet.rows.length - 1;
              _syncFormula();
            });
            widget.onChanged();
          }),
          _toolButton(context, Icons.add_box_outlined, '插入列', () {
            setState(() {
              for (final row in _sheet.rows) {
                row.insert(_col.clamp(0, row.length), SheetCell());
              }
            });
            widget.onChanged();
          }),
          _toolButton(context, Icons.indeterminate_check_box_outlined, '删除列', () {
            setState(() {
              for (final row in _sheet.rows) {
                if (_col < row.length) row.removeAt(_col);
              }
              if (_col > 0 && _col >= _sheet.colCount) _col = _sheet.colCount - 1;
              _syncFormula();
            });
            widget.onChanged();
          }),
          _toolButton(context, Icons.straighten, '列宽', _editColumnWidth),
        ],
      ),
    );
  }

  Widget _toolButton(BuildContext context, IconData icon, String tooltip, VoidCallback onTap) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, size: 17, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6)),
      visualDensity: VisualDensity.compact,
    );
  }

  Future<void> _editColumnWidth() async {
    final controller = TextEditingController(text: _columnWidth(_col).toStringAsFixed(0));
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${columnName(_col)} 列宽'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(hintText: '字符数（8 ~ 60）'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('确定')),
        ],
      ),
    );
    if (value == null) return;
    final width = double.tryParse(value.trim());
    if (width == null) return;
    setState(() {
      while (_sheet.cols.length <= _col) {
        _sheet.cols.add(0);
      }
      _sheet.cols[_col] = width.clamp(8, 60);
    });
    widget.onChanged();
  }

  double _columnWidth(int col) {
    final width = col < _sheet.cols.length ? _sheet.cols[col] : 0.0;
    if (width > 0) return width;
    return 12;
  }

  Widget _grid(BuildContext context) {
    final columns = _sheet.colCount.clamp(1, 200);
    final rows = _sheet.rows.length;
    final totalWidth = 46.0 + List.generate(columns, (i) => _cellWidth(i)).fold(0.0, (a, b) => a + b);

    return Scrollbar(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: totalWidth,
          child: Column(
            children: [
              _headerRow(context, columns),
              Expanded(
                child: ListView.builder(
                  itemCount: rows,
                  itemExtent: 30,
                  itemBuilder: (context, index) => _rowView(context, index, columns),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  double _cellWidth(int col) {
    final width = col < _sheet.cols.length ? _sheet.cols[col] : 0.0;
    if (width <= 0) return 96;
    return (width * 7 + 16).clamp(56, 320).toDouble();
  }

  Widget _headerRow(BuildContext context, int columns) {
    return Container(
      height: 26,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.55),
        border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.6))),
      ),
      child: Row(
        children: [
          const SizedBox(width: 46),
          for (var c = 0; c < columns; c++)
            GestureDetector(
              onTap: () => _select(_row, c),
              child: Container(
                width: _cellWidth(c),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.35))),
                ),
                child: Text(
                  columnName(c),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: c == _col ? FontWeight.w700 : FontWeight.w500,
                    color: c == _col ? kAccent : Theme.of(context).colorScheme.onSurface.withOpacity(0.55),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _rowView(BuildContext context, int row, int columns) {
    final selectedRow = row == _row;
    return Row(
      children: [
        GestureDetector(
          onTap: () => _select(row, _col),
          child: Container(
            width: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selectedRow
                  ? kAccent.withOpacity(0.1)
                  : Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.35),
              border: Border(
                right: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5)),
                bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.3)),
              ),
            ),
            child: Text(
              '${row + 1}',
              style: TextStyle(
                fontSize: 10.5,
                color: selectedRow ? kAccent : Theme.of(context).colorScheme.onSurface.withOpacity(0.45),
              ),
            ),
          ),
        ),
        for (var c = 0; c < columns; c++) _cellView(context, row, c),
      ],
    );
  }

  Widget _cellView(BuildContext context, int row, int col) {
    final selected = row == _row && col == _col;
    final editing = _editing && row == _editRow && col == _editCol;
    final cell = _sheet.cell(row, col);
    final width = _cellWidth(col);
    final numeric = cell.kind == 'n' && cell.text.isNotEmpty;
    return GestureDetector(
      onTap: () => _select(row, col),
      onDoubleTap: () {
        _select(row, col);
        _startEdit();
      },
      child: Container(
        width: width,
        height: 30,
        decoration: BoxDecoration(
          color: selected ? kAccent.withOpacity(0.1) : null,
          border: Border(
            right: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.28)),
            bottom: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.28)),
          ),
        ),
        alignment: numeric ? Alignment.centerRight : Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: editing
            ? TextField(
                controller: _cellController,
                focusNode: _cellFocus,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                ),
                onSubmitted: (_) => _commitEdit(),
                onTapOutside: (_) => _commitEdit(),
              )
            : Text(
                cell.display,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: cell.kind == 'b' ? FontWeight.w600 : FontWeight.w400,
                  color: cell.formula.isNotEmpty && cell.text.isEmpty
                      ? Theme.of(context).colorScheme.onSurface.withOpacity(0.4)
                      : null,
                ),
              ),
      ),
    );
  }

  Widget _sheetTabs(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.25),
        border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.workbook.sheets.length,
              separatorBuilder: (_, __) => const SizedBox(width: 4),
              itemBuilder: (context, index) {
                final sheet = widget.workbook.sheets[index];
                final active = index == widget.workbook.active;
                return GestureDetector(
                  onTap: () {
                    if (_editing) _commitEdit(moveDown: false);
                    setState(() {
                      widget.workbook.active = index;
                      _row = 0;
                      _col = 0;
                      _syncFormula();
                    });
                  },
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: active ? Theme.of(context).colorScheme.surface : null,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: active ? kAccent.withOpacity(0.4) : Theme.of(context).colorScheme.outline.withOpacity(0.5),
                      ),
                    ),
                    child: Text(
                      sheet.name,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                        color: active ? kAccent : Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            tooltip: '新建工作表',
            onPressed: _addSheet,
            icon: const Icon(Icons.add, size: 18),
            visualDensity: VisualDensity.compact,
          ),
          PopupMenuButton<String>(
            tooltip: '工作表操作',
            icon: const Icon(Icons.more_horiz, size: 18),
            onSelected: (value) {
              if (value == 'rename') _renameSheet();
              if (value == 'delete') _deleteSheet();
              if (value == 'duplicate') _duplicateSheet();
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'rename', child: Text('重命名工作表')),
              PopupMenuItem(value: 'duplicate', child: Text('复制工作表')),
              PopupMenuItem(value: 'delete', child: Text('删除工作表')),
            ],
          ),
        ],
      ),
    );
  }

  void _addSheet() {
    setState(() {
      final count = widget.workbook.sheets.length + 1;
      widget.workbook.sheets.add(SheetModel(
        name: 'Sheet$count',
        rows: List.generate(40, (_) => List.generate(12, (_) => SheetCell())),
      ));
      widget.workbook.active = widget.workbook.sheets.length - 1;
      _row = 0;
      _col = 0;
      _syncFormula();
    });
    widget.onChanged();
  }

  void _duplicateSheet() {
    final source = _sheet;
    setState(() {
      final copy = SheetModel(
        name: '${source.name} 副本',
        rows: source.rows.map((row) => row.map((c) => c.clone()).toList()).toList(),
        cols: List<double>.from(source.cols),
        merges: List<String>.from(source.merges),
      );
      widget.workbook.sheets.insert(widget.workbook.active + 1, copy);
      widget.workbook.active = widget.workbook.active + 1;
    });
    widget.onChanged();
  }

  Future<void> _renameSheet() async {
    final controller = TextEditingController(text: _sheet.name);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名工作表'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('保存')),
        ],
      ),
    );
    if (value == null || value.isEmpty) return;
    setState(() => _sheet.name = value);
    widget.onChanged();
  }

  Future<void> _deleteSheet() async {
    if (widget.workbook.sheets.length <= 1) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除工作表'),
        content: Text('确定删除「${_sheet.name}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      widget.workbook.sheets.removeAt(widget.workbook.active);
      widget.workbook.active = widget.workbook.active.clamp(0, widget.workbook.sheets.length - 1);
      _row = 0;
      _col = 0;
      _syncFormula();
    });
    widget.onChanged();
  }
}
