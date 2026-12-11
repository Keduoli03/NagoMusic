import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'db_constants.dart';
import 'migrations/webdav_song_id_migration.dart';

class DbHelper {
  DbHelper._internal();

  static final DbHelper instance = DbHelper._internal();

  Future<Database>? _opening;

  Future<Database> get database => _opening ??= _openWithRetry();

  Future<Database> _openWithRetry() async {
    try {
      return await _openDb();
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<Database> _openDb() async {
    final directory = await getApplicationDocumentsDirectory();
    final path = p.join(directory.path, DbConstants.dbName);
    return openDatabase(
      path,
      version: DbConstants.dbVersion,
      onConfigure: (db) async {
        // 开启 WAL 并发读写与 NORMAL 同步模式，显著降低扫描/写封面时的锁争用与 fsync 耗时。
        // Android 上 PRAGMA journal_mode 会返回结果行，用 rawQuery 更稳妥。
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA synchronous = NORMAL');
          await db.execute('PRAGMA temp_store = MEMORY');
        } catch (_) {}
      },
      onCreate: (db, version) async {
        await db.execute('''
CREATE TABLE ${DbConstants.tableSongs} (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  artist TEXT NOT NULL,
  album TEXT,
  uri TEXT,
  isLocal INTEGER NOT NULL,
  headersJson TEXT,
  durationMs INTEGER,
  bitrate INTEGER,
  sampleRate INTEGER,
  fileSize INTEGER,
  format TEXT,
  sourceId TEXT,
  fileModifiedMs INTEGER,
  localCoverPath TEXT,
  localAssetId TEXT,
  tagsParsed INTEGER,
  trackNumber INTEGER,
  discNumber INTEGER
)
''');
        await _createSongIndexes(db);
        await _createPlaylists(db);
        await _createListeningStats(db);
        await _createGroupStats(db);
        await _createRecentIndexes(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN localCoverPath TEXT',
          );
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN tagsParsed INTEGER',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN bitrate INTEGER',
          );
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN sampleRate INTEGER',
          );
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN fileSize INTEGER',
          );
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN format TEXT',
          );
        }
        if (oldVersion < 4) {
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN headersJson TEXT',
          );
        }
        if (oldVersion < 5) {
          await _createSongIndexes(db);
        }
        if (oldVersion < 6) {
          await _createPlaylists(db);
        }
        if (oldVersion < 7) {
          await _createListeningStats(db);
        }
        if (oldVersion < 8) {
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN localAssetId TEXT',
          );
        }
        if (oldVersion < 9) {
          await _createGroupStats(db);
        }
        if (oldVersion < 10) {
          // Track/disc numbers so we can offer a proper "album order" sort.
          // Existing rows get NULL — a rescan is needed to populate them from
          // the tag reader. Sort falls back to song title for those in the
          // meantime.
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN trackNumber INTEGER',
          );
          await db.execute(
            'ALTER TABLE ${DbConstants.tableSongs} ADD COLUMN discNumber INTEGER',
          );
        }
        if (oldVersion < 11) {
          await migrateWebdavSongIdsToPathBased(db);
        }
        if (oldVersion < 12) {
          await _createRecentIndexes(db);
        }
      },
    );
  }

  static Future<void> _createSongIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_title ON ${DbConstants.tableSongs}(title COLLATE NOCASE)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_artist ON ${DbConstants.tableSongs}(artist COLLATE NOCASE)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_album ON ${DbConstants.tableSongs}(album COLLATE NOCASE)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_source ON ${DbConstants.tableSongs}(sourceId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_songs_source_title ON ${DbConstants.tableSongs}(sourceId, title COLLATE NOCASE)',
    );
  }

  static Future<void> _createPlaylists(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS ${DbConstants.tablePlaylists} (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  createdAtMs INTEGER NOT NULL,
  isFavorite INTEGER NOT NULL,
  sortOrder INTEGER NOT NULL
)
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS ${DbConstants.tablePlaylistSongs} (
  playlistId TEXT NOT NULL,
  songId TEXT NOT NULL,
  sortOrder INTEGER NOT NULL,
  PRIMARY KEY (playlistId, songId)
)
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_songs_playlist ON ${DbConstants.tablePlaylistSongs}(playlistId, sortOrder)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_songs_song ON ${DbConstants.tablePlaylistSongs}(songId)',
    );
  }

  static Future<void> _createListeningStats(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS ${DbConstants.tableListeningDays} (
  dayKey TEXT PRIMARY KEY,
  listenMs INTEGER NOT NULL,
  playCount INTEGER NOT NULL
)
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS ${DbConstants.tableSongStats} (
  songId TEXT PRIMARY KEY,
  listenMs INTEGER NOT NULL,
  playCount INTEGER NOT NULL,
  lastPlayedMs INTEGER NOT NULL
)
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_song_stats_playcount ON ${DbConstants.tableSongStats}(playCount)',
    );
  }

  static Future<void> _createGroupStats(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS ${DbConstants.tableAlbumStats} (
  albumName TEXT PRIMARY KEY,
  playCount INTEGER NOT NULL,
  lastPlayedMs INTEGER NOT NULL
)
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_album_stats_playcount ON ${DbConstants.tableAlbumStats}(playCount)',
    );
    await db.execute('''
CREATE TABLE IF NOT EXISTS ${DbConstants.tablePlaylistStats} (
  playlistId TEXT PRIMARY KEY,
  playCount INTEGER NOT NULL,
  lastPlayedMs INTEGER NOT NULL
)
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_stats_playcount ON ${DbConstants.tablePlaylistStats}(playCount)',
    );
  }

  static Future<void> _createRecentIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recent_songs ON ${DbConstants.tableSongStats}'
      '(lastPlayedMs DESC, playCount DESC, listenMs DESC)',
    );
    for (final table in [
      DbConstants.tableAlbumStats,
      DbConstants.tablePlaylistStats,
    ]) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_recent_$table ON $table(lastPlayedMs DESC, playCount DESC)',
      );
    }
  }
}
