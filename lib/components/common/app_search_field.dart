import '../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_icons.dart';
import '../../app/theme/app_radii.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// 紧凑搜索输入框，可直接放进 [AppTopBar] 的 `titleWidget`，与返回键、右侧操作
/// 按钮严格中线对齐，采用干净的胶囊表面色，避免顶栏内出现割裂的玻璃描边。
class AppSearchField extends StatefulWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText = '搜索',
    this.autofocus = false,
    this.height = 38,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final bool autofocus;

  /// 输入框净高。顶栏 56 高，留 38 上下各余 9。
  final double height;

  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// 点清空按钮时额外要做的事（清空 controller 由本组件负责）。
  final VoidCallback? onClear;

  @override
  State<AppSearchField> createState() => _AppSearchFieldState();
}

class _AppSearchFieldState extends State<AppSearchField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  void _clear() {
    widget.controller.clear();
    widget.onChanged?.call('');
    widget.onClear?.call();
    widget.focusNode?.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasText = widget.controller.text.isNotEmpty;
    final fillColor = Color.alphaBlend(
      c.text.withValues(alpha: isDark ? 0.14 : 0.085),
      c.surface,
    );

    return Container(
      height: widget.height,
      margin: const EdgeInsets.only(right: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: AppRadii.rPill,
        border: Border.all(
          color: c.text.withValues(alpha: isDark ? 0.08 : 0.06),
          width: 0.5,
        ),
      ),
      child: Row(
        children: [
          Icon(AppIcons.search, size: AppIconSize.row, color: c.muted),
          AppSpacing.wGapSm,
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              textInputAction: TextInputAction.search,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              style: AppTypography.body.on(c.text),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                fillColor: Colors.transparent,
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: widget.hintText,
                hintStyle: AppTypography.body.on(c.muted),
              ),
            ),
          ),
          if (hasText)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _clear,
              child: Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                child: Icon(
                  AppIcons.close,
                  size: AppIconSize.auxiliary,
                  color: c.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
