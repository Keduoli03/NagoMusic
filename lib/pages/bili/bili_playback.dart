import '../../app/theme/app_icon_size.dart';
import 'dart:async';

import 'package:bili_api/bili_api.dart';
import 'package:flutter/material.dart';

import '../../app/services/bili/bili_collection_service.dart';
import '../../app/services/bili/bili_music_service.dart';
import '../../app/services/log/log.dart';
import '../../app/services/player_service.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_icons.dart';
import '../../app/theme/app_radii.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';
import '../../components/index.dart';

/// 时长文本。
///
/// B 站上一部有声书合集动辄几百小时，只按「分:秒」格式化会得到 `831:05` 这种
/// 读不出来的数字，所以超过一小时就带上小时位。
String formatBiliDuration(int seconds) {
  if (seconds <= 0) return '';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final rest = seconds % 60;
  final ss = rest.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$ss';
  }
  return '$minutes:$ss';
}

/// 「点一个 B 站视频 → 播起来」这条链路。
///
/// B站主页和搜索页都要走同一套（解析分 P、落库、缓存封面、进播放队列），
/// 抽出来避免两边各写一份。
class BiliPlayback {
  const BiliPlayback._();

  static const String _logTag = 'BiliPlayback';

  /// 点一条视频：单 P 直接播，多 P 弹分 P 列表。
  static Future<void> openVideo(BuildContext context, BiliVideo video) async {
    final closeProgress = _showProgress(context, '正在解析…');
    BiliVideoDetail detail;
    try {
      detail = await BiliApi.instance.videoDetail(video.bvid);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '解析B站视频详情失败，bvid=${video.bvid}', e, s);
      closeProgress();
      if (context.mounted) {
        AppToast.show(context, '解析失败：$e', type: ToastType.error);
      }
      return;
    }
    closeProgress();
    if (!context.mounted) return;
    final collections = BiliCollectionService.instance;
    await collections.ensureLoaded();
    if (!context.mounted) return;
    await _openDetail(context, detail, collections.find(video.bvid));
  }

  /// 打开本地保存的视频合集，不需要再搜索或重新请求视频详情。
  static Future<void> openCollection(
    BuildContext context,
    BiliVideoCollection collection,
  ) {
    return _openDetail(context, collection.detail, collection);
  }

  static Future<void> _openDetail(
    BuildContext context,
    BiliVideoDetail detail,
    BiliVideoCollection? collection,
  ) async {
    final music = BiliMusicService.instance;

    final songs = music.songsFromDetail(detail);
    if (songs.isEmpty) {
      AppToast.show(context, '这个视频没有可播放的音频', type: ToastType.error);
      return;
    }
    final resumeIndex = collection?.resumeIndex ?? -1;
    final resumePosition = collection?.resumePosition ?? Duration.zero;
    if (songs.length == 1) {
      await playSongs(
        songs,
        0,
        detail.video.cover,
        initialPosition: resumeIndex == 0 ? resumePosition : Duration.zero,
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => BiliPartPickerDraggableSheet(
        detail: detail,
        initiallyFavorite: collection != null,
        onToggleFavorite: () => _toggleCollection(sheetContext, detail),
        resumePartIndex: resumeIndex,
        resumePosition: resumePosition,
        onResume: resumeIndex < 0
            ? null
            : () {
                Navigator.pop(sheetContext);
                playSongs(
                  songs,
                  resumeIndex,
                  detail.video.cover,
                  initialPosition: resumePosition,
                );
              },
        onPlayAll: () {
          Navigator.pop(sheetContext);
          playSongs(songs, 0, detail.video.cover);
        },
        onPlayPart: (index) {
          Navigator.pop(sheetContext);
          playSongs(
            songs,
            index,
            detail.video.cover,
            initialPosition: index == resumeIndex
                ? resumePosition
                : Duration.zero,
          );
        },
      ),
    );
  }

  static Future<bool?> _toggleCollection(
    BuildContext context,
    BiliVideoDetail detail,
  ) async {
    final collections = BiliCollectionService.instance;
    try {
      await collections.ensureLoaded();
      final wasFavorite = collections.contains(detail.video.bvid);
      if (wasFavorite) {
        await collections.remove(detail.video.bvid);
        if (context.mounted) AppToast.show(context, '已取消收藏');
        return false;
      }
      await collections.add(detail);
      if (context.mounted) {
        AppToast.show(
          context,
          '已收藏整个视频，共 ${detail.parts.length} 个分 P',
          type: ToastType.success,
        );
      }
      return true;
    } catch (e, s) {
      AppLog.instance.w(_logTag, '收藏B站视频失败，bvid=${detail.video.bvid}', e, s);
      if (context.mounted) {
        AppToast.show(context, '收藏失败：$e', type: ToastType.error);
      }
      return null;
    }
  }

  static Future<void> playSongs(
    List<SongEntity> songs,
    int index,
    String coverUrl, {
    Duration initialPosition = Duration.zero,
  }) async {
    final music = BiliMusicService.instance;
    // 封面下载不阻塞播放：先落库开播，封面回来了再补一次。
    await music.persist(songs);
    unawaited(_cacheCovers(songs, coverUrl));
    await PlayerService.instance.playQueue(songs, index);
    if (initialPosition > Duration.zero) {
      await PlayerService.instance.seek(initialPosition);
    }
  }

  static Future<void> _cacheCovers(
    List<SongEntity> songs,
    String coverUrl,
  ) async {
    if (coverUrl.isEmpty) return;
    final music = BiliMusicService.instance;
    final withCover = <SongEntity>[];
    for (final song in songs) {
      final updated = await music.cacheCover(song, coverUrl);
      if (updated.localCoverPath != null) withCover.add(updated);
    }
    await music.persist(withCover);
  }

  /// 显示一个不可取消的等待遮罩，返回关掉它的回调。
  static VoidCallback _showProgress(BuildContext context, String message) {
    var closed = false;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 16),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      ),
    );
    return () {
      if (closed || !context.mounted) return;
      closed = true;
      Navigator.of(context, rootNavigator: true).pop();
    };
  }
}

/// 搜索结果里的一条视频。
///
/// 不用 [MediaListTile]：那一套底层的 [AppListTile] 把标题写死成单行，而 B 站的
/// 标题普遍很长（「有声小说《三体》（读客熊猫君）第一部 纯享版 高音质」），
/// 单行截断之后几乎看不出是哪个版本。这里给两行标题和 16:9 的封面。
class BiliVideoTile extends StatelessWidget {
  final BiliVideo video;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? subtitle;
  final int subtitleMaxLines;
  final Widget? trailing;

  const BiliVideoTile({
    super.key,
    required this.video,
    required this.onTap,
    this.onLongPress,
    this.subtitle,
    this.subtitleMaxLines = 1,
    this.trailing,
  });

  static const double _coverWidth = 104;
  static const double _coverHeight = 65;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final duration = formatBiliDuration(video.durationSec);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.card),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildCover(context, duration),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Icon(
                          AppIcons.person,
                          size: AppIconSize.auxiliary,
                          color: c.muted,
                        ),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            subtitle ?? video.author,
                            maxLines: subtitleMaxLines,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.muted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context, String duration) {
    final placeholder = Container(
      width: _coverWidth,
      height: _coverHeight,
      color: Theme.of(context).cardColor,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.chip),
      child: SizedBox(
        width: _coverWidth,
        height: _coverHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video.cover.isEmpty)
              placeholder
            else
              Image.network(
                video.cover,
                fit: BoxFit.cover,
                // hdslb 的图床对空 Referer 会返回 403。
                headers: const {
                  'Referer': 'https://www.bilibili.com',
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                      'AppleWebKit/537.36 (KHTML, like Gecko) '
                      'Chrome/122.0.0.0 Safari/537.36',
                },
                errorBuilder: (context, error, stack) => placeholder,
              ),
            if (duration.isNotEmpty)
              Positioned(
                right: 4,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(AppRadii.badge),
                  ),
                  child: Text(
                    duration,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 可从初始高度继续上拉到全屏的分 P 面板。
class BiliPartPickerDraggableSheet extends StatefulWidget {
  final BiliVideoDetail detail;
  final VoidCallback onPlayAll;
  final ValueChanged<int> onPlayPart;
  final bool initiallyFavorite;
  final Future<bool?> Function()? onToggleFavorite;
  final int resumePartIndex;
  final Duration resumePosition;
  final VoidCallback? onResume;

  const BiliPartPickerDraggableSheet({
    super.key,
    required this.detail,
    required this.onPlayAll,
    required this.onPlayPart,
    this.initiallyFavorite = false,
    this.onToggleFavorite,
    this.resumePartIndex = -1,
    this.resumePosition = Duration.zero,
    this.onResume,
  });

  @override
  State<BiliPartPickerDraggableSheet> createState() =>
      _BiliPartPickerDraggableSheetState();
}

class _BiliPartPickerDraggableSheetState
    extends State<BiliPartPickerDraggableSheet> {
  late bool _favorite = widget.initiallyFavorite;
  bool _favoriteBusy = false;

  Future<void> _toggleFavorite() async {
    final callback = widget.onToggleFavorite;
    if (callback == null || _favoriteBusy) return;
    setState(() => _favoriteBusy = true);
    final next = await callback();
    if (!mounted) return;
    setState(() {
      if (next != null) _favorite = next;
      _favoriteBusy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 1,
      snap: true,
      snapSizes: const [0.72],
      builder: (context, scrollController) => BiliPartPickerSheet(
        detail: widget.detail,
        onPlayAll: widget.onPlayAll,
        onPlayPart: widget.onPlayPart,
        isFavorite: _favorite,
        favoriteBusy: _favoriteBusy,
        onToggleFavorite: widget.onToggleFavorite == null
            ? null
            : _toggleFavorite,
        resumePartIndex: widget.resumePartIndex,
        resumePosition: widget.resumePosition,
        onResume: widget.onResume,
        scrollController: scrollController,
      ),
    );
  }
}

/// 多 P 视频的分 P 选择面板。
///
/// 独立成一个组件是为了能单独测：这里踩过一次 `AppSheetPanel` 非 expand 分支
/// 给子组件无限高度约束、57 个分 P 直接撑出 2289px 溢出的坑。面板高度由外层
/// [BiliPartPickerDraggableSheet] 控制，列表与拖拽面板共用滚动控制器。
class BiliPartPickerSheet extends StatelessWidget {
  final BiliVideoDetail detail;
  final VoidCallback onPlayAll;
  final ValueChanged<int> onPlayPart;
  final bool isFavorite;
  final bool favoriteBusy;
  final VoidCallback? onToggleFavorite;
  final int resumePartIndex;
  final Duration resumePosition;
  final VoidCallback? onResume;
  final ScrollController? scrollController;

  const BiliPartPickerSheet({
    super.key,
    required this.detail,
    required this.onPlayAll,
    required this.onPlayPart,
    this.isFavorite = false,
    this.favoriteBusy = false,
    this.onToggleFavorite,
    this.resumePartIndex = -1,
    this.resumePosition = Duration.zero,
    this.onResume,
    this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.of(context).muted;
    final videoTitle = detail.video.title;
    final parts = detail.parts;
    final canResume =
        onResume != null &&
        resumePartIndex >= 0 &&
        resumePartIndex < parts.length;
    return AppSheetPanel(
      expand: true,
      // AppSheetPanel 的外壳是 DecoratedBox 不是 Material，直接放 ListTile 会
      // 断言「涟漪不可见」。补一层透明 Material 让水波有地方画。
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: AppSpacing.page.copyWith(
                top: AppSpacing.sm,
                bottom: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '选择分 P · ${parts.length} 个',
                          style: AppTypography.section,
                        ),
                        AppSpacing.gapXs,
                        Text(
                          '$videoTitle · ${detail.video.author}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.caption.on(muted),
                        ),
                      ],
                    ),
                  ),
                  if (onToggleFavorite != null) ...[
                    AppSpacing.wGapSm,
                    IconButton(
                      tooltip: isFavorite ? '取消收藏整个视频' : '收藏整个视频',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        favoriteBusy
                            ? AppIcons.hourglass
                            : isFavorite
                            ? AppIconsFilled.star
                            : AppIcons.star,
                        color: isFavorite ? AppColors.of(context).star : muted,
                      ),
                      onPressed: favoriteBusy ? null : onToggleFavorite,
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: AppSpacing.page.copyWith(bottom: AppSpacing.sm),
              child: Row(
                children: [
                  if (canResume) ...[
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: onResume,
                        icon: const Icon(AppIcons.history),
                        label: Text(
                          '继续 P${parts[resumePartIndex].index} · '
                          '${formatBiliDuration(resumePosition.inSeconds)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    AppSpacing.wGapSm,
                  ],
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onPlayAll,
                      icon: const Icon(AppIcons.playlist),
                      label: const Text('播放全部'),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: parts.length,
                itemBuilder: (context, index) {
                  final part = parts[index];
                  final label = BiliMusicService.partLabel(videoTitle, part);
                  // 分 P 没有独立名字时 partLabel 已经回退成 "P3"，此时再画一列
                  // 索引就成了「P3　P3」，所以那种情况不要 leading。
                  final redundant = label == 'P${part.index}';
                  return ListTile(
                    key: ValueKey(part.cid),
                    dense: true,
                    leading: redundant
                        ? null
                        : SizedBox(
                            width: 36,
                            child: Text(
                              'P${part.index}',
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                          ),
                    title: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      formatBiliDuration(part.durationSec),
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    onTap: () => onPlayPart(index),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
