<div align="center">

<img src="assets/logo.png" width="96" height="96" alt="Wireless Device Battery Monitor" />

# Wireless Device Battery Monitor

**Mouse, keyboard, and headset batteries at a glance on the Windows taskbar or macOS menu bar.**

No more opening driver apps one by one, or remembering to charge only after a peripheral dies.

<br/>

[![Latest Release](https://img.shields.io/github/v/release/ZGMFX01A/Wireless-Device-Battery-Monitor?display_name=tag&sort=semver&style=flat-square)](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases)
[![Platform](https://img.shields.io/badge/Platform-Windows-0078D6?style=flat-square&logo=windows&logoColor=white)](https://www.microsoft.com/windows)
[![macOS](https://img.shields.io/badge/macOS-13%2B-555?style=flat-square&logo=apple&logoColor=white)](#macos)
[![Downloads](https://img.shields.io/github/downloads/ZGMFX01A/Wireless-Device-Battery-Monitor/total?label=Downloads&logo=github&style=flat-square)](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases)
[![License: Non-Commercial](https://img.shields.io/badge/License-Non--Commercial-orange?style=flat-square)](LICENSE)
[![Stars](https://img.shields.io/github/stars/ZGMFX01A/Wireless-Device-Battery-Monitor?style=flat-square&logo=github)](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/stargazers)
<br/>
[![Rust](https://img.shields.io/badge/Rust-1.85%2B-DEA584?style=flat-square&logo=rust&logoColor=white)](https://www.rust-lang.org/)
[![GUI Framework](https://img.shields.io/badge/GUI-GPUI-black?style=flat-square)](https://github.com/zed-industries/zed)

[简体中文](README.md) | **English** | [Русский](README.ru.md)

<br/>

[**⬇ Download for Windows / macOS**](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases) &nbsp;·&nbsp; [Product website](https://zgmfx01a.github.io/Wireless-Device-Battery-Monitor/) &nbsp;·&nbsp; [What's new](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases) &nbsp;·&nbsp; [Report an issue](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues)

<sub>[Highlights](#features) · [Preview](#preview) · [Quick Start](#quick-start) · [Devices](#devices) · [Compatible Mode](#compatible-mode) · [FAQ](#faq)</sub>

</div>

<br/>

---

<a id="preview"></a>

## 🖼️ At a Glance

These screenshots show Windows. Try the macOS menu bar in the [interactive demo](https://zgmfx01a.github.io/Wireless-Device-Battery-Monitor/#demo).

<div align="center">

<table>
  <tr>
    <th align="center">Light device panel</th>
    <th align="center">Dark device panel</th>
  </tr>
  <tr>
    <td align="center"><img src="assets/preview-en-light-flyout.jpg" alt="Light device panel in English" /></td>
    <td align="center"><img src="assets/preview-en-dark-flyout.jpg" alt="Dark device panel in English" /></td>
  </tr>
</table>

<sub>Click the tray icon to open the device panel: large battery numbers, connection status, and last update time on one screen.</sub>

</div>

<details>
<summary>View settings</summary>
<br/>

| Light settings | Dark settings |
| :---: | :---: |
| ![Light settings in English](assets/preview-en-light-settings.jpg) | ![Dark settings in English](assets/preview-en-dark-settings.jpg) |

</details>

<br/>

---

<a id="features"></a>

## ✨ Fewer Interruptions, More Peace of Mind

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🔋 Battery at a glance</h3>
      Four battery icon styles in the tray or menu bar: capsule, vertical bar, number, or ring.<br/>
      Prioritize your mouse, your keyboard, or whichever device is <b>lowest</b>.
    </td>
    <td width="50%" valign="top">
      <h3>📌 Pin the devices you want to see</h3>
      On Windows, pin devices to the taskbar on your primary or secondary monitor. Place the widget beside the tray or at the left edge, with an optional translucent backdrop. If the secondary monitor disconnects, the widget moves to the primary and returns when you reconnect it.<br/>
      On macOS, pin online devices to the top menu bar. Two or more use a multi-device strip.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🏷️ All devices together, named your way</h3>
      Mice are detected through their receiver; keyboards and Bluetooth devices each have an add button.<br/>
      Click the pencil to rename — “Office mouse”, “Travel headphones” — and tooltips and reminders follow.
    </td>
    <td width="50%" valign="top">
      <h3>🔔 Reminds you to charge, without nagging</h3>
      Thresholds of 10%, 20%, 30%, or off; each level triggers only once.<br/>
      No reminders while a device reports charging or fully charged.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎨 Easy on the eyes, your way</h3>
      Light, dark, or system theme, with adjustable frosted transparency.<br/>
      Interface in Chinese, English, Russian, or following the system.
    </td>
    <td width="50%" valign="top">
      <h3>🌙 Quiet in the background, honest readings</h3>
      Monitoring continues when you close the panel. On Windows, the UI process exits about 30 seconds after closing.<br/>
      If a battery can't be read, it says so — “unknown” never becomes 0%.
    </td>
  </tr>
</table>

> [!TIP]
> Hover over the tray or menu bar icon to see device names, category icons, and color-coded battery levels; right-click for Settings, Refresh Now, or Quit. When a shared 2.4 GHz receiver can't identify the connected model, it shows the receiver's name and icon.

<br/>

---

<a id="quick-start"></a>

## 🚀 Three Steps to Start

### Windows

**For 64-bit Windows 10 / 11.** A single portable executable — nothing to install.

1. **Download and run** — Get `WirelessDeviceBatteryMonitor-v<version>.exe` from the [releases page](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases), put it somewhere convenient, and double-click it.
2. **Add your devices** — Find the icon in the taskbar notification area and click it to open the panel. Mice are detected automatically once their receiver is plugged in. For a 2.4 GHz keyboard, plug in its receiver and choose “Add Keyboard”. Pair and connect Bluetooth devices in Windows first, then choose “Add Bluetooth”.
3. **Make it yours** — Pick the tray style, display priority, and reminder threshold, and turn on “Start with Windows” if you like.

> [!NOTE]
> No window at startup is normal — the app waits quietly in the tray. If you can't see the icon, check the hidden icons area on the right of the taskbar and drag it into the visible tray.

<details>
<summary>Install with Scoop (Community-maintained)</summary>
<br/>

You can also install the app with [Scoop](https://scoop.sh/) via the unofficial, community-maintained [groot-scoop-bucket](https://github.com/greatkeke/groot-scoop-bucket):

```powershell
scoop bucket add groot https://github.com/greatkeke/groot-scoop-bucket
scoop install groot/wireless-device-battery-monitor
```

When installed via Scoop, keep the in-app auto-updater turned off, quit the tray app before upgrading, and update with `scoop update` instead.

</details>

<details>
<summary>Upgrading from an older version / moving the app</summary>
<br/>

- When upgrading, exit the old version from its tray menu before running the new one.
- Enabling startup in the new version removes the legacy startup entry only after successfully writing the new one. This also works if the old executable has already been deleted; there is no need to run it again.
- After moving or renaming the executable, enable “Start with Windows” again to update the same startup entry to the current path; disabling it removes that entry.

</details>

### macOS

**Requires macOS 13 Ventura or later.** The Universal disk image supports Apple silicon (arm64) and Intel (x86_64).

These steps apply to releases with a DMG asset. If the latest release only has an EXE, the macOS package has not been published there yet.

1. **Install and open** — Download `WirelessDeviceBatteryMonitor-macOS-vX.Y.Z.dmg` from [Releases](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases). Open the disk image, drag `WirelessDeviceBatteryMonitor.app` to Applications, launch it from there, and eject the disk image.
2. **Connect devices and grant access as needed** — Pair and connect Bluetooth devices in System Settings → Bluetooth before adding them in the app. If the panel shows a permission banner, go to System Settings → Privacy & Security and allow Input Monitoring for affected HID receivers or Bluetooth access for Bluetooth battery reads, then rescan. **After updating**, if an older entry is already listed under Input Monitoring and the banner persists, select it, click `-` to remove it, click `+` to add the updated app again, and reopen the app.
3. **Use the top menu bar** — Left-click to open or close the panel below the icon, hover for the battery card, or right-click to refresh, rescan, open settings, change icon style, or quit. Pin devices from their cards: one pinned online device uses the selected battery icon; with two or more, choose Compact Stacked (icon above) or Single Row (icon on the left) under Menu Bar Layout.
4. **Start at login (optional)** — Enable Launch at Startup in the app. It creates a per-user LaunchAgent in `~/Library/LaunchAgents/`. If you move the app, re-enable the setting to update the launch path.

If macOS blocks the first launch, confirm the disk image came from the official release and follow the app-specific prompt under Privacy & Security. If battery alerts do not appear, check that macOS allows notifications for the app.

### Read-only diagnostics

Quit the app and the vendor utility, then replace `0c45:fdfd` with your device’s `VID:PID`. These commands enumerate HID interfaces; add `--probe` to run audited read-only battery queries. See the [device information guide](docs/device-support.md#english) for more options.

**Windows**
```powershell
.\WirelessDeviceBatteryMonitor.exe --diag 0c45:fdfd | Out-Host
```

**macOS**
```sh
/Applications/WirelessDeviceBatteryMonitor.app/Contents/MacOS/WirelessDeviceBatteryMonitor --diag 0c45:fdfd
```

<br/>

---

<a id="devices"></a>

## 🎧 Which Devices Work?

Mice, keyboards, and headsets, over 2.4 GHz receivers and Bluetooth. **Support for a brand does not mean every model is supported** — expand for details.

<details>
<summary>View supported devices</summary>
<br/>

| Device type | Supported models and connections |
| --- | --- |
| Logitech wireless mice | Selected LIGHTSPEED, Unifying, Bolt, and other receivers with compatible mice, including supported models in the G502 X, G903, and PRO X SUPERLIGHT families. |
| Razer wireless mice | Selected HyperSpeed wireless mice, including supported models in the Basilisk, Viper, and DeathAdder families. |
| ASUS ROG wireless peripherals | Selected wireless mice, keyboards, and Omni receiver combinations. The pairing list may be unavailable on some Omni receivers. See [Issue #3](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/3). |
| Other wireless mice and keyboards | Selected MCHOSE, AULA, KYSONA, Weikav / NUT75, and ARDOR GAMING devices, depending on the model and connection mode. |
| Wireless headsets | Selected Logitech, Razer, ASUS ROG, MCHOSE, and HyperX models. HyperX covers Cloud II / II Core, III / III S, Alpha / Alpha 2, Flight / Flight S, Stinger Core, and Core Wireless on specific USB receivers. |
| HyperX wireless mice | Pulsefire Haste, Haste 2 / Core / Mini, and Dart on specific receivers; the original Haste also supports USB cable mode. |
| Bluetooth mice, keyboards, headphones, and more | Paired and connected devices that expose a readable battery level. |

Changing a device's connection mode can also affect battery availability. For example, a keyboard's 2.4 GHz and Bluetooth modes require separate compatibility checks. Charging status and battery accuracy depend on the information provided by the device; some devices report a battery level without reporting whether they are charging.

Battery-powered peripherals can be monitored in USB mode when they report an actual battery level. Battery-free wired peripherals are excluded.

</details>

<a id="compatible-mode"></a>

### 🧪 Model not listed? Try Compatible mode

Settings offer two recognition modes, and you can switch at any time:

| | Normal mode (default) | Compatible mode (experimental) |
| --- | --- | --- |
| Best for | Devices already on the supported list | Devices that share a brand and receiver with a supported model but aren't recognized yet |
| What it does | Uses only verified rules, stability first | Follows registered shared receivers to recognize sibling devices |
| How it shows | Exact model name and icon | Newly recognized devices get a generic name and category icon |

Compatible mode also has a second switch, **Probe unknown devices** (off by default). When enabled, it sends **read-only** battery queries to eligible unregistered wireless peripherals to try to read their battery level.

> [!NOTE]
> Devices already recognized or previously identified by exact model keep their names and icons in Compatible mode. Whether probing succeeds or not, use **Copy probe diagnostics** next to **Check Updates** in Settings and paste the report into an issue to help get your device officially supported; the report omits serial numbers and local paths.

<details>
<summary>Recognition modes in detail</summary>
<br/>

- **Normal mode (default)**: uses the existing verified device and protocol rules.
- **Compatible mode (experimental)**: can be enabled in Settings after confirmation. By default, it only extends recognition to sibling devices paired with registered shared receivers and sends no active probes to unknown devices. Newly recognized sibling devices use a generic name and category icon. Known devices and devices previously identified by exact model retain their names and icons.
- **Probe unknown devices (experimental, off by default)**: a separate switch in Compatible mode. After confirmation, the first three controlled probe variants send read-only battery queries to eligible unregistered wireless peripherals. Use **Copy probe diagnostics** next to **Check Updates** in Settings to include a report in an issue. The report omits serial numbers and local paths.
- **Switching modes and downgrading**: bound devices that depend on probing stay listed as offline with a hint when you turn probing off or return to Normal mode. An older version without recognition modes ignores the new fields when it saves your settings. After upgrading again, restore the settings you need and re-add the devices that depend on them.

</details>

> [!TIP]
> Want your device supported? Use the [English device support form](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.en.yml) ([简体中文](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.zh-CN.yml) / [Русский](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.ru.yml)). Include the **exact brand and model**, an **official driver download or official web driver URL**, and the hardware identification output, official-driver behavior, and tested sleep/charging/connection changes described in the [collection guide](docs/device-support.md#english).

<br/>

---

<a id="faq"></a>

## 💬 FAQ

<details>
<summary><b>Which file should I download?</b></summary>
<br/>

Download the portable EXE for Windows or the Universal DMG for macOS. Older releases may have only an EXE. Build records and checksum files are kept in GitHub Actions artifacts, and the signature information needed by the updater is stored in the release notes, keeping the download list short. Versions that checked for updates using a separate JSON attachment need one manual download from the releases page; subsequent updates can be checked from within the app.

</details>

<details>
<summary><b>Why does no window appear at startup?</b></summary>
<br/>

Click the battery icon in the Windows notification area or the top macOS menu bar to open the panel. Closing the panel keeps monitoring active. To stop the app, choose Quit from the icon’s right-click menu.

</details>

<details>
<summary><b>What if an update is slow or the download disconnects?</b></summary>
<br/>

With automatic updates enabled, the app periodically checks for new versions. A temporary connection failure is retried later and does not interrupt battery monitoring. It contacts GitHub first, then automatically tries the GH-Proxy fallback download service if the connection fails. The fallback receives requests for public release information and application files only; it does not receive your device list or local settings.

Interrupted or canceled downloads can resume when retried. On Windows, the app replaces the executable only after signature and integrity checks pass. It keeps the previous file before updating and attempts to roll back if the new version fails to start. The app remains a portable, single-file executable. On macOS, the updater verifies the disk image before replacing the installed app bundle.

</details>

<details>
<summary><b>What if a device is missing or its battery level does not change?</b></summary>
<br/>

Make sure the device has power and is in the correct connection mode. Try waking it, then rescan or refresh. Battery levels are polled periodically rather than changing every second, and some devices report only coarse steps. If reading still fails, the model, firmware, or connection mode may not yet be supported; if the device shares a brand and receiver with a supported model, try [Compatible mode](#compatible-mode).

The battery polling interval defaults to 30 seconds. Settings offer 5, 10, 15, 30, 60, 120, and 300 seconds; changes apply immediately and are saved automatically. Both online and offline devices are checked at the selected interval, without stopping polling or gradually extending retries for offline devices. Mice not found at startup, bound keyboards, and added Bluetooth devices are also rediscovered at this interval; a bound keyboard does not need to be added again when it returns. Manual refresh and “Refresh Now” in the tray menu remain available at any time. The interval starts after a read completes, so sequential reads across multiple devices or device timeouts can make the actual cycle longer.

When Windows re-enumerates a supported receiver-connected keyboard, the app searches for its current connection, preferring the recorded hardware serial number. If no serial number is available, it reconnects automatically only when the original receiver is gone, exactly one compatible receiver of the same model is present, and a battery read succeeds. The device name and alias are preserved, and the saved connection is reused on the next launch. If multiple receivers match, including receivers whose battery cannot currently be read, the app does not choose arbitrarily; select one through “Add Keyboard”. Failures distinguish a missing receiver, an unreadable battery, and a connection that could not be saved. Device arrival and removal notifications trigger recovery, with periodic polling as a fallback.

</details>

<details>
<summary><b>What does the tray show when a device sleeps or disconnects?</b></summary>
<br/>

Readings come from the device or the operating system. When a device is disconnected or its battery cannot be read, the app explains the status instead of presenting an unknown value as 0%; a reported 0% can still be a valid reading. If a device goes to sleep or disconnects and a read fails, it is excluded from tray battery selection, allowing the tray to show the remaining online devices.

</details>

<details>
<summary><b>Why does a connected Bluetooth device have no battery level?</b></summary>
<br/>

A successful connection does not guarantee a readable battery level. Some peripherals use vendor-specific reporting or do not expose readable battery data to the system, so a percentage may be unavailable.

</details>

<details>
<summary><b>What does “Previous reading” mean?</b></summary>
<br/>

The current reading differs unusually from recent readings, so the app temporarily keeps the last trusted value and its original timestamp while waiting for another reading. This does not indicate a newly obtained battery value.

</details>

<details>
<summary><b>How many devices can I add?</b></summary>
<br/>

Mice are detected automatically through supported receivers. You can currently bind one receiver-connected keyboard and add multiple Bluetooth devices.

</details>

<details>
<summary><b>Why does the frosted background look different from the screenshots?</b></summary>
<br/>

Wallpaper, operating system version, system transparency settings, display scaling, and graphics hardware can all affect the appearance. Adjust transparency in settings; text and battery numbers remain opaque.

</details>

<br/>

---

## 📮 Feedback and License

When reporting an [issue](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues), include the app version, Windows or macOS version, full device model, connection mode, and steps to reproduce. Screenshots can help; cover personal information before posting them publicly.

This project uses a custom license for personal learning and non-commercial use only. Commercial use requires prior explicit written permission from the copyright owner. See [LICENSE](LICENSE) for the full terms.

<div align="center">
<br/>
<sub>If it saved you from one dead mouse, a ⭐ Star would be appreciated.</sub>
</div>
