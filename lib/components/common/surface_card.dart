import 'package:flutter/material.dart';

import '../../app/state/settings_background_state.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_glass.dart';
import '../../app/theme/app_radii.dart';
import '../../app/theme/app_surfaces.dart';

/// 统一卡片壳：默认启用液态玻璃材质（大圆角 + 半透微染 + 左上定向镜面高光 + 柔和投影），
/// 可通过设置项「卡片液态玻璃」切回纯实底风格。
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(14, 14, 14, 14),
    this.radius = AppRadii.panel,
    this.color,
    this.borderColor,
    this.borderWidth = 0.5,
    this.showBorder = true,
    this.margin,
    this.onTap,
    this.height,
  }) : elevated = false,
       boxShadow = null;

  /// 带柔和阴影的卡片（浮层感）
  const SurfaceCard.elevated({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(14, 14, 14, 14),
    this.radius = AppRadii.panel,
    this.color,
    this.margin,
    this.onTap,
    this.boxShadow,
    this.height,
  }) : elevated = true,
       showBorder = false,
       borderColor = null,
       borderWidth = 0.5;

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;
  final bool showBorder;
  final bool elevated;
  final List<BoxShadow>? boxShadow;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppBackgroundSettings.cardGlassEnabled,
      builder: (context, glassEnabled, _) {
        final theme = Theme.of(context);
        final c = AppColors.of(context);
        final hasAmbient = theme.hasAmbientBackground;
        final borderRadius = BorderRadius.all(Radius.circular(radius));

        Widget content = Material(
          type: MaterialType.transparency,
          child: onTap != null
              ? InkWell(
                  borderRadius: borderRadius,
                  onTap: onTap,
                  child: Padding(padding: padding, child: child),
                )
              : Padding(padding: padding, child: child),
        );

        Widget card = LiquidGlassSurface(
          borderRadius: borderRadius,
          fillColor:
              color ??
              (glassEnabled
                  ? AppGlass.cardFillColor(
                      context,
                      hasAmbientBackdrop: hasAmbient,
                    )
                  : c.surface),
          enableGlass: glassEnabled,
          enableBlur: glassEnabled && hasAmbient,
          elevated: elevated,
          strongRim: hasAmbient || elevated,
          showShadow: glassEnabled || elevated,
          borderColor: showBorder
              ? (borderColor ?? c.line)
              : Colors.transparent,
          child: content,
        );

        if (height != null) {
          card = SizedBox(height: height, child: card);
        }
        if (margin != null) {
          card = Padding(padding: margin!, child: card);
        }
        return card;
      },
    );
  }
}
