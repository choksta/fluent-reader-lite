# Fluent Reader Lite（本地优先改造版）

一款简洁、跨平台、开源的 Android RSS 阅读器。

本项目基于 [Fluent Reader Lite](https://github.com/yang991178/fluent-reader-lite)（作者 Haoyuan Liu，BSD 3-Clause 许可）改造，在原版基础上补充了本地 RSS 订阅、全文提取与关键词过滤等能力。原项目是一款优秀的 RSS 客户端，本分支的改动仅针对个人使用场景，供有类似需求的朋友参考。

## 下载

- **GitHub Releases（推荐）**：前往 [Releases](https://github.com/choksta/fluent-reader-lite/releases) 下载最新 arm64 APK。
- 仅提供 arm64 版本，适用于 Android 7.0（API 24）及以上。
- 本包使用独立签名，若从原版或其他渠道安装过，覆盖安装前请先卸载旧版。

## 主要功能

### 本地订阅（无需账号）

- 直接填写 RSS / Atom 或 RSSHub 地址即可订阅，无需注册或登录第三方服务。
- 抓取采用条件请求（ETag / Last-Modified）与每源刷新间隔（默认 10 分钟，可选 5 / 10 / 15 / 30 / 60 / 120 分钟），减少不必要的流量与请求。手动下拉刷新会跳过条件请求与节流，直接拉取最新内容；回前台/冷启动同步绕过节流但仍带条件请求；自动同步在无变化时不会空转推迟下次刷新。
- 支持订阅源分组、隐藏源、单源排序等管理。

### 阅读体验

- **全文提取**：使用 Mozilla [Readability](https://github.com/mozilla/readability)（Firefox 阅读模式同款算法）从原文网页提取正文，相比早期的 Mercury Parser 更干净、更稳定。
- 每篇文章可在「RSS 原文 / 全文抓取 / 网页」之间切换阅读方式。
- **阅读记忆**：自动记住每篇文章的阅读进度（RSS 原文 / 全文 / 网页模式各自独立）与信息流、订阅源列表的滚动位置，重开或重启后回到上次位置（列表按文章锚点定位，顶部插入新文章也不会错位）；阅读方式切换会记住到对应订阅源；设置 → 阅读提供「清除阅读记录」。
- **阅读器隐私处理**：正文渲染时移除链接中的常见追踪参数（`utm_*` 等）与 1×1 追踪像素，并屏蔽页面脚本；不影响正文图片与排版。
- 支持深色模式、阅读字号调整、已读置灰。
- **系统字重跟随**：自动读取 HyperOS / MIUI、ColorOS、OriginOS、MagicOS 等系统的全局字体粗细设置，按系统字体自身的字重轴映射，使 App 文字（含信息流标题与阅读器正文）与系统渲染保持一致；调整系统设置后切回 App 自动生效（需系统字体为可变字体）。

### 信息流管理

- **关键词过滤**：支持按正则匹配标题或摘要，命中的新文章自动标记为已读——仍可搜索、不删除，只是不再出现在未读流中。
- 按已读状态筛选、本地文章搜索（覆盖标题、摘要与正文全文）。顶栏放大镜进入独立搜索页，可输入关键词或点历史记录快速搜索；正文搜索基于剥离 HTML 后的纯文本，不会被标签干扰。搜索结果标题带清除入口，命中的关键词会高亮显示。
- 支持滑动操作（标记已读 / 星标 / 分享 / 打开菜单等）自定义。

### 订阅迁移

- **OPML 导入 / 导出**：可从其他 RSS 阅读器导出订阅列表后一键迁移，也可导出为备份。

### 其他

- **检查更新**：关于页可检查 GitHub 上的最新 Release，有新版本时弹窗提示并可跳转对应 Release 页面。
- 支持 10 种语言界面。
- iPad 与 Android 平板的双栏视图与多任务。

## 与原版的差异

本分支在原版基础上新增或调整了以下部分：

- 新增：本地 RSS 订阅（无需第三方服务）。
- 新增：关键词过滤（正则）。
- 新增：OPML 导入 / 导出。
- 新增：单源刷新间隔设置（含 10 分钟）。
- 新增：IT之家式独立搜索页（搜索历史、结果高亮）。
- 新增：阅读器追踪参数/像素清理与页面脚本屏蔽。
- 调整：列表图片按显示尺寸解码、搜索关键词缓存、标记已读不重剥正文（性能边际优化）。
- 新增：系统全局字重跟随（多厂商 ROM）。
- 新增：关于页「检查更新」——对比 GitHub 最新 Release，有新版本可跳转对应 Release 页面。
- 调整：字重跟随改用系统字体自身的字重轴映射（标题不再过粗），阅读器三种模式的正文也跟随系统字重，回前台自动刷新。
- 调整：标题加粗增量封顶（w600/w700 ≤ +120、w800 ≤ +190），ColorOS 等 1:1 字重轴的机型标题不再偏粗。
- 调整：分享文案改为「标题 + 换行 + 链接」，微信等聊天里可直接看到文章标题。
- 性能：RSS 解析移入后台 isolate（刷新不占 UI 线程）；时间格式化缓存；列表按压缩放不再重建整行；列表行取消 keep-alive；启动时并行加载配置与玻璃 shader。滚动实测 969 帧仅 1 帧超 16.7ms。
- 性能：OEM 字重 JNI 扫描移入后台 isolate（回前台异步刷新，不再阻塞 UI 线程约 60ms）；文章模板图片懒加载与异步解码，降低多图长文的内存与打开开销。
- 修复：App 长时间放后台后回到前台不刷新的问题——同步中到达的刷新请求改为排队补跑；全部源请求失败时不再推进上次同步时间并标记失败；回前台/冷启动同步失败 5 秒后自动重试一次。
- 调整：单源默认刷新间隔改为 10 分钟（与回前台同步门槛一致）；回前台/冷启动同步绕过节流但仍带 ETag / Last-Modified 条件请求（无变化时服务器可回 304）。
- 调整：本地刷新改为源级流式入库（快的源先显示，不再等最慢的源）＋连续并发池；下拉刷新会中断卡住的在途同步并立即重跑，下拉转圈跟随真正执行的那次刷新；单源请求超时 20 秒 → 10 秒。
- 新增：刷新时下拉指示器显示「更新中 x/y」进度；失败的订阅源在订阅列表标记红色感叹号（下次同步前保留）。
- 新增：首次打开文章的加载骨架屏（真实标题 + 灰色占位条）。
- 新增：阅读记忆——文章阅读进度与列表滚动位置自动保存与恢复，且与「滚动到底才已读」开关解耦（默认设置下也生效）；恢复随图片加载持续校正，防止高度变化后偏移。
- 新增：网页模式独立记忆阅读进度；设置 → 阅读新增「清除阅读记录」；删除订阅源或清理过期文章时同步清除对应进度。
- 新增：阅读排版可调——行距、页边距、两端对齐、衬线正文字体（阅读设置 → 排版）。
- 新增：文章内点击图片全屏查看（双指缩放 / 拖动平移 / 点按或 × 关闭）。
- 新增：后台定时检查更新（每小时一次，有新文章时发通知，可在设置 → 通用关闭）；首次打开会请求通知权限。
- 新增：搜索无结果引导（清空关键词按钮）；搜索时可在筛选面板选时间范围（不限 / 近 7 天 / 近 30 天）。
- 调整：阅读页切换阅读方式（原文 / 全文 / 网页）会记住到对应订阅源，重开保持该模式。
- 调整：信息流列表滚动位置改按文章锚点记忆（顶部插入新文章不再错位）；订阅源列表也记住滚动位置。
- 调整：全文提取由 Mercury Parser 改为 Mozilla Readability。
- 调整：精简构建（仅 arm64、混淆）以减小体积。
- 调整：阅读模板正文改用系统通用 sans-serif 字体（跟随 OEM 系统字体与字重轴）；网页模式打开 IT之家资讯直连移动版地址，省掉一次桌面页跳转，并减轻页面注入开销。
- 修复：应用内浏览器打开网页（如 IT之家评论展开页）在浅色系统下显示为深色——应用内浏览器 Activity 改用跟随日夜的主题。
- 修复：App 长时间放后台回前台后玻璃底栏消失或显示/隐藏动效失效——改用 `WidgetsBindingObserver` 接收生命周期（不再顶掉框架的 lifecycle 消息处理），并去掉同步期间丢弃底栏滚动跟踪/强制弹回的逻辑。

原版的 Fever、Google Reader、Inoreader、Feedbin 等第三方服务同步功能仍然保留。

## 开发与构建

需要 Flutter 3.47 或更高版本（实际使用 3.50.2，Dart 3.13+）。App 目标平台为 Android 7.0+（API 24），仅发布 arm64 版本。国内网络需设置镜像 `PUB_HOSTED_URL=https://pub.flutter-io.cn`、`FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`。

```sh
flutter pub get
dart run intl_utils:generate
flutter analyze --no-fatal-infos   # 现况：0 error / 0 warning / 24 info（material.dart 弃用，无害）

# 本地调试
flutter build apk --android-skip-build-dependency-validation

# 发布版（仅 arm64、混淆）
flutter build apk --release \
  --target-platform android-arm64 \
  --obfuscate --split-debug-info=<符号表输出目录> \
  --split-per-abi \
  --android-skip-build-dependency-validation
```

`--android-skip-build-dependency-validation` 必需：本机 AGP 版本低于 Flutter 3.50.2 期望值，不加会构建失败。`kyant_glass` 依赖以 `vendor/kyant_glass` 本地路径引入（已从 GitHub 移植内联，不走 git clone）。

本地化文件由 `lib/l10n/` 生成到 `lib/generated/`，后者不纳入版本控制，构建前需先执行 `intl_utils:generate`。

## 致谢与许可

- 本项目是 [Fluent Reader Lite](https://github.com/yang991178/fluent-reader-lite) 的衍生版本，感谢原作者 Haoyuan Liu 的出色工作。
- 全文提取使用 [Mozilla Readability](https://github.com/mozilla/readability)。
- 系统字重读取使用 [android_system_font_weight](https://pub.dev/packages/android_system_font_weight)。
- 界面基于 [Flutter](https://flutter.dev/) 构建。

本项目遵循原项目的 **BSD 3-Clause** 许可，完整条款见 [LICENSE](LICENSE)。
