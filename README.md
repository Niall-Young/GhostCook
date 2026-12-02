<div align="center">

<img src="Onecook/Resources/GhostCook.icon/Assets/%E9%9C%93%E8%99%B9%E5%BD%A9%E8%99%B9%E5%B9%BD%E7%81%B5%E5%9B%BE%E6%A0%87.png" width="144" height="144" alt="GhostCook Logo" />

<h1>GhostCook</h1>

<p>常用控制，一触即达。<br />Your everyday Mac controls, one click away.</p>

<p>
  <img src="https://img.shields.io/badge/macOS-13%2B-111827?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 13+" />
  <img src="https://img.shields.io/badge/Swift-5-F05138?style=flat-square&amp;logo=swift&amp;logoColor=white" alt="Swift 5" />
  <img src="https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-6366F1?style=flat-square" alt="AppKit + SwiftUI" />
  <img src="https://img.shields.io/badge/Liquid%20Glass-macOS%2026%2B-A855F7?style=flat-square" alt="Liquid Glass on macOS 26+" />
</p>

<p>
  <a href="#中文">中文</a> · <a href="#english">English</a>
</p>

<p>
  <a href="#快速开始">快速开始</a> · <a href="#核心能力">核心能力</a> · <a href="#开发与验证">开发与验证</a><br />
  <a href="#quick-start">Quick Start</a> · <a href="#features">Features</a> · <a href="#development-and-verification">Development</a>
</p>

</div>

---

<a id="中文"></a>
## 中文

### 项目简介

独立的原生实现，主面板使用 AppKit，设置使用 SwiftUI，不依赖 React、Tauri、Rust 或 WebView。主面板使用系统菜单栏状态项与无箭头 `NSPanel`，正常启动不弹出控制窗口，不显示 Dock 图标。

参考版本：OneTouch `ba2c9d7eb9502ae2964408457a0c480903694421`。本项目使用独立标识 `dev.nialyoung.onecook` 和独立偏好数据，不修改 OneTouch 的配置。应用图标使用提供的 Icon Composer 原文件 `Onecook/Resources/GhostCook.icon`，构建时生成系统图标与旧版 macOS 所需资源。参考仓库未附许可证，公开分发前需确认参考内容的使用授权。

### 核心能力

- 31 个内置控制项：桌面图标、深色模式、保持唤醒、蓝牙耳机、专注模式、夜览、屏幕保护、原彩显示、前台应用、麦克风、Xcode 缓存、废纸篓、下载目录、磁盘、剪贴板、隐藏窗口、Dock、电源模式、Music、Spotify、隐藏文件、显示休眠、分辨率、小组件、台前调度、屏幕与键盘清洁、锁屏、退出其他应用、飞书 aily。
- 插件扩展系统：在设置的“插件”页面粘贴 Git 仓库链接（支持 HTTPS、SSH、`git clone` 命令、GitHub `owner/repo` 简称）或本地目录即可安装、更新和卸载自定义插件；插件支持 SF Symbol 或本地 SVG / PNG / PDF 图标、单控制项或多控制项、动作型（`action`）与开关型（`toggle`）命令，以及独立的持久化数据目录。
- macOS 26 及以上使用 `NSGlassEffectView` 原生液态玻璃；macOS 13–25 使用 `NSVisualEffectView` 背景模糊。
- 设置窗口使用系统 SwiftUI 侧栏与分组表单：基础设置整合语言、主题色（跟随系统 / 亮色 / 暗色）、登录启动、权限与关于；控制项支持搜索、勾选与拖动排序；插件页面支持仓库安装、本地目录安装、更新、显示目录、创建示例插件与复制插件规范。侧边栏底部直接展示作者邮箱、GitHub 和 X 联系入口；界面文字不小于 14pt。
- 唤醒、深色与专注模式支持定时；偏好、定时截止时间与磁盘保护在本机保存。
- 清理下载和 Xcode 派生数据移入废纸篓；清空废纸篓会永久删除其中内容。下载与废纸篓点击后直接执行；Xcode 缓存清理、推出磁盘与退出其他应用先确认。废纸篓清空在独立后台队列运行，最长等待一小时，期间显示进度并禁止重复执行，不阻塞其他系统控制。

联系入口的 SVG 图标来自 [Simple Icons](https://github.com/simple-icons/simple-icons)（GitHub、X，CC0）与 [Lucide](https://lucide.dev/icons/mail)（邮箱，ISC）；许可随应用资源保留。

### 快速开始

[下载 GhostCook 1.0.4](https://github.com/Niall-Young/GhostCook/releases/tag/v1.0.4)，支持 Apple Silicon 与 Intel，要求 macOS 13+。

需要 macOS 13+，以及包含 macOS 26+ SDK 的 Xcode 和 XcodeGen；当前默认开发工具路径为 `/Applications/Xcode.app/Contents/Developer`，可通过 `DEVELOPER_DIR` 覆盖。测试工具链需要 macOS 14+。

```sh
./scripts/build.sh
open build/DerivedData/Build/Products/Debug/GhostCook.app
```

也可打开 `Onecook.xcodeproj`，选择 Onecook scheme 运行。工程源配置为 `project.yml`。构建使用 `Developer ID Application: Niall Young (V8GVW783CK)` 签名，需要钥匙串中存在对应证书及私钥。

### 使用方法

点击菜单栏幽灵图标打开控制面板。底栏可打开设置或退出。超过 8 项时列表保持固定高度并滚动。辅助功能仅在引导或对应控制操作时申请；自动化、蓝牙与专注状态权限按系统要求处理。

主面板控制项显示图标、名称与开关，不显示辅助文本；常规操作错误记录到系统日志，飞书 aily 启动或认证失败会弹出提示并在登录态失效时提供一键重新登录。动作完成后图标短暂显示对勾，剪贴板清空后名称显示“剪贴板已清空”两秒。清空只针对系统当前剪贴板，不删除其他应用保存的剪贴板历史。

在设置的“基础设置 → 关于”点击“检查更新”。更新检查读取 GitHub 公开的最新 Release 页面，不使用 GitHub API，也不需要账号、订阅或 Token。发现较新正式版本后，点击“更新并重新启动”，应用内下载匹配 Mac 架构的 ZIP 或 DMG（优先 ZIP），校验应用标识、版本、Developer ID 签名与 Gatekeeper 评估，通过后退出、替换原位置的应用并重新启动。替换或启动请求失败时恢复旧版本。退出等待最长 30 秒；超时会取消本次更新、保留原应用并清理暂存包，在当前设置页显示失败并允许重试，旧退出回调不会再关闭应用。应用退出后的安装错误会在下次打开更新设置时显示。应用须位于可写入的文件夹，不能直接从 DMG 或 App Translocation 路径更新；没有兼容安装包时显示错误，不触发浏览器下载。版本标签使用 `v0.1.0` 或 `0.1.0` 等数字版本；草稿与预发布不参与检查。

在设置的“控制项”页面勾选并拖动调整控制项（含已安装插件提供的控制项）；推出磁盘开关支持长按或右键打开保护名单。

在设置的“插件”页面粘贴插件仓库链接或选择本地目录即可安装，也可直接将插件仓库放到 `~/Library/Application Support/GhostCook/Plugins/` 后点击“重新加载”。插件根目录放置 `ghostcook.json`（或 `plugin.json`）：

```json
{
  "id": "my-superpower",
  "name": { "zh": "我的能力", "en": "My Superpower" },
  "description": { "zh": "一键开关自定义能力", "en": "Toggle a custom workflow" },
  "version": "1.0.0",
  "icon": "sparkles",
  "type": "toggle",
  "commands": {
    "status": "./status.sh",
    "on": "./on.sh",
    "off": "./off.sh"
  }
}
```

`icon` 可填 SF Symbol 名称或插件内相对路径（如 `icon.svg`、`icon.png`、`icon.pdf`，默认单色模板渲染，设置 `"iconTemplate": false` 可保留原色）；`type` 支持 `action`（`commands.run`）和 `toggle`（`commands.on`/`off` 或 `commands.toggle` + 可选 `commands.status`）；多控制项插件可使用 `"controls": [...]` 数组。脚本运行时会注入 `GHOSTCOOK_PLUGIN_DIR`、`GHOSTCOOK_PLUGIN_DATA_DIR`、`GHOSTCOOK_LANG`、`GHOSTCOOK_ACTION`、`GHOSTCOOK_TARGET_STATE` 与前台应用信息环境变量。仅安装你信任来源的插件。

### 开发与验证

```sh
./scripts/test.sh
```

通用 Release 构建：

```sh
CONFIGURATION=Release ./scripts/build.sh 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO
```

产物位于 `build/DerivedData/Build/Products/Release/GhostCook.app`。

自动测试覆盖配置恢复、空选择、排序、定时持久化、31 个符号、真实唤醒断言、材质和滚动布局、命令参数、输出与超时，以及 aily 状态、launchd 任务退出、启动错误与认证修复参数解析；插件测试覆盖仓库来源解析、清单与图标校验、路径穿越拦截、多控制项、本地与 Git 拉取更新、状态与动作脚本执行及设置页面路由；更新测试覆盖版本比较、安装包架构筛选、无发布版本与 HTTP 错误，以及拒绝无效应用、替换安装与失败回滚；独立子进程验证正常更新退出，以及退出等待期间接收失败、取消退出和再次退出；测试也覆盖超时保留原应用、清理暂存包、恢复检查与忽略过期退出回调。实际运行界面检查不等于所有系统操作已完成实机验收。

Debug 包可通过明确的诊断参数打开菜单栏面板或设置窗口；此入口不会进入 Release 包：

```sh
open build/DerivedData/Build/Products/Debug/GhostCook.app --args --show-controls
open build/DerivedData/Build/Products/Debug/GhostCook.app --args --show-settings
open build/DerivedData/Build/Products/Debug/GhostCook.app --args --show-plugins
```

### 常见问题

- 夜览和原彩显示使用经过运行时检查的可选 CoreBrightness 客户端；它们属于非公开系统接口，可能因系统或硬件变化不可用。专注与电源模式通过辅助功能操作系统控制中心，对应控制项需要显示在菜单栏，其标识可能随系统版本改变。
- 无耳机、未安装 Spotify/aily 或不支持的硬件不伪造可用状态。蓝牙连接、电源模式、磁盘推出、键盘拦截与授权流程仍需要对应硬件及系统权限验收。尚未在旧版 macOS 上实机验证模糊回退。
- 飞书 aily 需要 `~/.aily-cli/bin/aily-cli`；启动与认证修复在独立后台队列通过临时 launchd 任务运行，不阻塞其他控制项，不安装登录任务，退出 GhostCook 不会停止服务。当登录态失效或未登录时，会立即停止等待并提示一键在浏览器重新登录后自动启动；其他启动失败会提示具体原因并可定位到 `aily-cli.log`。
- 1.0.4 发布包使用 Developer ID 签名并通过 Apple 公证；从原有 ad-hoc 签名切换后可能需要重新授权辅助功能。独立版本不复用上游的 Tauri 自动更新安装链。
- 正常退出会释放唤醒断言、屏幕清洁和键盘拦截，并尝试关闭定时控制；关闭失败的截止时间保留，下次启动重试。

<a id="english"></a>
## English

### Overview

An independent native implementation with an AppKit menu panel and SwiftUI settings, inspired by [OneTouch](https://github.com/Cherry-Yiran/OneTouch), without React, Tauri, Rust or WebView. A system status item opens an arrowless `NSPanel`; normal launch does not show the panel or a Dock icon.

Reference revision: `ba2c9d7eb9502ae2964408457a0c480903694421`. The separate identifier `dev.nialyoung.onecook` and preference domain leave OneTouch settings untouched. The app icon uses the supplied Icon Composer source `Onecook/Resources/GhostCook.icon`; the build generates the system icon and resources for older macOS versions. No upstream license was included; confirm rights to reference content before public distribution.

### Features

- 31 built-in controls: desktop icons, Dark Mode, Keep Awake, Bluetooth headphones, Focus, Night Shift, screen saver, True Tone, front app, microphone, Xcode cache, Trash, Downloads, disks, clipboard, hide window, Dock, power modes, Music, Spotify, hidden files, display sleep, resolution, widgets, Stage Manager, screen and keyboard cleaning, lock screen, quit other apps, and Feishu aily.
- Plugin system: install, update, and uninstall custom plugins from Settings → Plugins by pasting a Git repository URL (HTTPS, SSH, `git clone` command, or GitHub `owner/repo` shorthand) or selecting a local folder. Plugins support SF Symbols or local SVG/PNG/PDF icons, single or multiple controls, `action` and `toggle` commands, and per-plugin persistent data directories.
- Native `NSGlassEffectView` Liquid Glass on macOS 26+; `NSVisualEffectView` background blur on macOS 13–25.
- Settings use the system SwiftUI sidebar and grouped form: General combines language, appearance (System / Light / Dark), launch at login, permissions and About; Controls supports search, selection and drag ordering; Plugins manages repository/folder installation, updates, starter plugin creation and spec copying. Author email, GitHub and X links sit directly at the bottom of the sidebar; interface text is at least 14 pt.
- Timers for Keep Awake, Dark Mode and Focus; preferences, deadlines and disk protection persist locally.
- Downloads and Xcode derived data are moved to Trash; emptying Trash permanently deletes its contents. Downloads and Trash execute immediately; Xcode cache cleanup, eject and quit-other-apps actions require confirmation. Emptying Trash runs on a separate background queue with a one-hour timeout, showing progress and preventing duplicate execution while keeping other system controls responsive.

Contact SVG icons come from [Simple Icons](https://github.com/simple-icons/simple-icons) (GitHub and X, CC0) and [Lucide](https://lucide.dev/icons/mail) (email, ISC). Licenses are included in app resources.

### Quick Start

[Download GhostCook 1.0.4](https://github.com/Niall-Young/GhostCook/releases/tag/v1.0.4) for Apple Silicon and Intel, requiring macOS 13+.

Requires macOS 13+, Xcode with a macOS 26+ SDK, and XcodeGen. Scripts default to `/Applications/Xcode.app/Contents/Developer`; override with `DEVELOPER_DIR`. The test toolchain requires macOS 14+.

```sh
./scripts/build.sh
open build/DerivedData/Build/Products/Debug/GhostCook.app
```

Alternatively, open `Onecook.xcodeproj` and run the Onecook scheme. `project.yml` is the source build configuration. Builds use `Developer ID Application: Niall Young (V8GVW783CK)` and require the matching certificate and private key in Keychain.

### Usage

Click the ghost menu bar icon. The footer opens Settings or Quit. More than eight controls scroll within a fixed-height list. Accessibility is requested through onboarding or related controls; automation, Bluetooth and Focus permissions follow macOS requirements.

The main panel shows each control’s icon, name and switch without secondary text. General operation errors are written to the system log, while Feishu aily startup or authentication failures show an alert and offer one-click sign-in recovery when credentials expire. Completed actions briefly show a checkmark; clearing the clipboard displays “Clipboard cleared” for two seconds. Only the current system clipboard is cleared, leaving history stored by other apps untouched.

Click “Check for Updates” in General → About. Checks use the public GitHub latest Release page without the GitHub API, an account, a subscription or a token. When a newer stable release exists, click “Update and Restart” to download a compatible ZIP or DMG within the app (ZIP preferred). The installer verifies the bundle identifier, version, Developer ID signature and Gatekeeper assessment before quitting, replacing the app in its original location and relaunching. A replacement or launch-request failure restores the previous version. The installer waits up to 30 seconds for exit; a timeout cancels the update, preserves the installed app, removes staging, and reports failure in the current settings page so checking can be retried. Stale shutdown callbacks cannot close the app after cancellation. Installation errors after the app has exited appear when update settings are next opened. The app must be in a writable folder, outside a mounted DMG or App Translocation path. A missing compatible archive displays an error without opening a browser. Release tags must be numeric versions such as `v0.1.0` or `0.1.0`; drafts and prereleases are excluded.

Select and drag controls (including controls added by installed plugins) in the Controls settings page. Long-press or right-click the eject switch to manage protected disks.

In Settings → Plugins, paste a plugin repository URL or choose a local folder to install, or place plugin folders directly in `~/Library/Application Support/GhostCook/Plugins/` and click Reload. Place a `ghostcook.json` (or `plugin.json`) manifest at the repository root:

```json
{
  "id": "my-superpower",
  "name": { "zh": "我的能力", "en": "My Superpower" },
  "description": { "zh": "一键开关自定义能力", "en": "Toggle a custom workflow" },
  "version": "1.0.0",
  "icon": "sparkles",
  "type": "toggle",
  "commands": {
    "status": "./status.sh",
    "on": "./on.sh",
    "off": "./off.sh"
  }
}
```

`icon` accepts an SF Symbol name or a relative file path inside the plugin (`icon.svg`, `icon.png`, `icon.pdf`; rendered as a monochrome template by default, or set `"iconTemplate": false` to preserve colors). `type` supports `action` (`commands.run`) and `toggle` (`commands.on`/`off` or `commands.toggle`, plus optional `commands.status`). Multi-control plugins can declare a `"controls": [...]` array. Plugin scripts receive `GHOSTCOOK_PLUGIN_DIR`, `GHOSTCOOK_PLUGIN_DATA_DIR`, `GHOSTCOOK_LANG`, `GHOSTCOOK_ACTION`, `GHOSTCOOK_TARGET_STATE`, and front-app environment variables. Only install plugins from sources you trust.

### Development and Verification

```sh
./scripts/test.sh
```

Build a universal Release app:

```sh
CONFIGURATION=Release ./scripts/build.sh 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO
```

The app is written to `build/DerivedData/Build/Products/Release/GhostCook.app`.

Automated tests cover preference recovery, empty selection, ordering, timer persistence, all 31 symbols, a real wake assertion, material and scrolling layout, command arguments, output and timeout, and aily status, launchd job exit, startup failure and auth-repair argument parsing; plugin tests cover repository source parsing, manifest and icon validation, path-traversal rejection, multi-control plugins, local and Git pull updates, status/action execution, and Settings pane routing; update tests cover version comparison, installer architecture selection, missing releases and HTTP errors, invalid app rejection, replacement and failure rollback. Separate child processes verify normal update-triggered shutdown and failure delivery, cancellation and a fresh exit within AppKit's termination loop. Tests also cover preserving the installed app on timeout, removing staging, retrying checks and ignoring stale shutdown callbacks. Inspecting the running interface does not establish acceptance of every system operation.

The Debug app supports explicit diagnostic arguments to open the menu panel or settings window; this entry is absent from Release builds:

```sh
open build/DerivedData/Build/Products/Debug/GhostCook.app --args --show-controls
open build/DerivedData/Build/Products/Debug/GhostCook.app --args --show-settings
open build/DerivedData/Build/Products/Debug/GhostCook.app --args --show-plugins
```

### Troubleshooting

- Night Shift and True Tone use optional runtime-checked CoreBrightness clients. These non-public system interfaces may be unavailable on different hardware or macOS versions. Focus and power modes operate system Control Center through Accessibility; the corresponding items must appear in the menu bar, and their identifiers may change between releases.
- Missing headphones, Spotify/aily installations or unsupported hardware never produce invented availability. Bluetooth connection, power modes, disk eject, keyboard interception and permission flows still require hardware and permission acceptance. The blur fallback has not been tested on an older macOS installation.
- Feishu aily requires `~/.aily-cli/bin/aily-cli`. Startup and auth repair run on a separate background queue via temporary launchd jobs without blocking other controls or installing a login job. Quitting GhostCook leaves the daemon running. If login has expired or is missing, GhostCook stops waiting immediately and prompts to sign in via the browser and start the service automatically; other failures report the error detail and offer to reveal `aily-cli.log`.
- The 1.0.4 release packages use Developer ID signing and are notarized by Apple. Switching from the previous ad-hoc signature may require Accessibility authorization again. This independent version does not reuse the upstream Tauri update installer.
- Normal exit releases wake assertions, screen cleaning and keyboard interception, and attempts to turn off timed controls. Failed deadlines remain saved for retry on the next launch.
