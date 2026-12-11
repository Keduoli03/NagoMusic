import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/db/dao/song_dao.dart';
import 'package:nagomusic/app/services/lyrics/lyrics_repository.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/pages/songs/songs_actions_controller.dart';

class _RecordingDao extends SongDao {
  final batches = <List<String>>[];
  final saved = <String>{};

  @override
  Future<void> saveSongs(List<SongEntity> songs) async {
    final ids = songs.map((song) => song.id).toList();
    batches.add(ids);
    saved.addAll(ids);
  }
}

class _TestController extends SongsActionsController {
  _TestController({required super.songDao});

  @override
  Future<SongEntity?> scrapeOneSong(SongEntity song) async {
    if (song.id == '3') throw StateError('Probe failed');
    if (song.id == '8') return null;
    return song.copyWith(title: 'Updated ${song.id}');
  }
}

class _RecordingLyrics extends LyricsRepository {
  final checked = <String>[];

  @override
  Future<bool> hasCachedLrc(String songId) async {
    checked.add(songId);
    return songId == 'cached';
  }
}

void main() {
  test(
    'only checks lyric storage when it affects scrape eligibility',
    () async {
      const song = SongEntity(
        id: 'absent',
        title: 'Track',
        artist: 'Artist',
        album: 'Album',
        isLocal: true,
        tagsParsed: true,
      );
      final lyrics = _RecordingLyrics();
      final candidates = [
        song.copyWith(id: 'unparsed', tagsParsed: false),
        song.copyWith(id: 'placeholder', title: 'Unknown'),
        song.copyWith(id: 'cover', localCoverPath: '/cover.jpg'),
        song.copyWith(id: 'duration', durationMs: 1000),
        song.copyWith(id: 'cached'),
        song,
      ];
      final result = await SongsActionsController(
        lyricsRepository: lyrics,
      ).collectSongsToScrape(candidates);
      expect(result.map((track) => track.id), [
        'unparsed',
        'placeholder',
        'absent',
      ]);
      expect(lyrics.checked, ['cached', 'absent']);
    },
  );

  test(
    'scraping reports each result once after saving successful tracks',
    () async {
      final dao = _RecordingDao();
      final songs = List.generate(
        35,
        (index) => SongEntity(
          id: '$index',
          title: 'Track $index',
          artist: 'Artist',
          isLocal: true,
        ),
      );
      final updatedIds = <String>{};
      final progress = <int>[];
      final result = await _TestController(songDao: dao).scrapeSongs(
        songs: songs,
        onSongUpdated: (original, updated) {
          expect(updated.id, original.id);
          expect(dao.saved, contains(updated.id));
          expect(updatedIds.add(updated.id), isTrue);
        },
        onProgress: (done, success, total) async {
          expect(total, 35);
          expect(success, updatedIds.length);
          progress.add(done);
        },
      );
      expect(progress, List.generate(35, (index) => index + 1));
      expect(dao.batches.map((batch) => batch.length), [14, 16, 3]);
      expect(result.success, 33);
    },
  );
}
