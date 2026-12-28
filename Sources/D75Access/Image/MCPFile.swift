// MCPFile.swift writes a .d75 file in the format CHIRP reads and writes.
// A .d75 file is a 256-byte header followed by the 0x7A300-byte image.
// The header bytes are copied from CHIRP's D75_FILE_HEADER (chirp/drivers/thd74.py).
// CHIRP identifies the file by the text "MCP-D75" at offset 0.

import Foundation

enum MCPFileError: Error, CustomStringConvertible {
    case wrongImageSize(Int)
    case alreadyExists(String)
    case notAnImage(String)

    var description: String {
        switch self {
        case .notAnImage(let path):
            return "\(path) is not a TH-D75 memory file. Its size or header is wrong, so it was not opened."
        case .wrongImageSize(let size):
            return "The image is \(size) bytes. A TH-D75 image must be \(MemoryDownload.imageSize) bytes."
        case .alreadyExists(let path):
            return "\(path) already exists. Choose a new name so an earlier backup is not replaced."
        }
    }
}

enum MCPFile {
    /// Same bytes as CHIRP's D75_FILE_HEADER:
    /// "MCP-D75" + 0xFF + "V1.00" + 3×0xFF, "TH-D75" + padding, a 0x00 byte,
    /// then 0xFF filler, "K2", and more 0xFF filler. 256 bytes in total.
    static let header: [UInt8] = {
        var bytes: [UInt8] = []
        bytes += Array("MCP-D75".utf8) + [0xFF] + Array("V1.00".utf8) + [0xFF, 0xFF, 0xFF]
        bytes += Array("TH-D75".utf8) + [UInt8](repeating: 0xFF, count: 10)
        bytes += [0x00] + [UInt8](repeating: 0xFF, count: 15)
        bytes += [UInt8](repeating: 0xFF, count: 5 * 16)
        bytes += Array("K2".utf8) + [UInt8](repeating: 0xFF, count: 14)
        bytes += [UInt8](repeating: 0xFF, count: 7 * 16)
        return bytes
    }()

    /// Saves the image to a new file. It refuses to overwrite an existing file,
    /// so an earlier backup can't be lost by accident.
    static func save(image: [UInt8], to path: String) throws {
        guard image.count == MemoryDownload.imageSize else {
            throw MCPFileError.wrongImageSize(image.count)
        }
        guard !FileManager.default.fileExists(atPath: path) else {
            throw MCPFileError.alreadyExists(path)
        }
        let data = Data(header + image)
        try data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }

    /// Reads the image from a saved .d75 file, without its header. Refuses a file that is
    /// not a TH-D75 image, so a wrong file is never loaded as memories.
    static func load(from path: String) throws -> [UInt8] {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard data.count == header.count + MemoryDownload.imageSize,
              data.prefix(7).elementsEqual(header.prefix(7)) else {  // "MCP-D75" starts every file
            throw MCPFileError.notAnImage(path)
        }
        return [UInt8](data.dropFirst(header.count))
    }
}
