// DiagnosticReport.swift
// The text behind "Copy Diagnostic Info". Meant to be pasted into a public GitHub issue, so it
// contains no serial numbers or user or computer names. docs/SUPPORTING-A-KEYBOARD.md explains
// how to read it.
//
// SPDX-License-Identifier: GPL-3.0-or-later

public struct DiagnosticReport: Sendable {
    public struct Device: Sendable {
        public var name: String
        public var manufacturer: String
        public var productID: Int
        public var deviceVersion: Int
        public var interfaces: [USBInterfaceSummary]
        public var driverAttached: Bool

        public init(name: String, manufacturer: String, productID: Int, deviceVersion: Int,
                    interfaces: [USBInterfaceSummary], driverAttached: Bool) {
            self.name = name
            self.manufacturer = manufacturer
            self.productID = productID
            self.deviceVersion = deviceVersion
            self.interfaces = interfaces
            self.driverAttached = driverAttached
        }

        public var kind: USBDeviceKind { USBDeviceKind(interfaces: interfaces) }
        public var tested: Bool { YamahaModels.tested[productID] != nil }
    }

    public var appVersion: String
    public var macOSVersion: String
    public var macModel: String
    public var driverStatus: String
    public var device: Device
    public var configurationDescriptor: [UInt8]?

    public init(appVersion: String, macOSVersion: String, macModel: String, driverStatus: String,
                device: Device, configurationDescriptor: [UInt8]?) {
        self.appVersion = appVersion
        self.macOSVersion = macOSVersion
        self.macModel = macModel
        self.driverStatus = driverStatus
        self.device = device
        self.configurationDescriptor = configurationDescriptor
    }

    public var assessment: String {
        if device.driverAttached { return "working with this driver" }
        switch device.kind {
        case .worksWithoutDriver: return "standard USB-MIDI; macOS supports it without this driver"
        case .needsThisDriver:    return "Yamaha vendor-specific interface, but the driver isn't attached (not recognised, or the driver isn't installed or enabled)"
        case .notMIDI:            return "no MIDI interface found"
        }
    }

    public var text: String {
        var lines: [String] = [
            "Legacy MIDI diagnostic report",
            "",
            "App: \(appVersion)",
            "macOS: \(macOSVersion)",
            "Mac: \(macModel)",
            "Driver: \(driverStatus)",
            "",
            "Device: \(device.name)",
            "Manufacturer: \(device.manufacturer)",
            "Vendor ID: \(hex(YamahaModels.vendorID, 4))  Product ID: \(hex(device.productID, 4))  Device version: \(hex(device.deviceVersion, 4))",
            "Tested model: \(device.tested ? "yes" : "no")",
            "Driver attached: \(device.driverAttached ? "yes" : "no")",
            "Assessment: \(assessment)",
            "",
            "Interfaces:",
        ]
        for i in device.interfaces {
            lines.append("  #\(i.number)  class \(hex(i.interfaceClass, 2))  subclass \(hex(i.subClass, 2))  protocol \(hex(i.interfaceProtocol, 2))  endpoints \(i.endpoints)")
        }
        lines.append("")
        guard let bytes = configurationDescriptor else {
            lines.append("Configuration descriptor: unavailable")
            return lines.joined(separator: "\n")
        }
        lines.append("Configuration descriptor (\(bytes.count) bytes):")
        for start in stride(from: 0, to: bytes.count, by: 16) {
            lines.append("  " + bytes[start..<min(start + 16, bytes.count)].map { hexByte($0) }.joined(separator: " "))
        }
        lines.append("")
        lines.append("Decoded:")
        lines.append(contentsOf: Self.decode(bytes))
        return lines.joined(separator: "\n")
    }

    /// Plain-English reading of a configuration descriptor, ending with whether the driver
    /// would claim each interface it is offered.
    public static func decode(_ bytes: [UInt8]) -> [String] {
        let config = USBConfiguration(bytes: bytes)
        var lines: [String] = []
        for interface in config.interfaces {
            lines.append("  Interface \(interface.number) (alt \(interface.alternateSetting)): \(describeClass(interface)), MIDIStreaming header: \(interface.hasMIDIStreamingHeader ? "yes" : "no")")
            for e in interface.endpoints {
                let cables = e.declaredCables.map { "\($0) declared" } ?? "not declared (1 assumed)"
                lines.append("    Endpoint \(hexByte(e.address, prefix: true)) \(e.isIn ? "IN " : "OUT") \(e.transfer.rawValue), \(e.maxPacketSize) bytes, cables: \(cables)")
            }
        }
        if !config.isWellFormed {
            lines.append("  Malformed descriptor: a length runs past the end of the data.")
        }
        let offered = config.interfaces.filter { $0.alternateSetting == 0 && $0.summary.isYamahaVendorMIDIStyle }
        if offered.isEmpty {
            lines.append("  No interface matches the driver (vendor-specific 0xFF/0x00/0xFF).")
        }
        for interface in offered {
            let info = config.midiInterface(interface.number)
            let verdict: String
            if info == nil {
                verdict = "no (the descriptor is malformed)"
            } else if let info, info.usable {
                verdict = "yes (USB-MIDI descriptors present)"
            } else if let info, !info.hasMIDIStreamingHeader {
                let withQuirk = config.midiInterface(interface.number, assumeMIDIStreaming: true)?.usable ?? false
                verdict = withQuirk
                    ? "no (no MIDIStreaming header; would work with the no-class-descriptors quirk)"
                    : "no (no MIDIStreaming header and no usable IN endpoint)"
            } else {
                verdict = "no (no usable IN endpoint)"
            }
            lines.append("  Driver would claim interface \(interface.number): \(verdict)")
        }
        return lines
    }

    static func describeClass(_ i: USBInterfaceDescriptor) -> String {
        let triple = "\(hex(i.interfaceClass, 2))/\(hex(i.subClass, 2))/\(hex(i.interfaceProtocol, 2))"
        switch (i.interfaceClass, i.subClass) {
        case (0x01, 0x01): return "Audio Control \(triple)"
        case (0x01, 0x03): return "standard USB-MIDI \(triple)"
        case (0x01, _):    return "Audio \(triple)"
        case (0x03, _):    return "HID \(triple)"
        case (0xFF, _):    return "vendor-specific \(triple)"
        default:           return "class \(triple)"
        }
    }
}

func hex(_ value: Int, _ digits: Int) -> String {
    var s = String(value, radix: 16, uppercase: true)
    while s.count < digits { s = "0" + s }
    return "0x" + s
}

func hexByte(_ b: UInt8, prefix: Bool = false) -> String {
    let s = String(b, radix: 16)
    return (prefix ? "0x" : "") + (s.count < 2 ? "0" + s : s)
}
