# Fluent Reader Lite（本地优先改造版）

一款简洁、开源的本地优先 Android RSS 阅读器。

基于 [Fluent Reader Lite](https://github.com/yang991178/fluent-reader-lite)（作者 Haoyuan Liu，BSD 3-Clause 许可）改造：无需账号即可订阅 RSS，手机端采用原生 Android 阅读页与液态玻璃胶囊底栏，支持 Mozilla Readability 全文提取、三种阅读方式、阅读记忆、系统字重跟随、关键词过滤与 OPML 迁移。原项目是一款优秀的 RSS 客户端，本分支的改动针对个人使用场景，供有类似需求的朋友参考。

## 下载

- **GitHub Releases（推荐）**：前往 [Releases](https://github.com/choksta/fluent-reader-lite/releases) 下载最新 arm64 APK。
- 仅提供 arm64 版本，适用于 Android 7.0（API 24）及以上。
- 本包使用独立签名，若从原版或其他渠道安装过，覆盖安装前请先卸载旧版。

## 主要功能

### 订阅与同步

- **本地订阅（无需账号）**：直接填写 RSS / Atom 或 RSSHub 地址即可订阅；原版的 Fever、Google Reader、Inoreader、Feedbin 等第三方服务同步仍然保留。
- **按源刷新**：每源可设刷新间隔（5 / 10 / 15 / 30 / 60 / 120 分钟或每次同步，默认 10 分钟），抓取带 ETag / Last-Modified 条件请求。
  - 手动下拉刷新会跳过条件请求与节流，直接拉取最新，并中断卡住的在途请求立即重跑；下拉指示器显示「更新中 x/y」进度。
  - 回前台 / 冷启动同步绕过节流但仍带条件请求；全部源失败时不推进上次同步时间，5 秒后自动重试一次。
  - 本地刷新按源流式入库（快的源先显示）＋连续并发池；失败的订阅源在列表标红色感叹号，顶部提供「同步失败 · 查看错误日志」入口。
- **后台检查**：每小时检查一次新文章，有新内容时发通知（设置 → 通用可关闭）；首次启动会请求通知权限，权限被关闭时在设置中提示。
- 支持订阅源分组、隐藏源、单源排序。

### 阅读体验

- **手机原生阅读页**：手机端点开文章进入原生 Android 阅读页，WebView 直接由系统合成，滑动更跟手；顶栏为返回 +「原文 / 全文 / 网页」切换，正文内左滑切到下一个模式、右滑切到上一个（两端不循环，长按选字 / 图片灯箱 / 可横向滚动页面不触发）；底栏为居中的液态玻璃胶囊（已读 / 星标 / 分享 / 上一篇 / 下一篇 5 个矢量线条图标，实时模糊 / 折射背后正文，浅色深色自动适配，带按压缩放反馈），滚动时顶底栏一起隐藏、回滑恢复。
- **三种阅读方式**：每篇文章可在「RSS 原文（本地模板）/ 全文抓取 / 网页」之间切换；全文抓取使用 Mozilla [Readability](https://github.com/mozilla/readability)（Firefox 阅读模式同款算法）；切换会记住到对应订阅源，每篇文章各模式独立保存阅读进度。
- **网页模式适配**：
  - **通用底栏适配**：网页自带的贴底固定栏保持原位，液态玻璃胶囊自动浮在它上方并留 8dp 间距，正文底部按底栏与胶囊高度预留留白；下滚时胶囊与网页底栏一起滑出，上滚一起恢复。原文 / 全文模式底部留白按胶囊高度预留。
  - **IT之家 / 快科技**：桌面文章链接自动直连移动版；隐藏站点自带的固定底栏与回到顶部按钮，只保留右侧靠下的悬浮液态玻璃评论按钮（位于胶囊上方、不遮挡，实时显示评论数，点击平滑跳到页内评论区；文章无评论入口时按钮自动隐藏）。
  - 平板上的 Flutter 双栏阅读页保留原有交互与底栏逻辑。
- **阅读排版**：支持深色模式、阅读字号、行距、页边距、两端对齐、衬线正文字体（设置 → 阅读 → 排版）；正文使用系统通用 sans-serif，跟随系统字体。
- **图片灯箱**：点击正文图片全屏查看，支持双指缩放、拖动平移、点按或 × 关闭。
- **阅读记忆**：自动保存并恢复每篇文章的阅读进度与信息流、订阅源列表的滚动位置；信息流按文章锚点定位，顶部插入新文章也不会错位；恢复过程随图片加载持续校正；设置 → 阅读提供「清除阅读记录」，删除订阅源或清理过期文章时同步清除对应进度。
- **隐私处理**：模板正文渲染时移除链接中的常见追踪参数（`utm_*` 等）与 1×1 追踪像素，并屏蔽页面脚本；不影响正文图片与排版。
- **系统字重跟随**：读取 HyperOS / MIUI、ColorOS、OriginOS、MagicOS 等系统的全局字体粗细设置，按系统字体自身的字重轴映射，使 App 文字与阅读器三种模式正文和系统渲染保持一致；调整系统设置后切回 App 自动生效（需系统字体为可变字体）。
- 首次打开显示标题骨架屏；加载失败可重试；切篇 / 切模式提供轻量加载提示。

### 信息流与搜索

- **关键词过滤**：支持按正则匹配标题或摘要，命中的新文章自动标为已读——仍可搜索、不删除，只是不再出现在未读流中；添加前会确认是否将现有匹配未读一并标为已读。
- **搜索**：覆盖标题、摘要与正文全文（搜索基于剥离 HTML 后的纯文本）；顶栏放大镜进入独立搜索页，支持搜索历史、关键词高亮与一键清空；筛选面板支持时间范围（不限 / 近 7 天 / 近 30 天）与已读筛选，空结果给出清空关键词引导。
- 订阅页常驻「仅看未读」筛选按钮，空列表给出添加订阅引导；「全部标为已读」带二次确认；外部链接打不开时弹窗提示。
- 滑动操作可自定义（标记已读 / 星标 / 分享 / 打开菜单等）；分享文案为「标题 + 换行 + 链接」。

### 订阅迁移

- **OPML 导入 / 导出**：使用系统文件选择器直接选择 `.opml` 文件（粘贴 XML 文本作为回退），也可导出备份。

### 其他

- **检查更新**：关于页可检查 GitHub 最新 Release，有新版本时弹窗提示并可跳转对应 Release 页面。
- 支持 10 种语言界面；iPad 与 Android 平板支持双栏视图与多任务。

## 与原版的差异

本分支相对原版的主要改动：

- **订阅与同步**：新增本地 RSS 订阅、按源刷新间隔、ETag 条件请求、源级流式入库与下拉抢占、后台每小时新文章通知、失败源标记与同步失败重试。
- **阅读体验**：手机端改用原生 Android 阅读页，底栏改为液态玻璃胶囊，正文左右滑切换阅读模式；全文提取由 Mercury Parser 改为 Mozilla Readability；新增网页底栏通用适配与 IT之家 / 快科技评论按钮适配、阅读排版选项、图片灯箱、阅读记忆与锚点滚动恢复；模板正文改用系统 sans-serif 并跟随系统字重；新增追踪参数 / 像素清理与脚本屏蔽。
- **信息流与搜索**：新增正则关键词过滤、独立搜索页（历史 / 高亮 / 时间范围）、仅看未读与空态引导、更多确认弹窗与无障碍修正；分享文案改为「标题 + 链接」。
- **系统与性能**：新增系统全局字重跟随（按字体字重轴映射，并对标题加粗幅度的上限做了限制，适配 HyperOS / ColorOS 等机型）；RSS 解析与字重扫描移入后台 isolate，图片懒加载 / 按尺寸解码，滚动信号按帧合并。
- **构建与发布**：仅发布 arm64 混淆精简版；关于页新增检查更新；OPML 导入改用原生文件选择器。

## 开发与构建

需要 Flutter 3.47 或更高版本（实际使用 3.50.2，Dart 3.13+）。App 目标平台为 Android 7.0+（API 24），仅发布 arm64 版本。国内网络需设置镜像 `PUB_HOSTED_URL=https://pub.flutter-io.cn`、`FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`。

```sh
flutter pub get
dart run intl_utils:generate
flutter analyze --no-fatal-infos   # 现况：0 error / 0 warning / 22 info（material.dart 弃用，无害）

# 本地调试
flutter build apk --android-skip-build-dependency-validation

# 发布版（仅 arm64、混淆）
flutter build apk --release \
  --target-platform android-arm64 \
  --obfuscate --split-debug-info=<符号表输出目录> \
  --split-per-abi \
  --android-skip-build-dependency-validation
```

`--android-skip-build-dependency-validation` 必需：本机 AGP 版本低于 Flutter 3.50.2 期望值，不加会构建失败。`kyant_glass` 依赖以 `vendor/kyant_glass` 本地路径引入（已从 GitHub 移植内联，不走 git clone）。手机原生阅读页的液态玻璃胶囊由 `android/app/build.gradle` 中的 androidx Compose 1.10.3 与 `io.github.kyant0:backdrop:1.0.6` 实现（需保持 compileSdk 36，避免引入要求 SDK 37 的版本）。本地化文件由 `lib/l10n/` 生成到 `lib/generated/`，后者不纳入版本控制，构建前需先执行 `intl_utils:generate`。

文档分工：本 README 面向使用与项目介绍；架构细节、开发约束与踩坑记录见 [AGENTS.md](AGENTS.md)。

## 致谢与许可

- 本项目是 [Fluent Reader Lite](https://github.com/yang991178/fluent-reader-lite) 的衍生版本，感谢原作者 Haoyuan Liu 的出色工作。
- 全文提取使用 [Mozilla Readability](https://github.com/mozilla/readability)。
- 系统字重读取使用 [android_system_font_weight](https://pub.dev/packages/android_system_font_weight)。
- 界面基于 [Flutter](https://flutter.dev/) 构建。

本项目遵循原项目的 **BSD 3-Clause** 许可，完整条款见 [LICENSE](LICENSE)。
