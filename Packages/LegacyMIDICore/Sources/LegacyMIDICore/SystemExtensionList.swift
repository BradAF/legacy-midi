// SystemExtensionList.swift
// Parses `systemextensionsctl list` output. Used to detect a previous driver version that
// macOS is still retiring ("terminating for upgrade").
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct SystemExtensionEntry: Equatable, Sendable {
    public let enabled: Bool
    public let active: Bool
    public let teamID: String
    public let bundleID: String
    public let shortVersion: String
    public let bundleVersion: String
    public let state: String          // e.g. "activated enabled", without brackets

    public var isTerminating: Bool { state.hasPrefix("terminating") }
}

public enum SystemExtensionList {
    /// Parses every extension row. Rows look like (tab-separated):
    /// `*  *  TEAMID  org.x.Driver (0.1.0/334.9.22)  name  [activated enabled]`
    public static func parse(_ text: String) -> [SystemExtensionEntry] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            // The enabled/active columns are "*" or empty on real rows; this skips the heading row.
            guard fields.count >= 6,
                  ["*", ""].contains(fields[0]), ["*", ""].contains(fields[1]),
                  fields[5].hasPrefix("["), fields[5].hasSuffix("]"),
                  let open = fields[3].lastIndex(of: "("), fields[3].hasSuffix(")") else { return nil }
            let bundleID = fields[3][..<open].trimmingCharacters(in: .whitespaces)
            let versions = fields[3][fields[3].index(after: open)..<fields[3].index(before: fields[3].endIndex)]
            let parts = versions.split(separator: "/", maxSplits: 1).map(String.init)
            return SystemExtensionEntry(enabled: fields[0] == "*",
                                        active: fields[1] == "*",
                                        teamID: fields[2],
                                        bundleID: bundleID,
                                        shortVersion: parts.first ?? "",
                                        bundleVersion: parts.count > 1 ? parts[1] : (parts.first ?? ""),
                                        state: String(fields[5].dropFirst().dropLast()))
        }
    }

    /// Build numbers of `bundleID` that macOS is still terminating.
    public static func terminatingVersions(of bundleID: String, in text: String) -> [String] {
        parse(text).filter { $0.bundleID == bundleID && $0.isTerminating }.map(\.bundleVersion)
    }

    /// Driver processes that belong to a terminating version. A process whose version
    /// couldn't be read (its files already removed) also counts, since only a version being
    /// removed loses its files while still running.
    public static func stuckProcessIDs(processes: [(pid: Int32, version: String?)],
                                       terminatingVersions: [String]) -> [Int32] {
        guard !terminatingVersions.isEmpty else { return [] }
        return processes.filter { p in
            guard let version = p.version, !version.isEmpty else { return true }
            return terminatingVersions.contains(version)
        }.map(\.pid)
    }
}
