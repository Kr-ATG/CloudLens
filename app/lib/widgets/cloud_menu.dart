import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// 自绘菜单里的一项。
class CloudMenuItem<T> {
  const CloudMenuItem({
    required this.value,
    required this.label,
    required this.icon,
    this.danger = false,
    this.enabled = true,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData icon;
  final bool danger;
  final bool enabled;
  final bool dividerBefore;
}

/// 在 [anchorContext] 旁边弹出一个完全自绘的菜单。
///
/// 和 Material 默认的 PopupMenu 不同，这里由我们自己画面板、圆角、描边、
/// 悬停底色和图标，颜色跟随 AppPalette，深色 / 浅色两套主题都不会出现
/// 纯黑或纯白的突兀色块。支持鼠标悬停、方向键、回车和 Esc。
Future<T?> showCloudMenu<T>({
  required BuildContext context,
  required BuildContext anchorContext,
  required List<CloudMenuItem<T>> items,
  double width = 264,
}) async {
  if (items.isEmpty) return null;
  final anchorObject = anchorContext.findRenderObject();
  final overlay = Navigator.of(context, rootNavigator: true).overlay;
  final overlayObject = overlay?.context.findRenderObject();
  if (anchorObject is! RenderBox ||
      !anchorObject.hasSize ||
      overlayObject is! RenderBox) {
    return null;
  }
  final topLeft = anchorObject.localToGlobal(
    Offset.zero,
    ancestor: overlayObject,
  );
  final anchor = topLeft & anchorObject.size;
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 110),
    pageBuilder: (context, animation, secondaryAnimation) =>
        _CloudMenuOverlay<T>(anchor: anchor, items: items, width: width),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

const double _rowHeight = 38;
const double _dividerHeight = 11;
const double _panelPadding = 6;
const double _edgeMargin = 10;

class _CloudMenuOverlay<T> extends StatelessWidget {
  const _CloudMenuOverlay({
    required this.anchor,
    required this.items,
    required this.width,
  });

  final Rect anchor;
  final List<CloudMenuItem<T>> items;
  final double width;

  double get _panelHeight {
    final dividers = items.skip(1).where((item) => item.dividerBefore).length;
    return _panelPadding * 2 +
        items.length * _rowHeight +
        dividers * _dividerHeight +
        2;
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final height = math.min(_panelHeight, screen.height - _edgeMargin * 2);
    final below = anchor.bottom + 6;
    final above = anchor.top - 6 - height;
    final fitsBelow = below + height <= screen.height - _edgeMargin;
    final top = (fitsBelow || above < _edgeMargin ? below : above)
        .clamp(
          _edgeMargin,
          math.max(_edgeMargin, screen.height - height - _edgeMargin),
        )
        .toDouble();
    final left = (anchor.right - width)
        .clamp(
          _edgeMargin,
          math.max(_edgeMargin, screen.width - width - _edgeMargin),
        )
        .toDouble();
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          width: width,
          child: _CloudMenuPanel<T>(items: items, maxHeight: height),
        ),
      ],
    );
  }
}

class _CloudMenuPanel<T> extends StatefulWidget {
  const _CloudMenuPanel({required this.items, required this.maxHeight});

  final List<CloudMenuItem<T>> items;
  final double maxHeight;

  @override
  State<_CloudMenuPanel<T>> createState() => _CloudMenuPanelState<T>();
}

class _CloudMenuPanelState<T> extends State<_CloudMenuPanel<T>> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'cloud-menu');
  late int _active;

  @override
  void initState() {
    super.initState();
    _active = widget.items.indexWhere((item) => item.enabled);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _move(int delta) {
    final enabled = <int>[
      for (var i = 0; i < widget.items.length; i++)
        if (widget.items[i].enabled) i,
    ];
    if (enabled.isEmpty) return;
    final current = enabled.indexOf(_active);
    final next = current < 0
        ? 0
        : (current + delta + enabled.length) % enabled.length;
    setState(() => _active = enabled[next]);
  }

  void _activate(int index) {
    if (index < 0 || index >= widget.items.length) return;
    final item = widget.items[index];
    if (!item.enabled) return;
    Navigator.of(context).pop<T>(item.value);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _move(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _move(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _activate(_active);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppPalette.isDark(context);
    final background = AppPalette.menu(context);
    final border = dark ? const Color(0xFF3A3B43) : AppPalette.lightBorder;
    final divider = dark ? const Color(0xFF32333B) : AppPalette.lightBorderSoft;
    return Material(
      type: MaterialType.transparency,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Container(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(dark ? 0.5 : 0.12),
                blurRadius: 28,
                spreadRadius: 2,
                offset: const Offset(0, 12),
              ),
              if (!dark)
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
            ],
          ),
          padding: const EdgeInsets.symmetric(vertical: _panelPadding),
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.items.length; i++) ...[
                  if (i > 0 && widget.items[i].dividerBefore)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      child: Container(height: 1, color: divider),
                    ),
                  _row(context, i),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int index) {
    final item = widget.items[index];
    final dark = AppPalette.isDark(context);
    final active = _active == index && item.enabled;
    final foreground = !item.enabled
        ? AppPalette.muted(context).withOpacity(0.4)
        : item.danger
        ? AppPalette.danger(context)
        : AppPalette.text(context);
    final iconColor = active
        ? foreground
        : foreground.withOpacity(item.danger ? 0.9 : 0.72);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: MouseRegion(
        cursor: item.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) {
          if (item.enabled && _active != index) {
            setState(() => _active = index);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: item.enabled ? () => _activate(index) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            height: _rowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: active
                  ? (dark
                        ? AppPalette.darkMenuHover
                        : AppPalette.lightMenuHover)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              children: [
                Icon(item.icon, size: 17, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.2,
                      fontWeight: active ? FontWeight.w500 : FontWeight.w400,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
