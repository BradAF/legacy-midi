// Tests for the update check's version comparison and release parsing.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import LegacyMIDICore

@Suite("Updates")
struct UpdatesTests {
    @Test("versions compare as numbers, pre-releases first")
    func versions() {
        #expect(Updates.isNewer("0.2.0", than: "0.1.0"))
        #expect(Updates.isNewer("v0.10.0", than: "0.9.9"), "numbers, not text, and a leading v")
        #expect(Updates.isNewer("1.0", than: "0.9.9"), "missing parts count as 0")
        #expect(!Updates.isNewer("0.1.0", than: "0.1.0"))
        #expect(!Updates.isNewer("0.1", than: "0.1.0"))
        #expect(!Updates.isNewer("0.1.0", than: "0.2.0"))
        #expect(Updates.isNewer("1.0.0", than: "1.0.0-beta.2"), "a release follows its pre-release")
        #expect(!Updates.isNewer("1.0.0-beta.2", than: "1.0.0"))
        #expect(!Updates.isNewer("latest", than: "0.1.0"))
        #expect(!Updates.isNewer("1..2", than: "0.1.0"))
    }

    @Test("reads GitHub's answer")
    func release() throws {
        let gh = #"{"tag_name": "v0.3.1", "html_url": "https://github.com/BradAF/legacy-midi/releases/tag/v0.3.1", "body": "Fixes.", "draft": false}"#
        let r = try Updates.parseRelease(Data(gh.utf8))
        #expect(r.version == "0.3.1")
        #expect(r.page.absoluteString == "https://github.com/BradAF/legacy-midi/releases/tag/v0.3.1")
        #expect(r.notes == "Fixes.")
        let bare = try Updates.parseRelease(Data(#"{"tag_name": "1.0"}"#.utf8))
        #expect(bare.page == Updates.releasesPage)
        #expect(throws: Updates.ReadError.noVersion) { try Updates.parseRelease(Data("<html>".utf8)) }
        #expect(throws: Updates.ReadError.noVersion) { try Updates.parseRelease(Data(#"{"message": "Not Found"}"#.utf8)) }
        #expect(throws: Updates.ReadError.noVersion) { try Updates.parseRelease(Data(#"{"tag_name": "latest"}"#.utf8)) }
    }

    @Test("asks this project's repository")
    func address() {
        #expect(Updates.latestURL.absoluteString == "https://api.github.com/repos/BradAF/legacy-midi/releases/latest")
    }
}
