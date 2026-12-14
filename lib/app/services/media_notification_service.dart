import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/log/log.dart';
import '../services/lyrics/lyrics_service.dart';
import '../services/playlists_service.dart';
import '../state/song_state.dart';
import '../state/settings_state.dart';
import 'android_platform_service.dart';
import 'player_service.dart';

const String _logTag = 'MediaNotification';

class MediaNotificationService {
  static AudioHandler? _audioHandler;
  static VoidCallback? _initListener;
  static bool _initStarted = false;

  static Future<void> init({bool force = false}) async {
    if (_audioHandler != null || _initStarted) return;
    await MediaNotificationSettings.ensureLoaded();
    final player = PlayerService.instance;
    final snap = player.snapshot.value;
    if (!force && snap.song == null && !snap.isPlaying) {
      if (_initListener == null) {
        _initListener = () {
          final current = player.snapshot.value;
          if (current.song == null && !current.isPlaying) return;
          if (_initListener != null) {
            player.snapshot.removeListener(_initListener!);
            _initListener = null;
          }
          init(force: true);
        };
        player.snapshot.addListener(_initListener!);
      }
      return;
    }
    if (_audioHandler != null || _initStarted) return;
    _initStarted = true;
    try {
      _debugLog('init start force=$force');
      if (Platform.isAndroid) {
        final status = await Permission.notification.status;
        if (!status.isGranted) {
          _debugLog('requesting Android notification permission');
          await Permission.notification.request();
        }
      }
      _audioHandler = await AudioService.init(
        builder: () => _NagoAudioHandler(PlayerService.instance),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.nagomusic.playback',
          androidNotificationChannelName: '音乐播放',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
          androidShowNotificationBadge: false,
        ),
      );
      _debugLog('init completed');
    } finally {
      _initStarted = false;
    }
  }

  static void _debugLog(String message) => AppLog.instance.d(_logTag, message);
}

class _NagoAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  final PlayerService player;
  static const String _actionCloseApp = 'close_app';
  static const String _actionFavorite = 'favorite';
  static const int _queueWindowRadius = 25;
  static const int _queueWindowLimit = 60;
  static const int _positionDriftThresholdMs = 1500;

  String? _currentLyricLine;
  String? _lastSongId;
  bool _isFavorite = false;
  List<SongEntity>? _lastQueueRef;
  int _queueWindowStart = 0;
  int _queueWindowEnd = 0;
  (SongEntity?, String?, bool)? _lastMediaInput;
  Record? _lastMediaItemKey;
  Record? _lastPlaybackStateKey;
  int _lastReportedPositionMs = 0;
  DateTime _lastReportedTime = DateTime.fromMillisecondsSinceEpoch(0);
  bool _lastReportedPlaying = false;
  bool _supportsCustomActions = true;

  _NagoAudioHandler(this.player) {
    player.snapshot.addListener(_syncFromPlayer);
    LyricsService.instance.notificationLineText.addListener(
      _onLyricLineChanged,
    );
    MediaNotificationSettings.showLyrics.addListener(
      _onNotificationSettingsChanged,
    );
    MediaNotificationSettings.lyricOnTop.addListener(
      _onNotificationSettingsChanged,
    );
    MediaNotificationSettings.showCloseAction.addListener(
      _onNotificationSettingsChanged,
    );
    MediaNotificationSettings.showFavoriteAction.addListener(
      _onNotificationSettingsChanged,
    );
    _lastSongId = player.snapshot.value.song?.id;
    _currentLyricLine = LyricsService.instance.notificationLineText.value;
    _loadPlatformCapabilities();
    _syncFromPlayer();
    _refreshFavoriteState();
  }

  Future<void> _loadPlatformCapabilities() async {
    _supportsCustomActions = await AndroidPlatformService.instance
        .supportsNotificationCustomActions();
    _debugLog('supports custom actions=$_supportsCustomActions');
    _lastPlaybackStateKey = null;
    _syncPlaybackState(player.snapshot.value);
  }

  void _debugLog(String message) => AppLog.instance.d(_logTag, message);

  String? get _visibleLyricLine =>
      MediaNotificationSettings.showLyrics.value ? _currentLyricLine : null;

  static MediaItem _itemFromSong(
    SongEntity song,
    String? lyricLine,
    bool lyricOnTop,
  ) {
    final art = (song.localCoverPath ?? '').trim();
    var title = song.title;
    var artist = lyricLine ?? song.artist;
    var subtitle = lyricLine;
    String? description = lyricLine == null ? null : song.artist;
    if (lyricOnTop && lyricLine != null) {
      final songTitle = song.title.trim();
      final songArtist = song.artist.trim();
      title = lyricLine;
      artist = songArtist.isEmpty ? songTitle : '$songTitle · $songArtist';
      subtitle = artist;
      description = songArtist.isEmpty ? null : songArtist;
    }
    return MediaItem(
      id: song.id,
      title: title,
      artist: artist,
      album: song.album,
      duration: song.durationMs == null
          ? null
          : Duration(milliseconds: song.durationMs!),
      artUri: art.isEmpty ? null : Uri.file(art),
      displayTitle: title,
      displaySubtitle: subtitle,
      displayDescription: description,
    );
  }

  PlaybackState _stateFromSnap(PlaybackSnapshot snap) {
    final playing = snap.isPlaying;
    final showClose =
        _supportsCustomActions &&
        MediaNotificationSettings.showCloseAction.value;
    final showFavorite =
        _supportsCustomActions &&
        MediaNotificationSettings.showFavoriteAction.value;
    final favoriteIcon = _isFavorite
        ? 'drawable/audio_service_favorite_on'
        : 'drawable/audio_service_favorite';
    final controls = <MediaControl>[
      MediaControl.skipToPrevious,
      playing ? MediaControl.pause : MediaControl.play,
      MediaControl.skipToNext,
    ];
    if (showClose) {
      controls.add(
        MediaControl.custom(
          name: _actionCloseApp,
          androidIcon: 'drawable/audio_service_close',
          label: '关闭',
        ),
      );
    }
    if (showFavorite) {
      controls.add(
        MediaControl.custom(
          name: _actionFavorite,
          androidIcon: favoriteIcon,
          label: _isFavorite ? '已收藏' : '收藏',
        ),
      );
    }
    final processing = snap.queue.isEmpty
        ? AudioProcessingState.idle
        : AudioProcessingState.ready;
    return PlaybackState(
      controls: controls,
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: processing,
      playing: playing,
      updatePosition: snap.position,
      bufferedPosition: snap.bufferedPosition,
      speed: 1.0,
      queueIndex:
          snap.index >= _queueWindowStart && snap.index < _queueWindowEnd
          ? snap.index - _queueWindowStart
          : (snap.index >= 0 ? 0 : null),
    );
  }

  void _syncFromPlayer() {
    final snap = player.snapshot.value;
    final songId = snap.song?.id;
    final songChanged = songId != _lastSongId;
    if (songChanged) {
      _lastSongId = songId;
      _currentLyricLine = null;
      _debugLog('song changed to ${snap.song?.title ?? 'none'}');
    }
    _syncQueue(snap);
    _syncMediaItem();
    _syncPlaybackState(snap);
    if (songChanged) {
      _refreshFavoriteState();
    }
  }

  void _syncQueue(PlaybackSnapshot snap) {
    final full = snap.queue;
    final len = full.length;
    final center = snap.index.clamp(0, len > 0 ? len - 1 : 0);

    final sameList = identical(full, _lastQueueRef);
    final withinWindow = len <= _queueWindowLimit
        ? (_queueWindowStart == 0 && _queueWindowEnd == len)
        : (center >= _queueWindowStart + 5 && center < _queueWindowEnd - 5) ||
              (_queueWindowStart == 0 && center < _queueWindowEnd - 5) ||
              (_queueWindowEnd == len && center >= _queueWindowStart + 5);

    if (sameList && withinWindow) return;

    _lastQueueRef = full;
    if (len <= _queueWindowLimit) {
      _queueWindowStart = 0;
      _queueWindowEnd = len;
    } else {
      _queueWindowStart = (center - _queueWindowRadius).clamp(0, len);
      _queueWindowEnd = (center + _queueWindowRadius + 1).clamp(0, len);
    }
    final slice = full.sublist(_queueWindowStart, _queueWindowEnd);
    queue.add([for (final song in slice) _itemFromSong(song, null, false)]);
  }

  void _syncMediaItem() {
    final current = player.snapshot.value.song;
    final lyricLine = _visibleLyricLine;
    final lyricOnTop = MediaNotificationSettings.lyricOnTop.value;
    final input = (current, lyricLine, lyricOnTop);
    if (input == _lastMediaInput) return;
    _lastMediaInput = input;
    final item = current == null
        ? null
        : _itemFromSong(current, lyricLine, lyricOnTop);
    final itemKey = item == null
        ? ()
        : (
            item.id,
            item.title,
            item.artist ?? '',
            item.displayTitle ?? '',
            item.displaySubtitle ?? '',
            item.artUri?.toString() ?? '',
          );
    if (itemKey == _lastMediaItemKey) return;
    _lastMediaItemKey = itemKey;
    mediaItem.add(item);
  }

  void _syncPlaybackState(PlaybackSnapshot snap, {bool force = false}) {
    final stateKey = (
      snap.song?.id,
      snap.index,
      snap.isPlaying,
      snap.queue.isEmpty,
      _queueWindowStart,
      snap.duration?.inMilliseconds ?? -1,
      _isFavorite,
      MediaNotificationSettings.showLyrics.value,
      MediaNotificationSettings.lyricOnTop.value,
      MediaNotificationSettings.showCloseAction.value,
      MediaNotificationSettings.showFavoriteAction.value,
      _supportsCustomActions,
    );
    final now = DateTime.now();
    final posMs = snap.position.inMilliseconds;
    if (!force && stateKey == _lastPlaybackStateKey) {
      final elapsedMs = now.difference(_lastReportedTime).inMilliseconds;
      final expectedMs = _lastReportedPlaying
          ? _lastReportedPositionMs + elapsedMs
          : _lastReportedPositionMs;
      if ((posMs - expectedMs).abs() < _positionDriftThresholdMs) {
        return;
      }
    }
    _lastPlaybackStateKey = stateKey;
    _lastReportedPositionMs = posMs;
    _lastReportedTime = now;
    _lastReportedPlaying = snap.isPlaying;
    playbackState.add(_stateFromSnap(snap));
  }

  void _onLyricLineChanged() {
    _currentLyricLine = LyricsService.instance.notificationLineText.value;
    _syncMediaItem();
  }

  void _onNotificationSettingsChanged() {
    if (!MediaNotificationSettings.showLyrics.value) {
      _currentLyricLine = null;
    } else {
      _currentLyricLine = LyricsService.instance.notificationLineText.value;
    }
    _syncMediaItem();
    _syncPlaybackState(player.snapshot.value, force: true);
  }

  void _refreshFavoriteState() {
    () async {
      final song = player.snapshot.value.song;
      if (song == null) {
        _updateFavorite(false);
        return;
      }
      final isFav = await PlaylistsService.instance.isSongFavorited(song.id);
      _updateFavorite(isFav);
    }();
  }

  void _updateFavorite(bool value) {
    if (_isFavorite == value) return;
    _isFavorite = value;
    _debugLog('favorite state changed: $_isFavorite');
    _syncPlaybackState(player.snapshot.value);
  }

  @override
  Future<void> skipToNext() {
    _debugLog('skipToNext action');
    return player.next();
  }

  @override
  Future<void> skipToPrevious() {
    _debugLog('skipToPrevious action');
    return player.previous();
  }

  @override
  Future<void> seek(Duration position) {
    _debugLog('seek action ${position.inMilliseconds}ms');
    return player.seek(position);
  }

  @override
  Future<void> skipToQueueItem(int index) {
    final targetIndex = _queueWindowStart + index;
    _debugLog('skipToQueueItem action index=$targetIndex');
    return player.skipToIndex(targetIndex);
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    _debugLog('customAction name=$name');
    if (name != _actionCloseApp) {
      if (name != _actionFavorite) {
        return super.customAction(name, extras);
      }
      final song = player.snapshot.value.song;
      if (song == null) return;
      if (_isFavorite) {
        _debugLog('favorite remove action song=${song.title}');
        await PlaylistsService.instance.removeSongs(
          PlaylistsService.favoritePlaylistId,
          [song.id],
        );
        _updateFavorite(false);
      } else {
        _debugLog('favorite add action song=${song.title}');
        await PlaylistsService.instance.addSongs(
          PlaylistsService.favoritePlaylistId,
          [song.id],
        );
        _updateFavorite(true);
      }
      return;
    }
    _debugLog('close action');
    await stop();
  }

  @override
  Future<void> play() {
    _debugLog('play action');
    return player.play();
  }

  @override
  Future<void> pause() {
    _debugLog('pause action');
    return player.pause();
  }

  @override
  Future<void> stop() {
    _debugLog('stop action');
    return player.stopAndClear();
  }
}
