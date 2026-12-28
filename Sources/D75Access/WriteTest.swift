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
}
