import 'package:flutter/material.dart';

import '../models/office.dart';
import '../theme.dart';

/// PPT 演示文稿编辑器：左侧幻灯片列表、中间 16:9 预览、右侧文本编辑。
class SlidesEditor extends StatefulWidget {
  const SlidesEditor({
    super.key,
    required this.deck,
    required this.onChanged,
    required this.onAddSlide,
    required this.onDeleteSlide,
    required this.onMoveSlide,
  });

  final DeckModel deck;
  final VoidCallback onChanged;
  final Future<void> Function(int after) onAddSlide;
  final Future<void> Function(int index) onDeleteSlide;
  final Future<void> Function(int from, int to) onMoveSlide;

  @override
  State<SlidesEditor> createState() => _SlidesEditorState();
}

class _SlidesEditorState extends State<SlidesEditor> {
  int _slide = 0;
  int _shape = 0;
  bool _busy = false;

  SlideModel? get _current =>
      widget.deck.slides.isEmpty ? null : widget.deck.slides[_slide.clamp(0, widget.deck.slides.length - 1)];

  SlideShape? get _currentShape {
    final slide = _current;
    if (slide == null || slide.shapes.isEmpty) return null;
    return slide.shapes[_shape.clamp(0, slide.shapes.length - 1)];
  }

  void _selectSlide(int index) {
    setState(() {
      _slide = index.clamp(0, widget.deck.slides.length - 1);
      _shape = 0;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Container(
          width: 186,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0A0A0A) : const Color(0xFFFAFAFA),
            border: Border(right: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
          ),
          child: _thumbnailList(context),
        ),
        Expanded(
          child: Container(
            color: isDark ? const Color(0xFF050505) : const Color(0xFFEFEFEF),
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Expanded(child: _canvas(context)),
                const SizedBox(height: 10),
                _slideActions(context),
              ],
            ),
          ),
        ),
        Container(
          width: 306,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0A0A0A) : const Color(0xFFFAFAFA),
            border: Border(left: BorderSide(color: Theme.of(context).colorScheme.outline.withOpacity(0.5))),
          ),
          child: _inspector(context),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 缩略图
  // -------------------------------------------------------------------------

  Widget _thumbnailList(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              Text('幻灯片', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7))),
              const Spacer(),
              Text('${widget.deck.slides.length}', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4))),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            itemCount: widget.deck.slides.length,
            itemBuilder: (context, index) {
              final slide = widget.deck.slides[index];
              final active = index == _slide;
              return GestureDetector(
                onTap: () => _selectSlide(index),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: active ? kAccent : Theme.of(context).colorScheme.outline.withOpacity(0.6),
                      width: active ? 1.6 : 1,
                    ),
                    color: active ? kAccent.withOpacity(0.06) : null,
                  ),
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: widget.deck.width / widget.deck.height,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          padding: const EdgeInsets.all(5),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                              width: 200,
                              child: Text(
                                slide.previewTitle,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, color: Colors.black87, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Text('${index + 1}', style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45))),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              slide.previewTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.65)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _run(() => widget.onAddSlide(_slide)),
              icon: const Icon(Icons.add, size: 15),
              label: const Text('新建幻灯片', style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 10)),
            ),
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 画布
  // -------------------------------------------------------------------------

  Widget _canvas(BuildContext context) {
    final slide = _current;
    if (slide == null) {
      return const Center(child: Text('这个演示文稿还没有幻灯片'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final aspect = widget.deck.width / widget.deck.height;
        var width = constraints.maxWidth;
        var height = width / aspect;
        if (height > constraints.maxHeight) {
          height = constraints.maxHeight;
          width = height * aspect;
        }
        final scale = width / widget.deck.width;
        return Center(
          child: Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 22, offset: const Offset(0, 8))],
            ),
            child: Stack(
              children: [
                for (var i = 0; i < slide.shapes.length; i++) _shapeView(context, slide.shapes[i], i, scale),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _shapeView(BuildContext context, SlideShape shape, int index, double scale) {
    final selected = index == _shape;
    final base = switch (shape.kind) {
      'title' => 40.0,
      'subtitle' => 26.0,
      _ => 20.0,
    };
    final fontSize = (base * 12700 * scale).clamp(6.0, 120.0);
    return Positioned(
      left: shape.left * scale,
      top: shape.top * scale,
      width: shape.width * scale,
      height: shape.height * scale,
      child: GestureDetector(
        onTap: () => setState(() => _shape = index),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: selected ? kAccent : Colors.transparent,
              width: 1.5,
            ),
          ),
          padding: const EdgeInsets.all(2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final para in shape.paragraphs)
                Text(
                  para.text.isEmpty ? '' : '${para.bullet ? '• ' : ''}${para.text}',
                  style: TextStyle(
                    fontSize: fontSize,
                    height: 1.25,
                    color: Colors.black87,
                    fontWeight: shape.kind == 'title' ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slideActions(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _run(() => widget.onAddSlide(_slide)),
          icon: const Icon(Icons.copy_all_outlined, size: 15),
          label: const Text('复制此页', style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: _busy || _slide == 0 ? null : () => _run(() => widget.onMoveSlide(_slide, _slide - 1)),
          icon: const Icon(Icons.arrow_upward, size: 15),
          label: const Text('上移', style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: _busy || _slide >= widget.deck.slides.length - 1 ? null : () => _run(() => widget.onMoveSlide(_slide, _slide + 1)),
          icon: const Icon(Icons.arrow_downward, size: 15),
          label: const Text('下移', style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: _busy || widget.deck.slides.length <= 1 ? null : () => _run(() async {
            await widget.onDeleteSlide(_slide);
            if (mounted) _selectSlide(_slide.clamp(0, widget.deck.slides.length - 1));
          }),
          icon: const Icon(Icons.delete_outline, size: 15),
          label: const Text('删除此页', style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 16),
        Text(
          '第 ${_slide + 1} / ${widget.deck.slides.length} 页',
          style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45)),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 右侧编辑面板
  // -------------------------------------------------------------------------

  Widget _inspector(BuildContext context) {
    final slide = _current;
    final shape = _currentShape;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(
            children: [
              Text('文本框', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7))),
              const Spacer(),
              Text('第 ${_slide + 1} 页', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4))),
            ],
          ),
        ),
        if (slide == null || slide.shapes.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('这一页没有可编辑的文本框。', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5))),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < slide.shapes.length; i++)
                  InkWell(
                    onTap: () => setState(() => _shape = i),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: i == _shape ? kAccent.withOpacity(0.12) : null,
                        border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.6)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _shapeLabel(slide.shapes[i]),
                        style: TextStyle(fontSize: 11, color: i == _shape ? kAccent : null),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: shape == null
                ? const SizedBox.shrink()
                : _shapeParagraphs(context, shape),
          ),
          if (shape != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      shape.paragraphs.add(SlidePara());
                    });
                    widget.onChanged();
                  },
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('添加段落', style: TextStyle(fontSize: 12)),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 9)),
                ),
              ),
            ),
        ],
      ],
    );
  }

  String _shapeLabel(SlideShape shape) {
    return switch (shape.kind) {
      'title' => '标题',
      'subtitle' => '副标题',
      _ => shape.name.isNotEmpty ? shape.name : '文本框',
    };
  }

  Widget _shapeParagraphs(BuildContext context, SlideShape shape) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: shape.paragraphs.length,
      itemBuilder: (context, index) {
        final para = shape.paragraphs[index];
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.5)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: [
              _ParaField(
                key: ValueKey(index),
                paragraph: para,
                onChanged: widget.onChanged,
              ),
              Row(
                children: [
                  _small(context, '缩进 ${para.level}', () {
                    setState(() => para.level = (para.level + 1) % 5);
                    widget.onChanged();
                  }),
                  const SizedBox(width: 6),
                  _small(context, para.bullet ? '● 项目符号' : '○ 无符号', () {
                    setState(() => para.bullet = !para.bullet);
                    widget.onChanged();
                  }),
                  const Spacer(),
                  InkWell(
                    onTap: shape.paragraphs.length <= 1
                        ? null
                        : () {
                            setState(() => shape.paragraphs.removeAt(index));
                            widget.onChanged();
                          },
                    child: Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: Theme.of(context).colorScheme.onSurface.withOpacity(shape.paragraphs.length <= 1 ? 0.15 : 0.5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _small(BuildContext context, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.6)),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10.5)),
      ),
    );
  }
}

class _ParaField extends StatefulWidget {
  const _ParaField({super.key, required this.paragraph, required this.onChanged});

  final SlidePara paragraph;
  final VoidCallback onChanged;

  @override
  State<_ParaField> createState() => _ParaFieldState();
}

class _ParaFieldState extends State<_ParaField> {
  late final TextEditingController _controller = TextEditingController(text: widget.paragraph.text);

  @override
  void didUpdateWidget(covariant _ParaField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.paragraph.text) {
      _controller.text = widget.paragraph.text;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      maxLines: null,
      style: const TextStyle(fontSize: 12.5, height: 1.5),
      decoration: const InputDecoration(
        isDense: true,
        hintText: '输入文字…',
        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      ),
      onChanged: (value) {
        widget.paragraph.text = value;
        widget.onChanged();
      },
    );
  }
}
