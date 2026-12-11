import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../app/theme/app_colors.dart';

/// 浅色 / 深色 / 跟随系统 三选一主题模式选择器（基于 OS4 `MiuixGlassSegmentedTabRow`，
/// 带平滑滑动指示器动画，轨道融入卡片底色）。
class ThemeModeSelector extends StatelessWidget {
  final ThemeMode selected;
  final ValueChanged<ThemeMode> onChanged;

  const ThemeModeSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  static const List<ThemeMode> _modes = [
    ThemeMode.system,
    ThemeMode.light,
    ThemeMode.dark,
  ];

  static String labelOf(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return '浅色';
      case ThemeMode.dark:
        return '深色';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = AppColors.of(context);
    final selectedIndex = _modes.indexOf(selected).clamp(0, _modes.length - 1);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: MiuixGlassSegmentedTabRow(
        tabs: _modes.map(labelOf).toList(growable: false),
        selectedIndex: selectedIndex,
        onSelect: (index) => onChanged(_modes[index]),
        height: 40,
        trackColor: c.mediaBg,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
        selectedContentColor: scheme.primary,
        contentColor: c.muted,
        showStroke: false,
        shadow: null,
      ),
    );
  }
}
