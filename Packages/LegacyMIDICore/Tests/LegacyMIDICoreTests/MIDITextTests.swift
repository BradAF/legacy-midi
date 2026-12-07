// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

@Suite("Monitor text")
struct MIDITextTests {
    @Test func noteNames() {
        #expect(MIDIText.note(60) == "C4")
        #expect(MIDIText.note(21) == "A0")
        #expect(MIDIText.note(61) == "C♯4")
        #expect(MIDIText.note(0) == "C-1")
        #expect(MIDIText.note(127) == "G9")
    }

    @Test func messages() {
        #expect(MIDIText.describe(words: [
            0x2090_3C64, 0x2090_3C00, 0x2080_3C40, 0x20B0_407F, 0x20C2_0500, 0x20E0_0040, 0x20E0_7F7F,
            0x10F8_0000, 0x10FE_0000, 0x10F2_0102,
        ]) == [
            .init("Note On   ch 1  C4  velocity 100"),
            .init("Note Off  ch 1  C4"),                 // Note On velocity 0 is a Note Off
            .init("Note Off  ch 1  C4"),
            .init("Control   ch 1  CC 64 = 127"),
            .init("Program   ch 3  6"),
            .init("Pitch Bend ch 1  0"),
            .init("Pitch Bend ch 1  8191"),
            .init("Timing Clock", isClockOrSensing: true),
            .init("Active Sensing", isClockOrSensing: true),
            .init("Song Position 257"),
        ])
    }

    @Test("multi-word messages are skipped as a unit")
    func multiWord() {
        let lines = MIDIText.describe(words: [0x3016_7E7F, 0x0602_4300, 0x4090_3C00, 0xFFFF_0000, 0x2090_3C64])
        #expect(lines.map(\.text) == ["SysEx data", "UMP type 4", "Note On   ch 1  C4  velocity 100"])
    }

    @Test func wordCounts() {
        #expect((0...15).map { MIDIText.umpWordCount(UInt32($0) << 28) } == [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4])
    }
}

@Suite("Monitor text: invalid input")
struct MIDITextInvalidTests {
    @Test func emptyInput() { #expect(MIDIText.describe(words: []).isEmpty) }

    @Test func channelWordWithoutAStatusByte() {
        #expect(MIDIText.describe(word: 0x2030_3C64).text == "Channel message")
    }

    @Test func unknownSystemStatus() {
        #expect(MIDIText.describe(word: 0x10F4_0000).text == "System 0xF4")
        #expect(MIDIText.describe(word: 0x1000_0000).text == "System 0x00")
    }

    @Test("a truncated multi-word message at the end doesn't crash")
    func truncatedAtEnd() {
        #expect(MIDIText.describe(words: [0x5000_0000]).map(\.text) == ["UMP type 5"])
    }

    @Test("data bytes with the high bit set are masked")
    func highBits() {
        #expect(MIDIText.describe(word: 0x2090_BCE4).text == "Note On   ch 1  C4  velocity 100")
    }
}
