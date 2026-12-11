import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../state/player_state.dart';
import '../utils/format_utils.dart';
import 'db/db_constants.dart';
import 'db/db_helper.dart';
import 'log/log.dart';

class DayListeningStat {
  final String dayKey;
  final int listenMs;
  final int playCount;

  const DayListeningStat({
    required this.dayKey,
    required this.listenMs,
    required this.playCount,
  });
}

class SongListeningStat {
  final String songId;
  final int listenMs;
  final int playCount;
  final int lastPlayedMs;

  const SongListeningStat({
    required this.songId,
    required this.listenMs,
    required this.playCount,
    required this.lastPlayedMs,
  });
}

class AlbumPlaybackStat {
  final String albumName;
  final int playCount;
  final int lastPlayedMs;

  const AlbumPlaybackStat({
    required this.albumName,
    required this.playCount,
    required this.lastPlayedMs,
  });
}

class PlaylistPlaybackStat {
  final String playlistId;
  final int playCount;
  final int lastPlayedMs;

  const PlaylistPlaybackStat({
    required this.playlistId,
    required this.playCount,
    required this.lastPlayedMs,
  });
}

class StatsTotals {
  final int listenMs;
  final int playCount;

  const StatsTotals({required this.listenMs, required this.playCount});
}

class StatsService {
  static final StatsService instance = StatsService._internal();

  static const String _logTag = 'StatsService';
  static const _recentSongOrder =
      'lastPlayedMs DESC, playCount DESC, listenMs DESC';

  StatsService._internal();

  DateTime? _lastTickAt;
  String? _currentSongId;
  int _currentSongPlayedMs = 0;
  bool _currentPlayCounted = false;
  int _pendingSongListenMs = 0;
  int _pendingSongPlayCount = 0;
  int _pendingDayListenMs = 0;
  int _pendingDayPlayCount = 0;
  bool _flushRunning = false;

  void onSnapshot(PlaybackSnapshot snapshot) {
    final song = snapshot.song;
    if (!snapshot.isPlaying || song == null) {
      _flushPending();
      _lastTickAt = null;
      return;
    }
    if (_currentSongId != song.id) {
      _flushPending();
      _currentSongId = song.id;
      _currentSongPlayedMs = 0;
      _currentPlayCounted = false;
    }
    final now = DateTime.now();
    final last = _lastTickAt;
    _lastTickAt = now;
    if (last == null) return;
    var deltaMs = now.difference(last).inMilliseconds;
    if (deltaMs <= 0) return;
    if (deltaMs > 10000) deltaMs = 10000;
    _currentSongPlayedMs += deltaMs;
    _pendingSongListenMs += deltaMs;
    _pendingDayListenMs += deltaMs;
    if (!_currentPlayCounted && _currentSongPlayedMs >= 30000) {
      _currentPlayCounted = true;
      _pendingSongPlayCount += 1;
      _pendingDayPlayCount += 1;
    }
    if (_pendingSongListenMs >= 15000 || _pendingDayListenMs >= 15000) {
      _flushPending();
    }
  }

  Future<void> flush() async {
    await _flushPending();
  }

  Future<List<DayListeningStat>> fetchMonthStats({
    required int year,
    required int month,
  }) async {
    final db = await DbHelper.instance.database;
    final start = DateTime(year, month, 1);
    final end = DateTime(year, month + 1, 0);
    final startKey = formatDayKey(start);
    final endKey = formatDayKey(end);
    final rows = await db.query(
      DbConstants.tableListeningDays,
      where: 'dayKey >= ? AND dayKey <= ?',
      whereArgs: [startKey, endKey],
      orderBy: 'dayKey ASC',
    );
    return rows
        .map(
          (row) => DayListeningStat(
            dayKey: row['dayKey'].toString(),
            listenMs: _parseInt(row['listenMs']),
            playCount: _parseInt(row['playCount']),
          ),
        )
        .toList();
  }

  /// Map of songId -> playCount for every song that has playback stats.
  /// Used to sort the songs list by play count.
  Future<Map<String, int>> fetchPlayCounts() async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableSongStats,
      columns: ['songId', 'playCount'],
    );
    final map = <String, int>{};
    for (final row in rows) {
      map[row['songId'].toString()] = _parseInt(row['playCount']);
    }
    return map;
  }

  Future<({Map<String, int> playCounts, Map<String, int> lastPlayedMs})>
  fetchRecommendationHistory() async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableSongStats,
      columns: ['songId', 'playCount', 'lastPlayedMs'],
    );
    final playCounts = <String, int>{};
    final lastPlayedMs = <String, int>{};
    for (final row in rows) {
      final id = row['songId'].toString();
      playCounts[id] = _parseInt(row['playCount']);
      lastPlayedMs[id] = _parseInt(row['lastPlayedMs']);
    }
    return (playCounts: playCounts, lastPlayedMs: lastPlayedMs);
  }

  Future<List<SongListeningStat>> fetchTopSongs({int limit = 20}) =>
      _fetchSongStats('playCount DESC, listenMs DESC', limit);

  Future<List<SongListeningStat>> fetchRecentSongs({int limit = 20}) =>
      _fetchSongStats(_recentSongOrder, limit);

  Future<List<String>> fetchRecentSongIds({required int limit}) async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableSongStats,
      columns: ['songId'],
      orderBy: _recentSongOrder,
      limit: limit,
    );
    return [for (final row in rows) row['songId'].toString()];
  }

  Future<List<SongListeningStat>> _fetchSongStats(
    String orderBy,
    int limit,
  ) async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableSongStats,
      orderBy: orderBy,
      limit: limit,
    );
    return rows
        .map(
          (row) => SongListeningStat(
            songId: row['songId'].toString(),
            listenMs: _parseInt(row['listenMs']),
            playCount: _parseInt(row['playCount']),
            lastPlayedMs: _parseInt(row['lastPlayedMs']),
          ),
        )
        .toList();
  }

  Future<List<AlbumPlaybackStat>> fetchRecentAlbums({int limit = 20}) async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tableAlbumStats,
      orderBy: 'lastPlayedMs DESC, playCount DESC',
      limit: limit,
    );
    return rows
        .map(
          (row) => AlbumPlaybackStat(
            albumName: row['albumName'].toString(),
            playCount: _parseInt(row['playCount']),
            lastPlayedMs: _parseInt(row['lastPlayedMs']),
          ),
        )
        .where((row) => row.albumName.trim().isNotEmpty)
        .toList();
  }

  Future<List<PlaylistPlaybackStat>> fetchRecentPlaylists({
    int limit = 20,
  }) async {
    final db = await DbHelper.instance.database;
    final rows = await db.query(
      DbConstants.tablePlaylistStats,
      orderBy: 'lastPlayedMs DESC, playCount DESC',
      limit: limit,
    );
    return rows
        .map(
          (row) => PlaylistPlaybackStat(
            playlistId: row['playlistId'].toString(),
            playCount: _parseInt(row['playCount']),
            lastPlayedMs: _parseInt(row['lastPlayedMs']),
          ),
        )
        .where((row) => row.playlistId.trim().isNotEmpty)
        .toList();
  }

  Future<void> recordAlbumPlay(String albumName) async {
    final normalized = albumName.trim().isEmpty ? '未知专辑' : albumName.trim();
    await _recordEntityPlay(
      table: DbConstants.tableAlbumStats,
      idColumn: 'albumName',
      idValue: normalized,
    );
  }

  Future<void> recordPlaylistPlay(String playlistId) async {
    final normalized = playlistId.trim();
    if (normalized.isEmpty) return;
    await _recordEntityPlay(
      table: DbConstants.tablePlaylistStats,
      idColumn: 'playlistId',
      idValue: normalized,
    );
  }

  Future<StatsTotals> fetchTotalStats() async {
    final db = await DbHelper.instance.database;
    final rows = await db.rawQuery(
      'SELECT SUM(listenMs) AS totalListenMs, SUM(playCount) AS totalPlayCount FROM ${DbConstants.tableListeningDays}',
    );
    if (rows.isEmpty) {
      return const StatsTotals(listenMs: 0, playCount: 0);
    }
    final row = rows.first;
    return StatsTotals(
      listenMs: _parseInt(row['totalListenMs']),
      playCount: _parseInt(row['totalPlayCount']),
    );
  }

  int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value == null) return 0;
    return int.tryParse(value.toString()) ?? 0;
  }

  Future<void> _flushPending() async {
    if (_flushRunning) return;
    final songId = _currentSongId;
    final songListenMs = _pendingSongListenMs;
    final songPlayCount = _pendingSongPlayCount;
    final dayListenMs = _pendingDayListenMs;
    final dayPlayCount = _pendingDayPlayCount;
    if (songId == null) return;
    if (songListenMs <= 0 &&
        songPlayCount <= 0 &&
        dayListenMs <= 0 &&
        dayPlayCount <= 0) {
      return;
    }
    _pendingSongListenMs = 0;
    _pendingSongPlayCount = 0;
    _pendingDayListenMs = 0;
    _pendingDayPlayCount = 0;
    _flushRunning = true;
    try {
      final db = await DbHelper.instance.database;
      final now = DateTime.now();
      final nowMs = now.millisecondsSinceEpoch;
      final dayKey = formatDayKey(now);
      final batch = db.batch();
      _incrementStats(
        batch,
        DbConstants.tableSongStats,
        'songId',
        songId,
        listenMs: songListenMs,
        playCount: songPlayCount,
        lastPlayedMs: nowMs,
      );
      _incrementStats(
        batch,
        DbConstants.tableListeningDays,
        'dayKey',
        dayKey,
        listenMs: dayListenMs,
        playCount: dayPlayCount,
      );
      await batch.commit(noResult: true);
    } catch (e, s) {
      AppLog.instance.e(_logTag, '写入播放统计失败 songId=$songId', e, s);
    } finally {
      _flushRunning = false;
    }
  }

  Future<void> _recordEntityPlay({
    required String table,
    required String idColumn,
    required String idValue,
  }) async {
    final db = await DbHelper.instance.database;
    final batch = db.batch();
    _incrementStats(
      batch,
      table,
      idColumn,
      idValue,
      playCount: 1,
      lastPlayedMs: DateTime.now().millisecondsSinceEpoch,
    );
    await batch.commit(noResult: true);
  }

  static void _incrementStats(
    Batch batch,
    String table,
    String idColumn,
    String id, {
    required int playCount,
    int? listenMs,
    int? lastPlayedMs,
  }) {
    if (playCount == 0 && listenMs == 0) return;
    // INSERT OR IGNORE works on the SQLite version bundled with Android 8.
    batch.insert(table, {
      idColumn: id,
      'playCount': 0,
      if (listenMs != null) 'listenMs': 0,
      'lastPlayedMs': ?lastPlayedMs,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    batch.rawUpdate(
      "UPDATE $table SET playCount = (CASE typeof(playCount) WHEN 'integer' THEN playCount ELSE 0 END) + ?"
      '${listenMs == null ? '' : ", listenMs = (CASE typeof(listenMs) WHEN 'integer' THEN listenMs ELSE 0 END) + ?"}'
      '${lastPlayedMs == null ? '' : ', lastPlayedMs = ?'} WHERE $idColumn = ?',
      [playCount, ?listenMs, ?lastPlayedMs, id],
    );
  }

  static const _backupTables = [
    ('songStats', DbConstants.tableSongStats, 'songId', true, true),
    ('dayStats', DbConstants.tableListeningDays, 'dayKey', true, false),
    ('albumStats', DbConstants.tableAlbumStats, 'albumName', false, true),
    (
      'playlistStats',
      DbConstants.tablePlaylistStats,
      'playlistId',
      false,
      true,
    ),
  ];

  Future<Map<String, List<Map<String, dynamic>>>> exportAll() async {
    final db = await DbHelper.instance.database;
    return {
      for (final (key, table, _, _, _) in _backupTables)
        key: (await db.query(table)).map(Map<String, dynamic>.from).toList(),
    };
  }

  /// Adds cumulative counters and keeps the latest timestamp.
  Future<void> importMerge(Map<String, dynamic> data) async {
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      for (final (key, table, idColumn, hasListenMs, hasTimestamp)
          in _backupTables) {
        final rows = <String, Map<String, dynamic>>{};
        for (final raw in (data[key] as List?) ?? const []) {
          if (raw is! Map) continue;
          final row = raw.cast<String, dynamic>();
          final id = row[idColumn]?.toString();
          if (id == null || id.isEmpty) continue;
          // Repeated IDs must see the prior write, including SQLite's type affinity.
          if (rows.length == 500 || rows.containsKey(id)) {
            await _mergeStatsChunk(
              txn,
              table,
              idColumn,
              rows,
              hasListenMs,
              hasTimestamp,
            );
            rows.clear();
          }
          rows[id] = row;
        }
        if (rows.isNotEmpty) {
          await _mergeStatsChunk(
            txn,
            table,
            idColumn,
            rows,
            hasListenMs,
            hasTimestamp,
          );
        }
      }
    });
  }

  Future<void> _mergeStatsChunk(
    Transaction txn,
    String table,
    String idColumn,
    Map<String, Map<String, dynamic>> rows,
    bool hasListenMs,
    bool hasTimestamp,
  ) async {
    final placeholders = List.filled(rows.length, '?').join(',');
    final existing = {
      for (final row in await txn.query(
        table,
        where: '$idColumn IN ($placeholders)',
        whereArgs: rows.keys.toList(),
      ))
        row[idColumn].toString(): row,
    };
    final batch = txn.batch();
    for (final entry in rows.entries) {
      final row = entry.value;
      final current = existing[entry.key];
      if (current == null) {
        batch.insert(table, row);
        continue;
      }
      batch.update(
        table,
        {
          'playCount':
              _parseInt(current['playCount']) + _parseInt(row['playCount']),
          if (hasListenMs)
            'listenMs':
                _parseInt(current['listenMs']) + _parseInt(row['listenMs']),
          if (hasTimestamp)
            'lastPlayedMs': max(
              _parseInt(current['lastPlayedMs']),
              _parseInt(row['lastPlayedMs']),
            ),
        },
        where: '$idColumn = ?',
        whereArgs: [entry.key],
      );
    }
    await batch.commit(noResult: true);
  }
}
