import 'package:flutter/material.dart';
import 'package:morphnext/morphnext.dart';

import '../../app/theme/app_icons.dart';

/// Transport controls share one reversible path animation for play and pause.
class TransportIcon extends StatelessWidget {
  const TransportIcon(
    this.icon, {
    super.key,
    required this.size,
    required this.color,
  });

  final IconData icon;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (icon != AppIconsFilled.play && icon != AppIconsFilled.pause) {
      return Icon(icon, size: size, color: color);
    }
    final label = icon == AppIconsFilled.pause ? '暂停' : '播放';
    if (MediaQuery.disableAnimationsOf(context)) {
      return Icon(icon, size: size, color: color, semanticLabel: label);
    }
    return AnimatedMorphIcon(
      icon: icon,
      size: size,
      color: color,
      semanticLabel: label,
      engine: MorphEngine.contour,
      spring: MorphSprings.smooth,
    );
  }
}
