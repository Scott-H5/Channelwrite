// ChannelImporter reads a CSV of channels, in the column layout CHIRP uses, and stores
// each analog row in the memory its Location names. RepeaterBook's CHIRP export uses
// that layout.
//
// Every row goes through the same checks as the editor, through ChannelWriter.store.
// A row the radio cannot store is left out, and the report says why. DV and DR rows are
// stored with their call signs and DV code. DIG rows are left out, because the radio's DIG
// mode is not mapped.
// Nothing here writes to the radio.

import Foundation

enum ChannelImporter {
    /// What an import did: how many rows were stored, how many overwrote a memory already
    /// in use, and one line for each row that was left out.
    struct Report {
        var stored = 0
        var replaced = 0
        var skipped: [String] = []
        /// The memory numbers that were stored, in file order.
        var storedIndexes: [Int] = []
        /// The location of each stored memory, from the file's Comment column. A memory
        /// with no location has no entry here.
        var locations: [Int: String] = [:]

        /// The report as plain text, for a file the user can read.
        var text: String {
            var lines = ["Stored \(stored) channels, replacing \(replaced) that were already in use.",
                         "The name is the callsign. The location is kept in this app and is not sent to the radio.",
                         "Left out \(skipped.count) rows:"]
            lines += skipped
            return lines.joined(separator: "\n") + "\n"
        }
    }

    enum ImportError: Error, CustomStringConvertible {
        case notCSV
        case missingColumn(String)

        var description: String {
            switch self {
            case .notCSV: return "The file has no header row."
            case .missingColumn(let name): return "The file has no \"\(name)\" column, so it is not in CHIRP's layout."
            }
        }
    }

    /// Why one row was left out. The reason is shown to the user as written.
    private struct RowProblem: Error {
        let reason: String
    }

    /// The columns the importer needs. Name and Comment are optional.
    private static let requiredColumns = ["Location", "Frequency", "Duplex", "Offset", "Tone",
                                          "rToneFreq", "cToneFreq", "DtcsCode", "Mode", "CrossMode"]

    /// Stores every analog row of `csv` into `image`. The image is changed only if the file
    /// has the right columns, so a bad file changes nothing.
    static func importCSV(_ csv: String, into image: inout [UInt8]) throws -> Report {
        let rows = CSVText.rows(csv)
        guard let header = rows.first else { throw ImportError.notCSV }
        var column: [String: Int] = [:]
        for (index, name) in header.enumerated() {
            column[name.trimmingCharacters(in: .whitespaces)] = index
        }
        for name in requiredColumns where column[name] == nil {
            throw ImportError.missingColumn(name)
        }

        var working = image
        var report = Report()
        for (offset, fields) in rows.dropFirst().enumerated() {
            let line = offset + 2  // the header is line 1
            let value: (String) -> String = { name in
                guard let index = column[name], index < fields.count else { return "" }
                return fields[index].trimmingCharacters(in: .whitespaces)
            }
            do {
                let (index, edit, place) = try row(value)
                let wasInUse = working[ChannelParser.flagsOffset(index)] != 0xFF
                try ChannelWriter.store(edit, at: index, in: &working)
                report.stored += 1
                report.storedIndexes.append(index)
                if let place { report.locations[index] = place }
                if wasInUse { report.replaced += 1 }
            } catch let problem as RowProblem {
                report.skipped.append("Row \(line): \(problem.reason)")
            } catch let failure as ChannelWriter.Failure {
                report.skipped.append("Row \(line): \(failure.description)")
            } catch {
                report.skipped.append("Row \(line): \(error)")
            }
        }
        image = working
        return report
    }

    /// Turns one CSV row into the memory index it goes in, the edit to store there, and the
    /// row's location (nil when the row has none).
    private static func row(_ value: (String) -> String) throws -> (Int, ChannelWriter.Edit, String?) {
        // Location: the memory number. The file counts from 1, as the radio does.
        guard let index = Int(value("Location")), index >= 0, index < ChannelParser.regularCount else {
            throw RowProblem(reason: "Location \"\(value("Location"))\" is not a memory number.")
        }

        // DV and DR rows carry call signs. CHIRP writes a DR memory as "DV" with a module letter
        // in the RPT1 call, so a DV row with an 8-character RPT1 call is a repeater (DR) row.
        let csvMode = value("Mode")
        guard csvMode != "DIG" else {
            throw RowProblem(reason: "digital (DIG) memories are not supported.")
        }
        let digital: DigitalFields?
        let mode: String
        if csvMode == "DV" || csvMode == "DR" {
            let rpt1 = value("RPT1CALL")
            mode = csvMode == "DR" || rpt1.count == 8 ? "DR" : "DV"
            guard let dvCode = Int(value("DVCODE").isEmpty ? "0" : value("DVCODE")) else {
                throw RowProblem(reason: "DV code \"\(value("DVCODE"))\" is not a number.")
            }
            digital = DigitalFields(urCall: value("URCALL"), rpt1Call: rpt1, rpt2Call: value("RPT2CALL"), dvCode: dvCode)
        } else {
            mode = csvMode
            digital = nil
        }
        guard digital != nil || ChannelWriter.editableModes.contains(mode) else {
            throw RowProblem(reason: "mode \"\(mode)\" is not supported.")
        }

        let frequencyHz = try hertz(value("Frequency"), what: "Frequency")

        let duplex = value("Duplex")
        guard ["", "+", "-", "split"].contains(duplex) else {
            throw RowProblem(reason: "duplex \"\(duplex)\" is not supported.")
        }
        // For a split row the Offset column is the transmit frequency, not a shift.
        let offsetHz = duplex.isEmpty ? UInt32(0) : try hertz(value("Offset"), what: "Offset")

        // Tones: the file's tone mode must be one the editor has. TSQL keeps its tone in
        // the squelch column; Tone and Cross use the repeater tone. A digital row has no tone.
        var toneMode = ""
        var toneHz = 88.5  // not used unless a tone mode is set; any tone in the list will do
        var dtcsCode = 23
        var crossMode = ""
        if digital == nil {
            toneMode = value("Tone")
            guard ChannelWriter.toneModes.contains(toneMode) else {
                throw RowProblem(reason: "tone mode \"\(toneMode)\" is not supported.")
            }
            switch toneMode {
            case "TSQL": toneHz = try radioTone(value("cToneFreq"))
            case "Tone", "Cross": toneHz = try radioTone(value("rToneFreq"))
            default: break
            }
            if toneMode == "DTCS" || toneMode == "Cross" {
                dtcsCode = try dtcs(value("DtcsCode"))
            }
            if toneMode == "Cross" {
                crossMode = value("CrossMode")
                guard ChannelParser.crossModes.contains(crossMode) else {
                    throw RowProblem(reason: "cross mode \"\(crossMode)\" is not supported.")
                }
            }
        }

        // The radio's name field holds the callsign only. The city goes to LocationStore.
        let edit = ChannelWriter.Edit(name: radioName(callsign(value("Name"))), frequencyHz: frequencyHz,
                                      mode: mode, duplex: duplex, offsetHz: offsetHz, skip: false,
                                      toneMode: toneMode, toneHz: toneHz, dtcsCode: dtcsCode,
                                      crossMode: crossMode, digital: digital)
        let place = value("Comment")
        return (index, edit, place.isEmpty ? nil : place)
    }

    /// The callsign in a Name such as "W3CGT Mount Airy": the text before the first space.
    /// A name with no space is all callsign.
    static func callsign(_ name: String) -> String {
        String(name.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).first ?? "")
    }

    /// A megahertz number, such as "146.520000", in hertz. Must be a real number in range.
    private static func hertz(_ text: String, what: String) throws -> UInt32 {
        guard let mhz = Double(text), mhz > 0 else {
            throw RowProblem(reason: "\(what) \"\(text)\" is not a frequency in megahertz.")
        }
        let hz = (mhz * 1_000_000).rounded()
        guard hz <= Double(UInt32.max) else {
            throw RowProblem(reason: "\(what) \"\(text)\" is out of range.")
        }
        return UInt32(hz)
    }

    /// A tone in hertz, matched to the radio's own tone list. A value that is not in the
    /// list (more than 0.05 Hz away from every entry) is refused.
    private static func radioTone(_ text: String) throws -> Double {
        guard let hz = Double(text),
              let nearest = ChannelParser.tones.min(by: { abs($0 - hz) < abs($1 - hz) }),
              abs(nearest - hz) <= 0.05 else {
            throw RowProblem(reason: "tone \"\(text)\" is not a tone the radio has.")
        }
        return nearest
    }

    /// A DTCS code, written as "023" or "23", must be in the radio's list.
    private static func dtcs(_ text: String) throws -> Int {
        guard let code = Int(text), ChannelParser.dtcsCodes.contains(code) else {
            throw RowProblem(reason: "DTCS code \"\(text)\" is not a code the radio has.")
        }
        return code
    }

    /// The name the radio stores: printable ASCII only, at most 16 characters.
    static func radioName(_ text: String) -> String {
        let plain = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7E }
        return String(String.UnicodeScalarView(plain)).prefix(ChannelParser.nameSize)
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Splits CSV text into rows of fields. Handles quoted fields, commas and line breaks
/// inside quotes, and doubled quotes. Blank lines are dropped.
enum CSVText {
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        // Some spreadsheet exports start with a byte-order mark. It is not part of the first name.
        let chars = Array(text.drop(while: { $0 == "\u{FEFF}" }))
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")  // a doubled quote is one quote
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",":
                    row.append(field)
                    field = ""
                case "\n", "\r\n", "\r":
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                default: field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }
}
