import 'dart:async';

import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'log/log.dart';

class AppUpdateInfo {
  final String latestVersion;
  final String? releaseName;
  final String? releaseUrl;
  final String? releaseNotes;
  final bool hasUpdate;

  const AppUpdateInfo({
    required this.latestVersion,
    required this.hasUpdate,
    this.releaseName,
    this.releaseUrl,
    this.releaseNotes,
  });
}

class AppUpdateService {
  static const String _logTag = 'AppUpdateService';

  AppUpdateService({Dio? client}) : _dio = client ?? Dio();

  static final AppUpdateService instance = AppUpdateService();

  static const String releasePageUrl =
      'https://github.com/Keduoli03/NagoMusic/releases/latest';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/Keduoli03/NagoMusic/releases/latest';

  final Dio _dio;
  Future<AppUpdateInfo>? _pending;
  static final _releaseTag = RegExp(
    r'^[vV]?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.+-]+)?$',
  );
  static const _tagPath = '/Keduoli03/NagoMusic/releases/tag/';

  String? _cachedVersion;

  /// The running app's clean release version (e.g. "1.3.1"), read from the
  /// platform. The build number is intentionally omitted — it's only a
  /// maintenance counter and shouldn't appear in the displayed version or
  /// affect update comparison.
  Future<String> currentVersion() async {
    final cached = _cachedVersion;
    if (cached != null) return cached;
    try {
      final info = await PackageInfo.fromPlatform();
      final v = info.version.trim();
      _cachedVersion = v.isEmpty ? '0.0.0' : v;
      return _cachedVersion!;
    } catch (e, s) {
      AppLog.instance.w(_logTag, '读取当前应用版本号失败，回退为 0.0.0', e, s);
      return _cachedVersion ?? '0.0.0';
    }
  }

  Future<AppUpdateInfo> checkLatest(String currentVersion) async {
    // Launch and manual checks can overlap. Share only the network result.
    final release = await (_pending ??= _fetchRelease().whenComplete(
      () => _pending = null,
    ));
    return AppUpdateInfo(
      latestVersion: release.latestVersion,
      releaseUrl: release.releaseUrl,
      releaseName: release.releaseName,
      releaseNotes: release.releaseNotes,
      hasUpdate: _compareVersions(release.latestVersion, currentVersion) > 0,
    );
  }

  Future<AppUpdateInfo> _fetchRelease() async {
    try {
      return await _request(useWeb: false);
    } on Exception {
      // GitHub's web redirect works independently of the REST rate limit.
      return _request(useWeb: true);
    }
  }

  Future<AppUpdateInfo> _request({required bool useWeb}) async {
    final token = CancelToken();
    const limit = Duration(seconds: 4);
    final response = await _dio
        .request<Object?>(
          useWeb ? releasePageUrl : latestReleaseApiUrl,
          cancelToken: token,
          options: Options(
            method: useWeb ? 'HEAD' : 'GET',
            headers: const {'User-Agent': 'NagoMusic'},
            followRedirects: false,
            responseType: useWeb ? ResponseType.plain : ResponseType.json,
            validateStatus: (status) =>
                useWeb ? status == 302 || status == 301 : status == 200,
          ),
        )
        .timeout(
          limit,
          onTimeout: () {
            token.cancel();
            throw TimeoutException('检查更新超时', limit);
          },
        );
    String? field(String key) {
      final data = response.data;
      final value = data is Map ? data[key] : null;
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    String? tag;
    if (useWeb) {
      final location = response.headers.value('location') ?? '';
      final uri = Uri.parse(releasePageUrl).resolve(location);
      if (uri.origin == 'https://github.com' && uri.path.startsWith(_tagPath)) {
        tag = uri.path.substring(_tagPath.length);
      }
    } else {
      tag = field('tag_name');
    }
    if (tag == null || !_releaseTag.hasMatch(tag)) {
      throw const FormatException('发布信息缺少有效版本号');
    }
    return AppUpdateInfo(
      latestVersion: _normalizeVersion(tag),
      releaseName: field('name'),
      releaseNotes: field('body'),
      releaseUrl: 'https://github.com$_tagPath$tag',
      hasUpdate: false,
    );
  }

  String _normalizeVersion(String version) {
    final value = version.trim();
    if (value.startsWith('v') || value.startsWith('V')) {
      return value.substring(1);
    }
    return value;
  }

  int _compareVersions(String a, String b) {
    // Compare only the release part (major.minor.patch); ignore any build or
    // prerelease suffix so maintenance builds (e.g. 1.3.1-2 vs 1.3.1) don't
    // register as a new version.
    List<int> release(String v) {
      var s = _normalizeVersion(v);
      final cut = s.indexOf(RegExp(r'[+\-]'));
      if (cut >= 0) s = s.substring(0, cut);
      return s.split('.').map((e) => int.tryParse(e.trim()) ?? 0).toList();
    }

    final left = release(a);
    final right = release(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }
}
