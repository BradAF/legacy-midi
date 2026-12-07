// Version.swift
// Comparing version numbers like "1.2.3" and "1.2.3-beta.1", for the update check. Kept apart
// from the app so the tests can build it on its own (Tests/Makefile).
//
// SPDX-License-Identifier: MIT

enum Version {
    /// "v1.2" or "1.2.3-beta.1" as numbers (at least three) and whether it's a pre-release;
    /// nil if it isn't a version number.
    static func parse(_ text: String) -> (numbers: [Int], preRelease: Bool)? {
        var v = Substring(text.trimmingCharacters(in: .whitespaces))
        if v.first == "v" || v.first == "V" { v = v.dropFirst() }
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
    static func isNewer(_ latest: String, than current: String) -> Bool {
        guard let a = parse(latest), let b = parse(current) else { return false }
        let n = max(a.numbers.count, b.numbers.count)
        for i in 0..<n {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x > y }
        }
        return b.preRelease && !a.preRelease
    }

    /// The version without a leading "v".
    static func clean(_ text: String) -> String {
        var v = Substring(text.trimmingCharacters(in: .whitespaces))
        if v.first == "v" || v.first == "V" { v = v.dropFirst() }
        return String(v)
    }
}
