import '../../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_icons.dart';
import '../../../app/theme/app_spacing.dart';

/// 全 App 统一顶栏（Miuix 风格返回键 + 透明/实底自适应）。
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget>? actions;
  final bool? centerTitle;
  final bool showBackButton;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double elevation;
  final double? height;
  final double? leadingWidth;
  final double? titleSpacing;
  final PreferredSizeWidget? bottom;

  /// 底部 0.5px hairline。透明顶栏下默认不画（内容会从它下面滚过去）。
  final bool showDivider;

  const AppTopBar({
    super.key,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions,
    this.centerTitle,
    this.showBackButton = true,
    this.backgroundColor,
    this.foregroundColor,
    this.elevation = 0,
    this.height,
    this.leadingWidth,
    this.titleSpacing,
    this.bottom,
    this.showDivider = false,
  });

  static const double _defaultHeight = 56;

  @override
  Size get preferredSize => Size.fromHeight(
    (height ?? _defaultHeight) +
        (bottom?.preferredSize.height ?? 0) +
        (showDivider ? 0.5 : 0),
  );

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final fg = foregroundColor ?? c.text;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
    );

    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final effectiveLeading =
        leading ??
        (showBackButton && canPop
            ? Center(
                child: Tooltip(
                  message: MaterialLocalizations.of(context).backButtonTooltip,
                  child: MiuixIconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    minWidth: AppIconSize.tapTarget,
                    minHeight: AppIconSize.tapTarget,
                    child: Icon(
                      AppIcons.chevronLeft,
                      size: AppIconSize.navigation,
                      color: fg,
                    ),
                  ),
                ),
              )
            : null);

    final PreferredSizeWidget? bottomBar;
    if (!showDivider) {
      bottomBar = bottom;
    } else {
      final line = Container(height: 0.5, color: c.line);
      final inner = bottom;
      bottomBar = PreferredSize(
        preferredSize: Size.fromHeight(
          0.5 + (inner?.preferredSize.height ?? 0),
        ),
        child: inner == null
            ? line
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [inner, line],
              ),
      );
    }

    return AppBar(
      title:
          titleWidget ??
          (title != null
              ? Text(
                  title!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: fg,
                    letterSpacing: 0.1,
                    height: 1.15,
                  ),
                )
              : null),
      leading: effectiveLeading,
      leadingWidth: leadingWidth ?? AppIconSize.tapTarget,
      actions: actions,
      centerTitle: centerTitle ?? false,
      titleSpacing:
          titleSpacing ??
          (effectiveLeading != null
              ? AppSpacing.xs
              : showBackButton
              ? null
              : AppSpacing.lg + AppSpacing.xs),
      automaticallyImplyLeading: false,
      backgroundColor: backgroundColor ?? Colors.transparent,
      foregroundColor: fg,
      elevation: elevation,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: height ?? _defaultHeight,
      bottom: bottomBar,
      systemOverlayStyle: overlayStyle,
    );
  }
}
