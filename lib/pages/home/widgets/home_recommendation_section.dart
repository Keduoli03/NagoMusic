import 'dart:math';

import 'package:flutter/material.dart';

import '../../../app/state/song_state.dart';
import '../../../app/theme/tokens.dart';
import '../../../components/index.dart';

class HomeRecommendationSection extends StatefulWidget {
  final List<SongEntity> songs;
  final String? currentSongId;
  final bool isPlaying;
  final VoidCallback onPlayAll;
  final ValueChanged<SongEntity> onTapSong;

  const HomeRecommendationSection({
    super.key,
    required this.songs,
    this.currentSongId,
    this.isPlaying = false,
    required this.onPlayAll,
    required this.onTapSong,
  });

  @override
  State<HomeRecommendationSection> createState() =>
      _HomeRecommendationSectionState();
}

class _HomeRecommendationSectionState extends State<HomeRecommendationSection> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void didUpdateWidget(covariant HomeRecommendationSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.songs.map((song) => song.id).join('|');
    final newIds = widget.songs.map((song) => song.id).join('|');
    if (oldIds != newIds) {
      _currentPage = 0;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final pageCount = (widget.songs.length + 2) ~/ 3;
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
    final tileHeight = (64.0 * scale).ceilToDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '为你推荐',
                style: AppTypography.section.strong.on(c.text),
              ),
            ),
            if (pageCount > 1) ...[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < pageCount; index++) ...[
                    if (index > 0) AppSpacing.wGapXs,
                    AnimatedContainer(
                      duration: AppMotion.fast,
                      curve: AppMotion.curve,
                      width: index == _currentPage
                          ? AppSpacing.md
                          : AppSpacing.xs,
                      height: AppSpacing.xs,
                      decoration: BoxDecoration(
                        color: index == _currentPage
                            ? scheme.primary
                            : c.muted.withValues(alpha: 0.28),
                        borderRadius: AppRadii.rPill,
                      ),
                    ),
                  ],
                ],
              ),
              AppSpacing.wGapSm,
            ],
            if (widget.songs.isNotEmpty)
              SoftIconButton(
                icon: AppIcons.play,
                tooltip: '播放全部',
                onTap: widget.onPlayAll,
                size: 32,
                iconSize: 18,
                radius: AppRadii.card,
              ),
          ],
        ),
        AppSpacing.gapMd,
        if (widget.songs.isEmpty)
          SurfaceCard(
            padding: AppSpacing.card,
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: AppSpacing.vMd,
                child: Text(
                  '添加音乐或收藏几首喜欢的歌后，这里会出现更贴合你的推荐',
                  textAlign: TextAlign.center,
                  style: AppTypography.meta.on(c.muted),
                ),
              ),
            ),
          )
        else
          SurfaceCard(
            padding: AppSpacing.cardCompact,
            child: SizedBox(
              height: tileHeight * min(3, widget.songs.length),
              child: PageView.builder(
                controller: _pageController,
                itemCount: pageCount,
                onPageChanged: (page) {
                  if (_currentPage != page) {
                    setState(() => _currentPage = page);
                  }
                },
                itemBuilder: (context, pageIndex) {
                  final start = pageIndex * 3;
                  final end = min(start + 3, widget.songs.length);
                  final pageSongs = widget.songs.sublist(start, end);
                  return Column(
                    children: [
                      for (final song in pageSongs)
                        RecommendationSongTile(
                          height: tileHeight,
                          song: song,
                          isCurrent: widget.currentSongId == song.id,
                          isPlaying: widget.isPlaying,
                          onTap: () => widget.onTapSong(song),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class RecommendationSongTile extends StatelessWidget {
  final double height;
  final SongEntity song;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback onTap;

  const RecommendationSongTile({
    super.key,
    required this.height,
    required this.song,
    required this.isCurrent,
    required this.isPlaying,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final titleColor = isCurrent ? scheme.primary : c.text;
    final artist = song.artist.trim().isEmpty ? '未知艺术家' : song.artist.trim();
    final album = (song.album ?? '').trim();
    final subtitle = album.isEmpty || album == '未知专辑'
        ? artist
        : '$artist · $album';

    return SizedBox(
      height: height,
      child: InkWell(
        borderRadius: AppRadii.rCard,
        onTap: onTap,
        child: Padding(
          padding: AppSpacing.hXs,
          child: Row(
            children: [
              ArtworkWidget(
                song: song,
                size: 48,
                borderRadius: AppRadii.chip,
                placeholder: LetterArtworkPlaceholder(
                  label: song.title,
                  size: 48,
                  tintedBackground: true,
                ),
              ),
              AppSpacing.wGapMd,
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyLg.on(titleColor),
                    ),
                    AppSpacing.gapXs,
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.on(c.muted),
                    ),
                  ],
                ),
              ),
              AppSpacing.wGapSm,
              if (isCurrent)
                Padding(
                  padding: AppSpacing.hXs,
                  child: PlayingBars(
                    color: scheme.primary,
                    animating: isPlaying,
                  ),
                )
              else
                SoftIconButton(
                  icon: AppIcons.play,
                  tooltip: '播放',
                  onTap: onTap,
                  size: 28,
                  iconSize: 16,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
