// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

use std::{ffi::CString, fs, io, os::unix::fs::PermissionsExt, path::Path};

fn validate_app_bundle(bundle: &Path) -> Result<(), String> {
    if bundle.extension().and_then(|ext| ext.to_str()) != Some("app") {
        return Err(format!("Expected an .app bundle at {}", bundle.display()));
    }
    // Strip any trailing slash before checking the bundle itself for symlinks.
    let bundle = bundle.with_file_name(bundle.file_name().unwrap());
    let contents = bundle.join("Contents");
    let macos = contents.join("MacOS");
    for directory in [&bundle, &contents, &macos] {
        if !fs::symlink_metadata(directory).is_ok_and(|metadata| metadata.is_dir()) {
            return Err(format!("Expected a directory at {}", directory.display()));
        }
    }

    let plist = contents.join("Info.plist");
    if !fs::symlink_metadata(&plist).is_ok_and(|metadata| metadata.is_file()) {
        return Err(format!("Expected a regular file at {}", plist.display()));
    }
    let executable = macos.join("WirelessDeviceBatteryMonitor");
    if !fs::symlink_metadata(&executable)
        .is_ok_and(|metadata| metadata.is_file() && metadata.permissions().mode() & 0o111 != 0)
    {
        return Err(format!(
            "Expected an executable file at {}",
            executable.display()
        ));
    }
    Ok(())
}

fn rename_swap(candidate: &Path, installed: &Path) -> Result<(), String> {
    let candidate_name = CString::new(candidate.as_os_str().as_encoded_bytes())
        .map_err(|e| format!("Invalid candidate path: {e}"))?;
    let installed_name = CString::new(installed.as_os_str().as_encoded_bytes())
        .map_err(|e| format!("Invalid installed path: {e}"))?;
    // Both pointers refer to live, NUL-terminated paths for the duration of the call.
    if unsafe {
        libc::renamex_np(
            candidate_name.as_ptr(),
            installed_name.as_ptr(),
            libc::RENAME_SWAP,
        )
    } != 0
    {
        return Err(format!(
            "Could not atomically swap {} and {}: {}",
            candidate.display(),
            installed.display(),
            io::Error::last_os_error()
        ));
    }
    Ok(())
}

fn atomic_swap_bundles(candidate: &Path, installed: &Path) -> Result<(), String> {
    validate_app_bundle(candidate)?;
    validate_app_bundle(installed)?;
    rename_swap(candidate, installed)
}

#[allow(
    dead_code,
    reason = "Stage 2 will call this after verifying the signed candidate"
)]
fn apply_bundle_swap(
    candidate: &Path,
    installed: &Path,
    verify_launch: impl FnOnce(&Path) -> Result<(), String>,
) -> Result<(), String> {
    atomic_swap_bundles(candidate, installed)?;
    if let Err(launch_error) = verify_launch(installed) {
        // Restore the installed bundle even if launch verification exposed a damaged candidate.
        rename_swap(candidate, installed).map_err(|rollback_error| {
            format!("Launch verification failed: {launch_error}. Rollback failed: {rollback_error}")
        })?;
        return Err(launch_error);
    }
    Ok(())
}

pub fn helper() -> Result<(), String> {
    Err("macOS self-update requires a signed and notarized release build".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    const EXECUTABLE: &str = "Contents/MacOS/WirelessDeviceBatteryMonitor";

    fn make_bundle(root: &Path, name: &str, version: &str) -> std::path::PathBuf {
        let bundle = root.join(name);
        fs::create_dir_all(bundle.join("Contents/MacOS")).unwrap();
        fs::write(
            bundle.join("Contents/Info.plist"),
            b"<plist><dict/></plist>",
        )
        .unwrap();
        let executable = bundle.join(EXECUTABLE);
        fs::write(&executable, version).unwrap();
        fs::set_permissions(executable, fs::Permissions::from_mode(0o755)).unwrap();
        bundle
    }

    #[test]
    fn validates_bundle_and_requires_executable() {
        let temp = tempfile::tempdir().unwrap();
        let bundle = make_bundle(temp.path(), "Monitor.app", "old");
        assert!(validate_app_bundle(&bundle).is_ok());
        fs::set_permissions(bundle.join(EXECUTABLE), fs::Permissions::from_mode(0o644)).unwrap();
        assert!(validate_app_bundle(&bundle).is_err());
        fs::remove_file(bundle.join(EXECUTABLE)).unwrap();
        assert!(validate_app_bundle(&bundle).is_err());
    }

    #[test]
    fn rejects_symlinked_bundle_and_required_entries() {
        let temp = tempfile::tempdir().unwrap();
        let bundle = make_bundle(temp.path(), "Monitor.app", "old");
        let alias = temp.path().join("Alias.app");
        symlink(&bundle, &alias).unwrap();
        assert!(validate_app_bundle(&alias).is_err());
        assert!(validate_app_bundle(&alias.join("")).is_err());

        for entry in [
            EXECUTABLE,
            "Contents/Info.plist",
            "Contents/MacOS",
            "Contents",
        ] {
            let path = bundle.join(entry);
            let target = temp.path().join("symlink-target");
            fs::rename(&path, &target).unwrap();
            symlink(&target, &path).unwrap();
            assert!(validate_app_bundle(&bundle).is_err(), "{entry}");
            fs::remove_file(&path).unwrap();
            fs::rename(&target, &path).unwrap();
        }
    }

    #[test]
    fn atomically_swaps_bundles() {
        let temp = tempfile::tempdir().unwrap();
        let installed = make_bundle(temp.path(), "Installed.app", "old");
        let candidate = make_bundle(temp.path(), "Candidate.app", "new");
        atomic_swap_bundles(&candidate, &installed).unwrap();
        assert_eq!(fs::read(installed.join(EXECUTABLE)).unwrap(), b"new");
        assert_eq!(fs::read(candidate.join(EXECUTABLE)).unwrap(), b"old");
    }

    #[test]
    fn rolls_back_if_launch_verification_fails() {
        let temp = tempfile::tempdir().unwrap();
        let installed = make_bundle(temp.path(), "Installed.app", "old");
        let candidate = make_bundle(temp.path(), "Candidate.app", "new");
        let error = apply_bundle_swap(&candidate, &installed, |path| {
            assert_eq!(path, installed);
            assert_eq!(fs::read(path.join(EXECUTABLE)).unwrap(), b"new");
            Err("Launch failed".into())
        })
        .unwrap_err();
        assert_eq!(error, "Launch failed");
        assert_eq!(fs::read(installed.join(EXECUTABLE)).unwrap(), b"old");
        assert_eq!(fs::read(candidate.join(EXECUTABLE)).unwrap(), b"new");
    }
}
