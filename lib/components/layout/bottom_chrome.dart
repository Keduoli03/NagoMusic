import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 屏幕底部那一整块东西 —— 迷你播放器 + 液态玻璃导航栏 —— 的共享尺寸与收起状态。
///
/// 布局由 `liquid_glass_widgets` 的 `GlassTabBar.minimizable` 直接驱动：
/// 展开时迷你播放器位于底栏上方，下滑页面时底栏自动收成当前 Tab 圆钮，
/// 迷你播放器同时缩短滑入同一行，与右侧搜索圆钮并排。
abstract final class BottomChrome {
  /// 展开时底栏胶囊高度。
  static const double barHeight = 56;

  /// 收起后圆形按钮的直径。
  static const double minimizedBarHeight = 52;

  /// 迷你播放器高度（与收起后圆钮同高，保证同行严丝合缝对齐）。
  static const double accessoryHeight = 52;

  /// 迷你播放器与底栏之间的竖向间距。
  static const double accessorySpacing = 6;

  /// 胶囊离屏幕底边（安全区之上）的留白。
  static const double verticalPadding = 6;

  /// 底部区域**展开时**占用的总高度（不含系统手势区）。
  static double height({required bool withMiniPlayer}) {
    final pill = barHeight + verticalPadding * 2;
    if (!withMiniPlayer) return pill;
    return pill + accessorySpacing + accessoryHeight;
  }

  /// 全局唯一的下滑收起控制器（四个主页面共享）。
  static final GlassTabBarMinimizeController minimize =
      GlassTabBarMinimizeController(
        behavior: GlassBarMinimizeBehavior.onScrollDown,
      );
}
