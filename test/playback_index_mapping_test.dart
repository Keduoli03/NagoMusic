import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/player/playback_queue_window.dart';

void main() {
  test('physical index maps correctly as the rotated queue fills', () {
    final window = PlaybackQueueWindow();
    final generation = window.beginLoad(queueLength: 100);
    expect(
      window.commitInitialLoad(
        generation: generation,
        origin: 50,
        loadedCount: 1,
      ),
      isTrue,
    );
    expect(window.logicalIndexOf(0), 50);
    expect(window.logicalIndexOf(1), isNull);
    expect(window.physicalIndexOf(0), isNull);
    window.commitAppended(generation: generation, count: 49);
    expect(window.logicalIndexOf(49), 99);
    expect(window.physicalIndexOf(99), 49);
    window.commitAppended(generation: generation, count: 50);
    expect(window.logicalIndexOf(50), 0);
    expect(window.physicalIndexOf(0), 50);
    expect(window.logicalIndexOf(99), 49);
    expect(window.isFullQueue, isTrue);
  });
}
