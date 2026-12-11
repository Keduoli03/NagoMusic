import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/lyrico/lyrico_plugin_manager.dart';

void main() {
  test(
    'resolves release manifest assets relative to the manifest URL',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'plugins': [
              {
                'id': 'com.qqmusic.source',
                'name': 'QQ Music',
                'versionName': '0.5.0',
                'versionCode': 11,
                'asset': 'com.qqmusic.source-0.5.0.zip',
              },
            ],
            'assets': ['com.qqmusic.source-0.5.0.zip', 'Lyrico-Plugins.zip'],
          }),
        );
        await request.response.close();
      });

      final baseUrl =
          'http://127.0.0.1:${server.port}/releases/download/v0.5.0';
      final items = await LyricoPluginManager.instance.fetchCatalog(
        '$baseUrl/release-manifest.json',
      );

      expect(items.map((item) => item.downloadUrl), [
        '$baseUrl/Lyrico-Plugins.zip',
        '$baseUrl/com.qqmusic.source-0.5.0.zip',
      ]);
      expect(items.last.id, 'com.qqmusic.source');
      expect(items.last.versionName, '0.5.0');
      expect(items.last.versionCode, 11);
    },
  );
}
