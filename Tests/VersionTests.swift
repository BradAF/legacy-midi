// VersionTests.swift
// Tests for the update check's version comparison (App/Sources/Version.swift).
//
// SPDX-License-Identifier: MIT

import Foundation

@main
enum VersionTests {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        if !ok {
            print("FAIL: \(what)")
            failures += 1
        }
    }

    static func main() {
        check(Version.isNewer("0.2.0", than: "0.1.0"), "a newer minor version")
        check(Version.isNewer("v0.10.0", than: "0.9.9"), "numbers, not text, and a leading v")
        check(Version.isNewer("1.0", than: "0.9.9"), "missing parts count as 0")
        check(!Version.isNewer("0.1.0", than: "0.1.0"), "the same version")
        check(!Version.isNewer("0.1", than: "0.1.0"), "the same version, written shorter")
        check(!Version.isNewer("0.1.0", than: "0.2.0"), "an older version")
        check(Version.isNewer("1.0.0", than: "1.0.0-beta.2"), "a release follows its pre-release")
        check(!Version.isNewer("1.0.0-beta.2", than: "1.0.0"), "a pre-release before its release")
        check(!Version.isNewer("latest", than: "0.1.0"), "not a version")
        check(!Version.isNewer("1..2", than: "0.1.0"), "an empty part")
        check(Version.clean(" v1.2.3 ") == "1.2.3", "clean drops the v")

        if failures == 0 {
            print("All version tests passed.")
        } else {
            print("\(failures) version test(s) failed.")
            exit(1)
        }
    }
}
