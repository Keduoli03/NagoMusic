import 'dart:math';

/// Tracks the rotated append-only mapping between logical queue indices and
/// physical indices inside [PlaybackEngine].
///
/// Physical indices never shift once loaded because new items are only appended
/// at the tail. When a queue is loaded incrementally from `origin`, physical
/// index `p` (`0 <= p < loadedCount`) always corresponds to logical index
/// `(origin + p) % queueLength`.
class PlaybackQueueWindow {
  int _generation = 0;
  int? _activeGeneration;
  int _queueLength = 0;
  int _origin = 0;
  int _loadedCount = 0;

  int get generation => _generation;
  int? get activeGeneration => _activeGeneration;
  int get queueLength => _queueLength;
  int get origin => _origin;
  int get loadedCount => _loadedCount;

  bool get isFullQueue =>
      _activeGeneration == _generation &&
      _queueLength > 0 &&
      _loadedCount >= _queueLength;

  bool isActiveFor(int gen) =>
      _activeGeneration == gen && _generation == gen && _queueLength > 0;

  int beginLoad({required int queueLength}) {
    _generation++;
    _activeGeneration = null;
    _queueLength = queueLength < 0 ? 0 : queueLength;
    _origin = 0;
    _loadedCount = 0;
    return _generation;
  }

  int invalidate() {
    _generation++;
    _activeGeneration = null;
    _queueLength = 0;
    _origin = 0;
    _loadedCount = 0;
    return _generation;
  }

  bool commitInitialLoad({
    required int generation,
    required int origin,
    required int loadedCount,
  }) {
    if (generation != _generation || _queueLength <= 0) return false;
    _activeGeneration = generation;
    _origin = origin.clamp(0, _queueLength - 1);
    _loadedCount = loadedCount.clamp(0, _queueLength);
    return true;
  }

  bool commitAppended({required int generation, required int count}) {
    if (!isActiveFor(generation)) return false;
    if (count <= 0) return true;
    _loadedCount = (_loadedCount + count).clamp(0, _queueLength);
    return true;
  }

  int? logicalIndexOf(int physicalIndex) {
    if (_activeGeneration != _generation ||
        _queueLength <= 0 ||
        physicalIndex < 0 ||
        physicalIndex >= _loadedCount) {
      return null;
    }
    return (_origin + physicalIndex) % _queueLength;
  }

  int? physicalIndexOf(int logicalIndex) {
    final offset = rotatedOffsetOf(logicalIndex);
    if (offset == null) return null;
    return offset < _loadedCount ? offset : null;
  }

  int? rotatedOffsetOf(int logicalIndex) {
    if (_activeGeneration != _generation ||
        _queueLength <= 0 ||
        logicalIndex < 0 ||
        logicalIndex >= _queueLength) {
      return null;
    }
    return (logicalIndex - _origin + _queueLength) % _queueLength;
  }

  List<int> logicalIndicesForRange(int startOffset, int count) {
    if (_activeGeneration != _generation ||
        _queueLength <= 0 ||
        count <= 0 ||
        startOffset < 0 ||
        startOffset >= _queueLength) {
      return const [];
    }
    final endOffset = min(startOffset + count, _queueLength);
    return [
      for (var offset = startOffset; offset < endOffset; offset++)
        (_origin + offset) % _queueLength,
    ];
  }

  static int stepLogicalIndex(
    int currentIndex,
    int queueLength, {
    required int delta,
  }) {
    if (queueLength <= 0) return 0;
    return ((currentIndex + delta) % queueLength + queueLength) % queueLength;
  }
}
