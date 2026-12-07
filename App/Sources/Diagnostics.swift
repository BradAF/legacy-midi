// Diagnostics.swift
// Collects the facts for "Copy Diagnostic Info"; DiagnosticReport (LegacyMIDICore) formats them.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import IOKit
import IOKit.usb
import LegacyMIDICore

enum Diagnostics {
    static func report(for device: USBDeviceWatcher.Device, driverStatus: String) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let appVersion = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        return DiagnosticReport(
            appVersion: appVersion,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            macModel: macModel(),
            driverStatus: driverStatus,
            device: .init(name: device.name, manufacturer: device.manufacturer, productID: device.productID,
                          deviceVersion: device.deviceVersion, interfaces: device.interfaces,
                          driverAttached: device.driverAttached),
            configurationDescriptor: configurationDescriptor(registryID: device.id)
        ).text
    }

    static func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func macModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Reads the raw configuration descriptor through IOUSBLib. This doesn't open the device or
    /// need administrator rights, and works while the driver is using it.
    private static func configurationDescriptor(registryID: UInt64) -> [UInt8]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        // C macros in IOUSBLib.h / IOCFPlugIn.h that Swift can't import.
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
