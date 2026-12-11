import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'log/log.dart';
import 'source_visibility_repository.dart';

/// 以 JSON 数组形式存放在 SharedPreferences 中的音乐源仓库基类。
///
/// 子类只需提供 prefs key、id 前缀以及 JSON 编解码方式。
abstract class PrefsSourceRepository<T> {
  PrefsSourceRepository();

  static const String _logTag = 'PrefsSourceRepository';

  /// SharedPreferences 中存放该列表的键。
  String get prefsKey;

  /// [newId] 生成的 id 前缀。
  String get idPrefix;

  T fromJson(Map<String, dynamic> json);

  Map<String, dynamic> toJson(T source);

  String idOf(T source);

  List<T>? _cache;
  Map<String, T>? _byId;

  Future<T?> findById(String id) async {
    if (_byId == null) {
      final loaded = _cache ?? await loadSources();
      _byId ??= _indexSources(_cache ?? loaded);
    }
    return _byId![id];
  }

  Map<String, T> _indexSources(List<T> sources) {
    final index = <String, T>{};
    for (final source in sources) {
      index.putIfAbsent(idOf(source), () => source);
    }
    return index;
  }

  Future<List<T>> loadSources() async {
    final cached = _cache;
    if (cached != null) return cached;

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.trim().isEmpty) {
      _cache = const [];
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final list = decoded
            .whereType<Map>()
            .map((e) => fromJson(e.cast<String, dynamic>()))
            .where((e) => idOf(e).trim().isNotEmpty)
            .toList();
        if (list.isNotEmpty) {
          return _cache = List<T>.unmodifiable(list);
        }
      }
    } catch (e, s) {
      AppLog.instance.e(_logTag, '解析音乐源列表失败: key=$prefsKey', e, s);
    }
    _cache = const [];
    return const [];
  }

  Future<void> saveSources(List<T> sources) async {
    final prefs = await SharedPreferences.getInstance();
    final data = jsonEncode(sources.map(toJson).toList());
    await prefs.setString(prefsKey, data);
    _cache = List<T>.unmodifiable(sources);
    _byId = null;
  }

  Future<void> upsert(T source) async {
    final list = await loadSources();
    final idx = list.indexWhere((e) => idOf(e) == idOf(source));
    final next = [...list];
    if (idx >= 0) {
      next[idx] = source;
    } else {
      next.add(source);
    }
    await saveSources(next);
  }

  Future<void> removeById(String id) async {
    final list = await loadSources();
    final next = list.where((e) => idOf(e) != id).toList();
    await saveSources(next);
    await SourceVisibilityRepository.instance.setEnabled(id, true);
  }

  String newId() => '$idPrefix-${DateTime.now().millisecondsSinceEpoch}';

  /// 丢弃内存缓存，使下次 [loadSources] 重新从 prefs 读取。
  ///
  /// 仅供测试使用：`WebDavSourceRepository.instance` / `NavidromeSourceRepository
  /// .instance` 是进程级单例，活过整个测试文件；`setUp` 里 `setMockInitialValues`
  /// 换掉的是 SharedPreferences 的后备存储，换不掉这层缓存，不重置的话下一个测试
  /// 读到的还是上一个测试留下的旧数据。这里没标 `@visibleForTesting`，理由同
  /// `PrefGroup.resetForTest()`。
  void resetCacheForTest() {
    _cache = null;
    _byId = null;
  }
}
