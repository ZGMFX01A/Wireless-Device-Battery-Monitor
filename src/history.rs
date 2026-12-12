// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

use crate::model::{DeviceLabel, Prefs, State};
use battery_protocol::{Charge, Kind};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    fs,
    io::{self, BufRead, BufReader, Write},
    path::{Path, PathBuf},
};

pub const DAY: u64 = 86400;
pub const WEEK: u64 = 7 * DAY;

#[derive(Clone, Copy, Serialize, Deserialize, Debug, PartialEq)]
pub struct Sample {
    pub time: u64,
    pub pct: u8,
    pub charge: Charge,
    pub gap: bool,
}
#[derive(Serialize, Deserialize)]
pub struct Record(pub String, pub DeviceLabel, pub Sample);

#[derive(Default)]
pub struct Recorder {
    last: HashMap<String, (u64, bool)>,
    cleaned: Option<(u64, u8)>,
}

fn directory() -> io::Result<PathBuf> {
    Ok(Prefs::path()
        .map_err(io::Error::other)?
        .with_file_name("battery-history"))
}

impl Recorder {
    pub fn collect(&mut self, state: &State, bt: bool) -> Vec<Record> {
        let mut batch = Vec::new();
        for row in &state.rows {
            if (row.device.kind == Kind::Bluetooth) != bt {
                continue;
            }
            let id = &row.device.id;
            let (last, broken) = self.last.entry(id.clone()).or_insert((0, true));
            let Some(b) = row.battery.filter(|b| {
                state.prefs.record_history && !row.held && row.error.is_none() && b.percentage_known
            }) else {
                *broken = true;
                *last = (*last).max(row.sampled);
                continue;
            };
            if row.sampled <= *last {
                continue;
            }
            let gap = *broken
                || row.sampled - *last
                    > state.prefs.poll_interval_secs + (state.prefs.poll_interval_secs / 2).max(3);
            batch.push(Record(
                id.clone(),
                state.row_label(row),
                Sample {
                    time: row.sampled,
                    pct: b.display,
                    charge: b.charge,
                    gap,
                },
            ));
            *last = row.sampled;
            *broken = false;
        }
        batch
    }

    pub fn save(&mut self, batch: Vec<Record>, bt: bool, now: u64, days: u8) -> io::Result<()> {
        let day = now / DAY;
        if batch.is_empty() && self.cleaned == Some((day, days)) {
            return Ok(());
        }
        self.save_in(&directory()?, batch, bt, day, days)
    }
    fn save_in(
        &mut self,
        dir: &Path,
        batch: Vec<Record>,
        bt: bool,
        day: u64,
        days: u8,
    ) -> io::Result<()> {
        let prefix = if bt { "bt-" } else { "hid-" };
        if self.cleaned != Some((day, days)) {
            self.cleaned = Some((day, days));
            if dir.exists() {
                for file in fs::read_dir(dir)? {
                    let path = file?.path();
                    if let Some(n) = path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .and_then(|n| n.strip_prefix(prefix))
                        .and_then(|n| n.strip_suffix(".jsonl"))
                        .and_then(|n| n.parse::<u64>().ok())
                        && n < day.saturating_sub(days.into())
                    {
                        fs::remove_file(path)?
                    }
                }
            }
        }
        if batch.is_empty() {
            return Ok(());
        }
        fs::create_dir_all(dir)?;
        let mut data = Vec::new();
        for record in batch {
            serde_json::to_writer(&mut data, &record)?;
            data.push(b'\n');
        }
        fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(dir.join(format!("{prefix}{day}.jsonl")))?
            .write_all(&data)
    }
}

pub fn load(now: u64, days: u8) -> io::Result<Vec<Record>> {
    load_from(&directory()?, now, days)
}
fn load_from(dir: &Path, now: u64, days: u8) -> io::Result<Vec<Record>> {
    let start = now.saturating_sub(u64::from(days) * DAY);
    let mut records = Vec::new();
    for day in start / DAY..=now / DAY {
        for prefix in ["hid", "bt"] {
            let file = match fs::File::open(dir.join(format!("{prefix}-{day}.jsonl"))) {
                Ok(f) => f,
                Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
                Err(e) => return Err(e),
            };
            for line in BufReader::new(file).lines() {
                if let Ok(record @ Record(_, _, Sample { time, .. })) =
                    serde_json::from_str::<Record>(&line?)
                    && time >= start
                    && time <= now
                {
                    records.push(record)
                }
            }
        }
    }
    Ok(records)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn history_names_follow_locale_without_translating_aliases() {
        use crate::view::strings::Locale;
        let mut state = State::demo();
        state.prefs.lang = crate::model::Language::Ru;
        assert_eq!(state.row_name(&state.rows[0]), "Демо-мышь");
        state.rows[0].device.generic_name = Some(battery_protocol::GenericName::UnknownDevice);
        let row = &state.rows[0];
        let stored = serde_json::to_string(&state.row_label(row)).unwrap();
        let label: DeviceLabel = serde_json::from_str(&stored).unwrap();
        assert_eq!(label.display(Locale::Zh), "未知设备");
        assert_eq!(label.display(Locale::En), "Unknown device");
        assert_eq!(label.display(Locale::Ru), "Неизвестное устройство");
        state
            .prefs
            .aliases
            .insert(row.device.id.clone(), "Desk".into());
        assert_eq!(state.row_label(row).display(Locale::Ru), "Desk");
        let old: DeviceLabel = serde_json::from_str(r#""旧名称""#).unwrap();
        assert_eq!(old.display(Locale::En), "旧名称");
    }

    #[test]
    fn history_roundtrip_separates_devices_and_expires_old_files() {
        let dir = tempfile::tempdir().unwrap();
        let mut writer = Recorder::default();
        let record = |id: &str, time| {
            Record(
                id.into(),
                DeviceLabel::Literal("Mouse".into()),
                Sample {
                    time,
                    pct: 0,
                    charge: Charge::Discharging,
                    gap: true,
                },
            )
        };
        writer
            .save_in(dir.path(), vec![record("a", DAY)], false, 1, 7)
            .unwrap();
        writer
            .save_in(dir.path(), vec![record("a", 3 * DAY)], false, 3, 7)
            .unwrap();
        writer
            .save_in(dir.path(), vec![record("b", 3 * DAY)], true, 3, 7)
            .unwrap();
        let records = load_from(dir.path(), 3 * DAY, 7).unwrap();
        assert_eq!(records.len(), 3);
        assert_eq!(records[2].0, "b");
        assert_eq!(records[1].2.pct, 0);
        writer.save_in(dir.path(), vec![], false, 3, 1).unwrap();
        assert!(!dir.path().join("hid-1.jsonl").exists());
        assert_eq!(load_from(dir.path(), 3 * DAY, 1).unwrap().len(), 2);
    }

    #[test]
    fn history_only_records_fresh_samples_and_breaks_at_failures() {
        let mut state = State::demo();
        state.rows.truncate(1);
        let mut recorder = Recorder::default();
        state.rows[0].sampled = 100;
        assert!(recorder.collect(&state, false).is_empty());
        state.prefs.record_history = true;
        state.rows[0].sampled = 130;
        assert!(recorder.collect(&state, false)[0].2.gap);
        assert!(recorder.collect(&state, false).is_empty());
        state.rows[0].sampled = 160;
        assert!(!recorder.collect(&state, false)[0].2.gap);
        state.rows[0].held = true;
        assert!(recorder.collect(&state, false).is_empty());
        state.rows[0].held = false;
        state.rows[0].sampled = 190;
        state.rows[0].battery.as_mut().unwrap().display = 0;
        let point = recorder.collect(&state, false)[0].2;
        assert!(point.gap);
        assert_eq!(point.pct, 0);
        state.rows[0].sampled = 220;
        state.rows[0].battery.as_mut().unwrap().percentage_known = false;
        assert!(recorder.collect(&state, false).is_empty());
    }
}
