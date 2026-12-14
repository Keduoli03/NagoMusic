import 'dart:async';
import 'package:nagomusic/app/theme/app_icons.dart';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;

import '../../app/services/block_list_service.dart';
import '../../app/services/library_groups.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/router/app_page_route.dart';
import '../../app/utils/deferred_page_init_mixin.dart';
import '../../components/common/blocked_management_sheet.dart';
import '../../components/index.dart';
import '../../app/utils/owned_signals_mixin.dart';
import 'library_detail_pages.dart';

class AlbumsPage extends SignalStatefulWidget {
  const AlbumsPage({super.key});

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<AlbumsPage>
    with OwnedSignalsMixin, DeferredPageInitMixin {
  static const String _prefsSortMode = albumsPrefsSortMode;
  static const String _prefsSortAscending = albumsPrefsSortAscending;
  static const String _prefsGridColumns = 'albums_grid_columns_v1';
  static const String _prefsShowBlockedEntry = 'albums_show_blocked_entry_v1';
  static const String _prefsBlockedAlbums = albumsPrefsBlockedAlbums;

  final ScrollController _gridController = ScrollController();
  final ScrollController _yearController = ScrollController();

  int _loadGeneration = 0;
  late final _loading = createSignal(true);
  late final _groups = createSignal<List<AlbumGroup>>([]);
  late final _sortMode = createSignal('name');
  late final _ascending = createSignal(true);
  late final _gridColumns = createSignal(2);
  late final _showBlockedEntry = createSignal(true);
  late final _blockedAlbums = createSignal<Set<String>>({});

  late final _indexPreviewLetter = createSignal<String?>(null);
  late final _indexPreviewVisible = createSignal(false);
  Timer? _indexPreviewTimer;

  double _gridAspectRatioForColumns(int cols) {
    if (cols == 2) return 0.76;
    if (cols == 3) return 0.65;
    return 0.57;
  }

  double _gridMainAxisSpacingForColumns(int cols) {
    return 12.0;
  }

  @override
  void initState() {
    super.initState();
    scheduleDeferredInit();
    // 常驻 tab（IndexedStack 保活），_init 只在这次 initState 里跑一次。别处
    // 删了音源之后，只有这个 notifier 能让本页知道数据库变了，主动重新分组。
    SongDao.libraryVersion.addListener(_handleLibraryVersionChanged);
  }

  void _handleLibraryVersionChanged() {
    if (!mounted) return;
    unawaited(_load());
  }

  @override
  Future<void> runDeferredInit() async {
    await _init();
  }

  @override
  void dispose() {
    _indexPreviewTimer?.cancel();
    _gridController.dispose();
    _yearController.dispose();
    SongDao.libraryVersion.removeListener(_handleLibraryVersionChanged);
    super.dispose();
  }

  Future<void> _init() async {
    await _loadPrefs();
    await _load();
  }

  void _activateIndexPreview(String letter) {
    _indexPreviewTimer?.cancel();
    final changed = _indexPreviewLetter.value != letter;
    if (_indexPreviewVisible.value && !changed) return;
    _indexPreviewLetter.value = letter;
    _indexPreviewVisible.value = true;
  }

  void _scheduleHideIndexPreview() {
    _indexPreviewTimer?.cancel();
    _indexPreviewTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      _indexPreviewVisible.value = false;
    });
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    var mode = (prefs.getString(_prefsSortMode) ?? 'name').trim();
    if (mode.isEmpty) mode = 'name';
    var asc = prefs.getBool(_prefsSortAscending) ?? true;
    var cols = prefs.getInt(_prefsGridColumns) ?? 2;
    if (cols < 2) cols = 2;
    if (cols > 4) cols = 4;
    final showBlocked = prefs.getBool(_prefsShowBlockedEntry) ?? true;
    final blocked = await BlockListService.instance.load(_prefsBlockedAlbums);
    _sortMode.value = mode;
    _ascending.value = asc;
    _gridColumns.value = cols;
    _showBlockedEntry.value = showBlocked;
    _blockedAlbums.value = blocked;
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsSortMode, _sortMode.value);
    await prefs.setBool(_prefsSortAscending, _ascending.value);
    await prefs.setInt(_prefsGridColumns, _gridColumns.value);
    await prefs.setBool(_prefsShowBlockedEntry, _showBlockedEntry.value);
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    _loading.value = true;
    final groups = await LibraryGroups.albums(
      _sortMode.value,
      _ascending.value,
      _blockedAlbums.value,
    );
    if (!mounted || generation != _loadGeneration) return;
    _groups.value = groups.toList();
    _loading.value = false;
  }

  void _sortGroups(List<AlbumGroup> groups) =>
      sortAlbums(groups, _sortMode.value, _ascending.value);

  void _showSortSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return SortSheet(
          title: '专辑排序',
          options: const [
            SortOption(key: 'name', label: '名称', icon: AppIcons.sort),
            SortOption(
              key: 'songCount',
              label: '歌曲数',
              icon: AppIcons.musicNote,
            ),
            SortOption(key: 'artist', label: '艺术家', icon: AppIcons.person),
            SortOption(key: 'year', label: '年份', icon: AppIcons.calendar),
          ],
          currentKey: _sortMode.value,
          ascending: _ascending.value,
          onSelectKey: (value) {
            _sortMode.value = value;
            final groups = _groups.value.toList();
            _sortGroups(groups);
            _groups.value = groups;
            _savePrefs();
          },
          onSelectAscending: (value) {
            _ascending.value = value;
            final groups = _groups.value.toList();
            _sortGroups(groups);
            _groups.value = groups;
            _savePrefs();
          },
          extra: SignalBuilder(
            builder: (context) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSettingSwitchTile(
                    title: '显示已屏蔽入口',
                    value: _showBlockedEntry.value,
                    onChanged: (v) {
                      _showBlockedEntry.value = v;
                      _savePrefs();
                    },
                  ),
                  if (_sortMode.value != 'year')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(
                              value: 2,
                              label: Text('二列'),
                              icon: Icon(AppIcons.grid),
                            ),
                            ButtonSegment(
                              value: 3,
                              label: Text('三列'),
                              icon: Icon(AppIcons.grid),
                            ),
                            ButtonSegment(
                              value: 4,
                              label: Text('四列'),
                              icon: Icon(AppIcons.grid),
                            ),
                          ],
                          selected: {_gridColumns.value},
                          onSelectionChanged: (selection) {
                            final v = selection.first;
                            _gridColumns.value = v;
                            _savePrefs();
                          },
                          showSelectedIcon: false,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _blockAlbum(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    await BlockListService.instance.add(_prefsBlockedAlbums, trimmed);
    _blockedAlbums.value = await BlockListService.instance.load(
      _prefsBlockedAlbums,
    );
    if (!mounted) return;
    AppToast.show(context, '已屏蔽专辑: $trimmed', type: ToastType.success);
    await _load();
  }

  void _showBlockedAlbums() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return BlockedManagementSheet(
          title: '已屏蔽的专辑',
          items: _blockedAlbums.value.toList()
            ..sort((a, b) => pinyinKey(a).compareTo(pinyinKey(b))),
          onUnblock: (name) async {
            await BlockListService.instance.remove(_prefsBlockedAlbums, name);
            _blockedAlbums.value = await BlockListService.instance.load(
              _prefsBlockedAlbums,
            );
            if (context.mounted) {
              Navigator.pop(context);
              _load();
            }
          },
        );
      },
    );
  }

  void _scrollToIndex(int index, BuildContext context) {
    if (!_gridController.hasClients) return;
    final headerHeight =
        (_showBlockedEntry.value && _blockedAlbums.value.isNotEmpty)
        ? 64.0 + 8.0
        : 8.0;
    final screenWidth = MediaQuery.of(context).size.width;
    final totalSpacing = 14.0 * (_gridColumns.value - 1);
    final totalPadding = 12.0 + 12.0;
    final itemWidth =
        (screenWidth - totalPadding - totalSpacing) / _gridColumns.value;
    final aspectRatio = _gridAspectRatioForColumns(_gridColumns.value);
    final itemHeight = itemWidth / aspectRatio;
    final rowHeight =
        itemHeight + _gridMainAxisSpacingForColumns(_gridColumns.value);
    final rowIndex = (index / _gridColumns.value).floor();
    final offset = rowIndex * rowHeight + headerHeight;
    final max = _gridController.position.maxScrollExtent;
    _gridController.jumpTo(offset.clamp(0.0, max));
  }

  Widget _buildGrid(BuildContext context) {
    final theme = Theme.of(context);
    final headerCount =
        (_showBlockedEntry.value && _blockedAlbums.value.isNotEmpty) ? 1 : 0;
    final showIndexBar = _groups.value.isNotEmpty;
    return Stack(
      children: [
        CustomScrollView(
          controller: _gridController,
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            if (headerCount == 1)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: SizedBox(
                    height: 64,
                    child: Material(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: _showBlockedAlbums,
                        child: Row(
                          children: [
                            const SizedBox(width: 16),
                            Icon(
                              AppIcons.album,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 12),
                            const Expanded(child: Text('已屏蔽的专辑')),
                            Text('${_blockedAlbums.value.length} 个'),
                            const SizedBox(width: 8),
                            const Icon(AppIcons.chevronRight),
                            const SizedBox(width: 12),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                0,
                12,
                AppPageScaffold.scrollableBottomPadding(
                  context,
                  hasBottomNav: true,
                ),
              ),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final g = _groups.value[index];
                  final artist = primaryArtistLabel(g.representative.artist);
                  final year = g.representative.fileModifiedMs == null
                      ? ''
                      : DateTime.fromMillisecondsSinceEpoch(
                          g.representative.fileModifiedMs!,
                        ).year.toString();
                  final subtitle = year.isEmpty
                      ? '${g.songCount}首 $artist'
                      : '${g.songCount}首 $year $artist';
                  return InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      Navigator.of(context).push(
                        buildAppPageRoute(
                          (_) => AlbumDetailPage(albumName: g.name),
                        ),
                      );
                    },
                    onLongPress: () {
                      showModalBottomSheet(
                        context: context,
                        backgroundColor: Colors.transparent,
                        builder: (context) {
                          return AppSheetPanel(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(
                                    AppIcons.album,
                                    color: Colors.red,
                                  ),
                                  title: const Text('屏蔽专辑'),
                                  titleTextStyle: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                  onTap: () async {
                                    Navigator.pop(context);
                                    await _blockAlbum(g.name);
                                  },
                                ),
                                const SizedBox(height: 8),
                              ],
                            ),
                          );
                        },
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          const gapAfterArtwork = 8.0;
                          const gapAfterTitle = 3.0;
                          const titleStyle = TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          );
                          final subtitleStyle =
                              (theme.textTheme.bodySmall ?? const TextStyle())
                                  .copyWith(
                                    fontSize: 12,
                                    height: 1.1,
                                    color: theme.textTheme.bodySmall?.color
                                        ?.withValues(alpha: 0.7),
                                  );

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, box) {
                                    final size = box.maxWidth.clamp(
                                      0.0,
                                      box.maxHeight.clamp(0.0, double.infinity),
                                    );
                                    if (size <= 0) {
                                      return const SizedBox.shrink();
                                    }
                                    return Align(
                                      alignment: Alignment.topLeft,
                                      child: ArtworkWidget(
                                        song: g.representative,
                                        size: size,
                                        borderRadius: 16,
                                        placeholder: Container(
                                          width: size,
                                          height: size,
                                          decoration: BoxDecoration(
                                            color: theme.cardColor,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(height: gapAfterArtwork),
                              Text(
                                g.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyle,
                              ),
                              const SizedBox(height: gapAfterTitle),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: subtitleStyle,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  );
                }, childCount: _groups.value.length),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: _gridColumns.value,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: _gridMainAxisSpacingForColumns(
                    _gridColumns.value,
                  ),
                  childAspectRatio: _gridAspectRatioForColumns(
                    _gridColumns.value,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (showIndexBar)
          Positioned(
            right: 0,
            top: 4,
            bottom: 4,
            child: DraggableScrollbar(
              controller: _gridController,
              itemCount: _groups.value.length,
              itemExtent: 0,
              getLabel: (index) {
                final name = _groups.value[index].name;
                if (name == '未知专辑') return '↑';
                return IndexUtils.leadingLetter(name);
              },
              onIndexChanged: _activateIndexPreview,
              onScrollRequest: (index) => _scrollToIndex(index, context),
              onDragEnd: _scheduleHideIndexPreview,
            ),
          ),
        IndexPreview(
          text: _indexPreviewLetter.value ?? '',
          visible: _indexPreviewVisible.value,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        title: '专辑',
        leading: IconButton(
          icon: const Icon(AppIcons.arrowLeft),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [SortActionButton(onTap: _showSortSheet)],
      ),
      body: SignalBuilder(
        builder: (context) {
          final headerCount =
              (_showBlockedEntry.value && _blockedAlbums.value.isNotEmpty)
              ? 1
              : 0;
          return RefreshIndicator(
            onRefresh: _load,
            child: _sortMode.value == 'year'
                ? Builder(
                    builder: (context) {
                      final grouped = <int, List<AlbumGroup>>{};
                      for (final g in _groups.value) {
                        final ms = g.representative.fileModifiedMs;
                        final year = ms == null || ms <= 0
                            ? 0
                            : DateTime.fromMillisecondsSinceEpoch(ms).year;
                        grouped.putIfAbsent(year, () => []).add(g);
                      }
                      final years = grouped.keys.toList()
                        ..sort(
                          (a, b) => _ascending.value
                              ? a.compareTo(b)
                              : b.compareTo(a),
                        );
                      return ListView.builder(
                        controller: _yearController,
                        padding: EdgeInsets.fromLTRB(
                          16,
                          16,
                          16,
                          AppPageScaffold.scrollableBottomPadding(
                            context,
                            hasBottomNav: true,
                          ),
                        ),
                        itemCount: headerCount + years.length,
                        itemBuilder: (context, index) {
                          if (headerCount == 1 && index == 0) {
                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              elevation: 0,
                              color: Theme.of(context).cardColor,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: ListTile(
                                leading: const Icon(
                                  AppIcons.album,
                                  color: Colors.red,
                                ),
                                title: const Text('已屏蔽的专辑'),
                                trailing: const Icon(AppIcons.chevronRight),
                                onTap: _showBlockedAlbums,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            );
                          }
                          final year = years[index - headerCount];
                          final albums = grouped[year] ?? const [];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 12,
                                  bottom: 4,
                                ),
                                child: Text(
                                  year == 0 ? '未知年份' : '$year',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                              ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: albums.length,
                                itemBuilder: (context, i) {
                                  final album = albums[i];
                                  final artist = primaryArtistLabel(
                                    album.representative.artist,
                                  );
                                  return GestureDetector(
                                    onLongPressStart: (details) {
                                      showModalBottomSheet(
                                        context: context,
                                        backgroundColor: Colors.transparent,
                                        builder: (context) {
                                          return AppSheetPanel(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                ListTile(
                                                  leading: const Icon(
                                                    AppIcons.album,
                                                    color: Colors.red,
                                                  ),
                                                  title: const Text('屏蔽专辑'),
                                                  titleTextStyle: TextStyle(
                                                    color: Theme.of(
                                                      context,
                                                    ).colorScheme.error,
                                                  ),
                                                  onTap: () async {
                                                    Navigator.pop(context);
                                                    await _blockAlbum(
                                                      album.name,
                                                    );
                                                  },
                                                ),
                                                const SizedBox(height: 8),
                                              ],
                                            ),
                                          );
                                        },
                                      );
                                    },
                                    child: ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: ArtworkWidget(
                                        song: album.representative,
                                        size: 48,
                                        borderRadius: 8,
                                      ),
                                      title: Text(
                                        album.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodyLarge,
                                      ),
                                      subtitle: Text(
                                        '${album.songCount}首 · $artist',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: Theme.of(
                                            context,
                                          ).textTheme.bodySmall?.color,
                                        ),
                                      ),
                                      onTap: () {
                                        Navigator.of(context).push(
                                          buildAppPageRoute(
                                            (_) => AlbumDetailPage(
                                              albumName: album.name,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                            ],
                          );
                        },
                      );
                    },
                  )
                : _buildGrid(context),
          );
        },
      ),
      bottomNavIndex: 0,
      onBottomNavTap: (index) => navigateToPrimaryDestination(context, index),
    );
  }
}
