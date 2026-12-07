// DriverManager.swift
// Installs, removes and reports the state of the driver extension using Apple's
// SystemExtensions framework. macOS only lets an app activate a driver that is bundled
// inside it (Contents/Library/SystemExtensions), and only while the app is in /Applications.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import Observation
import SystemExtensions

@MainActor
@Observable
final class DriverManager: NSObject {
    enum State: Equatable {
        case checking
        case notInstalled
        case working(String)
        case needsApproval
        case enabled
        /// The new version is installed, but macOS keeps the previous version running until the
        /// keyboard it's serving goes away. Turning the keyboard off and on completes the switch.
        case updateWaitingForReconnect
        case needsRestart
        case failed(String)
    }

    private(set) var state: State = .checking
    let driverIdentifier: String = (Bundle.main.bundleIdentifier ?? "app") + ".Driver"

    private enum Kind { case activate, deactivate, properties }
    private var pending: [ObjectIdentifier: Kind] = [:]
    /// Set after we've cleared a stuck driver and retried once, so a persistent failure
    /// is reported rather than retried forever.
    private var retriedAfterClearing = false
    /// True while "Uninstall Legacy MIDI" is running: once the driver is gone, the app
    /// moves itself to the Trash.
    private(set) var isUninstallingApp = false

    var isInApplicationsFolder: Bool {
        Bundle.main.bundleURL.path.hasPrefix("/Applications/")
    }

    func refresh() {
        submit(.propertiesRequest(forExtensionWithIdentifier: driverIdentifier, queue: .main), as: .properties)
    }

    func install() {
        retriedAfterClearing = false
        Task { await clearStuckDriverIfNeeded(then: .activate) }
    }

    func uninstall() {
        retriedAfterClearing = false
        Task { await clearStuckDriverIfNeeded(then: .deactivate) }
    }

    /// Removes everything Legacy MIDI added to this Mac: routes, the driver, settings and
    /// the app itself.
    func uninstallEverything(midi: MIDIManager) {
        isUninstallingApp = true
        midi.removeAllRoutes()
        uninstall()
    }

    private func finishAppUninstall() {
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        let savedState = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Saved Application State/\(Bundle.main.bundleIdentifier ?? "").savedState")
        try? FileManager.default.removeItem(at: savedState)
        // The completion handler runs on a background queue; quitting must happen on the main actor.
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }

    private func perform(_ kind: Kind) {
        switch kind {
        case .activate:
            state = .working("Installing driver…")
            submit(.activationRequest(forExtensionWithIdentifier: driverIdentifier, queue: .main), as: .activate)
        case .deactivate:
            state = .working("Removing driver…")
            submit(.deactivationRequest(forExtensionWithIdentifier: driverIdentifier, queue: .main), as: .deactivate)
        case .properties:
            refresh()
        }
    }

    /// If an older driver version is stuck shutting down, macOS rejects every install or
    /// removal until it's gone. End its process first (password prompt), then carry on.
    private func clearStuckDriverIfNeeded(then kind: Kind) async {
        let id = driverIdentifier
        let finding = await Task.detached { StuckDriver.detect(driverIdentifier: id) }.value
        if let finding, !finding.processIDs.isEmpty {
            state = .working("Stopping an old copy of the driver that didn't shut down…")
            switch await StuckDriver.clear(finding.processIDs) {
            case .success:
                break
            case .cancelled:
                state = .failed("An old copy of the driver is still running, so macOS won't change anything until it's stopped. Click again and enter your password, or restart your Mac.")
                return
            case .failed(let message):
                state = .failed("Couldn't stop the old driver (\(message)). Restarting your Mac will clear it.")
                return
            }
        }
        perform(kind)
    }

    private func submit(_ request: OSSystemExtensionRequest, as kind: Kind) {
        request.delegate = self
        pending[ObjectIdentifier(request)] = kind
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    fileprivate func finished(_ request: ObjectIdentifier, result: OSSystemExtensionRequest.Result) {
        let kind = pending.removeValue(forKey: request)
        if result == .willCompleteAfterReboot {
            state = .needsRestart
        } else if kind == .deactivate {
            state = .notInstalled
            if isUninstallingApp { finishAppUninstall() }
        } else {
            state = .enabled
            checkForWaitingUpdate()
        }
    }

    /// macOS doesn't stop a driver that's in use, so after an update the previous version keeps
    /// serving the keyboard until it's turned off. Say so instead of showing a plain "enabled".
    private func checkForWaitingUpdate() {
        let id = driverIdentifier
        Task {
            // Poll every few seconds until the old version has gone, then show "enabled".
            while state == .enabled || state == .updateWaitingForReconnect {
                let finding = await Task.detached { StuckDriver.detect(driverIdentifier: id) }.value
                let waiting = !(finding?.processIDs.isEmpty ?? true)
                if waiting {
                    state = .updateWaitingForReconnect
                } else {
                    if state == .updateWaitingForReconnect { state = .enabled }
                    return
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    fileprivate func failed(_ request: ObjectIdentifier, error: Error) {
        let kind = pending.removeValue(forKey: request)
        let nsError = error as NSError
        // "Not found" is the normal answer to a status check before the driver is installed.
        // For an install or removal it's a real failure and must be shown, not hidden.
        if kind == .properties {
            state = .notInstalled
            return
        }
        // Error 4 almost always means an old version is stuck. Clear it and retry once.
        if let kind, nsError.domain == OSSystemExtensionErrorDomain,
           nsError.code == OSSystemExtensionError.Code.extensionNotFound.rawValue,
           !retriedAfterClearing {
            retriedAfterClearing = true
            Task { await clearStuckDriverIfNeeded(then: kind) }
            return
        }
        // Removing a driver that isn't installed: nothing left to remove, so carry on.
        if kind == .deactivate, isUninstallingApp,
           nsError.code == OSSystemExtensionError.Code.extensionNotFound.rawValue {
            state = .notInstalled
            finishAppUninstall()
            return
        }
        isUninstallingApp = false
        state = .failed(Self.explain(nsError))
    }

    fileprivate func found(_ request: ObjectIdentifier, enabled: Bool, awaitingApproval: Bool) {
        pending.removeValue(forKey: request)
        if enabled {
            state = .enabled
            checkForWaitingUpdate()
        } else if awaitingApproval {
            state = .needsApproval
        } else {
            state = .notInstalled
        }
    }

    private static func explain(_ error: NSError) -> String {
        guard error.domain == OSSystemExtensionErrorDomain,
              let code = OSSystemExtensionError.Code(rawValue: error.code) else {
            return error.localizedDescription
        }
        switch code {
        case .unsupportedParentBundleLocation:
            return "Move this app to the Applications folder, then try again."
        case .codeSignatureInvalid, .validationFailed:
            return "macOS rejected the driver's signature or permissions (\(error.localizedDescription))."
        case .requestCanceled, .authorizationRequired:
            return "The request was cancelled or not approved."
        case .extensionNotFound:
            return "macOS is still finishing the removal of a previous driver version. Turn the keyboard off and try again; if it keeps happening, restart your Mac. (error \(error.code))"
        default:
            return "\(error.localizedDescription) (error \(error.code))"
        }
    }
}

// Every request is submitted with `queue: .main`, so these callbacks always arrive on the main thread.
extension DriverManager: OSSystemExtensionRequestDelegate {
    nonisolated func request(_ request: OSSystemExtensionRequest,
                             actionForReplacingExtension existing: OSSystemExtensionProperties,
                             withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace  // always upgrade to the copy inside this app
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        MainActor.assumeIsolated { self.state = .needsApproval }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest,
                             didFinishWithResult result: OSSystemExtensionRequest.Result) {
        let id = ObjectIdentifier(request)
        MainActor.assumeIsolated { self.finished(id, result: result) }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let id = ObjectIdentifier(request)
        MainActor.assumeIsolated { self.failed(id, error: error) }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest,
                             foundProperties properties: [OSSystemExtensionProperties]) {
        let id = ObjectIdentifier(request)
        let current = properties.filter { !$0.isUninstalling }
        let enabled = current.contains { $0.isEnabled }
        let awaiting = current.contains { $0.isAwaitingUserApproval }
        MainActor.assumeIsolated { self.found(id, enabled: enabled, awaitingApproval: awaiting) }
    }
}
