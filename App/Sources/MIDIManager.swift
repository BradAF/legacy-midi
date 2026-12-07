// MIDIManager.swift
// CoreMIDI access: endpoint lists, the monitor, the test note, and routes. Routes are CoreMIDI
// thru connections owned by MIDIServer, so they keep working after the app quits.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreMIDI
import Foundation
import LegacyMIDICore
import Observation

@MainActor
@Observable
final class MIDIManager {
    struct Endpoint: Identifiable, Hashable {
        let id: MIDIUniqueID
        let name: String
        let ref: MIDIEndpointRef
        let isOffline: Bool
    }

    struct Route: Identifiable, Hashable {
        let id: MIDIThruConnectionRef
        let sourceName: String
        let destinationName: String
    }

    struct MonitorLine: Identifiable {
        let id = UUID()
        let time: Date
        let text: String
    }

    private(set) var sources: [Endpoint] = []
    private(set) var destinations: [Endpoint] = []
    private(set) var routes: [Route] = []
    private(set) var monitorLines: [MonitorLine] = []
    var showClockAndSensing = false
    private(set) var lastError: String?

    var monitoredSourceID: MIDIUniqueID? {
        didSet { reconnectMonitor() }
    }

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var connectedSource: MIDIEndpointRef = 0
    private static let emptyData = Data() as CFData
    private let routeOwnerID = (Bundle.main.bundleIdentifier ?? "legacymidi") + ".routes"

    init() {
        connect()
    }

    /// Connects to MIDIServer, retrying every two seconds while it is unavailable (for example
    /// while it restarts).
    private func connect() {
        var status = MIDIClientCreateWithBlock("Legacy MIDI" as CFString, &client, Self.makeNotifyBlock(self))
        if status == noErr {
            status = MIDIInputPortCreateWithProtocol(client, "Monitor" as CFString, ._1_0, &inputPort,
                                                     Self.makeReceiveBlock(self))
        }
        if status == noErr {
            status = MIDIOutputPortCreate(client, "Test Output" as CFString, &outputPort)
        }
        guard status == noErr else {
            if client != 0 { MIDIClientDispose(client); client = 0 }
            inputPort = 0
            outputPort = 0
            lastError = "Waiting for macOS's MIDI service (error \(status)). Retrying…"
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                self.connect()
            }
            return
        }
        lastError = nil
        reload()
    }

    // CoreMIDI calls these blocks on its own threads. They are created in nonisolated functions so
    // Swift doesn't infer main-actor isolation (which traps off the main thread); they hop to the
    // main actor before touching state.
    nonisolated private static func makeNotifyBlock(_ owner: MIDIManager) -> MIDINotifyBlock {
        { [weak owner] _ in
            Task { @MainActor in owner?.reload() }
        }
    }

    nonisolated private static func makeReceiveBlock(_ owner: MIDIManager) -> MIDIReceiveBlock {
        { [weak owner] list, _ in
            let lines = describe(list)
            guard !lines.isEmpty else { return }
            Task { @MainActor in owner?.append(lines) }
        }
    }

    // MARK: - Endpoints

    func reload() {
        sources = (0..<MIDIGetNumberOfSources()).compactMap { Self.endpoint(MIDIGetSource($0)) }
        destinations = (0..<MIDIGetNumberOfDestinations()).compactMap { Self.endpoint(MIDIGetDestination($0)) }
        if monitoredSourceID == nil || !sources.contains(where: { $0.id == monitoredSourceID }) {
            monitoredSourceID = sources.first(where: { Self.looksLikeYamaha($0.name) })?.id ?? sources.first?.id
        } else {
            reconnectMonitor()
        }
        loadRoutes()
    }

    static func looksLikeYamaha(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.contains("yamaha") || n.contains("dgx")
    }

    private static func endpoint(_ ref: MIDIEndpointRef) -> Endpoint? {
        guard ref != 0 else { return nil }
        var uid: MIDIUniqueID = 0
        MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &uid)
        var offline: Int32 = 0
        MIDIObjectGetIntegerProperty(ref, kMIDIPropertyOffline, &offline)
        var name: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(ref, kMIDIPropertyDisplayName, &name)
        return Endpoint(id: uid, name: (name?.takeRetainedValue() as String?) ?? "Unnamed", ref: ref, isOffline: offline != 0)
    }

    private func name(forUniqueID uid: MIDIUniqueID) -> String {
        (sources + destinations).first(where: { $0.id == uid })?.name ?? "Unavailable port"
    }

    // MARK: - Routing (thru connections)

    func addRoute(from source: Endpoint, to destination: Endpoint) {
        var params = MIDIThruConnectionParams()
        MIDIThruConnectionParamsInitialize(&params)
        params.numSources = 1
        params.sources.0 = MIDIThruConnectionEndpoint(endpointRef: source.ref, uniqueID: source.id)
        params.numDestinations = 1
        params.destinations.0 = MIDIThruConnectionEndpoint(endpointRef: destination.ref, uniqueID: destination.id)
        let data = withUnsafeBytes(of: &params) { Data($0) } as CFData

        var connection = MIDIThruConnectionRef()
        let status = MIDIThruConnectionCreate(routeOwnerID as CFString, data, &connection)
        lastError = status == noErr ? nil : "Could not create the route (\(status))."
        loadRoutes()
    }

    /// Removes every route this app created (used when uninstalling).
    func removeAllRoutes() {
        loadRoutes()
        for route in routes { MIDIThruConnectionDispose(route.id) }
        loadRoutes()
    }

    func removeRoute(_ route: Route) {
        MIDIThruConnectionDispose(route.id)
        loadRoutes()
    }

    private func loadRoutes() {
        var found = Unmanaged.passUnretained(Self.emptyData)  // non-optional out-pointer
        guard MIDIThruConnectionFind(routeOwnerID as CFString, &found) == noErr else {
            routes = []
            return
        }
        let data = found.takeRetainedValue() as Data
        let refs: [MIDIThruConnectionRef] = data.withUnsafeBytes { Array($0.bindMemory(to: MIDIThruConnectionRef.self)) }
        routes = refs.compactMap { ref in
            // The API wants a non-optional out-pointer; start it with a placeholder.
            var paramsData = Unmanaged.passUnretained(Self.emptyData)
            guard MIDIThruConnectionGetParams(ref, &paramsData) == noErr else { return nil }
            let raw = paramsData.takeRetainedValue() as Data
            guard
                  raw.count >= MemoryLayout<MIDIThruConnectionParams>.size else { return nil }
            let params = raw.withUnsafeBytes { $0.loadUnaligned(as: MIDIThruConnectionParams.self) }
            return Route(id: ref,
                         sourceName: name(forUniqueID: params.sources.0.uniqueID),
                         destinationName: name(forUniqueID: params.destinations.0.uniqueID))
        }
    }

    // MARK: - Monitor

    private func reconnectMonitor() {
        if connectedSource != 0 {
            MIDIPortDisconnectSource(inputPort, connectedSource)
            connectedSource = 0
        }
        guard let uid = monitoredSourceID, let source = sources.first(where: { $0.id == uid }) else { return }
        if MIDIPortConnectSource(inputPort, source.ref, nil) == noErr {
            connectedSource = source.ref
        }
    }

    func clearMonitor() { monitorLines.removeAll() }

    private func append(_ lines: [MIDIText.Line]) {
        let now = Date()
        for line in lines where showClockAndSensing || !line.isClockOrSensing {
            monitorLines.append(MonitorLine(time: now, text: line.text))
        }
        if monitorLines.count > 500 { monitorLines.removeFirst(monitorLines.count - 500) }
    }

    /// Runs on CoreMIDI's thread.
    nonisolated private static func describe(_ list: UnsafePointer<MIDIEventList>) -> [MIDIText.Line] {
        var words: [UInt32] = []
        for packet in list.unsafeSequence() {
            var p = packet.pointee
            let count = Int(p.wordCount)
            words += withUnsafeBytes(of: &p.words) { Array($0.bindMemory(to: UInt32.self).prefix(count)) }
        }
        return MIDIText.describe(words: words)
    }

    // MARK: - Test note

    func sendTestNote(to destination: Endpoint) {
        send([0x2090_3C64], to: destination)  // Note On, channel 1, middle C, velocity 100
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            self.send([0x2080_3C00], to: destination)  // Note Off
        }
    }

    private func send(_ words: [UInt32], to destination: Endpoint) {
        var list = MIDIEventList()
        var packet = MIDIEventListInit(&list, ._1_0)
        words.withUnsafeBufferPointer { buffer in
            packet = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, buffer.count, buffer.baseAddress!)
        }
        let status = MIDISendEventList(outputPort, destination.ref, &list)
        lastError = status == noErr ? nil : "Sending failed (\(status))."
    }
}
