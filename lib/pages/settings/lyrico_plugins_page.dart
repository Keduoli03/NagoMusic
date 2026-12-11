import '../../app/theme/app_icon_size.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app/services/log/log.dart';
import '../../app/services/lyrico/lyrico_plugin_manager.dart';
import '../../app/services/lyrico/lyrico_plugin_models.dart';
import '../../app/services/online_meta/online_metadata_service.dart';
import '../../app/theme/tokens.dart';
import '../../components/index.dart';

/// Lyrico 搜索源插件管理页：
/// - 展示已安装插件，支持启用/停用、调整匹配优先级、卸载；
/// - 支持从官方 `Replica0110/Lyrico-Plugins` 目录一键下载安装（含合集包）；
/// - 支持导入本地 `.zip` 插件包或自定义订阅/直链 URL。
class LyricoPluginsPage extends StatefulWidget {
  const LyricoPluginsPage({super.key});

  @override
  State<LyricoPluginsPage> createState() => _LyricoPluginsPageState();
}

class _LyricoPluginsPageState extends State<LyricoPluginsPage> {
  static const String _logTag = 'LyricoPluginsPage';

  final LyricoPluginManager _manager = LyricoPluginManager.instance;

  List<LyricoCatalogItem> _catalog = const [];
  bool _loadingCatalog = false;
  String? _catalogError;
  String? _installingId;
  bool _importingZip = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await _manager.ensureLoaded();
    if (!mounted) return;
    await _refreshCatalog();
  }

  Future<void> _refreshCatalog() async {
    if (_loadingCatalog) return;
    setState(() {
      _loadingCatalog = true;
      _catalogError = null;
    });
    try {
      final merged = <LyricoCatalogItem>[];
      final seen = <String>{};
      for (final url in _manager.subscriptionUrls.value) {
        final items = await _manager.fetchCatalog(url);
        for (final item in items) {
          if (seen.add(item.downloadUrl)) {
            merged.add(item);
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _catalog = merged;
        if (merged.isEmpty) {
          _catalogError = '暂时无法拉取在线目录，可检查网络后重试，或直接导入本地 ZIP 插件包。';
        }
      });
    } catch (e, s) {
      AppLog.instance.w(_logTag, '刷新 Lyrico 插件目录失败', e, s);
      if (!mounted) return;
      setState(() {
        _catalogError = '拉取插件目录失败，请检查网络连接或稍后重试。';
      });
    } finally {
      if (mounted) {
        setState(() => _loadingCatalog = false);
      }
    }
  }

  Future<void> _installCatalogItem(LyricoCatalogItem item) async {
    if (_installingId != null) return;
    setState(() => _installingId = item.id);
    try {
      final installed = await _manager.installFromUrl(item.downloadUrl);
      OnlineMetadataService.instance.clearMatchCache();
      if (!mounted) return;
      final summary = installed.length == 1
          ? '已安装 ${installed.first.name}'
          : '已安装 ${installed.length} 个插件';
      AppToast.show(context, summary, type: ToastType.success);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '安装插件失败 id=${item.id}', e, s);
      if (!mounted) return;
      AppToast.show(context, '安装失败：$e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _installingId = null);
      }
    }
  }

  Future<void> _importLocalZip() async {
    if (_importingZip) return;
    setState(() => _importingZip = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['zip'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final bytes =
          picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        if (!mounted) return;
        AppToast.show(context, '无法读取所选 ZIP 文件', type: ToastType.error);
        return;
      }

      final installed = await _manager.importZipBytes(bytes);
      OnlineMetadataService.instance.clearMatchCache();
      if (!mounted) return;
      final summary = installed.length == 1
          ? '已导入 ${installed.first.name}'
          : '已导入 ${installed.length} 个插件';
      AppToast.show(context, summary, type: ToastType.success);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '导入本地 ZIP 插件失败', e, s);
      if (!mounted) return;
      AppToast.show(context, '导入失败：$e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _importingZip = false);
      }
    }
  }

  Future<void> _showAddUrlDialog() async {
    final controller = TextEditingController();
    final c = AppColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: '添加订阅源或插件直链',
        confirmText: '添加',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '支持 Lyrico 订阅 JSON 地址（catalog.json）或 .zip 插件包直链。',
              style: AppTypography.meta.on(c.muted),
            ),
            AppSpacing.gapMd,
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              style: AppTypography.body.on(c.text),
              decoration: InputDecoration(
                hintText: 'https://...',
                hintStyle: AppTypography.body.on(c.muted),
                filled: true,
                fillColor: c.mediaBg,
                border: const OutlineInputBorder(
                  borderRadius: AppRadii.rPanel,
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        onConfirm: () {},
      ),
    );
    final url = controller.text.trim();
    controller.dispose();
    if (confirmed != true || url.isEmpty || !mounted) return;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      AppToast.show(
        context,
        '请输入以 http:// 或 https:// 开头的链接',
        type: ToastType.error,
      );
      return;
    }

    if (url.toLowerCase().endsWith('.zip')) {
      setState(() => _installingId = url);
      try {
        final installed = await _manager.installFromUrl(url);
        OnlineMetadataService.instance.clearMatchCache();
        if (!mounted) return;
        AppToast.show(
          context,
          installed.length == 1
              ? '已安装 ${installed.first.name}'
              : '已安装 ${installed.length} 个插件',
          type: ToastType.success,
        );
      } catch (e, s) {
        AppLog.instance.w(_logTag, '从直链安装插件失败 url=$url', e, s);
        if (!mounted) return;
        AppToast.show(context, '安装失败：$e', type: ToastType.error);
      } finally {
        if (mounted) setState(() => _installingId = null);
      }
      return;
    }

    await _manager.addSubscriptionUrl(url);
    if (!mounted) return;
    AppToast.show(context, '已添加订阅源，正在刷新目录', type: ToastType.success);
    await _refreshCatalog();
  }

  Future<void> _confirmUninstall(LyricoInstalledPlugin plugin) async {
    final ok = await AppDialog.showConfirm(
      context,
      title: '卸载插件',
      content: '确定要卸载「${plugin.name}」吗？卸载后可随时从插件源重新安装。',
      confirmText: '卸载',
      isDestructive: true,
      icon: AppIcons.trash,
    );
    if (ok != true || !mounted) return;
    await _manager.uninstall(plugin.id);
    OnlineMetadataService.instance.clearMatchCache();
    if (!mounted) return;
    AppToast.show(context, '已卸载 ${plugin.name}', type: ToastType.info);
  }

  String _capabilitiesLabel(LyricoPluginManifest manifest) {
    final caps = <String>[
      if (manifest.supportsSearchSongs) '搜歌',
      if (manifest.supportsGetLyrics) '歌词',
      if (manifest.supportsSearchCovers) '封面',
    ];
    return caps.isEmpty ? '通用插件' : caps.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        title: 'Lyrico 插件管理',
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: '导入本地 ZIP',
            onPressed: _importingZip ? null : _importLocalZip,
            icon: const Icon(AppIcons.folderOpen),
          ),
          IconButton(
            tooltip: '刷新插件目录',
            onPressed: _loadingCatalog ? null : _refreshCatalog,
            icon: const Icon(AppIcons.refresh),
          ),
        ],
      ),
      body: ValueListenableBuilder<List<LyricoInstalledPlugin>>(
        valueListenable: _manager.plugins,
        builder: (context, installed, _) {
          final installedById = {for (final p in installed) p.id: p};
          return ListView(
            padding: AppSpacing.pageInsets(
              top: AppSpacing.md,
              bottom: AppPageScaffold.scrollableBottomPadding(context),
            ),
            children: [
              _buildInstalledSection(c, installed),
              AppSpacing.gapLg,
              _buildImportSection(),
              AppSpacing.gapLg,
              _buildCatalogSection(c, installedById),
            ],
          );
        },
      ),
    );
  }

  Widget _buildInstalledSection(
    AppColors c,
    List<LyricoInstalledPlugin> installed,
  ) {
    if (installed.isEmpty) {
      return AppSettingSection(
        title: '已安装插件',
        children: [
          Padding(
            padding: AppSpacing.card,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '暂未安装 Lyrico 搜索源插件',
                  style: AppTypography.bodyLg.on(c.text),
                ),
                AppSpacing.gapXs,
                Text(
                  '兼容 Replica0110/Lyrico 插件协议（API 1–5），无需中转站或密钥。可直接在下方安装官方合集包，或导入本地 ZIP 文件。',
                  style: AppTypography.meta.on(c.muted),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return AppSettingSection(
      title: '已安装插件（按匹配优先级排序）',
      children: [
        for (var i = 0; i < installed.length; i++)
          _buildInstalledTile(c, installed[i], i, installed.length),
      ],
    );
  }

  Widget _buildInstalledTile(
    AppColors c,
    LyricoInstalledPlugin plugin,
    int index,
    int total,
  ) {
    final subtitleParts = <String>[
      'v${plugin.manifest.versionName}',
      _capabilitiesLabel(plugin.manifest),
      if (plugin.manifest.author.isNotEmpty) plugin.manifest.author,
    ];
    return AppSettingTile(
      title: plugin.name,
      subtitle: subtitleParts.join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (total > 1) ...[
            IconButton(
              tooltip: '上移优先级',
              visualDensity: VisualDensity.compact,
              onPressed: index == 0
                  ? null
                  : () async {
                      await _manager.movePlugin(index, index - 1);
                      OnlineMetadataService.instance.clearMatchCache();
                    },
              icon: Icon(
                AppIcons.arrowUp,
                size: AppIconSize.row,
                color: index == 0 ? c.line : c.muted,
              ),
            ),
            IconButton(
              tooltip: '下移优先级',
              visualDensity: VisualDensity.compact,
              onPressed: index == total - 1
                  ? null
                  : () async {
                      await _manager.movePlugin(index, index + 1);
                      OnlineMetadataService.instance.clearMatchCache();
                    },
              icon: Icon(
                AppIcons.arrowDown,
                size: AppIconSize.row,
                color: index == total - 1 ? c.line : c.muted,
              ),
            ),
          ],
          IconButton(
            tooltip: '卸载',
            visualDensity: VisualDensity.compact,
            onPressed: () => _confirmUninstall(plugin),
            icon: Icon(AppIcons.trash, size: AppIconSize.row, color: c.muted),
          ),
          AppSwitch(
            value: plugin.enabled,
            onChanged: (value) async {
              await _manager.setEnabled(plugin.id, value);
              OnlineMetadataService.instance.clearMatchCache();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildImportSection() {
    return AppSettingSection(
      title: '导入与订阅',
      children: [
        AppSettingTile(
          leading: const Icon(AppIcons.folderOpen),
          title: '导入本地 ZIP 插件包',
          subtitle: '支持单插件 .zip 或官方 Lyrico-Plugins.zip 全量合集包',
          trailing: _importingZip
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(AppIcons.chevronRight),
          onTap: _importingZip ? null : _importLocalZip,
        ),
        AppSettingTile(
          leading: const Icon(AppIcons.addLink),
          title: '添加订阅链接或插件直链',
          subtitle: '填入 catalog.json 订阅地址，或直接粘贴 .zip 下载链接',
          trailing: const Icon(AppIcons.chevronRight),
          onTap: _showAddUrlDialog,
        ),
      ],
    );
  }

  Widget _buildCatalogSection(
    AppColors c,
    Map<String, LyricoInstalledPlugin> installedById,
  ) {
    final accent = Theme.of(context).colorScheme.primary;

    if (_loadingCatalog && _catalog.isEmpty) {
      return AppSettingSection(
        title: '官方插件源（Replica0110/Lyrico-Plugins）',
        children: [
          Padding(
            padding: AppSpacing.card,
            child: Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                AppSpacing.wGapMd,
                Text('正在拉取插件目录...', style: AppTypography.meta.on(c.muted)),
              ],
            ),
          ),
        ],
      );
    }

    if (_catalog.isEmpty) {
      return AppSettingSection(
        title: '官方插件源（Replica0110/Lyrico-Plugins）',
        children: [
          Padding(
            padding: AppSpacing.card,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _catalogError ?? '暂无可用的在线插件目录',
                  style: AppTypography.meta.on(c.muted),
                ),
                AppSpacing.gapMd,
                FilledButton.tonal(
                  onPressed: _loadingCatalog ? null : _refreshCatalog,
                  child: const Text('重新拉取'),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return AppSettingSection(
      title: '官方插件源（Replica0110/Lyrico-Plugins）',
      children: [
        for (final item in _catalog)
          _buildCatalogTile(c, accent, item, installedById[item.id]),
      ],
    );
  }

  Widget _buildCatalogTile(
    AppColors c,
    Color accent,
    LyricoCatalogItem item,
    LyricoInstalledPlugin? installed,
  ) {
    final isInstalling = _installingId == item.id;
    final hasUpdate =
        installed != null && item.versionCode > installed.manifest.versionCode;
    final subtitleParts = <String>[
      if (item.versionName.isNotEmpty) 'v${item.versionName}',
      if (item.description.isNotEmpty) item.description,
    ];

    Widget trailing;
    if (isInstalling) {
      trailing = const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (installed != null && !hasUpdate) {
      trailing = TextButton(
        onPressed: _installingId != null
            ? null
            : () => _installCatalogItem(item),
        child: Text('重装', style: AppTypography.meta.on(c.muted)),
      );
    } else {
      trailing = FilledButton.tonal(
        onPressed: _installingId != null
            ? null
            : () => _installCatalogItem(item),
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: AppSpacing.hMd,
        ),
        child: Text(
          hasUpdate ? '更新' : '安装',
          style: AppTypography.meta.on(accent),
        ),
      );
    }

    return AppSettingTile(
      leading: Icon(
        item.id == 'Lyrico-Plugins' ? AppIcons.cloudDownload : AppIcons.sparkle,
        color: item.id == 'Lyrico-Plugins' ? accent : c.muted,
      ),
      title: item.name,
      subtitle: subtitleParts.join(' · '),
      trailing: trailing,
    );
  }
}
