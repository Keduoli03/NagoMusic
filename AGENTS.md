# AGENTS.md

UI 规范更新日期：2026-12-14

设置滑动条规范（2026-12-12）

- `LabeledSlider` 必须给轨道传递撑满可用宽度的紧约束。回归测试检查实际绘制宽度和两端拖动，不能仅断言滑块组件存在。

播放器主题规范（2026-12-12）

- 九套主题均遵循播放器独立的明暗偏好，跟随系统读取平台亮度。预览、频谱、背景、系统栏和封面取色前景必须匹配。外观面板固定「主题 / 自定义」入口，设置页直接展示当前选项，不在设置项之前铺开主题网格。

- 时针使用矢量线框机芯，不用写实齿轮贴图。表盘、刻度和指针共用 `DialTint` 的当前封面色，缺图回退主题色。短句沿表盘排布，长句与西文优先横排，缺词时显示当前曲目封面。卡带材质不得烘焙曲目信息、专辑图或播放进度。

- 顶栏中央仅显示 `SpectrumTrace`，没有数据时使用静线。只在用户授权且当前播放会话有效时读取本应用频谱，不接系统混音。时针贴顶，居中曲目信息以两侧等宽槽定位；星尘封面和粒子统一使用等比中心裁切的方图。

- `PlayerStylePreset` 的名称是存档键。新增版式在此声明能力，设置页和快捷面板共用 `PlayerStyleGrid`，不修改播放队列和全局配色。
- 普通主题预览与播放页共享 `PlayerComposition` 和 `ThemeStage`，绘制材质见 `lib/app/theme/player_art.dart`。缩略图静止，离屏、暂停和减少动态效果时停止循环绘制。横屏分栏只显示一份完整歌词。

- 播放队列在歌曲副标题显示「下一首播放」标记，仅标记紧接当前曲目且仍待优先播放的条目。随机播放先播完这段队列，再继续随机。手动跳离或拖散这段队列时，优先状态只保留当前曲目之后连续的指定条目。
- 媒体通知启用歌词时，在当前歌词字段中同时显示可用的原文与译文，歌词置顶设置决定该字段的位置。切歌和关闭歌词时清除旧歌词。

This guide is for coding agents working in `nagomusic` (Flutter/Dart).
It documents the build/lint/test workflow and the code conventions used in this repo.

## 1) Project Snapshot

- Stack: Flutter app (Dart SDK `^3.10.8`, Material 3).
- Primary target in docs/CI: Android.
- Main source dirs: `lib/`, `test/`, platform folders (`android/`, `ios/`, `web/`, etc.).
- Entry point: `lib/main.dart`.
- App root widget: `NagoMusicApp` in `lib/app/app.dart`.
- Lints: `flutter_lints` via `analysis_options.yaml`.

## 2) Setup Commands

Run from repository root: `F:\ALL\Music\nagomusic`.

```bash
flutter --version
flutter pub get
```

If tooling or generated files seem stale:

```bash
flutter clean
flutter pub get
```

## 3) Build / Run Commands

Local debug run:

```bash
flutter run
```

Release APK build:

```bash
flutter build apk --release --split-per-abi
```

Optional platform checks (if needed by task):

```bash
flutter build ios
flutter build web
flutter build windows
```

## 4) Lint / Format Commands

Static analysis (primary lint gate):

```bash
flutter analyze
```

Formatting (preferred before commit):

```bash
dart format .
```

Tip: format changed files first, then run full `flutter analyze`.

UI 规范门禁（第二道栅栏，独立于 `flutter analyze`）：

```bash
bash tool/ui_lint.sh            # 与基线比对，任何一项指标变多就退出码 1
bash tool/ui_lint.sh --report   # 只打印当前各项计数，不比对
bash tool/ui_lint.sh --update   # 把当前计数写回 tool/ui_lint_baseline.txt
```

- **改动任何页面 UI 之前先提交本次改动，改完后、提交前跑一次 `bash tool/ui_lint.sh`**。
  它统计 `fontSize:` / `EdgeInsets.*` / `SizedBox(height|width: 数字)` /
  `BorderRadius.circular(` / `Color(0x` / `Colors.white|black|grey` /
  `appBar: AppBar(` / `AlertDialog(` / `showSnackBar(` /
  `SwitchListTile|CupertinoSwitch(` 这类散值写法在 `lib/` 下的出现次数，
  与 `tool/ui_lint_baseline.txt` 比对，只要求"不新增"，不要求存量归零。
- 新 UI 代码一律走 `lib/app/theme/tokens.dart` 里的 `AppColors` /
  `AppRadii` / `AppSpacing` / `AppTypography`，不要在页面里手写
  `fontSize:` / `Color(0xFF...)` / `BorderRadius.circular(数字)` 等散值。
- `--update` **只在真正还清了一批技术债之后**才用；不要为了让红变绿而
  在改动里顺手 `--update` 掩盖新增的违规。
- 本门禁不接入 `flutter test`——样式规范失败不应该表现成用例失败。

## 5) Test Commands

Run all tests:

```bash
flutter test
```

Run a single test file (important):

```bash
flutter test test/lyrics_parser_test.dart
```

Run a single test by name pattern (important):

```bash
flutter test test/lyrics_parser_test.dart --plain-name "parse translation line with same timestamp"
```

Run widget test file:

```bash
flutter test test/widget_test.dart
```

Machine-readable output (CI/debug tooling):

```bash
flutter test --reporter expanded
```

**`flutter test` alone is no longer sufficient.** `packages/bili_api` is a
separate local package (path dependency) with its own `test/`; the root
`flutter test` runner does not recurse into it. Use `tool/test_all.sh` to run
the root suite and every local package's suite in one go, failing if any of
them fails:

```bash
bash tool/test_all.sh
```

## 6) CI/Release Notes

- Workflow file: `.github/workflows/build-release.yml`.
- On push to `main`/`master` when `pubspec.yaml` changes (or manual dispatch), CI:
  - sets up Flutter stable + Java 17,
  - runs `flutter pub get`,
  - builds release APKs split per ABI,
  - creates GitHub release assets.
- Signing is secret-driven (`ANDROID_KEYSTORE_BASE64`, signing password/alias/key).

## 7) Repository-Specific Coding Conventions

These conventions are inferred from current code and should be preserved.

### Imports

- Order imports in groups:
  1. Dart SDK imports (`dart:*`),
  2. package imports (`package:*`),
  3. relative project imports (`../` / `./`).
- Keep one import per line.
- Prefer relative imports within `lib/` modules unless package import is clearer for tests/public API.
- Avoid unused imports; keep analyzer clean.

### Formatting and Structure

- Use `dart format` output as source of truth.
- Keep functions focused; extract helpers when a method grows significantly.
- Prefer trailing commas in multiline widget trees/argument lists for stable formatting.
- Avoid adding comments unless logic is non-obvious.

### Types and Null Safety

- The codebase is null-safe; keep strict null handling.
- Prefer explicit types when they improve readability; `final` is common for locals.
- Use `const` constructors/widgets where possible.
- Use `required` named parameters for mandatory inputs.
- Encode optionality intentionally (`Type?`) and guard before use.

### Naming

- Classes/enums/types: `PascalCase` (e.g., `PlayerService`, `SourceItem`).
- Files: `snake_case.dart`.
- Methods/variables/fields: `lowerCamelCase`.
- Private members: leading underscore (e.g., `_init`, `_prefsThemeMode`).
- Constants: `static const` with meaningful prefixes (e.g., `_prefs...`, `_default...`).

### State Management Patterns

- Existing patterns: `ValueNotifier`, `signals`, and service singletons.
- For UI state that must trigger rebuilds, follow existing notifier/signal style in nearby files.
- Avoid introducing a new state-management framework unless explicitly requested.

### Async and Lifecycle Safety

- In `StatefulWidget` async flows, check `mounted` before UI updates/navigation.
- Dispose owned notifiers/controllers/subscriptions in `dispose()`.
- In services, clean up timers/streams when adding new long-lived resources.
- Prefer `Future<void>` for async side-effect methods.

### Error Handling and Logging

日志层在 `lib/app/services/log/`，入口是 `AppLog.instance`（`import '<相对路径>/log/log.dart';`）。

```dart
AppLog.instance.d(tag, message);                 // 调试：仅在用户打开「调试模式」时记录
AppLog.instance.i(tag, message);                 // 信息：同上
AppLog.instance.w(tag, message, [error, stack]); // 警告：永远记录 + 立即落盘
AppLog.instance.e(tag, message, [error, stack]); // 错误：永远记录 + 立即落盘
```

- **不要再写 `if (kDebugMode) debugPrint(...)`**。这个写法在 release 包里一条都不记，
  而用户手上跑的正是 release 包。裸 `debugPrint` 仍会被钩子收进日志，但没有级别和
  堆栈，只适合临时排查。
- `tag` 用类名，**不能包含冒号**（会破坏日志文件的行解析）。习惯写法是在类里放一个
  `static const String _logTag = 'XxxService';`。
- catch 住异常时写成 `catch (e, s)`，把 `e, s` 一起传给 `w` / `e`，否则日志里没有堆栈。
- Wrap fallible IO/network/database calls in `try/catch` where failures are expected.
- **什么该记**：网络、文件、数据库、JSON 解析、平台通道失败，以及用户主动触发的操作
  （备份/导入/登录/扫描/下载）失败——这些用户看得见，但不记就查不到原因。
- **什么不该记**（保持空 catch）：错误路径里的尽力而为收尾（`dispose`、`stop`）、
  「先试 A 失败再退 B」的能力探测、以及每首歌都会跑一次的循环内失败（会刷屏，
  需要的话在循环外记一条汇总的 `w`）。
- **`compute()` 送进后台 isolate 的函数里不要调 `AppLog`**——它是主 isolate 的单例，
  在子 isolate 里拿到的是另一个互不相通的空实例，写了也看不到。
- 全局未捕获异常已经由 `runGuardedApp()` + `installErrorHandlers()` 在 `main.dart` 接管，
  不需要在页面里再兜一层。
- Provide safe fallback behavior on failure (defaults, retries, or early returns).

### 键盘与安全区（全局约定）

页面正文**一律不随键盘变形**。这条由 `AppPageScaffold` 统一保证，页面不需要也不应该
自己处理：

- `resizeToAvoidBottomInset` 默认 `false`，别改成 `true`。
- `AppPageScaffold` 会给正文套一层修正过的 `MediaQuery`：`viewInsets` 清零，
  `padding.bottom` 用 `viewPadding.bottom` 复原。
- **底部安全区一律读 `MediaQuery.viewPaddingOf(context).bottom`，不要读
  `padding.bottom`。** Flutter 里 `padding = viewPadding - viewInsets` 且钳在 0，
  键盘一弹起 `padding.bottom` 就从导航栏高度塌成 0，所有按它算的底部留白会缩掉
  一条导航栏，表现为「键盘升起时页面轻微拉伸/窜动」。列表底部留白统一走
  `AppPageScaffold.scrollableBottomPadding(context)`。
- 例外是**弹窗 / 底部面板 / Toast**：它们挂在 Navigator 的 Overlay 上，在上述修正
  之外，本来就该读 `viewInsets` 把自己顶到键盘上方——那里的 `viewInsets` 用法是对的，
  不要跟着改。
- 回归测试在 `test/app_page_scaffold_inset_test.dart`，改动这块前先跑它。

### UI and Theming

- 自动与手动检查更新共用 `AppDialogShell` 和 `AppDialogButton`。更新说明可滚动，操作区在窄屏或大字时纵排。自动检查只提示可用更新，手动检查失败时提供原地重试和发布页入口。

- `AppTopBar` 子页面返回区默认使用 `AppIconSize.tapTarget`，标题与返回区之间使用 `AppSpacing.xs`。自定义搜索框可显式指定间距。
- `MediaListHeader` 仅在提供双击功能时传入 `onConfigurePlay`，避免空回调延迟单击。`PlaybackModeButton` 使用 `AppIconSize.tapTarget` 保证最小热区，长文本在排序和多选入口之前截断。
- 从音源管理进入本地或 WebDAV 文件夹列表，下拉与顶栏刷新仅扫描所选音源，空列表与短列表也可下拉。进入具体目录后只扫描该目录。
- 文件夹刷新期间保持缓存列表可用，下拉和顶栏共用刷新状态。仅标记最近一次成功刷新实际新增的音频，使用 `MediaListTile.titleBadge` 与主题配色。

图标约定（2026-12-08）

- 业务图标统一使用 AppIcons / AppIconsFilled 的 Phosphor Regular / Fill。尺寸按用途使用 AppIconSize。播放与主动收藏切换用 MorphNext，展开箭头旋转，导航直接切换选中图形。
- 迷你栏与全屏播放器共用 TransportIcon，播放与暂停使用连续路径动画，并响应系统减少动态效果设置。

玻璃面板规则（2026-12-12）

- 设置与「我的」分组复用 `AppSettingSection`。玻璃模式通过行距分组，实底模式遵循调用方的分割线设置。
- 关于页用 `AboutTheme` 控制全屏背景和名称流光，分组启用 `AppSettingSection.useThemeSurface`，让底色跟随滚动从半透明过渡到主题实底，其他页面默认沿用玻璃材质。
- `LiquidGlassSurface` 在同一圆角裁剪区域内先绘制完整底色，再叠加定向柔光。高光淡出的位置也应保留面板与页面的明度差。材质取值统一见 `lib/app/theme/app_glass.dart`。

- Respect existing Material 3 + dynamic color setup in `lib/app/app.dart`.
- Reuse shared components under `lib/components/` before creating new primitives.
- Keep theme-dependent colors derived from `Theme.of(context).colorScheme` when possible.

### Data/Service Layer

- Service classes live under `lib/app/services/`; keep side effects there rather than UI layer.
- Repositories/DAO patterns already exist (`SongDao`, WebDAV repositories); extend them consistently.
- For persistent settings, follow the `SharedPreferences` pattern in `settings_state.dart`:
  - define key constants,
  - expose notifier/signal,
  - implement `ensureLoaded()` and setter methods.

## 8) Testing Expectations for Agents

- For logic-only changes: run targeted tests first, then `flutter analyze`.
- For UI changes: run impacted widget test files (or add/update tests if needed).
- For parser/service changes: add or update focused unit tests in `test/`.
- Prefer smallest useful test command during iteration; run broader suite before handoff.

## 9) Cursor/Copilot Rule Files

Checked paths:

- `.cursorrules`
- `.cursor/rules/`
- `.github/copilot-instructions.md`

Current status in this repository: no Cursor rule files or Copilot instruction file were found.
If these files are added later, update this document and treat them as higher-priority agent instructions.

## 10) Practical Agent Workflow

1. Read nearby code and follow local patterns before editing.
2. Make minimal, scoped changes.
3. Run `dart format` on touched files.
4. Run the most relevant single test(s).
5. Run `flutter analyze`.
6. Summarize what changed, what was run, and any remaining risks.

Keeping changes small, idiomatic, and validated is preferred over large refactors.

保留现有用户行为。
