<!-- SPDX-FileCopyrightText: 2026 ZGMFX01A -->
<!-- SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor -->
<!-- See LICENSE in the repository root for the full terms. -->

# 产品主页

`site/index.html` 是零构建入口，可以直接打开；用 HTTP 预览可获得与 Pages 更一致的资源加载行为：

```powershell
python -m http.server 8765 --directory site
```

打开 `http://localhost:8765`。只需部署 `site/`，不需要 Node、Rust、私有核心仓库或环境变量。

## GitHub Pages

在仓库 **Settings → Pages → Build and deployment → Source** 选择 **GitHub Actions**。合并到 `main` 后，`site/**` 或 `.github/workflows/pages.yml` 的变更会自动部署，也可以手动运行 **Deploy product homepage**。站点地址为 `https://zgmfx01a.github.io/Wireless-Device-Battery-Monitor/`。

首屏始终提供两个平台的入口：Windows 10 / 11（x64，可直接运行的 EXE）与 macOS 13+（Apple 芯片和 Intel 通用的 DMG）。浏览器识别到 macOS 时优先突出 DMG，其他平台默认突出 Windows 入口。下载链接最初指向 GitHub Releases；最新 Release API 返回有效版本后，分别按附件名匹配：

- Windows：`WirelessDeviceBatteryMonitor-vX.Y.Z.exe`
- macOS：`WirelessDeviceBatteryMonitor-macOS-vX.Y.Z.dmg`

某平台附件尚未就绪时，从最近 20 个发布记录中选择该平台已有附件的最新正式版，并在按钮上标出版本号。断网、限流、超时或未找到可用附件时保留 Releases 列表入口。

## 修改内容

- `index.html`：内容结构、中文默认文本、无 JavaScript 时的下载入口。共用图标为页面顶部的内嵌 SVG symbols，静态和动态控件均用同文档 `#icon-*` 引用；不依赖外部 SVG 遮罩，直接打开文件时也能显示。更新图形时同步对应 `assets/icons/*.svg` 与 symbol，并保留 `currentColor`。
- `css/style.css`：根级主题变量、桌面模拟、卡片与响应式布局。`prefers-reduced-motion` 下关闭滚动、呼吸、数字及过渡动效。
- `js/i18n.js`：三语页面文案；`js/app-strings.js`：选取自 `src/ui/strings.rs` 的程序原文，顺序为中文、英文、俄文。
- `js/main.js`：共用的设备模拟状态、Windows / macOS 桌面切换、主题、语言、截图、搜索及下载。切换平台保留电量、充电、离线、固定与图标样式；平台专属排列独立保存于本次演示。模拟不访问硬件。
- `#history`：按设备及 6 小时、24 小时、7 天切换的电量曲线示例，使用独立演示数据，不读取设备或写入历史记录。
- `js/devices.js`：精选设备/协议分组，`categories` 可包含多种类别，`pending` 表示协议已接入但仍待实机确认。默认显示六组，搜索时显示全部匹配项。分组数不是支持型号总数。
- `assets/`：站点内实际引用的自包含资源；截图来自应用仓库。目前只展示 Windows 实机图；俄文暂无素材，使用英文图并在页面注明。

截图可能早于当前源码，不用图片内的版本号作发布依据。补录 macOS 实机图时，按 `preview-macos-{语言}-{light|dark}-{场景}.png` 命名；语言用 `zh` / `en` / `ru`，建议在相同缩放下覆盖：

- `flyout`：顶部菜单栏与其下的紧凑设备面板。
- `menubar-stacked` / `menubar-inline`：双行和横排，至少两台在线且固定的设备。
- `tooltip` / `menu`：悬停电量卡片与右键菜单。
- `settings`：菜单栏布局设置。可另补 `permissions` 权限横幅与 `notification` 低电量通知。

仅将实际采集的图片加入截图区，按平台组织并保留宽高比。

## 图标回归检查

```powershell
node --test tests/site-icons.test.cjs
```

检查全部静态及动态图标使用页面内符号，并保留主题和自选颜色继承。运行测试需要 Node；部署不需要。

## 功能核对依据

本页不依赖 README 作为功能契约。更新文案时优先复核：

- `Cargo.toml`：Rust、GPUI；`src/model.rs`：四种托盘样式、五种优先级、三语、主题、七档轮询、任务栏布局及模式默认值。
- `src/ui/strings.rs`、`panels.rs`、`dialogs.rs`、`skin.rs`：真实标签、设备编辑、磨砂、状态配色（正常 ≥50、警告 20–49、低电 <20；充电与离线优先）。提醒阈值与状态配色是独立规则。
- `src/service.rs`、`device_display.rs`：在线/离线/未知与保留读数、设备身份。页面不承诺所有设备都会提供精确电量或充电状态。
- `src/host.rs::notify_level`：0% 不触发提醒；同读数不重复；继续下降可再次提醒。`src/host.rs`：界面进程关闭后约 30 秒退出。
- `src/taskbar.rs`、`src/tooltip.rs`：Windows 任务栏小组件的显示器、位置、排列、底框和全屏隐藏，以及悬停提示。在演示中将「任务栏显示器」切到副屏，再点「断开副屏」和「重新连接」，可观察小组件暂回主屏和自动归位。托盘图标始终留在主屏。
- `src/menubar.rs`、`src/host/macos.rs`、`src/view.rs`：macOS 菜单栏、紧凑浮窗、提示卡片、菜单和系统通知。菜单栏多设备数字颜色以提醒阈值为准，独立于面板卡片配色。
- `src/startup/`、`macos/Info.plist`、`scripts/build-macos.sh` 与 `.github/workflows/release.yml`：开机自启、最低系统版本、Universal 打包和发布附件。
- `src/update.rs`、`src/update/network.rs`、`src/swap.rs`：续传、SHA-256、Ed25519 与替换恢复。
- 核心仓库 `src/catalog.rs`、`src/catalog/{identity,peripherals,rog,eightbitdo}.rs` 与 `src/hid/{audio,audio_ext,compx,gamepad,eightbitdo,lamzu,scyrox,steelseries,corsair,keychron_via,turtle_beach,hecate}.rs`：代表型号、协议和连接路线。
- 核心仓库 `src/bluetooth.rs`、`src/xinput.rs`：BLE/HFP 与 XInput 分档电量（5/25/60/100%）。8BitDo R8 只有在线读取，未列入支持电量的代表型号。
- 核心仓库 `ADAPTER_COMPATIBILITY.md`：Bloody R90 Plus、VGN Dragonfly F2 Pro Max、雷柏 MT760、LAMZU Atlantis、Sony INZONE Buds、AJAZZ、Red Square Kiro 等当前实机验证边界。
- `docs/device-support.md` 与 `.github/ISSUE_TEMPLATE/device-support.*.yml`：适配前实测要求及语言对应申请表。
- `LICENSE`：仅供个人学习与非商业使用；不标为 MIT、Apache 或无限制商用开源。
