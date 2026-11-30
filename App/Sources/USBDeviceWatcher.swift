// USBDeviceWatcher.swift
// Watches the I/O Registry (the same data `ioreg` prints) for Yamaha USB devices, and
// reports whether our driver is attached to each one.
//
// SPDX-License-Identifier: MIT

import Foundation
import IOKit
import Observation

@MainActor
@Observable
final class USBDeviceWatcher {
    struct Device: Identifiable, Hashable {
        let id: UInt64          // I/O Registry entry ID
        let name: String
        let productID: Int
        let supported: Bool
        let driverAttached: Bool
    }

    static let yamahaVendorID = 0x0499
    /// Keep in sync with idProductArray in Driver/Info.plist.
    static let supportedProducts: [Int: String] = [
        0x1031: "DGX-205",
    ]
    static let driverClassName = "YamahaLegacyMIDIDriver"

    private(set) var devices: [Device] = []

    private var notifyPort: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []

    init() {
        start()
    }

    private func start() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, .main)

        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            drain(iterator)
            guard let refcon else { return }
            let watcher = Unmanaged<USBDeviceWatcher>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.rescan() }
        }

        // Yamaha USB devices appearing/disappearing, and our driver starting/stopping.
        let watches: [(String, CFDictionary)] = [
            (kIOFirstMatchNotification, Self.yamahaMatching()),
            (kIOTerminatedNotification, Self.yamahaMatching()),
            (kIOFirstMatchNotification, Self.driverMatching()),
            (kIOTerminatedNotification, Self.driverMatching()),
        ]
        for (type, matching) in watches {
            var iterator: io_iterator_t = 0
            if IOServiceAddMatchingNotification(port, type, matching, callback, context, &iterator) == KERN_SUCCESS {
                drain(iterator)
                iterators.append(iterator)
            }
        }
        rescan()
    }

    func rescan() {
        let attached = Self.servicesWithDriverAttached()
        var found: [Device] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, Self.yamahaMatching(), &iterator) == KERN_SUCCESS else {
            devices = []
            return
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            let productID = (Self.property(service, "idProduct") as? Int) ?? 0
            let name = (Self.property(service, "USB Product Name") as? String)
                ?? Self.supportedProducts[productID] ?? "Yamaha device"
            found.append(Device(id: entryID,
                                name: name,
                                productID: productID,
                                supported: Self.supportedProducts[productID] != nil,
                                driverAttached: attached.contains(entryID)))
        }
        devices = found.sorted { $0.name < $1.name }
    }

    // MARK: - Helpers

    private static func yamahaMatching() -> CFDictionary {
        // A bare "idVendor" key only works in driver matching (Info.plist personalities).
        // When an app looks devices up, properties must go inside IOPropertyMatch.
        let dict = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        dict[kIOPropertyMatchKey] = ["idVendor": yamahaVendorID]
        return dict
    }

    private static func driverMatching() -> CFDictionary {
        let dict = IOServiceMatching("IOUserService") as NSMutableDictionary
        dict[kIOPropertyMatchKey] = ["IOUserClass": driverClassName]
        return dict
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// Registry IDs of USB *devices* that have our driver running on one of their interfaces.
    /// The tree is: IOUSBHostDevice -> IOUSBHostInterface -> IOUserService (our driver).
    private static func servicesWithDriverAttached() -> Set<UInt64> {
        var result = Set<UInt64>()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, driverMatching(), &iterator) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            var interface: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(driver, kIOServicePlane, &interface) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(interface) }
            var device: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(interface, kIOServicePlane, &device) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(device) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(device, &entryID)
            result.insert(entryID)
        }
        return result
    }
}

/// Matching notifications only re-arm after their iterator has been fully read.
private func drain(_ iterator: io_iterator_t) {
    while case let object = IOIteratorNext(iterator), object != 0 {
        IOObjectRelease(object)
    }
}
