import 'dart:async';
import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../audio_cache_service.dart';
import '../cache_key.dart';
import '../http_utils.dart';
import 'ogg_vorbis_comment.dart';
import 'probe_handlers.dart';
import 'tag_probe_result.dart';
import 'tag_text_encoding.dart';
import 'wav_id3_metadata.dart';

int? estimateAudioBitrate({required int? fileSize, required int? durationMs}) {
  final bytes = fileSize ?? 0;
  final milliseconds = durationMs ?? 0;
  if (bytes <= 0 || milliseconds <= 0) return null;
  return (bytes * 8 * 1000 / milliseconds).round();
}

class TagProbeService {
  static final TagProbeService instance = TagProbeService._internal();
  TagProbeService._internal();

  static const Map<String, String> _defaultRemoteHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
    'Accept': '*/*',
  };

  final AudioCacheService _audioCache = AudioCacheService.instance;
  final List<ProbeHandler> _probeHandlers = [ProgressiveHeadHandler()];
  Future<Directory>? _supportDirectoryFuture;
  final Dio _dio = Dio(
    BaseOptions(
      followRedirects: false,
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      connectTimeout: const Duration(seconds: 15),
      validateStatus: (code) => code != null && code >= 200 && code < 500,
    ),
  );
  static const int _maxProbeCacheBytes = 80 * 1024 * 1024;
  int _probeWritesSinceEvict = 0;

  static final Map<String, Future<TagProbeResult?>> _inflight = {};
  static final Map<String, Future<File?>> _remoteFileInflight = {};
  static final Map<String, Future<File?>> _remoteTailInflight = {};
  static final Map<String, Future<int?>> _remoteTotalInflight = {};
  static final Map<String, int?> _remoteTotalCache = {};

  Future<Directory> _supportDirectory() {
    return _supportDirectoryFuture ??= getApplicationSupportDirectory();
  }

  Map<String, String>? _effectiveHeaders(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) {
      return Map<String, String>.from(_defaultRemoteHeaders);
    }
    return {
      ...headers,
      if (!headers.containsKey('User-Agent'))
        'User-Agent': _defaultRemoteHeaders['User-Agent']!,
      if (!headers.containsKey('Accept'))
        'Accept': _defaultRemoteHeaders['Accept']!,
    };
  }

  Future<void> clearRemoteCaches({
    required String uri,
    Map<String, String>? headers,
  }) async {
    final u = uri.trim();
    if (u.isEmpty) return;
    final parsed = _parseSafeUri(u);
    if (parsed == null) return;
    if (!(parsed.isScheme('http') || parsed.isScheme('https'))) return;

    try {
      await _audioCache.removeCachedFiles(
        uri: parsed.toString(),
        headers: headers,
      );
    } catch (_) {}
    try {
      await removeRemoteProbeCache(uri: parsed.toString(), headers: headers);
    } catch (_) {}

    final key = '${parsed.toString()}:${_headersKey(headers)}';
    _remoteTotalCache.remove(key);
  }

  Future<int?> remoteTotalBytes({
    required String uri,
    Map<String, String>? headers,
  }) {
    final parsed = _parseSafeUri(uri);
    if (parsed == null) return Future.value(null);
    if (!(parsed.isScheme('http') || parsed.isScheme('https'))) {
      return Future.value(null);
    }
    return _remoteTotalBytes(parsed, headers: headers);
  }

  Future<void> removeRemoteProbeCache({
    required String uri,
    Map<String, String>? headers,
  }) async {
    final parsed = _parseSafeUri(uri);
    if (parsed == null) return;
    if (!(parsed.isScheme('http') || parsed.isScheme('https'))) return;
    try {
      final support = await _supportDirectory();
      final cacheDir = Directory(p.join(support.path, 'tag_probe_cache'));
      final ext = p.extension(parsed.path).isNotEmpty
          ? p.extension(parsed.path)
          : '.mp3';
      final headerKey = _headersKey(headers);
      final name = fnv1a32Hex('remote:${parsed.toString()}:$headerKey');
      final base = File(p.join(cacheDir.path, '$name${ext.toLowerCase()}'));
      final basePart = File('${base.path}.part');
      final tail = File(
        p.join(cacheDir.path, '${name}_tail${ext.toLowerCase()}'),
      );
      final tailPart = File('${tail.path}.part');
      final files = <File>[base, basePart, tail, tailPart];
      for (final f in files) {
        try {
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<TagProbeResult?> probeSongDedup({
    required String uri,
    required bool isLocal,
    Map<String, String>? headers,
    bool includeArtwork = false,
  }) {
    final effectiveHeaders = isLocal ? headers : _effectiveHeaders(headers);
    final headerKey = _headersKey(effectiveHeaders);
    final key =
        '${isLocal ? 'local' : 'remote'}:$uri:$includeArtwork:$headerKey';
    final exist = _inflight[key];
    if (exist != null) return exist;
    final f = probeSong(
      uri: uri,
      isLocal: isLocal,
      headers: effectiveHeaders,
      includeArtwork: includeArtwork,
    );
    _inflight[key] = f;
    f.whenComplete(() => _inflight.remove(key));
    return f;
  }

  Future<TagProbeResult?> probeSong({
    required String uri,
    required bool isLocal,
    Map<String, String>? headers,
    bool includeArtwork = false,
  }) async {
    final u = uri.trim();
    if (u.isEmpty) return null;
    if (isLocal) {
      final file = File(u);
      if (!await file.exists()) return null;
      final result = await _probeFromFile(file, includeArtwork: includeArtwork);
      return _withEstimatedBitrate(result, fileSize: await file.length());
    }

    final parsed = _parseSafeUri(u);
    if (parsed == null) return null;
    if (parsed.isScheme('file')) {
      final file = File(parsed.toFilePath());
      if (!await file.exists()) return null;
      final result = await _probeFromFile(file, includeArtwork: includeArtwork);
      return _withEstimatedBitrate(result, fileSize: await file.length());
    }

    if (parsed.isScheme('http') || parsed.isScheme('https')) {
      final complete = await _audioCache.getCompleteCachedFile(
        uri: parsed.toString(),
        headers: headers,
      );
      if (complete != null) {
        final result = await _probeFromFile(
          complete,
          includeArtwork: includeArtwork,
        );
        return _withEstimatedBitrate(result, fileSize: await complete.length());
      }
      final tmp = await _existingAudioCacheTempFile(parsed, headers: headers);
      if (tmp != null) {
        final parsedTmp = await _probeFromFile(
          tmp,
          includeArtwork: includeArtwork,
        );
        if (parsedTmp != null) {
          if (!includeArtwork && _hasDescriptiveTags(parsedTmp)) {
            return parsedTmp;
          }
          if ((parsedTmp.artwork?.isNotEmpty ?? false)) return parsedTmp;
        }
      }
      final result = await _probeRemoteIncremental(
        parsed,
        headers: headers,
        includeArtwork: includeArtwork,
      );
      return result;
    }

    return null;
  }

  Future<TagProbeResult?> probeLocalBasicTags({required String uri}) async {
    final u = uri.trim();
    if (u.isEmpty) return null;
    final file = File(u);
    if (!await file.exists()) return null;
    final result = await _probeFromFile(
      file,
      includeArtwork: false,
      includeLyrics: false,
    );
    return _withEstimatedBitrate(result, fileSize: await file.length());
  }

  TagProbeResult? _withEstimatedBitrate(
    TagProbeResult? result, {
    required int? fileSize,
  }) {
    if (result == null || (result.bitrate ?? 0) > 0) return result;
    final bitrate = estimateAudioBitrate(
      fileSize: fileSize ?? result.fileSize,
      durationMs: result.durationMs,
    );
    if (bitrate == null) return result;
    return TagProbeResult(
      title: result.title,
      artist: result.artist,
      album: result.album,
      durationMs: result.durationMs,
      bitrate: bitrate,
      sampleRate: result.sampleRate,
      fileSize: result.fileSize ?? fileSize,
      format: result.format,
      artwork: result.artwork,
      lyrics: result.lyrics,
      trackNumber: result.trackNumber,
      discNumber: result.discNumber,
    );
  }

  Future<TagProbeResult?> _probeRemoteIncremental(
    Uri uri, {
    Map<String, String>? headers,
    required bool includeArtwork,
  }) async {
    const steps = <int>[512 * 1024, 2 * 1024 * 1024, 4 * 1024 * 1024];

    final totalBytes = await _remoteTotalBytes(uri, headers: headers);
    if (p.extension(uri.path).toLowerCase() == '.wav') {
      return _probeRemoteWav(
        uri,
        headers: headers,
        includeArtwork: includeArtwork,
        totalBytes: totalBytes,
      );
    }
    TagProbeResult? best;

    final cached = await _existingRemoteCacheFile(uri, headers: headers);
    if (cached != null) {
      final parsed = await _probeFromFile(
        cached,
        includeArtwork: includeArtwork,
      );
      if (parsed != null) {
        final normalized = await _normalizeRemoteResult(
          uri: uri,
          file: cached,
          totalBytes: totalBytes,
          parsed: parsed,
        );
        if (!includeArtwork) return normalized;
        if ((normalized.artwork?.isNotEmpty ?? false)) return normalized;
        best = normalized;
      }
    }

    for (final maxBytes in steps) {
      final file = await _downloadPartialCached(
        uri,
        headers: headers,
        maxBytes: maxBytes,
      );
      if (file == null) break;
      final parsed = await _probeFromFile(file, includeArtwork: includeArtwork);
      if (parsed == null) {
        // For OGG files, partial probing often fails due to structure.
        // If we suspect it's an OGG (via extension), try downloading larger chunks or full file logic
        // But here we continue to next step (larger chunk)
        continue;
      }
      final normalized = await _normalizeRemoteResult(
        uri: uri,
        file: file,
        totalBytes: totalBytes,
        parsed: parsed,
      );
      if (!includeArtwork) return normalized;
      if ((normalized.artwork?.isNotEmpty ?? false)) return normalized;
      best = normalized;
    }

    // Only fetch a 2 MB tail if we still lack basic tags or artwork on formats
    // that store tags at the end of the file (e.g. MP3 ID3v1/APE, M4A/MP4 moov).
    final extLower = p.extension(uri.path).toLowerCase();
    final mayHaveTailTags =
        extLower.isEmpty ||
        extLower == '.mp3' ||
        extLower == '.m4a' ||
        extLower == '.mp4' ||
        extLower == '.aac' ||
        extLower == '.alac';
    if (best == null || mayHaveTailTags) {
      final tail = await _downloadTailCached(
        uri,
        headers: headers,
        maxBytes: 2 * 1024 * 1024,
      );
      if (tail != null) {
        final parsed = await _probeFromFile(
          tail,
          includeArtwork: includeArtwork,
        );
        if (parsed != null) {
          final normalized = await _normalizeRemoteResult(
            uri: uri,
            file: tail,
            totalBytes: totalBytes,
            parsed: parsed,
          );
          if (!includeArtwork) return normalized;
          if ((normalized.artwork?.isNotEmpty ?? false)) return normalized;
          best = best ?? normalized;
        }
      }
    }

    // Check special handlers for fallback (e.g. OGG full download)
    for (final handler in _probeHandlers) {
      if (handler.canHandle(uri.path)) {
        final res = await handler.probe(
          uri: uri,
          headers: headers,
          includeArtwork: includeArtwork,
          totalBytes: totalBytes,
          currentBest: best,
          audioCache: _audioCache,
          prober: _probeFromFile,
          downloadPartial: (maxBytes) =>
              _downloadPartialCached(uri, headers: headers, maxBytes: maxBytes),
        );
        if (res != null) return res;
      }
    }

    return best;
  }

  Future<TagProbeResult?> _probeRemoteWav(
    Uri uri, {
    Map<String, String>? headers,
    required bool includeArtwork,
    required int? totalBytes,
  }) async {
    final head = await _downloadPartialCached(
      uri,
      headers: headers,
      maxBytes: 64 * 1024,
    );
    final headResult = head == null
        ? null
        : await _probeFromFile(head, includeArtwork: false);

    final tail = await _downloadTailCached(
      uri,
      headers: headers,
      maxBytes: 2 * 1024 * 1024,
    );
    final tailResult = tail == null
        ? null
        : await _probeFromFile(tail, includeArtwork: includeArtwork);

    final merged = _mergeProbeResults(tailResult, headResult);
    if (merged == null) return null;
    return _normalizeRemoteResult(
      uri: uri,
      file: tail ?? head!,
      totalBytes: totalBytes,
      parsed: merged,
    );
  }

  bool _hasDescriptiveTags(TagProbeResult result) {
    return (result.title?.trim().isNotEmpty ?? false) ||
        (result.artist?.trim().isNotEmpty ?? false) ||
        (result.album?.trim().isNotEmpty ?? false);
  }

  TagProbeResult? _mergeProbeResults(
    TagProbeResult? primary,
    TagProbeResult? fallback,
  ) {
    if (primary == null) return fallback;
    if (fallback == null) return primary;
    return TagProbeResult(
      title: primary.title ?? fallback.title,
      artist: primary.artist ?? fallback.artist,
      album: primary.album ?? fallback.album,
      durationMs: primary.durationMs ?? fallback.durationMs,
      bitrate: primary.bitrate ?? fallback.bitrate,
      sampleRate: primary.sampleRate ?? fallback.sampleRate,
      fileSize: primary.fileSize ?? fallback.fileSize,
      format: primary.format ?? fallback.format,
      artwork: primary.artwork ?? fallback.artwork,
      lyrics: primary.lyrics ?? fallback.lyrics,
      trackNumber: primary.trackNumber ?? fallback.trackNumber,
      discNumber: primary.discNumber ?? fallback.discNumber,
    );
  }

  Future<int?> _remoteTotalBytes(Uri uri, {Map<String, String>? headers}) {
    final key = '${uri.toString()}:${_headersKey(headers)}';
    final cached = _remoteTotalCache[key];
    if (cached != null && cached > 0) return Future.value(cached);
    final inflight = _remoteTotalInflight[key];
    if (inflight != null) return inflight;
    final f = _remoteTotalBytesInner(uri, headers: headers);
    _remoteTotalInflight[key] = f;
    f.whenComplete(() => _remoteTotalInflight.remove(key));
    return f;
  }

  Future<int?> _remoteTotalBytesInner(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    int? fromHeaders(Headers h) {
      final contentRange = h.value('content-range');
      if (contentRange != null && contentRange.isNotEmpty) {
        final match = RegExp(
          r'bytes\s+\d+-\d+/(\d+|\*)',
        ).firstMatch(contentRange);
        final total = match?.group(1);
        if (total != null && total != '*') {
          return int.tryParse(total);
        }
      }
      final contentLength = h.value('content-length');
      if (contentLength != null && contentLength.isNotEmpty) {
        return int.tryParse(contentLength);
      }
      return null;
    }

    try {
      final res = await HttpUtils.fetchWithManualRedirect<void>(
        _dio,
        uri,
        options: Options(
          method: 'HEAD',
          receiveTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
          headers: {...?headers, 'Accept-Encoding': 'identity'},
        ),
      );
      final status = res.statusCode ?? 0;
      if (status >= 200 && status < 400) {
        final total = fromHeaders(res.headers);
        if (total != null && total > 0) {
          final key = '${uri.toString()}:${_headersKey(headers)}';
          _remoteTotalCache[key] = total;
          return total;
        }
      }
    } catch (_) {}

    try {
      final res = await HttpUtils.fetchWithManualRedirect<ResponseBody>(
        _dio,
        uri,
        options: Options(
          method: 'GET',
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
          headers: {
            ...?headers,
            'Range': 'bytes=0-0',
            'Accept-Encoding': 'identity',
          },
        ),
      );
      try {
        await res.data?.stream.drain<void>();
      } catch (_) {}
      final status = res.statusCode ?? 0;
      if (status >= 200 && status < 400) {
        final total = fromHeaders(res.headers);
        if (total != null && total > 0) {
          final key = '${uri.toString()}:${_headersKey(headers)}';
          _remoteTotalCache[key] = total;
          return total;
        }
      }
    } catch (_) {}

    return null;
  }

  Future<TagProbeResult> _normalizeRemoteResult({
    required Uri uri,
    required File file,
    required int? totalBytes,
    required TagProbeResult parsed,
  }) async {
    int size = 0;
    try {
      size = await file.length();
    } catch (_) {
      size = 0;
    }

    final format = (parsed.format ?? '').trim().toUpperCase();
    final isProbablyPartial = totalBytes != null && totalBytes > 0 && size > 0
        ? size < totalBytes
        : false;

    final keepDurationEvenIfPartial = format == 'FLAC' || format == 'WAV';
    int? durationMs = parsed.durationMs;
    var fileSize = parsed.fileSize;
    if (isProbablyPartial) {
      fileSize = totalBytes;
    }

    if (isProbablyPartial && !keepDurationEvenIfPartial) {
      final total = totalBytes;
      final bitrate = parsed.bitrate;
      if (bitrate != null && bitrate > 0) {
        final estimatedMs = ((total * 8) * 1000 / bitrate).round();
        if (durationMs == null || durationMs <= 0) {
          durationMs = estimatedMs;
        } else {
          final expectedBytes = ((durationMs / 1000.0) * bitrate / 8.0);
          final ratio = expectedBytes <= 0 ? 0 : (expectedBytes / total);
          if (ratio < 0.6 || ratio > 1.6) {
            durationMs = estimatedMs;
          }
        }
      } else {
        durationMs = null;
      }
    }

    final bitrate = (parsed.bitrate ?? 0) > 0
        ? parsed.bitrate
        : estimateAudioBitrate(
            fileSize: totalBytes ?? fileSize,
            durationMs: durationMs,
          );

    if (durationMs == parsed.durationMs &&
        fileSize == parsed.fileSize &&
        bitrate == parsed.bitrate) {
      return parsed;
    }

    return TagProbeResult(
      title: parsed.title,
      artist: parsed.artist,
      album: parsed.album,
      durationMs: durationMs,
      bitrate: bitrate,
      sampleRate: parsed.sampleRate,
      fileSize: fileSize,
      format: parsed.format,
      artwork: parsed.artwork,
      lyrics: parsed.lyrics,
      trackNumber: parsed.trackNumber,
      discNumber: parsed.discNumber,
    );
  }

  Future<TagProbeResult?> _probeFromFile(
    File file, {
    required bool includeArtwork,
    bool includeLyrics = true,
  }) async {
    // Tag parsing reads + decodes the file synchronously; run it on a background
    // isolate so library scans and song changes never jank the UI thread.
    final raw = await compute(
      _readMetadataIsolate,
      _IsolateProbeInput(path: file.path, includeArtwork: includeArtwork),
    );
    if (raw == null) return null;

    final lyrics = includeLyrics ? _normalizeLyrics(raw.lyrics) : null;
    return TagProbeResult(
      title: raw.title,
      artist: raw.artist,
      album: raw.album,
      durationMs: raw.durationMs,
      bitrate: raw.bitrate,
      sampleRate: raw.sampleRate,
      fileSize: raw.fileSize,
      format: raw.format,
      artwork: raw.artwork,
      lyrics: lyrics,
      trackNumber: raw.trackNumber,
      discNumber: raw.discNumber,
    );
  }

  String? _normalizeLyrics(String? raw) {
    final t = (raw ?? '').replaceFirst(RegExp('^\uFEFF'), '').trim();
    if (t.isEmpty) return null;
    final collapsed = _collapseAdjacent(t);
    final deduped = _collapseRepeated(collapsed);
    final out = deduped.trim();
    return out.isEmpty ? null : out;
  }

  String _collapseAdjacent(String content) {
    final lines = content.split(RegExp(r'\r?\n'));
    if (lines.length < 2) return content;
    final out = <String>[];
    String? last;
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) {
        out.add(line);
        last = null;
        continue;
      }
      if (t == last) continue;
      out.add(line);
      last = t;
    }
    return out.join('\n');
  }

  String _collapseRepeated(String content) {
    final t = content.trim().replaceFirst(RegExp('^\uFEFF'), '');
    if (t.isEmpty) return content;
    final lines = t.split(RegExp(r'\r?\n'));
    final check = lines.map((e) => e.trim()).toList();
    final n = lines.length;
    if (n < 2) return content;
    final pi = List<int>.filled(n, 0);
    for (int i = 1; i < n; i++) {
      var j = pi[i - 1];
      while (j > 0 && check[i] != check[j]) {
        j = pi[j - 1];
      }
      if (check[i] == check[j]) {
        j++;
      }
      pi[i] = j;
    }
    final period = n - pi[n - 1];
    if (period > 0 && n % period == 0 && n ~/ period >= 2) {
      return lines.sublist(0, period).join('\n');
    }
    return content;
  }

  String _repairUrlForBrokenPercentEscapes(String input) {
    final s = input.trim();
    if (s.isEmpty) return s;
    final sb = StringBuffer();

    bool isWs(int cu) => cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D;
    bool isHex(int cu) =>
        (cu >= 0x30 && cu <= 0x39) ||
        (cu >= 0x41 && cu <= 0x46) ||
        (cu >= 0x61 && cu <= 0x66);

    var i = 0;
    while (i < s.length) {
      final cu = s.codeUnitAt(i);
      if (cu == 0x25) {
        sb.writeCharCode(cu);
        i += 1;
        var got = 0;
        while (i < s.length && got < 2) {
          final next = s.codeUnitAt(i);
          if (isWs(next)) {
            i += 1;
            continue;
          }
          if (!isHex(next)) break;
          sb.writeCharCode(next);
          got += 1;
          i += 1;
        }
        continue;
      }
      if (cu == 0x0A || cu == 0x0D || cu == 0x09) {
        i += 1;
        continue;
      }
      if (cu == 0x20) {
        sb.write('%20');
        i += 1;
        continue;
      }
      sb.writeCharCode(cu);
      i += 1;
    }
    return sb.toString();
  }

  Uri? _parseSafeUri(String uriStr) {
    final raw = _repairUrlForBrokenPercentEscapes(uriStr);
    if (raw.isEmpty) return null;
    final parsed = Uri.tryParse(raw) ?? Uri.tryParse(Uri.encodeFull(raw));
    if (parsed == null) return null;
    if (!(parsed.isScheme('http') || parsed.isScheme('https'))) return parsed;
    String decodeRepeatedly(String input) {
      var cur = input;
      for (var i = 0; i < 4; i++) {
        try {
          final next = Uri.decodeComponent(cur);
          if (next == cur) break;
          cur = next;
        } catch (_) {
          break;
        }
      }
      return cur;
    }

    final segments = parsed.pathSegments.map((seg) {
      if (seg.isEmpty) return seg;
      return decodeRepeatedly(seg);
    }).toList();
    return parsed.replace(pathSegments: segments);
  }

  String _headersKey(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return '';
    final entries = headers.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => '${e.key}=${e.value}').join('&');
  }

  Future<File?> _existingRemoteCacheFile(
    Uri uri, {
    Map<String, String>? headers,
    bool tail = false,
  }) async {
    try {
      final support = await _supportDirectory();
      final cacheDir = Directory(p.join(support.path, 'tag_probe_cache'));
      final ext = p.extension(uri.path).isNotEmpty
          ? p.extension(uri.path)
          : '.mp3';
      final headerKey = _headersKey(headers);
      final name = fnv1a32Hex('remote:${uri.toString()}:$headerKey');
      final suffix = tail ? '_tail' : '';
      final out = File(
        p.join(cacheDir.path, '$name$suffix${ext.toLowerCase()}'),
      );
      if (!await out.exists()) return null;
      final size = await out.length();
      if (size <= 0) return null;
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<File?> _existingAudioCacheTempFile(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    try {
      final support = await _supportDirectory();
      final cacheDir = Directory(p.join(support.path, 'audio_cache'));
      final ext = p.extension(uri.path).isNotEmpty
          ? p.extension(uri.path)
          : '.mp3';
      final headerKey = _headersKey(headers);
      final name = fnv1a32Hex('audio:${uri.toString()}:$headerKey');
      final complete = File(p.join(cacheDir.path, '$name${ext.toLowerCase()}'));

      final tmp = File('${complete.path}.tmp');
      if (await tmp.exists()) {
        final size = await tmp.length();
        if (size > 0) return tmp;
      }

      final part = File('${complete.path}.part');
      if (await part.exists()) {
        final size = await part.length();
        if (size > 0) return part;
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  Future<File?> _downloadPartialCached(
    Uri uri, {
    Map<String, String>? headers,
    required int maxBytes,
  }) async {
    final headerKey = _headersKey(headers);
    final key = 'remote:${uri.toString()}:$headerKey:$maxBytes';
    final inflight = _remoteFileInflight[key];
    if (inflight != null) return inflight;
    final f = _downloadPartialCachedInner(
      uri,
      headers: headers,
      maxBytes: maxBytes,
    );
    _remoteFileInflight[key] = f;
    f.whenComplete(() => _remoteFileInflight.remove(key));
    return f;
  }

  Future<File?> _downloadPartialCachedInner(
    Uri uri, {
    Map<String, String>? headers,
    required int maxBytes,
  }) async {
    try {
      final support = await _supportDirectory();
      final cacheDir = Directory(p.join(support.path, 'tag_probe_cache'));
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      final ext = p.extension(uri.path).isNotEmpty
          ? p.extension(uri.path)
          : '.mp3';
      final headerKey = _headersKey(headers);
      final name = fnv1a32Hex('remote:${uri.toString()}:$headerKey');
      final out = File(p.join(cacheDir.path, '$name${ext.toLowerCase()}'));
      final tmp = File('${out.path}.part');

      int currentSize = 0;
      if (await out.exists()) {
        try {
          currentSize = await out.length();
        } catch (_) {
          currentSize = 0;
        }
      }

      if (currentSize >= maxBytes) return out;

      final start = currentSize < 0 ? 0 : currentSize;
      final end = maxBytes - 1;
      final range = 'bytes=$start-$end';
      final cancelToken = CancelToken();
      Response<ResponseBody> res;
      try {
        res = await HttpUtils.fetchWithManualRedirect<ResponseBody>(
          _dio,
          uri,
          cancelToken: cancelToken,
          options: Options(
            method: 'GET',
            responseType: ResponseType.stream,
            headers: {
              ...?headers,
              'Range': range,
              'Accept-Encoding': 'identity',
            },
          ),
        );
      } catch (_) {
        return currentSize > 0 ? out : null;
      }

      final status = res.statusCode ?? 0;
      final body = res.data;
      if (body == null) return currentSize > 0 ? out : null;
      if (status >= 400) return currentSize > 0 ? out : null;

      var effectiveStart = start;
      var mode = effectiveStart == 0 ? FileMode.write : FileMode.append;
      var target = out;
      if (status == 200) {
        effectiveStart = 0;
        mode = FileMode.write;
      }
      if (mode == FileMode.write) {
        target = tmp;
      }

      final remaining = maxBytes - effectiveStart;
      if (remaining <= 0) return out;

      if (target == tmp && await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }

      final sink = target.openWrite(mode: mode);
      var written = 0;
      try {
        await for (final chunk in body.stream) {
          if (chunk.isEmpty) continue;
          final left = remaining - written;
          if (left <= 0) {
            cancelToken.cancel();
            break;
          }
          if (chunk.length <= left) {
            sink.add(chunk);
            written += chunk.length;
          } else {
            sink.add(chunk.sublist(0, left));
            written += left;
            cancelToken.cancel();
            break;
          }
        }
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) {
        } else {
          rethrow;
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (target == tmp) {
        final sizeNow = await tmp.length();
        if (sizeNow <= 0) return null;
        if (await out.exists()) {
          try {
            await out.delete();
          } catch (_) {}
        }
        try {
          await tmp.rename(out.path);
        } catch (_) {
          try {
            await tmp.copy(out.path);
            await tmp.delete();
          } catch (_) {}
        }
      }

      final sizeNow = await out.length();
      if (sizeNow <= 0) return null;
      _probeWritesSinceEvict++;
      if (_probeWritesSinceEvict >= 20) {
        _probeWritesSinceEvict = 0;
        unawaited(_evictProbeCacheIfNeeded(cacheDir));
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<void> _evictProbeCacheIfNeeded(Directory cacheDir) async {
    try {
      if (!await cacheDir.exists()) return;
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in cacheDir.list(
        recursive: false,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        if (entity.path.endsWith('.part')) continue;
        final stat = await entity.stat();
        if (stat.size <= 0) continue;
        entries.add((file: entity, size: stat.size, modified: stat.modified));
        total += stat.size;
      }
      if (total <= _maxProbeCacheBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (total <= _maxProbeCacheBytes) break;
        try {
          await entry.file.delete();
          total -= entry.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<File?> _downloadTailCached(
    Uri uri, {
    Map<String, String>? headers,
    required int maxBytes,
  }) async {
    final headerKey = _headersKey(headers);
    final key = 'remote_tail:${uri.toString()}:$headerKey:$maxBytes';
    final inflight = _remoteTailInflight[key];
    if (inflight != null) return inflight;
    final f = _downloadTailCachedInner(
      uri,
      headers: headers,
      maxBytes: maxBytes,
    );
    _remoteTailInflight[key] = f;
    f.whenComplete(() => _remoteTailInflight.remove(key));
    return f;
  }

  Future<File?> _downloadTailCachedInner(
    Uri uri, {
    Map<String, String>? headers,
    required int maxBytes,
  }) async {
    try {
      final existing = await _existingRemoteCacheFile(
        uri,
        headers: headers,
        tail: true,
      );
      if (existing != null) return existing;

      final support = await _supportDirectory();
      final cacheDir = Directory(p.join(support.path, 'tag_probe_cache'));
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      final ext = p.extension(uri.path).isNotEmpty
          ? p.extension(uri.path)
          : '.mp3';
      final headerKey = _headersKey(headers);
      final name = fnv1a32Hex('remote:${uri.toString()}:$headerKey');
      final out = File(
        p.join(cacheDir.path, '${name}_tail${ext.toLowerCase()}'),
      );
      final tmp = File('${out.path}.part');

      final cancelToken = CancelToken();
      Response<ResponseBody> res;
      try {
        res = await HttpUtils.fetchWithManualRedirect<ResponseBody>(
          _dio,
          uri,
          cancelToken: cancelToken,
          options: Options(
            method: 'GET',
            responseType: ResponseType.stream,
            headers: {
              ...?headers,
              'Range': 'bytes=-$maxBytes',
              'Accept-Encoding': 'identity',
            },
          ),
        );
      } catch (_) {
        return null;
      }

      final body = res.data;
      if (body == null) return null;
      final status = res.statusCode ?? 0;
      if (status >= 400) return null;
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }

      final sink = tmp.openWrite(mode: FileMode.write);
      var written = 0;
      try {
        await for (final chunk in body.stream) {
          if (chunk.isEmpty) continue;
          final left = maxBytes - written;
          if (left <= 0) {
            cancelToken.cancel();
            break;
          }
          if (chunk.length <= left) {
            sink.add(chunk);
            written += chunk.length;
          } else {
            sink.add(chunk.sublist(0, left));
            written += left;
            cancelToken.cancel();
            break;
          }
        }
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) {
        } else {
          rethrow;
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      final sizeNow = await tmp.length();
      if (sizeNow <= 0) return null;
      if (await out.exists()) {
        try {
          await out.delete();
        } catch (_) {}
      }
      try {
        await tmp.rename(out.path);
      } catch (_) {
        try {
          await tmp.copy(out.path);
          await tmp.delete();
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return null;
    }
  }
}

class _IsolateProbeInput {
  final String path;
  final bool includeArtwork;

  const _IsolateProbeInput({required this.path, required this.includeArtwork});
}

String? _nonEmptyTop(String? v) {
  final t = (v ?? '').trim();
  return t.isEmpty ? null : t;
}

/// Runs on a background isolate via [compute]. Returns un-normalized lyrics;
/// the caller normalizes them on the main isolate (cheap string work).
TagProbeResult? _readMetadataIsolate(_IsolateProbeInput input) {
  final path = input.path;
  var ext = p.extension(path).replaceAll('.', '').toLowerCase();
  if (ext == '0gg') ext = 'ogg';
  final isOgg = ext == 'ogg' || ext == 'oga' || ext == 'opus';
  final isWav = ext == 'wav';

  int fileSize = 0;
  try {
    fileSize = File(path).statSync().size;
  } catch (_) {}

  // The bundled reader's OGG support is fragile (cover/lyrics in
  // METADATA_BLOCK_PICTURE/LYRICS Vorbis comments that span pages), so it may
  // throw or come back without artwork/lyrics. Treat its failure as non-fatal
  // for OGG and supplement with our own Vorbis-comment extractor below.
  AudioMetadata? meta;
  try {
    meta = readMetadata(File(path), getImage: input.includeArtwork);
  } catch (_) {
    meta = null;
  }

  String? title = _nonEmptyTop(meta?.title);
  String? artist = _nonEmptyTop(meta?.artist);
  String? album = _nonEmptyTop(meta?.album);
  int? durationMs = meta?.duration?.inMilliseconds;
  var bitrate = meta?.bitrate;
  var sampleRate = meta?.sampleRate;
  String? lyrics = meta?.lyrics;
  int? trackNumber = meta?.trackNumber;
  int? discNumber = meta?.discNumber;
  Uint8List? artwork;
  if (input.includeArtwork &&
      meta != null &&
      meta.pictures.isNotEmpty &&
      meta.pictures.first.bytes.isNotEmpty) {
    artwork = meta.pictures.first.bytes;
  }

  if (isOgg) {
    final needsArtwork = input.includeArtwork && artwork == null;
    final needsLyrics = (lyrics == null || lyrics.trim().isEmpty);
    final needsTags = title == null || artist == null || album == null;
    if (needsArtwork || needsLyrics || needsTags) {
      final extra = extractOggVorbisComments(
        path,
        includeArtwork: input.includeArtwork,
      );
      if (extra != null) {
        title ??= _nonEmptyTop(extra.title);
        artist ??= _nonEmptyTop(extra.artist);
        album ??= _nonEmptyTop(extra.album);
        if (input.includeArtwork &&
            artwork == null &&
            extra.artwork != null &&
            extra.artwork!.isNotEmpty) {
          artwork = extra.artwork;
        }
        if ((lyrics == null || lyrics.trim().isEmpty) &&
            extra.lyrics != null &&
            extra.lyrics!.trim().isNotEmpty) {
          lyrics = extra.lyrics;
        }
      }
    }
  }

  if (isWav) {
    final technical = extractWavTechnicalMetadata(path);
    durationMs = technical?.durationMs ?? durationMs;
    sampleRate = technical?.sampleRate ?? sampleRate;
    // audio_metadata_reader exposes the WAV fmt byte rate as `bitrate`.
    // TagProbeResult and the UI use bits per second for every other format.
    bitrate =
        technical?.bitrate ??
        (bitrate != null && bitrate > 0 ? bitrate * 8 : null);

    final extra =
        extractWavId3Metadata(path, includeArtwork: input.includeArtwork) ??
        extractWavId3MetadataFromTail(
          path,
          includeArtwork: input.includeArtwork,
        );
    if (extra != null) {
      // Prefer ID3 because LIST/INFO is often limited to a system code page and
      // can contain a lossy duplicate of the Unicode ID3 title.
      title = _nonEmptyTop(extra.title) ?? title;
      artist = _nonEmptyTop(extra.artist) ?? artist;
      album = _nonEmptyTop(extra.album) ?? album;
      trackNumber = extra.trackNumber ?? trackNumber;
      discNumber = extra.discNumber ?? discNumber;
      if (input.includeArtwork &&
          extra.artwork != null &&
          extra.artwork!.isNotEmpty) {
        artwork = extra.artwork;
      }
      if (extra.lyrics != null && extra.lyrics!.trim().isNotEmpty) {
        lyrics = extra.lyrics;
      }
    }
  }

  // Nothing parseable at all → behave like the old null result.
  if (meta == null &&
      title == null &&
      artist == null &&
      album == null &&
      artwork == null &&
      (lyrics == null || lyrics.trim().isEmpty) &&
      durationMs == null &&
      bitrate == null &&
      sampleRate == null) {
    return null;
  }

  final format = ext.isNotEmpty ? ext.toUpperCase() : null;
  return TagProbeResult(
    // Last line of defence against mojibake. Our own ID3 parser sniffs the
    // encoding, but audio_metadata_reader decodes RIFF INFO and ID3 by the
    // declared charset, which Chinese taggers routinely get wrong — those
    // strings arrive here already mangled and bytes are long gone, so the only
    // remaining fix is to reverse the bad decode.
    title: repairMojibake(title),
    artist: repairMojibake(artist),
    album: repairMojibake(album),
    durationMs: durationMs,
    bitrate: bitrate,
    sampleRate: sampleRate,
    fileSize: fileSize > 0 ? fileSize : null,
    format: format,
    artwork: artwork,
    lyrics: repairMojibake(lyrics),
    trackNumber: trackNumber,
    discNumber: discNumber,
  );
}
