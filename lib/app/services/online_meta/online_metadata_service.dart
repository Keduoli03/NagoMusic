/// 在线元数据与歌词补全：由 Lyrico 插件引擎（[LyricoPluginManager]）驱动，
/// 支持多源直连搜歌、逐字歌词/翻译获取与高清封面写回，彻底替换旧的 vkeys 中转 API。
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../state/song_state.dart';
import '../artwork_cache_helper.dart';
import '../db/dao/song_dao.dart';
import '../log/log.dart';
import '../lyrico/lyrico_plugin_manager.dart';
import '../lyrico/lyrico_plugin_models.dart';
import '../lyrics/lyrics_repository.dart';

/// 一次匹配要覆盖哪些字段。默认三项全开。
class OnlineMatchOptions {
  final bool applyInfo;
  final bool applyCover;
  final bool applyLyrics;

  /// 歌词是否连翻译一起存。
  final bool includeTranslation;

  const OnlineMatchOptions({
    this.applyInfo = true,
    this.applyCover = true,
    this.applyLyrics = true,
    this.includeTranslation = true,
  });

  bool get isNoop => !applyInfo && !applyCover && !applyLyrics;

  OnlineMatchOptions copyWith({
    bool? applyInfo,
    bool? applyCover,
    bool? applyLyrics,
    bool? includeTranslation,
  }) {
    return OnlineMatchOptions(
      applyInfo: applyInfo ?? this.applyInfo,
      applyCover: applyCover ?? this.applyCover,
      applyLyrics: applyLyrics ?? this.applyLyrics,
      includeTranslation: includeTranslation ?? this.includeTranslation,
    );
  }
}

/// 应用一次匹配之后，各项到底成没成。UI 拿它拼提示文案。
class OnlineMatchOutcome {
  final SongEntity song;
  final bool infoApplied;
  final bool coverApplied;
  final bool lyricsApplied;

  const OnlineMatchOutcome({
    required this.song,
    required this.infoApplied,
    required this.coverApplied,
    required this.lyricsApplied,
  });

  bool get anythingApplied => infoApplied || coverApplied || lyricsApplied;
}

class OnlineMetadataService {
  static const String _logTag = 'OnlineMetadataService';

  OnlineMetadataService._();

  static final OnlineMetadataService instance = OnlineMetadataService._();

  final LyricoPluginManager _plugins = LyricoPluginManager.instance;
  final SongDao _songDao = SongDao();
  final LyricsRepository _lyrics = LyricsRepository();
  final Dio _coverDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: true,
    ),
  );

  /// 本进程内 songId → 自动匹配结果的备忘（null 表示匹配过但没匹配上）。
  final Map<String, LyricoSongResult?> _matchCache = {};
  final Map<String, Future<LyricoSongResult?>> _matchInflight = {};

  /// 忘掉 [songId] 的匹配结果，下次重新联网找。
  void invalidateMatch(String songId) => _matchCache.remove(songId);

  /// 清空进程内自动匹配缓存（例如新安装了 Lyrico 插件之后）。
  void clearMatchCache() => _matchCache.clear();

  /// 通过已启用的 Lyrico 插件搜索歌曲；传入 [pluginId] 时仅搜索单个插件。
  Future<List<LyricoSongResult>> search(
    String keyword, {
    String? pluginId,
    int page = 1,
    int pageSize = 20,
  }) {
    return _plugins.searchSongs(
      keyword,
      pluginId: pluginId,
      page: page,
      pageSize: pageSize,
    );
  }

  /// 由一首本地歌曲推出默认搜索词。
  String buildQuery(SongEntity song) {
    final title = _cleanTitle(song.title);
    final artist = song.artist.trim();
    if (title.isEmpty) return artist;
    if (artist.isEmpty || _isPlaceholderArtist(artist)) return title;
    if (title.toLowerCase().contains(artist.toLowerCase())) return title;
    return '$title $artist';
  }

  /// 自动挑一条最像的结果；没有足够像的就返回 null，交给用户手动搜。
  Future<LyricoSongResult?> autoMatch(SongEntity song) async {
    if (_matchCache.containsKey(song.id)) return _matchCache[song.id];
    final inflight = _matchInflight[song.id];
    if (inflight != null) return inflight;
    final query = buildQuery(song);
    if (query.trim().isEmpty) return null;
    final future = () async {
      final results = await search(query);
      final best = pickBest(results, song);
      _matchCache[song.id] = best;
      return best;
    }();
    _matchInflight[song.id] = future;
    try {
      return await future;
    } finally {
      _matchInflight.remove(song.id);
    }
  }

  /// 从已有结果里挑最像 [song] 的一条。
  LyricoSongResult? pickBest(List<LyricoSongResult> results, SongEntity song) {
    if (results.isEmpty) return null;

    final title = _cleanTitle(song.title).toLowerCase();
    final artist = song.artist.trim().toLowerCase();

    LyricoSongResult? best;
    var bestScore = 0.0;
    for (final candidate in results) {
      final score = _score(candidate, title: title, artist: artist);
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    return bestScore >= 0.6 ? best : null;
  }

  double _score(
    LyricoSongResult candidate, {
    required String title,
    required String artist,
  }) {
    final candTitle = candidate.title.trim().toLowerCase();
    final candArtist = candidate.artist.trim().toLowerCase();
    if (candTitle.isEmpty) return 0;

    var score = 0.0;
    if (title.isNotEmpty) {
      if (candTitle == title) {
        score += 0.7;
      } else if (title.contains(candTitle) || candTitle.contains(title)) {
        score += 0.45;
      }
    }
    if (artist.isNotEmpty && candArtist.isNotEmpty) {
      if (candArtist == artist) {
        score += 0.3;
      } else if (artist.contains(candArtist) || candArtist.contains(artist)) {
        score += 0.2;
      }
    }
    if (candArtist.isNotEmpty && title.contains(candArtist)) score += 0.15;
    return score;
  }

  /// 把 [match] 的内容写进 [song]，返回更新后的歌曲和各项结果。
  Future<OnlineMatchOutcome> apply({
    required SongEntity song,
    required LyricoSongResult match,
    OnlineMatchOptions options = const OnlineMatchOptions(),
  }) async {
    var coverPath = song.localCoverPath;
    var coverApplied = false;
    var lyricsApplied = false;

    if (options.applyCover && match.coverUrl.isNotEmpty) {
      final bytes = await _fetchCoverBytes(match.coverUrl);
      if (bytes != null && bytes.isNotEmpty) {
        final previous = (song.localCoverPath ?? '').trim();
        final cached = await ArtworkCacheHelper.cacheCompressedArtwork(
          bytes: bytes,
          key: song.id,
          replaceExisting: true,
        );
        if (cached != null && cached.isNotEmpty && cached != previous) {
          if (previous.isNotEmpty) {
            await ArtworkCacheHelper.removeCachedArtworkByPath(previous);
          }
          coverPath = cached;
          coverApplied = true;
        }
      }
    }

    if (options.applyLyrics) {
      lyricsApplied = await _fetchAndStoreLyrics(
        songId: song.id,
        match: match,
        includeTranslation: options.includeTranslation,
      );
    }

    var updated = song;
    var infoApplied = false;
    if (options.applyInfo) {
      final newTitle = match.title.trim().isNotEmpty
          ? match.title.trim()
          : null;
      final newArtist = match.artist.trim().isNotEmpty
          ? match.artist.trim()
          : null;
      final newAlbum = match.album.trim().isNotEmpty
          ? match.album.trim()
          : null;
      if (newTitle != null || newArtist != null || newAlbum != null) {
        updated = updated.copyWith(
          title: newTitle ?? updated.title,
          artist: newArtist ?? updated.artist,
          album: newAlbum ?? updated.album,
        );
        infoApplied = true;
      }
    }

    if (coverApplied && coverPath != null) {
      updated = updated.copyWith(localCoverPath: coverPath);
    }

    if (infoApplied || coverApplied) {
      await _songDao.upsertSongs([updated]);
    }

    AppLog.instance.i(
      _logTag,
      '在线匹配(${match.pluginName}) songId=${song.id} -> ${match.title}/${match.artist} '
      'info=$infoApplied cover=$coverApplied lyrics=$lyricsApplied',
    );

    return OnlineMatchOutcome(
      song: updated,
      infoApplied: infoApplied,
      coverApplied: coverApplied,
      lyricsApplied: lyricsApplied,
    );
  }

  /// 只取封面并存进封面缓存，返回缓存路径；取不到返回 null。
  Future<String?> fetchCoverOnly(SongEntity song) async {
    final match = await autoMatch(song);
    if (match == null || match.coverUrl.trim().isEmpty) return null;
    final bytes = await _fetchCoverBytes(match.coverUrl);
    if (bytes == null || bytes.isEmpty) return null;
    return ArtworkCacheHelper.cacheCompressedArtwork(
      bytes: bytes,
      key: song.id,
    );
  }

  /// 只取歌词，不碰标签和封面。
  Future<bool> fetchLyricsOnly({
    required SongEntity song,
    bool includeTranslation = true,
  }) async {
    final match = await autoMatch(song);
    if (match == null) return false;
    return _fetchAndStoreLyrics(
      songId: song.id,
      match: match,
      includeTranslation: includeTranslation,
    );
  }

  Future<bool> _fetchAndStoreLyrics({
    required String songId,
    required LyricoSongResult match,
    required bool includeTranslation,
  }) async {
    final lyrics = await _plugins.getLyrics(match);
    if (lyrics == null || lyrics.isEmpty) return false;

    final text = lyrics.toLrc(includeTranslation: includeTranslation);
    if (text.trim().isEmpty) return false;

    await _lyrics.saveLrcToCache(songId, text, overwrite: true);
    if (lyrics.yrc.trim().isNotEmpty) {
      await _lyrics.saveYrcToCache(songId, lyrics.yrc);
    } else {
      await _lyrics.removeCachedYrc(songId);
    }
    return true;
  }

  Future<Uint8List?> _fetchCoverBytes(String url) async {
    final target = url.trim();
    if (target.isEmpty) return null;
    try {
      final resp = await _coverDio.get<List<int>>(
        target,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = resp.data;
      if (data == null || data.isEmpty) return null;
      return Uint8List.fromList(data);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '下载封面失败 url=$target', e, s);
      return null;
    }
  }

  static bool _isPlaceholderArtist(String artist) {
    const placeholders = {'未知艺术家', '未知歌手', '云端', 'unknown', '<unknown>'};
    return placeholders.contains(artist.trim().toLowerCase()) ||
        placeholders.contains(artist.trim());
  }

  static String _cleanTitle(String raw) {
    var t = raw.trim();
    if (t.isEmpty) return t;
    t = t.replaceFirst(
      RegExp(r'\.(mp3|flac|wav|m4a|ogg|aac|opus)$', caseSensitive: false),
      '',
    );
    t = t.replaceAll(RegExp(r'[\[【(（][^\]】)）]{0,12}[\]】)）]'), ' ');
    t = t.replaceFirst(RegExp(r'^\s*\d{1,4}\s*[-.、_]\s*'), '');
    return t.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }
}
