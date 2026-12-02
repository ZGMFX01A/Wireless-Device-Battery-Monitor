import AppKit
import SwiftUI

struct SettingsPanel: View {
    @ObservedObject var model: Monitor
    @State private var confirmInstall = false
    @State private var confirmCompatible = false
    @State private var confirmActiveProbe = false
    @State private var copiedDiagnostics = false
    @State private var showUpdateMirrors = false
    @State private var mirrorText = ""
    @State private var invalidMirrors = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section(model.t("settings.theme.title")) {
                Picker(model.t("settings.theme.title"), selection: $model.preferences.theme) {
                    ForEach(Theme.allCases, id: \.self) { Text(model.t("settings.theme.\($0.rawValue)")).tag($0) }
                }
                Picker(model.t("settings.language.title"), selection: $model.preferences.language) {
                    Text(model.t("mac.language.auto")).tag(Language.auto)
                    Text("简体中文").tag(Language.zh)
                    Text("English").tag(Language.en)
                    Text("Русский").tag(Language.ru)
                }
                Slider(value: $model.preferences.glass, in: 0...100, step: 1) {
                    Text(model.t("settings.glass.title"))
                } minimumValueLabel: {
                    Text("0").foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("100").foregroundStyle(.secondary)
                }
            }
            section(model.t("settings.tray_style.title")) {
                Picker(model.t("settings.tray_style.title"), selection: $model.preferences.style) {
                    ForEach(TrayStyle.allCases, id: \.self) {
                        Text(model.t("settings.tray_style.\($0.rawValue)")).tag($0)
                    }
                }
                Picker(model.t("settings.tray_priority.title"), selection: $model.preferences.priority) {
                    ForEach(Priority.allCases, id: \.self) {
                        Text(model.t("settings.tray_priority.\($0.rawValue)")).tag($0)
                    }
                }
                Picker(model.t("mac.layout"), selection: $model.preferences.layout) {
                    ForEach(TrayLayout.allCases, id: \.self) {
                        Text(model.t("settings.taskbar_layout.\($0.rawValue)")).tag($0)
                    }
                }
                Toggle(model.t("mac.backdrop"), isOn: $model.preferences.backdrop)
                HStack {
                    Button(model.t("mac.clear_pins")) { model.clearPins() }.disabled(!model.canClearPins)
                    Button(model.t("mac.restore_pins")) { model.restorePins() }.disabled(!model.canRestorePins)
                }
            }
            section(model.t("settings.low_battery.title")) {
                Picker(model.t("settings.low_battery.title"), selection: $model.preferences.low) {
                    ForEach(Preferences.thresholds, id: \.self) { value in
                        Text(value == 0 ? model.t("settings.off") : "\(value)%").tag(value)
                    }
                }
                Picker(model.t("settings.poll_interval.title"), selection: $model.preferences.interval) {
                    ForEach(Preferences.intervals, id: \.self) {
                        Text("\($0) \(model.t("settings.seconds"))").tag($0)
                    }
                }
                switch model.notificationAccess {
                case .allowed:
                    Text(model.t("mac.notifications.ready")).font(.caption).foregroundStyle(.secondary)
                case .canRequest:
                    Button(model.t("mac.notification_permission")) { model.authorizeNotifications() }
                case .denied:
                    Text(model.t("mac.notifications.denied")).font(.caption).foregroundStyle(.secondary)
                    Button(model.t("mac.notifications.settings")) { model.openNotificationSettings() }
                case .unknown: EmptyView()
                }
                Toggle(model.t("mac.autostart"), isOn: Binding(get: { model.launchAtLogin }, set: model.updateLoginItem))
                if let message = model.loginMessage { Text(model.t(message)).font(.caption).foregroundStyle(.secondary) }
                if model.loginMessage == "mac.approval" {
                    Button(model.t("mac.login_settings")) { model.openLoginSettings() }
                }
            }
            section(model.t("settings.engine_mode.title")) {
                Picker(model.t("settings.engine_mode.title"), selection: Binding(
                    get: { model.preferences.recognitionMode },
                    set: { mode in
                        if mode == .compatible && model.preferences.recognitionMode == .normal {
                            confirmCompatible = true
                        } else {
                            model.preferences.recognitionMode = mode
                        }
                    }
                )) {
                    ForEach(RecognitionMode.allCases, id: \.self) { mode in
                        Text(model.t(mode.label)).tag(mode)
                    }
                }
                if model.preferences.recognitionMode == .compatible {
                    Toggle(model.t("mac.recognition.unknown"), isOn: $model.preferences.includeUnknownDevices)
                    Toggle(model.t("mac.recognition.active_probe"), isOn: Binding(
                        get: { model.preferences.activeProbeEnabled },
                        set: { enabled in
                            if enabled { confirmActiveProbe = true }
                            else { model.preferences.activeProbeEnabled = false }
                        }
                    ))
                    .disabled(model.isDemonstration)
                    Text(model.t("mac.recognition.explainer")).foregroundStyle(.secondary).font(.caption)
                }
                Button(model.t("settings.copy_probe_diagnostics")) {
                    copiedDiagnostics = model.copyDiscoveryDiagnostics()
                }
                .disabled(model.scanning || model.discoveryDiagnostics == nil)
                if copiedDiagnostics {
                    Text(model.t("toast.probe_diagnostics_copied")).foregroundStyle(.secondary).font(.caption)
                }
            }
            section(model.t("action.check_update")) {
                Toggle(model.t("settings.auto_update.title"), isOn: $model.preferences.autoUpdates)
                Toggle(model.t("settings.release_notes_prompt.title"), isOn: $model.preferences.showReleaseNotes)
                if model.releaseNotes != nil {
                    Button(model.t("mac.update.installed_notes")) { model.showInstalledNotes() }
                }
                HStack {
                    Button(model.t("action.check_update")) { model.checkUpdates() }
                        .disabled(model.isDemonstration || model.updateStatus == .checking || model.updateStatus == .preparing)
                    Link(model.t("mac.project"), destination: Updates.releases)
                    if model.canCancelUpdate {
                        Button(model.t("dialog.cancel")) { model.cancelUpdate() }
                    }
                }
                if let progress = model.downloadProgress {
                    ProgressView(value: progress) {
                        Text(model.t("update.downloading")
                            .replacingOccurrences(of: "{percent}", with: String(Int(progress * 100))))
                    }
                }
                Text(model.updateStatus.text(language: model.preferences.language))
                    .foregroundStyle(.secondary).font(.caption)
                if let notes = model.updatePackage?.releaseNotes {
                    DisclosureGroup(model.t("update.whats_new_title").replacingOccurrences(of: "{version}", with: notes.version)) {
                        Text(notes.text(language: model.preferences.language))
                            .font(.caption).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if model.canInstallUpdate {
                    Button(model.t("mac.update.install")) { confirmInstall = true }
                } else if model.canDownloadUpdate, let package = model.updatePackage {
                    Button(model.t("mac.update.download")) { model.downloadUpdate() }
                    Text(ByteCountFormatter.string(fromByteCount: Int64(package.size), countStyle: .file))
                        .foregroundStyle(.secondary).font(.caption)
                } else if model.updatePackage != nil && !model.canCancelUpdate {
                    Text(model.t("mac.update.no_team")).foregroundStyle(.secondary).font(.caption)
                }
                DisclosureGroup(model.t("mac.update.mirrors"), isExpanded: $showUpdateMirrors) {
                    TextEditor(text: $mirrorText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 58)
                        .accessibilityLabel(model.t("mac.update.mirrors"))
                        .onChange(of: mirrorText) { _ in invalidMirrors = false }
                    HStack {
                        Button(model.t("dialog.save")) {
                            invalidMirrors = !model.setUpdateMirrors(mirrorText)
                            if !invalidMirrors { mirrorText = model.updateMirrors.joined(separator: "\n") }
                        }
                        Button(model.t("mac.update.default_mirror")) {
                            model.preferences.updateMirrorsOverride = nil
                            mirrorText = model.updateMirrors.joined(separator: "\n")
                            invalidMirrors = false
                        }
                    }
                    if invalidMirrors {
                        Text(model.t("mac.update.invalid_mirrors")).foregroundStyle(.red).font(.caption)
                    }
                }
            }
            HStack {
                Text("\(model.t("about.author")) · ZGMFX01A").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Link(model.t("about.homepage"), destination: Updates.releases.deletingLastPathComponent())
            }
            Button(model.t("tray.quit")) { NSApp.terminate(nil) }
        }
        .padding(12)
        .onAppear { mirrorText = model.updateMirrors.joined(separator: "\n") }
        .onChange(of: model.preferences.discoveryOptions) { _ in copiedDiagnostics = false }
        .sheet(item: $model.settingsPrompt, onDismiss: {
            model.finishReleaseNotesPrompt(settings: true)
        }) { prompt in
            OpeningPromptView(model: model, prompt: prompt, settings: true) { model.settingsPrompt = nil }
        }
        .alert(model.t("dialog.compatible.title"), isPresented: $confirmCompatible) {
            Button(model.t("dialog.compatible.confirm")) { model.preferences.recognitionMode = .compatible }
            Button(model.t("dialog.cancel"), role: .cancel) {}
        } message: {
            Text(model.t("mac.recognition.explainer"))
        }
        .confirmationDialog(model.t("mac.recognition.active_probe"), isPresented: $confirmActiveProbe, titleVisibility: .visible) {
            Button(model.t("mac.recognition.enable_probe")) { model.preferences.activeProbeEnabled = true }
            Button(model.t("dialog.cancel"), role: .cancel) {}
        } message: {
            Text(model.t("mac.recognition.probe_explainer"))
        }
        .confirmationDialog(model.t("mac.update.install"), isPresented: $confirmInstall, titleVisibility: .visible) {
            Button(model.t("mac.update.install")) { model.installUpdate() }
            Button(model.t("dialog.cancel"), role: .cancel) {}
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 12, weight: .semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
    }
}

struct SettingsContent: View {
    @ObservedObject var model: Monitor
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let theme = model.preferences.theme
        let scheme: ColorScheme = theme == .auto ? systemScheme : (theme == .dark ? .dark : .light)
        ScrollView { SettingsPanel(model: model) }
            .scrollIndicators(.visible)
            .background(scheme == .dark ? Color(rgb: 0x202634) : Color(rgb: 0xf4f7fb))
            .environment(\.colorScheme, scheme)
    }
}

struct DeviceEditor: View {
    @ObservedObject var model: Monitor
    let device: DeviceSample
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon: DeviceCategory?
    @State private var color = ""
    @State private var alternateToLink: DeviceSample?

    @ViewBuilder
    private var connectionControls: some View {
        let candidates = model.linkCandidates(for: device)
        let alternates = model.linkedAlternates(for: device)
        if !candidates.isEmpty || !alternates.isEmpty {
            Divider()
            if !candidates.isEmpty {
                Menu(model.t("mac.connection.link")) {
                    ForEach(candidates) { candidate in
                        Button("\(model.t(candidate.name)) · \(model.t(candidate.connection))") {
                            alternateToLink = candidate
                        }
                    }
                }
            }
            ForEach(alternates) { alternate in
                HStack {
                    Text(model.t(alternate.connection)).font(.caption).lineLimit(2)
                    Spacer()
                    Button(model.t("mac.connection.unlink")) { model.unlinkConnection(alternate, from: device) }
                }
            }
        }
    }

    private var rgb: UInt32? {
        DeviceColor.parse(color)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.t("device.edit.title")).font(.headline)
            TextField(model.t("device.edit.name"), text: $name, prompt: Text(device.name))
            Picker(model.t("device.edit.icon"), selection: $icon) {
                Text(model.t("device.edit.icon_auto")).tag(DeviceCategory?.none)
                ForEach(DeviceCategory.allCases, id: \.self) { category in
                    Label { Text(model.t(category.label)) } icon: { glyph(category.icon, size: 13) }
                        .tag(Optional(category))
                }
            }
            TextField(model.t("device.edit.color"), text: $color, prompt: Text("#169976"))
            if !color.isEmpty && rgb == nil {
                Text(model.t("device.edit.color_invalid")).font(.caption).foregroundStyle(.red)
            }
            connectionControls
            HStack {
                if model.preferences.remembered[device.id] != nil && !model.preferences.canRemoveFromPanel(device) {
                    Button(model.t("device.remove_btn")) {
                        model.forget(device)
                        dismiss()
                    }
                }
                Spacer()
                Button(model.t("dialog.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(model.t("dialog.save")) {
                    model.preferences.decorations[device.id] = Decoration(
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines), category: icon, color: rgb
                    )
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.utf16.count > 32 || (!color.isEmpty && rgb == nil))
            }
        }
        .padding(18)
        .frame(width: 330)
        .alert(model.t("mac.connection.same_device"), isPresented: Binding(
            get: { alternateToLink != nil },
            set: { if !$0 { alternateToLink = nil } }
        ), presenting: alternateToLink) { alternate in
            Button(model.t("mac.connection.link")) { model.linkConnection(alternate, to: device) }
            Button(model.t("dialog.cancel"), role: .cancel) {}
        } message: { alternate in
            Text("\(model.t(model.preferences.name(device))) · \(model.t(alternate.name))")
        }
        .onAppear {
            let decoration = model.preferences.decorations[device.id]
            name = decoration?.name ?? ""
            icon = decoration?.category
            color = decoration?.color.map { String(format: "#%06X", $0) } ?? ""
        }
    }
}
