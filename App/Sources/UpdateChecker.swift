// UpdateChecker.swift
// Looks for a newer release: asks GitHub for this project's latest published release and
// compares its version with this app's. Nothing else is sent. GitHub's "latest release" skips
// drafts and pre-releases, so people are only told about published versions.
//
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class UpdateChecker {
    /// Where releases are published.
    nonisolated static let latestURL = URL(string: "https://api.github.com/repos/BradAF/legacy-midi/releases/latest")!
    /// The releases page, for when a release doesn't give its own.
    nonisolated static let releasesPage = URL(string: "https://github.com/BradAF/legacy-midi/releases")!

    struct Release: Equatable {
        var version: String
        var page: URL
        var notes: String?
    }

    /// This app's version.
    let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    /// The newer release found, until dismissed.
    private(set) var available: Release?
    /// What the last check found, in words, for the Setup tab.
    private(set) var result: String?
    private(set) var isChecking = false
    /// Whether the banner was closed for this release.
    var dismissed = false

    private static let startupKey = "checkForUpdatesOnStartup"

    /// Look when the app starts (on unless turned off).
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

    /// The check at startup: quiet when it can't reach GitHub or there are no releases yet.
    func checkOnStartup() async {
        if checksOnStartup { await check(quiet: true) }
    }

    /// Asks for the latest release. `quiet` leaves out errors (for the startup check).
    func check(quiet: Bool = false) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let release = try await Self.fetchLatest()
            if Version.isNewer(release.version, than: current) {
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
        NSWorkspace.shared.open(available?.page ?? Self.releasesPage)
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

    nonisolated private static func fetchLatest() async throws -> Release {
        var request = URLRequest(url: latestURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        request.setValue("LegacyMIDI/\(version)", forHTTPHeaderField: "User-Agent")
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
        return try parse(data)
    }

    /// Reads a release from GitHub's answer (`tag_name`, `html_url`, `body`).
    nonisolated static func parse(_ data: Data) throws -> Release {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              Version.parse(tag) != nil
        else { throw CheckError.unreadable }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage
        let notes = (json["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Release(version: Version.clean(tag), page: page, notes: notes)
    }
}
