import 'package:media_cache/media_cache.dart';

import '../../app/services/artwork_cache_helper.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/lyrics/lyrics_repository.dart';
import '../../app/services/player_service.dart';
import '../../app/state/song_state.dart';
import '../../app/utils/song_request_headers.dart';

class SongsScrapeBatchResult {
  final int total;
  final int success;

  const SongsScrapeBatchResult({required this.total, required this.success});
}

class SongsActionsController {
  final SongDao _songDao;
  final LyricsRepository _lyricsRepo;
  final AudioCacheService _audioCache;
  final PlayerService? _playerService;

  SongsActionsController({
    SongDao? songDao,
    LyricsRepository? lyricsRepository,
    AudioCacheService? audioCache,
    PlayerService? playerService,
  }) : _songDao = songDao ?? SongDao(),
       _lyricsRepo = lyricsRepository ?? LyricsRepository(),
       _audioCache = audioCache ?? AudioCacheService.instance,
       _playerService = playerService;

  Future<bool> addSelectedToPlaylist({
    required Future<bool?> Function(List<String> songIds) openDialog,
    required Set<String> selectedIds,
  }) async {
    if (selectedIds.isEmpty) return false;
    final added = await openDialog(selectedIds.toList(growable: false));
    return added == true;
  }

  /// 批量移除歌曲。
  ///
  /// 分两段：先一次性把数据库和播放队列清干净并让列表立刻更新，再去逐首删各自
  /// 的缓存文件。
  ///
  /// 以前是每首歌走一整轮「删 DB → 出队列 → 删缓存 → 通知 UI」，删 200 首就是
  /// 200 次独立 DB 往返加 200 轮串行文件 I/O。而 [SongDao.deleteByIds] 本来就收
  /// 整个 id 列表（内部按 500 切批），播放队列那边同理。
  ///
  /// 缓存清理留在后面并且**保持逐首推进**，是因为它才是真正耗时的那部分（歌词
  /// 文件、封面文件、远端音频缓存、探测缓存），进度条报的就是它；而用户想看到的
  /// 「行消失」在第一段就已经发生了，不必等文件删完。
  Future<int> removeSongs({
    required List<SongEntity> songsToRemove,
    required Future<void> Function(int processed, int total) onProgress,
    required Future<void> Function(List<SongEntity> removedSongs)
    onSongsRemoved,
    required void Function(SongEntity song) clearArtwork,
  }) async {
    if (songsToRemove.isEmpty) return 0;
    final total = songsToRemove.length;
    final ids = songsToRemove.map((s) => s.id).toList(growable: false);

    final removedCount = await _songDao.deleteByIds(ids);
    await (_playerService ?? PlayerService.instance).removeSongsById(ids);
    await onSongsRemoved(songsToRemove);

    var processed = 0;
    for (final song in songsToRemove) {
      await _cleanupSongCaches(song, clearArtwork: clearArtwork);
      processed += 1;
      await onProgress(processed, total);
    }
    return removedCount;
  }

  Future<List<SongEntity>> collectSongsToScrape(
    List<SongEntity> candidates,
  ) async {
    final result = <SongEntity>[];
    for (final song in candidates) {
      final skip = await _shouldSkipTagProbe(song);
      if (!skip) {
        result.add(song);
      }
    }
    return result;
  }

  Future<SongsScrapeBatchResult> scrapeSongs({
    required List<SongEntity> songs,
    required Future<void> Function(int done, int success, int total) onProgress,
    required void Function(SongEntity original, SongEntity updated)
    onSongUpdated,
  }) async {
    if (songs.isEmpty) {
      return const SongsScrapeBatchResult(total: 0, success: 0);
    }

    var done = 0;
    var success = 0;
    const batchSize = 16;
    for (var start = 0; start < songs.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, songs.length);
      final completed = <(SongEntity, SongEntity?)>[];
      var next = start;

      Future<void> worker() async {
        while (next < end) {
          final song = songs[next++];
          SongEntity? updated;
          try {
            updated = await scrapeOneSong(song);
          } catch (_) {}
          completed.add((song, updated));
        }
      }

      await Future.wait(
        List.generate((end - start).clamp(1, 4), (_) => worker()),
      );
      final updates = [for (final (_, updated) in completed) ?updated];
      if (updates.isNotEmpty) await _songDao.saveSongs(updates);
      for (final (original, updated) in completed) {
        if (updated != null) {
          onSongUpdated(original, updated);
          success++;
        }
        await onProgress(++done, success, songs.length);
      }
    }
    return SongsScrapeBatchResult(total: songs.length, success: success);
  }

  Future<SongEntity?> scrapeOneSong(SongEntity song) async {
    final uri = (song.uri ?? '').trim();
    if (uri.isEmpty) return null;
    final headers = song.isLocal
        ? null
        : (decodeSongRequestHeaders(song.headersJson) ??
              const <String, String>{});
    final result = song.isLocal
        ? await TagProbeService.instance.probeSong(
            uri: uri,
            isLocal: true,
            includeArtwork: true,
          )
        : await TagProbeService.instance.probeSongDedup(
            uri: uri,
            isLocal: false,
            headers: headers,
            includeArtwork: true,
          );
    if (result == null) return null;

    String? coverPath = song.localCoverPath;
    final artwork = result.artwork;
    if (artwork != null && artwork.isNotEmpty) {
      final cached = await ArtworkCacheHelper.cacheCompressedArtwork(
        bytes: artwork,
        key: song.id,
      );
      if (cached != null && cached.isNotEmpty) {
        coverPath = cached;
      }
    }

    final lyrics = (result.lyrics ?? '').trim();
    if (lyrics.isNotEmpty) {
      await _lyricsRepo.saveLrcToCache(song.id, lyrics, overwrite: false);
    }

    return song.copyWith(
      title: (result.title ?? '').trim().isNotEmpty
          ? result.title!.trim()
          : song.title,
      artist: (result.artist ?? '').trim().isNotEmpty
          ? result.artist!.trim()
          : song.artist,
      album: (result.album ?? '').trim().isNotEmpty
          ? result.album!.trim()
          : song.album,
      durationMs: result.durationMs ?? song.durationMs,
      bitrate: result.bitrate ?? song.bitrate,
      sampleRate: result.sampleRate ?? song.sampleRate,
      fileSize: result.fileSize ?? song.fileSize,
      format: result.format ?? song.format,
      localCoverPath: coverPath,
      tagsParsed: true,
    );
  }

  bool _isMeaningfulTitle(String title) {
    final t = title.trim();
    if (t.isEmpty) return false;
    const bad = {'未知标题', 'unknown', 'unknown title', 'untitled'};
    return !bad.contains(t.toLowerCase());
  }

  bool _isMeaningfulArtist(String artist) {
    final t = artist.trim();
    if (t.isEmpty) return false;
    const bad = {'未知艺术家', 'unknown', 'unknown artist'};
    return !bad.contains(t.toLowerCase());
  }

  Future<bool> _shouldSkipTagProbe(SongEntity song) async {
    if (!song.tagsParsed ||
        !_isMeaningfulTitle(song.title) ||
        !_isMeaningfulArtist(song.artist) ||
        (song.album ?? '').trim().isEmpty) {
      return false;
    }
    return (song.localCoverPath ?? '').trim().isNotEmpty ||
        (song.durationMs ?? 0) > 0 ||
        await _lyricsRepo.hasCachedLrc(song.id);
  }

  Future<void> _cleanupSongCaches(
    SongEntity song, {
    required void Function(SongEntity song) clearArtwork,
  }) async {
    clearArtwork(song);
    await _lyricsRepo.removeCachedLrc(song.id);

    final coverPath = (song.localCoverPath ?? '').trim();
    if (coverPath.isNotEmpty) {
      await ArtworkCacheHelper.removeCachedArtworkByPath(coverPath);
    }
    await ArtworkCacheHelper.removeCachedArtwork(key: song.id);

    final uri = (song.uri ?? '').trim();
    if (song.isLocal || uri.isEmpty || !uri.startsWith('http')) return;
    final headers =
        (decodeSongRequestHeaders(song.headersJson) ??
        const <String, String>{});
    await _audioCache.removeCachedFiles(
      uri: uri,
      headers: headers.isEmpty ? null : headers,
    );
    await TagProbeService.instance.removeRemoteProbeCache(
      uri: uri,
      headers: headers.isEmpty ? null : headers,
    );
  }
}
