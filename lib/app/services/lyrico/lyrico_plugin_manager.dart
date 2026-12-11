import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../log/log.dart';
import 'lyrico_plugin_models.dart';
import 'lyrico_plugin_runtime.dart';

/// Lyrico 搜索源插件管理器：
/// - 持久化已安装插件、启用状态、优先级排序与订阅链接；
/// - 支持从官方 `Replica0110/Lyrico-Plugins` 订阅源拉取目录并一键下载安装；
/// - 支持导入本地 `.zip`（单插件包或 `Lyrico-Plugins.zip` 多插件合集包）；
/// - 向上提供多源并行/按优先级搜歌、取歌词与搜封面能力。
class LyricoPluginManager {
  static const String _logTag = 'LyricoPluginManager';
  static const String _prefsPluginsKey = 'lyrico_installed_plugins_v1';
  static const String _prefsSubsKey = 'lyrico_plugin_subscriptions_v1';

  /// 官方 Lyrico-Plugins 订阅地址。
  static const String officialCatalogUrl =
      'https://github.com/Replica0110/Lyrico-Plugins/releases/latest/download/catalog.json';

  static const String _officialReleaseManifestUrl =
      'https://github.com/Replica0110/Lyrico-Plugins/releases/latest/download/release-manifest.json';

  /// 官方目录和发布清单均不可用时的兜底地址。
  static const String officialReleasesApiUrl =
      'https://api.github.com/repos/Replica0110/Lyrico-Plugins/releases/latest';

  LyricoPluginManager._();

  static final LyricoPluginManager instance = LyricoPluginManager._();

  final ValueNotifier<List<LyricoInstalledPlugin>> plugins =
      ValueNotifier<List<LyricoInstalledPlugin>>(const []);

  final ValueNotifier<List<String>> subscriptionUrls =
      ValueNotifier<List<String>>(const [officialCatalogUrl]);

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      followRedirects: true,
    ),
  );

  bool _loaded = false;
  Future<void>? _loadingFuture;

  List<LyricoInstalledPlugin> get enabledPlugins =>
      plugins.value.where((e) => e.enabled).toList(growable: false);

  Future<void> ensureLoaded() => _loadingFuture ??= _load();

  Future<void> _load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final subs = prefs.getStringList(_prefsSubsKey);
      if (subs != null && subs.isNotEmpty) {
        subscriptionUrls.value = List<String>.unmodifiable(subs);
      }

      final rawList = prefs.getString(_prefsPluginsKey);
      if (rawList != null && rawList.isNotEmpty) {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          final loaded = <LyricoInstalledPlugin>[];
          for (final item in decoded) {
            if (item is! Map) continue;
            final dirPath = (item['dirPath'] ?? '').toString();
            if (dirPath.isEmpty) continue;
            final manifest = await _readManifestFromDir(dirPath);
            if (manifest == null) continue;
            final rawCfg = item['config'];
            final cfg = <String, String>{};
            if (rawCfg is Map) {
              rawCfg.forEach((k, v) {
                if (k != null && v != null) cfg[k.toString()] = v.toString();
              });
            }
            loaded.add(
              LyricoInstalledPlugin(
                manifest: manifest,
                dirPath: dirPath,
                enabled: item['enabled'] != false,
                sortOrder: (item['sortOrder'] is int)
                    ? item['sortOrder'] as int
                    : loaded.length,
                config: cfg,
                sourceUrl: item['sourceUrl']?.toString(),
              ),
            );
          }
          loaded.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
          plugins.value = List<LyricoInstalledPlugin>.unmodifiable(loaded);
        }
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '加载已安装 Lyrico 插件失败', e, s);
    } finally {
      _loaded = true;
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(
        plugins.value.map((e) => e.toStorageJson()).toList(growable: false),
      );
      await prefs.setString(_prefsPluginsKey, encoded);
      await prefs.setStringList(_prefsSubsKey, subscriptionUrls.value);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '保存 Lyrico 插件配置失败', e, s);
    }
  }

  Future<Directory> _pluginsRootDir() async {
    final doc = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(doc.path, 'lyrico_plugins'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<LyricoPluginManifest?> _readManifestFromDir(String dirPath) async {
    final manifestFile = File(p.join(dirPath, 'manifest.json'));
    if (!await manifestFile.exists()) return null;
    final raw = await manifestFile.readAsString();
    final locales = await _readLocalesFromDir(dirPath);
    return LyricoPluginManifest.parse(raw, localeStrings: locales);
  }

  Future<Map<String, String>> _readLocalesFromDir(String dirPath) async {
    for (final name in const [
      'zh-Hans.json',
      'zh-CN.json',
      'zh.json',
      'en.json',
    ]) {
      final file = File(p.join(dirPath, 'locales', name));
      if (!await file.exists()) continue;
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          return decoded.map(
            (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
          );
        }
      } catch (_) {}
    }
    return const {};
  }

  /// 拉取订阅目录。兼容 `catalog.json`、`release-manifest.json` 及 GitHub Releases API。
  Future<List<LyricoCatalogItem>> fetchCatalog(String url) async {
    final target = url.trim();
    if (target.isEmpty) return const [];

    final isOfficial = target == officialCatalogUrl;
    final catalogUrls = isOfficial
        ? [officialCatalogUrl, _officialReleaseManifestUrl]
        : [target];
    for (final catalogUrl in catalogUrls) {
      try {
        final resp = await _dio.get<dynamic>(
          catalogUrl,
          options: Options(responseType: ResponseType.json),
        );
        final parsed = _parseCatalogBody(resp.data, Uri.parse(catalogUrl));
        if (parsed.isNotEmpty) return parsed;
      } on DioException catch (e, s) {
        if (!isOfficial ||
            catalogUrl != officialCatalogUrl ||
            e.response?.statusCode != 404) {
          AppLog.instance.w(_logTag, '拉取插件目录失败 url=$catalogUrl', e, s);
        }
      } catch (e, s) {
        AppLog.instance.w(_logTag, '解析插件目录失败 url=$catalogUrl', e, s);
      }
    }

    if (isOfficial) {
      try {
        final resp = await _dio.get<dynamic>(
          officialReleasesApiUrl,
          options: Options(responseType: ResponseType.json),
        );
        return _parseGitHubReleaseAssets(resp.data);
      } catch (e, s) {
        AppLog.instance.w(_logTag, '回退 GitHub Releases 目录失败', e, s);
      }
    }
    return const [];
  }

  List<LyricoCatalogItem> _parseCatalogBody(dynamic body, Uri catalogUri) {
    final dynamic data = body is String ? jsonDecode(body) : body;
    if (data is! Map) return const [];
    final list = data['plugins'] ?? data['items'] ?? data['assets'];
    if (list is! List) return const [];
    final items = <LyricoCatalogItem>[];
    final isReleaseManifest =
        catalogUri.pathSegments.lastOrNull == 'release-manifest.json';
    final assets = data['assets'];
    const bundleName = 'Lyrico-Plugins.zip';
    if (isReleaseManifest && assets is List && assets.contains(bundleName)) {
      items.add(
        LyricoCatalogItem(
          id: 'Lyrico-Plugins',
          name: _friendlyPluginName('Lyrico-Plugins'),
          versionName: 'latest',
          versionCode: 1,
          downloadUrl: catalogUri.resolve(bundleName).toString(),
          description: '一次性导入全部官方搜索源插件合集',
        ),
      );
    }
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = (raw['id'] ?? '').toString().trim();
      final asset = raw['asset'];
      final assetUrl =
          isReleaseManifest &&
              asset is String &&
              RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*\.zip$').hasMatch(asset)
          ? catalogUri.resolve(asset).toString()
          : '';
      final downloadUrl =
          (raw['downloadUrl'] ??
                  raw['url'] ??
                  raw['browser_download_url'] ??
                  assetUrl)
              .toString()
              .trim();
      if (downloadUrl.isEmpty || !downloadUrl.startsWith('http')) continue;
      items.add(
        LyricoCatalogItem(
          id: id.isNotEmpty ? id : p.basenameWithoutExtension(downloadUrl),
          name: (raw['name'] ?? id).toString().trim(),
          versionName: (raw['versionName'] ?? raw['version'] ?? '1.0.0')
              .toString(),
          versionCode: raw['versionCode'] is int
              ? raw['versionCode'] as int
              : 1,
          downloadUrl: downloadUrl,
          description: (raw['description'] ?? '').toString(),
          author: (raw['author'] ?? '').toString(),
        ),
      );
    }
    return items;
  }

  List<LyricoCatalogItem> _parseGitHubReleaseAssets(dynamic body) {
    final dynamic data = body is String ? jsonDecode(body) : body;
    if (data is! Map) return const [];
    final tag = (data['tag_name'] ?? 'latest').toString();
    final assets = data['assets'];
    if (assets is! List) return const [];
    final items = <LyricoCatalogItem>[];
    for (final raw in assets) {
      if (raw is! Map) continue;
      final name = (raw['name'] ?? '').toString();
      final url = (raw['browser_download_url'] ?? '').toString();
      if (!name.endsWith('.zip') || url.isEmpty) continue;
      final base = name.substring(0, name.length - 4);
      final dash = base.lastIndexOf('-');
      final id = dash > 0 && name != 'Lyrico-Plugins.zip'
          ? base.substring(0, dash)
          : base;
      final ver = dash > 0 && name != 'Lyrico-Plugins.zip'
          ? base.substring(dash + 1)
          : tag;
      items.add(
        LyricoCatalogItem(
          id: id,
          name: _friendlyPluginName(id),
          versionName: ver,
          versionCode: 1,
          downloadUrl: url,
          description: name == 'Lyrico-Plugins.zip'
              ? '一次性导入全部官方搜索源插件合集'
              : '官方 Lyrico 搜索源插件',
          author: 'Replica0110',
        ),
      );
    }
    // 把合集包置顶，方便用户一键全部安装
    items.sort((a, b) {
      if (a.id == 'Lyrico-Plugins') return -1;
      if (b.id == 'Lyrico-Plugins') return 1;
      return a.name.compareTo(b.name);
    });
    return items;
  }

  static String _friendlyPluginName(String id) {
    return switch (id) {
      'Lyrico-Plugins' => '官方全量插件合集',
      'com.qqmusic.source' => 'QQ 音乐',
      'com.neteasecloudmusic.source' => '网易云音乐',
      'com.kugou.source' => '酷狗音乐',
      'com.kuwo.source' => '酷我音乐',
      'com.sodamusic.source' => '汽水音乐',
      'com.lrclib.source' => 'LRCLIB',
      'com.lrcshare.source' => 'LrcShare',
      'com.applemusic.source' => 'Apple Music',
      'com.musicbrainz.source' => 'MusicBrainz',
      _ => id,
    };
  }

  /// 从 URL 下载 `.zip` 并安装其中的一个或多个 Lyrico 插件。
  Future<List<LyricoInstalledPlugin>> installFromUrl(String url) async {
    await ensureLoaded();
    final uri = Uri.tryParse(url);
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.path.startsWith('/Replica0110/Lyrico-Plugins/releases/') &&
        uri.path.endsWith('.zip')) {
      Uint8List? bytes;
      try {
        bytes = await _downloadPluginZip('https://gh-proxy.com/$url');
        ZipDecoder().decodeBytes(bytes, verify: true);
      } catch (e, s) {
        bytes = null;
        AppLog.instance.w(_logTag, '加速下载插件失败，尝试 GitHub 直连', e, s);
      }
      if (bytes != null) return importZipBytes(bytes, sourceUrl: url);
    }
    return importZipBytes(await _downloadPluginZip(url), sourceUrl: url);
  }

  Future<Uint8List> _downloadPluginZip(String url) async {
    final resp = await _dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = resp.data;
    if (bytes == null || bytes.isEmpty) {
      throw StateError('下载插件包失败：响应为空');
    }
    return Uint8List.fromList(bytes);
  }

  /// 从本地 `.zip` 字节流解压校验并安装（支持单插件包和 `Lyrico-Plugins.zip` 多插件包）。
  Future<List<LyricoInstalledPlugin>> importZipBytes(
    Uint8List bytes, {
    String? sourceUrl,
  }) async {
    await ensureLoaded();
    final archive = ZipDecoder().decodeBytes(bytes);

    // 找出压缩包内所有 manifest.json 所在的目录前缀
    final manifestPrefixes = <String>[];
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceAll('\\', '/');
      if (normalized.contains('..') || normalized.startsWith('/')) continue;
      if (normalized == 'manifest.json' ||
          normalized.endsWith('/manifest.json')) {
        final prefix = normalized == 'manifest.json'
            ? ''
            : normalized.substring(
                0,
                normalized.length - 'manifest.json'.length,
              );
        manifestPrefixes.add(prefix);
      }
    }
    if (manifestPrefixes.isEmpty) {
      throw StateError('ZIP 包内未找到有效的 manifest.json');
    }

    final rootDir = await _pluginsRootDir();
    final installed = <LyricoInstalledPlugin>[];
    final current = List<LyricoInstalledPlugin>.from(plugins.value);

    for (final prefix in manifestPrefixes) {
      // 收集该插件前缀下的全部文件
      final pluginFiles = <String, List<int>>{};
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final normalized = file.name.replaceAll('\\', '/');
        if (normalized.contains('..') || normalized.startsWith('/')) continue;
        if (!normalized.startsWith(prefix)) continue;
        final rel = normalized.substring(prefix.length);
        if (rel.isEmpty || rel.startsWith('/')) continue;
        pluginFiles[rel] = file.content;
      }

      final manifestBytes = pluginFiles['manifest.json'];
      if (manifestBytes == null) continue;
      final manifestRaw = utf8.decode(manifestBytes);
      final prelim = LyricoPluginManifest.parse(manifestRaw);
      if (prelim == null) continue;

      final targetDir = Directory(p.join(rootDir.path, prelim.id));
      if (await targetDir.exists()) {
        await targetDir.delete(recursive: true);
      }
      await targetDir.create(recursive: true);

      for (final entry in pluginFiles.entries) {
        final outFile = File(p.join(targetDir.path, entry.key));
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(entry.value, flush: true);
      }

      final resolvedManifest = await _readManifestFromDir(targetDir.path);
      if (resolvedManifest == null) continue;

      final existingIdx = current.indexWhere(
        (e) => e.id == resolvedManifest.id,
      );
      final plugin = LyricoInstalledPlugin(
        manifest: resolvedManifest,
        dirPath: targetDir.path,
        enabled: existingIdx >= 0 ? current[existingIdx].enabled : true,
        sortOrder: existingIdx >= 0
            ? current[existingIdx].sortOrder
            : current.length,
        config: existingIdx >= 0 ? current[existingIdx].config : const {},
        sourceUrl: sourceUrl ?? resolvedManifest.updateUrl,
      );
      if (existingIdx >= 0) {
        current[existingIdx] = plugin;
      } else {
        current.add(plugin);
      }
      await LyricoPluginRuntime.instance.clearCache(plugin.id);
      installed.add(plugin);
    }

    if (installed.isEmpty) {
      throw StateError('ZIP 包内没有可识别的 Lyrico 插件');
    }

    current.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    plugins.value = List<LyricoInstalledPlugin>.unmodifiable(current);
    await _save();
    return installed;
  }

  Future<void> setEnabled(String pluginId, bool enabled) async {
    await ensureLoaded();
    final updated = plugins.value
        .map((e) => e.id == pluginId ? e.copyWith(enabled: enabled) : e)
        .toList(growable: false);
    plugins.value = List<LyricoInstalledPlugin>.unmodifiable(updated);
    await _save();
  }

  Future<void> movePlugin(int oldIndex, int newIndex) async {
    await ensureLoaded();
    final list = List<LyricoInstalledPlugin>.from(plugins.value);
    if (oldIndex < 0 ||
        oldIndex >= list.length ||
        newIndex < 0 ||
        newIndex >= list.length) {
      return;
    }
    final moved = list.removeAt(oldIndex);
    list.insert(newIndex, moved);
    for (var i = 0; i < list.length; i++) {
      list[i] = list[i].copyWith(sortOrder: i);
    }
    plugins.value = List<LyricoInstalledPlugin>.unmodifiable(list);
    await _save();
  }

  Future<void> uninstall(String pluginId) async {
    await ensureLoaded();
    final target = plugins.value.where((e) => e.id == pluginId).firstOrNull;
    if (target == null) return;
    await LyricoPluginRuntime.instance.clearCache(pluginId);
    try {
      final dir = Directory(target.dirPath);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
    final next = plugins.value
        .where((e) => e.id != pluginId)
        .toList(growable: false);
    plugins.value = List<LyricoInstalledPlugin>.unmodifiable(next);
    await _save();
  }

  Future<void> addSubscriptionUrl(String url) async {
    await ensureLoaded();
    final trimmed = url.trim();
    if (trimmed.isEmpty || subscriptionUrls.value.contains(trimmed)) return;
    subscriptionUrls.value = List<String>.unmodifiable([
      ...subscriptionUrls.value,
      trimmed,
    ]);
    await _save();
  }

  /// 按启用插件优先级搜索歌曲；传入 [pluginId] 时仅搜索指定插件。
  Future<List<LyricoSongResult>> searchSongs(
    String keyword, {
    String? pluginId,
    int page = 1,
    int pageSize = 20,
  }) async {
    await ensureLoaded();
    final q = keyword.trim();
    if (q.isEmpty) return const [];

    final targets = enabledPlugins
        .where((p) {
          if (!p.manifest.supportsSearchSongs) return false;
          if (pluginId != null && pluginId.isNotEmpty) return p.id == pluginId;
          return true;
        })
        .toList(growable: false);
    if (targets.isEmpty) return const [];

    final batches = await Future.wait(
      targets.map(
        (plugin) => LyricoPluginRuntime.instance.searchSongs(
          plugin,
          keyword: q,
          page: page,
          pageSize: pageSize,
        ),
      ),
    );
    final merged = <LyricoSongResult>[];
    final seen = <String>{};
    for (final batch in batches) {
      for (final song in batch) {
        final key = '${song.pluginId}::${song.id}';
        if (seen.add(key)) merged.add(song);
      }
    }
    return merged;
  }

  /// 用产生该歌曲结果的同一个插件获取歌词（遵循 Lyrico 同源不混用原则）。
  Future<LyricoLyricsResult?> getLyrics(LyricoSongResult song) async {
    await ensureLoaded();
    final plugin = plugins.value
        .where((e) => e.id == song.pluginId)
        .firstOrNull;
    if (plugin == null || !plugin.manifest.supportsGetLyrics) return null;
    return LyricoPluginRuntime.instance.getLyrics(plugin, song: song);
  }
}
