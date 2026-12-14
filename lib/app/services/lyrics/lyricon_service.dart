import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lyric/core/lyric_model.dart';

import '../../state/song_state.dart';
import '../log/log.dart';

class LyriconService {
  static const MethodChannel _channel = MethodChannel(
    'com.lanke.nagomusic/lyricon',
  );

  static Future<void> _send(String method, Map<String, Object?> args) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (e, stack) {
      AppLog.instance.w('LyriconService', '$method 调用失败', e, stack);
    }
  }

  static Future<void> setPlaybackState(bool playing, int positionMs) =>
      _send('setPlaybackState', {'isPlaying': playing, 'position': positionMs});

  static Future<void> setSong(
    SongEntity? song,
    LyricModel? lyricModel, {
    required bool hideTranslation,
    required bool isPlaying,
    required int positionMs,
    int? durationMs,
  }) {
    final duration = durationMs ?? song?.durationMs ?? 0;
    final lines = song == null
        ? <LyricLine>[]
        : lyricModel?.lines ?? <LyricLine>[];
    final lyrics = <Map<String, Object?>>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final start = line.start.inMilliseconds;
      final next = i + 1 < lines.length
          ? lines[i + 1].start.inMilliseconds
          : duration;
      final end =
          line.end?.inMilliseconds ?? (next > start ? next : start + 3000);
      final words = line.words;
      lyrics.add({
        'text': line.text,
        'translation': hideTranslation ? null : line.translation,
        'begin': start,
        'end': end,
        if (words != null)
          'words': [
            for (var j = 0; j < words.length; j++)
              {
                'text': words[j].text,
                'begin': words[j].start.inMilliseconds,
                'end':
                    words[j].end?.inMilliseconds ??
                    (j + 1 < words.length
                        ? words[j + 1].start.inMilliseconds
                        : end),
              },
          ],
      });
    }
    return _send('setSong', {
      'id': song?.id,
      'name': song?.title,
      'artist': song?.artist,
      'duration': duration,
      'lyrics': lyrics,
      'displayTranslation': !hideTranslation,
      'isPlaying': song != null && isPlaying,
      'position': song == null ? 0 : positionMs,
    });
  }

  static Future<void> updatePosition(int positionMs, {required bool seek}) =>
      _send(seek ? 'seekTo' : 'updatePosition', {'position': positionMs});

  static Future<void> setServiceEnabled(bool enabled) =>
      _send('setServiceEnabled', {'enabled': enabled});
}
