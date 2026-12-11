import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/pages/songs/songs_visible_controller.dart';

SongEntity _song(String id, int? fileModifiedMs) {
  return SongEntity(
    id: id,
    title: id,
    artist: 'artist',
    isLocal: true,
    fileModifiedMs: fileModifiedMs,
  );
}

void main() {
  test(
    'sorting a new snapshot does not reuse results from the old snapshot',
    () async {
      final controller = SongsVisibleController();
      Future<SongsVisibleResult> build(List<SongEntity> songs) =>
          controller.buildVisibleSongs(
            songs: songs,
            sourceFilter: 'all',
            sortKey: 'title',
            ascending: true,
            currentMaxCount: 10,
          );
      final old = await build([_song('old', null)]);
      final current = await build([_song('new', null)]);
      expect(old.allVisible.single.id, 'old');
      expect(current.allVisible.single.id, 'new');
    },
  );

  test('sorts songs by file modification time in either direction', () async {
    final controller = SongsVisibleController();
    final songs = [
      _song('newest', 300),
      _song('unknown', null),
      _song('oldest', 100),
    ];

    final ascending = await controller.buildVisibleSongs(
      songs: songs,
      sourceFilter: 'all',
      sortKey: 'modifiedTime',
      ascending: true,
      currentMaxCount: songs.length,
    );
    final descending = await controller.buildVisibleSongs(
      songs: songs,
      sourceFilter: 'all',
      sortKey: 'modifiedTime',
      ascending: false,
      currentMaxCount: songs.length,
    );

    expect(ascending.allVisible.map((song) => song.id), [
      'unknown',
      'oldest',
      'newest',
    ]);
    expect(descending.allVisible.map((song) => song.id), [
      'newest',
      'oldest',
      'unknown',
    ]);
  });
}
