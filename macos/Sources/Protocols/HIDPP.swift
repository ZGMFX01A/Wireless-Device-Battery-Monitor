// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// macOS adaptation of the public protocol flow in c26e5a2b706ae28a8b9fd07e9d7d343ff7311f81:logitech_hid.py.
// Receiver identity comes from 178e5c511868add6cf1417f0ad0e6647ddb496b3:devices.py.
// Unifying register reads: Logitech HID++ 1.0 public excerpt, sections 2.2 and 4.5.
// Bolt layouts and older battery fields: protocol facts from Solaar e7304c4, receiver.py and hidpp10.py.
// See the repository LICENSE and macOS protocol source notes.

import Foundation

enum HIDPP {
    static let shortID: UInt8 = 0x10
    static let longID: UInt8 = 0x11
    static let shortSize = 7
    static let longSize = 20

    enum Failure: LocalizedError {
        case timeout
        case interface(String)
        case rejected(UInt8, UInt8)
        case noProtocol
        case noPercentage(String)
        case malformed

        var errorDescription: String? {
            switch self {
            case .timeout:
                return "HID++ 响应超时，外设可能处于休眠或离线"
            case .interface(let detail), .noPercentage(let detail):
                return detail
            case .rejected(0x8f, 0x08), .rejected(0x8f, 0x09):
                return "接收器无法访问该槽位的外设"
            case .rejected(let kind, let code):
                return String(format: "设备拒绝 HID++ 查询（%02X/%02X）", kind, code)
            case .noProtocol:
                return "该槽位未确认支持 HID++ 2.0 或更新协议"
            case .malformed:
                return "HID++ 回包数据无效"
            }
        }
    }

    struct Command {
        let feature: UInt8
        let function: UInt8
        let parameters: [UInt8]

        init(_ feature: UInt8, _ function: UInt8, _ parameters: [UInt8] = []) {
            self.feature = feature
            self.function = function
            self.parameters = parameters
        }
    }

    struct Request {
        let command: Command
        let softwareID: UInt8
        var slot: UInt8 = 1
        var short = false

        private var address: UInt8 { (command.function << 4) | softwareID }

        var output: [UInt8] {
            let head = [short ? shortID : longID, slot, command.feature, address]
            return HIDPP.frame(head + command.parameters, size: short ? shortSize : longSize)
        }

        // Accept short receiver errors as well as long device responses.
        func match(_ frame: [UInt8]) -> Result<[UInt8], Failure>? {
            guard HIDPP.isFrame(frame), frame[1] == slot else { return nil }
            switch frame[2] {
            case 0x8f, 0xff:
                guard frame[3] == command.feature, frame[4] == address else { return nil }
                return .failure(.rejected(frame[2], frame[5]))
            case command.feature where frame[3] == address:
                return .success(Array(frame.dropFirst(4)))
            default:
                return nil
            }
        }
    }

    private static func frame(_ head: [UInt8], size: Int) -> [UInt8] {
        head + [UInt8](repeating: 0, count: size - head.count)
    }

    private static func isFrame(_ bytes: [UInt8]) -> Bool {
        (bytes.count == shortSize && bytes[0] == shortID) || (bytes.count == longSize && bytes[0] == longID)
    }

    enum ReceiverProtocol {
        case unifying, bolt

        func metadataSelector(_ slot: UInt8) -> UInt8 {
            self == .unifying ? 0x20 + slot - 1 : 0x50 + slot
        }

        func nameSelector(_ slot: UInt8) -> UInt8 {
            self == .unifying ? 0x40 + slot - 1 : 0x60 + slot
        }
    }

    enum RegisterRead {
        case slotInfo(ReceiverProtocol, UInt8)
        case slotName(ReceiverProtocol, UInt8)
        case batteryPercent(UInt8)
        case batteryLevel(UInt8)

        private var fields: (target: UInt8, command: UInt8, address: UInt8, parameters: [UInt8]) {
            switch self {
            case let .slotInfo(family, slot):
                return (0xff, 0x83, 0xb5, [family.metadataSelector(slot)])
            case let .slotName(family, slot):
                return (0xff, 0x83, 0xb5, [family.nameSelector(slot)] + (family == .bolt ? [1] : []))
            case .batteryPercent(let slot):
                return (slot, 0x81, 0x0d, [])
            case .batteryLevel(let slot):
                return (slot, 0x81, 0x07, [])
            }
        }

        var output: [UInt8] {
            let fields = self.fields
            return HIDPP.frame([shortID, fields.target, fields.command, fields.address] + fields.parameters,
                               size: shortSize)
        }

        func match(_ bytes: [UInt8]) -> Result<[UInt8], Failure>? {
            let fields = self.fields
            guard HIDPP.isFrame(bytes), bytes[1] == fields.target else { return nil }
            if bytes[0] == shortID, bytes[2] == 0x8f, bytes[3] == fields.command, bytes[4] == fields.address {
                return .failure(.rejected(0x8f, bytes[5]))
            }
            guard bytes[2] == fields.command, bytes[3] == fields.address else { return nil }
            if let selector = fields.parameters.first {
                guard bytes[0] == longID, bytes[4] == selector else { return nil }
            } else if bytes[0] != shortID {
                return nil
            }
            return .success(Array(bytes.dropFirst(4)))
        }
    }

    // Both command families expose reads only. Slot 0xff is used solely for receiver metadata.
    enum Query {
        case feature(slot: UInt8, Command, short: Bool)
        case register(RegisterRead)

        func output(softwareID: UInt8) -> [UInt8] {
            switch self {
            case let .feature(slot, command, short):
                return Request(command: command, softwareID: softwareID, slot: slot, short: short).output
            case .register(let read): return read.output
            }
        }

        func match(_ bytes: [UInt8], softwareID: UInt8) -> Result<[UInt8], Failure>? {
            switch self {
            case let .feature(slot, command, short):
                return Request(command: command, softwareID: softwareID, slot: slot, short: short).match(bytes)
            case .register(let read): return read.match(bytes)
            }
        }
    }

    typealias Transact = (Query) throws -> [UInt8]

    struct PairedSlot {
        let index: UInt8
        let wirelessPID: UInt16
        let category: DeviceCategory
    }

    static func pairedSlot(_ index: UInt8, family: ReceiverProtocol, transact: Transact) throws -> PairedSlot? {
        let bytes: [UInt8]
        do {
            bytes = try transact(.register(.slotInfo(family, index)))
        } catch Failure.rejected(0x8f, 0x08) {
            return nil
        }
        guard bytes.count == 16, bytes[0] == family.metadataSelector(index) else { throw Failure.malformed }
        let pid: UInt16
        let kind: UInt8
        switch family {
        case .unifying:
            pid = UInt16(bytes[3]) << 8 | UInt16(bytes[4])
            kind = bytes[7]
        case .bolt:
            pid = UInt16(bytes[3]) << 8 | UInt16(bytes[2])
            kind = bytes[1] & 0x0f
        }
        if pid == 0 { return nil }
        guard pid != 0xffff else { throw Failure.malformed }
        let category: DeviceCategory
        switch kind {
        case 1, 3: category = .keyboard
        case 2, 8: category = .mouse
        default: category = .other
        }
        return PairedSlot(index: index, wirelessPID: pid, category: category)
    }

    static func pairedName(_ index: UInt8, family: ReceiverProtocol, transact: Transact) -> String? {
        guard let bytes = try? transact(.register(.slotName(family, index))),
              bytes.count == 16, bytes[0] == family.nameSelector(index) else { return nil }
        let offset = family == .unifying ? 2 : 3
        let length = Int(bytes[offset - 1])
        guard length > 0, offset + length <= bytes.count else { return nil }
        return cleanName(bytes[offset..<(offset + length)])
    }

    static func readLegacyBattery(slot: UInt8, transact: Transact) throws -> Reading {
        do {
            let bytes = try transact(.register(.batteryPercent(slot)))
            guard bytes.count == 3, bytes[0] <= 100 else { throw Failure.malformed }
            let status = bytes[2] & 0xf0
            guard status == 0x30 || status == 0x50 || status == 0x90 else {
                throw Failure.noPercentage("HID++ 1.0 充电状态未知，无法确认电量")
            }
            return Reading(percent: Int(bytes[0]), charging: status == 0x50,
                           detail: "protocol.reported", precision: .reportedPercent)
        } catch Failure.rejected(0x8f, 0x01), Failure.rejected(0x8f, 0x02) {
            let bytes = try transact(.register(.batteryLevel(slot)))
            guard bytes.count == 3 else { throw Failure.malformed }
            let level: String
            switch bytes[0] {
            case 1...2: level = "极低"
            case 3...4: level = "低"
            case 5...6: level = "正常"
            case 7: level = "高"
            default: throw Failure.noPercentage("HID++ 1.0 电量等级未知")
            }
            throw Failure.noPercentage("HID++ 1.0 只报告电量等级：\(level)")
        }
    }

    struct Reading {
        let percent: Int
        let charging: Bool
        let detail: String
        let precision: BatteryPrecision
    }

    struct ResultForSlot {
        let name: String?
        let battery: Result<Reading, any Error>
    }

    typealias Exchange = (Command) throws -> [UInt8]

    static func read(echo: UInt8, exchange: Exchange) throws -> ResultForSlot {
        let reply = try exchange(Command(0, 1, [0, 0, echo]))
        guard reply.count >= 3, reply[0] >= 2, reply[2] == echo else { throw Failure.noProtocol }

        // Read the optional name after the battery so an incomplete name cannot hide a good sample.
        let battery = Result { try readBattery(exchange) }
        let name = try? readName(exchange)
        return ResultForSlot(name: name, battery: battery)
    }

    private static func featureIndex(_ id: UInt16, _ exchange: Exchange) throws -> UInt8? {
        let parameters = [UInt8(id >> 8), UInt8(truncatingIfNeeded: id)]
        guard let index = try exchange(Command(0, 0, parameters)).first, index != 0x8f, index != 0xff else {
            throw Failure.malformed
        }
        return index == 0 ? nil : index
    }

    private static func readBattery(_ exchange: Exchange) throws -> Reading {
        var unifiedFailure: (any Error)?
        if let index = try featureIndex(0x1004, exchange) {
            do {
                let capability = try exchange(Command(index, 0))
                guard capability.count >= 2 else { throw Failure.malformed }
                guard capability[1] & 0x02 != 0 else {
                    throw Failure.noPercentage("HID++ 0x1004 只报告电量等级")
                }
                let status = try exchange(Command(index, 1))
                guard status.count >= 4, status[0] <= 100, status[2] <= 4 else { throw Failure.malformed }
                guard status[2] != 4 else { throw Failure.noPercentage("HID++ 0x1004 报告充电异常") }
                return Reading(percent: Int(status[0]), charging: status[2] == 1 || status[2] == 2,
                               detail: "HID++ 0x1004 · 设备报告电量", precision: .reportedPercent)
            } catch {
                unifiedFailure = error
            }
        }

        guard let index = try featureIndex(0x1000, exchange) else {
            throw unifiedFailure ?? Failure.noPercentage("外设没有可读取百分比的 HID++ 电量特性")
        }
        let status = try exchange(Command(index, 0))
        guard status.count >= 3, status[0] <= 100, status[2] <= 7 else { throw Failure.malformed }
        guard status[2] < 5 else { throw Failure.noPercentage("HID++ 0x1000 报告电池异常") }
        guard status[0] != 0 else { throw Failure.noPercentage("HID++ 0x1000 报告电量未知") }
        guard status[1] <= status[0] else { throw Failure.malformed }

        // 0x1000 can express a discrete level using a representative percentage.
        let capability = try? exchange(Command(index, 1))
        let detail: String
        let precision: BatteryPrecision
        if let capability, capability.count >= 2, (2...100).contains(capability[0]) {
            let quantized = capability[0] < 10 || capability[1] & 0x02 == 0
            detail = quantized
                ? "HID++ 0x1000 · 设备按档位报告电量" : "HID++ 0x1000 · 设备报告电量"
            precision = quantized ? .quantized : .reportedPercent
        } else {
            detail = "HID++ 0x1000 · 电量精度未确认"
            precision = .unspecified
        }
        return Reading(percent: Int(status[0]), charging: [1, 2, 4].contains(status[2]), detail: detail, precision: precision)
    }

    private static func readName(_ exchange: Exchange) throws -> String? {
        guard let index = try featureIndex(0x0005, exchange),
              let count = try exchange(Command(index, 0)).first, count > 0 else { return nil }
        var name: [UInt8] = []
        while name.count < Int(count) {
            let part = try exchange(Command(index, 1, [UInt8(name.count)]))
            guard !part.isEmpty else { throw Failure.malformed }
            name.append(contentsOf: part.prefix(Int(count) - name.count))
        }
        return cleanName(name)
    }

    private static func cleanName<Bytes: Collection>(_ name: Bytes) -> String? where Bytes.Element == UInt8 {
        guard let decoded = String(bytes: name.prefix { $0 != 0 }, encoding: .utf8) else { return nil }
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }
        return trimmed
    }
}
