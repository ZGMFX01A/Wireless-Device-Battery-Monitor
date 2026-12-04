// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

//! Lockdown and Companion Proxy via a user-selected pymobiledevice3 environment.
use battery_protocol::{
    BatteryCapability, Charge, ConnectionKind, Descriptor, DeviceIdentity, Kind, ModelSource,
    Reading, Result, Source,
};
use serde::{Deserialize, de::DeserializeOwned};
use std::{
    io::{Read, Seek},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{Duration, Instant},
};

const BRIDGE: &str = include_str!("apple_mobile.py");

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
enum Transport {
    #[serde(rename = "USB")]
    Usb,
    Network,
}

impl Transport {
    fn name(self) -> &'static str {
        match self {
            Self::Usb => "USB",
            Self::Network => "Network",
        }
    }
}

#[derive(Clone, Debug, Deserialize)]
struct Endpoint {
    id: String,
    parent: String,
    transport: Transport,
    product: String,
    name: String,
}

#[derive(Clone, Debug)]
pub(crate) struct Target {
    pub info: Descriptor,
    python: PathBuf,
    endpoint: Endpoint,
}

impl Target {
    pub(crate) fn same_endpoint(&self, other: &Self) -> bool {
        self.info.id == other.info.id
            && self.endpoint.parent == other.endpoint.parent
            && self.endpoint.transport == other.endpoint.transport
            && self.python == other.python
    }

    pub(crate) fn read(&self) -> Result<Reading> {
        let Endpoint {
            id,
            parent,
            transport,
            ..
        } = &self.endpoint;
        let sample: Battery = run(&self.python, &[parent, id, transport.name()])?;
        sample.reading()
    }
}

#[derive(Deserialize)]
struct Battery {
    percent: u8,
    charging: Option<bool>,
}

impl Battery {
    fn reading(self) -> Result<Reading> {
        Reading::new(
            self.percent,
            match self.charging {
                Some(true) => Charge::Charging,
                Some(false) => Charge::Discharging,
                None => Charge::Unknown,
            },
            Source::AppleMobile,
        )
        .ok_or_else(|| "Lockdown battery percentage is outside 0..=100".into())
    }
}

fn run<T: DeserializeOwned>(python: &Path, args: &[&str]) -> Result<T> {
    // File-backed stdout lets the parent apply a deadline without a blocked
    // pipe reader. These anonymous files are closed with the subprocess.
    let scratch = tempfile::tempdir().map_err(|e| e.to_string())?;
    let mut stdout = tempfile::tempfile_in(scratch.path()).map_err(|e| e.to_string())?;
    let mut command = Command::new(python);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(windows_sys::Win32::System::Threading::CREATE_NO_WINDOW);
    }
    let mut child = command
        .args(["-E", "-P", "-c", BRIDGE])
        .args(args)
        // The SDK creates a short-lived TLS key file. Keep it in our owned
        // directory so it is removed even if the SDK process is timed out.
        .env("TMP", scratch.path())
        .env("TEMP", scratch.path())
        .env("TMPDIR", scratch.path())
        .stdin(Stdio::null())
        .stdout(stdout.try_clone().map_err(|e| e.to_string())?)
        .stderr(Stdio::null()) // Python tracebacks can include device IDs.
        .spawn()
        .map_err(|e| e.to_string())?;
    let deadline = Instant::now() + Duration::from_secs(8);
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(15)),
            result => {
                let kill_err = child.kill().err();
                let wait_err = child.wait().err();
                return Err(match result {
                    Err(error) => error.to_string(),
                    _ => match (kill_err, wait_err) {
                        (Some(error), Some(_)) => format!("Stopping Apple mobile bridge: {error}"),
                        (_, Some(error)) => format!("Reaping Apple mobile bridge: {error}"),
                        _ => "Apple mobile bridge timed out".into(),
                    },
                });
            }
        }
    };
    if !status.success() {
        return Err(format!(
            "Apple mobile bridge exited with {status}; check pymobiledevice3, device trust and connection"
        ));
    }
    stdout.rewind().map_err(|e| e.to_string())?;
    let mut reply = Vec::new();
    stdout.read_to_end(&mut reply).map_err(|e| e.to_string())?;
    serde_json::from_slice(&reply).map_err(|e| format!("Invalid Apple mobile response: {e}"))
}

#[derive(Deserialize)]
struct Discovery {
    endpoints: Vec<Endpoint>,
    errors: Vec<String>,
}

pub(crate) fn discover() -> Result<Vec<Target>> {
    let Some(python) = std::env::var_os("WDBM_APPLE_PYTHON").map(PathBuf::from) else {
        return Ok(Vec::new());
    };
    if !python.is_absolute() {
        return Err("WDBM_APPLE_PYTHON must be the absolute path to the Python executable".into());
    }
    let found: Discovery = run(&python, &["discover"])?;
    for error in found.errors {
        eprintln!("Apple mobile discovery: {error}");
    }
    Ok(found
        .endpoints
        .into_iter()
        .map(|endpoint| Target {
            info: Descriptor {
                id: format!("apple-mobile:{}", endpoint.id),
                name: endpoint.name.clone(),
                kind: Kind::Bluetooth, // Uses the existing paired-device binding UI.
                legacy_ids: vec![],
                generic_name: None,
                identity: Some(DeviceIdentity {
                    connection: match endpoint.transport {
                        Transport::Usb => ConnectionKind::Usb,
                        Transport::Network => ConnectionKind::Unknown,
                    },
                    battery: BatteryCapability::Present,
                    model_key: Some(endpoint.product.clone()),
                    model_source: Some(ModelSource::ProtocolIdentity),
                    ..Default::default()
                }),
            },
            python: python.clone(),
            endpoint,
        })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lockdown_distinguishes_zero_unknown_and_malformed_values() {
        let sample = |text| serde_json::from_str::<Battery>(text).unwrap().reading();
        let reading = sample(r#"{"percent":0,"charging":true}"#).unwrap();
        assert_eq!(reading.percentage(), Some(0));
        assert_eq!(reading.charge, Charge::Charging);
        assert_eq!(
            sample(r#"{"percent":100,"charging":null}"#).unwrap().charge,
            Charge::Unknown
        );
        assert!(sample(r#"{"percent":101,"charging":false}"#).is_err());
        assert!(serde_json::from_str::<Battery>(r#"{"percent":50,"charging":"unknown"}"#).is_err());
    }
}
