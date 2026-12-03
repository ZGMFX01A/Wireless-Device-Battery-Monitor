// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#![cfg(target_os = "macos")]

pub fn apply(w: &gpui::Window, _dark: bool) {
    w.set_background_appearance(gpui::WindowBackgroundAppearance::Blurred);
}
