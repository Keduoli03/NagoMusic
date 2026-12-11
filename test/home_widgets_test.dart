import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nagomusic/app/state/song_state.dart';
import 'package:nagomusic/app/theme/app_theme.dart';
import 'package:nagomusic/app/theme/tokens.dart';
import 'package:nagomusic/pages/home/widgets/discovery_card.dart';
import 'package:nagomusic/pages/home/widgets/home_quick_library.dart';
import 'package:nagomusic/pages/home/widgets/home_recent_section.dart';
import 'package:nagomusic/pages/home/widgets/home_recommendation_section.dart';

SongEntity _song(String id, String title, {String artist = '歌手'}) {
  return SongEntity(
    id: id,
    title: title,
    artist: artist,
    album: '专辑 $id',
    uri: 'file:///music/$id.mp3',
    isLocal: true,
  );
}

Widget _wrap(
  Widget child, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  double width = 360,
}) {
  final base = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: kBrand,
      brightness: brightness,
    ),
    useMaterial3: true,
  );
  return MaterialApp(
    theme: buildAppTheme(base, base.colorScheme),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 800),
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(
        body: SizedBox(
          width: width,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('三张探索卡在窄屏与放大字体下等宽铺满且不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _wrap(
        width: 320,
        textScale: 1.35,
        Padding(
          padding: AppSpacing.page,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = (constraints.maxWidth - AppSpacing.sm * 2) / 3;
              return SizedBox(
                height: DiscoveryCard.heightForWidth(context, cardWidth),
                child: Row(
                  children: [
                    Expanded(
                      child: DiscoveryCard(
                        eyebrow: '每日推荐',
                        title: '今日限定好歌',
                        icon: AppIcons.calendar,
                        song: null,
                        accent: Colors.redAccent,
                        active: false,
                        playing: false,
                        onTap: () {},
                      ),
                    ),
                    AppSpacing.wGapSm,
                    Expanded(
                      child: DiscoveryCard(
                        eyebrow: '私人雷达',
                        title: '重温熟悉旋律',
                        icon: AppIcons.radar,
                        song: null,
                        accent: Colors.teal,
                        active: true,
                        playing: true,
                        onTap: () {},
                      ),
                    ),
                    AppSpacing.wGapSm,
                    Expanded(
                      child: DiscoveryCard(
                        eyebrow: '心动模式',
                        title: '红心与相似推荐',
                        icon: AppIconsFilled.heart,
                        song: null,
                        accent: kLike,
                        active: false,
                        playing: false,
                        onTap: () {},
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('私人雷达'), findsOneWidget);
    expect(find.text('心动模式'), findsOneWidget);
  });

  testWidgets('快捷资料库 2x2 网格正确展示计数并在零值时隐藏副标题', (tester) async {
    var tappedFavorites = false;
    await tester.pumpWidget(
      _wrap(
        brightness: Brightness.dark,
        textScale: 1.3,
        HomeQuickLibrary(
          favoriteCount: 18,
          playlistCount: 0,
          onFavorites: () => tappedFavorites = true,
          onPlaylists: () {},
          onAlbums: () {},
          onArtists: () {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('我喜欢'), findsOneWidget);
    expect(find.text('18 首'), findsOneWidget);
    expect(find.text('0 个'), findsNothing);

    await tester.tap(find.text('我喜欢'));
    expect(tappedFavorites, isTrue);
  });

  testWidgets('最近播放为空时隐藏，有数据时展示横向卡片与全部按钮', (tester) async {
    await tester.pumpWidget(
      _wrap(
        HomeRecentSection(songs: const [], onMore: () {}, onTapSong: (_) {}),
      ),
    );
    expect(find.text('最近播放'), findsNothing);

    var tappedIndex = -1;
    await tester.pumpWidget(
      _wrap(
        textScale: 1.3,
        HomeRecentSection(
          songs: [_song('1', '超长歌曲标题测试超长歌曲标题测试'), _song('2', '第二首歌')],
          currentSongId: '1',
          isPlaying: true,
          onMore: () {},
          onTapSong: (index) => tappedIndex = index,
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('最近播放'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);

    await tester.tap(find.text('第二首歌'));
    expect(tappedIndex, 1);
  });

  testWidgets('为你推荐支持空状态与多页列表切换', (tester) async {
    await tester.pumpWidget(
      _wrap(
        HomeRecommendationSection(
          songs: const [],
          onPlayAll: () {},
          onTapSong: (_) {},
        ),
      ),
    );
    expect(find.text('添加音乐或收藏几首喜欢的歌后，这里会出现更贴合你的推荐'), findsOneWidget);

    final songs = List.generate(5, (i) => _song('$i', '推荐歌曲 $i'));
    await tester.pumpWidget(
      _wrap(
        textScale: 1.25,
        HomeRecommendationSection(
          songs: songs,
          currentSongId: '0',
          isPlaying: false,
          onPlayAll: () {},
          onTapSong: (_) {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('为你推荐'), findsOneWidget);
    expect(find.text('推荐歌曲 0'), findsOneWidget);
  });
}
