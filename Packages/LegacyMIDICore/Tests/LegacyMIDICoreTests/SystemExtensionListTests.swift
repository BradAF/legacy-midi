// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

@Suite("systemextensionsctl parsing")
struct SystemExtensionListTests {
    let driver = "org.legacymidi.app.Driver"

    @Test func enabled() throws {
        let entries = SystemExtensionList.parse(try repoFile("Tests/Fixtures/systemextensionsctl/enabled.txt"))
        #expect(entries.count == 2)
        let ours = try #require(entries.first { $0.bundleID == driver })
        #expect(ours == SystemExtensionEntry(enabled: true, active: true, teamID: "ABCDE12345", bundleID: driver,
                                             shortVersion: "0.1.0", bundleVersion: "335.13.41",
                                             state: "activated enabled"))
        #expect(SystemExtensionList.terminatingVersions(of: driver, in: try repoFile("Tests/Fixtures/systemextensionsctl/enabled.txt")).isEmpty)
    }

    @Test func upgradeWaiting() throws {
        let text = try repoFile("Tests/Fixtures/systemextensionsctl/upgrade-waiting.txt")
        #expect(SystemExtensionList.terminatingVersions(of: driver, in: text) == ["334.9.22"])
        let old = try #require(SystemExtensionList.parse(text).first { $0.bundleVersion == "334.9.22" })
        #expect(!old.enabled && !old.active && old.isTerminating)
    }

    @Test func notInstalled() throws {
        let text = try repoFile("Tests/Fixtures/systemextensionsctl/not-installed.txt")
        #expect(SystemExtensionList.parse(text).allSatisfy { $0.bundleID != driver })
        #expect(SystemExtensionList.terminatingVersions(of: driver, in: text).isEmpty)
    }

    @Test("a different extension whose ID starts with ours is ignored")
    func similarIdentifier() throws {
        let text = try repoFile("Tests/Fixtures/systemextensionsctl/awaiting-approval.txt")
        #expect(SystemExtensionList.terminatingVersions(of: driver, in: text).isEmpty)
        #expect(SystemExtensionList.parse(text).first { $0.bundleID == driver }?.state == "activated waiting for user")
    }

    @Test func headersAndJunkAreSkipped() {
        #expect(SystemExtensionList.parse("3 extension(s)\n--- category\nenabled\tactive\tteamID\tbundleID (version)\tname\t[state]\n\ngarbage\n").isEmpty)
    }

    @Test("stuck processes: terminating version, or files already gone")
    func stuckProcesses() {
        let processes: [(pid: Int32, version: String?)] = [(10, "334.9.22"), (11, "335.13.41"), (12, nil), (13, "")]
        #expect(SystemExtensionList.stuckProcessIDs(processes: processes, terminatingVersions: ["334.9.22"]) == [10, 12, 13])
        #expect(SystemExtensionList.stuckProcessIDs(processes: processes, terminatingVersions: []).isEmpty)
    }
}

@Suite("systemextensionsctl parsing: invalid input")
struct SystemExtensionListInvalidTests {
    @Test(arguments: [
        "",
        "\n\n\n",
        "*\t*\tTEAM\torg.x.Driver (1/2)\tname",                       // no state column
        "*\t*\tTEAM\torg.x.Driver (1/2)\tname\tactivated enabled",   // state without brackets
        "*\t*\tTEAM\torg.x.Driver 1/2\tname\t[activated enabled]",   // version without parentheses
        "yes\tno\tTEAM\torg.x.Driver (1/2)\tname\t[activated enabled]", // not a row
        "*  *  TEAM  org.x.Driver (1/2)  name  [activated enabled]",  // spaces instead of tabs
    ])
    func rejectsMalformedRows(_ text: String) {
        #expect(SystemExtensionList.parse(text).isEmpty)
    }

    @Test func versionWithoutBuildNumberUsesTheShortVersion() throws {
        let entry = try #require(SystemExtensionList.parse("*\t*\tT\torg.x.Driver (1.0)\tn\t[activated enabled]").first)
        #expect(entry.shortVersion == "1.0" && entry.bundleVersion == "1.0")
    }

    @Test func bundleIDContainingParenthesesUsesTheLastPair() throws {
        let entry = try #require(SystemExtensionList.parse("*\t*\tT\torg.x (beta).Driver (1.0/7)\tn\t[activated enabled]").first)
        #expect(entry.bundleID == "org.x (beta).Driver" && entry.bundleVersion == "7")
    }

    @Test func extraColumnsAreTolerated() {
        #expect(SystemExtensionList.parse("*\t*\tT\torg.x.Driver (1/2)\tn\t[activated enabled]\textra").count == 1)
    }

    @Test func stuckProcessesNeedATerminatingVersion() {
        #expect(SystemExtensionList.stuckProcessIDs(processes: [(1, nil)], terminatingVersions: []).isEmpty)
        #expect(SystemExtensionList.stuckProcessIDs(processes: [], terminatingVersions: ["1"]).isEmpty)
    }
}
