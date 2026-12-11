import 'dart:convert';

import 'package:flutter/services.dart';

import '../log/log.dart';
import 'lyrico_plugin_models.dart';

/// 与 Android 原生 QuickJS 运行时（`LyricoPluginRuntime.kt`）通信的桥接层。
class LyricoPluginRuntime {
  static const String _logTag = 'LyricoPluginRuntime';
  static const MethodChannel _channel = MethodChannel(
    'com.lanke.nagomusic/lyrico_runtime',
  );

  LyricoPluginRuntime._();

  static final LyricoPluginRuntime instance = LyricoPluginRuntime._();

  Future<List<LyricoSongResult>> searchSongs(
    LyricoInstalledPlugin plugin, {
    required String keyword,
    int page = 1,
    int pageSize = 20,
    String separator = '/',
  }) async {
    if (!plugin.manifest.supportsSearchSongs) return const [];
    final req = {
      'keyword': keyword,
      'page': page < 1 ? 1 : page,
      'pageSize': pageSize.clamp(1, 50),
      'separator': separator,
      'config': plugin.effectiveConfig,
    };
    final raw = await _invoke(plugin, 'searchSongs', req);
    if (raw == null || raw.isEmpty) return const [];
    return LyricoSongResult.parseList(
      raw,
      pluginId: plugin.id,
      pluginName: plugin.name,
    );
  }

  Future<LyricoLyricsResult?> getLyrics(
    LyricoInstalledPlugin plugin, {
    required LyricoSongResult song,
    String? keyword,
  }) async {
    if (!plugin.manifest.supportsGetLyrics) return null;
    final req = {
      'song': song.toPluginSongRequest(),
      'keyword': keyword ?? '${song.title} ${song.artist}'.trim(),
      'page': 1,
      'pageSize': 5,
      'separator': '/',
      'config': plugin.effectiveConfig,
    };
    final raw = await _invoke(plugin, 'getLyrics', req);
    if (raw == null || raw.isEmpty) return null;
    return LyricoLyricsResult.parse(raw);
  }

  Future<List<LyricoSongResult>> searchCovers(
    LyricoInstalledPlugin plugin, {
    required String keyword,
    int page = 1,
    int pageSize = 15,
  }) async {
    if (!plugin.manifest.supportsSearchCovers) return const [];
    final req = {
      'keyword': keyword,
      'page': page < 1 ? 1 : page,
      'pageSize': pageSize.clamp(1, 30),
      'separator': '/',
      'config': plugin.effectiveConfig,
    };
    final raw = await _invoke(plugin, 'searchCovers', req);
    if (raw == null || raw.isEmpty) return const [];
    return LyricoSongResult.parseList(
      raw,
      pluginId: plugin.id,
      pluginName: plugin.name,
    );
  }

  Future<void> clearCache(String pluginId) async {
    try {
      await _channel.invokeMethod<void>('clearCache', {'pluginId': pluginId});
    } catch (_) {}
  }

  Future<String?> _invoke(
    LyricoInstalledPlugin plugin,
    String functionName,
    Map<String, dynamic> request,
  ) async {
    try {
      return await _channel.invokeMethod<String>('invokePlugin', {
        'pluginDir': plugin.dirPath,
        'manifestJson': plugin.manifest.rawJson,
        'functionName': functionName,
        'requestJson': jsonEncode(request),
      });
    } on MissingPluginException {
      // 非 Android 平台或单测环境无原生运行时，静默返回 null。
      return null;
    } catch (e, s) {
      AppLog.instance.w(
        _logTag,
        '调用插件失败 plugin=${plugin.id} fn=$functionName',
        e,
        s,
      );
      return null;
    }
  }
}
