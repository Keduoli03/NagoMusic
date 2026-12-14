import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nagomusic/app/services/player/playback_engine.dart';
import 'package:nagomusic/app/services/player/playback_queue_window.dart';
import 'package:nagomusic/app/services/player/playback_state_persistence.dart';
import 'package:nagomusic/app/services/player_service.dart';
import 'package:nagomusic/app/state/settings_state.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/pages/player/widgets/player_bottom_panel.dart';

SongEntity _song(
  String id, {
  bool isLocal = false,
  String? uri,
  int durationMs = 180000,
}) => SongEntity(
  id: id,
  title: 'Title $id',
  artist: 'Artist $id',
  uri: uri ?? (isLocal ? '/music/$id.mp3' : 'http://example.com/$id.mp3'),
  isLocal: isLocal,
  durationMs: durationMs,
);

List<SongEntity> _songs(int count, {bool isLocal = false}) => [
  for (var i = 0; i < count; i++) _song('s$i', isLocal: isLocal),
];

List<String> _sourceIds(List<AudioSource> sources) => [
  for (final s in sources) (s as UriAudioSource).tag as String,
];

class FakePlaybackEngine implements PlaybackEngine {
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _bufferedController = StreamController<Duration>.broadcast();
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _currentIndexController = StreamController<int?>.broadcast();
  final _errorController = StreamController<PlayerException>.broadcast();
  final _loopModeController = StreamController<LoopMode>.broadcast();
  final _shuffleController = StreamController<bool>.broadcast();

  final List<AudioSource> _sources = [];
  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration _position = Duration.zero;
  Duration? _duration;
  final Duration _bufferedPosition = Duration.zero;
  int? _currentIndex;
  LoopMode _loopMode = LoopMode.off;
  bool _shuffleModeEnabled = false;
  List<int> _shuffleOrder = [];

  Completer<void>? _playCompleter;
  Completer<Duration?>? _pendingSetSourcesCompleter;
  int _loadSeq = 0;

  int playCallCount = 0;
  int setAudioSourcesCallCount = 0;
  int addAudioSourcesCallCount = 0;
  int seekCallCount = 0;
  int stopCallCount = 0;
  bool stayLoadingAfterSetSources = false;
  Object? nextSetAudioSourcesError;
  Completer<void>? Function(List<AudioSource> sources)? onSetAudioSourcesGate;

  List<AudioSource> get sources => List.unmodifiable(_sources);
  bool get hasPendingLoad =>
      _pendingSetSourcesCompleter != null &&
      !_pendingSetSourcesCompleter!.isCompleted;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Stream<Duration> get bufferedPositionStream => _bufferedController.stream;

  @override
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  @override
  Stream<int?> get currentIndexStream => _currentIndexController.stream;

  @override
  Stream<PlayerException> get errorStream => _errorController.stream;

  @override
  Stream<LoopMode> get loopModeStream => _loopModeController.stream;

  @override
  Stream<bool> get shuffleModeEnabledStream => _shuffleController.stream;

  @override
  bool get hasAudioSources => _sources.isNotEmpty;

  @override
  bool get playing => _playing;

  @override
  Duration get position => _position;

  @override
  Duration? get duration => _duration;

  @override
  Duration get bufferedPosition => _bufferedPosition;

  @override
  int? get currentIndex => _currentIndex;

  @override
  ProcessingState get processingState => _processingState;

  @override
  LoopMode get loopMode => _loopMode;

  @override
  int? get nextIndex => _relativeIndex(1);

  @override
  int? get previousIndex => _relativeIndex(-1);

  int? _relativeIndex(int offset) {
    if (_sources.isEmpty || _currentIndex == null) return null;
    if (_loopMode == LoopMode.one) return _currentIndex;
    final effective = _shuffleModeEnabled
        ? _shuffleOrder
        : List.generate(_sources.length, (i) => i);
    if (effective.isEmpty) return null;
    final pos = effective.indexOf(_currentIndex!);
    if (pos < 0) return null;
    var nextPos = pos + offset;
    if (nextPos < 0 || nextPos >= effective.length) {
      if (_loopMode == LoopMode.all) {
        nextPos =
            ((nextPos % effective.length) + effective.length) %
            effective.length;
      } else {
        return null;
      }
    }
    return effective[nextPos];
  }

  void _completePendingPlay() {
    final completer = _playCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _playCompleter = null;
  }

  void _interruptPendingSetSources() {
    final pending = _pendingSetSourcesCompleter;
    if (pending != null && !pending.isCompleted) {
      _errorController.add(
        PlayerException(10000000, 'Connection aborted', _currentIndex),
      );
      pending.completeError(PlayerInterruptedException('Loading interrupted'));
    }
    _pendingSetSourcesCompleter = null;
  }

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    int? initialIndex,
    Duration? initialPosition,
    bool preload = true,
    List<int> playNextIndices = const [],
  }) async {
    setAudioSourcesCallCount++;
    _interruptPendingSetSources();
    final mySeq = ++_loadSeq;

    _sources
      ..clear()
      ..addAll(sources);
    _shuffleOrder = List.generate(_sources.length, (i) => i);
    if (_shuffleModeEnabled && _shuffleOrder.length > 1) {
      _shuffleOrder = _shuffleOrder.reversed.toList();
    }
    _currentIndex = _sources.isEmpty
        ? null
        : (initialIndex ?? 0).clamp(0, _sources.length - 1);
    _position = initialPosition ?? Duration.zero;
    _processingState = ProcessingState.loading;
    _playerStateController.add(PlayerState(_playing, _processingState));
    // Mimics just_audio broadcasting currentIndex during load before returning.
    _currentIndexController.add(_currentIndex);

    final gate = onSetAudioSourcesGate?.call(List.of(sources));
    if (gate != null && !gate.isCompleted) {
      final completer = Completer<Duration?>();
      _pendingSetSourcesCompleter = completer;
      gate.future.then(
        (_) {
          if (!completer.isCompleted) {
            completer.complete(_finishSetAudioSources(mySeq));
          }
        },
        onError: (Object e, StackTrace s) {
          if (!completer.isCompleted) {
            completer.completeError(e, s);
          }
        },
      );
      return completer.future;
    }

    return _finishSetAudioSources(mySeq);
  }

  Future<Duration?> _finishSetAudioSources(int mySeq) async {
    if (mySeq != _loadSeq) {
      throw PlayerInterruptedException('Loading interrupted');
    }
    final err = nextSetAudioSourcesError;
    if (err != null) {
      nextSetAudioSourcesError = null;
      _processingState = ProcessingState.idle;
      _playerStateController.add(PlayerState(_playing, _processingState));
      throw err;
    }
    if (!stayLoadingAfterSetSources) {
      _processingState = ProcessingState.ready;
      _duration = const Duration(minutes: 3);
      _durationController.add(_duration);
      _playerStateController.add(PlayerState(_playing, _processingState));
      _positionController.add(_position);
    }
    return _duration;
  }

  @override
  Future<void> addAudioSources(List<AudioSource> sources) async {
    addAudioSourcesCallCount++;
    final start = _sources.length;
    _sources.addAll(sources);
    for (var i = 0; i < sources.length; i++) {
      _shuffleOrder.add(start + i);
    }
  }

  @override
  Future<void> play() {
    playCallCount++;
    if (_playing) return Future<void>.value();
    _playing = true;
    _playerStateController.add(PlayerState(true, _processingState));
    // In just_audio 0.10.5, play() does not complete until paused/stopped/ended.
    final completer = Completer<void>();
    _playCompleter = completer;
    return completer.future;
  }

  @override
  Future<void> pause() async {
    if (!_playing) return;
    _playing = false;
    _playerStateController.add(PlayerState(false, _processingState));
    _completePendingPlay();
  }

  @override
  Future<void> stop() async {
    stopCallCount++;
    _loadSeq++;
    _interruptPendingSetSources();
    _playing = false;
    _processingState = ProcessingState.idle;
    _playerStateController.add(PlayerState(false, _processingState));
    _completePendingPlay();
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekCallCount++;
    // Matches just_audio 0.10.5: seek() silently returns when loading.
    if (_processingState == ProcessingState.loading) {
      return;
    }
    _position = position ?? Duration.zero;
    if (index != null && index >= 0 && index < _sources.length) {
      _currentIndex = index;
      _currentIndexController.add(_currentIndex);
    }
    _positionController.add(_position);
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    _loopMode = mode;
    _loopModeController.add(mode);
  }

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffleModeEnabled = enabled;
    _shuffleController.add(enabled);
  }

  @override
  Future<void> shuffle({List<int> playNextIndices = const []}) async {
    if (_sources.length <= 1) return;
    final current = _currentIndex;
    final rest = [
      for (var i = 0; i < _sources.length; i++)
        if (i != current && !playNextIndices.contains(i)) i,
    ].reversed.toList();
    _shuffleOrder = current == null
        ? [...playNextIndices, ...rest]
        : [current, ...playNextIndices, ...rest];
  }

  void emitAutoAdvance(int physicalIndex) {
    _currentIndex = physicalIndex;
    _position = Duration.zero;
    _currentIndexController.add(physicalIndex);
    _positionController.add(Duration.zero);
  }

  void emitPosition(Duration value) {
    _position = value;
    _positionController.add(value);
  }

  void emitError(int code, String message, int? physicalIndex) {
    // Matches just_audio switching to idle on error without clearing playing.
    _processingState = ProcessingState.idle;
    _playerStateController.add(PlayerState(_playing, ProcessingState.idle));
    _errorController.add(PlayerException(code, message, physicalIndex));
  }

  @override
  Future<void> dispose() async {
    _completePendingPlay();
    await _positionController.close();
    await _durationController.close();
    await _bufferedController.close();
    await _playerStateController.close();
    await _currentIndexController.close();
    await _errorController.close();
    await _loopModeController.close();
    await _shuffleController.close();
  }
}

PlayerService _createPlayer(
  FakePlaybackEngine engine, {
  int incrementalThreshold = 64,
  int backgroundFirstBatchSize = 16,
  int backgroundBatchSize = 128,
  Future<AudioSource> Function(SongEntity song, {bool forceRefresh})?
  sourceBuilder,
  Future<void> Function(SongEntity song)? clearRemoteCache,
}) {
  return PlayerService.forTest(
    engine: engine,
    state: AppPlayerState.forTest(),
    sourceBuilder:
        sourceBuilder ??
        (song, {forceRefresh = false}) async => AudioSource.uri(
          Uri.parse('http://127.0.0.1/stream/${song.id}'),
          tag: song.id,
        ),
    setAudioSessionActive: (_) async => true,
    initMediaNotification: () async {},
    clearRemoteCache: clearRemoteCache ?? (_) async {},
    incrementalThreshold: incrementalThreshold,
    backgroundFirstBatchSize: backgroundFirstBatchSize,
    backgroundBatchSize: backgroundBatchSize,
  );
}

Future<void> _pumpMicrotasks([int ticks = 8]) async {
  for (var i = 0; i < ticks; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppCacheSettings.onLimitChanged ??= (_) {};
    await AppLaunchPlaybackSettings.ensureLoaded();
    await AppLaunchPlaybackSettings.setAutoPlayOnAppLaunch(false);
  });

  testWidgets('播放队列在窄屏和放大字体下显示下一首的标记', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final player = _createPlayer(FakePlaybackEngine());
    addTearDown(player.dispose);

    await tester.runAsync(() async {
      await player.playQueue(_songs(3), 0);
      await player.pause();
      await player.playNext(_song('queued'));
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPlayerPlaylistSheet(context, player),
              child: const Text('打开队列'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开队列'));
    await tester.pumpAndSettle();
    expect(find.text('下一首播放 · Artist queued'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('PlaybackQueueWindow', () {
    test('全量队列映射与边界步进计算正确', () {
      final window = PlaybackQueueWindow();
      final gen = window.beginLoad(queueLength: 5);
      expect(window.isActiveFor(gen), isFalse);

      expect(
        window.commitInitialLoad(generation: gen, origin: 0, loadedCount: 5),
        isTrue,
      );
      expect(window.isActiveFor(gen), isTrue);
      expect(window.isFullQueue, isTrue);

      for (var i = 0; i < 5; i++) {
        expect(window.logicalIndexOf(i), i);
        expect(window.physicalIndexOf(i), i);
      }
      expect(window.logicalIndexOf(5), isNull);
      expect(window.physicalIndexOf(5), isNull);
      expect(PlaybackQueueWindow.stepLogicalIndex(4, 5, delta: 1), 0);
      expect(PlaybackQueueWindow.stepLogicalIndex(0, 5, delta: -1), 4);
    });

    test('旋转增量窗口回环映射与失效控制正确', () {
      final window = PlaybackQueueWindow();
      final gen = window.beginLoad(queueLength: 6);
      expect(
        window.commitInitialLoad(generation: gen, origin: 3, loadedCount: 1),
        isTrue,
      );
      expect(window.isFullQueue, isFalse);
      expect(window.logicalIndexOf(0), 3);
      expect(window.logicalIndexOf(1), isNull);
      expect(window.physicalIndexOf(3), 0);
      expect(window.physicalIndexOf(4), isNull);
      expect(window.rotatedOffsetOf(4), 1);
      expect(window.rotatedOffsetOf(2), 5);
      expect(window.logicalIndicesForRange(1, 3), [4, 5, 0]);
      expect(window.logicalIndicesForRange(4, 10), [1, 2]);

      expect(window.commitAppended(generation: gen, count: 3), isTrue);
      expect(window.loadedCount, 4);
      expect(window.logicalIndexOf(3), 0);
      expect(window.physicalIndexOf(0), 3);

      final gen2 = window.invalidate();
      expect(gen2, greaterThan(gen));
      expect(window.isActiveFor(gen), isFalse);
      expect(window.commitAppended(generation: gen, count: 1), isFalse);
      expect(
        window.commitInitialLoad(generation: gen, origin: 0, loadedCount: 1),
        isFalse,
      );
    });
  });

  group('PlayerService', () {
    test('增量队列从非零下标起播时状态不回退、playQueue 不阻塞、后台补全无重复且自动切歌映射准确', () async {
      final engine = FakePlaybackEngine();
      final player = _createPlayer(
        engine,
        incrementalThreshold: 2,
        backgroundFirstBatchSize: 2,
        backgroundBatchSize: 2,
      );
      addTearDown(player.dispose);

      final songs = _songs(6);
      await player.playQueue(songs, 3).timeout(const Duration(seconds: 1));
      await _pumpMicrotasks();

      expect(player.currentIndex.value, 3);
      expect(player.currentSong.value?.id, 's3');
      expect(player.isPlaying.value, isTrue);
      expect(player.snapshot.value.song?.id, 's3');
      expect(player.snapshot.value.index, 3);
      expect(player.snapshot.value.isPlaying, isTrue);

      expect(
        _sourceIds(engine.sources),
        equals(['s3', 's4', 's5', 's0', 's1', 's2']),
      );
      expect(player.debugWindowOrigin, 3);
      expect(player.debugLoadedCount, 6);

      engine.emitAutoAdvance(1);
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 4);
      expect(player.currentSong.value?.id, 's4');

      engine.emitAutoAdvance(3);
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 0);
      expect(player.currentSong.value?.id, 's0');
    });

    test('后台补全尚未完成时立即调用 next()：只补一首、不重复且后台跳过已加载项', () async {
      final engine = FakePlaybackEngine();
      final secondBatchGate = Completer<void>();
      final player = _createPlayer(
        engine,
        incrementalThreshold: 2,
        backgroundFirstBatchSize: 2,
        backgroundBatchSize: 3,
        sourceBuilder: (song, {forceRefresh = false}) async {
          if (song.id == 's5') {
            await secondBatchGate.future;
          }
          return AudioSource.uri(
            Uri.parse('http://127.0.0.1/stream/${song.id}'),
            tag: song.id,
          );
        },
      );
      addTearDown(player.dispose);

      final songs = _songs(6);
      await player.playQueue(songs, 3);
      // Only s3 is guaranteed loaded right as playQueue returns; s4 has not
      // even finished appending if we call next() immediately before microtasks.
      expect(player.debugLoadedCount, 1);

      await player.next();
      expect(player.currentIndex.value, 4);
      expect(player.currentSong.value?.id, 's4');
      expect(player.isPlaying.value, isTrue);

      secondBatchGate.complete();
      await _pumpMicrotasks(12);

      expect(
        _sourceIds(engine.sources),
        equals(['s3', 's4', 's5', 's0', 's1', 's2']),
      );
    });

    test('后台补全前后调用 previous() 都能正确切回上一首', () async {
      final engine = FakePlaybackEngine();
      final bgGate = Completer<void>();
      final player = _createPlayer(
        engine,
        incrementalThreshold: 2,
        backgroundFirstBatchSize: 2,
        backgroundBatchSize: 10,
        sourceBuilder: (song, {forceRefresh = false}) async {
          if (song.id == 's4') {
            await bgGate.future;
          }
          return AudioSource.uri(
            Uri.parse('http://127.0.0.1/stream/${song.id}'),
            tag: song.id,
          );
        },
      );
      addTearDown(player.dispose);

      final songs = _songs(6);
      await player.playQueue(songs, 3);
      expect(player.debugLoadedCount, 1);

      // Before background fill finishes, previous() reloads at s2 cleanly.
      await player.previous();
      bgGate.complete();
      await _pumpMicrotasks(12);

      expect(player.currentIndex.value, 2);
      expect(player.currentSong.value?.id, 's2');
      expect(
        _sourceIds(engine.sources),
        equals(['s2', 's3', 's4', 's5', 's0', 's1']),
      );

      // After background fill finishes, previous() seeks in-place to physical index 5 (s1).
      final loadsBefore = engine.setAudioSourcesCallCount;
      await player.previous();
      await _pumpMicrotasks();
      expect(engine.setAudioSourcesCallCount, loadsBefore);
      expect(player.currentIndex.value, 1);
      expect(player.currentSong.value?.id, 's1');
      expect(engine.currentIndex, 5);
    });

    test('随机播放优先消费指定曲目，自动切歌与手动下一首保持顺序', () async {
      final engine = FakePlaybackEngine();
      final player = _createPlayer(engine);
      addTearDown(player.dispose);

      final songs = _songs(4);
      await player.playQueue(songs, 0);
      await player.setPlaybackMode(PlaybackMode.shuffle);
      await player.insertNext([songs[2], songs[1]]);

      final inserted = player.queue.value.sublist(1, 3);
      expect(inserted.map((song) => song.id), ['s2', 's1']);
      expect(inserted.every(player.isQueuedToPlayNext), isTrue);
      expect(engine.nextIndex, 1);

      engine.emitAutoAdvance(engine.nextIndex!);
      await _pumpMicrotasks();
      expect(player.currentSong.value?.id, 's2');
      expect(player.isQueuedToPlayNext(inserted.first), isFalse);
      expect(engine.nextIndex, 2);

      await player.next();
      expect(player.currentSong.value?.id, 's1');
      expect(player.isQueuedToPlayNext(inserted.last), isFalse);
      expect(player.playbackMode.value, PlaybackMode.shuffle);
    });

    test('移除下一首的重复条目时保留原队列中的歌曲', () async {
      final engine = FakePlaybackEngine();
      final player = _createPlayer(engine);
      addTearDown(player.dispose);
      final songs = _songs(3);
      await player.playQueue(songs, 0);
      await player.playNext(songs.last);

      expect(player.isQueuedToPlayNext(player.queue.value[1]), isTrue);
      await player.removeFromQueue(1);
      expect(player.queue.value, songs);
      expect(player.queue.value.any(player.isQueuedToPlayNext), isFalse);
      await player.next();
      expect(player.currentSong.value?.id, 's1');
    });

    test('单曲循环模式下手动 next() 与 previous() 仍可正常切歌', () async {
      final engine = FakePlaybackEngine();
      final player = _createPlayer(engine);
      addTearDown(player.dispose);

      await player.setPlaybackMode(PlaybackMode.single);
      final songs = _songs(3);
      await player.playQueue(songs, 0);
      expect(player.playbackMode.value, PlaybackMode.single);
      expect(engine.loopMode, LoopMode.one);

      await player.next();
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 1);
      expect(player.currentSong.value?.id, 's1');

      await player.previous();
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 0);
      expect(player.currentSong.value?.id, 's0');

      await player.previous();
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 2);
      expect(player.currentSong.value?.id, 's2');
    });

    test('播放器停留在 loading 状态时调用 next() 和 skipToIndex() 不会静默失效', () async {
      final engine = FakePlaybackEngine();
      engine.stayLoadingAfterSetSources = true;
      final player = _createPlayer(engine);
      addTearDown(player.dispose);

      final songs = _songs(4);
      await player.playQueue(songs, 0);
      expect(engine.processingState, ProcessingState.loading);

      // Now let subsequent loads reach ready.
      engine.stayLoadingAfterSetSources = false;
      await player.next();
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 1);
      expect(player.currentSong.value?.id, 's1');
      expect(player.isPlaying.value, isTrue);

      engine.stayLoadingAfterSetSources = true;
      await player.playQueue(songs, 1);
      expect(engine.processingState, ProcessingState.loading);

      engine.stayLoadingAfterSetSources = false;
      await player.skipToIndex(3);
      await _pumpMicrotasks();
      expect(player.currentIndex.value, 3);
      expect(player.currentSong.value?.id, 's3');
      expect(player.isPlaying.value, isTrue);
    });

    test('快速连切歌会立即中断前一次慢加载且不会被旧失败覆盖状态', () async {
      final engine = FakePlaybackEngine();
      final slowLoadGate = Completer<void>();
      engine.onSetAudioSourcesGate = (sources) {
        if (_sourceIds(sources).first == 's0') {
          return slowLoadGate;
        }
        return null;
      };
      final player = _createPlayer(engine);
      addTearDown(player.dispose);

      final songsA = [_song('s0')];
      final songsB = [_song('s1')];

      final first = player.playQueue(songsA, 0);
      await _pumpMicrotasks(2);
      expect(engine.hasPendingLoad, isTrue);

      await player.playQueue(songsB, 0).timeout(const Duration(seconds: 1));
      await first.timeout(const Duration(seconds: 1));
      await _pumpMicrotasks();

      expect(player.currentSong.value?.id, 's1');
      expect(player.isPlaying.value, isTrue);
      expect(engine.playing, isTrue);
    });

    test('暂停/恢复播放与本地曲目报错后不会卡死在 isPlaying=true', () async {
      final engine = FakePlaybackEngine();
      final player = _createPlayer(engine);
      addTearDown(player.dispose);

      final songs = _songs(2, isLocal: true);
      await player.playQueue(songs, 0);
      expect(player.isPlaying.value, isTrue);

      await player.togglePlayPause();
      expect(player.isPlaying.value, isFalse);
      expect(engine.playing, isFalse);

      await player.togglePlayPause();
      expect(player.isPlaying.value, isTrue);
      expect(engine.playing, isTrue);

      // Local source error leaves engine.playing=true while switching to idle;
      // PlayerService must stop and clear isPlaying back to false.
      engine.emitError(1, 'File open error', 0);
      await _pumpMicrotasks();

      expect(player.isPlaying.value, isFalse);
      expect(engine.playing, isFalse);
      expect(player.snapshot.value.isPlaying, isFalse);
    });

    test('启动恢复第 3 首 42 秒保留进度、不阻塞后续持久化，且用户切歌可立即中断慢恢复', () async {
      final songs = _songs(6);
      final persistence = PlaybackStatePersistence(
        isRestoring: () => false,
        isPlaying: () => false,
        queue: () => songs,
        currentIndex: () => 3,
        mode: () => PlaybackMode.loop,
        currentSongId: () => 's3',
        positionForPersistence: () => const Duration(seconds: 42),
      );
      await persistence.persistNow();

      // Case A: autoPlayOnAppLaunch = true restores s3 at 42s and unblocks persistence.
      await AppLaunchPlaybackSettings.setAutoPlayOnAppLaunch(true);
      final engineA = FakePlaybackEngine();
      final playerA = _createPlayer(engineA, incrementalThreshold: 2);
      addTearDown(playerA.dispose);

      await playerA.runInitForTest().timeout(const Duration(seconds: 1));
      await _pumpMicrotasks();

      expect(playerA.currentIndex.value, 3);
      expect(playerA.currentSong.value?.id, 's3');
      expect(playerA.position.value, const Duration(seconds: 42));
      expect(playerA.isPlaying.value, isTrue);

      engineA.emitPosition(const Duration(seconds: 45));
      await _pumpMicrotasks();
      expect(playerA.position.value, const Duration(seconds: 45));

      // Case B: slow restore is interrupted immediately when user calls playQueue.
      await AppLaunchPlaybackSettings.setAutoPlayOnAppLaunch(false);
      final engineB = FakePlaybackEngine();
      final restoreGate = Completer<void>();
      final restoreStarted = Completer<void>();
      engineB.onSetAudioSourcesGate = (sources) {
        if (_sourceIds(sources).first == 's3') {
          if (!restoreStarted.isCompleted) restoreStarted.complete();
          return restoreGate;
        }
        return null;
      };
      final playerB = _createPlayer(engineB, incrementalThreshold: 2);
      addTearDown(playerB.dispose);

      final initFuture = playerB.runInitForTest();
      await restoreStarted.future.timeout(const Duration(seconds: 5));
      expect(engineB.hasPendingLoad, isTrue);

      await playerB
          .playQueue([_song('new0')], 0)
          .timeout(const Duration(seconds: 1));
      await initFuture.timeout(const Duration(seconds: 1));
      await _pumpMicrotasks();

      expect(playerB.currentSong.value?.id, 'new0');
      expect(playerB.position.value, Duration.zero);
      expect(playerB.isPlaying.value, isTrue);
    });

    test('启动恢复失败后按播放键会重载当前曲目而非死锁', () async {
      final songs = _songs(3);
      final persistence = PlaybackStatePersistence(
        isRestoring: () => false,
        isPlaying: () => false,
        queue: () => songs,
        currentIndex: () => 1,
        mode: () => PlaybackMode.loop,
        currentSongId: () => 's1',
        positionForPersistence: () => const Duration(seconds: 25),
      );
      await persistence.persistNow();

      // Case A: source resolution fails during restore (empty engine playlist).
      final engineA = FakePlaybackEngine();
      var failSourceOnce = true;
      final playerA = _createPlayer(
        engineA,
        sourceBuilder: (song, {forceRefresh = false}) async {
          if (failSourceOnce) {
            failSourceOnce = false;
            throw Exception('Network unavailable');
          }
          return AudioSource.uri(
            Uri.parse('http://127.0.0.1/stream/${song.id}'),
            tag: song.id,
          );
        },
      );
      addTearDown(playerA.dispose);

      await playerA.runInitForTest();
      expect(engineA.hasAudioSources, isFalse);
      expect(playerA.currentSong.value?.id, 's1');
      expect(playerA.position.value, const Duration(seconds: 25));
      expect(playerA.isPlaying.value, isFalse);

      await playerA.togglePlayPause().timeout(const Duration(seconds: 1));
      await _pumpMicrotasks();

      expect(engineA.hasAudioSources, isTrue);
      expect(playerA.currentSong.value?.id, 's1');
      expect(playerA.position.value, const Duration(seconds: 25));
      expect(playerA.isPlaying.value, isTrue);

      // Case B: engine load fails during restore (engine idle).
      final engineB = FakePlaybackEngine();
      engineB.nextSetAudioSourcesError = PlayerException(0, 'Source error', 0);
      final playerB = _createPlayer(engineB);
      addTearDown(playerB.dispose);

      await playerB.runInitForTest();
      expect(engineB.processingState, ProcessingState.idle);
      expect(playerB.isPlaying.value, isFalse);

      await playerB.togglePlayPause().timeout(const Duration(seconds: 1));
      await _pumpMicrotasks();

      expect(engineB.processingState, ProcessingState.ready);
      expect(playerB.currentSong.value?.id, 's1');
      expect(playerB.position.value, const Duration(seconds: 25));
      expect(playerB.isPlaying.value, isTrue);
    });

    test('随机模式与单曲/循环模式切换无状态闪烁，且仅有单曲装载时 next() 也能切换到其他曲目', () async {
      final engine = FakePlaybackEngine();
      final bgGate = Completer<void>();
      final player = _createPlayer(
        engine,
        incrementalThreshold: 2,
        sourceBuilder: (song, {forceRefresh = false}) async {
          if (song.id == 's1') {
            await bgGate.future;
          }
          return AudioSource.uri(
            Uri.parse('http://127.0.0.1/stream/${song.id}'),
            tag: song.id,
          );
        },
      );
      addTearDown(player.dispose);

      final seenModes = <PlaybackMode>[];
      void recordMode() => seenModes.add(player.playbackMode.value);
      player.playbackMode.addListener(recordMode);

      await player.setPlaybackMode(PlaybackMode.shuffle);
      await player.setPlaybackMode(PlaybackMode.single);
      await player.setPlaybackMode(PlaybackMode.loop);
      await player.setPlaybackMode(PlaybackMode.shuffle);
      expect(
        seenModes,
        equals([
          PlaybackMode.shuffle,
          PlaybackMode.single,
          PlaybackMode.loop,
          PlaybackMode.shuffle,
        ]),
      );

      // Start in loop mode with incremental window of 1 loaded song, then switch
      // to shuffle before background fill finishes and press next().
      await player.setPlaybackMode(PlaybackMode.loop);
      final songs = _songs(5);
      await player.playQueue(songs, 0);
      expect(player.debugLoadedCount, 1);

      await player.setPlaybackMode(PlaybackMode.shuffle);
      bgGate.complete();
      await player.next();
      await _pumpMicrotasks(12);

      expect(player.currentSong.value?.id, isNot('s0'));
      expect(player.isPlaying.value, isTrue);
    });

    test('旋转增量窗口内 skipToIndex() 正确映射物理下标并在区间外自动装载', () async {
      final engine = FakePlaybackEngine();
      final bgGate = Completer<void>();
      final player = _createPlayer(
        engine,
        incrementalThreshold: 2,
        backgroundFirstBatchSize: 2,
        backgroundBatchSize: 10,
        sourceBuilder: (song, {forceRefresh = false}) async {
          if (song.id == 's0') {
            await bgGate.future;
          }
          return AudioSource.uri(
            Uri.parse('http://127.0.0.1/stream/${song.id}'),
            tag: song.id,
          );
        },
      );
      addTearDown(player.dispose);

      final songs = _songs(6);
      await player.playQueue(songs, 3);
      await _pumpMicrotasks();
      // First batch [s4, s5] appended; s0..s2 blocked behind bgGate.
      expect(_sourceIds(engine.sources), equals(['s3', 's4', 's5']));

      // Inside loaded rotated window: logical 5 -> physical 2 without reloading.
      final loadsBefore = engine.setAudioSourcesCallCount;
      await player.skipToIndex(5);
      await _pumpMicrotasks();
      expect(engine.setAudioSourcesCallCount, loadsBefore);
      expect(player.currentIndex.value, 5);
      expect(player.currentSong.value?.id, 's5');
      expect(engine.currentIndex, 2);

      // Outside loaded window (logical 1): reloads cleanly at s1.
      bgGate.complete();
      await player.skipToIndex(1);
      await _pumpMicrotasks(12);
      expect(player.currentIndex.value, 1);
      expect(player.currentSong.value?.id, 's1');
      expect(
        _sourceIds(engine.sources),
        equals(['s1', 's2', 's3', 's4', 's5', 's0']),
      );
    });

    test('seek 与远程错误自动刷新恢复正常工作', () async {
      final engine = FakePlaybackEngine();
      var refreshed = false;
      var cleared = false;
      final player = _createPlayer(
        engine,
        sourceBuilder: (song, {forceRefresh = false}) async {
          if (forceRefresh) refreshed = true;
          return AudioSource.uri(
            Uri.parse('http://127.0.0.1/stream/${song.id}'),
            tag: song.id,
          );
        },
        clearRemoteCache: (_) async {
          cleared = true;
        },
      );
      addTearDown(player.dispose);

      final songs = _songs(3);
      await player.playQueue(songs, 1);
      await _pumpMicrotasks();

      await player.seek(const Duration(seconds: 30));
      expect(player.position.value, const Duration(seconds: 30));

      // Remote error triggers cache clear + forceRefresh reload and resumes playback.
      engine.emitError(0, 'Source error', 1);
      await _pumpMicrotasks(12);

      expect(cleared, isTrue);
      expect(refreshed, isTrue);
      expect(player.currentIndex.value, 1);
      expect(player.currentSong.value?.id, 's1');
      expect(player.position.value, const Duration(seconds: 30));
      expect(player.isPlaying.value, isTrue);
    });
  });
}
