import 'dart:collection';
import 'package:flutter_lyric/core/lyric_model.dart';
import '../../components/common/state_icons.dart';
import '../../app/theme/app_icon_size.dart';
import '../../components/player/player_composition.dart';
import '../../components/player/dial_tint.dart';
import '../../app/theme/player_art.dart';
import '../../components/player/player_spectrum.dart';
import '../../components/player/player_style_grid.dart';
import '../../components/player/theme_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;

import '../../app/services/haptic_service.dart';
import '../../app/services/lyrics/lyrics_service.dart';
import '../../app/services/playlists_service.dart';
import '../../app/services/player_service.dart';
import '../../app/state/settings_state.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/tokens.dart';
import '../../components/common/artwork_widget.dart';
import '../../components/feedback/app_toast.dart';
import 'lyrics/lyric_view.dart';
import 'widgets/player_background.dart';
import 'widgets/player_bottom_panel.dart';
import 'widgets/player_immersive_layout.dart';
import '../songs/show_song_detail_sheet.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with SingleTickerProviderStateMixin {
  final PlayerService _player = PlayerService.instance;
  final PageController _pageController = PageController();
  late final AnimationController _dismissController;
  // Drives only the dismiss transform wrapper, so dragging doesn't rebuild the
  // whole player tree (background, header, lyrics, controls) every frame.
  final ValueNotifier<double> _dismissOffset = ValueNotifier(0);
  double? _dismissDragStartY;

  /// 当前停在 PageView 的哪一页（0 = 播放视图，1 = 歌词视图）。
  ///
  /// 只有两页时，另一页永远落在 PageView 的 cacheExtent 里、永远不会被 dispose，
  /// 于是沉浸样式的粒子封面被歌词页盖住之后仍在逐帧重绘。用这个下标配合
  /// [TickerMode] 把看不见那一页的动画停掉。
  final ValueNotifier<int> _activePage = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _pageController.addListener(_handlePageChanged);
    PlayerStyleSettings.ensureLoaded();
    _dismissController =
        AnimationController.unbounded(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          if (!mounted) return;
          _dismissOffset.value = _dismissController.value;
        });
  }

  /// 只在「翻过半页」时更新，滑动过程中不会每帧写 notifier。
  void _handlePageChanged() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page == null) return;
    _activePage.value = page.round();
  }

  void _handleDismissDragStart(DragStartDetails details) {
    _dismissController.stop();
    _dismissDragStartY = details.globalPosition.dy;
  }

  void _handleDismissDragUpdate(DragUpdateDetails details) {
    final startY = _dismissDragStartY;
    if (startY == null) return;
    final offset = details.globalPosition.dy - startY;
    if (offset <= 0) return;
    final maxOffset = MediaQuery.sizeOf(context).height;
    final clamped = offset.clamp(0.0, maxOffset);
    _dismissOffset.value = clamped;
    _dismissController.value = clamped;
  }

  void _handleDismissDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final shouldDismiss = _dismissOffset.value > 72 || velocity > 700;
    final startOffset = _dismissOffset.value;
    _dismissDragStartY = null;
    if (shouldDismiss) {
      final screenHeight = MediaQuery.sizeOf(context).height;
      final remaining = (screenHeight - startOffset).clamp(120.0, screenHeight);
      _dismissController.duration = Duration(
        milliseconds: velocity > 0
            ? (remaining / velocity * 1000).clamp(120, 240).round()
            : 180,
      );
      _dismissController.value = startOffset;
      _dismissController
          .animateTo(screenHeight, curve: Curves.easeOutCubic)
          .whenComplete(() {
            if (!mounted) return;
            _closePlayer();
          });
      return;
    }
    _dismissController.duration = const Duration(milliseconds: 220);
    _dismissController.value = startOffset;
    _dismissController.animateBack(0, curve: Curves.easeOutCubic);
  }

  void _handleDismissDragCancel() {
    if (_dismissOffset.value == 0) return;
    _dismissDragStartY = null;
    _dismissController.duration = const Duration(milliseconds: 220);
    _dismissController.value = _dismissOffset.value;
    _dismissController.animateBack(0, curve: Curves.easeOutCubic);
  }

  void _closePlayer() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    if (rootNavigator.canPop()) {
      rootNavigator.pop();
    }
  }

  @override
  void dispose() {
    _dismissController.dispose();
    _pageController.removeListener(_handlePageChanged);
    _pageController.dispose();
    _dismissOffset.dispose();
    _activePage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Let system back / predictive-back pop the player route normally. Using
    // canPop:false here made HarmonyOS predictive-back render "exit to home"
    // and sometimes commit it, jumping to the desktop instead of closing the
    // player. The drag-to-dismiss path calls _closePlayer() directly.
    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: GestureDetector(
          // 长按空白处打开这首歌的「更多」面板，不用绕去底部操作栏或设置页。
          // behavior 用 translucent 而不是 opaque：它只是在竞技场里多加一个
          // 候选人，快速点击（按钮、拖拽关闭）该怎么响应还怎么响应——长按
          // 识别器在指针提前抬起或发生位移时会自己认输，不会拖慢或吞掉下面
          // 控件的点击。
          behavior: HitTestBehavior.translucent,
          onLongPressStart: (_) => _openMorePanel(context),
          child: ValueListenableBuilder<double>(
            valueListenable: _dismissOffset,
            builder: (context, dragOffset, child) {
              final dismissProgress = (dragOffset / 120).clamp(0.0, 1.0);
              return Transform.translate(
                offset: Offset(0, dragOffset),
                child: Opacity(
                  opacity: 1 - dismissProgress * 0.08,
                  child: ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(dismissProgress * 24),
                    ),
                    child: child,
                  ),
                ),
              );
            },
            child: Stack(
              children: [
                RepaintBoundary(
                  child: ValueListenableBuilder<PlayerStylePreset>(
                    valueListenable: PlayerStyleSettings.stylePreset,
                    builder: (context, stylePreset, _) {
                      final background = PlayerBackground(
                        songSignal: _player.currentSongSignal,
                      );
                      if (stylePreset != PlayerStylePreset.pendolo) {
                        return background;
                      }
                      return PlayerTheme(
                        child: Builder(
                          builder: (context) => DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              gradient: PlayerArt.dialWashFor(
                                Theme.of(context).brightness,
                              ),
                            ),
                            child: background,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                ValueListenableBuilder<PlayerStylePreset>(
                  valueListenable: PlayerStyleSettings.stylePreset,
                  builder: (context, outerStylePreset, child) {
                    final content =
                        outerStylePreset == PlayerStylePreset.pendolo
                        ? Watch.builder(
                            builder: (context) => DialTint(
                              song: _player.currentSongSignal.value,
                              child: child!,
                            ),
                          )
                        : child!;
                    return PlayerTheme(
                      child: Builder(
                        builder: (context) =>
                            AnnotatedRegion<SystemUiOverlayStyle>(
                              value:
                                  (Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? SystemUiOverlayStyle.light
                                          : SystemUiOverlayStyle.dark)
                                      .copyWith(
                                        statusBarColor: Colors.transparent,
                                        systemNavigationBarColor:
                                            Colors.transparent,
                                        systemNavigationBarDividerColor:
                                            Colors.transparent,
                                      ),
                              child: content,
                            ),
                      ),
                    );
                  },
                  child: ValueListenableBuilder<PlayerStylePreset>(
                    valueListenable: PlayerStyleSettings.stylePreset,
                    builder: (context, stylePreset, _) {
                      return SafeArea(
                        child: Column(
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onVerticalDragStart: _handleDismissDragStart,
                              onVerticalDragUpdate: _handleDismissDragUpdate,
                              onVerticalDragEnd: _handleDismissDragEnd,
                              onVerticalDragCancel: _handleDismissDragCancel,
                              child: Row(
                                children: [
                                  IconButton(
                                    tooltip: '收起播放器',
                                    onPressed: _closePlayer,
                                    icon: const Icon(AppIcons.chevronDown),
                                  ),
                                  Expanded(
                                    child: PlayerSpectrum(player: _player),
                                  ),
                                  IconButton(
                                    tooltip: '播放器外观',
                                    onPressed: () =>
                                        showPlayerStylePickerSheet(context),
                                    icon: const Icon(AppIcons.moreHorizontal),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: PageView(
                                controller: _pageController,
                                children: [
                                  _PageTickerGate(
                                    activePage: _activePage,
                                    page: 0,
                                    child: _PlayerView(
                                      player: _player,
                                      onTapLyrics: () =>
                                          _pageController.animateToPage(
                                            1,
                                            duration: const Duration(
                                              milliseconds: 280,
                                            ),
                                            curve: Curves.easeOut,
                                          ),
                                    ),
                                  ),
                                  _PageTickerGate(
                                    activePage: _activePage,
                                    page: 1,
                                    child: const PlayerLyricsView(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 长按空白处打开「更多」——歌曲详情/操作面板，和底部操作栏「更多」按钮
  /// 打开的是同一个面板（[showSongDetailSheet]），包括收藏、加入歌单、下载、
  /// 歌曲信息，以及跳去「播放器外观」的入口。
  ///
  /// 一开始做成了单独弹一个"播放样式"网格，后来发现这不是用户要的——长按
  /// 应该是这首歌的快捷菜单，样式切换只是其中顺带能到达的一站，不该是
  /// 长按唯一能做的事。
  void _openMorePanel(BuildContext context) {
    final song = _player.currentSong.value;
    if (song == null) {
      AppToast.show(context, '暂无歌曲');
      return;
    }
    Haptics.impact();
    showSongDetailSheet(context, song: song, enablePlayerAppearanceEntry: true);
  }
}

/// 让 PageView 里看不见的那一页停掉动画。
///
/// PageView 只有两页时，相邻页与视口的距离恒为 0，必然落在 cacheExtent 内，
/// 所以另一页**永远不会被 dispose** —— 沉浸样式的粒子封面即使被歌词页整个盖住，
/// 也还在每帧重算几千枚粒子并重绘。
///
/// [TickerMode] 正是框架为这种情况准备的开关：关掉之后，子树里所有用 vsync 建的
/// AnimationController 都会停摆，切回来自动恢复，不需要把「我可不可见」一层层
/// 透传给每个动画组件。
class _PageTickerGate extends StatelessWidget {
  final ValueNotifier<int> activePage;
  final int page;
  final Widget child;

  const _PageTickerGate({
    required this.activePage,
    required this.page,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: activePage,
      // child 从这里透传，页码变化时不会重建整棵子树，只切 TickerMode 的开关。
      child: child,
      builder: (context, active, child) {
        return TickerMode(enabled: active == page, child: child!);
      },
    );
  }
}

class _PlayerView extends StatelessWidget {
  final PlayerService player;
  final VoidCallback onTapLyrics;

  const _PlayerView({required this.player, required this.onTapLyrics});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlayerStylePreset>(
      valueListenable: PlayerStyleSettings.stylePreset,
      builder: (context, stylePreset, _) => LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth > box.maxHeight && box.maxWidth >= 720;
          final body = stylePreset == PlayerStylePreset.immersive
              ? PlayerImmersiveLayout(player: player, wide: wide)
              : Watch.builder(
                  builder: (context) {
                    final song = player.currentSongSignal.value;
                    return PlayerComposition(
                      style: stylePreset,
                      title: song?.title ?? '',
                      artist: song?.artist ?? '',
                      favorite: _PlayerFavoriteButton(song: song),
                      stage: stylePreset == PlayerStylePreset.poster
                          ? _PosterArtwork(songSignal: player.currentSongSignal)
                          : _LiveStage(
                              player: player,
                              song: song,
                              style: stylePreset,
                              onTapLyrics: onTapLyrics,
                            ),
                      lyrics: wide || stylePreset == PlayerStylePreset.pendolo
                          ? null
                          : MiniLyricsPreview(
                              stylePreset: stylePreset,
                              onTap: onTapLyrics,
                            ),
                      controls: stylePreset.capabilities.customBottomActions
                          ? PlayerBottomPanel(
                              player: player,
                              stylePreset: stylePreset,
                              onTapLyrics: onTapLyrics,
                              showMiniLyrics: false,
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                PlayerSeekBar(
                                  player: player,
                                  stylePreset: stylePreset,
                                ),
                                PlayerTransportRow(player: player),
                                AppSpacing.gapMd,
                              ],
                            ),
                    );
                  },
                );
          if (!wide) return body;
          return ValueListenableBuilder<bool>(
            valueListenable: PlayerStyleSettings.lyricsWide,
            builder: (context, large, child) => Row(
              children: [
                Expanded(flex: 5, child: child!),
                Expanded(
                  flex: large && box.maxWidth >= 832 ? 8 : 5,
                  child: const PlayerLyricsView(),
                ),
              ],
            ),
            child: body,
          );
        },
      ),
    );
  }
}

class _LyricTexts extends UnmodifiableListView<String> {
  _LyricTexts(List<LyricLine> lines) : super(lines.map((line) => line.text));
}

class _LiveStage extends StatelessWidget {
  const _LiveStage({
    required this.player,
    required this.song,
    required this.style,
    required this.onTapLyrics,
  });
  final PlayerService player;
  final SongEntity? song;
  final PlayerStylePreset style;
  final VoidCallback onTapLyrics;
  @override
  Widget build(BuildContext context) {
    final cover = LayoutBuilder(
      builder: (context, box) => song == null
          ? const Icon(AppIcons.musicNote)
          : ArtworkWidget(
              song: song!,
              size: box.biggest.shortestSide,
              borderRadius: 0,
              preferOriginal: true,
              keepPreviousUntilLoaded: true,
              placeholder: const Center(child: Icon(AppIcons.musicNote)),
            ),
    );
    final motion = PlayerStyleSettings.motion[style];
    if (motion == null) return ThemeStage(style: style, cover: cover);
    return ValueListenableBuilder<bool>(
      valueListenable: motion,
      builder: (context, enabled, _) => Watch.builder(
        builder: (context) {
          final dial = style == PlayerStylePreset.pendolo;
          final lyrics = LyricsService.instance;
          final lines = dial ? lyrics.lyricModelSignal.value?.lines : null;
          final duration =
              (dial ||
                  style == PlayerStylePreset.cassette ||
                  style == PlayerStylePreset.vinyl)
              ? player.durationSignal.value?.inMilliseconds ??
                    song?.durationMs ??
                    0
              : 0;
          final progress = duration > 0
              ? (player.positionSignal.value.inMilliseconds / duration).clamp(
                  0.0,
                  1.0,
                )
              : 0.0;
          return GestureDetector(
            onTap: dial ? onTapLyrics : null,
            child: ThemeStage(
              style: style,
              cover: cover,
              playing: enabled && player.isPlayingSignal.value,
              progress: progress,
              lines: lines == null ? const [] : _LyricTexts(lines),
              active: lines == null || lines.isEmpty
                  ? 0
                  : lyrics.activeIndexSignal.value.clamp(0, lines.length - 1),
            ),
          );
        },
      ),
    );
  }
}

class _PosterArtwork extends StatelessWidget {
  final Signal<SongEntity?> songSignal;

  const _PosterArtwork({required this.songSignal});

  @override
  Widget build(BuildContext context) {
    return Watch.builder(
      builder: (context) {
        final song = songSignal.value;
        return SizedBox(
          height: double.infinity,
          width: double.infinity,
          // Fade the cover's bottom to transparent so it dissolves into the
          // cover-color + 流光 background below (instead of a hard edge / white).
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white, Colors.white, Colors.transparent],
              stops: [0.0, 0.72, 1.0],
            ).createShader(rect),
            child: Stack(
              fit: StackFit.expand,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final boxSize = constraints.maxWidth > constraints.maxHeight
                        ? constraints.maxWidth
                        : constraints.maxHeight;
                    final child = song == null
                        ? const Center(child: Icon(AppIcons.musicNote))
                        : ArtworkWidget(
                            song: song,
                            size: boxSize,
                            borderRadius: 0,
                            preferOriginal: true,
                            keepPreviousUntilLoaded: true,
                            placeholder: const Center(
                              child: Icon(AppIcons.musicNote),
                            ),
                          );
                    return ClipRect(
                      child: OverflowBox(
                        maxWidth: boxSize,
                        maxHeight: boxSize,
                        child: child,
                      ),
                    );
                  },
                ),
                // Subtle top scrim so status-bar icons stay legible over art.
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x1A000000), Colors.transparent],
                      stops: [0.0, 0.22],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PlayerFavoriteButton extends StatefulWidget {
  final SongEntity? song;

  const _PlayerFavoriteButton({required this.song});

  @override
  State<_PlayerFavoriteButton> createState() => _PlayerFavoriteButtonState();
}

class _PlayerFavoriteButtonState extends State<_PlayerFavoriteButton> {
  final PlaylistsService _playlists = PlaylistsService.instance;
  bool _favoriteReady = false;
  bool _isFavorite = false;
  bool _loading = false;
  String _favoriteName = PlaylistsService.favoritePlaylistName;

  @override
  void initState() {
    super.initState();
    _loadFavoriteState();
  }

  @override
  void didUpdateWidget(covariant _PlayerFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song?.id != widget.song?.id) {
      _favoriteReady = false;
      _loadFavoriteState();
    }
  }

  Future<void> _loadFavoriteState() async {
    final song = widget.song;
    if (song == null) {
      if (mounted) {
        setState(() {
          _isFavorite = false;
          _loading = false;
        });
      }
      return;
    }
    setState(() => _loading = true);
    final favorite = await _playlists.loadFavoriteStatus(song.id);
    if (!mounted || widget.song?.id != song.id) return;
    final name = favorite.name;
    setState(() {
      _favoriteReady = true;
      _isFavorite = favorite.isFavorite;
      _loading = false;
      if (name.isNotEmpty) {
        _favoriteName = name;
      }
    });
  }

  Future<void> _toggleFavorite() async {
    final song = widget.song;
    if (_loading || song == null) return;
    setState(() => _loading = true);
    if (_isFavorite) {
      await _playlists.removeSongs(PlaylistsService.favoritePlaylistId, [
        song.id,
      ]);
      if (!mounted) return;
      setState(() {
        _isFavorite = false;
        _loading = false;
      });
      AppToast.show(context, '已从$_favoriteName移出');
    } else {
      await _playlists.addSongs(PlaylistsService.favoritePlaylistId, [song.id]);
      if (!mounted) return;
      setState(() {
        _isFavorite = true;
        _loading = false;
      });
      AppToast.show(context, '已添加到$_favoriteName');
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: AppIconSize.tapTarget,
        height: AppIconSize.tapTarget,
      ),
      icon: FavoriteIcon(
        selected: _isFavorite,
        animate: _favoriteReady,
        color: _isFavorite
            ? Colors.deepOrangeAccent
            : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.72),
      ),
      onPressed: widget.song == null || _loading ? null : _toggleFavorite,
    );
  }
}
