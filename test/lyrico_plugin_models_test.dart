import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/lyrico/lyrico_plugin_models.dart';
import 'package:nagomusic/app/services/online_meta/online_metadata_service.dart';
import 'package:nagomusic/app/state/song_state.dart';

void main() {
  group('LyricoPluginManifest.parse', () {
    test('resolves @key locale strings and capabilities', () {
      final raw = jsonEncode({
        'id': 'com.qqmusic.source',
        'name': '@plugin.name',
        'versionCode': 12,
        'versionName': '1.2.0',
        'author': 'Replica0110',
        'description': '@plugin.desc',
        'apiVersion': 5,
        'minHostApiVersion': 2,
        'scriptType': 'script',
        'entry': 'source.js',
        'includeDirs': ['lib'],
        'capabilities': ['searchSongs', 'getLyrics', 'searchCovers'],
        'configFields': [
          {'key': 'quality', 'defaultValue': 'high'},
        ],
      });

      final manifest = LyricoPluginManifest.parse(
        raw,
        localeStrings: const {
          'plugin.name': 'QQ 音乐',
          'plugin.desc': '官方 QQ 音乐直连源',
        },
      );

      expect(manifest, isNotNull);
      expect(manifest!.id, 'com.qqmusic.source');
      expect(manifest.name, 'QQ 音乐');
      expect(manifest.description, '官方 QQ 音乐直连源');
      expect(manifest.versionCode, 12);
      expect(manifest.supportsSearchSongs, isTrue);
      expect(manifest.supportsGetLyrics, isTrue);
      expect(manifest.supportsSearchCovers, isTrue);
      expect(manifest.includeDirs, ['lib']);
      expect(manifest.defaultConfig['quality'], 'high');
    });

    test('returns null when id is missing', () {
      expect(LyricoPluginManifest.parse('{"name":"NoId"}'), isNull);
    });
  });

  group('LyricoSongResult.parseList', () {
    test('parses standard plugin search result list', () {
      final raw = jsonEncode([
        {
          'id': '001abc',
          'title': '稻香',
          'artist': '周杰伦',
          'album': '魔杰座',
          'duration': 223000,
          'picUrl': 'https://example.com/cover.jpg',
          'internal': {'songmid': '001abc'},
        },
        {'id': '', 'title': '无效'},
      ]);

      final songs = LyricoSongResult.parseList(
        raw,
        pluginId: 'com.qqmusic.source',
        pluginName: 'QQ 音乐',
      );

      expect(songs, hasLength(1));
      expect(songs.first.id, '001abc');
      expect(songs.first.title, '稻香');
      expect(songs.first.artist, '周杰伦');
      expect(songs.first.album, '魔杰座');
      expect(songs.first.durationMs, 223000);
      expect(songs.first.coverUrl, 'https://example.com/cover.jpg');
      expect(songs.first.internal['songmid'], '001abc');
    });
  });

  group('LyricoLyricsResult.parse', () {
    test(
      'converts compact structured word-by-word lyrics into LRC and YRC',
      () {
        final raw = jsonEncode({
          'original': [
            [
              1000,
              4000,
              [
                [1000, 2000, '对这'],
                [2000, 4000, '世界'],
              ],
            ],
          ],
          'translated': [
            [1000, 4000, 'To this world'],
          ],
        });

        final lyrics = LyricoLyricsResult.parse(raw);
        expect(lyrics, isNotNull);
        expect(lyrics!.isEmpty, isFalse);
        expect(lyrics.rawLrc, contains('[00:01.00]对这世界'));
        expect(lyrics.translatedLrc, contains('[00:01.00]To this world'));
        expect(
          lyrics.yrc,
          contains('[1000,3000](1000,1000,0)对这(2000,2000,0)世界'),
        );

        expect(
          lyrics.toLrc(includeTranslation: true),
          contains('[00:01.00]To this world'),
        );
        expect(
          lyrics.toLrc(includeTranslation: false),
          isNot(contains('To this world')),
        );
      },
    );

    test('parses plain raw LRC string response', () {
      final raw = jsonEncode({
        'lrc': '[00:00.00]Hello\n[00:05.00]World',
        'tlyric': '[00:00.00]你好\n[00:05.00]世界',
      });
      final lyrics = LyricoLyricsResult.parse(raw);
      expect(lyrics, isNotNull);
      expect(lyrics!.rawLrc, '[00:00.00]Hello\n[00:05.00]World');
      expect(lyrics.toLrc(includeTranslation: true), contains('你好'));
      expect(lyrics.toLrc(includeTranslation: false), isNot(contains('你好')));
    });
  });

  group('OnlineMetadataService.pickBest', () {
    test('prefers matching title and artist over wrong artist', () {
      final local = SongEntity(
        id: 'local_1',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        uri: '/music/qingtian.flac',
        durationMs: 269000,
        isLocal: true,
      );
      const wrong = LyricoSongResult(
        id: '1',
        pluginId: 'p1',
        pluginName: '源1',
        title: '晴天 (翻唱)',
        artist: '路人甲',
        album: '',
        durationMs: 200000,
        date: '',
        coverUrl: '',
        fields: {},
        internal: {},
      );
      const right = LyricoSongResult(
        id: '2',
        pluginId: 'p1',
        pluginName: '源1',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        durationMs: 269000,
        date: '',
        coverUrl: '',
        fields: {},
        internal: {},
      );

      final picked = OnlineMetadataService.instance.pickBest([
        wrong,
        right,
      ], local);
      expect(picked?.id, '2');
    });
  });
}
