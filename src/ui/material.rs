// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#[cfg(target_os = "macos")]
#[path = "material/macos.rs"]
mod macos;
#[cfg(windows)]
#[path = "material/windows.rs"]
mod windows;

pub fn apply(w: &gpui::Window, dark: bool) {
    #[cfg(windows)]
    {
        use raw_window_handle::{HasWindowHandle, RawWindowHandle};

        if let Ok(RawWindowHandle::Win32(h)) = HasWindowHandle::window_handle(w).map(|h| h.as_raw())
        {
            let _ = windows::apply(h.hwnd.get() as _, dark);
        }
    }
    #[cfg(target_os = "macos")]
    macos::apply(w, dark);
    #[cfg(not(any(windows, target_os = "macos")))]
    let _ = (w, dark);
}
