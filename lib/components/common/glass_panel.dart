import 'package:flutter/material.dart';

import '../../app/state/settings_state.dart';
import '../../app/theme/app_glass.dart';
import '../../app/theme/app_radii.dart';
import '../../app/theme/app_surfaces.dart';

/// 跟随「面板透明度」与「卡片液态玻璃」开关的统一面板容器。
class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final BorderRadiusGeometry borderRadius;
  final Color? color;
  final Color? borderColor;
  final Color? shadowColor;
  final List<BoxShadow>? boxShadow;
  final double? blurSigma;
  final VoidCallback? onTap;
  final double? height;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = AppRadii.rPanel,
    this.color,
    this.borderColor,
    this.shadowColor,
    this.boxShadow,
    this.blurSigma,
    this.onTap,
    this.height,
  });

  BorderRadius get _resolvedRadius {
    final value = borderRadius;
    if (value is BorderRadius) return value;
    return AppRadii.rPanel;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        AppBackgroundSettings.panelOpacity,
        AppBackgroundSettings.cardGlassEnabled,
      ]),
      builder: (context, _) => _buildPanel(context),
    );
  }

  Widget _buildPanel(BuildContext context) {
    final theme = Theme.of(context);
    final glassEnabled = AppBackgroundSettings.cardGlassEnabled.value;
    final hasAmbient = theme.hasAmbientBackground;
    final resolvedRadius = _resolvedRadius;
    final resolvedColor =
        color ??
        (glassEnabled
            ? AppGlass.cardFillColor(
                context,
                hasAmbientBackdrop: hasAmbient,
                opacityOverride: hasAmbient
                    ? AppBackgroundSettings.panelOpacity.value
                    : null,
              )
            : theme.appPanelColor);

    Widget inner = Material(
      type: MaterialType.transparency,
      child: onTap != null
          ? InkWell(
              borderRadius: resolvedRadius,
              onTap: onTap,
              child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
            )
          : Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );

    Widget card = LiquidGlassSurface(
      borderRadius: resolvedRadius,
      fillColor: resolvedColor,
      enableGlass: glassEnabled,
      enableBlur: glassEnabled && (hasAmbient || (blurSigma ?? 0) > 0),
      blurSigma: blurSigma ?? 18,
      strongRim: hasAmbient,
      borderColor: borderColor,
      child: inner,
    );

    if (height != null) {
      card = SizedBox(height: height, child: card);
    }
    return card;
  }
}
