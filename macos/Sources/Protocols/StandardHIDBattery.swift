import Foundation
import IOKit.hid

// USB-IF HID Usage Tables §9.2 and HID Power Devices §4.2.5.
// Read only the declared battery elements, without subscribing to input reports.
enum StandardHIDBattery {
    enum Usage: Hashable {
        case strength, relativeCharge, batteryPresent, charging

        init?(page: UInt32, usage: UInt32) {
            switch (page, usage) {
            case (0x06, 0x20): self = .strength
            case (0x85, 0x64): self = .relativeCharge
            case (0x85, 0xD1): self = .batteryPresent
            case (0x85, 0x44): self = .charging
            default: return nil
            }
        }

        var isLevel: Bool { self == .strength || self == .relativeCharge }
    }

    struct Field {
        let usage: Usage
        let minimum: Int
        let maximum: Int
        let unit: UInt32
        let exponent: UInt32
        let bits: UInt32
        var physicalMinimum = 0
        var physicalMaximum = 0

        var supported: Bool {
            guard unit == 0, exponent == 0, (1...32).contains(bits), minimum < maximum else { return false }
            let signed = minimum < 0
            let limit = 1 << (signed ? bits - 1 : bits)
            guard minimum >= (signed ? -limit : 0), maximum < limit else { return false }
            switch usage {
            case .strength: return true
            case .relativeCharge:
                let useLogicalUnits = (physicalMinimum == 0 && physicalMaximum == 0)
                    || (physicalMinimum == minimum && physicalMaximum == maximum)
                return useLogicalUnits && minimum >= 0 && minimum <= 100
            case .batteryPresent, .charging: return minimum == 0 && maximum == 1
            }
        }

        func decode(_ raw: Int) -> Int? {
            guard supported, (minimum...maximum).contains(raw) else { return nil }
            switch usage {
            case .strength:
                let span = maximum - minimum
                return ((raw - minimum) * 100 + span / 2) / span
            case .relativeCharge:
                return raw <= 100 ? raw : nil
            case .batteryPresent, .charging:
                return raw
            }
        }

        var precision: BatteryPrecision {
            usage == .strength && maximum - minimum < 100 ? .quantized : .reportedPercent
        }
    }

    struct Reading: Equatable {
        let percent: Int
        let precision: BatteryPrecision
        let charging: Bool?
    }

    enum Result: Equatable {
        case notDeclared, unavailable, ambiguous, restricted
        case reading(Reading)
    }

    struct Claim {
        let usage: Usage
        let scope: IOHIDElementCookie?
        let canRead: Bool
    }

    enum ScopeSelection: Equatable {
        case notDeclared, unavailable, ambiguous
        case scope(IOHIDElementCookie)
    }

    private struct Element {
        let field: Field
        let handle: IOHIDElement
        let claim: Claim
    }

    private struct DeviceFields {
        let device: IOHIDDevice
        let fields: [Element]
    }

    static func read(registryIDs: [UInt64]) -> Result {
        let reports = Set(registryIDs).compactMap { id -> DeviceFields? in
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { return nil }
            let fields = fields(on: device)
            return fields.contains { $0.field.usage.isLevel } ? DeviceFields(device: device, fields: fields) : nil
        }
        let scope: IOHIDElementCookie
        switch chooseScope(reports.map { $0.fields.map(\.claim) }) {
        case .notDeclared: return .notDeclared
        case .unavailable: return .unavailable
        case .ambiguous: return .ambiguous
        case .scope(let selected): scope = selected
        }
        guard let report = reports.first else { return .unavailable }

        let keyboard = IOHIDDeviceConformsTo(report.device, 1, 6) || IOHIDDeviceConformsTo(report.device, 1, 7)
        let service = IOHIDDeviceGetService(report.device)
        guard service != 0 else { return .unavailable }
        let protected = IORegistryEntryCreateCFProperty(service, "RequiresTCCAuthorization" as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool == true
        if (keyboard || protected) && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            return .restricted
        }
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let status = IOHIDDeviceOpen(report.device, options)
        guard status == kIOReturnSuccess else {
            return status == kIOReturnNotPermitted || status == kIOReturnNotPrivileged ? .restricted : .unavailable
        }
        defer { IOHIDDeviceClose(report.device, options) }
        let observations = report.fields.filter { $0.claim.scope == scope && $0.claim.canRead }.map {
            ($0.field, elementValue($0, on: report.device))
        }
        return resolve(observations)
    }

    static func chooseScope(_ reports: [[Claim]]) -> ScopeSelection {
        let owners = reports.map { $0.filter { $0.usage.isLevel } }.filter { !$0.isEmpty }
        guard let levels = owners.first else { return .notDeclared }
        // Count declarations before filtering for decoder support.
        let scopes = Set(levels.map(\.scope))
        guard owners.count == 1, scopes.count == 1,
              Set(levels.map(\.usage)).count == levels.count else { return .ambiguous }
        guard let scope = levels.first?.scope, levels.contains(where: \.canRead) else { return .unavailable }
        return .scope(scope)
    }

    static func resolve(_ observations: [(Field, Int?)]) -> Result {
        let decoded = observations.compactMap { field, raw in
            raw.flatMap(field.decode).map { (field, $0) }
        }
        let presence = Set(decoded.compactMap { $0.0.usage == .batteryPresent ? $0.1 : nil })
        if presence.count > 1 { return .ambiguous }
        if presence == [0] { return .unavailable }
        let levels = decoded.filter { $0.0.usage.isLevel }
        let unique = Set(levels.map { $0.1 })
        guard let percent = unique.first else { return .unavailable }
        guard unique.count == 1 else { return .ambiguous }
        let charging = Set(decoded.compactMap { $0.0.usage == .charging ? $0.1 : nil })
        let isCharging = charging.count == 1 ? charging.first.map { $0 == 1 } : nil
        return .reading(Reading(percent: percent,
                                precision: levels.contains { $0.0.precision == .reportedPercent } ? .reportedPercent : .quantized,
                                charging: isCharging))
    }

    private static func fields(on device: IOHIDDevice) -> [Element] {
        let usages: [(UInt32, UInt32)] = [(0x06, 0x20), (0x85, 0x64), (0x85, 0xD1), (0x85, 0x44)]
        return usages.flatMap { page, usage -> [Element] in
            guard let kind = Usage(page: page, usage: usage) else { return [] }
            let match: [String: Any] = [kIOHIDElementUsagePageKey: page, kIOHIDElementUsageKey: usage]
            let elements = IOHIDDeviceCopyMatchingElements(device, match as CFDictionary, 0) as? [IOHIDElement] ?? []
            return elements.compactMap { element in
                let type = IOHIDElementGetType(element)
                guard IOHIDElementGetUsagePage(element) == page, IOHIDElementGetUsage(element) == usage,
                      [kIOHIDElementTypeFeature, kIOHIDElementTypeInput_Misc,
                       kIOHIDElementTypeInput_Button, kIOHIDElementTypeInput_Axis,
                       kIOHIDElementTypeInput_ScanCodes].contains(type) else { return nil }
                let field = Field(usage: kind, minimum: IOHIDElementGetLogicalMin(element),
                                  maximum: IOHIDElementGetLogicalMax(element), unit: IOHIDElementGetUnit(element),
                                  exponent: IOHIDElementGetUnitExponent(element), bits: IOHIDElementGetReportSize(element),
                                  physicalMinimum: IOHIDElementGetPhysicalMin(element),
                                  physicalMaximum: IOHIDElementGetPhysicalMax(element))
                let scope = batteryScope(element)
                let canRead = scope != nil && type != kIOHIDElementTypeInput_ScanCodes
                    && !IOHIDElementIsVirtual(element) && !IOHIDElementIsArray(element)
                    && !IOHIDElementIsRelative(element) && !IOHIDElementIsWrapping(element)
                    && !IOHIDElementIsNonLinear(element) && IOHIDElementGetReportCount(element) == 1 && field.supported
                return Element(field: field, handle: element, claim: Claim(usage: kind, scope: scope, canRead: canRead))
            }
        }
    }

    private static func batteryScope(_ element: IOHIDElement) -> IOHIDElementCookie? {
        let nearest = IOHIDElementGetParent(element)
        var parent = nearest
        while let collection = parent {
            if IOHIDElementGetUsagePage(collection) == 0x84, IOHIDElementGetUsage(collection) == 0x12 {
                return IOHIDElementGetCookie(collection)
            }
            parent = IOHIDElementGetParent(collection)
        }
        return nearest.map(IOHIDElementGetCookie)
    }

    private static func elementValue(_ element: Element, on device: IOHIDDevice) -> Int? {
        // The Swift import requires an initialized nonoptional output pointer. A zero-time
        // placeholder can never be accepted if IOKit returns without supplying a value.
        let placeholder = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, element.handle, 0, 0)
        var output = Unmanaged.passUnretained(placeholder)
        let status = withExtendedLifetime(placeholder) { IOHIDDeviceGetValue(device, element.handle, &output) }
        guard status == kIOReturnSuccess, output.toOpaque() != Unmanaged.passUnretained(placeholder).toOpaque() else { return nil }
        let value = output.takeUnretainedValue()
        guard IOHIDValueGetTimeStamp(value) != 0,
              IOHIDElementGetCookie(IOHIDValueGetElement(value)) == IOHIDElementGetCookie(element.handle),
              IOHIDValueGetLength(value) == Int((element.field.bits + 7) / 8) else { return nil }
        return IOHIDValueGetIntegerValue(value)
    }
}
