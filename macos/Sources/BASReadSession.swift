import Foundation

enum BluetoothBatteryLevel {
    static func decode(_ data: Data?) -> Int? {
        guard let data, data.count == 1, let value = data.first, value <= 100 else { return nil }
        return Int(value)
    }
}

enum BASFormat {
    static let main: UInt16 = 0x0106

    // Battery Level is uint8, exponent 0, percent, with a Bluetooth SIG description.
    static func description(_ data: Data?) -> UInt16? {
        guard let bytes = data.map(Array.init), bytes.count == 7,
              bytes.prefix(5).elementsEqual([0x04, 0, 0xAD, 0x27, 1]) else { return nil }
        let description = UInt16(bytes[5]) | UInt16(bytes[6]) << 8
        return (1...0x0110).contains(description) ? description : nil
    }

    struct Status {
        let present: Bool
        let identifier: UInt16?
    }

    // The mandatory 16-bit Power State follows the flags. Bit 0 signals presence.
    static func batteryStatus(_ data: Data?) -> Status? {
        guard let bytes = data.map(Array.init), bytes.count >= 3 else { return nil }
        let flags = bytes[0]
        guard flags & 0xF8 == 0,
              bytes.count == 3 + (flags & 1 == 0 ? 0 : 2) + (flags & 2 == 0 ? 0 : 1)
                + (flags & 4 == 0 ? 0 : 1) else { return nil }
        let present = bytes[1] & 1 != 0
        if flags & 2 != 0 {
            let levelIndex = flags & 1 == 0 ? 3 : 5
            guard present, bytes[levelIndex] <= 100 else { return nil }
        }
        let identifier = flags & 1 == 0 ? nil : UInt16(bytes[3]) | UInt16(bytes[4]) << 8
        return Status(present: present, identifier: identifier)
    }
}

struct BASReadSession<Attribute: Hashable> {
    enum Step: Hashable {
        case services
        case characteristics(Attribute), descriptors(Attribute), presentation(Attribute)
        case level(Attribute), status(Attribute)
    }

    enum KnownPoll {
        case work([Step]), pending, limited, unavailable
    }

    struct Reading {
        let percent: Int
        let time: Date
        let expiry: TimeInterval
        let poll: UInt64
    }

    struct Presence {
        let isPresent: Bool
        let expiry: TimeInterval
        let poll: UInt64
    }

    struct Battery {
        let ordinal: Int
        var discovered = false
        var level: Attribute?
        var status: Attribute?
        var descriptor: Attribute?
        var descriptorAbsent = false
        var description: UInt16?
        var reading: Reading?
        var awaitingPresence: Reading?
        var presence: Presence?

        func isAbsent(now: TimeInterval) -> Bool {
            guard let presence, presence.expiry > now else { return false }
            return !presence.isPresent
        }
    }

    let identity = UUID()
    static var interval: TimeInterval { 60 }
    static var lifetime: TimeInterval { 180 }
    private(set) var pending: Set<Step> = []
    private var retired: Set<Step> = []
    private var batteries: [Attribute: Battery] = [:]
    private var discovered = false
    private var nextPoll: TimeInterval = 0
    private var poll: UInt64 = 0

    var snapshot: [Battery] { batteries.values.sorted { $0.ordinal < $1.ordinal } }

    mutating func start(now: TimeInterval) -> [Step] {
        guard pending.isEmpty, now >= nextPoll else { return [] }
        nextPoll = now + Self.interval
        poll &+= 1
        guard discovered else { return enqueue([.services]) }
        let steps = batteries.flatMap { id, battery -> [Step] in
            if !battery.discovered { return [.characteristics(id)] }
            return sampleSteps(battery)
        }
        return enqueue(steps)
    }

    mutating func startKnown(now: TimeInterval) -> KnownPoll {
        guard pending.isEmpty else { return .pending }
        guard discovered else { return .unavailable }
        guard now >= nextPoll else { return .limited }
        let steps = enqueue(batteries.values.filter(\.discovered).flatMap(sampleSteps))
        guard !steps.isEmpty else { return .unavailable }
        nextPoll = now + Self.interval
        poll &+= 1
        return .work(steps)
    }

    func knownReadResult(now: TimeInterval, allowCached: Bool = false) -> DeviceReadTally {
        let discoveredLevels = batteries.values.filter { $0.level != nil }
        guard !discoveredLevels.isEmpty else { return .init(failed: 1) }
        var tally = DeviceReadTally()
        for battery in discoveredLevels {
            let absence = battery.isAbsent(now: now) && (allowCached || battery.presence?.poll == poll)
            let level = battery.reading.map { $0.expiry > now && (allowCached || $0.poll == poll) } == true
            if absence || level { tally.read += 1 } else { tally.failed += 1 }
        }
        return tally
    }

    mutating func services(_ ids: [Attribute]?) -> [Step] {
        guard complete(.services), let ids, !ids.isEmpty else { return [] }
        discovered = true
        for id in ids where batteries[id] == nil {
            batteries[id] = Battery(ordinal: batteries.count + 1)
        }
        return enqueue(batteries.keys.map(Step.characteristics))
    }

    mutating func characteristics(of id: Attribute, level: Attribute?, status: Attribute?,
                                 succeeded: Bool) -> [Step] {
        guard complete(.characteristics(id)), succeeded, var battery = batteries[id] else { return [] }
        battery.discovered = true
        battery.level = level
        battery.status = level == nil ? nil : status
        batteries[id] = battery
        guard let level else { return [] }
        if batteries.count > 1 || battery.status != nil {
            // An optional 2BED Identifier can only be validated after 2904 discovery.
            return enqueue([.level(level), .descriptors(level)])
        }
        return enqueue([.level(level)])
    }

    mutating func descriptors(of level: Attribute, presentation: Attribute?, absent: Bool = false) -> [Step] {
        guard complete(.descriptors(level)),
              let id = batteries.first(where: { $0.value.level == level })?.key,
              var battery = batteries[id] else { return [] }
        battery.descriptor = presentation
        battery.descriptorAbsent = absent
        batteries[id] = battery
        if let presentation { return enqueue([.presentation(presentation)]) }
        return enqueue(battery.status.map { [.status($0)] } ?? [])
    }

    mutating func presentation(_ descriptor: Attribute, data: Data?) -> [Step] {
        guard complete(.presentation(descriptor)),
              let id = batteries.first(where: { $0.value.descriptor == descriptor })?.key else { return [] }
        batteries[id]?.description = BASFormat.description(data)
        return enqueue(batteries[id]?.status.map { [.status($0)] } ?? [])
    }

    mutating func level(_ characteristic: Attribute, data: Data?, now: TimeInterval, date: Date) {
        guard complete(.level(characteristic)),
              let id = batteries.first(where: { $0.value.level == characteristic })?.key,
              var battery = batteries[id] else { return }
        let reading = BluetoothBatteryLevel.decode(data).map {
            Reading(percent: $0, time: date, expiry: now + Self.lifetime, poll: poll)
        }
        if battery.isAbsent(now: now) {
            battery.reading = nil
            battery.awaitingPresence = battery.status.map { pending.contains(.status($0)) } == true ? reading : nil
        } else {
            battery.reading = reading
            battery.awaitingPresence = nil
        }
        batteries[id] = battery
    }

    mutating func status(_ characteristic: Attribute, data: Data?, now: TimeInterval) {
        guard complete(.status(characteristic)),
              let id = batteries.first(where: { $0.value.status == characteristic })?.key,
              var battery = batteries[id] else { return }
        if let status = BASFormat.batteryStatus(data), matchesIdentifier(status.identifier, battery: battery) {
            battery.presence = Presence(isPresent: status.present, expiry: now + Self.lifetime, poll: poll)
            if !status.present { battery.reading = nil }
            else if let awaiting = battery.awaitingPresence { battery.reading = awaiting }
        }
        battery.awaitingPresence = nil
        batteries[id] = battery
    }

    private func matchesIdentifier(_ identifier: UInt16?, battery: Battery) -> Bool {
        guard let identifier else { return true }
        if let description = battery.description { return identifier == description }
        return batteries.count == 1 && battery.descriptorAbsent && identifier == BASFormat.main
    }

    mutating func timeout() {
        for step in pending {
            switch step {
            case .level(let characteristic):
                if let id = batteries.first(where: { $0.value.level == characteristic })?.key {
                    batteries[id]?.reading = nil
                }
            case .status(let characteristic):
                if let id = batteries.first(where: { $0.value.status == characteristic })?.key {
                    batteries[id]?.awaitingPresence = nil
                }
            default: break
            }
        }
        // Apple supplies attribute identity rather than request IDs. Drain the old callback
        // before that same attribute can be scheduled again in this connection.
        retired.formUnion(pending)
        pending.removeAll()
    }

    private func sampleSteps(_ battery: Battery) -> [Step] {
        [battery.level.map(Step.level), battery.status.map(Step.status)].compactMap { $0 }
    }

    private mutating func enqueue(_ steps: [Step]) -> [Step] {
        steps.filter { !retired.contains($0) && pending.insert($0).inserted }
    }

    private mutating func complete(_ step: Step) -> Bool {
        if retired.remove(step) != nil { return false }
        return pending.remove(step) != nil
    }
}

enum BASRows {
    static func parentID(_ identifier: UUID) -> String { "ble-" + identifier.uuidString }
    static func isComponent(_ id: String) -> Bool { id.hasPrefix("ble-") && id.contains("/bas-") }
    static func isTemporary(_ id: String) -> Bool { isComponent(id) && id.contains("/bas-session-") }

    static func parent(id: String, name: String) -> DeviceSample { sample(id: id, name: name, reading: nil) }

    static func devices<Attribute>(id: String, name: String, connection: UUID,
                                   batteries: [BASReadSession<Attribute>.Battery], now: TimeInterval) -> [DeviceSample] {
        func reading(_ battery: BASReadSession<Attribute>.Battery) -> BASReadSession<Attribute>.Reading? {
            guard !battery.isAbsent(now: now), let value = battery.reading, value.expiry > now else { return nil }
            return value
        }
        func row(id: String, value: BASReadSession<Attribute>.Reading?, detail: String? = nil) -> DeviceSample {
            var row = sample(id: id, name: name, reading: value?.percent, detail: detail)
            row.sampledAt = value?.time
            return row
        }
        guard batteries.count > 1 else {
            let detail = batteries.first?.isAbsent(now: now) == true ? "mac.ble.battery_absent" : nil
            return [row(id: id, value: batteries.first.flatMap(reading), detail: detail)]
        }
        let counts = Dictionary(grouping: batteries.compactMap(\.description), by: { $0 }).mapValues(\.count)
        let main = counts[BASFormat.main] == 1 ? batteries.first { $0.description == BASFormat.main } : nil
        let root = row(id: id, value: main.flatMap(reading),
                       detail: main == nil ? "mac.ble.no_whole_level"
                            : main?.isAbsent(now: now) == true ? "mac.ble.battery_absent" : "mac.ble.main_level")
        let components = batteries.filter { $0.ordinal != main?.ordinal }.map { battery -> DeviceSample in
            let description = battery.description.flatMap { counts[$0] == 1 ? $0 : nil }
            let suffix = description.map { String(format: "%04x", $0) }
                ?? "session-\(connection.uuidString)-\(battery.ordinal)"
            var result = row(id: id + "/bas-" + suffix, value: reading(battery),
                             detail: battery.isAbsent(now: now) ? "mac.ble.battery_absent" : nil)
            result.bluetoothBatteryComponent = BluetoothBatteryComponent(parentID: id, description: description,
                                                                        ordinal: battery.ordinal)
            return result
        }
        return [root] + components
    }

    private static func sample(id: String, name: String, reading: Int?, detail: String? = nil) -> DeviceSample {
        DeviceSample(id: id, name: name, category: .bluetooth, connection: "Bluetooth LE · Battery Service",
                     percent: reading, detail: detail ?? (reading == nil ? "mac.ble.no_level" : "mac.ble.level"),
                     charging: false, precision: reading == nil ? nil : .reportedPercent)
    }
}
