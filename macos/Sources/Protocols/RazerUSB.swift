import Foundation
import IOKit.hid

enum RazerUSB {
    static func read(vendor: Int, product: Int, hostID: UInt64) throws -> RazerBattery.Reading? {
        guard RazerBattery.model(vendor: vendor, product: product) != nil else { return nil }
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, options)
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: vendor, kIOHIDProductIDKey: product, kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let handles = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let candidates = handles.compactMap { device -> (IOHIDDevice, RazerBattery.Endpoint)? in
            guard let endpoint = endpoint(for: device, hostID: hostID) else { return nil }
            return (device, endpoint)
        }
        return try withExtendedLifetime(manager) {
            try RazerBattery.read(vendor: vendor, product: product, endpoints: candidates.map { $0.1 }) { index, model in
                try read(device: candidates[index].0, model: model, options: options)
            }
        }
    }

    private static func endpoint(for device: IOHIDDevice, hostID: UInt64) -> RazerBattery.Endpoint? {
        var node = IOHIDDeviceGetService(device)
        guard node != 0 else { return nil }
        var retainedNode: io_registry_entry_t = 0
        defer { if retainedNode != 0 { IOObjectRelease(retainedNode) } }

        var endpoint: RazerBattery.Endpoint?
        while true {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            if retainedNode != 0 { IOObjectRelease(retainedNode) }
            retainedNode = parent
            node = parent

            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(node, &id) == KERN_SUCCESS, id == hostID else { return nil }
                return endpoint ?? RazerBattery.Endpoint(interfaceNumber: nil, interfaceClass: nil,
                                                          hasMouseCollection: false)
            }
            if endpoint == nil, IOObjectConformsTo(node, "IOUSBHostInterface") != 0 {
                endpoint = RazerBattery.Endpoint(
                    interfaceNumber: interfaceProperty(node, "bInterfaceNumber"),
                    interfaceClass: interfaceProperty(node, "bInterfaceClass"),
                    hasMouseCollection: IOHIDDeviceConformsTo(device, 1, 2)
                )
            }
        }
    }

    private static func interfaceProperty(_ node: io_registry_entry_t, _ name: String) -> Int? {
        guard let property = IORegistryEntryCreateCFProperty(node, name as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue(), CFGetTypeID(property) == CFNumberGetTypeID(),
              let number = property as? NSNumber else { return nil }
        return Int(exactly: number.doubleValue)
    }

    private static func read(device: IOHIDDevice, model: RazerBattery.Model,
                             options: IOOptionBits) throws -> RazerBattery.Reading {
        // This interface serves pointer input. Use an existing grant without requesting permission.
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else {
            throw RazerBattery.Failure.io("macOS 未授权输入监控，雷蛇电量暂不可读")
        }
        try check(IOHIDDeviceOpen(device, options), stage: "打开接口")
        defer { IOHIDDeviceClose(device, options) }

        return try RazerBattery.read(model: model, send: { payload in
            let status = payload.withUnsafeBufferPointer { buffer in
                IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, RazerBattery.reportID,
                                     buffer.baseAddress!, buffer.count)
            }
            try check(status, stage: "发送读取请求")
        }, poll: { attempt in
            Thread.sleep(forTimeInterval: attempt == 0 ? 0.1 : 0.05)
            var size = RazerBattery.reportSize
            var bytes = [UInt8](repeating: 0, count: size)
            let status = bytes.withUnsafeMutableBufferPointer { buffer in
                IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, RazerBattery.reportID,
                                     buffer.baseAddress!, &size)
            }
            if status == kIOReturnNotReady || status == kIOReturnBusy { return nil }
            try check(status, stage: "读取应答")
            guard size == RazerBattery.reportSize else { return [] }
            return bytes
        })
    }

    private static func check(_ status: IOReturn, stage: String) throws {
        let message: String
        switch status {
        case kIOReturnSuccess: return
        case kIOReturnNotPrivileged, kIOReturnNotPermitted: message = "macOS 拒绝访问雷蛇 HID 接口"
        case kIOReturnExclusiveAccess: message = "雷蛇 HID 接口被独占"
        case kIOReturnNoDevice, kIOReturnNotAttached: message = "雷蛇 USB 设备已断开"
        case kIOReturnTimeout: throw RazerBattery.Failure.timeout
        default: message = "雷蛇 HID \(stage)失败"
        }
        let code = String(format: "0x%08X", UInt32(bitPattern: status))
        throw RazerBattery.Failure.io("\(message)（\(code)）")
    }
}
