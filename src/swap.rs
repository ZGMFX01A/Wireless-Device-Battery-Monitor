// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use windows::{helper, prepare};

#[cfg(not(windows))]
pub fn helper() -> Result<(), String> {
    Err("Self-update helper is not yet implemented on this platform".into())
}
