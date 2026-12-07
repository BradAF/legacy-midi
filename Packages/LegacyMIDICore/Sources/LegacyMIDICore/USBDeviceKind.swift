// USBDeviceKind.swift
// Classifies a USB device by its interfaces.
//
// SPDX-License-Identifier: GPL-3.0-or-later

public struct USBInterfaceSummary: Hashable, Sendable {
    public let number: Int
    public let interfaceClass: Int
    public let subClass: Int
    public let interfaceProtocol: Int
    public let endpoints: Int

    public init(number: Int, interfaceClass: Int, subClass: Int, interfaceProtocol: Int, endpoints: Int) {
        self.number = number
        self.interfaceClass = interfaceClass
        self.subClass = subClass
        self.interfaceProtocol = interfaceProtocol
        self.endpoints = endpoints
    }

    /// The interface layout the driver is offered (Driver/Info.plist): vendor-specific 0xFF/0x00/0xFF.
    public var isYamahaVendorMIDIStyle: Bool { interfaceClass == 0xFF && subClass == 0x00 && interfaceProtocol == 0xFF }
    /// A class-compliant USB-MIDI (Audio class, MIDIStreaming subclass) interface.
    public var isStandardMIDI: Bool { interfaceClass == 0x01 && subClass == 0x03 }
}

public enum USBDeviceKind: String, Sendable {
    /// Has an interface the driver may claim.
    case needsThisDriver
    /// Class-compliant USB-MIDI; macOS's own driver handles it.
    case worksWithoutDriver
    /// No MIDI-like interface.
    case notMIDI

    public init(interfaces: [USBInterfaceSummary]) {
        if interfaces.contains(where: \.isStandardMIDI) {
            self = .worksWithoutDriver
        } else if interfaces.contains(where: \.isYamahaVendorMIDIStyle) {
            self = .needsThisDriver
        } else {
            self = .notMIDI
        }
    }
}
