import 'pref_entry.dart';

class PlayerStyleCapabilities {
  const PlayerStyleCapabilities({
    this.customBottomActions = false,
    this.motion = false,
    this.fullBleed = false,
  });
  final bool customBottomActions;
  final bool motion;
  final bool fullBleed;
}

enum PlayerStylePreset {
  classic(
    '经典',
    '圆角封面与迷你歌词',
    PlayerStyleCapabilities(customBottomActions: true),
  ),
  poster('海报歌词', '全幅封面与渐隐歌词', PlayerStyleCapabilities(fullBleed: true)),
  immersive('星尘', '沉浸点阵与双语歌词', PlayerStyleCapabilities(fullBleed: true)),
  magazine('杂志排版', '衬线标题与留白', PlayerStyleCapabilities()),
  vinyl('黑胶唱机', '旋转唱片与唱臂', PlayerStyleCapabilities(motion: true)),
  cassette('卡带', '双盘芯与封面贴纸', PlayerStyleCapabilities(motion: true)),
  silk('丝绸封面', '起伏的专辑织纹', PlayerStyleCapabilities(motion: true)),
  planet('粒子星球', '环绕流动的粒子', PlayerStyleCapabilities(motion: true)),
  pendolo('时针', '机械刻度与弧形歌词', PlayerStyleCapabilities(motion: true));

  const PlayerStylePreset(this.label, this.description, this.capabilities);
  final String label;
  final String description;
  final PlayerStyleCapabilities capabilities;
}

class PlayerStyleSettings {
  static final stylePreset = PrefEntry.enumeration<PlayerStylePreset>(
    'player_style_preset',
    values: PlayerStylePreset.values,
    defaultValue: PlayerStylePreset.classic,
  );
  static final motion = {
    for (final style in PlayerStylePreset.values.where(
      (style) => style.capabilities.motion,
    ))
      style: PrefEntry.boolean(
        'player_motion_${style.name}',
        defaultValue: true,
      ),
  };
  static final thinTrack = PrefEntry.boolean('player_thin_track');
  static final spectrum = PrefEntry.boolean('player_spectrum');
  static final lyricsWide = PrefEntry.boolean('player_lyrics_wide');
  static final _group = PrefGroup([
    stylePreset,
    ...motion.values,
    thinTrack,
    spectrum,
    lyricsWide,
  ]);
  static Future<void> ensureLoaded() => _group.ensureLoaded();
  static Future<void> setStylePreset(PlayerStylePreset preset) =>
      stylePreset.set(preset);
}
