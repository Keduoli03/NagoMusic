import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:signals/signals.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;

import '../../app/router/app_page_route.dart';
import '../../app/router/app_router.dart';
import '../../app/services/app_update_service.dart';
import '../../app/services/backup/backup_service.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/library_refresh_service.dart';
import '../../app/services/log/log.dart';
import '../../app/services/player_service.dart';
import '../../app/services/playlists_service.dart';
import '../../app/state/settings_state.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/tokens.dart';
import '../../components/dialog/app_update_dialog.dart';
import '../../components/index.dart';
import '../library/albums_page.dart';
import '../library/artists_page.dart';
import '../library/playlist_detail_page.dart';
import '../library/playlists_page.dart';
import 'home_data_controller.dart';
import 'home_models.dart';
import 'home_recommender.dart';
import 'recent_playback_page.dart';
import 'widgets/discovery_card.dart';
import 'widgets/home_quick_library.dart';
import 'widgets/home_recent_section.dart';
import '../../app/utils/owned_signals_mixin.dart';
import 'widgets/home_recommendation_section.dart';

class HomePage extends SignalStatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with OwnedSignalsMixin {
  static const String _logTag = 'HomePage';

  final PlayerService _player = PlayerService.instance;
  final LibraryRefreshService _libraryRefreshService =
      LibraryRefreshService.instance;
  final HomeDataController _dataController = HomeDataController();
  bool _libraryRefreshTried = false;
  EffectCleanup? _playerSongSub;

  late final _recentSongs = createSignal<List<SongEntity>>([]);
  late final _favoriteCount = createSignal(0);
  late final _playlistCount = createSignal(0);
  late final _activeDiscovery = createSignal<DiscoveryKind?>(null);
  int _loadGeneration = 0;
  Future<void>? _pendingLoad;
  late final _recommendations = createSignal<HomeRecommendations>((
    daily: const [],
    heart: const [],
    recommended: const [],
  ));

  @override
  void initState() {
    super.initState();
    SongDao.libraryVersion.addListener(_handleLibraryVersionChanged);
    _playerSongSub = _player.currentSongSignal.subscribe(_handleSongPlayed);
    unawaited(_tryAutoPlayOnAppLaunch());
    unawaited(_tryRefreshLibraryOnLaunch());
    unawaited(_tryCheckUpdateOnLaunch());
    unawaited(BackupService.instance.maybeAutoBackupOnLaunch());
    _load();
  }

  void _handleLibraryVersionChanged() {
    if (!mounted) return;
    unawaited(_load());
  }

  void _handleSongPlayed(SongEntity? song) {
    if (song == null || !mounted) return;
    // 当前播放曲目插入最近播放队首，不必等到 30 秒落库后再刷新首页。
    final current = _recentSongs.value;
    if (current.firstOrNull?.id == song.id) return;
    final next = <SongEntity>[
      song,
      ...current.where((item) => item.id != song.id),
    ];
    _recentSongs.value = next.take(8).toList();
  }

  @override
  void dispose() {
    _playerSongSub?.call();
    SongDao.libraryVersion.removeListener(_handleLibraryVersionChanged);
    super.dispose();
  }

  Future<void> _tryCheckUpdateOnLaunch() async {
    await AppLaunchUpdateSettings.ensureLoaded();
    if (AppLaunchUpdateSettings.hasCheckedUpdateThisSession) return;
    AppLaunchUpdateSettings.hasCheckedUpdateThisSession = true;
    if (!AppLaunchUpdateSettings.autoCheckUpdateOnLaunch.value) return;
    // Let the app settle before reaching out / showing a dialog.
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    try {
      final current = await AppUpdateService.instance.currentVersion();
      final info = await AppUpdateService.instance.checkLatest(current);
      if (!mounted ||
          !info.hasUpdate ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await showAppUpdateDialog(context, info: info, currentVersion: current);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '启动时自动检查更新失败', e, s);
    }
  }

  Future<void> _tryAutoPlayOnAppLaunch() async {
    await AppLaunchPlaybackSettings.ensureLoaded();
    if (AppLaunchPlaybackSettings.hasHandledAutoPlayThisSession) {
      return;
    }
    AppLaunchPlaybackSettings.hasHandledAutoPlayThisSession = true;
    if (!mounted || !AppLaunchPlaybackSettings.autoPlayOnAppLaunch.value) {
      return;
    }
    var attempts = 0;
    while (_player.currentSong.value == null && attempts < 8) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      attempts += 1;
    }
    while (!_player.hasLoadedAudioSource && attempts < 16) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      attempts += 1;
    }
    if (_player.currentSong.value == null ||
        _player.isPlaying.value ||
        !_player.hasLoadedAudioSource) {
      return;
    }
    try {
      await _player.play();
    } catch (e, s) {
      AppLog.instance.w(_logTag, '启动时自动播放失败', e, s);
    }
  }

  Future<void> _tryRefreshLibraryOnLaunch() async {
    if (_libraryRefreshTried) return;
    _libraryRefreshTried = true;

    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;

    final result = await _libraryRefreshService.refreshOnLaunch();
    if (!mounted || result == null) return;
    if (!result.hasChanges) return;

    // SongDao already notified the page when the scan committed.
    await _pendingLoad;
    if (!mounted) return;

    final parts = <String>[];
    if (result.localAdded > 0) {
      parts.add('本地 ${result.localAdded} 首');
    }
    if (result.cloudAdded > 0) {
      parts.add('云端 ${result.cloudAdded} 首');
    }
    final detail = parts.join('，');
    AppToast.show(context, '已自动刷新音源，新增 $detail', type: ToastType.success);
  }

  Future<void> _load() {
    _loadGeneration++;
    return _pendingLoad ??= _drainLoads();
  }

  Future<void> _drainLoads() async {
    try {
      int generation;
      do {
        generation = _loadGeneration;
        await _loadSnapshot(generation);
      } while (mounted && generation != _loadGeneration);
    } finally {
      _pendingLoad = null;
    }
  }

  Future<void> _loadSnapshot(int generation) async {
    final result = await _dataController.load();
    if (!mounted || generation != _loadGeneration) return;

    batch(() {
      _recentSongs.value = result.recentSongs;
      _favoriteCount.value = result.favoriteSongIds.length;
      _playlistCount.value = result.playlistCount;
    });
    final recommender = HomeRecommender(
      now: DateTime.now(),
      playCounts: result.playCounts,
      lastPlayedMs: result.lastPlayedMs,
      favoriteIds: result.favoriteSongIds,
    );
    final recommendations = await compute(rankHomeSongs, (
      recommender,
      result.librarySongs,
    ));
    if (!mounted || generation != _loadGeneration) return;
    _recommendations.value = recommendations;
  }

  late final _discoveryCovers = computed<List<SongEntity?>>(() {
    final recommendations = _recommendations.value;
    return _distinctDiscoveryCovers([
      recommendations.daily,
      recommendations.recommended,
      recommendations.heart,
    ]);
  });

  List<SongEntity?> _distinctDiscoveryCovers(List<List<SongEntity>> groups) {
    final usedIds = <String>{};
    return groups
        .map((songs) {
          SongEntity? selected;
          for (final song in songs) {
            if (!usedIds.contains(song.id)) {
              selected = song;
              break;
            }
          }
          selected ??= songs.firstOrNull;
          if (selected != null) usedIds.add(selected.id);
          return selected;
        })
        .toList(growable: false);
  }

  Future<void> _playDiscoveryQueue(
    List<SongEntity> songs,
    DiscoveryKind kind,
  ) async {
    if (songs.isEmpty) {
      AppToast.show(context, '曲库还没有可播放的歌曲');
      return;
    }
    _activeDiscovery.value = kind;
    await _player.playQueue(songs, 0);
  }

  bool _isDiscoveryQueueActive(
    DiscoveryKind kind,
    List<SongEntity> songs,
    List<SongEntity> playerQueue,
  ) {
    if (_activeDiscovery.value != kind) return false;
    final playableIds = songs
        .where((song) => (song.uri ?? '').trim().isNotEmpty)
        .map((song) => song.id)
        .toList(growable: false);
    if (playableIds.length != playerQueue.length || playableIds.isEmpty) {
      return false;
    }
    for (var index = 0; index < playableIds.length; index++) {
      if (playableIds[index] != playerQueue[index].id) return false;
    }
    return true;
  }

  Future<void> _openPage(Widget page) async {
    await Navigator.of(context).push(buildAppPageRoute<void>((_) => page));
    if (!mounted) return;
    unawaited(_load());
  }

  void _openSearch() {
    Navigator.pushNamed(context, AppRoutes.search);
  }

  void _openRecentPlayback() {
    unawaited(_openPage(const RecentPlaybackPage()));
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bottomPadding = AppPageScaffold.scrollableBottomPadding(
      context,
      hasBottomNav: true,
    );

    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        titleWidget: Text('发现', style: AppTypography.topBar.strong.on(c.text)),
        showBackButton: false,
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: '最近播放',
            icon: const Icon(AppIcons.history),
            onPressed: _openRecentPlayback,
          ),
          IconButton(
            tooltip: '搜索',
            icon: const Icon(AppIcons.search),
            onPressed: _openSearch,
          ),
          AppSpacing.wGapXs,
        ],
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      bottomNavIndex: 0,
      onBottomNavTap: (index) => navigateToPrimaryDestination(context, index),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: AppSpacing.pageInsets(
            top: AppSpacing.sm,
            bottom: bottomPadding,
          ),
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = AppSpacing.sm;
                final cardWidth = (constraints.maxWidth - gap * 2) / 3;
                final rowHeight = DiscoveryCard.heightForWidth(
                  context,
                  cardWidth,
                );
                return SizedBox(
                  height: rowHeight,
                  child: SignalBuilder(
                    builder: (context) {
                      final covers = _discoveryCovers.value;
                      final specs = <DiscoverySpec>[
                        DiscoverySpec(
                          kind: DiscoveryKind.daily,
                          eyebrow: '每日推荐',
                          title: '今日限定好歌',
                          icon: AppIcons.calendar,
                          accent: scheme.primary,
                          cover: covers[0],
                          songs: _recommendations.value.daily,
                        ),
                        DiscoverySpec(
                          kind: DiscoveryKind.recommended,
                          eyebrow: '私人雷达',
                          title: '重温熟悉旋律',
                          icon: AppIcons.radar,
                          accent: scheme.secondary,
                          cover: covers[1],
                          songs: _recommendations.value.recommended,
                        ),
                        DiscoverySpec(
                          kind: DiscoveryKind.heart,
                          eyebrow: '心动模式',
                          title: '红心与相似推荐',
                          icon: AppIconsFilled.heart,
                          accent: kLike,
                          cover: covers[2],
                          songs: _recommendations.value.heart,
                        ),
                      ];
                      return Row(
                        children: [
                          for (var i = 0; i < specs.length; i++) ...[
                            if (i > 0) AppSpacing.wGapSm,
                            Expanded(
                              child: SignalBuilder(
                                builder: (context) => DiscoveryCard(
                                  eyebrow: specs[i].eyebrow,
                                  title: specs[i].title,
                                  icon: specs[i].icon,
                                  song: specs[i].cover,
                                  accent: specs[i].accent,
                                  active: _isDiscoveryQueueActive(
                                    specs[i].kind,
                                    specs[i].songs,
                                    _player.queueSignal.value,
                                  ),
                                  playing: _player.isPlayingSignal.value,
                                  onTap: () => _playDiscoveryQueue(
                                    specs[i].songs,
                                    specs[i].kind,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                );
              },
            ),
            AppSpacing.gapXl,
            SignalBuilder(
              builder: (context) => HomeQuickLibrary(
                favoriteCount: _favoriteCount.value,
                playlistCount: _playlistCount.value,
                onFavorites: () => _openPage(
                  const PlaylistDetailPage(
                    playlistId: PlaylistsService.favoritePlaylistId,
                  ),
                ),
                onPlaylists: () => _openPage(const PlaylistsPage()),
                onAlbums: () => _openPage(const AlbumsPage()),
                onArtists: () => _openPage(const ArtistsPage()),
              ),
            ),
            SignalBuilder(
              builder: (context) {
                final recentSongs = _recentSongs.value;
                if (recentSongs.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppSpacing.gapXl,
                    HomeRecentSection(
                      songs: recentSongs,
                      currentSongId: _player.currentSongSignal.value?.id,
                      isPlaying: _player.isPlayingSignal.value,
                      onMore: _openRecentPlayback,
                      onTapSong: (index) async {
                        await _player.playQueue(recentSongs, index);
                      },
                    ),
                  ],
                );
              },
            ),
            AppSpacing.gapXl,
            SignalBuilder(
              builder: (context) {
                final recommendedSongs = _recommendations.value.recommended;
                return HomeRecommendationSection(
                  songs: recommendedSongs,
                  currentSongId: _player.currentSongSignal.value?.id,
                  isPlaying: _player.isPlayingSignal.value,
                  onPlayAll: () => _playDiscoveryQueue(
                    recommendedSongs,
                    DiscoveryKind.recommended,
                  ),
                  onTapSong: (song) async {
                    final index = recommendedSongs.indexWhere(
                      (item) => item.id == song.id,
                    );
                    await _player.playQueue(
                      recommendedSongs,
                      index < 0 ? 0 : index,
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
