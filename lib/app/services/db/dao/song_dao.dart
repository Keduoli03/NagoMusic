import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../db_constants.dart';
import '../db_helper.dart';
import '../../../state/song_state.dart';
import '../../../utils/cache_version_store.dart';
import '../../source_visibility_repository.dart';

class SongDao {
  static const String cacheVersionScope = 'song_library';
  static const int _maxIdsPerQuery = 500;
  static List<SongEntity>? _cachedAll;
  static Future<List<SongEntity>>? _cachedAllFuture;

  /// 曲库整体有没有变过（新增/删除歌曲）——只关心"变没变"，不用管变成了什么。
  ///
  /// 歌曲页/专辑页/艺术家页都是底部导航的常驻 tab（`IndexedStack` 保活），各自
  /// 的歌曲列表只在第一次建页面时加载一次，此前删除一个音源后这三个页面完全
  /// 不知道数据库变了，会一直显示已经不存在的歌，直到整个 App 重启。这几个
  /// 页面在 `initState` 里订阅这个 notifier，一变就重新加载。
  static final ValueNotifier<int> libraryVersion = ValueNotifier<int>(0);

  static void _bumpVersion() {
    CacheVersionStore.instance.bump(cacheVersionScope);
    libraryVersion.value++;
  }

  /// Makes every library surface reload after a source is enabled or disabled.
  static void notifySourceVisibilityChanged() {
    _cachedAll = null;
    _cachedAllFuture = null;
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
      final existingIds = <String>{};
      for (
        var offset = 0;
        offset < uniqueIds.length;
        offset += _maxIdsPerQuery
      ) {
        final end = (offset + _maxIdsPerQuery).clamp(0, uniqueIds.length);
        final ids = uniqueIds.sublist(offset, end);
        final placeholders = List.filled(ids.length, '?').join(',');
        final rows = await txn.query(
          DbConstants.tableSongs,
          columns: ['id'],
          where: 'id IN ($placeholders)',
          whereArgs: ids,
        );
        existingIds.addAll(rows.map((row) => row['id']).whereType<String>());
      }

      final batch = txn.batch();
      for (final song in songs) {
        batch.insert(
          DbConstants.tableSongs,
          song.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      return uniqueIds.length - existingIds.length;
    });
    _cachedAll = null;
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
      }
    }
  }

  Future<Map<String, int>> countBySourceAll() async {
    final db = await DbHelper.instance.database;
    final rows = await db.rawQuery(
      'SELECT sourceId, COUNT(*) as total FROM ${DbConstants.tableSongs} GROUP BY sourceId',
    );
    final result = <String, int>{};
    for (final row in rows) {
      final sourceId = row['sourceId'] as String?;
      if (sourceId == null || sourceId.isEmpty) continue;
      final value = row['total'];
      final count = value is int
          ? value
          : int.tryParse(value?.toString() ?? '') ?? 0;
      result[sourceId] = count;
    }
    return result;
  }

  Future<int> countBySource(String sourceId) async {
    final db = await DbHelper.instance.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as total FROM ${DbConstants.tableSongs} WHERE sourceId = ?',
      [sourceId],
    );
    if (result.isEmpty) return 0;
    final value = result.first['total'];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<int> countAll() async {
    final db = await DbHelper.instance.database;
    final disabled = await _disabledSourceIds();
    final where = _enabledSourcesWhere(disabled);
    final result = await db.rawQuery(
      'SELECT COUNT(*) as total FROM ${DbConstants.tableSongs}'
      '${where.isEmpty ? '' : ' WHERE $where'}',
      disabled.toList(),
    );
    if (result.isEmpty) return 0;
    final value = result.first['total'];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<int> countLocal() async {
    if (!await SourceVisibilityRepository.instance.isEnabled('local')) {
      return 0;
    }
    return countBySource('local');
  }

  Future<int> countRemote() async {
    final db = await DbHelper.instance.database;
    final disabled = await _disabledSourceIds();
    final enabledWhere = _enabledSourcesWhere(disabled);
    final result = await db.rawQuery(
      'SELECT COUNT(*) as total FROM ${DbConstants.tableSongs} '
      'WHERE sourceId != ?'
      '${enabledWhere.isEmpty ? '' : ' AND $enabledWhere'}',
      ['local', ...disabled],
    );
    if (result.isEmpty) return 0;
    final value = result.first['total'];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<List<SongEntity>> fetchAll({String? sourceId}) async {
    final db = await DbHelper.instance.database;
    final disabled = sourceId == null
        ? await _disabledSourceIds()
        : const <String>{};
    final where = sourceId == null
        ? _enabledSourcesWhere(disabled)
        : 'sourceId = ?';
    final rows = await db.query(
      DbConstants.tableSongs,
      where: where.isEmpty ? null : where,
      whereArgs: sourceId == null ? disabled.toList() : [sourceId],
      orderBy: 'title COLLATE NOCASE',
    );
    return rows.map(SongEntity.fromMap).toList();
  }

  Future<List<SongEntity>> fetchAllCached() async {
    final cached = _cachedAll;
    if (cached != null) return cached;
    final inflight = _cachedAllFuture;
    if (inflight != null) return inflight;
    final versionAtStart = libraryVersion.value;
    final future = fetchAll();
    _cachedAllFuture = future;
    final list = await future;
    if (versionAtStart != libraryVersion.value) {
      if (identical(_cachedAllFuture, future)) {
        _cachedAllFuture = null;
      }
      return fetchAllCached();
    }
    _cachedAll = list;
    if (identical(_cachedAllFuture, future)) {
      _cachedAllFuture = null;
    }
    return list;
  }

  Future<List<SongEntity>> fetchByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final db = await DbHelper.instance.database;
    final disabled = await _disabledSourceIds();
    final enabledWhere = _enabledSourcesWhere(disabled);
    final map = <String, SongEntity>{};
    // 按 _maxIdsPerQuery 切批，理由和 upsertSongs 一样：Android 自带的 SQLite
    // 默认 SQLITE_MAX_VARIABLE_NUMBER 是 999，一条 `IN (?,?,…)` 塞满整份
    // playlist.songIds（大歌单轻松上千）会直接抛异常，不是慢，是打不开页面。
    for (var offset = 0; offset < ids.length; offset += _maxIdsPerQuery) {
      final end = (offset + _maxIdsPerQuery).clamp(0, ids.length);
      final chunk = ids.sublist(offset, end);
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.query(
        DbConstants.tableSongs,
        where:
            'id IN ($placeholders)'
            '${enabledWhere.isEmpty ? '' : ' AND $enabledWhere'}',
        whereArgs: [...chunk, ...disabled],
      );
      for (final row in rows) {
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
    // 同 fetchByIds：不切批的话，一次删掉一个大歌单/整个音源会撞上 SQLite 的
    // 变量数上限；包进单个事务避免每 500 条一次 fsync。
    final result = await db.transaction((txn) async {
      var deleted = 0;
      for (var offset = 0; offset < ids.length; offset += _maxIdsPerQuery) {
        final end = (offset + _maxIdsPerQuery).clamp(0, ids.length);
        final chunk = ids.sublist(offset, end);
        final placeholders = List.filled(chunk.length, '?').join(',');
        deleted += await txn.delete(
          DbConstants.tableSongs,
          where: 'id IN ($placeholders)',
          whereArgs: chunk,
        );
      }
      return deleted;
    });
    _cachedAll = null;
    _bumpVersion();
    return result;
  }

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
    _cachedAll = null;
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
    _cachedAll = null;
    _bumpVersion();
    return result;
  }
}
