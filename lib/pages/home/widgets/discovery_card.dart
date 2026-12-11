import 'package:flutter/material.dart';

import '../../../app/state/song_state.dart';
import '../../../app/theme/tokens.dart';
import '../../../components/index.dart';

class DiscoveryCard extends StatelessWidget {
  static const double _defaultFooterHeight = 36;

  /// 根据父容器给的卡片宽度与当前字体缩放倍率，计算整行三张卡片的统一高度。
  static double heightForWidth(BuildContext context, double cardWidth) {
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5);
    final footerHeight = (_defaultFooterHeight * scale).ceilToDouble();
    return cardWidth + footerHeight;
  }

  final String eyebrow;
  final String title;
  final IconData? icon;
  final SongEntity? song;
  final Color accent;
  final bool active;
  final bool playing;
  final VoidCallback onTap;

  const DiscoveryCard({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.icon,
    required this.song,
    required this.accent,
    required this.active,
    required this.playing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final currentSong = song;
    // 发现卡是照片海报上的叠层：底栏与封面遮罩必须保持深色基底与浅色文字，
    // 不能跟随浅色主题变白，否则明亮封面上白色标题与底栏失去对比度。
    final scheme = Theme.of(context).colorScheme;
    const onOverlay = AppColors.onMedia;
    const scrimDark = AppColors.mediaScrim;
    final footerColor = Color.alphaBlend(
      accent.withValues(alpha: 0.24),
      Color.alphaBlend(scrimDark.withValues(alpha: 0.82), scheme.surface),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final coverSize = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 108.0;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadii.rCard,
            child: ClipRRect(
              borderRadius: AppRadii.rCard,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: coverSize,
                    height: coverSize,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (currentSong != null)
                          // 这里刻意不用 preferOriginal。卡片约 110~130 逻辑像素，
                          // 磁盘缓存里的封面是 1024px，绰绰有余。
                          // keepPreviousUntilLoaded：换歌时先留着旧封面，别先闪成空白。
                          ArtworkWidget(
                            song: currentSong,
                            size: coverSize,
                            borderRadius: 0,
                            keepPreviousUntilLoaded: true,
                          )
                        else
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  accent.withValues(alpha: 0.92),
                                  accent.withValues(alpha: 0.56),
                                ],
                              ),
                            ),
                          ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                scrimDark.withValues(alpha: 0.42),
                                scrimDark.withValues(alpha: 0.0),
                                scrimDark.withValues(alpha: 0.26),
                              ],
                              stops: const [0, 0.48, 1],
                            ),
                          ),
                        ),
                        Positioned(
                          left: AppSpacing.sm,
                          top: AppSpacing.sm,
                          right: AppSpacing.sm,
                          child: Row(
                            children: [
                              if (icon == AppIcons.calendar)
                                DiscoveryCalendarBadge(color: onOverlay)
                              else if (icon != null)
                                Icon(icon, color: onOverlay, size: 16),
                              if (icon != null) AppSpacing.wGapXs,
                              Expanded(
                                child: Text(
                                  eyebrow,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.meta.strong
                                      .on(onOverlay)
                                      .copyWith(
                                        shadows: [
                                          Shadow(
                                            color: scrimDark.withValues(
                                              alpha: 0.55,
                                            ),
                                            blurRadius: 4,
                                            offset: const Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          right: AppSpacing.sm,
                          bottom: AppSpacing.sm,
                          child: active
                              ? PlayingBars(
                                  color: onOverlay,
                                  animating: playing,
                                )
                              : Icon(
                                  AppIconsFilled.play,
                                  color: onOverlay,
                                  size: 20,
                                  shadows: [
                                    Shadow(
                                      color: scrimDark.withValues(alpha: 0.55),
                                      blurRadius: 5,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Container(
                      padding: AppSpacing.hSm,
                      color: footerColor,
                      alignment: Alignment.center,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTypography.micro.strong.on(onOverlay),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class DiscoveryCalendarBadge extends StatelessWidget {
  final Color color;

  const DiscoveryCalendarBadge({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 17,
      height: 17,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: 1.5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: color, width: 1.4),
                borderRadius: AppRadii.rBadge,
              ),
              child: Center(
                child: Text(
                  '${DateTime.now().day}',
                  textScaler: TextScaler.noScaling,
                  style: AppTypography.badge.on(color),
                ),
              ),
            ),
          ),
          Positioned(left: 4, top: 0, child: CalendarBinding(color: color)),
          Positioned(right: 4, top: 0, child: CalendarBinding(color: color)),
        ],
      ),
    );
  }
}

class CalendarBinding extends StatelessWidget {
  final Color color;

  const CalendarBinding({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: color, borderRadius: AppRadii.rBadge),
      child: const SizedBox(width: 1.5, height: 3.5),
    );
  }
}
