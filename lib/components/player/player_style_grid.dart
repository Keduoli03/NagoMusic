import '../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;
import '../../app/services/player_service.dart';
import '../../app/theme/player_art.dart';
import '../../pages/player/widgets/player_background.dart';
import '../common/setting_widgets.dart';
import '../common/theme_mode_selector.dart';

import '../../app/state/settings_player_style_state.dart';
import '../../app/theme/tokens.dart';
import 'player_style_preview.dart';
import 'player_spectrum.dart';

class PlayerStyleGrid extends StatelessWidget {
  const PlayerStyleGrid({
    super.key,
    required this.selected,
    required this.onSelected,
    this.padding = EdgeInsets.zero,
  });

  final PlayerStylePreset selected;
  final ValueChanged<PlayerStylePreset> onSelected;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.maxWidth / PlayerArt.gridWidth)
              .round()
              .clamp(1, 5);
          final itemWidth =
              (constraints.maxWidth - AppSpacing.md * (columns - 1)) / columns;
          return Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.md,
            children: [
              for (final preset in PlayerStylePreset.values)
                SizedBox(
                  width: itemWidth,
                  child: PlayerStyleCard(
                    preset: preset,
                    selected: preset == selected,
                    onTap: () => onSelected(preset),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 单张样式缩略卡片：预览图 + 选中角标 + 名称/说明。
class PlayerStyleCard extends StatelessWidget {
  const PlayerStyleCard({
    super.key,
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final PlayerStylePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: AppRadii.rCard,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: selected ? 0.22 : 0.12,
                      ),
                      blurRadius: selected ? 16 : 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: SignalBuilder(
                  builder: (context) => PlayerStylePreview(
                    preset: preset,
                    selected: selected,
                    song: PlayerService.instance.currentSongSignal.value,
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  right: AppSpacing.sm,
                  top: AppSpacing.sm,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      AppIcons.check,
                      size: AppIconSize.auxiliary,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
            ],
          ),
          AppSpacing.gapSm,
          Text(
            preset.label,
            style: AppTypography.meta
                .on(selected ? scheme.primary : scheme.onSurface)
                .copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            preset.description,
            style: AppTypography.micro.on(
              scheme.onSurfaceVariant.withValues(alpha: 0.78),
            ),
          ),
        ],
      ),
    );
  }
}

class PlayerAppearanceOptions extends StatelessWidget {
  const PlayerAppearanceOptions({
    super.key,
    required this.style,
    this.quick = false,
  });
  final PlayerStylePreset style;
  final bool quick;
  @override
  Widget build(BuildContext context) {
    final motion = PlayerStyleSettings.motion[style];
    Widget option(
      String name,
      ValueNotifier<bool> setting,
      ValueChanged<bool> change,
    ) => ValueListenableBuilder<bool>(
      valueListenable: setting,
      builder: (context, value, _) =>
          AppSettingSwitchTile(title: name, value: value, onChanged: change),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<ThemeMode>(
          valueListenable: PlayerBackgroundSettings.playbackThemeMode,
          builder: (context, mode, _) => ThemeModeSelector(
            selected: mode,
            onChanged: PlayerBackgroundSettings.setPlaybackThemeMode,
          ),
        ),
        if (motion != null) option('${style.label}动效', motion, motion.set),
        if (supportsSpectrum)
          option(
            '顶部频谱',
            PlayerStyleSettings.spectrum,
            (value) => setSpectrum(context, value),
          ),
        option(
          '纤细进度条',
          PlayerStyleSettings.thinTrack,
          PlayerStyleSettings.thinTrack.set,
        ),
        option(
          '横屏加宽歌词栏',
          PlayerStyleSettings.lyricsWide,
          PlayerStyleSettings.lyricsWide.set,
        ),
        if (quick)
          option(
            '动态流光',
            PlayerBackgroundSettings.dynamicGradientEnabled,
            PlayerBackgroundSettings.setDynamicGradientEnabled,
          ),
      ],
    );
  }
}

Future<void> showPlayerStylePickerSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .86,
        child: ValueListenableBuilder<PlayerStylePreset>(
          valueListenable: PlayerStyleSettings.stylePreset,
          builder: (context, style, _) => DefaultTabController(
            length: 2,
            child: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(text: '主题'),
                    Tab(text: '自定义'),
                  ],
                ),
                Expanded(
                  child: SafeArea(
                    top: false,
                    child: TabBarView(
                      children: [
                        ListView(
                          primary: false,
                          padding: AppSpacing.card,
                          children: [
                            PlayerStyleGrid(
                              selected: style,
                              onSelected: (next) {
                                PlayerStyleSettings.setStylePreset(next);
                                Navigator.pop(context);
                              },
                            ),
                          ],
                        ),
                        ListView(
                          primary: false,
                          padding: AppSpacing.vMd,
                          children: [
                            Padding(
                              padding: AppSpacing.page,
                              child: Text(
                                style.label,
                                style: AppTypography.section,
                              ),
                            ),
                            PlayerAppearanceOptions(style: style, quick: true),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
