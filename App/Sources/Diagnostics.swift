// Diagnostics.swift
// Builds the text behind "Copy Diagnostic Info": everything needed to tell whether a Yamaha
// keyboard can work with the driver, and what to change if it can't. It is meant to be
// pasted into a GitHub issue, so it leaves out anything personal (no serial numbers, no
// user or computer names).
//
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import IOKit
import IOKit.usb

enum Diagnostics {
    static func report(for device: USBDeviceWatcher.Device, driverStatus: String) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let appVersion = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        var lines: [String] = [
            "Legacy MIDI diagnostic report",
            "",
            "App: \(appVersion)",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Mac: \(macModel())",
            "Driver: \(driverStatus)",
            "",
            "Device: \(device.name)",
            "Manufacturer: \(device.manufacturer)",
            String(format: "Vendor ID: 0x%04X  Product ID: 0x%04X  Device version: 0x%04X",
                   USBDeviceWatcher.yamahaVendorID, device.productID, device.deviceVersion),
            "Tested model: \(device.tested ? "yes" : "no")",
            "Driver attached: \(device.driverAttached ? "yes" : "no")",
            "Assessment: \(assessment(device))",
            "",
            "Interfaces:",
        ]
        for i in device.interfaces {
            lines.append(String(format: "  #%d  class 0x%02X  subclass 0x%02X  protocol 0x%02X  endpoints %d",
                                i.number, i.interfaceClass, i.subClass, i.interfaceProtocol, i.endpoints))
        }
        lines.append("")
        if let bytes = configurationDescriptor(registryID: device.id) {
            lines.append("Configuration descriptor (\(bytes.count) bytes):")
            // 16 bytes per line, like a hex dump.
            stride(from: 0, to: bytes.count, by: 16).forEach { start in
                let chunk = bytes[start..<min(start + 16, bytes.count)]
                lines.append("  " + chunk.map { String(format: "%02x", $0) }.joined(separator: " "))
            }
        } else {
            lines.append("Configuration descriptor: unavailable")
        }
        return lines.joined(separator: "\n")
    }

    static func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func assessment(_ device: USBDeviceWatcher.Device) -> String {
        if device.driverAttached { return "working with this driver" }
        switch device.kind {
        case .worksWithoutDriver: return "standard USB-MIDI; macOS supports it without this driver"
        case .needsThisDriver:    return "Yamaha vendor-specific interface, but the driver isn't attached (not recognised, or the driver isn't installed or enabled)"
        case .notMIDI:            return "no MIDI interface found"
        }
    }

    private static func macModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }

    /// Reads the device's raw USB configuration descriptor through Apple's user-space USB
    /// library (IOUSBLib). This doesn't open or disturb the device, needs no administrator
    /// rights, and works while our driver is using the keyboard.
    private static func configurationDescriptor(registryID: UInt64) -> [UInt8]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        // These IDs are C macros in IOUSBLib.h / IOCFPlugIn.h, which Swift can't import,
        // so they're spelled out here.
        let userClientType = CFUUIDGetConstantUUIDWithBytes(nil, 0x9d, 0xc7, 0xb7, 0x80, 0x9e, 0xc0, 0x11, 0xD4,
                                                            0xa5, 0x4f, 0x00, 0x0a, 0x27, 0x05, 0x28, 0x61) // kIOUSBDeviceUserClientTypeID
        let plugInInterface = CFUUIDGetConstantUUIDWithBytes(nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
                                                             0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F) // kIOCFPlugInInterfaceID
        let deviceInterface = CFUUIDGetConstantUUIDWithBytes(nil, 0x5c, 0x81, 0x87, 0xd0, 0x9e, 0xf3, 0x11, 0xD4,
                                                             0x8b, 0x45, 0x00, 0x0a, 0x27, 0x05, 0x28, 0x61) // kIOUSBDeviceInterfaceID

        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, userClientType, plugInInterface, &plugIn, &score) == KERN_SUCCESS,
              let plugIn, let plugInTable = plugIn.pointee else { return nil }
        defer { _ = plugInTable.pointee.Release(plugIn) }

        var raw: LPVOID?
        guard plugInTable.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(deviceInterface), &raw) == S_OK,
              let raw else { return nil }
        let usbDevice = raw.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface>.self)
        defer { _ = usbDevice.pointee.pointee.Release(usbDevice) }

        var config: IOUSBConfigurationDescriptorPtr?
        guard usbDevice.pointee.pointee.GetConfigurationDescriptorPtr(usbDevice, 0, &config) == kIOReturnSuccess,
              let config else { return nil }
        let length = Int(UInt16(littleEndian: config.pointee.wTotalLength))
        return Array(UnsafeRawBufferPointer(start: config, count: length))
    }
}
