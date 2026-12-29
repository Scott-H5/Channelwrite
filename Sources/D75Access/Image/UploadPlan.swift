// UploadPlan compares the radio's current image with the working copy, and lists what an
// upload would write. It only reads. Nothing here touches the radio.
//
// Blocks are the 256-byte units the radio takes writes in. An upload writes only the blocks
// that hold an edited memory (see docs/upload-design.md). Every differing block falls into one
// of three groups:
//   - write: every differing byte in it is in a memory the app edits;
//   - refused: it mixes edited bytes with bytes outside them, so writing it would overwrite
//     the outside bytes, which the app does not understand;
//   - radio-only: every differing byte is outside the memories the app edits. The radio
//     changes such data itself (for example, a block that changes between reads with
//     nothing edited), so it is listed but never written.
// The base check (a change the radio made since the window last read it) counts only changes
// inside the edited memories, because only those could be overwritten.

import Foundation

enum UploadPlan {
    /// One memory whose contents differ: "added" (was empty), "changed", or "cleared" (now empty).
    struct MemoryChange: Equatable {
        let index: Int
        let kind: String
    }

    struct Result: Equatable {
        /// Memories that would change, in memory order.
        var memories: [MemoryChange] = []
        /// Blocks an upload would write: they differ, and only inside the edited memories.
        var blocks: [Int] = []
        /// Blocks that differ in both edited and outside bytes. An upload refuses them.
        var refusedBlocks: [Int] = []
        /// Blocks that differ only outside the edited memories. They are listed, never written.
        var radioOnlyBlocks: [Int] = []
        /// Byte positions that differ and lie outside the memories the app edits.
        var unexpectedBytes: [Int] = []
        /// Blocks where the radio changed a memory since the window last read it. Empty when
        /// there is no base. Writing would overwrite these changes.
        var changedSinceRead: [Int] = []
        /// Special channels (weather and call channels) whose flag, frequency or name differ. The app
        /// writes the weather and analog call channels this way. Any other special channel stops the write.
        var specialChanged: [Int] = []
    }

    /// Compares what the radio holds now (`radio`) with the working copy. `base` is the image the
    /// window last read from the radio, when there is one.
    static func make(radio: [UInt8], working: [UInt8], base: [UInt8]?) -> Result {
        var result = Result()
        result.memories = memoryChanges(radio, working)
        result.specialChanged = (ChannelParser.regularCount..<(ChannelParser.regularCount + ChannelParser.specialLabels.count))
            .filter { !specialMatch(radio, working, $0) }
        result.unexpectedBytes = (0..<min(radio.count, working.count))
            .filter { radio[$0] != working[$0] && !isEditable($0) }
        // Sort each differing block by what kind of bytes differ in it.
        for block in differingBlocks(radio, working) {
            let edited = differingBytes(radio, working, block: block).filter(isEditable)
            let outside = differingBytes(radio, working, block: block).filter { !isEditable($0) }
            if edited.isEmpty {
                result.radioOnlyBlocks.append(block)
            } else if outside.isEmpty {
                result.blocks.append(block)
            } else {
                result.refusedBlocks.append(block)
            }
        }
        if let base {
            // Only a change inside an edited memory could be overwritten by a write.
            result.changedSinceRead = differingBlocks(base, radio).filter { block in
                differingBytes(base, radio, block: block).contains(where: isEditable)
            }
        }
        return result
    }

    /// The byte positions, in the whole image, where the two images differ within `block`.
    static func differingBytes(_ a: [UInt8], _ b: [UInt8], block: Int) -> [Int] {
        let start = block * MemoryDownload.blockSize
        return (start..<(start + MemoryDownload.blockSize)).filter { a[$0] != b[$0] }
    }

    /// The blocks where the two images differ, by block number.
    static func differingBlocks(_ a: [UInt8], _ b: [UInt8]) -> [Int] {
        let blockCount = min(a.count, b.count) / MemoryDownload.blockSize
        return (0..<blockCount).filter { block in
            let start = block * MemoryDownload.blockSize
            let end = start + MemoryDownload.blockSize
            return a[start..<end] != b[start..<end]
        }
    }

    /// The memories that differ. An empty memory that stays empty is not listed, even when its
    /// unused bytes differ, because nothing the radio would show changes.
    static func memoryChanges(_ radio: [UInt8], _ working: [UInt8]) -> [MemoryChange] {
        var changes: [MemoryChange] = []
        for index in 0..<ChannelParser.regularCount {
            let wasUsed = radio[ChannelParser.flagsOffset(index)] != 0xFF
            let isUsed = working[ChannelParser.flagsOffset(index)] != 0xFF
            if !wasUsed && !isUsed { continue }
            if wasUsed && isUsed && memoryBytesMatch(radio, working, index) { continue }
            let kind = !wasUsed ? "added" : (!isUsed ? "cleared" : "changed")
            changes.append(MemoryChange(index: index, kind: kind))
        }
        return changes
    }

    /// True when a special channel's flags, record and name are the same bytes in both images.
    private static func specialMatch(_ a: [UInt8], _ b: [UInt8], _ index: Int) -> Bool {
        let flags = ChannelParser.flagsOffset(index)
        let record = ChannelParser.memoryOffset(index)
        let name = ChannelParser.nameOffset(ChannelWriter.nameSlot(index))
        return a[flags..<(flags + 4)] == b[flags..<(flags + 4)]
            && a[record..<(record + ChannelParser.memorySize)] == b[record..<(record + ChannelParser.memorySize)]
            && a[name..<(name + ChannelParser.nameSize)] == b[name..<(name + ChannelParser.nameSize)]
    }

    /// True when a memory's flags, record and name are the same bytes in both images.
    private static func memoryBytesMatch(_ a: [UInt8], _ b: [UInt8], _ index: Int) -> Bool {
        let flags = ChannelParser.flagsOffset(index)
        let record = ChannelParser.memoryOffset(index)
        let name = ChannelParser.nameOffset(index)
        return a[flags..<(flags + 4)] == b[flags..<(flags + 4)]
            && a[record..<(record + ChannelParser.memorySize)] == b[record..<(record + ChannelParser.memorySize)]
            && a[name..<(name + ChannelParser.nameSize)] == b[name..<(name + ChannelParser.nameSize)]
    }

    /// The bytes of the special channels the app can write (see ChannelWriter.applySpecial): each
    /// one's band flag, its frequency and tuning step, and its name. Built once, because the plan
    /// asks about every byte in the image.
    static let specialEditableBytes: Set<Int> = {
        var bytes = Set<Int>()
        for index in ChannelParser.regularCount..<(ChannelParser.regularCount + ChannelParser.specialLabels.count)
        where ChannelWriter.isSpecialEditable(index) {
            let flags = ChannelParser.flagsOffset(index)
            bytes.insert(flags)
            let record = ChannelParser.memoryOffset(index)
            bytes.formUnion([record, record + 1, record + 2, record + 3, record + 8])
            let name = ChannelParser.nameOffset(ChannelWriter.nameSlot(index))
            bytes.formUnion(name..<(name + ChannelParser.nameSize))
            // A DV call channel's call signs and DV code (bytes 15-39 of its record).
            if ChannelWriter.isDigitalCall(index) {
                bytes.formUnion((record + 15)..<(record + ChannelParser.memorySize))
            }
            // A scan edge that starts empty gets a whole new record and flags (see setScanEdge).
            if ChannelWriter.isStartable(index) {
                bytes.formUnion(record..<(record + ChannelParser.memorySize))
                bytes.formUnion(flags..<(flags + 4))
            }
        }
        return bytes
    }()

    /// True for bytes the app edits: the flags and names of the regular memories, the 40-byte
    /// records of the memory groups, and the bytes of the special channels the app can write.
    /// Anything else (settings, the other special channels, the group names) is not edited, so a change there is unexpected.
    static func isEditable(_ offset: Int) -> Bool {
        if specialEditableBytes.contains(offset) {
            return true
        }
        if (ChannelParser.flagsOffset(0)..<ChannelParser.flagsOffset(ChannelParser.regularCount)).contains(offset) {
            return true
        }
        if (ChannelParser.nameOffset(0)..<ChannelParser.nameOffset(ChannelParser.regularCount)).contains(offset) {
            return true
        }
        // Records sit in groups of six, each group 256 bytes long, from memoryGroupsOffset.
        let groupsStart = ChannelParser.memoryGroupsOffset
        let groupCount = (ChannelParser.regularCount + 5) / 6
        guard (groupsStart..<(groupsStart + groupCount * ChannelParser.memoryGroupSize)).contains(offset) else {
            return false
        }
        let relative = offset - groupsStart
        let group = relative / ChannelParser.memoryGroupSize
        let within = relative % ChannelParser.memoryGroupSize
        return within < 6 * ChannelParser.memorySize
            && group * 6 + within / ChannelParser.memorySize < ChannelParser.regularCount
    }

    /// The plan as plain text, for the sheet. Every line can be read on its own by VoiceOver.
    static func text(_ result: Result) -> String {
        var lines: [String] = []
        let unwritable = result.specialChanged.filter { !ChannelWriter.isSpecialEditable($0) }
        if !unwritable.isEmpty {
            lines.append("Cannot write yet: special channels \(list(unwritable)) changed. "
                + "Only the weather and analog call channels can be written, so undo those changes before writing.")
            lines.append("")
        } else if !result.specialChanged.isEmpty {
            lines.append("Special channels changed: \(list(result.specialChanged)). Only their name and frequency are written.")
            lines.append("")
        }
        if !result.changedSinceRead.isEmpty {
            lines.append("Warning: the radio changed a memory since this window read it, in blocks \(list(result.changedSinceRead)). "
                + "Writing would overwrite that change. Read the radio again before writing.")
            lines.append("")
        }
        if result.blocks.isEmpty && result.refusedBlocks.isEmpty {
            lines.append("Nothing to write. The memories match the radio.")
        } else {
            let added = result.memories.filter { $0.kind == "added" }.count
            let changed = result.memories.filter { $0.kind == "changed" }.count
            let cleared = result.memories.filter { $0.kind == "cleared" }.count
            lines.append("Memories to change: \(result.memories.count) (added \(added), changed \(changed), cleared \(cleared)).")
            for change in result.memories {
                lines.append("Memory \(change.index): \(change.kind).")
            }
            lines.append("")
            lines.append("Blocks to write: \(result.blocks.count)\(result.blocks.isEmpty ? "" : ", numbers \(list(result.blocks))").")
        }
        if !result.refusedBlocks.isEmpty {
            lines.append("Refused: blocks \(list(result.refusedBlocks)) hold both edited memories and data the app does not edit. "
                + "Writing them would overwrite that data, so the upload is refused until those blocks are sorted out.")
        }
        lines.append("")
        if result.radioOnlyBlocks.isEmpty {
            lines.append("No changes outside the memories the app edits.")
        } else {
            lines.append("Not written: blocks \(list(result.radioOnlyBlocks)) differ only in data the app does not edit. "
                + "The radio changes such data itself, so it is left alone.")
        }
        if !result.unexpectedBytes.isEmpty {
            lines.append("Changed bytes outside the memories: \(result.unexpectedBytes.count), "
                + "first at \(list(result.unexpectedBytes.prefix(8).map { String(format: "0x%X", $0) })).")
        }
        lines.append("")
        lines.append("Nothing has been written to the radio.")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func list<T>(_ items: [T]) -> String {
        items.map { String(describing: $0) }.joined(separator: ", ")
    }
}
