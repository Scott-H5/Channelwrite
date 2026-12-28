// WriteTest is the first real write to the radio, as agreed on 2026-12-28. It is run only
// from Terminal, with --write-test <port> --yes, and only when the operator asks for it.
//
// It does this, in order, and stops at the first failure:
//   1. reads the radio and saves a backup;
//   2. renames one analog memory to TESTWRITE in a copy;
//   3. plans the write, and refuses unless the plan is exactly that one memory in its blocks;
//   4. writes the planned blocks, then reads the radio back and compares;
//   5. restores the memory's original name from the backup, writes it, and reads back again.
// The radio is left as it was, except for the memory's name, if the last step succeeds.

import Foundation

enum WriteTest {
    static let testName = "TESTWRITE"

    static func run(path: String) -> Int32 {
        do {
            // 1. Read the radio and keep the backup.
            let read = try RadioDownloader.download(path: path) { _, _ in }
            let before = read.image
            print("Read \(read.identity.model). Backup: \(read.backupPath ?? "none")")

            // 2. Rename one analog memory in a copy of the image.
            let channels = ChannelParser.channels(from: before)
            guard let channel = channels.first(where: { $0.index < ChannelParser.regularCount && ChannelWriter.editableModes.contains($0.mode) }) else {
                print("No analog memory to test with.")
                return 1
            }
            var edit = ChannelWriter.Edit(channel)
            edit.name = testName
            var working = before
            try ChannelWriter.apply(edit, to: channel.index, in: &working)

            // 3. Plan the write, and require exactly this one memory.
            let plan = UploadPlan.make(radio: before, working: working, base: before)
            print(UploadPlan.text(plan))
            guard plan.memories == [UploadPlan.MemoryChange(index: channel.index, kind: "changed")],
                  plan.refusedBlocks.isEmpty, plan.changedSinceRead.isEmpty, !plan.blocks.isEmpty else {
                print("Stopped: the plan is not exactly the one renamed memory. Nothing was written.")
                return 1
            }
            print("Test memory: \(channel.index) (\(channel.name)). Writing blocks \(plan.blocks).")

            // 4. Write, then read back.
            try write(path: path, image: working, blocks: plan.blocks)
            let afterWrite = try RadioDownloader.download(path: path) { _, _ in }.image
            let bad = MemoryUpload.mismatches(readBack: afterWrite, written: working, blocks: plan.blocks)
            guard bad.isEmpty else {
                print("Read-back did not match in blocks \(bad). Restoring the backup next.")
                return try restore(path: path, to: before, after: afterWrite, memory: channel.index)
            }
            print("Read back: all \(plan.blocks.count) blocks match what was written.")

            // 5. Restore the original name.
            return try restore(path: path, to: before, after: afterWrite, memory: channel.index)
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
    private static func restore(path: String, to original: [UInt8], after current: [UInt8], memory: Int) throws -> Int32 {
        let plan = UploadPlan.make(radio: current, working: original, base: current)
        print("Restore plan: \(plan.blocks.count) blocks, memories \(plan.memories.map { "\($0.index) \($0.kind)" }).")
        guard plan.refusedBlocks.isEmpty, !plan.blocks.isEmpty else {
            print("Restore stopped: the restore plan is not one that can be written. Restore from the backup in the window.")
            return 1
        }
        try write(path: path, image: original, blocks: plan.blocks)
        let final = try RadioDownloader.download(path: path) { _, _ in }.image
        let bad = MemoryUpload.mismatches(readBack: final, written: original, blocks: plan.blocks)
        let originalName = ChannelParser.channels(from: original).first { $0.index == memory }?.name ?? ""
        let finalName = ChannelParser.channels(from: final).first { $0.index == memory }?.name ?? ""
        if bad.isEmpty && finalName == originalName {
            print("Restored: memory \(memory) is named \"\(finalName)\" again, and all \(plan.blocks.count) blocks match the backup.")
            return 0
        }
        print("Restore did not fully match (blocks \(bad), name \"\(finalName)\"). Use Plan Restore in the window, with the backup.")
        return 1
    }
}
