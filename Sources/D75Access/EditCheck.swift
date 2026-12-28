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
            let editable = ChannelWriter.editableModes.contains(record.mode)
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

        // 4. Split memories, and storing a new memory into an empty one.
        var split = original
        let splitEdit = ChannelWriter.Edit(name: "SPLIT", frequencyHz: 146_520_000, mode: "FM", duplex: "split",
                                           offsetHz: 146_640_000, skip: false, toneMode: "", toneHz: 88.5,
                                           dtcsCode: 23, crossMode: "")
        do {
            try ChannelWriter.apply(splitEdit, to: 1, in: &split)
            let read = ChannelParser.channels(from: split).first { $0.index == 1 }
            let ok = read?.duplex == "split" && read?.frequencyHz == 146_520_000 && read?.offsetHz == 146_640_000
                && (split[ChannelParser.memoryOffset(1) + 10] & 0x04) != 0
            print(ok ? "PASS split memory reads back as typed (TX frequency in the offset)" : "FAIL split read back as \(String(describing: read))")
            if !ok { failures += 1 }
        } catch {
            print("FAIL split edit refused: \(error)")
            failures += 1
        }

        if let empty = (0..<ChannelParser.regularCount).first(where: { original[ChannelParser.flagsOffset($0)] == 0xFF }) {
            var stored = original
            let storeEdit = ChannelWriter.Edit(name: "STORED", frequencyHz: 145_230_000, mode: "NFM", duplex: "-",
                                               offsetHz: 600_000, skip: false, toneMode: "Tone", toneHz: 123.0,
                                               dtcsCode: 23, crossMode: "")
            do {
                try ChannelWriter.store(storeEdit, at: empty, in: &stored)
                let read = ChannelParser.channels(from: stored).first { $0.index == empty }
                let ok = read?.name == "STORED" && read?.frequencyHz == 145_230_000 && read?.duplex == "-"
                    && read?.offsetHz == 600_000 && read?.mode == "NFM" && read?.rtoneHz == 123.0
                    && (stored[ChannelParser.memoryOffset(empty) + 14] & 0x0C) == 0x0C
                    && (stored[ChannelParser.memoryOffset(empty) + 9] & 0x08) != 0
                print(ok ? "PASS new memory \(empty) stored and read back" : "FAIL store read back as \(String(describing: read))")
                if !ok { failures += 1 }
            } catch {
                print("FAIL store refused: \(error)")
                failures += 1
            }
            var refused = original
            let badEdit = ChannelWriter.Edit(name: "BAD", frequencyHz: 146_221_000, mode: "FM", duplex: "",
                                             offsetHz: 0, skip: false, toneMode: "", toneHz: 88.5,
                                             dtcsCode: 23, crossMode: "")
            do {
                try ChannelWriter.store(badEdit, at: empty, in: &refused)
                print("FAIL store accepted 146.221 MHz")
                failures += 1
            } catch {
                print(refused == original ? "PASS store refused 146.221 MHz and changed nothing" : "FAIL store changed the image on refusal")
                if refused != original { failures += 1 }
            }
        } else {
            print("SKIP store test: no empty regular memory in this file")
        }

        // Moves: a swap moves a channel's flags, record and name to its new number, and a
        // second swap puts everything back, so the image must match the original byte for byte.
        func movable(_ index: Int) -> Bool {
            if original[ChannelParser.flagsOffset(index)] == 0xFF { return true }
            let mode = Int((original[ChannelParser.memoryOffset(index) + 9] >> 4) & 0x07)
            return mode < ChannelParser.modes.count && ChannelWriter.editableModes.contains(ChannelParser.modes[mode])
        }
        func used(_ index: Int) -> Bool { original[ChannelParser.flagsOffset(index)] != 0xFF }
        if let s = (0..<(ChannelParser.regularCount - 1)).first(where: { movable($0) && movable($0 + 1) && (used($0) || used($0 + 1)) }) {
            var moved = original
            do {
                try ChannelWriter.swap(s, s + 1, in: &moved)
                // The channel at s is now at s+1: its flags, record and name came with it.
                let came = [(ChannelParser.flagsOffset(s), ChannelParser.flagsOffset(s + 1), 4),
                            (ChannelParser.memoryOffset(s), ChannelParser.memoryOffset(s + 1), ChannelParser.memorySize),
                            (ChannelParser.nameOffset(s), ChannelParser.nameOffset(s + 1), ChannelParser.nameSize)]
                    .allSatisfy { from, to, count in
                        Array(moved[to..<(to + count)]) == Array(original[from..<(from + count)])
                    }
                print(came ? "PASS move carries flags, record and name to memory \(s + 1)" : "FAIL move did not carry the channel to memory \(s + 1)")
                if !came { failures += 1 }
                try ChannelWriter.swap(s, s + 1, in: &moved)
                print(moved == original ? "PASS move and move back give the original image" : "FAIL move and move back changed \(changedBytes(original, moved).count) bytes")
                if moved != original { failures += 1 }
            } catch {
                print("FAIL move refused: \(error)")
                failures += 1
            }
        } else {
            print("SKIP move test: no neighbouring pair of analog or empty memories")
        }
        if let digital = (0..<ChannelParser.regularCount).first(where: { used($0) && !movable($0) }) {
            var refused = original
            let neighbour = digital == 0 ? 1 : digital - 1
            do {
                try ChannelWriter.swap(digital, neighbour, in: &refused)
                print("FAIL move accepted digital memory \(digital)")
                failures += 1
            } catch {
                print(refused == original ? "PASS move refused digital memory \(digital) and changed nothing" : "FAIL refused move changed the image")
                if refused != original { failures += 1 }
            }
        } else {
            print("SKIP digital move test: no digital memory in this file")
        }

        // Suggested offsets: the usual size for each band in each region, and none where
        // the region sets none.
        let offsetCases: [(OffsetRegion, UInt32, UInt32?)] = [
            (.northAmerica, 146_520_000, 600_000), (.europe, 146_520_000, 600_000),
            (.northAmerica, 446_000_000, 5_000_000), (.europe, 446_000_000, 7_600_000),
            (.northAmerica, 223_500_000, 1_600_000), (.europe, 223_500_000, nil),
            (.northAmerica, 52_525_000, 1_000_000), (.northAmerica, 300_000_000, nil),
            (.none, 146_520_000, nil),
        ]
        let offsetFailures = offsetCases.filter { $0.0.suggestedOffsetHz(for: $0.1) != $0.2 }
        print(offsetFailures.isEmpty ? "PASS suggested offsets match each region's bands" : "FAIL suggested offsets: \(offsetFailures)")
        if !offsetFailures.isEmpty { failures += 1 }

        // The Custom offsets sheet accepts 5 kHz multiples and empty fields, and says why it refuses the rest.
        let names = ["6 m", "2 m", "1.25 m", "70 cm"]
        let good = CustomOffsetsSheet.parse(["1.000", "0.600", "", "5.000"], names: names)
        let bad = CustomOffsetsSheet.parse(["1.000", "0.601", "", ""], names: names)
        let parsed = good.values == [1_000_000, 600_000, nil, 5_000_000] && good.problem == nil
            && bad.problem == "2 m must be a multiple of 0.005 MHz, up to 100 MHz, such as 0.600."
        print(parsed ? "PASS custom offsets accept 5 kHz steps and refuse others" : "FAIL custom offsets parse: \(good) \(bad)")
        if !parsed { failures += 1 }

        // Opening a file gives back the same image it was read from.
        do {
            let reread = try MCPFile.load(from: file)
            print(reread == original ? "PASS opening the file gives back its image" : "FAIL opened image differs")
            if reread != original { failures += 1 }
        } catch {
            print("FAIL could not open \(file): \(error)")
            failures += 1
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
