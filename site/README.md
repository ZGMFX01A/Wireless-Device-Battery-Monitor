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

下载按钮初始指向 Releases；浏览器请求 GitHub Releases API 成功后，匹配 `WirelessDeviceBatteryMonitor-vX.Y.Z.exe`。断网、限流、请求超时或缺少匹配附件时仍使用 Releases 链接。版本号来自 API，不把 Cargo 的构建占位版本或截图旧版本宣称为最新发布。

## 修改内容

- `index.html`：内容结构、中文默认文本、无 JavaScript 时的下载入口。共用图标为页面顶部的内嵌 SVG symbols，静态和动态控件均用同文档 `#icon-*` 引用；不依赖外部 SVG 遮罩，直接打开文件时也能显示。更新图形时同步对应 `assets/icons/*.svg` 与 symbol，并保留 `currentColor`。
- `css/style.css`：根级主题变量、桌面模拟、卡片与响应式布局。`prefers-reduced-motion` 下关闭滚动、呼吸、数字及过渡动效。
- `js/i18n.js`：三语页面文案；`js/app-strings.js`：选取自 `src/ui/strings.rs` 的程序原文，顺序为中文、英文、俄文。
- `js/main.js`：模拟状态、主题与语言、截图联动、搜索筛选和下载 API。模拟数据不会请求硬件；设备别名只在当前页面内使用。
- `js/devices.js`：精选设备/协议分组，`categories` 可包含多种类别，`pending` 表示协议已接入但仍待实机确认。默认显示六组，搜索时显示全部匹配项。分组数不是支持型号总数。
- `assets/`：站点内实际引用的自包含资源；截图来自应用仓库。俄文暂无素材，使用英文图并在页面注明。

截图素材可能早于当前源码，不用图片内的版本号作发布依据。更新截图时同步替换对应语言和主题文件，保留宽高比。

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
- `src/taskbar.rs`、`tooltip.rs`、`startup.rs`：固定设备、排列、底框、全屏隐藏、悬停提示、自启。
- `src/update.rs`、`src/update/network.rs`、`src/swap.rs`：续传、SHA-256、Ed25519 与替换恢复。
- 核心仓库 `src/catalog.rs`、`src/catalog/{identity,peripherals,rog,eightbitdo}.rs` 与 `src/hid/{audio,audio_ext,compx,gamepad,eightbitdo,lamzu,scyrox,steelseries,corsair,keychron_via,turtle_beach,hecate}.rs`：代表型号、协议和连接路线。
- 核心仓库 `src/bluetooth.rs`、`src/xinput.rs`：BLE/HFP 与 XInput 分档电量（5/25/60/100%）。8BitDo R8 只有在线读取，未列入支持电量的代表型号。
- 核心仓库 `ADAPTER_COMPATIBILITY.md`：Sony INZONE Buds、AJAZZ、Red Square Kiro 等当前实机验证边界。
- `docs/device-support.md` 与 `.github/ISSUE_TEMPLATE/device-support.*.yml`：适配前实测要求及语言对应申请表。
- `LICENSE`：仅供个人学习与非商业使用；不标为 MIT、Apache 或无限制商用开源。
