// WriteTest is the write test agreed on 2026-12-28. It is run only from Terminal, with
// --write-test <port> --yes [--memories N], and only when the operator asks for it.
//
// It does this, in order, and stops at the first failure:
//   1. reads the radio and saves a backup;
//   2. renames the first N analog memories (TESTM1, TESTM2, ...) and, for Tone memories,
//      sets the repeater tone to 100.0 Hz, in a copy;
//   3. plans the write, and refuses unless the plan is exactly those N memories, changed;
//   4. writes the planned blocks, then reads the radio back and compares;
//   5. restores the original names from the backup, writes them, and reads back again.
// The radio is left as it was, except for the names, if the last step succeeds.

import Foundation

enum WriteTest {
    /// `pick` names the memories to test. When it is nil, the first `count` analog memories are used.
    static func run(path: String, count: Int = 1, pick: [Int]? = nil) -> Int32 {
        do {
            // 1. Read the radio and keep the backup.
            let read = try RadioDownloader.download(path: path) { _, _ in }
            let before = read.image
            print("Read \(read.identity.model). Backup: \(read.backupPath ?? "none")")

            // 2. Rename the first `count` analog memories in a copy of the image.
            let channels = ChannelParser.channels(from: before)
            let analog = channels.filter { $0.index < ChannelParser.regularCount && ChannelWriter.editableModes.contains($0.mode) }
            let targets: [ChannelRecord]
            if let pick {
                targets = pick.compactMap { number in analog.first { $0.index == number } }
                guard targets.count == pick.count else {
                    print("Memories \(pick) must all be used analog memories. Nothing was written.")
                    return 1
                }
            } else {
                targets = Array(analog.prefix(count))
                guard targets.count == count else {
                    print("Only \(targets.count) analog memories are available; \(count) were asked for.")
                    return 1
                }
            }
            var working = before
            for (number, channel) in targets.enumerated() {
                var edit = ChannelWriter.Edit(channel)
                edit.name = "TESTM\(number + 1)"
                // A tone change moves the memory's record as well as its name, so the write
                // covers the record's blocks too. 100.0 Hz is in the radio's tone list.
                if channel.toneMode == "Tone" { edit.toneHz = 100.0 }
                try ChannelWriter.apply(edit, to: channel.index, in: &working)
            }
            let memories = targets.map(\.index)

            // 3. Plan the write, and require exactly these memories.
            let plan = UploadPlan.make(radio: before, working: working, base: before)
            print(UploadPlan.text(plan))
            guard plan.memories == memories.map({ UploadPlan.MemoryChange(index: $0, kind: "changed") }),
                  plan.refusedBlocks.isEmpty, plan.changedSinceRead.isEmpty, plan.specialChanged.isEmpty,
                  !plan.blocks.isEmpty else {
                print("Stopped: the plan is not exactly the renamed memories. Nothing was written.")
                return 1
            }
            print("Test memories: \(memories). Writing blocks \(plan.blocks).")

            // 4. Write, then read back.
            try write(path: path, image: working, blocks: plan.blocks)
            let afterWrite = try RadioDownloader.download(path: path) { _, _ in }.image
            let bad = MemoryUpload.mismatches(readBack: afterWrite, written: working, blocks: plan.blocks)
            guard bad.isEmpty else {
                print("Read-back did not match in blocks \(bad). Restoring the backup next.")
                return try restore(path: path, to: before, after: afterWrite, memories: memories)
            }
            print("Read back: all \(plan.blocks.count) blocks match what was written.")

            // 5. Restore the original names.
            return try restore(path: path, to: before, after: afterWrite, memories: memories)
        } catch {
            print("Test failed: \(error). The radio may hold a mix of old and new memories. Use the backup printed above to restore.")
            return 1
        }
    }

    /// Restores the radio from a backup file: plans writing the backup's memories back, writes only
    /// the planned blocks, reads back, and checks the names of the memories that changed.
    static func restoreFromBackup(path: String, backupPath: String) -> Int32 {
        do {
            let original = try MCPFile.load(from: backupPath)
            let current = try RadioDownloader.download(path: path) { _, _ in }.image
            let plan = UploadPlan.make(radio: current, working: original, base: current)
            print(UploadPlan.text(plan))
            guard plan.refusedBlocks.isEmpty, !plan.blocks.isEmpty else {
                print("Restore stopped: nothing to write, or the plan refuses it. Nothing was written.")
                return plan.blocks.isEmpty ? 0 : 1
            }
            try write(path: path, image: original, blocks: plan.blocks)
            let final = try RadioDownloader.download(path: path) { _, _ in }.image
            let bad = MemoryUpload.mismatches(readBack: final, written: original, blocks: plan.blocks)
            let names = plan.memories.map(\.index).allSatisfy { index in
                ChannelParser.channels(from: final).first { $0.index == index }?.name
                    == ChannelParser.channels(from: original).first { $0.index == index }?.name
            }
            if bad.isEmpty && names {
                print("Restored from \(backupPath): \(plan.blocks.count) blocks written and read back.")
                return 0
            }
            print("Restore did not fully match (blocks \(bad)). Use Plan Restore in the window.")
            return 1
        } catch {
            print("Restore failed: \(error)")
            return 1
        }
    }

    /// Writes the planned blocks of `image`, the same way the window's Write to Radio button does.
    private static func write(path: String, image: [UInt8], blocks: [Int]) throws {
        let port = try RadioSession.openWithRetry(path: path)
        defer { port.close() }
        _ = try RadioSession.identify(on: port)
        try MemoryUpload.run(on: port, image: image, blocks: blocks) { done, total in
            print("Wrote block \(done) of \(total)")
        }
    }

    /// Plans and writes the original image back, then reads the radio and checks the memory's name.
    private static func restore(path: String, to original: [UInt8], after current: [UInt8], memories: [Int]) throws -> Int32 {
        let plan = UploadPlan.make(radio: current, working: original, base: current)
        print("Restore plan: \(plan.blocks.count) blocks, memories \(plan.memories.map { "\($0.index) \($0.kind)" }).")
        guard plan.refusedBlocks.isEmpty, !plan.blocks.isEmpty else {
            print("Restore stopped: the restore plan is not one that can be written. Restore from the backup in the window.")
            return 1
        }
        try write(path: path, image: original, blocks: plan.blocks)
        let final = try RadioDownloader.download(path: path) { _, _ in }.image
        let bad = MemoryUpload.mismatches(readBack: final, written: original, blocks: plan.blocks)
        let namesBack = memories.allSatisfy { index in
            ChannelParser.channels(from: final).first { $0.index == index }?.name
                == ChannelParser.channels(from: original).first { $0.index == index }?.name
        }
        if bad.isEmpty && namesBack {
            print("Restored: memories \(memories) have their original names again, and all \(plan.blocks.count) blocks match the backup.")
            return 0
        }
        print("Restore did not fully match (blocks \(bad), names back: \(namesBack)). Use Plan Restore in the window, with the backup.")
        return 1
    }

    /// The digital write test (2026-12-28). It changes one analog memory to DV with test call
    /// signs, writes only that memory's blocks, reads the radio back and checks the call signs,
    /// then restores the original memory from the backup. Run only with --digital-test --yes.
    static func runDigital(path: String, memory: Int) -> Int32 {
        do {
            // 1. Read the radio and keep the backup.
            let read = try RadioDownloader.download(path: path) { _, _ in }
            let before = read.image
            print("Read \(read.identity.model). Backup: \(read.backupPath ?? "none")")

            // 2. The memory must be a used analog memory. Change it to DV in a copy.
            guard let channel = ChannelParser.channels(from: before).first(where: { $0.index == memory }),
                  ChannelWriter.editableModes.contains(channel.mode) else {
                print("Memory \(memory) is not a used analog memory. Nothing was written.")
                return 1
            }
            var edit = ChannelWriter.Edit(channel)
            edit.name = "DVTEST"
            edit.mode = "DV"
            edit.toneMode = ""
            edit.digital = DigitalFields(urCall: "CQCQCQ", rpt1Call: "", rpt2Call: "", dvCode: 1)
            var working = before
            try ChannelWriter.apply(edit, to: memory, in: &working)

            // 3. The plan must be exactly this one memory, changed, with nothing refused.
            let plan = UploadPlan.make(radio: before, working: working, base: before)
            print(UploadPlan.text(plan))
            guard plan.memories == [UploadPlan.MemoryChange(index: memory, kind: "changed")],
                  plan.refusedBlocks.isEmpty, plan.changedSinceRead.isEmpty, plan.specialChanged.isEmpty,
                  !plan.blocks.isEmpty else {
                print("Stopped: the plan is not exactly memory \(memory). Nothing was written.")
                return 1
            }
            print("Test memory \(memory) becomes DV. Writing blocks \(plan.blocks).")

            // 4. Write, read back, and check the call signs.
            try write(path: path, image: working, blocks: plan.blocks)
            let afterWrite = try RadioDownloader.download(path: path) { _, _ in }.image
            let bad = MemoryUpload.mismatches(readBack: afterWrite, written: working, blocks: plan.blocks)
            let stored = ChannelParser.channels(from: afterWrite).first { $0.index == memory }
            let ok = bad.isEmpty && stored?.mode == "DV" && stored?.digital == edit.digital && stored?.name == "DVTEST"
            print(ok ? "Read back: memory \(memory) is DV, UR \(edit.digital?.urCall ?? ""), DV code \(edit.digital?.dvCode ?? -1)."
                     : "Read back did not match (blocks \(bad)); stored as \(String(describing: stored?.digital)), mode \(stored?.mode ?? "none").")

            // 5. Restore the original memory from the backup image.
            let restored = try restore(path: path, to: before, after: afterWrite, memories: [memory])
            return ok ? restored : 1
        } catch {
            print("Digital test failed: \(error). Use the backup printed above to restore.")
            return 1
        }
    }

    /// The special-channel write test (2026-12-29). It changes WX1, and the VHF, 220M and UHF call
    /// channels (analog and DV), writes only their blocks, reads the radio back, and restores them from the
    /// backup. Run only with --special-test --yes.
    static func runSpecial(path: String) -> Int32 {
        let weather = 1101       // WX1
        let callA = 1131         // VHF Call (A)
        let dvCall = 1132        // VHF Call (D)
        let call220 = 1133       // 220M Call (A), analog
        let dv220 = 1134         // 220M Call (D), DV
        let callUHF = 1135       // UHF Call (A), analog
        let dvUHF = 1136         // UHF Call (D), DV
        let dvCallFields = DigitalFields(urCall: "CQCQCQ", rpt1Call: "", rpt2Call: "", dvCode: 5)
        do {
            let read = try RadioDownloader.download(path: path) { _, _ in }
            let before = read.image
            print("Read \(read.identity.model). Backup: \(read.backupPath ?? "none")")

            var working = before
            try ChannelWriter.applySpecial(name: "WXTEST", frequencyHz: ChannelParser.channels(from: before).first { $0.index == weather }!.frequencyHz, to: weather, in: &working)
            try ChannelWriter.applySpecial(name: "CALLTEST", frequencyHz: 144_010_000, to: callA, in: &working)
            try ChannelWriter.applySpecial(name: "DVCALL", frequencyHz: 144_000_000, digital: dvCallFields, to: dvCall, in: &working)
            try ChannelWriter.applySpecial(name: "220TEST", frequencyHz: 223_510_000, to: call220, in: &working)
            try ChannelWriter.applySpecial(name: "220DV", frequencyHz: 223_010_000, digital: dvCallFields, to: dv220, in: &working)
            try ChannelWriter.applySpecial(name: "UHFTEST", frequencyHz: 448_580_000, to: callUHF, in: &working)
            try ChannelWriter.applySpecial(name: "UHFDV", frequencyHz: 440_010_000, digital: dvCallFields, to: dvUHF, in: &working)

            let plan = UploadPlan.make(radio: before, working: working, base: before)
            print(UploadPlan.text(plan))
            guard plan.memories.isEmpty, plan.specialChanged == [weather, callA, dvCall, call220, dv220, callUHF, dvUHF],
                  plan.refusedBlocks.isEmpty, plan.changedSinceRead.isEmpty, !plan.blocks.isEmpty else {
                print("Stopped: the plan is not exactly the two special channels. Nothing was written.")
                return 1
            }
            print("Test special channels \(plan.specialChanged). Writing blocks \(plan.blocks).")

            try write(path: path, image: working, blocks: plan.blocks)
            let afterWrite = try RadioDownloader.download(path: path) { _, _ in }.image
            let bad = MemoryUpload.mismatches(readBack: afterWrite, written: working, blocks: plan.blocks)
            let channels = ChannelParser.channels(from: afterWrite)
            let w = channels.first { $0.index == weather }
            let c = channels.first { $0.index == callA }
            let dv = channels.first { $0.index == dvCall }
            let a220 = channels.first { $0.index == call220 }
            let d220 = channels.first { $0.index == dv220 }
            let ok = bad.isEmpty && w?.name == "WXTEST" && c?.name == "CALLTEST" && c?.frequencyHz == 144_010_000
                && dv?.name == "DVCALL" && dv?.digital == dvCallFields
                && a220?.name == "220TEST" && a220?.frequencyHz == 223_510_000
                && d220?.name == "220DV" && d220?.frequencyHz == 223_010_000 && d220?.digital == dvCallFields
                && channels.first { $0.index == callUHF }?.name == "UHFTEST"
                && channels.first { $0.index == callUHF }?.frequencyHz == 448_580_000
                && channels.first { $0.index == dvUHF }?.name == "UHFDV"
                && channels.first { $0.index == dvUHF }?.frequencyHz == 440_010_000
                && channels.first { $0.index == dvUHF }?.digital == dvCallFields
            print(ok ? "Read back: WX1 is WXTEST, VHF Call (A) CALLTEST at 144.010 MHz, VHF Call (D) DVCALL with UR CQCQCQ and DV code 5, 220M Call (A) 220TEST at 223.510 MHz, 220M Call (D) 220DV at 223.010 MHz with DV code 5, UHF Call (A) UHFTEST at 448.580 MHz, UHF Call (D) UHFDV at 440.010 MHz with DV code 5."
                     : "Read back did not match (blocks \(bad)); WX1 \(w?.name ?? "-"), Call (A) \(c?.name ?? "-") \(c?.frequencyHz ?? 0) Hz.")

            let restored = try restore(path: path, to: before, after: afterWrite, memories: [])
            return ok ? restored : 1
        } catch {
            print("Special test failed: \(error). Use the backup printed above to restore.")
            return 1
        }
    }

    /// Sets scan edges and the priority channel (see ChannelWriter.setScanEdge). Unlike the other tests
    /// this one does not restore: it is meant to leave the channels set. It still plans first, and
    /// refuses unless the plan is exactly those channels. `settings` pairs a memory index with a frequency.
    static func runSetFrequencies(path: String, settings: [(index: Int, hz: UInt32)]) -> Int32 {
        do {
            let read = try RadioDownloader.download(path: path) { _, _ in }
            let before = read.image
            print("Read \(read.identity.model). Backup: \(read.backupPath ?? "none")")

            var working = before
            for setting in settings {
                try ChannelWriter.setScanEdge(frequencyHz: setting.hz, to: setting.index, in: &working)
            }
            let indexes = settings.map(\.index)
            let plan = UploadPlan.make(radio: before, working: working, base: before)
            print(UploadPlan.text(plan))
            guard plan.memories.isEmpty, plan.specialChanged == indexes,
                  plan.refusedBlocks.isEmpty, plan.changedSinceRead.isEmpty, !plan.blocks.isEmpty else {
                print("Stopped: the plan is not exactly the chosen channels. Nothing was written.")
                return 1
            }
            print("Setting \(indexes). Writing blocks \(plan.blocks).")
            try write(path: path, image: working, blocks: plan.blocks)
            let afterWrite = try RadioDownloader.download(path: path) { _, _ in }.image
            let bad = MemoryUpload.mismatches(readBack: afterWrite, written: working, blocks: plan.blocks)
            let channels = ChannelParser.channels(from: afterWrite)
            let ok = bad.isEmpty && settings.allSatisfy { setting in
                channels.first { $0.index == setting.index }?.frequencyHz == setting.hz
            }
            print(ok ? "Read back: every chosen channel has its new frequency. Not restored: they stay set."
                     : "Read back did not match (blocks \(bad)). Use the backup printed above to restore.")
            return ok ? 0 : 1
        } catch {
            print("Write failed: \(error). Use the backup printed above to restore.")
            return 1
        }
    }

    /// Sets Lower00 and Upper00, the two ends of one band-scan range.
    static func runScanEdges(path: String, lowerHz: UInt32, upperHz: UInt32) -> Int32 {
        runSetFrequencies(path: path, settings: [(1000, lowerHz), (1001, upperHz)])
    }

    /// Sets the priority channel to one frequency.
    static func runPriority(path: String, hz: UInt32) -> Int32 {
        runSetFrequencies(path: path, settings: [(1100, hz)])
    }
}
