import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/services/artwork_cache_helper.dart';

class _Compressor extends FlutterImageCompressPlatform {
  final started = Completer<void>();
  final resume = Completer<void>();
  int calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Uint8List> compressWithList(
    Uint8List image, {
    int minWidth = 1920,
    int minHeight = 1080,
    int quality = 95,
    int rotate = 0,
    int inSampleSize = 1,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
  }) async {
    calls++;
    if (!started.isCompleted) started.complete();
    await resume.future;
    return image;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'concurrent cover requests share compression and publish a full file',
    () async {
      final dir = await Directory.systemTemp.createTemp('artwork_cache_test_');
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(pathProvider, (_) async => dir.path);
      final compressor = _Compressor();
      final previousCompressor = FlutterImageCompressPlatform.instance;
      FlutterImageCompressPlatform.instance = compressor;
      addTearDown(() async {
        FlutterImageCompressPlatform.instance = previousCompressor;
        messenger.setMockMethodCallHandler(pathProvider, null);
        await dir.delete(recursive: true);
      });

      final bytes = Uint8List.fromList([1, 2, 3]);
      const key = 'same-song';
      final requests = List.generate(
        16,
        (_) =>
            ArtworkCacheHelper.cacheCompressedArtwork(bytes: bytes, key: key),
      );
      await compressor.started.future;
      expect(await ArtworkCacheHelper.cachedPathIfExists(key: key), isNull);
      compressor.resume.complete();

      final paths = await Future.wait(requests);
      expect(paths.toSet(), {
        await ArtworkCacheHelper.cachedPathIfExists(key: key),
      });
      expect(paths.first, isNotNull);
      expect(await File(paths.first!).readAsBytes(), bytes);
      expect(compressor.calls, 1);

      final replacement = await ArtworkCacheHelper.cacheCompressedArtwork(
        bytes: Uint8List.fromList([4]),
        key: key,
        replaceExisting: true,
      );
      expect(replacement, isNotNull);
      expect(replacement, isNot(paths.first));
      final external = await File(
        '${dir.path}/external.jpg',
      ).writeAsBytes(bytes);
      await ArtworkCacheHelper.removeCachedArtworkByPath(external.path);
      expect(await external.exists(), isTrue);

      await ArtworkCacheHelper.removeCachedArtwork(
        key: key,
        currentPath: replacement,
      );
      expect(await File(replacement!).exists(), isFalse);
      expect(await File(paths.first!).exists(), isFalse);
    },
  );
}
