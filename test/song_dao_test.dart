import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/db/dao/song_dao.dart';
import 'package:nagomusic/app/state/song_state.dart';

void main() {
  test(
    'skip source replacement only for identical rows in insertion order',
    () {
      const first = SongEntity(
        id: 'first',
        title: 'Same title',
        artist: '',
        isLocal: false,
        sourceId: 'source',
      );
      final second = first.copyWith(id: 'second');
      final rows = [first.toMap(), second.toMap()];

      expect(SongDao.sourceSongsUnchanged(rows, [first, second]), isTrue);
      expect(SongDao.sourceSongsUnchanged(rows, [second, first]), isFalse);
      expect(SongDao.sourceSongsUnchanged(rows, [first]), isFalse);
      expect(SongDao.sourceSongsUnchanged(rows, [first, first]), isFalse);
      expect(
        SongDao.sourceSongsUnchanged(rows, [
          first,
          second.copyWith(discNumber: 2),
        ]),
        isFalse,
      );
    },
  );
}
