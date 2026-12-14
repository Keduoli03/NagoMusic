import 'package:flutter/services.dart';
import 'package:flutter_lyric/core/lyric_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/lyrics/lyricon_service.dart';
import 'package:nagomusic/app/state/song_state.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('com.lanke.nagomusic/lyricon');
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  final song = SongEntity(
    id: 'test',
    title: 'Song',
    artist: 'Artist',
    isLocal: true,
  );
  final model = LyricModel(
    lines: [
      LyricLine(
        start: const Duration(seconds: 1),
        text: 'Hello',
        translation: '你好',
        words: [
          LyricWord(text: 'Hel', start: const Duration(seconds: 1)),
          LyricWord(text: 'lo', start: const Duration(milliseconds: 1250)),
        ],
      ),
      LyricLine(start: const Duration(seconds: 2), text: 'Bye'),
    ],
  );

  test('词幕同时接收播放状态、进度、译文和绝对逐字时间', () async {
    await LyriconService.setSong(
      song,
      model,
      hideTranslation: false,
      isPlaying: true,
      positionMs: 1300,
      durationMs: 4500,
    );
    final args = calls.single.arguments as Map;
    expect(args['isPlaying'], true);
    expect(args['position'], 1300);
    expect(args['displayTranslation'], true);
    final lines = args['lyrics'] as List;
    expect(lines.first['translation'], '你好');
    expect(lines.first['words'], [
      {'text': 'Hel', 'begin': 1000, 'end': 1250},
      {'text': 'lo', 'begin': 1250, 'end': 2000},
    ]);
    expect(lines.last['end'], 4500);
  });

  test('隐藏译文、暂停跳转和清空队列', () async {
    await LyriconService.setSong(
      song,
      model,
      hideTranslation: true,
      isPlaying: false,
      positionMs: 500,
    );
    expect(calls.single.arguments['displayTranslation'], false);
    expect(calls.single.arguments['lyrics'][0]['translation'], isNull);
    await LyriconService.updatePosition(2200, seek: true);
    expect(calls.last.method, 'seekTo');
    expect(calls.last.arguments['position'], 2200);
    await LyriconService.setSong(
      null,
      null,
      hideTranslation: false,
      isPlaying: true,
      positionMs: 2200,
    );
    expect(calls.last.arguments['id'], isNull);
    expect(calls.last.arguments['lyrics'], isEmpty);
    expect(calls.last.arguments['isPlaying'], false);
    expect(calls.last.arguments['position'], 0);
  });
}
