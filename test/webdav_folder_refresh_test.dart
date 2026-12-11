import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/db/dao/song_dao.dart';
import 'package:nagomusic/app/services/webdav/webdav_music_service.dart';
import 'package:nagomusic/app/services/webdav/webdav_source_repository.dart';
import 'package:nagomusic/app/state/settings_cache_state.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/app/theme/tokens.dart';
import 'package:nagomusic/app/utils/webdav_song_id.dart';
import 'package:nagomusic/pages/source/folder_songs_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

class _FakeSongDao extends SongDao {
  final Map<String, SongEntity> store = {};

  _FakeSongDao([Iterable<SongEntity> initial = const []]) {
    for (final s in initial) {
      store[s.id] = s;
    }
  }

  @override
  Future<List<SongEntity>> fetchAll({String? sourceId}) async {
    return store.values
        .where((s) => sourceId == null || s.sourceId == sourceId)
        .toList();
  }

  @override
  Future<List<SongEntity>> fetchByIds(
    List<String> ids, {
    String? sourceId,
  }) async {
    return [
      for (final id in ids)
        if (store[id] case final song? when song.sourceId == sourceId) song,
    ];
  }

  @override
  Future<void> saveSongs(List<SongEntity> songs) async {
    if (songs.isEmpty) return;
    store.addEntries(songs.map((song) => MapEntry(song.id, song)));
    SongDao.libraryVersion.value++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('folder_songs_refresh_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tempDir.path);
  });

  tearDownAll(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppCacheSettings.onLimitChanged = (_) {};
  });

  group('FolderSongsPage refresh UI', () {
    testWidgets(
      'WebDAV folder shows refresh action and inserts newly scanned track',
      (tester) async {
        const source = WebDavSource(
          id: 'webdav_1',
          name: 'MyNAS',
          endpoint: 'https://nas.example.com:5244/dav',
          username: '',
          password: '',
          path: '/',
        );
        await WebDavSourceRepository.instance.saveSources([source]);

        final initialHref =
            'https://nas.example.com:5244/dav/Music/Book1/01.mp3';
        final fakeDao = _FakeSongDao([
          SongEntity(
            id: buildWebdavSongId(sourceId: source.id, hrefOrUri: initialHref),
            title: '01 第一章',
            artist: 'MyNAS',
            uri: initialHref,
            isLocal: false,
            sourceId: source.id,
          ),
        ]);

        var scanCalled = false;
        final service = WebDavMusicService(
          songDao: fakeDao,
          listEntriesOverride: (_, _, _) async {
            scanCalled = true;
            return [
              webdav.File(path: '/Music/Book1/01.mp3', isDir: false),
              webdav.File(path: '/Music/Book1/02_第二章.mp3', isDir: false),
            ];
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            home: FolderSongsPage(
              title: 'Book1',
              sourceId: source.id,
              folderPath: 'https://nas.example.com:5244/dav/Music/Book1',
              songDao: fakeDao,
              webDavMusicService: service,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('01 第一章'), findsOneWidget);
        expect(find.text('02_第二章'), findsNothing);
        expect(find.byIcon(AppIcons.refresh), findsOneWidget);
        expect(find.byType(RefreshIndicator), findsOneWidget);

        await tester.tap(find.byIcon(AppIcons.refresh));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(scanCalled, isTrue);
        expect(fakeDao.store.length, 2);
        expect(find.text('01 第一章'), findsOneWidget);
        expect(find.text('02_第二章'), findsOneWidget);
        expect(find.text('新增 1 首音频'), findsOneWidget);

        // Let AppToast's auto-dismiss timer finish cleanly.
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets('Local folder does not show WebDAV refresh action', (
      tester,
    ) async {
      final fakeDao = _FakeSongDao([
        const SongEntity(
          id: 'local_1',
          title: '本地歌曲',
          artist: '歌手',
          uri: '/storage/emulated/0/Music/a.mp3',
          isLocal: true,
          sourceId: 'local',
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: FolderSongsPage(
            title: 'Music',
            sourceId: 'local',
            folderPath: '/storage/emulated/0/Music',
            songDao: fakeDao,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('本地歌曲'), findsOneWidget);
      expect(find.byIcon(AppIcons.refresh), findsNothing);
      expect(find.byType(RefreshIndicator), findsNothing);
    });
  });
}
