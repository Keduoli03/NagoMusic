import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../app/theme/about_style.dart';

class AboutBackdrop extends StatefulWidget {
  const AboutBackdrop({super.key});

  @override
  State<AboutBackdrop> createState() => _AboutBackdropState();
}

class _AboutBackdropState extends State<AboutBackdrop>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = Theme.of(context).brightness == Brightness.dark
        ? AboutStyle.darkPeriod
        : AboutStyle.lightPeriod;
    if (_phase.duration != duration) {
      _phase.stop();
      _phase.duration = duration;
    }
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _phase.stop();
    } else if (!_phase.isAnimating) {
      _phase.repeat();
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _FlowPainter(
          _phase,
          dark ? AboutStyle.dark : AboutStyle.light,
        ),
      ),
    );
  }
}

class _FlowPainter extends CustomPainter {
  _FlowPainter(this.phase, this.colors) : super(repaint: phase);
  final Animation<double> phase;
  final List<List<Color>> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final stage = phase.value * colors.length;
    final index = stage.floor() % colors.length;
    final next = (index + 1) % colors.length;
    final hold = colors == AboutStyle.dark ? 4 / 5.5 : 2.5 / 4;
    final mix = Curves.easeInOut.transform(
      ((stage % 1 - hold) / (1 - hold)).clamp(0.0, 1.0),
    );
    final t = phase.value * 2 * math.pi;
    canvas.drawColor(
      Color.lerp(colors[index].first, colors[next].first, mix)!,
      BlendMode.src,
    );
    for (var i = 0; i < AboutStyle.anchors.length; i++) {
      final anchor = AboutStyle.anchors[i];
      final angle = t + i * math.pi / 2;
      final center = Offset(
        size.width * (anchor.dx + .13 * math.sin(angle)),
        size.height * (anchor.dy + .13 * math.cos(angle)),
      );
      final color = Color.lerp(colors[index][i], colors[next][i], mix)!;
      canvas.drawRect(
        bounds,
        Paint()
          ..shader = ui.Gradient.radial(center, size.longestSide * .76, [
            color,
            color.withValues(alpha: 0),
          ]),
      );
    }
  }

  @override
  bool shouldRepaint(_FlowPainter oldDelegate) =>
      colors != oldDelegate.colors || phase != oldDelegate.phase;
}
