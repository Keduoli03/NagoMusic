import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/lyrics/lyrics_repository.dart';
import '../../app/services/player_service.dart';
import '../../app/state/song_state.dart';
import '../../app/theme/tokens.dart';
import '../../components/index.dart';
import '../songs/song_detail_sheet.dart';

enum SearchCategory {
  all('综合'),
  song('歌曲'),
  album('专辑'),
  artist('歌手'),
  lyric('歌词');

  const SearchCategory(this.label);

  final String label;
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final SongDao _songDao = SongDao();
  final LyricsRepository _lyricsRepo = LyricsRepository();
  final PlayerService _player = PlayerService.instance;
  SearchCategory _category = SearchCategory.all;
  String _query = '';
  List<SongEntity> _allSongs = [];
  List<SongEntity> _results = [];
  bool _loading = true;
  bool _searchingLyrics = false;
  int _searchToken = 0;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _loadSongs();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _scheduleSearch() {
    _debounceTimer?.cancel();
    final q = _query.trim();
    if (q.isEmpty) {
      _runSearch();
      return;
    }
    _debounceTimer = Timer(const Duration(milliseconds: 200), _runSearch);
  }

  Future<void> _loadSongs() async {
    final list = await _songDao.fetchAllCached();
    if (!mounted) return;
    setState(() {
      _allSongs = list;
      _loading = false;
    });
    _runSearch();
  }

  void _runSearch() {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      setState(() {
        _results = [];
        _searchingLyrics = false;
      });
      return;
    }
    if (_category == SearchCategory.lyric || _category == SearchCategory.all) {
      _searchWithLyrics(q);
    } else {
      final list = _filterSimple(q);
      setState(() {
        _results = list;
        _searchingLyrics = false;
      });
    }
  }

  List<SongEntity> _filterSimple(String q) {
    bool contains(String? value) {
      return value != null && value.toLowerCase().contains(q);
    }

    return _allSongs.where((song) {
      switch (_category) {
        case SearchCategory.all:
          return contains(song.title) ||
              contains(song.artist) ||
              contains(song.album);
        case SearchCategory.song:
          return contains(song.title);
        case SearchCategory.album:
          return contains(song.album);
        case SearchCategory.artist:
          return contains(song.artist);
        case SearchCategory.lyric:
          return false;
      }
    }).toList();
  }

  Future<void> _searchWithLyrics(String q) async {
    final token = ++_searchToken;
    final base = _category == SearchCategory.all
        ? _filterSimple(q)
        : <SongEntity>[];
    // 先立即展示标题/歌手/专辑匹配结果，再异步补充歌词命中。
    setState(() {
      _results = base;
      _searchingLyrics = true;
    });
    final baseIds = base.map((e) => e.id).toSet();
    final candidates = _allSongs
        .where((song) => !baseIds.contains(song.id))
        .toList(growable: false);
    final lyricMatches = <SongEntity>[];
    const batchSize = 16;
    for (var offset = 0; offset < candidates.length; offset += batchSize) {
      if (!mounted || token != _searchToken) return;
      final end = (offset + batchSize).clamp(0, candidates.length);
      final slice = candidates.sublist(offset, end);
      final lrcs = await Future.wait(
        slice.map((song) => _lyricsRepo.loadCachedLrc(song.id)),
      );
      if (!mounted || token != _searchToken) return;
      for (var i = 0; i < slice.length; i++) {
        final lrc = lrcs[i];
        if (lrc != null && lrc.isNotEmpty && lrc.toLowerCase().contains(q)) {
          lyricMatches.add(slice[i]);
        }
      }
    }
    if (!mounted || token != _searchToken) return;
    setState(() {
      _results = _category == SearchCategory.all
          ? [...base, ...lyricMatches]
          : lyricMatches;
      _searchingLyrics = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      // 不再 extendBodyBehindAppBar：搜索框现在就在顶栏里，内容从顶栏下面开始，
      // 省掉原来那个写死的 48px 顶部补偿。背景由 AppBackground 在更外层铺满，
      // 不开这个也不会露白。
      resizeToAvoidBottomInset: false,
      appBar: AppTopBar(
        // 搜索框直接当标题用，省掉「顶栏 + 下面再一条输入框」的两行占位。
        titleWidget: AppSearchField(
          controller: _controller,
          hintText: '搜索歌曲、歌手、专辑、歌词',
          onChanged: (value) {
            setState(() => _query = value);
            _scheduleSearch();
          },
          onClear: () {
            _debounceTimer?.cancel();
            setState(() => _query = '');
            _runSearch();
          },
          onSubmitted: (_) => _submit(),
        ),
        // 0 而不是默认的 16：返回箭头本身已经占了 56 宽，再加缩进搜索框就被挤窄了。
        titleSpacing: 0,
        actions: [_buildSubmitButton(context)],
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildCategoryBar(context),
                Expanded(child: _buildResults(context)),
              ],
            ),
    );
  }

  void _submit() {
    _debounceTimer?.cancel();
    FocusScope.of(context).unfocus();
    _runSearch();
  }

  Widget _buildSubmitButton(BuildContext context) {
    return TextButton(
      onPressed: _submit,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        padding: AppSpacing.hMd,
      ),
      child: Text(
        '搜索',
        style: AppTypography.bodyLg.on(Theme.of(context).colorScheme.primary),
      ),
    );
  }

  Widget _buildCategoryBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: _SearchCategoryTabs(
        tabs: SearchCategory.values.map((e) => e.label).toList(growable: false),
        selectedIndex: SearchCategory.values.indexOf(_category),
        onSelected: (index) {
          setState(() => _category = SearchCategory.values[index]);
          _runSearch();
        },
      ),
    );
  }

  Widget _buildResults(BuildContext context) {
    if (_results.isEmpty) {
      return Center(
        child: Text(
          _query.trim().isEmpty
              ? '请输入关键字进行搜索'
              : _searchingLyrics
              ? '正在搜索歌词...'
              : '没有匹配的结果',
          style: AppTypography.body.on(AppColors.of(context).muted),
        ),
      );
    }
    return ListView.builder(
      itemExtent: 72,
      padding: AppSpacing.listBottom(
        AppPageScaffold.scrollableBottomPadding(context),
      ),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final song = _results[index];
        return ListTile(
          leading: ArtworkWidget(
            song: song,
            size: 44,
            borderRadius: AppRadii.chip,
          ),
          title: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.bodyLg,
          ),
          subtitle: Text(
            '${song.artist}'
            '${song.album != null && song.album!.isNotEmpty ? ' · ${song.album}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption,
          ),
          onTap: () {
            if ((song.uri ?? '').trim().isEmpty) return;
            _player.playQueue(_results, index);
          },
          onLongPress: () {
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
  }
}

/// 无外框轨道的轻量滑动指示器分类栏：背景完全透明融入页面，
/// 只在选中项背后平滑滑动一枚主题色淡底胶囊。
class _SearchCategoryTabs extends StatelessWidget {
  const _SearchCategoryTabs({
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = AppColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final count = tabs.length;

    return SizedBox(
      height: 34,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotW = constraints.maxWidth / count;
          final clamped = selectedIndex.clamp(0, count - 1);
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                left: clamped * slotW,
                top: 0,
                bottom: 0,
                width: slotW,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: scheme.primary.withValues(
                      alpha: isDark ? 0.22 : 0.13,
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < count; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onSelected(i),
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            style: AppTypography.body.copyWith(
                              color: i == clamped ? scheme.primary : c.muted,
                              fontWeight: i == clamped
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                            child: Text(tabs[i], maxLines: 1),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
