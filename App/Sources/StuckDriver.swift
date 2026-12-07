// StuckDriver.swift
// Detects a previous driver version that macOS is retiring ("terminating for upgrade") while
// its process still runs. That's normal while the keyboard is connected (macOS waits for the
// device to go away), but if the process never exits, every install or removal fails with
// error 4 until it's ended. Ending the leftover process clears it without a restart.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import LegacyMIDICore

enum StuckDriver {
    struct Finding {
        let stuckVersions: [String]     // build numbers macOS is still trying to remove
        let processIDs: [pid_t]         // running driver processes that belong to those versions
    }

    /// Returns nil when nothing is stuck. Needs no special rights.
    static func detect(driverIdentifier: String) -> Finding? {
        let versions = SystemExtensionList.terminatingVersions(of: driverIdentifier, in: systemExtensionsList())
        guard !versions.isEmpty else { return nil }
        let pids = SystemExtensionList.stuckProcessIDs(processes: driverProcesses(driverIdentifier: driverIdentifier),
                                                       terminatingVersions: versions)
        return Finding(stuckVersions: versions, processIDs: pids)
    }

    /// Ends the given driver processes. macOS shows its administrator password dialog.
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

    private static func systemExtensionsList() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/systemextensionsctl")
        process.arguments = ["list"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Running processes whose executable is an installed copy of the driver, with the build
    /// number from that copy's Info.plist (nil if it can no longer be read).
    private static func driverProcesses(driverIdentifier: String) -> [(pid: Int32, version: String?)] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return [] }
        let marker = "/\(driverIdentifier).dext/"
        var result: [(pid: Int32, version: String?)] = []
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(count) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard path.hasPrefix("/Library/SystemExtensions/"), let range = path.range(of: marker) else { continue }
            let infoPlist = String(path[..<range.upperBound]) + "Info.plist"
            result.append((pid, NSDictionary(contentsOfFile: infoPlist)?["CFBundleVersion"] as? String))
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
