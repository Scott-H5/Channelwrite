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
            // Digital memories add their call signs and DV code after the tones, so they can be checked against CHIRP.
            let digital = c.digital.map { "\t\($0.urCall)\t\($0.rpt1Call)\t\($0.rpt2Call)\t\($0.dvCode)" } ?? ""
            print("\(c.index)\t\(c.name)\t\(c.frequencyHz)\t\(c.offsetHz)\t\(c.mode)\t\(c.duplex)\t\(c.skip ? "S" : "")\t\(tones)\(digital)")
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
        let locations: [Int: String]
        do {
            locations = try LocationStore.load(beside: file)
        } catch {
            fputs("Could not read the locations beside \(file): \(error)\n", stderr)
            return 1
        }
        controller.show(channels: ChannelParser.channels(from: image), locations: locations)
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
        // Where each heading sits, against the visible width. A heading past the visible
        // edge is one VoiceOver cannot match to its cells by position.
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.fitColumnsToTable()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let visible = table.enclosingScrollView?.contentView.bounds.width ?? 0
        print(String(format: "visible width: %.0f, table width: %.0f", visible, table.frame.width))
        for position in 0..<table.tableColumns.count {
            let rect = table.headerView?.headerRect(ofColumn: position) ?? .zero
            print(String(format: "  %@: %.0f to %.0f", table.tableColumns[position].title, rect.minX, rect.maxX))
        }
        print("rows: \(table.numberOfRows), columns: \(columns), problems: \(problems)")
        return problems == 0 ? 0 : 1
    }

    /// Stores the channels of a CHIRP-layout CSV into a copy of `image`, and saves the copy as
    /// `output`. Prints the report. Nothing is written to the radio.
    static func importFile(image path: String, csv csvPath: String, output: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: path), data.count > MCPFile.header.count else {
            fputs("Could not read \(path)\n", stderr)
            return 1
        }
        guard let csvData = FileManager.default.contents(atPath: csvPath),
              let csv = String(data: csvData, encoding: .utf8) else {
            fputs("Could not read \(csvPath) as UTF-8 text\n", stderr)
            return 1
        }
        var image = [UInt8](data.dropFirst(MCPFile.header.count))
        do {
            let report = try ChannelImporter.importCSV(csv, into: &image)
            print(report.text)
            try MCPFile.save(image: image, to: output)
            try LocationStore.save(report.locations, beside: output)
            print("saved \(output)")
            return 0
        } catch {
            fputs("Import failed: \(error)\n", stderr)
            return 1
        }
    }
}

extension Probe {
    /// Lists every menu command with a shortcut, and whether the window says it can run now,
    /// for a file loaded as a download would load it. Nothing is opened or saved.
    @MainActor
    static func menuCheck(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        _ = NSApplication.shared
        let controller = MainWindowController()
        controller.load(image: [UInt8](data.dropFirst(MCPFile.header.count)))
        let menu = MainMenu.build(for: controller)
        for top in menu.items {
            for item in top.submenu?.items ?? [] where !item.title.isEmpty && !item.isSeparatorItem {
                let enabled = item.target is MainWindowController ? controller.validateMenuItem(item) : true
                let key = item.keyEquivalent.isEmpty ? "-" : "Cmd-" + item.keyEquivalent.uppercased()
                let target = item.target == nil ? "responder chain" : "window controller"
                print("\(item.title)\t\(key)\t\(target)\t\(enabled ? "enabled" : "disabled")")
            }
        }
        // Send a real Command-S key event through the menu bar's key handling. The window is
        // not shown, so no panel appears; the menu only reports whether it took the key.
        if let window = controller.window {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "s", charactersIgnoringModifiers: "s",
                                         isARepeat: false, keyCode: 1)
            let handled = event.map { menu.performKeyEquivalent(with: $0) } ?? false
            print("Command-S taken by the menu: \(handled)")
        }
        return 0
    }
}

extension Probe {
    /// Runs the agreed one-memory write test (see WriteTest.swift). Writes to the radio.
    static func writeTest(path: String, count: Int, pick: [Int]?) -> Int32 {
        WriteTest.run(path: path, count: count, pick: pick)
    }
}

extension Probe {
    /// Checks the backup list, copy and import on a scratch folder, not the real backups.
    /// Prints PASS or FAIL per check and returns 1 if any check fails.
    static func backupCheck(file: String) -> Int32 {
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("d75-backup-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: scratch) }
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "PASS \(what)" : "FAIL \(what)")
            if !ok { failures += 1 }
        }
        do {
            try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
            check(try BackupFiles.list(in: scratch).isEmpty, "empty folder lists no backups")

            // A copy with a location file beside it must bring that file along.
            let source = scratch.appendingPathComponent("source.d75").path
            try fileManager.copyItem(atPath: file, toPath: source)
            try LocationStore.save([1: "Test City"], beside: source)
            let folder = scratch.appendingPathComponent("backups", isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let first = folder.appendingPathComponent("first.d75").path
            try BackupFiles.copy(from: source, to: first)
            check(fileManager.fileExists(atPath: LocationStore.path(beside: first)), "copy brings the locations file")
            check(try LocationStore.load(beside: first)[1] == "Test City", "copied locations read back")

            check((try? BackupFiles.copy(from: source, to: first)) == nil, "copy refuses a name that is taken")

            check(try BackupFiles.list(in: folder).map(\.name) == ["first.d75"], "list shows the copied backup")

            let imported = try BackupFiles.importFile(from: file, into: folder)
            check(URL(fileURLWithPath: imported).lastPathComponent.hasPrefix("imported-"), "import gets a new name")
            check(try BackupFiles.list(in: folder).count == 2, "list shows the imported file")

            let notImage = scratch.appendingPathComponent("notes.d75").path
            try "not a radio image".write(toFile: notImage, atomically: true, encoding: .utf8)
            check((try? BackupFiles.importFile(from: notImage, into: folder)) == nil, "import refuses a file that is not an image")
            check(try BackupFiles.list(in: folder).count == 2, "a refused import leaves the list unchanged")
        } catch {
            print("FAIL unexpected error: \(error)")
            failures += 1
        }
        print(failures == 0 ? "All backup checks passed." : "\(failures) backup check(s) failed.")
        return failures == 0 ? 0 : 1
    }
}

extension Probe {
    /// Moves one file to the Trash with the same call the sheet uses, and waits for the result.
    /// Use it only on a throwaway file. Prints the outcome.
    @MainActor
    static func trashCheck(path: String) -> Int32 {
        var done = false
        var failures: [String] = []
        BackupFiles.moveToTrash([path]) { result in
            failures = result
            done = true
        }
        while !done { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
        if !failures.isEmpty {
            print("FAIL could not move to the Trash: \(failures.joined(separator: "; "))")
            return 1
        }
        print(FileManager.default.fileExists(atPath: path) ? "FAIL file is still in place" : "PASS file moved to the Trash")
        return FileManager.default.fileExists(atPath: path) ? 1 : 0
    }
}

extension Probe {
    /// Runs the digital write test on one analog memory (see WriteTest.runDigital). Writes to the radio.
    @MainActor
    static func digitalTest(path: String, memory: Int) -> Int32 {
        WriteTest.runDigital(path: path, memory: memory)
    }
}

extension Probe {
    /// Runs the special-channel write test (see WriteTest.runSpecial). Writes to the radio.
    @MainActor
    static func specialTest(path: String) -> Int32 {
        WriteTest.runSpecial(path: path)
    }
}

extension Probe {
    /// Opens the editor for a DV call channel and a DV regular memory from a file, and prints which
    /// call-sign fields are turned on. Nothing is saved.
    @MainActor
    static func editorFieldCheck(file: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: file), data.count > MCPFile.header.count else {
            fputs("Could not read \(file)\n", stderr)
            return 1
        }
        let image = [UInt8](data.dropFirst(MCPFile.header.count))
        let channels = ChannelParser.channels(from: image)
        for index in [1000, 1001, 1132, 1133, 1134, 1135, 1136] {
            guard let record = channels.first(where: { $0.index == index }) else { continue }
            let editor = ChannelEditor(record: record, location: "")
            let states = editor.callFieldsEnabled
            print("\(record.label): \(states.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value ? "on" : "off")" }.joined(separator: ", "))")
            print("  call-sign rows shown: \(editor.callRowsShown)")
        }
        return 0
    }
}

extension Probe {
    /// Sets Lower00 and Upper00 on the radio (see WriteTest.runScanEdges). Writes to the radio.
    @MainActor
    static func scanEdgesWrite(path: String, lowerHz: UInt32, upperHz: UInt32) -> Int32 {
        WriteTest.runScanEdges(path: path, lowerHz: lowerHz, upperHz: upperHz)
    }
}

extension Probe {
    /// Sets the priority channel on the radio (see WriteTest.runPriority). Writes to the radio.
    @MainActor
    static func priorityWrite(path: String, hz: UInt32) -> Int32 {
        WriteTest.runPriority(path: path, hz: hz)
    }
}
