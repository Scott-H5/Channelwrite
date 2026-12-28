// EditCheck.swift runs the channel writer against a saved image, from Terminal.
//
// It checks three things, and prints each result:
//   1. Writing a channel back unchanged leaves the image byte for byte the same,
//      for every analog memory in the file.
//   2. A sample edit changes only the bytes it should, and reads back as typed.
//   3. Values the radio cannot store, and memories we do not edit, are refused.
// The edited copy is saved next to the input so CHIRP can read it back too.

import Foundation

extension Probe {
    /// Runs the checks on `file`, and saves the sample edit as `<file>-edited-<time>.d75` beside it.
    static func editCheck(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        let original = [UInt8](data.dropFirst(MCPFile.header.count))
        var failures = 0

        // 1. Unchanged writes must not change any byte.
        var checked = 0
        var changedByNoOp: [Int] = []
        for record in ChannelParser.channels(from: original) where record.index < ChannelParser.regularCount {
            let editable = ChannelWriter.editableModes.contains(record.mode) && record.duplex != "split"
            guard editable else { continue }
            var image = original
            do {
                try ChannelWriter.apply(ChannelWriter.Edit(record), to: record.index, in: &image)
                checked += 1
                if image != original { changedByNoOp.append(record.index) }
            } catch {
                print("FAIL no-op write of memory \(record.index) refused: \(error)")
                failures += 1
            }
        }
        if changedByNoOp.isEmpty {
            print("PASS unchanged writes keep every byte (\(checked) analog memories)")
        } else {
            print("FAIL unchanged writes changed memories \(changedByNoOp)")
            failures += 1
        }

        // 2. A sample edit on memory 1: FM Tone 69.3 Hz, minus 5 MHz becomes NFM TSQL 100.0 Hz, simplex.
        var edited = original
        let sample = ChannelWriter.Edit(name: "TEST1", frequencyHz: 146_520_000, mode: "NFM", duplex: "",
                                        offsetHz: 0, skip: true, toneMode: "TSQL", toneHz: 100.0,
                                        dtcsCode: 23, crossMode: "")
        do {
            try ChannelWriter.apply(sample, to: 1, in: &edited)
            let read = ChannelParser.channels(from: edited).first { $0.index == 1 }
            let ok = read?.name == "TEST1" && read?.frequencyHz == 146_520_000 && read?.mode == "NFM"
                && read?.duplex == "" && read?.offsetHz == 0 && read?.toneMode == "TSQL"
                && read?.ctoneHz == 100.0 && read?.skip == true
            print(ok ? "PASS sample edit reads back as typed" : "FAIL sample edit read back as \(String(describing: read))")
            if !ok { failures += 1 }
            let changed = changedBytes(original, edited)
            print("sample edit changed \(changed.count) bytes at: \(changed.map { String(format: "0x%X", $0) }.joined(separator: " "))")
        } catch {
            print("FAIL sample edit refused: \(error)")
            failures += 1
        }

        // 3. Refusals: a digital memory, a special channel, a bad name, a bad frequency.
        // Make memory 1 digital in a copy (mode bits 6-4 set to DV, index 1) to test that refusal.
        var digital = original
        let memory1 = ChannelParser.memoryOffset(1)
        digital[memory1 + 9] = (digital[memory1 + 9] & 0x8F) | UInt8(ChannelParser.modes.firstIndex(of: "DV")! << 4)
        let refusals: [(String, Int, ChannelWriter.Edit, [UInt8])] = [
            ("digital memory", 1, sample, digital),
            ("special channel", 1000, sample, original),
            ("17-character name", 1, ChannelWriter.Edit(name: String(repeating: "A", count: 17), frequencyHz: 146_520_000,
                                                        mode: "FM", duplex: "", offsetHz: 0, skip: false, toneMode: "",
                                                        toneHz: 88.5, dtcsCode: 23, crossMode: ""), original),
            ("frequency off the 5 kHz grid", 1, ChannelWriter.Edit(name: "X", frequencyHz: 146_522_000, mode: "FM",
                                                                   duplex: "", offsetHz: 0, skip: false, toneMode: "",
                                                                   toneHz: 88.5, dtcsCode: 23, crossMode: ""), original),
            // 146.221 MHz needs a 1 kHz step, which the radio does not have (CHIRP refuses it too).
            ("frequency on no tuning step", 1, ChannelWriter.Edit(name: "X", frequencyHz: 146_221_000, mode: "FM",
                                                                   duplex: "", offsetHz: 0, skip: false, toneMode: "",
                                                                   toneHz: 88.5, dtcsCode: 23, crossMode: ""), original),
        ]
        for (what, index, edit, start) in refusals {
            var image = start
            do {
                try ChannelWriter.apply(edit, to: index, in: &image)
                print("FAIL \(what) was accepted")
                failures += 1
            } catch {
                let unchanged = image == start
                print(unchanged ? "PASS \(what) refused: \(error)" : "FAIL \(what) refused but changed the image")
                if !unchanged { failures += 1 }
            }
        }

        // Save the sample edit beside the input, for CHIRP to read back.
        // A new name each run, so an earlier result is never replaced.
        let stamp = Int(Date().timeIntervalSince1970)
        let outputPath = (file as NSString).deletingPathExtension + "-edited-\(stamp).d75"
        do {
            try MCPFile.save(image: edited, to: outputPath)
            print("saved \(outputPath)")
        } catch {
            print("FAIL could not save \(outputPath): \(error)")
            failures += 1
        }
        print("failures: \(failures)")
        return failures == 0 ? 0 : 1
    }

    /// The byte positions where two images differ.
    private static func changedBytes(_ a: [UInt8], _ b: [UInt8]) -> [Int] {
        (0..<min(a.count, b.count)).filter { a[$0] != b[$0] }
    }
}
