import 'package:flutter/material.dart';

import '../../app/services/log/log.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/player_art.dart';
import '../../app/theme/tokens.dart';
import '../../pages/player/widgets/particle_cover.dart';
import '../../pages/player/widgets/player_background.dart';

class DialTint extends StatefulWidget {
  const DialTint({
    super.key,
    required this.song,
    required this.child,
    this.sample,
  });
  final SongEntity? song;
  final String? sample;
  final Widget child;

  @override
  State<DialTint> createState() => _DialTintState();
}

class _DialTintState extends State<DialTint> {
  late Future<Color?> _color = _resolve();

  Future<Color?> _resolve() async {
    try {
      final song = widget.song;
      if (song == null) {
        return widget.sample == null
            ? null
            : await dominantColorFromAsset(widget.sample!);
      }
      final bytes = await loadPlayerCoverBytes(song);
      return bytes == null ? null : await averageImageColor(bytes);
    } catch (error, stack) {
      AppLog.instance.w('DialTint', '表盘封面取色失败', error, stack);
      return null;
    }
  }

  @override
  void didUpdateWidget(DialTint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song?.uri != widget.song?.uri ||
        oldWidget.song?.localCoverPath != widget.song?.localCoverPath ||
        oldWidget.sample != widget.sample) {
      _color = _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.colorScheme;
    return FutureBuilder<Color?>(
      future: _color,
      builder: (context, snapshot) {
        final accent = PlayerArt.dialAccent(
          snapshot.data ?? base.primary,
          brightness: base.brightness,
        );
        return AnimatedTheme(
          duration:
              MediaQuery.disableAnimationsOf(context) ||
                  !TickerMode.valuesOf(context).enabled
              ? Duration.zero
              : AppMotion.slow,
          data: theme.copyWith(
            colorScheme: base.copyWith(
              primary: accent,
              onPrimary: base.brightness == Brightness.dark
                  ? PlayerArt.dialShade
                  : PlayerArt.paper,
              onSurfaceVariant: Color.lerp(accent, base.onSurface, .45),
            ),
          ),
          child: widget.child,
        );
      },
    );
  }
}
