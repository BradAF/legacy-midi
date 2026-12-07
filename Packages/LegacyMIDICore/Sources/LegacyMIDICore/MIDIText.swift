// MIDIText.swift
// Human-readable descriptions of MIDI 1.0 messages carried in Universal MIDI Packets.
//
// SPDX-License-Identifier: GPL-3.0-or-later

public enum MIDIText {
    public struct Line: Equatable, Sendable {
        public let text: String
        /// Timing Clock and Active Sensing: sent continuously, hidden by default in the monitor.
        public let isClockOrSensing: Bool

        public init(_ text: String, isClockOrSensing: Bool = false) {
            self.text = text
            self.isClockOrSensing = isClockOrSensing
        }
    }

    static let noteNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    /// Note name with octave, where middle C (60) is "C4".
    public static func note(_ n: UInt32) -> String { "\(noteNames[Int(n % 12)])\(Int(n / 12) - 1)" }

    /// Number of 32-bit words in a UMP message, from its first word.
    public static func umpWordCount(_ firstWord: UInt32) -> Int {
        [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4][Int(firstWord >> 28)]
    }

    /// Describes each message in a sequence of UMP words.
    public static func describe(words: [UInt32]) -> [Line] {
        var lines: [Line] = []
        var i = 0
        while i < words.count {
            lines.append(describe(word: words[i]))
            i += umpWordCount(words[i])
        }
        return lines
    }

    /// Describes one message from its first UMP word.
    public static func describe(word w: UInt32) -> Line {
        let type = w >> 28
        let status = (w >> 16) & 0xFF
        let d1 = (w >> 8) & 0x7F
        let d2 = w & 0x7F
        switch type {
        case 0x1:
            switch status {
            case 0xF8: return Line("Timing Clock", isClockOrSensing: true)
            case 0xFE: return Line("Active Sensing", isClockOrSensing: true)
            case 0xFA: return Line("Start")
            case 0xFB: return Line("Continue")
            case 0xFC: return Line("Stop")
            case 0xF2: return Line("Song Position \(d1 | (d2 << 7))")
            default:   return Line("System 0x\(hex2(status))")
            }
        case 0x2:
            let channel = (status & 0x0F) + 1
            switch status >> 4 {
            case 0x9 where d2 > 0: return Line("Note On   ch \(channel)  \(note(d1))  velocity \(d2)")
            case 0x9, 0x8:         return Line("Note Off  ch \(channel)  \(note(d1))")
            case 0xA: return Line("Aftertouch ch \(channel)  \(note(d1))  \(d2)")
            case 0xB: return Line("Control   ch \(channel)  CC \(d1) = \(d2)")
            case 0xC: return Line("Program   ch \(channel)  \(d1 + 1)")
            case 0xD: return Line("Pressure  ch \(channel)  \(d1)")
            case 0xE: return Line("Pitch Bend ch \(channel)  \(Int(d1 | (d2 << 7)) - 8192)")
            default:  return Line("Channel message")
            }
        case 0x3:
            return Line("SysEx data")
        default:
            return Line("UMP type \(String(type, radix: 16, uppercase: true))")
        }
    }

    static func hex2(_ v: UInt32) -> String {
        let s = String(v, radix: 16, uppercase: true)
        return s.count < 2 ? "0" + s : s
    }
}
