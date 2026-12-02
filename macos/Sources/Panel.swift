import AppKit
import SwiftUI

struct BatteryPanel: View {
    private enum Page { case devices, keyboard, bluetooth }

    @ObservedObject var model: Monitor
    var close: () -> Void
    var openSettings: () -> Void
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var page = Page.devices
    @State private var editing: DeviceSample?
    @State private var removing: DeviceSample?

    private var dark: Bool {
        model.preferences.theme == .dark || (model.preferences.theme == .auto && systemColorScheme == .dark)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let feedback = model.deviceReadFeedback {
                Label(model.t(feedback.label), systemImage: feedback.isFailure ? "exclamationmark.circle" : "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(feedback.isFailure ? Color.primary : Color.secondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView {
                switch page {
                case .devices: deviceList
                case .keyboard: candidates(.keyboard)
                case .bluetooth: candidates(.bluetooth)
                }
            }
            .scrollIndicators(.visible)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(dark ? Color.white : Color(rgb: 0x0f172a))
        .background {
            Rectangle().fill(.regularMaterial)
                .overlay {
                    LinearGradient(colors: dark ? [Color(rgb: 0x202634), Color(rgb: 0x121620)] :
                        [Color(rgb: 0xfafcff), Color(rgb: 0xeef3fa)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .opacity(0.86 * (1 - model.preferences.glass / 100))
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .environment(\.colorScheme, dark ? .dark : .light)
        .sheet(item: $editing) { device in DeviceEditor(model: model, device: device) }
        .sheet(item: $model.panelPrompt, onDismiss: {
            model.finishReleaseNotesPrompt(settings: false)
        }) { prompt in
            OpeningPromptView(model: model, prompt: prompt, settings: false) { model.panelPrompt = nil }
        }
        .alert(model.t("dialog.suggest_compatible.title"), isPresented: $model.showsRecognitionHint) {
            Button(model.t("dialog.suggest_compatible.confirm")) { model.respondToRecognitionHint(accept: true) }
            Button(model.t("dialog.cancel"), role: .cancel) { model.respondToRecognitionHint(accept: false) }
        } message: {
            Text(model.t("mac.recognition.explainer"))
        }
        .alert(model.t(removing?.category == .keyboard ? "keyboard.remove.title" : "bluetooth.remove.title"),
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { device in
            Button(model.t("dialog.remove"), role: .destructive) { model.forget(device) }
            Button(model.t("dialog.cancel"), role: .cancel) {}
        } message: { device in
            Text(model.t("mac.binding.remove").replacingOccurrences(of: "{name}",
                                                                     with: model.preferences.localizedName(device)))
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(Color(rgb: 0x10b981)).frame(width: 8, height: 8)
                .shadow(color: Color(rgb: 0x10b981).opacity(0.5), radius: 5)
                .accessibilityHidden(true)
            Text(model.t("app.header_title"))
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if model.isDemonstration {
                Text(model.t("mac.discovery.demo")).font(.caption).foregroundStyle(.secondary)
            }
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("v" + version).font(.system(size: 10)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Spacer(minLength: 0)
            if model.scanning {
                ProgressView().controlSize(.small).frame(width: 24, height: 26)
                    .accessibilityLabel(model.t("mac.scanning"))
            } else {
                iconButton("refresh", title: model.t("tray.menu.refresh_now"), action: model.refreshKnownDevices)
            }
            iconButton("settings", title: model.t("settings.title"), action: openSettings)
            iconButton("close", title: model.t("action.close"), action: close)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                deviceAction("scan", "action.scan", action: model.scanDevices)
                deviceAction("keyboard", "action.add_keyboard") { page = .keyboard; model.scanForKeyboards() }
                deviceAction("bluetooth", "action.add_bluetooth") { page = .bluetooth; model.browseBluetooth() }
            }
            if model.devices.isEmpty && model.offlineDevices.isEmpty {
                VStack(spacing: 10) {
                    glyph("empty", size: 37).foregroundStyle(.secondary)
                    Text(model.t(model.scanning ? "mac.scanning" : "tray.menu.no_device"))
                        .font(.headline)
                    if !model.scanning {
                        Text(model.t("device.offline_no_data")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 66)
            }
            ForEach(model.devices) { row($0, online: true) }
            ForEach(model.offlineDevices) { row($0, online: false) }
        }
        .padding(12)
    }

    private func candidates(_ category: DeviceCategory) -> some View {
        let candidates = category == .bluetooth
            ? model.devices.filter { $0.isBluetooth && !$0.id.hasPrefix("ble-") && model.preferences.remembered[$0.id] == nil }
                + model.bluetoothCandidates.filter { model.preferences.remembered[$0.id] == nil }
            : model.devices.filter { $0.category == .keyboard && $0.id != model.preferences.keyboardBinding?.id }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button(model.t("dialog.cancel")) {
                    if category == .keyboard { model.finishKeyboardChoice(added: false) }
                    page = .devices
                }
                Spacer()
                Text(model.t(category == .bluetooth ? "action.add_bluetooth" : "action.add_keyboard")).font(.headline)
            }
            if category == .keyboard, let bound = model.preferences.keyboardBinding {
                HStack {
                    Text(model.t("mac.keyboard.bound").replacingOccurrences(of: "{name}", with: model.preferences.name(bound)))
                        .font(.caption)
                    Spacer()
                    Button(model.t("mac.keyboard.unbind")) { removing = bound }
                }
            }
            if candidates.isEmpty { Text(model.t(model.scanning ? "mac.scanning" : "mac.no_candidates")).foregroundStyle(.secondary) }
            if category == .bluetooth, model.mayRequestBluetooth {
                Button(model.t("mac.ble.enable")) { model.browseBluetooth(allowPrompt: true) }
            }
            ForEach(candidates) { device in
                HStack(spacing: 10) {
                    glyph(category.icon, size: 18)
                    Text(model.preferences.localizedName(device))
                    Spacer()
                    Button(model.t("dialog.add")) {
                        model.track(device, asKeyboard: category == .keyboard)
                        if category == .keyboard { model.finishKeyboardChoice(added: true) }
                        page = .devices
                    }
                }
            }
        }
        .padding(15)
    }

    private func row(_ device: DeviceSample, online: Bool) -> some View {
        let battery = DeviceCardBattery(device: device, online: online, options: model.preferences.discoveryOptions)
        let colors = batteryColors(percent: online ? battery.percent : nil,
                                   charging: battery.charging || battery.status == "device.full")
        let aliased = model.preferences.localizedName(device)
        let category = model.preferences.category(device)
        let color = model.preferences.decorations[device.id]?.color.map { Color(rgb: $0) }
            ?? Color(rgb: dark ? 0x9bc7ba : 0x356c61)
        let repeatsStatus = (device.detail == "protocol.charged" && battery.status == "device.full")
            || (device.detail == "protocol.charging" && battery.charging)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                glyph(category.icon, size: 20).foregroundStyle(color).frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(aliased).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Text(model.t(device.connection)).foregroundStyle(.secondary).font(.system(size: 10)).lineLimit(2)
                    if (online || device.isUnlinked) && !device.detail.isEmpty
                        && device.detail != device.connection && !repeatsStatus {
                        Text(model.t(device.detail)).foregroundStyle(.secondary).font(.system(size: 10)).lineLimit(3)
                    }
                }
                Spacer(minLength: 3)
                Text(battery.label ?? "—")
                    .font(.system(size: device.reading == nil && device.voltageLabel != nil ? 18 : 24,
                                  weight: .semibold).monospacedDigit())
                    .foregroundStyle(colors.ink)
                    .fixedSize()
            }
            GeometryReader { geometry in
                Capsule().fill(.quaternary).overlay(alignment: .leading) {
                    if let percent = battery.percent {
                        Capsule().fill(LinearGradient(colors: [colors.start, colors.end], startPoint: .leading, endPoint: .trailing))
                            .frame(width: geometry.size.width * CGFloat(percent) / 100)
                    }
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
            HStack(spacing: 5) {
                Text(model.t(battery.status))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Text("· " + (battery.sampledAt.map {
                    model.t("device.updated_at").replacingOccurrences(of: "{time}", with: $0.formatted(date: .omitted, time: .shortened))
                } ?? model.t("device.wait_update")))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !model.hasTemporaryIdentity(device), device.bluetoothBatteryComponent == nil {
                    iconButton("edit", title: model.t("device.edit.title")) { editing = device }
                }
                let pinned = model.isPinned(device)
                iconButton("pin", title: model.t(pinned ? "mac.hide" : "mac.show"), selected: pinned) {
                    model.togglePin(device)
                }
                if model.preferences.canRemoveFromPanel(device) {
                    iconButton("close", title: model.t("device.remove_btn")) { removing = device }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: dark
                ? [Color(rgb: 0x3e454d), Color(rgb: 0x333940)] : [Color(rgb: 0xfdfefd), Color(rgb: 0xf7f9fa)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)) }
    }

    private func iconButton(_ icon: String, title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            glyph(icon, size: 15).frame(width: 25, height: 25)
                .foregroundStyle(selected ? Color(rgb: 0x169976) : Color.primary.opacity(0.78))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func deviceAction(_ icon: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                glyph(icon, size: 13)
                Text(model.t(key)).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 6).padding(.vertical, 7)
            .background(.thinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.primary.opacity(0.1)) }
        }
        .buttonStyle(.plain)
    }

    // BatteryTone and palette from src/ui/skin.rs, using the system font's tabular figures.
    private func batteryColors(percent: Int?, charging: Bool) -> (ink: Color, start: Color, end: Color) {
        let palette: (UInt32, UInt32, UInt32)
        switch (percent, charging, dark) {
        case (nil, _, false): palette = (0x586575, 0x6b7988, 0x6b7988)
        case (nil, _, true): palette = (0xb0bbc6, 0x8895a4, 0x8895a4)
        case (_, true, false): palette = (0x087088, 0x1193ac, 0x27aac1)
        case (_, true, true): palette = (0x6dd2e3, 0x39aac1, 0x66c9d9)
        case let (level?, false, false) where level < 20: palette = (0xb53342, 0xcd5161, 0xe16c72)
        case let (level?, false, true) where level < 20: palette = (0xff9ba2, 0xd26c77, 0xed8892)
        case let (level?, false, false) where level < 50: palette = (0x965706, 0xb67716, 0xcea03d)
        case let (level?, false, true) where level < 50: palette = (0xefd091, 0xc79542, 0xdeb466)
        case (_, false, false): palette = (0x005b21, 0x169976, 0x25ae88)
        case (_, false, true): palette = (0x65d7b1, 0x36ab8b, 0x5bc9a5)
        }
        return (Color(rgb: palette.0), Color(rgb: palette.1), Color(rgb: palette.2))
    }
}

struct OpeningPromptView: View {
    @ObservedObject var model: Monitor
    var prompt: Monitor.OpeningPrompt
    var settings: Bool
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if prompt == .whatsNew, let notes = model.releaseNotes {
                Text(model.t("update.whats_new_title").replacingOccurrences(of: "{version}", with: notes.version))
                    .font(.headline)
                ScrollView {
                    Text(notes.text(language: model.preferences.language)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 225)
                Button(model.t("action.close"), action: close).keyboardShortcut(.defaultAction)
            } else if prompt == .support {
                Text(model.t("dialog.star.title")).font(.headline)
                Text(model.t("dialog.star.message"))
                HStack {
                    Button(model.t("dialog.star.later"), action: close).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(model.t("dialog.star.action")) {
                        NSWorkspace.shared.open(Updates.releases.deletingLastPathComponent())
                        close()
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 320)
        .onAppear { model.openingPromptDidAppear(prompt, settings: settings) }
    }
}

extension DeviceSample: Identifiable {}

func glyph(_ name: String, size: CGFloat) -> some View {
    Image(nsImage: UpstreamIcon.image(name)).renderingMode(.template).resizable()
        .aspectRatio(contentMode: .fit).frame(width: size, height: size).accessibilityHidden(true)
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
