import '../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';

import '../../app/router/app_router.dart';
import '../../app/services/log/log.dart';
import '../../app/services/lyrico/lyrico_plugin_manager.dart';
import '../../app/services/lyrico/lyrico_plugin_models.dart';
import '../../app/services/lyrics/lyrics_service.dart';
import '../../app/services/online_meta/online_metadata_service.dart';
import '../../app/services/player_service.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/tokens.dart';
import '../../components/index.dart';

/// 在线匹配面板：通过已启用的 Lyrico 插件搜索歌曲，把歌名 / 歌手 / 专辑 / 封面 / 歌词写回本地歌曲。
///
/// 打开时用当前歌曲自动搜一次；搜不准就改关键词或切换插件重搜。选中一条即应用，
/// 面板返回更新后的 [SongEntity]（没应用任何东西则返回 null）。
class OnlineMatchSheet extends StatefulWidget {
  final SongEntity song;

  const OnlineMatchSheet({super.key, required this.song});

  static Future<SongEntity?> show(BuildContext context, SongEntity song) {
    return showModalBottomSheet<SongEntity>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => OnlineMatchSheet(song: song),
    );
  }

  @override
  State<OnlineMatchSheet> createState() => _OnlineMatchSheetState();
}

class _OnlineMatchSheetState extends State<OnlineMatchSheet> {
  static const String _logTag = 'OnlineMatchSheet';

  final OnlineMetadataService _service = OnlineMetadataService.instance;
  final LyricoPluginManager _pluginManager = LyricoPluginManager.instance;
  final TextEditingController _queryCtrl = TextEditingController();

  List<LyricoSongResult> _results = const [];
  bool _searching = false;
  bool _applying = false;
  String? _applyingKey;
  bool _searched = false;
  String? _selectedPluginId;

  OnlineMatchOptions _options = const OnlineMatchOptions();

  @override
  void initState() {
    super.initState();
    _queryCtrl.text = _service.buildQuery(widget.song);
    _initAndSearch();
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAndSearch() async {
    await _pluginManager.ensureLoaded();
    if (!mounted) return;
    if (_searchPlugins.isEmpty) {
      setState(() => _searched = true);
      return;
    }
    await _search();
  }

  List<LyricoInstalledPlugin> get _searchPlugins => _pluginManager
      .enabledPlugins
      .where((p) => p.manifest.supportsSearchSongs)
      .toList(growable: false);

  Future<void> _search() async {
    final keyword = _queryCtrl.text.trim();
    if (keyword.isEmpty) {
      setState(() {
        _results = const [];
        _searched = true;
      });
      return;
    }
    if (_searchPlugins.isEmpty) {
      setState(() {
        _results = const [];
        _searched = true;
      });
      return;
    }

    setState(() => _searching = true);
    try {
      final results = await _service.search(
        keyword,
        pluginId: _selectedPluginId,
      );
      if (!mounted) return;
      setState(() {
        _results = results;
        _searched = true;
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _openPluginManager() async {
    await Navigator.pushNamed(context, AppRoutes.lyricoPlugins);
    if (!mounted) return;
    final availableIds = _searchPlugins.map((p) => p.id).toSet();
    if (_selectedPluginId != null &&
        !availableIds.contains(_selectedPluginId)) {
      _selectedPluginId = null;
    }
    setState(() {});
    if (_searchPlugins.isNotEmpty) {
      await _search();
    }
  }

  /// 从当前这批结果里挑最像的直接应用；不够像就不动，让用户自己选。
  Future<void> _applyBest() async {
    final best = _service.pickBest(_results, widget.song);
    if (best == null) {
      AppToast.show(context, '没有足够接近的结果，请手动选一条', type: ToastType.info);
      return;
    }
    await _apply(best);
  }

  Future<void> _apply(LyricoSongResult match) async {
    if (_options.isNoop) {
      AppToast.show(context, '至少要选一项要覆盖的内容', type: ToastType.error);
      return;
    }

    setState(() {
      _applying = true;
      _applyingKey = _keyOf(match);
    });
    try {
      final outcome = await _service.apply(
        song: widget.song,
        match: match,
        options: _options,
      );
      if (!mounted) return;

      if (!outcome.anythingApplied) {
        AppToast.show(context, '这条没能取到可用内容', type: ToastType.error);
        return;
      }

      if (outcome.lyricsApplied) {
        LyricsService.instance.reloadCurrentSong();
      }
      if (outcome.infoApplied || outcome.coverApplied) {
        PlayerService.instance.refreshSongMetadata(outcome.song);
      }

      AppToast.show(context, _summarize(outcome), type: ToastType.success);
      Navigator.pop(context, outcome.song);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '应用在线匹配失败 songId=${widget.song.id}', e, s);
      if (!mounted) return;
      AppToast.show(context, '匹配失败，请重试', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() {
          _applying = false;
          _applyingKey = null;
        });
      }
    }
  }

  String _summarize(OnlineMatchOutcome outcome) {
    final parts = <String>[
      if (outcome.infoApplied) '信息',
      if (outcome.coverApplied) '封面',
      if (outcome.lyricsApplied) '歌词',
    ];
    return '已更新${parts.join(' / ')}';
  }

  String _keyOf(LyricoSongResult song) => '${song.pluginId}:${song.id}';

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final busy = _searching || _applying;
    final plugins = _searchPlugins;

    return AppSheetPanel(
      title: '在线匹配',
      expand: true,
      child: Column(
        children: [
          Padding(
            padding: AppSpacing.pageInsets(bottom: AppSpacing.sm),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _queryCtrl,
                    enabled: !_applying,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    style: AppTypography.bodyLg.on(c.text),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: c.mediaBg,
                      hintText: '歌名，可加歌手',
                      hintStyle: AppTypography.body.on(c.muted),
                      prefixIcon: Icon(
                        AppIcons.search,
                        size: AppIconSize.row,
                        color: c.muted,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.md,
                      ),
                      border: const OutlineInputBorder(
                        borderRadius: AppRadii.rPanel,
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                AppSpacing.wGapSm,
                FilledButton(
                  onPressed: busy ? null : _search,
                  child: const Text('搜索'),
                ),
              ],
            ),
          ),
          if (plugins.isNotEmpty)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: AppSpacing.page,
                children: [
                  _SourceFilterChip(
                    label: '全部源',
                    selected: _selectedPluginId == null,
                    enabled: !busy,
                    onTap: () {
                      if (_selectedPluginId == null) return;
                      setState(() => _selectedPluginId = null);
                      _search();
                    },
                  ),
                  for (final plugin in plugins) ...[
                    AppSpacing.wGapSm,
                    _SourceFilterChip(
                      label: plugin.name,
                      selected: _selectedPluginId == plugin.id,
                      enabled: !busy,
                      onTap: () {
                        if (_selectedPluginId == plugin.id) return;
                        setState(() => _selectedPluginId = plugin.id);
                        _search();
                      },
                    ),
                  ],
                  AppSpacing.wGapSm,
                  _SourceFilterChip(
                    label: '插件管理',
                    selected: false,
                    enabled: !busy,
                    icon: AppIcons.settings,
                    onTap: _openPluginManager,
                  ),
                ],
              ),
            ),
          if (plugins.isNotEmpty) AppSpacing.gapSm,
          Padding(
            padding: AppSpacing.pageInsets(bottom: AppSpacing.sm),
            child: Row(
              children: [
                _OptionChip(
                  label: '信息',
                  selected: _options.applyInfo,
                  enabled: !busy,
                  onTap: () => setState(() {
                    _options = _options.copyWith(
                      applyInfo: !_options.applyInfo,
                    );
                  }),
                ),
                AppSpacing.wGapSm,
                _OptionChip(
                  label: '封面',
                  selected: _options.applyCover,
                  enabled: !busy,
                  onTap: () => setState(() {
                    _options = _options.copyWith(
                      applyCover: !_options.applyCover,
                    );
                  }),
                ),
                AppSpacing.wGapSm,
                _OptionChip(
                  label: '歌词',
                  selected: _options.applyLyrics,
                  enabled: !busy,
                  onTap: () => setState(() {
                    _options = _options.copyWith(
                      applyLyrics: !_options.applyLyrics,
                    );
                  }),
                ),
                const Spacer(),
                if (_results.isNotEmpty)
                  TextButton(
                    onPressed: busy ? null : _applyBest,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: AppSpacing.hMd,
                    ),
                    child: const Text('自动选最佳'),
                  )
                else
                  Flexible(
                    child: Text(
                      '选中一条即应用',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.on(c.muted),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, thickness: 0.5),
          Expanded(child: _buildBody(c, plugins)),
        ],
      ),
    );
  }

  Widget _buildBody(AppColors c, List<LyricoInstalledPlugin> plugins) {
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (plugins.isEmpty) {
      return Center(
        child: Padding(
          padding: AppSpacing.card,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.cloudDownload, size: 40, color: c.muted),
              AppSpacing.gapMd,
              Text(
                '还没有启用 Lyrico 搜索插件',
                style: AppTypography.bodyLg.on(c.text),
                textAlign: TextAlign.center,
              ),
              AppSpacing.gapXs,
              Text(
                '安装官方插件包或导入 ZIP 后，即可直连 QQ、网易云、酷狗等音源搜索歌词与封面。',
                textAlign: TextAlign.center,
                style: AppTypography.meta.on(c.muted),
              ),
              AppSpacing.gapLg,
              FilledButton.icon(
                onPressed: _openPluginManager,
                icon: const Icon(AppIcons.add, size: AppIconSize.row),
                label: const Text('去安装 Lyrico 插件'),
              ),
            ],
          ),
        ),
      );
    }
    if (!_searched) {
      return const SizedBox.shrink();
    }
    if (_results.isEmpty) {
      return Center(
        child: Padding(
          padding: AppSpacing.card,
          child: Text(
            '没搜到结果。\n试试只用歌名、切换其他插件源，或换个关键词。',
            textAlign: TextAlign.center,
            style: AppTypography.meta.on(c.muted),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: AppSpacing.listBottom(
        MediaQuery.viewPaddingOf(context).bottom + AppSpacing.lg,
      ),
      itemCount: _results.length,
      separatorBuilder: (_, _) =>
          Divider(height: 0.5, thickness: 0.5, indent: 76, color: c.line),
      itemBuilder: (context, index) {
        final item = _results[index];
        return _ResultTile(
          song: item,
          busy: _applying,
          working: _applyingKey == _keyOf(item),
          onTap: () => _apply(item),
        );
      },
    );
  }
}

class _ResultTile extends StatelessWidget {
  final LyricoSongResult song;
  final bool busy;
  final bool working;
  final VoidCallback onTap;

  const _ResultTile({
    required this.song,
    required this.busy,
    required this.working,
    required this.onTap,
  });

  static String _formatDuration(int ms) {
    if (ms <= 0) return '';
    final totalSeconds = ms ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final subtitle = [
      if (song.artist.isNotEmpty) song.artist,
      if (song.album.isNotEmpty) song.album,
    ].join(' · ');
    final durationLabel = _formatDuration(song.durationMs);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: AppRadii.rChip,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: song.coverUrl.isEmpty
                      ? ColoredBox(
                          color: c.mediaBg,
                          child: Icon(
                            AppIcons.musicNote,
                            size: AppIconSize.row,
                            color: c.muted,
                          ),
                        )
                      : Image.network(
                          song.coverUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => ColoredBox(
                            color: c.mediaBg,
                            child: Icon(
                              AppIcons.musicNote,
                              size: AppIconSize.row,
                              color: c.muted,
                            ),
                          ),
                        ),
                ),
              ),
              AppSpacing.wGapMd,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyLg.on(c.text),
                          ),
                        ),
                        AppSpacing.wGapXs,
                        Container(
                          padding: AppSpacing.badge,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.12),
                            borderRadius: AppRadii.rBadge,
                          ),
                          child: Text(
                            song.pluginName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.badge.on(accent),
                          ),
                        ),
                      ],
                    ),
                    if (subtitle.isNotEmpty) ...[
                      AppSpacing.gapXs,
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption.on(c.muted),
                      ),
                    ],
                  ],
                ),
              ),
              AppSpacing.wGapSm,
              if (working)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (durationLabel.isNotEmpty)
                Text(durationLabel, style: AppTypography.caption.on(c.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final IconData? icon;
  final VoidCallback onTap;

  const _SourceFilterChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected ? accent.withValues(alpha: 0.14) : c.mediaBg,
      borderRadius: AppRadii.rPill,
      child: InkWell(
        borderRadius: AppRadii.rPill,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: AppIconSize.auxiliary,
                  color: selected ? accent : c.muted,
                ),
                AppSpacing.wGapXs,
              ],
              Text(
                label,
                style: AppTypography.caption.on(selected ? accent : c.text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _OptionChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected ? accent.withValues(alpha: 0.14) : c.mediaBg,
      borderRadius: AppRadii.rPill,
      child: InkWell(
        borderRadius: AppRadii.rPill,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? AppIcons.check : AppIcons.add,
                size: 14,
                color: selected ? accent : c.muted,
              ),
              AppSpacing.wGapXs,
              Text(
                label,
                style: AppTypography.meta.on(selected ? accent : c.text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
