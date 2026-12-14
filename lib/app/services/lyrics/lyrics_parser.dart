import 'dart:math' as math;

import 'package:flutter_lyric/core/lyric_model.dart' as fl;
import 'package:flutter_lyric/flutter_lyric.dart' show YrcParser;

class ParsedLyricLine {
  final Duration? time;
  final String text;
  final String? translation;

  const ParsedLyricLine(this.time, this.text, {this.translation});
}

class LyricsParser {
  static final _basicHan = RegExp(r'[\u4E00-\u9FFF]');
  static final _basicKana = RegExp(r'[\u3040-\u30FF]');
  static final _basicHangul = RegExp(r'[\uAC00-\uD7AF]');
  static final _lineBreak = RegExp(r'\r?\n');
  static final _lrcTime = RegExp(r'\[(\d{1,4}):(\d{2})(?:\.(\d{1,3}))?\]');
  static final _metadataTag = RegExp(r'^\[(ti|ar|al|by|offset):');
  static final _translationSeparator = RegExp(r'\s+(?:/|\|)\s+');
  static final _typographicSpace = RegExp(
    r'[\u00A0\u1680\u2000-\u200B\u202F\u205F\u2060\u3000]',
  );
  static final _repeatedSpace = RegExp(r'\s{2,}');

  static bool _isHanOnly(String text) {
    if (!_basicHan.hasMatch(text)) return false;
    return !_latinLetter.hasMatch(text) &&
        !_basicKana.hasMatch(text) &&
        !_basicHangul.hasMatch(text);
  }

  static bool _isTranslationCandidate(String mainText, String nextText) {
    return _isHanOnly(nextText) && !_isHanOnly(mainText);
  }

  static bool _hasText(String? text) => (text ?? '').trim().isNotEmpty;

  // Two separately-timed lyric lines are effectively never closer than this in
  // real music, so a small tolerance safely pairs an original line with a
  // translation line whose timestamp was rounded slightly differently.
  static const int _mergeToleranceMs = 30;

  /// Merge a second line that shares (or nearly shares) the timestamp of an
  /// existing line. By universal LRC convention the first line at a timestamp
  /// is the original and any following line at the same timestamp is its
  /// translation — regardless of language. We therefore do NOT gate this on a
  /// script heuristic (which broke Chinese-original songs, same-script
  /// translations, and translations containing latin characters) and we never
  /// silently drop the incoming text.
  static void _mergeDuplicateLine(
    List<fl.LyricLine> modelLines,
    int existingIndex,
    fl.LyricLine incoming,
  ) {
    final existing = modelLines[existingIndex];

    // The incoming line carries its own inline translation (e.g. "text / 译").
    // Prefer it only when the existing line has none yet.
    if (_hasText(incoming.translation)) {
      if (_hasText(existing.translation)) return;
      modelLines[existingIndex] = fl.LyricLine(
        start: existing.start,
        end: existing.end ?? incoming.end,
        text: existing.text,
        translation: incoming.translation,
        words: existing.words,
      );
      return;
    }

    // Exact-duplicate line (same text, same time): keep the first, drop the
    // duplicate rather than turning identical text into a "translation".
    if (existing.text.trim() == incoming.text.trim()) return;

    // The existing line already has a translation: this is a third same-time
    // line. Keep it as its own line so nothing is lost.
    if (_hasText(existing.translation)) {
      if (!modelLines.any(
        (l) => l.start == incoming.start && l.text == incoming.text,
      )) {
        modelLines.add(incoming);
      }
      return;
    }

    // Standard case: incoming.text is the translation of the existing line.
    // Preserve the existing line's karaoke words.
    modelLines[existingIndex] = fl.LyricLine(
      start: existing.start,
      end: existing.end ?? incoming.end,
      text: existing.text,
      translation: incoming.text,
      words: existing.words,
    );
  }

  /// Whole-line translation lines are usually emitted at the SAME timestamp as
  /// their original and get merged during parsing. Some lyric sources instead
  /// stamp the translation a fraction of a second after the original (beyond
  /// the tight same-time tolerance), so it survives as its own line: the 译
  /// toggle never appears and the translation shows permanently. This pass
  /// folds such a follower back into its original when it is confidently a
  /// translation — a pure-Chinese line closely following a non-pure-Chinese
  /// original, with no karaoke words and a small time gap.
  static const int _offsetTranslationMaxGapMs = 1500;

  static void _mergeOffsetTranslationLines(List<fl.LyricLine> lines) {
    for (int i = lines.length - 1; i >= 1; i--) {
      final follower = lines[i];
      final original = lines[i - 1];
      if (_hasText(original.translation)) continue;
      if (_hasText(follower.translation)) continue;
      if (follower.words != null && follower.words!.isNotEmpty) continue;
      final followerText = follower.text.trim();
      final originalText = original.text.trim();
      if (followerText.isEmpty || originalText.isEmpty) continue;
      // Only treat a pure-Chinese follower of a non-pure-Chinese original as a
      // translation. This avoids collapsing two ordinary consecutive lyric
      // lines (same language) into a fake original/translation pair.
      if (!_isHanOnly(followerText) || _isHanOnly(originalText)) continue;
      final gap = follower.start.inMilliseconds - original.start.inMilliseconds;
      if (gap < 0 || gap > _offsetTranslationMaxGapMs) continue;
      lines[i - 1] = fl.LyricLine(
        start: original.start,
        end: original.end ?? follower.end,
        text: original.text,
        translation: follower.text,
        words: original.words,
      );
      lines.removeAt(i);
    }
  }

  static MapEntry<String, String?> _splitTranslation(
    String fullText, {
    bool allowLooseSplit = true,
  }) {
    String mainText = fullText;
    String? transText;
    final match = _translationSeparator.firstMatch(fullText);
    if (match != null) {
      mainText = fullText.substring(0, match.start).trim();
      transText = fullText.substring(match.end).trim();
    }
    if (transText == null) {
      if (!allowLooseSplit) {
        return MapEntry(mainText, transText);
      }
      // Lyrics copied from web pages commonly use typographic spaces as the
      // inline original/translation separator. Several of them are visually
      // indistinguishable from U+2009, so accepting only one code point makes
      // the translation silently become part of the main lyric text.
      final splitIdx =
          _typographicSpace.allMatches(fullText).lastOrNull?.start ??
          _repeatedSpace.allMatches(fullText).lastOrNull?.start ??
          _inlineChineseSplitIndex(fullText);
      if (splitIdx >= 0) {
        final left = fullText.substring(0, splitIdx).trim();
        final right = fullText.substring(splitIdx + 1).trim();
        bool onlyHan(String text) =>
            _basicHan.hasMatch(text) &&
            !_basicKana.hasMatch(text) &&
            !_latinLetter.hasMatch(text);
        if (onlyHan(left) && onlyHan(right)) {
          mainText = fullText;
          transText = null;
        } else {
          mainText = left;
          transText = right;
        }
      }
    }
    return MapEntry(mainText, transText);
  }

  // For an inline bilingual line separated by a single ASCII space, return the
  // index of the separator space where everything after it is a pure-Chinese
  // translation and everything before it is a foreign-language original.
  // Returns -1 when the line is not a foreign+Chinese pair (so pure-English,
  // pure-Japanese, or pure-Chinese lines are left untouched).
  static final RegExp _han = RegExp(r'[一-鿿㐀-䶿]');
  static final RegExp _kana = RegExp(r'[぀-ヿ]');
  static final RegExp _latinLetter = RegExp(r'[A-Za-z]');
  static final RegExp _hangul = RegExp(r'[가-힯]');

  static bool _isChineseOnly(String s) =>
      _han.hasMatch(s) &&
      !_kana.hasMatch(s) &&
      !_latinLetter.hasMatch(s) &&
      !_hangul.hasMatch(s);

  static bool _isForeign(String s) =>
      _kana.hasMatch(s) || _latinLetter.hasMatch(s) || _hangul.hasMatch(s);

  static int _inlineChineseSplitIndex(String text) {
    for (int i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) != 0x20) continue;
      final left = text.substring(0, i).trim();
      final right = text.substring(i + 1).trim();
      if (left.isEmpty || right.isEmpty) continue;
      // Earliest space whose remainder is entirely Chinese gives the longest
      // (complete) trailing translation.
      if (_isChineseOnly(right) && _isForeign(left)) {
        return i;
      }
    }
    return -1;
  }

  static Duration _parseTimeMatch(RegExpMatch m) {
    final mm = int.tryParse(m.group(1) ?? '0') ?? 0;
    final ss = int.tryParse(m.group(2) ?? '0') ?? 0;
    final frac = m.group(3);
    int ms = 0;
    if (frac != null) {
      final f = frac.padRight(3, '0');
      ms = int.tryParse(f) ?? 0;
    }
    return Duration(minutes: mm, seconds: ss, milliseconds: ms);
  }

  static (bool, bool) _timestampLayout(String line, List<RegExpMatch> matches) {
    var textBetweenCount = 0;
    for (var i = 1; i < matches.length; i++) {
      if (line
          .substring(matches[i - 1].end, matches[i].start)
          .trim()
          .isNotEmpty) {
        textBetweenCount++;
      }
    }
    return (
      textBetweenCount > 1,
      matches.length == 2 &&
          textBetweenCount == 1 &&
          line.substring(matches.last.end).trim().isEmpty,
    );
  }

  static List<ParsedLyricLine> parseLrc(String lrc) {
    final lines = <ParsedLyricLine>[];
    final lastAtTime = <Duration, int>{};
    // Replacing a line during translation can create an identical pair, so
    // keep occurrence counts when updating the deduplication index.
    final occurrences = <(Duration?, String, String?), int>{};
    void addLine(Duration? time, String text, String? translation) {
      final key = (time, text, translation);
      if (occurrences.containsKey(key)) return;
      occurrences[key] = 1;
      if (time != null) lastAtTime[time] = lines.length;
      lines.add(ParsedLyricLine(time, text, translation: translation));
    }

    final rawLines = lrc.split(_lineBreak).where((e) => e.trim().isNotEmpty);

    for (final raw in rawLines) {
      if (_metadataTag.hasMatch(raw.toLowerCase())) {
        continue;
      }
      final matches = _lrcTime.allMatches(raw).toList();
      final fullText = raw.replaceAll(_lrcTime, '').trim();

      if (fullText.startsWith('/*') ||
          fullText.startsWith('//') ||
          fullText.startsWith('<!')) {
        continue;
      }

      final (hasInterleavedText, isEndTimestampLine) = _timestampLayout(
        raw,
        matches,
      );
      final validMatches = hasInterleavedText || isEndTimestampLine
          ? [matches.first]
          : matches;

      final split = _splitTranslation(fullText);
      final mainText = split.key;
      final transText = split.value;

      if (validMatches.isEmpty) {
        if (mainText.isNotEmpty) addLine(null, mainText, transText);
        continue;
      }
      if (mainText.isEmpty && (transText ?? '').isEmpty) continue;

      for (final match in validMatches) {
        final time = _parseTimeMatch(match);
        final index = lastAtTime[time];
        if (transText == null && index != null) {
          final previous = lines[index];
          if (previous.translation == null &&
              _isTranslationCandidate(previous.text, mainText)) {
            final oldKey = (time, previous.text, null);
            final count = occurrences[oldKey]!;
            if (count == 1) {
              occurrences.remove(oldKey);
            } else {
              occurrences[oldKey] = count - 1;
            }
            final newKey = (time, previous.text, mainText);
            occurrences.update(newKey, (count) => count + 1, ifAbsent: () => 1);
            lines[index] = ParsedLyricLine(
              time,
              previous.text,
              translation: mainText,
            );
            continue;
          }
        }
        addLine(time, mainText, transText);
      }
    }

    lines.sort((a, b) {
      final ta = a.time ?? Duration.zero;
      final tb = b.time ?? Duration.zero;
      return ta.compareTo(tb);
    });
    return lines;
  }

  static List<fl.LyricWord>? _generateWords(
    String text,
    Duration start,
    Duration end,
  ) {
    final startMs = start.inMilliseconds;
    final endMs = end.inMilliseconds;
    final totalMs = math.max(1, endMs - startMs);
    final tokens = _tokenizeForKaraoke(text);
    final count = tokens.length;
    if (count <= 0) return null;
    if (count > 5000) return null;

    final weights = tokens.map((t) => t.weight).toList();
    final weightSum = weights.fold<double>(
      0.0,
      (sum, w) => sum + (w.isFinite ? w : 0.0),
    );
    if (weightSum <= 0) {
      return _fallbackEvenWords(text, start, end);
    }

    final minMs = (totalMs / (count * 3)).floor().clamp(20, 80);
    final maxMs = math.min(
      1600,
      math.max(minMs, (totalMs * 0.45).round().clamp(120, 1600)),
    );

    final durations = List<int>.generate(count, (i) {
      final d = (totalMs * (weights[i] / weightSum)).round();
      return d.clamp(minMs, maxMs);
    });

    var sumMs = durations.fold<int>(0, (s, v) => s + v);
    var diff = totalMs - sumMs;
    if (diff != 0) {
      for (int iter = 0; iter < 8 && diff != 0; iter++) {
        if (diff > 0) {
          final candidates = <int>[];
          for (int i = 0; i < count; i++) {
            if (durations[i] < maxMs) candidates.add(i);
          }
          if (candidates.isEmpty) break;
          final candWeightSum = candidates.fold<double>(
            0.0,
            (s, i) => s + weights[i],
          );
          if (candWeightSum <= 0) break;
          for (final i in candidates) {
            if (diff <= 0) break;
            final share = (diff * (weights[i] / candWeightSum)).floor();
            final add = math.max(1, share);
            final room = maxMs - durations[i];
            final applied = math.min(add, room);
            durations[i] += applied;
            diff -= applied;
          }
        } else {
          final candidates = <int>[];
          for (int i = 0; i < count; i++) {
            if (durations[i] > minMs) candidates.add(i);
          }
          if (candidates.isEmpty) break;
          final candWeightSum = candidates.fold<double>(
            0.0,
            (s, i) => s + weights[i],
          );
          if (candWeightSum <= 0) break;
          for (final i in candidates) {
            if (diff >= 0) break;
            final share = ((-diff) * (weights[i] / candWeightSum)).floor();
            final sub = math.max(1, share);
            final room = durations[i] - minMs;
            final applied = math.min(sub, room);
            durations[i] -= applied;
            diff += applied;
          }
        }
      }

      if (diff != 0) {
        for (int i = 0; i < count && diff != 0; i++) {
          if (diff > 0 && durations[i] < maxMs) {
            durations[i]++;
            diff--;
          } else if (diff < 0 && durations[i] > minMs) {
            durations[i]--;
            diff++;
          }
        }
      }
    }

    final words = <fl.LyricWord>[];
    var accMs = 0;
    for (int i = 0; i < count; i++) {
      final ws = Duration(milliseconds: startMs + accMs);
      accMs += durations[i];
      final isLast = i == count - 1;
      final we = isLast
          ? Duration(milliseconds: endMs)
          : Duration(milliseconds: math.min(endMs, startMs + accMs));
      if (we <= ws) continue;
      words.add(fl.LyricWord(text: tokens[i].text, start: ws, end: we));
    }
    return words.isEmpty ? null : words;
  }

  static List<fl.LyricWord>? _fallbackEvenWords(
    String text,
    Duration start,
    Duration end,
  ) {
    final startMs = start.inMilliseconds;
    final endMs = end.inMilliseconds;
    final totalMs = math.max(1, endMs - startMs);
    final runes = text.runes.toList();
    final len = runes.length;
    if (len <= 0) return null;
    if (len > 5000) return null;
    final words = <fl.LyricWord>[];
    for (int k = 0; k < len; k++) {
      final ch = String.fromCharCode(runes[k]);
      final wordStartMs = startMs + ((totalMs * k) ~/ len);
      final wordEndMs = k == len - 1
          ? endMs
          : startMs + ((totalMs * (k + 1)) ~/ len);
      final ws = Duration(milliseconds: wordStartMs);
      final we = Duration(milliseconds: math.max(wordEndMs, wordStartMs + 1));
      words.add(fl.LyricWord(text: ch, start: ws, end: we));
    }
    return words;
  }

  static bool _isHanCode(int code) =>
      (code >= 0x4E00 && code <= 0x9FFF) || (code >= 0x3400 && code <= 0x4DBF);
  static bool _isKanaCode(int code) => code >= 0x3040 && code <= 0x30FF;
  static bool _isHangulCode(int code) => code >= 0xAC00 && code <= 0xD7AF;
  static bool _isAsciiAlphaNum(int code) =>
      (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A);
  static bool _isWhitespace(int code) =>
      code == 0x20 ||
      code == 0x09 ||
      code == 0x0A ||
      code == 0x0D ||
      code == 0x3000;

  static bool _isPunctuation(int code) {
    const ascii = ",.!?:;'\"()[]{}-";
    if (code <= 0x7F && ascii.contains(String.fromCharCode(code))) {
      return true;
    }
    switch (code) {
      case 0x3001: // 、
      case 0x3002: // 。
      case 0xFF0C: // ，
      case 0xFF0E: // ．
      case 0xFF01: // ！
      case 0xFF1F: // ？
      case 0xFF1A: // ：
      case 0xFF1B: // ；
      case 0x2026: // …
      case 0x2014: // —
        return true;
    }
    return false;
  }

  static double _punctPauseWeight(String s) {
    if (s.isEmpty) return 0.0;
    final c = s.runes.first;
    if (c == 0x3002 || c == 0xFF01 || c == 0xFF1F || c == 0x21 || c == 0x3F) {
      return 0.9;
    }
    if (c == 0x3001 ||
        c == 0xFF0C ||
        c == 0x2C ||
        c == 0x2E ||
        c == 0xFF1B ||
        c == 0xFF1A ||
        c == 0x3B ||
        c == 0x3A) {
      return 0.55;
    }
    if (c == 0x2026 || c == 0x2014) {
      return 0.8;
    }
    return 0.35;
  }

  static double _latinTokenWeight(int length) {
    if (length <= 0) return 0.6;
    final w = 0.55 + 0.14 * length;
    return w.clamp(0.6, 2.8);
  }

  static double _charTokenWeight(int code) {
    if (_isHanCode(code) || _isKanaCode(code) || _isHangulCode(code)) {
      return 1.0;
    }
    if (_isAsciiAlphaNum(code)) {
      return 0.55;
    }
    return 0.9;
  }

  static List<_KaraokeToken> _tokenizeForKaraoke(String text) {
    final runes = text.runes.toList();
    final rawTokens = <_KaraokeToken>[];
    for (int i = 0; i < runes.length;) {
      final code = runes[i];
      if (_isWhitespace(code)) {
        rawTokens.add(_KaraokeToken(String.fromCharCode(code), 0.0));
        i++;
        continue;
      }
      if (_isAsciiAlphaNum(code)) {
        final sb = StringBuffer();
        int j = i;
        while (j < runes.length) {
          final c = runes[j];
          if (_isAsciiAlphaNum(c) || c == 0x27 || c == 0x2019) {
            sb.writeCharCode(c);
            j++;
            continue;
          }
          break;
        }
        final word = sb.toString();
        rawTokens.add(_KaraokeToken(word, _latinTokenWeight(word.length)));
        i = j;
        continue;
      }
      final ch = String.fromCharCode(code);
      rawTokens.add(_KaraokeToken(ch, _charTokenWeight(code)));
      i++;
    }

    final tokens = <_KaraokeToken>[];
    for (final t in rawTokens) {
      if (t.text.isEmpty) continue;
      final code = t.text.runes.first;
      if (_isWhitespace(code)) {
        if (tokens.isEmpty) continue;
        tokens[tokens.length - 1] = tokens.last.copyWith(
          text: tokens.last.text + t.text,
        );
        continue;
      }
      if (_isPunctuation(code)) {
        if (tokens.isEmpty) {
          tokens.add(_KaraokeToken(t.text, math.max(0.2, t.weight)));
        } else {
          tokens[tokens.length - 1] = tokens.last.copyWith(
            text: tokens.last.text + t.text,
            weight: tokens.last.weight + _punctPauseWeight(t.text),
          );
        }
        continue;
      }
      tokens.add(t);
    }

    if (tokens.isEmpty) return const [];
    return tokens;
  }

  static fl.LyricModel buildModelFromRaw(
    String lrc, {
    Duration? songDuration,
    bool predictDuration = true,
    bool forceKaraoke = false,
  }) {
    if (_wordHeader.hasMatch(lrc)) {
      final timed = buildModelFromYrc(lrc, songDuration: songDuration);
      if (timed != null) return timed;
    }
    final modelLines = _parseTimedLrc(lrc);
    if (modelLines.isEmpty) {
      final parsed = parseLrc(lrc);
      final textOnly = parsed.where((e) => e.time == null).toList();
      final count = textOnly.length;
      if (count > 0) {
        final totalMs = (songDuration?.inMilliseconds ?? (count * 3000));
        final rawStepMs = totalMs ~/ count;
        final stepMs = rawStepMs.clamp(1500, 6000);
        for (int i = 0; i < count; i++) {
          final start = Duration(milliseconds: stepMs * i);
          var end = Duration(milliseconds: stepMs * (i + 1));
          if (songDuration != null && i == count - 1) {
            end = songDuration;
          }
          if (end <= start) {
            end = start + const Duration(seconds: 3);
          }
          final line = textOnly[i];
          final text = line.text;
          if (text.isEmpty) continue;
          final words = (forceKaraoke || predictDuration)
              ? _generateWords(text, start, end)
              : null;
          modelLines.add(
            fl.LyricLine(
              start: start,
              end: end,
              text: text,
              translation: line.translation,
              words: words,
            ),
          );
        }
      }
      modelLines.sort((a, b) => a.start.compareTo(b.start));
    }

    final fixedLines = _normalizeLines(
      modelLines,
      songDuration: songDuration,
      forceKaraoke: forceKaraoke,
      predictDuration: predictDuration,
    );

    return fl.LyricModel(lines: fixedLines);
  }

  static List<fl.LyricLine> _parseTimedLrc(String lrc) {
    final modelLines = <fl.LyricLine>[];
    final rawLines = lrc.split(_lineBreak).where((e) => e.trim().isNotEmpty);
    final indexByTime = <int, int>{};

    var latest = -1;
    void addLine(fl.LyricLine line) {
      final ms = line.start.inMilliseconds;
      var index = indexByTime[ms] ?? -1;
      if (index < 0 && ms <= latest + _mergeToleranceMs) {
        // For nearby timestamps, the previous scan selected the most recently
        // inserted line. Exact timestamps always take precedence.
        for (
          var offset = -_mergeToleranceMs;
          offset <= _mergeToleranceMs;
          offset++
        ) {
          index = math.max(index, indexByTime[ms + offset] ?? -1);
        }
      }
      final length = modelLines.length;
      if (index < 0) {
        modelLines.add(line);
      } else {
        _mergeDuplicateLine(modelLines, index, line);
      }
      if (modelLines.length > length) {
        latest = math.max(latest, ms);
        indexByTime[ms] = length;
      }
    }

    for (final raw in rawLines) {
      if (_metadataTag.hasMatch(raw.toLowerCase())) {
        continue;
      }
      final matches = _lrcTime.allMatches(raw).toList();
      if (matches.isEmpty) continue;

      final fullText = matches.length == 1 && matches.first.start == 0
          ? raw.substring(matches.first.end).trim()
          : raw.replaceAll(_lrcTime, '').trim();
      if (fullText.isEmpty) continue;
      if (fullText.startsWith('/*') ||
          fullText.startsWith('//') ||
          fullText.startsWith('<!')) {
        continue;
      }

      final (hasInterleavedText, isEndTimestampLine) = _timestampLayout(
        raw,
        matches,
      );

      final split = _splitTranslation(
        fullText,
        allowLooseSplit: !hasInterleavedText,
      );
      final mainText = split.key;
      final transText = split.value;
      if (mainText.isEmpty) continue;

      if (hasInterleavedText) {
        final timestamps = matches.map(_parseTimeMatch).toList();
        final words = <fl.LyricWord>[];
        for (int i = 0; i < matches.length; i++) {
          final segStart = matches[i].end;
          final segEnd = i + 1 < matches.length
              ? matches[i + 1].start
              : raw.length;
          if (segEnd < segStart) continue;
          final segment = raw.substring(segStart, segEnd);
          if (segment.trim().isEmpty) continue;

          final wordStart = timestamps[i];
          final wordEnd = i + 1 < timestamps.length ? timestamps[i + 1] : null;
          words.add(
            fl.LyricWord(text: segment, start: wordStart, end: wordEnd),
          );
        }

        final lineStart = timestamps.first;
        final lastStart = timestamps.last;
        var tailDuration = timestamps.length >= 2
            ? (lastStart - timestamps[timestamps.length - 2])
            : const Duration(milliseconds: 250);
        if (tailDuration <= Duration.zero) {
          tailDuration = const Duration(milliseconds: 120);
        }
        tailDuration = Duration(
          milliseconds: tailDuration.inMilliseconds.clamp(120, 1200),
        );
        final lineEndCandidate = lastStart + tailDuration;
        final lineEnd = lineEndCandidate > lineStart ? lineEndCandidate : null;

        final incoming = fl.LyricLine(
          start: lineStart,
          end: lineEnd,
          text: mainText,
          translation: transText,
          words: words.isNotEmpty ? words : null,
        );
        addLine(incoming);
      } else {
        final effectiveMatches = isEndTimestampLine ? [matches.first] : matches;
        for (final m in effectiveMatches) {
          final d = _parseTimeMatch(m);
          final incoming = fl.LyricLine(
            start: d,
            text: mainText,
            translation: transText,
          );
          addLine(incoming);
        }
      }
    }

    modelLines.sort((a, b) => a.start.compareTo(b.start));

    _mergeOffsetTranslationLines(modelLines);

    return modelLines;
  }

  static final _wordHeader = RegExp(r'^\s*\[\d+,\d+\]', multiLine: true);
  static final _prefixTiming = RegExp(
    r'^\s*\[\d+,\d+\]\(\d+,\d+,\d+\)',
    multiLine: true,
  );

  // --------------------------------------------------------------- 逐字歌词
  //
  // QQ 音乐的 yrc：
  //
  //   [26400,6050]爱(26400,550)一(26950,1150)个(28100,200)...
  //
  // 行头是 `[行起始ms,行时长ms]`，每个字后面跟 `(起始ms,时长ms)`。
  //
  // **逐字时间是绝对的**（相对整首歌），不是相对行首的偏移 —— 上面那行里第一个
  // 字的起始 26400 就等于行起始。官方文档的示例在这点上有歧义，这里按实际返回的
  // 数据为准。写反的话整首歌的高亮会从第二行开始越跑越偏。
  static final RegExp _yrcLineHeader = RegExp(r'^\[(\d+),(\d+)\]');

  // 字段之间没有分隔符，只能靠括号切。字本身不含括号，所以 `[^()]*` 足够；
  // 有些源会多带一个字段（`(start,dur,0)`），一并容忍掉。
  static final RegExp _yrcToken = RegExp(r'([^()]*)\((\d+),(\d+)(?:,\d+)?\)');

  /// 解析逐字歌词，返回带 [fl.LyricWord] 的行。识别不出行头的行（`[ti:]` 等
  /// 元数据）直接跳过。
  static List<fl.LyricLine> parseYrc(String yrc) {
    // 网易云 YRC 以时间开头，QQ 和本地历史缓存把时间写在字后面。
    if (_prefixTiming.hasMatch(yrc)) {
      try {
        final document = YrcParser().parse(yrc.replaceAll(_lineBreak, '\n'));
        if (document.lines.any((line) => line.words?.isNotEmpty ?? false)) {
          return document.lines;
        }
      } on FormatException {
        // An invalid numeric field must not block the LRC fallback.
      }
      return [];
    }
    final out = <fl.LyricLine>[];
    for (final raw in yrc.split(_lineBreak)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final header = _yrcLineHeader.firstMatch(line);
      if (header == null) continue;

      final lineStartMs = int.tryParse(header.group(1) ?? '') ?? 0;
      final lineDurationMs = int.tryParse(header.group(2) ?? '') ?? 0;
      final body = line.substring(header.end);

      final words = <fl.LyricWord>[];
      final buffer = StringBuffer();
      for (final token in _yrcToken.allMatches(body)) {
        final text = token.group(1) ?? '';
        if (text.isEmpty) continue;
        final startMs = int.tryParse(token.group(2) ?? '');
        final durationMs = int.tryParse(token.group(3) ?? '');
        if (startMs == null || durationMs == null) continue;

        buffer.write(text);
        words.add(
          fl.LyricWord(
            text: text,
            start: Duration(milliseconds: startMs),
            // 时长为 0 的字（个别源会有）给 1ms，否则后面归一化会当成无效区间。
            end: Duration(
              milliseconds: startMs + (durationMs > 0 ? durationMs : 1),
            ),
          ),
        );
      }

      final text = buffer.toString().trim();
      if (text.isEmpty) continue;

      out.add(
        fl.LyricLine(
          start: Duration(milliseconds: lineStartMs),
          end: lineDurationMs > 0
              ? Duration(milliseconds: lineStartMs + lineDurationMs)
              : null,
          text: text,
          words: words.isEmpty ? null : words,
        ),
      );
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// 用逐字歌词建模型；[translationSource] 传普通 LRC（可含翻译），按时间戳把
  /// 翻译贴回来。
  ///
  /// yrc 本身不带翻译，所以翻译只能从另一份普通歌词里取。返回 null 表示这份
  /// yrc 解析不出任何东西，调用方应该退回普通 LRC。
  static fl.LyricModel? buildModelFromYrc(
    String yrc, {
    String? translationSource,
    Duration? songDuration,
  }) {
    final lines = parseYrc(yrc);
    if (lines.isEmpty) return null;

    final withTranslation = _attachTranslations(lines, translationSource);
    return fl.LyricModel(
      lines: _normalizeLines(
        withTranslation,
        songDuration: songDuration,
        // 逐字时间是真的，不需要也不应该再拿启发式覆盖一遍。
        forceKaraoke: false,
        predictDuration: false,
      ),
    );
  }

  static List<fl.LyricLine> _attachTranslations(
    List<fl.LyricLine> lines,
    String? translationSource,
  ) {
    final source = (translationSource ?? '').trim();
    if (source.isEmpty) return lines;

    // 复用普通解析：它已经会把「同时间戳的第二行」合并成 translation，
    // 所以这里拿到的就是配好对的原文/译文。
    final reference = _parseTimedLrc(source);
    // Both timelines are sorted. Keep the cursor at the first candidate in
    // the tolerance window and prefer an exact match over an earlier one.
    final translated = reference
        .where((line) => _hasText(line.translation))
        .toList();
    if (translated.isEmpty) return lines;
    var cursor = 0;
    return lines.map((line) {
      final ms = line.start.inMilliseconds;
      while (cursor < translated.length &&
          translated[cursor].start.inMilliseconds < ms - _mergeToleranceMs) {
        cursor++;
      }
      String? translation;
      for (var i = cursor; i < translated.length; i++) {
        final candidate = translated[i];
        final delta = candidate.start.inMilliseconds - ms;
        if (delta > _mergeToleranceMs) break;
        translation ??= candidate.translation;
        if (delta == 0) {
          translation = candidate.translation;
          break;
        }
      }
      if (translation == null) return line;
      return fl.LyricLine(
        start: line.start,
        end: line.end,
        text: line.text,
        translation: translation.trim(),
        words: line.words,
      );
    }).toList();
  }

  /// 补齐行尾和字尾时间。
  ///
  /// 从 [buildModelFromRaw] 里抽出来给 [buildModelFromYrc] 共用 —— 两条路径产出
  /// 的行都可能缺 end，收尾逻辑没有理由写两份。
  static List<fl.LyricLine> _normalizeLines(
    List<fl.LyricLine> modelLines, {
    required Duration? songDuration,
    required bool forceKaraoke,
    required bool predictDuration,
  }) {
    final fixedLines = <fl.LyricLine>[];
    for (int i = 0; i < modelLines.length; i++) {
      final line = modelLines[i];
      final start = line.start;
      final rawNextStart = (i + 1 < modelLines.length)
          ? modelLines[i + 1].start
          : null;
      final nextStart = (rawNextStart != null && rawNextStart == start)
          ? null
          : rawNextStart;
      final currentEnd = line.end;
      var effectiveEnd =
          (currentEnd != null &&
              currentEnd > start &&
              (nextStart == null || currentEnd <= nextStart))
          ? currentEnd
          : (nextStart ?? songDuration ?? start + const Duration(seconds: 3));
      if (effectiveEnd <= start) {
        effectiveEnd = start + const Duration(seconds: 3);
      }
      final lineMs = (effectiveEnd - start).inMilliseconds;
      final karaokeEndBufferMs = (lineMs * 0.08).round().clamp(60, 220);
      final safeEndForWords = nextStart == null
          ? effectiveEnd
          : Duration(
              milliseconds: (effectiveEnd.inMilliseconds - karaokeEndBufferMs)
                  .clamp(start.inMilliseconds + 1, effectiveEnd.inMilliseconds),
            );

      List<fl.LyricWord>? words = line.words;
      if (currentEnd == effectiveEnd &&
          words != null &&
          words.isNotEmpty &&
          words.every((word) => word.end != null && word.end! > word.start)) {
        fixedLines.add(line);
        continue;
      }
      if (words != null && words.isNotEmpty) {
        final fixedWords = <fl.LyricWord>[];
        for (int w = 0; w < words.length; w++) {
          final word = words[w];
          Duration wordEnd =
              word.end ??
              ((w + 1 < words.length) ? words[w + 1].start : effectiveEnd);
          if (wordEnd <= word.start) {
            wordEnd = word.start + const Duration(milliseconds: 1);
          }
          fixedWords.add(
            fl.LyricWord(text: word.text, start: word.start, end: wordEnd),
          );
        }
        words = fixedWords;
      } else if (forceKaraoke || predictDuration) {
        words = _generateWords(line.text, start, safeEndForWords);
      }

      fixedLines.add(
        fl.LyricLine(
          start: start,
          end: effectiveEnd,
          text: line.text,
          translation: line.translation,
          words: words,
        ),
      );
    }
    return fixedLines;
  }
}

class _KaraokeToken {
  final String text;
  final double weight;

  const _KaraokeToken(this.text, this.weight);

  _KaraokeToken copyWith({String? text, double? weight}) {
    return _KaraokeToken(text ?? this.text, weight ?? this.weight);
  }
}
