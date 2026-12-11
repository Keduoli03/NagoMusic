import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/playlists_service.dart';
import '../../app/services/stats_service.dart';
import '../../app/state/song_state.dart';

class HomeDataController {
  final _songDao = SongDao();
  final _playlistsService = PlaylistsService.instance;
  final _statsService = StatsService.instance;

  Future<
    ({
      List<SongEntity> recentSongs,
      List<SongEntity> librarySongs,
      Set<String> favoriteSongIds,
      int playlistCount,
      Map<String, int> playCounts,
      Map<String, int> lastPlayedMs,
    })
  >
  load() async {
    final (recentSongs, playlists, librarySongs, history) = await (
      _loadRecentSongs(),
      _playlistsService.loadAll(includeOtherPlaylistSongs: false),
      _songDao.fetchAllCached(),
      _statsService.fetchRecommendationHistory(),
    ).wait;
    final favorite = playlists
        .where((playlist) => playlist.isFavorite)
        .firstOrNull;
    return (
      recentSongs: recentSongs,
      librarySongs: librarySongs,
      favoriteSongIds: favorite?.songIds.toSet() ?? const <String>{},
      playlistCount: playlists.where((p) => !p.isFavorite).length,
      playCounts: history.playCounts,
      lastPlayedMs: history.lastPlayedMs,
    );
  }

  Future<List<SongEntity>> _loadRecentSongs() async {
    final recentIds = await _statsService.fetchRecentSongIds(limit: 12);
    final ids = recentIds.where((id) => id.isNotEmpty).toList();
    final songs = await _songDao.fetchByIds(ids);
    return songs.take(8).toList();
  }
}
