// BackupFiles lists the saved .d75 backups and copies files in and out of the backup folder.
// A copy never overwrites a file. Copying refuses a name that is taken, and importing picks a
// new name, so an earlier backup is never lost. Each copy takes its .locations.json file along
// when there is one, so the cities stay with their memories.

import Foundation

struct BackupFile: Sendable {
    let path: String
    let name: String
    let date: Date
    let size: Int
}

enum BackupFilesError: Error, CustomStringConvertible {
    case alreadyExists(String)

    var description: String {
        switch self {
        case .alreadyExists(let path):
            return "\(URL(fileURLWithPath: path).lastPathComponent) already exists. Choose a new name so an earlier file is not replaced."
        }
    }
}

enum BackupFiles {
    /// The saved .d75 files in `folder`, newest first. A folder that does not exist yet has no backups.
    static func list(in folder: URL) throws -> [BackupFile] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        var files: [BackupFile] = []
        for name in try fileManager.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".d75") {
            let path = folder.appendingPathComponent(name).path
            let attributes = try fileManager.attributesOfItem(atPath: path)
            files.append(BackupFile(path: path,
                                    name: name,
                                    date: attributes[.modificationDate] as? Date ?? .distantPast,
                                    size: attributes[.size] as? Int ?? 0))
        }
        return files.sorted { $0.date > $1.date }
    }

    /// Copies the .d75 at `source` to a new file at `destination`, with its locations file.
    /// The source must be a valid TH-D75 image. The copy keeps the source's date, so the list
    /// still shows when the backup was made.
    static func copy(from source: String, to destination: String) throws {
        let fileManager = FileManager.default
        _ = try MCPFile.load(from: source)  // refuses a file that is not a TH-D75 image
        guard !fileManager.fileExists(atPath: destination) else {
            throw BackupFilesError.alreadyExists(destination)
        }
        try fileManager.copyItem(atPath: source, toPath: destination)
        do {
            let sourceLocations = LocationStore.path(beside: source)
            if fileManager.fileExists(atPath: sourceLocations) {
                try fileManager.copyItem(atPath: sourceLocations, toPath: LocationStore.path(beside: destination))
            }
            let date = try fileManager.attributesOfItem(atPath: source)[.modificationDate] as? Date ?? Date()
            try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: destination)
        } catch {
            // Do not leave half a copy behind: remove what was copied, then report the error.
            try? fileManager.removeItem(atPath: destination)
            try? fileManager.removeItem(atPath: LocationStore.path(beside: destination))
            throw error
        }
    }

    /// Moves each backup, and its locations file, into the Trash folder. Each file is moved on its
    /// own, so one refused file does not stop the others, and the failures come back by name.
    /// The files are moved directly rather than through Finder (NSWorkspace.recycle), because
    /// Finder needs its own Automation permission, which the app never asked for. A name already
    /// in the Trash gets a number, so nothing there is replaced. The completion gets the failure
    /// messages (empty when all moved).
    @MainActor
    static func moveToTrash(_ paths: [String], completion: @escaping @MainActor ([String]) -> Void) {
        var failures: [String] = []
        let fileManager = FileManager.default
        guard let trash = fileManager.urls(for: .trashDirectory, in: .userDomainMask).first else {
            completion(["The Trash folder could not be found."])
            return
        }
        for path in paths {
            for file in [path, LocationStore.path(beside: path)] where fileManager.fileExists(atPath: file) {
                do {
                    try fileManager.moveItem(at: URL(fileURLWithPath: file), to: uniqueTrashURL(for: file, in: trash))
                } catch {
                    let code = error as NSError
                    failures.append("\(URL(fileURLWithPath: file).lastPathComponent): \(error.localizedDescription) [\(code.domain) \(code.code)]")
                }
            }
        }
        completion(failures)
    }

    /// The Trash location for a file, with a number added if its name is already in the Trash.
    private static func uniqueTrashURL(for file: String, in trash: URL) -> URL {
        let name = URL(fileURLWithPath: file).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = trash.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            candidate = trash.appendingPathComponent(numbered)
            number += 1
        }
        return candidate
    }

    /// Copies a .d75 file from elsewhere into the backup folder under a new name, so it is listed
    /// with the others. The name starts with "imported-" and a timestamp, and the original name follows.
    /// Returns the new path.
    static func importFile(from source: String, into folder: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let name = "imported-\(stamp)-\(URL(fileURLWithPath: source).lastPathComponent)"
        let destination = folder.appendingPathComponent(name).path
        try copy(from: source, to: destination)
        return destination
    }
}
