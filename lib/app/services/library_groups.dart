import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/song_state.dart';
import '../utils/library_sort_keys.dart';
import '../utils/page_cache_store.dart';
import '../utils/sort_utils.dart';
import 'db/dao/song_dao.dart';

const String _albumsCacheScope = 'albums_groups';
const String albumsPrefsSortMode = 'albums_sort_mode_v1';
const String albumsPrefsSortAscending = 'albums_sort_ascending_v1';
const String albumsPrefsBlockedAlbums = 'blocked_albums_v1';
const String albumsDefaultSortMode = 'name';
const bool albumsDefaultAscending = true;

class AlbumGroup {
  final String name;
  final int songCount;
  final SongEntity representative;

  const AlbumGroup({
    required this.name,
    required this.songCount,
    required this.representative,
  });
}

const String _artistsCacheScope = 'artists_groups';
const String artistsPrefsSortKey = 'artists_sort_key_v1';
const String artistsPrefsSortAscending = 'artists_sort_ascending_v1';
const String artistsPrefsFilterUnknown = 'artists_filter_unknown_v1';
const String artistsPrefsBlockedArtists = 'blocked_artists_v1';
const String artistsDefaultSortKey = 'name';
const bool artistsDefaultAscending = true;
const bool artistsDefaultFilterUnknown = false;

class ArtistGroup {
  final String name;
  final int songCount;
  final int albumCount;
  final SongEntity representative;

  const ArtistGroup({
    required this.name,
    required this.songCount,
    required this.albumCount,
    required this.representative,
  });
}

class LibraryGroups {
  static final _pending = <String, Future<Object>>{};

  static Future<List<AlbumGroup>> albums(
    String sortMode,
    bool ascending,
    Set<String> blocked,
  ) => _load(
    _albumsCacheScope,
    [sortMode, ascending, ...blocked.toList()..sort()],
    _buildAlbums,
    (songs) => (songs, blocked, sortMode, ascending),
  );

  static Future<List<ArtistGroup>> artists(
    String sortMode,
    bool ascending,
    bool filterUnknown,
    Set<String> blocked,
  ) => _load(
    _artistsCacheScope,
    [sortMode, ascending, filterUnknown, ...blocked.toList()..sort()],
    _buildArtists,
    (songs) => (songs, blocked, sortMode, ascending, filterUnknown),
  );

  static Future<List<T>> _load<T, P>(
    String scope,
    List<Object> options,
    List<T> Function(P) build,
    P Function(List<SongEntity>) payload,
  ) async {
    final version = SongDao.libraryVersion.value;
    final key = jsonEncode([version, ...options]);
    final cache = PageCacheStore.instance;
    final cached = cache.get<List<T>>(scope, key);
    if (cached != null) return cached;
    final pendingKey = '$scope:$key';
    final pending = _pending[pendingKey];
    if (pending != null) return await pending as List<T>;
    final future = _build(build, payload);
    _pending[pendingKey] = future;
    try {
      final groups = await future;
      if (version == SongDao.libraryVersion.value) {
        cache.set(scope, key, groups);
      }
      return groups;
    } finally {
      _pending.remove(pendingKey);
    }
  }

  static Future<List<T>> _build<T, P>(
    List<T> Function(P) build,
    P Function(List<SongEntity>) payload,
  ) async => compute(build, payload(await SongDao().fetchAllCached()));
}

List<AlbumGroup> _buildAlbums(
  (List<SongEntity>, Set<String>, String, bool) payload,
) {
  final (songs, blocked, sortMode, ascending) = payload;
  final counts = <String, int>{};
  final representatives = <String, SongEntity>{};
  for (final song in songs) {
    final name = libraryAlbumName(song.album);
    if (blocked.contains(name)) continue;
    counts.update(name, (count) => count + 1, ifAbsent: () => 1);
    representatives.putIfAbsent(name, () => song);
  }
  final groups = [
    for (final entry in counts.entries)
      AlbumGroup(
        name: entry.key,
        songCount: entry.value,
        representative: representatives[entry.key]!,
      ),
  ];
  sortAlbums(groups, sortMode, ascending);
  return groups;
}

List<ArtistGroup> _buildArtists(
  (List<SongEntity>, Set<String>, String, bool, bool) payload,
) {
  final (songs, blocked, sortMode, ascending, filterUnknown) = payload;
  final counts = <String, int>{};
  final albums = <String, Set<String>>{};
  final representatives = <String, SongEntity>{};
  final namesByArtist = <String, List<String>>{};
  for (final song in songs) {
    final artist = song.artist.trim();
    final names = namesByArtist.putIfAbsent(
      artist,
      () => artist.isEmpty ? const ['未知艺术家'] : splitArtists(artist),
    );
    final album = libraryAlbumName(song.album);
    for (final name in names) {
      if (blocked.contains(name)) continue;
      counts.update(name, (count) => count + 1, ifAbsent: () => 1);
      albums.putIfAbsent(name, () => <String>{}).add(album);
      representatives.putIfAbsent(name, () => song);
    }
  }
  final groups = [
    for (final entry in counts.entries)
      ArtistGroup(
        name: entry.key,
        songCount: entry.value,
        albumCount: albums[entry.key]!.length,
        representative: representatives[entry.key]!,
      ),
  ];
  sortArtists(groups, sortMode, ascending, filterUnknown);
  return groups;
}

void sortAlbums(List<AlbumGroup> groups, String sortMode, bool ascending) {
  final compareName = compareByPinyin<AlbumGroup>((group) => group.name);
  final artistLabels = <String, String>{};
  final compareArtist = compareByPinyin<AlbumGroup>((group) {
    final artist = group.representative.artist;
    return artistLabels.putIfAbsent(artist, () => primaryArtistLabel(artist));
  });

  int yearOf(AlbumGroup g) {
    final ms = g.representative.fileModifiedMs;
    if (ms == null || ms <= 0) return 0;
    return DateTime.fromMillisecondsSinceEpoch(ms).year;
  }

  int compare(AlbumGroup a, AlbumGroup b) {
    if (sortMode == 'songCount') {
      return a.songCount.compareTo(b.songCount);
    }
    if (sortMode == 'artist') {
      return compareArtist(a, b);
    }
    if (sortMode == 'year') {
      return yearOf(a).compareTo(yearOf(b));
    }
    return compareName(a, b);
  }

  sortGroupsWithUnknownFirst<AlbumGroup>(
    groups,
    compare: compare,
    ascending: ascending,
    isUnknown: sortMode == 'year' ? null : (g) => g.name == '未知专辑',
  );
}

void sortArtists(
  List<ArtistGroup> groups,
  String sortMode,
  bool ascending,
  bool filterUnknown,
) {
  if (filterUnknown) {
    groups.removeWhere((g) => g.name == '未知艺术家');
  }

  final compareName = compareByPinyin<ArtistGroup>((group) => group.name);
  int compare(ArtistGroup a, ArtistGroup b) {
    if (sortMode == 'songCount') {
      return a.songCount.compareTo(b.songCount);
    }
    if (sortMode == 'albumCount') {
      return a.albumCount.compareTo(b.albumCount);
    }
    return compareName(a, b);
  }

  sortGroupsWithUnknownFirst<ArtistGroup>(
    groups,
    compare: compare,
    ascending: ascending,
    isUnknown: filterUnknown ? null : (g) => g.name == '未知艺术家',
  );
}
