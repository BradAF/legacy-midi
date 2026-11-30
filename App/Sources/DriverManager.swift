// DriverManager.swift
// Installs, removes and reports the state of the driver extension using Apple's
// SystemExtensions framework. macOS only lets an app activate a driver that is bundled
// inside it (Contents/Library/SystemExtensions), and only while the app is in /Applications.
//
// SPDX-License-Identifier: MIT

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
        case needsRestart
        case failed(String)
    }

    private(set) var state: State = .checking
    let driverIdentifier: String = (Bundle.main.bundleIdentifier ?? "app") + ".Driver"

    private enum Kind { case activate, deactivate, properties }
    private var pending: [ObjectIdentifier: Kind] = [:]

    var isInApplicationsFolder: Bool {
        Bundle.main.bundleURL.path.hasPrefix("/Applications/")
    }

    func refresh() {
        submit(.propertiesRequest(forExtensionWithIdentifier: driverIdentifier, queue: .main), as: .properties)
    }

    func install() {
        state = .working("Installing driver…")
        submit(.activationRequest(forExtensionWithIdentifier: driverIdentifier, queue: .main), as: .activate)
    }

    func uninstall() {
        state = .working("Removing driver…")
        submit(.deactivationRequest(forExtensionWithIdentifier: driverIdentifier, queue: .main), as: .deactivate)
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
        } else {
            state = .enabled
        }
    }

    fileprivate func failed(_ request: ObjectIdentifier, error: Error) {
        let kind = pending.removeValue(forKey: request)
        let nsError = error as NSError
        // "Not found" is the normal answer to a status check before the driver is installed.
        // For an install or removal it's a real failure and must be shown, not hidden.
        if kind == .properties {
            state = .notInstalled
        } else {
            state = .failed(Self.explain(nsError))
        }
    }

    fileprivate func found(_ request: ObjectIdentifier, enabled: Bool, awaitingApproval: Bool) {
        pending.removeValue(forKey: request)
        if enabled {
            state = .enabled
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
            return "macOS couldn't install the driver. This usually means a previous version is still being removed: unplug the keyboard, restart your Mac, then click Install Driver again. (error \(error.code))"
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
