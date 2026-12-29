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

        // 3. Refusals: a DV edit without call signs, a special channel, a bad name, a bad frequency.
        // Make memory 1 digital in a copy (mode bits 6-4 set to DV, index 1) to test that refusal.
        var digital = original
        let memory1 = ChannelParser.memoryOffset(1)
        digital[memory1 + 9] = (digital[memory1 + 9] & 0x8F) | UInt8(ChannelParser.modes.firstIndex(of: "DV")! << 4)
        let refusals: [(String, Int, ChannelWriter.Edit, [UInt8])] = [
            // A DV edit needs call signs, which are checked before anything is written.
            ("DV edit without call signs", 1, ChannelWriter.Edit(name: "X", frequencyHz: 146_520_000, mode: "DV", duplex: "",
                                                                  offsetHz: 0, skip: false, toneMode: "", toneHz: 88.5,
                                                                  dtcsCode: 23, crossMode: "", digital: nil), digital),
            ("DV call sign of 9 characters", 1, ChannelWriter.Edit(name: "X", frequencyHz: 146_520_000, mode: "DV", duplex: "",
                                                                    offsetHz: 0, skip: false, toneMode: "", toneHz: 88.5,
                                                                    dtcsCode: 23, crossMode: "",
                                                                    digital: DigitalFields(urCall: "ABCDEFGHI", rpt1Call: "", rpt2Call: "", dvCode: 1)), digital),
            ("DV code of 100", 1, ChannelWriter.Edit(name: "X", frequencyHz: 146_520_000, mode: "DV", duplex: "",
                                                      offsetHz: 0, skip: false, toneMode: "", toneHz: 88.5,
                                                      dtcsCode: 23, crossMode: "",
                                                      digital: DigitalFields(urCall: "CQCQCQ", rpt1Call: "", rpt2Call: "", dvCode: 100)), digital),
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
        // A digital memory moves with its call signs, because its whole record moves. Moving it
        // there and back must give the original image.
        if let digital = (0..<ChannelParser.regularCount).first(where: { used($0) && !movable($0) }) {
            var moved = original
            let neighbour = digital == 0 ? 1 : digital - 1
            do {
                try ChannelWriter.swap(digital, neighbour, in: &moved)
                try ChannelWriter.swap(digital, neighbour, in: &moved)
                print(moved == original ? "PASS a digital memory moves and moves back unchanged" : "FAIL digital move and move back changed \(changedBytes(original, moved).count) bytes")
                if moved != original { failures += 1 }
            } catch {
                print("FAIL digital move refused: \(error)")
                failures += 1
            }
        } else {
            print("SKIP digital move test: no digital memory in this file")
        }

        // Special channels the app writes: VHF Call (A) at a new frequency and name. The plan must list
        // it, write only its blocks (no refused blocks), and leave the regular memories alone.
        var callPlan = original
        do {
            try ChannelWriter.applySpecial(name: "CALLTEST", frequencyHz: 144_010_000, to: 1131, in: &callPlan)
            let plan = UploadPlan.make(radio: original, working: callPlan, base: original)
            let ok = plan.specialChanged == [1131] && plan.memories.isEmpty && plan.refusedBlocks.isEmpty
                && plan.unexpectedBytes.isEmpty && !plan.blocks.isEmpty
            print(ok ? "PASS a call channel change plans as writable, in blocks \(plan.blocks)" : "FAIL call channel plan: special \(plan.specialChanged), refused \(plan.refusedBlocks), unexpected \(plan.unexpectedBytes.count)")
            if !ok { failures += 1 }
        } catch {
            print("FAIL call channel edit refused: \(error)")
            failures += 1
        }

        // Scan edges: Lower00 and Upper00 start empty in this radio. Setting them to 146.225 and 147.210 MHz
        // must read back, plan as writable in their own blocks, and change no regular memory.
        var edges = original
        do {
            try ChannelWriter.setScanEdge(frequencyHz: 146_225_000, to: 1000, in: &edges)
            try ChannelWriter.setScanEdge(frequencyHz: 147_210_000, to: 1001, in: &edges)
            let channels = ChannelParser.channels(from: edges)
            let lower = channels.first { $0.index == 1000 }
            let upper = channels.first { $0.index == 1001 }
            let plan = UploadPlan.make(radio: original, working: edges, base: original)
            let ok = lower?.label == "Lower00" && lower?.frequencyHz == 146_225_000 && lower?.mode == "FM"
                && upper?.label == "Upper00" && upper?.frequencyHz == 147_210_000
                && plan.specialChanged == [1000, 1001] && plan.memories.isEmpty && plan.refusedBlocks.isEmpty
                && plan.unexpectedBytes.isEmpty && !plan.blocks.isEmpty
            print(ok ? "PASS scan edges set to 146.225 and 147.210 MHz, plan writable in blocks \(plan.blocks)" : "FAIL scan edges: lower \(String(describing: lower?.frequencyHz)), upper \(String(describing: upper?.frequencyHz)), plan special \(plan.specialChanged), refused \(plan.refusedBlocks), unexpected \(plan.unexpectedBytes.count)")
            if !ok { failures += 1 }
        } catch {
            print("FAIL scan edge refused: \(error)")
            failures += 1
        }

        // Priority: empty on this radio. Setting it to 146.520 MHz must plan as one writable special.
        var priority = original
        do {
            try ChannelWriter.setScanEdge(frequencyHz: 146_520_000, to: 1100, in: &priority)
            let plan = UploadPlan.make(radio: original, working: priority, base: original)
            let read = ChannelParser.channels(from: priority).first { $0.index == 1100 }
            let ok = read?.label == "Priority" && read?.frequencyHz == 146_520_000 && plan.specialChanged == [1100]
                && plan.memories.isEmpty && plan.refusedBlocks.isEmpty && plan.unexpectedBytes.isEmpty && !plan.blocks.isEmpty
            print(ok ? "PASS priority channel can be set and plans as writable in blocks \(plan.blocks)" : "FAIL priority: read \(String(describing: read?.frequencyHz)), special \(plan.specialChanged), refused \(plan.refusedBlocks)")
            if !ok { failures += 1 }
        } catch {
            print("FAIL priority refused: \(error)")
            failures += 1
        }

        // DV call channels: VHF Call (D) takes new call signs and a DV code, and reads them back.
        // Refused: a DV code of 100, and call signs on a weather channel.
        var dvCall = original
        let dvCallFields = DigitalFields(urCall: "CQCQCQ", rpt1Call: "", rpt2Call: "", dvCode: 5)
        do {
            try ChannelWriter.applySpecial(name: "DVCALL", frequencyHz: 144_000_000, digital: dvCallFields, to: 1132, in: &dvCall)
            let read = ChannelParser.channels(from: dvCall).first { $0.index == 1132 }
            let plan = UploadPlan.make(radio: original, working: dvCall, base: original)
            let ok = read?.name == "DVCALL" && read?.digital == dvCallFields
                && plan.specialChanged == [1132] && plan.refusedBlocks.isEmpty && plan.memories.isEmpty
            print(ok ? "PASS VHF Call (D) takes call signs and a DV code, and plans as writable in blocks \(plan.blocks)" : "FAIL VHF Call (D): read \(String(describing: read?.digital)), special \(plan.specialChanged), refused \(plan.refusedBlocks)")
            if !ok { failures += 1 }
        } catch {
            print("FAIL VHF Call (D) edit refused: \(error)")
            failures += 1
        }
        var refusedDV = original
        let badCode = DigitalFields(urCall: "CQCQCQ", rpt1Call: "", rpt2Call: "", dvCode: 100)
        var weatherCalls = original
        do {
            try ChannelWriter.applySpecial(name: "X", frequencyHz: 144_000_000, digital: badCode, to: 1132, in: &refusedDV)
            print("FAIL DV code 100 on a call channel was accepted")
            failures += 1
        } catch {
            print(refusedDV == original ? "PASS DV code 100 refused on a call channel and changed nothing" : "FAIL refused DV edit changed the image")
            if refusedDV != original { failures += 1 }
        }
        do {
            try ChannelWriter.applySpecial(name: "X", frequencyHz: 162_550_000, digital: dvCallFields, to: 1101, in: &weatherCalls)
            print("FAIL call signs on a weather channel were accepted")
            failures += 1
        } catch {
            print(weatherCalls == original ? "PASS call signs refused on a weather channel" : "FAIL refused call signs changed the image")
            if weatherCalls != original { failures += 1 }
        }

        // Digital memories: a DV edit writes its call signs and DV code, and reads them back.
        // Memory 1 is the DV copy made in the refusal checks above.
        let dvFields = DigitalFields(urCall: "CQCQCQ", rpt1Call: "W1ABC  B", rpt2Call: "W1ABC  G", dvCode: 12)
        var dvImage = digital
        let dvEdit = ChannelWriter.Edit(name: "DVTEST", frequencyHz: 146_520_000, mode: "DV", duplex: "", offsetHz: 0,
                                        skip: false, toneMode: "", toneHz: 88.5, dtcsCode: 23, crossMode: "", digital: dvFields)
        do {
            try ChannelWriter.apply(dvEdit, to: 1, in: &dvImage)
            let read = ChannelParser.channels(from: dvImage).first { $0.index == 1 }
            let ok = read?.mode == "DV" && read?.digital == dvFields && read?.name == "DVTEST"
            print(ok ? "PASS DV edit reads back its call signs and DV code" : "FAIL DV edit read back as \(String(describing: read?.digital))")
            if !ok { failures += 1 }
            let own = [ChannelParser.flagsOffset(1)..<(ChannelParser.flagsOffset(1) + 4),
                       ChannelParser.memoryOffset(1)..<(ChannelParser.memoryOffset(1) + ChannelParser.memorySize),
                       ChannelParser.nameOffset(1)..<(ChannelParser.nameOffset(1) + ChannelParser.nameSize)]
            let stray = changedBytes(digital, dvImage).filter { i in !own.contains { $0.contains(i) } }
            print(stray.isEmpty ? "PASS DV edit changes only memory 1's flags, record and name" : "FAIL DV edit changed \(stray.count) bytes elsewhere")
            if !stray.isEmpty { failures += 1 }
            // Writing a DV memory back unchanged must keep every byte, including its call sign padding.
            var same = dvImage
            if let current = ChannelParser.channels(from: dvImage).first(where: { $0.index == 1 }) {
                try ChannelWriter.apply(ChannelWriter.Edit(current), to: 1, in: &same)
            }
            print(same == dvImage ? "PASS unchanged DV memory keeps every byte" : "FAIL unchanged DV memory changed \(changedBytes(dvImage, same).count) bytes")
            if same != dvImage { failures += 1 }
        } catch {
            print("FAIL DV edit refused: \(error)")
            failures += 1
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

        // Upload plan: an unchanged image gives an empty plan; an edited name gives one changed
        // memory, in the blocks that hold it; a byte outside the edited memories is flagged; and a
        // change made on the radio since the last read is flagged as a base mismatch.
        let unchanged = UploadPlan.make(radio: original, working: original, base: original)
        print(unchanged == UploadPlan.Result() ? "PASS unchanged image gives an empty plan" : "FAIL unchanged plan: \(unchanged)")
        if unchanged != UploadPlan.Result() { failures += 1 }

        if let memory = (0..<ChannelParser.regularCount).first(where: { original[ChannelParser.flagsOffset($0)] != 0xFF }) {
            var renamed = original
            let edit = ChannelWriter.Edit(ChannelParser.channels(from: original).first { $0.index == memory }!)
            var changedEdit = edit
            changedEdit.name = "PLAN TEST"
            try? ChannelWriter.apply(changedEdit, to: memory, in: &renamed)
            let plan = UploadPlan.make(radio: original, working: renamed, base: original)
            let nameBlock = ChannelParser.nameOffset(memory) / MemoryDownload.blockSize
            let ok = plan.memories == [UploadPlan.MemoryChange(index: memory, kind: "changed")]
                && plan.blocks.contains(nameBlock) && plan.unexpectedBytes.isEmpty && plan.changedSinceRead.isEmpty
            print(ok ? "PASS one renamed memory is planned as changed, in its block" : "FAIL renamed plan: \(plan)")
            if !ok { failures += 1 }

            // A settings byte changed on the radio: listed as radio-only, never written, no warning.
            var moved = original
            moved[0x1060] = moved[0x1060] == 0x01 ? 0x02 : 0x01
            let settings = UploadPlan.make(radio: moved, working: renamed, base: original)
            let settingsOK = settings.radioOnlyBlocks.contains(0x1060 / MemoryDownload.blockSize)
                && !settings.blocks.contains(0x1060 / MemoryDownload.blockSize)
                && settings.changedSinceRead.isEmpty && !settings.unexpectedBytes.isEmpty
            print(settingsOK ? "PASS a settings byte changed on the radio is radio-only, with no warning" : "FAIL settings plan: \(settings)")
            if !settingsOK { failures += 1 }

            // A memory changed on the radio after the last read: the warning names its block.
            var radioSide = original
            var radioEdit = edit
            radioEdit.name = "RADIO SIDE"
            try? ChannelWriter.apply(radioEdit, to: memory, in: &radioSide)
            let memoryMoved = UploadPlan.make(radio: radioSide, working: renamed, base: original)
            let warnOK = memoryMoved.changedSinceRead.contains(nameBlock) && memoryMoved.refusedBlocks.isEmpty
            print(warnOK ? "PASS a memory changed on the radio since the last read is flagged" : "FAIL memory warning: \(memoryMoved)")
            if !warnOK { failures += 1 }
        } else {
            print("SKIP plan test: no used memory in this file")
        }

        // Upload safety, without a radio: a block CHIRP never writes is refused before the port is
        // used, and the read-back comparison finds a block that does not match.
        let refusedWrite: Bool = {
            do {
                try MemoryUpload.run(on: SerialPort(path: "/dev/null"), image: original, blocks: [MemoryUpload.lastWritableBlock + 1])
                return false
            } catch {
                return true
            }
        }()
        print(refusedWrite ? "PASS a block the app never writes is refused before the radio is used" : "FAIL a forbidden block was accepted")
        if !refusedWrite { failures += 1 }
        var readBack = original
        readBack[3 * MemoryDownload.blockSize] ^= 0x01
        let mismatched = MemoryUpload.mismatches(readBack: readBack, written: original, blocks: [2, 3])
        print(mismatched == [3] ? "PASS read-back finds the block that does not match" : "FAIL read-back mismatches: \(mismatched)")
        if mismatched != [3] { failures += 1 }

        // Special channels: a weather channel's name and frequency change, and nothing else does;
        // an FM call channel's name lands in its shifted slot; scan edges are refused; and the plan
        // flags any special-channel change, so it cannot be written yet.
        if let wx = ChannelWriter.specialLabel(1101), wx == "WX1", original[ChannelParser.flagsOffset(1101)] != 0xFF {
            var special = original
            try? ChannelWriter.applySpecial(name: "WXTEST", frequencyHz: 162_450_000, to: 1101, in: &special)
            let read = ChannelParser.channels(from: special).first { $0.index == 1101 }
            let recordBefore = Array(original[ChannelParser.memoryOffset(1101)..<(ChannelParser.memoryOffset(1101) + 40)])
            let recordAfter = Array(special[ChannelParser.memoryOffset(1101)..<(ChannelParser.memoryOffset(1101) + 40)])
            let changedBytes = (0..<40).filter { recordBefore[$0] != recordAfter[$0] }
            let wxOK = read?.name == "WXTEST" && read?.frequencyHz == 162_450_000
                && changedBytes.allSatisfy({ $0 <= 3 || $0 == 8 })  // frequency bytes, and the step bits
            print(wxOK ? "PASS weather channel: name and frequency change, the rest of its record stays" : "FAIL weather channel: \(String(describing: read)) changed \(changedBytes)")
            if !wxOK { failures += 1 }

            let flagged = UploadPlan.make(radio: original, working: special, base: original)
            print(flagged.specialChanged == [1101] ? "PASS the plan lists the weather channel change, and it is writable" : "FAIL plan special changes: \(flagged.specialChanged)")
            if flagged.specialChanged != [1101] { failures += 1 }

            var scanEdge = original
            let refused: Bool = {
                do { try ChannelWriter.applySpecial(name: "X", frequencyHz: 146_000_000, to: 1000, in: &scanEdge); return false } catch { return true }
            }()
            print(refused ? "PASS a scan edge is refused: it is read only for now" : "FAIL a scan edge was accepted")
            if !refused { failures += 1 }
        } else {
            print("SKIP special channel tests: no weather channel in this file")
        }
        if let call = (ChannelParser.regularCount..<(ChannelParser.regularCount + ChannelParser.specialLabels.count))
            .first(where: { ChannelWriter.specialLabel($0) == "VHF Call (A)" }), original[ChannelParser.flagsOffset(call)] != 0xFF {
            var special = original
            try? ChannelWriter.applySpecial(name: "CALLTEST", frequencyHz: 146_520_000, to: call, in: &special)
            let slot = ChannelWriter.nameSlot(call)
            let nameText = ChannelParser.decodeName(special[ChannelParser.nameOffset(slot)..<(ChannelParser.nameOffset(slot) + 16)])
            print(nameText == "CALLTEST" && slot == call + 5 ? "PASS call channel name is stored five slots on, as CHIRP does" : "FAIL call channel name: \(nameText) at slot \(slot)")
            if !(nameText == "CALLTEST" && slot == call + 5) { failures += 1 }
        } else {
            print("SKIP call channel test: no FM call channel in this file")
        }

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
