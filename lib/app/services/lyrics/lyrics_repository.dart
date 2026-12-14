import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:media_cache/media_cache.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../state/song_state.dart';
import '../log/log.dart';

class LyricsRepository {
  static const String _logTag = 'LyricsRepository';

  static final StreamController<String> _changes =
      StreamController<String>.broadcast();

  /// 某首歌的歌词缓存真的变了（写入或删除）时发出它的 songId。
  ///
  /// 所有写歌词的路径都经过这个类（播放时的内嵌标签刮削、B 站字幕、在线匹配、
  /// 手动清除），所以这里是唯一可靠的通知点。
  ///
  /// `LyricsService` 订阅它来决定要不要重新加载 —— 否则它没办法区分「currentSong
  /// 只是换了个新实例」和「歌词真的变了」，只能每次都重载，那就是歌词页闪烁的
  /// 根源。
  static Stream<String> get changes => _changes.stream;

  static void _notifyChanged(String songId) {
    if (songId.trim().isEmpty) return;
    if (_changes.isClosed) return;
    _changes.add(songId);
  }

  static Future<Directory>? _lyricsDirFuture;

  static Future<Directory> _cacheDirectory() async {
    final future = _lyricsDirFuture ??= getApplicationSupportDirectory().then(
      (dir) => Directory(p.join(dir.path, 'lyrics')),
    );
    try {
      return await future;
    } catch (_) {
      if (identical(_lyricsDirFuture, future)) _lyricsDirFuture = null;
      rethrow;
    }
  }

  Future<String?> loadLrc(SongEntity song) async {
    final cached = await _readFromCache(song.id);
    if (cached != null && cached.trim().isNotEmpty) {
      return cached;
    }

    final embedded = await _readFromEmbeddedTags(song);
    if (embedded != null && embedded.trim().isNotEmpty) {
      await _writeToCache(song.id, embedded, notify: false);
      return embedded;
    }

    final local = await _readFromLocalSidecar(song);
    if (local != null && local.trim().isNotEmpty) {
      await _writeToCache(song.id, local, notify: false);
      return local;
    }
    return null;
  }

  Future<void> removeCachedLrc(String songId) async {
    await removeCachedYrc(songId);
    try {
      final file = await _cacheFileForSongId(songId);
      if (await file.exists()) {
        await file.delete();
        _notifyChanged(songId);
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '删除歌词缓存失败 songId=$songId', e, s);
    }
  }

  // ------------------------------------------------------------ 逐字歌词缓存
  //
  // 和普通 LRC 分开存：yrc 不带翻译，翻译仍然只在 `.lrc` 那份里。加载时两份都
  // 读，用 yrc 的逐字时间 + lrc 的翻译拼出最终模型。

  /// Both files describe one timeline. Notify listeners only after both writes.
  Future<bool> saveMatchedLyrics(String songId, String lrc, String yrc) async {
    final text = lrc.trim();
    if (text.isEmpty) return false;
    if (!await _writeToCache(songId, text, notify: false)) return false;
    final timed = yrc.trim();
    if (timed.isEmpty ||
        !await _writeToCache(songId, timed, extension: 'yrc', notify: false)) {
      await removeCachedYrc(songId);
    }
    _notifyChanged(songId);
    return true;
  }

  Future<void> saveYrcToCache(String songId, String content) async {
    // 和 saveLrcToCache 一样先剥掉 BOM，否则第一行的 `[` 前面多一个不可见字符，
    // 行头正则匹配不上，整份逐字歌词会被当成空的。
    final c = content.replaceFirst('﻿', '').trim();
    if (c.isEmpty) return;
    await _writeToCache(songId, c, extension: 'yrc');
  }

  Future<String?> loadYrc(String songId) =>
      _readFromCache(songId, extension: 'yrc');

  Future<void> removeCachedYrc(String songId) async {
    try {
      final file = await _cacheFileForSongId(songId, extension: 'yrc');
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '删除逐字歌词缓存失败 songId=$songId', e, s);
    }
  }

  Future<void> saveLrcToCache(
    String songId,
    String content, {
    bool overwrite = false,
  }) async {
    final c = content.replaceFirst('\uFEFF', '').trim();
    if (c.isEmpty) return;
    if (!overwrite) {
      final exists = await hasCachedLrc(songId);
      if (exists) return;
    }
    await _writeToCache(songId, c);
  }

  Future<bool> hasCachedLrc(String songId) async {
    try {
      final file = await _cacheFileForSongId(songId);
      return await file.exists();
    } catch (e, s) {
      AppLog.instance.w(_logTag, '检查歌词缓存是否存在失败 songId=$songId', e, s);
      return false;
    }
  }

  Future<String?> loadCachedLrc(String songId) => _readFromCache(songId);

  Future<List<SongEntity>> searchCachedLrc(
    Iterable<SongEntity> songs,
    String query, {
    required bool Function() isCancelled,
  }) async {
    Map<String, File>? files = {};
    try {
      final dir = await _cacheDirectory();
      if (!await dir.exists()) return [];
      await for (final file in dir.list()) {
        if (isCancelled()) return [];
        if (file is File && p.extension(file.path) == '.lrc') {
          files[p.basename(file.path)] = file;
        }
      }
    } catch (_) {
      // Fall back to individual reads if directory listing is unavailable.
      files = null;
    }
    final matches = <SongEntity>[];
    final pending = <Future<SongEntity?>>[];
    for (final song in songs) {
      if (isCancelled()) break;
      final file = files?[_cacheName(song.id, 'lrc')];
      if (files != null && file == null) continue;
      pending.add(_matchLyric(song, file, query));
      if (pending.length < 12) continue;
      matches.addAll((await Future.wait(pending)).whereType<SongEntity>());
      pending.clear();
    }
    matches.addAll((await Future.wait(pending)).whereType<SongEntity>());
    return isCancelled() ? [] : matches;
  }

  Future<SongEntity?> _matchLyric(
    SongEntity song,
    File? file,
    String query,
  ) async {
    final content = file == null
        ? await loadCachedLrc(song.id)
        : await _readCachedFile(file);
    return content != null &&
            content.isNotEmpty &&
            content.toLowerCase().contains(query)
        ? song
        : null;
  }

  Future<String?> _readFromCache(
    String songId, {
    String extension = 'lrc',
  }) async {
    try {
      final file = await _cacheFileForSongId(songId, extension: extension);
      return await _readCachedFile(file);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readCachedFile(File file) async {
    try {
      return utf8.decode(await file.readAsBytes(), allowMalformed: true);
    } on FileSystemException {
      return null;
    }
  }

  Future<bool> _writeToCache(
    String songId,
    String content, {
    String extension = 'lrc',
    bool notify = true,
  }) async {
    try {
      final file = await _cacheFileForSongId(songId, extension: extension);
      try {
        await file.writeAsString(content, flush: true);
      } on PathNotFoundException {
        await file.parent.create(recursive: true);
        await file.writeAsString(content, flush: true);
      }
      if (notify) _notifyChanged(songId);
      return true;
    } catch (e, s) {
      AppLog.instance.w(_logTag, '写入歌词缓存失败 songId=$songId', e, s);
      return false;
    }
  }

  Future<File> _cacheFileForSongId(
    String songId, {
    String extension = 'lrc',
  }) async {
    final lyricsDir = await _cacheDirectory();
    return File(p.join(lyricsDir.path, _cacheName(songId, extension)));
  }

  String _cacheName(String songId, String extension) =>
      '${fnv1a64Hex(songId)}.$extension';

  Future<String?> _readFromEmbeddedTags(SongEntity song) async {
    final uri = (song.uri ?? '').trim();
    if (uri.isEmpty) return null;
    if (!song.isLocal) return null;
    final result = await TagProbeService.instance.probeSongDedup(
      uri: uri,
      isLocal: true,
      includeArtwork: false,
    );
    final t = (result?.lyrics ?? '').trim();
    return t.isEmpty ? null : t;
  }

  Future<String?> _readFromLocalSidecar(SongEntity song) async {
    final uri = (song.uri ?? '').trim();
    if (uri.isEmpty) return null;

    final audioFile = File(uri);
    if (!await audioFile.exists()) return null;

    final dir = p.dirname(uri);
    final base = p.basenameWithoutExtension(uri);
    final candidates = <String>[
      p.join(dir, '$base.lrc'),
      p.join(dir, '$base.LRC'),
      if (song.title.trim().isNotEmpty) p.join(dir, '${song.title}.lrc'),
      if (song.artist.trim().isNotEmpty && song.title.trim().isNotEmpty)
        p.join(dir, '${song.artist} - ${song.title}.lrc'),
      if (song.artist.trim().isNotEmpty && song.title.trim().isNotEmpty)
        p.join(dir, '${song.title} - ${song.artist}.lrc'),
    ];

    for (final path in candidates) {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        return utf8.decode(bytes, allowMalformed: true);
      }
    }

    try {
      final title = song.title.trim().toLowerCase();
      final artist = song.artist.trim().toLowerCase();
      File? best;
      int bestScore = 0;
      await for (final entry in Directory(dir).list(followLinks: false)) {
        if (entry is! File || p.extension(entry.path).toLowerCase() != '.lrc') {
          continue;
        }
        final name = p.basenameWithoutExtension(entry.path).toLowerCase();
        final score =
            (title.isNotEmpty && name.contains(title) ? 2 : 0) +
            (artist.isNotEmpty && name.contains(artist) ? 1 : 0);
        if (score > bestScore) {
          bestScore = score;
          best = entry;
          if (score == 3) break;
        }
      }
      return best == null ? null : await _readCachedFile(best);
    } catch (_) {
      return null;
    }
  }
}
