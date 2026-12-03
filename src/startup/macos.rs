// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

use std::{
    env, fs,
    io::{self, ErrorKind, Write},
    path::{Path, PathBuf},
};

const LABEL: &str = "io.github.zgmfx01a.wireless-device-battery-monitor";

fn plist_path() -> Result<PathBuf, String> {
    let home = env::var_os("HOME")
        .filter(|home| !home.is_empty())
        .ok_or("HOME is missing or empty")?;
    Ok(PathBuf::from(home)
        .join("Library/LaunchAgents")
        .join(format!("{LABEL}.plist")))
}

fn render_plist(exe: &str) -> String {
    let exe = exe
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&apos;")
        .replace('\r', "&#13;");
    format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>{LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>{exe}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
"#
    )
}

fn file_if_present<T>(result: io::Result<T>) -> io::Result<Option<T>> {
    match result {
        Ok(value) => Ok(Some(value)),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

fn enabled_in(plist_path: &Path, expected_exe: &str) -> Result<bool, String> {
    let current = file_if_present(fs::read_to_string(plist_path))
        .map_err(|e| format!("Cannot read {}: {e}", plist_path.display()))?;
    Ok(current.is_some_and(|plist| plist == render_plist(expected_exe)))
}

fn write_plist(dir: &Path, path: &Path, contents: &[u8]) -> io::Result<()> {
    let mut file = tempfile::NamedTempFile::new_in(dir)?;
    file.write_all(contents)?;
    file.as_file().sync_all()?;
    file.persist(path).map_err(|e| e.error)?;
    Ok(())
}

fn set_in(plist_path: &Path, exe: &str, on: bool) -> Result<(), String> {
    if !on {
        file_if_present(fs::remove_file(plist_path))
            .map_err(|e| format!("Cannot remove {}: {e}", plist_path.display()))?;
        return Ok(());
    }

    let dir = plist_path
        .parent()
        .filter(|dir| !dir.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(dir).map_err(|e| format!("Cannot create {}: {e}", dir.display()))?;
    let previous = file_if_present(fs::read(plist_path))
        .map_err(|e| format!("Cannot read {}: {e}", plist_path.display()))?;
    // Until persist succeeds, the old file is still in place.
    write_plist(dir, plist_path, render_plist(exe).as_bytes())
        .map_err(|e| format!("Cannot write {}: {e}", plist_path.display()))?;
    let error = match enabled_in(plist_path, exe) {
        Ok(true) => return Ok(()),
        Ok(false) => format!("Startup verification failed for {}", plist_path.display()),
        Err(error) => error,
    };
    let rollback = match previous {
        Some(contents) => write_plist(dir, plist_path, &contents),
        None => file_if_present(fs::remove_file(plist_path)).map(|_| ()),
    };
    match rollback {
        Ok(()) => Err(error),
        Err(rollback) => Err(format!("{error}; startup rollback failed: {rollback}")),
    }
}

pub fn enabled() -> Result<bool, String> {
    let exe = env::current_exe().map_err(|e| e.to_string())?;
    enabled_in(
        &plist_path()?,
        exe.to_str().ok_or("Executable path is not valid Unicode")?,
    )
}

#[cfg(not(test))]
fn enable_launch_agent_in_user_home(path: &Path) {
    use std::{ffi::CStr, os::unix::ffi::OsStrExt};

    let uid = unsafe { libc::getuid() };
    let mut entry = std::mem::MaybeUninit::<libc::passwd>::uninit();
    let mut result = std::ptr::null_mut();
    let mut buffer = [0; 4096];
    let status = unsafe {
        libc::getpwuid_r(
            uid,
            entry.as_mut_ptr(),
            buffer.as_mut_ptr(),
            buffer.len(),
            &mut result,
        )
    };
    if status != 0 || result.is_null() {
        return;
    }
    let home = unsafe { CStr::from_ptr((*result).pw_dir) };
    let home = Path::new(std::ffi::OsStr::from_bytes(home.to_bytes()));
    if path.parent() == Some(home.join("Library/LaunchAgents").as_path()) {
        let _ = std::process::Command::new("/bin/launchctl")
            .arg("enable")
            .arg(format!("gui/{uid}/{LABEL}"))
            .status();
    }
}

pub fn set(on: bool) -> Result<(), String> {
    let exe = env::current_exe().map_err(|e| e.to_string())?;
    let path = plist_path()?;
    set_in(
        &path,
        exe.to_str().ok_or("Executable path is not valid Unicode")?,
        on,
    )?;
    #[cfg(not(test))]
    if on {
        enable_launch_agent_in_user_home(&path);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enables_updates_and_disables_launch_agent() {
        let tmp = tempfile::tempdir().unwrap();
        let path = tmp
            .path()
            .join("LaunchAgents")
            .join(format!("{LABEL}.plist"));
        let old = "/Applications/Old Battery Monitor";
        let new = "/Applications/New Battery Monitor";

        assert!(!enabled_in(&path, old).unwrap());
        set_in(&path, old, true).unwrap();
        assert!(enabled_in(&path, old).unwrap());
        set_in(&path, new, true).unwrap();
        assert!(!enabled_in(&path, old).unwrap());
        assert!(enabled_in(&path, new).unwrap());
        set_in(&path, new, false).unwrap();
        assert!(!enabled_in(&path, new).unwrap());
        set_in(&path, new, false).unwrap();
    }

    #[test]
    fn escapes_xml_characters_in_executable_path() {
        let tmp = tempfile::tempdir().unwrap();
        let path = tmp.path().join(format!("{LABEL}.plist"));
        let exe = "/Applications/A & <B> \"C\" 'D'";
        set_in(&path, exe, true).unwrap();
        assert!(fs::read_to_string(&path).unwrap().contains(
            "<string>/Applications/A &amp; &lt;B&gt; &quot;C&quot; &apos;D&apos;</string>"
        ));
        assert!(enabled_in(&path, exe).unwrap());
    }
}
