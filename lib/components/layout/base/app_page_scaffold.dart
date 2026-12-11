import 'package:flutter/material.dart';

import '../../../app/state/settings_state.dart';
import '../../../app/theme/app_glass.dart';
import '../../player/mini_player/mini_player_bar.dart';
import '../bottom_chrome.dart';
import '../modern_navigation_bar.dart';
import 'app_background.dart';

class AppPageScaffold extends StatefulWidget {
  static const double modernNavHeight = 52.0;

  static double scrollableBottomPadding(
    BuildContext context, {
    bool hasBottomNav = false,
    bool showMiniPlayer = true,
    double minPadding = 24,
  }) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    if (hasBottomNav &&
        AppLayoutSettings.bottomBarStyle.value ==
            AppBottomBarStyle.liquidGlass) {
      return bottomInset +
          BottomChrome.height(withMiniPlayer: showMiniPlayer) +
          minPadding;
    }
    final miniPlayerPadding = showMiniPlayer
        ? MiniPlayerBar.estimatedHeight
        : 0.0;
    final bottomNavPadding = hasBottomNav ? modernNavHeight : 0.0;
    return bottomInset + miniPlayerPadding + bottomNavPadding + minPadding;
  }

  final PreferredSizeWidget? appBar;
  final Widget body;
  final bool extendBodyBehindAppBar;
  final bool useSafeArea;
  final bool resizeToAvoidBottomInset;
  final int? bottomNavIndex;
  final ValueChanged<int>? onBottomNavTap;
  final bool showMiniPlayer;

  const AppPageScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.extendBodyBehindAppBar = false,
    this.useSafeArea = true,
    this.resizeToAvoidBottomInset = false,
    this.bottomNavIndex,
    this.onBottomNavTap,
    this.showMiniPlayer = true,
  });

  @override
  State<AppPageScaffold> createState() => AppPageScaffoldState();
}

class AppPageScaffoldState extends State<AppPageScaffold> {
  @override
  Widget build(BuildContext context) {
    // 页面正文一律对键盘「无感」：viewInsets 清零，padding.bottom 用 viewPadding
    // 复原。弹窗 / 底部面板 / Toast 在 Navigator Overlay 上，仍正常响应键盘。
    final Widget content = Builder(
      builder: (context) {
        final mq = MediaQuery.of(context);
        Widget inner = widget.body;
        if (widget.useSafeArea) inner = SafeArea(child: inner);
        return MediaQuery(
          data: mq.copyWith(
            viewInsets: EdgeInsets.zero,
            padding: mq.padding.copyWith(bottom: mq.viewPadding.bottom),
          ),
          child: inner,
        );
      },
    );

    final hasBottomNav =
        widget.bottomNavIndex != null && widget.onBottomNavTap != null;

    Widget buildBody(bool glassChrome) {
      final bottomBar = hasBottomNav
          ? ModernNavigationBar(
              currentIndex: widget.bottomNavIndex!,
              onTap: widget.onBottomNavTap!,
              showMiniPlayer: widget.showMiniPlayer,
            )
          : null;
      final separateMiniPlayer = widget.showMiniPlayer && !glassChrome
          ? MiniPlayerBar(
              padding: hasBottomNav
                  ? const EdgeInsets.fromLTRB(
                      AppGlass.inset,
                      4,
                      AppGlass.inset,
                      0,
                    )
                  : const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            )
          : null;

      final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
      final miniPlayerBottom = hasBottomNav
          ? (AppPageScaffold.modernNavHeight + bottomInset)
          : bottomInset;

      return Stack(
        clipBehavior: Clip.none,
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              BottomChrome.minimize.handleNotification(notification);
              return false;
            },
            child: content,
          ),
          if (separateMiniPlayer != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: miniPlayerBottom,
              child: separateMiniPlayer,
            ),
          if (bottomBar != null)
            Positioned(left: 0, right: 0, bottom: 0, child: bottomBar),
        ],
      );
    }

    return AppBackground(
      child: ValueListenableBuilder<AppBottomBarStyle>(
        valueListenable: AppLayoutSettings.bottomBarStyle,
        builder: (context, barStyle, _) {
          final glassChrome =
              hasBottomNav && barStyle == AppBottomBarStyle.liquidGlass;
          return Scaffold(
            resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
            extendBodyBehindAppBar: widget.extendBodyBehindAppBar,
            backgroundColor: Colors.transparent,
            appBar: widget.appBar,
            body: buildBody(glassChrome),
          );
        },
      ),
    );
  }
}
