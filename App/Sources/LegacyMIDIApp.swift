// LegacyMIDIApp.swift
// SPDX-License-Identifier: MIT

import CoreMIDI
import SwiftUI

@main
struct LegacyMIDIApp: App {
    @State private var driver = DriverManager()
    @State private var usb = USBDeviceWatcher()
    @State private var midi = MIDIManager()
    @State private var oldDriver = OldYamahaDriver()

    var body: some Scene {
        Window("Legacy MIDI for Yamaha Keyboards", id: "main") {
            TabView {
                Tab("Setup", systemImage: "puzzlepiece.extension") {
                    SetupView(driver: driver, usb: usb, oldDriver: oldDriver, midi: midi)
                }
                Tab("Monitor", systemImage: "waveform") {
                    MonitorView(midi: midi)
                }
                Tab("Routing", systemImage: "arrow.triangle.branch") {
                    RoutingView(midi: midi)
                }
            }
            .frame(minWidth: 620, minHeight: 460)
            .task { driver.refresh() }
        }
        .windowResizability(.contentMinSize)
    }
}

// MARK: - Setup

struct SetupView: View {
    let driver: DriverManager
    let usb: USBDeviceWatcher
    let oldDriver: OldYamahaDriver
    let midi: MIDIManager
    @State private var confirmUninstall = false

    var body: some View {
        Form {
            if oldDriver.isInstalled {
                Section("Yamaha's old driver is installed") {
                    Text("Yamaha's discontinued USB-MIDI Driver is still on this Mac. It competes with Legacy MIDI for the keyboard, so it should be removed. You can reinstall it from Yamaha's installer at any time.")
                    HStack {
                        Button("Remove Yamaha's Old Driver…") { oldDriver.remove() }
                            .disabled(oldDriver.isRemoving)
                        if oldDriver.isRemoving { ProgressView().controlSize(.small) }
                    }
                    if let error = oldDriver.lastError { Text(error).foregroundStyle(.red) }
                }
            }
            Section("Driver") {
                LabeledContent("Status") { driverStatus }
                if !driver.isInApplicationsFolder {
                    Label("Move this app to your Applications folder before installing the driver.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Install Driver") { driver.install() }
                        .disabled(!driver.isInApplicationsFolder)
                    Button("Remove Driver") { driver.uninstall() }
                    Spacer()
                    Button("Open Login Items & Extensions") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }

            Section("Keyboards") {
                if usb.devices.isEmpty {
                    Text("No Yamaha USB device connected. Use the USB TO HOST port on the keyboard and turn it on.")
                        .foregroundStyle(.secondary)
                }
                ForEach(usb.devices) { device in
                    LabeledContent {
                        if !device.supported {
                            Text("Not yet supported (product ID \(String(format: "0x%04X", device.productID)))")
                                .foregroundStyle(.secondary)
                        } else if device.driverAttached {
                            Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Waiting for driver", systemImage: "clock").foregroundStyle(.secondary)
                        }
                    } label: {
                        Text(device.name)
                    }
                }
            }

            Section("Using your keyboard") {
                Text("GarageBand and other music apps see the keyboard automatically once it shows Ready.")
                Text("For piano-lesson websites, Chrome or Edge work best. Firefox works too, but asks you to install a small \"site permission\" add-on for each website before it can use MIDI. Safari does not support Web MIDI.")
                    .foregroundStyle(.secondary)
            }

            Section("Uninstall") {
                HStack {
                    Text("Removes the driver, your routes and settings, then moves this app to the Trash.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Uninstall Legacy MIDI…", role: .destructive) { confirmUninstall = true }
                        .disabled(driver.isUninstallingApp)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Uninstall Legacy MIDI?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { driver.uninstallEverything(midi: midi) }
        } message: {
            Text("Your Yamaha keyboard will stop working with this Mac until you install Legacy MIDI again.")
        }
    }

    @ViewBuilder private var driverStatus: some View {
        switch driver.state {
        case .checking:          Text("Checking…")
        case .notInstalled:      Text("Not installed")
        case .working(let text): HStack { ProgressView().controlSize(.small); Text(text) }
        case .needsApproval:     Text("Waiting for your approval in System Settings → General → Login Items & Extensions")
        case .enabled:           Label("Installed and enabled", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .needsRestart:      Text("Restart your Mac to finish")
        case .failed(let why):   Text(why).foregroundStyle(.red)
        }
    }
}

// MARK: - Monitor

struct MonitorView: View {
    @Bindable var midi: MIDIManager
    @State private var testDestinationID: MIDIUniqueID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Listen to", selection: $midi.monitoredSourceID) {
                    ForEach(midi.sources) { Text($0.name).tag(Optional($0.id)) }
                }
                Toggle("Show clock & active sensing", isOn: $midi.showClockAndSensing)
                Button("Clear") { midi.clearMonitor() }
            }
            List(midi.monitorLines.reversed()) { line in
                HStack {
                    Text(line.time, format: .dateTime.hour().minute().second())
                        .foregroundStyle(.secondary)
                    Text(line.text).font(.body.monospaced())
                }
            }
            .overlay {
                if midi.monitorLines.isEmpty {
                    ContentUnavailableView("Play a few keys",
                                           systemImage: "pianokeys",
                                           description: Text("Notes from the selected input appear here."))
                }
            }
            HStack {
                Picker("Send test note to", selection: $testDestinationID) {
                    Text("Choose…").tag(MIDIUniqueID?.none)
                    ForEach(midi.destinations) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Play Middle C") {
                    if let d = midi.destinations.first(where: { $0.id == testDestinationID }) { midi.sendTestNote(to: d) }
                }
                .disabled(testDestinationID == nil)
            }
            if let error = midi.lastError { Text(error).foregroundStyle(.red) }
        }
        .padding()
        .onAppear {
            testDestinationID = testDestinationID
                ?? midi.destinations.first(where: { MIDIManager.looksLikeYamaha($0.name) })?.id
        }
    }
}

// MARK: - Routing

struct RoutingView: View {
    let midi: MIDIManager
    @State private var sourceID: MIDIUniqueID?
    @State private var destinationID: MIDIUniqueID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Forward everything from one MIDI port to another. Routes keep working after this app is closed.")
                .foregroundStyle(.secondary)
            HStack {
                Picker("From", selection: $sourceID) {
                    Text("Choose…").tag(MIDIUniqueID?.none)
                    ForEach(midi.sources) { Text($0.name).tag(Optional($0.id)) }
                }
                Image(systemName: "arrow.right")
                Picker("To", selection: $destinationID) {
                    Text("Choose…").tag(MIDIUniqueID?.none)
                    ForEach(midi.destinations) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Add Route") {
                    if let s = midi.sources.first(where: { $0.id == sourceID }),
                       let d = midi.destinations.first(where: { $0.id == destinationID }) {
                        midi.addRoute(from: s, to: d)
                    }
                }
                .disabled(sourceID == nil || destinationID == nil)
            }
            List(midi.routes) { route in
                HStack {
                    Text(route.sourceName)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(route.destinationName)
                    Spacer()
                    Button(role: .destructive) { midi.removeRoute(route) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
            }
            .overlay {
                if midi.routes.isEmpty { ContentUnavailableView("No routes", systemImage: "arrow.triangle.branch") }
            }
            if let error = midi.lastError { Text(error).foregroundStyle(.red) }
        }
        .padding()
    }
}
