// ChannelParser.swift turns a raw memory image into channel records.
// The layout and tables come from CHIRP's chirp/drivers/thd74.py (MEM_FORMAT,
// get_memory, EXTD_NUMBERS, CALL_CHANS) and chirp/chirp_common.py (TONES, DTCS_CODES).
//
// Layout (byte offsets into the image):
//   0x2000  flags[1200], 4 bytes each: used, lockout (bit 0 of byte 1), group, unknown
//   0x4000  memgroups[192], 256 bytes each: 6 memories of 40 bytes, then 16 pad bytes
//   0x10000 names[1200], 16 bytes each
// Frequencies and offsets are little-endian 32-bit values in Hz.
// Bit fields are read most-significant bit first, as CHIRP's bitwise.py does.

import Foundation

struct ChannelRecord: Equatable, Sendable, Identifiable {
    /// CHIRP's number: 0-999 for regular memories, 1000 and up for special channels.
    let index: Int
    /// What the table shows: "12", "Lower00", "WX1", "VHF Call (A)" and so on.
    let label: String
    let name: String
    let frequencyHz: UInt32
    let offsetHz: UInt32
    let mode: String
    let duplex: String       // "", "+", "-", or "split"
    let toneMode: String     // "", "Tone", "TSQL", "DTCS", or "Cross"
    let rtoneHz: Double?     // repeater tone (used by "Tone")
    let ctoneHz: Double?     // squelch tone (used by "TSQL")
    let dtcsCode: Int?       // DTCS code (used by "DTCS")
    let crossMode: String    // only for "Cross", for example "Tone->DTCS"
    let skip: Bool           // lockout flag
    let stepKHz: Double?     // the memory's tuning step, nil if the stored value is out of range
    // Call signs and DV code, for DV and DR memories only. nil for analog memories.
    var digital: DigitalFields? = nil

    var id: Int { index }
}

/// The call-sign fields of a DV or DR memory. CHIRP stores each call sign in 8 bytes, padded
/// with zeros. A repeater call sign (RPT1) ends with its module letter in the 8th place.
struct DigitalFields: Equatable, Sendable {
    var urCall: String       // the destination call sign (UR)
    var rpt1Call: String     // the access repeater (RPT1), for DR
    var rpt2Call: String     // the gateway repeater (RPT2), for DR
    var dvCode: Int          // the DV code, 0 to 127 in the radio's 7 bits
}

enum ChannelParser {
    static let regularCount = 1000
    static let flagsOffset = 0x2000
    static let memoryGroupsOffset = 0x4000
    static let memoryGroupSize = 256
    static let memorySize = 40
    static let namesOffset = 0x10000
    static let nameSize = 16

    /// Mode labels in CHIRP's MODES order. Index 7 is DR, which CHIRP labels "DV".
    static let modes = ["FM", "DV", "AM", "LSB", "USB", "CW", "NFM", "DR"]
    static let duplexLabels = ["", "+", "-"]
    static let crossModes = ["DTCS->", "Tone->DTCS", "DTCS->Tone", "Tone->Tone"]

    /// The radio's tuning steps in kHz, in the order it stores them. A memory's step byte is
    /// its position in this list. Copied from CHIRP's TUNE_STEPS in thd74.py.
    static let tuningStepsKHz: [Double] = [5.0, 6.25, 8.33, 9.0, 10.0, 12.5, 15.0, 20.0, 25.0, 30.0, 50.0, 100.0]

    /// CHIRP's TONES table (CTCSS, Hz). A tone byte indexes into this list.
    static let tones: [Double] = [
        67.0, 69.3, 71.9, 74.4, 77.0, 79.7, 82.5,
        85.4, 88.5, 91.5, 94.8, 97.4, 100.0, 103.5,
        107.2, 110.9, 114.8, 118.8, 123.0, 127.3,
        131.8, 136.5, 141.3, 146.2, 151.4, 156.7,
        159.8, 162.2, 165.5, 167.9, 171.3, 173.8,
        177.3, 179.9, 183.5, 186.2, 189.9, 192.8,
        196.6, 199.5, 203.5, 206.5, 210.7, 218.1,
        225.7, 229.1, 233.6, 241.8, 250.3, 254.1,
    ]

    /// CHIRP's DTCS_CODES table. A DTCS byte indexes into this list.
    static let dtcsCodes: [Int] = [
        23, 25, 26, 31, 32, 36, 43, 47, 51, 53, 54,
        65, 71, 72, 73, 74, 114, 115, 116, 122, 125, 131,
        132, 134, 143, 145, 152, 155, 156, 162, 165, 172, 174,
        205, 212, 223, 225, 226, 243, 244, 245, 246, 251, 252,
        255, 261, 263, 265, 266, 271, 274, 306, 311, 315, 325,
        331, 332, 343, 346, 351, 356, 364, 365, 371, 411, 412,
        413, 423, 431, 432, 445, 446, 452, 454, 455, 462, 464,
        465, 466, 503, 506, 516, 523, 526, 532, 546, 565, 606,
        612, 624, 627, 631, 632, 654, 662, 664, 703, 712, 723,
        731, 732, 734, 743, 754,
    ]

    /// The special-channel order from CHIRP's EXTD_NUMBERS, starting at memory 1000.
    /// nil marks the 20-channel buffer, which holds no channel.
    static let specialLabels: [String?] = {
        var labels: [String?] = []
        for i in 0..<100 { labels.append(String(format: "%@%02d", i % 2 == 1 ? "Upper" : "Lower", i / 2)) }
        labels.append("Priority")
        for i in 1...10 { labels.append("WX\(i)") }
        labels += [String?](repeating: nil, count: 20)
        labels += ["VHF Call (A)", "VHF Call (D)", "220M Call (A)", "220M Call (D)", "UHF Call (A)", "UHF Call (D)"]
        return labels
    }()

    /// Byte offsets of one regular memory's flags, record and name. Shared by the
    /// reader and the writer so both use the same layout.
    static func flagsOffset(_ index: Int) -> Int { flagsOffset + index * 4 }
    static func memoryOffset(_ index: Int) -> Int {
        memoryGroupsOffset + (index / 6) * memoryGroupSize + (index % 6) * memorySize
    }
    static func nameOffset(_ index: Int) -> Int { namesOffset + index * nameSize }

    /// Returns the used channels in order: regular memories first, then special channels.
    /// Empty ones are left out, so the list stays short.
    static func channels(from image: [UInt8]) -> [ChannelRecord] {
        var result: [ChannelRecord] = []
        for (position, label) in specialLabels.enumerated() {
            guard let label else { continue }
            if let record = decode(index: regularCount + position, label: label, image: image) {
                result.append(record)
            }
        }
        var regular: [ChannelRecord] = []
        for index in 0..<regularCount {
            if let record = decode(index: index, label: String(index), image: image) {
                regular.append(record)
            }
        }
        return regular + result
    }

    private static func decode(index: Int, label: String, image: [UInt8]) -> ChannelRecord? {
        let flags = flagsOffset(index)
        let base = memoryOffset(index)
        // Call channels keep their names five slots further on, as CHIRP's set_memory does.
        let nameSlot = label.hasSuffix("Call (A)") || label.hasSuffix("Call (D)") ? index + 5 : index
        let nameStart = namesOffset + nameSlot * nameSize
        guard flags + 3 < image.count, base + memorySize <= image.count,
              nameStart + nameSize <= image.count else { return nil }
        if image[flags] == 0xFF { return nil }  // "used" is 0xFF for an empty memory

        let skip = image[flags + 1] & 0x01 != 0
        let freq = littleEndian32(image, base)
        let offset = littleEndian32(image, base + 4)

        // Byte 9: mode in bits 6-4.
        let modeIndex = Int((image[base + 9] >> 4) & 0x07)
        let mode = modeIndex < modes.count ? modes[modeIndex] : "?"

        // Byte 10: tone-mode flags in bits 7-4, split in bit 2, duplex in bits 1-0.
        let flagsByte = image[base + 10]
        let split = flagsByte & 0x04 != 0
        let duplexValue = Int(flagsByte & 0x03)
        let duplex: String
        if split {
            duplex = "split"
        } else {
            duplex = duplexValue < duplexLabels.count ? duplexLabels[duplexValue] : ""
        }

        // Tone fields. CHIRP reads them for every mode except DV, but only the
        // one selected by tmode is meaningful, so we keep all three and let the UI choose.
        let rtone = toneValue(image[base + 11])                    // byte 11
        let ctone = toneValue(image[base + 12] & 0x3F)             // byte 12: ctone in bits 5-0
        let dtcs = dtcsValue(image[base + 13] & 0x7F)              // byte 13: dtcs_code in bits 6-0

        let toneMode: String
        var crossMode = ""
        if flagsByte & 0x80 != 0 {
            toneMode = "Tone"
        } else if flagsByte & 0x40 != 0 {
            toneMode = "TSQL"
        } else if flagsByte & 0x20 != 0 {
            toneMode = "DTCS"
        } else if flagsByte & 0x10 != 0 {
            toneMode = "Cross"
            // Byte 14: cross_mode_mode in bits 5-4.
            let crossValue = Int((image[base + 14] >> 4) & 0x03)
            crossMode = crossModes[crossValue]
        } else {
            toneMode = ""
        }

        // CHIRP shows no tone mode for weather channels, whatever the bits say
        // (its get_memory sets tmode to "" for WX). We do the same.
        let isWeather = label.hasPrefix("WX")

        // Byte 8: the tuning step is the low four bits, an index into tuningStepsKHz.
        let stepIndex = Int(image[base + 8] & 0x0F)
        let step = stepIndex < tuningStepsKHz.count ? tuningStepsKHz[stepIndex] : nil

        let name = decodeName(image[nameStart..<(nameStart + nameSize)])

        // Digital memories (DV, and DR which is stored as mode 7) hold their call signs in
        // bytes 15-38 and the DV code in byte 39, as CHIRP's memory layout shows.
        var digital: DigitalFields?
        if mode == "DV" || mode == "DR" {
            digital = DigitalFields(urCall: callText(image[(base + 15)..<(base + 23)]),
                                    rpt1Call: callText(image[(base + 23)..<(base + 31)]),
                                    rpt2Call: callText(image[(base + 31)..<(base + 39)]),
                                    dvCode: Int(image[base + 39] & 0x7F))
        }
        return ChannelRecord(index: index, label: label, name: name,
                             frequencyHz: freq, offsetHz: offset, mode: mode,
                             duplex: duplex, toneMode: isWeather ? "" : toneMode,
                             rtoneHz: rtone, ctoneHz: ctone, dtcsCode: dtcs,
                             crossMode: isWeather ? "" : crossMode, skip: skip, stepKHz: step,
                             digital: digital)
    }

    /// Reads a call-sign field as text. Zero bytes are padding and are dropped, and so are
    /// bytes outside printable ASCII. Trailing spaces are not shown.
    static func callText<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
        let printable = bytes.filter { $0 >= 0x20 && $0 <= 0x7E }.map { Character(UnicodeScalar($0)) }
        return String(printable).trimmingCharacters(in: .whitespaces)
    }

    /// Returns the tone for a byte, or nil when the byte is outside CHIRP's table.
    private static func toneValue(_ byte: UInt8) -> Double? {
        Int(byte) < tones.count ? tones[Int(byte)] : nil
    }

    private static func dtcsValue(_ byte: UInt8) -> Int? {
        Int(byte) < dtcsCodes.count ? dtcsCodes[Int(byte)] : nil
    }

    /// Little-endian 32-bit read, as CHIRP's ul32 does.
    private static func littleEndian32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8
            | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }

    /// Reads a name the way CHIRP does: stop at the first NUL, then trim spaces.
    static func decodeName(_ bytes: ArraySlice<UInt8>) -> String {
        let text = bytes.prefix { $0 != 0x00 }
        return String(decoding: text, as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
    }
}
