// OldYamahaDriver.swift
// Detects and removes Yamaha's discontinued "USB-MIDI Driver" (and its Intel-only
// "USB-MIDI Patch" settings panel). Both drivers claim the same keyboards, so leaving the old
// one installed causes confusing conflicts.
//
// The file list comes from the receipts Yamaha's installer left behind
// (`pkgutil --files jp.co.yamaha.USBMIDIDriver` / `jp.co.yamaha.USBMIDIPatch`);
// see docs/BUILD-JOURNAL.md section 1. Nothing else is touched.
//
// SPDX-License-Identifier: MIT

import Foundation
import Observation

@MainActor
@Observable
final class OldYamahaDriver {
    static let paths = [
        "/Library/Audio/MIDI Drivers/YAMAHA-USBMIDIDriver.plugin",
        "/Library/PreferencePanes/YAMAHA-USBMIDIPatch.prefPane",
    ]
    static let packageReceipts = ["jp.co.yamaha.USBMIDIDriver", "jp.co.yamaha.USBMIDIPatch"]

    private(set) var installedPaths: [String] = []
    private(set) var isRemoving = false
    private(set) var lastError: String?

    var isInstalled: Bool { !installedPaths.isEmpty }

    init() { refresh() }

    func refresh() {
        installedPaths = Self.paths.filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// Removes the old driver with administrator rights. macOS shows its standard password dialog.
    func remove() {
        guard isInstalled, !isRemoving else { return }
        isRemoving = true
        lastError = nil

        let quoted = Self.paths.map { "'\($0)'" }.joined(separator: " ")
        let forget = Self.packageReceipts.map { "/usr/sbin/pkgutil --forget \($0) >/dev/null 2>&1" }.joined(separator: "; ")
        // MIDIServer may have the old plug-in loaded; it restarts automatically when next needed.
        let shell = "/bin/rm -rf \(quoted); \(forget); /usr/bin/killall MIDIServer >/dev/null 2>&1; exit 0"
        let source = "do shell script \"\(shell)\" with administrator privileges " +
                     "with prompt \"Legacy MIDI wants to remove Yamaha's old USB-MIDI driver.\""

        Task.detached {
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: source)
            _ = script?.executeAndReturnError(&errorInfo)
            let message: String?
            if let errorInfo, (errorInfo[NSAppleScript.errorNumber] as? Int) != -128 {  // -128 = user cancelled
                message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Removal failed."
            } else {
                message = nil
            }
            await MainActor.run {
                self.isRemoving = false
                self.lastError = message
                self.refresh()
            }
        }
    }
}
