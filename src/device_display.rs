// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

//! Pure presentation decisions shared by native UI surfaces.
use crate::view::strings::{Locale, label};
use battery_protocol::{
    BatteryCapability, ConnectionKind, Descriptor, DeviceCategory, EngineMode, GenericName, Kind,
    engine::NamingPolicy,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum DeviceIcon {
    Mouse,
    Keyboard,
    Headset,
    Gamepad,
    Bluetooth,
    Receiver24g,
}

impl DeviceIcon {
    /// 软件内置的全部 6 个设备图标（按展示顺序排列）。
    pub const ALL: [Self; 6] = [
        Self::Mouse,
        Self::Keyboard,
        Self::Headset,
        Self::Gamepad,
        Self::Bluetooth,
        Self::Receiver24g,
    ];

    /// 返回对应 GPUI 矢量图标资源的路径键。
    pub fn asset_name(self) -> &'static str {
        match self {
            Self::Mouse => "mouse",
            Self::Keyboard => "keyboard",
            Self::Headset => "headset",
            Self::Gamepad => "gamepad",
            Self::Bluetooth => "bluetooth",
            Self::Receiver24g => "receiver24g",
        }
    }
}

/// 解析用户输入的 RGB 颜色字符串。
/// 留空返回 `Ok(None)` 表示恢复默认颜色；支持 `#RRGGBB` / `RRGGBB` 或 `R, G, B` / `R G B` / `rgb(R, G, B)`。
pub fn parse_rgb_color(input: &str) -> Result<Option<u32>, ()> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }
    let hex_body = trimmed.strip_prefix('#').unwrap_or(trimmed);
    if hex_body.len() == 6 && hex_body.bytes().all(|b| b.is_ascii_hexdigit()) {
        return u32::from_str_radix(hex_body, 16).map(Some).map_err(|_| ());
    }
    if trimmed.starts_with('#') {
        return Err(());
    }
    let inner = trimmed
        .strip_prefix("rgb(")
        .or_else(|| trimmed.strip_prefix("RGB("))
        .or_else(|| trimmed.strip_prefix("Rgb("))
        .and_then(|rest| rest.strip_suffix(')'))
        .unwrap_or(trimmed);
    let mut channels = inner
        .split(|c: char| c == ',' || c == '，' || c.is_whitespace())
        .filter(|part| !part.is_empty());
    let (Some(r), Some(g), Some(b), None) = (
        channels.next(),
        channels.next(),
        channels.next(),
        channels.next(),
    ) else {
        return Err(());
    };
    let r = r.parse::<u8>().map_err(|_| ())?;
    let g = g.parse::<u8>().map_err(|_| ())?;
    let b = b.parse::<u8>().map_err(|_| ())?;
    Ok(Some(((r as u32) << 16) | ((g as u32) << 8) | (b as u32)))
}

/// 将 24-bit RGB 颜色格式化为 `#RRGGBB`。
pub fn format_rgb_color(rgb: u32) -> String {
    format!("#{:06X}", rgb & 0x00ff_ffff)
}

pub fn is_hyperx(device: &Descriptor, source: Option<battery_protocol::Source>) -> bool {
    source == Some(battery_protocol::Source::HyperX)
        || device.identity.as_ref().is_some_and(|identity| {
            identity.model_source == Some(battery_protocol::ModelSource::CatalogRule)
                && identity.model_key.as_deref().is_some_and(|key| {
                    key.starts_with("legacy:03f0:") || key.starts_with("legacy:0951:")
                })
        })
}

/// 根据有效采样来源或已确认目录身份判定 Turtle Beach 品牌徽章，
/// 不仅凭厂商字符串或未确认 VID 推断。
pub fn is_turtle_beach(device: &Descriptor, source: Option<battery_protocol::Source>) -> bool {
    source == Some(battery_protocol::Source::TurtleBeach)
        || device.identity.as_ref().is_some_and(|identity| {
            identity.model_source == Some(battery_protocol::ModelSource::CatalogRule)
                && identity
                    .model_key
                    .as_deref()
                    .is_some_and(|key| key.starts_with("legacy:10f5:"))
        })
}

/// 仅凭已确认 `scyrox:` 模型、Scyrox 2.4G 接收器或 `395A` 端点 Scyrox 采样显示 Scyrox 徽章，
/// 严禁从共享 VID（`3554` / `2FE3`）或未确认产品字符串推断品牌。
pub fn is_scyrox(device: &Descriptor, source: Option<battery_protocol::Source>) -> bool {
    let confirmed_model = device.identity.as_ref().is_some_and(|identity| {
        matches!(
            identity.model_source,
            Some(
                battery_protocol::ModelSource::CatalogRule
                    | battery_protocol::ModelSource::ProtocolIdentity
            )
        ) && identity
            .model_key
            .as_deref()
            .is_some_and(|key| key.starts_with("scyrox:"))
    });
    let scyrox_receiver = matches!(
        &device.generic_name,
        Some(GenericName::Receiver24g {
            brand: Some(brand),
            ..
        }) if brand == "Scyrox"
    );
    let own_vid_sample =
        source == Some(battery_protocol::Source::Scyrox) && device.id.starts_with("hid:395a:");
    confirmed_model || scyrox_receiver || own_vid_sample
}

pub fn is_lamzu(device: &Descriptor) -> bool {
    let catalog_model = device.identity.as_ref().is_some_and(|identity| {
        identity.model_source == Some(battery_protocol::ModelSource::CatalogRule)
            && identity
                .model_key
                .as_deref()
                .is_some_and(|key| key.starts_with("lamzu:"))
    });
    catalog_model
        || matches!(
            &device.generic_name,
            Some(GenericName::Receiver24g { brand: Some(brand), .. }) if brand == "LAMZU"
        )
}

/// FA60 是共享接收器，只有电量帧确认 Fury 后才能显示品牌。
pub fn is_ardor(device: &Descriptor) -> bool {
    use battery_protocol::ModelSource;
    device.identity.as_ref().is_some_and(|identity| {
        matches!(
            identity.model_source,
            Some(ModelSource::CatalogRule | ModelSource::ProtocolIdentity)
        ) && identity
            .model_key
            .as_deref()
            .is_some_and(|key| key.starts_with("ardor:"))
    })
}

/// 计算主面板电量进度条宽度比例（0.0..=1.0），避免原样透传超过 100 的原始电量字节时撑破卡片。
pub fn battery_meter_fraction(show_percent: bool, pct: u8) -> f32 {
    if show_percent {
        f32::from(pct.min(100)) / 100.
    } else {
        0.
    }
}

/// 默认沿用标准设备图标策略；兼容模式请使用 `device_icon_in_mode`。
#[cfg(test)]
pub fn device_icon(device: &Descriptor) -> Option<DeviceIcon> {
    device_icon_with_policy(device, NamingPolicy::Standard)
}

/// 普通模式保持原有接收器图标，兼容模式优先显示通用设备品类。
pub fn device_icon_in_mode(device: &Descriptor, mode: EngineMode) -> Option<DeviceIcon> {
    device_icon_with_policy(device, mode.naming_policy())
}

fn device_icon_with_policy(device: &Descriptor, policy: NamingPolicy) -> Option<DeviceIcon> {
    let Some(identity) = &device.identity else {
        return Some(match device.kind {
            Kind::Mouse => DeviceIcon::Mouse,
            Kind::Keyboard => DeviceIcon::Keyboard,
            Kind::Bluetooth => DeviceIcon::Bluetooth,
            Kind::Audio => DeviceIcon::Headset,
            Kind::Gamepad => DeviceIcon::Gamepad,
        });
    };
    if identity.battery == BatteryCapability::Absent {
        return None;
    }
    if (identity.model_key.is_some()
        || (policy == NamingPolicy::Compatible
            && matches!(
                device.generic_name,
                Some(GenericName::UnknownDevice | GenericName::Receiver24g { brand: None, .. })
            )))
        && let Some(icon) = category_icon(identity.category)
    {
        return Some(icon);
    }
    match identity.connection {
        ConnectionKind::Rf24 => Some(DeviceIcon::Receiver24g),
        ConnectionKind::Bluetooth => {
            Some(category_icon(identity.category).unwrap_or(DeviceIcon::Bluetooth))
        }
        ConnectionKind::Usb | ConnectionKind::Unknown => category_icon(identity.category),
    }
}

fn category_icon(category: DeviceCategory) -> Option<DeviceIcon> {
    match category {
        DeviceCategory::Mouse => Some(DeviceIcon::Mouse),
        DeviceCategory::Keyboard => Some(DeviceIcon::Keyboard),
        DeviceCategory::Headset => Some(DeviceIcon::Headset),
        DeviceCategory::Gamepad => Some(DeviceIcon::Gamepad),
        DeviceCategory::Unknown => None,
    }
}

/// Describe the selected transport, independently of charging state.
pub fn connection_label(device: &Descriptor, locale: Locale) -> Option<&'static str> {
    let key = match device.identity.as_ref()?.connection {
        ConnectionKind::Usb => "device.connection.usb",
        ConnectionKind::Rf24 => "device.connection.rf24",
        ConnectionKind::Bluetooth => "device.connection.bluetooth",
        ConnectionKind::Unknown => return None,
    };
    Some(label(locale, key))
}

/// Localize only a generic name explicitly marked by the identity resolver.
/// Exact model names, system-provided names, and user aliases remain unchanged.
pub fn display_name(device: &Descriptor, locale: Locale) -> String {
    match &device.generic_name {
        None => match device.id.as_str() {
            "demo:mouse" => label(locale, "demo.mouse").into(),
            "demo:keyboard" => label(locale, "demo.keyboard").into(),
            _ => device.name.clone(),
        },
        Some(generic) => generic_display_name(
            generic,
            device.identity.as_ref().map(|i| (i.connection, i.category)),
            locale,
        ),
    }
}

pub fn generic_display_name(
    generic: &GenericName,
    identity: Option<(ConnectionKind, DeviceCategory)>,
    locale: Locale,
) -> String {
    match generic {
        GenericName::UnknownDevice => unknown_device_name(identity, locale),
        GenericName::Receiver24g { brand, channel } => {
            receiver_name(locale, brand.as_deref(), *channel)
        }
    }
}

fn unknown_device_name(
    identity: Option<(ConnectionKind, DeviceCategory)>,
    locale: Locale,
) -> String {
    let Some((connection, category)) = identity else {
        return label(locale, "display.device.unknown").into();
    };
    match connection {
        ConnectionKind::Rf24 => receiver_name(locale, None, Some(category)),
        ConnectionKind::Bluetooth => category_icon(category).map_or_else(
            || label(locale, "display.device.bluetooth").into(),
            |icon| icon_accessible_name(locale, icon).into(),
        ),
        ConnectionKind::Usb | ConnectionKind::Unknown => category_icon(category).map_or_else(
            || label(locale, "display.device.unknown").into(),
            |icon| icon_accessible_name(locale, icon).into(),
        ),
    }
}

fn receiver_name(locale: Locale, brand: Option<&str>, channel: Option<DeviceCategory>) -> String {
    let receiver = label(locale, "display.device.receiver24g");
    let mut name = brand.map_or_else(|| receiver.into(), |brand| format!("{brand} {receiver}"));
    let channel = match channel {
        Some(DeviceCategory::Mouse) => Some(label(locale, "display.channel.mouse")),
        Some(DeviceCategory::Keyboard) => Some(label(locale, "display.channel.keyboard")),
        Some(DeviceCategory::Headset | DeviceCategory::Gamepad | DeviceCategory::Unknown)
        | None => None,
    };
    if let Some(channel) = channel {
        name.push_str(" (");
        name.push_str(channel);
        name.push(')');
    }
    name
}

pub fn icon_accessible_name(locale: Locale, icon: DeviceIcon) -> &'static str {
    match icon {
        DeviceIcon::Mouse => label(locale, "display.device.mouse"),
        DeviceIcon::Keyboard => label(locale, "display.device.keyboard"),
        DeviceIcon::Headset => label(locale, "display.device.headset"),
        DeviceIcon::Gamepad => label(locale, "device.gamepad"),
        DeviceIcon::Bluetooth => label(locale, "display.device.bluetooth"),
        DeviceIcon::Receiver24g => label(locale, "display.device.receiver24g"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use battery_protocol::{DeviceIdentity, ModelSource};

    #[test]
    fn recognition_modes_keep_exact_names_icons_and_badges() {
        let cases = [
            (
                "Logitech G Pro X Superlight",
                "legacy:046d:c547",
                DeviceCategory::Mouse,
                DeviceIcon::Mouse,
                (false, false, false),
            ),
            (
                "Razer Viper V3 Pro",
                "legacy:1532:00c0",
                DeviceCategory::Mouse,
                DeviceIcon::Mouse,
                (false, false, false),
            ),
            (
                "ROG Harpe Ace",
                "legacy:0b05:1ac6",
                DeviceCategory::Mouse,
                DeviceIcon::Mouse,
                (false, false, false),
            ),
            (
                "ROG Azoth X Wireless",
                "legacy:0b05:1c25",
                DeviceCategory::Keyboard,
                DeviceIcon::Keyboard,
                (false, false, false),
            ),
            (
                "HyperX Cloud II",
                "legacy:03f0:06be",
                DeviceCategory::Headset,
                DeviceIcon::Headset,
                (true, false, false),
            ),
            (
                "Turtle Beach Stealth",
                "legacy:10f5:2256",
                DeviceCategory::Headset,
                DeviceIcon::Headset,
                (false, true, false),
            ),
            (
                "Scyrox V8S",
                "scyrox:395a:000d",
                DeviceCategory::Mouse,
                DeviceIcon::Mouse,
                (false, false, true),
            ),
            (
                "AULA F87 Pro V2",
                "aula_f87_pro_v2_z",
                DeviceCategory::Keyboard,
                DeviceIcon::Keyboard,
                (false, false, false),
            ),
        ];
        for (name, key, category, icon, badges) in cases {
            let mut d = descriptor(
                category,
                ConnectionKind::Rf24,
                BatteryCapability::Present,
                Some(key),
            );
            d.name = name.into();
            for mode in [EngineMode::Normal, EngineMode::Compatible] {
                assert_eq!(display_name(&d, Locale::Zh), name);
                assert_eq!(device_icon_in_mode(&d, mode), Some(icon));
                assert_eq!(
                    (
                        is_hyperx(&d, None),
                        is_turtle_beach(&d, None),
                        is_scyrox(&d, None)
                    ),
                    badges
                );
            }
        }

        let mut d = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            None,
        );
        d.generic_name = Some(GenericName::Receiver24g {
            brand: None,
            channel: None,
        });
        assert_eq!(
            device_icon_in_mode(&d, EngineMode::Normal),
            Some(DeviceIcon::Receiver24g)
        );
        assert_eq!(
            device_icon_in_mode(&d, EngineMode::Compatible),
            Some(DeviceIcon::Mouse)
        );
        d.identity.as_mut().unwrap().category = DeviceCategory::Unknown;
        assert_eq!(
            device_icon_in_mode(&d, EngineMode::Compatible),
            Some(DeviceIcon::Receiver24g)
        );
    }

    #[test]
    fn hyperx_badge_uses_confirmed_model_before_first_sample_not_vendor_alone() {
        let mut device = descriptor(
            DeviceCategory::Headset,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            Some("legacy:03f0:06be"),
        );
        assert!(is_hyperx(&device, None));
        device.id = "hid:03f0:unknown".into();
        device.identity.as_mut().unwrap().model_key = None;
        assert!(!is_hyperx(&device, None));
        assert!(is_hyperx(&device, Some(battery_protocol::Source::HyperX)));
        let identity = device.identity.as_mut().unwrap();
        identity.model_key = Some("legacy:0951:1718".into());
        identity.model_source = Some(ModelSource::ProductString);
        assert!(!is_hyperx(&device, None));
        device.identity.as_mut().unwrap().model_source = Some(ModelSource::CatalogRule);
        assert!(is_hyperx(&device, None));
    }

    #[test]
    fn turtle_beach_badge_uses_confirmed_model_before_first_sample_not_vendor_alone() {
        let mut device = descriptor(
            DeviceCategory::Headset,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            Some("legacy:10f5:2256"),
        );
        assert!(is_turtle_beach(&device, None));
        device.id = "hid:10f5:unknown".into();
        device.identity.as_mut().unwrap().model_key = None;
        assert!(!is_turtle_beach(&device, None));
        assert!(is_turtle_beach(
            &device,
            Some(battery_protocol::Source::TurtleBeach)
        ));
        let identity = device.identity.as_mut().unwrap();
        identity.model_key = Some("legacy:10f5:2256".into());
        identity.model_source = Some(ModelSource::ProductString);
        assert!(!is_turtle_beach(&device, None));
        device.identity.as_mut().unwrap().model_source = Some(ModelSource::CatalogRule);
        assert!(is_turtle_beach(&device, None));
    }

    #[test]
    fn scyrox_badge_requires_confirmed_identity_or_scyrox_vid_not_shared_vendor_alone() {
        let mut receiver = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            None,
        );
        receiver.id = "hid:395a:0002:Mouse:test".into();
        assert!(!is_scyrox(&receiver, None));
        receiver.generic_name = Some(GenericName::Receiver24g {
            brand: Some("Scyrox".into()),
            channel: Some(DeviceCategory::Mouse),
        });
        assert!(is_scyrox(&receiver, None));

        let mut wired_395a = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Usb,
            BatteryCapability::Present,
            Some("scyrox:395a:000d"),
        );
        wired_395a.id = "hid:395a:000d:Mouse:test".into();
        assert!(is_scyrox(&wired_395a, None));

        // 仅有 395A:000F + Source::Scyrox 也属于 Scyrox 自有 VID。
        wired_395a.id = "hid:395a:000f:Mouse:test".into();
        wired_395a.identity.as_mut().unwrap().model_key = None;
        assert!(!is_scyrox(&wired_395a, None));
        assert!(is_scyrox(
            &wired_395a,
            Some(battery_protocol::Source::Scyrox)
        ));

        // ProductString 单靠字符串或共享 VID (3554 / 2FE3) 不得误判为 Scyrox。
        let mut shared = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Usb,
            BatteryCapability::Present,
            Some("scyrox:395a:000d"),
        );
        shared.identity.as_mut().unwrap().model_source = Some(ModelSource::ProductString);
        assert!(!is_scyrox(&shared, None));
        shared.identity.as_mut().unwrap().model_source = Some(ModelSource::ProtocolIdentity);
        assert!(is_scyrox(&shared, None));

        for shared_id in ["hid:3554:f5f4:Mouse:test", "hid:2fe3:0007:Mouse:test"] {
            let mut d = descriptor(
                DeviceCategory::Mouse,
                ConnectionKind::Rf24,
                BatteryCapability::Present,
                None,
            );
            d.id = shared_id.into();
            assert!(!is_scyrox(&d, Some(battery_protocol::Source::Scyrox)));
        }
    }

    #[test]
    fn lamzu_badge_is_available_before_first_sample_and_excludes_probed_mice() {
        let mut d = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Usb,
            BatteryCapability::Present,
            Some("lamzu:373e:001c"),
        );
        d.id = "hid:373e:001c:Mouse:usb".into();
        assert!(is_lamzu(&d));

        d = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            None,
        );
        d.id = "hid:37b0:0048:Mouse:receiver".into();
        d.generic_name = Some(GenericName::Receiver24g {
            brand: Some("LAMZU".into()),
            channel: Some(DeviceCategory::Mouse),
        });
        assert!(is_lamzu(&d));

        for vid in ["373e", "37b0"] {
            d.id = format!("hid:{vid}:ee09:Mouse:probed");
            d.generic_name = Some(GenericName::Receiver24g {
                brand: None,
                channel: Some(DeviceCategory::Mouse),
            });
            assert!(!is_lamzu(&d));
            assert_eq!(
                device_icon_in_mode(&d, EngineMode::Compatible),
                Some(DeviceIcon::Mouse)
            );
        }
    }

    fn descriptor(
        category: DeviceCategory,
        connection: ConnectionKind,
        battery: BatteryCapability,
        model_key: Option<&str>,
    ) -> Descriptor {
        Descriptor {
            id: "device".into(),
            name: "System name".into(),
            kind: Kind::Mouse,
            legacy_ids: vec![],
            identity: Some(DeviceIdentity {
                model_key: model_key.map(str::to_owned),
                category,
                connection,
                battery,
                model_source: model_key.map(|_| ModelSource::CatalogRule),
            }),
            generic_name: None,
        }
    }

    #[test]
    fn icons_follow_identity_before_legacy_kind() {
        assert_eq!(
            device_icon(&descriptor(
                DeviceCategory::Keyboard,
                ConnectionKind::Usb,
                BatteryCapability::Unknown,
                Some("known-keyboard"),
            )),
            Some(DeviceIcon::Keyboard)
        );
        assert_eq!(
            device_icon(&descriptor(
                DeviceCategory::Unknown,
                ConnectionKind::Rf24,
                BatteryCapability::Present,
                None,
            )),
            Some(DeviceIcon::Receiver24g)
        );
        assert_eq!(
            device_icon(&descriptor(
                DeviceCategory::Headset,
                ConnectionKind::Bluetooth,
                BatteryCapability::Present,
                None,
            )),
            Some(DeviceIcon::Headset)
        );
        assert_eq!(
            device_icon(&descriptor(
                DeviceCategory::Unknown,
                ConnectionKind::Bluetooth,
                BatteryCapability::Present,
                None,
            )),
            Some(DeviceIcon::Bluetooth)
        );
        assert_eq!(
            device_icon(&descriptor(
                DeviceCategory::Mouse,
                ConnectionKind::Usb,
                BatteryCapability::Absent,
                None,
            )),
            None
        );
        let mut legacy_audio = descriptor(
            DeviceCategory::Unknown,
            ConnectionKind::Unknown,
            BatteryCapability::Unknown,
            None,
        );
        legacy_audio.identity = None;
        legacy_audio.kind = Kind::Audio;
        assert_eq!(device_icon(&legacy_audio), Some(DeviceIcon::Headset));
        assert_eq!(
            device_icon(&descriptor(
                DeviceCategory::Unknown,
                ConnectionKind::Unknown,
                BatteryCapability::Unknown,
                None,
            )),
            None
        );
    }

    #[test]
    fn only_explicit_generic_names_are_localized() {
        let mut device = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Usb,
            BatteryCapability::Present,
            None,
        );
        assert_eq!(display_name(&device, Locale::Zh), "System name");
        device.generic_name = Some(GenericName::UnknownDevice);
        assert_eq!(display_name(&device, Locale::Zh), "鼠标");
        assert_eq!(display_name(&device, Locale::En), "Mouse");
        assert_eq!(display_name(&device, Locale::Ru), "Мышь");
        device.identity.as_mut().unwrap().connection = ConnectionKind::Rf24;
        assert_eq!(
            display_name(&device, Locale::En),
            "2.4G receiver (Mouse channel)"
        );
        device.generic_name = Some(GenericName::Receiver24g {
            brand: Some("MCHOSE".into()),
            channel: Some(DeviceCategory::Keyboard),
        });
        assert_eq!(
            display_name(&device, Locale::En),
            "MCHOSE 2.4G receiver (Keyboard channel)"
        );
        assert_eq!(
            display_name(&device, Locale::Ru),
            "MCHOSE Приёмник 2,4 ГГц (Канал клавиатуры)"
        );
    }

    #[test]
    fn connection_labels_follow_transport_and_leave_unknown_unlabelled() {
        for (connection, expected) in [
            (ConnectionKind::Usb, Some("USB 有线")),
            (ConnectionKind::Rf24, Some("2.4 GHz 无线")),
            (ConnectionKind::Bluetooth, Some("蓝牙")),
            (ConnectionKind::Unknown, None),
        ] {
            let device = descriptor(
                DeviceCategory::Mouse,
                connection,
                BatteryCapability::Present,
                None,
            );
            assert_eq!(connection_label(&device, Locale::Zh), expected);
            if expected.is_some() {
                for locale in [Locale::En, Locale::Ru] {
                    assert!(connection_label(&device, locale).is_some());
                }
            }
        }
    }

    #[test]
    fn rgb_color_parsing_and_formatting_cover_valid_and_invalid_inputs() {
        assert_eq!(parse_rgb_color(""), Ok(None));
        assert_eq!(parse_rgb_color("   "), Ok(None));
        assert_eq!(parse_rgb_color("#3b82f6"), Ok(Some(0x3b82f6)));
        assert_eq!(parse_rgb_color("00FF7F"), Ok(Some(0x00ff7f)));
        assert_eq!(parse_rgb_color("59, 130, 246"), Ok(Some(0x3b82f6)));
        assert_eq!(parse_rgb_color("59，130，246"), Ok(Some(0x3b82f6)));
        assert_eq!(parse_rgb_color("59 130 246"), Ok(Some(0x3b82f6)));
        assert_eq!(parse_rgb_color("rgb(255, 0, 128)"), Ok(Some(0xff0080)));
        assert_eq!(parse_rgb_color("RGB(0, 0, 0)"), Ok(Some(0x000000)));
        assert_eq!(format_rgb_color(0x3b82f6), "#3B82F6");
        assert_eq!(format_rgb_color(0xff123456), "#123456");

        for bad in [
            "#fff",
            "fff",
            "#12345g",
            "256, 0, 0",
            "-1, 0, 0",
            "10, 20",
            "10, 20, 30, 40",
            "not-a-color",
        ] {
            assert!(parse_rgb_color(bad).is_err(), "expected error for {bad:?}");
        }
    }

    #[test]
    fn ardor_badge_matches_confirmed_models_without_generalizing_shared_vid() {
        let mut rukh = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            Some("ardor:3554:f53e"),
        );
        rukh.id = "hid:3554:f53e:Mouse:container:1".into();
        assert!(is_ardor(&rukh));

        let mut fury = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            None,
        );
        fury.id = "hid:1d57:fa60:Mouse:container:2".into();
        assert!(!is_ardor(&fury));
        fury.identity.as_mut().unwrap().model_source = Some(ModelSource::ProtocolIdentity);
        fury.identity.as_mut().unwrap().model_key = Some("inphic_in6se".into());
        assert!(!is_ardor(&fury));
        fury.identity.as_mut().unwrap().model_key = Some("ardor:fury".into());
        assert!(is_ardor(&fury));

        let mut shared_vid = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Rf24,
            BatteryCapability::Present,
            None,
        );
        shared_vid.id = "hid:3554:f53f:Mouse:container:3".into();
        assert!(!is_ardor(&shared_vid));
        shared_vid.id = "hid:3554:f53c:Mouse:container:3".into();
        assert!(!is_ardor(&shared_vid));
        let mut wired = descriptor(
            DeviceCategory::Mouse,
            ConnectionKind::Usb,
            BatteryCapability::Present,
            Some("compx:3554:f59a"),
        );
        wired.id = "hid:3554:f59a:Mouse:container:4".into();
        assert!(!is_ardor(&wired));
    }

    #[test]
    fn battery_meter_fraction_clamps_raw_values_above_100() {
        assert_eq!(battery_meter_fraction(false, 80), 0.0);
        assert_eq!(battery_meter_fraction(true, 0), 0.0);
        assert_eq!(battery_meter_fraction(true, 75), 0.75);
        assert_eq!(battery_meter_fraction(true, 100), 1.0);
        assert_eq!(battery_meter_fraction(true, 101), 1.0);
        assert_eq!(battery_meter_fraction(true, 255), 1.0);
    }
}
