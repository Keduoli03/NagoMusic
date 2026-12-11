import 'dart:convert';

/// Lyrico 插件 `manifest.json` 静态描述（兼容 API 1–5）。
class LyricoPluginManifest {
  const LyricoPluginManifest({
    required this.id,
    required this.name,
    required this.versionCode,
    required this.versionName,
    required this.author,
    required this.description,
    required this.apiVersion,
    required this.minHostApiVersion,
    required this.scriptType,
    required this.entry,
    required this.includeDirs,
    required this.capabilities,
    required this.defaultConfig,
    required this.rawJson,
    this.updateUrl,
  });

  final String id;
  final String name;
  final int versionCode;
  final String versionName;
  final String author;
  final String description;
  final int apiVersion;
  final int minHostApiVersion;
  final String scriptType;
  final String entry;
  final List<String> includeDirs;
  final Set<String> capabilities;
  final Map<String, String> defaultConfig;
  final String rawJson;
  final String? updateUrl;

  bool get supportsSearchSongs => capabilities.contains('searchSongs');
  bool get supportsGetLyrics => capabilities.contains('getLyrics');
  bool get supportsSearchCovers => capabilities.contains('searchCovers');

  static LyricoPluginManifest? parse(
    String rawJson, {
    Map<String, String> localeStrings = const {},
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final id = (decoded['id'] ?? '').toString().trim();
      if (id.isEmpty) return null;

      String resolveI18n(dynamic raw, String fallback) {
        final text = (raw ?? '').toString().trim();
        if (text.isEmpty) return fallback;
        if (text.startsWith('@')) {
          final key = text.substring(1);
          return localeStrings[key] ?? fallback;
        }
        return text;
      }

      final caps = <String>{};
      final rawCaps = decoded['capabilities'];
      if (rawCaps is List) {
        for (final item in rawCaps) {
          final s = item.toString().trim();
          if (s.isNotEmpty) caps.add(s);
        }
      }

      final includes = <String>[];
      final rawIncludes = decoded['includeDirs'];
      if (rawIncludes is List) {
        for (final item in rawIncludes) {
          final s = item.toString().trim();
          if (s.isNotEmpty) includes.add(s);
        }
      }

      final defaults = <String, String>{};
      final rawFields = decoded['configFields'];
      if (rawFields is List) {
        for (final f in rawFields) {
          if (f is! Map) continue;
          final k = (f['key'] ?? '').toString().trim();
          if (k.isEmpty) continue;
          final def = f['defaultValue'];
          if (def != null) defaults[k] = def.toString();
        }
      }

      return LyricoPluginManifest(
        id: id,
        name: resolveI18n(decoded['name'], id),
        versionCode: _toInt(decoded['versionCode'], 1),
        versionName: (decoded['versionName'] ?? '1.0.0').toString(),
        author: (decoded['author'] ?? '').toString(),
        description: resolveI18n(decoded['description'], ''),
        apiVersion: _toInt(decoded['apiVersion'], 1),
        minHostApiVersion: _toInt(decoded['minHostApiVersion'], 1),
        scriptType: (decoded['scriptType'] ?? 'script').toString(),
        entry: (decoded['entry'] ?? 'source.js').toString(),
        includeDirs: includes,
        capabilities: caps,
        defaultConfig: defaults,
        rawJson: rawJson,
        updateUrl: decoded['updateUrl']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// 已安装的 Lyrico 插件记录。
class LyricoInstalledPlugin {
  const LyricoInstalledPlugin({
    required this.manifest,
    required this.dirPath,
    required this.enabled,
    required this.sortOrder,
    required this.config,
    this.sourceUrl,
  });

  final LyricoPluginManifest manifest;
  final String dirPath;
  final bool enabled;
  final int sortOrder;
  final Map<String, String> config;
  final String? sourceUrl;

  String get id => manifest.id;
  String get name => manifest.name;

  Map<String, String> get effectiveConfig => {
    ...manifest.defaultConfig,
    ...config,
  };

  LyricoInstalledPlugin copyWith({
    LyricoPluginManifest? manifest,
    String? dirPath,
    bool? enabled,
    int? sortOrder,
    Map<String, String>? config,
    String? sourceUrl,
  }) {
    return LyricoInstalledPlugin(
      manifest: manifest ?? this.manifest,
      dirPath: dirPath ?? this.dirPath,
      enabled: enabled ?? this.enabled,
      sortOrder: sortOrder ?? this.sortOrder,
      config: config ?? this.config,
      sourceUrl: sourceUrl ?? this.sourceUrl,
    );
  }

  Map<String, dynamic> toStorageJson() => {
    'id': id,
    'dirPath': dirPath,
    'enabled': enabled,
    'sortOrder': sortOrder,
    'config': config,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
  };
}

/// 在线订阅源中的一条可安装插件。
class LyricoCatalogItem {
  const LyricoCatalogItem({
    required this.id,
    required this.name,
    required this.versionName,
    required this.versionCode,
    required this.downloadUrl,
    this.description = '',
    this.author = '',
  });

  final String id;
  final String name;
  final String versionName;
  final int versionCode;
  final String downloadUrl;
  final String description;
  final String author;
}

/// Lyrico 插件返回的一条歌曲搜索候选。
class LyricoSongResult {
  const LyricoSongResult({
    required this.id,
    required this.pluginId,
    required this.pluginName,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.date,
    required this.coverUrl,
    required this.fields,
    required this.internal,
  });

  final String id;
  final String pluginId;
  final String pluginName;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String date;
  final String coverUrl;
  final Map<String, String> fields;
  final Map<String, String> internal;

  bool get isUsable => title.isNotEmpty && id.isNotEmpty;

  Map<String, dynamic> toPluginSongRequest() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'date': date,
    'duration': durationMs,
    'sourceId': pluginId,
    'pluginId': pluginId,
    'fields': fields,
    'internal': internal,
  };

  static List<LyricoSongResult> parseList(
    String rawJson, {
    required String pluginId,
    required String pluginName,
  }) {
    final decoded = _tryDecode(rawJson);
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map) {
      final nested =
          decoded['items'] ??
          decoded['results'] ??
          decoded['songs'] ??
          decoded['data'];
      items = nested is List ? nested : const [];
    } else {
      return const [];
    }

    final results = <LyricoSongResult>[];
    for (var i = 0; i < items.length; i++) {
      final raw = items[i];
      if (raw is! Map) continue;
      final obj = raw.cast<String, dynamic>();
      final cover = _firstString(obj, const [
        'picUrl',
        'coverUrl',
        'cover_url',
        'artworkUrl',
      ]);
      final id = _firstString(obj, const ['id', 'songId', 'trackId']);
      final title = _firstString(obj, const ['title', 'name', 'songName']);
      if (id.isEmpty || title.isEmpty) continue;
      final artist = _firstString(obj, const ['artist', 'artists', 'singer']);
      final album = _firstString(obj, const ['album', 'albumName']);
      final date = _firstString(obj, const [
        'year',
        'date',
        'releaseDate',
        'release_date',
      ]);
      final duration = _firstInt(obj, const [
        'duration',
        'durationMs',
        'duration_ms',
      ]);
      final fields = _stringMap(obj['fields'] ?? obj['metadata']);
      final internal = _stringMap(obj['internal']);

      results.add(
        LyricoSongResult(
          id: id,
          pluginId: pluginId,
          pluginName: pluginName,
          title: title,
          artist: artist,
          album: album,
          durationMs: duration,
          date: date,
          coverUrl: cover,
          fields: fields,
          internal: internal,
        ),
      );
    }
    return results;
  }
}

/// Lyrico 插件返回的一份歌词（兼容 structured 逐字/逐行数组与原始 LRC 文本）。
class LyricoLyricsResult {
  const LyricoLyricsResult({
    required this.rawLrc,
    required this.translatedLrc,
    required this.yrc,
  });

  final String rawLrc;
  final String translatedLrc;
  final String yrc;

  bool get isEmpty => rawLrc.trim().isEmpty && yrc.trim().isEmpty;

  /// 输出给 NagoMusic `LyricsRepository` / `LyricsParser` 直接使用的 LRC 文本
  /// （逐字歌词另通过 [yrc] 字段交给 `saveYrcToCache` 单独保存）。
  String toLrc({bool includeTranslation = true}) {
    final base = rawLrc.trim().isNotEmpty ? rawLrc.trim() : yrc.trim();
    if (base.isEmpty) return '';
    final trans = translatedLrc.trim();
    if (!includeTranslation || trans.isEmpty) return base;
    return '$base\n$trans';
  }

  static LyricoLyricsResult? parse(String rawJson) {
    final decoded = _tryDecode(rawJson);
    if (decoded == null) return null;

    if (decoded is String) {
      final text = decoded.trim();
      if (text.isEmpty) return null;
      return LyricoLyricsResult(rawLrc: text, translatedLrc: '', yrc: '');
    }

    if (decoded is List) {
      for (final item in decoded) {
        final parsed = _parseSingle(item);
        if (parsed != null && !parsed.isEmpty) return parsed;
      }
      return null;
    }

    if (decoded is Map) {
      final candidates =
          decoded['items'] ?? decoded['results'] ?? decoded['candidates'];
      if (candidates is List) {
        for (final item in candidates) {
          final parsed = _parseSingle(item);
          if (parsed != null && !parsed.isEmpty) return parsed;
        }
        return null;
      }
      return _parseSingle(decoded);
    }
    return null;
  }

  static LyricoLyricsResult? _parseSingle(dynamic item) {
    if (item is String) {
      final text = item.trim();
      return text.isEmpty
          ? null
          : LyricoLyricsResult(rawLrc: text, translatedLrc: '', yrc: '');
    }
    if (item is! Map) return null;
    final obj = item.cast<String, dynamic>();
    if (obj['notFound'] == true) return null;

    final rawPlain = _firstString(obj, const [
      'rawPlainLrc',
      'raw_plain_lrc',
      'plainLrc',
      'plain_lrc',
      'lrc',
      'originalLrc',
      'original_lrc',
    ]);
    final rawVerbatim = _firstString(obj, const [
      'rawVerbatimLrc',
      'raw_verbatim_lrc',
      'rawEnhancedLrc',
      'raw_enhanced_lrc',
    ]);
    if (rawPlain.isNotEmpty || rawVerbatim.isNotEmpty) {
      return LyricoLyricsResult(
        rawLrc: rawPlain.isNotEmpty ? rawPlain : rawVerbatim,
        translatedLrc: _firstString(obj, const [
          'trans',
          'tlyric',
          'translatedLrc',
        ]),
        yrc: '',
      );
    }

    final originalRaw = obj['original'] ?? obj['lines'];
    if (originalRaw is String && originalRaw.trim().isNotEmpty) {
      return LyricoLyricsResult(
        rawLrc: originalRaw.trim(),
        translatedLrc: '',
        yrc: '',
      );
    }
    if (originalRaw is! List || originalRaw.isEmpty) return null;

    final origLines = _parseCompactLines(originalRaw);
    if (origLines.isEmpty) return null;

    final transRaw =
        obj['translated'] ?? obj['translation'] ?? obj['translations'];
    final transLines = transRaw is List
        ? _parseCompactLines(transRaw)
        : const <_CompactLine>[];

    final hasWordTiming = origLines.any((l) => l.words.length > 1);
    final yrcBuf = StringBuffer();
    final lrcBuf = StringBuffer();

    for (final line in origLines) {
      final fullText = line.words.map((w) => w.text).join();
      if (fullText.trim().isEmpty) continue;
      lrcBuf.writeln('${_formatLrcTime(line.startMs)}$fullText');

      if (hasWordTiming) {
        final dur = (line.endMs - line.startMs).clamp(0, 600000);
        yrcBuf.write('[${line.startMs},$dur]');
        for (final w in line.words) {
          final wDur = (w.endMs - w.startMs).clamp(0, 600000);
          yrcBuf.write('(${w.startMs},$wDur,0)${w.text}');
        }
        yrcBuf.writeln();
      }
    }

    final transBuf = StringBuffer();
    for (final line in transLines) {
      final text = line.words.map((w) => w.text).join().trim();
      if (text.isEmpty) continue;
      transBuf.writeln('${_formatLrcTime(line.startMs)}$text');
    }

    return LyricoLyricsResult(
      rawLrc: lrcBuf.toString().trim(),
      translatedLrc: transBuf.toString().trim(),
      yrc: hasWordTiming ? yrcBuf.toString().trim() : '',
    );
  }

  static List<_CompactLine> _parseCompactLines(List<dynamic> raw) {
    final out = <_CompactLine>[];
    for (final el in raw) {
      if (el is! List || el.length < 3) continue;
      final start = _toInt(el[0], -1);
      if (start < 0) continue;
      final end = _toInt(el[1], start);
      final third = el[2];
      final words = <_CompactWord>[];
      if (third is List) {
        for (final w in third) {
          if (w is! List || w.length < 3) continue;
          final wStart = _toInt(w[0], start);
          final wEnd = _toInt(w[1], end);
          final wText = (w[2] ?? '').toString();
          if (wText.isEmpty) continue;
          words.add(_CompactWord(startMs: wStart, endMs: wEnd, text: wText));
        }
      } else if (third != null) {
        final text = third.toString();
        if (text.isNotEmpty) {
          words.add(_CompactWord(startMs: start, endMs: end, text: text));
        }
      }
      if (words.isNotEmpty) {
        out.add(_CompactLine(startMs: start, endMs: end, words: words));
      }
    }
    return out;
  }

  static String _formatLrcTime(int ms) {
    final safe = ms < 0 ? 0 : ms;
    final minutes = safe ~/ 60000;
    final seconds = (safe % 60000) ~/ 1000;
    final hundredths = (safe % 1000) ~/ 10;
    return '[${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.'
        '${hundredths.toString().padLeft(2, '0')}]';
  }
}

class _CompactLine {
  const _CompactLine({
    required this.startMs,
    required this.endMs,
    required this.words,
  });

  final int startMs;
  final int endMs;
  final List<_CompactWord> words;
}

class _CompactWord {
  const _CompactWord({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final String text;
}

dynamic _tryDecode(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == 'null') return null;
  try {
    return jsonDecode(trimmed);
  } catch (_) {
    return trimmed;
  }
}

int _toInt(dynamic value, int fallback) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

String _firstString(Map<String, dynamic> obj, List<String> keys) {
  for (final k in keys) {
    final v = obj[k];
    if (v == null) continue;
    if (v is String) {
      final t = v.trim();
      if (t.isNotEmpty) return t;
    } else if (v is num) {
      return v.toString();
    } else if (v is List) {
      final joined = v
          .map((item) {
            if (item is String) return item.trim();
            if (item is Map) {
              return _firstString(item.cast<String, dynamic>(), const [
                'name',
                'title',
                'value',
              ]);
            }
            return '';
          })
          .where((s) => s.isNotEmpty)
          .join('/');
      if (joined.isNotEmpty) return joined;
    }
  }
  return '';
}

int _firstInt(Map<String, dynamic> obj, List<String> keys) {
  for (final k in keys) {
    final v = obj[k];
    if (v == null) continue;
    final parsed = _toInt(v, -1);
    if (parsed >= 0) return parsed;
  }
  return 0;
}

Map<String, String> _stringMap(dynamic raw) {
  if (raw is! Map) return const {};
  final out = <String, String>{};
  raw.forEach((k, v) {
    if (k == null || v == null) return;
    out[k.toString()] = v is String ? v : jsonEncode(v);
  });
  return out;
}
