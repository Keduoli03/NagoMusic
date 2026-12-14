import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/services/app_update_service.dart';
import '../../app/services/log/log.dart';
import '../../app/theme/app_icon_size.dart';
import '../../app/theme/tokens.dart';
import '../feedback/app_toast.dart';
import 'app_dialog.dart';

Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppUpdateInfo info,
  required String currentVersion,
}) => showDialog<void>(
  context: context,
  builder: (_) => _UpdateDialog(currentVersion: currentVersion, initial: info),
);

Future<void> showUpdateCheckDialog(
  BuildContext context, {
  required String currentVersion,
  required ValueChanged<AppUpdateInfo> onResult,
  AppUpdateService? service,
}) => showDialog<void>(
  context: context,
  builder: (_) => _UpdateDialog(
    currentVersion: currentVersion,
    onResult: onResult,
    service: service ?? AppUpdateService.instance,
  ),
);

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.currentVersion,
    this.initial,
    this.onResult,
    this.service,
  });
  final String currentVersion;
  final AppUpdateInfo? initial;
  final ValueChanged<AppUpdateInfo>? onResult;
  final AppUpdateService? service;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  AppUpdateInfo? _info;
  bool _failed = false;
  String get _url => _info?.releaseUrl ?? AppUpdateService.releasePageUrl;

  @override
  void initState() {
    super.initState();
    _info = widget.initial;
    if (_info == null) _check();
  }

  Future<void> _check() async {
    if (_failed) setState(() => _failed = false);
    try {
      final result = await widget.service!.checkLatest(widget.currentVersion);
      if (!mounted) return;
      setState(() => _info = result);
      widget.onResult?.call(result);
    } catch (e, stack) {
      AppLog.instance.w('UpdateDialog', '检查更新失败', e, stack);
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _url));
      if (mounted) AppToast.show(context, '发布页地址已复制');
    } catch (e, stack) {
      AppLog.instance.w('UpdateDialog', '复制地址失败', e, stack);
      if (mounted) AppToast.show(context, '复制失败，请稍后重试');
    }
  }

  Future<void> _open() async {
    try {
      if (await launchUrl(
        Uri.parse(_url),
        mode: LaunchMode.externalApplication,
      )) {
        if (mounted) Navigator.pop(context);
        return;
      }
    } catch (e, stack) {
      AppLog.instance.w('UpdateDialog', '打开发布页失败', e, stack);
    }
    if (mounted) await _copy();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final available = _info?.hasUpdate == true;
    final loading = _info == null && !_failed;
    final (icon, title) = switch (_info?.hasUpdate) {
      true => (AppIcons.download, '发现新版本 v${_info!.latestVersion}'),
      false => (AppIcons.checkCircle, '已是最新版本'),
      null when _failed => (AppIcons.cloudOff, '无法连接更新服务'),
      null => (AppIcons.arrowsClockwise, '正在检查更新'),
    };
    final notes = (_info?.releaseNotes ?? '')
        .split('\n')
        .map(
          (line) => line
              .trim()
              .replaceFirst(RegExp(r'^(?:[-*]|#{1,6})\s+'), '')
              .replaceAll('**', '')
              .replaceFirst(RegExp(r'^NagoMusic\s+v?\d+\.\d+\.\d+\s*·\s*'), ''),
        )
        .where(
          (line) => line.isNotEmpty && !line.startsWith('Merge pull request #'),
        );
    final accent = _failed ? colors.error : colors.primary;
    return AppDialogShell(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (available)
                        ClipRRect(
                          borderRadius: AppRadii.rCard,
                          child: Image.asset(
                            '开发文档/NagoAPP图标.png',
                            width: AppIconSize.tapTarget,
                            height: AppIconSize.tapTarget,
                          ),
                        )
                      else
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: _failed
                                ? colors.errorContainer
                                : colors.primaryContainer,
                            borderRadius: AppRadii.rCard,
                          ),
                          child: Padding(
                            padding: AppSpacing.cardTight,
                            child: Icon(
                              icon,
                              size: AppIconSize.navigation,
                              color: _failed
                                  ? colors.onErrorContainer
                                  : colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                      AppSpacing.wGapMd,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: AppTypography.topBar.on(colors.onSurface),
                            ),
                            AppSpacing.gapXs,
                            Text(
                              'NagoMusic · 当前版本 ${widget.currentVersion}',
                              style: AppTypography.meta.on(
                                colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (available && notes.isNotEmpty) ...[
                    AppSpacing.gapLg,
                    Divider(
                      height: AppSpacing.xs,
                      color: colors.outlineVariant,
                    ),
                    for (final note in notes) ...[
                      AppSpacing.gapMd,
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('•', style: AppTypography.body.on(accent)),
                          AppSpacing.wGapSm,
                          Expanded(
                            child: Text(
                              note,
                              style: AppTypography.body.on(colors.onSurface),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                  if (loading) ...[
                    AppSpacing.gapXl,
                    const LinearProgressIndicator(),
                  ],
                  if (_failed) ...[
                    AppSpacing.gapLg,
                    Text(
                      '请检查网络后重试，或从 GitHub 发布页查看最新版本。',
                      style: AppTypography.body.on(colors.onSurfaceVariant),
                    ),
                    AppSpacing.gapSm,
                    Material(
                      color: colors.surfaceContainerHigh,
                      borderRadius: AppRadii.rCard,
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        title: Text(
                          '打开发布页',
                          style: AppTypography.bodyLg.on(colors.onSurface),
                        ),
                        leading: const Icon(
                          AppIcons.openInNew,
                          size: AppIconSize.row,
                        ),
                        trailing: IconButton(
                          tooltip: '复制地址',
                          onPressed: _copy,
                          icon: const Icon(
                            AppIcons.copy,
                            size: AppIconSize.row,
                          ),
                        ),
                        onTap: _open,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          AppSpacing.gapXl,
          LayoutBuilder(
            builder: (context, constraints) {
              final close = AppDialogButton(
                label: available
                    ? '稍后'
                    : loading || _failed
                    ? '取消'
                    : '好的',
                filled: !loading && !available && !_failed,
                onTap: () => Navigator.pop(context),
              );
              if (!available && !_failed) return close;
              final action = AppDialogButton(
                label: available ? '前往下载' : '重新检查',
                filled: true,
                onTap: available ? _open : _check,
              );
              final size = MediaQuery.textScalerOf(
                context,
              ).scale(AppTypography.bodyLg.fontSize!);
              if (constraints.maxWidth <
                  (size * 4 + AppSpacing.xxl) * 2 + AppSpacing.sm) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [action, AppSpacing.gapSm, close],
                );
              }
              return Row(
                children: [
                  Expanded(child: close),
                  AppSpacing.wGapSm,
                  Expanded(child: action),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
