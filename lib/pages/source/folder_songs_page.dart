import 'package:flutter/material.dart';
import 'package:nagomusic/app/theme/tokens.dart';
import 'package:path/path.dart' as p;
import 'package:signals_flutter/signals_flutter.dart';

import '../../app/services/bili/bili_music_service.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/local_music_service.dart';
import '../../app/services/log/log.dart';
import '../../app/services/lyrics/lyrics_repository.dart';
import '../../app/services/player_service.dart';
import '../../app/services/song_cache_cleanup.dart';
import '../../app/services/webdav/webdav_music_service.dart';
import '../../app/services/webdav/webdav_source_repository.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/app_icon_size.dart';
import '../../app/utils/multi_select_mixin.dart';
import '../../app/utils/natural_sort.dart';
import '../../components/index.dart';
import '../library/playlist_picker_sheet.dart';
import '../../app/utils/owned_signals_mixin.dart';
import '../songs/song_detail_sheet.dart';

class FolderSongsPage extends SignalStatefulWidget {
  final String title;
  final String sourceId;
  final String folderPath;
  final SongDao? songDao;
  final WebDavMusicService? webDavMusicService;
  final WebDavSourceRepository? webDavSourceRepository;

  const FolderSongsPage({
    super.key,
    required this.title,
    required this.sourceId,
    required this.folderPath,
    this.songDao,
    this.webDavMusicService,
    this.webDavSourceRepository,
  });

  @override
  State<FolderSongsPage> createState() => _FolderSongsPageState();
}

class _FolderSongsPageState extends State<FolderSongsPage>
    with OwnedSignalsMixin, MultiSelectMixin<FolderSongsPage> {
  static const String _logTag = 'FolderSongsPage';
  Set<String> _addedIds = const {};

  late final SongDao _songDao = widget.songDao ?? SongDao();
  late final WebDavMusicService _webDavService =
      widget.webDavMusicService ?? WebDavMusicService();
  late final WebDavSourceRepository _webDavRepo =
      widget.webDavSourceRepository ?? WebDavSourceRepository.instance;
  final ScrollController _scrollController = ScrollController();
  final LyricsRepository _lyricsRepo = LyricsRepository();
  final RemoveProgressController _removeProgress = RemoveProgressController();

  WebDavSource? _webDavSource;
  late String _activeFolderPath = widget.folderPath;

  /// 该页进入多选时保留此前的选中项，仅在退出时清空。
  @override
  bool get clearSelectionOnEnter => false;

  late final _songs = createSignal<List<SongEntity>>([]);
  late final _isLoading = createSignal(true);
  late final _canRefreshFolder = createSignal(false);
  late final _isRefreshing = createSignal(false);
  late final _currentSongId = createSignal<String?>(null);
  late final _sortKey = createSignal('title');
  late final _ascending = createSignal(true);
  late final _isSequentialPlay = createSignal(true);

  @override
  void initState() {
    super.initState();
    _loadInitialSongs();
    _resolveWebDavSource();

    // Listen to current song changes to highlight playing track
    final currentSong = PlayerService.instance.currentSong;
    _currentSongId.value = currentSong.value?.id;
    currentSong.addListener(_handleCurrentSongChanged);
  }

  @override
  void dispose() {
    PlayerService.instance.currentSong.removeListener(
      _handleCurrentSongChanged,
    );
    _scrollController.dispose();
    _removeProgress.dispose();
    super.dispose();
  }

  void _handleCurrentSongChanged() {
    if (!mounted) return;
    _currentSongId.value = PlayerService.instance.currentSong.value?.id;
  }

  Future<void> _resolveWebDavSource() async {
    final trimmedPath = widget.folderPath.trim();
    if (trimmedPath.isEmpty ||
        BiliMusicService.isLibraryFolderPath(trimmedPath)) {
      return;
    }
    if (widget.sourceId == 'local') {
      _canRefreshFolder.value = true;
      return;
    }
    try {
      final sources = await _webDavRepo.loadSources();
      WebDavSource? matched;
      for (final s in sources) {
        if (s.id == widget.sourceId) {
          matched = s;
          break;
        }
      }
      if (!mounted) return;
      _webDavSource = matched;
      _canRefreshFolder.value = matched != null;
    } catch (e, s) {
      AppLog.instance.w(
        _logTag,
        '解析 WebDAV 音源失败，sourceId=${widget.sourceId}',
        e,
        s,
      );
    }
  }

  Future<void> _refreshFolder() async {
    final source = _webDavSource;
    if (!_canRefreshFolder.value ||
        _isRefreshing.value ||
        multiSelect.value ||
        _isLoading.value) {
      return;
    }
    _isRefreshing.value = true;
    try {
      if (source == null) {
        final local = LocalMusicService(songDao: _songDao);
        final result = await local.scan(
          settings: await local.loadSettings(),
          folderPath: _activeFolderPath,
          isCancelled: () => !mounted,
          onProgress: (_) {},
        );
        if (!mounted) return;
        final previous = _songs.value.map((song) => song.id).toSet();
        await _loadSongs(previousIds: previous);
        if (mounted) {
          AppToast.show(
            context,
            result.added > 0 ? '新增 ${result.added} 首音频' : '没有新增音频',
          );
        }
        return;
      }
      final result = await _webDavService.scanFolder(
        source: source,
        folderPath: _activeFolderPath,
        isCancelled: () => !mounted,
      );
      if (!mounted) return;
      final refreshedUri = result.folderUri?.trim() ?? '';
      if (refreshedUri.isNotEmpty) {
        _activeFolderPath = refreshedUri;
      }
      await _loadSongs(addedIds: result.addedIds);
      if (!mounted) return;
      if (result.added > 0) {
        AppToast.show(context, '新增 ${result.added} 首音频');
      } else if (result.processed == 0) {
        AppToast.show(context, '云端文件夹暂无音频');
      } else {
        AppToast.show(context, '已是最新（共 ${result.processed} 首）');
      }
    } on WebDavScanException catch (e, s) {
      AppLog.instance.w(
        _logTag,
        '刷新文件夹失败，sourceId=${widget.sourceId} path=$_activeFolderPath',
        e,
        s,
      );
      if (mounted) {
        AppToast.show(context, e.message);
      }
    } catch (e, s) {
      AppLog.instance.w(
        _logTag,
        '刷新文件夹异常，sourceId=${widget.sourceId} path=$_activeFolderPath',
        e,
        s,
      );
      if (mounted) {
        AppToast.show(context, '刷新失败，请稍后重试');
      }
    } finally {
      if (mounted) {
        _isRefreshing.value = false;
      }
    }
  }

  late final _loadFailed = createSignal(false);

  Future<void> _loadInitialSongs() async {
    _isLoading.value = true;
    _loadFailed.value = false;
    try {
      await _loadSongs();
    } catch (e, s) {
      AppLog.instance.w(_logTag, '读取文件夹失败', e, s);
      if (mounted) _loadFailed.value = true;
    } finally {
      if (mounted) _isLoading.value = false;
    }
  }

  Future<void> _loadSongs({
    Set<String> addedIds = const {},
    Set<String>? previousIds,
  }) async {
    final allSourceSongs = await _songDao.fetchAll(sourceId: widget.sourceId);
    final activePath = _activeFolderPath.trim();
    final folderSongs = activePath.isEmpty
        ? allSourceSongs
        : BiliMusicService.isLibraryFolderPath(activePath)
        ? allSourceSongs.where(BiliMusicService.isBiliSong).toList()
        : allSourceSongs.where((s) {
            if (s.uri == null) return false;
            // Normalize paths for comparison
            final songDir = p.dirname(s.uri!).replaceAll('\\', '/');
            final targetDir = activePath.replaceAll('\\', '/');
            return songDir == targetDir;
          }).toList();

    if (mounted) {
      _addedIds = previousIds == null
          ? addedIds
          : folderSongs.map((song) => song.id).toSet().difference(previousIds);
      _songs.value = folderSongs;
    }
  }

  List<SongEntity>? _lastSortedInput;
  String? _lastSortKey;
  bool? _lastSortAscending;
  List<SongEntity>? _lastSortedResult;

  List<SongEntity> _sortedSongs(List<SongEntity> input) {
    final sortKey = _sortKey.value;
    final ascending = _ascending.value;
    if (identical(input, _lastSortedInput) &&
        sortKey == _lastSortKey &&
        ascending == _lastSortAscending &&
        _lastSortedResult != null) {
      return _lastSortedResult!;
    }
    final list = List<SongEntity>.from(input);
    final compareFileName = compareSongFileNames();
    int cmpText(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());
    int compare(SongEntity a, SongEntity b) {
      switch (sortKey) {
        case 'artist':
          return cmpText(a.artist, b.artist);
        case 'album':
          return cmpText(a.album ?? '', b.album ?? '');
        case 'duration':
          return (a.durationMs ?? 0).compareTo(b.durationMs ?? 0);
        case 'modifiedTime':
          return (a.fileModifiedMs ?? 0).compareTo(b.fileModifiedMs ?? 0);
        case 'fileName':
          return compareFileName(a, b);
        case 'title':
        default:
          return cmpText(a.title, b.title);
      }
    }

    list.sort((a, b) => ascending ? compare(a, b) : compare(b, a));
    _lastSortedInput = input;
    _lastSortKey = sortKey;
    _lastSortAscending = ascending;
    _lastSortedResult = list;
    return list;
  }

  void _showSortSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return SortSheet(
          options: const [
            SortOption(key: 'title', label: '歌曲名称', icon: AppIcons.sort),
            SortOption(key: 'artist', label: '歌手名称', icon: AppIcons.person),
            SortOption(key: 'album', label: '专辑名称', icon: AppIcons.album),
            SortOption(key: 'duration', label: '歌曲时长', icon: AppIcons.clock),
            SortOption(
              key: 'modifiedTime',
              label: '修改时间',
              icon: AppIcons.calendar,
            ),
            SortOption(key: 'fileName', label: '文件名称', icon: AppIcons.fileText),
          ],
          currentKey: _sortKey.value,
          ascending: _ascending.value,
          onSelectKey: (value) {
            _sortKey.value = value;
          },
          onSelectAscending: (value) {
            _ascending.value = value;
          },
        );
      },
    );
  }

  void _togglePlayMode() {
    _isSequentialPlay.value = !_isSequentialPlay.value;
  }

  Future<void> _openAddToPlaylistSheet() async {
    final ids = selection.toList(growable: false);
    if (ids.isEmpty) return;
    final added = await showAddToPlaylistDialog(context, songIds: ids);
    if (!mounted) return;
    if (added) {
      toggleMultiSelect();
    }
  }

  Future<void> _removeSelectedSongs() async {
    if (_removeProgress.isRemoving) {
      _removeProgress.showDialogOn(context);
      return;
    }
    final ids = selection.toList(growable: false);
    if (ids.isEmpty) return;
    final removedSongs = _songs.value
        .where((s) => ids.contains(s.id))
        .toList(growable: false);
    _removeProgress.start(removedSongs.length);
    _removeProgress.showDialogOn(context);

    // 数据库和播放队列一次清完，而不是每首歌各来一轮。deleteByIds 内部已经按
    // 500 切批，removeSongsById 同样收整个列表。
    final removedIds = removedSongs.map((s) => s.id).toList(growable: false);
    final removedCount = await _songDao.deleteByIds(removedIds);
    if (!mounted) return;
    await PlayerService.instance.removeSongsById(removedIds);
    if (!mounted) return;

    // 列表立刻反映结果 —— 后面删缓存文件是纯 I/O，用户不用等它逐个走完才看到
    // 行消失。
    final removedIdSet = removedIds.toSet();
    _songs.value = _songs.value
        .where((s) => !removedIdSet.contains(s.id))
        .toList();
    final currentId = _currentSongId.value;
    if (currentId != null && removedIdSet.contains(currentId)) {
      _currentSongId.value = null;
    }
    removeFromSelection(removedIdSet);

    // 缓存文件逐首删，进度条报的就是这一段（它才是真正耗时的部分）。
    var processed = 0;
    for (final song in removedSongs) {
      if (!mounted) break;
      await removeSongArtworkAndLyrics(song, _lyricsRepo);
      processed += 1;
      _removeProgress.update(processed);
    }
    if (!mounted) return;
    _removeProgress.finish(processed);
    AppToast.show(context, '已移除 $removedCount 首');
    exitMultiSelect();
  }

  void _playQueue(List<SongEntity> songs, SongEntity target) {
    if (songs.isEmpty) return;
    final queue = List<SongEntity>.from(songs);
    if (!_isSequentialPlay.value) {
      queue.shuffle();
    }
    final startIndex = queue.indexWhere((s) => s.id == target.id);
    PlayerService.instance.playQueue(queue, startIndex == -1 ? 0 : startIndex);
  }

  @override
  Widget build(BuildContext context) {
    final canRefresh =
        _canRefreshFolder.value &&
        !multiSelect.value &&
        !_isLoading.value &&
        !_loadFailed.value;
    final isRefreshing = _isRefreshing.value;
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      showMiniPlayer: !multiSelect.value,
      appBar: AppTopBar(
        title: widget.title,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (canRefresh)
            IconButton(
              constraints: const BoxConstraints.tightFor(
                width: AppIconSize.tapTarget,
                height: AppIconSize.tapTarget,
              ),
              icon: isRefreshing
                  ? const SizedBox.square(
                      dimension: AppIconSize.row,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.refresh),
              tooltip: isRefreshing ? '正在扫描本文件夹' : '刷新本文件夹',
              onPressed: isRefreshing ? null : _refreshFolder,
            ),
        ],
      ),
      body: SignalBuilder(
        builder: (context) {
          if (_isLoading.value) {
            return const Center(child: CircularProgressIndicator());
          }

          if (_loadFailed.value) {
            return Center(
              child: TextButton.icon(
                onPressed: _loadInitialSongs,
                icon: const Icon(AppIcons.refresh),
                label: const Text('读取失败，点击重试'),
              ),
            );
          }
          final scheme = Theme.of(context).colorScheme;
          final songs = _sortedSongs(_songs.value);
          final currentId = _currentSongId.value;
          final selected = selection;
          final isAllSelected = this.isAllSelected(songs.length);
          if (songs.isEmpty) {
            if (!canRefresh) return const Center(child: Text('此文件夹没有歌曲'));
            return RefreshIndicator(
              onRefresh: _refreshFolder,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: AppSpacing.card,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            AppIcons.folderOpen,
                            size: AppIconSize.play,
                            color: scheme.primary,
                          ),
                          AppSpacing.gapSm,
                          const Text(
                            '此文件夹没有歌曲',
                            style: AppTypography.title,
                            textAlign: TextAlign.center,
                          ),
                          AppSpacing.gapXs,
                          Text(
                            '下拉刷新，查找新增音频',
                            style: AppTypography.meta.on(
                              scheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          Widget listView = MediaListView(
            controller: _scrollController,
            physics: canRefresh ? const AlwaysScrollableScrollPhysics() : null,
            itemCount: songs.length,
            itemExtent:
                MediaQuery.textScalerOf(context)
                    .scale(AppIconSize.tapTarget)
                    .clamp(AppIconSize.tapTarget, double.infinity) +
                AppSpacing.lg,
            bottomInset: AppPageScaffold.scrollableBottomPadding(
              context,
              hasBottomNav: !multiSelect.value,
              showMiniPlayer: !multiSelect.value,
              minPadding: multiSelect.value ? 160 : 24,
            ),
            itemBuilder: (context, index) {
              final song = songs[index];
              final isPlaying = song.id == currentId;
              final isSelected = selected.contains(song.id);
              return MediaListTile(
                title: song.title,
                titleBadge: _addedIds.contains(song.id)
                    ? Container(
                        padding: AppSpacing.hXs,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: AppRadii.rBadge,
                        ),
                        child: Text(
                          '新',
                          semanticsLabel: '本次新增',
                          style: AppTypography.caption.strong.on(
                            scheme.onPrimaryContainer,
                          ),
                        ),
                      )
                    : null,
                subtitleLeading: QualityTagBadge(song: song),
                subtitle: song.artist,
                leading: ArtworkWidget(
                  song: song,
                  size: AppIconSize.tapTarget,
                  borderRadius: AppRadii.card,
                ),
                isHighlighted: isPlaying,
                selected: isSelected,
                multiSelect: multiSelect.value,
                onTap: () {
                  if (multiSelect.value) {
                    toggleSelected(song.id);
                    return;
                  }
                  _playQueue(songs, song);
                },
                onLongPress: () {
                  if (multiSelect.value) return;
                  showModalBottomSheet<void>(
                    context: context,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    builder: (_) => SongDetailSheet(song: song),
                  );
                },
              );
            },
          );

          if (canRefresh) {
            listView = RefreshIndicator(
              onRefresh: _refreshFolder,
              child: listView,
            );
          }

          return Column(
            children: [
              MediaListHeader(
                multiSelect: multiSelect.value,
                isAllSelected: isAllSelected,
                selectedCount: selectedCount,
                totalCount: songs.length,
                playbackCount: songs.length,
                isSequentialPlay: _isSequentialPlay.value,
                onToggleSelectAll: () =>
                    toggleSelectAll(songs.map((e) => e.id)),
                onPlay: () {
                  if (songs.isEmpty) return;
                  final queue = List<SongEntity>.from(songs);
                  if (!_isSequentialPlay.value) {
                    queue.shuffle();
                  }
                  PlayerService.instance.playQueue(queue, 0);
                },
                onTogglePlayMode: _togglePlayMode,
                onSort: _showSortSheet,
                onToggleMultiSelect: toggleMultiSelect,
              ),
              Expanded(child: listView),
              if (multiSelect.value)
                MultiSelectBottomBar(
                  actions: [
                    MultiSelectAction(
                      icon: AppIcons.queue,
                      label: '下一首播放',
                      onTap: selectedCount == 0
                          ? null
                          : () async {
                              final selectedSongs = songs
                                  .where((s) => selected.contains(s.id))
                                  .toList(growable: false);
                              await PlayerService.instance.insertNext(
                                selectedSongs,
                              );
                              if (!context.mounted) return;
                              AppToast.show(
                                context,
                                '已将 $selectedCount 首歌曲加入下一首播放',
                              );
                              toggleMultiSelect();
                            },
                    ),
                    MultiSelectAction(
                      icon: AppIcons.playlist,
                      label: '收藏到歌单',
                      onTap: selectedCount == 0
                          ? null
                          : _openAddToPlaylistSheet,
                    ),
                    MultiSelectAction(
                      icon: AppIcons.trash,
                      label: '移除',
                      isDestructive: true,
                      onTap: selectedCount == 0 ? null : _removeSelectedSongs,
                    ),
                  ],
                ),
            ],
          );
        },
      ),
      bottomNavIndex: !multiSelect.value ? 0 : null,
      onBottomNavTap: !multiSelect.value
          ? (index) => navigateToPrimaryDestination(context, index)
          : null,
    );
  }
}
