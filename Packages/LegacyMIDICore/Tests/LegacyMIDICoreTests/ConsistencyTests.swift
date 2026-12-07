// Checks that facts repeated across the project agree, and guards against mistakes that were
// hard to diagnose when they happened (each test says what goes wrong if it fails).
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import LegacyMIDICore

@Suite("Project consistency")
struct ConsistencyTests {
    func plist(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: repoRoot.appending(path: path))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("tested models: app list equals Shared/YamahaModels.h")
    func testedModels() throws {
        let header = try repoFile("Shared/YamahaModels.h")
        let start = try #require(header.range(of: "kTestedModels[] = {"))
        let end = try #require(header[start.upperBound...].range(of: "};"))
        var fromHeader: [Int: String] = [:]
        for m in header[start.upperBound..<end.lowerBound].matches(of: /\{\s*0x([0-9A-Fa-f]{4})\s*,\s*"([^"]+)"\s*\}/) {
            fromHeader[Int(m.1, radix: 16)!] = String(m.2)
        }
        #expect(!fromHeader.isEmpty)
        #expect(fromHeader == YamahaModels.tested)
    }

    @Test("driver matching rule equals what the app treats as 'needs this driver'")
    func matchingRule() throws {
        let personalities = try #require(try plist("Driver/Info.plist")["IOKitPersonalities"] as? [String: [String: Any]])
        #expect(personalities.count == 1)
        let p = try #require(personalities.values.first)
        #expect(p["IOProviderClass"] as? String == "IOUSBHostInterface")
        #expect(p["idVendor"] as? Int == YamahaModels.vendorID)
        let summary = USBInterfaceSummary(number: 0, interfaceClass: 0xFF,
                                          subClass: try #require(p["bInterfaceSubClass"] as? Int),
                                          interfaceProtocol: try #require(p["bInterfaceProtocol"] as? Int),
                                          endpoints: 2)
        #expect(summary.isYamahaVendorMIDIStyle)
        // A product list here would silently stop untested keyboards from working.
        #expect(p["idProduct"] == nil && p["idProductArray"] == nil)
        // Without these, MIDIServer can't connect to the driver.
        let userClient = try #require(p["IOUserMIDIDriverUserClientProperties"] as? [String: String])
        #expect(userClient["IOUserClass"] == "IOUserMIDIDriverUserClient")
    }

    @Test("release entitlement is limited to Yamaha's vendor ID")
    func releaseEntitlements() throws {
        let e = try plist("Driver/Driver.entitlements")
        let usb = try #require(e["com.apple.developer.driverkit.transport.usb"] as? [[String: Any]])
        #expect(usb.count == 1 && usb[0]["idVendor"] as? Int == YamahaModels.vendorID)
        #expect(e["com.apple.developer.driverkit"] as? Bool == true)
        #expect(e["com.apple.developer.driverkit.family.midi"] as? Bool == true)
    }

    @Test("development entitlement uses the wildcard the development profile grants")
    func developmentEntitlements() throws {
        // A specific vendor ID here makes macOS refuse the driver with "Unsatisfied entitlements".
        let e = try plist("Driver/Driver-Development.entitlements")
        let usb = try #require(e["com.apple.developer.driverkit.transport.usb"] as? [[String: Any]])
        #expect(usb.count == 1 && usb[0]["idVendor"] as? String == "*")
    }

    @Test("driver bundle is named after its bundle identifier")
    func dextNaming() throws {
        // macOS looks for <bundle ID>.dext inside the app; any other name fails with error 4.
        let project = try repoFile("project.yml")
        let driver = try #require(project.range(of: "LegacyMIDIDriver:"))
        #expect(project[driver.upperBound...].contains("PRODUCT_NAME: $(PRODUCT_BUNDLE_IDENTIFIER)"))
        #expect(project.contains("subpath: Contents/Library/SystemExtensions"))
    }

    @Test("every source file carries the project license")
    func licenseHeaders() throws {
        let fm = FileManager.default
        var missing: [String] = []
        for dir in ["App/Sources", "Driver", "Shared", "Packages/LegacyMIDICore/Sources", "Packages/LegacyMIDICore/Tests",
                    "Tests/Unit", "Tests/Integration", "Tests/Fuzz", "Tests/Hardware", "tools"] {
            let base = repoRoot.appending(path: dir)
            let enumerator = try #require(fm.enumerator(atPath: base.path), "missing directory \(dir)")
            for case let path as String in enumerator
            where [".swift", ".cpp", ".c", ".h", ".iig"].contains(where: path.hasSuffix) {
                let text = try String(contentsOf: base.appending(path: path), encoding: .utf8)
                if !text.contains("SPDX-License-Identifier: GPL-3.0-or-later") { missing.append("\(dir)/\(path)") }
            }
        }
        #expect(missing.isEmpty, "missing license header: \(missing)")
        #expect(try repoFile("LICENSE").contains("GNU GENERAL PUBLIC LICENSE\n                       Version 3, 29 June 2007"))
    }
}
