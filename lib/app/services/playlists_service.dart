import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../utils/cache_version_store.dart';
import 'db/db_constants.dart';
import 'db/db_helper.dart';
import 'log/log.dart';

class PlaylistSummary {
  final String id;
  final String name;
  final int createdAtMs;
  final bool isFavorite;
  final int _songCount;

  const PlaylistSummary({
    required this.id,
    required this.name,
    required this.createdAtMs,
    this.isFavorite = false,
    int songCount = 0,
  }) : _songCount = songCount;

  int get songCount => _songCount;
}

class PlaylistEntity extends PlaylistSummary {
  final List<String> songIds;

  const PlaylistEntity({
    required super.id,
    required super.name,
    required this.songIds,
    required super.createdAtMs,
    super.isFavorite,
  });

  @override
  int get songCount => songIds.length;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'songIds': songIds,
    'createdAtMs': createdAtMs,
    'isFavorite': isFavorite,
  };

  factory PlaylistEntity.fromJson(Map<String, dynamic> json) {
    final rawSongIds = json['songIds'];
    final songIds = rawSongIds is List
        ? rawSongIds
              .map((e) => e?.toString() ?? '')
              .where((e) => e.isNotEmpty)
              .toList()
        : const <String>[];
    return PlaylistEntity(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      songIds: songIds,
      createdAtMs: int.tryParse((json['createdAtMs'] ?? '').toString()) ?? 0,
      isFavorite: json['isFavorite'] == true,
    );
  }

  PlaylistEntity copyWith({
    String? id,
    String? name,
    List<String>? songIds,
    int? createdAtMs,
    bool? isFavorite,
  }) {
    return PlaylistEntity(
      id: id ?? this.id,
      name: name ?? this.name,
      songIds: songIds ?? this.songIds,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }
}

class PlaylistsService {
  static final PlaylistsService instance = PlaylistsService._internal();

  static const String _logTag = 'PlaylistsService';
  static const String _prefsKey = 'playlists_v1';
  static const String cacheVersionScope = 'playlists';
  static const String favoritePlaylistId = '__favorite__';
  static const String favoritePlaylistName = '我喜欢';

  PlaylistsService._internal();

  void _bumpCacheVersion() {
    CacheVersionStore.instance.bump(cacheVersionScope);
  }

  Future<List<PlaylistEntity>> loadAll({
    bool includeOtherPlaylistSongs = true,
    String? onlyPlaylistId,
  }) async {
    final db = await DbHelper.instance.database;
    var rows = await _loadPlaylistRows(db);
    if (onlyPlaylistId != null) {
      rows = rows.where((row) => row['id'] == onlyPlaylistId).toList();
      if (rows.isEmpty) return [];
    }
    // Home uses playlist metadata and the first visible favorite's song IDs.
    final songPlaylistId =
        onlyPlaylistId ??
        (includeOtherPlaylistSongs
            ? null
            : rows
                      .where(
                        (row) =>
                            row['isFavorite'] == 1 &&
                            (row['id'] ?? '').toString().isNotEmpty &&
                            (row['name'] ?? '').toString().trim().isNotEmpty,
                      )
                      .firstOrNull?['id']
                  as String?);
    final songRows = !includeOtherPlaylistSongs && songPlaylistId == null
        ? const <Map<String, Object?>>[]
        : await db.query(
            DbConstants.tablePlaylistSongs,
            columns: ['playlistId', 'songId'],
            where: songPlaylistId == null ? null : 'playlistId = ?',
            whereArgs: songPlaylistId == null ? null : [songPlaylistId],
            orderBy: 'sortOrder ASC',
          );
    final songsMap = <String, List<String>>{};
    for (final row in songRows) {
      final playlistId = (row['playlistId'] ?? '').toString();
      final songId = (row['songId'] ?? '').toString();
      if (playlistId.isEmpty || songId.isEmpty) continue;
      songsMap.putIfAbsent(playlistId, () => []).add(songId);
    }
    return [
      for (final playlist in _summaries(rows))
        PlaylistEntity(
          id: playlist.id,
          name: playlist.name,
          songIds: songsMap[playlist.id] ?? const [],
          createdAtMs: playlist.createdAtMs,
          isFavorite: playlist.isFavorite,
        ),
    ];
  }

  Future<List<PlaylistSummary>> loadSummaries({
    bool includeCounts = true,
    Iterable<String>? playlistIds,
  }) async {
    final requested = playlistIds?.toSet();
    final db = await DbHelper.instance.database;
    final rows = await _loadPlaylistRows(db);
    if (requested?.isEmpty ?? false) return [];
    final counts = <String, int>{};
    if (includeCounts) {
      final ids = requested?.toList();
      const countBatchSize = 500;
      for (
        var offset = 0;
        offset < (ids?.length ?? 1);
        offset += countBatchSize
      ) {
        final chunk = ids?.sublist(
          offset,
          (offset + countBatchSize).clamp(0, ids.length),
        );
        final placeholders = List.filled(chunk?.length ?? 0, '?').join(',');
        final totals = await db.rawQuery(
          "SELECT playlistId, COUNT(*) AS total FROM ${DbConstants.tablePlaylistSongs} "
          "WHERE songId != '' "
          "${chunk == null ? '' : 'AND playlistId IN ($placeholders) '}"
          'GROUP BY playlistId',
          chunk,
        );
        for (final row in totals) {
          counts[row['playlistId'].toString()] = row['total'] as int;
        }
      }
    }
    return _summaries(rows, counts)
        .where(
          (playlist) => requested == null || requested.contains(playlist.id),
        )
        .toList();
  }

  Iterable<PlaylistSummary> _summaries(
    List<Map<String, Object?>> rows, [
    Map<String, int> counts = const {},
  ]) sync* {
    for (final row in rows) {
      final id = (row['id'] ?? '').toString();
      final name = (row['name'] ?? '').toString();
      if (id.isEmpty || name.trim().isEmpty) continue;
      yield PlaylistSummary(
        id: id,
        name: name,
        createdAtMs: int.tryParse(row['createdAtMs'].toString()) ?? 0,
        isFavorite: row['isFavorite'] == 1,
        songCount: counts[id] ?? 0,
      );
    }
  }

  Future<({String name, bool isFavorite})> loadFavoriteStatus(
    String songId,
  ) async {
    final db = await DbHelper.instance.database;
    final rows = await _loadPlaylistRows(db);
    for (final row in rows) {
      final id = (row['id'] ?? '').toString();
      final name = (row['name'] ?? '').toString().trim();
      if (id.isEmpty ||
          name.isEmpty ||
          (row['isFavorite'] != 1 && id != favoritePlaylistId)) {
        continue;
      }
      return (
        name: name,
        isFavorite: songId.isNotEmpty && await _hasSong(db, id, songId),
      );
    }
    return (name: '', isFavorite: false);
  }

  Future<List<Map<String, Object?>>> _loadPlaylistRows(Database db) async {
    var rows = await db.query(
      DbConstants.tablePlaylists,
      orderBy: 'sortOrder ASC',
    );
    if (rows.isEmpty) {
      final migrated = await _migrateFromPrefs(db);
      if (migrated) {
        rows = await db.query(
          DbConstants.tablePlaylists,
          orderBy: 'sortOrder ASC',
        );
      }
    }
    if (rows.isEmpty) {
      await _insertFavorite(db);
      rows = await db.query(
        DbConstants.tablePlaylists,
        orderBy: 'sortOrder ASC',
      );
    }
    final normalized = await _normalizeFavoritesAndOrder(db, rows);
    if (normalized) {
      rows = await db.query(
        DbConstants.tablePlaylists,
        orderBy: 'sortOrder ASC',
      );
    }
    return rows;
  }

  Future<PlaylistEntity> createPlaylist(String name) async {
    final trimmed = name.trim().isEmpty ? '新建歌单' : name.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlist = PlaylistEntity(
      id: now.toString(),
      name: trimmed,
      songIds: const [],
      createdAtMs: now,
      isFavorite: false,
    );
    final db = await DbHelper.instance.database;
    await _ensureFavoriteExists(db);
    final maxOrder = await _maxSortOrder(db);
    await db.insert(DbConstants.tablePlaylists, {
      'id': playlist.id,
      'name': playlist.name,
      'createdAtMs': playlist.createdAtMs,
      'isFavorite': 0,
      'sortOrder': maxOrder + 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _bumpCacheVersion();
    return playlist;
  }

  Future<void> renamePlaylist(String id, String name) async {
    final trimmed = name.trim();
    if (id.isEmpty || trimmed.isEmpty) return;
    final db = await DbHelper.instance.database;
    await db.update(
      DbConstants.tablePlaylists,
      {'name': trimmed},
      where: 'id = ?',
      whereArgs: [id],
    );
    _bumpCacheVersion();
  }

  Future<void> deletePlaylist(String id) async {
    if (id.isEmpty) return;
    if (id == favoritePlaylistId) return;
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      await txn.delete(
        DbConstants.tablePlaylistSongs,
        where: 'playlistId = ?',
        whereArgs: [id],
      );
      await txn.delete(
        DbConstants.tablePlaylists,
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    _bumpCacheVersion();
  }

  Future<void> addSongs(String playlistId, List<String> songIds) async {
    if (playlistId.isEmpty || songIds.isEmpty) return;
    final toAdd = songIds.where((e) => e.trim().isNotEmpty).toList();
    if (toAdd.isEmpty) return;
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      final existingRows = await txn.query(
        DbConstants.tablePlaylistSongs,
        columns: ['songId'],
        where: 'playlistId = ?',
        whereArgs: [playlistId],
      );
      final existing = existingRows
          .map((e) => (e['songId'] ?? '').toString())
          .toSet();
      final maxOrder = await _maxSongOrder(txn, playlistId);
      var nextOrder = maxOrder + 1;
      final batch = txn.batch();
      for (final id in toAdd) {
        if (existing.contains(id)) continue;
        batch.insert(
          DbConstants.tablePlaylistSongs,
          {'playlistId': playlistId, 'songId': id, 'sortOrder': nextOrder},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        nextOrder += 1;
      }
      await batch.commit(noResult: true);
    });
    _bumpCacheVersion();
  }

  Future<void> removeSongs(String playlistId, List<String> songIds) async {
    if (playlistId.isEmpty || songIds.isEmpty) return;
    final toRemove = songIds.where((e) => e.trim().isNotEmpty).toSet();
    if (toRemove.isEmpty) return;
    final db = await DbHelper.instance.database;
    final ids = toRemove.toList();
    await db.transaction((txn) async {
      final batch = txn.batch();
      // Leave room for the playlist ID on SQLite builds with 999 variables.
      const chunkSize = 500;
      for (var start = 0; start < ids.length; start += chunkSize) {
        final end = (start + chunkSize).clamp(0, ids.length);
        final chunk = ids.sublist(start, end);
        final placeholders = List.filled(chunk.length, '?').join(',');
        batch.delete(
          DbConstants.tablePlaylistSongs,
          where: 'playlistId = ? AND songId IN ($placeholders)',
          whereArgs: [playlistId, ...chunk],
        );
      }
      await batch.commit(noResult: true);
    });
    _bumpCacheVersion();
  }

  /// 清掉所有歌单里指向"数据库里已经不存在的歌"的行。
  ///
  /// `playlist_songs` 表没有外键约束（见 db_helper.dart），删歌只删 `songs`
  /// 表本身，这张关联表不会跟着联动。悬空的行不会报错也不会崩，只是查歌单时
  /// `fetchByIds` 静默漏掉查不到的 id——用户看到的是"歌单莫名其妙少了几首"，
  /// 而这些行本身永远留在数据库里，因为它们从不会出现在任何列表里让用户去
  /// "移除"。用一条 `NOT IN` 直接扫，顺带把过去积累的历史脏数据也一起清掉，
  /// 不只是这一次的。
  Future<int> pruneDanglingSongReferences() async {
    final db = await DbHelper.instance.database;
    final removed = await db.rawDelete(
      'DELETE FROM ${DbConstants.tablePlaylistSongs} '
      'WHERE songId NOT IN (SELECT id FROM ${DbConstants.tableSongs})',
    );
    if (removed > 0) _bumpCacheVersion();
    return removed;
  }

  Future<bool> isSongFavorited(String songId) async {
    final id = songId.trim();
    if (id.isEmpty) return false;
    final db = await DbHelper.instance.database;
    return _hasSong(db, favoritePlaylistId, id);
  }

  Future<bool> _hasSong(Database db, String playlistId, String songId) async {
    final rows = await db.query(
      DbConstants.tablePlaylistSongs,
      columns: ['songId'],
      where: 'playlistId = ? AND songId = ?',
      whereArgs: [playlistId, songId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> reorderPlaylists(List<String> orderedIds) async {
    if (orderedIds.isEmpty) return;
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      await _ensureFavoriteExists(txn);
      final otherRows = await txn.query(
        DbConstants.tablePlaylists,
        where: 'isFavorite = 0',
        orderBy: 'sortOrder ASC',
      );
      final requested = orderedIds.toSet();
      final remaining = otherRows
          .map((e) => (e['id'] ?? '').toString())
          .where((id) => id.isNotEmpty && !requested.contains(id))
          .toList();
      final nextIds = [...orderedIds, ...remaining];
      await _writePlaylistOrder(txn, nextIds);
    });
    _bumpCacheVersion();
  }

  Future<void> movePlaylistToTop(String playlistId) async {
    if (playlistId.isEmpty || playlistId == favoritePlaylistId) return;
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      await _ensureFavoriteExists(txn);
      final rows = await txn.query(
        DbConstants.tablePlaylists,
        orderBy: 'sortOrder ASC',
      );
      final ids = rows
          .map((e) => (e['id'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toList();
      if (!ids.contains(playlistId)) return;
      ids.removeWhere((id) => id == playlistId || id == favoritePlaylistId);
      final nextIds = [playlistId, ...ids];
      await _writePlaylistOrder(txn, nextIds);
    });
    _bumpCacheVersion();
  }

  Future<void> reorderSongs(
    String playlistId,
    List<String> orderedSongIds,
  ) async {
    if (playlistId.isEmpty) return;
    final ids = orderedSongIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        DbConstants.tablePlaylistSongs,
        columns: ['songId'],
        where: 'playlistId = ?',
        whereArgs: [playlistId],
        orderBy: 'sortOrder ASC',
      );
      final existing = rows
          .map((row) => (row['songId'] ?? '').toString())
          .toSet();
      final next = <String>{...ids.where(existing.contains), ...existing};
      final batch = txn.batch();
      var order = 1;
      for (final id in next) {
        batch.update(
          DbConstants.tablePlaylistSongs,
          {'sortOrder': order++},
          where: 'playlistId = ? AND songId = ?',
          whereArgs: [playlistId, id],
        );
      }
      await batch.commit(noResult: true);
    });
    _bumpCacheVersion();
  }

  Future<void> _insertFavorite(DatabaseExecutor executor) async {
    await executor.insert(DbConstants.tablePlaylists, {
      'id': favoritePlaylistId,
      'name': favoritePlaylistName,
      'createdAtMs': 0,
      'isFavorite': 1,
      'sortOrder': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> _ensureFavoriteExists(DatabaseExecutor executor) async {
    final rows = await executor.query(
      DbConstants.tablePlaylists,
      where: 'id = ?',
      whereArgs: [favoritePlaylistId],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      await executor.update(
        DbConstants.tablePlaylists,
        {'isFavorite': 1, 'sortOrder': 0},
        where: 'id = ?',
        whereArgs: [favoritePlaylistId],
      );
      return;
    }
    await executor.insert(DbConstants.tablePlaylists, {
      'id': favoritePlaylistId,
      'name': favoritePlaylistName,
      'createdAtMs': 0,
      'isFavorite': 1,
      'sortOrder': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<bool> _normalizeFavoritesAndOrder(
    Database db,
    List<Map<String, Object?>> rows,
  ) async {
    final favoriteRow = rows.firstWhere(
      (row) =>
          (row['id'] ?? '').toString() == favoritePlaylistId ||
          row['isFavorite'] == 1,
      orElse: () => {},
    );
    if (favoriteRow['id'] == favoritePlaylistId &&
        favoriteRow['isFavorite'] == 1 &&
        favoriteRow['sortOrder'] == 0) {
      var order = 1;
      var ordered = true;
      for (final row in rows) {
        final id = (row['id'] ?? '').toString();
        if (id.isEmpty || id == favoritePlaylistId) continue;
        if (row['sortOrder'] != order++) {
          ordered = false;
          break;
        }
      }
      if (ordered) return false;
    }
    var changed = false;
    await db.transaction((txn) async {
      if (favoriteRow.isEmpty) {
        await _insertFavorite(txn);
        changed = true;
      } else {
        final currentId = (favoriteRow['id'] ?? '').toString();
        if (currentId.isNotEmpty && currentId != favoritePlaylistId) {
          await txn.update(
            DbConstants.tablePlaylists,
            {'id': favoritePlaylistId, 'isFavorite': 1, 'sortOrder': 0},
            where: 'id = ?',
            whereArgs: [currentId],
          );
          await txn.update(
            DbConstants.tablePlaylistSongs,
            {'playlistId': favoritePlaylistId},
            where: 'playlistId = ?',
            whereArgs: [currentId],
          );
          changed = true;
        } else {
          await txn.update(
            DbConstants.tablePlaylists,
            {'isFavorite': 1, 'sortOrder': 0},
            where: 'id = ?',
            whereArgs: [favoritePlaylistId],
          );
        }
      }
      await _writePlaylistOrder(
        txn,
        rows
            .map((row) => (row['id'] ?? '').toString())
            .where((id) => id.isNotEmpty && id != favoritePlaylistId),
      );
    });
    return changed;
  }

  Future<void> _writePlaylistOrder(
    Transaction txn,
    Iterable<String> ids,
  ) async {
    final batch = txn.batch();
    var order = 1;
    for (final id in ids) {
      batch.update(
        DbConstants.tablePlaylists,
        {'sortOrder': order++},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<int> _maxSortOrder(DatabaseExecutor executor) async {
    final rows = await executor.rawQuery(
      'SELECT MAX(sortOrder) as maxOrder FROM ${DbConstants.tablePlaylists}',
    );
    if (rows.isEmpty) return 0;
    final value = rows.first['maxOrder'];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<int> _maxSongOrder(
    DatabaseExecutor executor,
    String playlistId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT MAX(sortOrder) as maxOrder FROM ${DbConstants.tablePlaylistSongs} WHERE playlistId = ?',
      [playlistId],
    );
    if (rows.isEmpty) return 0;
    final value = rows.first['maxOrder'];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<bool> _migrateFromPrefs(Database db) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.trim().isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return false;
      final playlists = decoded
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .map(PlaylistEntity.fromJson)
          .where((p) => p.id.isNotEmpty && p.name.trim().isNotEmpty)
          .toList();
      if (playlists.isEmpty) return false;
      await db.transaction((txn) async {
        final batch = txn.batch();
        var order = 0;
        for (final playlist in playlists) {
          final id = playlist.id;
          batch.insert(
            DbConstants.tablePlaylists,
            {
              'id': id,
              'name': playlist.name,
              'createdAtMs': playlist.createdAtMs,
              'isFavorite': playlist.isFavorite ? 1 : 0,
              'sortOrder': order,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          var songOrder = 1;
          for (final songId in playlist.songIds) {
            if (songId.trim().isEmpty) continue;
            batch.insert(
              DbConstants.tablePlaylistSongs,
              {'playlistId': id, 'songId': songId, 'sortOrder': songOrder},
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            songOrder += 1;
          }
          order += 1;
        }
        await batch.commit(noResult: true);
      });
      await prefs.remove(_prefsKey);
      return true;
    } catch (e, s) {
      AppLog.instance.w(_logTag, '从旧版 SharedPreferences 迁移歌单失败', e, s);
      return false;
    }
  }
}
