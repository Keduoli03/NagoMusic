import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../src/model/lyric_document.dart';

export '../src/model/lyric_document.dart' show LyricLine, LyricWord, LyricTag;

typedef LyricModel = LyricDocument;

// 单行测量结果
class LineMetrics {
  final LyricLine line;
  final double height;
  final double width;
  final double activeWidth;
  final double activeHeight;
  final double translationWidth;
  final double translationHeight;
  final List<ui.LineMetrics> activeMetrics;
  final List<ui.LineMetrics> metrics;
  final TextPainter textPainter;
  final TextPainter activeTextPainter;
  final TextPainter translationTextPainter;

  final List<WordMetrics>? words;

  LineMetrics({
    required this.line,
    required this.height,
    this.words,
    required this.width,
    required this.activeWidth,
    required this.activeHeight,
    required this.translationWidth,
    required this.translationHeight,
    required this.activeMetrics,
    required this.metrics,
    required this.textPainter,
    required this.activeTextPainter,
    required this.translationTextPainter,
  });

  @override
  String toString() {
    return 'LineMetrics(line: $line, height: $height, width: $width, highlightWidth: $activeWidth, highlightHeight: $activeHeight, translationWidth: $translationWidth, translationHeight: $translationHeight, words: $words)';
  }

  LineMetrics copyWith({
    LyricLine? line,
    double? height,
    double? width,
    double? activeWidth,
    double? activeHeight,
    double? translationWidth,
    double? translationHeight,
    List<ui.LineMetrics>? activeMetrics,
    List<ui.LineMetrics>? metrics,
    TextPainter? textPainter,
    TextPainter? activeTextPainter,
    TextPainter? translationTextPainter,
    List<WordMetrics>? words,
  }) {
    return LineMetrics(
      line: line ?? this.line,
      height: height ?? this.height,
      width: width ?? this.width,
      activeWidth: activeWidth ?? this.activeWidth,
      activeHeight: activeHeight ?? this.activeHeight,
      translationWidth: translationWidth ?? this.translationWidth,
      translationHeight: translationHeight ?? this.translationHeight,
      activeMetrics: activeMetrics ?? this.activeMetrics,
      metrics: metrics ?? this.metrics,
      textPainter: textPainter ?? this.textPainter,
      activeTextPainter: activeTextPainter ?? this.activeTextPainter,
      translationTextPainter:
          translationTextPainter ?? this.translationTextPainter,
      words: words ?? this.words,
    );
  }
}

class WordMetrics {
  final double width;
  final double height;
  final LyricWord word;
  final double highlightWidth;
  final double highlightHeight;

  WordMetrics({
    required this.word,
    required this.width,
    required this.height,
    required this.highlightWidth,
    required this.highlightHeight,
  });

  @override
  String toString() {
    return 'WordMetrics(word: $word, width: $width, height: $height, highlightWidth: $highlightWidth, highlightHeight: $highlightHeight)';
  }
}
