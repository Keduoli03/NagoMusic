import 'package:flutter/material.dart';
import 'package:nagomusic/app/theme/app_icons.dart';
import 'package:path/path.dart' as p;
import 'package:signals/signals_flutter.dart';

import '../../app/router/app_page_route.dart';
import '../../app/services/block_list_service.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../components/index.dart';
import 'folder_info.dart';
import '../../app/utils/owned_signals_mixin.dart';
import 'folder_songs_page.dart';

/// 文件夹列表页：本地音乐和 WebDAV 各音源共用。
///
/// 区别只在参数：本地音乐用固定的 [blockedKey]（`blocked_folders`）和自带的
/// 设置页，WebDAV 每个音源一个屏蔽列表键，设置动作由调用方传入。
class FolderBrowserPage extends SignalStatefulWidget {
  const FolderBrowserPage({
    super.key,
    required this.sourceId,
    required this.sourceName,
    required this.blockedKey,
    required this.emptyText,
    this.folderIcon = AppIcons.folder,
    this.onOpenSettings,
  });

  final String sourceId;
  final String sourceName;
  final String blockedKey;
  final String emptyText;
  final IconData folderIcon;
  final Future<void> Function()? onOpenSettings;

  @override
  State<FolderBrowserPage> createState() => _FolderBrowserPageState();
}

class _FolderBrowserPageState extends State<FolderBrowserPage>
    with OwnedSignalsMixin {
  final SongDao _songDao = SongDao();

  late final _folders = createSignal<List<FolderInfo>>([]);
  late final _isLoading = createSignal(true);
  late final _blockedFolders = createSignal<Set<String>>({});

  @override
  void initState() {
    super.initState();
    SongDao.libraryVersion.addListener(_handleLibraryChanged);
    _loadFolders();
  }

  @override
  void dispose() {
    SongDao.libraryVersion.removeListener(_handleLibraryChanged);
    super.dispose();
  }

  void _handleLibraryChanged() {
    if (!mounted) return;
    _loadFolders(showLoading: false);
  }

  Future<void> _loadFolders({bool showLoading = true}) async {
    if (showLoading) {
      _isLoading.value = true;
    }
    final songs = await _songDao.fetchAll(sourceId: widget.sourceId);
    final blocked = await BlockListService.instance.load(widget.blockedKey);

    if (mounted) {
      _blockedFolders.value = blocked;
    }

    final folderCounts = <String, int>{};
    for (final song in songs) {
      final uri = song.uri;
      if (uri == null) continue;
      // 本地路径和 WebDAV 地址都按父目录分组。
      var dir = p.dirname(uri).replaceAll('\\', '/');
      if (dir.endsWith('/') && dir.length > 1) {
        dir = dir.substring(0, dir.length - 1);
      }
      if (blocked.contains(dir)) continue;
      folderCounts[dir] = (folderCounts[dir] ?? 0) + 1;
    }

    final list =
        folderCounts.entries.map((entry) {
          final path = entry.key;
          var name = p.basename(path);
          if (name.isEmpty) name = path;
          if (name.isEmpty) name = '/';
          // WebDAV 目录名可能是百分号编码的。
          try {
            name = Uri.decodeComponent(name);
          } catch (_) {}
          return FolderInfo(id: path, name: name, count: entry.value);
        }).toList()..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );

    if (mounted) {
      _folders.value = list;
      _isLoading.value = false;
    }
  }

  Future<void> _openSettings() async {
    final action = widget.onOpenSettings;
    if (action == null) return;
    await action();
    if (!mounted) return;
    await _loadFolders();
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        title: widget.sourceName,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (widget.onOpenSettings != null)
            IconButton(
              icon: const Icon(AppIcons.settings),
              tooltip: '设置',
              onPressed: _openSettings,
            ),
        ],
      ),
      body: SignalBuilder(
        builder: (context) {
          if (_isLoading.value) {
            return const Center(child: CircularProgressIndicator());
          }

          final folders = _folders.value;
          final blocked = _blockedFolders.value;
          final hasBlocked = blocked.isNotEmpty;
          final headerCount = hasBlocked ? 1 : 0;
          final itemCount = folders.length + headerCount;

          if (itemCount == 0) {
            return Center(child: Text(widget.emptyText));
          }

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 160),
            itemCount: itemCount,
            separatorBuilder: (context, index) {
              if (hasBlocked && index == 0) return const SizedBox.shrink();
              return const Divider(height: 1);
            },
            itemBuilder: (context, index) {
              if (hasBlocked && index == 0) {
                return BlockedFoldersEntryCard(
                  blockListKey: widget.blockedKey,
                  blocked: blocked.toList(),
                  onChanged: _loadFolders,
                );
              }

              final folder = folders[index - headerCount];
              return SourceTile(
                icon: widget.folderIcon,
                title: folder.name,
                subtitle: '${folder.count} 首歌曲',
                actions: [],
                onLongPress: () {
                  showBlockFolderSheet(
                    context,
                    blockListKey: widget.blockedKey,
                    folderId: folder.id,
                    folderName: folder.name,
                    onBlocked: _loadFolders,
                  );
                },
                onTap: () {
                  Navigator.push(
                    context,
                    buildAppPageRoute(
                      (_) => FolderSongsPage(
                        title: folder.name,
                        sourceId: widget.sourceId,
                        folderPath: folder.id,
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
