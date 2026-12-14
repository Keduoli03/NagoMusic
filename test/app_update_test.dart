import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/app_update_service.dart';
import 'package:nagomusic/components/dialog/app_update_dialog.dart';

void main() {
  late Dio client;
  late AppUpdateService service;
  setUp(() {
    client = Dio();
    service = AppUpdateService(client: client);
  });
  tearDown(() => client.close(force: true));

  test('并发检查共用请求，版本比较忽略构建号', () async {
    var calls = 0;
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls++;
          handler.resolve(
            Response(
              requestOptions: options,
              data: {'tag_name': 'v2.1.2', 'body': '更新说明'},
            ),
          );
        },
      ),
    );
    final results = await Future.wait([
      service.checkLatest('2.1.1'),
      service.checkLatest('2.1.2+22'),
    ]);
    expect(calls, 1);
    expect(results.first.hasUpdate, isTrue);
    expect(results.last.hasUpdate, isFalse);
    expect(results.first.releaseNotes, '更新说明');
  });

  test('接口异常时通过官方重定向获取版本，拒绝无效数据', () async {
    var location = 'https://github.com/Keduoli03/NagoMusic/releases/tag/v2.2.0';
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'GET') {
            handler.resolve(
              Response(requestOptions: options, data: {'message': 'invalid'}),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 302,
              headers: Headers.fromMap({
                'location': [location],
              }),
            ),
          );
        },
      ),
    );
    expect((await service.checkLatest('2.1.1')).latestVersion, '2.2.0');
    location = 'https://example.com/Keduoli03/NagoMusic/releases/tag/v9.0.0';
    await expectLater(service.checkLatest('2.1.1'), throwsFormatException);
  });

  testWidgets('网络失败后在同一弹窗重试', (tester) async {
    var offline = true;
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (offline) {
            handler.reject(
              DioException.connectionTimeout(
                timeout: const Duration(seconds: 4),
                requestOptions: options,
              ),
            );
          } else {
            handler.resolve(
              Response(requestOptions: options, data: {'tag_name': 'v2.1.1'}),
            );
          }
        },
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showUpdateCheckDialog(
      tester.element(find.byType(Scaffold)),
      currentVersion: '2.1.1',
      service: service,
      onResult: (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('无法连接更新服务'), findsOneWidget);
    expect(find.byTooltip('复制地址'), findsOneWidget);
    offline = false;
    await tester.tap(find.text('重新检查'));
    await tester.pumpAndSettle();
    expect(find.text('已是最新版本'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('长更新说明在窄屏大字下仍能关闭 $brightness', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: const Scaffold(),
        ),
      );
      showAppUpdateDialog(
        tester.element(find.byType(Scaffold)),
        currentVersion: '2.1.1',
        info: AppUpdateInfo(
          hasUpdate: true,
          latestVersion: '2.1.2',
          releaseNotes: List.filled(20, '- 更新说明').join('\n'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('前往下载').hitTestable(), findsOneWidget);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      expect(find.textContaining('发现新版本'), findsNothing);
    });
  }
}
