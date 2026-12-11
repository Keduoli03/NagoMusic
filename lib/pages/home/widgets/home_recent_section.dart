import 'package:flutter/material.dart';

import '../../../app/state/song_state.dart';
import '../../../app/theme/tokens.dart';
import '../../../components/index.dart';

class HomeRecentSection extends StatelessWidget {
  final List<SongEntity> songs;
  final String? currentSongId;
  final bool isPlaying;
  final VoidCallback onMore;
  final ValueChanged<int> onTapSong;

  const HomeRecentSection({
    super.key,
    required this.songs,
    this.currentSongId,
    this.isPlaying = false,
    required this.onMore,
    required this.onTapSong,
  });

  static const double _coverSize = 104;

  static double _listHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.45);
    final textHeight = (44.0 * scale).ceilToDouble();
    return _coverSize + AppSpacing.sm + textHeight;
  }

  @override
  Widget build(BuildContext context) {
    if (songs.isEmpty) return const SizedBox.shrink();
    final c = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '最近播放',
                style: AppTypography.section.strong.on(c.text),
              ),
            ),
            TextButton(
              onPressed: onMore,
              style: TextButton.styleFrom(
                padding: AppSpacing.hMd,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '全部',
                    style: AppTypography.meta.strong.on(scheme.primary),
                  ),
                  Icon(AppIcons.chevronRight, size: 14, color: scheme.primary),
                ],
              ),
            ),
          ],
        ),
        AppSpacing.gapMd,
        SizedBox(
          height: _listHeight(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: songs.length,
            separatorBuilder: (context, index) => AppSpacing.wGapMd,
            itemBuilder: (context, index) {
              final song = songs[index];
              final isCurrent = currentSongId == song.id;
              return _RecentSongCard(
                song: song,
                coverSize: _coverSize,
                isCurrent: isCurrent,
                isPlaying: isPlaying,
                onTap: () => onTapSong(index),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RecentSongCard extends StatelessWidget {
  final SongEntity song;
  final double coverSize;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback onTap;

  const _RecentSongCard({
    required this.song,
    required this.coverSize,
    required this.isCurrent,
    required this.isPlaying,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final artist = song.artist.trim().isEmpty ? '未知艺术家' : song.artist.trim();

    return SizedBox(
      width: coverSize,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: AppRadii.rCard,
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: coverSize,
                height: coverSize,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ArtworkWidget(
                      song: song,
                      size: coverSize,
                      borderRadius: AppRadii.card,
                      placeholder: LetterArtworkPlaceholder(
                        label: song.title,
                        size: coverSize,
                        borderRadius: AppRadii.rCard,
                        tintedBackground: true,
                      ),
                    ),
                    if (isCurrent)
                      Positioned(
                        right: AppSpacing.xs,
                        bottom: AppSpacing.xs,
                        child: Container(
                          padding: AppSpacing.badge,
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.88),
                            borderRadius: AppRadii.rChip,
                          ),
                          child: PlayingBars(
                            color: scheme.primary,
                            animating: isPlaying,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              AppSpacing.gapSm,
              Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.meta.strong.on(
                  isCurrent ? scheme.primary : c.text,
                ),
              ),
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.micro.on(c.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
