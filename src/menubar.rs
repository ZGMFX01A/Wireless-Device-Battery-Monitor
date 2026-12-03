// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#![cfg(target_os = "macos")]

use crate::{
    device_display::DeviceIcon,
    model::{Priority, State, Style, TaskbarLayout},
    view::{
        locale,
        strings::{Locale, label},
    },
};
use async_channel::Sender;
use battery_protocol::{Charge, Kind};
use block2::RcBlock;
use objc2::{
    AnyThread, DefinedClass, MainThreadMarker, MainThreadOnly, Message, define_class, msg_send,
    rc::{Retained, Weak},
    runtime::{AnyObject, Bool},
    sel,
};
use objc2_app_kit::{
    NSAppearance, NSApplication, NSAttributedStringNSStringDrawing, NSBitmapFormat,
    NSBitmapImageRep, NSColor, NSDeviceRGBColorSpace, NSEventMask, NSEventType, NSFont,
    NSFontAttributeName, NSFontWeightBold, NSFontWeightMedium, NSFontWeightSemibold,
    NSForegroundColorAttributeName, NSImage, NSImageCacheMode, NSImageSymbolConfiguration, NSMenu,
    NSMenuItem, NSStatusBar, NSStatusBarButton, NSStatusItem, NSStringDrawing,
    NSVariableStatusItemLength,
};
use objc2_foundation::{
    NSArray, NSAttributedString, NSDictionary, NSObject, NSPoint, NSRect, NSSize, NSString,
};
use std::cell::{Cell, RefCell};

const MAX_MENUBAR_ITEMS: usize = 4;
const BAR_HEIGHT: f64 = 22.0;
const BATTERY_SIZE: f64 = 18.0;
const DEVICE_WIDTH: f64 = 13.0;
const ICON_GAP: f64 = 2.0;
const ITEM_WIDTH: f64 = DEVICE_WIDTH + ICON_GAP + BATTERY_SIZE;
const ITEM_SPACING: f64 = 7.0;
const STRIP_PADDING: f64 = 2.0;
const STACKED_MIN_WIDTH: f64 = 18.0;
const STACKED_SPACING: f64 = 5.0;

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct MenuBarItem {
    pub icon: DeviceIcon,
    pub icon_color: Option<u32>,
    pub percent: Option<u8>,
    pub charging: bool,
}

pub(crate) struct MenuBarPresentation {
    pub pinned_online: Vec<MenuBarItem>,
    pub primary_percent: Option<u8>,
    pub primary_charging: bool,
    pub tooltip: String,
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
                    .unwrap_or(DeviceIcon::Mouse),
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
        let tooltip = if menu_devices.is_empty() {
            label(locale, "tray.menu.no_device").into()
        } else {
            menu_devices.join("\n")
        };
        Self {
            pinned_online,
            primary_percent,
            primary_charging,
            tooltip,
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

fn draw_device_symbol(item: &MenuBarItem, dark: bool, bounds: NSRect, stacked: bool) {
    let name = match item.icon {
        DeviceIcon::Mouse => "computermouse",
        DeviceIcon::Keyboard => "keyboard",
        DeviceIcon::Headset => "headphones",
        DeviceIcon::Gamepad => "gamecontroller",
        DeviceIcon::Bluetooth => "dot.radiowaves.left.and.right",
        DeviceIcon::Receiver24g => "antenna.radiowaves.left.and.right",
    };
    let Some(symbol) = NSImage::imageWithSystemSymbolName_accessibilityDescription(
        &NSString::from_str(name),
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

fn stacked_label(item: &MenuBarItem) -> String {
    match (item.charging, item.percent) {
        (true, Some(pct)) => format!("⚡{pct}"),
        (false, Some(pct)) => format!("{pct}"),
        (true, None) => "⚡".into(),
        (false, None) => "--".into(),
    }
}

fn stacked_label_color(item: &MenuBarItem, low_threshold: u8, dark: bool) -> Retained<NSColor> {
    if item.charging {
        rgb_color(if dark { 0x34d399 } else { 0x059669 })
    } else if low_threshold > 0 && item.percent.is_some_and(|pct| pct <= low_threshold) {
        rgb_color(if dark { 0xf87171 } else { 0xdc2626 })
    } else {
        menu_bar_ink(dark)
    }
}

fn status_image(presentation: &MenuBarPresentation) -> Retained<NSImage> {
    let items = presentation.pinned_online.clone();
    let style = presentation.style.clone();
    let low_threshold = presentation.low_threshold;
    let (percent, charging) = items.first().map_or(
        (presentation.primary_percent, presentation.primary_charging),
        |item| (item.percent, item.charging),
    );
    let stacked = (items.len() >= 2 && presentation.layout == TaskbarLayout::Stacked).then(|| {
        let font = NSFont::monospacedDigitSystemFontOfSize_weight(8.5, unsafe { NSFontWeightBold });
        // The font attribute takes an NSFont.
        let attrs =
            unsafe { NSDictionary::from_slices(&[NSFontAttributeName], &[&*font as &AnyObject]) };
        let labels: Vec<_> = items
            .iter()
            .map(|item| {
                // Request text presentation so the bolt uses the charging ink.
                let text = NSString::from_str(&stacked_label(item).replace('⚡', "⚡\u{fe0e}"));
                let size = unsafe { text.sizeWithAttributes(Some(&attrs)) };
                (text, size, size.width.max(STACKED_MIN_WIDTH).ceil())
            })
            .collect();
        (font, labels)
    });
    let width = match items.len() {
        0 | 1 => BAR_HEIGHT,
        len => {
            let (items_width, spacing) =
                stacked
                    .as_ref()
                    .map_or((len as f64 * ITEM_WIDTH, ITEM_SPACING), |(_, labels)| {
                        (
                            labels.iter().map(|(_, _, width)| width).sum(),
                            STACKED_SPACING,
                        )
                    });
            2.0 * STRIP_PADDING + items_width + (len - 1) as f64 * spacing
        }
    };
    let handler = RcBlock::new(move |rect: NSRect| {
        let dark = NSAppearance::currentDrawingAppearance()
            .name()
            .to_string()
            .contains("Dark");
        let center_y = rect.origin.y + rect.size.height / 2.0;
        let battery_rect = |x| {
            NSRect::new(
                NSPoint::new(x, center_y - BATTERY_SIZE / 2.0),
                NSSize::new(BATTERY_SIZE, BATTERY_SIZE),
            )
        };
        if items.len() <= 1 {
            let x = rect.origin.x + (rect.size.width - BATTERY_SIZE) / 2.0;
            draw_battery(percent, charging, &style, dark, battery_rect(x));
        } else if let Some((font, labels)) = &stacked {
            let mut x = rect.origin.x + STRIP_PADDING;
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
                let color = stacked_label_color(item, low_threshold, dark);
                // Each attribute value has the class required by its key.
                let label = unsafe {
                    let attrs = NSDictionary::from_slices(
                        &[NSFontAttributeName, NSForegroundColorAttributeName],
                        &[&**font as &AnyObject, &*color as &AnyObject],
                    );
                    NSAttributedString::initWithString_attributes(
                        NSAttributedString::alloc(),
                        text,
                        Some(&attrs),
                    )
                };
                label.drawAtPoint(NSPoint::new(
                    x + (width - size.width) / 2.0,
                    rect.origin.y + (0.5 + 11.0 - size.height) / 2.0,
                ));
                x += width + STACKED_SPACING;
            }
        } else {
            let mut x = rect.origin.x + STRIP_PADDING;
            for item in &items {
                draw_device_symbol(
                    item,
                    dark,
                    NSRect::new(
                        NSPoint::new(x, rect.origin.y),
                        NSSize::new(DEVICE_WIDTH, rect.size.height),
                    ),
                    false,
                );
                draw_battery(
                    item.percent,
                    item.charging,
                    &style,
                    dark,
                    battery_rect(x + DEVICE_WIDTH + ICON_GAP),
                );
                x += ITEM_WIDTH + ITEM_SPACING;
            }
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
}

define_class!(
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[ivars = HandlerIvars]
    struct MenuHandler;

    impl MenuHandler {
        #[unsafe(method(handleClick:))]
        fn handle_click(&self, button: &NSStatusBarButton) {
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
}

impl MenuBar {
    pub(crate) fn new(mtm: MainThreadMarker, tx: Sender<MenuAction>, state: &State) -> Self {
        let item = NSStatusBar::systemStatusBar().statusItemWithLength(NSVariableStatusItemLength);
        let handler = MenuHandler::alloc(mtm).set_ivars(HandlerIvars {
            tx,
            presentation: RefCell::new(MenuBarPresentation::of(state)),
            item: Weak::from(&item),
            showing_menu: Cell::new(false),
        });
        let handler: Retained<MenuHandler> = unsafe { objc2::msg_send![super(handler), init] };
        if let Some(button) = item.button(mtm) {
            handler.configure_button(&button);
        }
        Self { item, handler }
    }

    pub(crate) fn update(&self, state: &State) {
        let p = MenuBarPresentation::of(state);
        if let Some(button) = self.item.button(self.handler.mtm()) {
            let image = status_image(&p);
            button.setImage(Some(&image));
            button.setTitle(&NSString::from_str(""));
            button.setToolTip(Some(&NSString::from_str(&p.tooltip)));
        }
        self.handler.ivars().presentation.replace(p);
    }
}

impl Drop for MenuBar {
    fn drop(&mut self) {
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
        for (count, inline_width, max_stacked_width) in [(4, 157.0, 105.0), (2, 77.0, 53.0)] {
            presentation.pinned_online.truncate(count);
            presentation.layout = TaskbarLayout::Stacked;
            let stacked = status_image(&presentation).size();
            presentation.layout = TaskbarLayout::Inline;
            let inline = status_image(&presentation).size();
            assert_eq!(inline, NSSize::new(inline_width, 22.0));
            assert_eq!(stacked.height, 22.0);
            assert!(stacked.width < inline.width);
            assert!(stacked.width <= max_stacked_width);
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
        assert_eq!(stacked_label(&item), "⚡85");
        item.percent = None;
        assert_eq!(stacked_label(&item), "⚡");
        item.charging = false;
        assert_eq!(stacked_label(&item), "--");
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
            assert!(has_pixel(&bitmap, 84..110, 0..44, Some(ink)));
            for x in [34, 114, 194, 274] {
                assert!(has_pixel(&bitmap, x..x + 36, 0..44, None));
            }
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
            assert_eq!(image.size(), NSSize::new(77.0, 22.0));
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
}
