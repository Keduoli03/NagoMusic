import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nagomusic/app/services/navidrome/navidrome_source_repository.dart';
import 'package:nagomusic/app/services/cloud_drive/cloud_drive_music_service.dart';
import 'package:nagomusic/app/services/cloud_drive/cloud_drive_source_repository.dart';
import 'package:nagomusic/app/services/cloud_drive/cloud_drive_types.dart';
import 'package:nagomusic/app/services/webdav/webdav_source_repository.dart';

const _navidrome = NavidromeSource(
  id: 'navidrome-1',
  name: 'Home',
  endpoint: 'https://music.example.com',
  username: 'alice',
  password: 'secret',
  salt: 'abc123',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 两个仓库都是进程级单例，活过整个测试文件；重置 SharedPreferences 的
    // mock 后备存储换不掉仓库自己的内存缓存，不清的话这个测试会读到上一个
    // 测试留下的数据。
    NavidromeSourceRepository.instance.resetCacheForTest();
    WebDavSourceRepository.instance.resetCacheForTest();
    CloudDriveSourceRepository.instance.resetCacheForTest();
  });

  group('shared prefs-backed CRUD', () {
    test(
      'indexed reads preserve first match and reflect saves and removals',
      () async {
        final repo = NavidromeSourceRepository.instance;
        await repo.saveSources([
          _navidrome,
          _navidrome.copyWith(name: 'Duplicate'),
        ]);
        expect((await repo.findById(_navidrome.id))?.name, 'Home');
        await repo.upsert(_navidrome.copyWith(name: 'Renamed'));
        expect((await repo.findById(_navidrome.id))?.name, 'Renamed');
        await repo.removeById(_navidrome.id);
        expect(await repo.findById(_navidrome.id), isNull);
      },
    );

    test('round-trips navidrome sources', () async {
      final repo = NavidromeSourceRepository.instance;
      expect(await repo.loadSources(), isEmpty);

      await repo.upsert(_navidrome);
      final loaded = await repo.loadSources();
      expect(loaded, hasLength(1));
      expect(loaded.single.id, 'navidrome-1');
      expect(loaded.single.username, 'alice');
    });

    test('upsert replaces an existing entry rather than appending', () async {
      final repo = NavidromeSourceRepository.instance;
      await repo.upsert(_navidrome);
      await repo.upsert(_navidrome.copyWith(name: 'Renamed'));

      final loaded = await repo.loadSources();
      expect(loaded, hasLength(1));
      expect(loaded.single.name, 'Renamed');
    });

    test('removeById drops only the matching entry', () async {
      final repo = NavidromeSourceRepository.instance;
      await repo.upsert(_navidrome);
      await repo.upsert(_navidrome.copyWith(id: 'navidrome-2'));

      await repo.removeById('navidrome-1');
      final loaded = await repo.loadSources();
      expect(loaded.map((e) => e.id), ['navidrome-2']);
    });

    test('malformed stored json degrades to an empty list', () async {
      SharedPreferences.setMockInitialValues({
        'navidrome_sources_v1': 'not json at all',
      });
      expect(await NavidromeSourceRepository.instance.loadSources(), isEmpty);
    });

    test('entries without an id are discarded', () async {
      SharedPreferences.setMockInitialValues({
        'navidrome_sources_v1': '[{"name":"orphan"}]',
      });
      expect(await NavidromeSourceRepository.instance.loadSources(), isEmpty);
    });

    test('webdav and navidrome use separate storage keys', () async {
      await NavidromeSourceRepository.instance.upsert(_navidrome);
      expect(await WebDavSourceRepository.instance.loadSources(), isEmpty);
    });

    test('newId carries the per-source prefix', () {
      expect(
        NavidromeSourceRepository.instance.newId(),
        startsWith('navidrome-'),
      );
      expect(WebDavSourceRepository.instance.newId(), startsWith('webdav-'));
      expect(
        CloudDriveSourceRepository.instance.newIdFor(CloudDriveProvider.baidu),
        startsWith('baidu-'),
      );
    });

    test('cloud drive config excludes credentials and round-trips', () async {
      const source = CloudDriveSource(
        id: 'baidu-1',
        name: '百度音乐',
        provider: CloudDriveProvider.baidu,
        root: '/音乐',
        rootLabel: '/音乐',
        appKey: 'public-app-key',
      );
      await CloudDriveSourceRepository.instance.upsert(source);

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString('cloud_drive_sources_v1') ?? '';
      expect(stored, contains('public-app-key'));
      expect(stored, isNot(contains('accessToken')));
      expect(stored, isNot(contains('cookie')));

      final loaded = await CloudDriveSourceRepository.instance.loadSources();
      expect(loaded.single.provider, CloudDriveProvider.baidu);
      expect(loaded.single.root, '/音乐');
      expect(loaded.single.rootLabel, '/音乐');
    });
  });

  group('cloud drive playback identity', () {
    test('placeholder keeps provider and round-trips an opaque file id', () {
      final uri = CloudDriveMusicService.placeholderUri(
        CloudDriveProvider.quark,
        'file id/with symbols',
      );
      expect(uri, startsWith('quark://'));
      expect(CloudDriveMusicService.fileIdFromUri(uri), 'file id/with symbols');
    });
  });

  group('in-memory cache', () {
    test('loadSources 只读一次 prefs，后续命中缓存', () async {
      final repo = NavidromeSourceRepository.instance;
      await repo.upsert(_navidrome);
      final first = await repo.loadSources();

      // 绕过仓库直接改后备存储，模拟"缓存之外还有别的东西动了 prefs"——
      // 正常情况下这不会发生（都走 upsert/removeById），这里只是用来证明
      // loadSources 命中的是内存缓存，而不是每次都重新解一遍 JSON。
      SharedPreferences.setMockInitialValues({'navidrome_sources_v1': '[]'});

      final second = await repo.loadSources();
      expect(second, same(first));
      expect(second, hasLength(1));
    });

    test('upsert/removeById 之后缓存立刻反映新值，不是下一次才生效', () async {
      final repo = WebDavSourceRepository.instance;
      await repo.upsert(
        const WebDavSource(
          id: 'webdav-1',
          name: 'Home',
          endpoint: 'https://dav.example.com',
          username: 'bob',
          password: 'pw',
          path: '/',
        ),
      );
      expect(await repo.loadSources(), hasLength(1));

      await repo.removeById('webdav-1');
      expect(await repo.loadSources(), isEmpty);
    });

    test('resetCacheForTest 之后重新从 prefs 读取', () async {
      final repo = NavidromeSourceRepository.instance;
      await repo.upsert(_navidrome);
      expect(await repo.loadSources(), hasLength(1));

      SharedPreferences.setMockInitialValues({});
      repo.resetCacheForTest();
      expect(await repo.loadSources(), isEmpty);
    });
  });
}
