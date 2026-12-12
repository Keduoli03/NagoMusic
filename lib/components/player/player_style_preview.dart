import 'package:flutter/material.dart';

import '../../app/state/settings_player_style_state.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/player_art.dart';
import '../../app/theme/tokens.dart';
import '../../pages/player/widgets/particle_cover.dart';
import '../../pages/player/widgets/player_background.dart';
import '../common/artwork_widget.dart';
import 'player_composition.dart';
import 'dial_tint.dart';
import 'player_spectrum.dart';
import 'theme_stage.dart';

class PlayerStylePreview extends StatelessWidget {
  const PlayerStylePreview({
    super.key,
    required this.preset,
    this.selected = true,
    this.fill = false,
    this.lyricsOnly = false,
    this.song,
  });
  final PlayerStylePreset preset;
  final bool selected;
  final bool fill;
  final bool lyricsOnly;
  final SongEntity? song;
  static const sampleCoverAsset = 'assets/preview/style_preview_cover.jpg';
  static const _lines = ['有一束光 那瞬间', '是什么痛得刺眼', '你的视线 是谅解'];

  @override
  Widget build(BuildContext context) =>
      PlayerTheme(child: Builder(builder: _preview));

  Widget _preview(BuildContext context) {
    final theme = Theme.of(context);
    final dial = preset == PlayerStylePreset.pendolo;
    final scheme = theme.colorScheme;
    final content = Theme(
      data: theme.copyWith(
        colorScheme: scheme,
        iconTheme: theme.iconTheme.copyWith(color: scheme.onSurface),
      ),
      child: MediaQuery.withNoTextScaling(
        child: TickerMode(
          enabled: false,
          child: IgnorePointer(
            child: FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: PlayerArt.previewWidth,
                height: PlayerArt.previewHeight,
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: scheme.onSurface),
                  child: dial
                      ? DialTint(
                          song: song,
                          sample: sampleCoverAsset,
                          child: Builder(builder: _screen),
                        )
                      : Builder(builder: _screen),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (fill) return content;
    return AspectRatio(
      aspectRatio: PlayerArt.previewWidth / PlayerArt.previewHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: dial
              ? PlayerArt.dialWashFor(scheme.brightness)
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.alphaBlend(
                      scheme.primary.withValues(alpha: selected ? 0.2 : 0.1),
                      scheme.surface,
                    ),
                    scheme.surface,
                  ],
                ),
        ),
        child: content,
      ),
    );
  }

  Widget _screen(BuildContext context) {
    final immersive = preset == PlayerStylePreset.immersive;
    final title = song?.title ?? '逆光';
    final artist = song?.artist ?? '孙燕姿';
    final cover = song == null
        ? Image.asset(sampleCoverAsset, fit: BoxFit.cover)
        : ArtworkWidget(
            song: song!,
            size: PlayerArt.previewWidth,
            borderRadius: 0,
            placeholder: const Icon(AppIcons.musicNote),
          );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final line in _lines)
          Padding(
            padding: AppSpacing.vSm,
            child: Text(
              line,
              style: line == _lines[1]
                  ? AppTypography.title
                  : AppTypography.body,
            ),
          ),
      ],
    );
    if (lyricsOnly) return Center(child: words);
    final controls = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: AppSpacing.page,
          child: LinearProgressIndicator(value: .33),
        ),
        if (song == null)
          const Padding(
            padding: AppSpacing.page,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [Text('1:28'), Text('4:29')],
            ),
          ),
        AppSpacing.gapXl,
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            Icon(AppIcons.repeat),
            Icon(AppIconsFilled.skipPrevious),
            Icon(AppIconsFilled.pause),
            Icon(AppIconsFilled.skipNext),
            Icon(AppIcons.queue),
          ],
        ),
        if (immersive && song == null) const Text('12/80'),
        AppSpacing.gapXl,
      ],
    );
    return Column(
      children: [
        const Padding(
          padding: AppSpacing.card,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(AppIcons.chevronDown),
              SpectrumTrace(),
              Icon(AppIcons.moreHorizontal),
            ],
          ),
        ),
        Expanded(
          child: immersive
              ? Column(
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.title,
                    ),
                    Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: song == null
                              ? const ParticleCover.asset(
                                  assetName: sampleCoverAsset,
                                  side: PlayerArt.previewWidth,
                                  playbackProgress: .68,
                                  isPlaying: false,
                                )
                              : ParticleCover(
                                  song: song,
                                  side: PlayerArt.previewWidth,
                                  playbackProgress: .68,
                                  isPlaying: false,
                                ),
                        ),
                      ),
                    ),
                    if (song == null) words,
                    controls,
                  ],
                )
              : PlayerComposition(
                  style: preset,
                  title: title,
                  artist: artist,
                  favorite: const Icon(AppIcons.heart),
                  stage: preset == PlayerStylePreset.poster
                      ? cover
                      : ThemeStage(
                          style: preset,
                          cover: cover,
                          lines: song == null ? _lines : const [],
                          active: song == null ? 1 : 0,
                        ),
                  lyrics: song != null || preset == PlayerStylePreset.pendolo
                      ? null
                      : words,
                  controls: controls,
                ),
        ),
      ],
    );
  }
}
