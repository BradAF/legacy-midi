// Unit tests for USBConfiguration (decode and midiInterface). The midiInterface cases mirror
// Tests/Unit/ParseMIDIInterfaceTests.cpp, so the app and the driver follow the same rules.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

private func config(_ records: [[UInt8]]) -> [UInt8] {
    var out: [UInt8] = [0x09, 0x02, 0x00, 0x00, 0x01, 0x01, 0x00, 0xC0, 0x00]
    for r in records { out += r }
    out[2] = UInt8(out.count & 0xFF)
    out[3] = UInt8(out.count >> 8)
    return out
}
private func interface(_ n: UInt8, alt: UInt8 = 0, _ cls: UInt8 = 0xFF, _ sub: UInt8 = 0, _ proto: UInt8 = 0xFF) -> [UInt8] {
    [0x09, 0x04, n, alt, 0x02, cls, sub, proto, 0x00]
}
private let header: [UInt8] = [0x07, 0x24, 0x01, 0x00, 0x01, 0x24, 0x00]
private func endpoint(_ address: UInt8, _ transfer: UInt8 = 0x02, _ maxPacket: UInt16 = 64) -> [UInt8] {
    [0x07, 0x05, address, transfer, UInt8(maxPacket & 0xFF), UInt8(maxPacket >> 8), 0x01]
}
private func csEndpoint(_ cables: UInt8) -> [UInt8] { [0x05, 0x25, 0x01, cables, 0x01] }

@Suite("USBConfiguration.midiInterface: valid input")
struct MIDIInterfaceValidTests {
    @Test func dgx205() throws {
        let bytes = hexBytes("09 02 36 00 01 01 00 c0 00 09 04 00 00 02 ff 00 ff 00 07 24 01 00 01 24 00 06 24 02 02 01 00 09 24 03 02 01 01 01 01 00 07 05 01 02 40 00 01 07 05 82 02 40 00 01")
        let info = try #require(USBConfiguration(bytes: bytes).midiInterface(0))
        #expect(info == MIDIInterfaceInfo(hasMIDIStreamingHeader: true, headerAssumed: false, inEndpoint: 0x82,
                                          outEndpoint: 0x01, inMaxPacket: 64, outMaxPacket: 64, inCables: 1, outCables: 1))
        #expect(info.usable)
    }

    @Test func declaredCableCounts() throws {
        let info = try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x01), csEndpoint(3), endpoint(0x81), csEndpoint(5)])).midiInterface(0))
        #expect(info.outCables == 3 && info.inCables == 5)
    }

    @Test func interruptEndpoint() throws {
        let info = try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x81, 0x03, 8)])).midiInterface(0))
        #expect(info.inEndpoint == 0x81 && info.inMaxPacket == 8 && info.usable)
    }

    @Test func picksTheRequestedInterfaceAndStopsAtTheNext() throws {
        let c = USBConfiguration(bytes: config([interface(0, 0x01, 0x01, 0x00), endpoint(0x83), interface(1), header, endpoint(0x02), endpoint(0x84), interface(2), endpoint(0x05)]))
        let info = try #require(c.midiInterface(1))
        #expect(info.inEndpoint == 0x84 && info.outEndpoint == 0x02)
    }

    @Test func masksHighBandwidthBits() throws {
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x82, 0x02, 0x1840)])).midiInterface(0)).inMaxPacket == 0x40)
    }

    @Test func quirkSuppliesAMissingHeader() throws {
        let info = try #require(USBConfiguration(bytes: config([interface(0), endpoint(0x82)])).midiInterface(0, assumeMIDIStreaming: true))
        #expect(info.hasMIDIStreamingHeader && info.headerAssumed && info.usable)
    }

    @Test func quirkNeverMarksARealHeaderAsAssumed() throws {
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x82)])).midiInterface(0, assumeMIDIStreaming: true)).headerAssumed == false)
    }
}

@Suite("USBConfiguration.midiInterface: invalid input")
struct MIDIInterfaceInvalidTests {
    static let valid = config([interface(0), header, endpoint(0x01), endpoint(0x82)])

    @Test("too short", arguments: 0..<9)
    func tooShort(length: Int) {
        #expect(USBConfiguration(bytes: Array(Self.valid.prefix(length))).midiInterface(0) == nil)
    }

    @Test("cut inside a record", arguments: [10, 12, 17, 19, 24, 26, 31, 33, 38])
    func truncated(length: Int) {
        #expect(USBConfiguration(bytes: Array(Self.valid.prefix(length))).midiInterface(0) == nil)
    }

    @Test("cut between records still parses what is there", arguments: [18, 25, 32])
    func cutBetweenRecords(length: Int) {
        #expect(USBConfiguration(bytes: Array(Self.valid.prefix(length))).midiInterface(0) != nil)
    }

    @Test(arguments: [[UInt8]([0x00, 0x05]), [0x01, 0x05], [0xFF, 0x05, 0x82]])
    func badRecordLengths(tail: [UInt8]) {
        #expect(USBConfiguration(bytes: config([interface(0), header]) + tail).midiInterface(0) == nil)
    }

    @Test func missingInterface() {
        #expect(USBConfiguration(bytes: Self.valid).midiInterface(3) == nil)
        #expect(USBConfiguration(bytes: config([interface(0, alt: 1), header, endpoint(0x82)])).midiInterface(0) == nil)
    }

    @Test func unusableWithoutHeaderOrInEndpointOrBigEnoughPacket() throws {
        #expect(try #require(USBConfiguration(bytes: config([interface(0), endpoint(0x82)])).midiInterface(0)).usable == false)
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x01)])).midiInterface(0)).usable == false)
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x82, 0x02, 3)])).midiInterface(0)).usable == false)
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x81, 0x00), endpoint(0x82, 0x01)])).midiInterface(0)).inEndpoint == 0)
    }

    @Test func clampsCableCounts() throws {
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x82), csEndpoint(0)])).midiInterface(0)).inCables == 1)
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, endpoint(0x82), csEndpoint(200)])).midiInterface(0)).inCables == 16)
        #expect(try #require(USBConfiguration(bytes: config([interface(0), header, csEndpoint(9), endpoint(0x82)])).midiInterface(0)).inCables == 1)
    }
}

@Suite("USBConfiguration decoding")
struct USBConfigurationDecodeTests {
    @Test func decodesInterfacesEndpointsAndCables() throws {
        let c = USBConfiguration(bytes: config([interface(0), header, endpoint(0x01), csEndpoint(2), endpoint(0x82, 0x03, 8)]))
        #expect(c.isWellFormed)
        let i = try #require(c.interfaces.first)
        #expect(i.number == 0 && i.interfaceClass == 0xFF && i.subClass == 0 && i.interfaceProtocol == 0xFF && i.hasMIDIStreamingHeader)
        #expect(i.endpoints == [USBEndpoint(address: 0x01, transfer: .bulk, maxPacketSize: 64, declaredCables: 2),
                                USBEndpoint(address: 0x82, transfer: .interrupt, maxPacketSize: 8, declaredCables: nil)])
        #expect(i.endpoints[1].isIn && !i.endpoints[0].isIn)
    }

    @Test func emptyInputDecodesToNothing() {
        let c = USBConfiguration(bytes: [])
        #expect(c.interfaces.isEmpty && c.isWellFormed)
    }

    @Test func malformedInputKeepsWhatWasDecoded() {
        let c = USBConfiguration(bytes: config([interface(0), header]) + [0xFF, 0x05])
        #expect(!c.isWellFormed)
        #expect(c.interfaces.count == 1)
    }

    @Test func aTrailingPartialRecordIsMalformed() {
        #expect(!USBConfiguration(bytes: config([interface(0)]) + [0x07]).isWellFormed)
    }

    @Test("class records before any interface are ignored")
    func orphanRecords() {
        let bytes: [UInt8] = [0x09, 0x02, 0x1C, 0x00, 0x01, 0x01, 0x00, 0xC0, 0x00] + header + [0x07, 0x05, 0x82, 0x02, 0x40, 0x00, 0x01, 0x05, 0x25, 0x01, 0x02, 0x01]
        let c = USBConfiguration(bytes: bytes)
        #expect(c.interfaces.isEmpty && c.isWellFormed)
    }
}
