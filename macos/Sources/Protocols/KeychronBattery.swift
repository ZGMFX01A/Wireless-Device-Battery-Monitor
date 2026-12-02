import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

// Independently implemented from the mac-battery-monitor macOS observations, the
// vgn-battery and HaloBattery hardware captures, and the nape_pro Raw HID reference.
// The paired-device reads are receiver-local. A shared receiver must identify one
// supported device before a command may be forwarded to the mouse or trackball.
// Keychron Launcher main.e98bc085188e79a5.js (SHA-256
// 479643bbce68c40da9cc525bfec5a3f465aeb0216732440742d8d70e36d96b95): 4K protocol
// detection, paired model selector, base status and 1K Feature report 51.
// Hardware: maoleng/Wireless-Device-Battery-Monitor 22e3e8528f8415e656d4ef7830213a7c4ec0b594
// src/drivers/keychron.cpp (D030/M3); krisgfx 9f29d69579c176cf3e48d1a52a0602bee076919a
// src/drivers/keychron.cpp (D029/M6); whiskerd 98d27d0f8d9596c38586e04b40dd672f88f055cb
// src/drivers/keychron.rs and 2026-11-20-whiskerd-design.md (D031/M6 wake events).
enum KeychronBattery {
    static let vendor = 0x3434

    enum Model: Equatable {
        case m5, m6, m6LinkKM, nape
        case mouse1K(Int), mouse4K(Int)

        var name: String {
            switch self {
            case .m5: "Keychron M5"
            case .m6: "Keychron M6 8K"
            case .m6LinkKM: "Keychron M6"
            case .nape: "Keychron Nape Pro"
            case let .mouse1K(pid): KeychronBattery.oneKModels[pid] ?? "Keychron 1K mouse"
            case let .mouse4K(pid): KeychronBattery.fourKModels[pid] ?? "Keychron 4K mouse"
            }
        }
    }

    enum Route: Equatable {
        case ultraLink, m5USB, m6USB, linkKM, linkKMMouse, napeUSB
        case linkFourK, linkOneKA, linkOneKC

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .ultraLink, .m5USB, .m6USB:
                .init(usagePage: 0xFFC1, usage: 1, interfaceNumber: 4, inputSize: 64, outputSize: 64)
            case .linkKMMouse:
                .init(usagePage: 0xFFC1, usage: 1, interfaceNumber: 1, inputSize: 64, outputSize: 64)
            case .linkKM, .napeUSB:
                .init(usagePage: 0xFF60, usage: 0x0061, inputSize: 32, outputSize: 32)
            case .linkFourK:
                .init(usagePage: 0xFF0A, usage: 1, inputSize: 64, outputSize: 64)
            case .linkOneKA:
                .init(usagePage: 0x008C, usage: 1, interfaceNumber: 1)
            case .linkOneKC:
                .init(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 3, inputSize: 32, outputSize: 32)
            }
        }

        var device: Model? {
            switch self {
            case .m5USB: .m5
            case .m6USB: .m6
            case .napeUSB: .nape
            case .ultraLink, .linkKM, .linkKMMouse, .linkFourK, .linkOneKA, .linkOneKC: nil
            }
        }

        var receiverName: String {
            switch self {
            case .ultraLink: "Keychron Ultra-Link 8K"
            case .linkFourK: "Keychron 4K Link"
            case .linkOneKA, .linkOneKC: "Keychron 1K Link"
            default: "Keychron Link-KM"
            }
        }

        var powerCommand: Command {
            switch self {
            case .ultraLink, .m5USB: .ultraPowerFeature
            case .m6USB, .linkKMMouse: .ultraPowerOutput
            case .linkKM, .napeUSB: .napePower
            case .linkFourK: .fourKPower
            case .linkOneKA: .oneKPower
            case .linkOneKC: .oneKEvent
            }
        }

        var slotCommand: Command? {
            switch self {
            case .ultraLink: .ultraSlots
            case .linkKM: .napeSlots
            case .linkKMMouse: .linkKMMouseSlots
            case .linkOneKA: .oneKSlots
            case .linkOneKC: .oneKRawSlots
            case .linkFourK: nil
            case .m5USB, .m6USB, .napeUSB: nil
            }
        }
    }

    enum Command: Equatable {
        case ultraSlots, linkKMMouseSlots, ultraPowerFeature, ultraPowerOutput, napeSlots, napePower
        case fourKProbe, fourKModel, fourKPower, oneKSlots, oneKPower, oneKRawSlots, oneKEvent

        var report: [UInt8] {
            let bytes: [UInt8]
            let size: Int
            switch self {
            case .ultraSlots: bytes = [0xB5, 0x03]; size = 21
            case .linkKMMouseSlots: bytes = [0xB5, 0x03]; size = 64
            case .ultraPowerFeature, .ultraPowerOutput: bytes = [0xB3, 0x06]; size = 64
            case .napeSlots: bytes = [0xB2]; size = 32
            case .napePower: bytes = [0xA7, 0x31]; size = 32
            case .fourKProbe: return Self.nordic(0x01, subcommand: 1)
            case .fourKModel: return Self.nordic(0x40, subcommand: 0)
            case .fourKPower: return Self.nordic(0x41, subcommand: 1)
            case .oneKSlots: bytes = [0x51, 0x03]; size = 21
            case .oneKPower: bytes = [0x51, 0x06]; size = 21
            case .oneKRawSlots: bytes = [0xB2]; size = 32
            case .oneKEvent: return []
            }
            return bytes + Array(repeating: 0, count: size - bytes.count)
        }

        var type: VendorHID.ReportType {
            self == .ultraPowerFeature || self == .oneKSlots || self == .oneKPower ? .feature : .output
        }

        var reportID: UInt8 {
            switch self {
            case .ultraSlots, .linkKMMouseSlots: 0xB5
            case .ultraPowerFeature, .ultraPowerOutput: 0xB3
            case .oneKSlots, .oneKPower: 0x51
            case .oneKEvent: 0x54
            case .napeSlots, .napePower, .fourKProbe, .fourKModel, .fourKPower, .oneKRawSlots: 0
            }
        }

        private static func nordic(_ command: UInt8, subcommand: UInt8) -> [UInt8] {
            let fields = [command, 0, 0x81, subcommand] + Array(repeating: UInt8(0), count: 59)
            return fields + [0xA1 &- fields.reduce(0, &+)]
        }
    }

    enum Charge: Equatable {
        case discharging, charging, full
    }

    struct Reading: Equatable {
        let percent: Int
        let charge: Charge?
    }

    struct Result: Equatable {
        var model: Model?
        var reading: Reading? = nil
        var detail: String = "protocol.noReading"
        var checkLinkKMMouse = false
    }

    enum TransportFailure: Error { case featureSendRefused }

    static func route(vendor: Int, product: Int) -> Route? {
        guard vendor == Self.vendor else { return nil }
        switch product {
        case 0xD028: return .ultraLink
        case 0xD048: return .m5USB
        case 0xD049: return .m6USB
        case 0xD026: return .linkKM
        case 0xD029: return .linkKMMouse
        case 0xD030: return .linkOneKA
        case 0xD031: return .linkOneKC
        case 0xD038: return .linkFourK
        case 0x0440: return .napeUSB
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let route = route(for: device) else { return nil }
        let result = pollDevice(device: device, route: route)
        if result.checkLinkKMMouse {
            let mouse = pollDevice(device: device, route: .linkKMMouse)
            if mouse.model != nil {
                return [row(device: device, route: .linkKMMouse, result: mouse)]
            }
        }
        return [row(device: device, route: route, result: result)]
    }

    static func route(for device: VendorUSBDevice) -> Route? {
        guard let route = route(vendor: device.vendor, product: device.product) else { return nil }
        if route == .linkOneKC {
            // D031 is also tagged for gamepad handling in the Launcher. The raw
            // slot query requires the receiver identity observed in the capture.
            let name = device.productName?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name?.caseInsensitiveCompare("Keychron Link") == .orderedSame else { return nil }
        }
        return route
    }

    private static func pollDevice(device: VendorUSBDevice, route: Route) -> Result {
        do {
            if route == .linkOneKA { return try pollOneKFeature(device, route: route) }
            let reportGate: ((IOHIDDevice) -> Bool)?
            if route == .linkFourK || route == .linkOneKC {
                reportGate = { handle in
                    hasInputReport(handle, id: 0) && hasReport(handle, id: 0, type: kIOHIDElementTypeOutput)
                }
            } else {
                reportGate = nil
            }
            return try VendorHID.withSession(device: device, endpoint: route.endpoint, matchingReports: reportGate) { session in
                poll(route: route) { command, accepts in
                    if command == .oneKEvent { return try receiveOneKEvent(device, matching: accepts) }
                    do {
                        try session.send(command.report, type: command.type, reportID: command.reportID)
                    } catch VendorHID.Failure.io(let status)
                        where command == .ultraPowerFeature && unsupportedFeature(status) {
                        throw TransportFailure.featureSendRefused
                    }
                    return try session.receive(timeout: 0.6, matching: accepts)
                }
            }
        } catch VendorHID.Failure.endpoint where route == .linkKM {
            return Result(model: nil, detail: "protocol.endpoint", checkLinkKMMouse: true)
        } catch {
            return Result(model: route.device, detail: error.localizedDescription)
        }
    }

    static func row(device: VendorUSBDevice, route: Route, result: Result) -> DeviceSample {
        let name = result.model?.name ?? route.receiverName
        let connection = route.device == nil ? "2.4 GHz · " + device.connection : device.connection
        let detail: String
        if let reading = result.reading {
            switch reading.charge {
            case .charging: detail = "protocol.charging"
            case .full: detail = "protocol.charged"
            case .discharging: detail = "protocol.reported"
            case nil: detail = "protocol.chargeUnknown"
            }
        } else {
            detail = result.detail
        }
        return DeviceSample(id: device.id, name: name, category: result.model == nil ? .receiver : .mouse,
                            connection: connection, percent: result.reading?.percent, detail: detail,
                            charging: result.reading?.charge == .charging,
                            precision: result.reading == nil ? nil : .reportedPercent)
    }

    static func poll(route: Route, exchange: (Command, ([UInt8]) -> Bool) throws -> [UInt8]) -> Result {
        if route == .linkFourK { return pollFourK(exchange: exchange) }
        if route == .linkOneKA || route == .linkOneKC { return pollOneK(route: route, exchange: exchange) }
        var result = Result(model: route.device)
        do {
            if let command = route.slotCommand {
                let reply = try exchange(command) { slots($0, for: command) != nil }
                guard let linked = slots(reply, for: command) else { return result }
                guard !linked.isEmpty else {
                    result.detail = "protocol.receiverUnlinked"
                    return result
                }
                guard linked.count == 1, linked[0].vendor == vendor else { return result }
                switch (route, linked[0].product) {
                case (.ultraLink, 0xD048): result.model = .m5
                case (.ultraLink, 0xD049): result.model = .m6
                case (.linkKM, 0x4004): result.model = .nape
                case (.linkKMMouse, 0xD064): result.model = .m6LinkKM
                case (.linkKM, 0xD064):
                    result.checkLinkKMMouse = true
                    return result
                default: return result
                }
            }

            if route.powerCommand == .napePower {
                let response = try exchange(.napePower) { napeBattery($0) != nil }
                result.reading = napeBattery(response)
                return result
            }

            let response: [UInt8]
            do {
                response = try exchange(route.powerCommand, acceptsUltraResponse)
            } catch TransportFailure.featureSendRefused where route.powerCommand == .ultraPowerFeature {
                // Some D028 units reject SET_FEATURE; their documented output report
                // is byte-identical. Do not change collection or retry after a timeout.
                response = try exchange(.ultraPowerOutput, acceptsUltraResponse)
            }
            result.reading = ultraBattery(response)
        } catch VendorHID.Failure.timeout where route == .linkKM && result.model == nil {
            result.detail = "protocol.timeout"
            result.checkLinkKMMouse = true
        } catch {
            result.detail = error.localizedDescription
        }
        return result
    }

    private static let oneKModels: [Int: String] = [
        0xD032: "Keychron M3", 0xD033: "Keychron M3", 0xD035: "Keychron M1",
        0xD036: "Keychron M3 Mini", 0xD03E: "Keychron M3 Mini", 0xD03B: "Keychron M2",
        0xD03D: "Keychron M2 Mini", 0xD03F: "Keychron M6", 0xD044: "Keychron M7"
    ]

    private static let fourKModels: [Int: String] = [
        0x0620: "Keychron M3 Mini 4K", 0x0621: "Keychron M4 4K",
        0x0622: "Keychron M3 Mini 4K Metal", 0x0623: "Keychron M2 4K",
        0x0624: "Keychron M6 4K", 0x07A0: "Keychron M3 4K"
    ]

    private static func pollFourK(exchange: (Command, ([UInt8]) -> Bool) throws -> [UInt8]) -> Result {
        var result = Result(model: nil)
        do {
            let probe = try exchange(.fourKProbe) { fourKReply($0, command: .fourKProbe) }
            guard fourKReply(probe, command: .fourKProbe),
                  word(probe, at: 6) != 0x3434, word(probe, at: 6) != 0x362D else { return result }
            let identity = try exchange(.fourKModel) { fourKReply($0, command: .fourKModel) }
            guard fourKReply(identity, command: .fourKModel) else { return result }
            guard identity[6] == 1 else {
                if identity[6] == 0 { result.detail = "protocol.receiverUnlinked" }
                return result
            }
            let id = word(identity, at: 4)
            guard fourKModels[id] != nil else { return result }
            result.model = .mouse4K(id)
            let response = try exchange(.fourKPower) { fourKReply($0, command: .fourKPower) }
            guard fourKReply(response, command: .fourKPower),
                  (1...100).contains(response[6]), response[5] <= 3 else { return result }
            let state: Charge = response[5] == 2 ? .full : response[5] == 0 ? .discharging : .charging
            result.reading = Reading(percent: Int(response[6]), charge: state)
        } catch {
            result.detail = error.localizedDescription
        }
        return result
    }

    private static func fourKReply(_ report: [UInt8], command: Command) -> Bool {
        // The first byte and subcommand are echoed. The two middle bytes vary by firmware.
        let request = command.report
        return report.count == 64 && report[0] == request[0] && report[3] == request[3] && report != request
    }

    private static func pollOneK(route: Route, exchange: (Command, ([UInt8]) -> Bool) throws -> [UInt8]) -> Result {
        var result = Result(model: nil)
        let command: Command = route == .linkOneKA ? .oneKSlots : .oneKRawSlots
        do {
            let identity = try exchange(command) { slots($0, for: command) != nil }
            guard let linked = slots(identity, for: command) else { return result }
            guard !linked.isEmpty else {
                result.detail = "protocol.receiverUnlinked"
                return result
            }
            guard linked.count == 1, linked[0].vendor == vendor, oneKModels[linked[0].product] != nil else { return result }
            let pid = linked[0].product
            result.model = .mouse1K(pid)
            if route == .linkOneKA {
                let response = try exchange(.oneKPower) { oneKStatus($0, pairedPID: pid) != nil }
                result.reading = oneKStatus(response, pairedPID: pid)
            } else {
                let response = try exchange(.oneKEvent) { oneKEvent($0) != nil }
                guard let reading = oneKEvent(response) else { return result }
                // The event carries no PID. Discard it if the receiver changed links during the listen window.
                let confirmation = try exchange(command) { slots($0, for: command) != nil }
                guard let stillLinked = slots(confirmation, for: command), stillLinked.count == 1,
                      stillLinked[0].vendor == vendor, stillLinked[0].product == pid else {
                    return Result(model: nil, detail: "protocol.receiverUnlinked")
                }
                result.reading = reading
            }
        } catch {
            result.detail = error.localizedDescription
        }
        return result
    }

    private static let oneKFeatureSizes = [21, 1000, 1001]

    private static func oneKStatus(_ report: [UInt8], pairedPID: Int) -> Reading? {
        // The captured D030/M3 reports mode 1 even without the later link bit.
        // An online 51/03 slot and matching VID/PID are required in both cases.
        guard oneKFeatureSizes.contains(report.count), report.starts(with: [0x51, 0x06, 1]),
              word(report, at: 4) == vendor, word(report, at: 6) == pairedPID,
              report[10] & 0x07 == 1, (1...100).contains(report[11]), report[12] <= 2 else { return nil }
        let state: Charge = report[12] == 2 ? .full : report[12] == 1 ? .charging : .discharging
        return Reading(percent: Int(report[11]), charge: state)
    }

    private static func oneKEvent(_ report: [UInt8]) -> Reading? {
        guard [20, 21].contains(report.count), report.starts(with: [0x54, 0xE2, 1]),
              [1, 2].contains(report[3]), report[4] == 0, (1...100).contains(report[5]),
              report[6] == 2, report[7] == 2 else { return nil }
        return Reading(percent: Int(report[5]), charge: nil)
    }

    private static func word(_ report: [UInt8], at offset: Int) -> Int {
        Int(report[offset]) | Int(report[offset + 1]) << 8
    }

    private static func pollOneKFeature(_ device: VendorUSBDevice, route: Route) throws -> Result {
        try withOneKCollection(device, matching: { handle in
            featureLength(handle) != nil
        }) { listed in
            let service = IOHIDDeviceGetService(listed)
            guard service != 0, let handle = IOHIDDeviceCreate(kCFAllocatorDefault, service),
                  let size = featureLength(listed) else { throw VendorHID.Failure.endpoint }
            let options = IOOptionBits(kIOHIDOptionsTypeNone)
            try check(IOHIDDeviceOpen(handle, options))
            defer { IOHIDDeviceClose(handle, options) }
            return poll(route: route) { command, accepts in
                try getOneKFeature(handle, command: command, size: size, matching: accepts)
            }
        }
    }

    private static func getOneKFeature(_ handle: IOHIDDevice, command: Command, size: Int,
                                       matching: ([UInt8]) -> Bool) throws -> [UInt8] {
        let bytes = command.report
        let request = bytes + Array(repeating: UInt8(0), count: size - bytes.count)
        let reportID = Int(command.reportID)
        try check(request.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(handle, kIOHIDReportTypeFeature, reportID, $0.baseAddress!, $0.count)
        })
        // Only GETs are retried as newer data replaces the previous reply.
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.04)
            var response = [UInt8](repeating: 0, count: size)
            response[0] = command.reportID
            var length = size
            try check(response.withUnsafeMutableBufferPointer {
                IOHIDDeviceGetReport(handle, kIOHIDReportTypeFeature, reportID, $0.baseAddress!, &length)
            })
            guard (1...size).contains(length) else { continue }
            let frame = Array(response.prefix(length))
            if matching(frame) { return frame }
        }
        throw VendorHID.Failure.timeout
    }

    private static func receiveOneKEvent(_ device: VendorUSBDevice, matching: ([UInt8]) -> Bool) throws -> [UInt8] {
        try withOneKCollection(device, matching: { handle in
            [20, 21].contains(number(handle, kIOHIDMaxInputReportSizeKey) ?? 0) && hasInputReport(handle, id: 0x54)
        }) { handle in
            return try VendorHID.receiveInput(on: handle, timeout: 1, matching: matching)
        }
    }

    // 008C:0001 is the Launcher's BRIDGE collection on these two exact PIDs.
    // Select it locally so the shared vendor-page transport keeps its existing gate.
    private static func withOneKCollection<T>(_ device: VendorUSBDevice, matching: (IOHIDDevice) -> Bool,
                                              _ body: (IOHIDDevice) throws -> T) throws -> T {
        let endpoint = Route.linkOneKA.endpoint
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let identity: [String: Any] = [
            kIOHIDVendorIDKey: device.vendor, kIOHIDProductIDKey: device.product, kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, identity as CFDictionary)
        let handles = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let found = handles.filter { handle in
            VendorHID.interfaceNumber(handle, on: device.hostID) == endpoint.interfaceNumber
                && number(handle, kIOHIDPrimaryUsagePageKey) == endpoint.usagePage
                && number(handle, kIOHIDPrimaryUsageKey) == endpoint.usage && matching(handle)
        }
        guard found.count == 1, let handle = found.first else { throw VendorHID.Failure.endpoint }
        let service = IOHIDDeviceGetService(handle)
        guard service != 0 else { throw VendorHID.Failure.endpoint }
        let protected = IORegistryEntryCreateCFProperty(service, "RequiresTCCAuthorization" as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        if protected == true && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            throw VendorHID.Failure.access
        }
        return try withExtendedLifetime(manager) { try body(handle) }
    }

    private static func number(_ handle: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(handle, key as CFString) as? NSNumber)?.intValue
    }

    private static func featureLength(_ handle: IOHIDDevice) -> Int? {
        guard let maximum = number(handle, kIOHIDMaxFeatureReportSizeKey), oneKFeatureSizes.contains(maximum) else {
            return nil
        }
        let sizes = Set(elements(handle).compactMap { element -> Int? in
            guard IOHIDElementGetType(element) == kIOHIDElementTypeFeature,
                  IOHIDElementGetReportID(element) == 0x51, IOHIDElementGetReportSize(element) == 8 else { return nil }
            let length = 1 + Int(IOHIDElementGetReportCount(element))
            return oneKFeatureSizes.contains(length) && length <= maximum ? length : nil
        })
        return sizes.count == 1 ? sizes.first : nil
    }

    private static func elements(_ handle: IOHIDDevice) -> [IOHIDElement] {
        IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
    }

    private static func hasReport(_ handle: IOHIDDevice, id: UInt32, type: IOHIDElementType) -> Bool {
        elements(handle).contains { IOHIDElementGetType($0) == type && IOHIDElementGetReportID($0) == id }
    }

    private static func hasInputReport(_ handle: IOHIDDevice, id: UInt32) -> Bool {
        elements(handle).contains { element in
            guard IOHIDElementGetReportID(element) == id else { return false }
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes: return true
            default: return false
            }
        }
    }

    private static func check(_ status: IOReturn) throws {
        switch status {
        case kIOReturnSuccess: return
        case kIOReturnNotPermitted, kIOReturnNotPrivileged, kIOReturnExclusiveAccess: throw VendorHID.Failure.access
        case kIOReturnTimeout: throw VendorHID.Failure.timeout
        default: throw VendorHID.Failure.io(status)
        }
    }

    private struct Slot {
        let vendor: Int
        let product: Int
    }

    private static func slots(_ frame: [UInt8], for command: Command) -> [Slot]? {
        let first: Int
        let littleEndian: Bool
        let count: Int
        switch command {
        case .ultraSlots, .linkKMMouseSlots:
            guard [21, 64].contains(frame.count), frame.starts(with: [0xB6, 0x03]) else { return nil }
            first = 3
            littleEndian = true
            count = 3
        case .napeSlots:
            guard frame.count == 32, frame.first == 0xB2, frame != Command.napeSlots.report else { return nil }
            first = 2
            littleEndian = false
            count = 3
        case .oneKSlots:
            guard oneKFeatureSizes.contains(frame.count), frame.starts(with: [0x51, 0x03]), frame[2] <= 3,
                  frame.dropFirst(2).contains(where: { $0 != 0 }) else { return nil }
            first = 3
            littleEndian = true
            count = Int(frame[2])
        case .oneKRawSlots:
            guard frame.count == 32, frame.first == 0xB2, frame != command.report, frame[1] <= 5 else { return nil }
            first = 2
            littleEndian = true
            count = Int(frame[1])
        default: return nil
        }

        var linked: [Slot] = []
        for offset in stride(from: first, to: first + 5 * count, by: 5) {
            let status = frame[offset + 4]
            guard status <= 1 else { return nil }
            if status == 1 {
                let firstByte = littleEndian ? offset : offset + 1
                let secondByte = littleEndian ? offset + 1 : offset
                let vid = Int(frame[firstByte]) | Int(frame[secondByte]) << 8
                let pid = Int(frame[firstByte + 2]) | Int(frame[secondByte + 2]) << 8
                guard vid != 0, pid != 0 else { return nil }
                linked.append(Slot(vendor: vid, product: pid))
            }
        }
        return linked
    }

    private static func acceptsUltraResponse(_ frame: [UInt8]) -> Bool {
        frame.count == 64 && frame.starts(with: [0xB4, 0x06])
    }

    private static func ultraBattery(_ frame: [UInt8]) -> Reading? {
        guard acceptsUltraResponse(frame) else { return nil }
        let raw = frame[20]
        let percent = Int(raw & 0x7F)
        // This transport also reports zero for a nonresponding mouse.
        guard (1...100).contains(percent) else { return nil }
        return Reading(percent: percent, charge: charge(raw & 0x80 != 0, percent: percent))
    }

    private static func napeBattery(_ frame: [UInt8]) -> Reading? {
        guard frame.count == 32, frame.starts(with: [0xA7, 0x31]), frame != Command.napePower.report,
              frame[2] <= 100 else { return nil }
        let percent = Int(frame[2])
        let state = frame[3] <= 1 ? charge(frame[3] == 1, percent: percent) : nil
        return Reading(percent: percent, charge: state)
    }

    private static func charge(_ set: Bool, percent: Int) -> Charge {
        if !set { return .discharging }
        return percent == 100 ? .full : .charging
    }

    private static func unsupportedFeature(_ status: IOReturn) -> Bool {
        status == kIOReturnUnsupported || status == kIOReturnBadArgument || status == kIOReturnError
    }
}
