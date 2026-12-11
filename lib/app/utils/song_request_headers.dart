import 'dart:convert';

// Remote tracks from the same source often store identical request headers.
const _maxCachedHeaders = 16;
final _decodedHeaders = <String, Map<String, String>>{};

Map<String, String>? decodeSongRequestHeaders(
  String? json, {
  void Function(Object, StackTrace)? onError,
}) {
  final raw = json?.trim();
  if (raw == null || raw.isEmpty) return null;
  final cached = _decodedHeaders[raw];
  if (cached != null) return cached;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    final headers = Map<String, String>.unmodifiable(
      decoded.map((key, value) => MapEntry(key, value.toString())),
    );
    if (_decodedHeaders.length == _maxCachedHeaders) {
      _decodedHeaders.remove(_decodedHeaders.keys.first);
    }
    _decodedHeaders[raw] = headers;
    return headers;
  } catch (error, stackTrace) {
    onError?.call(error, stackTrace);
    return null;
  }
}
