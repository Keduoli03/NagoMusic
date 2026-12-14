import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/db/dao/song_dao.dart';
import 'package:nagomusic/app/services/local_music_service.dart';
import 'package:nagomusic/app/services/webdav/webdav_music_service.dart';
import 'package:nagomusic/app/services/webdav/webdav_source_repository.dart';
import 'package:nagomusic/app/state/settings_cache_state.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/app/theme/tokens.dart';
import 'package:nagomusic/app/utils/webdav_song_id.dart';
import 'package:nagomusic/pages/library/folders_page.dart';
import 'package:nagomusic/pages/source/folder_browser_page.dart';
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
  Future<List<SongEntity>> fetchAllCached() => fetchAll();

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
  Future<int> upsertSongs(List<SongEntity> songs) async {
    final before = store.length;
    await saveSongs(songs);
    return store.length - before;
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

  for (final source in ['local', 'webdav']) {
    testWidgets('音源入口 $source 空列表、短列表下拉与顶栏刷新', (tester) async {
      final dao = _FakeSongDao();
      var calls = 0;
      final gate = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          theme: source == 'local' ? ThemeData.light() : ThemeData.dark(),
          home: FolderBrowserPage(
            sourceId: source,
            sourceName: source,
            blockedKey: 'blocked_$source',
            emptyText: '暂无文件夹',
            songDao: dao,
            onRefresh: () async {
              calls++;
              if (calls == 2) await gate.future;
              await dao.saveSongs([
                SongEntity(
                  id: '$calls',
                  title: 'track',
                  artist: '',
                  uri: '/Music/Book/$calls.mp3',
                  isLocal: source == 'local',
                  sourceId: source,
                ),
              ]);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('暂无文件夹'), findsOneWidget);
      await tester.drag(find.byType(RefreshIndicator), const Offset(0, 360));
      await tester.pumpAndSettle();
      expect(find.text('1 首歌曲'), findsOneWidget);
      await tester.drag(find.byType(RefreshIndicator), const Offset(0, 360));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('Book'), findsOneWidget);
      await tester.tap(find.byTooltip('正在刷新音源'));
      expect(calls, 2);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('2 首歌曲'), findsOneWidget);
      await tester.tap(find.byTooltip('刷新音源'));
      await tester.pumpAndSettle();
      expect(find.text('3 首歌曲'), findsOneWidget);
    });
  }

  group('FolderSongsPage refresh UI', () {
    test(
      'Local refresh only imports new audio directly in the folder',
      () async {
        final folder = await tempDir.createTemp('album');
        final nested = await Directory('${folder.path}/nested').create();
        await File('${nested.path}/hidden.mp3').create();
        await File('${folder.path}/cover.jpg').create();
        final track = await File('${folder.path}/track.mp3').create();
        final dao = _FakeSongDao();
        final service = LocalMusicService(songDao: dao);
        Future<int> refresh() async {
          final result = await service.scan(
            settings: LocalSourceSettings.defaults(),
            folderPath: folder.path,
            isCancelled: () => false,
            onProgress: (_) {},
          );
          return result.added;
        }

        expect(await refresh(), 1);
        expect(dao.store.values.single.uri, endsWith('track.mp3'));
        expect(await refresh(), 0);
        expect(await track.exists(), isTrue);
      },
    );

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
        expect(find.text('新'), findsOneWidget);

        // Let AppToast's auto-dismiss timer finish cleanly.
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets('Pull refresh keeps cached rows and updates the parent count', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const source = WebDavSource(
        id: 'webdav_1',
        name: 'NAS',
        endpoint: 'https://nas.example.com/dav',
        username: '',
        password: '',
        path: '/',
      );
      await WebDavSourceRepository.instance.saveSources([source]);
      const uri = 'https://nas.example.com/dav/Book/01.mp3';
      final dao = _FakeSongDao([
        SongEntity(
          id: buildWebdavSongId(sourceId: source.id, hrefOrUri: uri),
          title: '第一章',
          artist: 'NAS',
          uri: uri,
          isLocal: false,
          sourceId: source.id,
        ),
      ]);
      final response = Completer<List<webdav.File>>();
      var calls = 0;
      final service = WebDavMusicService(
        songDao: dao,
        listEntriesOverride: (_, _, path) {
          expect(path, '/Book');
          calls++;
          return response.future;
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: FoldersPage(songDao: dao, webDavMusicService: service),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('云端 · 1 个音频'), findsOneWidget);
      expect(tester.getTopLeft(find.text('文件夹')).dx, 52);
      await tester.drag(find.byType(RefreshIndicator), const Offset(0, 360));
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.tap(find.text('Book'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(RefreshIndicator), const Offset(0, 360));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(calls, 1);
      expect(find.text('第一章'), findsOneWidget);
      expect(find.byTooltip('正在扫描本文件夹'), findsOneWidget);
      await tester.tap(find.byTooltip('正在扫描本文件夹'));
      response.complete([
        webdav.File(path: '/Book/01.mp3', isDir: false),
        webdav.File(path: '/Book/02.mp3', isDir: false),
      ]);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('新'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('云端 · 2 个音频'), findsOneWidget);
    });

    testWidgets('Local folder provides single-directory refresh', (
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
      expect(find.byIcon(AppIcons.refresh), findsOneWidget);
      expect(find.byType(RefreshIndicator), findsOneWidget);
    });
  });
}
