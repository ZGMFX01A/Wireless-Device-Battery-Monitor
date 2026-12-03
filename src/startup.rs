// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use windows::{enabled, set};

#[cfg(not(windows))]
#[allow(dead_code)]
pub fn enabled() -> Result<bool, String> {
    Ok(false)
}

#[cfg(not(windows))]
pub fn set(_on: bool) -> Result<(), String> {
    Err("Launch at login is not yet implemented on this platform".into())
}
