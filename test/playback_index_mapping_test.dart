import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：切换播放队列时，逻辑队列下标与 just_audio 播放列表下标不能错位。
///
/// 原因：增量装载只把「用户点的那一首」塞进 just_audio（`initialIndex: 0`），
/// 而 `currentIndexStream` 报的是 **just_audio 播放列表里的物理下标**。旧代码
/// 把这个 0 直接当成逻辑下标，于是点第 50 首时：
///   * 播放页 / 迷你播放条 / 通知栏 全都显示成列表第一首；
///   * 进度条按第一首的时长画，位置也是第一首的 —— 状态全错；
///   * 后台补齐队头之后，物理下标整体右移，显示的又是另一首。
///
/// 修复后 `PlayerService` 在订阅 `currentIndexStream` 时统一走
/// `_logicalIndexFor()` 换算。这个测试钉住两件事：订阅处必须换算，且换算
/// 本身在「单曲 → 补队尾 → 补队头 → 整队列」四种状态下的映射是对的。
void main() {
  test('currentIndexStream 的下标经过换算才写进逻辑队列', () {
    final source = File(
      'lib/app/services/player_service.dart',
    ).readAsStringSync();

    final sub = RegExp(
      r'_indexSub\s*=\s*_player\.currentIndexStream\.listen\(\s*\(?\w+\)?\s*\{'
      r'[\s\S]{0,400}?final idx = _logicalIndexFor\(\w+\);',
    );
    expect(
      sub.hasMatch(source),
      isTrue,
      reason:
          'currentIndexStream 发出的是 just_audio 播放列表里的物理下标，'
          '订阅里必须先用 _logicalIndexFor() 换算再使用',
    );
    expect(
      source,
      isNot(contains('_player.seek(Duration.zero, index: index)')),
      reason: 'skipToIndex 收到的也是逻辑下标，seek 前必须换算成物理下标',
    );
    expect(source, contains('_physicalIndexFor('));
  });

  test('逻辑下标换算在增量加载的四种状态下都正确', () {
    // 点第 50 首起播：just_audio 里只有这一首，物理 0 == 逻辑 50。
    final m = _IndexMapping(queueLength: 100)..begin(50);
    expect(m.toLogical(0), 50);
    expect(m.toLogical(1), isNull, reason: '还没并进去的下标不能映射成别的歌');
    expect(m.toPhysical(50), 0);
    expect(m.toPhysical(0), isNull);

    // 后台把队尾补齐（逻辑 51..99 接到物理 1..49）。
    m.markSuffix(99);
    expect(m.toLogical(0), 50);
    expect(m.toLogical(49), 99);
    expect(m.toPhysical(99), 49);
    expect(m.toLogical(50), isNull, reason: '超出已加载区间');

    // 再把队头补齐（逻辑 0..49 插到物理 0，整条右移）。
    m.markPrefix();
    expect(m.toLogical(0), 0);
    expect(m.toLogical(50), 50);
    expect(m.toLogical(99), 99);
    expect(m.toPhysical(0), 0);

    // 整队列一次性装载（随机播放 / 远跳 / 恢复）：物理下标就是逻辑下标。
    final full = _IndexMapping(queueLength: 5)..setFullyLoaded(5);
    expect(full.toLogical(0), 0);
    expect(full.toLogical(4), 4);
    expect(full.toLogical(5), isNull);

    // 没有走增量加载时，物理下标原样就是逻辑下标。
    final plain = _IndexMapping(queueLength: 5);
    expect(plain.toLogical(3), 3);
  });
}

/// 与 `PlayerService` 里 `_loadedLo/_loadedHi/_loadedAnchor` 三个方法等价的
/// 最小实现，用来把换算规则本身钉死。
class _IndexMapping {
  _IndexMapping({required this.queueLength});

  final int queueLength;
  int? _lo;
  int? _hi;
  int? _anchor;

  void begin(int logicalIndex) {
    _lo = logicalIndex;
    _hi = logicalIndex;
    _anchor = logicalIndex;
  }

  void markSuffix(int logicalHi) {
    if (_lo == null) return;
    _hi = logicalHi;
  }

  void markPrefix() {
    if (_lo == null) return;
    _lo = 0;
    _anchor = 0;
  }

  void setFullyLoaded(int length) {
    _lo = 0;
    _hi = length - 1;
    _anchor = 0;
  }

  int? toLogical(int? physicalIndex) {
    if (physicalIndex == null || physicalIndex < 0) return null;
    final logical = physicalIndex + (_anchor ?? 0);
    final hi = _hi;
    if (logical < 0 || logical >= queueLength) return null;
    if (hi != null && logical > hi) return null;
    return logical;
  }

  int? toPhysical(int logicalIndex) {
    final lo = _lo;
    final hi = _hi;
    if (lo != null && hi != null && (logicalIndex < lo || logicalIndex > hi)) {
      return null;
    }
    return logicalIndex - (_anchor ?? 0);
  }
}
