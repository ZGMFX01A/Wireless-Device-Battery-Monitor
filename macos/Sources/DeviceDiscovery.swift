import CryptoKit
import Foundation
import IOKit.hid

enum DeviceDiscovery {
    private static let scanLock = NSLock()

    private static let vendorBatteryReaders: [(route: String, samples: (VendorUSBDevice) -> [DeviceSample]?)] = [
        ("sony-cdc-battery", SonyInzoneSerial.samples),
        ("sony-inzone-hid", SonyInzoneBattery.samples),
        ("atk-headset", AtkHeadsetBattery.samples),
        ("hyperx-hid", HyperXBattery.samples),
        ("hyperx-cloud-core-voltage", HyperXCloudCoreBattery.samples),
        ("hyperx-hid", HyperXAdditionalBattery.samples),
        ("logitech-audio", LogitechAudioBattery.samples),
        ("razer-audio-hid", RazerAudioBattery.samples),
        ("razer-audio-hid", RazerAdditionalAudioBattery.samples),
        ("compx-report-08", CompXBattery.samples),
        ("pulsar-v3-hid", PulsarV3Battery.samples),
        ("lamzu-scyrox-hid", LamzuScyroxBattery.samples),
        ("ajazz-mc-hid", AjazzBattery.samples),
        ("ajazz-and-ry-hid", AjazzAdditionalBattery.samples),
        ("weikav-hid", WeikavBattery.samples),
        ("steelseries-mouse-hid", SteelSeriesBattery.samples),
        ("steelseries-audio-hid", SteelSeriesAudioBattery.samples),
        ("keychron-hid", KeychronBattery.samples),
        ("nuphy-evision-hid", NuPhyAtkBattery.samples),
        ("aula-mchose-by", AulaMchoseBattery.samples),
        ("mchose-v3-hid", MchoseV3Battery.samples),
        ("mchose-qhw-hid", MchoseQHWKeyboardBattery.samples),
        ("mchose-headset-hid", MchoseHeadsetBattery.samples),
        ("rongyuan-f7", RongyuanBattery.samples),
        ("corsair-audio-hid", CorsairAudioBattery.samples),
        ("hecate-jbl-hid", HecateJBLBattery.samples),
    ]

    struct Result {
        let devices: [DeviceSample]
        let diagnostics: DiscoveryDiagnostics
        let controllerIndependentIDs: Set<String>
        let targets: Targets
        let scanFailed: Bool
    }

    struct Targets: Sendable {
        struct USB: Sendable {
            let interfaces: Set<UInt64>
            let route: String
            let rows: Set<String>
            var secondaryWirelessPID: UInt16? = nil
        }

        var usb: [UInt64: USB] = [:]
        var bluetooth: [String: Set<UInt64>] = [:]
        var profileRows = Set<String>()

        var rowIDs: Set<String> {
            usb.values.reduce(into: profileRows.union(bluetooth.keys)) { $0.formUnion($1.rows) }
        }

        var interfaceIDs: Set<UInt64> {
            usb.values.reduce(into: Set(bluetooth.values.flatMap { $0 })) { $0.formUnion($1.interfaces) }
        }
    }

    private static var ambiguousUSBSerials = Set<USBIdentity.SerialKey>()
    private static let usbSerialCollisionPreference = "usb-serial-collision-hashes"

    /// Enumerates connected external devices and reads allowlisted battery interfaces on the calling worker.
    static func inspect(options: DiscoveryOptions, rememberIdentityConflicts: Bool = true, known: Targets? = nil,
                        mayProbe: @escaping @Sendable () -> Bool = { false }) -> Result {
        scanLock.lock()
        defer { scanLock.unlock() }

        let interfaceInventory = registryServices("IOHIDDevice", ids: known?.interfaceIDs, transform: HIDInterface.init)
        let interfaces = interfaceInventory ?? []
        let usbInterfaces = Dictionary(grouping: interfaces.filter { $0.usbHostID != nil },
                                       by: \.usbHostID)
        let bluetoothInterfaces = Dictionary(grouping: interfaces.filter(\.isBluetooth), by: \.identity)
        let logitechTargets = known?.usb.filter { $0.value.route == "hidpp" }.mapValues {
            LogitechUSB.Known(rows: $0.rows, secondaryWirelessPID: $0.secondaryWirelessPID)
        }
        let logitech = LogitechUSB.readReceivers(known: logitechTargets)
        var targets = known ?? Targets()
        var diagnostics = DiscoveryDiagnostics(options: options)
        let controllerIndependentIDs = Set(logitech.compactMap { row in
            row.product == LogitechUSB.validatedProduct && row.device.category == .mouse && row.device.reading != nil
                ? row.device.id : nil
        })
        for reading in logitech {
            diagnostics.entries.append(.init(transport: "USB", hardwareID: String(format: "046D:%04X", reading.product), route: "hidpp",
                                             category: reading.device.category, hasBattery: reading.device.reading != nil))
        }
        let activeHosts = Set(logitech.map(\.hostID))
        if known == nil {
            for (host, rows) in Dictionary(grouping: logitech, by: \.hostID) {
                let ids = Set(rows.filter { $0.device.category != .receiver }.map(\.device.id))
                if !ids.isEmpty {
                    targets.usb[host] = .init(interfaces: [], route: "hidpp", rows: ids,
                                              secondaryWirelessPID: rows.compactMap(\.secondaryWirelessPID).first)
                }
            }
        }

        let usbInventory = registryServices("IOUSBHostDevice", ids: known.map { Set($0.usb.keys) }, transform: USBHost.init)
        let inventory = usbInventory ?? []
        let recorded = USBIdentity.decodeCollisions(UserDefaults.standard.data(forKey: usbSerialCollisionPreference))
        ambiguousUSBSerials.formUnion(recorded)
        if known == nil { ambiguousUSBSerials.formUnion(USBIdentity.duplicates(inventory.compactMap(\.key))) }
        if known == nil, rememberIdentityConflicts, ambiguousUSBSerials != recorded,
           let encoded = try? JSONEncoder().encode(ambiguousUSBSerials) {
            UserDefaults.standard.set(encoded, forKey: usbSerialCollisionPreference)
        }
        let usb = inventory.compactMap { host -> [DeviceSample]? in
            let id = host.id
            let prior = known?.usb[id]
            guard prior?.route != "hidpp" else { return nil }
            func allows(_ route: String) -> Bool { prior == nil || prior?.route == route }
            let vendor = host.vendor
            let product = host.product
            let location = host.location
            let hardwareID = host.hardwareID
            let port = location > 0 ? String(format: "%08X", location) : nil
            let label = "USB \(hardwareID)" + (port.map { " · 端口 \($0)" } ?? "")
            let group = (usbInterfaces[id] ?? []).filter {
                $0.hardware == HIDHardware(vendor: vendor, product: product)
                    && ($0.location == 0 || location == 0 || $0.location == location)
            }
            let manufacturer = host.manufacturer?.lowercased() ?? ""
            let controllerEmulation = vendor == 0x054C && product == 0x09CC
                && (manufacturer.hasPrefix("guangzhou chicken run network technology")
                    || manufacturer.hasPrefix("guangzhou chichon run network technology"))
            let battery = groupedBattery(group, readElements: !controllerEmulation && !activeHosts.contains(id))
            diagnostics.recordStandardHIDBattery(battery.standard)
            let name = host.name
            let idForRow = USBIdentity.id(hardwareID: hardwareID, key: host.key, ambiguous: ambiguousUSBSerials,
                                          port: port, registryID: id)

            func logged(_ samples: [DeviceSample], route: String) -> [DeviceSample] {
                let systemFallback = route != "controller-emulation" ? systemUSBReading(
                    from: samples, hostID: idForRow, percent: battery.percent, charging: battery.charging,
                    detail: battery.detail, precision: battery.precision ?? .reportedPercent
                ) : nil
                let rows = systemFallback.map { [$0] } ?? samples.map { withHistoryPolicy($0, route: route) }
                if known == nil, !["receiver", "known-without-battery", "passive-compatibility",
                                   "turtle-beach-identity", "8bitdo-keyboard-identity", "controller-emulation"].contains(route) {
                    let ids = Set(rows.filter { $0.category != .receiver }.map(\.id))
                    if !ids.isEmpty { targets.usb[id] = .init(interfaces: Set(group.map(\.registryID)), route: route, rows: ids) }
                }
                diagnostics.entries.append(contentsOf: rows.map {
                    .init(transport: "USB", hardwareID: hardwareID,
                          route: systemFallback == nil ? route : battery.route,
                          category: $0.category, hasBattery: $0.hasBatteryReading, outcome: .init(sample: $0))
                })
                return rows
            }

            let device = VendorUSBDevice(vendor: vendor, product: product, hostID: id,
                                         productName: name, id: idForRow, connection: label)
            if controllerEmulation {
                // This third-party DS4 emulation is documented to keep the battery byte at zero
                // even while the controller is charged.
                return logged([DeviceSample(id: idForRow, name: "GameSir · DualShock 4 Mode", category: .gamepad,
                                   connection: label, percent: nil, detail: "protocol.controllerEmulationNoBattery",
                                   charging: false)], route: "controller-emulation")
            }
            if allows("passive-gamepad-input"), battery.percent == nil, !battery.ambiguous,
               let controller = PlayStationBattery.usbSample(for: device)
                ?? NintendoControllerBattery.usbSample(for: device)
                ?? EightBitDoControllerBattery.usbSample(for: device) {
                return logged([controller], route: "passive-gamepad-input")
            }
            if battery.percent == nil, !battery.ambiguous {
                if allows("gamesir-flydigi"), let controller = GameSirFlydigiBattery.usbSample(for: device) {
                    return logged([controller], route: "gamesir-flydigi")
                }
                if allows("verified-controller-vendor"), let controller = SecondaryControllerBattery.usbSample(for: device) {
                    return logged([controller], route: "verified-controller-vendor")
                }
            }
            if allows("passive-xenta-input"), let passiveMouse = ArdorBattery.samples(for: device) {
                return logged(passiveMouse, route: "passive-xenta-input")
            }
            if allows("rog-hid"), let samples = ROGBattery.samples(for: device, known: prior?.rows) {
                return logged(samples, route: "rog-hid")
            }
            for reader in vendorBatteryReaders where allows(reader.route) {
                if let samples = reader.samples(device) { return logged(samples, route: reader.route) }
            }

            if allows("razer-feature"), let model = RazerBattery.model(vendor: vendor, product: product) {
                let reading: RazerBattery.Reading?
                let detail: String
                do {
                    reading = try RazerUSB.read(vendor: vendor, product: product, hostID: id)
                    detail = reading?.detail ?? "未读到雷蛇电量"
                } catch {
                    reading = nil
                    detail = error.localizedDescription
                }
                let connection = model.isReceiver ? "2.4 GHz · \(label)" : label
                return logged([DeviceSample(id: idForRow, name: "Razer \(model.name)", category: .mouse,
                                    connection: connection, percent: reading?.percent, detail: detail,
                                    charging: reading?.charging ?? false,
                                    precision: reading == nil ? nil : .reportedPercent)], route: "razer-feature")
            }

            if vendor == LogitechUSB.vendor, LogitechUSB.receiverProducts.contains(product) {
                guard !activeHosts.contains(id) else { return nil }
                let detail = LogitechUSB.activeProducts.contains(product)
                    ? "未发现可读取的 HID++ 厂商接口" : "已识别接收器，此 macOS 路径尚未实测其电量协议"
                return logged([DeviceSample(id: idForRow, name: "罗技 USB 接收器", category: .receiver,
                                    connection: label, percent: nil, detail: detail, charging: false)], route: "receiver")
            }
            guard let name else { return nil }
            if battery.percent != nil || battery.ambiguous || battery.standard != .notDeclared {
                return logged([DeviceSample(id: idForRow, name: name, category: category(from: group, default: .other),
                                    connection: label, percent: battery.percent, detail: battery.detail,
                                    charging: battery.charging, precision: battery.precision)], route: battery.route)
            }

            if let knownHeadset = TurtleBeachBattery.samples(for: device) {
                return logged(knownHeadset, route: "turtle-beach-identity")
            }
            if let knownKeyboard = EightBitDoKeyboardBattery.samples(for: device) {
                return logged(knownKeyboard, route: "8bitdo-keyboard-identity")
            }
            if (allows(CompatibilityProbeRoute.aulaHFDStatus32.rawValue) || allows(CompatibilityProbeRoute.aulaHFDStatus64.rawValue)),
               options.canProbe, mayProbe(),
               let discovered = AulaHFDKeyboardBattery.samples(for: device, mayQuery: mayProbe),
               let route = discovered.first?.probeRoute {
                return logged(discovered, route: route.rawValue)
            }
            let folded = name.lowercased()
            if folded.contains("receiver") || name.contains("接收器") {
                return logged([DeviceSample(id: idForRow, name: name, category: .receiver, connection: label,
                                    percent: nil, detail: "接收器的电量协议未确认", charging: false)], route: "receiver")
            }
            if vendor == 0x05ac, product == 0x024f, folded == "valkyrie-87" {
                return logged([DeviceSample(id: idForRow, name: "SONiX \(name)", category: .keyboard,
                                    connection: label, percent: nil, detail: "当前 USB 模式未发布电量",
                                    charging: false)], route: "known-without-battery")
            }
            if let category = USBDiscoveryPolicy.compatibleCategory(
                name: name, category: category(from: group, default: .other),
                hasExternalHID: group.contains { !$0.builtIn }, options: options
            ) {
                return logged([DeviceSample(id: idForRow, name: name, category: category,
                                    connection: label, percent: nil, detail: "mac.recognition.passive",
                                    charging: false, compatibleOnly: true)], route: "passive-compatibility")
            }
            return nil
        }.flatMap { $0 }
        let needsProfiles = known == nil || !targets.bluetooth.isEmpty || !targets.profileRows.isEmpty
        let profileSnapshot = needsProfiles ? BluetoothProfileReport.accessories() : []
        let profiles = profileSnapshot ?? []
        let profilesByAddress = Dictionary(uniqueKeysWithValues: profiles.map { ($0.addressID, $0) })
        let claims = bluetoothInterfaces.mapValues { group in
            group.reduce(into: Set<String>()) { $0.formUnion($1.bluetoothAddresses) }
        }
        let assignment = bluetoothProfileAssignments(claims)
        let disputedProfiles = assignment.disputedAddresses.intersection(profilesByAddress.keys)
        if !disputedProfiles.isEmpty { diagnostics.disputedBluetoothProfiles = disputedProfiles.count }
        var usedProfiles = Set<String>()
        let bluetooth = bluetoothInterfaces.compactMap { identity, group -> DeviceSample? in
            guard let device = group.min(by: { $0.registryID < $1.registryID }) else { return nil }
            let id = "bt-" + device.identity
            guard known == nil || targets.bluetooth[id] != nil else { return nil }
            if known == nil { targets.bluetooth[id] = Set(group.map(\.registryID)) }
            let battery = bluetoothHIDBattery(addressClaims: claims[identity] ?? []) { groupedBattery(group) }
            diagnostics.recordStandardHIDBattery(battery.standard)
            let kind = category(from: group, default: .bluetooth)
            let profile = assignment.addressByGroup[identity].flatMap { profilesByAddress[$0] }
            if let profile {
                usedProfiles.insert(profile.addressID)
                if !battery.ambiguous, battery.percent == nil, let percent = profile.percent {
                    let category = kind == .bluetooth ? profile.category : kind
                    diagnostics.entries.append(.init(transport: "Bluetooth", route: "system-profile",
                                                     category: category, hasBattery: true))
                    return DeviceSample(id: id, name: device.name, category: category, connection: "蓝牙 HID",
                                        percent: percent, detail: "mac.bluetooth.systemLevel", charging: false,
                                        precision: .reportedPercent)
                }
            }
            let identities = Set(group.compactMap(\.hardware))
            if battery.percent == nil, !battery.ambiguous, identities.count == 1, let hardware = identities.first {
                let registryIDs = group.map(\.registryID)
                let controller = PlayStationBattery.bluetoothSample(vendor: hardware.vendor, product: hardware.product,
                    registryIDs: registryIDs, id: id, connection: "蓝牙 HID")
                    ?? NintendoControllerBattery.bluetoothSample(vendor: hardware.vendor, product: hardware.product,
                        registryIDs: registryIDs, id: id, connection: "蓝牙 HID")
                    ?? EightBitDoControllerBattery.bluetoothSample(vendor: hardware.vendor, product: hardware.product,
                        registryIDs: registryIDs, id: id, connection: "蓝牙 HID")
                if let controller {
                    diagnostics.entries.append(.init(transport: "Bluetooth HID", hardwareID: hardware.label,
                      route: "passive-gamepad-input", category: controller.category, hasBattery: controller.reading != nil,
                      outcome: .init(sample: controller)))
                    return withHistoryPolicy(controller, route: "passive-gamepad-input")
                }
            }
            diagnostics.entries.append(.init(transport: "Bluetooth HID", route: battery.route,
                                             category: kind, hasBattery: battery.percent != nil,
                                             outcome: battery.standard == .restricted ? .accessDenied
                                                : battery.ambiguous ? .ambiguousSource : nil))
            return DeviceSample(id: id, name: device.name,
                                category: kind, connection: "蓝牙 HID",
                                percent: battery.percent, detail: battery.detail, charging: battery.charging,
                                precision: battery.precision)
        }

        let profileRows = systemBluetoothRows(profiles, representedByHID: usedProfiles, disputedAddresses: disputedProfiles)
            .filter { known == nil || targets.profileRows.contains($0.id) }
        if known == nil { targets.profileRows = Set(profileRows.map(\.id)) }
        for row in profileRows {
            let route = row.id.hasSuffix("-case") ? "system-profile-case" : "system-profile"
            diagnostics.entries.append(.init(transport: "Bluetooth", route: route,
                                             category: row.category, hasBattery: row.reading != nil))
        }
        let knownRows = known?.rowIDs
        let logitechRows = logitech.filter { known == nil || $0.device.category != .receiver }
            .map { withHistoryPolicy($0.device, route: "hidpp") }
        let devices = (logitechRows + usb + bluetooth + profileRows)
            .filter { knownRows?.contains($0.id) ?? true }
            .sorted { first, second in
            let byName = first.name.localizedStandardCompare(second.name)
            return byName == .orderedSame ? first.id < second.id : byName == .orderedAscending
        }
        return Result(devices: devices, diagnostics: diagnostics, controllerIndependentIDs: controllerIndependentIDs,
                      targets: targets, scanFailed: interfaceInventory == nil || usbInventory == nil || profileSnapshot == nil)
    }

    private static func withHistoryPolicy(_ device: DeviceSample, route: String) -> DeviceSample {
        var sample = device
        switch route {
        case "hidpp", "razer-feature": sample.historyPolicy = .filterMouseJump
        case "rog-hid": sample.historyPolicy = .filterROGJump
        case "sony-cdc-battery", "sony-inzone-hid", "atk-headset", "hyperx-hid", "razer-audio-hid",
             "compx-report-08", "pulsar-v3-hid", "lamzu-scyrox-hid", "ajazz-mc-hid", "ajazz-and-ry-hid",
             "weikav-hid", "steelseries-mouse-hid", "steelseries-audio-hid", "keychron-hid",
             "nuphy-evision-hid", "aula-mchose-by", "mchose-v3-hid", "mchose-qhw-hid", "mchose-headset-hid", "rongyuan-f7",
             "corsair-audio-hid", "hecate-jbl-hid", "passive-xenta-input", "passive-gamepad-input",
             "gamesir-flydigi", "verified-controller-vendor":
            sample.historyPolicy = .retainDuringReadFailure
        default: break
        }
        return sample
    }

    static func systemUSBReading(from samples: [DeviceSample], hostID: String, percent: Int?, charging: Bool,
                                 detail: String, precision: BatteryPrecision = .reportedPercent) -> DeviceSample? {
        guard let percent, (0...100).contains(percent), samples.count == 1, let sample = samples.first,
              sample.id == hostID, sample.category != .receiver, sample.reading == nil, !sample.charging,
              sample.detail != "protocol.receiverUnlinked", sample.detail != "protocol.usbPower" else { return nil }
        return DeviceSample(id: sample.id, name: sample.name, category: sample.category, connection: sample.connection,
                            percent: percent, detail: detail, charging: charging, precision: precision,
                            compatibleOnly: sample.compatibleOnly, batteryMillivolts: sample.batteryMillivolts)
    }

    static func systemBluetoothRows(_ profiles: [BluetoothProfileReport.Accessory], representedByHID: Set<String>,
                                    disputedAddresses: Set<String> = []) -> [DeviceSample] {
        var rows: [DeviceSample] = []
        for profile in profiles where !disputedAddresses.contains(profile.addressID) {
            let id = "bt-system-" + profile.addressID
            if !representedByHID.contains(profile.addressID) {
                rows.append(DeviceSample(id: id, name: profile.name, category: profile.category,
                    connection: "mac.bluetooth.system", percent: profile.percent, detail: profile.percent == nil
                        ? "macOS 未发布该设备电量" : "mac.bluetooth.systemLevel",
                    charging: false, precision: profile.percent == nil ? nil : .reportedPercent))
            }
            if let caseLevel = profile.casePercent {
                rows.append(DeviceSample(id: id + "-case", name: profile.name + " · Case",
                    category: .other, connection: "mac.bluetooth.system", percent: caseLevel,
                    detail: "mac.bluetooth.systemLevel", charging: false, precision: .reportedPercent))
            }
        }
        return rows
    }

    static func bluetoothProfileAssignments(_ claims: [String: Set<String>])
        -> (addressByGroup: [String: String], disputedAddresses: Set<String>) {
        var owners: [String: String] = [:]
        var disputed = Set<String>()
        for (group, addresses) in claims {
            if addresses.count > 1 { disputed.formUnion(addresses) }
            for address in addresses {
                if owners.updateValue(group, forKey: address) != nil { disputed.insert(address) }
            }
        }
        let assigned = owners.compactMap { address, group in disputed.contains(address) ? nil : (group, address) }
        return (Dictionary(uniqueKeysWithValues: assigned), disputed)
    }

    private static func category(from group: [HIDInterface], default fallback: DeviceCategory) -> DeviceCategory {
        for usage in [2, 6, 7, 5, 4] where group.contains(where: { $0.genericDesktopUsage == usage }) {
            switch usage {
            case 2: return .mouse
            case 6, 7: return .keyboard
            default: return .gamepad
            }
        }
        return group.contains(where: \.telephony) ? .headset : fallback
    }

    private static func groupedBattery(_ group: [HIDInterface], readElements: Bool = true) -> HIDBattery {
        let levels = group.reduce(into: Set<Int>()) { $0.formUnion($1.levels) }
        return hidBattery(properties: levels, charging: group.contains(where: \.charging)) {
            guard readElements else { return .notDeclared }
            return StandardHIDBattery.read(registryIDs: group.filter { !$0.builtIn }.map(\.registryID))
        }
    }

    struct HIDBattery {
        var percent: Int? = nil
        var precision: BatteryPrecision? = nil
        var ambiguous = false
        var charging = false
        let detail: String
        let route: String
        var standard: StandardHIDBattery.Result = .notDeclared
    }

    static func bluetoothHIDBattery(addressClaims: Set<String>, read: () -> HIDBattery) -> HIDBattery {
        guard addressClaims.count <= 1 else {
            return HIDBattery(ambiguous: true, detail: "protocol.bluetoothHIDIdentityConflict",
                              route: "bluetooth-hid-identity-conflict")
        }
        return read()
    }

    static func hidBattery(properties: Set<Int>, charging: Bool, readStandard: () -> StandardHIDBattery.Result) -> HIDBattery {
        if properties.count > 1 {
            return HIDBattery(ambiguous: true, detail: "macOS 报告的电量不一致", route: "system-conflict")
        }
        if let level = properties.first {
            return HIDBattery(percent: level, precision: .reportedPercent, charging: charging,
                              detail: "macOS 报告电量", route: "system-battery")
        }
        let standard = readStandard()
        switch standard {
        case .notDeclared:
            return HIDBattery(detail: "macOS 未发布该设备电量", route: "system-battery")
        case .reading(let reading):
            return HIDBattery(percent: reading.percent, precision: reading.precision, charging: reading.charging == true,
                              detail: reading.charging == nil ? "protocol.standardHIDBatteryChargeUnknown" : "protocol.standardHIDBattery",
                              route: "standard-hid-battery", standard: standard)
        case .ambiguous:
            return HIDBattery(ambiguous: true, detail: "protocol.standardHIDBatteryAmbiguous",
                              route: "standard-hid-conflict", standard: standard)
        case .restricted:
            return HIDBattery(detail: "protocol.standardHIDBatteryRestricted", route: "standard-hid-battery", standard: standard)
        case .unavailable:
            return HIDBattery(detail: "protocol.standardHIDBatteryUnavailable", route: "standard-hid-battery", standard: standard)
        }
    }
}

private extension DiscoveryDiagnostics {
    mutating func recordStandardHIDBattery(_ result: StandardHIDBattery.Result) {
        let status: String
        switch result {
        case .notDeclared: return
        case .reading: status = "read"
        case .unavailable: status = "unavailable"
        case .ambiguous: status = "ambiguous"
        case .restricted: status = "restricted"
        }
        standardHIDBatteryCounts[status, default: 0] += 1
    }
}

enum USBIdentity {
    struct SerialKey: Codable, Hashable {
        let hardwareID: String
        let digest: String
    }

    static func serialKey(hardwareID: String, serial: String?, name: String?) -> SerialKey? {
        guard let serial, serial.caseInsensitiveCompare(name ?? "") != .orderedSame else { return nil }
        let token = serial.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !token.isEmpty, !token.allSatisfy({ $0 == "0" }), !token.allSatisfy({ $0 == "f" }),
              !["unknown", "serialnumber", "default", "none", "na", "1234567890", "0123456789"].contains(token)
        else { return nil }
        return SerialKey(hardwareID: hardwareID, digest: SHA256.hash(data: Data(serial.utf8))
            .map { String(format: "%02x", $0) }.joined())
    }

    static func duplicates(_ keys: [SerialKey]) -> Set<SerialKey> {
        var seen = Set<SerialKey>()
        return Set(keys.filter { !seen.insert($0).inserted })
    }

    static func decodeCollisions(_ data: Data?) -> Set<SerialKey> {
        guard let data, let keys = try? JSONDecoder().decode(Set<SerialKey>.self, from: data) else { return [] }
        return keys
    }

    static func id(hardwareID: String, key: SerialKey?, ambiguous: Set<SerialKey>, port: String?, registryID: UInt64) -> String {
        if let key, !ambiguous.contains(key) { return "usb-\(hardwareID)-serial-\(key.digest)" }
        if let port { return "usb-\(hardwareID)-port-\(port)" }
        return "usb-\(registryID)"
    }
}

enum BluetoothHIDIdentity {
    struct Identity {
        let id: String
        let addresses: Set<String>
        var addressID: String? { addresses.count == 1 ? addresses.first : nil }
    }

    static func resolve(physical: String?, serial: String?, registryID: UInt64) -> Identity {
        let trustedPhysical: String? = physical.flatMap { value in
            let token = value.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !token.isEmpty, !token.allSatisfy({ $0 == "0" }), !token.allSatisfy({ $0 == "f" }),
                  !["unknown", "none", "default", "serialnumber"].contains(token) else { return nil }
            return value
        }
        let addresses = Set([trustedPhysical, serial].compactMap { $0.flatMap(BluetoothProfileReport.addressID) })
        let addressSerial = serial.flatMap { BluetoothProfileReport.addressID($0) != nil ? $0 : nil }
        guard let unit = trustedPhysical ?? addressSerial else { return .init(id: "registry-\(registryID)", addresses: []) }
        let hash = SHA256.hash(data: Data(unit.lowercased().utf8))
        return .init(id: hash.prefix(12).map { String(format: "%02x", $0) }.joined(), addresses: addresses)
    }
}

private struct USBHost {
    let id: UInt64
    let vendor: Int
    let product: Int
    let location: Int
    let name: String?
    let manufacturer: String?
    let key: USBIdentity.SerialKey?
    var hardwareID: String { String(format: "%04X:%04X", vendor, product) }

    init?(_ entry: io_registry_entry_t) {
        guard let id = serviceID(entry), let vendor = integer(entry, "idVendor"),
              let product = integer(entry, "idProduct") else { return nil }
        self.id = id
        self.vendor = vendor
        self.product = product
        location = integer(entry, "locationID") ?? 0
        name = string(entry, "USB Product Name")
        manufacturer = string(entry, "USB Vendor Name")
        let serial = string(entry, "USB Serial Number") ?? string(entry, "kUSBSerialNumberString")
        key = USBIdentity.serialKey(hardwareID: String(format: "%04X:%04X", vendor, product), serial: serial, name: name)
    }
}

private struct HIDHardware: Hashable {
    let vendor: Int
    let product: Int

    var label: String { String(format: "%04X:%04X", vendor, product) }
}

private struct HIDInterface {
    let registryID: UInt64
    let location: Int
    let name: String
    let identity: String
    let usbHostID: UInt64?
    let isBluetooth: Bool
    let hardware: HIDHardware?
    let bluetoothAddresses: Set<String>
    let genericDesktopUsage: Int?
    let builtIn: Bool
    let telephony: Bool
    let levels: Set<Int>
    let charging: Bool

    init?(_ entry: io_registry_entry_t) {
        guard let registryID = serviceID(entry),
              property(entry, "GCSyntheticDevice") as? Bool != true,
              let transport = string(entry, kIOHIDTransportKey)?.lowercased(),
              transport == "usb" || transport.hasPrefix("bluetooth") else { return nil }
        self.registryID = registryID
        usbHostID = transport == "usb" ? physicalUSBHostID(entry) : nil
        isBluetooth = transport.hasPrefix("bluetooth")
        if let vendor = integer(entry, kIOHIDVendorIDKey), let product = integer(entry, kIOHIDProductIDKey) {
            hardware = HIDHardware(vendor: vendor, product: product)
        } else {
            hardware = nil
        }
        location = integer(entry, kIOHIDLocationIDKey) ?? 0
        name = string(entry, kIOHIDProductKey) ?? "已连接的 HID 外设"
        let primaryPage = integer(entry, kIOHIDPrimaryUsagePageKey)
        genericDesktopUsage = primaryPage == 1 ? integer(entry, kIOHIDPrimaryUsageKey) : nil
        telephony = primaryPage == 0x0B
        builtIn = property(entry, kIOHIDBuiltInKey) as? Bool == true

        let resolved = BluetoothHIDIdentity.resolve(
            physical: isBluetooth ? string(entry, kIOHIDPhysicalDeviceUniqueIDKey) : nil,
            serial: isBluetooth ? string(entry, kIOHIDSerialNumberKey) : nil, registryID: registryID
        )
        bluetoothAddresses = resolved.addresses
        identity = resolved.id
        var reported = Set<Int>()
        var reportsCharging = false
        let children = childServices(entry)
        defer { children.forEach { IOObjectRelease($0) } }
        let entries = [entry] + children
        for candidate in entries {
            guard let level = integer(candidate, "BatteryPercent"), (0...100).contains(level) else { continue }
            reported.insert(level)
            reportsCharging = reportsCharging || (property(candidate, "IsCharging") as? Bool == true)
        }
        levels = reported
        charging = reportsCharging
    }
}

private func registryServices<Value>(_ className: String, ids: Set<UInt64>?,
                                     transform: (io_registry_entry_t) -> Value?) -> [Value]? {
    if let ids {
        return ids.sorted().compactMap { id in
            guard let matching = IORegistryEntryIDMatching(id) else { return nil }
            let entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
            guard entry != 0 else { return nil }
            defer { IOObjectRelease(entry) }
            return IOObjectConformsTo(entry, className) != 0 ? transform(entry) : nil
        }
    }
    guard let matching = IOServiceMatching(className) else { return nil }
    var entries: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &entries) == KERN_SUCCESS else {
        return nil
    }
    defer { IOObjectRelease(entries) }

    var values: [Value] = []
    while case let entry = IOIteratorNext(entries), entry != 0 {
        defer { IOObjectRelease(entry) }
        if let value = transform(entry) { values.append(value) }
    }
    return values
}

private func serviceID(_ entry: io_registry_entry_t) -> UInt64? {
    var id: UInt64 = 0
    return IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS ? id : nil
}

private func physicalUSBHostID(_ entry: io_registry_entry_t) -> UInt64? {
    var node = entry
    defer { if node != entry { IOObjectRelease(node) } }
    while IOObjectConformsTo(node, "IOUSBHostDevice") == 0 {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        if node != entry { IOObjectRelease(node) }
        node = parent
    }
    return serviceID(node)
}

private func childServices(_ entry: io_registry_entry_t) -> [io_registry_entry_t] {
    var iterator: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else {
        return []
    }
    defer { IOObjectRelease(iterator) }
    var children: [io_registry_entry_t] = []
    while case let child = IOIteratorNext(iterator), child != 0 {
        children.append(child)
    }
    return children
}

private func property(_ entry: io_registry_entry_t, _ key: String) -> CFTypeRef? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

private func integer(_ entry: io_registry_entry_t, _ key: String) -> Int? {
    guard let value = property(entry, key), CFGetTypeID(value) == CFNumberGetTypeID(),
          let number = value as? NSNumber else { return nil }
    return Int(exactly: number.doubleValue)
}

private func string(_ entry: io_registry_entry_t, _ key: String) -> String? {
    guard let value = property(entry, key) as? String else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}
