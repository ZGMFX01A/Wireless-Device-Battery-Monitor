// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use windows::{report, run};

pub enum AppError {
    #[cfg_attr(not(windows), allow(dead_code))]
    AlreadyRunning,
    Startup(String),
    UpdateWorker(String),
    SmokeTest,
    UnknownOption,
}
impl From<String> for AppError {
    fn from(error: String) -> Self {
        Self::Startup(error)
    }
}

#[cfg(not(windows))]
mod stub {
    use super::AppError;
    use crate::{model::Prefs, view::strings::label};

    pub fn run(_demo: bool) -> Result<(), AppError> {
        Err(AppError::Startup(
            "macOS host loop is not yet implemented; use --preview or --diag".into(),
        ))
    }

    pub fn report(error: AppError) {
        let key = match error {
            AppError::AlreadyRunning => "app.already_running",
            AppError::Startup(e) => {
                eprintln!("Application startup failed: {e}");
                "app.start_failed"
            }
            AppError::UpdateWorker(e) => {
                eprintln!("Update worker failed: {e}");
                "update.install_failed"
            }
            AppError::SmokeTest => "app.smoke_failed",
            AppError::UnknownOption => "app.unknown_option",
        };
        let prefs = Prefs::path()
            .and_then(|path| Prefs::load(&path))
            .unwrap_or_default();
        let locale = crate::view::locale(&prefs);
        eprintln!("{}", label(locale, key));
    }
}

#[cfg(not(windows))]
pub use stub::{report, run};
