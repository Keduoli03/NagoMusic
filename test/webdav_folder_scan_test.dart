import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/db/dao/song_dao.dart';
import 'package:nagomusic/app/services/webdav/webdav_music_service.dart';
import 'package:nagomusic/app/services/webdav/webdav_source_repository.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/app/utils/webdav_song_id.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

class _FakeSongDao extends SongDao {
  final Map<String, SongEntity> store = {};
  int deleteBySourceCalls = 0;
  final List<List<SongEntity>> upsertBatches = [];

  _FakeSongDao([Iterable<SongEntity> initial = const []]) {
    for (final s in initial) {
      store[s.id] = s;
    }
  }

  List<String> readIds = [];

  @override
  Future<List<SongEntity>> fetchByIds(
    List<String> ids, {
    String? sourceId,
  }) async {
    readIds = ids.toList();
    return [
      for (final id in ids)
        if (store[id] case final song? when song.sourceId == sourceId) song,
    ];
  }

  @override
  Future<void> saveSongs(List<SongEntity> songs) async {
    if (songs.isEmpty) return;
    upsertBatches.add(List<SongEntity>.from(songs));
    for (final s in songs) {
      store[s.id] = s;
    }
    SongDao.libraryVersion.value++;
  }

  @override
  Future<int> deleteBySource(String sourceId) async {
    deleteBySourceCalls += 1;
    final before = store.length;
    store.removeWhere((_, s) => s.sourceId == sourceId);
    return before - store.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('webdav_folder_scan_');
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
  });

  group('resolveWebDavFolderPath', () {
    const source = WebDavSource(
      id: 'webdav_1',
      name: 'NAS',
      endpoint: 'https://nas.example.com:5244/dav',
      altEndpoints: ['https://ddns.example.com/webdav'],
      username: 'u',
      password: 'p',
      path: '/',
    );

    test('strips endpoint basePath from full folder URL', () {
      expect(
        resolveWebDavFolderPath(
          folderPath: 'https://nas.example.com:5244/dav/Music/精选合集',
          source: source,
          activeEndpoint: source.endpoint,
        ),
        '/Music/精选合集',
      );
    });

    test('maps endpoint root URL to slash', () {
      expect(
        resolveWebDavFolderPath(
          folderPath: 'https://nas.example.com:5244/dav',
          source: source,
          activeEndpoint: source.endpoint,
        ),
        '/',
      );
    });

    test('handles endpoint without basePath', () {
      const rootSource = WebDavSource(
        id: 'webdav_2',
        name: 'RootNAS',
        endpoint: 'https://nas.example.com:5244',
        username: '',
        password: '',
        path: '/',
      );
      expect(
        resolveWebDavFolderPath(
          folderPath: 'https://nas.example.com:5244/Audiobooks/Book1',
          source: rootSource,
          activeEndpoint: rootSource.endpoint,
        ),
        '/Audiobooks/Book1',
      );
    });

    test('strips original endpoint basePath when active endpoint changed', () {
      expect(
        resolveWebDavFolderPath(
          folderPath: 'https://nas.example.com:5244/dav/Music/Book 1',
          source: source,
          activeEndpoint: 'https://ddns.example.com/webdav',
        ),
        '/Music/Book 1',
      );
    });

    test('decodes percent-encoded segments and keeps relative paths', () {
      expect(
        resolveWebDavFolderPath(
          folderPath: 'https://nas.example.com:5244/dav/Music/My%20Book',
          source: source,
          activeEndpoint: source.endpoint,
        ),
        '/Music/My Book',
      );
      expect(
        resolveWebDavFolderPath(
          folderPath: '/Music/Book1',
          source: source,
          activeEndpoint: source.endpoint,
        ),
        '/Music/Book1',
      );
    });
  });

  group('WebDavMusicService.scanFolder', () {
    const source = WebDavSource(
      id: 'webdav_1',
      name: 'MyNAS',
      endpoint: 'https://nas.example.com:5244/dav',
      username: 'alice',
      password: 'secret',
      path: '/',
    );

    test(
      'merges only new audio files at depth 1 without wiping existing metadata or other folders',
      () async {
        final existingHref = Uri(
          scheme: 'https',
          host: 'nas.example.com',
          port: 5244,
          pathSegments: const ['dav', 'Music', '精选', '01.mp3'],
        ).toString();
        final existingId = buildWebdavSongId(
          sourceId: source.id,
          hrefOrUri: existingHref,
        );
        final headersJson =
            '{"User-Agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36","Accept":"*/*","Authorization":"Basic YWxpY2U6c2VjcmV0"}';

        final existingSong = SongEntity(
          id: existingId,
          title: '告白气球',
          artist: '周杰伦',
          album: '周杰伦的床边故事',
          uri: 'https://nas.example.com:5244/dav/Music/精选/01.mp3',
          isLocal: false,
          headersJson: headersJson,
          durationMs: 255000,
          sourceId: source.id,
          localCoverPath: '/cache/cover_01.jpg',
          fileModifiedMs: 1700000000000,
          tagsParsed: true,
        );
        final otherFolderSong = SongEntity(
          id: 'webdav_1::/dav/Other/99.flac',
          title: '其他文件夹歌曲',
          artist: '歌手',
          uri: 'https://nas.example.com:5244/dav/Other/99.flac',
          isLocal: false,
          sourceId: source.id,
        );

        final fakeDao = _FakeSongDao([existingSong, otherFolderSong]);
        final versionBefore = SongDao.libraryVersion.value;
        String? requestedPath;
        final service = WebDavMusicService(
          songDao: fakeDao,
          listEntriesOverride: (endpoint, headers, path) async {
            requestedPath = path;
            return [
              webdav.File(path: '/Music/精选/SubDir', isDir: true),
              webdav.File(path: '/Music/精选/SubDir/03.mp3', isDir: false),
              webdav.File(path: '/Music/精选2/04.mp3', isDir: false),
              webdav.File(path: '/Music/精选/cover.jpg', isDir: false),
              webdav.File(path: '/Music/精选/01.mp3', isDir: false),
              webdav.File(path: '/Music/精选/02_一路生花.mp3', isDir: false),
            ];
          },
        );

        final result = await service.scanFolder(
          source: source,
          folderPath: 'https://nas.example.com:5244/dav/Music/精选',
        );

        expect(requestedPath, '/Music/精选');
        expect(result.processed, 2);
        expect(result.added, 1);
        expect(fakeDao.deleteBySourceCalls, 0);
        expect(fakeDao.readIds, hasLength(2));
        expect(fakeDao.readIds, contains(existingId));
        expect(fakeDao.readIds, isNot(contains(otherFolderSong.id)));
        expect(fakeDao.upsertBatches, hasLength(1));
        expect(fakeDao.upsertBatches.single, hasLength(1));
        expect(SongDao.libraryVersion.value, versionBefore + 1);

        final kept = fakeDao.store[existingId]!;
        expect(kept.title, '告白气球');
        expect(kept.artist, '周杰伦');
        expect(kept.localCoverPath, '/cache/cover_01.jpg');
        expect(kept.fileModifiedMs, 1700000000000);
        expect(kept.tagsParsed, isTrue);
        expect(fakeDao.store.containsKey(otherFolderSong.id), isTrue);

        final newHref = Uri(
          scheme: 'https',
          host: 'nas.example.com',
          port: 5244,
          pathSegments: const ['dav', 'Music', '精选', '02_一路生花.mp3'],
        ).toString();
        final newId = buildWebdavSongId(
          sourceId: source.id,
          hrefOrUri: newHref,
        );
        final inserted = fakeDao.upsertBatches.single.single;
        expect(inserted.id, newId);
        expect(result.addedIds, {newId});
        expect(inserted.title, '02_一路生花');
        expect(
          inserted.uri,
          'https://nas.example.com:5244/dav/Music/精选/02_一路生花.mp3',
        );
      },
    );

    test(
      'throws WebDavScanException on network error without touching DB',
      () async {
        final fakeDao = _FakeSongDao();
        final service = WebDavMusicService(
          songDao: fakeDao,
          listEntriesOverride: (_, _, _) async => throw Exception('timeout'),
        );

        await expectLater(
          service.scanFolder(
            source: source,
            folderPath: 'https://nas.example.com:5244/dav/Music/精选',
          ),
          throwsA(isA<WebDavScanException>()),
        );
        expect(fakeDao.deleteBySourceCalls, 0);
        expect(fakeDao.upsertBatches, isEmpty);
      },
    );
  });
}
