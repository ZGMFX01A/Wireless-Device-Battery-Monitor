// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#![cfg(target_os = "macos")]

use crate::{
    device_display::DeviceIcon,
    model::{Priority, State, Style, TaskbarLayout, Theme},
    view::{
        locale,
        skin::{BatteryTone, Skin, earbud_text},
        strings::{Locale, label},
    },
};
use async_channel::Sender;
use battery_protocol::{Charge, EarbudLevels, Kind};
use block2::RcBlock;
use objc2::{
    AnyThread, ClassType, DefinedClass, MainThreadMarker, MainThreadOnly, Message, define_class,
    msg_send,
    rc::{Retained, Weak},
    runtime::{AnyObject, Bool},
    sel,
};
use objc2_app_kit::{
    NSAppearance, NSApplication, NSAttributedStringNSStringDrawing, NSBackingStoreType,
    NSBezierPath, NSBitmapFormat, NSBitmapImageRep, NSColor, NSDeviceRGBColorSpace, NSEvent,
    NSEventMask, NSEventType, NSFont, NSFontAttributeName, NSFontWeightBold, NSFontWeightMedium,
    NSFontWeightSemibold, NSForegroundColorAttributeName, NSImage, NSImageCacheMode,
    NSImageSymbolConfiguration, NSImageView, NSLineBreakMode, NSMenu, NSMenuItem,
    NSMutableParagraphStyle, NSParagraphStyleAttributeName, NSPopUpMenuWindowLevel, NSScreen,
    NSStatusBar, NSStatusBarButton, NSStatusItem, NSStringDrawing, NSTrackingArea,
    NSTrackingAreaOptions, NSVariableStatusItemLength, NSWindow, NSWindowCollectionBehavior,
    NSWindowStyleMask,
};
use objc2_core_foundation::{
    CFAbsoluteTimeGetCurrent, CFRetained, CFRunLoop, CFRunLoopTimer, kCFRunLoopDefaultMode,
};
use objc2_foundation::{
    NSArray, NSAttributedString, NSDictionary, NSObject, NSPoint, NSRect, NSSize, NSString,
};
use std::cell::{Cell, RefCell};

/// 菜单栏多设备模式下最多同时固定的在线设备数。
const MAX_MENUBAR_ITEMS: usize = 4;
/// macOS 菜单栏状态项画布高度（pt）。
const BAR_HEIGHT: f64 = 22.0;
/// 单设备模式托盘电池图标绘制尺寸（pt）。
const BATTERY_SIZE: f64 = 18.0;
/// 单行横排模式左侧设备图标宽度（pt）。
const DEVICE_WIDTH: f64 = 13.0;
/// 单行横排模式设备图标与电量数字之间的间距（pt）。
const ICON_GAP: f64 = 2.0;
/// 单行横排模式相邻设备之间的间距（pt）。
const ITEM_SPACING: f64 = 7.0;
/// 多设备条带左右内边距（pt）。
const STRIP_PADDING: f64 = 2.0;
/// 紧凑双行模式单台设备最小宽度（pt）。
const STACKED_MIN_WIDTH: f64 = 18.0;
/// 紧凑双行模式相邻设备之间的间距（pt）。
const STACKED_SPACING: f64 = 5.0;
/// 悬停卡片单行设备高度（pt），与 Windows 端 `tooltip.rs` 保持一致。
const TOOLTIP_ROW_HEIGHT: f64 = 31.0;
/// 含分耳明细的整行高度（pt）。
const TOOLTIP_EARBUD_ROW_HEIGHT: f64 = 48.0;
/// 分耳设备图标、名称及主电量的对齐高度（pt）。
const TOOLTIP_EARBUD_MAIN_HEIGHT: f64 = 26.0;
/// 分耳明细文字高度（pt）。
const TOOLTIP_EARBUD_DETAIL_HEIGHT: f64 = 18.0;
/// 悬停卡片超出上限时的汇总行高度（pt）。
const TOOLTIP_SUMMARY_HEIGHT: f64 = 24.0;
/// 悬停卡片左右内边距（pt）。
const TOOLTIP_INSET_X: f64 = 13.0;
/// 悬停卡片上下内边距（pt）。
const TOOLTIP_INSET_Y: f64 = 6.0;
/// 悬停卡片左侧设备图标尺寸（pt）。
const TOOLTIP_GLYPH_SIZE: f64 = 14.0;
/// 悬停卡片设备名称起始横坐标（pt）。
const TOOLTIP_LABEL_OFFSET: f64 = TOOLTIP_INSET_X + TOOLTIP_GLYPH_SIZE + 10.0;
/// 悬停卡片设备名称与电量数字之间的最小间距（pt）。
const TOOLTIP_VALUE_GAP: f64 = 10.0;
/// 悬停卡片圆角半径（pt），对应 Windows `CORNER_DIAMETER = 20`。
const TOOLTIP_CORNER_RADIUS: f64 = 10.0;
/// 悬停卡片最小与最大宽度（pt）。
const TOOLTIP_MIN_WIDTH: f64 = 160.0;
const TOOLTIP_MAX_WIDTH: f64 = 272.0;
/// 悬停卡片距离菜单栏按钮底边的垂直间距（pt）。
const TOOLTIP_GAP: f64 = 6.0;
/// 悬停卡片最多展示的设备行数，与 Windows 端一致。
const TOOLTIP_MAX_ROWS: usize = 10;
/// 鼠标悬停触发卡片展示的延迟时间（秒），与 Windows 端 450ms 一致。
const TOOLTIP_HOVER_DELAY_SECS: f64 = 0.45;
/// 悬停卡片展示后的光标离场轮询周期（秒），与 Windows 端 100ms 一致。
const TOOLTIP_POLL_INTERVAL_SECS: f64 = 0.10;
/// 悬停计时器空闲时的停泊间隔（秒）。
const TOOLTIP_PARKED_INTERVAL_SECS: f64 = 86_400.0;

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct MenuBarItem {
    pub icon: DeviceIcon,
    pub icon_color: Option<u32>,
    pub percent: Option<u8>,
    pub charging: bool,
}

/// 悬停卡片单行设备数据投影（与 Windows 端 `tooltip::Device` 字段语义一致）。
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct TooltipRow {
    pub name: String,
    pub icon: Option<DeviceIcon>,
    pub icon_color: Option<u32>,
    pub value: String,
    pub earbuds: Option<EarbudLevels>,
    pub has_charge: bool,
    pub tone: BatteryTone,
}

/// 悬停卡片整体内容投影（与 Windows 端 `tooltip::Content` 保持一致）。
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct TooltipContent {
    pub rows: Vec<TooltipRow>,
    pub theme: Theme,
    pub locale: Locale,
}

impl TooltipContent {
    pub(crate) fn of(state: &State) -> Self {
        let locale = locale(&state.prefs);
        Self {
            rows: state
                .rows
                .iter()
                .filter(|r| state.prefs.bound(&r.device))
                .map(|r| {
                    let online = r.error.is_none();
                    let battery = r.battery.filter(|_| online);
                    TooltipRow {
                        name: state
                            .row_name(r)
                            .chars()
                            .take(180)
                            .map(|c| if c.is_control() { ' ' } else { c })
                            .collect(),
                        icon: state.prefs.device_icon(&r.device),
                        icon_color: state.prefs.device_icon_color(&r.device),
                        value: if !online {
                            label(locale, "tray.offline").into()
                        } else {
                            battery
                                .and_then(|b| b.percentage())
                                .map_or_else(|| "—".into(), |p| format!("{p}%"))
                        },
                        earbuds: battery
                            .filter(|b| b.percentage_known)
                            .and_then(|b| b.earbuds),
                        has_charge: battery.is_some(),
                        tone: BatteryTone::for_reading(
                            battery.is_some(),
                            battery.is_some_and(|b| {
                                matches!(b.charge, Charge::Charging | Charge::Full)
                            }),
                            battery.and_then(|b| b.percentage()),
                        ),
                    }
                })
                .collect(),
            theme: state.prefs.theme.clone(),
            locale,
        }
    }
}

pub(crate) struct MenuBarPresentation {
    pub pinned_online: Vec<MenuBarItem>,
    pub primary_percent: Option<u8>,
    pub primary_charging: bool,
    #[cfg(test)]
    pub tooltip: String,
    pub tooltip_content: TooltipContent,
    pub menu_devices: Vec<String>,
    pub locale: Locale,
    pub style: Style,
    pub layout: TaskbarLayout,
    pub low_threshold: u8,
}

impl MenuBarPresentation {
    pub(crate) fn of(state: &State) -> Self {
        let pinned = |row: &crate::model::Row| state.prefs.taskbar_pinned(&row.device.id);
        let rows = || state.rows.iter().filter(|row| pinned(row));
        let selected = state.selected();
        let mut online: Vec<_> = rows()
            .filter(|row| state.prefs.bound(&row.device) && row.error.is_none())
            .filter_map(|row| Some((row, row.battery?)))
            .collect();
        online.sort_by_key(|(row, battery)| {
            let rank = match state.prefs.priority {
                Priority::Lowest => battery.percentage().unwrap_or(u8::MAX),
                Priority::Mouse => u8::from(row.device.kind != Kind::Mouse),
                Priority::Keyboard => u8::from(row.device.kind != Kind::Keyboard),
                Priority::Bluetooth => u8::from(row.device.kind != Kind::Bluetooth),
                Priority::Audio => u8::from(row.device.kind != Kind::Audio),
                Priority::Device(_) => 0,
            };
            (
                !selected.is_some_and(|selected| selected.device.id == row.device.id),
                rank,
            )
        });
        let pinned_online: Vec<_> = online
            .into_iter()
            .take(MAX_MENUBAR_ITEMS)
            .map(|(row, battery)| MenuBarItem {
                icon: state
                    .prefs
                    .device_icon(&row.device)
                    .unwrap_or(match row.device.kind {
                        Kind::Mouse => DeviceIcon::Mouse,
                        Kind::Keyboard => DeviceIcon::Keyboard,
                        Kind::Audio => DeviceIcon::Headset,
                        Kind::Gamepad => DeviceIcon::Gamepad,
                        Kind::Bluetooth => DeviceIcon::Bluetooth,
                    }),
                icon_color: state.prefs.device_icon_color(&row.device),
                percent: battery.percentage(),
                charging: battery.charge == Charge::Charging,
            })
            .collect();
        let primary = selected
            .filter(|row| pinned(row))
            .and_then(|row| row.battery)
            .map(|battery| (battery.percentage(), battery.charge == Charge::Charging))
            .or_else(|| {
                pinned_online
                    .first()
                    .map(|item| (item.percent, item.charging))
            });
        let (primary_percent, primary_charging) = primary.unwrap_or_default();
        let menu_devices: Vec<_> = rows()
            .map(|r| {
                let name = state.row_name(r);
                match r.battery.and_then(|b| b.percentage()) {
                    Some(pct) => format!("{name} · {pct}%"),
                    None => name,
                }
            })
            .collect();
        let locale = locale(&state.prefs);
        #[cfg(test)]
        let tooltip = if menu_devices.is_empty() {
            label(locale, "tray.menu.no_device").into()
        } else {
            menu_devices.join("\n")
        };
        let tooltip_content = TooltipContent::of(state);
        Self {
            pinned_online,
            primary_percent,
            primary_charging,
            #[cfg(test)]
            tooltip,
            tooltip_content,
            menu_devices,
            locale,
            style: state.prefs.style.clone(),
            layout: state.prefs.taskbar_layout.clone(),
            low_threshold: state.prefs.low,
        }
    }
}

fn draw_battery(percent: Option<u8>, charging: bool, style: &Style, dark: bool, rect: NSRect) {
    let Ok((rgba, size)) = crate::icon::decode_rgba(percent, charging, style, dark, 64) else {
        return;
    };
    let size = size as isize;
    // Passing null planes lets AppKit allocate and own the RGBA storage.
    let bitmap = unsafe {
        NSBitmapImageRep::initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bitmapFormat_bytesPerRow_bitsPerPixel(
            NSBitmapImageRep::alloc(),
            std::ptr::null_mut(),
            size,
            size,
            8,
            4,
            true,
            false,
            NSDeviceRGBColorSpace,
            NSBitmapFormat::AlphaNonpremultiplied,
            size * 4,
            32,
        )
    };
    if let Some(bitmap) = bitmap {
        let pixels = bitmap.bitmapData();
        if !pixels.is_null() {
            // The packed bitmap has exactly the dimensions and stride of the decoded RGBA.
            unsafe { std::ptr::copy_nonoverlapping(rgba.as_ptr(), pixels, rgba.len()) };
            bitmap.drawInRect(rect);
        }
    }
}

fn menu_bar_ink(dark: bool) -> Retained<NSColor> {
    if dark {
        NSColor::whiteColor()
    } else {
        NSColor::blackColor()
    }
}

fn rgb_color(rgb: u32) -> Retained<NSColor> {
    NSColor::colorWithSRGBRed_green_blue_alpha(
        f64::from((rgb >> 16) & 0xff) / 255.0,
        f64::from((rgb >> 8) & 0xff) / 255.0,
        f64::from(rgb & 0xff) / 255.0,
        1.0,
    )
}

/// 将内置设备图标映射为对应的 macOS SF Symbols 名称。
fn device_symbol_name(icon: DeviceIcon) -> &'static str {
    match icon {
        DeviceIcon::Mouse => "computermouse",
        DeviceIcon::Keyboard => "keyboard",
        DeviceIcon::Headset => "headphones",
        DeviceIcon::Gamepad => "gamecontroller",
        DeviceIcon::Bluetooth => "dot.radiowaves.left.and.right",
        DeviceIcon::Receiver24g => "antenna.radiowaves.left.and.right",
    }
}

fn draw_device_symbol(item: &MenuBarItem, dark: bool, bounds: NSRect, stacked: bool) {
    let Some(symbol) = NSImage::imageWithSystemSymbolName_accessibilityDescription(
        &NSString::from_str(device_symbol_name(item.icon)),
        None,
    ) else {
        return;
    };
    let color = item
        .icon_color
        .map_or_else(|| menu_bar_ink(dark), rgb_color);
    let (point_size, weight) = if stacked {
        (9.5, unsafe { NSFontWeightSemibold })
    } else {
        (12.0, unsafe { NSFontWeightMedium })
    };
    let size = NSImageSymbolConfiguration::configurationWithPointSize_weight(point_size, weight);
    let palette = NSImageSymbolConfiguration::configurationWithPaletteColors(&NSArray::from_slice(
        &[&*color; 3],
    ));
    let config = size.configurationByApplyingConfiguration(&palette);
    let Some(symbol) = symbol.imageWithSymbolConfiguration(&config) else {
        return;
    };
    let size = symbol.size();
    let mut scale = (bounds.size.width / size.width).min(1.0);
    if stacked {
        scale = scale.min(bounds.size.height / size.height);
    }
    let size = NSSize::new(size.width * scale, size.height * scale);
    let origin = NSPoint::new(
        bounds.origin.x + (bounds.size.width - size.width) / 2.0,
        bounds.origin.y + (bounds.size.height - size.height) / 2.0,
    );
    symbol.drawInRect(NSRect::new(origin, size));
}

/// 在悬停卡片左侧绘制固定尺寸的设备图标（沿用设备自定义配色或暗淡前景色）。
fn draw_tooltip_symbol(icon: DeviceIcon, color_rgb: u32, bounds: NSRect) {
    let Some(symbol) = NSImage::imageWithSystemSymbolName_accessibilityDescription(
        &NSString::from_str(device_symbol_name(icon)),
        None,
    ) else {
        return;
    };
    let color = rgb_color(color_rgb);
    let size = NSImageSymbolConfiguration::configurationWithPointSize_weight(12.5, unsafe {
        NSFontWeightMedium
    });
    let palette = NSImageSymbolConfiguration::configurationWithPaletteColors(&NSArray::from_slice(
        &[&*color; 3],
    ));
    let config = size.configurationByApplyingConfiguration(&palette);
    let Some(symbol) = symbol.imageWithSymbolConfiguration(&config) else {
        return;
    };
    let size = symbol.size();
    let scale = (bounds.size.width / size.width)
        .min(bounds.size.height / size.height)
        .min(1.0);
    let size = NSSize::new(size.width * scale, size.height * scale);
    let origin = NSPoint::new(
        bounds.origin.x + (bounds.size.width - size.width) / 2.0,
        bounds.origin.y + (bounds.size.height - size.height) / 2.0,
    );
    symbol.drawInRect(NSRect::new(origin, size));
}

/// 生成多设备菜单栏纯数字电量文本（不带 `%`，充电时前缀 `⚡`）。
fn battery_label(item: &MenuBarItem) -> String {
    match (item.charging, item.percent) {
        (true, Some(pct)) => format!("⚡{pct}"),
        (false, Some(pct)) => format!("{pct}"),
        (true, None) => "⚡".into(),
        (false, None) => "--".into(),
    }
}

/// 根据充放电与低电量阈值返回纯数字电量的前景色。
fn battery_label_color(item: &MenuBarItem, low_threshold: u8, dark: bool) -> Retained<NSColor> {
    if item.charging {
        rgb_color(if dark { 0x34d399 } else { 0x059669 })
    } else if low_threshold > 0 && item.percent.is_some_and(|pct| pct <= low_threshold) {
        rgb_color(if dark { 0xf87171 } else { 0xdc2626 })
    } else {
        menu_bar_ink(dark)
    }
}

/// 以指定字体与颜色在菜单栏画布的指定坐标绘制纯数字电量文本。
fn draw_battery_label(text: &NSString, font: &NSFont, color: &NSColor, origin: NSPoint) {
    // Each attribute value has the class required by its key.
    let label = unsafe {
        let attrs = NSDictionary::from_slices(
            &[NSFontAttributeName, NSForegroundColorAttributeName],
            &[font as &AnyObject, color as &AnyObject],
        );
        NSAttributedString::initWithString_attributes(
            NSAttributedString::alloc(),
            text,
            Some(&attrs),
        )
    };
    label.drawAtPoint(origin);
}

fn status_image(presentation: &MenuBarPresentation) -> Retained<NSImage> {
    let items = presentation.pinned_online.clone();
    let style = presentation.style.clone();
    let layout = presentation.layout.clone();
    let low_threshold = presentation.low_threshold;
    let (percent, charging) = items.first().map_or(
        (presentation.primary_percent, presentation.primary_charging),
        |item| (item.percent, item.charging),
    );
    // 多设备模式（无论双行还是横排）均绘制“设备图标 + 纯数字电量”，不复用单设备电池外壳图标。
    let strip = (items.len() >= 2).then(|| {
        let (font_size, font_weight) = match layout {
            TaskbarLayout::Stacked => (8.5, unsafe { NSFontWeightBold }),
            TaskbarLayout::Inline => (12.0, unsafe { NSFontWeightSemibold }),
        };
        let font = NSFont::monospacedDigitSystemFontOfSize_weight(font_size, font_weight);
        // The font attribute takes an NSFont.
        let attrs =
            unsafe { NSDictionary::from_slices(&[NSFontAttributeName], &[&*font as &AnyObject]) };
        let labels: Vec<_> = items
            .iter()
            .map(|item| {
                // Request text presentation so the bolt uses the charging ink.
                let text = NSString::from_str(&battery_label(item).replace('⚡', "⚡\u{fe0e}"));
                let size = unsafe { text.sizeWithAttributes(Some(&attrs)) };
                let width = match layout {
                    TaskbarLayout::Stacked => size.width.max(STACKED_MIN_WIDTH).ceil(),
                    TaskbarLayout::Inline => DEVICE_WIDTH + ICON_GAP + size.width.ceil(),
                };
                (text, size, width)
            })
            .collect();
        (font, labels)
    });
    let width = match &strip {
        None => BAR_HEIGHT,
        Some((_, labels)) => {
            let spacing = match layout {
                TaskbarLayout::Stacked => STACKED_SPACING,
                TaskbarLayout::Inline => ITEM_SPACING,
            };
            let items_width: f64 = labels.iter().map(|(_, _, width)| width).sum();
            2.0 * STRIP_PADDING + items_width + (labels.len() - 1) as f64 * spacing
        }
    };
    let handler = RcBlock::new(move |rect: NSRect| {
        let dark = NSAppearance::currentDrawingAppearance()
            .name()
            .to_string()
            .contains("Dark");
        let center_y = rect.origin.y + rect.size.height / 2.0;
        if let Some((font, labels)) = &strip {
            let mut x = rect.origin.x + STRIP_PADDING;
            match layout {
                TaskbarLayout::Stacked => {
                    for (item, (text, size, width)) in items.iter().zip(labels) {
                        draw_device_symbol(
                            item,
                            dark,
                            NSRect::new(
                                NSPoint::new(x, rect.origin.y + 11.5),
                                NSSize::new(*width, 10.0),
                            ),
                            true,
                        );
                        let color = battery_label_color(item, low_threshold, dark);
                        draw_battery_label(
                            text,
                            font,
                            &color,
                            NSPoint::new(
                                x + (width - size.width) / 2.0,
                                rect.origin.y + (0.5 + 11.0 - size.height) / 2.0,
                            ),
                        );
                        x += width + STACKED_SPACING;
                    }
                }
                TaskbarLayout::Inline => {
                    for (item, (text, size, width)) in items.iter().zip(labels) {
                        draw_device_symbol(
                            item,
                            dark,
                            NSRect::new(
                                NSPoint::new(x, rect.origin.y),
                                NSSize::new(DEVICE_WIDTH, rect.size.height),
                            ),
                            false,
                        );
                        let color = battery_label_color(item, low_threshold, dark);
                        draw_battery_label(
                            text,
                            font,
                            &color,
                            NSPoint::new(
                                x + DEVICE_WIDTH + ICON_GAP,
                                rect.origin.y + (rect.size.height - size.height) / 2.0,
                            ),
                        );
                        x += width + ITEM_SPACING;
                    }
                }
            }
        } else {
            let x = rect.origin.x + (rect.size.width - BATTERY_SIZE) / 2.0;
            let battery_rect = NSRect::new(
                NSPoint::new(x, center_y - BATTERY_SIZE / 2.0),
                NSSize::new(BATTERY_SIZE, BATTERY_SIZE),
            );
            draw_battery(percent, charging, &style, dark, battery_rect);
        }
        Bool::YES
    });
    let image = NSImage::imageWithSize_flipped_drawingHandler(
        NSSize::new(width, BAR_HEIGHT),
        false,
        &handler,
    );
    // Draw in the current appearance and display context instead of reusing a rasterized image.
    image.setCacheMode(NSImageCacheMode::Never);
    image.setTemplate(false);
    image
}

/// 容量、图片尺寸和逐行绘制共用设备行高。
fn tooltip_row_height(row: &TooltipRow) -> f64 {
    if row.earbuds.is_some() {
        TOOLTIP_EARBUD_ROW_HEIGHT
    } else {
        TOOLTIP_ROW_HEIGHT
    }
}

/// 屏幕安全边距已由调用方扣除；放不下全部设备时为汇总保留空间。
pub(crate) fn tooltip_visible_rows(rows: &[TooltipRow], available_height: f64) -> usize {
    let space = available_height - 2.0 * TOOLTIP_INSET_Y;
    let fit = |limit| {
        let mut used = 0.0;
        rows.iter()
            .take(TOOLTIP_MAX_ROWS)
            .take_while(|row| {
                used += tooltip_row_height(row);
                used <= limit
            })
            .count()
    };
    if fit(space) == rows.len() {
        rows.len()
    } else {
        fit(space - TOOLTIP_SUMMARY_HEIGHT)
    }
}

/// 根据状态栏按钮锚点与屏幕可见区计算悬停卡片的位置（居中落在菜单栏下方并钳制在屏幕边界内）。
pub(crate) fn tooltip_frame(anchor: [f64; 4], visible: [f64; 4], size: [f64; 2]) -> [f64; 4] {
    let safe_left = visible[0] + 6.0;
    let safe_bottom = visible[1] + 6.0;
    let safe_width = (visible[2] - 12.0).max(0.0);
    let safe_height = (visible[3] - 12.0).max(0.0);
    let width = size[0].min(safe_width);
    let height = size[1].min(safe_height);
    let x = (anchor[0] + anchor[2] / 2.0 - width / 2.0)
        .clamp(safe_left, (safe_left + safe_width - width).max(safe_left));
    let top = (anchor[1] - TOOLTIP_GAP).min(safe_bottom + safe_height);
    let y = (top - height).max(safe_bottom);
    [x, y, width, height]
}

/// 测量单行文本在指定字体下的逻辑尺寸。
fn measure_text(text: &str, font: &NSFont) -> NSSize {
    let ns_text = NSString::from_str(text);
    let attrs = unsafe { NSDictionary::from_slices(&[NSFontAttributeName], &[font as &AnyObject]) };
    unsafe { ns_text.sizeWithAttributes(Some(&attrs)) }
}

/// 绘制与 Windows 端 `tooltip.rs` 样式一致的圆角悬停设备电量卡片。
fn tooltip_image(content: &TooltipContent, visible_count: usize) -> Retained<NSImage> {
    let name_font = NSFont::systemFontOfSize(13.0);
    let status_font =
        NSFont::monospacedDigitSystemFontOfSize_weight(13.0, unsafe { NSFontWeightSemibold });
    let battery_font =
        NSFont::monospacedDigitSystemFontOfSize_weight(15.0, unsafe { NSFontWeightBold });

    let detail_label =
        NSFont::monospacedDigitSystemFontOfSize_weight(11.0, unsafe { NSFontWeightSemibold });
    let detail_value =
        NSFont::monospacedDigitSystemFontOfSize_weight(12.0, unsafe { NSFontWeightBold });

    let value_reserve = measure_text(label(content.locale, "tray.offline"), &status_font)
        .width
        .max(measure_text("—", &status_font).width)
        .max(measure_text("100%", &battery_font).width)
        .max(measure_text("88%", &battery_font).width);

    let count = visible_count.min(content.rows.len());
    let visible = &content.rows[..count];
    let remaining = content.rows.len() - count;
    let summary = (remaining > 0)
        .then(|| label(content.locale, "tray.more").replace("{count}", &remaining.to_string()));
    // 分段测量一次，绘制时复用实际字宽，避免字体和取整造成偏差。
    let details: Vec<_> = visible
        .iter()
        .map(|row| {
            row.earbuds.map(|buds| {
                earbud_text(buds).map(|part| {
                    let font = if part.is_value {
                        &detail_value
                    } else {
                        &detail_label
                    };
                    let width = measure_text(&part.text, font).width.ceil();
                    (part, width)
                })
            })
        })
        .collect();
    let width = if content.rows.is_empty() {
        let empty_w = measure_text(label(content.locale, "tray.no_devices"), &name_font).width;
        (2.0 * TOOLTIP_INSET_X + empty_w)
            .clamp(TOOLTIP_MIN_WIDTH, TOOLTIP_MAX_WIDTH)
            .ceil()
    } else {
        let max_name = visible
            .iter()
            .map(|row| measure_text(&row.name, &name_font).width)
            .fold(0.0_f64, f64::max);
        let max_detail = details
            .iter()
            .flatten()
            .map(|line| line.iter().map(|(p, w)| f64::from(p.gap) + *w).sum::<f64>())
            .fold(0.0_f64, f64::max);
        let summary_width = summary
            .as_ref()
            .map_or(0.0, |text| measure_text(text, &name_font).width);
        let body = (max_name + TOOLTIP_VALUE_GAP + value_reserve)
            .max(max_detail)
            .max(summary_width);
        (TOOLTIP_LABEL_OFFSET + body + TOOLTIP_INSET_X)
            .clamp(TOOLTIP_MIN_WIDTH, TOOLTIP_MAX_WIDTH)
            .ceil()
    };
    let body_height = if content.rows.is_empty() {
        TOOLTIP_ROW_HEIGHT
    } else {
        visible.iter().map(tooltip_row_height).sum()
    };
    let height = 2.0 * TOOLTIP_INSET_Y
        + body_height
        + if summary.is_some() {
            TOOLTIP_SUMMARY_HEIGHT
        } else {
            0.0
        };

    let content = content.clone();
    let handler = RcBlock::new(move |rect: NSRect| {
        let dark = match content.theme {
            Theme::Auto => NSAppearance::currentDrawingAppearance()
                .name()
                .to_string()
                .contains("Dark"),
            Theme::Light => false,
            Theme::Dark => true,
        };
        let skin = Skin { dark, glass: 0 };
        let ink_rgb = skin.text_rgb();
        let edge_rgb = if dark { 0x3c4553 } else { 0xd6dfe9 };
        let divider_rgb = if dark { 0x333c4b } else { 0xe1e8f0 };

        // 绘制圆角背景与 1pt 描边，对齐 Windows `tooltip.rs` 卡片样式。
        let bg_rect = NSRect::new(
            NSPoint::new(rect.origin.x + 0.5, rect.origin.y + 0.5),
            NSSize::new(
                (rect.size.width - 1.0).max(0.0),
                (rect.size.height - 1.0).max(0.0),
            ),
        );
        let bg_path = NSBezierPath::bezierPathWithRoundedRect_xRadius_yRadius(
            bg_rect,
            TOOLTIP_CORNER_RADIUS,
            TOOLTIP_CORNER_RADIUS,
        );
        rgb_color(skin.dialog_rgb()).setFill();
        bg_path.fill();
        rgb_color(edge_rgb).setStroke();
        bg_path.setLineWidth(1.0);
        bg_path.stroke();

        // 将自顶向下的逻辑坐标转为 AppKit 非翻转画布坐标（左下角为原点）。
        let to_y = |top: f64, h: f64| rect.origin.y + rect.size.height - top - h;

        let truncate_style: Retained<NSMutableParagraphStyle> =
            unsafe { msg_send![NSMutableParagraphStyle::class(), new] };
        truncate_style.setLineBreakMode(NSLineBreakMode::ByTruncatingTail);

        let draw_clipped =
            |text: &str, font: &NSFont, color_rgb: u32, left: f64, top: f64, w: f64, row_h: f64| {
                let ns_text = NSString::from_str(text);
                let color = rgb_color(color_rgb);
                let attrs = unsafe {
                    NSDictionary::from_slices(
                        &[
                            NSFontAttributeName,
                            NSForegroundColorAttributeName,
                            NSParagraphStyleAttributeName,
                        ],
                        &[
                            font as &AnyObject,
                            &*color as &AnyObject,
                            &*truncate_style as &AnyObject,
                        ],
                    )
                };
                let text_h = unsafe { ns_text.sizeWithAttributes(Some(&attrs)) }.height;
                let text_top = top + (row_h - text_h) / 2.0;
                let draw_rect = NSRect::new(
                    NSPoint::new(left, to_y(text_top, text_h)),
                    NSSize::new(w.max(0.0), text_h.ceil()),
                );
                unsafe { ns_text.drawInRect_withAttributes(draw_rect, Some(&attrs)) };
            };

        if content.rows.is_empty() {
            let empty_text = label(content.locale, "tray.no_devices");
            let empty_size = measure_text(empty_text, &name_font);
            let left =
                rect.origin.x + ((rect.size.width - empty_size.width) / 2.0).max(TOOLTIP_INSET_X);
            draw_clipped(
                empty_text,
                &name_font,
                ink_rgb,
                left,
                0.0,
                (rect.origin.x + rect.size.width - TOOLTIP_INSET_X - left).max(0.0),
                rect.size.height,
            );
            return Bool::YES;
        }

        let right = rect.origin.x + rect.size.width - TOOLTIP_INSET_X;
        let label_left = rect.origin.x + TOOLTIP_LABEL_OFFSET;
        let name_room = (right - label_left - TOOLTIP_VALUE_GAP - value_reserve).max(0.0);

        let mut top = TOOLTIP_INSET_Y;
        for (i, row) in content.rows.iter().take(count).enumerate() {
            let main_height = if row.earbuds.is_some() {
                TOOLTIP_EARBUD_MAIN_HEIGHT
            } else {
                TOOLTIP_ROW_HEIGHT
            };
            if i != 0 {
                rgb_color(divider_rgb).setStroke();
                let div_y = rect.origin.y + rect.size.height - top - 0.5;
                NSBezierPath::strokeLineFromPoint_toPoint(
                    NSPoint::new(label_left, div_y),
                    NSPoint::new(right, div_y),
                );
            }
            if let Some(icon) = row.icon {
                let icon_top = top + (main_height - TOOLTIP_GLYPH_SIZE) / 2.0;
                draw_tooltip_symbol(
                    icon,
                    row.icon_color.unwrap_or_else(|| skin.dim_rgb()),
                    NSRect::new(
                        NSPoint::new(
                            rect.origin.x + TOOLTIP_INSET_X,
                            to_y(icon_top, TOOLTIP_GLYPH_SIZE),
                        ),
                        NSSize::new(TOOLTIP_GLYPH_SIZE, TOOLTIP_GLYPH_SIZE),
                    ),
                );
            }
            let measured_name = measure_text(&row.name, &name_font).width.min(name_room);
            draw_clipped(
                &row.name,
                &name_font,
                ink_rgb,
                label_left,
                top,
                measured_name.ceil(),
                main_height,
            );
            let value_left = label_left + measured_name + TOOLTIP_VALUE_GAP;
            let value_font = if row.has_charge {
                &battery_font
            } else {
                &status_font
            };
            draw_clipped(
                &row.value,
                value_font,
                row.tone.palette(dark).0,
                value_left,
                top,
                (right - value_left).max(0.0),
                main_height,
            );
            if let Some(line) = &details[i] {
                let mut left = label_left;
                for (part, width) in line {
                    left += f64::from(part.gap);
                    if left >= right {
                        break;
                    }
                    let font = if part.is_value {
                        &detail_value
                    } else {
                        &detail_label
                    };
                    draw_clipped(
                        &part.text,
                        font,
                        part.ink(skin),
                        left,
                        top + main_height,
                        width.min(right - left),
                        TOOLTIP_EARBUD_DETAIL_HEIGHT,
                    );
                    left += *width;
                }
            }
            top += tooltip_row_height(row);
        }

        if let Some(text) = summary.as_deref() {
            if count != 0 {
                rgb_color(divider_rgb).setStroke();
                let div_y = rect.origin.y + rect.size.height - top - 0.5;
                NSBezierPath::strokeLineFromPoint_toPoint(
                    NSPoint::new(label_left, div_y),
                    NSPoint::new(right, div_y),
                );
            }
            draw_clipped(
                text,
                &name_font,
                BatteryTone::Offline.palette(dark).0,
                label_left,
                top,
                (right - label_left).max(0.0),
                TOOLTIP_SUMMARY_HEIGHT,
            );
        }

        Bool::YES
    });

    let image =
        NSImage::imageWithSize_flipped_drawingHandler(NSSize::new(width, height), false, &handler);
    image.setCacheMode(NSImageCacheMode::Never);
    image.setTemplate(false);
    image
}

/// 菜单栏非激活圆角悬停卡片窗口，悬停在状态栏图标上时弹出。
struct HoverTooltip {
    window: Retained<NSWindow>,
    image_view: Retained<NSImageView>,
}

impl HoverTooltip {
    fn new(mtm: MainThreadMarker) -> Self {
        let window = unsafe {
            NSWindow::initWithContentRect_styleMask_backing_defer(
                NSWindow::alloc(mtm),
                NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(1.0, 1.0)),
                NSWindowStyleMask::Borderless,
                NSBackingStoreType::Buffered,
                false,
            )
        };
        unsafe { window.setReleasedWhenClosed(false) };
        window.setOpaque(false);
        window.setBackgroundColor(Some(&NSColor::clearColor()));
        window.setHasShadow(true);
        window.setIgnoresMouseEvents(true);
        window.setLevel(NSPopUpMenuWindowLevel);
        window.setCollectionBehavior(
            NSWindowCollectionBehavior::CanJoinAllSpaces
                | NSWindowCollectionBehavior::FullScreenAuxiliary,
        );
        let placeholder = NSImage::imageWithSize_flipped_drawingHandler(
            NSSize::new(1.0, 1.0),
            false,
            &RcBlock::new(|_| Bool::YES),
        );
        let image_view = NSImageView::imageViewWithImage(&placeholder, mtm);
        window.setContentView(Some(&image_view));
        Self { window, image_view }
    }

    fn is_visible(&self) -> bool {
        self.window.isVisible()
    }

    fn show(&self, mtm: MainThreadMarker, anchor: [f64; 4], content: &TooltipContent) {
        let screen = {
            let (cx, cy) = (anchor[0] + anchor[2] / 2.0, anchor[1] + anchor[3] / 2.0);
            let screens = NSScreen::screens(mtm);
            (0..screens.count())
                .map(|i| screens.objectAtIndex(i))
                .find(|screen| {
                    let frame = screen.frame();
                    cx >= frame.origin.x
                        && cx < frame.origin.x + frame.size.width
                        && cy >= frame.origin.y
                        && cy < frame.origin.y + frame.size.height
                })
                .or_else(|| NSScreen::mainScreen(mtm))
        };
        let Some(screen) = screen else {
            return;
        };
        let area = screen.visibleFrame();
        let count = tooltip_visible_rows(&content.rows, (area.size.height - 12.0).max(0.0));
        let image = tooltip_image(content, count);
        let size = image.size();
        let [x, y, w, h] = tooltip_frame(
            anchor,
            [
                area.origin.x,
                area.origin.y,
                area.size.width,
                area.size.height,
            ],
            [size.width, size.height],
        );
        self.image_view.setImage(Some(&image));
        self.window
            .setFrame_display(NSRect::new(NSPoint::new(x, y), NSSize::new(w, h)), true);
        self.window.orderFront(None);
    }

    fn hide(&self) {
        self.window.orderOut(None);
    }
}

pub(crate) enum MenuAction {
    ToggleFlyout(Option<[f64; 4]>),
    OpenSettings,
    Refresh,
    Scan,
    SetStyle(Style),
    Quit,
}

struct HandlerIvars {
    tx: Sender<MenuAction>,
    presentation: RefCell<MenuBarPresentation>,
    item: Weak<NSStatusItem>,
    showing_menu: Cell<bool>,
    hovering: Cell<bool>,
    hover_timer: RefCell<Option<CFRetained<CFRunLoopTimer>>>,
    hover_tooltip: HoverTooltip,
}

define_class!(
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[ivars = HandlerIvars]
    struct MenuHandler;

    impl MenuHandler {
        #[unsafe(method(mouseEntered:))]
        fn mouse_entered(&self, _event: &NSEvent) {
            self.start_hover_timer();
        }

        #[unsafe(method(mouseExited:))]
        fn mouse_exited(&self, _event: &NSEvent) {
            self.hide_hover_tooltip();
        }

        #[unsafe(method(handleClick:))]
        fn handle_click(&self, button: &NSStatusBarButton) {
            self.hide_hover_tooltip();
            let ivars = self.ivars();
            if ivars.showing_menu.get() {
                return;
            }
            if NSApplication::sharedApplication(self.mtm()).currentEvent()
                .is_some_and(|event| event.r#type() == NSEventType::RightMouseUp)
            {
                if let Some(item) = ivars.item.load() {
                    // Native menu tracking can dispatch app events before returning.
                    let handler = self.retain();
                    let button = button.retain();
                    let menu = handler.menu();
                    handler.ivars().showing_menu.set(true);
                    item.setMenu(Some(&menu));
                    unsafe { button.performClick(None) };
                    item.setMenu(None);
                    handler.configure_button(&button);
                    handler.ivars().showing_menu.set(false);
                }
            } else {
                let anchor = button.window().map(|win| {
                    let rect = win.convertRectToScreen(button.convertRect_toView(button.bounds(), None));
                    [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height]
                });
                let _ = ivars.tx.try_send(MenuAction::ToggleFlyout(anchor));
            }
        }

        #[unsafe(method(handleMenuAction:))]
        fn handle_menu_action(&self, item: &NSMenuItem) {
            let action = match item.tag() {
                1 => MenuAction::Refresh,
                2 => MenuAction::Scan,
                3 => MenuAction::OpenSettings,
                4 => MenuAction::SetStyle(Style::Capsule),
                5 => MenuAction::SetStyle(Style::Vertical),
                6 => MenuAction::SetStyle(Style::Number),
                7 => MenuAction::SetStyle(Style::Circle),
                8 => MenuAction::Quit,
                _ => return,
            };
            let _ = self.ivars().tx.try_send(action);
        }
    }
);

impl MenuHandler {
    fn button_screen_rect(&self) -> Option<[f64; 4]> {
        let item = self.ivars().item.load()?;
        let button = item.button(self.mtm())?;
        let win = button.window()?;
        let rect = win.convertRectToScreen(button.convertRect_toView(button.bounds(), None));
        Some([
            rect.origin.x,
            rect.origin.y,
            rect.size.width,
            rect.size.height,
        ])
    }

    fn schedule_hover_timer(&self, delay_secs: f64) {
        if let Some(timer) = self.ivars().hover_timer.borrow().as_ref() {
            timer.set_next_fire_date(CFAbsoluteTimeGetCurrent() + delay_secs);
        }
    }

    fn start_hover_timer(&self) {
        if self.ivars().showing_menu.get() {
            return;
        }
        self.ivars().hovering.set(true);
        self.schedule_hover_timer(TOOLTIP_HOVER_DELAY_SECS);
    }

    fn hide_hover_tooltip(&self) {
        self.ivars().hovering.set(false);
        self.schedule_hover_timer(TOOLTIP_PARKED_INTERVAL_SECS);
        self.ivars().hover_tooltip.hide();
    }

    fn on_hover_timer(&self) {
        if !self.ivars().hovering.get() || self.ivars().showing_menu.get() {
            self.hide_hover_tooltip();
            return;
        }
        let Some(anchor) = self.button_screen_rect() else {
            self.hide_hover_tooltip();
            return;
        };
        let cursor = NSEvent::mouseLocation();
        let margin = 2.0;
        let inside = cursor.x >= anchor[0] - margin
            && cursor.x <= anchor[0] + anchor[2] + margin
            && cursor.y >= anchor[1] - margin
            && cursor.y <= anchor[1] + anchor[3] + margin;
        if !inside {
            self.hide_hover_tooltip();
            return;
        }
        if !self.ivars().hover_tooltip.is_visible() {
            let content = self.ivars().presentation.borrow().tooltip_content.clone();
            self.ivars()
                .hover_tooltip
                .show(self.mtm(), anchor, &content);
        }
        self.schedule_hover_timer(TOOLTIP_POLL_INTERVAL_SECS);
    }

    fn refresh_hover_tooltip(&self) {
        if !self.ivars().hover_tooltip.is_visible() {
            return;
        }
        if let Some(anchor) = self.button_screen_rect() {
            let content = self.ivars().presentation.borrow().tooltip_content.clone();
            self.ivars()
                .hover_tooltip
                .show(self.mtm(), anchor, &content);
        }
    }

    fn configure_button(&self, button: &NSStatusBarButton) {
        unsafe {
            button.setTarget(Some(self));
            button.setAction(Some(sel!(handleClick:)));
        }
        button.sendActionOn(NSEventMask::LeftMouseUp | NSEventMask::RightMouseUp);
    }

    fn menu_item(&self, title: &str, tag: Option<isize>) -> Retained<NSMenuItem> {
        let item = unsafe {
            NSMenuItem::initWithTitle_action_keyEquivalent(
                NSMenuItem::alloc(self.mtm()),
                &NSString::from_str(title),
                tag.map(|_| sel!(handleMenuAction:)),
                &NSString::from_str(""),
            )
        };
        if let Some(tag) = tag {
            unsafe { item.setTarget(Some(self)) };
            item.setTag(tag);
        }
        item
    }

    fn menu(&self) -> Retained<NSMenu> {
        let p = self.ivars().presentation.borrow();
        let menu = NSMenu::new(self.mtm());
        menu.setAutoenablesItems(false);
        for line in &p.menu_devices {
            let item = self.menu_item(line, None);
            item.setEnabled(false);
            menu.addItem(&item);
        }
        if !p.menu_devices.is_empty() {
            menu.addItem(&NSMenuItem::separatorItem(self.mtm()));
        }
        for (tag, key) in [
            (1, "tray.menu.refresh_now"),
            (2, "action.scan"),
            (3, "tray.settings"),
        ] {
            menu.addItem(&self.menu_item(label(p.locale, key), Some(tag)));
        }
        let styles = NSMenu::new(self.mtm());
        styles.setAutoenablesItems(false);
        for (tag, style, key) in [
            (4, Style::Capsule, "settings.tray_style.capsule"),
            (5, Style::Vertical, "settings.tray_style.vertical"),
            (6, Style::Number, "settings.tray_style.number"),
            (7, Style::Circle, "settings.tray_style.circle"),
        ] {
            let item = self.menu_item(label(p.locale, key), Some(tag));
            // NSMenuItem's integer state binding is gated on the NSCell feature.
            unsafe {
                let _: () = msg_send![&item, setState: isize::from(p.style == style)];
            }
            styles.addItem(&item);
        }
        let style = self.menu_item(label(p.locale, "tray.style"), None);
        style.setSubmenu(Some(&styles));
        menu.addItem(&style);
        menu.addItem(&NSMenuItem::separatorItem(self.mtm()));
        menu.addItem(&self.menu_item(label(p.locale, "tray.quit"), Some(8)));
        menu
    }
}

pub(crate) struct MenuBar {
    item: Retained<NSStatusItem>,
    handler: Retained<MenuHandler>,
    tracking_area: Option<Retained<NSTrackingArea>>,
}

impl MenuBar {
    pub(crate) fn new(mtm: MainThreadMarker, tx: Sender<MenuAction>, state: &State) -> Self {
        let item = NSStatusBar::systemStatusBar().statusItemWithLength(NSVariableStatusItemLength);
        let handler = MenuHandler::alloc(mtm).set_ivars(HandlerIvars {
            tx,
            presentation: RefCell::new(MenuBarPresentation::of(state)),
            item: Weak::from(&item),
            showing_menu: Cell::new(false),
            hovering: Cell::new(false),
            hover_timer: RefCell::new(None),
            hover_tooltip: HoverTooltip::new(mtm),
        });
        let handler: Retained<MenuHandler> = unsafe { objc2::msg_send![super(handler), init] };
        let weak_handler = Weak::from(&handler);
        let timer_cb = RcBlock::new(move |_: *mut CFRunLoopTimer| {
            if let Some(handler) = weak_handler.load() {
                handler.on_hover_timer();
            }
        });
        if let Some(run_loop) = CFRunLoop::current()
            && let Some(mode) = unsafe { kCFRunLoopDefaultMode }
            && let Some(timer) = unsafe {
                CFRunLoopTimer::with_handler(
                    None,
                    CFAbsoluteTimeGetCurrent() + TOOLTIP_PARKED_INTERVAL_SECS,
                    TOOLTIP_PARKED_INTERVAL_SECS,
                    0,
                    0,
                    Some(&timer_cb),
                )
            }
        {
            run_loop.add_timer(Some(&timer), Some(mode));
            handler.ivars().hover_timer.replace(Some(timer));
        }
        let mut tracking_area = None;
        if let Some(button) = item.button(mtm) {
            handler.configure_button(&button);
            // 禁用系统原生单行纯文本提示，统一由自定义圆角悬停卡片呈现。
            button.setToolTip(None);
            let options = NSTrackingAreaOptions::MouseEnteredAndExited
                | NSTrackingAreaOptions::ActiveAlways
                | NSTrackingAreaOptions::InVisibleRect;
            let area = unsafe {
                NSTrackingArea::initWithRect_options_owner_userInfo(
                    NSTrackingArea::alloc(),
                    NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(0.0, 0.0)),
                    options,
                    Some(&*handler as &AnyObject),
                    None,
                )
            };
            button.addTrackingArea(&area);
            tracking_area = Some(area);
        }
        Self {
            item,
            handler,
            tracking_area,
        }
    }

    pub(crate) fn update(&self, state: &State) {
        let p = MenuBarPresentation::of(state);
        if let Some(button) = self.item.button(self.handler.mtm()) {
            let image = status_image(&p);
            button.setImage(Some(&image));
            button.setTitle(&NSString::from_str(""));
            button.setToolTip(None);
        }
        self.handler.ivars().presentation.replace(p);
        self.handler.refresh_hover_tooltip();
    }
}

impl Drop for MenuBar {
    fn drop(&mut self) {
        self.handler.hide_hover_tooltip();
        if let Some(timer) = self.handler.ivars().hover_timer.borrow_mut().take() {
            timer.invalidate();
        }
        if let Some(area) = self.tracking_area.take()
            && let Some(button) = self.item.button(self.handler.mtm())
        {
            button.removeTrackingArea(&area);
        }
        NSStatusBar::systemStatusBar().removeStatusItem(&self.item);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Command, DeviceAppearance, Language};

    #[test]
    fn empty_state() {
        for style in [
            Style::Capsule,
            Style::Vertical,
            Style::Number,
            Style::Circle,
        ] {
            let mut state = State::default();
            state.prefs.style = style.clone();
            let p = MenuBarPresentation::of(&state);
            assert!(p.pinned_online.is_empty());
            assert_eq!(p.primary_percent, None);
            assert!(!p.primary_charging);
            assert!(p.menu_devices.is_empty());
            assert_eq!(p.tooltip, label(p.locale, "tray.menu.no_device"));
            assert_eq!(p.style, style);
            for dark in [false, true] {
                assert!(crate::icon::decode_rgba(None, false, &p.style, dark, 64).is_ok());
            }
        }
    }

    fn one_device() -> State {
        let mut state = State::demo();
        state.rows.truncate(1);
        state
    }

    #[test]
    fn discharging_device() {
        let mut state = one_device();
        let battery = state.rows[0].battery.as_mut().unwrap();
        battery.charge = Charge::Discharging;
        battery.display = 64;
        battery.percentage_known = true;
        let p = MenuBarPresentation::of(&state);
        assert_eq!(p.primary_percent, Some(64));
        assert!(!p.primary_charging);
        assert_eq!(p.pinned_online.len(), 1);
        assert_eq!(p.pinned_online[0].percent, Some(64));
        assert!(!p.pinned_online[0].charging);
        assert_eq!(
            p.tooltip,
            format!("{} · 64%", state.row_name(&state.rows[0]))
        );
    }

    #[test]
    fn charging_without_percentage() {
        let mut state = one_device();
        let battery = state.rows[0].battery.as_mut().unwrap();
        battery.charge = Charge::Charging;
        battery.percentage_known = false;
        let p = MenuBarPresentation::of(&state);
        assert_eq!(p.primary_percent, None);
        assert!(p.primary_charging);
        assert_eq!(p.pinned_online.len(), 1);
        assert_eq!(p.pinned_online[0].percent, None);
        assert!(p.pinned_online[0].charging);
        assert_eq!(p.tooltip, state.row_name(&state.rows[0]));
    }

    #[test]
    fn hidden_selection_falls_back_to_visible_device() {
        let mut state = State::demo();
        let selected = state.selected().unwrap().device.id.clone();
        state.prefs.taskbar_hidden_devices.insert(selected.clone());
        let row = state.rows.iter().find(|r| r.device.id != selected).unwrap();
        let p = MenuBarPresentation::of(&state);
        assert_eq!(p.menu_devices, std::slice::from_ref(&p.tooltip));
        assert!(p.tooltip.starts_with(&state.row_name(row)));
        assert_eq!(p.primary_percent, row.battery.unwrap().percentage());

        state
            .prefs
            .taskbar_hidden_devices
            .insert(row.device.id.clone());
        let p = MenuBarPresentation::of(&state);
        assert!(p.pinned_online.is_empty());
        assert_eq!(p.primary_percent, None);
        assert!(!p.primary_charging);
    }

    #[test]
    fn multiple_pinned_devices_keep_row_order_and_custom_appearance() {
        let mut state = State::demo();
        let first_id = state.rows[0].device.id.clone();
        state.prefs.priority = Priority::Device(first_id.clone());
        state.prefs.device_appearances.insert(
            first_id.clone(),
            DeviceAppearance {
                icon: Some(DeviceIcon::Gamepad),
                color: Some(0x3b82f6),
            },
        );
        for percent in [10, 20, 30, 40] {
            let mut row = state.rows[0].clone();
            row.device.id = format!("demo:mouse-{percent}");
            row.battery.as_mut().unwrap().display = percent;
            state.rows.push(row);
        }
        state.rows[5].error = Some("offline".into());
        let p = MenuBarPresentation::of(&state);
        assert_eq!(p.pinned_online.len(), MAX_MENUBAR_ITEMS);
        assert_eq!(
            p.pinned_online
                .iter()
                .map(|item| item.percent)
                .collect::<Vec<_>>(),
            [Some(72), Some(35), Some(10), Some(20)]
        );
        assert_eq!(
            p.pinned_online[0],
            MenuBarItem {
                icon: DeviceIcon::Gamepad,
                icon_color: Some(0x3b82f6),
                percent: Some(72),
                charging: false,
            }
        );
        assert_eq!(p.pinned_online[1].icon, DeviceIcon::Keyboard);
        assert!(p.pinned_online[1].charging);
        assert_eq!(p.menu_devices.len(), 6);
        assert_eq!(p.tooltip, p.menu_devices.join("\n"));

        assert!(
            state
                .prefs
                .change(&Command::ToggleTaskbarDevice(first_id), &state.candidates,)
        );
        state.prefs.priority = Priority::Device(state.rows[1].device.id.clone());
        let p = MenuBarPresentation::of(&state);
        assert_eq!(
            p.pinned_online
                .iter()
                .map(|item| item.percent)
                .collect::<Vec<_>>(),
            [Some(35), Some(10), Some(20), Some(30)]
        );
        assert_eq!(p.menu_devices.len(), 5);

        state.prefs.keyboard = None;
        state.rows[2].battery = None;
        let p = MenuBarPresentation::of(&state);
        assert_eq!(
            p.pinned_online
                .iter()
                .map(|item| item.percent)
                .collect::<Vec<_>>(),
            [Some(20), Some(30)]
        );
    }

    #[test]
    fn display_priority_changes_the_order_and_survivors_of_the_strip() {
        let mut state = State::demo();
        for percent in [60, 15, 50, 25] {
            let mut row = state.rows[0].clone();
            row.device.id = format!("demo:mouse-{percent}");
            row.battery.as_mut().unwrap().display = percent;
            state.rows.push(row);
        }
        let exact = state.rows[5].device.id.clone();
        let strip = |state: &State| {
            MenuBarPresentation::of(state)
                .pinned_online
                .iter()
                .map(|item| item.percent)
                .collect::<Vec<_>>()
        };
        state.prefs.priority = Priority::Lowest;
        assert_eq!(strip(&state), [Some(15), Some(25), Some(35), Some(50)]);
        state.rows[1].battery.as_mut().unwrap().percentage_known = false;
        assert_eq!(strip(&state), [Some(15), Some(25), Some(50), Some(60)]);
        state.prefs.priority = Priority::Keyboard;
        state.rows[1].battery.as_mut().unwrap().percentage_known = true;
        assert_eq!(strip(&state), [Some(35), Some(72), Some(60), Some(15)]);
        state.prefs.priority = Priority::Device(exact);
        assert_eq!(strip(&state), [Some(25), Some(72), Some(35), Some(60)]);
        state.rows[5].battery.as_mut().unwrap().percentage_known = false;
        assert_eq!(strip(&state), [None, Some(72), Some(35), Some(60)]);
    }

    fn layout_fixture() -> MenuBarPresentation {
        let mut state = State::demo();
        state.prefs.low = 20;
        let mut presentation = MenuBarPresentation::of(&state);
        presentation.pinned_online = [
            (DeviceIcon::Mouse, Some(0x3b82f6), 72, false),
            (DeviceIcon::Keyboard, None, 100, false),
            (DeviceIcon::Headset, None, 85, true),
            (DeviceIcon::Gamepad, None, 20, false),
        ]
        .into_iter()
        .map(|(icon, icon_color, percent, charging)| MenuBarItem {
            icon,
            icon_color,
            percent: Some(percent),
            charging,
        })
        .collect();
        presentation
    }

    #[test]
    fn stacked_is_narrower_for_two_and_four_devices() {
        let mut presentation = layout_fixture();
        assert_eq!(presentation.layout, TaskbarLayout::Stacked);
        assert_eq!(presentation.low_threshold, 20);
        for (count, max_inline_width, max_stacked_width) in [(4, 180.0, 105.0), (2, 90.0, 53.0)] {
            presentation.pinned_online.truncate(count);
            presentation.layout = TaskbarLayout::Stacked;
            let stacked = status_image(&presentation).size();
            presentation.layout = TaskbarLayout::Inline;
            let inline = status_image(&presentation).size();
            assert_eq!(inline.height, 22.0);
            assert_eq!(stacked.height, 22.0);
            assert!(stacked.width < inline.width);
            assert!(stacked.width <= max_stacked_width);
            assert!(inline.width <= max_inline_width);
        }
        for count in [1, 0] {
            presentation.pinned_online.truncate(count);
            for layout in [TaskbarLayout::Stacked, TaskbarLayout::Inline] {
                presentation.layout = layout;
                assert_eq!(status_image(&presentation).size(), NSSize::new(22.0, 22.0));
            }
        }
    }

    #[test]
    fn stacked_text_handles_unknown_battery_percentages() {
        let mut item = layout_fixture().pinned_online.remove(2);
        assert_eq!(battery_label(&item), "⚡85");
        item.percent = None;
        assert_eq!(battery_label(&item), "⚡");
        item.charging = false;
        assert_eq!(battery_label(&item), "--");
    }

    fn render_at_2x(image: &NSImage, appearance: &NSString) -> Retained<NSBitmapImageRep> {
        use objc2_app_kit::NSGraphicsContext;
        let size = image.size();
        let width = (2.0 * size.width) as isize;
        let height = (2.0 * size.height) as isize;
        let bitmap = unsafe {
                NSBitmapImageRep::initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel(
                    NSBitmapImageRep::alloc(),
                    std::ptr::null_mut(),
                    width,
                    height,
                    8,
                    4,
                    true,
                    false,
                    NSDeviceRGBColorSpace,
                    width * 4,
                    32,
                )
        }
        .unwrap();
        let graphics = NSGraphicsContext::graphicsContextWithBitmapImageRep(&bitmap).unwrap();
        NSGraphicsContext::saveGraphicsState_class();
        NSGraphicsContext::setCurrentContext(Some(&graphics));
        NSAppearance::appearanceNamed(appearance)
            .unwrap()
            .performAsCurrentDrawingAppearance(&RcBlock::new(|| {
                image.drawInRect(NSRect::new(
                    NSPoint::new(0.0, 0.0),
                    NSSize::new(width as f64, height as f64),
                ));
            }));
        NSGraphicsContext::restoreGraphicsState_class();
        bitmap
    }

    fn has_pixel(
        bitmap: &NSBitmapImageRep,
        mut xs: std::ops::Range<isize>,
        ys: std::ops::Range<isize>,
        rgb: Option<[u8; 3]>,
    ) -> bool {
        xs.any(|x| {
            ys.clone().any(|y| {
                let mut pixel = [0_usize; 4];
                unsafe { bitmap.getPixel_atX_y(std::ptr::NonNull::from(&mut pixel[0]), x, y) };
                pixel[3] > 220
                    && rgb.is_none_or(|rgb| {
                        pixel[..3]
                            .iter()
                            .zip(rgb)
                            .all(|(&actual, expected)| actual.abs_diff(expected.into()) < 16)
                    })
            })
        })
    }

    #[test]
    fn both_layouts_draw_at_retina_scale_in_both_appearances() {
        use objc2_app_kit::{NSAppearanceNameAqua, NSAppearanceNameDarkAqua};

        let mut presentation = layout_fixture();
        for (appearance, ink, green, red) in [
            (
                unsafe { NSAppearanceNameAqua },
                [0; 3],
                [5, 150, 105],
                [220, 38, 38],
            ),
            (
                unsafe { NSAppearanceNameDarkAqua },
                [255; 3],
                [52, 211, 153],
                [248, 113, 113],
            ),
        ] {
            presentation.layout = TaskbarLayout::Stacked;
            let stacked = status_image(&presentation);
            assert!(!stacked.isTemplate());
            let bitmap = render_at_2x(&stacked, appearance);
            assert!(has_pixel(&bitmap, 4..40, 1..21, Some([59, 130, 246])));
            assert!(has_pixel(&bitmap, 50..86, 1..21, Some(ink)));
            assert!(has_pixel(&bitmap, 4..40, 22..43, Some(ink)), "72");
            assert!(has_pixel(&bitmap, 50..86, 22..43, Some(ink)), "100");
            assert!(has_pixel(&bitmap, 96..108, 22..43, Some(green)), "⚡");
            assert!(has_pixel(&bitmap, 110..140, 22..43, Some(green)), "85");
            assert!(
                has_pixel(&bitmap, 142..bitmap.pixelsWide(), 22..43, Some(red)),
                "20"
            );
            assert!(!has_pixel(&bitmap, 0..bitmap.pixelsWide(), 21..22, None));

            presentation.layout = TaskbarLayout::Inline;
            let inline = status_image(&presentation);
            assert!(!inline.isTemplate());
            let bitmap = render_at_2x(&inline, appearance);
            assert!(has_pixel(&bitmap, 4..30, 0..44, Some([59, 130, 246])));
            assert!(has_pixel(&bitmap, 34..70, 0..44, Some(ink)), "inline 72");
            assert!(
                has_pixel(&bitmap, 0..bitmap.pixelsWide(), 0..44, Some(green)),
                "inline ⚡85"
            );
            assert!(
                has_pixel(&bitmap, 0..bitmap.pixelsWide(), 0..44, Some(red)),
                "inline 20"
            );
        }
    }

    #[test]
    fn all_inline_device_symbols_support_custom_tint() {
        use objc2_app_kit::{NSAppearanceNameAqua, NSAppearanceNameDarkAqua};

        let mut state = State::demo();
        state.prefs.taskbar_layout = TaskbarLayout::Inline;
        state.prefs.priority = Priority::Device(state.rows[0].device.id.clone());
        for icon in DeviceIcon::ALL {
            state.prefs.device_appearances.insert(
                state.rows[0].device.id.clone(),
                DeviceAppearance {
                    icon: Some(icon),
                    color: Some(0xff0000),
                },
            );
            let image = status_image(&MenuBarPresentation::of(&state));
            assert_eq!(image.size().height, 22.0);
            assert!(image.size().width > BAR_HEIGHT && image.size().width <= 90.0);
            assert!(!image.isTemplate());
            let light = render_at_2x(&image, unsafe { NSAppearanceNameAqua });
            let dark = render_at_2x(&image, unsafe { NSAppearanceNameDarkAqua });
            assert!(
                has_pixel(&light, 4..30, 0..44, Some([255, 0, 0])),
                "{icon:?}"
            );
            assert!(
                has_pixel(&dark, 4..30, 0..44, Some([255, 0, 0])),
                "{icon:?}"
            );
        }
    }

    #[test]
    fn empty_tooltip_follows_the_locale() {
        let mut state = State::default();
        state.prefs.lang = Language::En;
        let en = MenuBarPresentation::of(&state);
        state.prefs.lang = Language::Ru;
        let ru = MenuBarPresentation::of(&state);
        assert_eq!(ru.locale, Locale::Ru);
        assert_eq!(ru.tooltip, label(Locale::Ru, "tray.menu.no_device"));
        assert_ne!(en.tooltip, ru.tooltip);
    }

    /// 混合行按实际高度累加；屏幕上下各留 6pt 后不足一行时只显示汇总。
    #[test]
    fn mixed_earbud_rows_fit_safe_height() {
        let mut state = State::demo();
        for (index, height) in [(0, 74.0), (1, 91.0), (2, 108.0)] {
            let content = TooltipContent::of(&state);
            assert_eq!(tooltip_visible_rows(&content.rows, height), 2);
            assert_eq!(tooltip_visible_rows(&content.rows, height - 1.0), 1);
            assert_eq!(tooltip_image(&content, 2).size().height, height);
            if index < 2 {
                state.rows[index].battery.as_mut().unwrap().earbuds =
                    EarbudLevels::new(Some(81), Some(9));
            }
        }
        let content = TooltipContent::of(&state);
        assert_eq!(tooltip_visible_rows(&content.rows, 96.0 - 12.0), 1);
        assert_eq!(tooltip_visible_rows(&content.rows, 95.0 - 12.0), 0);
        assert_eq!(tooltip_image(&content, 0).size().height, 36.0);
        assert_eq!(tooltip_image(&content, 1).size().height, 84.0);
    }

    /// 两侧独立着色，单耳缺失只显示占位，离线或未知百分比不保留明细。
    #[test]
    fn tooltip_earbuds_follow_online_percentage() {
        let mut state = State::demo();
        let skin = Skin {
            dark: false,
            glass: 0,
        };
        state.rows[0].battery.as_mut().unwrap().earbuds = EarbudLevels::new(Some(81), Some(9));
        state.rows[1].battery.as_mut().unwrap().earbuds = EarbudLevels::new(None, Some(79));
        let content = TooltipContent::of(&state);
        let both = earbud_text(content.rows[0].earbuds.unwrap());
        assert_eq!(both[1].ink(skin), BatteryTone::Normal.palette(false).0);
        assert_eq!(both[4].ink(skin), BatteryTone::Critical.palette(false).0);
        let one = earbud_text(content.rows[1].earbuds.unwrap());
        assert_eq!(one[1].text, "—");
        assert_eq!(one[1].ink(skin), skin.sub_rgb());
        assert_eq!(one[4].text, "79%");
        state.rows[0].error = Some("offline".into());
        state.rows[1].battery.as_mut().unwrap().percentage_known = false;
        assert!(
            TooltipContent::of(&state)
                .rows
                .iter()
                .all(|r| r.earbuds.is_none())
        );
    }

    #[test]
    fn hover_tooltip_layout_and_retina_rendering_match_windows_card() {
        use objc2_app_kit::{NSAppearanceNameAqua, NSAppearanceNameDarkAqua};

        let rows = TooltipContent::of(&State::demo()).rows;
        assert_eq!(tooltip_visible_rows(&rows, 800.0), 2);
        let many = vec![rows[0].clone(); 12];
        assert_eq!(tooltip_visible_rows(&many, 800.0), TOOLTIP_MAX_ROWS);
        assert_eq!(
            tooltip_frame(
                [1340.0, 900.0, 24.0, 24.0],
                [0.0, 0.0, 1440.0, 900.0],
                [200.0, 74.0]
            ),
            [1234.0, 820.0, 200.0, 74.0]
        );

        let mut state = State::demo();
        state.prefs.theme = Theme::Auto;
        let content = TooltipContent::of(&state);
        assert_eq!(content.rows.len(), 2);
        assert_eq!(content.rows[0].value, "72%");
        assert_eq!(content.rows[1].value, "35%");
        assert_eq!(content.rows[1].tone, BatteryTone::Charging);

        let image = tooltip_image(&content, content.rows.len());
        let size = image.size();
        assert!(size.width >= TOOLTIP_MIN_WIDTH && size.width <= TOOLTIP_MAX_WIDTH);
        assert_eq!(
            size.height,
            2.0 * TOOLTIP_INSET_Y + 2.0 * TOOLTIP_ROW_HEIGHT
        );

        for (appearance, bg_rgb) in [
            (unsafe { NSAppearanceNameAqua }, [0xf5, 0xf8, 0xfc]),
            (unsafe { NSAppearanceNameDarkAqua }, [0x20, 0x26, 0x34]),
        ] {
            let bitmap = render_at_2x(&image, appearance);
            assert!(has_pixel(&bitmap, 20..60, 10..30, Some(bg_rgb)));
        }

        let empty = TooltipContent::of(&State::default());
        let empty_img = tooltip_image(&empty, 0);
        assert!(empty_img.size().width >= TOOLTIP_MIN_WIDTH);
        assert_eq!(
            empty_img.size().height,
            2.0 * TOOLTIP_INSET_Y + TOOLTIP_ROW_HEIGHT
        );
    }

    #[test]
    fn apple_mobile_device_falls_back_to_bluetooth_icon_not_mouse() {
        use battery_protocol::{
            BatteryCapability, Charge, ConnectionKind, Descriptor, DeviceIdentity, ModelSource,
            Reading, Source,
        };
        let mut state = State::default();
        let device = Descriptor {
            id: "apple-mobile:test-udid".into(),
            name: "My iPhone".into(),
            kind: Kind::Bluetooth,
            legacy_ids: vec![],
            generic_name: None,
            identity: Some(DeviceIdentity {
                connection: ConnectionKind::Usb,
                battery: BatteryCapability::Present,
                model_key: Some("iPhone17,1".into()),
                model_source: Some(ModelSource::ProtocolIdentity),
                ..Default::default()
            }),
        };
        state.prefs.bluetooth.insert(device.id.clone());
        state.rows.push(crate::model::Row {
            device,
            battery: Reading::new(82, Charge::Discharging, Source::AppleMobile),
            error: None,
            sampled: 1,
            held: false,
        });
        let presentation = MenuBarPresentation::of(&state);
        assert_eq!(presentation.pinned_online.len(), 1);
        assert_eq!(presentation.pinned_online[0].icon, DeviceIcon::Bluetooth);
    }
}
