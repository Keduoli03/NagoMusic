import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/state/settings_cache_state.dart';
import 'package:nagomusic/app/state/settings_player_style_state.dart';
import 'package:nagomusic/pages/player/player_page.dart';
import 'package:nagomusic/components/player/player_composition.dart';
import 'package:nagomusic/components/player/theme_stage.dart';
import 'package:nagomusic/components/player/player_style_grid.dart';
import 'package:nagomusic/pages/player/widgets/player_background.dart';
import 'package:nagomusic/app/theme/player_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('clock accent retains cover hue and lifts dark covers', () {
    for (final color in [Colors.deepOrange, Colors.indigo, Colors.teal]) {
      final accent = PlayerArt.dialAccent(color);
      expect(
        HSLColor.fromColor(accent).hue,
        closeTo(HSLColor.fromColor(color).hue, 1),
      );
      expect(accent.computeLuminance(), greaterThan(.3));
    }
    expect(
      HSLColor.fromColor(PlayerArt.dialAccent(Colors.black)).saturation,
      lessThan(.06),
    );
  });
  testWidgets(
    'clock keeps long and Latin lyrics horizontal and falls back to artwork',
    (tester) async {
      const cover = Key('fallback-art');
      for (final line in ['一段需要横排展示的很长很长的歌词', 'When the sun goes down', '']) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 320,
                height: 380,
                child: ThemeStage(
                  style: PlayerStylePreset.pendolo,
                  cover: const SizedBox(key: cover),
                  lines: line.isEmpty ? const [] : [line],
                ),
              ),
            ),
          ),
        );
        expect(
          line.isEmpty ? find.byKey(cover) : find.text(line),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'pendolo starts at the top and centers metadata independently of favorite width',
    (tester) async {
      const stage = Key('clock');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 600,
              child: PlayerComposition(
                style: PlayerStylePreset.pendolo,
                title: 'Title',
                artist: 'Artist',
                favorite: SizedBox.square(dimension: 24),
                stage: SizedBox.expand(key: stage),
                controls: SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      expect(tester.getTopLeft(find.byKey(stage)).dy, 0);
      for (final text in ['Title', 'Artist']) {
        expect(tester.getCenter(find.text(text)).dx, closeTo(180, .5));
      }
    },
  );
  testWidgets(
    'switching all player themes preserves the player at large text and in landscape',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      AppCacheSettings.onLimitChanged = (bytes) {};
      addTearDown(() => AppCacheSettings.onLimitChanged = null);
      await PlayerStyleSettings.ensureLoaded();
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final size in [
        const Size(320, 568),
        const Size(1024, 640),
        const Size(720, 320),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: size.width > 900 ? ThemeData.dark() : ThemeData.light(),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.6),
                  disableAnimations: true,
                ),
                child: const PlayerPage(),
              ),
            ),
          ),
        );
        for (final style in PlayerStylePreset.values) {
          await PlayerStyleSettings.setStylePreset(style);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.byTooltip('播放器外观'), findsOneWidget);
          expect(find.text('正在播放'), findsNothing);
          expect(tester.takeException(), isNull, reason: '$size $style');
        }
      }
      tester.view.physicalSize = const Size(360, 740);
      await tester.pump();
      await tester.tap(find.byTooltip('播放器外观'));
      await tester.pumpAndSettle();
      final lastCard = find.byType(PlayerStyleCard).last;
      expect(lastCard.hitTestable(), findsNothing);
      await tester.drag(
        find
            .ancestor(
              of: find.byType(PlayerStyleGrid),
              matching: find.byType(ListView),
            )
            .first,
        const Offset(0, -2000),
      );
      await tester.pumpAndSettle();
      expect(lastCard.hitTestable(), findsOneWidget);
      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();
      expect(PlayerBackgroundSettings.playbackThemeMode.value, ThemeMode.light);
      expect(
        Theme.of(
          tester.element(find.byType(PlayerComposition).first),
        ).brightness,
        Brightness.light,
      );
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(PlayerBackgroundSettings.playbackThemeMode.value, ThemeMode.dark);
      expect(
        Theme.of(
          tester.element(find.byType(PlayerComposition).first),
        ).brightness,
        Brightness.dark,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
