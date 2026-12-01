// StuckDriver.swift
// Detects and clears a driver version that macOS is trying to retire but can't, because its
// process is still running ("terminating for upgrade via delegate" in `systemextensionsctl list`).
// While that state lasts, macOS refuses every install or removal with error 4, and normally
// only a restart clears it. Ending the leftover process clears it immediately.
// See docs/BUILD-JOURNAL.md sections 17 and 20.
//
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

enum StuckDriver {
    struct Finding {
        let stuckVersions: [String]     // build numbers macOS is still trying to remove
        let processIDs: [pid_t]         // running driver processes that belong to those versions
    }

    /// Returns nil when nothing is stuck. Needs no special rights.
    static func detect(driverIdentifier: String) -> Finding? {
        let versions = terminatingVersions(driverIdentifier: driverIdentifier)
        guard !versions.isEmpty else { return nil }
        let pids = driverProcesses(driverIdentifier: driverIdentifier)
            // A copy being removed may already have lost its Info.plist; treat that as stuck too.
            .filter { versions.contains($0.version) || $0.version.isEmpty }
            .map(\.pid)
        return Finding(stuckVersions: versions, processIDs: pids)
    }

    /// Ends the given driver processes. macOS shows its standard administrator password dialog.
    /// Returns an error message, or nil on success (or if the person cancelled: see `cancelled`).
    static func clear(_ pids: [pid_t]) async -> AdminShell.Outcome {
        guard !pids.isEmpty else { return .success }
        let list = pids.map(String.init).joined(separator: " ")
        let outcome = await AdminShell.run("/bin/kill -9 \(list) >/dev/null 2>&1; exit 0",
                                           prompt: "Legacy MIDI needs to stop an old copy of its driver that didn't shut down.")
        if case .success = outcome {
            // Give macOS a moment to notice the process is gone and finish the upgrade.
            try? await Task.sleep(for: .seconds(2))
        }
        return outcome
    }

    // MARK: - Helpers

    /// Parses `systemextensionsctl list`, e.g.
    /// "\t\tTEAMID\torg.x.Driver (0.1.0/334.9.22)\torg.x.Driver\t[terminating for upgrade via delegate]"
    private static func terminatingVersions(driverIdentifier: String) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/systemextensionsctl")
        process.arguments = ["list"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)

        var versions: [String] = []
        for line in text.split(separator: "\n")
        where line.contains("\t\(driverIdentifier) (") && line.contains("[terminating") {
            // "(0.1.0/334.9.22)" -> "334.9.22"
            if let open = line.range(of: "\(driverIdentifier) ("),
               let close = line[open.upperBound...].firstIndex(of: ")") {
                let inside = line[open.upperBound..<close]
                versions.append(String(inside.split(separator: "/").last ?? inside))
            }
        }
        return versions
    }

    /// Running processes whose executable is one of our installed driver copies, with the
    /// build number read from that copy's Info.plist.
    private static func driverProcesses(driverIdentifier: String) -> [(pid: pid_t, version: String)] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return [] }
        let marker = "/\(driverIdentifier).dext/"
        var result: [(pid_t, String)] = []
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(count) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let path = String(cString: buffer)
            guard path.hasPrefix("/Library/SystemExtensions/"), let range = path.range(of: marker) else { continue }
            let infoPlist = String(path[..<range.upperBound]) + "Info.plist"
            let version = (NSDictionary(contentsOfFile: infoPlist)?["CFBundleVersion"] as? String) ?? ""
            result.append((pid, version))
        }
        return result
    }
}

/// Runs a shell command as administrator through macOS's standard password dialog.
enum AdminShell {
    enum Outcome: Equatable {
        case success
        case cancelled
        case failed(String)
    }

    static func run(_ shell: String, prompt: String) async -> Outcome {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges with prompt \"\(prompt)\""
        return await Task.detached {
            var errorInfo: NSDictionary?
            _ = NSAppleScript(source: source)?.executeAndReturnError(&errorInfo)
            guard let errorInfo else { return Outcome.success }
            if (errorInfo[NSAppleScript.errorNumber] as? Int) == -128 { return .cancelled }  // user cancelled
            return .failed((errorInfo[NSAppleScript.errorMessage] as? String) ?? "The command failed.")
        }.value
    }
}
