import 'package:flutter/material.dart';

import '../../app/router/app_router.dart';
import '../../app/services/app_update_service.dart';
import '../../app/services/log/log.dart';
import '../../app/state/settings_state.dart';
import '../../app/theme/about_style.dart';
import '../../app/theme/app_glass.dart';
import '../../app/theme/tokens.dart';
import 'about_backdrop.dart';
import '../../components/dialog/app_update_dialog.dart';
import '../../components/index.dart';

class VersionInfoPage extends StatefulWidget {
  const VersionInfoPage({super.key});

  @override
  State<VersionInfoPage> createState() => _VersionInfoPageState();
}

class _VersionInfoPageState extends State<VersionInfoPage> {
  static const String _logTag = 'VersionInfoPage';

  static const String _appName = 'NagoMusic';
  static const String _iconAsset = '开发文档/NagoAPP图标.png';

  bool _checking = false;
  String? _version;
  AppUpdateInfo? _updateInfo;

  @override
  void initState() {
    super.initState();
    AppLaunchUpdateSettings.ensureLoaded();
    _loadVersion();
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

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    const bar = AppTopBar(backgroundColor: Colors.transparent);
    return AppPageScaffold(
      useSafeArea: false,
      showMiniPlayer: false,
      extendBodyBehindAppBar: true,
      appBar: bar,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AboutBackdrop(),
          SafeArea(
            child: Padding(
              padding: EdgeInsets.only(top: bar.preferredSize.height),
              child: ListView(
                padding: AppSpacing.pageBottom(AppSpacing.xl),
                children: [
                  SizedBox(
                    height: AboutStyle.heroTopSpace(MediaQuery.sizeOf(context)),
                  ),
                  Center(
                    child: ClipRRect(
                      borderRadius: AppRadii.rCover,
                      child: Image.asset(
                        _iconAsset,
                        width: AboutStyle.logoSize,
                        height: AboutStyle.logoSize,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                  AppSpacing.gapMd,
                  Semantics(
                    header: true,
                    child: Text(
                      _appName,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineLarge
                          ?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.text,
                          ),
                    ),
                  ),
                  AppSpacing.gapXs,
                  if (_version != null)
                    Text(
                      'v$_version',
                      textAlign: TextAlign.center,
                      style: AppTypography.body.on(colors.text),
                    ),
                  AppSpacing.gapXl,
                  Text('应用', style: AppTypography.meta.strong.on(colors.text)),
                  AppSpacing.gapSm,
                  ValueListenableBuilder<bool>(
                    valueListenable: AppBackgroundSettings.cardGlassEnabled,
                    builder: (context, glass, _) => LiquidGlassSurface(
                      enableGlass: glass,
                      showShadow: glass,
                      fillColor: glass
                          ? AppGlass.cardFillColor(
                              context,
                              hasAmbientBackdrop: true,
                            )
                          : colors.surface,
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs,
                      ),
                      child: Column(
                        children: [
                          AppSettingTile(
                            title: '检查更新',
                            subtitle: _checking ? '正在检查…' : _updateSubtitle(),
                            onTap: _checking ? null : _checkUpdate,
                          ),
                          ValueListenableBuilder<bool>(
                            valueListenable:
                                AppLaunchUpdateSettings.autoCheckUpdateOnLaunch,
                            builder: (context, enabled, _) =>
                                AppSettingSwitchTile(
                                  title: '启动时自动检查更新',
                                  subtitle: '有新版本时提醒',
                                  value: enabled,
                                  onChanged: AppLaunchUpdateSettings
                                      .setAutoCheckUpdateOnLaunch,
                                ),
                          ),
                          const AppSettingNavTile(
                            title: '调试日志',
                            subtitle: '查看运行记录与异常信息',
                            route: AppRoutes.debugLog,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _updateSubtitle() {
    final info = _updateInfo;
    if (info == null) return '检查是否有新版本';
    if (info.hasUpdate) {
      return '发现新版本 ${info.latestVersion}';
    }
    return '当前已是最新版本';
  }
}
