// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

#![cfg(target_os = "macos")]

use super::{AppError, migrate_alerts, notify_level, read_alerts, save_alerts};
use crate::{
    menubar::{MenuAction, MenuBar},
    model::{Command, InstalledReleaseNotes, Mode, Notice, Prefs, State},
    service::{Service, Signals},
    update::{
        self, Failure, Status, Updates,
        schedule::{Action, Schedule},
    },
    view::{HostedPanel, locale, strings::label},
};
use battery_protocol::Charge;
use block2::RcBlock;
use objc2::{
    MainThreadMarker, msg_send,
    rc::{Retained, autoreleasepool},
    runtime::{AnyClass, AnyObject, Bool},
};
use objc2_app_kit::{
    NSApplication, NSApplicationActivationPolicy, NSWorkspace, NSWorkspaceDidWakeNotification,
    NSWorkspaceWillSleepNotification,
};
use objc2_core_foundation::{
    CFAbsoluteTimeGetCurrent, CFRetained, CFRunLoop, CFRunLoopTimer, CFString,
    kCFRunLoopDefaultMode,
};
use objc2_foundation::{NSBundle, NSError, NSNotification, NSNotificationCenter, NSString};
use std::{
    cell::Cell,
    collections::BTreeMap,
    ffi::c_void,
    fs::{File, OpenOptions},
    io,
    os::fd::AsRawFd,
    path::Path,
    ptr::{NonNull, null},
    rc::Rc,
    sync::{Arc, Mutex, mpsc},
    thread,
    time::{Duration, Instant},
};

struct InstanceLock {
    _file: File,
}

impl InstanceLock {
    fn acquire(dir: &Path) -> Result<Self, AppError> {
        let io_error = |e: io::Error| AppError::Startup(format!("Instance lock: {e}"));
        std::fs::create_dir_all(dir).map_err(io_error)?;
        let file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(false)
            .open(dir.join(".instance.lock"))
            .map_err(io_error)?;
        loop {
            if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
                return Ok(Self { _file: file });
            }
            let error = io::Error::last_os_error();
            match error.raw_os_error() {
                Some(libc::EWOULDBLOCK) => return Err(AppError::AlreadyRunning),
                Some(libc::EINTR) => (),
                _ => return Err(io_error(error)),
            }
        }
    }
}

type HidCallback = unsafe extern "C" fn(*const c_void, i32, *mut c_void, *mut c_void);

#[link(name = "IOKit", kind = "framework")]
unsafe extern "C" {
    fn IOHIDManagerCreate(allocator: *const c_void, options: u32) -> *mut c_void;
    fn IOHIDManagerSetDeviceMatching(manager: *mut c_void, matching: *const c_void);
    fn IOHIDManagerRegisterDeviceMatchingCallback(
        manager: *mut c_void,
        callback: HidCallback,
        context: *const c_void,
    );
    fn IOHIDManagerRegisterDeviceRemovalCallback(
        manager: *mut c_void,
        callback: HidCallback,
        context: *const c_void,
    );
    fn IOHIDManagerScheduleWithRunLoop(manager: *mut c_void, run_loop: &CFRunLoop, mode: &CFString);
    fn IOHIDManagerUnscheduleFromRunLoop(
        manager: *mut c_void,
        run_loop: &CFRunLoop,
        mode: &CFString,
    );
    fn IOHIDManagerOpen(manager: *mut c_void, options: u32) -> i32;
    fn IOHIDManagerClose(manager: *mut c_void, options: u32) -> i32;
}

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFRelease(object: *const c_void);
}

struct HotplugContext {
    arm_at: Cell<Option<Instant>>,
    pending: Rc<Cell<bool>>,
    timer: CFRetained<CFRunLoopTimer>,
}

unsafe extern "C" fn on_hid_change(
    context: *const c_void,
    result: i32,
    _: *mut c_void,
    _: *mut c_void,
) {
    if result != 0 {
        eprintln!("HID device notification failed: {result:#x}");
        return;
    }
    let context = unsafe { &*context.cast::<HotplugContext>() };
    if context
        .arm_at
        .get()
        .is_some_and(|time| Instant::now() >= time)
    {
        context.pending.set(true);
        context
            .timer
            .set_next_fire_date(CFAbsoluteTimeGetCurrent() + 0.25);
    }
}

struct HotplugRunLoop(CFRetained<CFRunLoop>);

// CFRunLoopPerformBlock and CFRunLoopWakeUp support cross-thread calls.
// The manager and timer are accessed only by the run loop's owning thread.
unsafe impl Send for HotplugRunLoop {}

impl HotplugRunLoop {
    fn stop(&self) {
        // A queued stop also handles shutdown before the thread enters CFRunLoopRun.
        let stop = RcBlock::new(|| {
            if let Some(run_loop) = CFRunLoop::current() {
                run_loop.stop();
            }
        });
        unsafe {
            self.0
                .perform_block(kCFRunLoopDefaultMode.map(|mode| mode.as_ref()), Some(&stop))
        };
        self.0.wake_up();
    }
}

struct HidHotplugWatcher {
    run_loop: HotplugRunLoop,
    worker: Option<thread::JoinHandle<()>>,
}

impl HidHotplugWatcher {
    fn start(service: Arc<Service>) -> Result<Self, String> {
        let (ready, started) = mpsc::sync_channel(0);
        let worker = thread::Builder::new()
            .name("hid-hotplug".into())
            .spawn(move || {
                autoreleasepool(|_| {
                    if let Err(error) = Self::watch(service, &ready) {
                        eprintln!("HID device notifications: {error}");
                    }
                });
            })
            .map_err(|e| e.to_string())?;
        match started.recv() {
            Ok(run_loop) => Ok(Self {
                run_loop,
                worker: Some(worker),
            }),
            Err(_) => {
                if worker.join().is_err() {
                    eprintln!("HID notification thread panicked");
                }
                Err("HID watcher did not start".into())
            }
        }
    }

    fn watch(
        service: Arc<Service>,
        ready: &mpsc::SyncSender<HotplugRunLoop>,
    ) -> Result<(), String> {
        let run_loop = CFRunLoop::current().ok_or("No Core Foundation run loop")?;
        let mode = unsafe { kCFRunLoopDefaultMode }.ok_or("No default run loop mode")?;
        let pending = Rc::new(Cell::new(false));
        let debounce = RcBlock::new({
            let pending = pending.clone();
            move |_: *mut CFRunLoopTimer| {
                if pending.replace(false) {
                    service.device_changed();
                }
            }
        });
        // Park the timer until a callback schedules or reschedules it.
        const PARKED_INTERVAL: f64 = 86_400.0;
        let timer = unsafe {
            CFRunLoopTimer::with_handler(
                None,
                CFAbsoluteTimeGetCurrent() + PARKED_INTERVAL,
                PARKED_INTERVAL,
                0,
                0,
                Some(&debounce),
            )
        }
        .ok_or("Could not create HID debounce timer")?;
        let manager = unsafe { IOHIDManagerCreate(null(), 0) };
        if manager.is_null() {
            return Err("Could not create IOHIDManager".into());
        }
        let context = HotplugContext {
            arm_at: Cell::new(None),
            pending,
            timer,
        };
        let context_ptr = (&context as *const HotplugContext).cast();
        let opened = unsafe {
            IOHIDManagerSetDeviceMatching(manager, null());
            IOHIDManagerRegisterDeviceMatchingCallback(manager, on_hid_change, context_ptr);
            IOHIDManagerRegisterDeviceRemovalCallback(manager, on_hid_change, context_ptr);
            IOHIDManagerScheduleWithRunLoop(manager, &run_loop, mode);
            IOHIDManagerOpen(manager, 0)
        };
        if opened == 0 {
            context
                .arm_at
                .set(Some(Instant::now() + Duration::from_secs(1)));
            run_loop.add_timer(Some(&context.timer), Some(mode));
            if ready.send(HotplugRunLoop(run_loop.clone())).is_ok() {
                CFRunLoop::run();
            }
            context.timer.invalidate();
        }
        let closed = unsafe {
            IOHIDManagerUnscheduleFromRunLoop(manager, &run_loop, mode);
            let closed = IOHIDManagerClose(manager, 0);
            CFRelease(manager);
            closed
        };
        if opened != 0 {
            return Err(format!("IOHIDManagerOpen failed: {opened:#x}"));
        }
        if closed != 0 {
            return Err(format!("IOHIDManagerClose failed: {closed:#x}"));
        }
        Ok(())
    }
}

impl Drop for HidHotplugWatcher {
    fn drop(&mut self) {
        self.run_loop.stop();
        if let Some(worker) = self.worker.take()
            && worker.join().is_err()
        {
            eprintln!("HID notification thread panicked");
        }
    }
}

struct PowerObserver {
    center: Retained<NSNotificationCenter>,
    observers: [Option<Retained<AnyObject>>; 2],
}

impl PowerObserver {
    fn new(signals: Arc<Signals>) -> Self {
        let center = NSWorkspace::sharedWorkspace().notificationCenter();
        let observers = unsafe {
            [
                (NSWorkspaceWillSleepNotification, 4),
                (NSWorkspaceDidWakeNotification, 18),
            ]
            .map(|(name, code)| {
                let signals = signals.clone();
                let block = RcBlock::new(move |_: NonNull<NSNotification>| signals.power(code));
                // The generated binding requires the optional NSOperation feature.
                let observer: Option<Retained<AnyObject>> = msg_send![&center,
                    addObserverForName: name,
                    object: None::<&AnyObject>,
                    queue: None::<&AnyObject>,
                    usingBlock: &*block,
                ];
                if observer.is_none() {
                    eprintln!("Unable to observe workspace notification {name}");
                }
                observer
            })
        };
        Self { center, observers }
    }
}

impl Drop for PowerObserver {
    fn drop(&mut self) {
        for observer in self.observers.iter().flatten() {
            unsafe { self.center.removeObserver(observer) };
        }
    }
}

enum NotificationAccess {
    Unrequested,
    Pending(Vec<(String, String)>),
    Granted,
    Denied,
}

static NOTIFICATION_ACCESS: Mutex<NotificationAccess> = Mutex::new(NotificationAccess::Unrequested);

fn notification_center() -> Option<Retained<AnyObject>> {
    let class = AnyClass::get(c"UNUserNotificationCenter")?;
    unsafe { msg_send![class, currentNotificationCenter] }
}

fn post_low_battery_notification(title: &str, body: &str) {
    if NSBundle::mainBundle().bundleIdentifier().is_none() {
        return;
    }
    let mut access = NOTIFICATION_ACCESS.lock().unwrap();
    match &mut *access {
        NotificationAccess::Granted => {
            drop(access);
            deliver_notification(title, body);
            return;
        }
        NotificationAccess::Pending(queue) => {
            queue.push((title.into(), body.into()));
            return;
        }
        NotificationAccess::Denied => return,
        NotificationAccess::Unrequested => (),
    }
    // Keep the framework loaded for the lifetime of its registered Objective-C classes.
    let framework = unsafe {
        libc::dlopen(
            c"/System/Library/Frameworks/UserNotifications.framework/UserNotifications".as_ptr(),
            libc::RTLD_LAZY | libc::RTLD_LOCAL,
        )
    };
    if framework.is_null() {
        eprintln!("Unable to load the UserNotifications framework");
        *access = NotificationAccess::Denied;
        return;
    }
    let Some(center) = notification_center() else {
        eprintln!("User notification center unavailable");
        *access = NotificationAccess::Denied;
        return;
    };
    *access = NotificationAccess::Pending(vec![(title.into(), body.into())]);
    drop(access);
    let completion = RcBlock::new(|granted: Bool, error: *mut NSError| {
        if let Some(error) = unsafe { error.as_ref() } {
            eprintln!(
                "Notification authorization failed: {}",
                error.localizedDescription()
            );
        }
        let next = if granted.as_bool() {
            NotificationAccess::Granted
        } else {
            NotificationAccess::Denied
        };
        let previous = std::mem::replace(&mut *NOTIFICATION_ACCESS.lock().unwrap(), next);
        if granted.as_bool()
            && let NotificationAccess::Pending(queue) = previous
        {
            for (title, body) in queue {
                deliver_notification(&title, &body);
            }
        }
    });
    // UNAuthorizationOptionSound | UNAuthorizationOptionAlert.
    let options = (1usize << 1) | (1 << 2);
    unsafe {
        let _: () = msg_send![&center, requestAuthorizationWithOptions: options, completionHandler: &*completion];
    }
}

fn deliver_notification(title: &str, body: &str) {
    let Some(center) = notification_center() else {
        eprintln!("User notification center unavailable");
        return;
    };
    let (Some(content_class), Some(request_class)) = (
        AnyClass::get(c"UNMutableNotificationContent"),
        AnyClass::get(c"UNNotificationRequest"),
    ) else {
        eprintln!("User notification classes unavailable");
        return;
    };
    unsafe {
        let content: Option<Retained<AnyObject>> = msg_send![content_class, new];
        let Some(content) = content else {
            eprintln!("Could not create user notification content");
            return;
        };
        let _: () = msg_send![&content, setTitle: &*NSString::from_str(title)];
        let _: () = msg_send![&content, setBody: &*NSString::from_str(body)];
        let request: Option<Retained<AnyObject>> = msg_send![request_class,
            requestWithIdentifier: &*NSString::from_str(body),
            content: &*content,
            trigger: None::<&AnyObject>,
        ];
        let Some(request) = request else {
            eprintln!("Could not create user notification request");
            return;
        };
        let completion = RcBlock::new(|error: *mut NSError| {
            if let Some(error) = error.as_ref() {
                eprintln!(
                    "Unable to post notification: {}",
                    error.localizedDescription()
                );
            }
        });
        let _: () = msg_send![&center, addNotificationRequest: &*request, withCompletionHandler: &*completion];
    }
}

enum Event {
    Data,
    Menu(MenuAction),
    Command(Command),
    UpdateTick,
}

fn load_release_notes(service: &Service, wake: impl Fn() + Send + Sync + 'static) {
    let version = env!("APP_VERSION");
    let (show, seen) = {
        let state = service.state.lock().unwrap();
        (
            state.prefs.show_release_notes_on_update,
            state.prefs.last_seen_release_notes_version.clone(),
        )
    };
    if seen == version {
        return;
    }
    if show
        && (update::has_installed_update_record(version)
            || (!seen.is_empty() && update::is_newer_version(version, &seen)))
    {
        let notes = update::load_installed_release_notes(version);
        let fetch = notes.is_none();
        service.state.lock().unwrap().installed_release_notes =
            Some(notes.unwrap_or_else(|| InstalledReleaseNotes {
                version: version.into(),
                ..Default::default()
            }));
        if fetch {
            update::fetch_installed_release_notes_async(
                version.into(),
                service.state.clone(),
                wake,
            );
        }
    } else if (!show || seen.is_empty())
        && let Err(error) = service.command(Command::MarkReleaseNotesSeen(version.into()))
    {
        eprintln!("Unable to record release notes version: {error}");
    }
}

fn check_alerts(state: &State, alerts: &mut BTreeMap<String, u8>) {
    let mut changed = migrate_alerts(alerts, &state.candidates);
    for row in &state.rows {
        let Some(reading) = row.battery else { continue };
        if row.error.is_some()
            || !reading.percentage_known
            || matches!(reading.charge, Charge::Charging | Charge::Full)
        {
            continue;
        }
        let old = alerts.get(&row.device.id).copied();
        let (next, notify) = notify_level(old, reading.raw, state.prefs.low);
        if let Some(value) = next.filter(|_| next != old) {
            alerts.insert(row.device.id.clone(), value);
            changed = true;
        }
        if notify {
            post_low_battery_notification(
                label(locale(&state.prefs), "settings.low_battery.title"),
                &format!("{} · {}%", state.row_name(row), reading.raw),
            );
        }
    }
    if changed && let Err(error) = save_alerts(alerts) {
        eprintln!("Notification persistence: {error}");
    }
}

fn install_unavailable(service: &Service) {
    let mut state = service.state.lock().unwrap();
    state.note = Some(Notice::UpdateFailed(Failure::Install));
    state.update = Status::Error(Failure::Install);
}

pub fn run(demo: bool) -> Result<(), AppError> {
    let mut alerts = BTreeMap::new();
    let (_lock, prefs) = if demo {
        (None, Prefs::default())
    } else {
        let path = Prefs::path()?;
        let dir = path.parent().ok_or("Invalid preferences path".to_owned())?;
        let lock = InstanceLock::acquire(dir)?;
        match read_alerts(dir) {
            Ok(history) => alerts = history,
            Err(error) if error.kind() == io::ErrorKind::NotFound => (),
            Err(error) => eprintln!("Unable to read notification history: {error}"),
        }
        (Some(lock), Prefs::load(&path)?)
    };

    let (tx, rx) = async_channel::unbounded();
    let wake = {
        let tx = tx.clone();
        move || {
            let _ = tx.try_send(Event::Data);
        }
    };
    let service = Arc::new(Service::start(prefs, demo, wake.clone()));
    if !demo {
        match crate::startup::enabled() {
            Ok(enabled) => service.state.lock().unwrap().autostart = enabled,
            Err(error) => {
                eprintln!("Unable to read launch-at-startup status: {error}");
                service.state.lock().unwrap().note = Some(Notice::AutostartStatusFailed);
            }
        }
        load_release_notes(&service, wake.clone());
    }
    let mut updater = Updates::new(service.state.clone(), demo, wake.clone());
    let mut schedule = Schedule::new(
        !demo && service.state.lock().unwrap().prefs.auto_update,
        std::env::var_os("WDBM_UPDATE_ROLLED_BACK").is_some(),
        Instant::now(),
    );
    let hotplug = if demo {
        None
    } else {
        match HidHotplugWatcher::start(service.clone()) {
            Ok(watcher) => Some(watcher),
            Err(error) => {
                eprintln!("{error}; device polling remains active");
                None
            }
        }
    };
    let (command_tx, command_rx) = mpsc::channel();
    let command_events = tx.clone();
    thread::Builder::new()
        .name("panel-commands".into())
        .spawn(move || {
            for command in command_rx {
                if command_events.try_send(Event::Command(command)).is_err() {
                    break;
                }
            }
        })
        .map_err(|e| AppError::Startup(format!("Panel command bridge: {e}")))?;

    let mtm = MainThreadMarker::new().ok_or("macOS host requires the main thread".to_owned())?;
    crate::view::application().run(move |cx| {
        crate::entry::register(cx);
        if !NSApplication::sharedApplication(mtm)
            .setActivationPolicy(NSApplicationActivationPolicy::Accessory)
        {
            eprintln!("Unable to set accessory activation policy");
        }
        let power = (!demo).then(|| PowerObserver::new(service.signals.clone()));
        let (menu_tx, menu_rx) = async_channel::unbounded();
        let initial = service.state.lock().unwrap().clone();
        let menubar = MenuBar::new(mtm, menu_tx, &initial);
        menubar.update(&initial);

        let executor = cx.background_executor().clone();
        let menu_events = tx.clone();
        let menu_bridge = executor.spawn(async move {
            while let Ok(action) = menu_rx.recv().await {
                if menu_events.try_send(Event::Menu(action)).is_err() {
                    break;
                }
            }
        });
        let ticker = (!demo).then(|| {
            let timer = executor.clone();
            executor.spawn(async move {
                loop {
                    timer.timer(Duration::from_secs(60)).await;
                    if tx.try_send(Event::UpdateTick).is_err() {
                        break;
                    }
                }
            })
        });
        wake();

        cx.spawn(async move |cx| {
            let mut panel: Option<HostedPanel> = None;
            while let Ok(event) = rx.recv().await {
                let command = match event {
                    Event::Data | Event::UpdateTick => {
                        let state = service.state.lock().unwrap().clone();
                        if !demo {
                            match schedule.tick(
                                state.prefs.auto_update,
                                updater.is_busy(),
                                &state.update,
                                Instant::now(),
                            ) {
                                Some(Action::Check) => updater.automatic_check(),
                                Some(Action::Download) => updater.run(true),
                                Some(Action::Install) => {
                                    install_unavailable(&service);
                                    wake();
                                }
                                Some(Action::Cancel) => updater.cancel(),
                                None => (),
                            }
                        }
                        if matches!(event, Event::Data) {
                            menubar.update(&state);
                            if !demo {
                                check_alerts(&state, &mut alerts);
                            }
                            if let Some(window) = &panel
                                && !cx
                                    .update(|app| window.apply_state(app, state))
                                    .unwrap_or(false)
                            {
                                panel = None;
                            }
                        }
                        continue;
                    }
                    Event::Menu(MenuAction::ToggleFlyout(_) | MenuAction::OpenSettings) => {
                        let (mode, anchor) = match event {
                            Event::Menu(MenuAction::ToggleFlyout(anchor)) => (Mode::Flyout, anchor),
                            _ => (Mode::Settings, None),
                        };
                        let state = service.state.lock().unwrap().clone();
                        if cx
                            .update(|app| {
                                if let Some(window) = &panel
                                    && window.present(app, mode, anchor, state.clone())
                                {
                                    return;
                                }
                                panel =
                                    HostedPanel::open(app, mode, anchor, state, command_tx.clone());
                            })
                            .is_err()
                        {
                            break;
                        }
                        continue;
                    }
                    Event::Menu(MenuAction::Quit) => break,
                    Event::Menu(MenuAction::Refresh) => Command::Refresh,
                    Event::Menu(MenuAction::Scan) => Command::Scan,
                    Event::Menu(MenuAction::SetStyle(style)) => Command::SetStyle(style),
                    Event::Command(command) => command,
                };
                match command {
                    Command::CheckUpdate | Command::DownloadUpdate => {
                        schedule.manual(Instant::now());
                        updater.run(matches!(command, Command::DownloadUpdate));
                    }
                    Command::CancelUpdate => {
                        schedule.manual(Instant::now());
                        updater.cancel();
                    }
                    Command::OpenUpdate => {
                        if let Err(error) = updater.open_dir() {
                            eprintln!("Unable to open the update folder: {error}");
                            service.state.lock().unwrap().note = Some(Notice::UpdateFolderFailed);
                            wake();
                        }
                    }
                    Command::InstallUpdate => {
                        schedule.manual(Instant::now());
                        install_unavailable(&service);
                        wake();
                    }
                    Command::QuitGui => {
                        if let Some(window) = &panel
                            && cx.update(|app| window.hide(app)).is_err()
                        {
                            break;
                        }
                    }
                    Command::Presented(_)
                    | Command::Hidden(_)
                    | Command::Switched(_, _)
                    | Command::Ready => (),
                    command => {
                        if let Err(error) = service.command(command) {
                            eprintln!("Application command failed: {error}");
                            service.state.lock().unwrap().note = Some(Notice::OperationFailed);
                        }
                        wake();
                    }
                }
            }
            rx.close();
            drop((ticker, menu_bridge, menubar, power, hotplug, service));
            let _ = cx.update(|app| app.quit());
        })
        .detach();
    });
    Ok(())
}

pub fn report(error: AppError) {
    let key = match error {
        AppError::AlreadyRunning => "app.already_running",
        AppError::Startup(error) => {
            eprintln!("Application startup failed: {error}");
            "app.start_failed"
        }
        AppError::UpdateWorker(error) => {
            eprintln!("Update worker failed: {error}");
            "update.install_failed"
        }
        AppError::SmokeTest => "app.smoke_failed",
        AppError::UnknownOption => "app.unknown_option",
    };
    let prefs = Prefs::path()
        .and_then(|path| Prefs::load(&path))
        .unwrap_or_default();
    eprintln!("{}", label(locale(&prefs), key));
}
