import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:media_cache/media_cache.dart';

import 'app/app.dart';
import 'app/services/log/log.dart';
import 'app/services/bili/bili_collection_service.dart';
import 'app/services/haptic_service.dart';
import 'app/services/lyrico/lyrico_plugin_manager.dart';
import 'app/startup/library_warmup_service.dart';
import 'app/state/settings_state.dart';
import 'app/services/media_notification_service.dart';
import 'app/services/db/dao/song_dao.dart';

Future<void> main() => runGuardedApp(_startApp);

// runZonedGuarded 要能兜住 framework 的异步异常，binding 就必须在它的 zone
// 内部初始化——所以这里是 _startApp 的第一行，而不是 main 的第一行。
Future<void> _startApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 必须是 ensureInitialized() 之后第一件事：PlayerService._init() 会调
  // AppCacheSettings.ensureLoaded()，而 PlayerService.instance 是懒单例，
  // 可能在 main 里很早就被构造出来（比如下面的 MediaNotificationService.init()）。
  // 一旦 ensureLoaded() 先于这行跑，PrefGroup 的 onLoaded 回调拿到的就是
  // 一个 null 的 onLimitChanged，缓存大小限制会被静默地整个跳过。
  AppCacheSettings.onLimitChanged = AudioCacheService.instance.setMaxCacheBytes;
  // 日志**不等**：AppLog 在就绪前会把消息排在内存里，ensureLoaded() 完成后补写
  // 进文件。所以启动期的异常照样留得下来，但那次文件读不必挡在首帧前面。
  unawaited(AppLog.instance.ensureLoaded());

  // 首帧前所需的三组初始化互不依赖，合并成一次并发等待，缩短冷启动首帧耗时：
  // 1) 首帧设置 PrefGroups；2) edge-to-edge 系统栏模式；3) 液态玻璃着色器预热。
  await Future.wait([
    AppThemeSettings.ensureLoaded(),
    AppLayoutSettings.ensureLoaded(),
    AppBackgroundSettings.ensureLoaded(),
    PlayerStyleSettings.ensureLoaded(),
    SongListDisplaySettings.ensureLoaded(),
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
    MiuixGlassRendering.load(),
    LiquidGlassWidgets.initialize(enablePerformanceMonitor: false),
  ]);

  runApp(
    LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: const NagoMusicApp(),
    ),
  );

  // 以下都不是首帧需要的东西，全部放到 runApp 之后，和第一帧的光栅化并行跑。
  //
  // 之前它们是 runApp 前的串行 await，等于把「查询显示器支持的刷新率」「问一遍
  // 通知权限」「构造 PlayerService 和它那一堆流订阅」全垫在了用户看到第一个像素
  // 之前。这几件事都跟首帧长什么样没有关系。
  FlutterDisplayMode.setHighRefreshRate();
  Haptics.init();
  MediaNotificationService.init();
  //   - fetchAllCached() populates SongDao's static cache; every library
  //     page hits this the moment it initialises.
  BiliCollectionService.instance.ensureLoaded();
  LyricoPluginManager.instance.ensureLoaded();
  SongDao().fetchAllCached();
  // Pre-compute Albums/Artists groupings in the background so opening those
  // library pages from "我的" is instant instead of triggering a
  // fresh isolate spawn.
  LibraryWarmupService.scheduleAppStartWarmup();
}
