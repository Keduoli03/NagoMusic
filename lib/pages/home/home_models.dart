import 'package:flutter/material.dart';

import '../../app/state/song_state.dart';

enum DiscoveryKind { daily, recommended, heart }

/// 一张发现卡的静态配置 + 它对应的歌单，从 build 里拆出来只是为了让三张卡走同一
/// 条渲染路径，不用把 itemBuilder 写成三段 if。
class DiscoverySpec {
  final DiscoveryKind kind;
  final String eyebrow;
  final String title;
  final IconData? icon;
  final Color accent;
  final SongEntity? cover;
  final List<SongEntity> songs;

  const DiscoverySpec({
    required this.kind,
    required this.eyebrow,
    required this.title,
    required this.icon,
    required this.accent,
    required this.cover,
    required this.songs,
  });
}

class QuickLibraryData {
  final String label;
  final String? subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  const QuickLibraryData({
    required this.label,
    this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
  });
}
