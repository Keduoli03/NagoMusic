import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router/app_router.dart';
import '../../app/services/app_update_service.dart';
import '../../app/services/haptic_service.dart';
import '../../app/services/log/log.dart';
import '../../app/state/settings_state.dart';
import '../../app/theme/about_theme.dart';
import '../../app/theme/tokens.dart';
import '../../components/dialog/app_update_dialog.dart';
import '../../components/index.dart';

class VersionInfoPage extends StatefulWidget {
  const VersionInfoPage({super.key});

  @override
  State<VersionInfoPage> createState() => _VersionInfoPageState();
}

class _VersionInfoPageState extends State<VersionInfoPage>
    with SingleTickerProviderStateMixin {
  static const String _logTag = 'VersionInfoPage';

  static const String _appName = 'NagoMusic';
  static const String _iconAsset = '开发文档/NagoAPP图标.png';
  static const String _repoUrl = 'https://github.com/Keduoli03/NagoMusic';
  static const String _afdianUrl = 'https://afdian.com/a/dittowind';

  static const double _licenseIconSize = 64;

  static const List<({String title, String subtitle})> _credits = [
    (title: '简音 (jianyin)', subtitle: 'B 站音频模块接口设计参考'),
    (title: 'Lyrico', subtitle: '在线元数据与歌词插件'),
    (title: 'Lyricon', subtitle: 'Android 状态栏歌词服务支持'),
    (title: 'vkeys', subtitle: '早期在线歌词与歌曲封面匹配接口'),
    (title: 'Gyoza', subtitle: '主题衍生背景与多套强调色方案灵感'),
  ];

  static const List<({String title, String subtitle})> _openSourceProjects = [
    (title: 'Flutter', subtitle: '跨平台 UI 框架与渲染引擎'),
    (title: 'just_audio / audio_service', subtitle: '音频播放内核、后台会话与通知控制'),
    (title: 'flutter_lyric', subtitle: 'LRC / 逐字与翻译歌词解析与渲染'),
    (title: 'liquid_glass_widgets', subtitle: '液态玻璃底栏与视觉容器'),
    (title: 'sqflite', subtitle: '本地音乐库、歌单与播放统计存储'),
    (title: 'dio / webdav_client', subtitle: '网络请求与 WebDAV 音乐源同步'),
    (title: 'audio_metadata_reader', subtitle: '音频内嵌标签与专辑封面解析'),
    (title: 'phosphoricons_flutter', subtitle: '全应用统一语义图标体系'),
  ];

  final ScrollController _scrollController = ScrollController();
  final _hue = math.Random().nextDouble() * 360;
  late final _flow = AnimationController(
    vsync: this,
    duration: AboutTheme.cycle,
  );

  bool _checking = false;
  String? _version;
  AppUpdateInfo? _updateInfo;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncFlow);
    AppLaunchUpdateSettings.ensureLoaded();
    _loadVersion();
  }

  @override
  void dispose() {
    _flow.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fadeDistance = MediaQuery.sizeOf(context).height * AboutTheme.fadeFraction;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncFlow();
  }

  late double _fadeDistance;
  late bool _reduceMotion;

  double get _fade => !_scrollController.hasClients || _fadeDistance <= 0
      ? 0
      : (_scrollController.offset / _fadeDistance).clamp(0.0, 1.0);

  void _syncFlow() {
    if (_reduceMotion || _fade == 1) {
      _flow.stop();
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  Future<void> _loadVersion() async {
    final v = await AppUpdateService.instance.currentVersion();
    if (!mounted) return;
    setState(() => _version = v);
  }

  Future<void> _checkUpdate() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final current = await AppUpdateService.instance.currentVersion();
      final info = await AppUpdateService.instance.checkLatest(current);
      if (!mounted) return;
      setState(() => _updateInfo = info);
      if (info.hasUpdate) {
        await showAppUpdateDialog(context, info: info, currentVersion: current);
      } else {
        await showLatestVersionDialog(context, currentVersion: current);
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '检查更新失败', e, s);
      if (!mounted) return;
      await showUpdateFailedDialog(context);
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _copyVersion() async {
    final version = _version;
    if (version == null) return;
    Haptics.tap();
    await Clipboard.setData(ClipboardData(text: '$_appName v$version'));
    if (!mounted) return;
    AppToast.show(context, '已复制版本信息');
  }

  Future<void> _openUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (e, s) {
      AppLog.instance.w(_logTag, '打开外部链接失败: $url', e, s);
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    AppToast.show(context, '无法打开浏览器，地址已复制');
  }

  void _openLicenses() {
    showLicensePage(
      context: context,
      applicationName: _appName,
      applicationVersion: _version == null ? null : 'v$_version',
      applicationIcon: Padding(
        padding: AppSpacing.vMd,
        child: Image.asset(
          _iconAsset,
          width: _licenseIconSize,
          height: _licenseIconSize,
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final bottomPadding = AppPageScaffold.scrollableBottomPadding(context);

    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final height = MediaQuery.sizeOf(context).height;
    final top = MediaQuery.viewPaddingOf(context).top + kToolbarHeight;
    return AnimatedBuilder(
      animation: _scrollController,
      builder: (context, list) {
        final fade = _fade;
        return AppPageScaffold(
          extendBodyBehindAppBar: true,
          useSafeArea: false,
          appBar: _AboutTopBar(fade: fade),
          body: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _flow,
                  builder: (context, _) => DecoratedBox(
                    key: const ValueKey('about-sky'),
                    decoration: BoxDecoration(
                      gradient: AboutTheme.sky(
                        _hue + _flow.value * 360,
                        dark,
                        c.bg,
                        fade,
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                bottom: false,
                child: Theme(
                  data: theme.copyWith(
                    extensions: [
                      ...theme.extensions.values.where(
                        (extension) => extension is! AppColors,
                      ),
                      c.copyWith(
                        surface: c.surface.withValues(
                          alpha: AboutTheme.panelOpacity(fade),
                        ),
                      ),
                    ],
                  ),
                  child: list!,
                ),
              ),
            ],
          ),
        );
      },
      child: ListView(
        controller: _scrollController,
        padding: AppSpacing.pageInsets(top: top, bottom: bottomPadding),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, height * AboutTheme.heroFraction - top),
            ),
            child: _AboutHero(
              flow: _flow,
              appName: _appName,
              iconAsset: _iconAsset,
              versionText: _version == null ? '...' : 'v$_version',
              onCopyVersion: _version == null ? null : _copyVersion,
            ),
          ),
          AppSpacing.gapMd,
          AppSettingSection(
            useThemeSurface: true,
            title: '应用',
            showDividers: false,
            padding: AppSpacing.vSm,
            children: [
              AppSettingTile(
                title: '检查更新',
                subtitle: _updateSubtitle(),
                trailing: _buildUpdateTrailing(context),
                onTap: _checking ? null : _checkUpdate,
              ),
              ValueListenableBuilder<bool>(
                valueListenable:
                    AppLaunchUpdateSettings.autoCheckUpdateOnLaunch,
                builder: (context, enabled, _) {
                  return AppSettingSwitchTile(
                    title: '启动时自动检查更新',
                    subtitle: '打开应用时在后台检查，有新版本会弹窗提示',
                    value: enabled,
                    onChanged:
                        AppLaunchUpdateSettings.setAutoCheckUpdateOnLaunch,
                  );
                },
              ),
              AppSettingTile(
                title: '更新日志与发布页',
                subtitle: '在 GitHub Releases 查看各版本变更记录',
                trailing: const Icon(AppIcons.openInNew),
                onTap: () => _openUrl(AppUpdateService.releasePageUrl),
              ),
              AppSettingTile(
                title: '项目主页',
                subtitle: 'github.com/Keduoli03/NagoMusic',
                trailing: const Icon(AppIcons.openInNew),
                onTap: () => _openUrl(_repoUrl),
              ),
              AppSettingTile(
                title: '支持项目',
                subtitle: '通过爱发电赞助支持 NagoMusic 持续开发',
                trailing: const Icon(AppIcons.openInNew),
                onTap: () => _openUrl(_afdianUrl),
              ),
              AppSettingTile(
                title: '开源许可证',
                subtitle: '查看应用及第三方依赖许可协议',
                trailing: const Icon(AppIcons.chevronRight),
                onTap: _openLicenses,
              ),
            ],
          ),
          AppSpacing.gapLg,
          AppSettingSection(
            useThemeSurface: true,
            title: '鸣谢',
            showDividers: false,
            padding: AppSpacing.vSm,
            children: [
              for (final item in _credits)
                AppSettingTile(title: item.title, subtitle: item.subtitle),
            ],
          ),
          AppSpacing.gapLg,
          AppSettingSection(
            useThemeSurface: true,
            title: '开源项目',
            showDividers: false,
            padding: AppSpacing.vSm,
            children: [
              for (final item in _openSourceProjects)
                AppSettingTile(title: item.title, subtitle: item.subtitle),
            ],
          ),
          AppSpacing.gapLg,
          AppSettingSection(
            useThemeSurface: true,
            title: '调试',
            showDividers: false,
            padding: AppSpacing.vSm,
            children: [
              AppSettingNavTile(
                title: '调试日志',
                subtitle: '异常始终记录；开启调试模式后还会记录操作轨迹',
                route: AppRoutes.debugLog,
              ),
            ],
          ),
          AppSpacing.gapLg,
          Center(
            child: Text(
              'NagoMusic · 感谢每一份热爱音乐的心意',
              style: AppTypography.caption.on(c.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildUpdateTrailing(BuildContext context) {
    if (_checking) {
      return const SizedBox.square(
        dimension: AppSpacing.lg,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final info = _updateInfo;
    if (info != null && info.hasUpdate) {
      final scheme = Theme.of(context).colorScheme;
      return Container(
        padding: AppSpacing.cardCompact,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.12),
          borderRadius: AppRadii.rPill,
        ),
        child: Text('有新版本', style: AppTypography.badge.on(scheme.primary)),
      );
    }
    return null;
  }

  String _updateSubtitle() {
    if (_checking) return '正在检查最新版本…';
    final info = _updateInfo;
    if (info == null) {
      return _version == null ? '检查是否有新版本' : '当前版本 $_version';
    }
    if (info.hasUpdate) {
      return '发现新版本 ${info.latestVersion}，点击查看详情';
    }
    return '当前已是最新版本';
  }
}

class _AboutTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _AboutTopBar({required this.fade});

  final double fade;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AppTopBar(
      height: kToolbarHeight,
      centerTitle: true,
      backgroundColor: c.surface.withValues(alpha: fade),
      elevation: 0,
      titleWidget: AnimatedOpacity(
        opacity: fade == 1 ? 1 : 0,
        duration: AppMotion.fast,
        curve: AppMotion.curve,
        child: Text('关于', style: AppTypography.section.on(c.text)),
      ),
    );
  }
}

class _AboutHero extends StatelessWidget {
  const _AboutHero({
    required this.appName,
    required this.iconAsset,
    required this.flow,
    required this.versionText,
    required this.onCopyVersion,
  });

  final String appName;
  final String iconAsset;
  final Animation<double> flow;
  final String versionText;
  final VoidCallback? onCopyVersion;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: AppSpacing.vMd,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AppSpacing.gapMd,
          Image.asset(
            iconAsset,
            width: AboutTheme.iconSize,
            height: AboutTheme.iconSize,
            fit: BoxFit.contain,
          ),
          AppSpacing.gapSm,
          AnimatedBuilder(
            animation: flow,
            builder: (context, child) => ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: AboutTheme.shimmer(
                scheme.primary,
                theme.brightness == Brightness.dark
                    ? c.text
                    : AppColors.light.surface,
                flow.value * 6 % 1,
              ).createShader,
              child: child,
            ),
            child: Text(
              appName,
              textAlign: TextAlign.center,
              style: AboutTheme.name.copyWith(color: scheme.primary),
            ),
          ),
          AppSpacing.gapXs,
          InkWell(
            borderRadius: AppRadii.rPill,
            onTap: onCopyVersion,
            child: Padding(
              padding: AppSpacing.hSm,
              child: Text(versionText, style: AppTypography.meta.on(c.muted)),
            ),
          ),
          AppSpacing.gapLg,
        ],
      ),
    );
  }
}
