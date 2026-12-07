// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Repository root, found from this file's location (Packages/LegacyMIDICore/Tests/LegacyMIDICoreTests).
let repoRoot: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

func repoFile(_ path: String) throws -> String {
    try String(contentsOf: repoRoot.appending(path: path), encoding: .utf8)
}

func fixtureNames(_ directory: String) -> [String] {
    let url = repoRoot.appending(path: "Tests/Fixtures/\(directory)")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    return names.filter { $0.hasSuffix(".txt") }.sorted()
}

/// Reads a `key: value` fixture (see Tests/Fixtures/README.md).
func readFixture(_ directory: String, _ name: String) throws -> [String: String] {
    var result: [String: String] = [:]
    for line in try repoFile("Tests/Fixtures/\(directory)/\(name)").split(separator: "\n") {
        guard !line.hasPrefix("#"), let colon = line.firstIndex(of: ":") else { continue }
        result[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    return result
}

func hexBytes(_ s: String) -> [UInt8] {
    s == "none" ? [] : s.split(separator: " ").compactMap { UInt8($0, radix: 16) }
}

func hexInt(_ s: String) -> Int {
    Int(s.hasPrefix("0x") ? String(s.dropFirst(2)) : s, radix: 16) ?? -1
}

/// Product IDs with kQuirkNoClassDescriptors in Shared/YamahaModels.h.
func productsWithNoClassDescriptorsQuirk() throws -> Set<Int> {
    let header = try repoFile("Shared/YamahaModels.h")
    guard let start = header.range(of: "kModelQuirks[] = {"),
          let end = header[start.upperBound...].range(of: "};") else { return [] }
    let block = header[start.upperBound..<end.lowerBound]
    let regex = /\{\s*0x([0-9A-Fa-f]{4})\s*,\s*([^}]*)\}/
    var result = Set<Int>()
    for match in block.matches(of: regex) where match.2.contains("kQuirkNoClassDescriptors") {
        result.insert(Int(match.1, radix: 16) ?? -1)
    }
    return result
}
