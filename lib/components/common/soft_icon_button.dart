import '../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../app/services/haptic_service.dart';
import '../../app/theme/app_radii.dart';

/// 统一行内图标按钮 —— 基于 `flutter_miuix` 的 `MiuixIconButton`。
///
/// 行内/卡片内按钮不做模糊玻璃与外阴影，保持干净利落的 Miuix 触控反馈；
/// 顶栏/底栏等悬浮在滚动内容上的按钮才使用 OS4 液态玻璃（`MiuixGlassIconButton`）。
class SoftIconButton extends StatelessWidget {
  const SoftIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 34,
    this.iconSize,
    this.color,
    this.tooltip,
    this.filled = false,
    this.radius,
  });

  final IconData icon;
  final VoidCallback? onTap;

  /// 外框边长（正方形）。
  final double size;

  /// 图标字号，默认取 [size] 的 0.55。
  final double? iconSize;

  /// 强调色，默认当前主题的 `colorScheme.primary`。
  final Color? color;

  final String? tooltip;

  /// true = 实心强调底 + 白图标（主操作）；false = 强调色淡底 + 强调色图标。
  final bool filled;

  /// 圆角，默认 [AppRadii.chip]。
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? Theme.of(context).colorScheme.primary;
    final enabled = onTap != null;
    final resolvedIconSize = iconSize ?? AppIconSize.row;
    final resolvedRadius = radius ?? AppRadii.chip;
    final bg = filled ? accent : accent.withValues(alpha: 0.12);
    final fg = filled ? Colors.white : accent;

    Widget button = SizedBox(
      width: size,
      height: size,
      child: MiuixIconButton(
        onPressed: enabled
            ? () {
                Haptics.tap();
                onTap!();
              }
            : null,
        enabled: enabled,
        backgroundColor: bg,
        cornerRadius: resolvedRadius,
        minWidth: size,
        minHeight: size,
        child: Icon(icon, size: resolvedIconSize, color: fg),
      ),
    );

    if (!enabled) button = Opacity(opacity: 0.4, child: button);
    if (tooltip != null) button = Tooltip(message: tooltip!, child: button);
    return button;
  }
}
