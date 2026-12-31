// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

//! Only this process starts GPUI/Direct3D. No HID, GATT, updater or web engine here.
use crate::model::Style;
use crate::model::*;
use battery_protocol::{Charge, EngineMode, Kind};
use gpui::{MouseButton as Button, prelude::*, *};
#[cfg(any(windows, target_os = "macos"))]
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use std::io::{BufRead, Write};
#[cfg(windows)]
use windows_sys::Win32::{
    Foundation::{HWND, POINT},
    Graphics::Gdi::*,
    UI::{HiDpi::GetDpiForWindow, WindowsAndMessaging::*},
};
const PROJECT_HOME_URL: &str = "https://zgmfx01a.github.io/Wireless-Device-Battery-Monitor/";
const PROJECT_REPO_URL: &str = "https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor";
/// 触发兼容模式提示弹窗的连续无果操作统计窗口（60 秒）。
const COMPATIBLE_HINT_WINDOW: std::time::Duration = std::time::Duration::from_secs(60);
/// 短时间窗口内连续未发现新设备的最小触发次数。
const COMPATIBLE_HINT_THRESHOLD: usize = 2;

/// “添加键盘”弹窗追踪状态。
enum KeyboardPickAttempt {
    /// 正在等待本次候选扫描结果。
    Scanning(u64),
    /// 已有未绑定候选设备展示给用户，等待绑定或取消关闭。
    AwaitingBind,
    /// 本次候选扫描已因无候选被计入，避免重复推送同一回执导致重复计数。
    Counted,
}

/// 追踪短时间内的扫描设备与添加键盘操作，在连续无新增设备时提示开启兼容模式。
#[derive(Default)]
struct CompatibleHintTracker {
    /// 最近在有效时间窗口内完成但未新增设备的尝试时间戳。
    empty_attempts: Vec<std::time::Instant>,
    /// 正在进行的扫描请求及其扫描前已存在的设备 ID 集合。
    pending_scan: Option<(u64, std::collections::BTreeSet<String>)>,
    /// 正在追踪的“添加键盘”弹窗状态。
    pending_keyboard_pick: Option<KeyboardPickAttempt>,
    /// 本次普通模式会话内用户是否已主动拒绝或关闭过提示弹窗。
    dismissed: bool,
}

impl CompatibleHintTracker {
    /// 截取当前面板设备 ID 集合，用于严格比较扫描前后是否出现新增设备。
    fn snapshot_row_ids(rows: &[Row]) -> std::collections::BTreeSet<String> {
        rows.iter().map(|r| r.device.id.clone()).collect()
    }

    /// 对比快照判断本次扫描是否发现了扫描前不存在的新设备 ID。
    fn has_new_device(before: &std::collections::BTreeSet<String>, after: &[Row]) -> bool {
        after.iter().any(|r| !before.contains(&r.device.id))
    }

    /// 记录一次扫描设备请求的起点与扫描前已有设备 ID 集合。
    fn begin_scan(&mut self, id: u64, rows: &[Row]) {
        self.pending_scan = Some((id, Self::snapshot_row_ids(rows)));
    }

    /// 记录一次“添加键盘”候选扫描请求。
    fn begin_keyboard_pick(&mut self, id: u64) {
        self.pending_keyboard_pick = Some(KeyboardPickAttempt::Scanning(id));
    }

    /// 取消尚未完成的键盘候选扫描追踪（如重新打开面板）。
    fn cancel_keyboard_pick(&mut self) {
        self.pending_keyboard_pick = None;
    }

    /// 仅清空已累计的无新增尝试次数，保留正在进行的扫描或弹窗追踪。
    fn clear_attempts(&mut self) {
        self.empty_attempts.clear();
    }

    /// 清空全部计数与进行中的追踪状态。
    fn reset_all(&mut self) {
        self.empty_attempts.clear();
        self.pending_scan = None;
        self.pending_keyboard_pick = None;
    }

    /// 成功绑定设备后清空尝试计数与键盘弹窗状态。
    fn on_device_bound(&mut self) {
        self.clear_attempts();
        self.pending_keyboard_pick = None;
    }

    /// 识别模式切换离开普通模式时重置计数并解除拒绝锁定，便于后续切回普通模式重新提示。
    fn on_mode_changed(&mut self, mode: EngineMode) {
        if mode != EngineMode::Normal {
            self.reset_all();
            self.dismissed = false;
        }
    }

    /// 用户确认开启兼容模式后重置追踪状态。
    fn on_accepted(&mut self) {
        self.reset_all();
        self.dismissed = false;
    }

    /// 用户主动关闭提示弹窗后标记本次会话已拒绝，避免反复打扰。
    fn on_dismissed(&mut self) {
        self.reset_all();
        self.dismissed = true;
    }

    /// 记录一次未新增设备的尝试，达到阈值且未被拒绝时返回 `true`。
    fn record_empty_attempt(&mut self, mode: EngineMode, now: std::time::Instant) -> bool {
        if mode != EngineMode::Normal || self.dismissed {
            return false;
        }
        self.empty_attempts
            .retain(|ts| now.saturating_duration_since(*ts) <= COMPATIBLE_HINT_WINDOW);
        self.empty_attempts.push(now);
        if self.empty_attempts.len() >= COMPATIBLE_HINT_THRESHOLD {
            self.empty_attempts.clear();
            true
        } else {
            false
        }
    }

    /// 完成一次手动扫描并判定是否触发兼容模式提示（严格检查是否新增设备 ID）。
    fn complete_scan(
        &mut self,
        id: u64,
        succeeded: bool,
        rows: &[Row],
        mode: EngineMode,
        now: std::time::Instant,
    ) -> bool {
        let Some((pending_id, before)) = self.pending_scan.take() else {
            return false;
        };
        if pending_id != id {
            self.pending_scan = Some((pending_id, before));
            return false;
        }
        if mode != EngineMode::Normal {
            self.on_mode_changed(mode);
            return false;
        }
        if !succeeded {
            return false;
        }
        if Self::has_new_device(&before, rows) {
            self.clear_attempts();
            false
        } else {
            self.record_empty_attempt(mode, now)
        }
    }

    /// 完成一次“添加键盘”候选扫描：无未绑定新键盘立即计数；有候选则等待用户是否绑定。
    fn complete_keyboard_pick(
        &mut self,
        id: u64,
        succeeded: bool,
        has_unbound_candidate: bool,
        mode: EngineMode,
        now: std::time::Instant,
    ) -> bool {
        if !matches!(
            self.pending_keyboard_pick,
            Some(KeyboardPickAttempt::Scanning(pending_id)) if pending_id == id
        ) {
            return false;
        }
        if mode != EngineMode::Normal {
            self.on_mode_changed(mode);
            return false;
        }
        if !succeeded {
            self.pending_keyboard_pick = None;
            return false;
        }
        if has_unbound_candidate {
            self.pending_keyboard_pick = Some(KeyboardPickAttempt::AwaitingBind);
            false
        } else {
            self.pending_keyboard_pick = Some(KeyboardPickAttempt::Counted);
            self.record_empty_attempt(mode, now)
        }
    }

    /// 当用户关闭“添加键盘”弹窗且未绑定任何设备时，将待绑定状态计入无新增尝试。
    fn finish_cancelled_keyboard_pick(
        &mut self,
        mode: EngineMode,
        now: std::time::Instant,
    ) -> bool {
        match self.pending_keyboard_pick.take() {
            Some(KeyboardPickAttempt::AwaitingBind) => self.record_empty_attempt(mode, now),
            Some(KeyboardPickAttempt::Scanning(_) | KeyboardPickAttempt::Counted) | None => false,
        }
    }
}
/// 返回当前系统时间对应的 Unix 秒时间戳；系统时钟异常时返回 0。
fn unix_now_secs() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}
#[cfg(windows)]
fn hwnd(w: &Window) -> HWND {
    match HasWindowHandle::window_handle(w).map(|h| h.as_raw()) {
        Ok(RawWindowHandle::Win32(h)) => h.hwnd.get() as HWND,
        _ => std::ptr::null_mut(),
    }
}
fn send(c: &Command) {
    let mut o = std::io::stdout().lock();
    let _ = serde_json::to_writer(&mut o, c);
    let _ = o.write_all(b"\n");
    let _ = o.flush();
}
/// 将当前窗口样式同步为目标模式所需的边框与按钮标志位，禁止最大化并按需启用/关闭四边缩放。
#[cfg(windows)]
fn sync_window_style(w: &Window, resizable: bool) {
    sync_win32_window_style(hwnd(w), resizable);
}
#[cfg(not(windows))]
fn sync_window_style(_w: &Window, _resizable: bool) {}

#[cfg(windows)]
fn sync_win32_window_style(h: HWND, resizable: bool) {
    if h.is_null() {
        return;
    }
    unsafe {
        let old_bits = GetWindowLongPtrW(h, GWL_STYLE) as u32;
        let mut new_bits = old_bits & !WS_MAXIMIZEBOX;
        if resizable {
            new_bits |= WS_THICKFRAME;
        } else {
            new_bits &= !WS_THICKFRAME;
        }
        if new_bits != old_bits {
            SetWindowLongPtrW(h, GWL_STYLE, new_bits as isize);
            SetWindowPos(
                h,
                std::ptr::null_mut(),
                0,
                0,
                0,
                0,
                SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
            );
        }
    }
}

/// 判定当前逻辑视口尺寸是否构成需要持久化的设置窗口缩放变更。
/// 未进入防抖序列时过滤 0 尺寸与 `<= 1px` DPI 舍入抖动；已在防抖序列中时保留最新 1px 调整。
fn settings_resize_candidate(
    current_logical: [u32; 2],
    settled_baseline: [u32; 2],
    pending: Option<[u32; 2]>,
) -> Option<[u32; 2]> {
    if current_logical[0] == 0 || current_logical[1] == 0 {
        return None;
    }
    let clamped = clamp_settings_window_size(current_logical);
    if let Some(pending) = pending {
        return (clamped != pending).then_some(clamped);
    }
    if clamped[0].abs_diff(settled_baseline[0]) <= 1
        && clamped[1].abs_diff(settled_baseline[1]) <= 1
    {
        return None;
    }
    Some(clamped)
}

/// 判断收到的 Host 状态快照是否已确认（或明确失败拒绝）本地待确认的设置窗口尺寸。
fn reconcile_unconfirmed_settings_size(
    unconfirmed: &mut Option<[u32; 2]>,
    prefs_size: Option<[u32; 2]>,
    note: Option<&Notice>,
) {
    if let Some(pending) = *unconfirmed
        && (prefs_size == Some(pending) || matches!(note, Some(Notice::OperationFailed)))
    {
        *unconfirmed = None;
    }
}

#[cfg(windows)]
fn place(
    w: &mut Window,
    m: Mode,
    a: Option<[i32; 2]>,
    show: bool,
    settings_size: [u32; 2],
) -> Option<[u32; 2]> {
    let h = hwnd(w);
    if h.is_null() {
        return None;
    }
    // 在读取非客户区边距差值前先同步 WS_THICKFRAME/WS_MAXIMIZEBOX，确保测量基于当前模式样式。
    sync_win32_window_style(h, m == Mode::Settings);
    unsafe {
        let mut p = POINT::default();
        if let Some([x, y]) = a {
            p = POINT { x, y }
        } else {
            GetCursorPos(&mut p);
        }
        let mon = MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST);
        let mut mi = MONITORINFO {
            cbSize: std::mem::size_of::<MONITORINFO>() as _,
            ..Default::default()
        };
        if GetMonitorInfoW(mon, &mut mi) == 0 {
            return None;
        }
        let r = mi.rcWork;
        let mut dx = 0u32;
        let mut dy = 0u32;
        let dpi = if windows_sys::Win32::UI::HiDpi::GetDpiForMonitor(
            mon,
            windows_sys::Win32::UI::HiDpi::MDT_EFFECTIVE_DPI,
            &mut dx,
            &mut dy,
        ) == 0
        {
            dx
        } else {
            GetDpiForWindow(h).max(96)
        };
        let [bw, bh] = if m == Mode::Flyout {
            FLYOUT_WINDOW_SIZE
        } else {
            clamp_settings_window_size(settings_size)
        };
        let ww = ((bw * dpi / 96) as i32).min(r.right - r.left);
        let hh = ((bh * dpi / 96) as i32).min(r.bottom - r.top);
        // SetWindowPos takes the outer rectangle; GPUI can add a non-client frame after first show.
        // Target the logical CLIENT size on every reopen, including mode changes.
        let (mut client, mut outer) = (
            windows_sys::Win32::Foundation::RECT::default(),
            windows_sys::Win32::Foundation::RECT::default(),
        );
        GetClientRect(h, &mut client);
        GetWindowRect(h, &mut outer);
        let ww = (ww + (outer.right - outer.left - client.right).max(0)).min(r.right - r.left);
        let hh = (hh + (outer.bottom - outer.top - client.bottom).max(0)).min(r.bottom - r.top);
        let gap = 12;
        let (x, y) = if m == Mode::Settings {
            ((r.left + r.right - ww) / 2, (r.top + r.bottom - hh) / 2)
        } else {
            (
                (p.x - ww / 2).clamp(r.left, (r.right - ww).max(r.left)),
                (if p.y < r.top + gap {
                    r.top + gap
                } else {
                    p.y - hh - gap
                })
                .clamp(r.top, (r.bottom - hh).max(r.top)),
            )
        };
        SetWindowPos(
            h,
            if m == Mode::Flyout {
                HWND_TOPMOST
            } else {
                HWND_NOTOPMOST
            },
            x,
            y,
            ww,
            hh,
            if show { SWP_SHOWWINDOW } else { SWP_NOACTIVATE },
        );
        if show {
            ShowWindow(h, SW_SHOW);
            SetForegroundWindow(h);
        }
        // The synchronous WM_SIZE above can arrive inside WindowHandle::update. Re-dispatch the
        // actual client extent outside that GPUI borrow so both its scene and hit tests see it.
        let mut actual = windows_sys::Win32::Foundation::RECT::default();
        if GetClientRect(h, &mut actual) != 0 {
            let lp = (actual.right as u16 as usize) | ((actual.bottom as u16 as usize) << 16);
            PostMessageW(h, WM_SIZE, SIZE_RESTORED as usize, lp as isize);
            let scale = dpi as f32 / 96.;
            return Some([
                (actual.right as f32 / scale).round().max(0.) as u32,
                (actual.bottom as f32 / scale).round().max(0.) as u32,
            ]);
        }
    }
    None
}
#[cfg(not(windows))]
fn place(
    w: &mut Window,
    m: Mode,
    _a: Option<[i32; 2]>,
    _show: bool,
    settings_size: [u32; 2],
) -> Option<[u32; 2]> {
    let [bw, bh] = if m == Mode::Flyout {
        FLYOUT_WINDOW_SIZE
    } else {
        clamp_settings_window_size(settings_size)
    };
    w.resize(size(px(bw as f32), px(bh as f32)));
    Some([bw, bh])
}

/// macOS 菜单栏浮窗宽度（逻辑像素），比桌面设置窗口更紧凑且足够容纳顶部三枚操作按钮。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_WIDTH: u32 = 352;
/// macOS 菜单栏浮窗最大高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_MAX_HEIGHT: u32 = 480;
/// macOS 菜单栏浮窗内展开设置页或弹窗时使用的高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_EXPANDED_HEIGHT: u32 = 480;
/// macOS 菜单栏浮窗固定头部、内边距与顶部操作栏的基准高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_BASE_HEIGHT: u32 = 122;
/// macOS 菜单栏浮窗无设备空态内容高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_EMPTY_BODY_HEIGHT: u32 = 200;
/// macOS 菜单栏浮窗单张设备卡片（含间距）的估算高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_CARD_HEIGHT: u32 = 118;
/// 双舱行含底部间距的额外高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_EARBUD_EXTRA_HEIGHT: u32 = 40;
/// macOS 菜单栏浮窗单条权限提示横幅（含间距）的估算高度（逻辑像素）。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
const MACOS_FLYOUT_BANNER_HEIGHT: u32 = 140;

/// 卡片允许显示暂存电量，但未知百分比时不显示进度和分耳明细。
fn card_shows_percent(row: &Row) -> bool {
    (row.error.is_none() || row.held) && row.battery.is_some_and(|b| b.percentage_known)
}

/// 首次创建与后续调整浮窗时，只计算实际显示双舱的卡片。
#[cfg(any(target_os = "macos", test))]
fn earbud_rows(rows: &[Row]) -> usize {
    rows.iter()
        .filter(|r| card_shows_percent(r) && r.battery.is_some_and(|b| b.earbuds.is_some()))
        .count()
}

/// 根据当前设备数、权限横幅与弹窗/内联设置状态计算 macOS 菜单栏浮窗的紧凑逻辑尺寸。
#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
pub(crate) fn macos_flyout_size(
    row_count: usize,
    earbud_rows: usize,
    settings_open: bool,
    has_modal: bool,
    permission_banners: usize,
) -> [u32; 2] {
    let height = if settings_open || has_modal {
        MACOS_FLYOUT_EXPANDED_HEIGHT
    } else {
        let banners = permission_banners.min(2) as u32 * MACOS_FLYOUT_BANNER_HEIGHT;
        let body = if row_count == 0 {
            MACOS_FLYOUT_EMPTY_BODY_HEIGHT
        } else {
            (row_count as u32).saturating_mul(MACOS_FLYOUT_CARD_HEIGHT)
                + earbud_rows as u32 * MACOS_FLYOUT_EARBUD_EXTRA_HEIGHT
        };
        (MACOS_FLYOUT_BASE_HEIGHT + banners + body).min(MACOS_FLYOUT_MAX_HEIGHT)
    };
    [MACOS_FLYOUT_WIDTH, height]
}

#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
pub(crate) fn anchored_frame(anchor: [f64; 4], visible: [f64; 4], preferred: [f64; 2]) -> [f64; 4] {
    let safe = [
        visible[0] + 6.0,
        visible[1] + 6.0,
        (visible[2] - 12.0).max(0.0),
        (visible[3] - 12.0).max(0.0),
    ];
    let width = preferred[0].min(safe[2]);
    let top = (anchor[1] - 5.0).min(safe[1] + safe[3]);
    let height = preferred[1].min((top - safe[1]).max(0.0));
    let x =
        (anchor[0] + anchor[2] - width).clamp(safe[0], (safe[0] + safe[2] - width).max(safe[0]));
    [x, top - height, width, height]
}

#[cfg(target_os = "macos")]
fn ns_window(w: &Window) -> Option<objc2::rc::Retained<objc2_app_kit::NSWindow>> {
    let handle = HasWindowHandle::window_handle(w).ok()?;
    let RawWindowHandle::AppKit(handle) = handle.as_raw() else {
        return None;
    };
    // GPUI provides a live NSView for the lifetime of the borrowed window handle.
    let view = unsafe { handle.ns_view.cast::<objc2_app_kit::NSView>().as_ref() };
    view.window()
}

/// 隐藏 macOS 原生左上角红黄绿标准窗口按钮，避免与自定义标题栏绿点和文字重叠。
#[cfg(target_os = "macos")]
fn hide_macos_window_buttons(window: &objc2_app_kit::NSWindow) {
    use objc2_app_kit::NSWindowButton;

    for kind in [
        NSWindowButton::CloseButton,
        NSWindowButton::MiniaturizeButton,
        NSWindowButton::ZoomButton,
    ] {
        if let Some(button) = window.standardWindowButton(kind) {
            button.setHidden(true);
            button.setEnabled(false);
        }
    }
}

#[cfg(target_os = "macos")]
fn hide_native_window(w: &mut Window) {
    if let Some(window) = ns_window(w) {
        window.orderOut(None);
    }
}

#[cfg(windows)]
fn hide_native_window(w: &mut Window) {
    unsafe {
        ShowWindow(hwnd(w), SW_HIDE);
    }
}
#[cfg(not(any(windows, target_os = "macos")))]
fn hide_native_window(_w: &mut Window) {}

#[cfg(windows)]
fn dark_from_window(_w: &Window) -> bool {
    apps_use_dark_theme()
}
#[cfg(not(windows))]
fn dark_from_window(w: &Window) -> bool {
    matches!(
        w.appearance(),
        WindowAppearance::Dark | WindowAppearance::VibrantDark
    )
}

#[cfg(windows)]
pub(crate) fn apps_use_dark_theme() -> bool {
    use windows_sys::Win32::System::Registry::*;
    let mut v = 1u32;
    let mut n = 4;
    let key: Vec<u16> = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize\0"
        .encode_utf16()
        .collect();
    let name: Vec<u16> = "AppsUseLightTheme\0".encode_utf16().collect();
    unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            key.as_ptr(),
            name.as_ptr(),
            RRF_RT_REG_DWORD,
            std::ptr::null_mut(),
            (&mut v as *mut u32).cast(),
            &mut n,
        ) == 0
            && v == 0
    }
}
pub fn locale(p: &Prefs) -> strings::Locale {
    match p.lang {
        Language::Zh => strings::Locale::Zh,
        Language::En => strings::Locale::En,
        Language::Ru => strings::Locale::Ru,
        #[cfg(windows)]
        Language::Auto => strings::Locale::from_windows_language(unsafe {
            windows_sys::Win32::Globalization::GetUserDefaultUILanguage()
        }),
        #[cfg(not(windows))]
        Language::Auto => system_locale(),
    }
}

#[cfg(not(windows))]
fn system_locale() -> strings::Locale {
    #[cfg(target_os = "macos")]
    if let Some(locale) = macos_preferred_locale() {
        return locale;
    }

    ["LC_ALL", "LC_MESSAGES", "LANG"]
        .into_iter()
        .filter_map(|name| std::env::var(name).ok())
        .find(|tag| !tag.trim().is_empty())
        .map_or(strings::Locale::En, |tag| {
            strings::Locale::from_locale_tag(&tag)
        })
}

#[cfg(target_os = "macos")]
fn macos_preferred_locale() -> Option<strings::Locale> {
    use std::ffi::{CStr, c_char, c_void};

    const UTF8: u32 = 0x0800_0100;

    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFLocaleCopyPreferredLanguages() -> *const c_void;
        fn CFArrayGetCount(array: *const c_void) -> isize;
        fn CFArrayGetValueAtIndex(array: *const c_void, index: isize) -> *const c_void;
        fn CFStringGetLength(string: *const c_void) -> isize;
        fn CFStringGetMaximumSizeForEncoding(length: isize, encoding: u32) -> isize;
        fn CFStringGetCString(
            string: *const c_void,
            buffer: *mut c_char,
            size: isize,
            encoding: u32,
        ) -> u8;
        fn CFRelease(value: *const c_void);
    }

    struct PreferredLanguages(*const c_void);
    impl Drop for PreferredLanguages {
        fn drop(&mut self) {
            unsafe { CFRelease(self.0) };
        }
    }

    unsafe {
        let languages = CFLocaleCopyPreferredLanguages();
        if languages.is_null() {
            return None;
        }
        let languages = PreferredLanguages(languages);
        if CFArrayGetCount(languages.0) == 0 {
            return None;
        }
        // The array owns this string and keeps it alive through conversion.
        let language = CFArrayGetValueAtIndex(languages.0, 0);
        let length = CFStringGetLength(language);
        let capacity = CFStringGetMaximumSizeForEncoding(length, UTF8) + 1;
        if length == 0 || capacity <= 0 {
            return None;
        }
        let mut buffer = vec![0; capacity as usize];
        if CFStringGetCString(language, buffer.as_mut_ptr(), capacity, UTF8) == 0 {
            return None;
        }
        let tag = CStr::from_ptr(buffer.as_ptr()).to_str().ok()?;
        Some(strings::Locale::from_locale_tag(tag))
    }
}

// Release metadata currently provides Chinese and English notes only.
pub fn english(p: &Prefs) -> bool {
    locale(p) != strings::Locale::Zh
}

#[cfg(target_os = "macos")]
fn drag_settings_window(w: &Window) {
    use objc2::MainThreadOnly;
    use objc2_app_kit::NSApplication;

    if let Some(window) = ns_window(w)
        && let Some(event) = NSApplication::sharedApplication(window.mtm()).currentEvent()
    {
        window.performWindowDragWithEvent(&event);
    }
}

#[cfg(target_os = "macos")]
fn bluetooth_denied() -> bool {
    battery_protocol::bluetooth::bluetooth_permission_granted() == Some(false)
}

#[cfg(target_os = "macos")]
fn input_monitoring_denied() -> bool {
    battery_protocol::hid::input_monitoring_granted() == Some(false)
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum SettingsPopup {
    TrayPriority,
    #[cfg(windows)]
    TaskbarMonitor,
}

struct Panel {
    state: State,
    mode: Mode,
    generation: u64,
    visible: bool,
    managed: bool,
    cmd_tx: Option<std::sync::mpsc::Sender<Command>>,
    #[cfg(target_os = "macos")]
    input_monitoring_denied: bool,
    #[cfg(target_os = "macos")]
    permission_banner_dismissed: bool,
    #[cfg(target_os = "macos")]
    bluetooth_denied: bool,
    #[cfg(target_os = "macos")]
    bluetooth_banner_dismissed: bool,
    /// macOS 浮窗最近一次锚定的菜单栏按钮屏幕坐标，供内容高度变化时贴顶重排。
    #[cfg(target_os = "macos")]
    flyout_anchor: Option<[f64; 4]>,
    /// macOS 浮窗最近一次落地的逻辑尺寸，避免重复触发重排。
    #[cfg(target_os = "macos")]
    last_flyout_size: Option<[u32; 2]>,
    has_focus: bool,
    dark_auto: bool,
    last_material: Option<bool>,
    last_locale: Option<strings::Locale>,
    live: bool,
    pending_rows: Option<Vec<Row>>,
    settings_open: bool,
    scroll: [ScrollHandle; 2],
    drag_scroll: Option<f32>,
    last_scroll: (i32, i32),
    popup: Option<SettingsPopup>,
    #[cfg(windows)]
    taskbar_monitors: Vec<crate::taskbar::MonitorOption>,
    modal: Option<Dialog>,
    modal_subs: Vec<Subscription>,
    focus: FocusHandle,
    manual: Option<(u64, bool)>,
    toast: Option<(Toast, u64)>,
    compat_hint: CompatibleHintTracker,
    /// 标记托管窗口是否已完成 `Event::Open` 的初次与次帧定位，避免把程序定位误记为用户缩放。
    placement_settled: bool,
    /// 最近一次 `place()` 后在当前工作区实际落地的设置窗口逻辑尺寸，用于过滤工作区钳制引发的伪缩放事件。
    settled_settings_size: Option<[u32; 2]>,
    /// 待防抖提交的设置窗口逻辑尺寸及对应递增令牌。
    pending_settings_size: Option<([u32; 2], u64)>,
    /// 已发往 Host 但尚未在快照中确认的最新设置窗口尺寸，防止旧快照覆盖快速重开尺寸。
    unconfirmed_settings_size: Option<[u32; 2]>,
    /// 递增生成用于设置窗口尺寸防抖的本地令牌。
    resize_token: u64,
    _sub: Option<Subscription>,
    _bounds_sub: Option<Subscription>,
}
impl Panel {
    fn new(
        w: &mut Window,
        cx: &mut Context<Self>,
        initial: Mode,
        state: State,
        managed: bool,
        cmd_tx: Option<std::sync::mpsc::Sender<Command>>,
    ) -> Self {
        let dark_auto = dark_from_window(w);
        sync_window_style(w, initial == Mode::Settings);
        #[cfg(target_os = "macos")]
        if let Some(window) = ns_window(w) {
            hide_macos_window_buttons(&window);
        }
        material::apply(w, dark_auto);
        w.set_window_title(&format!(
            "{} · GPUI",
            strings::label(locale(&Prefs::default()), "app.header_title")
        ));
        let sub = cx.observe_window_activation(w, |s: &mut Panel, w, cx| {
            if w.is_window_active() {
                s.has_focus = true;
                #[cfg(windows)]
                if s.settings_open {
                    s.refresh_taskbar_monitors();
                    cx.notify();
                }
                #[cfg(target_os = "macos")]
                if s.managed {
                    let input = input_monitoring_denied();
                    let bluetooth = bluetooth_denied();
                    if (input, bluetooth) != (s.input_monitoring_denied, s.bluetooth_denied) {
                        s.input_monitoring_denied = input;
                        s.bluetooth_denied = bluetooth;
                        cx.notify();
                    }
                }
                if s.sync_system_appearance(w) {
                    cx.notify();
                }
            } else if s.managed
                && s.has_focus
                && s.mode == Mode::Flyout
                && (s.cmd_tx.is_none() || s.visible)
            {
                s.hide(w, cx)
            }
        });
        #[cfg(target_os = "macos")]
        cx.observe_window_appearance(w, |s, w, cx| {
            if s.sync_system_appearance(w) {
                cx.notify();
            }
        })
        .detach();
        let bounds_sub = cx.observe_window_bounds(w, |s: &mut Panel, w, cx| {
            s.on_window_bounds_changed(w, cx);
        });
        let focus = cx.focus_handle();
        w.focus(&focus);
        Self {
            state,
            mode: initial,
            generation: 0,
            visible: !managed || cmd_tx.is_some(),
            managed,
            cmd_tx,
            #[cfg(target_os = "macos")]
            input_monitoring_denied: managed && input_monitoring_denied(),
            #[cfg(target_os = "macos")]
            permission_banner_dismissed: false,
            #[cfg(target_os = "macos")]
            bluetooth_denied: managed && bluetooth_denied(),
            #[cfg(target_os = "macos")]
            bluetooth_banner_dismissed: false,
            #[cfg(target_os = "macos")]
            flyout_anchor: None,
            #[cfg(target_os = "macos")]
            last_flyout_size: None,
            has_focus: false,
            dark_auto,
            last_material: None,
            last_locale: None,
            live: true,
            pending_rows: None,
            settings_open: initial == Mode::Settings,
            scroll: Default::default(),
            drag_scroll: None,
            last_scroll: (0, 0),
            popup: None,
            #[cfg(windows)]
            taskbar_monitors: if initial == Mode::Settings {
                crate::taskbar::list_monitors()
            } else {
                Vec::new()
            },
            modal: None,
            modal_subs: Vec::new(),
            focus,
            manual: None,
            toast: None,
            compat_hint: Default::default(),
            placement_settled: !managed,
            settled_settings_size: None,
            pending_settings_size: None,
            unconfirmed_settings_size: None,
            resize_token: 0,
            _sub: Some(sub),
            _bounds_sub: Some(bounds_sub),
        }
    }

    #[cfg(windows)]
    fn refresh_taskbar_monitors(&mut self) {
        self.taskbar_monitors = crate::taskbar::list_monitors();
    }

    fn sync_system_appearance(&mut self, w: &Window) -> bool {
        let before = self.skin().dark;
        self.dark_auto = dark_from_window(w);
        let dark = self.skin().dark;
        if dark != before {
            material::apply(w, dark);
        }
        dark != before
    }

    fn dispatch_command(&self, c: &Command) {
        if let Some(tx) = &self.cmd_tx {
            let _ = tx.send(c.clone());
        } else {
            send(c);
        }
    }

    /// 获取当前设置窗口应使用的有效逻辑尺寸（优先未提交/待确认尺寸，其次持久化偏好）。
    fn effective_settings_window_size(&self) -> [u32; 2] {
        self.pending_settings_size
            .map(|(size, _)| size)
            .or(self.unconfirmed_settings_size)
            .unwrap_or_else(|| self.state.prefs.settings_window_size())
    }

    /// 计算当前 macOS 菜单栏浮窗所需紧凑逻辑尺寸。
    #[cfg(target_os = "macos")]
    fn desired_flyout_size(&self) -> [u32; 2] {
        let banners =
            usize::from(self.input_monitoring_denied && !self.permission_banner_dismissed)
                + usize::from(self.bluetooth_denied && !self.bluetooth_banner_dismissed);
        macos_flyout_size(
            self.state.rows.len(),
            earbud_rows(&self.state.rows),
            self.settings_open,
            self.modal.is_some(),
            banners,
        )
    }

    /// macOS 浮窗在可见期间内容高度发生变化时，在 GPUI 借用结束后贴紧菜单栏原锚点调整窗口尺寸。
    #[cfg(target_os = "macos")]
    pub(super) fn sync_macos_flyout_size(&mut self, w: &Window, cx: &mut Context<Self>) {
        if !self.managed || !self.visible || self.mode != Mode::Flyout || !self.placement_settled {
            return;
        }
        let desired = self.desired_flyout_size();
        if self.last_flyout_size == Some(desired) {
            return;
        }
        let Some(window) = ns_window(w) else {
            return;
        };
        self.last_flyout_size = Some(desired);
        let anchor = self.flyout_anchor;
        cx.spawn(async move |_weak, _cx| {
            hide_macos_window_buttons(&window);
            let _ = place_appkit_window(&window, Mode::Flyout, anchor, desired, desired);
        })
        .detach();
    }

    /// 记录设置窗口的缩放结果并在 300ms 无新变化后持久化；隐藏或切模式前会先强制提交。
    fn on_window_bounds_changed(&mut self, w: &Window, cx: &mut Context<Self>) {
        if !self.visible || self.mode != Mode::Settings || !self.placement_settled {
            return;
        }
        let vp = w.viewport_size();
        let current = [
            f32::from(vp.width).round().max(0.) as u32,
            f32::from(vp.height).round().max(0.) as u32,
        ];
        let settled = self
            .settled_settings_size
            .unwrap_or_else(|| self.effective_settings_window_size());
        let pending = self.pending_settings_size.map(|(size, _)| size);
        let Some(next) = settings_resize_candidate(current, settled, pending) else {
            return;
        };
        self.resize_token = self.resize_token.wrapping_add(1);
        let token = self.resize_token;
        self.pending_settings_size = Some((next, token));
        cx.spawn(async move |weak, cx| {
            Timer::after(std::time::Duration::from_millis(300)).await;
            let _ = weak.update(cx, |s, cx| {
                s.commit_pending_settings_size(Some(token), cx);
            });
        })
        .detach();
    }

    /// 提交待保存的设置窗口尺寸；当 `expected_token` 为 `None` 时立即强制冲刷。
    fn commit_pending_settings_size(
        &mut self,
        expected_token: Option<u64>,
        cx: &mut Context<Self>,
    ) {
        let Some((size, token)) = self.pending_settings_size else {
            return;
        };
        if expected_token.is_some_and(|expected| expected != token) {
            return;
        }
        self.pending_settings_size = None;
        self.settled_settings_size = Some(size);
        if self.state.prefs.settings_window_size != Some(size)
            || self
                .unconfirmed_settings_size
                .is_some_and(|pending| pending != size)
        {
            self.state.prefs.settings_window_size = Some(size);
            if self.managed {
                self.unconfirmed_settings_size = Some(size);
            }
            self.issue(Command::SetSettingsWindowSize(size), cx);
        }
    }

    fn prepare_open(&mut self, m: Mode, w: &mut Window, cx: &mut Context<Self>) {
        self.mode = m;
        self.settings_open = m == Mode::Settings;
        self.modal = None;
        self.modal_subs.clear();
        self.compat_hint.cancel_keyboard_pick();
        if !self.state.demo {
            if self.state.prefs.show_release_notes_on_update
                && self
                    .state
                    .installed_release_notes
                    .as_ref()
                    .is_some_and(|notes| {
                        notes.version != self.state.prefs.last_seen_release_notes_version
                    })
            {
                self.modal = Some(Dialog::WhatsNew);
            } else if m == Mode::Flyout {
                let now = unix_now_secs();
                if self.state.prefs.should_show_star_prompt(now) {
                    self.modal = Some(Dialog::SupportStar);
                    self.state.prefs.last_star_prompt_at = now;
                    self.issue(Command::RecordStarPrompt(now), cx);
                }
            }
        }
        self.popup = None;
        #[cfg(windows)]
        if self.settings_open {
            self.refresh_taskbar_monitors();
        }
        w.focus(&self.focus);
        self.dark_auto = dark_from_window(w);
        self.visible = true;
        self.has_focus = false;
    }

    fn hide(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        self.commit_pending_settings_size(None, cx);
        if !self.managed {
            cx.quit();
            return;
        }
        if self.visible {
            self.visible = false;
            self.has_focus = false;
            hide_native_window(w);
            self.dispatch_command(&Command::Hidden(self.generation));
        }
    }
    fn issue(&mut self, c: Command, cx: &mut Context<Self>) {
        if self.managed {
            self.dispatch_command(&c)
        } else {
            if let Command::DeviceRequest(ref j) = c {
                self.state.demo_request(j);
                self.reconcile(cx);
                cx.notify();
                return;
            }
            if let Command::Sync(id, scan) = c {
                let mut st = self.state.clone();
                st.manual = Manual {
                    id,
                    hid: true,
                    bt: true,
                    error: None,
                };
                self.manual = Some((id, scan));
                self.accept(st, cx);
                return;
            }
            if matches!(c, Command::CheckUpdate) {
                self.state.update = crate::update::Status::Error(crate::update::Failure::Preview);
                cx.notify();
                return;
            }
            if matches!(c, Command::Autostart) {
                self.state.autostart = !self.state.autostart;
                cx.notify();
                return;
            }
            let list = self.state.candidates.clone();
            if !self.state.prefs.change(&c, &list) {
                self.state.note = Some(Notice::PreviewHardwareUnavailable);
            }
        }
        if !self.managed {
            self.state.demo_reconcile()
        }
        cx.notify()
    }
    fn t(&self, k: &str) -> &'static str {
        strings::label(locale(&self.state.prefs), k)
    }
    fn apply_state(&mut self, st: State, w: &Window, cx: &mut Context<Self>) -> bool {
        let repaint = (self.visible && !self.settings_open && self.live)
            || !self.state.same_except_sample_time(&st);
        let before = self.skin().dark;
        self.accept(st, cx);
        if self.skin().dark != before {
            material::apply(w, self.skin().dark);
        }
        self.reconcile(cx);
        repaint
    }

    fn accept(&mut self, mut st: State, cx: &mut Context<Self>) {
        if let Some(Dialog::History(chart)) = &mut self.modal {
            chart.observe(&st);
            cx.notify();
        }
        let completed = self
            .manual
            .is_some_and(|(id, _)| st.manual.id == id && st.manual.completed());
        let members_changed = st.prefs.keyboard != self.state.prefs.keyboard
            || st.prefs.bluetooth != self.state.prefs.bluetooth;
        let had_new_row = st.rows.iter().any(|row| {
            !self
                .state
                .rows
                .iter()
                .any(|old| old.device.id == row.device.id)
        });
        if !self.live && !completed && !members_changed {
            self.pending_rows = Some(std::mem::replace(
                &mut st.rows,
                std::mem::take(&mut self.state.rows),
            ));
        } else {
            self.pending_rows = None;
        }
        let note = if st.note != self.state.note {
            st.note.clone()
        } else {
            None
        };
        self.state = st;
        reconcile_unconfirmed_settings_size(
            &mut self.unconfirmed_settings_size,
            self.state.prefs.settings_window_size,
            self.state.note.as_ref(),
        );
        if self.state.prefs.engine_mode != EngineMode::Normal {
            self.compat_hint
                .on_mode_changed(self.state.prefs.engine_mode);
            if matches!(self.modal, Some(Dialog::SuggestCompatibleMode)) {
                self.modal = None;
            }
        }
        if completed {
            let (id, scan) = self.manual.take().unwrap();
            let scan_aborted = matches!(
                self.state.manual.error,
                Some(Notice::OperationFailed | Notice::Suspended)
            );
            let note = self.state.manual.error.clone().map_or_else(
                || {
                    Toast::Label(if scan {
                        "toast.scan_completed"
                    } else {
                        "toast.refresh_completed"
                    })
                },
                Toast::Notice,
            );
            self.toast(note, cx);
            if scan
                && self.compat_hint.complete_scan(
                    id,
                    !scan_aborted,
                    &self.state.rows,
                    self.state.prefs.engine_mode,
                    std::time::Instant::now(),
                )
            {
                self.maybe_open_compatible_hint(cx);
            }
        } else {
            if had_new_row {
                self.compat_hint.clear_attempts();
            }
            if let Some(n) = note {
                self.toast(Toast::Notice(n), cx)
            }
        }
    }

    /// 关闭升级内容弹窗时将当前版本标记为已读并通知服务层持久化。
    pub(super) fn dismiss_whats_new(&mut self, cx: &mut Context<Self>) {
        if let Some(notes) = self.state.installed_release_notes.take() {
            let version = notes.version;
            self.state.prefs.last_seen_release_notes_version = version.clone();
            self.issue(Command::MarkReleaseNotesSeen(version), cx);
        }
    }
}
#[path = "ui/assets.rs"]
mod assets;
#[path = "ui/dialogs.rs"]
mod dialogs;
#[path = "ui/history.rs"]
mod history;
#[path = "ui/material.rs"]
mod material;
#[path = "ui/panels.rs"]
mod panels;
#[path = "ui/skin.rs"]
pub(crate) mod skin;
#[cfg_attr(
    not(any(windows, test)),
    expect(
        dead_code,
        reason = "The Windows language ID converter is also used by tests"
    )
)]
#[path = "ui/strings.rs"]
pub(crate) mod strings;
enum Toast {
    Label(&'static str),
    Notice(Notice),
}
impl Toast {
    fn text(&self, locale: strings::Locale) -> String {
        match self {
            Self::Label(key) => strings::label(locale, key).into(),
            Self::Notice(notice) => strings::notice(locale, notice),
        }
    }
}
#[derive(Clone)]
enum Dialog {
    Pick {
        kind: Kind,
        id: u64,
        chosen: Option<String>,
        binding: bool,
    },
    EditDevice {
        id: String,
        initial_name: String,
        had_alias: bool,
        auto_icon: crate::device_display::DeviceIcon,
        icon: Option<crate::device_display::DeviceIcon>,
        name_input: Entity<crate::entry::TextInput>,
        color_input: Entity<crate::entry::TextInput>,
    },
    Remove(String, Kind, String),
    ConfirmCompatibleMode,
    SuggestCompatibleMode,
    ConfirmUnknownProbe,
    Update,
    History(history::Chart),
    WhatsNew,
    SupportStar,
}
/// Reader never waits on the drawing thread. One latest snapshot plus one latest
/// window intent per burst; exit is terminal. Send a wake token, not another copy.
#[derive(Default)]
struct UiInbox {
    state: Option<Box<State>>,
    intent: Option<Event>,
    exiting: bool,
}
impl UiInbox {
    fn push(&mut self, e: Event) {
        if self.exiting {
            return;
        }
        match e {
            Event::State(s) => self.state = Some(s),
            Event::Exit => {
                self.state = None;
                self.intent = None;
                self.exiting = true;
            }
            e => self.intent = Some(e),
        }
    }
    fn drain(&mut self) -> Vec<Event> {
        if self.exiting {
            return vec![Event::Exit];
        }
        self.state
            .take()
            .map(Event::State)
            .into_iter()
            .chain(self.intent.take())
            .collect()
    }
}
#[cfg(target_os = "macos")]
pub(crate) fn application() -> Application {
    Application::new().with_assets(assets::Icons)
}

#[cfg(target_os = "macos")]
pub(crate) struct HostedPanel {
    handle: WindowHandle<Panel>,
}

#[cfg(target_os = "macos")]
impl HostedPanel {
    pub(crate) fn open(
        cx: &mut App,
        initial: Mode,
        anchor: Option<[f64; 4]>,
        state: State,
        cmd_tx: std::sync::mpsc::Sender<Command>,
    ) -> Option<Self> {
        let [width, height] = if initial == Mode::Flyout {
            let banners = usize::from(input_monitoring_denied()) + usize::from(bluetooth_denied());
            macos_flyout_size(
                state.rows.len(),
                earbud_rows(&state.rows),
                false,
                false,
                banners,
            )
        } else {
            state.prefs.settings_window_size()
        };
        let bounds = Bounds::centered(None, size(px(width as f32), px(height as f32)), cx);
        let handle = match cx.open_window(
            WindowOptions {
                titlebar: None,
                show: true,
                focus: true,
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                window_background: WindowBackgroundAppearance::Blurred,
                is_resizable: initial == Mode::Settings,
                window_min_size: (initial == Mode::Settings).then(|| {
                    size(
                        px(MIN_SETTINGS_WINDOW_SIZE[0] as f32),
                        px(MIN_SETTINGS_WINDOW_SIZE[1] as f32),
                    )
                }),
                ..Default::default()
            },
            |w, cx| {
                cx.new(|cx| {
                    let mut panel = Panel::new(w, cx, initial, state, true, Some(cmd_tx));
                    panel.prepare_open(initial, w, cx);
                    panel
                })
            },
        ) {
            Ok(handle) => handle,
            Err(error) => {
                eprintln!("GPUI window: {error}");
                return None;
            }
        };
        let panel = Self { handle };
        panel.show(cx, initial, anchor);
        Some(panel)
    }

    pub(crate) fn apply_state(&self, cx: &mut App, state: State) -> bool {
        self.handle
            .update(cx, |s, w, cx| {
                if s.apply_state(state, w, cx) {
                    cx.notify();
                }
            })
            .is_ok()
    }

    pub(crate) fn present(
        &self,
        cx: &mut App,
        mode: Mode,
        anchor: Option<[f64; 4]>,
        state: State,
    ) -> bool {
        match self.handle.update(cx, |s, w, cx| {
            if s.visible && s.mode == Mode::Flyout && mode == Mode::Flyout {
                s.hide(w, cx);
                s.apply_state(state, w, cx);
                return false;
            }
            s.commit_pending_settings_size(None, cx);
            s.apply_state(state, w, cx);
            s.placement_settled = false;
            s.settled_settings_size = None;
            s.last_flyout_size = None;
            s.flyout_anchor = anchor;
            s.prepare_open(mode, w, cx);
            material::apply(w, s.skin().dark);
            cx.notify();
            true
        }) {
            Ok(show) => {
                if show {
                    self.show(cx, mode, anchor);
                }
                true
            }
            Err(_) => false,
        }
    }

    pub(crate) fn hide(&self, cx: &mut App) {
        let _ = self.handle.update(cx, Panel::hide);
    }

    fn show(&self, cx: &App, mode: Mode, anchor: Option<[f64; 4]>) {
        let handle = self.handle;
        // AppKit can deliver resize and display callbacks synchronously. Let GPUI
        // return its app and window borrows before changing the native frame.
        cx.spawn(async move |cx| {
            let Ok(Some((window, flyout_size, settings_size))) = handle.update(cx, |s, w, _| {
                if !s.visible || s.mode != mode {
                    return None;
                }
                let Some(window) = ns_window(w) else {
                    eprintln!("Cannot present GPUI panel: AppKit window unavailable");
                    return None;
                };
                if mode == Mode::Flyout {
                    s.flyout_anchor = anchor;
                }
                Some((
                    window,
                    s.desired_flyout_size(),
                    s.effective_settings_window_size(),
                ))
            }) else {
                return;
            };
            let mut style = window.styleMask();
            style.set(
                objc2_app_kit::NSWindowStyleMask::Resizable,
                mode == Mode::Settings,
            );
            if style != window.styleMask() {
                window.setStyleMask(style);
            }
            // 修改 styleMask 后 AppKit 可能重新显示标准红黄绿按钮，每次展示前强制隐藏。
            hide_macos_window_buttons(&window);
            let settled = place_appkit_window(&window, mode, anchor, flyout_size, settings_size);
            if cx.update(|app| app.activate(true)).is_err() {
                return;
            }
            window.makeKeyAndOrderFront(None);
            let _ = handle.update(cx, |s, _, _| {
                s.has_focus = window.isKeyWindow();
                s.settled_settings_size = settled;
                s.last_flyout_size = (mode == Mode::Flyout).then_some(flyout_size);
                s.placement_settled = true;
            });
        })
        .detach();
    }
}

#[cfg(target_os = "macos")]
fn place_appkit_window(
    window: &objc2_app_kit::NSWindow,
    mode: Mode,
    anchor: Option<[f64; 4]>,
    flyout_size: [u32; 2],
    settings_size: [u32; 2],
) -> Option<[u32; 2]> {
    use objc2::{MainThreadMarker, MainThreadOnly};
    use objc2_app_kit::{
        NSNormalWindowLevel, NSPopUpMenuWindowLevel, NSScreen, NSWindowCollectionBehavior,
    };
    use objc2_foundation::{NSPoint, NSRect, NSSize};

    let flyout = mode == Mode::Flyout;
    let anchor = anchor.filter(|_| flyout);
    window.setLevel(if flyout {
        NSPopUpMenuWindowLevel
    } else {
        NSNormalWindowLevel
    });
    window.setCollectionBehavior(if flyout {
        NSWindowCollectionBehavior::MoveToActiveSpace
            | NSWindowCollectionBehavior::FullScreenAuxiliary
    } else {
        NSWindowCollectionBehavior::Default
    });

    let mtm: MainThreadMarker = window.mtm();
    let screen = anchor
        .and_then(|[x, y, width, height]| {
            let (x, y) = (x + width / 2., y + height / 2.);
            let screens = NSScreen::screens(mtm);
            (0..screens.count())
                .map(|i| screens.objectAtIndex(i))
                .find(|screen| {
                    let frame = screen.frame();
                    x >= frame.origin.x
                        && x < frame.origin.x + frame.size.width
                        && y >= frame.origin.y
                        && y < frame.origin.y + frame.size.height
                })
        })
        .or_else(|| NSScreen::mainScreen(mtm))
        .or_else(|| window.screen())?;
    let area = screen.visibleFrame();
    let [width, height] = if flyout { flyout_size } else { settings_size };
    let preferred = window.frameRectForContentRect(NSRect::new(
        NSPoint::new(0., 0.),
        NSSize::new(f64::from(width), f64::from(height)),
    ));
    let [x, y, width, height] = if let Some(anchor) = anchor {
        anchored_frame(
            anchor,
            [
                area.origin.x,
                area.origin.y,
                area.size.width,
                area.size.height,
            ],
            [preferred.size.width, preferred.size.height],
        )
    } else {
        let width = preferred.size.width.min(area.size.width);
        let height = preferred.size.height.min(area.size.height);
        [
            area.origin.x + (area.size.width - width) / 2.,
            area.origin.y + (area.size.height - height) / 2.,
            width,
            height,
        ]
    };
    let frame = NSRect::new(NSPoint::new(x, y), NSSize::new(width, height));
    let content = window.contentRectForFrameRect(frame).size;
    // 浮窗按内容自适应高度，不受设置窗口最小尺寸下限钳制；设置窗口保留最小尺寸保护。
    if flyout {
        window.setContentMinSize(NSSize::new(0., 0.));
    } else {
        // A small screen can require a frame below the regular settings minimum.
        window.setContentMinSize(NSSize::new(
            content
                .width
                .clamp(0., f64::from(MIN_SETTINGS_WINDOW_SIZE[0])),
            content
                .height
                .clamp(0., f64::from(MIN_SETTINGS_WINDOW_SIZE[1])),
        ));
    }
    window.setFrame_display(frame, true);
    if flyout {
        None
    } else {
        let actual = window.contentRectForFrameRect(window.frame()).size;
        Some(clamp_settings_window_size([
            actual.width.round() as u32,
            actual.height.round() as u32,
        ]))
    }
}

pub fn run(managed: bool, initial: Mode) {
    let (tx, rx) = async_channel::bounded::<()>(1);
    let inbox = std::sync::Arc::new(std::sync::Mutex::new(UiInbox::default()));
    if managed {
        let wr = inbox.clone();
        std::thread::spawn(move || {
            let enqueue = |e| {
                wr.lock().unwrap().push(e);
                !matches!(tx.try_send(()), Err(async_channel::TrySendError::Closed(_)))
            };
            for l in std::io::stdin().lock().lines().map_while(Result::ok) {
                if let Ok(e) = serde_json::from_str(&l) {
                    let end = matches!(e, Event::Exit);
                    if !enqueue(e) || end {
                        return;
                    }
                }
            }
            enqueue(Event::Exit);
        });
    }
    Application::new()
        .with_assets(assets::Icons)
        .run(move |cx| {
            crate::entry::register(cx);
            cx.on_window_closed(|cx| cx.quit()).detach();
            let initial_size = if initial == Mode::Settings {
                DEFAULT_SETTINGS_WINDOW_SIZE
            } else {
                FLYOUT_WINDOW_SIZE
            };
            let bounds = Bounds::centered(
                None,
                size(px(initial_size[0] as f32), px(initial_size[1] as f32)),
                cx,
            );
            let h = cx.open_window(
                WindowOptions {
                    titlebar: None,
                    show: !managed,
                    focus: !managed,
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    window_background: WindowBackgroundAppearance::Blurred,
                    is_resizable: true,
                    window_min_size: Some(size(
                        px(MIN_SETTINGS_WINDOW_SIZE[0] as f32),
                        px(MIN_SETTINGS_WINDOW_SIZE[1] as f32),
                    )),
                    ..Default::default()
                },
                |w, cx| {
                    cx.new(|cx| {
                        let state = if managed {
                            State::default()
                        } else {
                            State::demo()
                        };
                        Panel::new(w, cx, initial, state, managed, None)
                    })
                },
            );
            let h = match h {
                Ok(v) => v,
                Err(e) => {
                    eprintln!("GPUI window: {e}");
                    cx.quit();
                    return;
                }
            };
            if managed {
                send(&Command::Ready);
                cx.spawn(async move |cx| {
                    'reader: while rx.recv().await.is_ok() {
                        let events = inbox.lock().unwrap().drain();
                        for ev in events {
                            if matches!(ev, Event::Exit) {
                                let _ = cx.update(|app| app.quit());
                                break 'reader;
                            }
                            if h.update(cx, |s, w, cx| {
                                match ev {
                                    Event::State(st) => {
                                        if !s.apply_state(*st, w, cx) {
                                            return;
                                        }
                                    }
                                    Event::Open(m, g, a) => {
                                        s.commit_pending_settings_size(None, cx);
                                        s.placement_settled = false;
                                        s.settled_settings_size = None;
                                        s.generation = g;
                                        s.prepare_open(m, w, cx);
                                        let target = s.effective_settings_window_size();
                                        let _ = place(w, m, a, true, target);
                                        material::apply(w, s.skin().dark);
                                        w.activate_window();
                                        // Windows may apply GPUI's initial hidden-window placement during the first ShowWindow.
                                        // Correct the actual client bounds after that transition, without stealing focus.
                                        let weak = cx.weak_entity();
                                        w.on_next_frame(move |w, cx| {
                                            let _ = weak.update(cx, |s, _| {
                                                if s.visible && s.generation == g {
                                                    let target = s.effective_settings_window_size();
                                                    let placed = place(w, m, a, false, target);
                                                    s.settled_settings_size = if m == Mode::Settings
                                                    {
                                                        placed
                                                    } else {
                                                        None
                                                    };
                                                    s.dispatch_command(&Command::Presented(g));
                                                    s.placement_settled = true;
                                                }
                                            });
                                        });
                                    }
                                    Event::Hide(g) if g >= s.generation => {
                                        s.generation = g;
                                        if s.visible {
                                            s.hide(w, cx)
                                        } else {
                                            s.dispatch_command(&Command::Hidden(g));
                                        }
                                    }
                                    _ => (),
                                }
                                cx.notify()
                            })
                            .is_err()
                            {
                                break 'reader;
                            }
                        }
                    }
                })
                .detach()
            } else {
                cx.activate(true);
            }
        })
}

#[cfg(test)]
mod audit_child_mail {
    use super::{COMPATIBLE_HINT_WINDOW, CompatibleHintTracker, EngineMode, Row, UiInbox};
    use crate::model::{Event, Mode, State};
    #[test]
    fn anchored_frame_fits_under_status_item_and_within_screen_edges() {
        use super::anchored_frame;

        let screen = [0., 0., 1440., 900.];
        let preferred = [380., 540.];
        assert_eq!(
            anchored_frame([1340., 900., 24., 24.], screen, preferred),
            [984., 354., 380., 540.]
        );
        assert_eq!(
            anchored_frame([2., 900., 24., 24.], screen, preferred),
            [6., 354., 380., 540.]
        );
        assert_eq!(
            anchored_frame([1430., 100., 24., 24.], screen, preferred),
            [1054., 6., 380., 89.]
        );
        assert_eq!(
            anchored_frame([-110., 200., 20., 24.], [-300., 20., 220., 180.], preferred),
            [-294., 26., 208., 168.]
        );
        assert_eq!(
            anchored_frame([0., 10., 2., 2.], [0., 0., 10., 10.], preferred),
            [6., 5., 0., 0.]
        );
    }

    /// 暂存百分比仍渲染双舱，离线且未暂存或百分比未知时不增加浮窗高度。
    #[test]
    fn flyout_counts_only_visible_earbud_rows() {
        let mut rows = [make_row("buds", true), make_row("mouse", true)];
        rows[0].battery.as_mut().unwrap().earbuds =
            battery_protocol::EarbudLevels::new(Some(0), None);
        assert_eq!(super::earbud_rows(&rows), 1);
        rows[0].error = Some("offline".into());
        assert_eq!(super::earbud_rows(&rows), 0);
        rows[0].held = true;
        assert_eq!(super::earbud_rows(&rows), 1);
        rows[0].battery.as_mut().unwrap().percentage_known = false;
        assert_eq!(super::earbud_rows(&rows), 0);
    }

    #[test]
    fn macos_flyout_size_fits_content_compactly() {
        use super::{MACOS_FLYOUT_EXPANDED_HEIGHT, MACOS_FLYOUT_WIDTH, macos_flyout_size};

        assert_eq!(
            macos_flyout_size(0, 0, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 322]
        );
        assert_eq!(
            macos_flyout_size(1, 0, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 240]
        );
        assert_eq!(
            macos_flyout_size(1, 0, false, false, 1),
            [MACOS_FLYOUT_WIDTH, 380]
        );
        assert_eq!(
            macos_flyout_size(2, 0, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 358]
        );
        assert_eq!(
            macos_flyout_size(2, 1, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 398]
        );
        assert_eq!(
            macos_flyout_size(2, 2, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 438]
        );
        assert_eq!(
            macos_flyout_size(3, 1, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 480]
        );
        assert_eq!(
            macos_flyout_size(3, 0, false, false, 0),
            [MACOS_FLYOUT_WIDTH, 476]
        );
        assert_eq!(
            macos_flyout_size(5, 0, false, false, 0),
            [MACOS_FLYOUT_WIDTH, MACOS_FLYOUT_EXPANDED_HEIGHT]
        );
        assert_eq!(
            macos_flyout_size(1, 0, true, false, 0),
            [MACOS_FLYOUT_WIDTH, MACOS_FLYOUT_EXPANDED_HEIGHT]
        );
        assert_eq!(
            macos_flyout_size(1, 0, false, true, 0),
            [MACOS_FLYOUT_WIDTH, MACOS_FLYOUT_EXPANDED_HEIGHT]
        );
    }

    #[test]
    fn last_state_and_intent_before_terminal_exit() {
        let mut q = UiInbox::default();
        for i in 0..10000 {
            q.push(Event::State(Box::new(State {
                release_size: i,
                ..Default::default()
            })));
        }
        q.push(Event::Hide(1));
        q.push(Event::Open(Mode::Settings, 2, None));
        let mut v = q.drain().into_iter();
        assert!(matches!(v.next(),Some(Event::State(s)) if s.release_size==9999));
        assert!(matches!(
            v.next(),
            Some(Event::Open(Mode::Settings, 2, None))
        ));
        assert!(v.next().is_none());
        q.push(Event::Exit);
        q.push(Event::State(Box::default()));
        assert!(matches!(&q.drain()[..], [Event::Exit]));
    }

    fn make_row(id: &str, with_battery: bool) -> Row {
        use battery_protocol::{Charge, Descriptor, Kind, Reading, Source};
        Row {
            device: Descriptor {
                id: id.into(),
                name: id.into(),
                kind: Kind::Mouse,
                legacy_ids: vec![],
                identity: None,
                generic_name: None,
            },
            battery: with_battery
                .then(|| Reading::new(80, Charge::Discharging, Source::Hidpp(1)))
                .flatten(),
            error: None,
            sampled: 0,
            held: false,
        }
    }

    #[test]
    fn compatible_hint_triggers_across_all_scan_and_keyboard_combinations() {
        use std::time::{Duration, Instant};
        let t0 = Instant::now();
        let two = vec![make_row("mouse-1", true), make_row("kb-1", false)];
        let two_recovered = vec![make_row("mouse-1", true), make_row("kb-1", true)];

        // 0 -> 0：原来 0 台设备，连续只点击扫描 2 次仍为 0 台时触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &[]);
        assert!(!tracker.complete_scan(1, true, &[], EngineMode::Normal, t0));
        tracker.begin_scan(2, &[]);
        assert!(tracker.complete_scan(
            2,
            true,
            &[],
            EngineMode::Normal,
            t0 + Duration::from_secs(5)
        ));

        // 2 -> 2：原来 2 台设备，连续扫描仍为这 2 台（即使其中 1 台离线恢复读数）时触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &two);
        assert!(!tracker.complete_scan(1, true, &two_recovered, EngineMode::Normal, t0));
        tracker.begin_scan(2, &two_recovered);
        assert!(tracker.complete_scan(
            2,
            true,
            &two_recovered,
            EngineMode::Normal,
            t0 + Duration::from_secs(10)
        ));

        // 连续只点 2 次添加键盘（无候选）
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_keyboard_pick(1);
        assert!(!tracker.complete_keyboard_pick(1, true, false, EngineMode::Normal, t0));
        tracker.begin_keyboard_pick(2);
        assert!(tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Normal,
            t0 + Duration::from_secs(10)
        ));

        // 连续添加键盘：有候选但用户取消未绑定算 1 次，再次点击无候选或再次取消即触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_keyboard_pick(1);
        assert!(!tracker.complete_keyboard_pick(1, true, true, EngineMode::Normal, t0));
        assert!(
            !tracker
                .finish_cancelled_keyboard_pick(EngineMode::Normal, t0 + Duration::from_secs(2))
        );
        tracker.begin_keyboard_pick(2);
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            true,
            EngineMode::Normal,
            t0 + Duration::from_secs(4)
        ));
        assert!(
            tracker.finish_cancelled_keyboard_pick(EngineMode::Normal, t0 + Duration::from_secs(6))
        );

        // 扫描 <-> 添加键盘 交替触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &two);
        assert!(!tracker.complete_scan(1, true, &two, EngineMode::Normal, t0));
        tracker.begin_keyboard_pick(2);
        assert!(tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Normal,
            t0 + Duration::from_secs(5)
        ));

        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_keyboard_pick(1);
        assert!(!tracker.complete_keyboard_pick(1, true, false, EngineMode::Normal, t0));
        tracker.begin_scan(2, &two);
        assert!(tracker.complete_scan(
            2,
            true,
            &two,
            EngineMode::Normal,
            t0 + Duration::from_secs(10)
        ));
    }

    #[test]
    fn compatible_hint_respects_mode_dismissal_and_time_window() {
        use std::time::{Duration, Instant};
        let t0 = Instant::now();
        let initial = vec![make_row("mouse-1", true)];

        // 兼容模式下不触发；切回普通模式后允许重新触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &initial);
        assert!(!tracker.complete_scan(1, true, &initial, EngineMode::Compatible, t0));
        tracker.begin_keyboard_pick(2);
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Compatible,
            t0 + Duration::from_secs(5)
        ));

        // 用户关闭弹窗后在本次普通模式会话不再重复触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.on_dismissed();
        tracker.begin_scan(1, &initial);
        assert!(!tracker.complete_scan(1, true, &initial, EngineMode::Normal, t0));
        tracker.begin_keyboard_pick(2);
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Normal,
            t0 + Duration::from_secs(5)
        ));
        // 切换模式后再切回普通模式解除拒绝锁定
        tracker.on_mode_changed(EngineMode::Compatible);
        tracker.begin_scan(3, &initial);
        assert!(!tracker.complete_scan(
            3,
            true,
            &initial,
            EngineMode::Normal,
            t0 + Duration::from_secs(10)
        ));
        tracker.begin_scan(4, &initial);
        assert!(tracker.complete_scan(
            4,
            true,
            &initial,
            EngineMode::Normal,
            t0 + Duration::from_secs(12)
        ));

        // 超过 60s 窗口后旧记录过期，不触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &initial);
        assert!(!tracker.complete_scan(1, true, &initial, EngineMode::Normal, t0));
        tracker.begin_keyboard_pick(2);
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Normal,
            t0 + COMPATIBLE_HINT_WINDOW + Duration::from_secs(1),
        ));
    }

    #[test]
    fn compatible_hint_resets_on_new_device_or_bind_and_ignores_duplicate_receipts() {
        use std::time::{Duration, Instant};
        let t0 = Instant::now();
        let one = vec![make_row("mouse-1", true)];
        let two = vec![make_row("mouse-1", true), make_row("mouse-2", true)];
        let three = vec![
            make_row("mouse-1", true),
            make_row("mouse-2", true),
            make_row("kb-3", true),
        ];

        // 0 -> 1 或 2 -> 3 真正新增设备 ID 时重置计数，不误触发
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &[]);
        assert!(!tracker.complete_scan(1, true, &[], EngineMode::Normal, t0));
        tracker.begin_scan(2, &[]);
        assert!(!tracker.complete_scan(
            2,
            true,
            &one,
            EngineMode::Normal,
            t0 + Duration::from_secs(5)
        ));
        tracker.begin_scan(3, &two);
        assert!(!tracker.complete_scan(
            3,
            true,
            &two,
            EngineMode::Normal,
            t0 + Duration::from_secs(6)
        ));
        tracker.begin_scan(4, &two);
        assert!(!tracker.complete_scan(
            4,
            true,
            &three,
            EngineMode::Normal,
            t0 + Duration::from_secs(8)
        ));

        // 成功绑定设备后清空历史计数
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_scan(1, &one);
        assert!(!tracker.complete_scan(1, true, &one, EngineMode::Normal, t0));
        tracker.begin_keyboard_pick(2);
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            true,
            EngineMode::Normal,
            t0 + Duration::from_secs(2)
        ));
        tracker.on_device_bound();
        tracker.begin_scan(3, &two);
        assert!(!tracker.complete_scan(
            3,
            true,
            &two,
            EngineMode::Normal,
            t0 + Duration::from_secs(5)
        ));

        // 键盘扫描失败或重复收到同一 ID 回执时不误计数
        let mut tracker = CompatibleHintTracker::default();
        tracker.begin_keyboard_pick(1);
        assert!(!tracker.complete_keyboard_pick(1, false, false, EngineMode::Normal, t0));
        tracker.begin_keyboard_pick(2);
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Normal,
            t0 + Duration::from_secs(2)
        ));
        assert!(!tracker.complete_keyboard_pick(
            2,
            true,
            false,
            EngineMode::Normal,
            t0 + Duration::from_secs(3)
        ));
    }

    #[test]
    fn settings_resize_candidate_filters_jitter_and_clamps_bounds() {
        use super::{reconcile_unconfirmed_settings_size, settings_resize_candidate};
        // 0 尺寸与 <= 1px 的 DPI 舍入抖动（或工作区钳制落地尺寸）不应触发持久化命令。
        assert_eq!(settings_resize_candidate([0, 680], [540, 680], None), None);
        assert_eq!(settings_resize_candidate([540, 0], [540, 680], None), None);
        assert_eq!(
            settings_resize_candidate([540, 680], [540, 680], None),
            None
        );
        assert_eq!(
            settings_resize_candidate([541, 679], [540, 680], None),
            None
        );
        // 即使偏好为 [1000, 800]，若工作区钳制落地基线为 [800, 700]，异步 WM_SIZE 不应覆盖偏好。
        assert_eq!(
            settings_resize_candidate([800, 700], [800, 700], None),
            None
        );

        // 超过 1px 变化且在区间内应返回目标尺寸；已在防抖序列中时保留最后 1px 调整。
        assert_eq!(
            settings_resize_candidate([542, 680], [540, 680], None),
            Some([542, 680])
        );
        assert_eq!(
            settings_resize_candidate([543, 680], [540, 680], Some([542, 680])),
            Some([543, 680])
        );
        assert_eq!(
            settings_resize_candidate([543, 680], [540, 680], Some([543, 680])),
            None
        );
        assert_eq!(
            settings_resize_candidate([380, 540], [540, 680], None),
            Some([380, 540])
        );

        // 低于最小或高于最大边界应钳制到合法范围。
        assert_eq!(
            settings_resize_candidate([200, 300], [540, 680], None),
            Some(crate::model::MIN_SETTINGS_WINDOW_SIZE)
        );
        assert_eq!(
            settings_resize_candidate([5000, 3000], [540, 680], None),
            Some(crate::model::MAX_SETTINGS_WINDOW_SIZE)
        );

        // 旧 Host 快照不应清除待确认尺寸，确认匹配或明确操作失败后才清除。
        let mut unconfirmed = Some([620, 700]);
        reconcile_unconfirmed_settings_size(&mut unconfirmed, Some([540, 680]), None);
        assert_eq!(unconfirmed, Some([620, 700]));
        reconcile_unconfirmed_settings_size(&mut unconfirmed, Some([620, 700]), None);
        assert_eq!(unconfirmed, None);

        let mut failed = Some([620, 700]);
        reconcile_unconfirmed_settings_size(
            &mut failed,
            Some([540, 680]),
            Some(&crate::model::Notice::OperationFailed),
        );
        assert_eq!(failed, None);
    }
}
