import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/lyrics/lyrics_repository.dart';
import 'package:nagomusic/app/state/song_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'lyric search preserves order across batches and reads updated files',
    () async {
      final dir = await Directory.systemTemp.createTemp('nago_lyric_search_');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await dir.delete(recursive: true);
      });

      final repo = LyricsRepository();
      final changes = <String>[];
      final subscription = LyricsRepository.changes.listen(changes.add);
      await repo.saveMatchedLyrics(
        'pair',
        '[00:01]Hi',
        '[1000,300]Hi(1000,300)',
      );
      expect(await repo.loadYrc('pair'), '[1000,300]Hi(1000,300)');
      expect(changes, ['pair']);
      await repo.saveMatchedLyrics('pair', '[00:01]Bye', '');
      expect(await repo.loadYrc('pair'), isNull);
      expect(changes, ['pair', 'pair']);
      await subscription.cancel();
      final songs = List.generate(
        38,
        (i) => SongEntity(
          id: 'song-$i',
          title: 'Track $i',
          artist: '',
          isLocal: true,
        ),
      );
      await Future.wait([
        for (final (i, song) in songs.indexed)
          if (i % 3 != 0)
            repo.saveLrcToCache(
              song.id,
              i.isEven ? '[00:01.00]NEEDLE' : 'other',
            ),
      ]);
      final expected = [
        for (final (i, song) in songs.indexed)
          if (i.isEven && i % 3 != 0) song,
      ].reversed;
      expect(
        await repo.searchCachedLrc(
          songs.reversed,
          'needle',
          isCancelled: () => false,
        ),
        expected,
      );

      await repo.removeCachedLrc(songs[2].id);
      await repo.saveLrcToCache(songs[3].id, 'needle');
      expect(
        await repo.searchCachedLrc(
          songs.take(4),
          'needle',
          isCancelled: () => false,
        ),
        [songs[3]],
      );
      expect(
        await repo.searchCachedLrc(songs, 'needle', isCancelled: () => true),
        isEmpty,
      );
    },
  );
}
