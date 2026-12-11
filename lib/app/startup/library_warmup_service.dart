import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/block_list_service.dart';
import '../services/library_groups.dart';

/// Kicks off idle-time work that pre-computes derived data users are likely
/// to hit within the first few seconds. Everything here is a strict prefetch —
/// if it fails, the page still recomputes on demand.
///
/// Called from `main.dart` after `runApp()`, so it never blocks first frame.
class LibraryWarmupService {
  LibraryWarmupService._();

  static bool _scheduled = false;

  /// Idempotent. Safe to call more than once — extra invocations are no-ops.
  static void scheduleAppStartWarmup() {
    if (_scheduled) return;
    _scheduled = true;
    // Delay past first frame + initial page loads so we don't compete with
    // the paint pipeline for the isolate/main-thread microtask queue.
    Future<void>.delayed(const Duration(milliseconds: 900), () async {
      try {
        await _warmAlbumsAndArtists();
      } catch (_) {
        // Prefetch failures are non-fatal; the pages will recompute on entry.
      }
    });
  }

  static Future<void> _warmAlbumsAndArtists() async {
    final prefs = await SharedPreferences.getInstance();
    final blocks = BlockListService.instance;
    final albumSort = prefs.getString(albumsPrefsSortMode)?.trim();
    final artistSort = prefs.getString(artistsPrefsSortKey)?.trim();
    await LibraryGroups.albums(
      albumSort == null || albumSort.isEmpty
          ? albumsDefaultSortMode
          : albumSort,
      prefs.getBool(albumsPrefsSortAscending) ?? albumsDefaultAscending,
      await blocks.load(albumsPrefsBlockedAlbums),
    );
    await LibraryGroups.artists(
      artistSort == null || artistSort.isEmpty
          ? artistsDefaultSortKey
          : artistSort,
      prefs.getBool(artistsPrefsSortAscending) ?? artistsDefaultAscending,
      prefs.getBool(artistsPrefsFilterUnknown) ?? artistsDefaultFilterUnknown,
      await blocks.load(artistsPrefsBlockedArtists),
    );
  }
}
