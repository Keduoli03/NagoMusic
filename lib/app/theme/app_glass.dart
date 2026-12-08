import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app_colors.dart';
import 'app_radii.dart';

/// HyperOS 4 液态玻璃与 Miuix 主题桥接的唯一配置入口。
///
/// 所有 OS4 玻璃组件（顶栏、底栏、迷你播放器、弹窗、底部抽屉、Toast 等）共享
/// 这里的材质、圆角与背景采样上下文，保证全 App 玻璃质感一致。
abstract final class AppGlass {
  /// 悬浮玻璃面板的圆角（底栏、迷你播放器等共用）。
  static const double radius = 24;

  /// 悬浮面板离屏幕左右两边的距离。
  static const double inset = 14;

  /// 卡片 / 分组面板默认圆角。
  static const double cardRadius = AppRadii.panel;

  /// 弹窗默认圆角（对齐 OS4 MiuixGlassDialog）。
  static const double dialogRadius = AppRadii.dialog;

  /// 底部面板默认顶部圆角。
  static const double sheetRadius = AppRadii.sheet;

  /// 统一液态玻璃卡片底色（与背景拉开明确明度差：浅色通透亮白浮出、深色墨炭分层）。
  static Color cardFillColor(
    BuildContext context, {
    required bool hasAmbientBackdrop,
    double? opacityOverride,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = AppColors.of(context);
    final defaultAlpha = hasAmbientBackdrop
        ? (isDark ? 0.54 : 0.64)
        : (isDark ? 0.90 : 0.96);
    final alpha = (opacityOverride ?? defaultAlpha).clamp(0.0, 1.0);
    return (isDark ? c.surface : Colors.white).withValues(alpha: alpha);
  }

  /// 玻璃卡片外圈极细轮廓线（保证在浅灰/浅渐变底上轮廓始终利落不混色）。
  static Color cardOuterContour(Brightness brightness) {
    return brightness == Brightness.dark
        ? Colors.black.withValues(alpha: 0.36)
        : Colors.black.withValues(alpha: 0.055);
  }

  /// 顶部柔光渐变（让玻璃面板上方微微提亮、具备通透厚度感）。
  static LinearGradient cardTopSheenGradient(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.42, 1.0],
      colors: isDark
          ? [
              Colors.white.withValues(alpha: 0.08),
              Colors.white.withValues(alpha: 0.02),
              Colors.transparent,
            ]
          : [
              Colors.white.withValues(alpha: 0.55),
              Colors.white.withValues(alpha: 0.14),
              Colors.white.withValues(alpha: 0.0),
            ],
    );
  }

  /// 左上/顶部定向镜面高光描边渐变（还原 MeowPlayer / 液态玻璃边缘亮线）。
  static LinearGradient cardRimGradient(
    Brightness brightness, {
    bool strong = false,
  }) {
    final isDark = brightness == Brightness.dark;
    if (isDark) {
      return LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.35, 0.72, 1.0],
        colors: [
          Colors.white.withValues(alpha: strong ? 0.34 : 0.24),
          Colors.white.withValues(alpha: strong ? 0.14 : 0.09),
          Colors.white.withValues(alpha: 0.04),
          Colors.white.withValues(alpha: strong ? 0.12 : 0.07),
        ],
      );
    }
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.38, 0.75, 1.0],
      colors: [
        Colors.white.withValues(alpha: strong ? 0.98 : 0.92),
        Colors.white.withValues(alpha: strong ? 0.56 : 0.44),
        Colors.black.withValues(alpha: strong ? 0.05 : 0.04),
        Colors.white.withValues(alpha: strong ? 0.45 : 0.32),
      ],
    );
  }

  /// 统一柔和落地影（双层：近距接触影定轮廓 + 远距柔影托起立体感）。
  static List<BoxShadow> cardShadow(
    Brightness brightness, {
    bool elevated = false,
  }) {
    final isDark = brightness == Brightness.dark;
    if (isDark) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: elevated ? 0.42 : 0.28),
          blurRadius: elevated ? 32 : 20,
          offset: Offset(0, elevated ? 12 : 6),
          spreadRadius: -4,
        ),
      ];
    }
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: elevated ? 0.085 : 0.055),
        blurRadius: elevated ? 28 : 20,
        offset: Offset(0, elevated ? 10 : 6),
        spreadRadius: -3,
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: elevated ? 0.04 : 0.028),
        blurRadius: 6,
        offset: const Offset(0, 2),
        spreadRadius: -1,
      ),
    ];
  }

  /// 播放器主封面立体柔影（光从左上来、影子柔和落在下方）。
  static List<BoxShadow> coverShadow(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
        blurRadius: 36,
        offset: const Offset(0, 18),
        spreadRadius: -6,
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.08),
        blurRadius: 12,
        offset: const Offset(0, 4),
        spreadRadius: -2,
      ),
    ];
  }

  /// 播放器玻璃按钮填充色。
  static Color playerGlassFill(Brightness brightness, {bool primary = false}) {
    final isDark = brightness == Brightness.dark;
    if (isDark) {
      return Colors.white.withValues(alpha: primary ? 0.18 : 0.09);
    }
    return Colors.white.withValues(alpha: primary ? 0.68 : 0.42);
  }

  /// 底栏与迷你播放器共用的 iOS 27 液态玻璃材质（对齐 reader 项目）。
  static LiquidGlassSettings navigationSettings(BuildContext context) =>
      LiquidGlassSettings.ios27(context);

  /// HyperOS 4 仿生液态玻璃样式（开启折射、边缘透镜弯曲与方向性高光）。
  ///
  /// 用于底栏、迷你播放器、悬浮玻璃按钮等需要真液态玻璃质感的前景浮层。
  static MiuixGlassStyle bionicStyle(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark
        ? MiuixGlassStyles.commonMediumRegularDark
        : MiuixGlassStyles.bionicMediumThin;
  }

  /// 栏与悬浮面板使用的标准 OS4 玻璃材质。
  static MiuixGlassMaterial barMaterial(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MiuixGlassMaterials.puredThinGlass(isDark);
  }

  /// 弹窗 / 浮层使用的标准 OS4 玻璃材质。
  static MiuixGlassMaterial overlayMaterial(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MiuixGlassMaterials.popupViewGlass(isDark);
  }

  /// 底部抽屉使用的标准 OS4 玻璃材质。
  static MiuixGlassMaterial sheetMaterial(BuildContext context) {
    return MiuixGlassBottomSheetDefaults.material(context);
  }

  /// 标准 OS4 玻璃高光描边。
  static MiuixGlassStroke stroke(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MiuixGlassStrokes.forTheme(isDark);
  }

  /// 小尺寸控件（如玻璃图标按钮）使用的 OS4 高光描边。
  static MiuixGlassStroke smallStroke(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MiuixGlassStrokes.small(isDark);
  }

  /// 把应用当前的 Material [ThemeData] 与 [AppColors] 桥接为 [MiuixThemeData]，
  /// 让所有 `Miuix*` / `MiuixGlass*` 组件实时跟随动态取色、自选主题色与深浅模式。
  static MiuixThemeData buildMiuixThemeData(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final c =
        theme.extension<AppColors>() ??
        AppColors.forBrightness(theme.brightness);
    final baseColors = isDark ? darkColorScheme() : lightColorScheme();
    final colors = baseColors.copy(
      primary: scheme.primary,
      onPrimary: scheme.onPrimary,
      primaryVariant: scheme.primaryContainer,
      onPrimaryVariant: scheme.onPrimaryContainer,
      primaryContainer: scheme.primaryContainer,
      onPrimaryContainer: scheme.onPrimaryContainer,
      error: c.danger,
      onError: scheme.onError,
      errorContainer: c.dangerBg,
      onErrorContainer: c.danger,
      background: c.bg,
      onBackground: c.text,
      onBackgroundVariant: c.muted,
      surface: c.bg,
      onSurface: c.text,
      surfaceVariant: c.mediaBg,
      onSurfaceSecondary: c.text.withValues(alpha: 0.8),
      onSurfaceVariantSummary: c.muted,
      onSurfaceVariantActions: c.muted,
      surfaceContainer: c.surface,
      onSurfaceContainer: c.text,
      onSurfaceContainerVariant: c.muted,
      surfaceContainerHigh: c.mediaBg,
      onSurfaceContainerHigh: c.text,
      surfaceContainerHighest: c.mediaBg,
      onSurfaceContainerHighest: c.text,
      outline: c.line,
      dividerLine: c.line,
    );
    return MiuixThemeData(
      colors: colors,
      textStyles: defaultTextStyles(),
      brightness: theme.brightness,
    );
  }
}

/// 向下传递当前页面的 [MiuixBackdrop]，供玻璃顶栏、玻璃底栏、迷你播放器、
/// 按钮与弹层采样页面背景，避免重复创建捕获层或形成自采样循环。
class AppGlassBackdropScope extends InheritedWidget {
  const AppGlassBackdropScope({
    super.key,
    required this.backdrop,
    required super.child,
  });

  final MiuixBackdrop? backdrop;

  static MiuixBackdrop? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppGlassBackdropScope>()
        ?.backdrop;
  }

  @override
  bool updateShouldNotify(AppGlassBackdropScope oldWidget) {
    return backdrop != oldWidget.backdrop;
  }
}

/// 统一液态玻璃表面容器：连续圆角 + 半透微染 + 顶部柔光 + 左上定向镜面高光描边 + 柔和投影。
///
/// 当 [enableBlur] 为 true（如位于流光/壁纸背景、弹窗、底部抽屉或播放器之上）时，
/// 会开启轻量 `BackdropFilter` 高斯模糊；普通纯色列表页默认不开逐卡模糊以保证 120fps 滚动。
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = AppRadii.rPanel,
    this.padding,
    this.fillColor,
    this.enableGlass = true,
    this.enableBlur = false,
    this.blurSigma = 18,
    this.elevated = false,
    this.strongRim = false,
    this.showShadow = true,
    this.rimWidth = 1.0,
    this.borderColor,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? fillColor;
  final bool enableGlass;
  final bool enableBlur;
  final double blurSigma;
  final bool elevated;
  final bool strongRim;
  final bool showShadow;
  final double rimWidth;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final c = AppColors.of(context);
    final resolvedFill =
        fillColor ??
        (enableGlass
            ? AppGlass.cardFillColor(context, hasAmbientBackdrop: enableBlur)
            : c.surface);

    final content = padding != null
        ? Padding(padding: padding!, child: child)
        : child;
    Widget inner = ColoredBox(
      color: resolvedFill,
      child: enableGlass
          ? DecoratedBox(
              decoration: BoxDecoration(
                gradient: AppGlass.cardTopSheenGradient(brightness),
              ),
              child: content,
            )
          : content,
    );

    if (enableGlass && enableBlur && blurSigma > 0) {
      inner = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: inner,
      );
    }

    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: CustomPaint(
        foregroundPainter: enableGlass
            ? _SpecularRimPainter(
                borderRadius: borderRadius,
                gradient: AppGlass.cardRimGradient(
                  brightness,
                  strong: strongRim,
                ),
                strokeWidth: rimWidth,
              )
            : null,
        child: inner,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(
          color: enableGlass
              ? AppGlass.cardOuterContour(brightness)
              : (borderColor ?? c.line),
          width: 0.75,
        ),
        boxShadow: showShadow
            ? AppGlass.cardShadow(brightness, elevated: elevated)
            : null,
      ),
      child: clipped,
    );
  }
}

class _SpecularRimPainter extends CustomPainter {
  const _SpecularRimPainter({
    required this.borderRadius,
    required this.gradient,
    required this.strokeWidth,
  });

  final BorderRadius borderRadius;
  final Gradient gradient;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || strokeWidth <= 0) return;
    final rect = Offset.zero & size;
    final inset = strokeWidth / 2;
    final rrect = borderRadius.toRRect(rect).deflate(inset);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = gradient.createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_SpecularRimPainter oldDelegate) {
    return borderRadius != oldDelegate.borderRadius ||
        gradient != oldDelegate.gradient ||
        strokeWidth != oldDelegate.strokeWidth;
  }
}
