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

class ArtistsPage extends SignalStatefulWidget {
  const ArtistsPage({super.key});

  @override
  State<ArtistsPage> createState() => _ArtistsPageState();
}

class _ArtistsPageState extends State<ArtistsPage>
    with OwnedSignalsMixin, DeferredPageInitMixin {
  static const double _itemExtent = 64;
  static const String _prefsSortKey = artistsPrefsSortKey;
  static const String _prefsSortAscending = artistsPrefsSortAscending;
  static const String _prefsFilterUnknown = artistsPrefsFilterUnknown;
  static const String _prefsShowBlockedEntry = 'artists_show_blocked_entry_v1';
  static const String _prefsBlockedArtists = artistsPrefsBlockedArtists;

  final ScrollController _controller = ScrollController();

  int _loadGeneration = 0;
  late final _loading = createSignal(true);
  late final _groups = createSignal<List<ArtistGroup>>([]);
  late final _sortKey = createSignal('name');
  late final _ascending = createSignal(true);
  late final _filterUnknown = createSignal(false);
  late final _showBlockedEntry = createSignal(true);
  late final _blockedArtists = createSignal<Set<String>>({});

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
  void dispose() {
    SongDao.libraryVersion.removeListener(_handleLibraryVersionChanged);
    super.dispose();
  }

  @override
  Future<void> runDeferredInit() async {
    await _init();
  }

  Future<void> _init() async {
    await _loadPrefs();
    await _load();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    var key = (prefs.getString(_prefsSortKey) ?? 'name').trim();
    if (key.isEmpty) key = 'name';
    final asc = prefs.getBool(_prefsSortAscending) ?? true;
    final filterUnknown = prefs.getBool(_prefsFilterUnknown) ?? false;
    final showBlockedEntry = prefs.getBool(_prefsShowBlockedEntry) ?? true;
    final blocked = await BlockListService.instance.load(_prefsBlockedArtists);
    _sortKey.value = key;
    _ascending.value = asc;
    _filterUnknown.value = filterUnknown;
    _showBlockedEntry.value = showBlockedEntry;
    _blockedArtists.value = blocked;
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsSortKey, _sortKey.value);
    await prefs.setBool(_prefsSortAscending, _ascending.value);
    await prefs.setBool(_prefsFilterUnknown, _filterUnknown.value);
    await prefs.setBool(_prefsShowBlockedEntry, _showBlockedEntry.value);
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    _loading.value = true;
    final groups = await LibraryGroups.artists(
      _sortKey.value,
      _ascending.value,
      _filterUnknown.value,
      _blockedArtists.value,
    );
    if (!mounted || generation != _loadGeneration) return;
    _groups.value = groups.toList();
    _loading.value = false;
  }

  void _sortGroups(List<ArtistGroup> groups) => sortArtists(
    groups,
    _sortKey.value,
    _ascending.value,
    _filterUnknown.value,
  );

  void _showSortSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return SortSheet(
          title: '艺术家排序',
          options: const [
            SortOption(key: 'name', label: '名称', icon: AppIcons.sort),
            SortOption(
              key: 'songCount',
              label: '歌曲数',
              icon: AppIcons.musicNote,
            ),
            SortOption(key: 'albumCount', label: '专辑数', icon: AppIcons.album),
          ],
          currentKey: _sortKey.value,
          ascending: _ascending.value,
          onSelectKey: (value) {
            _sortKey.value = value;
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
                    title: '过滤未知艺术家',
                    value: _filterUnknown.value,
                    onChanged: (v) {
                      _filterUnknown.value = v;
                      final groups = _groups.value.toList();
                      _sortGroups(groups);
                      _groups.value = groups;
                      _savePrefs();
                    },
                  ),
                  AppSettingSwitchTile(
                    title: '显示已屏蔽入口',
                    value: _showBlockedEntry.value,
                    onChanged: (v) {
                      _showBlockedEntry.value = v;
                      _savePrefs();
                    },
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _blockArtist(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    await BlockListService.instance.add(_prefsBlockedArtists, trimmed);
    _blockedArtists.value = await BlockListService.instance.load(
      _prefsBlockedArtists,
    );
    if (!mounted) return;
    AppToast.show(context, '已屏蔽艺术家: $trimmed', type: ToastType.success);
    await _load();
  }

  void _showBlockedArtists() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return BlockedManagementSheet(
          title: '已屏蔽的艺术家',
          items: _blockedArtists.value.toList()
            ..sort((a, b) => pinyinKey(a).compareTo(pinyinKey(b))),
          onUnblock: (name) async {
            await BlockListService.instance.remove(_prefsBlockedArtists, name);
            _blockedArtists.value = await BlockListService.instance.load(
              _prefsBlockedArtists,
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

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        title: '艺术家',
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
              (_showBlockedEntry.value && _blockedArtists.value.isNotEmpty)
              ? 1
              : 0;
          final itemCount = _groups.value.length + headerCount;
          return RefreshIndicator(
            onRefresh: _load,
            child: MediaListView(
              controller: _controller,
              itemCount: itemCount,
              itemExtent: _itemExtent,
              isLoading: false,
              emptyText: '暂无艺术家',
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                12,
                AppPageScaffold.scrollableBottomPadding(
                  context,
                  hasBottomNav: true,
                ),
              ),
              indexLabelBuilder: (index) {
                if (index < headerCount) return '';
                final name = _groups.value[index - headerCount].name;
                if (name == '未知艺术家') return '↑';
                return IndexUtils.leadingLetter(name);
              },
              itemBuilder: (context, index) {
                if (headerCount == 1 && index == 0) {
                  final theme = Theme.of(context);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      height: 64,
                      child: Material(
                        color: theme.cardColor,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: _showBlockedArtists,
                          child: Row(
                            children: [
                              const SizedBox(width: 16),
                              Icon(
                                AppIcons.personOff,
                                color: theme.colorScheme.error,
                              ),
                              const SizedBox(width: 12),
                              const Expanded(child: Text('已屏蔽的艺术家')),
                              Text('${_blockedArtists.value.length} 个'),
                              const SizedBox(width: 8),
                              const Icon(AppIcons.chevronRight),
                              const SizedBox(width: 12),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }
                final g = _groups.value[index - headerCount];
                final initial = g.name.isNotEmpty
                    ? g.name.characters.first
                    : '?';
                return MediaListTile(
                  leading: ArtworkWidget(
                    song: g.representative,
                    size: 44,
                    borderRadius: 22,
                    placeholder: CircleAvatar(radius: 22, child: Text(initial)),
                  ),
                  title: g.name,
                  subtitle: '专辑：${g.albumCount}  歌曲：${g.songCount}',
                  selected: false,
                  multiSelect: false,
                  isHighlighted: false,
                  onTap: () {
                    Navigator.of(context).push(
                      buildAppPageRoute(
                        (_) => ArtistDetailPage(artistName: g.name),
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
                                  AppIcons.personOff,
                                  color: Colors.red,
                                ),
                                title: const Text('屏蔽艺术家'),
                                titleTextStyle: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                                onTap: () async {
                                  Navigator.pop(context);
                                  await _blockArtist(g.name);
                                },
                              ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
          );
        },
      ),
      bottomNavIndex: 0,
      onBottomNavTap: (index) => navigateToPrimaryDestination(context, index),
    );
  }
}
