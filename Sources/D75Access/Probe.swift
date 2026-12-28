import AppKit
// Probe.swift implements the command-line modes `--probe <port>` and
// `--download <port> <file.d75>`. Both only read the radio.

import Foundation

enum Probe {
    static func run(path: String) -> Int32 {
        let port = SerialPort(path: path)
        defer { port.close() }
        do {
            try port.open(baud: RadioSession.detectionBauds[0])
            let identity = try RadioSession.identify(on: port)
            print("Radio: \(identity.model), answered at \(identity.baud) baud on \(path)")
            return 0
        } catch {
            fputs("Probe failed: \(error)\n", stderr)
            return 1
        }
    }

    /// Reads the radio and saves the image to `outputPath`, a new file.
    static func download(path: String, to outputPath: String) -> Int32 {
        do {
            let result = try RadioDownloader.download(path: path) { done, total in
                if done % 100 == 0 || done == total {
                    fputs("\rBlock \(done) of \(total)", stderr)
                }
            }
            fputs("\n", stderr)
            try MCPFile.save(image: result.image, to: outputPath)
            print("Radio: \(result.identity.model) at \(result.identity.baud) baud")
            print("Saved \(result.image.count) bytes of memory to \(outputPath)")
            return 0
        } catch {
            fputs("\nDownload failed: \(error)\n", stderr)
            return 1
        }
    }
}

extension Probe {
    /// Prints the used channels in a saved .d75 file, one per line, for checking against CHIRP.
    static func channels(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        let image = [UInt8](data.dropFirst(MCPFile.header.count))
        // Tab-separated, in the same order as the CHIRP check script. Tones are
        // printed only where CHIRP sets them (not DV), so the two outputs compare.
        for c in ChannelParser.channels(from: image) {
            let tones = c.mode == "DV" || c.mode == "DR" ? "" : [
                c.toneMode,
                c.rtoneHz.map { String(format: "%.1f", $0) } ?? "-",
                c.ctoneHz.map { String(format: "%.1f", $0) } ?? "-",
                c.dtcsCode.map { String($0) } ?? "-",
                c.crossMode,
            ].joined(separator: "\t")
            print("\(c.index)\t\(c.name)\t\(c.frequencyHz)\t\(c.offsetHz)\t\(c.mode)\t\(c.duplex)\t\(c.skip ? "S" : "")\t\(tones)")
        }
        return 0
    }
}

extension Probe {
    /// Loads a saved file into the real window table and checks what VoiceOver will read:
    /// every row exposes one cell per column, no cell is empty, and every column has its heading.
    @MainActor
    static func tableCheck(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        _ = NSApplication.shared
        let image = [UInt8](data.dropFirst(MCPFile.header.count))
        let controller = MainWindowController()
        controller.show(channels: ChannelParser.channels(from: image))
        let table = controller.tableView
        let columns = ChannelColumns.all.count
        var problems = 0
        for row in 0..<table.numberOfRows {
            var exposed = 0
            for position in 0..<table.tableColumns.count {
                guard let cell = table.view(atColumn: position, row: row, makeIfNecessary: true) as? NSTableCellView else { continue }
                exposed += 1
                if (cell.textField?.stringValue ?? "").isEmpty { problems += 1 }
            }
            if exposed != columns {
                problems += 1
                print("row \(row): \(exposed) of \(columns) cells")
            }
        }
        // Every column needs a heading, in table order.
        let headingCount = table.headerView?.accessibilityChildren()?.count ?? 0
        if headingCount != columns {
            problems += 1
            print("headings: \(headingCount) of \(columns)")
        }
        print("rows: \(table.numberOfRows), columns: \(columns), problems: \(problems)")
        return problems == 0 ? 0 : 1
    }
}
