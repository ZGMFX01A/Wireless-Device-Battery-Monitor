// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
#[cfg(any(windows, target_os = "macos"))]
mod apple_mobile;
mod device_display;
mod entry;
mod history;
mod host;
#[cfg(any(windows, target_os = "macos"))]
mod icon;
mod keyboard;
#[cfg(target_os = "macos")]
mod menubar;
mod model;
mod service;
mod startup;
mod swap;
#[cfg(windows)]
mod taskbar;
#[cfg(windows)]
mod tooltip;
mod update;
#[cfg(test)]
#[path = "../version_format.rs"]
mod version_format;
mod view;
use battery_protocol::hid::diag::{self, DiagOptions, MAX_LISTEN_MS};

/// `--diag` 命令行解析结果。
#[derive(Debug, PartialEq, Eq)]
enum DiagCommand {
    Help,
    Run {
        options: DiagOptions,
        out_path: Option<String>,
    },
}

/// 诊断命令的简明用法说明。
#[cfg(not(target_os = "macos"))]
const DIAG_USAGE: &str = "\
Usage: WirelessDeviceBatteryMonitor.exe --diag <VID:PID> [--probe] [--compat] [--listen <ms>] [--out <file>]
  <VID:PID>      Target USB/HID VID and PID in hex, e.g. 0c45:fdfd
  --probe        Run audited read-only driver sampling and print raw TX/RX hex frames
  --compat       Use Compatible mode with --probe (default: Normal)
  --listen <ms>  Passively listen on vendor usage pages (0xFF00+) up to 5000 ms (no writes)
  --out <file>   Write redacted UTF-8 report to file instead of stdout
Tip (PowerShell): pipe to '| Out-Host' or '| Set-Clipboard', or pass '--out diag.txt'.";

#[cfg(target_os = "macos")]
const DIAG_USAGE: &str = "\
Usage: WirelessDeviceBatteryMonitor --diag <VID:PID> [--probe] [--compat] [--listen <ms>] [--out <file>]
  <VID:PID>      Target USB/HID VID and PID in hex, e.g. 0c45:fdfd
  --probe        Run audited read-only driver sampling and print raw TX/RX hex frames
  --compat       Use Compatible mode with --probe (default: Normal)
  --listen <ms>  Passively listen on vendor usage pages (0xFF00+) up to 5000 ms (no writes)
  --out <file>   Write redacted UTF-8 report to file instead of stdout
Tip: pipe to '| pbcopy', or pass '--out diag.txt'.";

/// 解析 `--diag` 子命令参数，校验目标 VID:PID 与被动监听上限。
fn parse_diag_args(args: &[String]) -> Result<DiagCommand, String> {
    if args.is_empty() || matches!(args[0].as_str(), "--help" | "-h") {
        return Ok(DiagCommand::Help);
    }
    let (vid, pid) = diag::parse_vid_pid(&args[0])?;
    let mut probe = false;
    let mut mode = battery_protocol::EngineMode::Normal;
    let mut listen_ms = 0u64;
    let mut out_path = None;

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--help" | "-h" => return Ok(DiagCommand::Help),
            "--probe" => probe = true,
            "--compat" => mode = battery_protocol::EngineMode::Compatible,
            "--listen" => {
                i += 1;
                let raw = args
                    .get(i)
                    .ok_or_else(|| "Missing duration after --listen".to_owned())?;
                listen_ms = raw
                    .parse::<u64>()
                    .map_err(|_| format!("Invalid --listen duration '{raw}'"))?;
                if listen_ms > MAX_LISTEN_MS {
                    return Err(format!(
                        "--listen duration ({listen_ms}) exceeds maximum {MAX_LISTEN_MS} ms"
                    ));
                }
            }
            "--out" => {
                i += 1;
                let path = args
                    .get(i)
                    .filter(|p| !p.trim().is_empty())
                    .ok_or_else(|| "Missing file path after --out".to_owned())?;
                out_path = Some(path.clone());
            }
            other => return Err(format!("Unknown --diag option '{other}'")),
        }
        i += 1;
    }
    Ok(DiagCommand::Run {
        options: DiagOptions {
            vid,
            pid,
            probe,
            mode,
            listen_ms,
        },
        out_path,
    })
}

/// 执行 `--diag` 命令：直接走命令行输出或写文件，不弹出 GUI 报错框。
fn run_diag_cli(args: &[String]) -> Result<(), String> {
    match parse_diag_args(args)? {
        DiagCommand::Help => {
            println!("{DIAG_USAGE}");
            Ok(())
        }
        DiagCommand::Run { options, out_path } => {
            let report = diag::run(&options)?;
            if let Some(path) = out_path {
                std::fs::write(&path, report)
                    .map_err(|e| format!("Failed to write diagnostic report: {e}"))?;
            } else {
                print!("{report}");
            }
            Ok(())
        }
    }
}

fn main() {
    let args = std::env::args().skip(1).collect::<Vec<_>>();
    if args.first().is_some_and(|s| s == "--diag") {
        if let Err(err) = run_diag_cli(&args[1..]) {
            eprintln!("Diagnostic error: {err}\n{DIAG_USAGE}");
            std::process::exit(1);
        }
        return;
    }
    let res = match args.as_slice() {
        [s] if s == "--version" => {
            println!("{}", env!("APP_VERSION"));
            Ok(())
        }
        [s] if s == "--gpui-update-worker" => swap::helper().map_err(host::AppError::UpdateWorker),
        [s] if s == "--gpui-health-start" => host::run(false),
        [s] if s == "--gui-child" => {
            view::run(true, model::Mode::Flyout);
            Ok(())
        }
        [s] if s == "--preview" => {
            view::run(false, model::Mode::Flyout);
            Ok(())
        }
        [s] if s == "--smoke-test" => {
            let svc = service::Service::start(model::Prefs::default(), true, || {});
            if svc.state.lock().unwrap().rows.len() == 2 {
                Ok(())
            } else {
                Err(host::AppError::SmokeTest)
            }
        }
        [s, m] if s == "--smoke-test" && m == "compat" => {
            let prefs = model::Prefs {
                engine_mode: battery_protocol::EngineMode::Compatible,
                ..Default::default()
            };
            if service::Service::smoke_test_compatible(prefs) {
                Ok(())
            } else {
                Err(host::AppError::SmokeTest)
            }
        }
        [s] if s == "--demo-tray" || s == "--exercise-tray" => host::run(true),
        [] => host::run(false),
        _ => Err(host::AppError::UnknownOption),
    };
    if let Err(e) = res {
        host::report(e);
        std::process::exit(1)
    }
}

#[cfg(test)]
mod diag_cli_tests {
    use super::*;

    fn vec_s(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| (*s).to_owned()).collect()
    }

    #[test]
    fn parse_diag_args_supports_help_and_full_flags() {
        assert_eq!(parse_diag_args(&[]).unwrap(), DiagCommand::Help);
        assert_eq!(
            parse_diag_args(&vec_s(&["--help"])).unwrap(),
            DiagCommand::Help
        );
        assert_eq!(
            parse_diag_args(&vec_s(&[
                "0c45:fdfd",
                "--probe",
                "--compat",
                "--listen",
                "1500",
                "--out",
                "diag.txt",
            ]))
            .unwrap(),
            DiagCommand::Run {
                options: DiagOptions {
                    vid: 0x0c45,
                    pid: 0xfdfd,
                    probe: true,
                    mode: battery_protocol::EngineMode::Compatible,
                    listen_ms: 1500,
                },
                out_path: Some("diag.txt".to_owned()),
            }
        );
    }

    #[test]
    fn parse_diag_args_rejects_invalid_flags_and_bounds() {
        assert!(parse_diag_args(&vec_s(&["0c45:fdfd", "--listen", "5001"])).is_err());
        assert!(parse_diag_args(&vec_s(&["0c45:fdfd", "--listen"])).is_err());
        assert!(parse_diag_args(&vec_s(&["0c45:fdfd", "--out"])).is_err());
        assert!(parse_diag_args(&vec_s(&["0c45:fdfd", "--send", "2001"])).is_err());
    }
}
