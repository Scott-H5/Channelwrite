// ChannelColumns.swift defines the table's columns and the text each cell shows.
// Empty values are written out ("none", "simplex", "no"), so no cell is blank.

import AppKit

enum ChannelColumns {
    struct Column {
        let id: String
        let title: String
        let width: CGFloat
    }

    static let all: [Column] = [
        Column(id: "memory", title: "Memory", width: 90),
        Column(id: "name", title: "Name", width: 150),
        Column(id: "frequency", title: "Frequency", width: 130),
        Column(id: "offset", title: "Offset", width: 120),
        Column(id: "mode", title: "Mode", width: 60),
        Column(id: "duplex", title: "Duplex", width: 80),
        Column(id: "toneMode", title: "Tone mode", width: 90),
        Column(id: "tone", title: "Tone", width: 110),
        Column(id: "skip", title: "Skip", width: 60),
    ]

    static func text(for columnID: String, _ c: ChannelRecord) -> String {
        switch columnID {
        case "memory": return c.label
        case "name": return c.name.isEmpty ? "no name" : c.name
        case "frequency": return megahertz(c.frequencyHz)
        case "offset":
            return c.duplex.isEmpty ? "none" : megahertz(c.offsetHz)
        case "mode": return c.mode
        case "duplex":
            switch c.duplex {
            case "": return "simplex"
            case "+": return "plus"
            case "-": return "minus"
            default: return c.duplex
            }
        case "toneMode": return c.toneMode.isEmpty ? "none" : c.toneMode
        case "tone": return toneText(c).isEmpty ? "none" : toneText(c)
        case "skip": return c.skip ? "yes" : "no"
        default: return ""
        }
    }

    /// The tone that matters for the channel's tone mode, as CHIRP chooses it.
    /// Cross mode shows its direction.
    static func toneText(_ c: ChannelRecord) -> String {
        switch c.toneMode {
        case "Tone": return c.rtoneHz.map { String(format: "%.1f Hz", $0) } ?? ""
        case "TSQL": return c.ctoneHz.map { String(format: "%.1f Hz", $0) } ?? ""
        case "DTCS": return c.dtcsCode.map { String(format: "D%03d", $0) } ?? ""
        case "Cross": return c.crossMode
        default: return ""
        }
    }

    /// Formats hertz as megahertz, for example "146.52000 MHz".
    static func megahertz(_ hz: UInt32) -> String {
        String(format: "%.5f MHz", Double(hz) / 1_000_000)
    }
}
