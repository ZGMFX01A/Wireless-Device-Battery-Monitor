import Foundation
import IOKit.hid

struct VendorUSBDevice {
    let vendor: Int
    let product: Int
    let hostID: UInt64
    let productName: String?
    let id: String
    let connection: String
}

enum VendorHID {
    struct Endpoint: Equatable {
        let usagePage: Int
        let usage: Int?
        var interfaceNumber: Int? = nil
        var inputSize: Int? = nil
        var outputSize: Int? = nil
        var featureSize: Int? = nil
        var allowsNonVendorPage = false

        func matches(usagePage: Int, usage: Int, interfaceNumber: Int,
                     inputSize: Int?, outputSize: Int?, featureSize: Int?, verifiesReports: Bool = false) -> Bool {
            let exactUsage = self.usage == usage
            let declaredInput = (self.inputSize ?? 0) > 0
            let declaredOutput = (self.outputSize ?? 0) > 0
            let declaredFeature = (self.featureSize ?? 0) > 0
            let provenInterface = self.interfaceNumber != nil && declaredInput && declaredOutput
            let provenReports = verifiesReports && declaredInput && (declaredOutput || declaredFeature)
            let provenWithoutUsage = self.usage == nil && (provenInterface || provenReports)
            // The documented HyperX collection uses page 01C0 on its vendor HID interface.
            let provenHyperXPage = allowsNonVendorPage && verifiesReports && self.usagePage == 0x01C0
                && self.usage == 1 && self.interfaceNumber == 3 && provenInterface
            return (self.usagePage >= 0xFF00 || provenHyperXPage)
                && self.usagePage == usagePage && (exactUsage || provenWithoutUsage)
                && (self.interfaceNumber == nil || self.interfaceNumber == interfaceNumber)
                && (self.inputSize == nil || self.inputSize == inputSize)
                && (self.outputSize == nil || self.outputSize == outputSize)
                && (self.featureSize == nil || self.featureSize == featureSize)
        }
    }

    enum ReportType { case output, feature }

    enum Failure: LocalizedError {
        case endpoint, access, invalidReport, timeout, io(IOReturn)

        var errorDescription: String? {
            switch self {
            case .endpoint: "protocol.endpoint"
            case .access: "protocol.access"
            case .invalidReport: "protocol.invalidReport"
            case .timeout: "protocol.timeout"
            case .io: "protocol.io"
            }
        }
    }

    static func withSession<T>(device: VendorUSBDevice, endpoint: Endpoint,
                               matchingReports: ((IOHIDDevice) -> Bool)? = nil,
                               _ body: (Session) throws -> T) throws -> T {
        try withSession(device: device, endpoints: [endpoint], matchingReports: matchingReports, body)
    }

    static func withSession<T>(device: VendorUSBDevice, endpoints: [Endpoint],
                               matchingReports: ((IOHIDDevice) -> Bool)? = nil,
                               _ body: (Session) throws -> T) throws -> T {
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, options)
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: device.vendor, kIOHIDProductIDKey: device.product,
            kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let handles = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let matches = handles.filter { handle in
            guard let interface = interfaceNumber(handle, on: device.hostID) else { return false }
            let inputSize = number(handle, kIOHIDMaxInputReportSizeKey)
            let outputSize = number(handle, kIOHIDMaxOutputReportSizeKey)
            let featureSize = number(handle, kIOHIDMaxFeatureReportSizeKey)
            let matchingEndpoint = endpoints.contains { endpoint in
                let usage: Int
                if let requested = endpoint.usage {
                    guard let page = UInt32(exactly: endpoint.usagePage), let id = UInt32(exactly: requested),
                          IOHIDDeviceConformsTo(handle, page, id) else { return false }
                    usage = requested
                } else {
                    guard number(handle, kIOHIDPrimaryUsagePageKey) == endpoint.usagePage,
                          let primary = number(handle, kIOHIDPrimaryUsageKey) else { return false }
                    usage = primary
                }
                return endpoint.matches(usagePage: endpoint.usagePage, usage: usage, interfaceNumber: interface,
                                        inputSize: inputSize, outputSize: outputSize, featureSize: featureSize,
                                        verifiesReports: matchingReports != nil)
            }
            return matchingEndpoint && (matchingReports?(handle) ?? true)
        }
        guard matches.count == 1, let listed = matches.first else { throw Failure.endpoint }
        return try withExtendedLifetime(manager) { try withFreshSession(on: listed, body) }
    }

    // The passive path opens a listener and never exposes the report-writing session to its caller.
    static func receiveInput(on listed: IOHIDDevice, timeout: TimeInterval,
                             matching: ([UInt8]) -> Bool) throws -> [UInt8] {
        try withFreshSession(on: listed) { try $0.receive(timeout: timeout, matching: matching) }
    }

    static func provesByteIOReports(_ handle: IOHIDDevice, usagePage: UInt32, usage: UInt32,
                                    reportID: UInt8, payloadBytes: UInt32) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        var inputs = Set<IOHIDElementCookie>()
        var outputs = Set<IOHIDElementCookie>()
        var collections = Set<IOHIDElementCookie>()
        for element in elements where IOHIDElementGetReportID(element) == UInt32(reportID) {
            var parent = IOHIDElementGetParent(element)
            while let collection = parent, IOHIDElementGetCollectionType(collection) != kIOHIDElementCollectionTypeApplication {
                parent = IOHIDElementGetParent(collection)
            }
            guard let collection = parent, IOHIDElementGetUsagePage(collection) == usagePage,
                  IOHIDElementGetUsage(collection) == usage else { continue }
            let type = IOHIDElementGetType(element)
            guard type == kIOHIDElementTypeInput_Misc || type == kIOHIDElementTypeOutput else { continue }
            guard IOHIDElementGetReportSize(element) == 8, IOHIDElementGetReportCount(element) == payloadBytes else { return false }
            collections.insert(IOHIDElementGetCookie(collection))
            if type == kIOHIDElementTypeOutput { outputs.insert(IOHIDElementGetCookie(element)) }
            else { inputs.insert(IOHIDElementGetCookie(element)) }
        }
        return collections.count == 1 && inputs.count == 1 && outputs.count == 1
    }

    private static func withFreshSession<T>(on listed: IOHIDDevice,
                                           _ body: (Session) throws -> T) throws -> T {
        let inputSize = number(listed, kIOHIDMaxInputReportSizeKey) ?? 0
        guard (0...4096).contains(inputSize) else { throw Failure.endpoint }
        // Keep the callback buffer alive until the fresh IOKit handle has been released.
        let buffer = inputSize == 0 ? nil : UnsafeMutablePointer<UInt8>.allocate(capacity: inputSize)
        defer { buffer?.deallocate() }
        return try autoreleasepool {
            let service = IOHIDDeviceGetService(listed)
            guard service != 0, let handle = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
                throw Failure.endpoint
            }
            let session = Session(handle: handle, inputSize: inputSize)
            return try session.run(buffer: buffer, options: IOOptionBits(kIOHIDOptionsTypeNone), body)
        }
    }

    private static func number(_ device: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }

    static func interfaceNumber(_ device: IOHIDDevice, on hostID: UInt64) -> Int? {
        var node = IOHIDDeviceGetService(device)
        guard node != 0 else { return nil }
        var retained: io_registry_entry_t = 0
        defer { if retained != 0 { IOObjectRelease(retained) } }
        var interface: Int?
        while true {
            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                var actualID: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(node, &actualID) == KERN_SUCCESS,
                      actualID == hostID else { return nil }
                return interface
            }
            if interface == nil, IOObjectConformsTo(node, "IOUSBHostInterface") != 0 {
                func property(_ key: String) -> Int? {
                    let value = IORegistryEntryCreateCFProperty(node, key as CFString,
                                                               kCFAllocatorDefault, 0)?.takeRetainedValue()
                    return (value as? NSNumber)?.intValue
                }
                guard property("bInterfaceClass") == 3 else { return nil }
                interface = property("bInterfaceNumber")
            }

            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            if retained != 0 { IOObjectRelease(retained) }
            retained = parent
            node = parent
        }
    }

    private static func check(_ status: IOReturn) throws {
        switch status {
        case kIOReturnSuccess: return
        case kIOReturnNotPermitted, kIOReturnNotPrivileged, kIOReturnExclusiveAccess: throw Failure.access
        case kIOReturnTimeout: throw Failure.timeout
        default: throw Failure.io(status)
        }
    }

    // Uses a private mode so input callbacks and their owning session run on the same worker.
    final class Session {
        private let handle: IOHIDDevice
        private let inputSize: Int
        private let mode = CFRunLoopMode(rawValue: "WB-001.VendorBattery" as CFString)
        private var reports: [[UInt8]] = []
        private var inputError: IOReturn?
        private var listening = false

        var featureReportSize: Int? { VendorHID.number(handle, kIOHIDMaxFeatureReportSizeKey) }

        fileprivate init(handle: IOHIDDevice, inputSize: Int) {
            self.handle = handle
            self.inputSize = inputSize
        }

        fileprivate func run<T>(buffer: UnsafeMutablePointer<UInt8>?, options: IOOptionBits,
                                _ body: (Session) throws -> T) throws -> T {
            try check(IOHIDDeviceOpen(handle, options))
            guard let buffer, let loop = CFRunLoopGetCurrent() else {
                defer { IOHIDDeviceClose(handle, options) }
                return try body(self)
            }
            let retained = Unmanaged.passRetained(self)
            let context = retained.toOpaque()
            IOHIDDeviceRegisterInputReportCallback(handle, buffer, inputSize, { context, status, _, type, id, data, count in
                guard let context, type == kIOHIDReportTypeInput else { return }
                let session = Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
                session.record(status: status, id: id, data: data, count: count)
            }, context)
            IOHIDDeviceScheduleWithRunLoop(handle, loop, mode.rawValue)
            listening = true
            defer {
                listening = false
                IOHIDDeviceRegisterInputReportCallback(handle, buffer, inputSize, nil, context)
                IOHIDDeviceUnscheduleFromRunLoop(handle, loop, mode.rawValue)
                IOHIDDeviceClose(handle, options)
                retained.release()
            }
            return try body(self)
        }

        func send(_ report: [UInt8], type: ReportType, reportID: UInt8) throws {
            guard (1...4096).contains(report.count), reportID == 0 || report.first == reportID else {
                throw Failure.invalidReport
            }
            // Deliver already-queued input before opening a new response window.
            if listening { CFRunLoopRunInMode(mode, 0.001, false) }
            reports.removeAll(keepingCapacity: true)
            inputError = nil
            let ioType = type == .output ? kIOHIDReportTypeOutput : kIOHIDReportTypeFeature
            try check(report.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(handle, ioType, Int(reportID), $0.baseAddress!, $0.count)
            })
        }

        func receive(timeout: TimeInterval, matching: ([UInt8]) -> Bool) throws -> [UInt8] {
            guard listening else { throw Failure.endpoint }
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while true {
                if let inputError { try check(inputError) }
                while !reports.isEmpty {
                    let report = reports.removeFirst()
                    if matching(report) { return report }
                }
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { throw Failure.timeout }
                let state = CFRunLoopRunInMode(mode, remaining, true)
                guard state != .finished && state != .stopped else { throw Failure.timeout }
            }
        }

        func getFeature(reportID: UInt8, size: Int) throws -> [UInt8] {
            guard (1...4096).contains(size) else { throw Failure.invalidReport }
            var count = size
            var report = Array(repeating: UInt8(0), count: size)
            report[0] = reportID
            try check(report.withUnsafeMutableBufferPointer {
                IOHIDDeviceGetReport(handle, kIOHIDReportTypeFeature, Int(reportID), $0.baseAddress!, &count)
            })
            guard (1...size).contains(count), reportID == 0 || report[0] == reportID else {
                throw Failure.invalidReport
            }
            return Array(report.prefix(count))
        }

        private func record(status: IOReturn, id: UInt32, data: UnsafeMutablePointer<UInt8>, count: Int) {
            guard status == kIOReturnSuccess else {
                inputError = status
                return
            }
            guard count > 0, count <= inputSize, id == 0 || UInt32(data[0]) == id,
                  reports.count < 32 else { return }
            reports.append(Array(UnsafeBufferPointer(start: data, count: count)))
        }
    }
}
