import 'package:flutter/material.dart';
import 'package:morphnext/morphnext.dart';

import '../../app/theme/app_icon_size.dart';
import '../../app/theme/app_icons.dart';
import '../../app/theme/app_motion.dart';

class FavoriteIcon extends StatelessWidget {
  const FavoriteIcon({
    super.key,
    required this.selected,
    required this.animate,
    this.color,
  });
  final bool selected;
  final bool animate;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final icon = selected ? AppIconsFilled.heart : AppIcons.heart;
    final label = selected ? '取消喜欢' : '喜欢';
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      return Icon(
        icon,
        size: AppIconSize.navigation,
        color: color,
        semanticLabel: label,
      );
    }
    return AnimatedMorphIcon(
      icon: icon,
      size: AppIconSize.navigation,
      color: color,
      semanticLabel: label,
      engine: MorphEngine.contour,
      spring: MorphSprings.smooth,
    );
  }
}

class ExpandChevron extends StatelessWidget {
  const ExpandChevron(this.expanded, {super.key, this.color});
  final bool expanded;
  final Color? color;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: expanded ? .5 : 0,
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.base,
    curve: AppMotion.curve,
    child: Icon(
      AppIcons.chevronDown,
      size: AppIconSize.auxiliary,
      color: color,
    ),
  );
}
