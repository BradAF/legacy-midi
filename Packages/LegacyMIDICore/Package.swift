// swift-tools-version: 6.0
// Platform-independent logic used by the Legacy MIDI app, kept separate so it can be tested
// with `swift test` without signing, a driver or hardware.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "LegacyMIDICore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "LegacyMIDICore", targets: ["LegacyMIDICore"]),
    ],
    targets: [
        .target(name: "LegacyMIDICore"),
        .testTarget(name: "LegacyMIDICoreTests", dependencies: ["LegacyMIDICore"]),
    ]
)
