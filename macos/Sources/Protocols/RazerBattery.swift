// Protocol facts from public history 31cc90cafea2014f29b292cac285996124805b06:razer_hid.py.
// Model, interface and transaction values checked against OpenRazer and OpenMouse.
// See README.md for source and license details.

import Foundation

enum RazerBattery {
    static let vendor = 0x1532
    static let reportSize = 90
    static let reportID = 0

    struct Model {
        let name: String
        let isReceiver: Bool
        let transaction: UInt8
        var reportsCharging = true
    }

    // The historical IDs plus the documented stock and wired OpenMouse interfaces.
    private static let models: [Int: Model] = [
        0x007a: Model(name: "Viper Ultimate", isReceiver: false, transaction: 0xff),
        0x0083: Model(name: "Basilisk X HyperSpeed", isReceiver: true, transaction: 0xff, reportsCharging: false),
        0x0088: Model(name: "Basilisk Ultimate", isReceiver: true, transaction: 0x1f),
        0x0090: Model(name: "Naga Pro", isReceiver: true, transaction: 0x1f),
        0x00a5: Model(name: "Viper V2 Pro", isReceiver: false, transaction: 0x1f),
        0x00a6: Model(name: "Viper V2 Pro", isReceiver: true, transaction: 0x1f),
        0x00a7: Model(name: "Naga V2 Pro", isReceiver: false, transaction: 0x1f),
        0x00a8: Model(name: "Naga V2 Pro", isReceiver: true, transaction: 0x1f),
        0x00aa: Model(name: "Basilisk V3 Pro", isReceiver: false, transaction: 0x1f),
        0x00b6: Model(name: "DeathAdder V3 Pro", isReceiver: false, transaction: 0x1f),
        0x00b7: Model(name: "DeathAdder V3 Pro", isReceiver: true, transaction: 0x1f),
        0x00b8: Model(name: "Viper V3 HyperSpeed", isReceiver: true, transaction: 0x1f, reportsCharging: false),
        0x00c0: Model(name: "Viper V3 Pro", isReceiver: false, transaction: 0x1f),
        0x00c1: Model(name: "Viper V3 Pro", isReceiver: true, transaction: 0x1f),
        0x00cd: Model(name: "Basilisk V3 Pro 35K", isReceiver: true, transaction: 0x1f)
    ]

    static func model(vendor: Int, product: Int) -> Model? {
        vendor == Self.vendor ? models[product] : nil
    }

    struct Endpoint {
        let interfaceNumber: Int?
        let interfaceClass: Int?
        let hasMouseCollection: Bool
    }

    enum Failure: LocalizedError {
        case noInterface
        case ambiguousInterface
        case io(String)
        case timeout
        case invalidResponse
        case rejected(UInt8)

        var errorDescription: String? {
            switch self {
            case .noInterface: return "未找到已确认的雷蛇 USB MI_00 鼠标接口"
            case .ambiguousInterface: return "无法唯一确认雷蛇 USB MI_00 接口"
            case .io(let reason): return reason
            case .timeout: return "雷蛇设备未及时响应电量查询"
            case .invalidResponse: return "雷蛇设备未返回可验证的电量应答"
            case .rejected(let status): return String(format: "雷蛇设备拒绝查询（状态 %02X）", status)
            }
        }
    }

    enum Query: UInt8 {
        case level = 0x80
        case charging = 0x84
    }

    struct Request {
        let query: Query
        let transaction: UInt8

        var bytes: [UInt8] {
            var report = [UInt8](repeating: 0, count: reportSize)
            report[1] = transaction
            report[5] = 2
            report[6] = 0x07
            report[7] = query.rawValue
            report[88] = RazerBattery.checksum(report)
            return report
        }

        func match(_ report: [UInt8]) -> Reply {
            guard report.count == reportSize, report[1] == transaction,
                  report[2] == 0, report[3] == 0, report[4] == 0,
                  report[5] == 2, report[6] == 0x07, report[7] == query.rawValue,
                  report[88] == RazerBattery.checksum(report), report[89] == 0 else { return .invalid }
            switch report[0] {
            case 0x01: return .busy
            case 0x02: return .value(report[9])
            case 0x03...0x05: return .rejected(report[0])
            default: return .invalid
            }
        }
    }

    enum Reply: Equatable {
        case invalid
        case busy
        case value(UInt8)
        case rejected(UInt8)
    }

    struct Reading {
        let percent: Int
        let charging: Bool
        let detail: String
    }

    /// Endpoints must belong to the same physical USB device. The callback is the only route to I/O.
    static func read(vendor: Int, product: Int, endpoints: [Endpoint],
                     open: (Int, Model) throws -> Reading) throws -> Reading? {
        guard let model = model(vendor: vendor, product: product) else { return nil }
        let potential = endpoints.indices.filter {
            endpoints[$0].interfaceNumber == 0 || endpoints[$0].interfaceNumber == nil
        }
        guard potential.count <= 1 else { throw Failure.ambiguousInterface }
        guard let index = potential.first, endpoints[index].interfaceNumber == 0,
              endpoints[index].interfaceClass == 3, endpoints[index].hasMouseCollection else {
            throw Failure.noInterface
        }
        return try open(index, model)
    }

    static func read(model: Model, send: ([UInt8]) throws -> Void,
                     poll: (Int) throws -> [UInt8]?) throws -> Reading {
        let rawLevel = try exchange(Request(query: .level, transaction: model.transaction),
                                    send: send, poll: poll)
        let percent = (Int(rawLevel) * 100 + 127) / 255
        guard model.reportsCharging else {
            return Reading(percent: percent, charging: false, detail: "雷蛇设备报告电量 · 不可充电电池")
        }
        let charging = try? exchange(Request(query: .charging, transaction: model.transaction),
                                     send: send, poll: poll)
        guard let charging, charging <= 1 else {
            return Reading(percent: percent, charging: false, detail: "雷蛇设备报告电量 · 充电状态未知")
        }
        return Reading(percent: percent, charging: charging == 1, detail: "雷蛇设备报告电量")
    }

    private static func exchange(_ request: Request, send: ([UInt8]) throws -> Void,
                                 poll: (Int) throws -> [UInt8]?) throws -> UInt8 {
        try send(request.bytes)
        var sawInvalidReply = false
        for attempt in 0..<12 {
            guard let report = try poll(attempt) else { continue }
            switch request.match(report) {
            case .invalid: sawInvalidReply = true
            case .busy: continue
            case .value(let value): return value
            case .rejected(let status): throw Failure.rejected(status)
            }
        }
        throw sawInvalidReply ? Failure.invalidResponse : Failure.timeout
    }

    private static func checksum(_ report: [UInt8]) -> UInt8 {
        report[2..<88].reduce(0, ^)
    }
}
