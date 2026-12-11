import 'package:flutter/material.dart';

import '../../app/state/settings_background_state.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_glass.dart';
import '../../app/theme/app_radii.dart';

/// 底部面板外壳：HyperOS 4 液态玻璃表面 + 顶部超椭圆圆角 + 拖拽把手 + 可选标题。
class AppSheetPanel extends StatelessWidget {
  final String? title;
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool expand;

  const AppSheetPanel({
    super.key,
    this.title,
    required this.child,
    this.padding,
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppColors.of(context);
    final glassEnabled = AppBackgroundSettings.cardGlassEnabled.value;

    return LiquidGlassSurface(
      borderRadius: AppRadii.sheetTop,
      fillColor: glassEnabled
          ? AppGlass.cardFillColor(
              context,
              hasAmbientBackdrop: true,
              opacityOverride: theme.brightness == Brightness.dark
                  ? 0.78
                  : 0.84,
            )
          : c.surface,
      enableGlass: glassEnabled,
      enableBlur: glassEnabled,
      blurSigma: 24,
      elevated: true,
      strongRim: true,
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.muted.withValues(alpha: 0.35),
                  borderRadius: AppRadii.rPill,
                ),
              ),
              if (title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                  child: Text(
                    title!,
                    style: theme.textTheme.titleLarge?.copyWith(color: c.text),
                  ),
                ),
              if (expand)
                Expanded(
                  child: Padding(
                    padding: padding ?? EdgeInsets.zero,
                    child: child,
                  ),
                )
              else
                Padding(padding: padding ?? EdgeInsets.zero, child: child),
            ],
          ),
        ),
      ),
    );
  }
}
