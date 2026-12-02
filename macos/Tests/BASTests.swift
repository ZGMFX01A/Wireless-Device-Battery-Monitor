import Foundation

enum BASTests {
    private typealias Session = BASReadSession<Int>
    private static let date = Date(timeIntervalSince1970: 1_796_000_000)
    private static let parent = BASRows.parentID(UUID(uuidString: "0438FEAA-40D7-4649-BF1E-DFE1B3352070")!)

    static func run() {
        formats()
        singleBattery()
        knownReadOnly()
        asynchronousServices()
        expiredAbsence()
        checkStatusIdentifier()
        stableRows()
        print("PASS BAS multiple service callbacks, descriptor-scoped identities, timeouts, expiry and legacy single-service rows")
    }

    private static func descriptor(_ code: UInt16) -> Data {
        Data([4, 0, 0xAD, 0x27, 1, UInt8(truncatingIfNeeded: code), UInt8(code >> 8)])
    }

    private static func knownReadOnly() {
        var session = Session()
        if case .unavailable = session.startKnown(now: 0) {} else {
            preconditionFailure("A known refresh cannot discover a new service")
        }
        precondition(session.pending.isEmpty && session.start(now: 0) == [.services])
        if case .pending = session.startKnown(now: 1) {} else {
            preconditionFailure("A refresh should join the pending work without scheduling extra requests")
        }
        _ = session.services([1, 2, 3])
        _ = session.characteristics(of: 1, level: 11, status: nil, succeeded: true)
        _ = session.characteristics(of: 2, level: 21, status: nil, succeeded: true)
        _ = session.characteristics(of: 3, level: nil, status: nil, succeeded: false)
        _ = session.descriptors(of: 11, presentation: nil)
        _ = session.descriptors(of: 21, presentation: nil)
        session.level(11, data: Data([72]), now: 2, date: date)
        session.level(21, data: Data([68]), now: 2, date: date)
        if case .limited = session.startKnown(now: 59) {} else { preconditionFailure("No bypass of BAS interval") }
        if case .work(let steps) = session.startKnown(now: 60) {
            precondition(Set(steps) == [.level(11), .level(21)] && steps.count == 2)
        } else { preconditionFailure("Only proven characteristics should be re-read") }
        session.level(11, data: Data([0]), now: 61, date: date)
        session.timeout()
        precondition(session.knownReadResult(now: 61) == .init(read: 1, failed: 1))
        session.level(21, data: Data([88]), now: 70, date: date)
        precondition(session.knownReadResult(now: 70) == .init(read: 1, failed: 1))
        precondition(session.snapshot.first?.reading?.percent == 0)
        precondition(session.start(now: 120).contains(.characteristics(3)))

        var absent = Session()
        _ = absent.start(now: 0)
        _ = absent.services([1])
        _ = absent.characteristics(of: 1, level: 11, status: 12, succeeded: true)
        _ = absent.descriptors(of: 11, presentation: nil, absent: true)
        absent.level(11, data: Data([0]), now: 2, date: date)
        absent.status(12, data: Data([0, 0, 0]), now: 2)
        precondition(absent.knownReadResult(now: 2) == .init(read: 1))
        if case .work = absent.startKnown(now: 60) {} else { preconditionFailure("expected a new BAS poll") }
        absent.level(11, data: Data([0]), now: 61, date: date)
        absent.status(12, data: nil, now: 61)
        precondition(absent.knownReadResult(now: 61) == .init(failed: 1))
        precondition(absent.knownReadResult(now: 61, allowCached: true) == .init(read: 1))
    }

    private static func formats() {
        precondition(BASFormat.description(descriptor(0x0106)) == BASFormat.main)
        precondition(BASFormat.description(descriptor(0x010E)) == 0x010E)
        precondition(BASFormat.description(descriptor(0)) == nil)
        precondition(BASFormat.description(descriptor(0x0111)) == nil)
        for (index, value): (Int, UInt8) in [(0, 6), (1, 1), (2, 0), (4, 2)] {
            var invalid = descriptor(0x010E)
            invalid[index] = value
            precondition(BASFormat.description(invalid) == nil)
        }
        precondition(BASFormat.description(Data([4, 0])) == nil)
        precondition(BASFormat.batteryStatus(Data([0, 1, 0]))?.present == true)
        precondition(BASFormat.batteryStatus(Data([1, 0, 0, 0x0E, 1]))?.identifier == 0x010E)
        precondition(BASFormat.batteryStatus(Data([3, 0, 0, 0x0E, 1, 0])) == nil)
        precondition(BASFormat.batteryStatus(Data([3, 1, 0, 0x0E, 1, 101])) == nil)
        precondition(BASFormat.batteryStatus(Data([1, 0, 0])) == nil)
        precondition(BASFormat.batteryStatus(Data([8, 0, 0])) == nil)
    }

    private static func rows(_ session: Session, now: TimeInterval) -> [DeviceSample] {
        BASRows.devices(id: parent, name: "Device", connection: session.identity, batteries: session.snapshot, now: now)
    }

    private static func singleBattery() {
        var session = Session()
        precondition(session.start(now: 1) == [.services])
        precondition(session.services([10]) == [.characteristics(10)])
        precondition(session.characteristics(of: 10, level: 11, status: nil, succeeded: true) == [.level(11)])
        session.level(11, data: Data([0]), now: 2, date: date)
        precondition(session.pending.isEmpty)
        let first = rows(session, now: 2)
        precondition(first.count == 1 && first.first?.id == parent && first.first?.reading == 0)
        precondition(first.first?.sampledAt == date && first.first?.bluetoothBatteryComponent == nil)
        precondition(session.start(now: 40).isEmpty)
        precondition(rows(session, now: 182).first?.reading == nil)
        let disconnected = Session()
        precondition(rows(disconnected, now: 2).first?.reading == nil)
    }

    private static func asynchronousServices() {
        var session = Session()
        precondition(session.start(now: 1) == [.services])
        precondition(Set(session.services([1, 2, 3])) == [.characteristics(1), .characteristics(2), .characteristics(3)])

        // Characteristics, descriptors, presence and levels arrive independently and out of order.
        precondition(session.characteristics(of: 3, level: 31, status: 32, succeeded: true)
                     == [.level(31), .descriptors(31)])
        precondition(session.descriptors(of: 31, presentation: 33) == [.presentation(33)])
        precondition(session.presentation(33, data: descriptor(0x010E)) == [.status(32)])
        session.status(32, data: Data([0, 0, 0]), now: 2)
        session.level(31, data: Data([0]), now: 2, date: date)

        precondition(session.characteristics(of: 2, level: 21, status: nil, succeeded: true)
                     == [.level(21), .descriptors(21)])
        session.level(21, data: Data([72]), now: 3, date: date)
        precondition(session.descriptors(of: 21, presentation: 23) == [.presentation(23)])
        precondition(session.presentation(23, data: descriptor(0x010D)).isEmpty)
        session.level(121, data: Data([100]), now: 3, date: date)
        session.level(21, data: Data([99]), now: 3, date: date)

        precondition(session.characteristics(of: 1, level: 11, status: nil, succeeded: true)
                     == [.level(11), .descriptors(11)])
        precondition(session.descriptors(of: 11, presentation: 13) == [.presentation(13)])
        precondition(session.presentation(13, data: descriptor(BASFormat.main)).isEmpty)
        session.level(11, data: Data([48]), now: 4, date: date)
        precondition(session.pending.isEmpty)
        let first = rows(session, now: 4)
        precondition(first.map(\.reading) == [48, 72, nil])
        precondition(first[0].id == parent && first[1].id == parent + "/bas-010d")
        precondition(first[0].detail == "mac.ble.main_level")
        precondition(first[2].id == parent + "/bas-010e" && first[2].detail == "mac.ble.battery_absent")

        var prefs = Preferences()
        prefs.language = .en
        prefs.decorations[parent] = Decoration(name: "Desk")
        precondition(prefs.localizedName(first[1]) == "Desk · Left battery")
        precondition(prefs.localizedName(first[2], componentFirst: true) == "Right battery · Desk")

        precondition(Set(session.start(now: 61)) == [.level(11), .level(21), .level(31), .status(32)])
        session.level(21, data: nil, now: 62, date: date + 60)
        session.level(31, data: Data([56]), now: 62, date: date + 60)
        session.status(32, data: Data([0, 1, 0]), now: 62)
        session.timeout()
        precondition(rows(session, now: 63).map(\.reading) == [nil, nil, 56])

        precondition(Set(session.start(now: 121)) == [.level(21), .level(31), .status(32)])
        session.level(11, data: Data([100]), now: 122, date: date + 120) // drains the retired read
        session.level(21, data: Data([73]), now: 122, date: date + 120)
        session.level(31, data: Data([55]), now: 122, date: date + 120)
        session.status(32, data: nil, now: 122)
        precondition(rows(session, now: 123).map(\.reading) == [nil, 73, 55])
        precondition(Set(session.start(now: 181)) == [.level(11), .level(21), .level(31), .status(32)])
        session.level(11, data: Data([42]), now: 182, date: date + 180)
        session.level(21, data: Data([101]), now: 182, date: date + 180)
        session.level(31, data: Data([7, 12]), now: 182, date: date + 180)
        session.status(32, data: nil, now: 182)
        precondition(rows(session, now: 182).map(\.reading) == [42, nil, nil])
    }

    private static func stableRows() {
        let first = Session.Battery(ordinal: 1, description: 0x010E,
                                   reading: .init(percent: 65, time: date, expiry: 200, poll: 1))
        let second = Session.Battery(ordinal: 2, description: 0x010D,
                                    reading: .init(percent: 41, time: date, expiry: 200, poll: 1))
        let neutral = Session.Battery(ordinal: 3, reading: .init(percent: 20, time: date, expiry: 200, poll: 1))
        let connection = UUID()
        let initial = BASRows.devices(id: parent, name: "Device", connection: connection, batteries: [first, second, neutral], now: 10)
        precondition(initial.first?.detail == "mac.ble.no_whole_level" && initial.first?.reading == nil)
        precondition(initial.compactMap(\.reading) == [65, 41, 20])
        precondition(initial[1].id == parent + "/bas-010e" && !BASRows.isTemporary(initial[1].id))
        precondition(BASRows.isTemporary(initial[3].id) && initial[3].bluetoothBatteryComponent?.description == nil)
        let reordered = BASRows.devices(id: parent, name: "Device", connection: connection, batteries: [second, neutral, first], now: 10)
        precondition(Set(initial.map(\.id)) == Set(reordered.map(\.id)))
        let reconnected = BASRows.devices(id: parent, name: "Device", connection: UUID(), batteries: [second, first, neutral], now: 10)
        precondition(!reconnected.contains { $0.id == initial[3].id })
        precondition(reconnected.contains { $0.id == initial[1].id })
        var duplicate = second
        duplicate.description = 0x010E
        let collisions = BASRows.devices(id: parent, name: "Device", connection: connection, batteries: [first, duplicate, neutral], now: 10)
        precondition(collisions.dropFirst().allSatisfy { BASRows.isTemporary($0.id) && $0.bluetoothBatteryComponent?.description == nil })
        precondition(Set(collisions.map(\.id)).count == 4)
        let expired = BASRows.devices(id: parent, name: "Device", connection: connection, batteries: [first, second], now: 200)
        precondition(expired.allSatisfy { $0.reading == nil && $0.sampledAt == nil })
    }

    private static func expiredAbsence() {
        var session = Session()
        _ = session.start(now: 1)
        _ = session.services([1])
        _ = session.characteristics(of: 1, level: 11, status: 12, succeeded: true)
        precondition(session.descriptors(of: 11, presentation: nil, absent: true) == [.status(12)])
        session.status(12, data: Data([0, 0, 0]), now: 2)
        session.level(11, data: Data([0]), now: 3, date: date)
        _ = session.start(now: 61)
        session.level(11, data: Data([0]), now: 62, date: date + 60)
        session.timeout()
        precondition(rows(session, now: 80).first?.detail == "mac.ble.battery_absent")
        precondition(rows(session, now: 182).first?.reading == nil)
        precondition(rows(session, now: 182).first?.detail == "mac.ble.no_level")
        session.status(12, data: Data([0, 1, 0]), now: 183) // expired request, cannot revive the old zero
        precondition(rows(session, now: 183).first?.reading == nil)
        _ = session.start(now: 184)
        session.status(12, data: Data([0, 0, 0]), now: 185)
        session.level(11, data: Data([0]), now: 185, date: date + 183)
        _ = session.start(now: 244)
        session.level(11, data: Data([24]), now: 245, date: date + 243)
        precondition(rows(session, now: 245).first?.reading == nil)
        session.status(12, data: Data([0, 1, 0]), now: 246)
        precondition(rows(session, now: 246).first?.reading == 24)
    }

    private static func checkStatusIdentifier() {
        var session = Session()
        _ = session.start(now: 1)
        _ = session.services([1, 2])
        precondition(session.characteristics(of: 1, level: 11, status: 12, succeeded: true)
                     == [.level(11), .descriptors(11)])
        _ = session.characteristics(of: 2, level: 21, status: nil, succeeded: true)
        _ = session.descriptors(of: 11, presentation: 13)
        session.status(12, data: Data([1, 0, 0, 0x0E, 1]), now: 2) // no 2BED operation is pending
        session.level(11, data: Data([70]), now: 2, date: date)
        precondition(session.presentation(13, data: descriptor(0x010D)) == [.status(12)])
        session.status(12, data: Data([1, 0, 0, 0x0E, 1]), now: 3) // conflicts with 2904
        _ = session.descriptors(of: 21, presentation: 23)
        _ = session.presentation(23, data: descriptor(0x010E))
        session.level(21, data: Data([51]), now: 3, date: date)
        precondition(rows(session, now: 4).map(\.reading) == [nil, 70, 51])
        _ = session.start(now: 61)
        session.level(11, data: Data([0]), now: 62, date: date)
        session.level(21, data: Data([50]), now: 62, date: date)
        session.status(12, data: Data([1, 0, 0, 0x0D, 1]), now: 62) // agreed instance only
        precondition(rows(session, now: 62).map(\.reading) == [nil, nil, 50])
        precondition(rows(session, now: 62)[1].detail == "mac.ble.battery_absent")

        var single = Session()
        _ = single.start(now: 1)
        _ = single.services([1])
        _ = single.characteristics(of: 1, level: 11, status: 12, succeeded: true)
        _ = single.descriptors(of: 11, presentation: nil, absent: true)
        single.level(11, data: Data([0]), now: 2, date: date)
        single.status(12, data: Data([1, 0, 0, 6, 1]), now: 2)
        precondition(rows(single, now: 2).first?.detail == "mac.ble.battery_absent")
    }
}
