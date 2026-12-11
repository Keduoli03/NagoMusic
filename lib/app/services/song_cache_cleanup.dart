import 'package:media_cache/media_cache.dart';

import '../state/song_state.dart';
import '../utils/song_request_headers.dart';
import 'artwork_cache_helper.dart';
import 'lyrics/lyrics_repository.dart';

Future<void> removeSongArtworkAndLyrics(
  SongEntity song,
  LyricsRepository lyrics,
) => Future.wait([
  lyrics.removeCachedLrc(song.id),
  ArtworkCacheHelper.removeCachedArtwork(
    key: song.id,
    currentPath: song.localCoverPath,
  ),
]);

Future<void> removeSongRemoteCaches(
  SongEntity song, {
  AudioCacheService? audioCache,
  Future<Map<String, String>> Function()? resolveHeaders,
}) async {
  final uri = (song.uri ?? '').trim();
  if (song.isLocal || uri.isEmpty) return;
  if (resolveHeaders == null && !uri.startsWith('http')) return;
  final headers = resolveHeaders == null
      ? decodeSongRequestHeaders(song.headersJson)
      : await resolveHeaders();
  await Future.wait([
    (audioCache ?? AudioCacheService.instance).removeCachedFiles(
      uri: uri,
      headers: headers,
    ),
    TagProbeService.instance.removeRemoteProbeCache(uri: uri, headers: headers),
  ]);
}
