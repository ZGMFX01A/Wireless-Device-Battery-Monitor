// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#[cfg(any(windows, target_os = "macos"))]
use crate::model::Prefs;
#[cfg(any(windows, target_os = "macos"))]
use std::collections::BTreeMap;

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use windows::{report, run};

#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
pub use macos::{report, run};

pub enum AppError {
    #[cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]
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

#[cfg(not(any(windows, target_os = "macos")))]
mod stub {
    use super::AppError;
    use crate::{model::Prefs, view::strings::label};

    pub fn run(_demo: bool) -> Result<(), AppError> {
        Err(AppError::Startup(
            "Host loop is not available on this platform; use --preview or --diag".into(),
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

#[cfg(not(any(windows, target_os = "macos")))]
pub use stub::{report, run};

#[cfg(any(windows, target_os = "macos"))]
pub(super) fn notify_level(old: Option<u8>, value: u8, threshold: u8) -> (Option<u8>, bool) {
    if value == 0 || threshold == 0 {
        return (old, false);
    }
    let last = old.unwrap_or(101);
    if value > threshold {
        return (if last <= threshold { Some(value) } else { old }, false);
    }
    if last > threshold || (value < last && (value <= 5 || last - value >= 5)) {
        (Some(value), true)
    } else {
        (old, false)
    }
}
#[cfg(any(windows, target_os = "macos"))]
pub(super) fn migrate_alerts(
    old: &mut BTreeMap<String, u8>,
    known: &[battery_protocol::Descriptor],
) -> bool {
    let mut changed = false;
    let old_keys: Vec<_> = old
        .keys()
        .filter(|k| k.starts_with("hid:") && !known.iter().any(|d| &d.id == *k))
        .cloned()
        .collect();
    for key in old_keys {
        let mut ds = known.iter().filter(|d| d.legacy_ids.contains(&key));
        if let Some(d) = ds.next()
            && ds.next().is_none()
            && let Some(v) = old.remove(&key)
        {
            old.entry(d.id.clone()).or_insert(v);
            changed = true;
        }
    }
    changed
}
#[cfg(any(windows, target_os = "macos"))]
pub(super) fn read_alerts(dir: &std::path::Path) -> std::io::Result<BTreeMap<String, u8>> {
    let read = |name: &str| -> std::io::Result<BTreeMap<String, u8>> {
        let bytes = std::fs::read(dir.join(name))?;
        serde_json::from_slice(&bytes).map_err(std::io::Error::other)
    };
    match read("notifications-v2.json") {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => read("notifications.json"),
        x => x,
    }
}
#[cfg(any(windows, target_os = "macos"))]
pub(super) fn save_alerts(levels: &BTreeMap<String, u8>) -> Result<(), String> {
    let p = Prefs::path()?;
    let dir = p.parent().ok_or("invalid path")?;
    std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let mut t = tempfile::NamedTempFile::new_in(dir).map_err(|e| e.to_string())?;
    serde_json::to_writer(&mut t, levels).map_err(|e| e.to_string())?;
    t.as_file().sync_all().map_err(|e| e.to_string())?;
    t.persist(dir.join("notifications-v2.json"))
        .map_err(|e| e.error.to_string())?;
    Ok(())
}
