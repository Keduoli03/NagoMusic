import '../../app/theme/app_icon_size.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../app/router/app_router.dart';
import '../../app/state/settings_state.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_glass.dart';
import '../../app/theme/app_icons.dart';
import '../player/mini_player/mini_player_bar.dart';
import 'bottom_chrome.dart';

const _primaryNavigationRoutes = <String>[
  AppRoutes.home,
  AppRoutes.songs,
  AppRoutes.bili,
  AppRoutes.profile,
];

final ValueNotifier<int> primaryNavigationIndex = ValueNotifier<int>(0);
bool primaryNavigationShellActive = false;

void navigateToPrimaryDestination(BuildContext context, int index) {
  if (index < 0 || index >= _primaryNavigationRoutes.length) return;
  final scope = PrimaryNavigationScope.maybeOf(context);
  if (scope != null) {
    scope.onSelected(index);
    return;
  }
  if (primaryNavigationShellActive) {
    primaryNavigationIndex.value = index;
    Navigator.of(context).popUntil(
      (route) => route.settings.name == AppRoutes.home || route.isFirst,
    );
    return;
  }
  final routeName = _primaryNavigationRoutes[index];
  if (ModalRoute.of(context)?.settings.name == routeName) return;
  final pageBuilder = AppRouter.routes[routeName];
  if (pageBuilder == null) return;
  Navigator.of(context).pushAndRemoveUntil(
    PageRouteBuilder<void>(
      settings: RouteSettings(name: routeName),
      pageBuilder: (context, animation, secondaryAnimation) =>
          pageBuilder(context),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    ),
    (route) => false,
  );
}

class PrimaryNavigationScope extends InheritedWidget {
  final int currentIndex;
  final ValueChanged<int> onSelected;

  const PrimaryNavigationScope({
    super.key,
    required this.currentIndex,
    required this.onSelected,
    required super.child,
  });

  static PrimaryNavigationScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<PrimaryNavigationScope>();
  }

  @override
  bool updateShouldNotify(PrimaryNavigationScope oldWidget) {
    return currentIndex != oldWidget.currentIndex ||
        onSelected != oldWidget.onSelected;
  }
}

class ModernNavigationBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  /// 迷你播放器是否由这条液态玻璃底栏承载（下滑时随底栏收进同一行）。
  final bool showMiniPlayer;

  const ModernNavigationBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.showMiniPlayer = true,
  });

  static const List<String> _labels = ['首页', '歌曲', 'B站', '我的'];
  static const List<IconData> _icons = [
    AppIcons.home,
    AppIcons.musicNotes,
    AppIcons.video,
    AppIcons.person,
  ];
  static const List<IconData> _activeIcons = [
    AppIconsFilled.home,
    AppIconsFilled.musicNotes,
    AppIconsFilled.video,
    AppIconsFilled.person,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return ValueListenableBuilder<AppBottomBarStyle>(
      valueListenable: AppLayoutSettings.bottomBarStyle,
      builder: (context, barStyle, _) {
        if (barStyle == AppBottomBarStyle.liquidGlass) {
          return SafeArea(
            top: false,
            child: _GlassBar(
              currentIndex: currentIndex,
              labels: _labels,
              icons: _icons,
              activeIcons: _activeIcons,
              onTap: onTap,
              showMiniPlayer: showMiniPlayer,
            ),
          );
        }

        return ValueListenableBuilder<double>(
          valueListenable: AppBackgroundSettings.panelOpacity,
          builder: (context, panelOpacity, _) {
            final tinted = Color.alphaBlend(
              scheme.primary.withValues(alpha: isDark ? 0.05 : 0.03),
              scheme.surface,
            );
            final barColor = tinted.withValues(alpha: panelOpacity);
            final edgeColor = AppColors.of(context).line;

            return Material(
              color: barColor,
              elevation: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: edgeColor, width: 1)),
                ),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 52,
                    child: Row(
                      children: List.generate(_labels.length, (index) {
                        return Expanded(
                          child: _NavItem(
                            label: _labels[index],
                            selected: currentIndex == index,
                            onTap: () => onTap(index),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// 液态玻璃底栏（直接调用 `liquid_glass_widgets` ^1.23 的 `GlassTabBar.minimizable`
/// + `LiquidGlassSettings.ios27` + `IndicatorJellyPhysics.native` + `IndicatorLensOptics.native`，
/// 对齐 reader 项目）。
class _GlassBar extends StatelessWidget {
  const _GlassBar({
    required this.currentIndex,
    required this.labels,
    required this.icons,
    required this.activeIcons,
    required this.onTap,
    required this.showMiniPlayer,
  });

  final int currentIndex;
  final List<String> labels;
  final List<IconData> icons;
  final List<IconData> activeIcons;
  final ValueChanged<int> onTap;
  final bool showMiniPlayer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = AppColors.of(context);

    return ValueListenableBuilder<int>(
      valueListenable: primaryNavigationIndex,
      builder: (context, globalIndex, _) {
        final selected = primaryNavigationShellActive
            ? globalIndex
            : currentIndex;
        return GlassTabBar.minimizable(
          selectedIndex: selected.clamp(0, labels.length - 1),
          onTabSelected: (index) {
            BottomChrome.minimize.expand();
            if (index == selected) return;
            onTap(index);
          },
          minimizeController: BottomChrome.minimize,
          onMinimizedTabTap: BottomChrome.minimize.expand,
          trailingButton: GlassTabBarTrailingButton(
            icon: const Icon(AppIcons.search),
            label: '搜索',
            onTap: () => Navigator.of(context).pushNamed(AppRoutes.search),
          ),
          bottomAccessory: showMiniPlayer
              ? MiniPlayerBar(asAccessory: true)
              : null,
          bottomAccessoryHeight: BottomChrome.accessoryHeight,
          bottomAccessorySpacing: BottomChrome.accessorySpacing,
          barHeight: BottomChrome.barHeight,
          minimizedBarHeight: BottomChrome.minimizedBarHeight,
          verticalPadding: BottomChrome.verticalPadding,
          horizontalPadding: AppGlass.inset,
          barBorderRadius: AppGlass.radius,
          tabPadding: const EdgeInsets.symmetric(horizontal: 2),
          iconSize: AppIconSize.navigation,
          iconLabelSpacing: 2,
          labelFontSize: 11,
          settings: AppGlass.navigationSettings(context),
          indicatorJelly: IndicatorJellyPhysics.native,
          indicatorLens: IndicatorLensOptics.native,
          indicatorExpansion: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 6,
          ),
          selectedIconColor: scheme.primary,
          unselectedIconColor: c.text.withValues(alpha: 0.62),
          selectedLabelColor: scheme.primary,
          unselectedLabelColor: c.text.withValues(alpha: 0.62),
          selectedLabelStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
          ),
          tabs: [
            for (var i = 0; i < labels.length; i++)
              GlassTab(
                icon: Icon(icons[i]),
                activeIcon: Icon(activeIcons[i]),
                label: labels[i],
                semanticLabel: labels[i],
              ),
          ],
        );
      },
    );
  }
}

/// 标准底栏的一个 Tab。玻璃底栏由 `GlassTabBar.minimizable` 绘制。
class _NavItem extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = scheme.onSurface;
    final inactiveColor = scheme.onSurfaceVariant.withValues(alpha: 0.7);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        enableFeedback: false,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              color: selected ? activeColor : inactiveColor,
              fontSize: selected ? 16 : 14,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              letterSpacing: 0.2,
            ),
            child: Text(label, maxLines: 1),
          ),
        ),
      ),
    );
  }
}
