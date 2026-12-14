import 'dart:async';
import 'package:nagomusic/app/theme/app_icons.dart';
import 'package:nagomusic/app/theme/app_spacing.dart';

import 'package:flutter/material.dart';
import 'package:signals/signals.dart';
import 'package:signals_flutter/signals_flutter.dart' hide computed;

import '../../app/services/local_music_service.dart';
import '../../app/services/cloud_drive/cloud_drive_music_service.dart';
import '../../app/services/cloud_drive/cloud_drive_source_repository.dart';
import '../../app/services/cloud_drive/cloud_drive_types.dart';
import '../../app/services/db/dao/song_dao.dart';
import '../../app/services/log/log.dart';
import '../../app/router/app_page_route.dart';
import '../../app/services/navidrome/navidrome_music_service.dart';
import '../../app/services/navidrome/navidrome_source_repository.dart';
import '../../app/services/player_service.dart';
import '../../app/services/webdav/webdav_music_service.dart';
import '../../app/services/webdav/webdav_source_repository.dart';
import '../../components/index.dart';
import 'folder_browser_page.dart';
import 'folder_songs_page.dart';
import 'cloud_drive/cloud_drive_edit_page.dart';
import 'local_source_settings_page.dart';
import 'navidrome/navidrome_edit_page.dart';
import 'source_add_page.dart';
import 'webdav/webdav_edit_page.dart';
import '../../app/services/scan_types.dart';
import '../../app/utils/owned_signals_mixin.dart';
import '../../app/services/source_visibility_repository.dart';

enum SourceType { local, webdav, navidrome, cloudDrive }

class SourceItem {
  final String id;
  final String name;
  final SourceType type;
  final int songCount;
  final bool enabled;

  const SourceItem({
    required this.id,
    required this.name,
    required this.type,
    required this.songCount,
    required this.enabled,
  });
}

class _ScanProgress {
  final int processed;
  final int added;
  final int total;
  final bool isScanning;

  const _ScanProgress({
    required this.processed,
    required this.added,
    required this.total,
    required this.isScanning,
  });
}

class SourcePage extends SignalStatefulWidget {
  const SourcePage({super.key});

  @override
  State<SourcePage> createState() => _SourcePageState();
}

class _SourcePageState extends State<SourcePage> with OwnedSignalsMixin {
  static const String _logTag = 'SourcePage';

  final LocalMusicService _localService = LocalMusicService();
  final WebDavMusicService _webDavService = WebDavMusicService();
  final WebDavSourceRepository _webDavRepo = WebDavSourceRepository.instance;
  final NavidromeMusicService _navidromeService = NavidromeMusicService();
  final NavidromeSourceRepository _navidromeRepo =
      NavidromeSourceRepository.instance;
  final CloudDriveMusicService _cloudDriveService =
      CloudDriveMusicService.instance;
  final CloudDriveSourceRepository _cloudDriveRepo =
      CloudDriveSourceRepository.instance;
  final SongDao _songDao = SongDao();
  final SourceVisibilityRepository _visibilityRepo =
      SourceVisibilityRepository.instance;
  final Map<String, ValueNotifier<_ScanProgress>> _scanNotifiers = {};
  final Set<String> _scanRunning = {};
  final Map<String, bool> _scanCancelSignals = {};
  final Set<String> _scanDialogsVisible = {};

  late final _localSongCount = createSignal(0);
  late final _webDavConfigs = createSignal<List<WebDavSource>>([]);
  late final _navidromeConfigs = createSignal<List<NavidromeSource>>([]);
  late final _cloudDriveConfigs = createSignal<List<CloudDriveSource>>([]);
  int _sourceLoadGeneration = 0;
  late final _songCounts = createSignal<Map<String, int>>({});
  late final _disabledSourceIds = createSignal<Set<String>>({});

  late final _sources = computed<List<SourceItem>>(() {
    final localCount = _localSongCount.value;
    final webdavConfigs = _webDavConfigs.value;
    final navidromeConfigs = _navidromeConfigs.value;
    final cloudDriveConfigs = _cloudDriveConfigs.value;
    final counts = _songCounts.value;
    final disabledSourceIds = _disabledSourceIds.value;
    return [
      SourceItem(
        id: 'local',
        name: '本地音乐',
        type: SourceType.local,
        songCount: localCount,
        enabled: !disabledSourceIds.contains('local'),
      ),
      ...webdavConfigs.map(
        (s) => SourceItem(
          id: s.id,
          name: s.name.trim().isNotEmpty ? s.name.trim() : 'WebDAV',
          type: SourceType.webdav,
          songCount: counts[s.id] ?? 0,
          enabled: !disabledSourceIds.contains(s.id),
        ),
      ),
      ...navidromeConfigs.map(
        (s) => SourceItem(
          id: s.id,
          name: s.name.trim().isNotEmpty ? s.name.trim() : 'Navidrome',
          type: SourceType.navidrome,
          songCount: counts[s.id] ?? 0,
          enabled: !disabledSourceIds.contains(s.id),
        ),
      ),
      ...cloudDriveConfigs.map(
        (s) => SourceItem(
          id: s.id,
          name: s.name.trim().isNotEmpty
              ? s.name.trim()
              : s.provider.displayName,
          type: SourceType.cloudDrive,
          songCount: counts[s.id] ?? 0,
          enabled: !disabledSourceIds.contains(s.id),
        ),
      ),
    ];
  });

  late final _localSources = computed<List<SourceItem>>(
    () => _sources.value.where((s) => s.type == SourceType.local).toList(),
  );
  late final _webDavSourceItems = computed<List<SourceItem>>(
    () => _sources.value.where((s) => s.type == SourceType.webdav).toList(),
  );
  late final _navidromeSourceItems = computed<List<SourceItem>>(
    () => _sources.value.where((s) => s.type == SourceType.navidrome).toList(),
  );
  late final _cloudDriveSourceItems = computed<List<SourceItem>>(
    () => _sources.value.where((s) => s.type == SourceType.cloudDrive).toList(),
  );

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _scanDialogsVisible.clear();
    for (final notifier in _scanNotifiers.values) {
      notifier.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final disabledSourceIds = await _visibilityRepo.loadDisabledSourceIds();
    if (!mounted) return;
    _disabledSourceIds.value = disabledSourceIds;
    await _loadSources();
  }

  Future<void> _setSourceEnabled(SourceItem source, bool enabled) async {
    final previous = _disabledSourceIds.value;
    final next = {...previous};
    if (enabled) {
      next.remove(source.id);
    } else {
      next.add(source.id);
    }
    _disabledSourceIds.value = next;

    try {
      await _visibilityRepo.setEnabled(source.id, enabled);
    } catch (e, s) {
      AppLog.instance.w(_logTag, '保存音源启用状态失败，sourceId=${source.id}', e, s);
      if (!mounted) return;
      _disabledSourceIds.value = previous;
      AppToast.show(context, '保存音源状态失败', type: ToastType.error);
      return;
    }

    SongDao.notifySourceVisibilityChanged();
    if (!enabled) {
      try {
        final songIds = await _songDao.fetchIdsBySource(source.id);
        await PlayerService.instance.removeSongsById(songIds.toList());
      } catch (e, s) {
        AppLog.instance.w(
          _logTag,
          '从播放队列移除已停用音源失败，sourceId=${source.id}',
          e,
          s,
        );
      }
    }
  }

  Future<void> _loadLocalCount() async {
    final count = await _localService.getLocalSongCount();
    if (!mounted) return;
    _localSongCount.value = count;
  }

  Future<void> _loadSources() async {
    final generation = ++_sourceLoadGeneration;
    final (webDav, navidrome, cloudDrive) = await (
      _webDavRepo.loadSources(),
      _navidromeRepo.loadSources(),
      _cloudDriveRepo.loadSources(),
    ).wait;
    if (!mounted || generation != _sourceLoadGeneration) return;
    final counts = await _songDao.countBySources([
      'local',
      ...webDav.map((source) => source.id),
      ...navidrome.map((source) => source.id),
      ...cloudDrive.map((source) => source.id),
    ]);
    if (!mounted || generation != _sourceLoadGeneration) return;
    batch(() {
      _localSongCount.value = counts['local'] ?? 0;
      _webDavConfigs.value = webDav;
      _navidromeConfigs.value = navidrome;
      _cloudDriveConfigs.value = cloudDrive;
      _songCounts.value = counts;
    });
  }

  ValueNotifier<_ScanProgress> _notifierFor(SourceItem source) {
    return _scanNotifiers.putIfAbsent(
      source.id,
      () => ValueNotifier<_ScanProgress>(
        const _ScanProgress(
          processed: 0,
          added: 0,
          total: 0,
          isScanning: false,
        ),
      ),
    );
  }

  bool _isScanning(SourceItem source) {
    return _scanRunning.contains(source.id);
  }

  void _showScanDialog(SourceItem source) {
    if (_scanDialogsVisible.contains(source.id)) return;
    _scanDialogsVisible.add(source.id);
    final notifier = _notifierFor(source);
    showDialog(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (ctx) {
        return ValueListenableBuilder<_ScanProgress>(
          valueListenable: notifier,
          builder: (context, progress, child) {
            return SourceScanDialog(
              processed: progress.processed,
              added: progress.added,
              total: progress.total,
              isScanning: progress.isScanning,
              onCancel: () {
                _cancelScan(source);
                _closeScanDialog(source, ctx);
              },
              onHide: () => _closeScanDialog(source, ctx),
            );
          },
        );
      },
    ).whenComplete(() {
      _scanDialogsVisible.remove(source.id);
    });
  }

  void _closeScanDialog(SourceItem source, BuildContext dialogContext) {
    if (!_scanDialogsVisible.contains(source.id)) return;
    if (dialogContext.mounted) {
      Navigator.of(dialogContext, rootNavigator: false).maybePop();
    }
  }

  void _startScan(SourceItem source) {
    if (source.type == SourceType.local) {
      _startLocalScan(source);
      return;
    }
    if (source.type == SourceType.navidrome) {
      _startNavidromeScan(source);
      return;
    }
    if (source.type == SourceType.cloudDrive) {
      _startCloudDriveScan(source);
      return;
    }
    _startWebDavScan(source);
  }

  Future<void> _refreshSource(SourceItem source) async {
    if (_isScanning(source)) {
      _showScanDialog(source);
      return;
    }
    try {
      if (source.type == SourceType.local) {
        await _startLocalScan(source, showDialog: false);
      } else {
        await _startWebDavScan(source, showDialog: false);
      }
    } catch (_) {
      if (_scanRunning.remove(source.id)) {
        _scanCancelSignals.remove(source.id);
        if (mounted) {
          final notifier = _notifierFor(source);
          final progress = notifier.value;
          notifier.value = _ScanProgress(
            processed: progress.processed,
            added: progress.added,
            total: progress.total,
            isScanning: false,
          );
        }
      }
      rethrow;
    }
  }

  Future<void> _startLocalScan(
    SourceItem source, {
    bool showDialog = true,
  }) async {
    if (_scanRunning.contains(source.id)) {
      _showScanDialog(source);
      return;
    }

    _scanRunning.add(source.id);
    _scanCancelSignals[source.id] = false;
    final notifier = _notifierFor(source);
    notifier.value = const _ScanProgress(
      processed: 0,
      added: 0,
      total: 0,
      isScanning: true,
    );
    if (showDialog) _showScanDialog(source);

    final settings = await _localService.loadSettings();
    var lastTotal = 0;
    final result = await _localService.scan(
      settings: settings,
      isCancelled: () => _scanCancelSignals[source.id] == true,
      onProgress: (progress) {
        lastTotal = progress.total;
        notifier.value = _ScanProgress(
          processed: progress.processed,
          added: progress.added,
          total: progress.total,
          isScanning: true,
        );
      },
    );

    final cancelled = _scanCancelSignals[source.id] == true;
    _scanRunning.remove(source.id);
    _scanCancelSignals.remove(source.id);

    if (!mounted) return;
    if (cancelled) {
      notifier.value = _ScanProgress(
        processed: notifier.value.processed,
        added: notifier.value.added,
        total: lastTotal,
        isScanning: false,
      );
      AppToast.show(context, '已取消扫描');
      return;
    }

    await _localService.saveLastScanCount(result.added);
    if (!mounted) return;
    final count = await _localService.getLocalSongCount();
    if (!mounted) return;
    _localSongCount.value = count;
    notifier.value = _ScanProgress(
      processed: result.processed,
      added: result.added,
      total: lastTotal,
      isScanning: false,
    );
    AppToast.show(context, '成功添加 ${result.added} 首歌', type: ToastType.success);
  }

  Future<void> _startWebDavScan(
    SourceItem sourceItem, {
    bool showDialog = true,
  }) async {
    if (_scanRunning.contains(sourceItem.id)) {
      _showScanDialog(sourceItem);
      return;
    }
    final source = _webDavConfigs.value.firstWhere(
      (e) => e.id == sourceItem.id,
      orElse: () => const WebDavSource(
        id: '',
        name: 'WebDAV',
        endpoint: '',
        username: '',
        password: '',
        path: '/',
      ),
    );
    if (source.id.isEmpty) return;
    if (source.endpoint.trim().isEmpty) {
      AppToast.show(context, '请先配置 WebDAV 地址');
      await _openWebDavSetting(sourceItem);
      return;
    }

    _scanRunning.add(sourceItem.id);
    _scanCancelSignals[sourceItem.id] = false;
    final notifier = _notifierFor(sourceItem);
    notifier.value = const _ScanProgress(
      processed: 0,
      added: 0,
      total: 0,
      isScanning: true,
    );
    if (showDialog) _showScanDialog(sourceItem);

    final result = await _webDavService
        .scan(
          source: source,
          isCancelled: () => _scanCancelSignals[sourceItem.id] == true,
          onProgress: (progress) {
            notifier.value = _ScanProgress(
              processed: progress.processed,
              added: progress.added,
              total: progress.total,
              isScanning: true,
            );
          },
        )
        .onError<WebDavScanException>((error, _) {
          _scanRunning.remove(sourceItem.id);
          _scanCancelSignals.remove(sourceItem.id);
          if (mounted) {
            notifier.value = _ScanProgress(
              processed: notifier.value.processed,
              added: notifier.value.added,
              total: notifier.value.total,
              isScanning: false,
            );
            AppToast.show(context, error.message, type: ToastType.error);
          }
          return const ScanResult(processed: -1, added: 0);
        });
    // Sentinel from the error handler above: bail out without overwriting state.
    if (result.processed == -1) return;

    final cancelled = _scanCancelSignals[sourceItem.id] == true;
    _scanRunning.remove(sourceItem.id);
    _scanCancelSignals.remove(sourceItem.id);

    if (!mounted) return;
    if (cancelled) {
      notifier.value = _ScanProgress(
        processed: notifier.value.processed,
        added: notifier.value.added,
        total: notifier.value.total,
        isScanning: false,
      );
      AppToast.show(context, '已取消扫描');
      return;
    }

    await _loadSources();
    if (!mounted) return;
    notifier.value = _ScanProgress(
      processed: result.processed,
      added: result.added,
      total: notifier.value.total,
      isScanning: false,
    );
    AppToast.show(context, '成功添加 ${result.added} 首歌', type: ToastType.success);
  }

  Future<void> _startNavidromeScan(SourceItem sourceItem) async {
    if (_scanRunning.contains(sourceItem.id)) {
      _showScanDialog(sourceItem);
      return;
    }
    final source = _navidromeConfigs.value.firstWhere(
      (e) => e.id == sourceItem.id,
      orElse: () => NavidromeSource(
        id: '',
        name: 'Navidrome',
        endpoint: '',
        username: '',
        password: '',
        salt: _navidromeRepo.newSalt(),
      ),
    );
    if (source.id.isEmpty) return;
    if (source.endpoint.trim().isEmpty) {
      AppToast.show(context, '请先配置 Navidrome 地址');
      await _openNavidromeSetting(sourceItem);
      return;
    }

    _scanRunning.add(sourceItem.id);
    _scanCancelSignals[sourceItem.id] = false;
    final notifier = _notifierFor(sourceItem);
    notifier.value = const _ScanProgress(
      processed: 0,
      added: 0,
      total: 0,
      isScanning: true,
    );
    _showScanDialog(sourceItem);

    late final ScanResult result;
    try {
      result = await _navidromeService.scan(
        source: source,
        isCancelled: () => _scanCancelSignals[sourceItem.id] == true,
        onProgress: (progress) {
          notifier.value = _ScanProgress(
            processed: progress.processed,
            added: progress.added,
            total: progress.total,
            isScanning: true,
          );
        },
      );
    } catch (e, s) {
      AppLog.instance.w(
        _logTag,
        'Navidrome扫描失败，sourceId=${sourceItem.id}',
        e,
        s,
      );
      _scanRunning.remove(sourceItem.id);
      _scanCancelSignals.remove(sourceItem.id);
      if (!mounted) return;
      notifier.value = _ScanProgress(
        processed: notifier.value.processed,
        added: notifier.value.added,
        total: notifier.value.total,
        isScanning: false,
      );
      AppToast.show(context, 'Navidrome 扫描失败，请检查服务连接', type: ToastType.error);
      return;
    }

    final cancelled = _scanCancelSignals[sourceItem.id] == true;
    _scanRunning.remove(sourceItem.id);
    _scanCancelSignals.remove(sourceItem.id);

    if (!mounted) return;
    if (cancelled) {
      notifier.value = _ScanProgress(
        processed: notifier.value.processed,
        added: notifier.value.added,
        total: notifier.value.total,
        isScanning: false,
      );
      AppToast.show(context, '已取消扫描');
      return;
    }

    await _loadSources();
    if (!mounted) return;
    notifier.value = _ScanProgress(
      processed: result.processed,
      added: result.added,
      total: notifier.value.total,
      isScanning: false,
    );
    AppToast.show(context, '成功添加 ${result.added} 首歌', type: ToastType.success);
  }

  Future<void> _startCloudDriveScan(SourceItem sourceItem) async {
    if (_scanRunning.contains(sourceItem.id)) {
      _showScanDialog(sourceItem);
      return;
    }
    CloudDriveSource? source;
    for (final item in _cloudDriveConfigs.value) {
      if (item.id == sourceItem.id) {
        source = item;
        break;
      }
    }
    if (source == null) return;
    if (!await _cloudDriveService.isAuthenticated(source)) {
      if (!mounted) return;
      AppToast.show(context, '请先登录${source.provider.displayName}');
      await _openCloudDriveSetting(sourceItem);
      return;
    }

    _scanRunning.add(sourceItem.id);
    _scanCancelSignals[sourceItem.id] = false;
    final notifier = _notifierFor(sourceItem);
    notifier.value = const _ScanProgress(
      processed: 0,
      added: 0,
      total: 0,
      isScanning: true,
    );
    _showScanDialog(sourceItem);

    late final ScanResult result;
    try {
      result = await _cloudDriveService.scan(
        source: source,
        isCancelled: () => _scanCancelSignals[sourceItem.id] == true,
        onProgress: (progress) {
          notifier.value = _ScanProgress(
            processed: progress.processed,
            added: progress.added,
            total: progress.total,
            isScanning: true,
          );
        },
      );
    } catch (e, s) {
      AppLog.instance.w(
        _logTag,
        '${source.provider.displayName}扫描失败，sourceId=${sourceItem.id}',
        e,
        s,
      );
      _scanRunning.remove(sourceItem.id);
      _scanCancelSignals.remove(sourceItem.id);
      if (!mounted) return;
      notifier.value = _ScanProgress(
        processed: notifier.value.processed,
        added: notifier.value.added,
        total: notifier.value.total,
        isScanning: false,
      );
      AppToast.show(
        context,
        e is CloudDriveException
            ? e.message
            : '${source.provider.displayName}扫描失败',
        type: ToastType.error,
      );
      return;
    }

    final cancelled = _scanCancelSignals[sourceItem.id] == true;
    _scanRunning.remove(sourceItem.id);
    _scanCancelSignals.remove(sourceItem.id);
    if (!mounted) return;
    if (cancelled) {
      notifier.value = _ScanProgress(
        processed: notifier.value.processed,
        added: notifier.value.added,
        total: notifier.value.total,
        isScanning: false,
      );
      AppToast.show(context, '已取消扫描');
      return;
    }
    await _loadSources();
    if (!mounted) return;
    notifier.value = _ScanProgress(
      processed: result.processed,
      added: result.added,
      total: notifier.value.total,
      isScanning: false,
    );
    AppToast.show(context, '成功添加 ${result.added} 首歌', type: ToastType.success);
  }

  void _cancelScan(SourceItem source) {
    final notifier = _notifierFor(source);
    _scanCancelSignals[source.id] = true;
    notifier.value = _ScanProgress(
      processed: notifier.value.processed,
      added: notifier.value.added,
      total: notifier.value.total,
      isScanning: false,
    );
    AppToast.show(context, '已取消扫描');
  }

  void _openLocalSetting() {
    Navigator.push(
      context,
      buildAppPageRoute((_) => const LocalSourceSettingsPage()),
    ).then((_) => _loadLocalCount());
  }

  Future<void> _openWebDavSetting(SourceItem source) async {
    final raw = _webDavConfigs.value.firstWhere(
      (e) => e.id == source.id,
      orElse: () => WebDavSource(
        id: source.id,
        name: source.name,
        endpoint: '',
        username: '',
        password: '',
        path: '/',
      ),
    );

    final changed = await Navigator.push<bool>(
      context,
      buildAppPageRoute((_) => WebDavEditPage(source: raw)),
    );
    if (!mounted) return;
    if (changed == true) {
      await _loadSources();
    }
  }

  Future<void> _openNavidromeSetting(SourceItem source) async {
    final raw = _navidromeConfigs.value.firstWhere(
      (e) => e.id == source.id,
      orElse: () => NavidromeSource(
        id: source.id,
        name: source.name,
        endpoint: '',
        username: '',
        password: '',
        salt: _navidromeRepo.newSalt(),
      ),
    );

    final changed = await Navigator.push<bool>(
      context,
      buildAppPageRoute((_) => NavidromeEditPage(source: raw)),
    );
    if (!mounted) return;
    if (changed == true) {
      await _loadSources();
    }
  }

  Future<void> _openCloudDriveSetting(SourceItem source) async {
    CloudDriveSource? raw;
    for (final item in _cloudDriveConfigs.value) {
      if (item.id == source.id) {
        raw = item;
        break;
      }
    }
    if (raw == null) return;
    final changed = await Navigator.push<bool>(
      context,
      buildAppPageRoute((_) => CloudDriveEditPage(source: raw!)),
    );
    if (!mounted) return;
    if (changed == true) await _loadSources();
  }

  Future<void> _openSourceAdd() async {
    final changed = await Navigator.push<bool>(
      context,
      buildAppPageRoute((_) => SourceAddPage()),
    );
    if (!mounted) return;
    if (changed == true) {
      await _load();
    }
  }

  Future<void> _openSource(SourceItem source) async {
    if (source.type == SourceType.local) {
      await Navigator.push(
        context,
        buildAppPageRoute(
          (_) => FolderBrowserPage(
            sourceId: 'local',
            sourceName: '本地音乐',
            blockedKey: 'blocked_folders',
            emptyText: '没有本地音乐文件夹',
            onRefresh: () => _refreshSource(source),
            onOpenSettings: () async {
              await Navigator.push(
                context,
                buildAppPageRoute((_) => const LocalSourceSettingsPage()),
              );
            },
          ),
        ),
      );
    } else if (source.type == SourceType.navidrome ||
        source.type == SourceType.cloudDrive) {
      await Navigator.push(
        context,
        buildAppPageRoute(
          (_) => FolderSongsPage(
            title: source.name,
            sourceId: source.id,
            folderPath: '',
          ),
        ),
      );
    } else {
      await Navigator.push(
        context,
        buildAppPageRoute(
          (_) => FolderBrowserPage(
            sourceId: source.id,
            sourceName: source.name,
            blockedKey: 'blocked_folders_${source.id}',
            emptyText: '此源没有歌曲或文件夹',
            onRefresh: () => _refreshSource(source),
            folderIcon: AppIcons.folderOpen,
            onOpenSettings: () => _openWebDavSetting(source),
          ),
        ),
      );
    }
    if (mounted) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppTopBar(
        title: '音源',
        actions: [
          IconButton(icon: const Icon(AppIcons.add), onPressed: _openSourceAdd),
        ],
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: SignalBuilder(
        builder: (context) {
          final localSources = _localSources.value;
          final webDavSources = _webDavSourceItems.value;
          final navidromeSources = _navidromeSourceItems.value;
          final cloudDriveSources = _cloudDriveSourceItems.value;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              AppPageScaffold.scrollableBottomPadding(context),
            ),
            children: [
              if (localSources.isNotEmpty)
                SourceSectionCard(
                  title: '本地',
                  children: localSources
                      .map(
                        (source) => SourceTile(
                          icon: AppIcons.folderOpen,
                          title: source.name,
                          subtitle: source.enabled
                              ? '${source.songCount} 首歌曲'
                              : '${source.songCount} 首歌曲 · 已停用',
                          enabled: source.enabled,
                          onEnabledChanged: (enabled) =>
                              _setSourceEnabled(source, enabled),
                          actions: [
                            SourceTileAction(
                              icon: AppIcons.arrowsClockwise,
                              isLoading: _isScanning(source),
                              tooltip: '扫描本地音乐',
                              onTap: () => _startScan(source),
                            ),
                            SourceTileAction(
                              icon: AppIcons.settings,
                              tooltip: '设置',
                              onTap: _openLocalSetting,
                            ),
                          ],
                          onTap: () => _openSource(source),
                        ),
                      )
                      .toList(),
                ),
              if (webDavSources.isNotEmpty) ...[
                AppSpacing.gapXl,
                SourceSectionCard(
                  title: '云端',
                  children: webDavSources
                      .map(
                        (source) => SourceTile(
                          icon: AppIcons.cloud,
                          title: source.name,
                          subtitle: source.enabled
                              ? '${source.songCount} 首歌曲'
                              : '${source.songCount} 首歌曲 · 已停用',
                          enabled: source.enabled,
                          onEnabledChanged: (enabled) =>
                              _setSourceEnabled(source, enabled),
                          actions: [
                            SourceTileAction(
                              icon: AppIcons.arrowsClockwise,
                              isLoading: _isScanning(source),
                              tooltip: '扫描云端音乐',
                              onTap: () => _startScan(source),
                            ),
                            SourceTileAction(
                              icon: AppIcons.settings,
                              tooltip: '设置',
                              onTap: () => _openWebDavSetting(source),
                            ),
                          ],
                          onTap: () => _openSource(source),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (cloudDriveSources.isNotEmpty) ...[
                AppSpacing.gapXl,
                SourceSectionCard(
                  title: '网盘',
                  children: cloudDriveSources
                      .map(
                        (source) => SourceTile(
                          icon: AppIcons.cloudDownload,
                          title: source.name,
                          subtitle: source.enabled
                              ? '${source.songCount} 首歌曲'
                              : '${source.songCount} 首歌曲 · 已停用',
                          enabled: source.enabled,
                          onEnabledChanged: (enabled) =>
                              _setSourceEnabled(source, enabled),
                          actions: [
                            SourceTileAction(
                              icon: AppIcons.arrowsClockwise,
                              isLoading: _isScanning(source),
                              tooltip: '扫描网盘音乐',
                              onTap: () => _startScan(source),
                            ),
                            SourceTileAction(
                              icon: AppIcons.settings,
                              tooltip: '设置',
                              onTap: () => _openCloudDriveSetting(source),
                            ),
                          ],
                          onTap: () => _openSource(source),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (navidromeSources.isNotEmpty) ...[
                AppSpacing.gapXl,
                SourceSectionCard(
                  title: 'Navidrome',
                  children: navidromeSources
                      .map(
                        (source) => SourceTile(
                          icon: AppIcons.musicNotes,
                          title: source.name,
                          subtitle: source.enabled
                              ? '${source.songCount} 首歌曲'
                              : '${source.songCount} 首歌曲 · 已停用',
                          enabled: source.enabled,
                          onEnabledChanged: (enabled) =>
                              _setSourceEnabled(source, enabled),
                          actions: [
                            SourceTileAction(
                              icon: AppIcons.arrowsClockwise,
                              isLoading: _isScanning(source),
                              tooltip: '扫描 Navidrome 音乐',
                              onTap: () => _startScan(source),
                            ),
                            SourceTileAction(
                              icon: AppIcons.settings,
                              tooltip: '设置',
                              onTap: () => _openNavidromeSetting(source),
                            ),
                          ],
                          onTap: () => _openSource(source),
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
