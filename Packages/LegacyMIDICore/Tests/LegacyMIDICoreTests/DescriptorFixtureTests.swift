// The same descriptor fixtures the driver's C++ parser is tested against (Tests/Integration/
// FixtureTests.cpp), run through the app's Swift decoder. Both must give the same answers.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

@Suite("Descriptor fixtures")
struct DescriptorFixtureTests {
    @Test("matches the expectations in each fixture", arguments: fixtureNames("descriptors"))
    func fixture(_ name: String) throws {
        let kv = try readFixture("descriptors", name)
        let product = hexInt(kv["product"] ?? "")
        let quirkProducts = try productsWithNoClassDescriptorsQuirk()
        let quirk = kv["quirks"] == "no-class-descriptors" || quirkProducts.contains(product)
        let config = USBConfiguration(bytes: hexBytes(kv["config"] ?? ""))
        let info = config.midiInterface(Int(kv["interface"] ?? "") ?? -1, assumeMIDIStreaming: quirk)

        #expect((info != nil ? "yes" : "no") == kv["expect.parsed"])
        #expect((info?.usable == true ? "yes" : "no") == kv["expect.usable"])
        #expect((info?.headerAssumed == true ? "yes" : "no") == kv["expect.header-assumed"])
        #expect(endpoint(info?.inEndpoint, info?.inMaxPacket, info?.inCables) == kv["expect.in"]?.lowercased())
        #expect(endpoint(info?.outEndpoint, info?.outMaxPacket, info?.outCables) == kv["expect.out"]?.lowercased())

        let kind = USBDeviceKind(interfaces: config.interfaces.filter { $0.alternateSetting == 0 }.map(\.summary))
        #expect(kind.rawValue == kv["expect.kind"])
    }

    @Test("every fixture directory has fixtures")
    func fixturesExist() {
        #expect(fixtureNames("descriptors").count >= 8)
        #expect(fixtureNames("systemextensionsctl").count >= 4)
    }

    private func endpoint(_ address: UInt8?, _ maxPacket: Int?, _ cables: Int?) -> String {
        guard let address, address != 0, let maxPacket, let cables else { return "none" }
        return "\(hexByte(address, prefix: true)) \(maxPacket) \(cables)"
    }
}
