// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#![cfg(target_os = "macos")]

use crate::{
    model::{State, Style},
    view::{
        locale,
        strings::{Locale, label},
    },
};
use async_channel::Sender;
use battery_protocol::Charge;
use objc2::{
    DefinedClass, MainThreadMarker, MainThreadOnly, Message, define_class, msg_send,
    rc::{Retained, Weak},
    sel,
};
use objc2_app_kit::{
    NSApplication, NSEventMask, NSEventType, NSImage, NSMenu, NSMenuItem, NSStatusBar,
    NSStatusBarButton, NSStatusItem, NSVariableStatusItemLength,
};
use objc2_foundation::{NSObject, NSString};
use std::cell::{Cell, RefCell};

pub(crate) struct MenuBarPresentation {
    pub title: String,
    pub symbol_name: &'static str,
    pub tooltip: String,
    pub menu_devices: Vec<String>,
    pub locale: Locale,
    pub style: Style,
}

impl MenuBarPresentation {
    pub(crate) fn of(state: &State) -> Self {
        let visible = |r: &crate::model::Row| state.prefs.taskbar_pinned(&r.device.id);
        let rows = || state.rows.iter().filter(|r| visible(r));
        let primary = state
            .selected()
            .filter(|r| visible(r))
            .or_else(|| rows().find(|r| r.battery.is_some()))
            .or_else(|| rows().next());
        let reading = primary.and_then(|r| r.battery);
        let percentage = reading.and_then(|b| b.percentage());
        let charging = reading.is_some_and(|b| b.charge == Charge::Charging);
        let title = match (charging, percentage) {
            (true, Some(pct)) if state.prefs.style != Style::Circle => format!("⚡{pct}%"),
            (_, Some(pct)) => format!("{pct}%"),
            (true, None) => "⚡".into(),
            (false, None) => String::new(),
        };
        let symbol_name = match (charging, percentage) {
            (true, _) => "battery.100percent.bolt",
            (_, Some(88..)) => "battery.100percent",
            (_, Some(63..)) => "battery.75percent",
            (_, Some(38..)) => "battery.50percent",
            (_, Some(13..)) => "battery.25percent",
            _ => "battery.0percent",
        };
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
            title,
            symbol_name,
            tooltip,
            menu_devices,
            locale,
            style: state.prefs.style.clone(),
        }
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
            let image = NSImage::imageWithSystemSymbolName_accessibilityDescription(
                &NSString::from_str(p.symbol_name),
                None,
            );
            if let Some(image) = &image {
                image.setTemplate(true);
            }
            button.setImage(image.as_deref());
            // NSImageLeft keeps both the SF Symbol and the percentage visible.
            const IMAGE_LEFT: usize = 2;
            unsafe {
                let _: () = msg_send![&button, setImagePosition: IMAGE_LEFT];
            }
            button.setTitle(&NSString::from_str(&p.title));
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
    use crate::model::Language;

    #[test]
    fn empty_state() {
        let p = MenuBarPresentation::of(&State::default());
        assert!(p.title.is_empty());
        assert_eq!(p.symbol_name, "battery.0percent");
        assert!(p.menu_devices.is_empty());
        assert_eq!(p.tooltip, label(p.locale, "tray.menu.no_device"));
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
        assert_eq!(p.title, "64%");
        assert_eq!(p.symbol_name, "battery.75percent");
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
        assert_eq!(p.title, "⚡");
        assert_eq!(p.symbol_name, "battery.100percent.bolt");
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
        assert!(
            p.title
                .ends_with(&format!("{}%", row.battery.unwrap().percentage().unwrap()))
        );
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
