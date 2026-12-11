import 'pref_entry.dart';

/// 底栏外观。[liquidGlass] 由 `flutter_miuix` 的 HyperOS 4 `MiuixGlassNavigationBar` 渲染：
/// 液态玻璃折射底色 + 连续滑动指示器，支持按下即选与跨项拖拽切 Tab。
enum AppBottomBarStyle { standard, liquidGlass }

class AppLayoutSettings {
  static final bottomBarStyle = PrefEntry.enumeration<AppBottomBarStyle>(
    'setting_bottom_bar_style',
    values: AppBottomBarStyle.values,
    defaultValue: AppBottomBarStyle.liquidGlass,
  );

  static final _group = PrefGroup([bottomBarStyle]);

  static Future<void> ensureLoaded() => _group.ensureLoaded();

  static Future<void> setBottomBarStyle(AppBottomBarStyle style) =>
      bottomBarStyle.set(style);
}
