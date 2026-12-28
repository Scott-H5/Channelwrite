// LocationStore keeps each memory's location (the town or city from a CSV import) in a small
// file beside the .d75 file. The radio has no field for a location: its one name field holds
// the callsign. So locations stay in this app and are never sent to the radio.
//
// The file is named like the image, with ".locations.json" in place of ".d75", and maps
// each memory number to its location. A memory with no location has no entry.

import Foundation

enum LocationStore {
    /// The companion file for a .d75 path, for example "backup.d75" gives "backup.locations.json".
    static func path(beside d75Path: String) -> String {
        let base = d75Path.hasSuffix(".d75") ? String(d75Path.dropLast(4)) : d75Path
        return base + ".locations.json"
    }

    /// Writes the locations beside the .d75 file. Nothing is written when there are none.
    static func save(_ locations: [Int: String], beside d75Path: String) throws {
        guard !locations.isEmpty else { return }
        // JSON keys must be strings, so memory numbers are written as text.
        let text = Dictionary(uniqueKeysWithValues: locations.map { (String($0.key), $0.value) })
        let data = try JSONEncoder().encode(text)
        try data.write(to: URL(fileURLWithPath: path(beside: d75Path)), options: .atomic)
    }

    /// Reads the locations beside the .d75 file. A missing file means no locations; a file
    /// that is not in this format is an error, so nothing is silently dropped.
    static func load(beside d75Path: String) throws -> [Int: String] {
        let file = path(beside: d75Path)
        guard FileManager.default.fileExists(atPath: file) else { return [:] }
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        let text = try JSONDecoder().decode([String: String].self, from: data)
        var locations: [Int: String] = [:]
        for (key, value) in text {
            guard let index = Int(key) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            locations[index] = value
        }
        return locations
    }
}
