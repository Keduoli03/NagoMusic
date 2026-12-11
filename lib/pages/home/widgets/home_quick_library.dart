import '../../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';

import '../../../app/services/haptic_service.dart';
import '../../../app/theme/tokens.dart';
import '../home_models.dart';

class HomeQuickLibrary extends StatelessWidget {
  final int favoriteCount;
  final int playlistCount;
  final VoidCallback onFavorites;
  final VoidCallback onPlaylists;
  final VoidCallback onAlbums;
  final VoidCallback onArtists;

  const HomeQuickLibrary({
    super.key,
    required this.favoriteCount,
    required this.playlistCount,
    required this.onFavorites,
    required this.onPlaylists,
    required this.onAlbums,
    required this.onArtists,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final items = <QuickLibraryData>[
      QuickLibraryData(
        label: '我喜欢',
        subtitle: favoriteCount > 0 ? '$favoriteCount 首' : null,
        icon: AppIconsFilled.heart,
        accent: kLike,
        onTap: onFavorites,
      ),
      QuickLibraryData(
        label: '歌单',
        subtitle: playlistCount > 0 ? '$playlistCount 个' : null,
        icon: AppIcons.queue,
        accent: scheme.primary,
        onTap: onPlaylists,
      ),
      QuickLibraryData(
        label: '专辑',
        icon: AppIcons.album,
        accent: scheme.tertiary,
        onTap: onAlbums,
      ),
      QuickLibraryData(
        label: '艺术家',
        icon: AppIcons.users,
        accent: scheme.secondary,
        onTap: onArtists,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('我的资料库', style: AppTypography.section.strong.on(c.text)),
        AppSpacing.gapMd,
        Row(
          children: [
            Expanded(child: QuickLibraryButton(data: items[0])),
            AppSpacing.wGapSm,
            Expanded(child: QuickLibraryButton(data: items[1])),
          ],
        ),
        AppSpacing.gapSm,
        Row(
          children: [
            Expanded(child: QuickLibraryButton(data: items[2])),
            AppSpacing.wGapSm,
            Expanded(child: QuickLibraryButton(data: items[3])),
          ],
        ),
      ],
    );
  }
}

class QuickLibraryButton extends StatelessWidget {
  final QuickLibraryData data;

  const QuickLibraryButton({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: AppRadii.rCard,
        onTap: () {
          Haptics.tap();
          data.onTap();
        },
        child: Ink(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: AppRadii.rCard,
            border: Border.all(color: c.line, width: 0.5),
          ),
          child: Padding(
            padding: AppSpacing.cardTight,
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: data.accent.withValues(alpha: 0.12),
                    borderRadius: AppRadii.rChip,
                  ),
                  child: Icon(
                    data.icon,
                    size: AppIconSize.row,
                    color: data.accent,
                  ),
                ),
                AppSpacing.wGapSm,
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.body.strong.on(c.text),
                      ),
                      if (data.subtitle != null)
                        Text(
                          data.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.micro.on(c.muted),
                        ),
                    ],
                  ),
                ),
                Icon(AppIcons.chevronRight, size: 15, color: c.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
