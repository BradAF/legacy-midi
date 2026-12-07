#!/usr/bin/env swift
// End-to-end test with a real keyboard. Needs the driver installed and enabled (a development
// or release build) and a supported keyboard connected and switched on.
//
//   swift Tests/Hardware/hardware-test.swift                 # full test, asks you to play and power-cycle
//   swift Tests/Hardware/hardware-test.swift --automatic     # only the steps that need no one at the keyboard
//   ... --driver-id com.yourname.legacymidi.Driver           # if you build with your own bundle ID prefix
//
// Exit status is 0 only if every step passed. See Tests/Hardware/README.md.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreMIDI
import Foundation
import IOKit

let driverID: String = {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--driver-id"), i + 1 < args.count { return args[i + 1] }
    return "org.legacymidi.app.Driver"
}()
let driverClass = "YamahaLegacyMIDIDriver"
let yamahaVendorID = 0x0499
let automatic = CommandLine.arguments.contains("--automatic")
let started = Date()

var failures = 0
func step(_ name: String) { print("\n▶ \(name)") }
func pass(_ detail: String) { print("  ✔ \(detail)") }
func fail(_ detail: String) { print("  ✘ \(detail)"); failures += 1 }
func check(_ ok: Bool, _ detail: String) { ok ? pass(detail) : fail(detail) }
func skip(_ detail: String) { print("  – skipped: \(detail)") }

func run(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

func wait(seconds: Double, until condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
    return condition()
}

// MARK: - System state

func extensionRows() -> [String] {
    run("/usr/bin/systemextensionsctl", ["list"]).split(separator: "\n").map(String.init)
        .filter { $0.contains("\t\(driverID) (") }
}

func driverProcessIDs() -> [Int32] {
    run("/usr/bin/pgrep", ["-f", "/\(driverID).dext/"]).split(separator: "\n").compactMap { Int32($0) }
}

func keyboardPresent() -> Bool {
    let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
    match[kIOPropertyMatchKey] = ["idVendor": yamahaVendorID]
    let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
    defer { if service != 0 { IOObjectRelease(service) } }
    return service != 0
}

func driverAttached() -> Bool {
    let match = IOServiceMatching("IOUserService") as NSMutableDictionary
    match[kIOPropertyMatchKey] = ["IOUserClass": driverClass]
    let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
    defer { if service != 0 { IOObjectRelease(service) } }
    return service != 0
}

func newCrashReports() -> [String] {
    let dirs = ["/Library/Logs/DiagnosticReports",
                FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports").path]
    return dirs.flatMap { dir -> [String] in
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return names.filter { name in
            guard name.hasPrefix(driverID) || name.hasPrefix("MIDIServer") || name.hasPrefix("Legacy MIDI") else { return false }
            let date = (try? FileManager.default.attributesOfItem(atPath: "\(dir)/\(name)")[.creationDate]) as? Date
            return (date ?? .distantPast) >= started
        }
    }
}

func driverLog(since: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return run("/usr/bin/log", ["show", "--start", formatter.string(from: since),
                                "--predicate", "eventMessage CONTAINS \"YamahaLegacyMIDI:\""])
}

// MARK: - CoreMIDI

func name(_ ref: MIDIObjectRef) -> String {
    var n: Unmanaged<CFString>?
    MIDIObjectGetStringProperty(ref, kMIDIPropertyDisplayName, &n)
    return (n?.takeRetainedValue() as String?) ?? ""
}

func driverEndpoints() -> (sources: [MIDIEndpointRef], destinations: [MIDIEndpointRef]) {
    // Our endpoints belong to a device whose driver owner is the driver's bundle ID.
    func ours(_ e: MIDIEndpointRef) -> Bool {
        var entity = MIDIEntityRef(), device = MIDIDeviceRef()
        guard MIDIEndpointGetEntity(e, &entity) == noErr, MIDIEntityGetDevice(entity, &device) == noErr else { return false }
        var driver: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(device, kMIDIPropertyDriverOwner, &driver)
        let owner = (driver?.takeRetainedValue() as String?) ?? ""
        var offline: Int32 = 0
        MIDIObjectGetIntegerProperty(e, kMIDIPropertyOffline, &offline)
        return offline == 0 && owner == driverID
    }
    let s = (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter(ours)
    let d = (0..<MIDIGetNumberOfDestinations()).map { MIDIGetDestination($0) }.filter(ours)
    return (s, d)
}

final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var words: [UInt32] = []
    func add(_ w: [UInt32]) { lock.lock(); words += w; lock.unlock() }
    var noteOn: Bool { lock.lock(); defer { lock.unlock() }; return words.contains { $0 >> 28 == 2 && ($0 >> 20) & 0xF == 9 && $0 & 0x7F > 0 } }
}

// MARK: - Steps

print("Legacy MIDI hardware test\(automatic ? " (automatic steps only)" : "")")

step("Driver is installed and enabled, with no leftover versions")
let rows = extensionRows()
check(rows.count == 1, "exactly one version registered (found \(rows.count))")
check(rows.first?.hasSuffix("[activated enabled]") == true, "state is 'activated enabled'")

step("Keyboard is connected and the driver is attached")
check(keyboardPresent(), "a Yamaha USB device is connected")
check(wait(seconds: 10, until: driverAttached), "the driver is attached to it")
check(driverProcessIDs().count == 1, "exactly one driver process (found \(driverProcessIDs().count))")

step("MIDI ports are published with clean names")
var client = MIDIClientRef()
check(MIDIClientCreateWithBlock("Legacy MIDI hardware test" as CFString, &client, nil) == noErr, "connected to MIDIServer")
_ = wait(seconds: 5) { !driverEndpoints().sources.isEmpty }
let endpoints = driverEndpoints()
check(endpoints.sources.count >= 1, "a source is published (found \(endpoints.sources.count))")
check(endpoints.destinations.count >= 1, "a destination is published (found \(endpoints.destinations.count))")
for e in endpoints.sources + endpoints.destinations {
    let n = name(e)
    let words = n.split(separator: " ")
    check(!n.contains("Source ") && !n.contains("Destination ") && Set(words).count == words.count,
          "endpoint name '\(n)' has no duplicated or default parts")
}

step("Mac -> keyboard: sending notes doesn't disturb the driver")
let pidBefore = driverProcessIDs()
if let destination = endpoints.destinations.first {
    var output = MIDIPortRef()
    MIDIOutputPortCreate(client, "out" as CFString, &output)
    for word: UInt32 in [0x2090_3C64, 0x2080_3C00, 0x2090_4064, 0x2080_4000] {
        var list = MIDIEventList()
        var packet = MIDIEventListInit(&list, ._1_0)
        var w = word
        packet = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &w)
        check(MIDISendEventList(output, destination, &list) == noErr, String(format: "sent UMP 0x%08X", word))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    check(driverProcessIDs() == pidBefore, "driver process unchanged (no crash or restart)")
    print("  (You should have heard two short notes from the keyboard.)")
} else {
    fail("no destination to send to")
}

step("Keyboard -> Mac: notes arrive")
if automatic {
    skip("needs someone to play a key")
} else if let source = endpoints.sources.first {
    let received = Received()
    var input = MIDIPortRef()
    MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &input) { list, _ in
        var words: [UInt32] = []
        for packet in list.unsafeSequence() {
            var p = packet.pointee
            let count = Int(p.wordCount)
            words += withUnsafeBytes(of: &p.words) { Array($0.bindMemory(to: UInt32.self).prefix(count)) }
        }
        received.add(words)
    }
    MIDIPortConnectSource(input, source, nil)
    print("  → Play any key on the keyboard within 20 seconds…")
    check(wait(seconds: 20) { received.noteOn }, "a Note On was received")
} else {
    fail("no source to listen to")
}

step("Turning the keyboard off shuts the driver down completely")
if automatic {
    skip("needs someone to switch the keyboard off and on")
} else {
    let offAt = Date()
    print("  → Switch the keyboard OFF now (waiting up to 30 seconds)…")
    check(wait(seconds: 30) { !keyboardPresent() }, "keyboard disconnected")
    check(wait(seconds: 10) { driverProcessIDs().isEmpty }, "driver process exited")
    check(wait(seconds: 10) { driverLog(since: offAt).contains("freed") }, "driver logged 'freed' (no reference leak)")
    check(extensionRows().count == 1, "still exactly one version registered")

    print("  → Switch the keyboard back ON (waiting up to 30 seconds)…")
    check(wait(seconds: 30, until: keyboardPresent), "keyboard reconnected")
    check(wait(seconds: 15, until: driverAttached), "driver attached again")
    check(wait(seconds: 10) { !driverEndpoints().sources.isEmpty }, "MIDI ports published again")
}

step("Nothing crashed")
let crashes = newCrashReports()
check(crashes.isEmpty, crashes.isEmpty ? "no new crash reports" : "new crash reports: \(crashes.joined(separator: ", "))")

print(failures == 0 ? "\nAll hardware checks passed." : "\n\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
