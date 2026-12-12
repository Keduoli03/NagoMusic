import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../app/state/settings_player_style_state.dart';
import '../../app/theme/player_art.dart';
import '../../app/theme/tokens.dart';

class ThemeStage extends StatefulWidget {
  const ThemeStage({
    super.key,
    required this.style,
    required this.cover,
    this.playing = false,
    this.progress = 0,
    this.lines = const [],
    this.active = 0,
  });
  final PlayerStylePreset style;
  final Widget cover;
  final bool playing;
  final double progress;
  final List<String> lines;
  final int active;

  @override
  State<ThemeStage> createState() => _ThemeStageState();
}

class _ThemeStageState extends State<ThemeStage>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: PlayerArt.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ThemeStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final running =
        widget.playing &&
        widget.style.capabilities.motion &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    final period = widget.style == PlayerStylePreset.pendolo
        ? PlayerArt.dialPeriod
        : PlayerArt.period;
    if (running && (!_phase.isAnimating || _phase.duration != period)) {
      _phase.duration = period;
      _phase.repeat();
    }
    if (!running && _phase.isAnimating) _phase.stop();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = RepaintBoundary(child: widget.cover);
    final style = widget.style;
    if (style == PlayerStylePreset.pendolo) {
      return RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, box) {
            final width = math.min(
              box.maxWidth,
              math.min(box.maxHeight * 1.16, PlayerArt.maxStage),
            );
            return Column(
              children: [
                SizedBox(
                  width: width,
                  height: width * .47,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _ClockHand(
                        _phase,
                        widget.progress,
                        Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: widget.lines.isEmpty
                      ? Center(
                          child: FractionallySizedBox(
                            heightFactor: .78,
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: ClipOval(child: cover),
                            ),
                          ),
                        )
                      : _DialLyrics(
                          lines: widget.lines,
                          active: widget.active,
                          animate: widget.playing,
                        ),
                ),
              ],
            );
          },
        ),
      );
    }
    final art = CustomPaint(
      painter: _StagePainter(
        style,
        _phase,
        widget.progress,
        widget.playing,
        Theme.of(context).brightness,
      ),
    );
    return RepaintBoundary(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: PlayerArt.maxStage),
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                switch (style) {
                  PlayerStylePreset.magazine => Row(
                    children: [
                      Expanded(
                        child: Center(
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Text(
                              'NAGO MUSIC',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.caption,
                            ),
                          ),
                        ),
                      ),
                      const VerticalDivider(
                        color: PlayerArt.copper,
                        thickness: PlayerArt.thinTrack,
                      ),
                      Expanded(
                        flex: 4,
                        child: Center(
                          child: AspectRatio(aspectRatio: 1, child: cover),
                        ),
                      ),
                    ],
                  ),
                  PlayerStylePreset.silk => AnimatedBuilder(
                    animation: _phase,
                    child: cover,
                    builder: (context, child) {
                      final angle = _phase.value * math.pi * 2;
                      return Transform.rotate(
                        angle: .08 * math.sin(angle),
                        child: ClipPath(
                          clipper: _SilkClip(angle),
                          child: ShaderMask(
                            blendMode: BlendMode.srcATop,
                            shaderCallback: (rect) => LinearGradient(
                              begin: Alignment(-1, math.cos(angle) * .4),
                              end: Alignment(1, math.sin(angle) * .35),
                              colors: const [
                                PlayerArt.glint,
                                Colors.transparent,
                                PlayerArt.shadow,
                                Colors.transparent,
                                PlayerArt.glint,
                                Colors.transparent,
                                PlayerArt.shadow,
                                PlayerArt.glint,
                              ],
                            ).createShader(rect),
                            child: child,
                          ),
                        ),
                      );
                    },
                  ),
                  PlayerStylePreset.vinyl => Stack(
                    fit: StackFit.expand,
                    children: [
                      art,
                      Align(
                        alignment: const Alignment(-1, .25),
                        child: FractionallySizedBox(
                          widthFactor: .51,
                          heightFactor: .51,
                          child: Transform.rotate(
                            angle: -.16,
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: PlayerArt.shadow,
                                    blurRadius: AppSpacing.md,
                                  ),
                                ],
                              ),
                              child: cover,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  PlayerStylePreset.cassette => Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(
                        child: FractionallySizedBox(
                          widthFactor: .95,
                          heightFactor: .617,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              borderRadius: AppRadii.rCard,
                              boxShadow: [PlayerArt.objectShadow],
                            ),
                            child: Image.asset(
                              'assets/player/tape.webp',
                              fit: BoxFit.fill,
                            ),
                          ),
                        ),
                      ),
                      art,
                      Align(
                        alignment: const Alignment(.02, .008),
                        child: FractionallySizedBox(
                          widthFactor: .24,
                          heightFactor: .24,
                          child: cover,
                        ),
                      ),
                    ],
                  ),
                  PlayerStylePreset.planet => art,
                  _ => cover,
                },
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SilkClip extends CustomClipper<Path> {
  const _SilkClip(this.angle);
  final double angle;
  @override
  Path getClip(Size size) {
    final path = Path();
    for (var index = 0; index <= 120; index++) {
      final fraction = index / 120;
      final offset =
          .12 +
          .06 * math.sin(8 * fraction + angle) +
          .025 * math.cos(14 * fraction - angle);
      if (index == 0) {
        path.moveTo(0, offset * size.height);
      } else {
        path.lineTo(fraction * size.width, offset * size.height);
      }
    }
    for (var index = 120; index >= 0; index--) {
      final fraction = index / 120;
      path.lineTo(
        fraction * size.width,
        (.86 + .08 * math.sin(7 * fraction + angle)) * size.height,
      );
    }
    return path..close();
  }

  @override
  bool shouldReclip(_SilkClip oldClipper) => angle != oldClipper.angle;
}

class _ClockHand extends CustomPainter {
  _ClockHand(this.phase, this.progress, this.tint) : super(repaint: phase);
  final Color tint;
  final Animation<double> phase;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / 500);
    canvas.translate(250, -56);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Rect.fromCircle(center: Offset.zero, radius: 267);
    const start = math.pi - .39;
    const span = math.pi - .78;
    final turn = phase.value * math.pi * 2;
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 222)),
    );
    for (final radius in [105.0, 176.0, 215.0]) {
      canvas.drawCircle(
        Offset.zero,
        radius,
        pen..color = tint.withValues(alpha: .16),
      );
    }
    void gear(
      double horizontal,
      double vertical,
      int teeth,
      double angle,
      double opacity,
    ) {
      final radius = teeth * 2.5;
      canvas.save();
      canvas.translate(horizontal, vertical);
      canvas.rotate(angle);
      pen
        ..color = tint.withValues(alpha: opacity)
        ..strokeWidth = 1.35;
      canvas.drawPath(_profile(teeth), pen);
      for (final ratio in [.85, .76, .26, .13]) {
        canvas.drawCircle(
          Offset.zero,
          radius * ratio,
          pen..strokeWidth = ratio == .85 ? 1.5 : .85,
        );
      }
      for (var spoke = 0; spoke < 6; spoke++) {
        canvas.drawLine(
          Offset(-2, radius * .26),
          Offset(-4, radius * .76),
          pen,
        );
        canvas.drawLine(Offset(2, radius * .26), Offset(4, radius * .76), pen);
        canvas.drawCircle(Offset(0, radius * .54), 1.3, pen);
        canvas.rotate(math.pi / 3);
      }
      canvas.restore();
    }

    gear(-170, 71, 24, 2 * turn, .45);
    gear(-79, 132, 20, -2.4 * turn + .14, .78);
    gear(0, 56, 24, 2 * turn, .84);
    gear(96, 93, 16, -3 * turn + .18, .56);
    gear(172, 85, 14, 24 / 7 * turn, .36);
    gear(35, 150, 16, -3 * turn, .94);
    canvas.restore();
    for (final radius in [223.0, 228.0, 260.0]) {
      canvas.drawCircle(
        Offset.zero,
        radius,
        pen
          ..color = tint.withValues(alpha: .64)
          ..strokeWidth = 1,
      );
    }
    for (var mark = -34; mark <= 34; mark++) {
      final angle = math.pi / 2 + mark * math.pi / 90;
      final major = mark % 5 == 0;
      canvas.drawLine(
        Offset.fromDirection(angle, major ? 233 : 246),
        Offset.fromDirection(angle, 256),
        pen
          ..color = tint.withValues(alpha: major ? .95 : .51)
          ..strokeWidth = major ? 1.8 : 1,
      );
      if (major) {
        canvas.drawCircle(
          Offset.fromDirection(angle, 240),
          2.5,
          Paint()..color = tint,
        );
      }
    }
    canvas.drawArc(
      path,
      start,
      -span,
      false,
      pen..color = tint.withValues(alpha: .24),
    );
    canvas.drawArc(
      path,
      start,
      -span * progress,
      false,
      pen
        ..color = tint
        ..strokeWidth = 2,
    );
    final marker = Offset.fromDirection(start - span * progress, 267);
    canvas.drawCircle(marker, 6, Paint()..color = tint.withValues(alpha: .25));
    canvas.drawCircle(marker, 3, Paint()..color = tint);
    canvas.drawLine(
      const Offset(0, 56),
      const Offset(0, 283),
      pen
        ..color = tint
        ..strokeWidth = 1.6,
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 272)
        ..lineTo(4, 279)
        ..lineTo(0, 287)
        ..lineTo(-4, 279)
        ..close(),
      Paint()..color = tint,
    );
  }

  static final _profiles = <int, Path>{};
  static Path _profile(int teeth) => _profiles.putIfAbsent(teeth, () {
    final radius = teeth * 2.5;
    final pitch = math.pi * 2 / teeth;
    final path = Path()..moveTo(radius - 3, 0);
    for (var tooth = 0; tooth < teeth; tooth++) {
      for (final point in const [
        (.13, -3),
        (.28, 3),
        (.63, 3),
        (.78, -3),
        (1.0, -3),
      ]) {
        final position = Offset.fromDirection(
          (tooth + point.$1) * pitch,
          radius + point.$2,
        );
        path.lineTo(position.dx, position.dy);
      }
    }
    return path..close();
  });

  @override
  bool shouldRepaint(_ClockHand oldDelegate) =>
      tint != oldDelegate.tint ||
      progress != oldDelegate.progress ||
      phase != oldDelegate.phase;
}

class _DialLyrics extends StatelessWidget {
  const _DialLyrics({
    required this.lines,
    required this.active,
    required this.animate,
  });
  final List<String> lines;
  final int active;
  final bool animate;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final extent =
          MediaQuery.textScalerOf(context).scale(PlayerArt.dialText.fontSize!) *
          1.3;
      final limit = ((box.maxHeight - AppSpacing.lg) / extent).floor();
      final current = lines[active].trim();
      final tint = Theme.of(context).colorScheme.primary;
      final emphasis = PlayerArt.dialText.on(
        Color.lerp(tint, Theme.of(context).colorScheme.onSurface, .45)!,
      );
      final duration = animate && !MediaQuery.disableAnimationsOf(context)
          ? AppMotion.slow
          : Duration.zero;
      if (limit < 4 ||
          current.characters.length > limit ||
          RegExp('[a-zA-Z]').hasMatch(current) ||
          box.maxWidth < extent * 7) {
        return Center(
          child: Padding(
            padding: AppSpacing.page,
            child: AnimatedSwitcher(
              duration: duration,
              child: Text(
                current,
                key: ValueKey(active),
                textAlign: TextAlign.center,
                maxLines: math.max(1, limit),
                overflow: TextOverflow.ellipsis,
                style: emphasis,
              ),
            ),
          ),
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          for (
            var index = math.max(0, active - 1);
            index <= math.min(active + 1, lines.length - 1);
            index++
          )
            TweenAnimationBuilder<double>(
              key: ValueKey(index),
              duration: duration,
              curve: AppMotion.curve,
              tween: Tween(end: (index - active).toDouble()),
              builder: (context, distance, child) => Transform.translate(
                offset: Offset(distance * box.maxWidth * .19, 0),
                child: Transform.rotate(
                  angle: -distance * .24,
                  alignment: Alignment.topCenter,
                  child: child,
                ),
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: AppSpacing.vSm,
                  child: Text(
                    lines[index].trim().characters.join('\n'),
                    textAlign: TextAlign.center,
                    maxLines: limit,
                    overflow: TextOverflow.ellipsis,
                    style: active == index
                        ? emphasis
                        : PlayerArt.dialSecondary.on(
                            tint.withValues(alpha: .62),
                          ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _StagePainter extends CustomPainter {
  final Brightness brightness;
  _StagePainter(
    this.style,
    this.phase,
    this.progress,
    this.playing,
    this.brightness,
  ) : super(repaint: phase);
  final PlayerStylePreset style;
  final Animation<double> phase;
  final double progress;
  final bool playing;
  double get turn => phase.value * math.pi * 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.scale(size.shortestSide / 400);
    switch (style) {
      case PlayerStylePreset.vinyl:
        _vinyl(canvas);
      case PlayerStylePreset.cassette:
        _cassette(canvas);
      case PlayerStylePreset.planet:
        _planet(canvas);
      default:
        break;
    }
  }

  void _vinyl(Canvas canvas) {
    const center = Offset(218, 200);
    final disc = Rect.fromCircle(center: center, radius: 159);
    canvas.drawShadow(Path()..addOval(disc), PlayerArt.ink, 8, true);
    canvas.drawOval(
      disc,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            PlayerArt.ink,
            PlayerArt.rim,
            PlayerArt.ink,
            PlayerArt.ink,
            PlayerArt.rim,
            PlayerArt.ink,
          ],
          transform: GradientRotation(.35),
        ).createShader(disc),
    );
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .6
      ..color = PlayerArt.shadow;
    for (var radius = 57.0; radius < 159; radius += 2) {
      canvas.drawCircle(center, radius, groove);
    }
    canvas.drawCircle(center, 53, Paint()..color = PlayerArt.copper);
    canvas.drawCircle(
      center,
      157,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..shader = SweepGradient(
          transform: GradientRotation(turn),
          colors: const [
            PlayerArt.rim,
            PlayerArt.silver,
            PlayerArt.rim,
            PlayerArt.ink,
            PlayerArt.reflection,
            PlayerArt.rim,
          ],
        ).createShader(disc),
    );
    canvas.drawCircle(
      center,
      101,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 91
        ..shader = SweepGradient(
          transform: GradientRotation(.2 + .06 * math.sin(turn)),
          colors: const [
            Colors.transparent,
            PlayerArt.glint,
            Colors.transparent,
            Colors.transparent,
            PlayerArt.glint,
            Colors.transparent,
          ],
          stops: const [0, .06, .14, .49, .56, .64],
        ).createShader(disc),
    );
    canvas.drawCircle(center, 5, Paint()..color = PlayerArt.silver);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 44),
      turn,
      1.5,
      false,
      groove
        ..strokeWidth = 3
        ..color = PlayerArt.paper,
    );
    canvas.save();
    canvas.translate(365, 64);
    canvas.rotate(playing ? .11 + .32 * progress : -.12);
    const metal = LinearGradient(
      colors: [
        PlayerArt.ink,
        PlayerArt.reflection,
        PlayerArt.paper,
        PlayerArt.silver,
        PlayerArt.rim,
        PlayerArt.ink,
      ],
    );
    void sleeve(double width, double top, double length) {
      final rect = Rect.fromLTWH(-width / 2, top, width, length);
      final shape = Path()
        ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)));
      canvas.drawShadow(shape, PlayerArt.ink, 4, true);
      canvas.drawPath(shape, Paint()..shader = metal.createShader(rect));
    }

    final joint = Rect.fromCircle(center: Offset.zero, radius: 25);
    canvas.drawShadow(Path()..addOval(joint), PlayerArt.ink, 6, true);
    canvas.drawOval(joint, Paint()..shader = metal.createShader(joint));
    canvas.drawCircle(Offset.zero, 21, Paint()..color = PlayerArt.ink);
    sleeve(9, -50, 222);
    sleeve(26, -41, 23);
    sleeve(21, -14, 32);
    canvas.translate(0, 170);
    canvas.rotate(.48);
    sleeve(9, -2, 29);
    sleeve(19, 22, 37);
    for (final offset in [32.0, 45.0]) {
      canvas.drawCircle(Offset(0, offset), 3, Paint()..color = PlayerArt.ink);
    }
    canvas.drawRect(
      const Rect.fromLTWH(-5, 59, 10, 6),
      Paint()..color = PlayerArt.copper,
    );
    canvas.restore();
  }

  void _cassette(Canvas canvas) {
    final paint = Paint();
    for (final left in [true, false]) {
      final horizontal = left ? 119.0 : 281.0;
      canvas.save();
      canvas.translate(horizontal, 186);
      canvas.scale(.65);
      canvas.drawCircle(
        Offset.zero,
        32 + 9 * (left ? 1 - progress : progress),
        paint..color = PlayerArt.shadow,
      );
      canvas.drawCircle(Offset.zero, 28, paint..color = PlayerArt.silver);
      canvas.drawCircle(Offset.zero, 19, paint..color = PlayerArt.rim);
      canvas.rotate(turn * 2);
      for (var tooth = 0; tooth < 6; tooth++) {
        canvas.drawRect(
          const Rect.fromLTWH(-3, 14, 6, 8),
          paint..color = PlayerArt.paper,
        );
        canvas.rotate(math.pi / 3);
      }
      canvas.restore();
    }
  }

  void _planet(Canvas canvas) {
    canvas.translate(200, 200);
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var band = 0; band < 36; band++) {
      final latitude = (band - 17.5) * math.pi / 37;
      final radius = 165 * math.cos(latitude);
      final points = <Offset>[];
      final distant = <Offset>[];
      final count = (radius * .72).round();
      for (var index = 0; index < count; index++) {
        final angle = index * 2 * math.pi / count + turn + band * .1;
        final depth = math.sin(angle);
        final wave = math.sin(3 * angle + turn + latitude * 5) * radius * .12;
        (depth < 0 ? distant : points).add(
          Offset(
            radius * math.cos(angle),
            154 * math.sin(latitude) + wave + depth * radius * .28,
          ),
        );
      }
      paint
        ..color = Color.lerp(
          brightness == Brightness.light ? PlayerArt.dayCyan : PlayerArt.cyan,
          brightness == Brightness.light
              ? PlayerArt.dayCopper
              : PlayerArt.copper,
          (1 + math.sin(latitude * 7 + turn)) / 2,
        )!
        ..strokeWidth = band % 5 == 0 ? 3 : 1.65;
      if (band % 5 == 0) {
        canvas.drawPoints(
          ui.PointMode.points,
          points,
          Paint()
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 7
            ..color = paint.color.withValues(alpha: .1),
        );
      }
      canvas.drawPoints(ui.PointMode.points, points, paint);
      canvas.drawPoints(
        ui.PointMode.points,
        distant,
        paint
          ..color = paint.color.withValues(alpha: .4)
          ..strokeWidth = 1.4,
      );
    }
  }

  @override
  bool shouldRepaint(_StagePainter oldDelegate) =>
      brightness != oldDelegate.brightness ||
      style != oldDelegate.style ||
      progress != oldDelegate.progress ||
      playing != oldDelegate.playing ||
      phase != oldDelegate.phase;
}
