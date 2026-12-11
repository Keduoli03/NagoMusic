import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/player_state.dart';
import '../../state/song_state.dart';
import '../log/log.dart';

/// 播放状态持久化的**序列化一半**，从 [PlayerService] 里抽出来。
///
/// 只负责「读 prefs → 还原出 [PlaybackRestoreState]」和「当前播放状态 → 写
/// prefs」，外加防抖调度。**应用的另一半留在 PlayerService**：拿到 restore
/// session 之后写回队列 / currentSong、预载音频源、seek、清会话这些操作
/// 直接碰 `_player` 和 `_restoreSession` 的互锁 —— 把读取侧和应用侧劈开，
/// 正好会丢用户的续播位置。
///
/// 读当前播放状态全部通过回调注入（归 PlayerService / AppPlayerState 所有），
/// 这里只持有自己的防抖定时器和 `_lastPersistTime`。
class PlaybackStatePersistence {
  static const String _logTag = 'PlaybackStatePersistence';

  static const String prefsQueueKey = 'playback_queue_v1';
  static const String prefsIndexKey = 'playback_index_v1';
  static const String prefsPositionKey = 'playback_position_v1';
  static const String prefsModeKey = 'playback_mode_v1';
  static const String prefsWasPlayingKey = 'playback_was_playing_v1';
  static const String prefsSongIdKey = 'playback_song_id_v1';

  static const Duration _playingPersistInterval = Duration(seconds: 5);
  static const Duration _idlePersistDelay = Duration(milliseconds: 200);
  static const int _backgroundDecodeThreshold = 256 * 1024;

  /// 正在恢复会话（恢复期间不落盘，避免把中间态写进去）。
  final bool Function() isRestoring;

  final bool Function() isPlaying;
  final List<SongEntity> Function() queue;
  final int Function() currentIndex;
  final PlaybackMode Function() mode;
  final String? Function() currentSongId;

  /// 待持久化的位置。含恢复会话的 `protectPosition` 保护逻辑，由持有者提供 ——
  /// 它读 `_restoreSession` 和 `_player.position`，这两个都归 PlayerService。
  final Duration Function() positionForPersistence;

  Timer? _persistTimer;
  Future<void>? _pendingWrite;
  List<SongEntity> _encodedQueue = const [];
  String _encodedQueueJson = '';
  String? _writtenQueueJson;
  DateTime _lastPersistTime = DateTime.fromMillisecondsSinceEpoch(0);

  PlaybackStatePersistence({
    required this.isRestoring,
    required this.isPlaying,
    required this.queue,
    required this.currentIndex,
    required this.mode,
    required this.currentSongId,
    required this.positionForPersistence,
  });

  /// 调度一次持久化：播放中按 5 秒节流，空闲 200ms 防抖，恢复会话期间跳过。
  void schedule({bool immediate = false}) {
    if (isRestoring()) return;

    if (immediate) {
      _persistTimer?.cancel();
      _persistTimer = null;
      unawaited(persistNow());
      return;
    }

    if (isPlaying()) {
      final now = DateTime.now();
      final elapsed = now.difference(_lastPersistTime);
      if (elapsed >= _playingPersistInterval) {
        _persistTimer?.cancel();
        _persistTimer = null;
        unawaited(persistNow());
        return;
      }

      if (_persistTimer != null && _persistTimer!.isActive) return;
      _persistTimer = Timer(_playingPersistInterval - elapsed, () {
        _persistTimer = null;
        unawaited(persistNow());
      });
      return;
    }

    _persistTimer?.cancel();
    _persistTimer = Timer(_idlePersistDelay, () {
      _persistTimer = null;
      unawaited(persistNow());
    });
  }

  void cancelTimer() {
    _persistTimer?.cancel();
    _persistTimer = null;
  }

  Future<void> persistNow() async {
    cancelTimer();
    await persist();
  }

  Future<void> persist() async {
    _lastPersistTime = DateTime.now();
    final list = queue();
    final index = currentIndex();
    if (list.isEmpty || index < 0) {
      await clear();
      return;
    }
    // Capture one session before any await: switching tracks during a write
    // must not pair the old position with the new song ID.
    if (!listEquals(_encodedQueue, list)) {
      _encodedQueueJson = jsonEncode(list.map((song) => song.toMap()).toList());
      _encodedQueue = List.of(list, growable: false);
    }
    final serialized = _encodedQueueJson;
    final positionMs = positionForPersistence().inMilliseconds;
    final modeName = mode().name;
    final wasPlaying = isPlaying();
    final songId = currentSongId();
    await _serializeWrite(() async {
      final prefs = await SharedPreferences.getInstance();
      if (_writtenQueueJson != serialized ||
          prefs.getString(prefsQueueKey) != serialized) {
        _writtenQueueJson = await prefs.setString(prefsQueueKey, serialized)
            ? serialized
            : null;
      }
      if (prefs.getInt(prefsIndexKey) != index) {
        await prefs.setInt(prefsIndexKey, index);
      }
      if (prefs.getInt(prefsPositionKey) != positionMs) {
        await prefs.setInt(prefsPositionKey, positionMs);
      }
      if (prefs.getString(prefsModeKey) != modeName) {
        await prefs.setString(prefsModeKey, modeName);
      }
      if (prefs.getBool(prefsWasPlayingKey) != wasPlaying) {
        await prefs.setBool(prefsWasPlayingKey, wasPlaying);
      }
      if (songId == null || songId.isEmpty) {
        if (prefs.containsKey(prefsSongIdKey)) {
          await prefs.remove(prefsSongIdKey);
        }
      } else if (prefs.getString(prefsSongIdKey) != songId) {
        await prefs.setString(prefsSongIdKey, songId);
      }
    });
  }

  Future<void> _serializeWrite(Future<void> Function() write) {
    final previous = _pendingWrite;
    final next = () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      await write();
    }();
    _pendingWrite = next;
    return next;
  }

  Future<void> clear() {
    _encodedQueue = const [];
    _encodedQueueJson = '';
    return _serializeWrite(() async {
      _writtenQueueJson = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsQueueKey);
      await prefs.remove(prefsIndexKey);
      await prefs.remove(prefsPositionKey);
      await prefs.remove(prefsModeKey);
      await prefs.remove(prefsWasPlayingKey);
      await prefs.remove(prefsSongIdKey);
    });
  }

  /// 从 prefs 还原出上次的播放会话；没有或损坏返回 null。
  Future<PlaybackRestoreState?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsQueueKey);
    if (raw == null || raw.trim().isEmpty) return null;

    // Read all preference fields before decoding, so a concurrent save
    // cannot pair the stored queue with a newer track or position.
    final savedIndex = prefs.getInt(prefsIndexKey) ?? 0;
    final savedPositionMs = prefs.getInt(prefsPositionKey) ?? 0;
    final savedSongId = prefs.getString(prefsSongIdKey);
    final mode =
        modeFromString(prefs.getString(prefsModeKey)) ?? PlaybackMode.loop;
    final wasPlaying = prefs.getBool(prefsWasPlayingKey) ?? false;
    final List<SongEntity> restoredQueue;
    try {
      restoredQueue = raw.length >= _backgroundDecodeThreshold
          ? await compute(_decodeQueue, raw)
          : _decodeQueue(raw);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '解析上次播放队列 JSON 失败，放弃恢复播放状态', e, s);
      return null;
    }
    if (restoredQueue.isEmpty) return null;

    final matchingIndex = savedSongId == null || savedSongId.isEmpty
        ? -1
        : restoredQueue.indexWhere((song) => song.id == savedSongId);
    final actualIndex = matchingIndex >= 0
        ? matchingIndex
        : savedIndex.clamp(0, restoredQueue.length - 1);
    final songId = restoredQueue[actualIndex].id;
    return PlaybackRestoreState(
      queue: restoredQueue,
      index: actualIndex,
      songId: songId,
      position: Duration(
        milliseconds: savedPositionMs < 0 ? 0 : savedPositionMs,
      ),
      mode: mode,
      wasPlaying: wasPlaying,
    );
  }

  static List<SongEntity> _decodeQueue(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map>()
        .map((row) => SongEntity.fromMap(row.cast<String, dynamic>()))
        .where((song) => (song.uri ?? '').trim().isNotEmpty)
        .toList();
  }

  PlaybackMode? modeFromString(String? value) {
    switch (value) {
      case 'shuffle':
        return PlaybackMode.shuffle;
      case 'loop':
        return PlaybackMode.loop;
      case 'single':
        return PlaybackMode.single;
      default:
        return null;
    }
  }
}

/// 一次要恢复的播放会话。
///
/// `sourcePrepared` / `seekApplied` / `prepareFailed` 是恢复过程中的互锁标记，
/// 由 PlayerService 的 apply 一侧（`_prepareRestoredAudioSource` /
/// `_ensureRestoredPlaybackReady` / `_completeRestoreSessionIfReady`）读写。
class PlaybackRestoreState {
  final List<SongEntity> queue;
  final int index;
  final String songId;
  final Duration position;
  final PlaybackMode mode;
  final bool wasPlaying;
  bool sourcePrepared;
  bool seekApplied;
  bool prepareFailed;
  Future<void>? preparation;
  bool _cancelled = false;

  PlaybackRestoreState({
    required this.queue,
    required this.index,
    required this.songId,
    required this.position,
    required this.mode,
    required this.wasPlaying,
  }) : sourcePrepared = false,
       seekApplied = false,
       prepareFailed = false;

  SongEntity get currentSong => queue[index];

  bool get isCancelled => _cancelled;

  bool get protectPosition =>
      !_cancelled && !seekApplied && position > Duration.zero;

  Future<void> cancel() async {
    _cancelled = true;
    // An in-flight source load/seek must finish before another track can seek.
    try {
      await preparation;
    } catch (_) {}
  }
}
