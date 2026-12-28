// RadioDownloader runs one complete read: open the port, identify the radio,
// read the whole memory image, close the port, and save a new backup file.
// The window and the command line both use it, so the steps live in one place.
//
// It never writes to the radio. Every backup gets a new, timestamped name,
// and an existing file is never overwritten.

import Foundation

struct DownloadResult: Sendable {
    let identity: RadioIdentity
    let image: [UInt8]
    let backupPath: String?
}

enum RadioDownloader {
    /// Backups go here. Created on first use.
    static var backupFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/D75-backups", isDirectory: true)
    }

    /// Reads the radio on `path`. `progress` gets (blocksDone, totalBlocks).
    /// The caller runs this off the main thread, because it blocks until done.
    static func download(path: String,
                         progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> DownloadResult {
        let port = SerialPort(path: path)
        defer { port.close() }
        try port.open(baud: RadioSession.detectionBauds[0])
        let identity = try RadioSession.identify(on: port)
        let image = try MemoryDownload.run(on: port, progress: progress)
        let backup = try saveBackup(image: image)
        return DownloadResult(identity: identity, image: image, backupPath: backup)
    }

    /// Saves the image to a new timestamped file in the backup folder.
    static func saveBackup(image: [UInt8]) throws -> String {
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let path = backupFolder.appendingPathComponent("d75-\(stamp).d75").path
        try MCPFile.save(image: image, to: path)
        return path
    }

    /// Lists the radio's serial ports, such as /dev/cu.usbmodem84301.
    static func serialPorts() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return names.filter { $0.hasPrefix("cu.usbmodem") }
            .sorted()
            .map { "/dev/" + $0 }
    }
}
