// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

@Suite("Device classification")
struct USBDeviceKindTests {
    static func iface(_ cls: Int, _ sub: Int, _ proto: Int, number: Int = 0) -> USBInterfaceSummary {
        USBInterfaceSummary(number: number, interfaceClass: cls, subClass: sub, interfaceProtocol: proto, endpoints: 2)
    }

    @Test func yamahaVendorInterfaceNeedsThisDriver() {
        #expect(USBDeviceKind(interfaces: [Self.iface(0xFF, 0, 0xFF)]) == .needsThisDriver)
    }

    @Test func standardMIDIWorksWithoutDriverEvenAlongsideAVendorInterface() {
        #expect(USBDeviceKind(interfaces: [Self.iface(1, 1, 0), Self.iface(1, 3, 0, number: 1)]) == .worksWithoutDriver)
        #expect(USBDeviceKind(interfaces: [Self.iface(0xFF, 0, 0xFF), Self.iface(1, 3, 0, number: 1)]) == .worksWithoutDriver)
    }

    @Test("other interfaces are not MIDI", arguments: [
        [USBInterfaceSummary](),
        [iface(0xFF, 1, 0xFF)], [iface(0xFF, 0, 0)], [iface(0x03, 0, 0)], [iface(1, 1, 0)], [iface(-1, -1, -1)],
    ])
    func notMIDI(_ interfaces: [USBInterfaceSummary]) {
        #expect(USBDeviceKind(interfaces: interfaces) == .notMIDI)
    }
}
