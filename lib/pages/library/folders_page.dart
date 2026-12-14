import '../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';
import 'package:nagomusic/app/theme/app_icons.dart';
import 'package:path/path.dart' as p;
import 'package:signals_flutter/signals_flutter.dart';

import '../../app/router/app_page_route.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/bili/bili_music_service.dart';
import '../../app/services/webdav/webdav_music_service.dart';
import '../../app/services/log/log.dart';
import '../../app/state/song_state.dart';
import '../../app/utils/natural_sort.dart';
import '../../components/index.dart';
import '../../app/utils/owned_signals_mixin.dart';
import '../source/folder_songs_page.dart';

/// A folder group: all audio sharing the same parent directory within one
/// source. Designed for audiobook libraries where "one folder = one book".
class _FolderGroup {
  final String sourceId;
  final String path; // dirname of the songs' uri (normalized with '/')
  final String name; // display name (basename of path)
  final bool isLocal;
  final int count;
  final SongEntity representative;

  const _FolderGroup({
    required this.sourceId,
    required this.path,
    required this.name,
    required this.isLocal,
    required this.count,
    required this.representative,
  });
}

class FoldersPage extends SignalStatefulWidget {
  final SongDao? songDao;
  final WebDavMusicService? webDavMusicService;

  const FoldersPage({super.key, this.songDao, this.webDavMusicService});

  @override
  State<FoldersPage> createState() => _FoldersPageState();
}

class _FoldersPageState extends State<FoldersPage> with OwnedSignalsMixin {
  late final SongDao _songDao = widget.songDao ?? SongDao();

  late final _folders = createSignal<List<_FolderGroup>>([]);
  late final _loading = createSignal(true);

  @override
  void initState() {
    super.initState();
    SongDao.libraryVersion.addListener(_handleLibraryChanged);
    _load();
  }

  @override
  void dispose() {
    SongDao.libraryVersion.removeListener(_handleLibraryChanged);
    super.dispose();
  }

  void _handleLibraryChanged() {
    if (!mounted) return;
    _load();
  }

  int _loadVersion = 0;

  Future<void> _load({bool refresh = false}) async {
    final version = ++_loadVersion;
    final List<SongEntity> songs;
    try {
      songs = refresh
          ? await _songDao.fetchAll()
          : await _songDao.fetchAllCached();
    } catch (e, s) {
      AppLog.instance.w('FoldersPage', '读取文件夹列表失败', e, s);
      if (mounted && version == _loadVersion) {
        _loading.value = false;
        AppToast.show(context, '读取失败，请下拉重试');
      }
      return;
    }
    if (!mounted || version != _loadVersion) return;
    final map = <String, List<SongEntity>>{};
    for (final song in songs) {
      final uri = (song.uri ?? '').trim();
      if (uri.isEmpty) continue;
      // Must match FolderSongsPage's folder derivation exactly so the detail
      // page can filter correctly.
      final folder = BiliMusicService.isBiliSong(song)
          ? BiliMusicService.libraryFolderPath
          : p.dirname(uri).replaceAll('\\', '/');
      final key = '${song.sourceId ?? ''}|$folder';
      map.putIfAbsent(key, () => []).add(song);
    }

    final groups = <_FolderGroup>[];
    for (final entry in map.entries) {
      final first = entry.value.first;
      final folder = entry.key.substring(entry.key.indexOf('|') + 1);
      final name = BiliMusicService.isLibraryFolderPath(folder)
          ? BiliMusicService.libraryFolderName
          : p.basename(folder).trim();
      groups.add(
        _FolderGroup(
          sourceId: first.sourceId ?? '',
          path: folder,
          name: name.isEmpty ? '根目录' : name,
          isLocal: first.isLocal,
          count: entry.value.length,
          representative: first,
        ),
      );
    }
    groups.sort((a, b) => naturalCompare(a.name, b.name));

    if (!mounted) return;
    _folders.value = groups;
    _loading.value = false;
  }

  void _openFolder(_FolderGroup folder) {
    Navigator.of(context).push(
      buildAppPageRoute<void>(
        (_) => FolderSongsPage(
          title: folder.name,
          sourceId: folder.sourceId,
          folderPath: folder.path,
          songDao: _songDao,
          webDavMusicService: widget.webDavMusicService,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        title: '文件夹',
        leading: IconButton(
          icon: const Icon(AppIcons.arrowLeft),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      bottomNavIndex: 0,
      onBottomNavTap: (index) => navigateToPrimaryDestination(context, index),
      body: SignalBuilder(
        builder: (context) {
          if (_loading.value) {
            return const Center(child: CircularProgressIndicator());
          }
          final folders = _folders.value;

          final bottomPadding = AppPageScaffold.scrollableBottomPadding(
            context,
            hasBottomNav: true,
          );
          return RefreshIndicator(
            onRefresh: () => _load(refresh: true),
            child: folders.isEmpty
                ? const CustomScrollView(
                    physics: AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text('还没有可显示的文件夹')),
                      ),
                    ],
                  )
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(12, 8, 12, bottomPadding),
                    itemCount: folders.length,
                    itemBuilder: (context, index) {
                      return _FolderTile(
                        folder: folders[index],
                        onTap: () => _openFolder(folders[index]),
                      );
                    },
                  ),
          );
        },
      ),
    );
  }
}

class _FolderTile extends StatelessWidget {
  final _FolderGroup folder;
  final VoidCallback onTap;

  const _FolderTile({required this.folder, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: ArtworkWidget(
                        song: folder.representative,
                        size: 52,
                        borderRadius: 10,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        AppIcons.folder,
                        size: AppIconSize.auxiliary,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${folder.isLocal ? '本地' : '云端'} · ${folder.count} 个音频',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  AppIcons.chevronRight,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
