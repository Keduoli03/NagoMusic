import 'package:flutter/material.dart';
import 'package:nagomusic/app/theme/tokens.dart';
import 'package:path/path.dart' as p;
import 'package:signals_flutter/signals_flutter.dart';

import '../../app/services/artwork_cache_helper.dart';
import '../../app/services/bili/bili_music_service.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/log/log.dart';
import '../../app/services/lyrics/lyrics_repository.dart';
import '../../app/services/player_service.dart';
import '../../app/services/webdav/webdav_music_service.dart';
import '../../app/services/webdav/webdav_source_repository.dart';
import '../../app/state/song_state.dart';
import '../../app/utils/multi_select_mixin.dart';
import '../../app/utils/natural_sort.dart';
import '../../app/utils/uri_utils.dart';
import '../../components/index.dart';
import '../library/playlist_picker_sheet.dart';
import '../songs/song_detail_sheet.dart';

class FolderSongsPage extends StatefulWidget {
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
    with SignalsMixin, MultiSelectMixin<FolderSongsPage> {
  static const String _logTag = 'FolderSongsPage';
  static const double _itemExtent = 64;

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
    _loadSongs();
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
    if (source == null || _isRefreshing.value) return;
    _isRefreshing.value = true;
    try {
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
      await _loadSongs();
      if (!mounted) return;
      if (result.added > 0) {
        AppToast.show(context, '新增 ${result.added} 首音频');
      } else if (result.processed == 0) {
        AppToast.show(context, '当前文件夹暂无音频');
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
        AppToast.show(context, '刷新失败：$e');
      }
    } finally {
      if (mounted) {
        _isRefreshing.value = false;
      }
    }
  }

  Future<void> _loadSongs() async {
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
      _songs.value = folderSongs;
      _isLoading.value = false;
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
    final fileNameCache = sortKey == 'fileName'
        ? {
            for (final song in list)
              song.id: song.uri == null
                  ? ''
                  : UriUtils.extractFileName(song.uri!),
          }
        : const <String, String>{};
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
          return naturalCompare(
            fileNameCache[a.id] ?? '',
            fileNameCache[b.id] ?? '',
          );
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
      await _cleanupCachesForSongs([song]);
      processed += 1;
      _removeProgress.update(processed);
    }
    if (!mounted) return;
    _removeProgress.finish(processed);
    AppToast.show(context, '已移除 $removedCount 首');
    exitMultiSelect();
  }

  Future<void> _cleanupCachesForSongs(List<SongEntity> songs) async {
    if (songs.isEmpty) return;
    for (final song in songs) {
      await _lyricsRepo.removeCachedLrc(song.id);
      final coverPath = (song.localCoverPath ?? '').trim();
      if (coverPath.isNotEmpty) {
        await ArtworkCacheHelper.removeCachedArtworkByPath(coverPath);
      }
      await ArtworkCacheHelper.removeCachedArtwork(key: song.id);
    }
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
    final canRefresh = _canRefreshFolder.value && !multiSelect.value;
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
              icon: isRefreshing
                  ? const SizedBox.square(
                      dimension: AppSpacing.lg,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.refresh),
              tooltip: '刷新本文件夹',
              onPressed: isRefreshing ? null : _refreshFolder,
            ),
        ],
      ),
      body: Watch.builder(
        builder: (context) {
          if (_isLoading.value) {
            return const Center(child: CircularProgressIndicator());
          }

          final songs = _sortedSongs(_songs.value);
          final currentId = _currentSongId.value;
          final selected = selection;
          final isAllSelected = this.isAllSelected(songs.length);
          final pullToRefreshEnabled =
              _canRefreshFolder.value && !multiSelect.value;

          if (songs.isEmpty) {
            const empty = Center(child: Text('此文件夹没有歌曲'));
            if (!pullToRefreshEnabled) return empty;
            return RefreshIndicator(
              onRefresh: _refreshFolder,
              child: const CustomScrollView(
                physics: AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverFillRemaining(hasScrollBody: false, child: empty),
                ],
              ),
            );
          }

          Widget listView = MediaListView(
            controller: _scrollController,
            physics: pullToRefreshEnabled
                ? const AlwaysScrollableScrollPhysics()
                : null,
            itemCount: songs.length,
            itemExtent: _itemExtent,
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
                subtitleLeading: QualityTagBadge(song: song),
                subtitle: song.artist,
                leading: ArtworkWidget(song: song, size: 48, borderRadius: 8),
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

          if (pullToRefreshEnabled) {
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
                onConfigurePlay: () {},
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
