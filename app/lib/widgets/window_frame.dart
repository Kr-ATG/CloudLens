import 'package:flutter/material.dart';
import 'package:window_manager/legacy.dart';

/// 右上角三个窗口按钮（最小化 / 最大化 / 关闭）占用的水平宽度。
/// 页面顶部若有自己的操作按钮，需要按这个值留出右侧空间，避免叠在一起。
const double kWindowCaptionReservedWidth = 112;

/// 当前页面顶部标题栏的背景色。页面写入固定色，WindowFrame 据此决定窗口按钮的明暗，
/// 让按钮始终能看清（例如浅色标题栏上用黑色按钮）。
final ValueNotifier<Color?> windowTopBackground = ValueNotifier<Color?>(null);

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
    final themeIsDark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<Color?>(
      valueListenable: windowTopBackground,
      builder: (context, topColor, _) {
        final topIsDark = topColor != null ? topColor.computeLuminance() < 0.5 : themeIsDark;
        final buttonColor = topIsDark ? Colors.white : Colors.black;
        return Stack(
          children: [
            Positioned.fill(child: child),
            // 普通页面没有自己的标题栏时，顶部 34px 空白带可拖动 / 双击最大化。
            // 有自定义标题栏的页面（windowTopBackground 非空）由页面自己处理拖拽。
            if (topColor == null)
              Positioned(
                top: 0,
                left: 0,
                right: kWindowCaptionReservedWidth,
                height: 34,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => windowManager.startDragging(),
                  onDoubleTap: _toggleMaximize,
                  child: const SizedBox.expand(),
                ),
              ),
            Positioned(
              top: 5,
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
      },
    );
  }
}

/// 包住页面自定义标题栏：空白处可拖动窗口，双击可最大化 / 还原。
/// 放在按钮的父级上，按钮自己的点击不会被抢走。
class WindowDragDetector extends StatelessWidget {
  const WindowDragDetector({super.key, required this.child});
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
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: _toggleMaximize,
      child: child,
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
          width: 28,
          height: 28,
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
