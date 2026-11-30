import 'package:flutter/material.dart';
import 'package:window_manager/legacy.dart';

/// 无边框窗口：不显示系统标题栏，最小化 / 最大化 / 关闭按钮直接叠在界面右上角。
class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});
  final Widget child;

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final buttonColor = isDark ? Colors.white : Colors.black;
    return Stack(
      children: [
        Positioned.fill(child: child),
        // 透明拖拽区：按住窗口顶部空白处可以移动窗口，双击最大化。
        Positioned(
          top: 0,
          left: 0,
          right: 110,
          height: 34,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startDragging(),
            onDoubleTap: _toggleMaximize,
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          top: 7,
          right: 8,
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _CaptionButton(
                  icon: Icons.remove,
                  color: buttonColor,
                  onTap: () => windowManager.minimize(),
                ),
                _CaptionButton(
                  icon: Icons.crop_square_rounded,
                  iconSize: 13,
                  color: buttonColor,
                  onTap: _toggleMaximize,
                ),
                _CaptionButton(
                  icon: Icons.close,
                  color: buttonColor,
                  onTap: () => windowManager.close(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.iconSize = 16,
  });
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double iconSize;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: widget.onTap,
        child: Container(
          width: 30,
          height: 30,
          margin: const EdgeInsets.only(left: 2),
          decoration: BoxDecoration(
            color: _hover ? widget.color.withOpacity(0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(widget.icon, size: widget.iconSize, color: widget.color.withOpacity(0.7)),
        ),
      ),
    );
  }
}
