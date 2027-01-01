# <img src="images/app-icon.png" width="40" height="40" alt="" align="top"> DockZoom

[![版本](https://img.shields.io/github/v/release/Namelessying/DockZoom?label=版本)](https://github.com/Namelessying/DockZoom/releases/latest)
[![CI](https://github.com/Namelessying/DockZoom/actions/workflows/ci.yml/badge.svg)](https://github.com/Namelessying/DockZoom/actions/workflows/ci.yml)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-1575F9?logo=apple)](#构建与运行)
[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](LICENSE)

点一下前台应用的 Dock 图标，收起它的窗口。再点一次，窗口沿 macOS 原生动画回到原位。

[下载最新正式版](https://github.com/Namelessying/DockZoom/releases/latest) · [安装与授权](#安装与授权) · [首次打开被拦截](#首次打开被拦截) · [自动更新](#自动更新) · [构建与运行](#构建与运行)

## 窗口总览和自动更新

双击 **DockZoom** 就能打开总览。按「全部」「可见」「已收起」筛选，查看每个应用的窗口数量。右侧可以直接暂停 DockZoom、切换悬停预览和摇窗聚焦，或查看权限与快捷键。

<picture>
  <source media="(prefers-color-scheme: light)" srcset="images/settings-light.png">
  <img src="images/settings.png" width="814" alt="DockZoom 窗口总览、按应用统计、权限与快捷键">
</picture>

左键点菜单栏的窗口图标，可打开小面板。右键点它，可打开快捷菜单。隐藏菜单栏图标后，仍能通过 **DockZoom 开关 → 打开总览** 或双击主应用回到窗口。

| 菜单栏面板 | DockZoom 开关 |
|---|---|
| <img src="images/menu-bar.png" width="328" alt="菜单栏窗口统计与常用开关"> | <img src="images/launcher.png" width="328" alt="DockZoom 开关运行状态与操作"> |

<sub>图中是 v0.3.1 的界面预览，使用示例数据。总览可以跟随系统切换深浅色，也可在「通用」里单独设置。正式版以 [GitHub Releases](https://github.com/Namelessying/DockZoom/releases/latest) 为准。</sub>

### v0.3.1 更新预览

- **窗口布局**将顶部标签栏居中，总览和通用页的左右卡片按行对齐。
- **点击与恢复**修复 Steam 主程序和辅助进程分开管理窗口时点不动的问题。快速连点微信时优先恢复聊天窗口，恢复普通窗口时跳过浮动面板。
- **预览与摇窗**避免过期的预览结果覆盖刚更新的窗口列表。拖动一段距离后再快速摇窗，也能触发聚焦。
- **自动更新**在重启后保留失败重试时间。GitHub 返回错误时显示状态码，方便排查。修复了多个进程交替写入日志时可能出现的乱码。

### v0.3.0 主要改动

- **自动更新**可按天检查 GitHub 正式版。安装前校验发布签名，完成后自动重启，只保留上一次备份。
- **图标**换成了带红黄绿按钮的窗口。主程序、开关、卸载器和应用内的标题与弹窗使用同一图案，菜单栏图标随系统切换黑白。
- **点击与恢复**改进了 Steam 主进程与 Helper 的识别、代理图标的排除规则和多窗口恢复。按住修饰键点击 Dock 时交给系统处理。
- **预览与快捷键**修复了鼠标停稳后预览不出现、快速切换缩略图错位、右 Shift 识别错误和暂停键重复触发。

## 安装与授权

支持 macOS 13 及以上，安装包同时包含 Apple 芯片和 Intel 版本。

1. 从 [GitHub Releases](https://github.com/Namelessying/DockZoom/releases/latest) 下载以 `.dmg` 结尾的安装包。手动安装只需这一个文件，`.dmg.sig` 供自动更新时校验。
2. 打开 DMG，将 **DockZoom.app** 拖到「应用程序」。**DockZoom 开关**和**卸载 DockZoom**可按需安装。
3. 在「应用程序」中双击 **DockZoom**。如果 macOS 提示无法验证开发者，请先看[首次打开被拦截](#首次打开被拦截)。
4. 打开后，按提示授予**辅助功能**权限，以便识别 Dock 点击并操作窗口。需要缩略图时再允许**屏幕录制**。首次恢复多个访达窗口时，系统可能另行询问是否允许控制访达。

关闭总览后，DockZoom 仍在后台运行。登录自启和更新重启时默认不打开总览。要彻底退出，选择「关于 → 退出 DockZoom」。

### 首次打开被拦截

DockZoom v0.3.0 尚未经过 Apple 公证。首次打开时，macOS 可能提示「无法验证开发者」或「Apple 无法检查是否包含恶意软件」。只有在确认安装包来自[本项目的发布页](https://github.com/Namelessying/DockZoom/releases/latest)、文件未被改动且你信任该来源时，才按以下步骤操作。

> **如果提示「已损坏」「将损坏你的电脑」或检测到恶意软件，请停止安装。** 不要按下面的步骤打开。请核对下载来源和文件完整性，必要时[反馈问题](https://github.com/Namelessying/DockZoom/issues)。

1. 在「应用程序」中双击 **DockZoom**，看到上述提示后关闭弹窗。
2. 从屏幕左上角的苹果菜单进入 **系统设置 → 隐私与安全性**（部分版本显示为「隐私与安全」）。
3. 向下滚动到 **安全性**，找到 **DockZoom** 的拦截提示，点 **仍要打开**（部分版本先点「打开」）。
4. 核对应用名称，按提示验证身份并确认打开。系统会记住这项例外，无需关闭全局安全保护。

**找不到「仍要打开」？** 这个按钮只在尝试打开后的一小时内可用。请回到「应用程序」再次双击 DockZoom，然后重新查看「隐私与安全性」。如果 Mac 由学校或公司管理，请联系管理员。

<details>
<summary>如何核对下载的 DMG 是否完整？</summary>

在「终端」中输入 `shasum -a 256`，再输入一个空格，把下载的 `.dmg` 文件拖进终端窗口，按回车。将输出开头的 64 个字符与[对应版本发布页](https://github.com/Namelessying/DockZoom/releases)中的 **DMG SHA-256** 逐一比对。如果不一致，请停止安装并重新下载。

</details>

参考 Apple 官方指南 [在 Mac 上安全地打开 App](https://support.apple.com/zh-cn/102445) 和 [打开来自未知开发者的 Mac App](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。

## 自动更新

从 0.2.x 升级时，先按上面的安装步骤手动安装一次 0.3.0 或更新版本。旧版仅提示有新版本，已安装 0.3.0 的用户可自动获取后续正式版。

在「通用 → 更新与诊断」开启「自动更新到最新正式版」。此功能默认关闭。首次开启会立即检查，之后每隔约 24 小时检查一次，睡眠期间错过的检查会在唤醒后补上。也可以点「检查更新」手动检查。

- **安装**完成后 DockZoom 会在后台重启。若开关或卸载器仍在运行，本次安装将推迟。
- **取消**时关闭自动更新开关，已下载的内容将不再安装。替换应用期间开关会暂时锁定。
- **回退**时先关闭自动更新，退出 DockZoom 和配套开关。用访达的「前往文件夹」打开 `~/Library/Application Support/DockZoom/Updates/`，解压 `Previous.zip`，将其中的应用放回「应用程序」。

更新来源为[本仓库的 GitHub Releases](https://github.com/Namelessying/DockZoom/releases)。仅处理正式版的 `v主.次.修订` 或 `主.次.修订` 标签，版本必须高于本机版本。更新器仅替换 `/Applications` 中已安装的 DockZoom 组件，不会安装你未选择的附加应用。更新包的发布签名、组件标识、版本、应用签名或权限检查失败时停止安装。每次自动更新只保留上一个版本的备份。

<details>
<summary>查看「通用」页面和更新开关</summary>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="images/general-light.png">
  <img src="images/general.png" width="814" alt="通用页面右下角的更新与诊断区域，包括自动更新开关与检查更新按钮">
</picture>

</details>

## 功能

### Dock 点击与窗口恢复

- 点击前台应用可收起可见窗口，动画跟随系统的「神奇效果」或「缩放效果」。点击后台应用会激活，点击隐藏的应用会先恢复显示。
- 恢复时优先使用当前窗口列表，补充动画期间短暂消失的窗口。若部分窗口收起失败，保留成功项，避免隐藏整个应用。
- 微信区分聊天窗口与文章等辅助窗口。Finder 多窗口恢复优先使用 AppleScript，失败时逐个恢复，且不会用隐藏整个应用兜底。

### 预览、手势和快捷键

- **悬停预览**在指针停留半秒后显示。打开「单独控制窗口」后点击预览可收起或恢复单个窗口，关闭时点击会唤起对应窗口。没有屏幕录制权限时仍显示标题。
- **摇窗聚焦**在短时间内左右摇动窗口三次后收起其他窗口，再摇一次恢复。
- **快捷键**可为运行中的应用录入组合键，已绑定但当前未运行的应用也会留在列表。默认 ⌃A 收起所有窗口，⌃⌥⇧⌘F13 暂停或恢复。暂停后保留全局快捷键。
- **排除应用**让指定的 Dock 图标保留系统点击行为并关闭悬停预览。手动绑定的快捷键仍然可用。
- **通用**中可管理登录启动、菜单栏图标、系统权限和本地诊断日志。

### 窗口统计

仅在总览或菜单栏面板打开时刷新。总数包含当前桌面的可见窗口，以及未隐藏应用中可以识别的最小化窗口。DockZoom 自身不计入总数。统计不保存窗口标题，应用未向系统提供的窗口可能无法计入。

## 历史版本

<details>
<summary>查看 v0.2.8、v0.2.7 和 v0.2.6 的改动与下载链接</summary>

### v0.2.8 代理启动壳适配

- 支持将代理/增强启动壳的 Dock 图标（如 `Antigravity Proxy.app`、`Gemini Proxy.app`、`Discord Proxy.app`、`Antigravity (Powertools).app` 以及通用的 `* Proxy.app`）映射到同目录真实运行中的应用。
- 修复点击或悬停代理启动壳 Dock 图标时，因 Bundle ID 与实际运行进程不一致导致无法触发最小化、恢复和悬停预览的问题。

历史版本：[DockZoom v0.2.8 DMG](https://github.com/Namelessying/DockZoom/releases/download/v0.2.8/DockZoom-0.2.8.dmg)

### v0.2.7 兼容性更新

- 修复 Steam 的 Dock 图标与 Helper 窗口分属不同进程时，点击后行为异常的问题。
- 修复 QQ 等应用快速连续点击 Dock 图标时，窗口状态快照滞后导致第二次点击未恢复的问题。
- 后台应用缺少 AX 窗口信息时，优先激活应用，避免误隐藏。
- 连续最小化多个窗口时增加短暂间隔，让系统动画稳定启动。

历史版本：[DockZoom v0.2.7 DMG](https://github.com/Namelessying/DockZoom/releases/download/v0.2.7/DockZoom-0.2.7.dmg)

### v0.2.6 稳定性更新

- Dock 点击回调改为读取后台窗口快照，以 O(1) 完成接管/放行决策，移除超时放行造成的“双重点击”。
- 应用启动、退出和切换时立即刷新运行应用缓存；EventTap 超时或被系统禁用时立即恢复。
- 增加窗口决策单元测试、macOS 14/15 双版本构建，以及 Address/Thread Sanitizer 检查。
- 发布包包含 Launcher、卸载器，以及可复现的 DMG 签名、公证与校验流程。

历史版本：[DockZoom v0.2.6 DMG](https://github.com/Namelessying/DockZoom/releases/download/v0.2.6/DockZoom-0.2.6.dmg)

</details>

## 技术要点

| 项 | 说明 |
|---|---|
| 原生动画 | `AXUIElementSetAttributeValue(kAXMinimizedAttribute)` 触发，动画由系统 Dock 播放 |
| 点击检测 | CGEventTap（session + headInsert）+ Dock 图标 AX 缓存 + `AXUIElementCopyElementAtPosition` 兜底；后台快照用于判断是否接管点击 |
| Dock 适配 | 底部/左侧/右侧、自动隐藏、多显示器、放大效果（读 com.apple.dock 偏好，实时刷新） |
| 窗口枚举 | AX `kAXWindows` + `CGWindowList` 双通道合并；`_AXUIElementGetWindow` 关联 windowID |
| 缩略图 | 私有 `CGSHWCaptureWindowList`（可截最小化窗口），需屏幕录制权限 |
| 权限 | 辅助功能（必需）+ 屏幕录制（缩略图可选）；无沙盒；无需关 SIP |
| 构建 | 纯 swiftc（`scripts/build.sh`），无 Xcode 工程；`scripts/make-app.sh` 打包 .app |
| 系统要求 | macOS 13+，通用二进制支持 arm64 和 x86_64 |

## 构建与运行

```bash
swift test                     # 运行回归测试
bash scripts/render-previews.sh # 用固定示例生成文档预览图
./scripts/build.sh             # 调试构建
./scripts/build.sh release     # 发布构建
./scripts/make-app.sh release  # 打包 .build/DockZoom.app
open .build/DockZoom.app       # 运行
```

也可在装有 Swift 工具链的终端运行 `swift build`。使用 `./scripts/make-app.sh release` 可同时生成开关和卸载器。

### 自动更新包的签名与测试

发布者在持有项目签名密钥的 Mac 上构建，同一发布页需附上 **DMG 及其同名的 .sig 文件**。项目只包含公钥。维护已有发布通道时请勿重新生成密钥。

```bash
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
DOCKZOOM_SIGN_UPDATE=1 ./scripts/make-dmg.sh "$VERSION"
DOCKZOOM_TEST_DMG="$PWD/.build/DockZoom-全套-$VERSION.dmg" swift test --filter testSignedInstallerAndSingleBackup
DOCKZOOM_TEST_LATEST=1 swift test --filter testRealReleaseMetadataWithoutInstallingAnything
```

可将两份文件一同重命名为 `DockZoom-<版本号>.dmg` 和 `DockZoom-<版本号>.dmg.sig`。任何修改 DMG 内容的步骤都应在生成签名前完成。仅为独立新项目初始化签名时，先在独立副本中移除旧公钥，再运行 `bash scripts/sign-update.sh --initialize`。新项目签名的包不能更新原项目。发布签名与 Apple 的 Developer ID 签名、公证各自独立。

### 对外发布签名与公证

本机构建默认使用固定开发签名（若存在）或 ad-hoc 签名，仅适合自己使用。公开分发请准备 Apple Developer 的 `Developer ID Application` 证书和 `notarytool` 钥匙串配置：

```bash
DOCKZOOM_SIGN_IDENTITY="Developer ID Application: 你的名称 (TEAMID)" \
DOCKZOOM_NOTARY_PROFILE="DockZoom-Notary" \
DOCKZOOM_REQUIRE_DISTRIBUTION=1 \
DOCKZOOM_SIGN_UPDATE=1 \
./scripts/make-dmg.sh
```

脚本会为三个 App 启用 Hardened Runtime（主 App 同时带 Finder 自动化 entitlement）、签名 DMG、提交苹果公证并装订公证票据；任一步失败都会终止发布。

### 手动测试清单

- [ ] 前台应用点 Dock 图标 → 带 genie 动画最小化；再点 → 恢复
- [ ] **微信**：聊天窗口点击最小化/恢复；打开文章后点图标回聊天；文章窗口独立最小化
- [ ] Finder：多窗口最小化后点击图标全部恢复
- [ ] 无边框/Electron 应用（如 VS Code 无边框、聊天工具）
- [ ] 悬停 Dock 图标 → 预览条出现；点缩略图最小化/恢复单窗口
- [ ] 摇窗聚焦；老板键 ⌃A；设置面板各项开关
- [ ] 手动启动打开总览，关闭窗口后仍能从开关或重新双击主程序返回
- [ ] 从「通用」启用自动更新，核对最新正式版与上次检查时间
- [ ] 验证签名不匹配时拒绝安装，安装失败后恢复已替换的组件

<details>
<summary>项目结构与源文件</summary>

## 项目结构

```
DockZoom/
├── Package.swift                       # SwiftPM 清单（标准环境用）
├── scripts/
│   ├── build.sh                        # swiftc 直接构建
│   ├── make-app.sh                     # 打包 .app bundle
│   ├── make-dmg.sh                     # 签名、公证与 DMG 发布包
│   ├── sign-update.sh                  # 用本机钥匙串中的签名密钥生成 .dmg.sig
│   ├── make-icon.swift                 # 生成全尺寸应用图标与 ICNS
│   └── render-previews.sh              # 用原生界面组件生成 README 预览图
├── Support/                            # Info.plist、图标与签名权限
├── Tests/DockZoomTests/                # 窗口决策单元测试
├── .github/workflows/ci.yml            # 双系统构建、测试与 Sanitizer
└── Sources/DockZoom/
    ├── main.swift                      # 入口
    ├── AppDelegate.swift               # 生命周期/权限/健康检查/崩溃保护
    ├── MenuBarController.swift         # 状态栏
    ├── DockEventMonitor.swift          # 点击监听 + 图标缓存 + 同步接管判定
    ├── DockDecision.swift              # 可测试的纯窗口决策逻辑
    ├── WindowStateTracker.swift        # 后台窗口状态快照（O(1) 查询）
    ├── HoverEventMonitor.swift         # 悬停监听
    ├── PreviewBarController.swift      # 悬停预览条（SwiftUI）
    ├── WindowManager.swift             # 核心：最小化/恢复/降级链/摇窗/老板键
    │   ├── FinderHandler               # Finder 特判
    │   └── WeChatHandler               # 微信特判
    ├── WindowThumbnailService.swift    # 窗口枚举/僵尸与浮窗过滤
    ├── ShakeMonitor.swift              # 摇窗手势检测
    ├── HotkeyManager.swift             # Carbon 全局热键
    ├── ScreenCaptureManager.swift      # 私有截图
    ├── SettingsManager.swift           # 偏好持久化/黑名单/老板键默认
    ├── DockMark.swift                  # 窗口图标与菜单栏共用的矢量轮廓
    ├── DockZoomIcon.swift              # 从应用包读取图标，供窗口和弹窗使用
    ├── WindowOverview.swift            # 只读统计与面板状态
    ├── PanelOverview.swift             # 完整总览和菜单栏面板
    ├── PanelStyle.swift                # 主应用和开关共用的控件样式
    ├── ShortcutTab.swift               # 快捷键录入与冲突处理
    ├── SettingsWindowController.swift  # 设置窗口与五个页面
    ├── AccessibilityManager.swift      # 权限
    ├── PrivateApis.swift               # CGS/SkyLight/Dock 位置/坐标
    ├── UpdateChecker.swift             # 检查计划、下载状态和重启
    ├── ReleasePackage.swift            # GitHub 正式版筛选与传输
    ├── UpdateSignature.swift           # 版本与安装包的发布签名校验
    ├── UpdateInstaller.swift           # 只读挂载、应用替换、备份与回退
    └── DebugLogger.swift               # 文件日志（~/Library/Logs/DockZoom/）
```

</details>

## 作者与贡献者

| 头像 | 贡献者 | 角色 |
|---|---|---|
| <img src="https://github.com/Namelessying.png" width="64" height="64" style="border-radius:50%"> | [Namelessying](https://github.com/Namelessying) | 项目发起人 / 维护者 |
| <img src="images/app-icon.png" width="64" height="64" style="border-radius:22%"> | DockZoom AI（DeepSeek 驱动） | 协作开发 / 调试 / 发布维护 |
| <img src="https://github.com/openai.png" width="64" height="64" style="border-radius:22%"> | [OpenAI Codex](https://openai.com/codex/) | 协作开发 / 代码审查 / 测试与文档维护 |

欢迎通过 Issue 反馈问题、Pull Request 提交代码，新贡献者会在此列出。

## 许可证

DockZoom 的原创代码和文档采用 [MIT + No Capture License (MITNC-1.1)](LICENSE)。下列参考项目及第三方代码仍遵循各自的许可证。

## 参考项目与致谢

| 项目 | 借鉴内容 |
|---|---|
| [oidd/DockMinimize](https://github.com/oidd/DockMinimize) (MIT) | 整体架构、Dock 位置/放大适配、私有 API 声明、Finder 特判、健康检查 |
| [Avi7ii/GetBackMyWindows](https://github.com/Avi7ii/GetBackMyWindows) (MIT) | 微信适配方案（主窗口/文章窗口/辅助进程）、AX 点击命中 |
| [JackTonyMa/DockMinimizer](https://github.com/JackTonyMa/DockMinimizer) | Dock 图标 AX 枚举反查、权限真可用判定 |
| [ejbills/DockDoor](https://github.com/ejbills/DockDoor) | 私有 API 用法参考 |
| [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos) | 最小化 API 与全屏窗口处理经验 |
| [Token Monitor](https://github.com/javis603/token-monitor) | 紧凑菜单面板、分段筛选与窗口总览的视觉参考 |
| [Liu223344/traffic-light-plus](https://github.com/Liu223344/traffic-light-plus) | listen-only EventTap、窗口筛选与自动化测试思路参考 |

## 已知限制与计划

- 原位预览与聚焦预览尚未实现，当前设置页已隐藏相关选项。
- SideBar 联动是 DockMinimize 与其自家商业应用的私有协议，未移植。
- 自动隐藏 Dock 场景：首次点击用于唤出 Dock，点击图标本身仍可正常拦截。
- 悬停缩略图依赖未公开的窗口截图接口，未来 macOS 版本可能需要继续适配。

[项目仓库](https://github.com/Namelessying/DockZoom) · [反馈问题](https://github.com/Namelessying/DockZoom/issues) · [正式版下载](https://github.com/Namelessying/DockZoom/releases/latest)
