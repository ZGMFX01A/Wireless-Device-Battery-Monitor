import Foundation
import GameController

enum ControllerSystemReplay {
    static func run() {
        testReadings()
        testNoIdentityGuessing()
        testSessionIdentities()
        print("PASS Game Controller battery decoding, independence and session identity fixtures")
    }

    private static func testReadings() {
        typealias Source = ControllerSystemBattery
        precondition(Source.reading(level: 0.837, state: .discharging).percent == 84)
        precondition(Source.reading(level: 0, state: .discharging).percent == 0)
        precondition(Source.reading(level: 0, state: .unknown).percent == nil)
        precondition(Source.reading(level: 0.4, state: .unknown).percent == 40)
        precondition(Source.reading(level: 0.28, state: .charging) ==
                     .init(percent: 28, detail: "protocol.charging", charging: true))
        precondition(Source.reading(level: 1, state: .full) ==
                     .init(percent: 100, detail: "protocol.charged", charging: false))
        precondition(Source.reading(level: 0.99, state: .full).percent == nil)
        for invalid: Float in [.nan, .infinity, -.infinity, -0.1, 1.01] {
            precondition(Source.reading(level: invalid, state: .discharging).percent == nil)
            precondition(Source.reading(level: invalid, state: .charging).percent == nil)
            precondition(Source.reading(level: invalid, state: .full).percent == nil)
            precondition(Source.reading(level: invalid, state: .unknown).percent == nil)
        }
    }

    private static func testNoIdentityGuessing() {
        typealias Source = ControllerSystemBattery
        let sameName = "Xbox Wireless Controller"
        let usb = native("native-usb", name: sameName, category: .gamepad, percent: 70)
        let bluetooth = native("native-bluetooth", name: sameName, category: .bluetooth, percent: nil)
        let unclear = native("native-usb-unknown", name: "Wireless Receiver", category: .other, percent: nil)
        let mouse = native("native-mouse", name: "Verified HID++ mouse", category: .mouse, percent: 95)

        precondition(Source.canPublish(existingNativeRows: [], provenIndependentIDs: []))
        precondition(Source.canPublish(existingNativeRows: [mouse], provenIndependentIDs: [mouse.id]))
        precondition(!Source.canPublish(existingNativeRows: [mouse], provenIndependentIDs: []))
        precondition(!Source.canPublish(existingNativeRows: [mouse, usb], provenIndependentIDs: [mouse.id]))
        precondition(!Source.canPublish(existingNativeRows: [usb, bluetooth], provenIndependentIDs: []))
        precondition(!Source.canPublish(existingNativeRows: [bluetooth, usb], provenIndependentIDs: []))
        precondition(!Source.canPublish(existingNativeRows: [unclear], provenIndependentIDs: [mouse.id]))
        precondition(!Source.canPublish(existingNativeRows: [mouse, mouse], provenIndependentIDs: [mouse.id]))
    }

    private static func testSessionIdentities() {
        var identities = ControllerSystemBattery.SessionIdentities()
        let first = NSObject()
        let second = NSObject()
        let ordered = identities.ids(for: [first, second])
        precondition(ordered[0] != ordered[1])
        precondition(ordered.allSatisfy(ControllerSystemBattery.isSessionIdentity))
        precondition(identities.ids(for: [second, first]) == Array(ordered.reversed()))
        precondition(identities.ids(for: [second, second]) == [ordered[1], ordered[1]])
        let reconnected = identities.ids(for: [first, second])
        precondition(reconnected[0] != ordered[0] && reconnected[1] == ordered[1])
        precondition(!ControllerSystemBattery.isSessionIdentity("native-usb"))
    }

    private static func native(_ id: String, name: String, category: DeviceCategory, percent: Int?) -> DeviceSample {
        DeviceSample(id: id, name: name, category: category, connection: "native", percent: percent,
                     detail: "protocol.noReading", charging: false)
    }
}
