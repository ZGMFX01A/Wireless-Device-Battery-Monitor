import AppKit
import SwiftUI
import UserNotifications

enum UpstreamIcon {
    private static let images: [String: NSImage] = {
        let names = DeviceCategory.allCases.map(\.icon) + ["refresh", "scan", "settings", "close", "update", "edit", "pin"]
        return names.reduce(into: [:]) { images, name in
            if let url = Bundle.main.url(forResource: name, withExtension: "svg"), let image = NSImage(contentsOf: url) {
                image.isTemplate = true
                images[name] = image
            }
        }
    }()

    static func image(_ name: String) -> NSImage {
        images[name] ?? NSImage(systemSymbolName: "battery.0percent", accessibilityDescription: nil) ?? NSImage()
    }
}

@MainActor
final class MenuBar: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let model: Monitor
    private let item: NSStatusItem?
    private let mode: LaunchMode
    private let launchReceipt: URL?
    private let updateFailed: Bool
    private var settingsWindow: NSWindow?
    private lazy var panel = DevicePanelWindow(contentRect: CGRect(origin: .zero, size: PanelPlacement.preferredSize),
                                              styleMask: [.borderless], backing: .buffered, defer: true)

    init(mode: LaunchMode) {
        self.mode = mode
        let demonstration = [.preview, .demoTray, .exerciseTray].contains(mode)
        model = Monitor(demonstration: demonstration)
        item = mode == .preview ? nil : NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if case .updateLaunch(let path) = mode { launchReceipt = URL(fileURLWithPath: path) }
        else { launchReceipt = nil }
        updateFailed = mode == .updateFailed
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !model.isDemonstration { UNUserNotificationCenter.current().delegate = self }
        panel.title = model.t("app.header_title")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = mode != .preview
        panel.level = mode == .preview ? .normal : .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let content = NSHostingView(rootView: BatteryPanel(model: model,
            close: { [weak self] in self?.closePanel() },
            openSettings: { [weak self] in self?.openSettings() }))
        content.sizingOptions = []
        panel.contentView = content
        item?.button?.target = self
        item?.button?.action = #selector(activate)
        item?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        model.redraw = { [weak self] in self?.redraw() }
        redraw()
        model.start()
        if mode == .preview {
            panel.cancel = { NSApp.terminate(nil) }
            showPreview()
        } else if mode == .exerciseTray {
            readExerciseCommands()
        }
        if updateFailed { model.reportInstallFailure() }
        if let launchReceipt, let notes = UpdateInstaller.acknowledgeLaunch(launchReceipt, from: Bundle.main.bundleURL) {
            model.recordReleaseNotes(notes)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.refreshSystemSettings() }
    func applicationWillTerminate(_ notification: Notification) { model.discardStagedUpdate() }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    private func redraw() {
        settingsWindow?.title = settingsWindowTitle
        guard let button = item?.button else { return }
        let displayed = model.menuDevices
        if displayed.isEmpty {
            button.title = ""
            button.image = NSImage(systemSymbolName: "battery.0percent", accessibilityDescription: nil)
        } else {
            button.title = ""
            let limit = displayed.first?.hasBatteryReading == true ? 3 : 1
            button.image = TrayDrawing.image(Array(displayed.prefix(limit)), total: displayed.count,
                                             preferences: model.preferences)
        }
        let entries = displayed.map { row in
            "\(model.t(model.preferences.category(row).label)) \(model.preferences.localizedName(row)) \(row.batteryLabel ?? model.t("mac.no_reading"))"
        }
        let emptyLabel: String
        if model.scanning {
            emptyLabel = "mac.scanning"
        } else if !model.devices.isEmpty && model.devices.allSatisfy({ !model.isPinned($0) }) {
            emptyLabel = "mac.tray.hidden"
        } else if !model.devices.isEmpty || !model.offlineDevices.isEmpty {
            emptyLabel = "mac.no_reading"
        } else {
            emptyLabel = "tray.menu.no_device"
        }
        let summary = entries.isEmpty ? model.t(emptyLabel) : entries.joined(separator: " · ")
        let description = model.deviceReadFeedback.map { model.t($0.label) + " · " + summary } ?? summary
        button.toolTip = description
        button.setAccessibilityLabel("\(model.t("app.header_title")) · \(description)")
    }

    @objc private func activate() {
        guard let button = item?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            closePanel()
            let menu = NSMenu()
            if let feedback = model.deviceReadFeedback {
                menu.addItem(NSMenuItem(title: model.t(feedback.label), action: nil, keyEquivalent: ""))
                menu.addItem(.separator())
            }
            for device in model.devices {
                let level = device.batteryLabel ?? model.t("mac.no_reading")
                let entry = NSMenuItem(title: "\(model.preferences.localizedName(device)) · \(level)", action: nil, keyEquivalent: "")
                entry.image = UpstreamIcon.image(model.preferences.category(device).icon)
                menu.addItem(entry)
            }
            if !model.devices.isEmpty { menu.addItem(.separator()) }
            let refresh = NSMenuItem(title: model.t("tray.menu.refresh_now"), action: #selector(refresh), keyEquivalent: "r")
            refresh.target = self
            menu.addItem(refresh)
            let settings = NSMenuItem(title: model.t("tray.settings"), action: #selector(openSettings), keyEquivalent: ",")
            settings.target = self
            menu.addItem(settings)
            let styles = NSMenu(title: model.t("tray.style"))
            for style in TrayStyle.allCases {
                let choice = NSMenuItem(title: model.t("settings.tray_style.\(style.rawValue)"), action: #selector(selectStyle(_:)), keyEquivalent: "")
                choice.target = self
                choice.representedObject = style.rawValue
                choice.state = model.preferences.style == style ? .on : .off
                styles.addItem(choice)
            }
            let styleSubmenu = NSMenuItem(title: styles.title, action: nil, keyEquivalent: "")
            styleSubmenu.submenu = styles
            menu.addItem(styleSubmenu)
            let clear = NSMenuItem(title: model.t("mac.clear_pins"), action: #selector(clearPins), keyEquivalent: "")
            clear.target = self
            clear.isEnabled = model.canClearPins
            menu.addItem(clear)
            let restore = NSMenuItem(title: model.t("mac.restore_pins"), action: #selector(restorePins), keyEquivalent: "")
            restore.target = self
            restore.isEnabled = model.canRestorePins
            menu.addItem(restore)
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: model.t("tray.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
        } else if panel.isVisible {
            closePanel()
        } else {
            showPanel(under: button)
        }
    }

    @objc private func refresh() { model.refreshKnownDevices() }
    @objc private func clearPins() { model.clearPins() }
    @objc private func restorePins() { model.restorePins() }

    @objc private func openSettings() {
        panel.orderOut(nil)
        model.panelPrompt = nil
        model.refreshSystemSettings()
        let window = settingsWindow ?? makeSettingsWindow()
        if !window.isVisible { placeSettingsWindow(window) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        model.prepareOpeningPrompt(settings: true)
    }

    private var settingsWindowTitle: String {
        let title = model.t("settings.title")
        return model.isDemonstration ? "\(title) · \(model.t("mac.discovery.demo"))" : title
    }

    private func makeSettingsWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: true)
        window.title = settingsWindowTitle
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = NSHostingView(rootView: SettingsContent(model: model))
        content.sizingOptions = []
        window.contentView = content
        settingsWindow = window
        return window
    }

    private func placeSettingsWindow(_ window: NSWindow) {
        guard let screen = item?.button?.window?.screen ?? NSScreen.main else { return }
        let container = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let stored = model.preferences.settingsWindowSize
        let chrome = window.frameRect(forContentRect: .zero).height
        let available = CGSize(width: container.width, height: max(1, container.height - chrome))
        let minSize = SettingsWindowSize.minimum
        let maxSize = SettingsWindowSize.maximum
        window.contentMinSize = CGSize(width: min(CGFloat(minSize.width), available.width),
                                      height: min(CGFloat(minSize.height), available.height))
        window.contentMaxSize = CGSize(width: min(CGFloat(maxSize.width), available.width),
                                      height: min(CGFloat(maxSize.height), available.height))
        window.setContentSize(CGSize(width: min(CGFloat(stored.width), available.width),
                                     height: min(CGFloat(stored.height), available.height)))
        window.setFrameOrigin(CGPoint(x: container.midX - window.frame.width / 2,
                                      y: container.midY - window.frame.height / 2))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow,
              let size = window.contentView?.frame.size else { return }
        model.preferences.settingsWindowSize = SettingsWindowSize(width: Int(size.width.rounded()),
                                                                   height: Int(size.height.rounded()))
    }

    func windowWillClose(_ notification: Notification) {
        if mode == .preview, notification.object as? NSWindow === settingsWindow { showPreview() }
    }

    @objc private func selectStyle(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String, let style = TrayStyle(rawValue: value) else { return }
        model.preferences.style = style
    }

    private func showPanel(under button: NSStatusBarButton) {
        guard let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let midpoint = CGPoint(x: anchor.midX, y: anchor.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(midpoint) }) ?? window.screen else { return }
        let frame = PanelPlacement.frame(anchoredTo: anchor, visibleFrame: screen.visibleFrame)
        guard frame.width > 0, frame.height > 0 else { return }
        panel.title = model.t("app.header_title")
        panel.setFrame(frame, display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.prepareOpeningPrompt(settings: false)
    }

    private func closePanel() {
        if mode == .preview { NSApp.terminate(nil) }
        else {
            model.panelPrompt = nil
            panel.orderOut(nil)
        }
    }

    private func showPreview() {
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func readExerciseCommands() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while let line = readLine() {
                guard let command = TrayExerciseCommand.parse(line) else { continue }
                if command == .quit { break }
                DispatchQueue.main.async { [weak self] in self?.presentExercise(command) }
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private func presentExercise(_ command: TrayExerciseCommand) {
        switch command {
        case .settings:
            openSettings()
            if settingsWindow?.isVisible == true { FileHandle.standardOutput.write(Data("PRESENTED settings\n".utf8)) }
        case .flyout:
            settingsWindow?.orderOut(nil)
            if let button = item?.button { showPanel(under: button) }
            if panel.isVisible { FileHandle.standardOutput.write(Data("PRESENTED flyout\n".utf8)) }
        case .quit: break
        }
    }
}

private final class DevicePanelWindow: NSPanel {
    var cancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if let cancel { cancel() }
        else { orderOut(sender) }
    }
}

private enum TrayDrawing {
    static func image(_ devices: [DeviceSample], total: Int, preferences: Preferences) -> NSImage {
        let inline = preferences.layout == .inline
        let names = devices.map { shortName(preferences.localizedName($0, componentFirst: true)) }
        let nameWidths = names.map { name -> CGFloat in
            let measured = (name as NSString).size(withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: inline ? 11 : 9, weight: .semibold)
            ]).width
            return min(max(measured.rounded(.up) + 1, 36), 76)
        }
        let widths = zip(devices, nameWidths).map { device, nameWidth in
            let showsVoltage = device.reading == nil && device.voltageLabel != nil
            return inline ? nameWidth + (showsVoltage ? 84 : 64) : max(nameWidth, showsVoltage ? 42 : 0) + 23
        }
        let contentWidth = widths.reduce(0, +)
        let remainder = total > devices.count ? "+\(total - devices.count)" : nil
        let size = NSSize(width: contentWidth + (remainder == nil ? 0 : 22), height: 22)
        let image = NSImage(size: size, flipped: false) { bounds in
            if preferences.backdrop {
                NSColor.black.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 2), xRadius: 5, yRadius: 5).fill()
            }
            var origin: CGFloat = 2
            for (index, device) in devices.enumerated() {
                let category = preferences.category(device)
                let icon = UpstreamIcon.image(category.icon)
                icon.draw(in: NSRect(x: origin, y: 4, width: 14, height: 14))
                let labelX = origin + 17
                if inline {
                    drawText(names[index], x: labelX, y: 4, size: 11, width: nameWidths[index])
                    drawLevel(device, style: preferences.style, x: labelX + nameWidths[index] + 4, y: 4, mini: false)
                } else {
                    drawText(names[index], x: labelX, y: 11, size: 9, width: nameWidths[index])
                    drawLevel(device, style: preferences.style, x: labelX, y: 0, mini: true)
                }
                origin += widths[index]
            }
            if let remainder { drawText(remainder, x: contentWidth, y: 4, size: 11, width: 22) }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func shortName(_ text: String) -> String {
        let token = text.split(separator: " ").first.map(String.init) ?? text
        if token.range(of: #"^[A-Za-z]+[0-9][A-Za-z0-9-]*$"#, options: .regularExpression) != nil { return token }
        return text
    }

    private static func drawText(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, width: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: NSRect(x: x, y: y, width: width, height: size + 3), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph
        ])
    }

    private static func drawLevel(_ device: DeviceSample, style: TrayStyle, x: CGFloat, y: CGFloat, mini: Bool) {
        let value = device.batteryLabel ?? "—"
        let textSize: CGFloat = mini ? 8 : 11
        guard let percent = device.reading, style != .number else {
            let width: CGFloat = device.reading == nil && device.voltageLabel != nil ? (mini ? 42 : 58) : 38
            drawText(value, x: x, y: y, size: textSize, width: width)
            return
        }
        let fraction = CGFloat(percent) / 100
        let meter = NSRect(x: x, y: y + (mini ? 2 : 3), width: style == .vertical ? 5 : 8, height: 8)
        let outline = style == .circle ? NSBezierPath(ovalIn: meter) :
            NSBezierPath(roundedRect: meter, xRadius: style == .vertical ? 1 : 3, yRadius: 2)
        NSColor.black.withAlphaComponent(0.75).setStroke()
        outline.lineWidth = 0.8
        outline.stroke()
        if fraction > 0, style == .circle {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: meter.midX, y: meter.midY), radius: 3.9,
                          startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
            NSColor.black.setStroke()
            arc.lineWidth = 1.65
            arc.stroke()
        } else if fraction > 0 {
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            NSColor.black.setFill()
            let fill = style == .capsule
                ? NSRect(x: meter.minX, y: meter.minY, width: meter.width * fraction, height: meter.height)
                : NSRect(x: meter.minX, y: meter.minY, width: meter.width, height: meter.height * fraction)
            fill.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        drawText(value, x: x + 12, y: y, size: textSize, width: 35)
    }
}
