import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/webdav/webdav_source_repository.dart';
import 'package:nagomusic/app/state/settings_cache_state.dart';
import 'package:nagomusic/components/layout/base/app_page_scaffold.dart';
import 'package:nagomusic/pages/settings/gradient_settings_page.dart';
import 'package:nagomusic/pages/settings/lyrics_settings_page.dart';
import 'package:nagomusic/pages/source/webdav/webdav_edit_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const pages = <String, Widget>{
    'lyrics': LyricsSettingsPage(),
    'gradient': GradientSettingsPage(),
    'webdav': WebDavEditPage(
      isAdd: true,
      source: WebDavSource(
        id: 'test',
        name: 'Test drive',
        endpoint: 'https://example.invalid/dav',
        username: '',
        password: '',
        path: '/dav',
      ),
    ),
  };

  for (final entry in pages.entries) {
    testWidgets('${entry.key}: bottom controls clear the player', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final previousLimitHandler = AppCacheSettings.onLimitChanged;
      AppCacheSettings.onLimitChanged = (_) {};
      addTearDown(() => AppCacheSettings.onLimitChanged = previousLimitHandler);
      final showMiniPlayer = entry.key != 'webdav';
      for (final systemBottom in [0.0, 48.0]) {
        for (final keyboard in [0.0, 280.0]) {
          final screen = MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(360, 640),
                viewPadding: EdgeInsets.only(bottom: systemBottom),
                padding: EdgeInsets.only(
                  bottom: keyboard == 0 ? systemBottom : 0,
                ),
                viewInsets: EdgeInsets.only(bottom: keyboard),
              ),
              child: entry.value,
            ),
          );
          final scaffold = find.byType(AppPageScaffold);
          await tester.runAsync(() async {
            await tester.pumpWidget(screen);
            for (
              var frame = 0;
              frame < 100 && scaffold.evaluate().isEmpty;
              frame++
            ) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              await tester.pump(const Duration(milliseconds: 20));
            }
          });
          await tester.pump();
          expect(
            tester.widget<AppPageScaffold>(scaffold).showMiniPlayer,
            showMiniPlayer,
          );
          final list = tester.widget<ListView>(
            find
                .descendant(of: scaffold, matching: find.byType(ListView))
                .first,
          );
          final expected = AppPageScaffold.scrollableBottomPadding(
            tester.element(scaffold),
            showMiniPlayer: showMiniPlayer,
          );
          expect(list.padding?.resolve(TextDirection.ltr).bottom, expected);
        }
      }
    });
  }
}
