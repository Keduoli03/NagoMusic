import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/state/settings_state.dart';
import 'package:nagomusic/app/theme/app_accents.dart';
import 'package:nagomusic/app/theme/app_theme.dart';
import 'package:nagomusic/components/common/surface_card.dart';
import 'package:nagomusic/pages/settings/version_info_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _buildTestApp({
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  bool disableAnimations = true,
}) {
  final source = ColorScheme.fromSeed(
    seedColor: AppAccents.fallback.forBrightness(brightness),
    brightness: brightness,
  );
  return MaterialApp(
    theme: buildAppTheme(
      ThemeData(colorScheme: source, useMaterial3: true),
      source,
    ),
    builder: (context, child) {
      final mq = MediaQuery.of(context);
      return MediaQuery(
        data: mq.copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
        ),
        child: child!,
      );
    },
    home: const VersionInfoPage(),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppCacheSettings.onLimitChanged = (_) {};
  });

  testWidgets('流光背景覆盖系统栏，随时间换色，下滑后收为纯色', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 24);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await tester.pumpWidget(_buildTestApp(disableAnimations: false));
    final sky = find.byKey(const ValueKey('about-sky'));
    List<Color> colors() =>
        (tester.widget<DecoratedBox>(sky).decoration as BoxDecoration)
            .gradient!
            .colors;
    expect(
      tester.getRect(sky),
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio),
    );
    final first = colors();
    Color panel() => tester
        .widget<SurfaceCard>(
          find.ancestor(
            of: find.text('检查更新'),
            matching: find.byType(SurfaceCard),
          ),
        )
        .color!;
    expect(panel().a, lessThan(1));
    expect(first.toSet().length, greaterThan(1));
    await tester.pump(const Duration(seconds: 1));
    expect(colors(), isNot(first));
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pump();
    expect(colors().toSet(), hasLength(1));
    expect(panel(), Colors.white);
    expect(
      tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
      Colors.white,
    );
    await tester.pumpAndSettle();
    tester.widget<ListView>(find.byType(ListView)).controller!.jumpTo(0);
    await tester.pump();
    final resumed = colors();
    await tester.pump(const Duration(seconds: 1));
    expect(colors(), isNot(resumed));
    expect(panel().a, lessThan(1));
  });

  testWidgets('关于页展示 Hero 与各分组，滚动后顶栏标题渐显', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    expect(find.text('NagoMusic'), findsOneWidget);
    expect(find.text('应用'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);

    final topBarTitle = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.text('关于'),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(topBarTitle.opacity, 0);

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    final scrolledTopBarTitle = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.text('关于'),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(scrolledTopBarTitle.opacity, 1);
    expect(find.text('开源许可证'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('鸣谢'), 250);
    expect(find.text('鸣谢'), findsOneWidget);
    expect(find.text('简音 (jianyin)'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('开源项目'), 250);
    expect(find.text('开源项目'), findsOneWidget);
    expect(find.text('Flutter'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('调试日志'), 250);
    expect(find.text('调试'), findsOneWidget);
    expect(find.text('调试日志'), findsOneWidget);
  });

  testWidgets('窄屏、深色模式与放大字体下正常排版且无溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _buildTestApp(brightness: Brightness.dark, textScale: 1.35),
    );
    await tester.pumpAndSettle();

    expect(find.text('NagoMusic'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.text('开源许可证'), 200);
    expect(find.text('开源许可证'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('启动时自动检查更新开关可切换状态', (tester) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    final initial = AppLaunchUpdateSettings.autoCheckUpdateOnLaunch.value;
    await tester.ensureVisible(find.text('启动时自动检查更新'));
    await tester.tap(find.text('启动时自动检查更新'));
    await tester.pumpAndSettle();

    expect(AppLaunchUpdateSettings.autoCheckUpdateOnLaunch.value, !initial);
  });
}
