import 'package:just_audio/just_audio.dart';

/// Abstraction over [AudioPlayer] so [PlayerService] can be driven by a faithful
/// fake in unit tests without touching platform channels.
abstract interface class PlaybackEngine {
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<Duration> get bufferedPositionStream;
  Stream<PlayerState> get playerStateStream;
  Stream<int?> get currentIndexStream;
  Stream<PlayerException> get errorStream;
  Stream<LoopMode> get loopModeStream;
  Stream<bool> get shuffleModeEnabledStream;

  bool get hasAudioSources;
  bool get playing;
  Duration get position;
  Duration? get duration;
  Duration get bufferedPosition;
  int? get currentIndex;
  ProcessingState get processingState;
  LoopMode get loopMode;
  int? get nextIndex;
  int? get previousIndex;

  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    int? initialIndex,
    Duration? initialPosition,
    bool preload = true,
    List<int> playNextIndices = const [],
  });

  /// Append-only: never prepends at index 0 so physical indices stay stable.
  Future<void> addAudioSources(List<AudioSource> sources);

  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration? position, {int? index});
  Future<void> setVolume(double volume);
  Future<void> setLoopMode(LoopMode mode);
  Future<void> setShuffleModeEnabled(bool enabled);
  Future<void> shuffle({List<int> playNextIndices = const []});
  Future<void> dispose();
}

/// Production [PlaybackEngine] backed by `just_audio`'s [AudioPlayer].
class JustAudioPlaybackEngine implements PlaybackEngine {
  final AudioPlayer _player;
  _PlayNextShuffleOrder? _shuffleOrder;
  Stream<int?> get audioSessions => _player.androidAudioSessionIdStream;

  JustAudioPlaybackEngine({AudioPlayer? player})
    : _player = player ?? AudioPlayer();

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<Duration?> get durationStream => _player.durationStream;

  @override
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;

  @override
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  @override
  Stream<int?> get currentIndexStream => _player.currentIndexStream;

  @override
  Stream<PlayerException> get errorStream => _player.errorStream;

  @override
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;

  @override
  Stream<bool> get shuffleModeEnabledStream => _player.shuffleModeEnabledStream;

  @override
  bool get hasAudioSources => _player.audioSources.isNotEmpty;

  @override
  bool get playing => _player.playing;

  @override
  Duration get position => _player.position;

  @override
  Duration? get duration => _player.duration;

  @override
  Duration get bufferedPosition => _player.bufferedPosition;

  @override
  int? get currentIndex => _player.currentIndex;

  @override
  ProcessingState get processingState => _player.processingState;

  @override
  LoopMode get loopMode => _player.loopMode;

  @override
  int? get nextIndex => _player.nextIndex;

  @override
  int? get previousIndex => _player.previousIndex;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    int? initialIndex,
    Duration? initialPosition,
    bool preload = true,
    List<int> playNextIndices = const [],
  }) {
    final order = _shuffleOrder = _PlayNextShuffleOrder()
      ..playNextIndices = playNextIndices;
    return _player.setAudioSources(
      sources,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      preload: preload,
      shuffleOrder: order,
    );
  }

  @override
  Future<void> addAudioSources(List<AudioSource> sources) =>
      _player.addAudioSources(sources);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration? position, {int? index}) =>
      _player.seek(position, index: index);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setLoopMode(LoopMode mode) => _player.setLoopMode(mode);

  @override
  Future<void> setShuffleModeEnabled(bool enabled) =>
      _player.setShuffleModeEnabled(enabled);

  @override
  Future<void> shuffle({List<int> playNextIndices = const []}) {
    _shuffleOrder?.playNextIndices = playNextIndices;
    return _player.shuffle();
  }

  @override
  Future<void> dispose() => _player.dispose();
}

class _PlayNextShuffleOrder extends DefaultShuffleOrder {
  List<int> playNextIndices = const [];

  @override
  void shuffle({int? initialIndex}) {
    super.shuffle(initialIndex: initialIndex);
    if (initialIndex == null || playNextIndices.isEmpty) return;
    final pending = playNextIndices
        .where((index) => index != initialIndex && index < indices.length)
        .toSet();
    indices.removeWhere(pending.contains);
    indices.insertAll(1, pending);
  }
}
