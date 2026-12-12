import 'package:flutter/material.dart';

import '../../app/state/settings_player_style_state.dart';
import '../../app/theme/player_art.dart';
import '../../app/theme/tokens.dart';

class PlayerComposition extends StatelessWidget {
  const PlayerComposition({
    super.key,
    required this.style,
    required this.title,
    required this.artist,
    required this.stage,
    required this.favorite,
    required this.controls,
    this.lyrics,
  });
  final PlayerStylePreset style;
  final String title;
  final String artist;
  final Widget stage;
  final Widget favorite;
  final Widget controls;
  final Widget? lyrics;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final magazine = style == PlayerStylePreset.magazine;
    final classic = style == PlayerStylePreset.classic;
    final dial = style == PlayerStylePreset.pendolo;
    final centered = !magazine && style != PlayerStylePreset.poster;
    final metadata = Padding(
      padding: AppSpacing.page,
      child: Row(
        children: [
          if (centered) const SizedBox(width: kMinInteractiveDimension),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: centered
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Text(
                  title.trim().isEmpty ? '暂无播放' : title,
                  textAlign: centered ? TextAlign.center : TextAlign.start,
                  maxLines: magazine ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      (magazine ? PlayerArt.editorial : AppTypography.display)
                          .on(scheme.onSurface),
                ),
                if (artist.trim().isNotEmpty) AppSpacing.gapXs,
                if (artist.trim().isNotEmpty)
                  Text(
                    artist,
                    textAlign: centered ? TextAlign.center : TextAlign.start,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyLg.on(scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Center(child: favorite),
          ),
        ],
      ),
    );
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final height = dial
                  ? (box.maxHeight -
                            MediaQuery.textScalerOf(context).scale(
                                  AppTypography.display.fontSize! +
                                      AppTypography.bodyLg.fontSize!,
                                ) *
                                1.45 -
                            AppSpacing.xxl)
                        .clamp(
                          box.maxWidth.clamp(0.0, PlayerArt.maxStage) * .54,
                          box.maxHeight + PlayerArt.maxStage,
                        )
                  : (box.maxHeight * (lyrics == null ? 0.75 : 0.6)).clamp(
                      box.maxWidth * .46,
                      box.maxWidth,
                    );
              return SingleChildScrollView(
                primary: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(
                    mainAxisAlignment: dial
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.spaceEvenly,
                    children: [
                      if (magazine) ...[const Divider(), metadata],
                      SizedBox(
                        height: height,
                        width: double.infinity,
                        child: Padding(
                          padding: style.capabilities.fullBleed || dial
                              ? EdgeInsets.zero
                              : AppSpacing.page,
                          child: classic
                              ? Center(
                                  child: AspectRatio(
                                    aspectRatio: 1,
                                    child: DecoratedBox(
                                      decoration: const BoxDecoration(
                                        boxShadow: [
                                          BoxShadow(
                                            color: PlayerArt.shadow,
                                            blurRadius: AppSpacing.xl,
                                            offset: Offset(0, AppSpacing.sm),
                                          ),
                                        ],
                                      ),
                                      child: ClipRRect(
                                        borderRadius: AppRadii.rCard,
                                        child: stage,
                                      ),
                                    ),
                                  ),
                                )
                              : stage,
                        ),
                      ),
                      if (!magazine) ...[if (!dial) AppSpacing.gapMd, metadata],
                      ?lyrics,
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        controls,
      ],
    );
  }
}
