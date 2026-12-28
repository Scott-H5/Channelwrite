// MemoryDownload.swift copies the radio's whole memory image over the serial
// link. It mirrors CHIRP's THD74Radio.download() and read_block() (chirp/drivers/thd74.py).
//
// This file only reads. It sends "0M PROGRAM" to enter programming mode, reads
// each 256-byte block with an "R" request, and sends "E" to leave programming
// mode. It never sends "W" (write), so the radio's memory is not changed.

import Foundation

enum MemoryDownloadError: Error, CustomStringConvertible {
    case unexpectedReply(String)
    case badBlockHeader(block: Int, received: [UInt8])
    case shortBlock(block: Int, got: Int)
    case blockNotAcknowledged(block: Int)

    var description: String {
        switch self {
        case .unexpectedReply(let reply):
            return "The radio did not enter programming mode. It replied: \(reply.isEmpty ? "nothing" : reply)"
        case .badBlockHeader(let block, let received):
            let hex = received.map { String(format: "%02X", $0) }.joined(separator: " ")
            return "The radio sent a bad header for block \(block). Received: \(hex.isEmpty ? "nothing" : hex)"
        case .shortBlock(let block, let got):
            return "Block \(block) was incomplete: got \(got) of 256 bytes."
        case .blockNotAcknowledged(let block):
            return "The radio did not confirm block \(block)."
        }
    }
}

enum MemoryDownload {
    /// Each block is 256 bytes, the unit CHIRP uses for transfers.
    static let blockSize = 256

    /// The D75 image size. CHIRP's THD74Radio sets _memsize = 0x7A300 and the
    /// D75 class inherits it, so we use the same value.
    static let imageSize = 0x7A300

    /// Programming mode runs at this speed, as in CHIRP's download().
    static let programBaud = 57600

    /// How long to wait for each reply once programming mode starts. CHIRP uses
    /// 0.25 s. Waiting longer lets the radio leave programming mode, which
    /// showed up as "no reply" to the first block request and left the radio stuck.
    static let replyTimeout: TimeInterval = 0.25

    /// Reads the full image. `progress` gets (blocksDone, totalBlocks).
    /// The radio is left in programming mode only if the exit command fails.
    static func run(on port: SerialPort,
                    progress: (Int, Int) -> Void = { _, _ in }) throws -> [UInt8] {
        let reply = try RadioSession.command("0M PROGRAM", on: port)
        guard reply == "0M" else {
            throw MemoryDownloadError.unexpectedReply(reply)
        }
        try port.setBaud(programBaud)
        _ = port.readBytes(count: 1, timeout: replyTimeout)  // one byte of framing, as in CHIRP

        let total = imageSize / blockSize
        var image: [UInt8] = []
        image.reserveCapacity(imageSize)
        do {
            for block in 0..<total {
                image.append(contentsOf: try readBlock(block, on: port))
                progress(block + 1, total)
            }
        } catch {
            // Leave programming mode even when a block fails.
            try? port.writeBytes(Array("E".utf8))
            throw error
        }
        try port.writeBytes(Array("E".utf8))
        return image
    }

    /// Requests one block and checks each part of the reply, as CHIRP does.
    /// Request: "R", block number (big-endian 16-bit), 0 (16-bit).
    /// Reply: "W", block number, 0, then 256 data bytes.
    /// Then we send ACK (0x06) and the radio must answer ACK.
    private static func readBlock(_ block: Int, on port: SerialPort) throws -> [UInt8] {
        let request: [UInt8] = [
            0x52,  // "R"
            UInt8((block >> 8) & 0xFF), UInt8(block & 0xFF),
            0x00, 0x00
        ]
        try port.writeBytes(request)

        let header = port.readBytes(count: 5, timeout: replyTimeout)
        guard header.count == 5 else {
            throw MemoryDownloadError.badBlockHeader(block: block, received: header)
        }
        let replyBlock = Int(header[1]) << 8 | Int(header[2])
        guard header[0] == 0x57, replyBlock == block else {  // "W"
            throw MemoryDownloadError.badBlockHeader(block: block, received: header)
        }

        let data = port.readBytes(count: blockSize, timeout: replyTimeout)
        guard data.count == blockSize else {
            throw MemoryDownloadError.shortBlock(block: block, got: data.count)
        }

        try port.writeBytes([0x06])
        guard port.readBytes(count: 1, timeout: replyTimeout) == [0x06] else {
            throw MemoryDownloadError.blockNotAcknowledged(block: block)
        }
        return data
    }
}
