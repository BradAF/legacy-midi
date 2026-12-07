// Fuzz tests: random input to every function that parses outside data. They must never crash,
// and their results must stay internally consistent. The generator is seeded, so runs are
// reproducible.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
}

@Suite("Fuzz")
struct FuzzTests {
    static let iterations = 5000

    @Test func descriptorDecoderNeverCrashes() {
        var rng = SeededRandom(state: 11)
        let dgx = hexBytes("09 02 36 00 01 01 00 c0 00 09 04 00 00 02 ff 00 ff 00 07 24 01 00 01 24 00 06 24 02 02 01 00 09 24 03 02 01 01 01 01 00 07 05 01 02 40 00 01 07 05 82 02 40 00 01")
        for i in 0..<Self.iterations {
            var bytes: [UInt8]
            if i % 2 == 0 {
                bytes = (0..<Int.random(in: 0...300, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            } else {
                bytes = dgx
                for _ in 0..<Int.random(in: 1...4, using: &rng) { bytes[Int.random(in: 0..<bytes.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
                bytes = Array(bytes.prefix(Int.random(in: 0...bytes.count, using: &rng)))
            }
            let config = USBConfiguration(bytes: bytes)
            if let info = config.midiInterface(Int.random(in: 0...3, using: &rng), assumeMIDIStreaming: Bool.random(using: &rng)) {
                #expect(info.inCables <= 16 && info.outCables <= 16)
                #expect(info.inEndpoint == 0 || info.inEndpoint & 0x80 != 0)
            }
            _ = DiagnosticReport.decode(bytes)
        }
    }

    @Test func extensionListParserNeverCrashes() {
        var rng = SeededRandom(state: 12)
        let alphabet = Array("*\t\n ()[]/.abcXYZ019")
        for _ in 0..<Self.iterations {
            let text = String((0..<Int.random(in: 0...200, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! })
            for entry in SystemExtensionList.parse(text) {
                #expect(!entry.state.hasPrefix("[") && !entry.state.hasSuffix("]"))
            }
        }
    }

    @Test func monitorTextNeverCrashes() {
        var rng = SeededRandom(state: 13)
        for _ in 0..<Self.iterations {
            let words = (0..<Int.random(in: 0...12, using: &rng)).map { _ in UInt32.random(in: 0...UInt32.max, using: &rng) }
            #expect(MIDIText.describe(words: words).count <= words.count)
        }
    }
}
