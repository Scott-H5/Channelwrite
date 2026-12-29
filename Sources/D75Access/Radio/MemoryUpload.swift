// MemoryUpload writes changed blocks of an image to the radio, over the same programming
// session the download uses. It mirrors CHIRP's upload() and write_block() (chirp/drivers/thd74.py).
//
// This is the only file that sends "W" (write). It is called only from the window's
// Write to Radio button, after the operator has read a plan. Nothing else writes to the radio.
//
// Each block is sent as "W", the block number (16-bit, big-endian), 0 (16-bit), then the 256
// bytes. The radio answers each block with ACK (0x06). The first block that is not
// acknowledged stops the write, and "E" always leaves programming mode.

import Foundation

enum MemoryUploadError: Error, CustomStringConvertible {
    case unexpectedReply(String)
    case blockNotAcknowledged(block: Int)
    case blockNotAllowed(block: Int)

    var description: String {
        switch self {
        case .unexpectedReply(let reply):
            return "The radio did not enter programming mode for writing. It replied: \(reply.isEmpty ? "nothing" : reply)"
        case .blockNotAcknowledged(let block):
            return "The radio did not confirm block \(block) after it was sent. The write stopped there, so the radio may hold a mix of old and new memories."
        case .blockNotAllowed(let block):
            return "Block \(block) is outside the blocks the app writes, so nothing was written."
        }
    }
}

enum MemoryUpload {
    /// How long a write waits for the radio's ACK after each block. 0.25 s (the read wait) was too
    /// short for a DV record on 2026-12-29: the radio wrote it but confirmed late.
    static let ackTimeout: TimeInterval = 1.0

    /// CHIRP writes blocks 0 through 1952 and skips the last two. Those two are empty in this radio,
    /// and the reason for the skip is not in the driver, so the app never writes them.
    static let lastWritableBlock = MemoryDownload.imageSize / MemoryDownload.blockSize - 3

    /// Writes the listed blocks of `image`, in order. `progress` gets (blocksDone, totalBlocks).
    /// Every block number is checked before the radio is touched, so a bad list writes nothing.
    static func run(on port: SerialPort, image: [UInt8], blocks: [Int],
                    progress: (Int, Int) -> Void = { _, _ in }) throws {
        for block in blocks where block < 0 || block > lastWritableBlock {
            throw MemoryUploadError.blockNotAllowed(block: block)
        }
        let reply = try RadioSession.command("0M PROGRAM", on: port)
        guard reply == "0M" else {
            throw MemoryUploadError.unexpectedReply(reply)
        }
        try port.setBaud(MemoryDownload.programBaud)
        _ = port.readBytes(count: 1, timeout: MemoryDownload.replyTimeout)  // one byte of framing, as in CHIRP

        do {
            for (done, block) in blocks.enumerated() {
                try writeBlock(block, image: image, on: port)
                progress(done + 1, blocks.count)
            }
        } catch {
            // Leave programming mode even when a block fails.
            try? port.writeBytes(Array("E".utf8))
            throw error
        }
        try port.writeBytes(Array("E".utf8))
    }

    /// Sends one block and waits for its acknowledgement. Any other reply stops the write.
    private static func writeBlock(_ block: Int, image: [UInt8], on port: SerialPort) throws {
        let start = block * MemoryDownload.blockSize
        let header: [UInt8] = [
            0x57,  // "W"
            UInt8((block >> 8) & 0xFF), UInt8(block & 0xFF),
            0x00, 0x00
        ]
        try port.writeBytes(header + image[start..<(start + MemoryDownload.blockSize)])
        // The radio can take longer to confirm a write than to answer a read, so writes wait longer.
        guard port.readBytes(count: 1, timeout: MemoryUpload.ackTimeout) == [0x06] else {
            throw MemoryUploadError.blockNotAcknowledged(block: block)
        }
    }

    /// After a write, the blocks that do not match the image that was written, by block number.
    /// An empty list means every block written reads back exactly.
    static func mismatches(readBack: [UInt8], written image: [UInt8], blocks: [Int]) -> [Int] {
        blocks.filter { block in
            let start = block * MemoryDownload.blockSize
            let end = start + MemoryDownload.blockSize
            guard end <= readBack.count, end <= image.count else { return true }
            return readBack[start..<end] != image[start..<end]
        }
    }
}
