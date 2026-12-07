// Updates.swift
// The update check's logic: reading GitHub's "latest release" answer and comparing version
// numbers. The app does the asking (App/Sources/UpdateChecker.swift).
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum Updates {
    /// Where releases are published. GitHub's "latest release" skips drafts and pre-releases.
    public static let latestURL = URL(string: "https://api.github.com/repos/BradAF/legacy-midi/releases/latest")!
    /// The releases page, for when a release doesn't give its own.
    public static let releasesPage = URL(string: "https://github.com/BradAF/legacy-midi/releases")!

    public struct Release: Equatable, Sendable {
        /// "1.2.3", without a leading "v".
        public var version: String
        public var page: URL
        public var notes: String?
    }

    public enum ReadError: Error, Equatable {
        case noVersion
    }

    /// Reads a release from GitHub's answer (`tag_name`, `html_url`, `body`).
    public static func parseRelease(_ data: Data) throws -> Release {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              parseVersion(tag) != nil
        else { throw ReadError.noVersion }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage
        let notes = (json["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Release(version: clean(tag), page: page, notes: notes)
    }

    /// "v1.2" or "1.2.3-beta.1" as numbers (at least three) and whether it's a pre-release;
    /// nil if it isn't a version number.
    public static func parseVersion(_ text: String) -> (numbers: [Int], preRelease: Bool)? {
        let v = Substring(clean(text))
        let main = v.prefix { $0 != "-" && $0 != "+" }
        let rest = v.dropFirst(main.count)
        var numbers: [Int] = []
        for part in main.split(separator: ".", omittingEmptySubsequences: false) {
            guard let n = Int(part), n >= 0 else { return nil }
            numbers.append(n)
        }
        if numbers.isEmpty { return nil }
        while numbers.count < 3 { numbers.append(0) }
        return (numbers, rest.first == "-" && rest.count > 1)
    }

    /// Whether `latest` is newer than `current`. A pre-release comes before its release.
    public static func isNewer(_ latest: String, than current: String) -> Bool {
        guard let a = parseVersion(latest), let b = parseVersion(current) else { return false }
        for i in 0..<max(a.numbers.count, b.numbers.count) {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x > y }
        }
        return b.preRelease && !a.preRelease
    }

    /// The version without spaces or a leading "v".
    public static func clean(_ text: String) -> String {
        var v = Substring(text.trimmingCharacters(in: .whitespaces))
        if v.first == "v" || v.first == "V" { v = v.dropFirst() }
        return String(v)
    }
}
