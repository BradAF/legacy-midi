// UpdateChecker.swift
// Looks for a newer release: asks GitHub for this project's latest published release and
// compares its version with this app's. Nothing else is sent. The parsing and comparison are
// in LegacyMIDICore (Updates.swift), where they are tested.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import LegacyMIDICore
import Observation

@MainActor
@Observable
final class UpdateChecker {
    /// This app's version.
    let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    /// The newer release found.
    private(set) var available: Updates.Release?
    /// What the last check found, in words, for the Setup tab.
    private(set) var result: String?
    private(set) var isChecking = false
    /// Whether the banner was closed (until the app opens again or a newer release appears).
    var dismissed = false

    private static let startupKey = "checkForUpdatesOnStartup"

    /// Look when the app opens (on unless turned off).
    var checksOnStartup: Bool {
        get {
            access(keyPath: \.checksOnStartup)
            return UserDefaults.standard.object(forKey: Self.startupKey) as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.checksOnStartup) {
                UserDefaults.standard.set(newValue, forKey: Self.startupKey)
            }
        }
    }

    /// The check when the app opens: quiet when it can't reach GitHub or there are no releases.
    func checkOnStartup() async {
        if checksOnStartup { await check(quiet: true) }
    }

    /// Asks for the latest release. `quiet` leaves out errors (for the startup check).
    func check(quiet: Bool = false) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let release = try await Self.fetchLatest(userAgent: "LegacyMIDI/\(current)")
            if Updates.isNewer(release.version, than: current) {
                if available != release { dismissed = false }
                available = release
                result = "Version \(release.version) is available (you have \(current))."
            } else {
                available = nil
                result = "You have the latest version (\(current))."
            }
        } catch {
            if !quiet { result = error.localizedDescription }
        }
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(available?.page ?? Updates.releasesPage)
    }

    enum CheckError: LocalizedError {
        case noReleases
        case unreachable(String)
        case unreadable

        var errorDescription: String? {
            switch self {
            case .noReleases: "No releases are published yet."
            case .unreachable(let why): "Couldn't reach GitHub to check for updates (\(why))."
            case .unreadable: "GitHub's answer didn't include a version number."
            }
        }
    }

    nonisolated private static func fetchLatest(userAgent: String) async throws -> Updates.Release {
        var request = URLRequest(url: Updates.latestURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CheckError.unreachable(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw CheckError.noReleases }
        guard status == 200 else { throw CheckError.unreachable("HTTP \(status)") }
        do {
            return try Updates.parseRelease(data)
        } catch {
            throw CheckError.unreadable
        }
    }
}
