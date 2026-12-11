import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../db_constants.dart';
import '../db_helper.dart';
import '../../../state/song_state.dart';
import '../../../utils/cache_version_store.dart';
import '../../../utils/library_sort_keys.dart';
import '../../source_visibility_repository.dart';

class SongDao {
  static const String cacheVersionScope = 'song_library';
  static const int _maxIdsPerQuery = 500;
  static List<SongEntity>? _cachedAll;
  static Map<String, SongEntity>? _cachedById;
  static Map<String, List<SongEntity>>? _cachedByAlbum;
  static Future<List<SongEntity>>? _cachedAllFuture;

  /// 曲库整体有没有变过（新增/删除歌曲）——只关心"变没变"，不用管变成了什么。
  ///
  /// 歌曲页/专辑页/艺术家页都是底部导航的常驻 tab（`IndexedStack` 保活），各自
  /// 的歌曲列表只在第一次建页面时加载一次，此前删除一个音源后这三个页面完全
  /// 不知道数据库变了，会一直显示已经不存在的歌，直到整个 App 重启。这几个
  /// 页面在 `initState` 里订阅这个 notifier，一变就重新加载。
  static final ValueNotifier<int> libraryVersion = ValueNotifier<int>(0);

  static void _bumpVersion() {
    _cachedAll = null;
    _cachedById = null;
    _cachedByAlbum = null;
    CacheVersionStore.instance.bump(cacheVersionScope);
    libraryVersion.value++;
  }

  /// Makes every library surface reload after a source is enabled or disabled.
  static void notifySourceVisibilityChanged() {
    _bumpVersion();
  }

  Future<Set<String>> _disabledSourceIds() =>
      SourceVisibilityRepository.instance.loadDisabledSourceIds();

  String _enabledSourcesWhere(Set<String> disabled) {
    if (disabled.isEmpty) return '';
    final placeholders = List.filled(disabled.length, '?').join(',');
    return '(sourceId IS NULL OR sourceId NOT IN ($placeholders))';
  }

  Future<int> upsertSongs(List<SongEntity> songs) async {
    if (songs.isEmpty) return 0;
    final db = await DbHelper.instance.database;
    final uniqueIds = songs.map((song) => song.id).toSet().toList();
    final added = await db.transaction<int>((txn) async {
      var existingCount = 0;
      for (final ids in _idChunks(uniqueIds)) {
        final rows = await txn.rawQuery(
          'SELECT COUNT(*) FROM ${DbConstants.tableSongs} WHERE ${_idIn(ids)}',
          ids,
        );
        existingCount += Sqflite.firstIntValue(rows) ?? 0;
      }

      final batch = txn.batch();
      _addSongWrites(batch, songs);
      await batch.commit(noResult: true);
      return uniqueIds.length - existingCount;
    });
    _bumpVersion();
    return added;
  }

  /// 批量回写封面缓存路径或本地资源 ID，不改变曲目成员、计数或排序，
  /// 因此原地修补 `_cachedAll` 而不递增 `libraryVersion`，避免触发全库级联重载。
  Future<void> updateCoverAndAssetPathsBatch(
    Map<String, ({String? localCoverPath, String? localAssetId})> updates,
  ) async {
    if (updates.isEmpty) return;
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final entry in updates.entries) {
        final values = <String, Object?>{};
        if (entry.value.localCoverPath != null) {
          values['localCoverPath'] = entry.value.localCoverPath;
        }
        if (entry.value.localAssetId != null) {
          values['localAssetId'] = entry.value.localAssetId;
        }
        if (values.isEmpty) continue;
        batch.update(
          DbConstants.tableSongs,
          values,
          where: 'id = ?',
          whereArgs: [entry.key],
        );
      }
      await batch.commit(noResult: true);
    });
    final cached = _cachedAll;
    if (cached != null) {
      final patched = List<SongEntity>.of(cached);
      var changed = false;
      for (var i = 0; i < patched.length; i++) {
        final patch = updates[patched[i].id];
        if (patch == null) continue;
        patched[i] = patched[i].copyWith(
          localCoverPath: patch.localCoverPath ?? patched[i].localCoverPath,
          localAssetId: patch.localAssetId ?? patched[i].localAssetId,
        );
        changed = true;
      }
      if (changed) {
        _cachedAll = patched;
        _cachedById = null;
        _cachedByAlbum = null;
      }
    }
  }

  /// Saves metadata without querying how many of the tracks are new.
  Future<void> saveSongs(List<SongEntity> songs) async {
    if (songs.isEmpty) return;
    final db = await DbHelper.instance.database;
    final batch = db.batch();
    _addSongWrites(batch, songs);
    await batch.commit(noResult: true);
    _bumpVersion();
  }

  Future<int> replaceSourceSongs(
    String sourceId,
    List<SongEntity> songs,
  ) async {
    final db = await DbHelper.instance.database;
    final (added, changed) = await db.transaction((txn) async {
      final rows = await txn.query(
        DbConstants.tableSongs,
        where: 'sourceId = ?',
        whereArgs: [sourceId],
        orderBy: 'rowid',
      );
      // A different insertion order can change the ordering of tied titles.
      if (sourceSongsUnchanged(rows, songs)) return (0, false);

      final existing = rows.map((row) => row['id']).whereType<String>().toSet();
      final batch = txn.batch();
      batch.delete(
        DbConstants.tableSongs,
        where: 'sourceId = ?',
        whereArgs: [sourceId],
      );
      _addSongWrites(batch, songs);
      await batch.commit(noResult: true);
      return (songs.where((song) => !existing.contains(song.id)).length, true);
    });
    if (changed) _bumpVersion();
    return added;
  }

  @visibleForTesting
  static bool sourceSongsUnchanged(
    List<Map<String, Object?>> rows,
    List<SongEntity> songs,
  ) {
    if (rows.length != songs.length) return false;
    for (var i = 0; i < rows.length; i++) {
      if (!mapEquals(rows[i], songs[i].toMap())) return false;
    }
    return true;
  }

  static void _addSongWrites(Batch batch, List<SongEntity> songs) {
    for (final song in songs) {
      batch.insert(
        DbConstants.tableSongs,
        song.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<int> countBySource(String sourceId) async {
    final db = await DbHelper.instance.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as total FROM ${DbConstants.tableSongs} WHERE sourceId = ?',
      [sourceId],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<Map<String, int>> countBySources(Iterable<String> sourceIds) async {
    final ids = sourceIds.toSet().toList();
    if (ids.isEmpty) return {};
    final db = await DbHelper.instance.database;
    final counts = <String, int>{};
    for (final chunk in _idChunks(ids)) {
      final placeholders = List.filled(chunk.length, '(?)').join(',');
      final rows = await db.rawQuery(
        'WITH requested(id) AS (VALUES $placeholders) '
        'SELECT id, (SELECT COUNT(*) FROM ${DbConstants.tableSongs} '
        'WHERE sourceId = requested.id) AS total FROM requested',
        chunk,
      );
      for (final row in rows) {
        counts[row['id'] as String] = row['total'] as int;
      }
    }
    return counts;
  }

  Future<List<SongEntity>> fetchAll({String? sourceId}) async {
    final db = await DbHelper.instance.database;
    final disabled = sourceId == null
        ? await _disabledSourceIds()
        : const <String>{};
    final filterInDart = disabled.length > 999;
    final where = sourceId == null
        ? (filterInDart ? '' : _enabledSourcesWhere(disabled))
        : 'sourceId = ?';
    final rows = await db.query(
      DbConstants.tableSongs,
      where: where.isEmpty ? null : where,
      whereArgs: sourceId != null
          ? [sourceId]
          : (filterInDart ? null : disabled.toList()),
      orderBy: 'title COLLATE NOCASE',
    );
    return [
      for (final row in rows)
        if (!filterInDart || !disabled.contains(row['sourceId']))
          SongEntity.fromMap(row),
    ];
  }

  Future<Map<String, SongEntity>> fetchTaggedSongsBySource(
    String sourceId,
  ) async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableSongs,
      where: 'sourceId = ? AND tagsParsed = 1',
      whereArgs: [sourceId],
    );
    return {
      for (final row in rows) row['id'].toString(): SongEntity.fromMap(row),
    };
  }

  Future<List<SongEntity>> fetchAllCached() async {
    final cached = _cachedAll;
    if (cached != null) return cached;
    return _cachedAllFuture ??= _loadAll();
  }

  Future<List<SongEntity>> fetchAlbumSongs(String albumName) async {
    final songs = await fetchAllCached();
    // A mutation may invalidate the snapshot while this caller awaits it.
    if (!identical(songs, _cachedAll)) return fetchAlbumSongs(albumName);
    final name = albumName.trim();
    if (name.isEmpty) {
      return songs.where((song) => (song.album?.trim() ?? '').isEmpty).toList();
    }
    final albums = _cachedByAlbum ??= _indexAlbums(songs);
    return albums[name] ?? const [];
  }

  static Map<String, List<SongEntity>> _indexAlbums(List<SongEntity> songs) {
    final albums = <String, List<SongEntity>>{};
    for (final song in songs) {
      albums.putIfAbsent(libraryAlbumName(song.album), () => []).add(song);
    }
    return albums.map(
      (name, tracks) => MapEntry(name, List<SongEntity>.unmodifiable(tracks)),
    );
  }

  Future<List<SongEntity>> _loadAll() async {
    try {
      int version;
      List<SongEntity> songs;
      do {
        version = libraryVersion.value;
        songs = await fetchAll();
      } while (version != libraryVersion.value);
      return _cachedAll = songs;
    } finally {
      _cachedAllFuture = null;
    }
  }

  Future<List<SongEntity>> fetchByIds(
    List<String> ids, {
    String? sourceId,
  }) async {
    if (ids.isEmpty) return const [];
    final cached = _cachedAll;
    if (sourceId == null && cached != null) {
      final byId = _cachedById ??= {for (final song in cached) song.id: song};
      return ids.map((id) => byId[id]).whereType<SongEntity>().toList();
    }

    final db = await DbHelper.instance.database;
    final disabled = sourceId == null
        ? await _disabledSourceIds()
        : const <String>{};
    final map = <String, SongEntity>{};
    for (final chunk in _idChunks(ids.toSet().toList())) {
      final rows = await db.query(
        DbConstants.tableSongs,
        where: _idIn(chunk),
        whereArgs: chunk,
      );
      for (final row in rows) {
        final rowSource = row['sourceId'];
        if (sourceId == null
            ? disabled.contains(rowSource)
            : rowSource != sourceId) {
          continue;
        }
        final song = SongEntity.fromMap(row);
        map[song.id] = song;
      }
    }
    return ids.map((id) => map[id]).whereType<SongEntity>().toList();
  }

  Future<Set<String>> fetchIdsBySource(String sourceId) async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableSongs,
      columns: ['id'],
      where: 'sourceId = ?',
      whereArgs: [sourceId],
    );
    return rows.map((row) => row['id']).whereType<String>().toSet();
  }

  Future<int> deleteByIds(List<String> ids) async {
    if (ids.isEmpty) return 0;
    final db = await DbHelper.instance.database;
    final batch = db.batch();
    for (final chunk in _idChunks(ids.toSet().toList())) {
      batch.delete(
        DbConstants.tableSongs,
        where: _idIn(chunk),
        whereArgs: chunk,
      );
    }
    final counts = await batch.commit();
    final result = counts.whereType<int>().fold(
      0,
      (total, count) => total + count,
    );
    _bumpVersion();
    return result;
  }

  // Keep ID queries below SQLite's legacy variable limit.
  static Iterable<List<String>> _idChunks(
    List<String> ids, {
    int size = _maxIdsPerQuery,
  }) sync* {
    for (var start = 0; start < ids.length; start += size) {
      yield ids.sublist(start, (start + size).clamp(0, ids.length));
    }
  }

  static String _idIn(List<String> ids) =>
      'id IN (${List.filled(ids.length, '?').join(',')})';

  Future<int> deleteBySourceAndMaxDuration({
    required String sourceId,
    required int maxDurationMs,
  }) async {
    final db = await DbHelper.instance.database;
    final result = await db.delete(
      DbConstants.tableSongs,
      where: 'sourceId = ? AND durationMs IS NOT NULL AND durationMs < ?',
      whereArgs: [sourceId, maxDurationMs],
    );
    _bumpVersion();
    return result;
  }

  Future<int> deleteBySource(String sourceId) async {
    final db = await DbHelper.instance.database;
    final result = await db.delete(
      DbConstants.tableSongs,
      where: 'sourceId = ?',
      whereArgs: [sourceId],
    );
    _bumpVersion();
    return result;
  }
}
