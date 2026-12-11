import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;

import '../../../app/state/settings_state.dart';
import '../../../app/state/song_state.dart';
import '../../../app/theme/tokens.dart';

class PlayerHeader extends StatelessWidget {
  final Signal<SongEntity?> songSignal;
  final PlayerStylePreset stylePreset;

  const PlayerHeader({
    super.key,
    required this.songSignal,
    this.stylePreset = PlayerStylePreset.classic,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleColor = scheme.onSurface;
    final subtitleColor = scheme.onSurfaceVariant.withValues(alpha: 0.78);

    return Watch.builder(
      builder: (context) {
        final song = songSignal.value;
        final title = song?.title ?? '未知歌曲';
        final artist = song?.artist ?? '未知歌手';
        return Padding(
          padding: AppSpacing.pageInsets(
            top: AppSpacing.sm,
            bottom: AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.22),
                  borderRadius: AppRadii.rPill,
                ),
              ),
              AppSpacing.gapMd,
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: AppTypography.display
                              .on(titleColor)
                              .copyWith(letterSpacing: -0.3),
                        ),
                        AppSpacing.gapXs,
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: AppTypography.bodyLg
                              .on(subtitleColor)
                              .copyWith(fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
