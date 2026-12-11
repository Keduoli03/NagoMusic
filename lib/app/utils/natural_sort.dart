import 'package:lpinyin/lpinyin.dart';

import '../state/song_state.dart';
import 'uri_utils.dart';

String naturalPinyinSortKey(String text, {Map<String, String>? cache}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return '';
  final cached = cache?[trimmed];
  if (cached != null) return cached;
  final pinyin = PinyinHelper.getPinyin(
    trimmed,
    separator: '',
    format: PinyinFormat.WITHOUT_TONE,
  );
  final key = (pinyin.isNotEmpty ? pinyin : trimmed).toLowerCase();
  cache?[trimmed] = key;
  return key;
}

int naturalPinyinCompare(String a, String b, {Map<String, String>? cache}) {
  return naturalCompare(
    naturalPinyinSortKey(a, cache: cache),
    naturalPinyinSortKey(b, cache: cache),
  );
}

int naturalCompare(String a, String b) =>
    _compareLowercase(a.toLowerCase(), b.toLowerCase());

/// Create once per sort so each distinct URI is decoded only once.
Comparator<SongEntity> compareSongFileNames({bool ignoreBlankUri = false}) {
  final keys = <String, String>{};
  String key(SongEntity song) {
    final uri = song.uri;
    if (uri == null) return '';
    return keys.putIfAbsent(uri, () {
      if (ignoreBlankUri && uri.trim().isEmpty) return '';
      return UriUtils.extractFileName(uri).toLowerCase();
    });
  }

  return (a, b) => _compareLowercase(key(a), key(b));
}

int _compareLowercase(String left, String right) {
  var leftIndex = 0;
  var rightIndex = 0;

  while (leftIndex < left.length && rightIndex < right.length) {
    final leftCode = left.codeUnitAt(leftIndex);
    final rightCode = right.codeUnitAt(rightIndex);
    final leftIsDigit = _isAsciiDigit(leftCode);
    final rightIsDigit = _isAsciiDigit(rightCode);

    if (leftIsDigit && rightIsDigit) {
      final leftEnd = _digitRunEnd(left, leftIndex);
      final rightEnd = _digitRunEnd(right, rightIndex);
      final leftTrimmed = _skipLeadingZeroes(left, leftIndex, leftEnd);
      final rightTrimmed = _skipLeadingZeroes(right, rightIndex, rightEnd);
      final leftLength = leftEnd - leftTrimmed;
      final rightLength = rightEnd - rightTrimmed;
      if (leftLength != rightLength) return leftLength.compareTo(rightLength);
      for (var i = 0; i < leftLength; i++) {
        final diff = left
            .codeUnitAt(leftTrimmed + i)
            .compareTo(right.codeUnitAt(rightTrimmed + i));
        if (diff != 0) return diff;
      }
      final rawLength = (leftEnd - leftIndex).compareTo(rightEnd - rightIndex);
      if (rawLength != 0) return rawLength;
      leftIndex = leftEnd;
      rightIndex = rightEnd;
      continue;
    }

    if (leftCode != rightCode) return leftCode.compareTo(rightCode);
    leftIndex += 1;
    rightIndex += 1;
  }

  return (left.length - leftIndex).compareTo(right.length - rightIndex);
}

int _digitRunEnd(String value, int start) {
  var index = start;
  while (index < value.length && _isAsciiDigit(value.codeUnitAt(index))) {
    index += 1;
  }
  return index;
}

int _skipLeadingZeroes(String value, int start, int end) {
  var index = start;
  while (index < end - 1 && value.codeUnitAt(index) == 48) {
    index += 1;
  }
  return index;
}

bool _isAsciiDigit(int code) => code >= 48 && code <= 57;
