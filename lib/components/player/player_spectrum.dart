import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;

import '../../app/services/log/log.dart';
import '../../app/services/player_service.dart';
import '../../app/state/settings_player_style_state.dart';
import '../../app/theme/player_art.dart';
import '../feedback/app_toast.dart';

bool get supportsSpectrum =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<void> setSpectrum(BuildContext context, bool enabled) async {
  try {
    if (enabled) {
      final permission = await Permission.microphone.request();
      if (!permission.isGranted) {
        if (context.mounted) {
          AppToast.show(
            context,
            permission.isPermanentlyDenied
                ? '请在系统应用权限中允许麦克风以显示频谱'
                : '未授权，频谱已关闭',
          );
        }
        return;
      }
    }
    await PlayerStyleSettings.spectrum.set(enabled);
  } catch (error, stack) {
    AppLog.instance.w('PlayerSpectrum', '无法设置频谱', error, stack);
    if (context.mounted) AppToast.show(context, '无法设置频谱');
  }
}

class PlayerSpectrum extends StatefulWidget {
  const PlayerSpectrum({super.key, required this.player});
  final PlayerService player;
  @override
  State<PlayerSpectrum> createState() => _PlayerSpectrumState();
}

class _PlayerSpectrumState extends State<PlayerSpectrum>
    with WidgetsBindingObserver {
  static const _channel = EventChannel('com.lanke.nagomusic/spectrum');
  late final _sessions = widget.player.audioSessions;
  bool _visible =
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _visible = state == AppLifecycleState.resumed);
  }

  Stream<List<double>> _frames(int session) => _channel
      .receiveBroadcastStream(session)
      .cast<List<double>>()
      .handleError((Object error, StackTrace stack) {
        AppLog.instance.w('PlayerSpectrum', '当前播放会话不支持频谱', error, stack);
        if (mounted) AppToast.show(context, '当前音频会话无法显示频谱');
      });

  @override
  Widget build(BuildContext context) {
    final active =
        _visible &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    return ValueListenableBuilder<bool>(
      valueListenable: PlayerStyleSettings.spectrum,
      builder: (context, enabled, _) => Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: !supportsSpectrum || enabled
              ? null
              : () => setSpectrum(context, true),
          child: Semantics(
            label: enabled ? '播放频谱' : '开启播放频谱',
            child: SizedBox(
              width: PlayerArt.spectrumWidth,
              height: kMinInteractiveDimension,
              child: Center(
                child: Watch.builder(
                  builder: (context) {
                    if (!active ||
                        !enabled ||
                        !supportsSpectrum ||
                        !widget.player.isPlayingSignal.value) {
                      return const SpectrumTrace();
                    }
                    return StreamBuilder<int?>(
                      stream: _sessions,
                      builder: (context, snapshot) {
                        final session = snapshot.data ?? 0;
                        if (session <= 0) return const SpectrumTrace();
                        return _SessionTrace(
                          key: ValueKey(session),
                          frames: () => _frames(session),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionTrace extends StatefulWidget {
  const _SessionTrace({super.key, required this.frames});
  final Stream<List<double>> Function() frames;
  @override
  State<_SessionTrace> createState() => _SessionTraceState();
}

class _SessionTraceState extends State<_SessionTrace> {
  late final _frames = widget.frames();
  @override
  Widget build(BuildContext context) => StreamBuilder<List<double>>(
    stream: _frames,
    builder: (context, data) => SpectrumTrace(bands: data.data),
  );
}

class SpectrumTrace extends StatelessWidget {
  const SpectrumTrace({super.key, this.bands});
  final List<double>? bands;
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size(PlayerArt.spectrumWidth, PlayerArt.spectrumHeight),
      painter: _TracePainter(Theme.of(context).colorScheme.onSurface, bands),
    ),
  );
}

class _TracePainter extends CustomPainter {
  const _TracePainter(this.color, this.bands);
  final Color color;
  final List<double>? bands;
  @override
  void paint(Canvas canvas, Size size) {
    final values = bands;
    final center = size.center(Offset.zero);
    final brush = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = PlayerArt.thinTrack;
    if (values == null || values.isEmpty) {
      canvas.drawLine(
        center.translate(-size.width * .12, 0),
        center.translate(size.width * .12, 0),
        brush..color = color.withValues(alpha: .42),
      );
      return;
    }
    final step = center.dx / values.length;
    for (var index = 0; index < values.length; index++) {
      final amplitude = values[index].clamp(0.0, 1.0);
      final half = amplitude * (center.dy - brush.strokeWidth);
      brush.color = color.withValues(alpha: .35 + .65 * amplitude);
      for (final direction in const [-1, 1]) {
        final offset = step * (index + .5) * direction;
        canvas.drawLine(
          center.translate(offset, -half),
          center.translate(offset, half),
          brush,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TracePainter oldDelegate) =>
      oldDelegate.bands != bands || oldDelegate.color != color;
}
