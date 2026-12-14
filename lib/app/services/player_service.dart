import 'dart:async';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:media_cache/media_cache.dart';
import 'package:signals/signals.dart';

import 'bili/bili_music_service.dart';
import 'cloud_drive/cloud_drive_music_service.dart';
import 'db/dao/song_dao.dart';
import 'log/log.dart';
import 'media_notification_service.dart';
import 'player/playback_engine.dart';
import 'player/playback_queue_window.dart';
import 'player/playback_source_resolver.dart';
import 'player/playback_state_persistence.dart';
import 'player/player_sleep_timer.dart';
import 'player/song_metadata_persister.dart';
import 'stats_service.dart';
import '../state/settings_state.dart';
import '../state/song_state.dart';
export '../state/player_state.dart';
import '../state/player_state.dart';

class PlayerService with WidgetsBindingObserver {
  static final PlayerService instance = PlayerService._internal();

  final AppPlayerState _state;
  final PlaybackEngine _engine;
  Stream<int?> get audioSessions => switch (_engine) {
    JustAudioPlaybackEngine engine => engine.audioSessions,
    _ => const Stream.empty(),
  };
  final Future<AudioSource> Function(SongEntity song, {bool forceRefresh})?
  _sourceBuilderOverride;
  final Future<bool> Function(bool active)? _setAudioSessionActiveOverride;
  final Future<void> Function()? _initMediaNotificationOverride;
  final Future<void> Function(SongEntity song)? _clearRemoteCacheOverride;
  final bool _enableSideEffects;
  final bool _observeLifecycle;
  final int _incrementalThreshold;
  final int _backgroundFirstBatchSize;
  final int _backgroundBatchSize;

  final AudioCacheService _audioCache = AudioCacheService.instance;
  final SongDao _songDao = SongDao();
  final StatsService _statsService = StatsService.instance;
  final PlaybackQueueWindow _window = PlaybackQueueWindow();
  final Random _random = Random();
  final Set<SongEntity> _playNextEntries = Set.identity();

  bool isQueuedToPlayNext(SongEntity entry) => _playNextEntries.contains(entry);

  List<int> _playNextIndices(List<SongEntity> songs, int current) {
    final indices = <int>[];
    for (var i = current + 1; i < songs.length; i++) {
      if (!_playNextEntries.contains(songs[i])) break;
      indices.add(i);
    }
    return indices;
  }

  void _retainPlayNextEntries(List<SongEntity> songs, int current) {
    if (_playNextEntries.isEmpty) return;
    final pending = _playNextIndices(songs, current);
    _playNextEntries.retainAll(pending.map((index) => songs[index]));
  }

  AudioSession? _audioSession;

  ValueNotifier<Duration> get position => _state.position;
  ValueNotifier<Duration?> get duration => _state.duration;
  ValueNotifier<Duration> get bufferedPosition => _state.bufferedPosition;
  ValueNotifier<bool> get isPlaying => _state.isPlaying;
  ValueNotifier<List<SongEntity>> get queue => _state.queue;
  ValueNotifier<int> get currentIndex => _state.currentIndex;
  ValueNotifier<SongEntity?> get currentSong => _state.currentSong;
  ValueNotifier<PlaybackSnapshot> get snapshot => _state.snapshot;
  ValueNotifier<PlaybackMode> get playbackMode => _state.playbackMode;
  ValueNotifier<String?> get sleepTimerDisplayText =>
      _state.sleepTimerDisplayText;
  ValueNotifier<bool> get sleepUntilSongEnd => _state.sleepUntilSongEnd;

  Signal<Duration> get positionSignal => _state.positionSignal;
  Signal<Duration?> get durationSignal => _state.durationSignal;
  Signal<Duration> get bufferedPositionSignal => _state.bufferedPositionSignal;
  Signal<bool> get isPlayingSignal => _state.isPlayingSignal;
  Signal<List<SongEntity>> get queueSignal => _state.queueSignal;
  Signal<int> get currentIndexSignal => _state.currentIndexSignal;
  Signal<SongEntity?> get currentSongSignal => _state.currentSongSignal;
  Signal<PlaybackSnapshot> get snapshotSignal => _state.snapshotSignal;
  Signal<PlaybackMode> get playbackModeSignal => _state.playbackModeSignal;
  Signal<String?> get sleepTimerDisplayTextSignal =>
      _state.sleepTimerDisplayTextSignal;
  Signal<bool> get sleepUntilSongEndSignal => _state.sleepUntilSongEndSignal;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _bufferSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<PlayerException>? _errorSub;
  StreamSubscription<LoopMode>? _loopModeSub;
  StreamSubscription<bool>? _shuffleSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;

  late final PlayerSleepTimer _sleepTimer = PlayerSleepTimer(
    onExpire: _pausePlayback,
    sleepUntilSongEnd: _state.sleepUntilSongEnd,
    sleepTimerDisplayText: _state.sleepTimerDisplayText,
  );
  late final SongMetadataPersister _metadataPersister = SongMetadataPersister(
    resolveRawUri: _sourceResolver.resolveWebdavRawUri,
    headersFor: _sourceResolver.headersFromSong,
    onSongPersisted: _handleSongPersisted,
    isCurrentSong: (id) => currentSong.value?.id == id,
  );
  late final PlaybackSourceResolver _sourceResolver = PlaybackSourceResolver();
  late final PlaybackStatePersistence _playbackPersistence =
      PlaybackStatePersistence(
        isRestoring: () => _restoringState,
        isPlaying: () => isPlaying.value,
        queue: () => queue.value,
        currentIndex: () => currentIndex.value,
        mode: () => playbackMode.value,
        currentSongId: () => currentSong.value?.id,
        positionForPersistence: _positionForPersistence,
      );

  Timer? _backgroundAudioKeepAliveTimer;
  PlaybackRestoreState? _restoreSession;
  bool _restoringState = false;
  bool _userCancelledRestore = false;
  bool _playbackModeExplicitlySet = false;
  bool _applyingPlaybackMode = false;
  bool _isSeeking = false;
  bool get isSeeking => _isSeeking;
  Duration? _seekTarget;
  bool _audioInterrupted = false;
  bool _wasPlayingBeforeInterruption = false;
  int _seekSeq = 0;
  int _switchSeq = 0;
  DateTime? _lastSnapshotEmit;
  Timer? _snapshotTimer;
  int _prefetchTriggeredIndex = -1;
  bool _recoveringCurrentSource = false;
  Future<void> _appendChain = Future<void>.value();

  bool get hasLoadedAudioSource => _engine.hasAudioSources;

  static const String _logTag = 'PlayerService';

  void _debugLog(String message) => AppLog.instance.d(_logTag, message);

  PlayerService._internal()
    : _state = AppPlayerState.instance,
      _engine = JustAudioPlaybackEngine(),
      _sourceBuilderOverride = null,
      _setAudioSessionActiveOverride = null,
      _initMediaNotificationOverride = null,
      _clearRemoteCacheOverride = null,
      _enableSideEffects = true,
      _observeLifecycle = true,
      _incrementalThreshold = 64,
      _backgroundFirstBatchSize = 16,
      _backgroundBatchSize = 128 {
    WidgetsBinding.instance.addObserver(this);
    _bindEngineStreams();
    unawaited(_init());
  }

  PlayerService._test({
    required PlaybackEngine engine,
    required AppPlayerState state,
    required Future<AudioSource> Function(SongEntity song, {bool forceRefresh})?
    sourceBuilder,
    required Future<bool> Function(bool active)? setAudioSessionActive,
    required Future<void> Function()? initMediaNotification,
    required Future<void> Function(SongEntity song)? clearRemoteCache,
    required bool enableSideEffects,
    required bool observeLifecycle,
    required bool autoInit,
    required int incrementalThreshold,
    required int backgroundFirstBatchSize,
    required int backgroundBatchSize,
  }) : _engine = engine,
       _state = state,
       _sourceBuilderOverride = sourceBuilder,
       _setAudioSessionActiveOverride = setAudioSessionActive,
       _initMediaNotificationOverride = initMediaNotification,
       _clearRemoteCacheOverride = clearRemoteCache,
       _enableSideEffects = enableSideEffects,
       _observeLifecycle = observeLifecycle,
       _incrementalThreshold = incrementalThreshold,
       _backgroundFirstBatchSize = backgroundFirstBatchSize,
       _backgroundBatchSize = backgroundBatchSize {
    if (_observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
    }
    _bindEngineStreams();
    if (autoInit) {
      unawaited(_init());
    }
  }

  @visibleForTesting
  factory PlayerService.forTest({
    required PlaybackEngine engine,
    AppPlayerState? state,
    Future<AudioSource> Function(SongEntity song, {bool forceRefresh})?
    sourceBuilder,
    Future<bool> Function(bool active)? setAudioSessionActive,
    Future<void> Function()? initMediaNotification,
    Future<void> Function(SongEntity song)? clearRemoteCache,
    bool enableSideEffects = false,
    bool observeLifecycle = false,
    bool autoInit = false,
    int incrementalThreshold = 64,
    int backgroundFirstBatchSize = 16,
    int backgroundBatchSize = 128,
  }) {
    return PlayerService._test(
      engine: engine,
      // ignore: invalid_use_of_visible_for_testing_member
      state: state ?? AppPlayerState.forTest(),
      sourceBuilder: sourceBuilder,
      setAudioSessionActive: setAudioSessionActive,
      initMediaNotification: initMediaNotification,
      clearRemoteCache: clearRemoteCache,
      enableSideEffects: enableSideEffects,
      observeLifecycle: observeLifecycle,
      autoInit: autoInit,
      incrementalThreshold: incrementalThreshold,
      backgroundFirstBatchSize: backgroundFirstBatchSize,
      backgroundBatchSize: backgroundBatchSize,
    );
  }

  @visibleForTesting
  Future<void> runInitForTest() => _init();

  @visibleForTesting
  int get debugLoadedCount => _window.loadedCount;

  @visibleForTesting
  int get debugWindowOrigin => _window.origin;

  void _bindEngineStreams() {
    _positionSub = _engine.positionStream.listen((value) {
      if (!_window.isActiveFor(_window.generation)) return;
      if (_isSeeking) {
        // End the seek freeze early once the player reports a position near the
        // requested target, instead of blanking the progress bar for a fixed
        // delay after every seek.
        final target = _seekTarget;
        if (target != null && (value - target).inMilliseconds.abs() <= 600) {
          _isSeeking = false;
          _seekTarget = null;
        } else {
          return;
        }
      }
      if (_shouldIgnoreZeroPosition(value)) {
        return;
      }
      position.value = value;
      if (_enableSideEffects) {
        _maybePrefetchByRemaining(value);
      }
      _emitSnapshot();
    });

    _durationSub = _engine.durationStream.listen((value) {
      if (!_window.isActiveFor(_window.generation)) return;
      final song = currentSong.value;
      duration.value =
          value ??
          (song?.durationMs != null
              ? Duration(milliseconds: song!.durationMs!)
              : null);
      final ms = value?.inMilliseconds ?? 0;
      if (_enableSideEffects && song != null && ms > 0) {
        _metadataPersister.persistPlaybackDuration(song, ms);
      }
      _emitSnapshot(force: true);
    });

    _bufferSub = _engine.bufferedPositionStream.listen((value) {
      if (!_window.isActiveFor(_window.generation)) return;
      bufferedPosition.value = value;
      _emitSnapshot(force: true);
    });

    _stateSub = _engine.playerStateStream.listen((state) {
      final wasPlaying = isPlaying.value;
      final effectivePlaying =
          state.playing &&
          state.processingState != ProcessingState.completed &&
          queue.value.isNotEmpty;
      isPlaying.value = effectivePlaying;
      _emitSnapshot(force: true);
      if (wasPlaying && !effectivePlaying) {
        _playbackPersistence.schedule(immediate: true);
      }
    });

    _errorSub = _engine.errorStream.listen((error) {
      unawaited(_handlePlayerError(error));
    });

    _indexSub = _engine.currentIndexStream.listen((physicalIdx) {
      if (physicalIdx == null) return;
      if (!_window.isActiveFor(_window.generation)) return;
      final idx = _window.logicalIndexOf(physicalIdx);
      if (idx == null) return;
      final list = queue.value;
      if (idx < 0 || idx >= list.length) return;
      _onLogicalIndexActive(list, idx);
    });

    _loopModeSub = _engine.loopModeStream.listen((loopMode) {
      if (_applyingPlaybackMode) return;
      if (playbackMode.value == PlaybackMode.shuffle) return;
      playbackMode.value = loopMode == LoopMode.one
          ? PlaybackMode.single
          : PlaybackMode.loop;
      _playbackPersistence.schedule();
    });

    _shuffleSub = _engine.shuffleModeEnabledStream.listen((enabled) {
      if (_applyingPlaybackMode) return;
      if (enabled) {
        playbackMode.value = PlaybackMode.shuffle;
      } else {
        final loopMode = _engine.loopMode;
        playbackMode.value = loopMode == LoopMode.one
            ? PlaybackMode.single
            : PlaybackMode.loop;
      }
      _playbackPersistence.schedule();
    });
  }

  void _onLogicalIndexActive(List<SongEntity> list, int idx) {
    final song = list[idx];
    final previousSongId = currentSong.value?.id;
    final songChanged = previousSongId != song.id;
    if (idx != currentIndex.value) _retainPlayNextEntries(list, idx);
    currentIndex.value = idx;
    if (songChanged) {
      _prefetchTriggeredIndex = -1;
      currentSong.value = song;
      final restoredPosition = _restoreSessionForSong(song)?.position;
      position.value = restoredPosition ?? Duration.zero;
      bufferedPosition.value = Duration.zero;
      duration.value = song.durationMs != null
          ? Duration(milliseconds: song.durationMs!)
          : null;
    }
    // 还是同一首歌时**不要**重新赋值 currentSong。
    //
    // just_audio 在播放/暂停切换时也会重新发射 currentIndexStream，而
    // 队列里的那个实例往往比 currentSong 更「旧」—— 封面是播放开始后才异步
    // 下载并回填到 currentSong 的，队列元素没跟着更新。一旦覆盖回去，
    // ArtworkWidget 看到 localCoverPath 变了会清空重载（露出占位块）、
    // LyricsService 判定换歌会清空歌词、播放页背景的取色也会重置成主题色，
    // 紧接着 hydrate 又把它补回来 —— 表现就是暂停时整页闪一下。
    if (_enableSideEffects) {
      _metadataPersister.maybeProbe(song);
      _metadataPersister.scheduleDeferredProbe(song);
      _hydrateAndSetCurrentSong(song);
      _sourceResolver.warmupPlaybackSources(
        song,
        nextSong: _nextSongForIndex(list, idx),
      );
      // 下一首的音频字节从这首一开始播就下载，而不是等到只剩 30 秒才动手
      // （见 _maybePrefetchByRemaining）。原来的窗口在短歌、慢网络、大文件
      // 上根本不够用——后台下载还没写完最终文件，切歌那一刻 proxy 发现文件
      // 不完整，只能重新对源服务器发起一次网络请求，跟完全没预取一样得等。
      // 现在给足整首歌的时长去下，慢网络也大概率能在切歌前下完。
      // startBackgroundDownload 内部按 uri+headers 去重，跟后面 30 秒那次
      // 重复触发不会重复下载。
      _prefetchUpcoming();
    }
    _emitSnapshot(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _stopBackgroundAudioKeepAlive();
      if (isPlaying.value) {
        unawaited(_ensureAudiblePlayback());
      }
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _syncPositionFromPlayer();
      _playbackPersistence.persistNow();
      if (_enableSideEffects) {
        _statsService.flush();
      }
      if (isPlaying.value) {
        _startBackgroundAudioKeepAlive();
      }
      return;
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _syncPositionFromPlayer();
      _playbackPersistence.persistNow();
      if (_enableSideEffects) {
        _statsService.flush();
      }
    }
  }

  Future<void> _hydrateAndSetCurrentSong(SongEntity song) async {
    if (!_enableSideEffects || song.isLocal) return;
    try {
      final cachedList = await _songDao.fetchByIds([song.id]);
      if (cachedList.isNotEmpty) {
        final cached = cachedList.first;
        if (cached.localCoverPath != null &&
            cached.localCoverPath != song.localCoverPath) {
          final updated = song.copyWith(localCoverPath: cached.localCoverPath);
          if (currentSong.value?.id == song.id) {
            currentSong.value = updated;
          }
          // 队列里的那一项也要换掉，否则它会一直是没有封面的旧实例，
          // 下一次 currentIndexStream 发射时又把 currentSong 打回去。
          final list = queue.value;
          final index = list.indexWhere((item) => item.id == song.id);
          if (index >= 0 &&
              list[index].localCoverPath != updated.localCoverPath) {
            final next = [...list];
            next[index] = _replaceQueueEntry(list[index], updated);
            queue.value = List<SongEntity>.unmodifiable(next);
          }
          _sourceResolver.warmupPlaybackSources(
            updated,
            nextSong: _nextSongForIndex(queue.value, currentIndex.value),
          );
          _emitSnapshot();
        }
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '恢复播放列表元数据失败', e, s);
    }
  }

  Future<void> _init() async {
    _restoringState = true;
    _playbackPersistence.cancelTimer();
    _debugLog('init start');
    try {
      await AppPlaybackVolumeSettings.ensureLoaded();
      await WebDavPlaybackSettings.ensureLoaded();
      await AppCacheSettings.ensureLoaded();
      await AppLaunchPlaybackSettings.ensureLoaded();
      try {
        final session = await AudioSession.instance;
        _audioSession = session;
        await session.configure(const AudioSessionConfiguration.music());
        _interruptionSub = session.interruptionEventStream.listen(
          _handleAudioInterruption,
        );
        _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
          unawaited(_pausePlayback());
        });
      } catch (e, s) {
        AppLog.instance.w(_logTag, '初始化 AudioSession 失败', e, s);
      }

      if (!_playbackModeExplicitlySet) {
        await _applyPlaybackMode(PlaybackMode.loop);
        if (!_playbackModeExplicitlySet) {
          playbackMode.value = PlaybackMode.loop;
        }
      }

      if (_enableSideEffects) {
        AppPlaybackVolumeSettings.volume.addListener(_handleAppVolumeChanged);
        await _applyAppVolume(AppPlaybackVolumeSettings.volume.value);
      }

      if (!_userCancelledRestore && _window.generation == 0) {
        await _restorePlaybackState();
      }
    } finally {
      _restoringState = false;
    }
    _emitSnapshot(force: true);
    _debugLog('init completed');
  }

  void _handleAppVolumeChanged() {
    unawaited(_applyAppVolume(AppPlaybackVolumeSettings.volume.value));
  }

  Future<void> _applyAppVolume(double value) async {
    try {
      await _engine.setVolume(value.clamp(0, 1).toDouble());
    } catch (e, s) {
      AppLog.instance.w(_logTag, '设置音量失败 value=$value', e, s);
    }
  }

  Future<void> playQueue(List<SongEntity> songs, int startIndex) async {
    await _clearRestoreSession(abortLoad: true);
    final playable = songs
        .where((s) => (s.uri ?? '').trim().isNotEmpty)
        .toList();
    if (playable.isEmpty) return;
    _playNextEntries.clear();
    final targetId = startIndex >= 0 && startIndex < songs.length
        ? songs[startIndex].id
        : null;
    var actualIndex = targetId == null
        ? 0
        : playable.indexWhere((s) => s.id == targetId);
    if (actualIndex < 0) actualIndex = 0;
    _debugLog(
      'playQueue size=${playable.length} startIndex=$startIndex actualIndex=$actualIndex song=${playable[actualIndex].title}',
    );
    await _loadQueueInternal(playable, actualIndex, autoPlay: true);
  }

  void _maybePrefetchByRemaining(Duration positionValue) {
    if (!WebDavPlaybackSettings.prefetchEnabled.value) return;
    final total = duration.value;
    if (total == null || total.inMilliseconds <= 0) return;
    final remaining = total - positionValue;
    if (remaining.inSeconds > 30) return;
    final idx = currentIndex.value;
    if (idx < 0 || idx == _prefetchTriggeredIndex) return;
    _prefetchTriggeredIndex = idx;
    _prefetchUpcoming();
  }

  Future<void> _prefetchUpcoming() async {
    if (!_enableSideEffects || !WebDavPlaybackSettings.prefetchEnabled.value) {
      return;
    }
    final list = queue.value;
    final startIndex = currentIndex.value;
    if (startIndex < 0 || list.isEmpty) return;
    final nextIndex = startIndex + 1;
    if (nextIndex < 0 || nextIndex >= list.length) return;
    final song = list[nextIndex];
    final raw = (song.uri ?? '').trim();
    if (song.isLocal || !raw.startsWith('http')) return;
    _debugLog('prefetch upcoming index=$nextIndex song=${song.title}');
    final headers = _sourceResolver.headersFromSong(song);
    final cached = await _audioCache.getCompleteCachedFile(
      uri: raw,
      headers: headers,
    );
    if (cached != null) return;
    if (WebDavPlaybackSettings.segmentedEnabled.value) {
      _audioCache.startBackgroundDownloadSegmented(
        uri: raw,
        headers: headers,
        maxConcurrentSegments: WebDavPlaybackSettings.segmentConcurrency.value,
      );
    } else {
      _audioCache.startBackgroundDownload(uri: raw, headers: headers);
    }
  }

  Future<void> removeSongsById(
    List<String> ids, {
    bool playNextIfCurrentRemoved = true,
  }) async {
    if (ids.isEmpty) return;
    final toRemove = ids.toSet();
    final songs = queue.value;
    await _removeQueueEntries(
      songs,
      (index) => toRemove.contains(songs[index].id),
      playNextIfCurrentRemoved: playNextIfCurrentRemoved,
    );
  }

  Future<void> _removeQueueEntries(
    List<SongEntity> songs,
    bool Function(int) shouldRemove, {
    bool playNextIfCurrentRemoved = true,
  }) async {
    final current = currentIndex.value;
    final removedCurrent = current >= 0 && shouldRemove(current);
    final remaining = <SongEntity>[];
    var nextIndex = 0;
    for (var i = 0; i < songs.length; i++) {
      if (shouldRemove(i)) continue;
      if (i < current) nextIndex++;
      remaining.add(songs[i]);
    }
    if (remaining.length == songs.length) return;
    if (remaining.isEmpty || (removedCurrent && !playNextIfCurrentRemoved)) {
      await stopAndClear();
      return;
    }
    await _reloadQueue(
      remaining,
      nextIndex,
      play: removedCurrent || isPlaying.value,
      initialPosition: removedCurrent ? Duration.zero : position.value,
    );
  }

  Future<void> stopAndClear() async {
    _debugLog('stopAndClear');
    await _clearRestoreSession(abortLoad: true);
    _window.invalidate();
    _stopBackgroundAudioKeepAlive();
    try {
      await _engine.stop();
    } catch (_) {}
    await _setAudioSessionActive(false);
    _isSeeking = false;
    _seekTarget = null;
    isPlaying.value = false;
    position.value = Duration.zero;
    duration.value = null;
    bufferedPosition.value = Duration.zero;
    _playNextEntries.clear();
    queue.value = const [];
    currentIndex.value = -1;
    currentSong.value = null;
    _emitSnapshot(force: true);
    await _playbackPersistence.clear();
  }

  Future<void> _reloadQueue(
    List<SongEntity> songs,
    int startIndex, {
    required bool play,
    Duration? initialPosition,
  }) async {
    await _clearRestoreSession(abortLoad: true);
    final playable = songs
        .where((s) => (s.uri ?? '').trim().isNotEmpty)
        .toList();
    if (playable.isEmpty) {
      await stopAndClear();
      return;
    }
    final actualIndex = startIndex.clamp(0, playable.length - 1);
    final ok = await _loadQueueInternal(
      playable,
      actualIndex,
      initialPosition: initialPosition,
      autoPlay: play,
    );
    if (!ok && !_window.isActiveFor(_window.generation)) {
      AppLog.instance.e(_logTag, '_reloadQueue 装载音源失败');
    }
  }

  bool _isRecoverableRemoteSong(SongEntity song) {
    if (BiliMusicService.isBiliSong(song)) return true;
    if (CloudDriveMusicService.isCloudDriveSong(song)) return true;
    final storedUri = (song.uri ?? '').trim();
    return !song.isLocal && storedUri.startsWith('http');
  }

  bool _isLoadInterruption(Object error) {
    if (error is PlayerInterruptedException) return true;
    if (error is PlayerException && error.code == 10000000) return true;
    final msg = error.toString();
    return msg.contains('Loading interrupted') ||
        msg.contains('Connection aborted');
  }

  bool _shouldRetryRemoteLoad(SongEntity song, Object error) {
    if (!_isRecoverableRemoteSong(song)) return false;
    if (error is PlayerException && error.code != 10000000) {
      return true;
    }
    final msg = error.toString();
    return msg.contains('404') ||
        msg.contains('InvalidResponseCodeException') ||
        msg.contains('Source error');
  }

  Future<void> _clearRemoteCacheForSong(SongEntity song) async {
    final override = _clearRemoteCacheOverride;
    if (override != null) {
      await override(song);
      return;
    }
    final storedUri = (song.uri ?? '').trim();
    if (!BiliMusicService.isBiliSong(song) &&
        !CloudDriveMusicService.isCloudDriveSong(song) &&
        !song.isLocal &&
        storedUri.startsWith('http')) {
      final rawUri = await _sourceResolver.resolveWebdavRawUri(song, storedUri);
      final headers = _sourceResolver.headersFromSong(song);
      await _audioCache.removeCachedFiles(uri: rawUri, headers: headers);
      await TagProbeService.instance.removeRemoteProbeCache(
        uri: rawUri,
        headers: headers,
      );
    }
    _sourceResolver.invalidateResolvedSource(song);
  }

  Future<void> _handlePlayerError(PlayerException error) async {
    if (error.code == 10000000 ||
        (error.message?.contains('Connection aborted') ?? false)) {
      return;
    }
    if (_recoveringCurrentSource) return;
    if (!_window.isActiveFor(_window.generation)) return;

    final list = queue.value;
    if (list.isEmpty) {
      isPlaying.value = false;
      _emitSnapshot(force: true);
      return;
    }

    final int failedIndex;
    if (error.index != null) {
      final mapped = _window.logicalIndexOf(error.index!);
      if (mapped == null) {
        AppLog.instance.w(_logTag, '播放器报错但物理下标不在当前窗口内: $error');
        return;
      }
      failedIndex = mapped;
    } else {
      failedIndex = currentIndex.value;
    }
    if (failedIndex < 0 || failedIndex >= list.length) {
      AppLog.instance.w(_logTag, '播放器报错但没有有效的队列下标: $error');
      return;
    }

    final failedSong = list[failedIndex];
    if (!_isRecoverableRemoteSong(failedSong)) {
      AppLog.instance.w(_logTag, '本地音源播放出错，不做在线重定向恢复: $error');
      try {
        await _engine.stop();
      } catch (_) {}
      isPlaying.value = false;
      _emitSnapshot(force: true);
      return;
    }

    _recoveringCurrentSource = true;
    final expectedGen = _window.generation;
    final wasPlaying = isPlaying.value || _engine.playing;
    final seekPos = failedIndex == currentIndex.value
        ? position.value
        : Duration.zero;
    try {
      _debugLog(
        'recover current source index=$failedIndex song=${failedSong.title} error=${error.message}',
      );
      await _clearRemoteCacheForSong(failedSong);
      if (expectedGen != _window.generation) return;
      final ok = await _loadQueueInternal(
        list,
        failedIndex,
        initialPosition: seekPos,
        autoPlay: wasPlaying,
        forceRefreshSongId: failedSong.id,
        applyLogicalQueue: true,
      );
      if (!ok && expectedGen == _window.generation) {
        try {
          await _engine.stop();
        } catch (_) {}
        isPlaying.value = false;
        _emitSnapshot(force: true);
      }
    } catch (e, s) {
      AppLog.instance.e(_logTag, '当前音源恢复失败', e, s);
      if (expectedGen == _window.generation) {
        try {
          await _engine.stop();
        } catch (_) {}
        isPlaying.value = false;
        _emitSnapshot(force: true);
      }
    } finally {
      _recoveringCurrentSource = false;
    }
  }

  Future<void> togglePlayPause() async {
    if (_engine.playing || isPlaying.value) {
      await _pausePlayback();
    } else {
      await _startPlayback();
    }
  }

  Future<void> play() async {
    await _startPlayback();
  }

  Future<void> pause() async {
    await _pausePlayback();
  }

  Future<void> next() => _stepLogicalTrack(delta: 1);

  Future<void> previous() => _stepLogicalTrack(delta: -1);

  Future<void> _stepLogicalTrack({required int delta}) async {
    await _clearRestoreSession(abortLoad: true);
    final list = queue.value;
    if (list.isEmpty) return;

    final current = currentIndex.value.clamp(0, list.length - 1);
    final int targetLogical;
    if (delta > 0 &&
        current + 1 < list.length &&
        _playNextEntries.contains(list[current + 1])) {
      targetLogical = current + 1;
    } else if (list.length == 1) {
      targetLogical = 0;
    } else if (playbackMode.value == PlaybackMode.shuffle) {
      int? candidate;
      if (_window.isActiveFor(_window.generation) && _window.loadedCount > 1) {
        final engineNeighbor = delta > 0
            ? _engine.nextIndex
            : _engine.previousIndex;
        if (engineNeighbor != null) {
          final mapped = _window.logicalIndexOf(engineNeighbor);
          if (mapped != null && mapped != current) {
            candidate = mapped;
          }
        }
      }
      targetLogical = candidate ?? _pickRandomOtherIndex(list.length, current);
    } else {
      targetLogical = PlaybackQueueWindow.stepLogicalIndex(
        current,
        list.length,
        delta: delta,
      );
    }

    await _switchToLogicalIndex(list, targetLogical, autoPlay: true);
  }

  int _pickRandomOtherIndex(int length, int current) {
    if (length <= 1) return 0;
    final pick = _random.nextInt(length - 1);
    return pick >= current ? pick + 1 : pick;
  }

  Future<void> seek(Duration position) async {
    final session = _restoreSession;
    await _clearRestoreSession(
      abortLoad: session != null && !session.sourcePrepared,
    );
    final list = queue.value;
    if (list.isEmpty) return;

    if (!_window.isActiveFor(_window.generation) ||
        !_engine.hasAudioSources ||
        _engine.processingState == ProcessingState.idle ||
        _engine.processingState == ProcessingState.loading) {
      final idx = currentIndex.value.clamp(0, list.length - 1);
      await _loadQueueInternal(
        list,
        idx,
        initialPosition: position,
        autoPlay: isPlaying.value || _engine.playing,
        applyLogicalQueue: false,
      );
      await _playbackPersistence.persistNow();
      return;
    }

    _seekSeq++;
    final currentSeq = _seekSeq;
    _isSeeking = true;
    _seekTarget = position;
    this.position.value = position;
    _emitSnapshot(force: true);
    try {
      await _engine.seek(position);
      // Bounded settle: returns as soon as the position listener observes a
      // near-target position (usually well under 100ms), capped at 600ms so a
      // misbehaving backend can't freeze the bar indefinitely.
      final start = DateTime.now();
      while (currentSeq == _seekSeq &&
          _isSeeking &&
          DateTime.now().difference(start).inMilliseconds < 600) {
        await Future.delayed(const Duration(milliseconds: 32));
      }
    } finally {
      if (currentSeq == _seekSeq) {
        _isSeeking = false;
        _seekTarget = null;
        // Force one last update from the player to ensure sync
        _syncPositionFromPlayer();
        _emitSnapshot(force: true);
        await _playbackPersistence.persistNow();
      }
    }
  }

  Future<void> skipToIndex(int index) async {
    await _clearRestoreSession(abortLoad: true);
    final list = queue.value;
    if (index < 0 || index >= list.length) return;
    await _switchToLogicalIndex(list, index, autoPlay: true);
  }

  Future<void> _switchToLogicalIndex(
    List<SongEntity> list,
    int targetLogical, {
    required bool autoPlay,
  }) async {
    if (list.isEmpty) return;
    final safeTarget = targetLogical.clamp(0, list.length - 1);
    final mySeq = ++_switchSeq;
    final generation = _window.generation;

    final canSeekInPlace =
        _window.isActiveFor(generation) &&
        _engine.hasAudioSources &&
        _engine.processingState != ProcessingState.loading &&
        _engine.processingState != ProcessingState.idle;

    if (canSeekInPlace) {
      var physical = _window.physicalIndexOf(safeTarget);
      if (physical == null &&
          _window.rotatedOffsetOf(safeTarget) == _window.loadedCount) {
        _applyCurrentLogicalSelection(
          list,
          safeTarget,
          forceResetPosition: true,
        );
        physical = await _ensureNextLogicalLoaded(list, safeTarget, generation);
        if (_switchSeq != mySeq || !_window.isActiveFor(generation)) {
          return;
        }
      }

      if (physical != null &&
          _engine.hasAudioSources &&
          _engine.processingState != ProcessingState.loading &&
          _engine.processingState != ProcessingState.idle) {
        _applyCurrentLogicalSelection(
          list,
          safeTarget,
          forceResetPosition: true,
        );
        final currentSeekSeq = ++_seekSeq;
        _isSeeking = true;
        _seekTarget = Duration.zero;
        try {
          await _engine.seek(Duration.zero, index: physical);
        } finally {
          if (currentSeekSeq == _seekSeq) {
            _isSeeking = false;
            _seekTarget = null;
          }
        }
        if (_switchSeq != mySeq || !_window.isActiveFor(generation)) {
          return;
        }
        if (autoPlay && !_engine.playing) {
          await _startPlayback(expectedGeneration: generation);
        }
        return;
      }
    }

    await _loadQueueInternal(list, safeTarget, autoPlay: autoPlay);
  }

  Future<void> playNext(SongEntity song) => insertNext([song]);

  Future<void> insertNext(List<SongEntity> songs) async {
    final toInsert = songs
        .where((s) => (s.uri ?? '').trim().isNotEmpty)
        .map((s) => s.copyWith())
        .toList();
    if (toInsert.isEmpty) return;
    await _clearRestoreSession(abortLoad: true);

    final oldQueue = queue.value;
    final idx = currentIndex.value;
    final current = currentSong.value;
    if (oldQueue.isEmpty || current == null || idx < 0) {
      await playQueue(toInsert, 0);
      return;
    }

    final insertAt = (idx + 1).clamp(0, oldQueue.length);
    final nextQueue = List<SongEntity>.from(oldQueue);
    nextQueue.insertAll(insertAt, toInsert);
    _playNextEntries.addAll(toInsert);
    await _loadQueueInternal(
      nextQueue,
      idx,
      autoPlay: isPlaying.value || _engine.playing,
      initialPosition: position.value,
    );
  }

  Future<void> cyclePlaybackMode() async {
    final current = playbackMode.value;
    final next = switch (current) {
      PlaybackMode.shuffle => PlaybackMode.loop,
      PlaybackMode.loop => PlaybackMode.single,
      PlaybackMode.single => PlaybackMode.shuffle,
    };

    await setPlaybackMode(next);
  }

  Future<void> setPlaybackMode(PlaybackMode mode) async {
    _playbackModeExplicitlySet = true;
    playbackMode.value = mode;
    await _applyPlaybackMode(mode);
    _playbackPersistence.schedule();
  }

  bool get isSleepTimerActive => _sleepTimer.isActive;

  Duration? get sleepRemaining => _sleepTimer.remaining;

  void setSleepTimer(Duration duration) {
    _sleepTimer.start(duration, untilSongEnd: false);
  }

  void setSleepTimerToSongEnd() {
    final d = duration.value;
    if (d == null || d <= Duration.zero) {
      cancelSleepTimer();
      return;
    }
    final remaining = d - position.value;
    if (remaining <= Duration.zero) {
      cancelSleepTimer();
      unawaited(_pausePlayback());
      return;
    }
    _sleepTimer.start(remaining, untilSongEnd: true);
  }

  void cancelSleepTimer() {
    _sleepTimer.cancel();
  }

  Future<void> clearQueue() async {
    await stopAndClear();
  }

  Future<void> removeFromQueue(int index) async {
    final list = queue.value;
    if (index < 0 || index >= list.length) return;
    await _removeQueueEntries(list, (i) => i == index);
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    final oldQueue = List<SongEntity>.from(queue.value);
    if (oldQueue.isEmpty) return;
    if (oldIndex < 0 || oldIndex >= oldQueue.length) return;
    if (newIndex < 0 || newIndex > oldQueue.length) return;
    var targetIndex = newIndex;
    if (targetIndex > oldIndex) targetIndex -= 1;
    if (targetIndex == oldIndex) return;

    final activeIndex = currentIndex.value;
    final wasPlaying = isPlaying.value;
    final pos = position.value;

    final item = oldQueue.removeAt(oldIndex);
    oldQueue.insert(targetIndex, item);

    final startIndex = switch (activeIndex) {
      _ when activeIndex == oldIndex => targetIndex,
      _ when oldIndex < activeIndex && targetIndex >= activeIndex =>
        activeIndex - 1,
      _ when oldIndex > activeIndex && targetIndex <= activeIndex =>
        activeIndex + 1,
      _ => activeIndex,
    };

    await _reloadQueue(
      oldQueue,
      startIndex,
      play: wasPlaying,
      initialPosition: pos,
    );
  }

  void _emitSnapshot({bool force = false}) {
    if (force) {
      _snapshotTimer?.cancel();
      _snapshotTimer = null;
      _applySnapshot();
      return;
    }

    final now = DateTime.now();
    final last = _lastSnapshotEmit;

    // If enough time has passed, emit immediately
    if (last == null ||
        now.difference(last) >= const Duration(milliseconds: 250)) {
      _snapshotTimer?.cancel();
      _snapshotTimer = null;
      _applySnapshot();
      return;
    }

    // If a timer is already scheduled, do nothing (it will fire at the correct time)
    if (_snapshotTimer != null && _snapshotTimer!.isActive) {
      return;
    }

    final delay = const Duration(milliseconds: 250) - now.difference(last);
    _snapshotTimer = Timer(delay, _applySnapshot);
  }

  void _applySnapshot() {
    _lastSnapshotEmit = DateTime.now();
    final nextSnapshot = PlaybackSnapshot(
      song: currentSong.value,
      queue: queue.value,
      index: currentIndex.value,
      isPlaying: isPlaying.value,
      position: position.value,
      duration: duration.value,
      bufferedPosition: bufferedPosition.value,
    );
    snapshot.value = nextSnapshot;
    if (_enableSideEffects) {
      _statsService.onSnapshot(nextSnapshot);
    }
    _playbackPersistence.schedule();
  }

  Future<void> _restorePlaybackState() async {
    final session = await _playbackPersistence.read();
    if (session == null) return;
    if (_userCancelledRestore || _window.generation > 0) return;
    _debugLog('restorePlaybackState queue=${session.queue.length}');

    final shouldAutoPlayOnLaunch =
        AppLaunchPlaybackSettings.autoPlayOnAppLaunch.value;
    _restorePlaybackUiState(session);
    session.preparation = _prepareRestoredAudioSource(session);
    await session.preparation;
    if (session.isCancelled || _userCancelledRestore) return;

    if (shouldAutoPlayOnLaunch) {
      try {
        _debugLog('restorePlaybackState autoPlay');
        await _startPlayback();
        return;
      } catch (e, s) {
        AppLog.instance.e(_logTag, '启动自动续播失败', e, s);
      }
    }

    try {
      await _setAudioSessionActive(false);
    } catch (_) {}
  }

  void _restorePlaybackUiState(PlaybackRestoreState session) {
    _restoreSession = session;
    _applyLogicalQueue(
      session.queue,
      session.index,
      initialPosition: session.position,
    );
    playbackMode.value = session.mode;
    position.value = session.position;
    bufferedPosition.value = Duration.zero;
    final song = session.currentSong;
    duration.value = song.durationMs != null
        ? Duration(milliseconds: song.durationMs!)
        : null;
    isPlaying.value = false;
    _emitSnapshot(force: true);
  }

  Future<void> _prepareRestoredAudioSource(PlaybackRestoreState session) async {
    final generation = _window.beginLoad(queueLength: session.queue.length);
    try {
      bool isCancelled() => session.isCancelled || _userCancelledRestore;
      final committed = await _loadInitialSources(
        session.queue,
        session.index,
        generation: generation,
        incremental:
            session.mode != PlaybackMode.shuffle &&
            session.queue.length > _incrementalThreshold,
        initialPosition: session.position,
        isCancelled: isCancelled,
      );
      if (!committed || isCancelled() || generation != _window.generation) {
        return;
      }

      final engineDuration = _engine.duration;
      if (engineDuration != null) {
        duration.value = engineDuration;
      }
      bufferedPosition.value = _engine.bufferedPosition;

      if (session.position > Duration.zero) {
        await _seekRestoredPosition(session.position);
      }
      if (session.isCancelled ||
          _userCancelledRestore ||
          generation != _window.generation) {
        return;
      }

      await _applyPlaybackMode(session.mode);
      if (session.isCancelled ||
          _userCancelledRestore ||
          generation != _window.generation) {
        return;
      }

      session
        ..sourcePrepared = true
        ..seekApplied = true;
      position.value = session.position;
      _emitSnapshot(force: true);

      if (!_window.isFullQueue) {
        unawaited(_fillQueueInBackground(session.queue, generation));
      }
    } catch (e, s) {
      if (session.isCancelled ||
          _userCancelledRestore ||
          generation != _window.generation ||
          _isLoadInterruption(e)) {
        return;
      }
      AppLog.instance.e(_logTag, '恢复播放进度失败', e, s);
      if (generation == _window.generation) {
        _window.invalidate();
        try {
          await _engine.stop();
        } catch (_) {}
      }
      session.prepareFailed = true;
    }
  }

  Future<void> _startPlayback({int? expectedGeneration}) async {
    _debugLog('startPlayback song=${currentSong.value?.title ?? 'none'}');
    if (queue.value.isEmpty) return;
    if (expectedGeneration != null &&
        expectedGeneration != _window.generation) {
      return;
    }

    try {
      if (_initMediaNotificationOverride != null) {
        await _initMediaNotificationOverride();
      } else {
        await MediaNotificationService.init(force: true);
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '初始化媒体通知失败，继续播放', e, s);
    }

    await _ensureRestoredPlaybackReady();
    if (expectedGeneration != null &&
        expectedGeneration != _window.generation) {
      return;
    }
    if (queue.value.isEmpty) return;

    if (!_engine.hasAudioSources ||
        !_window.isActiveFor(_window.generation) ||
        _engine.processingState == ProcessingState.idle) {
      final list = queue.value;
      final idx = currentIndex.value.clamp(0, list.length - 1);
      final targetPos = position.value > Duration.zero ? position.value : null;
      final recovered = await _loadQueueInternal(
        list,
        idx,
        initialPosition: targetPos,
        autoPlay: false,
        applyLogicalQueue: false,
      );
      if (!recovered || !_window.isActiveFor(_window.generation)) {
        return;
      }
      final session = _restoreSession;
      if (session != null && session.prepareFailed) {
        _restoreSession = null;
      }
    }

    final playGen = _window.generation;
    final active = await _setAudioSessionActive(true);
    if (!active) {
      AppLog.instance.w(_logTag, '激活音频会话失败，取消起播');
      if (playGen == _window.generation) {
        isPlaying.value = false;
        _emitSnapshot(force: true);
      }
      return;
    }
    if ((expectedGeneration != null &&
            expectedGeneration != _window.generation) ||
        playGen != _window.generation) {
      return;
    }

    _triggerEnginePlay(playGen);
    _completeRestoreSessionIfReady();
    _startBackgroundAudioKeepAliveIfNeeded();
  }

  void _triggerEnginePlay(int generation) {
    if (!_window.isActiveFor(generation)) return;
    isPlaying.value = true;
    _emitSnapshot(force: true);
    unawaited(
      _engine.play().catchError((Object e, StackTrace s) {
        if (generation != _window.generation || _isLoadInterruption(e)) {
          return;
        }
        AppLog.instance.e(_logTag, '播放器起播失败', e, s);
        if (generation == _window.generation) {
          isPlaying.value = false;
          _emitSnapshot(force: true);
        }
      }),
    );
  }

  Future<void> _pausePlayback() async {
    _debugLog('pausePlayback song=${currentSong.value?.title ?? 'none'}');
    _stopBackgroundAudioKeepAlive();
    try {
      await _engine.pause();
    } catch (e, s) {
      AppLog.instance.w(_logTag, '暂停播放失败', e, s);
    }
    _syncPositionFromPlayer(
      allowZeroOverride: !(_restoreSession?.protectPosition ?? false),
    );
    isPlaying.value = false;
    _emitSnapshot(force: true);
    await _playbackPersistence.persistNow();
    await _setAudioSessionActive(false);
  }

  void _handleAudioInterruption(AudioInterruptionEvent event) {
    _debugLog(
      'audio interruption begin=${event.begin} type=${event.type.name}',
    );
    if (event.begin) {
      _audioInterrupted = true;
      _wasPlayingBeforeInterruption = isPlaying.value;
      return;
    }
    final shouldResume = _audioInterrupted && _wasPlayingBeforeInterruption;
    _audioInterrupted = false;
    _wasPlayingBeforeInterruption = false;
    if (shouldResume) {
      unawaited(_resumeAfterAudioInterruption());
    }
  }

  Future<void> _resumeAfterAudioInterruption() async {
    try {
      final active = await _setAudioSessionActive(true);
      if (!active) return;
      if (!_engine.playing && currentSong.value != null) {
        _triggerEnginePlay(_window.generation);
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '音频中断后恢复播放失败', e, s);
    }
  }

  void _startBackgroundAudioKeepAliveIfNeeded() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden) {
      _startBackgroundAudioKeepAlive();
    }
  }

  void _startBackgroundAudioKeepAlive() {
    if (_backgroundAudioKeepAliveTimer?.isActive ?? false) return;
    _backgroundAudioKeepAliveTimer = Timer.periodic(
      const Duration(seconds: 25),
      (_) {
        if (!isPlaying.value) {
          _stopBackgroundAudioKeepAlive();
          return;
        }
        unawaited(_setAudioSessionActive(true));
      },
    );
  }

  void _stopBackgroundAudioKeepAlive() {
    _backgroundAudioKeepAliveTimer?.cancel();
    _backgroundAudioKeepAliveTimer = null;
  }

  Future<void> _ensureAudiblePlayback() async {
    if (!isPlaying.value || currentSong.value == null) return;
    try {
      await _setAudioSessionActive(true);
      final processing = _engine.processingState;
      if (processing == ProcessingState.idle ||
          !_engine.hasAudioSources ||
          !_window.isActiveFor(_window.generation)) {
        final list = queue.value;
        final idx = currentIndex.value;
        if (list.isNotEmpty && idx >= 0 && idx < list.length) {
          await _loadQueueInternal(
            list,
            idx,
            initialPosition: position.value,
            autoPlay: true,
            applyLogicalQueue: false,
          );
          return;
        }
      }
      if (!_engine.playing) {
        _triggerEnginePlay(_window.generation);
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '恢复前台有声播放失败', e, s);
    }
  }

  Future<void> _ensureRestoredPlaybackReady() async {
    final session = _restoreSession;
    if (session == null || session.prepareFailed || session.isCancelled) return;
    final preparing = session.preparation;
    if (preparing != null) {
      await preparing;
    }
    if (session.isCancelled || session.prepareFailed || session.seekApplied) {
      return;
    }
    await _seekRestoredPosition(session.position);
    session.seekApplied = true;
  }

  Future<void> _seekRestoredPosition(Duration restored) async {
    _isSeeking = true;
    position.value = restored;
    _emitSnapshot(force: true);
    try {
      await _engine.seek(restored);
    } finally {
      _isSeeking = false;
      if (_engine.position > Duration.zero) {
        position.value = _engine.position;
      } else {
        position.value = restored;
      }
      _emitSnapshot(force: true);
    }
  }

  void _completeRestoreSessionIfReady() {
    final session = _restoreSession;
    if (session == null) return;
    if (!session.seekApplied) return;
    _restoreSession = null;
  }

  Future<void> _clearRestoreSession({bool abortLoad = true}) async {
    _userCancelledRestore = true;
    final session = _restoreSession;
    if (session == null) return;
    if (abortLoad && !session.sourcePrepared) {
      _window.invalidate();
      try {
        await _engine.stop();
      } catch (_) {}
    }
    await session.cancel();
    if (identical(_restoreSession, session)) _restoreSession = null;
  }

  Future<bool> _setAudioSessionActive(bool active) async {
    final override = _setAudioSessionActiveOverride;
    if (override != null) {
      return override(active);
    }
    try {
      final session = _audioSession ?? await AudioSession.instance;
      _audioSession = session;
      _debugLog('audioSession setActive($active)');
      return await session.setActive(active);
    } catch (e, s) {
      AppLog.instance.w(_logTag, 'audioSession setActive($active) 失败', e, s);
      return !active;
    }
  }

  Future<void> _applyPlaybackMode(PlaybackMode mode) async {
    _applyingPlaybackMode = true;
    try {
      if (mode == PlaybackMode.shuffle) {
        await _engine.setLoopMode(LoopMode.all);
        if (_playNextEntries.isNotEmpty &&
            _window.loadedCount < queue.value.length) {
          await _loadQueueInternal(
            queue.value,
            currentIndex.value,
            initialPosition: position.value,
            autoPlay: isPlaying.value || _engine.playing,
            applyLogicalQueue: false,
          );
          return;
        }
        await _engine.setShuffleModeEnabled(true);
        await _engine.shuffle(
          playNextIndices: [
            for (final index in _playNextIndices(
              queue.value,
              currentIndex.value,
            ))
              ?_window.physicalIndexOf(index),
          ],
        );
        return;
      }
      await _engine.setLoopMode(
        mode == PlaybackMode.single ? LoopMode.one : LoopMode.all,
      );
      await _engine.setShuffleModeEnabled(false);
    } finally {
      _applyingPlaybackMode = false;
    }
  }

  bool _shouldIgnoreZeroPosition(Duration value) {
    final session = _restoreSession;
    return session != null &&
        session.protectPosition &&
        value == Duration.zero &&
        position.value > Duration.zero;
  }

  PlaybackRestoreState? _restoreSessionForSong(SongEntity song) {
    final session = _restoreSession;
    if (session == null) return null;
    if (session.songId != song.id) return null;
    return session;
  }

  void _syncPositionFromPlayer({bool allowZeroOverride = true}) {
    if (_isSeeking) return;
    final playerPosition = _engine.position;
    if (playerPosition < Duration.zero) return;
    if (!allowZeroOverride &&
        playerPosition == Duration.zero &&
        position.value > Duration.zero) {
      return;
    }
    position.value = playerPosition;
  }

  Duration _positionForPersistence() {
    final session = _restoreSession;
    if (session != null && session.protectPosition) {
      if (_engine.position > Duration.zero) return _engine.position;
      return session.position;
    }
    return position.value;
  }

  SongEntity? _nextSongForIndex(List<SongEntity> list, int index) {
    final nextIndex = index + 1;
    if (nextIndex < 0 || nextIndex >= list.length) return null;
    return list[nextIndex];
  }

  void _applyLogicalQueue(
    List<SongEntity> songs,
    int currentQueueIndex, {
    Duration? initialPosition,
  }) {
    queue.value = List<SongEntity>.unmodifiable(songs);
    if (songs.isEmpty) {
      currentIndex.value = -1;
      currentSong.value = null;
      position.value = Duration.zero;
      bufferedPosition.value = Duration.zero;
      duration.value = null;
      _emitSnapshot(force: true);
      return;
    }
    final safeIndex = currentQueueIndex.clamp(0, songs.length - 1);
    _applyCurrentLogicalSelection(
      songs,
      safeIndex,
      initialPosition: initialPosition,
      forceResetPosition: true,
    );
  }

  void _applyCurrentLogicalSelection(
    List<SongEntity> songs,
    int safeIndex, {
    Duration? initialPosition,
    bool forceResetPosition = false,
  }) {
    _retainPlayNextEntries(songs, safeIndex);
    final targetSong = songs[safeIndex];
    final songChanged = currentSong.value?.id != targetSong.id;
    if (songChanged || forceResetPosition) {
      position.value = initialPosition ?? Duration.zero;
      bufferedPosition.value = Duration.zero;
      if (songChanged || duration.value == null) {
        duration.value = targetSong.durationMs == null
            ? null
            : Duration(milliseconds: targetSong.durationMs!);
      }
    }
    currentIndex.value = safeIndex;
    if (songChanged) {
      currentSong.value = targetSong;
    }
    _prefetchTriggeredIndex = -1;
    if (_enableSideEffects) {
      _metadataPersister.maybeProbe(targetSong);
      _metadataPersister.scheduleDeferredProbe(targetSong);
      _hydrateAndSetCurrentSong(targetSong);
    }
    _emitSnapshot(force: true);
  }

  Future<AudioSource> _buildSourceForSong(
    SongEntity song, {
    bool forceRefresh = false,
  }) {
    final override = _sourceBuilderOverride;
    if (override != null) {
      return override(song, forceRefresh: forceRefresh);
    }
    return _sourceResolver.sourceForSong(song, forceRefresh: forceRefresh);
  }

  Future<List<AudioSource>?> _buildSourceList(
    List<SongEntity> songs, {
    String? forceRefreshSongId,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() ?? false) return null;
    final stopwatch = Stopwatch()..start();
    final sources = List<AudioSource?>.filled(songs.length, null);
    const batchSize = 24;
    for (var offset = 0; offset < songs.length; offset += batchSize) {
      if (isCancelled?.call() ?? false) return null;
      final end = (offset + batchSize).clamp(0, songs.length);
      await Future.wait([
        for (var i = offset; i < end; i++)
          _buildSourceForSong(
            songs[i],
            forceRefresh:
                forceRefreshSongId != null && songs[i].id == forceRefreshSongId,
          ).then((source) => sources[i] = source),
      ]);
    }
    if (isCancelled?.call() ?? false) return null;
    if (stopwatch.elapsedMilliseconds > 500) {
      _debugLog(
        'Resolved ${songs.length} playback sources in ${stopwatch.elapsedMilliseconds}ms',
      );
    }
    return sources.cast<AudioSource>();
  }

  Future<bool> _loadInitialSources(
    List<SongEntity> songs,
    int index, {
    required int generation,
    required bool incremental,
    Duration? initialPosition,
    String? forceRefreshSongId,
    bool Function()? isCancelled,
  }) async {
    bool cancelled() =>
        generation != _window.generation || (isCancelled?.call() ?? false);
    if (cancelled()) return false;
    final song = songs[index];
    final sources = incremental
        ? [
            await _buildSourceForSong(
              song,
              forceRefresh: song.id == forceRefreshSongId,
            ),
          ]
        : await _buildSourceList(
            songs,
            forceRefreshSongId: forceRefreshSongId,
            isCancelled: cancelled,
          );
    if (sources == null || cancelled()) return false;
    await _engine.setAudioSources(
      sources,
      initialIndex: incremental ? 0 : index,
      initialPosition: initialPosition,
      preload: true,
      playNextIndices: incremental ? const [] : _playNextIndices(songs, index),
    );
    if (cancelled()) return false;
    return _window.commitInitialLoad(
      generation: generation,
      origin: incremental ? index : 0,
      loadedCount: sources.length,
    );
  }

  Future<bool> _loadQueueInternal(
    List<SongEntity> playable,
    int actualIndex, {
    Duration? initialPosition,
    bool autoPlay = true,
    String? forceRefreshSongId,
    bool applyLogicalQueue = true,
  }) async {
    if (playable.isEmpty) {
      await stopAndClear();
      return false;
    }
    final safeIndex = actualIndex.clamp(0, playable.length - 1);
    final generation = _window.beginLoad(queueLength: playable.length);

    if (applyLogicalQueue) {
      _applyLogicalQueue(playable, safeIndex, initialPosition: initialPosition);
    }

    final isIncremental =
        playbackMode.value != PlaybackMode.shuffle &&
        playable.length > _incrementalThreshold;

    Future<bool> loadOnce({bool forceRefreshCurrent = false}) =>
        _loadInitialSources(
          playable,
          safeIndex,
          generation: generation,
          incremental: isIncremental,
          initialPosition: initialPosition,
          forceRefreshSongId: forceRefreshCurrent
              ? playable[safeIndex].id
              : forceRefreshSongId,
        );

    var loaded = false;
    try {
      loaded = await loadOnce();
    } catch (e, s) {
      if (generation != _window.generation || _isLoadInterruption(e)) {
        return false;
      }
      AppLog.instance.w(_logTag, '装载音源失败，准备检查是否重试', e, s);
      final current = playable[safeIndex];
      if (_shouldRetryRemoteLoad(current, e)) {
        try {
          await _engine.stop();
        } catch (_) {}
        if (generation != _window.generation) return false;
        await _clearRemoteCacheForSong(current);
        if (generation != _window.generation) return false;
        try {
          loaded = await loadOnce(forceRefreshCurrent: true);
        } catch (e2, s2) {
          if (generation != _window.generation || _isLoadInterruption(e2)) {
            return false;
          }
          AppLog.instance.e(_logTag, '装载音源重试仍失败', e2, s2);
          loaded = false;
        }
      }
    }

    if (generation != _window.generation) {
      return false;
    }

    if (!loaded) {
      final failedGen = _window.invalidate();
      try {
        await _engine.stop();
      } catch (_) {}
      if (_window.generation == failedGen) {
        isPlaying.value = false;
        _emitSnapshot(force: true);
      }
      return false;
    }

    final engineDuration = _engine.duration;
    if (engineDuration != null) {
      duration.value = engineDuration;
    }
    bufferedPosition.value = _engine.bufferedPosition;

    if (playbackMode.value == PlaybackMode.shuffle) {
      _applyingPlaybackMode = true;
      try {
        await _engine.setShuffleModeEnabled(true);
        await _engine.shuffle(
          playNextIndices: _playNextIndices(playable, safeIndex),
        );
      } finally {
        _applyingPlaybackMode = false;
      }
    }

    if (generation != _window.generation) return false;

    if (_enableSideEffects) {
      final song = playable[safeIndex];
      _sourceResolver.warmupPlaybackSources(
        song,
        nextSong: _nextSongForIndex(playable, safeIndex),
      );
      unawaited(_prefetchUpcoming());
    }

    if (!_window.isFullQueue) {
      unawaited(_fillQueueInBackground(playable, generation));
    }

    if (autoPlay) {
      await _startPlayback(expectedGeneration: generation);
    } else if (_engine.playing) {
      await _pausePlayback();
    }

    return true;
  }

  Future<T> _serializeAppend<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _appendChain = _appendChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  Future<void> _fillQueueInBackground(
    List<SongEntity> playable,
    int generation,
  ) async {
    try {
      while (_window.isActiveFor(generation) && !_window.isFullQueue) {
        final startOffset = _window.loadedCount;
        final batchSize = startOffset == 1
            ? _backgroundFirstBatchSize
            : _backgroundBatchSize;
        final indices = _window.logicalIndicesForRange(startOffset, batchSize);
        if (indices.isEmpty) break;

        final batchSongs = [for (final idx in indices) playable[idx]];
        final built = await _buildSourceList(
          batchSongs,
          isCancelled: () => !_window.isActiveFor(generation),
        );
        if (built == null || !_window.isActiveFor(generation)) return;

        await _serializeAppend(() async {
          if (!_window.isActiveFor(generation)) return;
          final actualLoaded = _window.loadedCount;
          final skip = actualLoaded - startOffset;
          if (skip >= built.length) return;
          final toAdd = skip > 0 ? built.sublist(skip) : built;
          if (toAdd.isEmpty) return;
          await _engine.addAudioSources(toAdd);
          if (!_window.isActiveFor(generation)) return;
          _window.commitAppended(generation: generation, count: toAdd.length);
        });
      }
    } catch (e, s) {
      // 后台补全失败不影响正在播的这首——真播到还没补上的那首时，
      // _switchToLogicalIndex / _handlePlayerError 会兜底重建。
      AppLog.instance.w(_logTag, '后台补全播放队列失败', e, s);
    }
  }

  Future<int?> _ensureNextLogicalLoaded(
    List<SongEntity> list,
    int targetLogical,
    int generation,
  ) async {
    if (!_window.isActiveFor(generation)) return null;
    final existing = _window.physicalIndexOf(targetLogical);
    if (existing != null) return existing;
    if (_window.rotatedOffsetOf(targetLogical) != _window.loadedCount) {
      return null;
    }

    try {
      final source = await _buildSourceForSong(list[targetLogical]);
      return await _serializeAppend<int?>(() async {
        if (!_window.isActiveFor(generation)) return null;
        final alreadyLoaded = _window.physicalIndexOf(targetLogical);
        if (alreadyLoaded != null) return alreadyLoaded;
        if (_window.rotatedOffsetOf(targetLogical) != _window.loadedCount) {
          return null;
        }
        await _engine.addAudioSources([source]);
        if (!_window.isActiveFor(generation)) return null;
        _window.commitAppended(generation: generation, count: 1);
        return _window.physicalIndexOf(targetLogical);
      });
    } catch (e, s) {
      AppLog.instance.w(_logTag, '按需补齐下标 $targetLogical 失败', e, s);
      return null;
    }
  }

  /// 曲目回写（[SongMetadataPersister] 写完 DB 后）的联动：更新内存里的队列和
  /// currentSong、预热下一首、发快照。原本在 `_persistSongUpdate` 里，抽出后
  /// 由持有者这边负责 —— 队列 / currentSong 的归属没变。
  void _handleSongPersisted(SongEntity next) {
    final list = queue.value;
    final idx = list.indexWhere((e) => e.id == next.id);
    if (idx >= 0) {
      final updatedQueue = [...list];
      updatedQueue[idx] = _replaceQueueEntry(list[idx], next);
      queue.value = List<SongEntity>.unmodifiable(updatedQueue);
    }

    final current = currentSong.value;
    if (current != null && current.id == next.id) {
      currentSong.value = next;
      if (_enableSideEffects) {
        _sourceResolver.warmupPlaybackSources(
          next,
          nextSong: _nextSongForIndex(queue.value, currentIndex.value),
        );
      }
      _emitSnapshot(force: true);
    }
  }

  SongEntity _replaceQueueEntry(SongEntity entry, SongEntity updated) {
    final replacement = updated.copyWith();
    if (_playNextEntries.remove(entry)) _playNextEntries.add(replacement);
    return replacement;
  }

  /// 外部（在线匹配、标签编辑等不经过 [SongMetadataPersister] 的写路径）改完
  /// 一首歌后，用这个把变化同步进播放器的内存状态。
  ///
  /// 各个列表页的「在线匹配」入口各自维护自己的本地列表，但没有一个会去碰
  /// `currentSong`/`queue`——歌单页、歌曲页、文件夹页各刷各的，唯独播放器这份
  /// 没人管。碰巧改的是正在播的这首时，DB 和封面文件都已经落盘，播放器内存里
  /// 的 [SongEntity] 却还是旧的：迷你播放条、通知栏、状态栏歌词全部读的是这份
  /// 旧实例，退出播放页重进也一样——因为播放页本身也是照着 currentSong 画的。
  ///
  /// 逻辑和 [_handleSongPersisted] 完全一致（同一份队列/currentSong 由持有者
  /// 维护的规则），只是入口从「探测器回调」换成「任意外部调用方」。
  void refreshSongMetadata(SongEntity next) => _handleSongPersisted(next);

  Future<void> dispose() async {
    if (_observeLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
    }
    if (_enableSideEffects) {
      AppPlaybackVolumeSettings.volume.removeListener(_handleAppVolumeChanged);
    }
    cancelSleepTimer();
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    _playbackPersistence.cancelTimer();
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _bufferSub?.cancel();
    await _stateSub?.cancel();
    await _indexSub?.cancel();
    await _errorSub?.cancel();
    await _loopModeSub?.cancel();
    await _shuffleSub?.cancel();
    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    _stopBackgroundAudioKeepAlive();
    await _setAudioSessionActive(false);
    await _engine.dispose();
  }
}
