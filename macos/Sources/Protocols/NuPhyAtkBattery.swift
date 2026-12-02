import Foundation
import IOKit.hid
import IOKit.hidsystem

// Independent implementation from wire facts. NuPhyIO main.879eac07.js (SHA-256
// 7d5aebd59980ba279ac56fa3420036156fb32b6bbee187f983e79be8b1bd767a) lists A011 and
// 8F01 at 0001:0000 and uses report 0 / 64 bytes. A011 capture and Z87 collection:
// maoleng/Wireless-Device-Battery-Monitor 22e3e8528f8415e656d4ef7830213a7c4ec0b594,
// docs/nuphy.md and src/drivers/atk_keyboard.cpp. battery-hub/battery-hub #300
// enumerates the 8F01 dongle, but contains no battery reply to this request.
// ATK HUB 3.2.29, keyboard-info.util-D8BvmqVT.js; hardware in HaloBattery (MIT)
// 0a0fb7a2c324c8e8e3e044da44acb9f942bd4317: docs/protocols.md and PRs #308/#368/#407.
enum NuPhyAtkBattery {
    enum Route: String, Hashable {
        case wh80USB, wh80Receiver, v75xUSB, v75xReceiver, n75ProReceiver, z87Receiver

        var isWH80: Bool { self == .wh80USB || self == .wh80Receiver }
        var wireless: Bool { self != .wh80USB && self != .v75xUSB }
        var reportID: UInt8 { isWH80 ? 0 : 4 }

        var name: String {
            switch self {
            case .wh80USB, .wh80Receiver: "NuPhy WH80"
            case .v75xUSB, .v75xReceiver: "ATK V75X"
            case .n75ProReceiver: "VGN N75 Pro"
            case .z87Receiver: "ATK Z87"
            }
        }

        var evisionEndpoints: [VendorHID.Endpoint] {
            guard !isWH80 else { return [] }
            let sizes = self == .z87Receiver ? [64] : [32, 64]
            let interface = self == .v75xReceiver || self == .n75ProReceiver ? 1 : nil
            return sizes.map { size in
                .init(usagePage: 0xff1c, usage: 0x0092, interfaceNumber: interface,
                      inputSize: size, outputSize: size)
            }
        }

        func matchesWH80(interface: Int?, page: Int?, usage: Int?, input: Int?, output: Int?) -> Bool {
            isWH80 && interface != nil && (self == .wh80Receiver || interface == 1)
                && page == 1 && usage == 0 && input == 64 && output == 64
        }
    }

    static func route(for device: VendorUSBDevice) -> Route? {
        let product = device.productName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch (device.vendor, device.product, product) {
        case (0x19f5, 0xa011, _): return .wh80USB
        case (0x19f5, 0x8f01, "nuphy wh80 dongle"): return .wh80Receiver
        case (0x320f, 0x5055, "atk v75x"): return .v75xUSB
        case (0x320f, 0x5088, "atk v75x 2.4g dongle"): return .v75xReceiver
        case (0x320f, 0x5088, "vgn n75 pro 2.4g dongle"): return .n75ProReceiver
        case (0x373b, 0x1012, "atk z87 dongle"): return .z87Receiver
        default: return nil
        }
    }

    enum Reply: Equatable {
        case measurement(Int, charging: Bool)
        case asleep
    }

    struct Request {
        let route: Route
        let size: Int
        let tag: UInt16

        var bytes: [UInt8] {
            let prefix: [UInt8]
            if route.isWH80 {
                prefix = [0x55, 0x05, 0, 0x21, 1, 0x20, 0, 0]
            } else {
                prefix = [4, UInt8(truncatingIfNeeded: tag), UInt8(tag >> 8), 0x1a]
            }
            return prefix + Array(repeating: 0, count: size - prefix.count)
        }

        func decode(_ report: [UInt8]) -> Reply? {
            guard report.count == size else { return nil }
            if route.isWH80 {
                guard size == 64, report.starts(with: [0xaa, 0x05, 0]),
                      report[4..<8].elementsEqual([1, 0x20, 0, 0]),
                      report[3] == report[4...].reduce(0, &+) else { return nil }
                let percent = Int(report[8] & 0x7f)
                let charging = report[8] & 0x80 != 0
                guard percent <= 100 else { return nil }
                if route.wireless && percent == 0 && !charging { return .asleep }
                return .measurement(percent, charging: charging)
            }

            guard size == 32 || size == 64, report[0] == 4,
                  report[1] == UInt8(truncatingIfNeeded: tag), report[2] == UInt8(tag >> 8) else { return nil }
            if route.wireless && report[3] == 0xff { return .asleep }
            guard report[3] == 0x1a, report[4] == 0, report[5] == 0, report[6] == 0,
                  report != bytes, report[8] <= 100, report[9] <= 2 else { return nil }
            let percent = Int(report[8])
            // N75 Pro and Z87 have discharging captures only. Keep the witnessed
            // level while leaving their charging transition unasserted.
            let charging = (route == .v75xUSB || route == .v75xReceiver) && report[9] != 0
            if percent == 0 && report[9] == 0 { return .asleep }
            return .measurement(percent, charging: charging)
        }
    }

    typealias Exchange = (Request, ([UInt8]) -> Bool) throws -> [UInt8]
    typealias Read = (Route, UInt16) throws -> Reply

    static func read(_ request: Request, exchange: Exchange) throws -> Reply {
        let data = try exchange(request) { request.decode($0) != nil }
        guard let reply = request.decode(data) else { throw VendorHID.Failure.invalidReport }
        return reply
    }

    private static let poller = Poller()

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        poller.samples(for: device, clock: { ProcessInfo.processInfo.systemUptime }) { route, tag in
            if route.isWH80 {
                let request = Request(route: route, size: 64, tag: tag)
                return try read(request) { request, matching in
                    try readWH80(device, request: request, matching: matching)
                }
            }
            return try readEvision(device, route: route, tag: tag)
        }
    }

    private static func readEvision(_ device: VendorUSBDevice, route: Route, tag: UInt16) throws -> Reply {
        var length = 0
        return try VendorHID.withSession(device: device, endpoints: route.evisionEndpoints, matchingReports: { handle in
            guard let product = IOHIDDeviceGetProperty(handle, kIOHIDProductKey as CFString) as? String,
                  product.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(
                    device.productName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") == .orderedSame,
                  hasOnlyReport(handle, page: 0xff1c, usage: 0x0092, id: 4),
                  let size = number(handle, kIOHIDMaxOutputReportSizeKey) else { return false }
            length = size
            return true
        }) { session in
            try read(Request(route: route, size: length, tag: tag)) { request, matching in
                try session.send(request.bytes, type: .output, reportID: request.route.reportID)
                return try session.receive(timeout: 1, matching: matching)
            }
        }
    }

    private static func readWH80(_ device: VendorUSBDevice, request: Request,
                                matching: ([UInt8]) -> Bool) throws -> [UInt8] {
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, options)
        let identity: [String: Any] = [
            kIOHIDVendorIDKey: device.vendor, kIOHIDProductIDKey: device.product, kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, identity as CFDictionary)
        let handles = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        // NuPhyIO's collection is Generic Desktop/Undefined, distinct from a keyboard Usage 6.
        // It cannot use the shared transport's vendor-page gate.
        let candidates = handles.filter { handle in
            request.route.matchesWH80(interface: VendorHID.interfaceNumber(handle, on: device.hostID),
                                      page: number(handle, kIOHIDPrimaryUsagePageKey),
                                      usage: number(handle, kIOHIDPrimaryUsageKey),
                                      input: number(handle, kIOHIDMaxInputReportSizeKey),
                                      output: number(handle, kIOHIDMaxOutputReportSizeKey))
                && hasOnlyReport(handle, page: 1, usage: 0, id: 0)
        }
        guard candidates.count == 1, let candidate = candidates.first else { throw VendorHID.Failure.endpoint }
        let service = IOHIDDeviceGetService(candidate)
        guard service != 0, let handle = IOHIDDeviceCreate(kCFAllocatorDefault, service),
              let loop = CFRunLoopGetCurrent() else { throw VendorHID.Failure.endpoint }
        let protected = IORegistryEntryCreateCFProperty(service, "RequiresTCCAuthorization" as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        if protected == true && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            throw VendorHID.Failure.access
        }
        return try withExtendedLifetime(manager) {
            try exchangeWH80(handle, loop: loop, request: request, matching: matching)
        }
    }

    private final class WH80Input {
        var reports: [[UInt8]] = []
        var status: IOReturn = kIOReturnSuccess
    }

    private static func exchangeWH80(_ handle: IOHIDDevice, loop: CFRunLoop, request: Request,
                                     matching: ([UInt8]) -> Bool) throws -> [UInt8] {
        let input = WH80Input()
        let context = Unmanaged.passRetained(input)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: request.size)
        let mode = CFRunLoopMode(rawValue: "WB-001.NuPhyWH80" as CFString)
        defer {
            context.release()
            buffer.deallocate()
        }
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        try check(IOHIDDeviceOpen(handle, options))
        defer { IOHIDDeviceClose(handle, options) }
        IOHIDDeviceRegisterInputReportCallback(handle, buffer, request.size, { pointer, status, _, type, id, data, length in
            guard let pointer, type == kIOHIDReportTypeInput else { return }
            let input = Unmanaged<WH80Input>.fromOpaque(pointer).takeUnretainedValue()
            guard status == kIOReturnSuccess else { input.status = status; return }
            if id == 0 && length == 64 && input.reports.count < 8 {
                input.reports.append(Array(UnsafeBufferPointer(start: data, count: length)))
            }
        }, context.toOpaque())
        IOHIDDeviceScheduleWithRunLoop(handle, loop, mode.rawValue)
        defer {
            IOHIDDeviceRegisterInputReportCallback(handle, buffer, request.size, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(handle, loop, mode.rawValue)
        }

        CFRunLoopRunInMode(mode, 0.001, false)
        input.reports.removeAll()
        try check(input.status)
        try check(request.bytes.withUnsafeBufferPointer { bytes in
            IOHIDDeviceSetReport(handle, kIOHIDReportTypeOutput, 0, bytes.baseAddress!, bytes.count)
        })
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        while true {
            try check(input.status)
            if let reply = input.reports.first(where: matching) { return reply }
            input.reports.removeAll()
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw VendorHID.Failure.timeout }
            let state = CFRunLoopRunInMode(mode, remaining, true)
            guard state != .finished && state != .stopped else { throw VendorHID.Failure.timeout }
        }
    }

    private static func number(_ handle: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(handle, key as CFString) as? NSNumber)?.intValue
    }

    private static func hasOnlyReport(_ handle: IOHIDDevice, page: UInt32, usage: UInt32, id: UInt32) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        var inputs: Set<UInt32> = []
        var outputs: Set<UInt32> = []
        for element in elements where inCollection(element, page: page, usage: usage) {
            let report = IOHIDElementGetReportID(element)
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes: inputs.insert(report)
            case kIOHIDElementTypeOutput: outputs.insert(report)
            default: break
            }
        }
        return inputs == [id] && outputs == [id]
    }

    private static func inCollection(_ element: IOHIDElement, page: UInt32, usage: UInt32) -> Bool {
        var ancestor = IOHIDElementGetParent(element)
        while let collection = ancestor {
            if IOHIDElementGetUsagePage(collection) == page && IOHIDElementGetUsage(collection) == usage {
                return true
            }
            ancestor = IOHIDElementGetParent(collection)
        }
        return false
    }

    private static func check(_ status: IOReturn) throws {
        switch status {
        case kIOReturnSuccess: return
        case kIOReturnNotPermitted, kIOReturnNotPrivileged, kIOReturnExclusiveAccess: throw VendorHID.Failure.access
        case kIOReturnTimeout: throw VendorHID.Failure.timeout
        default: throw VendorHID.Failure.io(status)
        }
    }

    final class Poller: @unchecked Sendable {
        // Upstream also bounds wireless reads, since a query can postpone sleep.
        static let wirelessInterval: TimeInterval = 10 * 60

        private struct Attachment: Hashable {
            let route: Route
            let host: UInt64
            let fallback: String?
        }

        private struct State {
            var lastSeen: TimeInterval
            var next = -TimeInterval.infinity
            var inFlight = false
            var sample: DeviceSample?
        }

        private let lock = NSLock()
        private var states: [Attachment: State] = [:]
        private var tag = UInt16.random(in: 1...UInt16.max)

        func samples(for device: VendorUSBDevice, clock: () -> TimeInterval, read: Read) -> [DeviceSample]? {
            guard let route = NuPhyAtkBattery.route(for: device) else { return nil }
            let key = Attachment(route: route, host: device.hostID, fallback: device.hostID == 0 ? device.id : nil)
            let now = clock()
            let reservation: (tag: UInt16?, sample: DeviceSample?) = lock.withLock {
                states = states.filter { $0.value.inFlight || now - $0.value.lastSeen < 60 * 60 }
                var state = states[key] ?? State(lastSeen: now)
                state.lastSeen = now
                let due = !state.inFlight && now >= state.next
                if due { state.inFlight = true }
                states[key] = state
                if due { tag = tag == .max ? 1 : tag + 1 }
                return (due ? tag : nil, state.sample)
            }
            guard let tag = reservation.tag else { return reservation.sample.map { [$0] } }

            let sample = result(for: device, route: route, tag: tag, read: read)
            let completed = clock()
            lock.withLock {
                let lastSeen = max(completed, states[key]?.lastSeen ?? now)
                states[key] = State(lastSeen: lastSeen, next: completed + (route.wireless ? Self.wirelessInterval : 0),
                                    inFlight: false, sample: sample)
            }
            return sample.map { [$0] }
        }

        private func result(for device: VendorUSBDevice, route: Route, tag: UInt16, read: Read) -> DeviceSample? {
            var percent: Int?
            var charging = false
            let detail: String
            do {
                switch try read(route, tag) {
                case let .measurement(level, isCharging):
                    percent = level
                    charging = isCharging
                    switch route {
                    case .wh80USB, .wh80Receiver: detail = charging ? "protocol.charging" : "protocol.quantized"
                    case .v75xUSB, .v75xReceiver: detail = charging ? "protocol.charging" : "protocol.reported"
                    case .n75ProReceiver, .z87Receiver: detail = "protocol.chargeUnknown"
                    }
                case .asleep: detail = "protocol.noReading"
                }
            } catch VendorHID.Failure.endpoint {
                return nil
            } catch {
                detail = error.localizedDescription
            }
            return DeviceSample(id: device.id, name: route.name, category: .keyboard,
                                connection: route.wireless ? "2.4 GHz · \(device.connection)" : device.connection,
                                percent: percent, detail: detail, charging: charging,
                                precision: percent.map { _ in route.isWH80 ? .quantized : .reportedPercent })
        }
    }
}
