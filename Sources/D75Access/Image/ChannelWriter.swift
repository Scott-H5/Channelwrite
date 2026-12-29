// ChannelWriter.swift writes an edited channel back into a memory image.
//
// The layout is the one ChannelParser reads, and CHIRP's set_memory writes the same
// fields. One difference: CHIRP clears the whole 40-byte record before it writes, so
// any bit it does not know about is lost. We change only the fields the editor shows
// and leave every other bit as the radio had it. The radio may use those bits for
// settings we have not mapped yet, so keeping them is the safer choice.
//
// Analog and digital memories, including split ones, can be edited. Weather and call
// channels have fields the editor does not show yet, so only their name and frequency
// change, and the rest of the record is left as it was.

import Foundation

enum ChannelWriter {
    /// Analog modes the editor offers.
    static let editableModes = ["FM", "AM", "LSB", "USB", "CW", "NFM"]
    /// Digital modes: DV, and DR (repeater mode), which the radio stores as mode 7.
    static let digitalModes = ["DV", "DR"]
    /// Tone modes in the order the editor offers them. "" means no tone.
    static let toneModes = ["", "Tone", "TSQL", "DTCS", "Cross"]

    /// The values the editor can change, in the units the table shows.
    struct Edit: Equatable {
        var name: String
        var frequencyHz: UInt32
        var mode: String
        var duplex: String      // "", "+", "-", or "split"
        var offsetHz: UInt32    // the offset, or for split the transmit frequency
        var skip: Bool
        var toneMode: String    // one of toneModes
        var toneHz: Double      // Tone, and Cross (repeater tone); TSQL (squelch tone)
        var dtcsCode: Int       // DTCS, and Cross
        var crossMode: String   // Cross only, one of ChannelParser.crossModes
        var digital: DigitalFields?  // call signs and DV code, for DV and DR only

        /// The edit that keeps a channel exactly as it is. Writing it changes nothing.
        init(_ record: ChannelRecord) {
            digital = record.digital
            name = record.name
            frequencyHz = record.frequencyHz
            mode = record.mode
            duplex = record.duplex
            offsetHz = record.offsetHz
            skip = record.skip
            toneMode = record.toneMode
            // TSQL keeps its squelch tone in the ctone field; the other modes use rtone.
            toneHz = (record.toneMode == "TSQL" ? record.ctoneHz : record.rtoneHz) ?? 88.5
            dtcsCode = record.dtcsCode ?? 23
            crossMode = record.crossMode
        }

        init(name: String, frequencyHz: UInt32, mode: String, duplex: String, offsetHz: UInt32,
             skip: Bool, toneMode: String, toneHz: Double, dtcsCode: Int, crossMode: String,
             digital: DigitalFields? = nil) {
            self.digital = digital
            self.name = name
            self.frequencyHz = frequencyHz
            self.mode = mode
            self.duplex = duplex
            self.offsetHz = offsetHz
            self.skip = skip
            self.toneMode = toneMode
            self.toneHz = toneHz
            self.dtcsCode = dtcsCode
            self.crossMode = crossMode
        }
    }

    enum Failure: Error, CustomStringConvertible {
        case notEditable(String)
        case invalid(String)

        var description: String {
            switch self {
            case .notEditable(let reason), .invalid(let reason): return reason
            }
        }
    }

    /// The radio's tuning steps in kHz, in the order it stores them. The stored value is the
    /// position in this list. Copied from CHIRP's TUNE_STEPS in thd74.py.
    static let tuningStepsKHz = ChannelParser.tuningStepsKHz

    /// True when `hz` is a multiple of the tuning step `stepKHz`, as CHIRP checks it.
    static func stepReaches(_ hz: UInt32, _ stepKHz: Double) -> Bool {
        if stepKHz == 8.33 {
            // 8.33 kHz steps repeat every 25 kHz, so CHIRP checks the remainder.
            return [8330, 8333, 16660, 16666].contains(hz % 25_000)
        }
        return hz % UInt32(stepKHz * 1000) == 0
    }

    /// The first tuning step that reaches `hz`, picked as CHIRP's required_step does.
    /// Returns nil when no step reaches it, such as 146.221 MHz, which needs a 1 kHz step.
    static func tuningStepIndex(for hz: UInt32) -> Int? {
        tuningStepsKHz.firstIndex { stepReaches(hz, $0) }
    }

    /// The split (TX) step, picked as CHIRP's split code does: the first step in CHIRP's
    /// default order that reaches the frequency, stored as its position in the tuning steps.
    static func splitStepIndex(for hz: UInt32) -> Int? {
        let order: [Double] = [5.0, 10.0, 12.5, 6.25, 2.5, 1.0, 0.5, 8.33, 0.25]
        guard let step = order.first(where: { stepReaches(hz, $0) }) else { return nil }
        return tuningStepsKHz.firstIndex(of: step)
    }

    /// CHIRP's band flag, stored in byte 0 of the memory's flags: 0x00 below 150 MHz,
    /// 0x01 below 400 MHz, and 0x02 above that.
    static func usedFlag(_ hz: UInt32) -> UInt8 {
        if hz < 150_000_000 { return 0x00 }
        return hz < 400_000_000 ? 0x01 : 0x02
    }

    /// Replaces memory `index` with `edit`, the way CHIRP writes a new memory: the record
    /// starts from zero bytes, the lockout and group are cleared, and the two bits CHIRP
    /// always sets to 3 are set. Throws, and changes nothing, if `edit` is refused.
    static func store(_ edit: Edit, at index: Int, in image: inout [UInt8]) throws {
        guard index < ChannelParser.regularCount else {
            throw Failure.notEditable("Only regular memories can be written for now.")
        }
        let flags = ChannelParser.flagsOffset(index)
        let base = ChannelParser.memoryOffset(index)
        let nameAt = ChannelParser.nameOffset(index)
        guard nameAt + ChannelParser.nameSize <= image.count, base + ChannelParser.memorySize <= image.count else {
            throw Failure.invalid("The memory image is too short.")
        }
        var candidate = image
        for i in 0..<ChannelParser.memorySize { candidate[base + i] = 0 }
        candidate[base + 14] = 0x0C          // unknown bits 3-2 set to 3, as CHIRP does
        candidate[flags] = 0x00              // marks the memory as used; apply sets the band
        candidate[flags + 1] = 0x00          // lockout off; apply sets skip from the edit
        candidate[flags + 2] = 0x00          // group 0
        candidate.replaceSubrange(nameAt..<(nameAt + ChannelParser.nameSize),
                                  with: [UInt8](repeating: 0, count: ChannelParser.nameSize))
        try apply(edit, to: index, in: &candidate)
        image = candidate
    }

    /// A starting point for a new memory: simplex FM on 146.520 MHz with no tone. The editor
    /// shows it, and the user changes what they need before saving.
    static func blankEdit() -> Edit {
        Edit(name: "", frequencyHz: 146_520_000, mode: "FM", duplex: "", offsetHz: 0, skip: false,
             toneMode: "", toneHz: 88.5, dtcsCode: 23, crossMode: "")
    }

    /// Swaps memories `a` and `b`, with their flags (lockout and group), records and names,
    /// so a channel moves to its new number and keeps everything it had. Swapping with an
    /// empty memory moves the channel into that memory. Throws, and changes nothing, if a
    /// memory number is outside the regular memories. A digital memory moves with its call signs,
    /// because the whole record moves.
    static func swap(_ a: Int, _ b: Int, in image: inout [UInt8]) throws {
        guard a != b, (0..<ChannelParser.regularCount).contains(a), (0..<ChannelParser.regularCount).contains(b) else {
            throw Failure.notEditable("Only regular memories can be moved.")
        }
        for index in [a, b] {
            let flags = ChannelParser.flagsOffset(index)
            let base = ChannelParser.memoryOffset(index)
            guard flags + 4 <= image.count, base + ChannelParser.memorySize <= image.count else {
                throw Failure.invalid("The memory image is too short.")
            }
        }
        var out = image
        swapBytes(&out, ChannelParser.flagsOffset(a), ChannelParser.flagsOffset(b), 4)
        swapBytes(&out, ChannelParser.memoryOffset(a), ChannelParser.memoryOffset(b), ChannelParser.memorySize)
        swapBytes(&out, ChannelParser.nameOffset(a), ChannelParser.nameOffset(b), ChannelParser.nameSize)
        image = out
    }

    /// Swaps `count` bytes starting at `x` with the same number of bytes starting at `y`.
    private static func swapBytes(_ bytes: inout [UInt8], _ x: Int, _ y: Int, _ count: Int) {
        for i in 0..<count {
            bytes.swapAt(x + i, y + i)
        }
    }

    /// The label of a special channel, such as "WX1" or "VHF Call (A)". nil for regular memories,
    /// and for the unused slots in the special list.
    static func specialLabel(_ index: Int) -> String? {
        let position = index - ChannelParser.regularCount
        guard position >= 0, position < ChannelParser.specialLabels.count else { return nil }
        return ChannelParser.specialLabels[position]
    }

    /// Special channels the app can change: the weather channels, the analog (FM) call channels, and
    /// the DV call channels. Their name and frequency change; a DV call channel also has its call
    /// signs and DV code. The scan edges and priority are read only.
    static func isSpecialEditable(_ index: Int) -> Bool {
        guard let label = specialLabel(index) else { return false }
        return label.hasPrefix("WX") || label.hasSuffix("Call (A)") || label.hasSuffix("Call (D)")
            || isScanEdge(index) || isPriority(index)
    }

    /// True for the priority channel, which has one frequency, like a scan edge.
    static func isPriority(_ index: Int) -> Bool {
        specialLabel(index) == "Priority"
    }

    /// The special channels that can be set from an empty memory: the scan edges and the priority channel.
    static func isStartable(_ index: Int) -> Bool {
        isScanEdge(index) || isPriority(index)
    }

    /// True for the scan edges, Lower00 to Lower49 and Upper00 to Upper49: the two ends of a band-scan range.
    /// Lower and Upper with the same number make one range.
    static func isScanEdge(_ index: Int) -> Bool {
        guard let label = specialLabel(index) else { return false }
        return label.hasPrefix("Lower") || label.hasPrefix("Upper")
    }

    /// Sets a scan edge or the priority channel to a frequency. An empty one is started as `store`
    /// starts a new memory: its record is cleared and its name is blank, and its band flag is set
    /// from the frequency. A used one keeps the rest of its record. Throws, and changes nothing,
    /// if a value is refused.
    static func setScanEdge(frequencyHz: UInt32, to index: Int, in image: inout [UInt8]) throws {
        guard isStartable(index) else {
            throw Failure.notEditable("Only the scan edges and the priority channel can be set this way.")
        }
        let flags = ChannelParser.flagsOffset(index)
        let base = ChannelParser.memoryOffset(index)
        let nameAt = ChannelParser.nameOffset(index)
        guard nameAt + ChannelParser.nameSize <= image.count, base + ChannelParser.memorySize <= image.count else {
            throw Failure.invalid("The memory image is too short.")
        }
        guard (100_000...470_000_000).contains(frequencyHz) else {
            throw Failure.invalid("Frequency must be between 0.1 and 470 MHz.")
        }
        var out = image
        if image[flags] == 0xFF {
            for i in 0..<ChannelParser.memorySize { out[base + i] = 0 }
            out[base + 14] = 0x0C                       // unknown bits 3-2 set to 3, as CHIRP does
            out.replaceSubrange(nameAt..<(nameAt + ChannelParser.nameSize),
                                with: [UInt8](repeating: 0, count: ChannelParser.nameSize))
            out[flags + 1] = 0x00                       // not skipped, group 0
            out[flags + 2] = 0x00
        }
        let storedStep = Int(out[base + 8] & 0x0F)
        let stepIndex: Int
        if storedStep < tuningStepsKHz.count, stepReaches(frequencyHz, tuningStepsKHz[storedStep]) {
            stepIndex = storedStep
        } else if let found = tuningStepIndex(for: frequencyHz) {
            stepIndex = found
        } else {
            throw Failure.invalid("Frequency is not on a tuning step the radio supports, such as 5 kHz or 6.25 kHz.")
        }
        writeLittleEndian32(&out, base, frequencyHz)
        out[flags] = usedFlag(frequencyHz)
        out[base + 8] = (out[base + 8] & 0xF0) | UInt8(stepIndex)
        image = out
    }

    /// True for the DV call channels, whose call signs and DV code the app can change.
    static func isDigitalCall(_ index: Int) -> Bool {
        specialLabel(index)?.hasSuffix("Call (D)") ?? false
    }

    /// The slot that holds a channel's name. Call channels keep their names five slots further on,
    /// as CHIRP's set_memory does.
    static func nameSlot(_ index: Int) -> Int {
        guard let label = specialLabel(index) else { return index }
        return label.hasSuffix("Call (A)") || label.hasSuffix("Call (D)") ? index + 5 : index
    }

    /// Changes the name and frequency of a special channel that `isSpecialEditable` allows, and for
    /// a DV call channel its call signs and DV code too. The rest of its record, including its mode,
    /// offset, tone and skip, stays as the radio has it. Throws, and changes nothing, if the values
    /// are refused.
    static func applySpecial(name: String, frequencyHz: UInt32, digital: DigitalFields? = nil,
                             to index: Int, in image: inout [UInt8]) throws {
        guard isSpecialEditable(index) else {
            throw Failure.notEditable("This channel can only be read for now.")
        }
        if let fields = digital {
            guard isDigitalCall(index) else {
                throw Failure.invalid("Only the DV call channels have call signs.")
            }
            for call in [fields.urCall, fields.rpt1Call, fields.rpt2Call] {
                guard call.utf8.count <= 8, call.utf8.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else {
                    throw Failure.invalid("Call signs must be up to 8 plain letters, digits or symbols.")
                }
            }
            guard (0...99).contains(fields.dvCode) else {
                throw Failure.invalid("The DV code must be from 0 to 99.")
            }
        }
        let flags = ChannelParser.flagsOffset(index)
        let base = ChannelParser.memoryOffset(index)
        let nameAt = ChannelParser.nameOffset(nameSlot(index))
        guard nameAt + ChannelParser.nameSize <= image.count, base + ChannelParser.memorySize <= image.count else {
            throw Failure.invalid("The memory image is too short.")
        }
        guard image[flags] != 0xFF else {
            throw Failure.notEditable("This channel is empty.")
        }
        guard (100_000...470_000_000).contains(frequencyHz) else {
            throw Failure.invalid("Frequency must be between 0.1 and 470 MHz.")
        }
        // The same tuning-step rule as regular memories: keep the stored step when it still fits.
        let storedStep = Int(image[base + 8] & 0x0F)
        let stepIndex: Int
        if storedStep < tuningStepsKHz.count, stepReaches(frequencyHz, tuningStepsKHz[storedStep]) {
            stepIndex = storedStep
        } else if let found = tuningStepIndex(for: frequencyHz) {
            stepIndex = found
        } else {
            throw Failure.invalid("Frequency is not on a tuning step the radio supports, such as 5 kHz or 6.25 kHz.")
        }
        let nameBytes = Array(name.utf8)
        guard nameBytes.count <= ChannelParser.nameSize, nameBytes.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else {
            throw Failure.invalid("Name must be up to 16 plain letters, digits or symbols.")
        }

        var out = image
        writeLittleEndian32(&out, base, frequencyHz)
        out[flags] = usedFlag(frequencyHz)
        out[base + 8] = (out[base + 8] & 0xF0) | UInt8(stepIndex)
        let currentName = ChannelParser.decodeName(out[nameAt..<(nameAt + ChannelParser.nameSize)])
        if currentName != name {
            let padded = nameBytes + [UInt8](repeating: 0x20, count: ChannelParser.nameSize - nameBytes.count)
            out.replaceSubrange(nameAt..<(nameAt + ChannelParser.nameSize), with: padded)
        }
        if let fields = digital {
            let base = ChannelParser.memoryOffset(index)
            writeCall(&out, at: base + 15, before: image, new: fields.urCall)
            writeCall(&out, at: base + 23, before: image, new: fields.rpt1Call)
            writeCall(&out, at: base + 31, before: image, new: fields.rpt2Call)
            out[base + 39] = (out[base + 39] & 0x80) | UInt8(fields.dvCode)
        }
        image = out
    }

    /// Writes `edit` into memory `index` of `image`. Throws, and changes nothing, if the
    /// memory cannot be edited or a value is not one the radio can store.
    static func apply(_ edit: Edit, to index: Int, in image: inout [UInt8]) throws {
        guard index < ChannelParser.regularCount else {
            throw Failure.notEditable("Only regular memories can be edited for now.")
        }
        let flags = ChannelParser.flagsOffset(index)
        let base = ChannelParser.memoryOffset(index)
        let nameAt = ChannelParser.nameOffset(index)
        guard nameAt + ChannelParser.nameSize <= image.count, base + ChannelParser.memorySize <= image.count else {
            throw Failure.invalid("The memory image is too short.")
        }
        guard image[flags] != 0xFF else {
            throw Failure.notEditable("Memory \(index) is empty.")
        }

        // A mode number the app does not know cannot be shown, so the memory is refused.
        let currentMode = Int((image[base + 9] >> 4) & 0x07)
        guard currentMode < ChannelParser.modes.count else {
            throw Failure.notEditable("This memory has a mode the app does not know, so it cannot be edited.")
        }
        let isDigital = digitalModes.contains(edit.mode)
        guard isDigital || editableModes.contains(edit.mode),
              let modeIndex = ChannelParser.modes.firstIndex(of: edit.mode) else {
            throw Failure.invalid("Choose a mode from the list.")
        }
        // A digital memory needs its call signs and DV code. They are checked before anything is written.
        if isDigital {
            guard let fields = edit.digital else {
                throw Failure.invalid("Enter the call signs for this digital memory.")
            }
            for call in [fields.urCall, fields.rpt1Call, fields.rpt2Call] {
                guard call.utf8.count <= 8, call.utf8.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else {
                    throw Failure.invalid("Call signs must be up to 8 plain letters, digits or symbols.")
                }
            }
            guard (0...99).contains(fields.dvCode) else {
                throw Failure.invalid("The DV code must be from 0 to 99.")
            }
        }

        // Frequency: the radio stores it in Hz. It must sit on one of the radio's tuning
        // steps, as CHIRP requires, and that step is stored with the memory.
        guard (100_000...470_000_000).contains(edit.frequencyHz) else {
            throw Failure.invalid("Frequency must be between 0.1 and 470 MHz.")
        }
        // Keep the step the memory already stores when the new frequency still fits it, as
        // CHIRP does, so an unchanged frequency writes the same bytes. Otherwise pick the first step that fits.
        let storedStep = Int(image[base + 8] & 0x0F)
        let stepIndex: Int
        if storedStep < tuningStepsKHz.count, stepReaches(edit.frequencyHz, tuningStepsKHz[storedStep]) {
            stepIndex = storedStep
        } else if let found = tuningStepIndex(for: edit.frequencyHz) {
            stepIndex = found
        } else {
            throw Failure.invalid("Frequency is not on a tuning step the radio supports, such as 5 kHz or 6.25 kHz.")
        }
        // Offset: kept to 5 kHz steps, which covers every standard repeater split. For a
        // split memory the offset is the transmit frequency, which must sit on a tuning step.
        let isSplit = edit.duplex == "split"
        var splitIndex = 0
        let duplexBits: UInt8
        if isSplit {
            guard (100_000...470_000_000).contains(edit.offsetHz), let found = splitStepIndex(for: edit.offsetHz) else {
                throw Failure.invalid("The split (transmit) frequency must be between 0.1 and 470 MHz, on a tuning step the radio supports.")
            }
            splitIndex = found
            duplexBits = 0
        } else {
            guard edit.offsetHz % 5_000 == 0, edit.offsetHz <= 100_000_000 else {
                throw Failure.invalid("Offset must be a multiple of 5 kHz, up to 100 MHz.")
            }
            guard let index = ChannelParser.duplexLabels.firstIndex(of: edit.duplex) else {
                throw Failure.invalid("Choose simplex, plus, minus or split.")
            }
            duplexBits = UInt8(index)
        }
        if edit.duplex.isEmpty && edit.offsetHz != 0 {
            throw Failure.invalid("A simplex memory has no offset. Set the offset to 0, or choose plus or minus.")
        }

        // Name: up to 16 printable ASCII characters, padded with spaces as CHIRP does.
        let nameBytes = Array(edit.name.utf8)
        guard nameBytes.count <= ChannelParser.nameSize, nameBytes.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else {
            throw Failure.invalid("Name must be up to 16 plain letters, digits or symbols.")
        }

        // Tones: only values from the radio's own tables can be stored. A digital memory has
        // no tone of its own in the editor, so its tone bytes are left as they are.
        var toneIndex = 0
        var dtcsIndex = 0
        var crossIndex = 0
        if !isDigital {
            guard let tone = ChannelParser.tones.firstIndex(of: edit.toneHz) else {
                throw Failure.invalid("Choose a tone from the list.")
            }
            guard let dtcs = ChannelParser.dtcsCodes.firstIndex(of: edit.dtcsCode) else {
                throw Failure.invalid("Choose a DTCS code from the list.")
            }
            guard edit.toneMode == "" || toneModes.contains(edit.toneMode) else {
                throw Failure.invalid("Choose a tone mode from the list.")
            }
            toneIndex = tone
            dtcsIndex = dtcs
            if edit.toneMode == "Cross" {
                guard let found = ChannelParser.crossModes.firstIndex(of: edit.crossMode) else {
                    throw Failure.invalid("Choose a cross mode from the list.")
                }
                crossIndex = found
            }
        }

        // Everything checks out, so write. Each byte keeps the bits we do not change.
        var out = image

        // Frequency and offset are little-endian 32-bit values.
        writeLittleEndian32(&out, base, edit.frequencyHz)
        writeLittleEndian32(&out, base + 4, edit.offsetHz)

        // The band flag, as CHIRP sets it. A split memory is placed by its transmit frequency.
        out[flags] = usedFlag(isSplit ? edit.offsetHz : edit.frequencyHz)

        // Byte 8: the tuning step in bits 3-0, and the split step in bits 7-4. A split memory
        // sets the split step from its transmit frequency. Otherwise that step is kept.
        let splitNibble: UInt8 = isSplit ? UInt8(splitIndex) : (out[base + 8] >> 4)
        out[base + 8] = (splitNibble << 4) | UInt8(stepIndex)

        // Byte 9: mode in bits 6-4, and the narrow bit (bit 3), which CHIRP sets for NFM.
        out[base + 9] = (out[base + 9] & 0x87) | UInt8(modeIndex << 4) | (edit.mode == "NFM" ? 0x08 : 0x00)

        // Byte 10: tone-mode flags in bits 7-4, split in bit 2, duplex in bits 1-0. Bit 3
        // is not known yet, so it is kept. Exactly one tone flag is set, or none.
        let toneFlag: UInt8
        if isDigital {
            toneFlag = out[base + 10] & 0xF0  // keep the tone bits the radio has
        } else {
            switch edit.toneMode {
            case "Tone": toneFlag = 0x80
            case "TSQL": toneFlag = 0x40
            case "DTCS": toneFlag = 0x20
            case "Cross": toneFlag = 0x10
            default: toneFlag = 0x00
            }
        }
        out[base + 10] = (out[base + 10] & 0x08) | toneFlag | (isSplit ? 0x04 : 0x00) | duplexBits

        // Tone fields. Tone and Cross use the repeater tone (byte 11), TSQL the squelch tone
        // (byte 12, bits 5-0), DTCS and Cross the DTCS code (byte 13, bits 6-0).
        if !isDigital {
            if edit.toneMode == "Tone" || edit.toneMode == "Cross" {
                out[base + 11] = UInt8(toneIndex)
            }
            if edit.toneMode == "TSQL" {
                out[base + 12] = (out[base + 12] & 0xC0) | UInt8(toneIndex)
            }
            if edit.toneMode == "DTCS" || edit.toneMode == "Cross" {
                out[base + 13] = (out[base + 13] & 0x80) | UInt8(dtcsIndex)
            }
            if edit.toneMode == "Cross" {
                // Byte 14: cross mode in bits 5-4.
                out[base + 14] = (out[base + 14] & 0xCF) | UInt8(crossIndex << 4)
            }
        }

        // Skip (lockout) is bit 0 of the flags' second byte.
        out[flags + 1] = (out[flags + 1] & 0xFE) | (edit.skip ? 0x01 : 0x00)

        // Name: write only when it changed, so a blank name keeps its original zero bytes.
        let currentName = ChannelParser.decodeName(out[nameAt..<(nameAt + ChannelParser.nameSize)])
        if currentName != edit.name {
            let padded = nameBytes + [UInt8](repeating: 0x20, count: ChannelParser.nameSize - nameBytes.count)
            out.replaceSubrange(nameAt..<(nameAt + ChannelParser.nameSize), with: padded)
        }

        // Call signs and DV code, for a digital memory. A call sign is written only when it changed,
        // so an unchanged one keeps its exact bytes, as the name does.
        if let fields = edit.digital, isDigital {
            writeCall(&out, at: base + 15, before: image, new: fields.urCall)
            writeCall(&out, at: base + 23, before: image, new: fields.rpt1Call)
            writeCall(&out, at: base + 31, before: image, new: fields.rpt2Call)
            // Byte 39: the DV code in bits 6-0. Bit 7 is not known yet, so it is kept.
            out[base + 39] = (out[base + 39] & 0x80) | UInt8(fields.dvCode)
        }

        image = out
    }

    /// Writes a call sign of 8 bytes at `at`, padded with zeros as CHIRP does, but only when it
    /// differs from the call sign in `before`, the image as it was before the edit.
    private static func writeCall(_ out: inout [UInt8], at: Int, before: [UInt8], new: String) {
        let stored = ChannelParser.callText(before[at..<(at + 8)])
        guard stored != new else { return }
        out.replaceSubrange(at..<(at + 8), with: Array(new.utf8) + [UInt8](repeating: 0x00, count: 8 - new.utf8.count))
    }

    private static func writeLittleEndian32(_ bytes: inout [UInt8], _ at: Int, _ value: UInt32) {
        for i in 0..<4 {
            bytes[at + i] = UInt8((value >> (8 * UInt32(i))) & 0xFF)
        }
    }
}
