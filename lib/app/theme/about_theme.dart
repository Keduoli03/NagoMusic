import 'package:flutter/material.dart';

abstract final class AboutTheme {
  static const cycle = Duration(seconds: 18);
  static const iconSize = 112.0;
  static const heroFraction = 0.59;
  static const fadeFraction = 0.46;
  static const name = TextStyle(
    fontSize: 38,
    height: 1.2,
    fontWeight: FontWeight.w900,
  );

  static Color tint(double hue, bool dark) => HSLColor.fromAHSL(
    1,
    hue % 360,
    dark ? .42 : .86,
    dark ? .19 : .91,
  ).toColor();

  static LinearGradient sky(double hue, bool dark, Color base, double fade) {
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        for (final shift in [0, 78, 155])
          Color.lerp(tint(hue + shift, dark), base, fade)!,
      ],
    );
  }

  static LinearGradient shimmer(Color primary, Color surface, double phase) {
    final center = phase * 3 - 1.5;
    return LinearGradient(
      begin: Alignment(center - .42, -.1),
      end: Alignment(center + .42, .1),
      colors: [primary, Color.lerp(primary, surface, .56)!, primary],
    );
  }

  static double panelOpacity(double fade) => .55 + .45 * fade;
}
