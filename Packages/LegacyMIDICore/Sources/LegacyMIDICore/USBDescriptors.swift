// USBDescriptors.swift
// Decodes a USB configuration descriptor: for the diagnostic report, and to tell whether the
// driver would claim an interface. `midiInterface(_:assumeMIDIStreaming:)` follows the same
// rules as ParseMIDIInterface in Shared/LegacyMIDIProtocol.h; the shared fixtures in
// Tests/Fixtures/descriptors keep the two in agreement.
//
// SPDX-License-Identifier: GPL-3.0-or-later

public struct USBEndpoint: Equatable, Sendable {
    public enum Transfer: String, Sendable { case control, isochronous, bulk, interrupt }
    public let address: UInt8
    public let transfer: Transfer
    public let maxPacketSize: Int
    /// Cables declared by a class-specific (0x25) endpoint descriptor, if present.
    public var declaredCables: Int?

    public var isIn: Bool { address & 0x80 != 0 }
}

public struct USBInterfaceDescriptor: Equatable, Sendable {
    public let number: Int
    public let alternateSetting: Int
    public let interfaceClass: Int
    public let subClass: Int
    public let interfaceProtocol: Int
    public var hasMIDIStreamingHeader = false
    public var endpoints: [USBEndpoint] = []

    public var summary: USBInterfaceSummary {
        USBInterfaceSummary(number: number, interfaceClass: interfaceClass, subClass: subClass,
                            interfaceProtocol: interfaceProtocol, endpoints: endpoints.count)
    }
}

/// What the driver learns about a MIDI interface. Mirrors MIDIInterfaceInfo in C++.
public struct MIDIInterfaceInfo: Equatable, Sendable {
    public var hasMIDIStreamingHeader = false
    public var headerAssumed = false
    public var inEndpoint: UInt8 = 0
    public var outEndpoint: UInt8 = 0
    public var inMaxPacket = 0
    public var outMaxPacket = 0
    public var inCables = 0
    public var outCables = 0

    public var usable: Bool { hasMIDIStreamingHeader && inEndpoint != 0 && inMaxPacket >= 4 && inCables > 0 }
}

public struct USBConfiguration: Sendable {
    public let bytes: [UInt8]
    /// Interfaces decoded before any malformed data.
    public private(set) var interfaces: [USBInterfaceDescriptor] = []
    public private(set) var isWellFormed = true

    static let maxCables = 16

    public init(bytes: [UInt8]) {
        self.bytes = bytes
        decode()
    }

    private mutating func decode() {
        var i = 0
        while i + 2 <= bytes.count {
            let length = Int(bytes[i]), type = bytes[i + 1]
            guard length >= 2, i + length <= bytes.count else { isWellFormed = false; return }
            let d = Array(bytes[i..<i + length])
            switch type {
            case 0x04 where length >= 9:
                interfaces.append(USBInterfaceDescriptor(number: Int(d[2]), alternateSetting: Int(d[3]),
                                                         interfaceClass: Int(d[5]), subClass: Int(d[6]),
                                                         interfaceProtocol: Int(d[7])))
            case 0x24 where length >= 7 && d[2] == 0x01 && !interfaces.isEmpty:
                interfaces[interfaces.count - 1].hasMIDIStreamingHeader = true
            case 0x05 where length >= 7 && !interfaces.isEmpty:
                let transfer: USBEndpoint.Transfer = [.control, .isochronous, .bulk, .interrupt][Int(d[3] & 0x03)]
                interfaces[interfaces.count - 1].endpoints.append(
                    USBEndpoint(address: d[2], transfer: transfer,
                                maxPacketSize: Int(UInt16(d[4]) | UInt16(d[5]) << 8) & 0x07FF))
            case 0x25 where length >= 4 && d[2] == 0x01 && !interfaces.isEmpty:
                let last = interfaces.count - 1
                if !interfaces[last].endpoints.isEmpty {
                    interfaces[last].endpoints[interfaces[last].endpoints.count - 1].declaredCables = Int(d[3])
                }
            default:
                break
            }
            i += length
        }
        if i != bytes.count { isWellFormed = false }  // a partial record at the end
    }

    /// Same result as ParseMIDIInterface() in the driver; nil where it returns false.
    public func midiInterface(_ number: Int, assumeMIDIStreaming: Bool = false) -> MIDIInterfaceInfo? {
        guard bytes.count >= 9 else { return nil }
        var info = MIDIInterfaceInfo()
        var inside = false, found = false, reachedNextInterface = false
        var lastEndpoint: UInt8 = 0
        var i = 0
        scan: while i + 2 <= bytes.count {
            let length = Int(bytes[i]), type = bytes[i + 1]
            guard length >= 2, i + length <= bytes.count else { return nil }
            let d = Array(bytes[i..<i + length])
            if type == 0x04 && length >= 9 {
                if inside { reachedNextInterface = true; break scan }
                if Int(d[2]) == number && d[3] == 0 { inside = true; found = true }
            } else if inside {
                if type == 0x24 && length >= 7 && d[2] == 0x01 {
                    info.hasMIDIStreamingHeader = true
                } else if type == 0x05 && length >= 7 {
                    let address = d[2], transfer = d[3] & 0x03
                    let maxPacket = Int(UInt16(d[4]) | UInt16(d[5]) << 8) & 0x07FF
                    if transfer == 2 || transfer == 3 {
                        if address & 0x80 != 0 { info.inEndpoint = address; info.inMaxPacket = maxPacket; info.inCables = 1 }
                        else { info.outEndpoint = address; info.outMaxPacket = maxPacket; info.outCables = 1 }
                        lastEndpoint = address
                    }
                } else if type == 0x25 && length >= 4 && d[2] == 0x01 && lastEndpoint != 0 {
                    let n = min(max(Int(d[3]), 1), Self.maxCables)
                    if lastEndpoint & 0x80 != 0 { info.inCables = n } else { info.outCables = n }
                }
            }
            i += length
        }
        if !reachedNextInterface && i != bytes.count { return nil }  // a partial record at the end
        guard found else { return nil }
        if assumeMIDIStreaming && !info.hasMIDIStreamingHeader {
            info.hasMIDIStreamingHeader = true
            info.headerAssumed = true
        }
        return info
    }
}
