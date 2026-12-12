import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// 全 App 统一的带标签滑块 —— 基于 `flutter_miuix` 的 `MiuixSlider`。
class LabeledSlider extends StatelessWidget {
  const LabeledSlider({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChangeEnd,
    this.divisions,
    this.label,
    this.tickCount,
    this.valueText,
    this.description,
    this.titleWidth = 90,
    this.titleFontSize = 15,
    this.padding,
  });

  final String title;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final int? tickCount;
  final String? valueText;
  final String? description;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double titleWidth;
  final double titleFontSize;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final displayValue = (valueText ?? '').trim().isEmpty ? null : valueText;
    final detail = (description ?? '').trim().isEmpty ? null : description;
    final clampedValue = value.clamp(min, max).toDouble();

    return Padding(
      padding: padding ?? EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: titleWidth,
                child: Text(title, style: TextStyle(fontSize: titleFontSize)),
              ),
              const Spacer(),
              if (displayValue != null)
                Text(
                  displayValue,
                  style: TextStyle(
                    fontSize: titleFontSize,
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          MiuixSlider(
            value: clampedValue,
            min: min,
            max: max,
            steps: divisions ?? 0,
            showKeyPoints: (divisions ?? 0) > 0 && (divisions ?? 0) <= 10,
            onValueChanged: onChanged,
            onValueChangeFinished: onChangeEnd == null
                ? null
                : () => onChangeEnd!(clampedValue),
          ),
          if (detail != null) ...[
            const SizedBox(height: 8),
            Text(
              detail,
              style: TextStyle(
                fontSize: 13,
                color: colors.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
