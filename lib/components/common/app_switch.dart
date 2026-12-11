import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../app/services/haptic_service.dart';

/// 全 App 统一的开关 —— 基于 `flutter_miuix` 的 `MiuixSwitch`。
///
/// 保留原有 `activeColor` / `scale` 契约与触感反馈；`onChanged` 传 null 即禁用态。
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.scale = 1.0,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 打开态轨道色，默认当前主题的 `MiuixTheme.colors.primary`。
  final Color? activeColor;

  /// 整体缩放（0.85 之类），用于个别紧凑场景。默认 1。
  final double scale;

  @override
  Widget build(BuildContext context) {
    final baseColors = MiuixSwitchDefaults.switchColors(context);
    final resolvedColors = activeColor == null
        ? baseColors
        : MiuixSwitchColors(
            checkedThumbColor: baseColors.checkedThumbColor,
            uncheckedThumbColor: baseColors.uncheckedThumbColor,
            disabledCheckedThumbColor: baseColors.disabledCheckedThumbColor,
            disabledUncheckedThumbColor: baseColors.disabledUncheckedThumbColor,
            checkedTrackColor: activeColor!,
            uncheckedTrackColor: baseColors.uncheckedTrackColor,
            disabledCheckedTrackColor: activeColor!.withValues(alpha: 0.4),
            disabledUncheckedTrackColor: baseColors.disabledUncheckedTrackColor,
          );

    Widget sw = MiuixSwitch(
      value: value,
      enabled: onChanged != null,
      colors: resolvedColors,
      onChanged: onChanged == null
          ? null
          : (next) {
              Haptics.tap();
              onChanged!(next);
            },
    );

    if (scale != 1.0) {
      sw = Transform.scale(scale: scale, child: sw);
    }
    return sw;
  }
}
