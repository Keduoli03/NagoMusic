import 'package:flutter/foundation.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

import 'webdav_source_repository.dart';
import 'webdav_url.dart';

/// Resolves which of a WebDAV source's configured addresses (primary +
/// alternates, e.g. a LAN address at home and a remote-access tunnel while
/// away) is currently reachable, and rewrites stored URIs to point at it.
///
/// Song identity (see webdav_song_id.dart) is endpoint-agnostic, so callers
/// combine a song's stored path with whatever this resolver says is live
/// right now instead of trusting the host baked into an old stored URI.
class WebDavEndpointResolver {
  WebDavEndpointResolver._internal();

  static final WebDavEndpointResolver instance =
      WebDavEndpointResolver._internal();

  static const _probeTimeoutMs = 4000;
  static const _cacheTtl = Duration(seconds: 45);

  final Map<String, _CachedEndpoint> _cache = {};
  final _inflight = <String, (WebDavSource, List<String>, Future<String?>)>{};

  /// Drops the cached "known good" endpoint for [sourceId], forcing the next
  /// [resolveActiveEndpoint] call to re-probe every configured address.
  void invalidate(String sourceId) {
    _cache.remove(sourceId);
    _inflight.remove(sourceId);
  }

  /// Returns the first reachable endpoint for [source] (its own list of
  /// addresses, primary first), preferring the last-known-good one if it's
  /// still within its cache TTL. If none answer, falls back to the primary
  /// endpoint so callers still get a best-effort URL instead of null.
  /// With [requireAlternates], returns null unless there are distinct addresses
  /// to choose from, so playback can use the stored song URL directly.
  Future<String?> resolveActiveEndpoint(
    WebDavSource source, {
    bool forceRefresh = false,
    bool requireAlternates = false,
  }) async {
    if (forceRefresh) invalidate(source.id);
    if (source.altEndpoints.isEmpty) {
      if (requireAlternates) return null;
      final endpoint = normalizeWebDavEndpoint(source.endpoint);
      return endpoint.isEmpty ? null : endpoint;
    }
    final endpoints = source.allEndpoints;
    if (endpoints.isEmpty) return null;
    if (endpoints.length == 1) {
      return requireAlternates ? null : endpoints.first;
    }

    final cached = _cache[source.id];
    if (cached != null &&
        identical(cached.source, source) &&
        !cached.isExpired &&
        listEquals(cached.endpoints, endpoints)) {
      return cached.endpoint;
    }

    final pending = _inflight[source.id];
    if (pending != null &&
        identical(pending.$1, source) &&
        listEquals(pending.$2, endpoints)) {
      return await pending.$3 ?? endpoints.first;
    }

    _cache.remove(source.id);
    final future = _probeAll(source, endpoints);
    _inflight[source.id] = (source, endpoints, future);
    try {
      final endpoint = await future;
      if (endpoint != null && identical(_inflight[source.id]?.$3, future)) {
        _cache[source.id] = _CachedEndpoint(source, endpoints, endpoint);
      }
      return endpoint ?? endpoints.first;
    } finally {
      if (identical(_inflight[source.id]?.$3, future)) {
        _inflight.remove(source.id);
      }
    }
  }

  Future<String?> _probeAll(WebDavSource source, List<String> endpoints) async {
    final headers = WebDavSourceRepository.instance.buildHeaders(source);
    final probePath = source.path.trim().isEmpty ? '/' : source.path.trim();
    for (final endpoint in endpoints) {
      if (await _probeOne(endpoint, probePath, headers)) return endpoint;
    }
    return null;
  }

  Future<bool> _probeOne(
    String endpoint,
    String path,
    Map<String, String> headers,
  ) async {
    try {
      final client = webdav.newClient(
        endpoint,
        user: '',
        password: '',
        debug: false,
      );
      client.setHeaders(headers);
      client.setConnectTimeout(_probeTimeoutMs);
      client.setSendTimeout(_probeTimeoutMs);
      client.setReceiveTimeout(_probeTimeoutMs);
      var searchPath = path;
      if (!searchPath.startsWith('/')) searchPath = '/$searchPath';
      await client.readDir(searchPath);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Rewrites [originalUri]'s scheme/host/port to [targetEndpoint]'s,
  /// keeping the path and query untouched. Falls back to the original if
  /// either side fails to parse.
  Uri rewriteHost(String originalUri, String targetEndpoint) {
    final original = Uri.tryParse(originalUri);
    final target = Uri.tryParse(normalizeWebDavEndpoint(targetEndpoint));
    if (original == null || target == null || target.host.isEmpty) {
      return Uri.parse(originalUri);
    }
    return original.replace(
      scheme: target.scheme,
      host: target.host,
      port: target.hasPort ? target.port : null,
    );
  }
}

class _CachedEndpoint {
  final WebDavSource source;
  final List<String> endpoints;
  final String endpoint;
  final resolvedAt = DateTime.now();

  _CachedEndpoint(this.source, this.endpoints, this.endpoint);

  bool get isExpired =>
      DateTime.now().difference(resolvedAt) > WebDavEndpointResolver._cacheTtl;
}
