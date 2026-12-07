// The report must match Tests/Fixtures/reports/*.txt exactly. If you change the report format
// on purpose, regenerate the golden files (see Tests/Fixtures/README.md) and review the diff.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import LegacyMIDICore

@Suite("Diagnostic report")
struct DiagnosticReportTests {
    static let dgx205Config = hexBytes("09 02 36 00 01 01 00 c0 00 09 04 00 00 02 ff 00 ff 00 07 24 01 00 01 24 00 06 24 02 02 01 00 09 24 03 02 01 01 01 01 00 07 05 01 02 40 00 01 07 05 82 02 40 00 01")
    static let vendorInterface = USBInterfaceSummary(number: 0, interfaceClass: 0xFF, subClass: 0, interfaceProtocol: 0xFF, endpoints: 2)

    static func report(productID: Int, name: String, attached: Bool, config: [UInt8]?) -> DiagnosticReport {
        DiagnosticReport(appVersion: "0.1.0 (1)", macOSVersion: "Version 27.2.1 (Build 26B131)", macModel: "Mac16,5",
                         driverStatus: "installed and enabled",
                         device: .init(name: name, manufacturer: "YAMAHA Corporation", productID: productID,
                                       deviceVersion: 0x0100, interfaces: [vendorInterface], driverAttached: attached),
                         configurationDescriptor: config)
    }

    @Test("DGX-205, working: matches the golden report")
    func dgx205() throws {
        let golden = try repoFile("Tests/Fixtures/reports/dgx205.txt")
        let actual = Self.report(productID: 0x1031, name: "DGX-205", attached: true, config: Self.dgx205Config).text + "\n"
        #expect(actual == golden)
    }

    @Test("untested keyboard missing its MIDI descriptors: matches the golden report")
    func untestedNeedsQuirk() throws {
        let config = hexBytes("09 02 20 00 01 01 00 c0 00 09 04 00 00 02 ff 00 ff 00 07 05 01 02 40 00 01 07 05 82 02 40 00 01")
        let golden = try repoFile("Tests/Fixtures/reports/untested-needs-quirk.txt")
        let actual = Self.report(productID: 0x1040, name: "YAMAHA PSR-EXAMPLE", attached: false, config: config).text + "\n"
        #expect(actual == golden)
    }

    @Test func noDescriptor() {
        let text = Self.report(productID: 0x1031, name: "DGX-205", attached: true, config: nil).text
        #expect(text.hasSuffix("Configuration descriptor: unavailable"))
        #expect(!text.contains("Decoded:"))
    }

    @Test("contains nothing personal")
    func privacy() {
        let text = Self.report(productID: 0x1031, name: "DGX-205", attached: true, config: Self.dgx205Config).text
        for word in ["Serial", "serial", "User", "Host", "Computer name", NSUserName()] {
            #expect(!text.contains(word))
        }
    }

    @Test func assessments() {
        var r = Self.report(productID: 0x1031, name: "DGX-205", attached: false, config: nil)
        #expect(r.assessment.hasPrefix("Yamaha vendor-specific interface"))
        r.device.interfaces = [USBInterfaceSummary(number: 1, interfaceClass: 1, subClass: 3, interfaceProtocol: 0, endpoints: 2)]
        #expect(r.assessment.hasPrefix("standard USB-MIDI"))
        r.device.interfaces = []
        #expect(r.assessment == "no MIDI interface found")
    }
}

@Suite("Diagnostic report: decoding invalid descriptors")
struct DiagnosticDecodeInvalidTests {
    @Test func emptyDescriptor() {
        #expect(DiagnosticReport.decode([]) == ["  No interface matches the driver (vendor-specific 0xFF/0x00/0xFF)."])
    }

    @Test func malformedDescriptorIsReported() {
        let lines = DiagnosticReport.decode(hexBytes("09 02 20 00 01 01 00 c0 00 09 04 00 00 02 ff 00 ff 00 ff 05"))
        #expect(lines.contains("  Malformed descriptor: a length runs past the end of the data."))
        #expect(lines.last == "  Driver would claim interface 0: no (the descriptor is malformed)")
    }

    @Test func standardMIDIIsNotOffered() {
        let lines = DiagnosticReport.decode(hexBytes("09 02 12 00 01 01 00 80 32 09 04 00 00 02 01 03 00 00"))
        #expect(lines.first == "  Interface 0 (alt 0): standard USB-MIDI 0x01/0x03/0x00, MIDIStreaming header: no")
        #expect(lines.last == "  No interface matches the driver (vendor-specific 0xFF/0x00/0xFF).")
    }

    @Test func vendorInterfaceWithoutInEndpoint() {
        let lines = DiagnosticReport.decode(hexBytes("09 02 19 00 01 01 00 c0 00 09 04 00 00 01 ff 00 ff 00 07 05 01 02 40 00 01"))
        #expect(lines.last == "  Driver would claim interface 0: no (no MIDIStreaming header and no usable IN endpoint)")
    }
}
