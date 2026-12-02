import Foundation
import IOKit.hid

enum LogitechUSB {
    static let vendor = 0x046d
    static let validatedProduct = 0xc53f
    private static let additionalLightspeed: Set<Int> = [0xc539, 0xc53a, 0xc53d, 0xc541, 0xc545, 0xc547]

    // Public upstream history, 178e5c511868add6cf1417f0ad0e6647ddb496b3:devices.py.
    // SPDX-FileCopyrightText: 2026 ZGMFX01A
    // SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
    static let receiverProducts = additionalLightspeed.union([0xc52b, 0xc532, validatedProduct, 0xc548])
    static let activeProducts = receiverProducts

    // Logitech's Unifying DJ specification and Solaar e7304c4 base_usb.py: HID control is at MI_02.
    // LIGHTSPEED MI_02 and slot 1: Solaar #2505 (C539), #2222 (C53A), #1610 (C53D),
    // #2330 (C541), #2560 (C547), and upstream issue #4 (C547 Windows).
    // C545: libratbag #1008 (MI_02), OpenLogi #2133 (slots 1 and 2).
    private struct ReceiverProfile {
        let connection: String
        let family: HIDPP.ReceiverProtocol?

        init?(product: Int) {
            switch product {
            case 0xc52b, 0xc532: (connection, family) = ("Unifying", .unifying)
            case 0xc548: (connection, family) = ("Bolt", .bolt)
            case LogitechUSB.validatedProduct: (connection, family) = ("LIGHTSPEED", nil)
            case let id where additionalLightspeed.contains(id): (connection, family) = ("LIGHTSPEED", nil)
            default: return nil
            }
        }
    }

    struct ReceiverSample {
        let location: Int
        let product: Int
        let hostID: UInt64
        let device: DeviceSample
        var secondaryWirelessPID: UInt16? = nil
    }

    struct Known: Sendable {
        let rows: Set<String>
        var secondaryWirelessPID: UInt16? = nil
    }

    private struct ReceiverIdentity {
        let location: Int
        let product: Int
        let hostID: UInt64
        let address: String

        var idPrefix: String { "hidpp-046d-\(String(product, radix: 16))-\(address)" }

        func sample(_ row: DeviceSample, secondaryWirelessPID: UInt16? = nil) -> ReceiverSample {
            ReceiverSample(location: location, product: product, hostID: hostID, device: row,
                           secondaryWirelessPID: secondaryWirelessPID)
        }
    }

    private struct Interface {
        let handle: IOHIDDevice
        let location: Int
        let hostID: UInt64
        let product: Int
        let inputSize: Int?
    }

    static func readReceivers(known: [UInt64: Known]? = nil) -> [ReceiverSample] {
        if known?.isEmpty == true { return [] }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = activeProducts.sorted().map { product -> CFDictionary in
            [kIOHIDVendorIDKey: vendor, kIOHIDProductIDKey: product, kIOHIDTransportKey: "USB"] as CFDictionary
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let interfaces = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let endpoints = Dictionary(grouping: interfaces.compactMap(candidate), by: \.hostID)
        return withExtendedLifetime(manager) {
            endpoints.flatMap { host, group -> [ReceiverSample] in
                if let known, known[host] == nil { return [] }
                return read(group, known: known?[host])
            }
        }
    }

    private static func candidate(_ handle: IOHIDDevice) -> Interface? {
        guard let product = number(handle, kIOHIDProductIDKey), activeProducts.contains(product),
              let (hostID, location) = physicalReceiver(handle, product: product) else { return nil }
        let capacity = number(handle, kIOHIDMaxInputReportSizeKey)
        let outputCapacity = number(handle, kIOHIDMaxOutputReportSizeKey)
        let usable = IOHIDDeviceConformsTo(handle, 0xff00, 1) && IOHIDDeviceConformsTo(handle, 0xff00, 2)
            && (HIDPP.longSize...64).contains(capacity ?? 0)
            && (HIDPP.longSize...64).contains(outputCapacity ?? 0)
        return Interface(handle: handle, location: location, hostID: hostID, product: product,
                         inputSize: usable ? capacity : nil)
    }

    private static func physicalReceiver(_ handle: IOHIDDevice, product: Int) -> (UInt64, Int)? {
        var node = IOHIDDeviceGetService(handle)
        guard node != 0 else { return nil }
        var retained: io_registry_entry_t = 0
        defer { if retained != 0 { IOObjectRelease(retained) } }

        var matchedInterface = false
        while true {
            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                var hostID: UInt64 = 0
                guard matchedInterface, property(node, "idVendor") == vendor,
                      property(node, "idProduct") == product,
                      IORegistryEntryGetRegistryEntryID(node, &hostID) == KERN_SUCCESS else { return nil }
                let location = property(node, "locationID") ?? number(handle, kIOHIDLocationIDKey) ?? 0
                return (hostID, location)
            }
            if !matchedInterface, IOObjectConformsTo(node, "IOUSBHostInterface") != 0 {
                guard property(node, "bInterfaceClass") == 3, property(node, "bInterfaceNumber") == 2 else {
                    return nil
                }
                matchedInterface = true
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            if retained != 0 { IOObjectRelease(retained) }
            retained = parent
            node = parent
        }
    }

    private static func read(_ group: [Interface], known: Known?) -> [ReceiverSample] {
        guard let receiver = group.first, let profile = ReceiverProfile(product: receiver.product) else { return [] }
        let address = receiver.location == 0 ? "registry-\(receiver.hostID)" : String(receiver.location, radix: 16)
        let identity = ReceiverIdentity(location: receiver.location, product: receiver.product,
                                        hostID: receiver.hostID, address: address)
        let endpoints = group.filter { $0.inputSize != nil }
        guard endpoints.count == 1, let endpoint = endpoints.first, let inputSize = endpoint.inputSize else {
            let detail = endpoints.isEmpty ? "接收器未暴露已验证的 HID++ 长报文接口" : "无法确定唯一的 HID++ 接口"
            return [receiverRow(identity: identity, profile: profile, detail: detail)]
        }
        do {
            let timeout: TimeInterval = profile.family != nil ? 6 : (receiver.product == 0xc545 ? 4 : 2)
            return try HIDPPTransport.withSession(listed: endpoint.handle, inputSize: inputSize, timeout: timeout) { transact in
                samples(vendor: vendor, product: receiver.product, location: receiver.location, hostID: receiver.hostID,
                        address: address, echo: UInt8.random(in: 1...255), known: known, transact: transact) ?? []
            }
        } catch {
            return [receiverRow(identity: identity, profile: profile, detail: error.localizedDescription)]
        }
    }

    static func samples(vendor: Int, product: Int, location: Int, hostID: UInt64 = 0, address: String,
                        echo: UInt8, known: Known? = nil, transact: HIDPP.Transact) -> [ReceiverSample]? {
        guard vendor == Self.vendor, let profile = ReceiverProfile(product: product) else { return nil }
        let identity = ReceiverIdentity(location: location, product: product, hostID: hostID, address: address)
        return samples(profile: profile, identity: identity, echo: echo, known: known, transact: transact)
    }

    private static func samples(profile: ReceiverProfile, identity: ReceiverIdentity,
                                echo: UInt8, known: Known?, transact: HIDPP.Transact) -> [ReceiverSample] {
        guard let family = profile.family else {
            return lightspeedSamples(profile: profile, identity: identity, echo: echo, known: known, transact: transact)
        }

        var slots: [HIDPP.PairedSlot] = []
        var firstError: (any Error)?
        for index: UInt8 in 1...6 {
            let prefix = "\(identity.idPrefix)-\(index)-"
            guard known?.rows.contains(where: { $0.hasPrefix(prefix) }) ?? true else { continue }
            do {
                if let slot = try HIDPP.pairedSlot(index, family: family, transact: transact),
                   known?.rows.contains(prefix + String(format: "%04X", slot.wirelessPID)) ?? true {
                    slots.append(slot)
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        guard !slots.isEmpty else {
            let detail = firstError?.localizedDescription ?? "接收器未发现已配对外设"
            return [receiverRow(identity: identity, profile: profile, detail: detail)]
        }

        return slots.map { slot in
            var liveName: String?
            let result: Result<HIDPP.Reading, any Error>
            do {
                let scan = try readFeatureSlot(slot.index, shortPing: true, echo: echo, transact: transact)
                liveName = scan.name
                result = scan.battery
            } catch HIDPP.Failure.rejected(0x8f, 0x01) where family == .unifying {
                result = Result { try HIDPP.readLegacyBattery(slot: slot.index, transact: transact) }
            } catch {
                result = .failure(error)
            }
            let model = String(format: "%04X", slot.wirelessPID)
            let name = liveName ?? HIDPP.pairedName(slot.index, family: family, transact: transact)
                ?? "罗技外设 \(model) · 槽位 \(slot.index)"
            return identity.sample(peripheral(id: "\(identity.idPrefix)-\(slot.index)-\(model)", name: name,
                                              category: slot.category, connection: profile.connection, reading: result))
        }
    }

    private static func lightspeedSamples(profile: ReceiverProfile, identity: ReceiverIdentity,
                                         echo: UInt8, known: Known?, transact: HIDPP.Transact) -> [ReceiverSample] {
        var rows: [ReceiverSample] = []
        var firstFailure: (any Error)?
        if known?.rows.contains("\(identity.idPrefix)-1") ?? true {
            do {
                rows.append(try lightspeedSlot(1, paired: nil, profile: profile, identity: identity,
                                               echo: echo, transact: transact))
            } catch {
                firstFailure = error
            }
        }

        // Only C545 has separately verified a battery-bearing slot 2. Read its
        // pairing record before addressing that slot. C53A slot 7 is the Powerplay
        // companion controller, whose connection events do not represent a battery.
        if identity.product == 0xc545, known?.rows.contains("\(identity.idPrefix)-2") ?? true,
           let second = try? HIDPP.pairedSlot(2, family: .unifying, transact: transact),
           known == nil || known?.secondaryWirelessPID == second.wirelessPID {
            do {
                rows.append(try lightspeedSlot(2, paired: second, profile: profile, identity: identity,
                                               echo: echo, transact: transact))
            } catch {
                let row = peripheral(id: "\(identity.idPrefix)-2", name: lightspeedName(second, transact: transact),
                                     category: second.category, connection: profile.connection, reading: .failure(error))
                rows.append(identity.sample(row, secondaryWirelessPID: second.wirelessPID))
            }
        }
        if rows.isEmpty {
            return [receiverRow(identity: identity, profile: profile,
                                detail: firstFailure?.localizedDescription ?? "接收器未发现已配对外设")]
        }
        return rows
    }

    private static func lightspeedSlot(_ slot: UInt8, paired: HIDPP.PairedSlot?, profile: ReceiverProfile,
                                       identity: ReceiverIdentity, echo: UInt8,
                                       transact: HIDPP.Transact) throws -> ReceiverSample {
        let existingMode = identity.product == validatedProduct
        var nameFeature: UInt8?
        func exchange(_ command: HIDPP.Command) throws -> [UInt8] {
            let short = !existingMode && command.feature == 0 && command.function == 1
            return try transact(.feature(slot: slot, command, short: short))
        }
        let scan = try HIDPP.read(echo: echo) { command in
            let payload = try exchange(command)
            if command.feature == 0, command.function == 0, command.parameters == [0, 5] {
                nameFeature = payload.first
            }
            return payload
        }

        var battery = scan.battery
        if !existingMode, case .failure(let error) = battery, case HIDPP.Failure.noPercentage = error,
           let estimate = try? lightspeedVoltage(exchange) {
            battery = .success(estimate)
        }
        let category = existingMode ? .mouse : lightspeedCategory(nameFeature, exchange: exchange)
            ?? paired?.category ?? .other
        let name = scan.name ?? paired.map { lightspeedName($0, transact: transact) } ?? "罗技 LIGHTSPEED 外设"
        let row = peripheral(id: "\(identity.idPrefix)-\(slot)", name: name, category: category,
                             connection: profile.connection, reading: battery)
        return identity.sample(row, secondaryWirelessPID: paired?.wirelessPID)
    }

    private static func lightspeedName(_ paired: HIDPP.PairedSlot, transact: HIDPP.Transact) -> String {
        HIDPP.pairedName(paired.index, family: .unifying, transact: transact)
            ?? String(format: "罗技外设 %04X · 槽位 %d", paired.wirelessPID, Int(paired.index))
    }

    private static func lightspeedCategory(_ index: UInt8?, exchange: HIDPP.Exchange) -> DeviceCategory? {
        guard let index, index != 0, index != 0x8f, index != 0xff,
              let kind = try? exchange(HIDPP.Command(index, 2)).first else { return nil }
        switch kind {
        case 0, 2: return .keyboard
        case 3...5: return .mouse
        default: return .other
        }
    }

    private static func lightspeedVoltage(_ exchange: HIDPP.Exchange) throws -> HIDPP.Reading? {
        guard let index = try exchange(HIDPP.Command(0, 0, [0x10, 1])).first,
              index != 0, index != 0x8f, index != 0xff else { return nil }
        let payload = try exchange(HIDPP.Command(index, 0))
        guard payload.count >= 3 else { throw HIDPP.Failure.malformed }
        let millivolts = Int(payload[0]) * 256 + Int(payload[1])
        let flags = payload[2]
        guard (3000...4500).contains(millivolts), flags & 0x83 != 0x83 else { return nil }
        let charging = flags & 0x10 != 0 || flags & 0x83 == 0x80
        return HIDPP.Reading(percent: voltagePercent(millivolts), charging: charging,
                             detail: "protocol.estimatedVoltage", precision: .estimated)
    }

    private static func voltagePercent(_ millivolts: Int) -> Int {
        // Keep the interpolation and reference points in upstream c26e5a2:logitech_hid.py.
        // The same measured HID++ Li-ion points are documented in Solaar hidpp20.py.
        let curve = [(3500, 0), (3579, 2), (3646, 5), (3671, 10), (3717, 20), (3751, 30), (3778, 40),
                     (3811, 50), (3859, 60), (3922, 70), (3989, 80), (4067, 90), (4186, 100)]
        if millivolts <= curve[0].0 { return 0 }
        for ((lower, from), (upper, to)) in zip(curve, curve.dropFirst()) where millivolts <= upper {
            let span = upper - lower
            return from + (millivolts - lower) * (to - from) / span
        }
        return 100
    }

    private static func readFeatureSlot(_ slot: UInt8, shortPing: Bool, echo: UInt8,
                                        transact: HIDPP.Transact) throws -> HIDPP.ResultForSlot {
        try HIDPP.read(echo: echo) { command in
            let short = shortPing && command.feature == 0 && command.function == 1
            return try transact(.feature(slot: slot, command, short: short))
        }
    }

    private static func peripheral(id: String, name: String, category: DeviceCategory,
                                   connection: String, reading: Result<HIDPP.Reading, any Error>) -> DeviceSample {
        switch reading {
        case .success(let battery):
            return DeviceSample(id: id, name: name, category: category, connection: connection,
                                percent: battery.percent, detail: battery.detail, charging: battery.charging,
                                precision: battery.precision)
        case .failure(let error):
            return DeviceSample(id: id, name: name, category: category, connection: connection,
                                percent: nil, detail: error.localizedDescription, charging: false)
        }
    }

    private static func receiverRow(identity: ReceiverIdentity, profile: ReceiverProfile,
                                    detail: String) -> ReceiverSample {
        let suffix = profile.family == nil ? "1" : "receiver"
        let row = DeviceSample(id: "\(identity.idPrefix)-\(suffix)", name: "罗技 \(profile.connection) 接收器",
                               category: .receiver, connection: "USB", percent: nil, detail: detail, charging: false)
        return identity.sample(row)
    }

    private static func property(_ node: io_registry_entry_t, _ key: String) -> Int? {
        let raw = IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (raw as? NSNumber)?.intValue
    }

    private static func number(_ device: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }
}

// One fresh user-space HID object and callback per scan. All I/O runs on the caller's worker.
private final class HIDPPTransport {
    private final class Mailbox {
        var pending: (query: HIDPP.Query, token: UInt8)?
        var reply: Result<[UInt8], HIDPP.Failure>?
    }

    private let device: IOHIDDevice
    private let mailbox: Mailbox
    private let mode = CFRunLoopMode(rawValue: "WB-001.HIDPP" as CFString)
    private let deadline: TimeInterval
    private var token = UInt8.random(in: 2...15)

    private init(device: IOHIDDevice, mailbox: Mailbox, timeout: TimeInterval) {
        self.device = device
        self.mailbox = mailbox
        deadline = ProcessInfo.processInfo.systemUptime + timeout
    }

    static func withSession<T>(listed: IOHIDDevice, inputSize: Int, timeout: TimeInterval,
                               _ body: (HIDPP.Transact) throws -> T) throws -> T {
        let mailbox = Mailbox()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: inputSize)
        defer { buffer.deallocate() }
        return try withExtendedLifetime(mailbox) {
            try run(listed: listed, mailbox: mailbox, buffer: buffer, inputSize: inputSize,
                    timeout: timeout, body)
        }
    }

    private static func run<T>(listed: IOHIDDevice, mailbox: Mailbox, buffer: UnsafeMutablePointer<UInt8>,
                               inputSize: Int, timeout: TimeInterval, _ body: (HIDPP.Transact) throws -> T) throws -> T {
        let service = IOHIDDeviceGetService(listed)
        guard service != 0, let device = IOHIDDeviceCreate(kCFAllocatorDefault, service),
              let loop = CFRunLoopGetCurrent() else {
            throw HIDPP.Failure.interface("无法开始监听 HID++ 回包")
        }
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let opened = IOHIDDeviceOpen(device, options)
        guard opened == kIOReturnSuccess else { throw ioFailure("打开接口", opened) }

        let transport = HIDPPTransport(device: device, mailbox: mailbox, timeout: timeout)
        let context = Unmanaged.passUnretained(mailbox).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, inputSize, { context, result, _, type, id, bytes, size in
            guard let context, type == kIOHIDReportTypeInput else { return }
            let mailbox = Unmanaged<Mailbox>.fromOpaque(context).takeUnretainedValue()
            guard let pending = mailbox.pending, mailbox.reply == nil else { return }
            guard result == kIOReturnSuccess else {
                mailbox.reply = .failure(HIDPPTransport.ioFailure("接收回包", result))
                return
            }
            guard (id == UInt32(HIDPP.shortID) && size == HIDPP.shortSize)
                    || (id == UInt32(HIDPP.longID) && size == HIDPP.longSize),
                  UInt32(bytes[0]) == id else { return }
            let frame = Array(UnsafeBufferPointer(start: bytes, count: size))
            mailbox.reply = pending.query.match(frame, softwareID: pending.token)
        }, context)
        IOHIDDeviceScheduleWithRunLoop(device, loop, transport.mode.rawValue)
        defer {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, inputSize, nil, context)
            IOHIDDeviceUnscheduleFromRunLoop(device, loop, transport.mode.rawValue)
            IOHIDDeviceClose(device, options)
        }
        return try body(transport.exchange)
    }

    private func exchange(_ query: HIDPP.Query) throws -> [UInt8] {
        let time = ProcessInfo.processInfo.systemUptime
        let replyDeadline = min(deadline, time + 0.5)
        guard time < replyDeadline else { throw HIDPP.Failure.timeout }
        let bytes = query.output(softwareID: token)
        mailbox.pending = (query, token)
        token = token == 15 ? 2 : token + 1
        defer {
            mailbox.pending = nil
            mailbox.reply = nil
        }
        let sent = bytes.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, Int(bytes[0]), $0.baseAddress!, $0.count)
        }
        guard sent == kIOReturnSuccess else { throw Self.ioFailure("发送读取请求", sent) }

        while mailbox.reply == nil {
            let remaining = replyDeadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            let state = CFRunLoopRunInMode(mode, remaining, true)
            if state == .finished || state == .stopped { break }
        }
        guard let reply = mailbox.reply else { throw HIDPP.Failure.timeout }
        return try reply.get()
    }

    private static func ioFailure(_ stage: String, _ code: IOReturn) -> HIDPP.Failure {
        let hex = String(format: "0x%08X", UInt32(bitPattern: code))
        switch code {
        case kIOReturnNotPermitted, kIOReturnNotPrivileged:
            return .interface("macOS 拒绝 HID++ 访问（\(hex)）")
        case kIOReturnExclusiveAccess:
            return .interface("HID++ 接口被独占（\(hex)）")
        case kIOReturnNoDevice, kIOReturnNotAttached:
            return .interface("HID++ 接收器已断开（\(hex)）")
        default:
            return .interface("HID++ \(stage)失败（\(hex)）")
        }
    }
}
