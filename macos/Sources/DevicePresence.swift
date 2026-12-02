import Foundation
import IOKit

/// Observes the system's HID registry. Draining a notification does not open the device.
final class DevicePresence {
    private var port: IONotificationPortRef?
    private var source: CFRunLoopSource?
    private var iterators: [io_iterator_t] = []
    private var changed: (() -> Void)?
    private var pending: DispatchWorkItem?

    func start(changed: @escaping () -> Void) {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        guard let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else {
            IONotificationPortDestroy(port)
            return
        }
        self.port = port
        self.source = source
        self.changed = changed
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            guard let matching = IOServiceMatching("IOHIDDevice") else { continue }
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, event, matching, { raw, iterator in
                guard let raw else { return }
                let observer = Unmanaged<DevicePresence>.fromOpaque(raw).takeUnretainedValue()
                if DevicePresence.drain(iterator) { observer.scheduleRefresh() }
            }, context, &iterator)
            if result == KERN_SUCCESS {
                iterators.append(iterator)
                // The initial inventory only arms the notifications. Monitor scans it independently.
                _ = Self.drain(iterator)
            }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
            found = true
        }
        return found
    }

    private func scheduleRefresh() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.changed?() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: work)
    }

    deinit {
        pending?.cancel()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        iterators.forEach { IOObjectRelease($0) }
        if let port { IONotificationPortDestroy(port) }
    }
}
