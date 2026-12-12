import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/state/settings_player_style_state.dart';
import 'package:nagomusic/app/theme/app_icons.dart';
import 'package:nagomusic/components/player/player_style_preview.dart';
import 'package:nagomusic/pages/player/widgets/particle_cover.dart';
import 'package:nagomusic/pages/player/widgets/player_background.dart';
import 'package:nagomusic/components/player/player_spectrum.dart';

void main() {
  testWidgets(
    'all previews track playback mode, including platform brightness',
    (tester) async {
      final mode = PlayerBackgroundSettings.playbackThemeMode;
      addTearDown(() => mode.value = ThemeMode.system);
      for (final preset in PlayerStylePreset.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 150,
                  child: PlayerStylePreview(preset: preset),
                ),
              ),
            ),
          ),
        );
        for (final choice in [
          ThemeMode.light,
          ThemeMode.dark,
          ThemeMode.system,
        ]) {
          mode.value = choice;
          await tester.pump();
          expect(
            Theme.of(tester.element(find.byType(SpectrumTrace))).brightness,
            choice == ThemeMode.dark ? Brightness.dark : Brightness.light,
            reason: '$preset $choice',
          );
        }
      }
    },
  );
  testWidgets('all nine preview cards fit narrow screens and enlarged text', (
    tester,
  ) async {
    expect(PlayerStylePreset.values, hasLength(9));
    for (final style in PlayerStylePreset.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Center(
                child: SizedBox(
                  width: 120,
                  child: PlayerStylePreview(preset: style),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: style.name);
      expect(find.text('逆光'), findsOneWidget);
    }
  });
  testWidgets('immersive style preview mirrors the live player structure', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 180,
              child: PlayerStylePreview(preset: PlayerStylePreset.immersive),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final particleCover = find.byType(ParticleCover);
    expect(particleCover, findsOneWidget);
    expect(
      Theme.of(tester.element(particleCover)).brightness,
      Brightness.light,
    );
    expect(find.text('逆光'), findsOneWidget);
    expect(find.text('孙燕姿'), findsOneWidget);
    expect(find.text('1:28'), findsOneWidget);
    expect(find.text('4:29'), findsOneWidget);
    expect(find.text('12/80'), findsOneWidget);
    expect(find.byIcon(AppIconsFilled.pause), findsOneWidget);
    expect(find.text('HI-RES'), findsNothing);

    // 卸载预览，确保粒子动画控制器随组件一起正确释放。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
